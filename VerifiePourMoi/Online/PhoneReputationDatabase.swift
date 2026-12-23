import Foundation

/// Base locale de réputation : valeur immuable, sans accès disque ni réseau (donc entièrement testable).
/// Les entrées sont indexées par numéro E.164 : la recherche d'un numéro est en temps constant et ne
/// parcourt jamais la liste.
nonisolated struct PhoneReputationDatabase: Sendable, Equatable {
    let version: String
    let expiresAt: Date
    private(set) var entries: [String: PhoneReputationEntry]

    var count: Int { entries.count }

    func isExpired(now: Date = Date()) -> Bool { expiresAt <= now }
    func lookup(_ e164: String) -> PhoneReputationEntry? { entries[e164] }

    /// Ordre du contrat : d'abord par longueur, puis ordre lexicographique (= ordre numérique en E.164).
    static func precedes(_ a: String, _ b: String) -> Bool {
        a.utf8.count != b.utf8.count ? a.utf8.count < b.utf8.count : a < b
    }

    var sortedEntries: [PhoneReputationEntry] {
        entries.values.sorted { Self.precedes($0.phoneNumber, $1.phoneNumber) }
    }

    /// sha256 du JSON canonique de la liste triée (comparé à `resultPhonesChecksum`).
    func phonesChecksum() -> String {
        Hashing.sha256Hex(CanonicalJSON.canonicalData(.array(sortedEntries.map(\.json))))
    }

    /// Numéros des menaces vérifiées en entiers croissants : format attendu par une Call Directory Extension.
    /// Publiés pour l'extension d'appels par `PhoneReputationStore`. Ils ne servent qu'au blocage, que l'utilisateur
    /// doit activer (désactivé par défaut) ; l'identification « Fraude signalée » lit la liste de `ThreatCacheService`.
    func callDirectoryNumbers() -> [Int64] {
        entries.values
            .filter { $0.reputationStatus == .verifiedThreat }
            .compactMap { Int64($0.phoneNumber.dropFirst()) }
            .sorted()
    }

    // MARK: - Construction

    /// Document complet : remplace toute la base. Les doublons sont refusés.
    static func full(from document: VerifiedReputationDocument) throws -> PhoneReputationDatabase {
        guard let key = PhoneReputationPayloadKeys.entries.first(where: { document.payload[$0] != nil }),
              case .array(let values)? = document.payload[key]
        else { throw ReputationDocumentError.malformed }
        var entries: [String: PhoneReputationEntry] = [:]
        entries.reserveCapacity(values.count)
        for value in values {
            guard let entry = PhoneReputationEntry(json: value) else { throw ReputationDocumentError.malformed }
            guard entries.updateValue(entry, forKey: entry.phoneNumber) == nil else { throw ReputationDocumentError.duplicateEntry }
        }
        let database = PhoneReputationDatabase(version: document.version, expiresAt: document.expiresAt, entries: entries)
        // Si le serveur annonce un résultat, il doit correspondre (même contrôle que pour un delta).
        try database.checkAnnouncedResult(in: document.payload)
        return database
    }

    /// Delta : `baseVersion` doit être la version locale ; on supprime `removed`, puis on applique `added`
    /// et `updated` (remplacement par numéro). Le résultat doit avoir `resultCount` entrées et le même
    /// `resultPhonesChecksum`, sinon `resultMismatch` : l'appelant télécharge alors le document complet.
    func applying(delta document: VerifiedReputationDocument) throws -> PhoneReputationDatabase {
        let payload = document.payload
        guard payload["baseVersion"]?.stringValue == version else { throw ReputationDocumentError.baseVersionMismatch }
        if let current = RulesVersion(version), let next = RulesVersion(document.version), next < current {
            throw ReputationDocumentError.olderVersion
        }

        var result = entries
        for value in Self.array(payload["removed"]) {
            // Une suppression peut être un numéro seul ou un objet contenant `phoneNumber`.
            let phone = value.stringValue ?? value.objectValue?["phoneNumber"]?.stringValue
            guard let phone, PhoneReputationEntry.isE164(phone) else { throw ReputationDocumentError.malformed }
            result[phone] = nil
        }
        var seen = Set<String>()
        for value in Self.array(payload["added"]) + Self.array(payload["updated"]) {
            guard let entry = PhoneReputationEntry(json: value) else { throw ReputationDocumentError.malformed }
            // Un même numéro ne peut pas figurer deux fois dans les ajouts/mises à jour d'un même delta.
            guard seen.insert(entry.phoneNumber).inserted else { throw ReputationDocumentError.duplicateEntry }
            result[entry.phoneNumber] = entry
        }

        let database = PhoneReputationDatabase(version: document.version, expiresAt: document.expiresAt, entries: result)
        // Pour un delta, le contrôle du résultat est obligatoire.
        guard payload["resultCount"] != nil, payload["resultPhonesChecksum"] != nil else { throw ReputationDocumentError.resultMismatch }
        try database.checkAnnouncedResult(in: payload)
        return database
    }

    private func checkAnnouncedResult(in payload: [String: JSONValue]) throws {
        if let announced = payload["resultCount"] {
            guard case .integer(let count) = announced, count == Int64(entries.count) else { throw ReputationDocumentError.resultMismatch }
        }
        if let announced = payload["resultPhonesChecksum"] {
            guard let text = announced.stringValue, text.lowercased() == phonesChecksum() else { throw ReputationDocumentError.resultMismatch }
        }
    }

    private static func array(_ value: JSONValue?) -> [JSONValue] {
        if case .array(let items)? = value { items } else { [] }
    }

    // MARK: - Fichier local

    /// Contenu écrit sur disque : version, validité et liste triée, en JSON canonique.
    func fileRepresentation() -> Data {
        CanonicalJSON.canonicalData(.object([
            "version": .string(version),
            "expiresAt": .integer(Int64(expiresAt.timeIntervalSince1970)),
            "phonesChecksum": .string(phonesChecksum()),
            "phones": .array(sortedEntries.map(\.json)),
        ]))
    }

    /// Relit un fichier local. Refuse un fichier dont la somme de contrôle ne correspond plus à son contenu.
    init(fileData: Data) throws {
        guard let object = try? CanonicalJSON.parse(fileData).objectValue,
              let version = object["version"]?.stringValue,
              case .integer(let expiry)? = object["expiresAt"],
              let checksum = object["phonesChecksum"]?.stringValue,
              case .array(let values)? = object["phones"]
        else { throw ReputationDocumentError.malformed }
        var entries: [String: PhoneReputationEntry] = [:]
        entries.reserveCapacity(values.count)
        for value in values {
            guard let entry = PhoneReputationEntry(json: value) else { throw ReputationDocumentError.malformed }
            guard entries.updateValue(entry, forKey: entry.phoneNumber) == nil else { throw ReputationDocumentError.duplicateEntry }
        }
        self.version = version
        self.expiresAt = Date(timeIntervalSince1970: TimeInterval(expiry))
        self.entries = entries
        guard checksum == phonesChecksum() else { throw ReputationDocumentError.resultMismatch }
    }

    private init(version: String, expiresAt: Date, entries: [String: PhoneReputationEntry]) {
        self.version = version
        self.expiresAt = expiresAt
        self.entries = entries
    }
}
