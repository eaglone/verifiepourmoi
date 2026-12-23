import CryptoKit
import Foundation

nonisolated struct ThreatDomainEntry: Sendable, Equatable {
    let hash: String
    let threatType: String
    let confidence: Int
    let lastSeenAt: String
}

nonisolated struct ThreatPhoneEntry: Sendable, Equatable {
    /// Format international (« +33612345678 »).
    let phoneNumber: String
    let threatType: String
    let confidence: Int
}

nonisolated struct ThreatSnapshot: Sendable {
    let version: RulesVersion
    let expiresAt: Date
    let domains: [String: ThreatDomainEntry]
    let phones: [ThreatPhoneEntry]

    static func parse(_ value: JSONValue, now: Date = Date()) throws -> ThreatSnapshot {
        guard let object = value.objectValue,
              Set(object.keys) == ["version", "generatedAt", "expiresAt", "domains", "phones"],
              let versionText = object["version"]?.stringValue,
              let version = RulesVersion(versionText),
              case .integer(let generated)? = object["generatedAt"],
              case .integer(let expiry)? = object["expiresAt"],
              generated <= Int64(now.timeIntervalSince1970) + 300,
              expiry > Int64(now.timeIntervalSince1970),
              expiry <= generated + 7 * 86_400,
              case .array(let domainValues)? = object["domains"],
              domainValues.count <= 5_000,
              case .array(let phoneValues)? = object["phones"],
              phoneValues.count <= 5_000
        else { throw RulesPayloadError.malformed }

        var domains: [String: ThreatDomainEntry] = [:]
        for item in domainValues {
            guard let entry = item.objectValue,
                  Set(entry.keys) == ["hash", "threatType", "confidence", "lastSeenAt"],
                  let hash = entry["hash"]?.stringValue,
                  DomainHash.isValidHash(hash),
                  let threatType = entry["threatType"]?.stringValue,
                  !threatType.isEmpty, threatType.utf8.count <= 64,
                  case .integer(let confidence)? = entry["confidence"],
                  (70...100).contains(confidence),
                  let lastSeenAt = entry["lastSeenAt"]?.stringValue,
                  lastSeenAt.utf8.count <= 35,
                  domains[hash] == nil
            else { throw RulesPayloadError.malformed }
            domains[hash] = ThreatDomainEntry(hash: hash, threatType: threatType, confidence: Int(confidence), lastSeenAt: lastSeenAt)
        }
        // Numéros signalés : utilisés par l'analyse d'un appel et par l'extension d'identification d'appels.
        var phones: [ThreatPhoneEntry] = []
        var seenPhones = Set<String>()
        for item in phoneValues {
            guard let entry = item.objectValue,
                  Set(entry.keys) == ["phoneNumber", "threatType", "confidence", "lastSeenAt"],
                  let phone = entry["phoneNumber"]?.stringValue,
                  phone.range(of: #"^\+[1-9][0-9]{1,14}$"#, options: .regularExpression) != nil,
                  let threatType = entry["threatType"]?.stringValue, !threatType.isEmpty, threatType.utf8.count <= 64,
                  case .integer(let confidence)? = entry["confidence"], (85...100).contains(confidence),
                  let seen = entry["lastSeenAt"]?.stringValue, seen.utf8.count <= 35,
                  seenPhones.insert(phone).inserted
            else { throw RulesPayloadError.malformed }
            phones.append(ThreatPhoneEntry(phoneNumber: phone, threatType: threatType, confidence: Int(confidence)))
        }
        return ThreatSnapshot(version: version, expiresAt: Date(timeIntervalSince1970: TimeInterval(expiry)), domains: domains, phones: phones)
    }
}

nonisolated enum ThreatSnapshotDecoder {
    static func decode(_ data: Data, publicKey: Curve25519.Signing.PublicKey, now: Date = Date()) throws -> ThreatSnapshot {
        guard data.count <= ServerConfig.maxResponseBytes,
              let response = try CanonicalJSON.parse(data).objectValue,
              Set(response.keys) == ["apiVersion", "version", "checksum", "signature", "payload", "publishedAt"],
              response["apiVersion"]?.stringValue == "1",
              let version = response["version"]?.stringValue,
              let checksum = response["checksum"]?.stringValue,
              let signature = response["signature"]?.stringValue,
              let payload = response["payload"]
        else { throw RulesPayloadError.malformed }
        let envelope = CanonicalJSON.canonicalData(.object(["payload": payload, "signature": .string(signature)]))
        let verified = try SignedDocumentVerifier.verify(envelope, publicKey: publicKey, expectedSHA256Hex: checksum)
        let snapshot = try ThreatSnapshot.parse(verified.payload, now: now)
        guard snapshot.version.raw == version else { throw RulesPayloadError.malformed }
        return snapshot
    }
}

actor ThreatCacheService {
    private let storage: any RulesStorage
    private let publicKey: Curve25519.Signing.PublicKey?
    private let publishesToCallDirectory: Bool
    private var snapshot: ThreatSnapshot?

    /// `publishesToCallDirectory` : vrai pour l'app, faux pour les tests (ils ne doivent pas écrire dans le dossier partagé).
    init(publicKey: Curve25519.Signing.PublicKey?, storage: any RulesStorage = FileRulesStorage(
        url: URL.applicationSupportDirectory.appending(path: "VerifiePourMoi/threats.json")
    ), publishesToCallDirectory: Bool = false) {
        self.publicKey = publicKey
        self.storage = storage
        self.publishesToCallDirectory = publishesToCallDirectory
    }

    func loadStored() {
        guard let publicKey, let data = storage.load() else { return }
        snapshot = try? ThreatSnapshotDecoder.decode(data, publicKey: publicKey)
        if let snapshot { publishPhonesToCallDirectory(snapshot) }
    }

    func install(_ data: Data) throws -> String {
        guard let publicKey else { throw SignatureError.invalidPublicKey }
        let candidate = try ThreatSnapshotDecoder.decode(data, publicKey: publicKey)
        if let current = snapshot {
            if candidate.version < current.version { throw RulesPayloadError.invalidValue("version") }
            if candidate.version == current.version {
                guard storage.load() == data else { throw RulesPayloadError.invalidValue("version") }
                return candidate.version.raw
            }
        }
        storage.save(data)
        snapshot = candidate
        publishPhonesToCallDirectory(candidate)
        return candidate.version.raw
    }

    /// Dépose les numéros dans le dossier partagé lu par l'extension d'identification d'appels.
    /// Sans effet (et sans erreur) si le dossier de groupe n'est pas disponible, ou si le stockage est un faux de test.
    private func publishPhonesToCallDirectory(_ snapshot: ThreatSnapshot) {
        guard publishesToCallDirectory else { return }
        let numbers = snapshot.phones.compactMap { Int64($0.phoneNumber.dropFirst()) }
        SharedCallData.saveReportedNumbers(numbers)
    }

    func lookup(host: String) -> ThreatDomainEntry? {
        guard let snapshot, snapshot.expiresAt > Date(),
              let domain = DomainHash.registrableDomain(forHost: host)
        else { return nil }
        return snapshot.domains[DomainHash.hash(of: domain)]
    }

    /// Numéro déjà signalé comme frauduleux (liste vérifiée et signée par le serveur). Un numéro affiché peut être usurpé.
    func lookup(phoneNumber e164: String) -> ThreatPhoneEntry? {
        guard let snapshot, snapshot.expiresAt > Date() else { return nil }
        return snapshot.phones.first { $0.phoneNumber == e164 }
    }

    func currentVersion() -> String? { snapshot?.version.raw }

    /// Date de fin de validité de la liste installée (nil sans liste). Sert à indiquer la fraîcheur des données.
    func currentExpiry() -> Date? { snapshot?.expiresAt }
}
