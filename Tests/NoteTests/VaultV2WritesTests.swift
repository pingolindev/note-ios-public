// Copyright (c) 2026 Pingolin LLC
//
// This file is part of Pingolin Note.
//
// Pingolin Note is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// Pingolin Note is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with Pingolin Note. If not, see <https://www.gnu.org/licenses/>.

import XCTest
@testable import Note

/// Note vault key v2 writes (post-quantum): native writes go under v2 only with writers on
/// and a reading, under ten minutes old, of the account reading v2 (`pq_reads.note` bit 2),
/// as Note web decides (ui lib/vaultWriter.ts).
final class VaultV2WritesTests: XCTestCase {
    /// What the stand-ins read and count, behind a lock: the fetch runs on another thread.
    private final class Box: @unchecked Sendable {
        let lock = NSLock()
        var clock = Date(timeIntervalSince1970: 1_000_000)
        var asked = 0
        var answer: Int? = 3
        func ask() -> Int? { lock.lock(); defer { lock.unlock() }; asked += 1; return answer }
        func count() -> Int { lock.lock(); defer { lock.unlock() }; return asked }
        func time() -> Date { lock.lock(); defer { lock.unlock() }; return clock }
        func set(answer: Int?) { lock.lock(); self.answer = answer; lock.unlock() }
        func pass(_ seconds: TimeInterval) { lock.lock(); clock += seconds; lock.unlock() }
    }

    /// Holds a fetch until released.
    private actor Gate {
        private var open = false
        private var waiting: [CheckedContinuation<Void, Never>] = []
        func wait() async {
            if open { return }
            await withCheckedContinuation { waiting.append($0) }
        }
        func release() {
            open = true
            waiting.forEach { $0.resume() }
            waiting.removeAll()
        }
    }

    private var box: Box!
    private var savedEnabled: (() -> Bool)!
    private var savedFetch: (() async -> Int?)!
    private var savedNow: (() -> Date)!

    override func setUp() {
        super.setUp()
        savedEnabled = VaultV2Writes.enabled
        savedFetch = VaultV2Writes.fetchNoteReads
        savedNow = VaultV2Writes.now
        let box = Box()
        self.box = box
        VaultV2Writes.forget()
        VaultV2Writes.enabled = { true }
        VaultV2Writes.now = { box.time() }
        VaultV2Writes.fetchNoteReads = { box.ask() }
    }

    override func tearDown() {
        VaultV2Writes.enabled = savedEnabled
        VaultV2Writes.fetchNoteReads = savedFetch
        VaultV2Writes.now = savedNow
        VaultV2Writes.forget()
        super.tearDown()
    }

    func testWithWritersOffNothingIsAskedAndWritesStayUnderV1() async {
        VaultV2Writes.enabled = { false }
        XCTAssertFalse(VaultV2Writes.allowed())
        await VaultV2Writes.settle()
        XCTAssertEqual(box.count(), 0)
    }

    func testWithNoReadingTheWriteStaysUnderV1AndOneReadingIsAskedForThenV2() async {
        let gate = Gate()
        let box = self.box!
        VaultV2Writes.fetchNoteReads = { await gate.wait(); return box.ask() }
        XCTAssertFalse(VaultV2Writes.allowed())
        XCTAssertFalse(VaultV2Writes.allowed())
        await gate.release()
        await VaultV2Writes.settle()
        XCTAssertEqual(box.count(), 1)
        XCTAssertTrue(VaultV2Writes.allowed())
        XCTAssertEqual(box.count(), 1)
    }

    func testAnAccountWithASessionThatDoesNotReadV2StaysAtV1() async {
        box.set(answer: 1)
        _ = VaultV2Writes.allowed()
        await VaultV2Writes.settle()
        XCTAssertFalse(VaultV2Writes.allowed())
        XCTAssertEqual(box.count(), 1)
    }

    func testAReadingTenMinutesOldIsAskedForAgainAndTheWriteIsUnderV1Meanwhile() async {
        _ = VaultV2Writes.allowed()
        await VaultV2Writes.settle()
        XCTAssertTrue(VaultV2Writes.allowed())

        box.pass(VaultV2Writes.freshFor)
        box.set(answer: 1)
        XCTAssertFalse(VaultV2Writes.allowed())
        await VaultV2Writes.settle()
        XCTAssertEqual(box.count(), 2)
        XCTAssertFalse(VaultV2Writes.allowed())
    }

    func testAnAnswerAskedForBeforeASignOutIsDropped() async {
        let gate = Gate()
        let box = self.box!
        VaultV2Writes.fetchNoteReads = { await gate.wait(); return box.ask() }
        _ = VaultV2Writes.allowed()
        VaultV2Writes.forget()
        await gate.release()
        await VaultV2Writes.settle()
        XCTAssertEqual(box.count(), 1)

        XCTAssertFalse(VaultV2Writes.allowed())
        await VaultV2Writes.settle()
        XCTAssertEqual(box.count(), 2)
        XCTAssertTrue(VaultV2Writes.allowed())
    }

    func testAReplyAlreadyHeldCountsAsAReading() {
        VaultV2Writes.learned(3)
        XCTAssertTrue(VaultV2Writes.allowed())
        VaultV2Writes.learned(nil)
        XCTAssertTrue(VaultV2Writes.allowed())
        VaultV2Writes.learned(1)
        XCTAssertFalse(VaultV2Writes.allowed())
        XCTAssertEqual(box.count(), 0)
    }

    func testNoAnswerKeepsTheWriteUnderV1AndTheNextWriteAsksAgain() async {
        box.set(answer: nil)
        _ = VaultV2Writes.allowed()
        await VaultV2Writes.settle()
        XCTAssertFalse(VaultV2Writes.allowed())
        await VaultV2Writes.settle()
        XCTAssertEqual(box.count(), 2)
    }

    func testTheMeReplyCarriesTheAccountsReadsAndOneFromAnOlderServerNone() throws {
        let decoder = JSONDecoder()
        // APIService's key strategy: it is what maps `pq_reads`.
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let me = try decoder.decode(MeResponse.self, from: Data(
            #"{"id":"5f2b8e2a-3c1d-4e5f-9a6b-7c8d9e0f1a2b","email":"a@example.com","pq_reads":{"track":1,"note":3}}"#.utf8))
        XCTAssertEqual(me.pqReads?.note, 3)
        XCTAssertEqual(me.pqReads?.track, 1)
        let older = try decoder.decode(MeResponse.self, from: Data(
            #"{"id":"5f2b8e2a-3c1d-4e5f-9a6b-7c8d9e0f1a2b","email":"a@example.com"}"#.utf8))
        XCTAssertNil(older.pqReads)
    }
}

