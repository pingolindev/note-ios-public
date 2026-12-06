import XCTest
import PingolinNoteSDK
@testable import Note

/// Post-quantum writers: a finished share carries a seal beside the classical box as
/// `pq_wrapped_key` / `pq_wrap_signature`, left out without one, and writers are on for the
/// development servers only.
final class PqShareSealWriterTests: XCTestCase {
    private let row = InvitationFinisher.UnfinishedShare(
        shareId: "s1", itemId: "i1", recipientEmail: "zoe@example.test", permission: "edit")

    func testASealGoesBesideTheBoxAndIsLeftOutWithoutOne() {
        let seal = NoteShareSeal(pqWrappedKeyB64: "c2VhbA==", pqWrapSignatureHex: "ab")
        let sealed = InvitationFinisher.finishBody(row: row, wrappedKey: "box", signature: "sig",
                                                   sharerPublicKeyHex: "aa", generation: 3, pqSeal: seal,
                                                   pqHalf: String(repeating: "ee", count: 3309))
        XCTAssertEqual(sealed["pq_wrapped_key"] as? String, "c2VhbA==")
        XCTAssertEqual(sealed["pq_wrap_signature"] as? String, "ab")
        let plain = InvitationFinisher.finishBody(row: row, wrappedKey: "box", signature: "sig",
                                                  sharerPublicKeyHex: "aa", generation: 3)
        XCTAssertNil(plain["pq_wrapped_key"])
        XCTAssertNil(plain["pq_wrap_signature"])
    }

    /// The seal signature's ML-DSA half goes beside the seal as `pq_wrap_signature_mldsa`, and
    /// never without the seal.
    func testTheSealsMlDsaHalfGoesWithTheSealOnly() {
        let seal = NoteShareSeal(pqWrappedKeyB64: "c2VhbA==", pqWrapSignatureHex: "ab")
        let half = String(repeating: "ee", count: 3309)
        let paired = InvitationFinisher.finishBody(row: row, wrappedKey: "box", signature: "sig",
                                                   sharerPublicKeyHex: "aa", generation: 3, pqSeal: seal, pqHalf: half)
        XCTAssertEqual(paired["pq_wrap_signature_mldsa"] as? String, half)
        let alone = InvitationFinisher.finishBody(row: row, wrappedKey: "box", signature: "sig",
                                                  sharerPublicKeyHex: "aa", generation: 3, pqHalf: half)
        XCTAssertNil(alone["pq_wrap_signature_mldsa"], "no seal: no half")
        // A seal without its half is not sent at all (the notification extension holds
        // no root): the box goes alone.
        let noHalf = InvitationFinisher.finishBody(row: row, wrappedKey: "box", signature: "sig",
                                                   sharerPublicKeyHex: "aa", generation: 3, pqSeal: seal)
        XCTAssertNil(noHalf["pq_wrapped_key"])
        XCTAssertNil(noHalf["pq_wrap_signature"])
        XCTAssertNil(noHalf["pq_wrap_signature_mldsa"])
        XCTAssertEqual(noHalf["wrapped_key"] as? String, "box")
    }

    /// What this session reports, bit 32 included where shares are sealed.
    func testTheReadinessReportedCarriesBit32WhereSharesAreSealed() {
        XCTAssertEqual(AuthManager.pqReadsToReport(holdsRoot: true, writersOn: true), 1 | 2 | 16 | 32)
        XCTAssertEqual(AuthManager.pqReadsToReport(holdsRoot: true, writersOn: false), 19)
        XCTAssertEqual(AuthManager.pqReadsToReport(holdsRoot: false, writersOn: true), 0)
    }

    func testWritersAreOnForTheDevelopmentServersOnly() {
        XCTAssertTrue(InvitationFinisher.pqSealWritersEnabled(apiBase: "https://api-note.pingolindev.com"))
        XCTAssertFalse(InvitationFinisher.pqSealWritersEnabled(apiBase: "https://api-note.pingolin.com"))
        XCTAssertFalse(InvitationFinisher.pqSealWritersEnabled(apiBase: "https://evil-pingolindev.com.example"))
    }

    /// The ML-DSA key's publication goes out under the names auth reads
    /// (PUT /api/v1/auth/mldsa-key), as the API's snake_case encoder writes it.
    func testTheMlDsaKeyPublicationGoesOutUnderAuthsNames() throws {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase  // as APIService encodes
        let body = MldsaKeyRequest(mldsaPublicKey: "k", pqKeysSignature: "e", pqKeysMldsaSignature: "m")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(body)) as? [String: String])
        XCTAssertEqual(json, ["mldsa_public_key": "k", "pq_keys_signature": "e", "pq_keys_mldsa_signature": "m"])
    }
}
