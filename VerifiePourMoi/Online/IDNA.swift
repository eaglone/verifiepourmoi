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
