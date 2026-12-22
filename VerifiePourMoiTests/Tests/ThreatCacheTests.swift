import CryptoKit
import Foundation
import Testing
@testable import VerifiePourMoi

private final class ThreatMemoryStorage: RulesStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?

    func load() -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return data
    }

    func save(_ data: Data) {
        lock.lock()
        defer { lock.unlock() }
        self.data = data
    }
}

struct ThreatCacheTests {
    private func document(key: Curve25519.Signing.PrivateKey, domain: String = "fraud.example", version: String = "2026.12.1") throws -> Data {
        let now = Int64(Date().timeIntervalSince1970)
        let hash = Hashing.sha256Hex(domain)
        let payload: JSONValue = .object([
            "version": .string(version),
            "generatedAt": .integer(now),
            "expiresAt": .integer(now + 3_600),
            "domains": .array([.object([
                "hash": .string(hash), "threatType": .string("phishing"),
                "confidence": .integer(95), "lastSeenAt": .string("2026-12-21T12:00:00.000Z")
            ])]),
            "phones": .array([])
        ])
        let canonical = CanonicalJSON.canonicalData(payload)
        let signature = try key.signature(for: canonical).base64EncodedString()
        return CanonicalJSON.canonicalData(.object([
            "apiVersion": .string("1"), "version": .string(version),
            "checksum": .string(Hashing.sha256Hex(canonical)),
            "signature": .string(signature), "payload": payload,
            "publishedAt": .string("2026-12-21T12:00:00.000Z")
        ]))
    }

    @Test func verifiedSnapshotSurvivesOfflineReload() async throws {
        let key = Curve25519.Signing.PrivateKey()
        let storage = ThreatMemoryStorage()
        let cache = ThreatCacheService(publicKey: key.publicKey, storage: storage)
        let data = try document(key: key)
        #expect(try await cache.install(data) == "2026.12.1")
        let reloaded = ThreatCacheService(publicKey: key.publicKey, storage: storage)
        await reloaded.loadStored()
        #expect(await reloaded.currentVersion() == "2026.12.1")
        #expect(storage.load() == data)
    }

    @Test func corruptSignatureDoesNotReplaceGoodSnapshot() async throws {
        let key = Curve25519.Signing.PrivateKey()
        let storage = ThreatMemoryStorage()
        let cache = ThreatCacheService(publicKey: key.publicKey, storage: storage)
        let good = try document(key: key)
        _ = try await cache.install(good)
        let wrongKey = Curve25519.Signing.PrivateKey()
        let bad = try document(key: wrongKey, version: "2026.12.2")
        #expect(throws: SignatureError.self) { try ThreatSnapshotDecoder.decode(bad, publicKey: key.publicKey) }
        #expect(await cache.currentVersion() == "2026.12.1")
        #expect(storage.load() == good)
    }
}
