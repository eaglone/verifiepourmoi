import Foundation

/// Conversion d'un nom d'hôte en ASCII (punycode, RFC 3492).
/// Limite connue : mise en minuscules + normalisation NFC seulement, pas la table complète UTS #46.
/// Un caractère rare non reconnu donnera un autre domaine que celui d'un navigateur : le résultat est
/// alors simplement absent du serveur (jamais un faux « domaine sûr »).
nonisolated enum IDNA {
    private static let base = 36, tMin = 1, tMax = 26, skew = 38, damp = 700
    private static let initialBias = 72, initialN = 128
    private static let maxScalarsPerLabel = 100

    /// Hôte entièrement ASCII en minuscules, ou nil s'il est invalide.
    static func toASCII(_ host: String) -> String? {
        var text = host.precomposedStringWithCanonicalMapping.lowercased()
        // Points « idéographiques » assimilés au point ordinaire, comme le font les navigateurs.
        text = text.replacingOccurrences(of: "\u{3002}", with: ".")
            .replacingOccurrences(of: "\u{FF0E}", with: ".")
            .replacingOccurrences(of: "\u{FF61}", with: ".")
        if text.hasSuffix(".") { text.removeLast() }
        guard !text.isEmpty, text.utf8.count <= 1000 else { return nil }

        var labels: [String] = []
        for label in text.split(separator: ".", omittingEmptySubsequences: false) {
            guard !label.isEmpty else { return nil }
            let scalars = label.unicodeScalars.map(\.value)
            guard scalars.count <= maxScalarsPerLabel else { return nil }
            let encoded: String
            if scalars.allSatisfy({ $0 < 128 }) {
                encoded = String(label)
            } else {
                guard let punycode = encode(scalars) else { return nil }
                encoded = "xn--" + punycode
            }
            guard encoded.utf8.count <= 63 else { return nil }
            labels.append(encoded)
        }
        return labels.joined(separator: ".")
    }

    /// Algorithme d'encodage de la RFC 3492 (sans le préfixe « xn-- »).
    static func encode(_ input: [UInt32]) -> String? {
        var output: [UInt8] = input.filter { $0 < 128 }.map { UInt8($0) }
        let basicCount = output.count
        var handled = basicCount
        if basicCount > 0 { output.append(UInt8(ascii: "-")) }

        var n = initialN, delta = 0, bias = initialBias
        while handled < input.count {
            guard let next = input.filter({ Int($0) >= n }).min() else { return nil }
            let (product, overflow) = (Int(next) - n).multipliedReportingOverflow(by: handled + 1)
            guard !overflow else { return nil }
            delta += product
            n = Int(next)
            for scalar in input {
                if Int(scalar) < n { delta += 1 }
                if Int(scalar) == n {
                    var q = delta
                    var k = base
                    while true {
                        let t = k <= bias ? tMin : (k >= bias + tMax ? tMax : k - bias)
                        if q < t { break }
                        output.append(digit(t + (q - t) % (base - t)))
                        q = (q - t) / (base - t)
                        k += base
                    }
                    output.append(digit(q))
                    bias = adapt(delta: delta, points: handled + 1, first: handled == basicCount)
                    delta = 0
                    handled += 1
                }
            }
            delta += 1
            n += 1
        }
        return String(decoding: output, as: UTF8.self)
    }

    /// Hôte lisible : décode les libellés « xn-- » (RFC 3492). Un libellé invalide reste tel quel.
    static func toUnicode(_ host: String) -> String {
        host.split(separator: ".", omittingEmptySubsequences: false).map { label -> String in
            let lower = label.lowercased()
            guard lower.hasPrefix("xn--"), let decoded = decode(String(lower.dropFirst(4))) else { return String(label) }
            return decoded
        }.joined(separator: ".")
    }

    /// Décodage de la RFC 3492 (sans le préfixe « xn-- »). Nil si la chaîne est invalide.
    static func decode(_ input: String) -> String? {
        let bytes = Array(input.utf8)
        guard bytes.count <= 200, bytes.allSatisfy({ $0 < 128 }) else { return nil }
        var output: [UInt32] = []
        var start = 0
        if let dash = bytes.lastIndex(of: UInt8(ascii: "-")) {
            output = bytes[..<dash].map { UInt32($0) }
            start = dash + 1
        }
        var n = initialN, i = 0, bias = initialBias
        var index = start
        while index < bytes.count {
            let oldI = i
            var w = 1
            var k = base
            while true {
                guard index < bytes.count else { return nil }
                let c = bytes[index]
                index += 1
                let digitValue: Int
                switch c {
                case 0x30...0x39: digitValue = Int(c) - 22
                case 0x41...0x5A: digitValue = Int(c) - 0x41
                case 0x61...0x7A: digitValue = Int(c) - 0x61
                default: return nil
                }
                let (gain, overflow1) = digitValue.multipliedReportingOverflow(by: w)
                let (sum, overflow2) = i.addingReportingOverflow(gain)
                guard !overflow1, !overflow2 else { return nil }
                i = sum
                let t = k <= bias ? tMin : (k >= bias + tMax ? tMax : k - bias)
                if digitValue < t { break }
                let (nextW, overflow3) = w.multipliedReportingOverflow(by: base - t)
                guard !overflow3 else { return nil }
                w = nextW
                k += base
            }
            bias = adapt(delta: i - oldI, points: output.count + 1, first: oldI == 0)
            n += i / (output.count + 1)
            i %= output.count + 1
            guard n <= 0x10FFFF, Unicode.Scalar(UInt32(n)) != nil else { return nil }
            output.insert(UInt32(n), at: i)
            i += 1
        }
        var scalars = String.UnicodeScalarView()
        for value in output {
            guard let scalar = Unicode.Scalar(value) else { return nil }
            scalars.append(scalar)
        }
        return String(scalars)
    }

    private static func digit(_ value: Int) -> UInt8 {
        value < 26 ? UInt8(97 + value) : UInt8(22 + value) // 0-9 : 48 + (value - 26)
    }

    private static func adapt(delta: Int, points: Int, first: Bool) -> Int {
        var d = first ? delta / damp : delta / 2
        d += d / points
        var k = 0
        while d > ((base - tMin) * tMax) / 2 {
            d /= base - tMin
            k += base
        }
        return k + ((base - tMin + 1) * d) / (d + skew)
    }
}
