import Foundation

/// Valeur JSON strictement typée. Les nombres non entiers n'existent pas : ils sont refusés à la lecture.
nonisolated enum JSONValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case integer(Int64)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    var objectValue: [String: JSONValue]? {
        if case .object(let value) = self { value } else { nil }
    }

    var stringValue: String? {
        if case .string(let value) = self { value } else { nil }
    }
}

nonisolated enum CanonicalJSONError: Error, Equatable {
    case invalidSyntax
    /// Flottant, exposant, ou entier hors de la plage sûre (±2^53−1) : la canonicalisation ne serait pas fiable.
    case unsupportedNumber
    case duplicateKey
    case invalidString
    case tooDeep
}

/// JSON canonique : clés triées récursivement, sans espace, sans échappement de « / »,
/// chaînes en UTF-8 brut. Doit produire exactement les mêmes octets que le serveur (signature Ed25519).
///
/// Volontairement indépendant de `JSONSerialization`/`JSONEncoder` : ils échappent « / » par défaut,
/// réordonnent ou convertissent les nombres, et acceptent des doublons de clés.
nonisolated enum CanonicalJSON {
    static let maxDepth = 32
    static let maxSafeInteger: Int64 = 9_007_199_254_740_991

    /// Lit un document JSON de façon stricte.
    static func parse(_ data: Data) throws -> JSONValue {
        // L'entrée entière doit être de l'UTF-8 valide.
        guard String(validating: data, as: UTF8.self) != nil else { throw CanonicalJSONError.invalidString }
        var parser = Parser(bytes: Array(data))
        return try parser.parseDocument()
    }

    /// Octets canoniques d'une valeur.
    static func canonicalData(_ value: JSONValue) -> Data {
        var output: [UInt8] = []
        output.reserveCapacity(256)
        write(value, into: &output)
        return Data(output)
    }

    /// Lit puis réécrit sous forme canonique.
    static func canonicalize(_ data: Data) throws -> Data {
        canonicalData(try parse(data))
    }

    // MARK: - Écriture

    private static func write(_ value: JSONValue, into out: inout [UInt8]) {
        switch value {
        case .null:
            out.append(contentsOf: "null".utf8)
        case .bool(let flag):
            out.append(contentsOf: (flag ? "true" : "false").utf8)
        case .integer(let number):
            out.append(contentsOf: String(number).utf8)
        case .string(let text):
            writeString(text, into: &out)
        case .array(let items):
            out.append(0x5B)
            for (index, item) in items.enumerated() {
                if index > 0 { out.append(0x2C) }
                write(item, into: &out)
            }
            out.append(0x5D)
        case .object(let members):
            // Tri par unités de code UTF-16, comme le tri par défaut de JavaScript.
            let keys = members.keys.sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) }
            out.append(0x7B)
            for (index, key) in keys.enumerated() {
                if index > 0 { out.append(0x2C) }
                writeString(key, into: &out)
                out.append(0x3A)
                if let member = members[key] { write(member, into: &out) }
            }
            out.append(0x7D)
        }
    }

    private static let hexDigits = Array("0123456789abcdef".utf8)

    /// Échappement identique à `JSON.stringify` : `"`, `\`, \b \f \n \r \t, autres contrôles en \u00xx minuscule ;
    /// « / » et tout caractère non ASCII restent bruts.
    private static func writeString(_ text: String, into out: inout [UInt8]) {
        out.append(0x22)
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x22: out.append(contentsOf: [0x5C, 0x22])
            case 0x5C: out.append(contentsOf: [0x5C, 0x5C])
            case 0x08: out.append(contentsOf: [0x5C, 0x62])
            case 0x0C: out.append(contentsOf: [0x5C, 0x66])
            case 0x0A: out.append(contentsOf: [0x5C, 0x6E])
            case 0x0D: out.append(contentsOf: [0x5C, 0x72])
            case 0x09: out.append(contentsOf: [0x5C, 0x74])
            case 0x00..<0x20:
                out.append(contentsOf: [0x5C, 0x75, 0x30, 0x30])
                out.append(hexDigits[Int(scalar.value >> 4)])
                out.append(hexDigits[Int(scalar.value & 0xF)])
            default:
                out.append(contentsOf: String(scalar).utf8)
            }
        }
        out.append(0x22)
    }

    // MARK: - Lecture stricte

    private struct Parser {
        let bytes: [UInt8]
        var index = 0

        init(bytes: [UInt8]) { self.bytes = bytes }

        mutating func parseDocument() throws -> JSONValue {
            skipWhitespace()
            let value = try parseValue(depth: 0)
            skipWhitespace()
            guard index == bytes.count else { throw CanonicalJSONError.invalidSyntax }
            return value
        }

        private var current: UInt8? { index < bytes.count ? bytes[index] : nil }

        private mutating func skipWhitespace() {
            while let byte = current, byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D { index += 1 }
        }

        private mutating func expect(_ byte: UInt8) throws {
            guard current == byte else { throw CanonicalJSONError.invalidSyntax }
            index += 1
        }

        private mutating func expectLiteral(_ text: String) throws {
            for byte in text.utf8 { try expect(byte) }
        }

        mutating func parseValue(depth: Int) throws -> JSONValue {
            guard depth <= CanonicalJSON.maxDepth else { throw CanonicalJSONError.tooDeep }
            guard let byte = current else { throw CanonicalJSONError.invalidSyntax }
            switch byte {
            case 0x7B: return try parseObject(depth: depth)
            case 0x5B: return try parseArray(depth: depth)
            case 0x22: return .string(try parseString())
            case 0x74: try expectLiteral("true"); return .bool(true)
            case 0x66: try expectLiteral("false"); return .bool(false)
            case 0x6E: try expectLiteral("null"); return .null
            case 0x2D, 0x30...0x39: return try parseNumber()
            default: throw CanonicalJSONError.invalidSyntax
            }
        }

        private mutating func parseObject(depth: Int) throws -> JSONValue {
            try expect(0x7B)
            var members: [String: JSONValue] = [:]
            skipWhitespace()
            if current == 0x7D { index += 1; return .object(members) }
            while true {
                skipWhitespace()
                guard current == 0x22 else { throw CanonicalJSONError.invalidSyntax }
                let key = try parseString()
                guard members[key] == nil else { throw CanonicalJSONError.duplicateKey }
                skipWhitespace()
                try expect(0x3A)
                skipWhitespace()
                members[key] = try parseValue(depth: depth + 1)
                skipWhitespace()
                if current == 0x2C { index += 1; continue }
                try expect(0x7D)
                return .object(members)
            }
        }

        private mutating func parseArray(depth: Int) throws -> JSONValue {
            try expect(0x5B)
            var items: [JSONValue] = []
            skipWhitespace()
            if current == 0x5D { index += 1; return .array(items) }
            while true {
                skipWhitespace()
                items.append(try parseValue(depth: depth + 1))
                skipWhitespace()
                if current == 0x2C { index += 1; continue }
                try expect(0x5D)
                return .array(items)
            }
        }

        private mutating func parseNumber() throws -> JSONValue {
            var negative = false
            if current == 0x2D { negative = true; index += 1 }
            guard let first = current, (0x30...0x39).contains(first) else { throw CanonicalJSONError.invalidSyntax }
            var magnitude: Int64 = 0
            if first == 0x30 {
                index += 1
            } else {
                while let digit = current, (0x30...0x39).contains(digit) {
                    let (shifted, overflow1) = magnitude.multipliedReportingOverflow(by: 10)
                    let (sum, overflow2) = shifted.addingReportingOverflow(Int64(digit - 0x30))
                    guard !overflow1, !overflow2 else { throw CanonicalJSONError.unsupportedNumber }
                    magnitude = sum
                    index += 1
                }
            }
            // Partie fractionnaire ou exposant : refus (aucun flottant dans le contrat).
            if let next = current, next == 0x2E || next == 0x65 || next == 0x45 { throw CanonicalJSONError.unsupportedNumber }
            guard magnitude <= CanonicalJSON.maxSafeInteger else { throw CanonicalJSONError.unsupportedNumber }
            return .integer(negative ? -magnitude : magnitude)
        }

        private mutating func parseString() throws -> String {
            try expect(0x22)
            var buffer: [UInt8] = []
            while true {
                guard let byte = current else { throw CanonicalJSONError.invalidSyntax }
                index += 1
                switch byte {
                case 0x22:
                    return String(decoding: buffer, as: UTF8.self)
                case 0x5C:
                    try parseEscape(into: &buffer)
                case 0x00..<0x20:
                    throw CanonicalJSONError.invalidString
                default:
                    buffer.append(byte)
                }
            }
        }

        private mutating func parseEscape(into buffer: inout [UInt8]) throws {
            guard let escape = current else { throw CanonicalJSONError.invalidSyntax }
            index += 1
            switch escape {
            case 0x22: buffer.append(0x22)
            case 0x5C: buffer.append(0x5C)
            case 0x2F: buffer.append(0x2F)
            case 0x62: buffer.append(0x08)
            case 0x66: buffer.append(0x0C)
            case 0x6E: buffer.append(0x0A)
            case 0x72: buffer.append(0x0D)
            case 0x74: buffer.append(0x09)
            case 0x75:
                let unit = try parseHex4()
                var scalarValue = unit
                if (0xD800...0xDBFF).contains(unit) {
                    // Une paire de substitution doit être complète.
                    guard current == 0x5C, index + 1 < bytes.count, bytes[index + 1] == 0x75 else { throw CanonicalJSONError.invalidString }
                    index += 2
                    let low = try parseHex4()
                    guard (0xDC00...0xDFFF).contains(low) else { throw CanonicalJSONError.invalidString }
                    scalarValue = 0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00)
                } else if (0xDC00...0xDFFF).contains(unit) {
                    throw CanonicalJSONError.invalidString
                }
                guard let scalar = Unicode.Scalar(scalarValue) else { throw CanonicalJSONError.invalidString }
                buffer.append(contentsOf: String(scalar).utf8)
            default:
                throw CanonicalJSONError.invalidString
            }
        }

        private mutating func parseHex4() throws -> UInt32 {
            var value: UInt32 = 0
            for _ in 0..<4 {
                guard let byte = current else { throw CanonicalJSONError.invalidSyntax }
                let digit: UInt32
                switch byte {
                case 0x30...0x39: digit = UInt32(byte - 0x30)
                case 0x61...0x66: digit = UInt32(byte - 0x61 + 10)
                case 0x41...0x46: digit = UInt32(byte - 0x41 + 10)
                default: throw CanonicalJSONError.invalidString
                }
                value = value << 4 | digit
                index += 1
            }
            return value
        }
    }
}
