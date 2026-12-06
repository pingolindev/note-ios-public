import XCTest
import PingolinNoteSDK
@testable import Note

/// Note vault key v2, the native reader: a read under this account's current vault key tries v2
/// right after it, in the crypto service and in the invitation finisher; a read under another
/// vault key never does.
final class VaultV2Tests: XCTestCase {
    private let v1 = Data(repeating: 1, count: 32)
    private let v2 = Data(repeating: 2, count: 32)
    private let other = Data(repeating: 3, count: 32)
    private let contentKey = Data(repeating: 7, count: 32)
    private let itemId = "c3d4e5f6-a7b8-4c9d-8e0f-1a2b3c4d5e6f"
    private let body = "{\"title\":\"t\"}"
    private var saved: (() -> (current: String?, v2: String?))!

    override func setUp() {
        super.setUp()
        saved = VaultV2.keys
        let (current, kept) = (v1.base64EncodedString(), v2.base64EncodedString())
        VaultV2.keys = { (current, kept) }
    }

    override func tearDown() {
        VaultV2.keys = saved
        super.tearDown()
    }

    /// A note whose content key is wrapped under `wrapKey`, or, with none, sealed under `sealKey` itself.
    private func item(wrappedUnder wrapKey: Data?, sealedUnder sealKey: Data? = nil) throws -> Item {
        let sealed = try encryptNoteWithContentKeyV2(plaintext: body, contentKey: sealKey ?? contentKey, itemId: itemId)
        let wrapped = try wrapKey.map { try wrapWithVault(contentKey: contentKey, vaultKey: $0) }
        return Item(id: itemId, userId: "5f2b8e2a-3c1d-4e5f-9a6b-7c8d9e0f1a2b", itemType: 1,
                    encryptedContent: sealed.ciphertextB64, contentNonce: sealed.nonceB64, version: 1,
                    createdAt: Date(), updatedAt: Date(), deleted: false, deletedAt: nil, circleId: nil,
                    contentSize: 0, notebookId: nil, wrappedContentKey: wrapped?.wrappedKeyB64,
                    wrappedContentKeyNonce: wrapped?.nonceB64, contentKeyGeneration: 1)
    }

    func testAKeyWrappedUnderV2OpensThroughTheCurrentVaultKey() throws {
        let note = try item(wrappedUnder: v2)
        XCTAssertEqual(try NoteCrypto.contentKey(for: note, vaultKeyBase64: v1.base64EncodedString()), Array(contentKey))
        XCTAssertEqual(String(data: try NoteCrypto.decrypt(note, vaultKeyBase64: v1.base64EncodedString()), encoding: .utf8), body)
        XCTAssertNotNil(NoteCrypto.unwrapRetiredContentKeyBase64(
            wrap: try XCTUnwrap(note.wrappedContentKey), nonce: try XCTUnwrap(note.wrappedContentKeyNonce),
            vaultKeyBase64: v1.base64EncodedString()))
    }

    func testAnItemSealedUnderV2ItselfOpens() throws {
        let sealedItem = try item(wrappedUnder: nil, sealedUnder: v2)
        XCTAssertEqual(String(data: try NoteCrypto.decrypt(sealedItem, vaultKeyBase64: v1.base64EncodedString()), encoding: .utf8), body)
    }

    func testAnotherVaultKeyNeverTriesV2() throws {
        let note = try item(wrappedUnder: v2)
        XCTAssertThrowsError(try NoteCrypto.contentKey(for: note, vaultKeyBase64: other.base64EncodedString()))
        XCTAssertNil(NoteCrypto.unwrapRetiredContentKeyBase64(
            wrap: try XCTUnwrap(note.wrappedContentKey), nonce: try XCTUnwrap(note.wrappedContentKeyNonce),
            vaultKeyBase64: other.base64EncodedString()))
        XCTAssertNil(VaultV2.forCurrent(other))
    }

    func testNothingKeptMeansNoV2() throws {
        let current = v1.base64EncodedString()
        VaultV2.keys = { (current, nil) }
        XCTAssertThrowsError(try NoteCrypto.contentKey(for: try item(wrappedUnder: v2), vaultKeyBase64: current))
        XCTAssertNil(VaultV2.forCurrent(v1))
    }

    func testTheFinisherTriesV2RightAfterTheVaultKey() async throws {
        let wrapped = try wrapWithVault(contentKey: contentKey, vaultKey: v2)
        var material = InvitationFinisher.Material(
            me: "5f2b8e2a-3c1d-4e5f-9a6b-7c8d9e0f1a2b", sharerPublicKeyHex: String(repeating: "a", count: 64),
            signingSeed: nil, vaultKey: v1)
        let without = await InvitationFinisher.contentKey(wrapped: wrapped.wrappedKeyB64, nonce: wrapped.nonceB64, material: material)
        XCTAssertNil(without)
        material.vaultKeyV2 = v2
        let opened = await InvitationFinisher.contentKey(wrapped: wrapped.wrappedKeyB64, nonce: wrapped.nonceB64, material: material)
        XCTAssertEqual(opened, contentKey)
    }

    func testTheFinishersMaterialReadsTheKeptV2() {
        let (current, kept, sharing) = (v1.base64EncodedString(), v2.base64EncodedString(), Data(repeating: 9, count: 32).base64EncodedString())
        let material = InvitationFinisher.material(me: "5f2b8e2a-3c1d-4e5f-9a6b-7c8d9e0f1a2b", keychain: { key in
            switch key {
            case .vaultKey: return .found(current)
            case .vaultKeyV2: return .found(kept)
            case .sharingPublicKey: return .found(sharing)
            default: return .notFound
            }
        }, previousVaultKeys: { [] })
        XCTAssertEqual(material?.vaultKeyV2, v2)
    }

    // ---- writes (VaultV2Writes) ----

    /// Writers on and a reading of the account reading v2; restored after.
    private func withV2Writes(_ body: () async throws -> Void) async rethrows {
        let saved = (VaultV2Writes.enabled, VaultV2Writes.fetchNoteReads)
        VaultV2Writes.forget()
        VaultV2Writes.enabled = { true }
        VaultV2Writes.fetchNoteReads = { 3 }
        defer {
            VaultV2Writes.enabled = saved.0
            VaultV2Writes.fetchNoteReads = saved.1
            VaultV2Writes.forget()
        }
        try await body()
    }

    func testAWriteGoesUnderV2OnlyForTheCurrentKeyWithWritersOnAndTheAccountReadingV2() async {
        await withV2Writes {
            // No reading yet: the key given, and one is asked for.
            XCTAssertEqual(VaultV2.forWrite(v1), v1)
            await VaultV2Writes.settle()
            XCTAssertEqual(VaultV2.forWrite(v1), v2)
            // A previous identity's key never moves.
            XCTAssertEqual(VaultV2.forWrite(other), other)
            // Writers off: the key given.
            VaultV2Writes.enabled = { false }
            XCTAssertEqual(VaultV2.forWrite(v1), v1)
        }
    }

    func testNewWrapsAndTheListGoUnderV2OnceTheAccountReadsIt() async throws {
        try await withV2Writes {
            VaultV2Writes.learned(3)
            let current = v1.base64EncodedString()
            for wrapped in [try NoteCrypto.encryptWithWrappedKey(plaintext: body, vaultKeyBase64: current),
                            try NoteCrypto.encryptWithWrappedKey(plaintext: body, vaultKeyBase64: current, itemId: itemId)] {
                XCTAssertNotNil(unwrapWithVault(wrappedKeyB64: wrapped.wrappedContentKey, nonceB64: wrapped.wrappedContentKeyNonce, vaultKey: v2))
                XCTAssertNil(unwrapWithVault(wrappedKeyB64: wrapped.wrappedContentKey, nonceB64: wrapped.wrappedContentKeyNonce, vaultKey: v1))
            }
            let list = try NoteCrypto.encrypt(plaintext: body, vaultKeyBase64: current)
            XCTAssertEqual(decryptNoteWithContentKey(nonceB64: list.nonce, ciphertextB64: list.ciphertext, contentKey: v2), body)
            XCTAssertNil(decryptNoteWithContentKey(nonceB64: list.nonce, ciphertextB64: list.ciphertext, contentKey: v1))
        }
    }

    func testWithoutAReadingNewWrapsStayUnderV1() async throws {
        try await withV2Writes {
            VaultV2Writes.fetchNoteReads = { nil }
            let wrapped = try NoteCrypto.encryptWithWrappedKey(plaintext: body, vaultKeyBase64: v1.base64EncodedString())
            XCTAssertNotNil(unwrapWithVault(wrappedKeyB64: wrapped.wrappedContentKey, nonceB64: wrapped.wrappedContentKeyNonce, vaultKey: v1))
            await VaultV2Writes.settle()
        }
    }
}

