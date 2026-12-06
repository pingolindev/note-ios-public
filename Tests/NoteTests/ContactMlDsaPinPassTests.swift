import XCTest
import PingolinNoteSDK
@testable import Note

/// Post-quantum signatures on Note iOS: SenderKeyPinStore pins a contact's ML-DSA key only
/// beside a matching pin and only when the statement verifies with the pinned signing key, never
/// replaces it, and keeps one key or none across two records; the pass asks with include_mldsa
/// only about pinned contacts without one, each at most hourly, and takes an answer only for the
/// account asked about under that address.
final class ContactMlDsaPinPassTests: XCTestCase {
    private let me = "00000000-0000-4000-8000-00000000000e"
    private let bob = "11111111-2222-4333-8444-555555555555"
    private let carol = "ca501ca5-0000-4000-8000-00000000ca51"
    private let eve = "e7e7e7e7-0000-4000-8000-0000000000e7"
    private let signA = String(repeating: "a", count: 64)
    private let shareA = String(repeating: "b", count: 64)
    private let mldsaA = String(repeating: "e", count: 3904)
    private let mldsaB = String(repeating: "f", count: 3904)
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        suite = "mldsa-pins-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    func testAnMlDsaKeyIsPinnedOnlyBesideAMatchingPinAndNeverReplaced() throws {
        let store = SenderKeyPinStore(defaults: defaults)
        store.switchUser(me)
        XCTAssertThrowsError(try store.pinMldsa(ownerId: bob, signingPubHex: signA, sharingPubHex: shareA, mldsaPubHex: mldsaA) { _ in true })
        try store.pin(ownerId: bob, signingPubHex: signA, sharingPubHex: shareA)
        var verifiedUnder: String?
        XCTAssertEqual(try store.pinMldsa(ownerId: bob, signingPubHex: signA, sharingPubHex: shareA, mldsaPubHex: mldsaA) { verifiedUnder = $0; return true }, .newPinning)
        XCTAssertEqual(verifiedUnder, signA)
        XCTAssertEqual(try store.pinMldsa(ownerId: bob, signingPubHex: signA.uppercased(), sharingPubHex: shareA, mldsaPubHex: mldsaA.uppercased()) { _ in true }, .matched)
        XCTAssertEqual(try store.pinMldsa(ownerId: bob, signingPubHex: signA, sharingPubHex: shareA, mldsaPubHex: mldsaB) { _ in true }, .changed)
        XCTAssertEqual(try store.pinnedMldsa(bob), mldsaA)
        XCTAssertThrowsError(try store.pinMldsa(ownerId: carol, signingPubHex: signA, sharingPubHex: shareA, mldsaPubHex: mldsaA) { _ in true })
        try store.pin(ownerId: carol, signingPubHex: signA, sharingPubHex: shareA)
        XCTAssertThrowsError(try store.pinMldsa(ownerId: carol, signingPubHex: signA, sharingPubHex: shareA, mldsaPubHex: mldsaA) { _ in false })
        XCTAssertThrowsError(try store.pinMldsa(ownerId: carol, signingPubHex: String(repeating: "c", count: 64), sharingPubHex: shareA, mldsaPubHex: mldsaA) { _ in true })
        XCTAssertNil(try store.pinnedMldsa(carol))
        // Written down, and read back by another store over the same defaults.
        let again = SenderKeyPinStore(defaults: defaults)
        again.switchUser(me)
        XCTAssertEqual(try again.pinnedMldsa(bob), mldsaA)
        // An approved key change drops it.
        try store.approve(ownerId: bob, newSigningPubHex: String(repeating: "c", count: 64), newSharingPubHex: shareA)
        XCTAssertNil(try store.pinnedMldsa(bob))
    }

    func testTwoRecordsOfOneContactKeepOneMlDsaKeyOrNone() {
        func rec(_ mldsa: String?) -> SenderKeyPinStore.PinRecord {
            SenderKeyPinStore.PinRecord(signingPubHex: signA, sharingPubHex: shareA, pinnedAt: 5, mldsaPubHex: mldsa)
        }
        func folded(_ a: String?, _ b: String?) -> String? {
            SenderKeyPinStore.fold([[bob: rec(a)], [bob.uppercased(): rec(b)]]).pins[bob]?.mldsaPubHex
        }
        XCTAssertEqual(folded(mldsaA, nil), mldsaA)
        XCTAssertEqual(folded(nil, mldsaA.uppercased()), mldsaA)
        XCTAssertNil(folded(mldsaA, mldsaB))
        XCTAssertNil(folded("ee", nil))
    }

    private func entry(_ userId: String, _ email: String) throws -> PublicKeyLookupEntry {
        let json: [String: Any] = [
            "email": email, "user_id": userId, "sharing_public_key": shareA, "signing_public_key": signA,
            "kem_public_key": "cc", "mldsa_public_key": mldsaA, "pq_keys_signature": "ee", "pq_keys_mldsa_signature": "ff",
        ]
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase  // as APIService decodes
        return try decoder.decode(PublicKeyLookupEntry.self, from: JSONSerialization.data(withJSONObject: json))
    }

    func testThePassAsksAboutPinnedContactsWithoutAKeyAndTakesOnlyTheAccountAskedAbout() async throws {
        var lookups: [[String]] = []
        var pinCalls: [String] = []
        var clock = Date(timeIntervalSince1970: 1_000_000)
        let entries = [try entry(bob, "bob@x.test"), try entry(carol, "carol@x.test"), try entry(eve, "mallory@x.test")]
        var withKey: Set<String> = []
        let pass = ContactMlDsaPinPass(
            lookup: { emails in lookups.append(emails); return entries },
            pinned: { id in SenderKeyPinStore.PinRecord(signingPubHex: self.signA, sharingPubHex: self.shareA, pinnedAt: 1, mldsaPubHex: withKey.contains(id) ? self.mldsaA : nil) },
            pin: { id, _, _, _, _, _, _, _ in pinCalls.append(id); return .newPinning },
            now: { clock })
        let contacts = [ContactMlDsaPinPass.Contact(userId: bob, email: "bob@x.test"),
                        .init(userId: carol.uppercased(), email: "carol@x.test"), .init(userId: eve, email: "eve@x.test")]
        let outcome = await pass.run(contacts: contacts)
        XCTAssertEqual(outcome.asked, [bob, carol, eve])
        XCTAssertEqual(outcome.pinned, [bob, carol], "Eve's answer names another address")
        XCTAssertEqual(lookups, [["bob@x.test", "carol@x.test", "eve@x.test"]])
        // Within the hour nothing is asked again; a contact with a key is never asked about.
        withKey = [bob]
        let soon = await pass.run(contacts: contacts)
        XCTAssertEqual(soon.asked, [])
        clock = clock.addingTimeInterval(ContactMlDsaPinPass.askInterval)
        let later = await pass.run(contacts: contacts)
        XCTAssertEqual(later.asked, [carol, eve])
        XCTAssertEqual(pinCalls, [bob, carol, carol])
    }
}
