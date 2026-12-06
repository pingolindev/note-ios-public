import XCTest
@testable import Note

/// The per-item ML-DSA anchor for Note's shares: nothing required until a verified half, then
/// from its generation on; it only goes down; each account its own; unbound, nothing kept.
final class SharePairsAnchorStoreTests: XCTestCase {
    private let me = "00000000-0000-4000-8000-00000000000e"
    private let other = "00000000-0000-4000-8000-00000000000f"
    private let item = "1a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d"
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: "share-pairs-anchor-tests")
        defaults.removePersistentDomain(forName: "share-pairs-anchor-tests")
    }

    func testNothingIsRequiredUntilAHalfIsSeenThenFromThatGenerationOn() {
        let store = SharePairsAnchorStore(defaults: defaults)
        store.switchUser(me)
        XCTAssertFalse(store.halfRequired(item, 9))
        store.noteVerifiedHalf(item.uppercased(), 3)
        XCTAssertFalse(store.halfRequired(item, 2))
        XCTAssertTrue(store.halfRequired(item, 3))
        let again = SharePairsAnchorStore(defaults: defaults)
        again.switchUser(me)
        XCTAssertTrue(again.halfRequired(item, 4), "kept across launches")
    }

    func testTheAnchorOnlyGoesDown() {
        let store = SharePairsAnchorStore(defaults: defaults)
        store.switchUser(me)
        store.noteVerifiedHalf(item, 3)
        store.noteVerifiedHalf(item, 7)
        XCTAssertTrue(store.halfRequired(item, 3))
        store.noteVerifiedHalf(item, 1)
        XCTAssertTrue(store.halfRequired(item, 1))
        XCTAssertFalse(store.halfRequired(item, 0))
    }

    func testEachAccountItsOwnAndUnboundNothingIsKeptOrRequired() {
        let store = SharePairsAnchorStore(defaults: defaults)
        store.switchUser(me)
        store.noteVerifiedHalf(item, 2)
        store.switchUser(other)
        XCTAssertFalse(store.halfRequired(item, 5))
        store.reset()
        store.noteVerifiedHalf(item, 0)
        XCTAssertFalse(store.halfRequired(item, 5))
        store.switchUser(me)
        XCTAssertTrue(store.halfRequired(item, 2), "a sign-out keeps it")
    }
}
