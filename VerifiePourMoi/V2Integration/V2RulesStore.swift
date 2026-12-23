import CryptoKit
import Foundation
import OSLog

nonisolated enum V2RulesInstallError: Error, Equatable {
    case malformedDocument
    case checksumMismatch
    case badSignature
    case invalidRules(String)
    case versionMismatch
    /// Version identique ou plus ancienne : une mise à jour ne fait jamais reculer les règles.
    case notNewer
    /// Expression régulière dangereuse (imbrication de répétitions) ou trop lente.
    case unsafePattern(String)
    case noPublicKey
}

/// Règles V2 : celles incluses dans l'app, plus une éventuelle mise à jour signée installée sur l'appareil.
///
/// Une mise à jour n'est installée qu'après : empreinte SHA-256 du JSON canonique, signature Ed25519, version
/// exacte, validation du schéma (champs inconnus refusés), compilation de chaque expression, contrôle statique
/// et mesure de durée de chaque expression. Si une étape échoue, la dernière version valide reste en place.
/// Le fichier installé n'est jamais cru : il est revérifié à chaque lecture.
nonisolated struct V2RulesStore: Sendable {
    let storageURL: URL
    let publicKey: Curve25519.Signing.PublicKey?
    private let bundledData: @Sendable () -> Data?

    static var defaultURL: URL { URL.applicationSupportDirectory.appending(path: "VerifiePourMoi/rules-v2.signed.json") }

    init(storageURL: URL = V2RulesStore.defaultURL,
         publicKey: Curve25519.Signing.PublicKey? = try? RulesPublicKey.load(),
         bundledData: @escaping @Sendable () -> Data? = { Bundle.main.url(forResource: "rules-v2", withExtension: "json").flatMap { try? Data(contentsOf: $0) } }) {
        self.storageURL = storageURL
        self.publicKey = publicKey
        self.bundledData = bundledData
    }

    // MARK: Lecture

    func bundledRules() -> V2Rules? {
        bundledData().flatMap { try? V2RulesValidator.decode($0) }
    }

    /// Règles à utiliser : mise à jour signée valide si elle existe et est plus récente que celles de l'app, sinon règles de l'app.
    func current() -> (rules: V2Rules, fromUpdate: Bool)? {
        let bundled = bundledRules()
        if let data = try? Data(contentsOf: storageURL), let installed = try? Self.verify(documentData: data, publicKey: publicKey),
           bundled.map({ Self.isNewer(installed.rulesVersion, than: $0.rulesVersion) }) ?? true {
            return (installed, true)
        }
        return bundled.map { ($0, false) }
    }

    // MARK: Installation

    /// Vérifie puis installe un document signé `{version, checksum, signature, payload}`. Retourne les règles installées.
    @discardableResult
    func install(documentData: Data) throws -> V2Rules {
        let rules = try Self.verify(documentData: documentData, publicKey: publicKey)
        if let current = current()?.rules, !Self.isNewer(rules.rulesVersion, than: current.rulesVersion) { throw V2RulesInstallError.notNewer }
        try Self.checkPatterns(of: rules)
        let directory = storageURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try documentData.write(to: storageURL, options: [.atomic, .completeFileProtection])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var target = storageURL
        try? target.setResourceValues(values)
        return rules
    }

    /// Supprime la mise à jour installée : retour aux règles de l'app.
    func removeInstalledUpdate() { try? FileManager.default.removeItem(at: storageURL) }

    // MARK: Vérification cryptographique

    static func verify(documentData: Data, publicKey: Curve25519.Signing.PublicKey?) throws -> V2Rules {
        guard let publicKey else { throw V2RulesInstallError.noPublicKey }
        let document: JSONValue
        do { document = try CanonicalJSON.parse(documentData) } catch { throw V2RulesInstallError.malformedDocument }
        guard let members = document.objectValue, Set(members.keys) == ["version", "checksum", "signature", "payload"],
              let version = members["version"]?.stringValue, let checksum = members["checksum"]?.stringValue,
              let encoded = members["signature"]?.stringValue, let payload = members["payload"]
        else { throw V2RulesInstallError.malformedDocument }
        let canonical = CanonicalJSON.canonicalData(payload)
        guard Hashing.sha256Hex(canonical) == checksum.lowercased() else { throw V2RulesInstallError.checksumMismatch }
        guard let signature = Data(base64Encoded: encoded), signature.count == 64, publicKey.isValidSignature(signature, for: canonical) else {
            throw V2RulesInstallError.badSignature
        }
        let rules: V2Rules
        do { rules = try V2RulesValidator.decode(canonical) } catch { throw V2RulesInstallError.invalidRules("\(error)") }
        guard rules.rulesVersion == version else { throw V2RulesInstallError.versionMismatch }
        return rules
    }

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        func parts(_ v: String) -> [Int] { v.split(separator: ".").compactMap { Int($0) } }
        return parts(candidate).lexicographicallyPrecedes(parts(current)) == false && parts(candidate) != parts(current)
    }

    // MARK: Expressions régulières : protection contre les motifs trop lents

    static let probeInputs: [String] = [
        String(repeating: "a", count: 6_000),
        String(repeating: "a ", count: 3_000),
        String(repeating: "1", count: 6_000),
        String(repeating: "0612345678 ", count: 600),
        String(repeating: "urgent colis http://a.b ", count: 250),
        String(repeating: "- . _ * ", count: 800),
    ]

    static func checkPatterns(of rules: V2Rules, perPatternBudget: Double = 0.25, totalBudget: TimeInterval = 8) throws {
        var all: [(owner: String, pattern: String)] = []
        for s in rules.signals { for p in s.patterns + (s.unless ?? []) { all.append((s.id, p)) } }
        for b in rules.brands { all.append((b.id, b.pattern)) }
        for item in all where hasNestedUnboundedQuantifier(item.pattern) { throw V2RulesInstallError.unsafePattern(item.owner) }

        // Mesure de durée : exécutée hors du fil appelant, abandonnée si elle dépasse le budget global.
        final class Box: @unchecked Sendable { var failure: String?; var done = false }
        let box = Box()
        let semaphore = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            for item in all {
                guard let regex = V2Regex.compile(item.pattern) else { box.failure = item.owner; break }
                // Mêmes entrées que celles que le moteur exécute réellement (suites de chiffres plafonnées).
                for input in probeInputs.map(V2Normalizer.capDigitRuns) {
                    let start = ContinuousClock.now
                    _ = V2Rx.test(regex, in: input)
                    let elapsed = ContinuousClock.now - start
                    if Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18 > perPatternBudget { box.failure = item.owner; break }
                }
                if box.failure != nil { break }
            }
            box.done = true
            semaphore.signal()
        }
        if semaphore.wait(timeout: .now() + totalBudget) == .timedOut { throw V2RulesInstallError.unsafePattern("timeout") }
        if let owner = box.failure { throw V2RulesInstallError.unsafePattern(owner) }
    }

    /// Détecte une répétition non bornée (`+`, `*`, `{n,}`) à l'intérieur d'un groupe lui-même répété sans borne :
    /// forme classique du retour arrière catastrophique.
    static func hasNestedUnboundedQuantifier(_ pattern: String) -> Bool {
        let chars = Array(pattern)
        var stack: [Bool] = []          // pour chaque groupe ouvert : contient-il une répétition non bornée ?
        var i = 0
        func unboundedQuantifier(at index: Int) -> Bool {
            guard index < chars.count else { return false }
            if chars[index] == "+" || chars[index] == "*" { return true }
            if chars[index] == "{" {
                var j = index + 1
                var sawComma = false
                while j < chars.count, chars[j] != "}" { if chars[j] == "," { sawComma = true }; j += 1 }
                return j < chars.count && sawComma && chars[j - 1] == ","
            }
            return false
        }
        while i < chars.count {
            switch chars[i] {
            case "\\": i += 2; continue
            case "[":
                i += 1
                if i < chars.count, chars[i] == "^" { i += 1 }
                if i < chars.count, chars[i] == "]" { i += 1 }
                while i < chars.count, chars[i] != "]" { if chars[i] == "\\" { i += 1 }; i += 1 }
                i += 1
                if unboundedQuantifier(at: i), !stack.isEmpty { stack[stack.count - 1] = true }
                continue
            case "(": stack.append(false)
            case ")":
                let inner = stack.popLast() ?? false
                if unboundedQuantifier(at: i + 1) {
                    if inner { return true }
                    if !stack.isEmpty { stack[stack.count - 1] = true }
                } else if inner, !stack.isEmpty {
                    stack[stack.count - 1] = true
                }
            case "+", "*":
                if !stack.isEmpty { stack[stack.count - 1] = true }
            case "{":
                if unboundedQuantifier(at: i), !stack.isEmpty { stack[stack.count - 1] = true }
            default: break
            }
            i += 1
        }
        return false
    }
}
