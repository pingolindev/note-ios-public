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

import UniformTypeIdentifiers
import XCTest
@testable import Note

/// Files shared into the app through the share extension, kept until the page
/// has them (SharedInFiles; Android's SharedInStore.kt keeps the same rules),
/// and what lets the extension show up for them (its activation rule).
final class SharedInFilesTests: XCTestCase {
    private var root: URL!
    private var source: URL!

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("SharedInFilesTests-\(UUID().uuidString)")
        root = base.appendingPathComponent("shared-in", isDirectory: true)
        source = base.appendingPathComponent("src", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }

    private func bytes(_ n: Int, seed: Int = 3) -> Data {
        Data((0..<n).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ seed) })
    }

    private func file(_ name: String, _ data: Data) throws -> URL {
        let url = source.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    func testWhatWasSharedIsKeptListedAndReadBackInPartsByteForByte() throws {
        let video = bytes(2 * SharedInFiles.partBytes + 12345)
        let photo = bytes(1000, seed: 9)
        let batch = try XCTUnwrap(SharedInFiles.Batch(root: root))
        XCTAssertTrue(SharedInFiles.isBatch(batch.id))
        batch.add(name: "clip.mov", type: "video/quicktime", from: try file("v", video))
        batch.add(name: "photo.heic", type: "image/heic", from: try file("p", photo))
        XCTAssertTrue(batch.finish())
        let list = try XCTUnwrap(SharedInFiles.list(batch.id, root: root))
        XCTAssertEqual(list.map(\.name), ["clip.mov", "photo.heic"])
        XCTAssertEqual(list.map(\.size), [Int64(video.count), 1000])
        let back = (0..<3).map { SharedInFiles.part(batch.id, file: 0, index: $0, root: root)! }.reduce(Data(), +)
        XCTAssertEqual(back, video)
        XCTAssertNil(SharedInFiles.part(batch.id, file: 0, index: 3, root: root), "no part past the end")
        XCTAssertEqual(SharedInFiles.part(batch.id, file: 1, index: 0, root: root), photo)
        XCTAssertNil(SharedInFiles.part(batch.id, file: 2, index: 0, root: root))
    }

    func testAFileItCannotKeepIsListedWithWhy() throws {
        let batch = try XCTUnwrap(SharedInFiles.Batch(root: root, maxFileBytes: 100, maxTotalBytes: 250, maxFiles: 6))
        batch.add(name: "big.mov", type: "video/quicktime", from: try file("big", bytes(101)))
        batch.add(name: "a.jpg", type: "image/jpeg", from: try file("a", bytes(100)))
        batch.add(name: "gone.pdf", type: "application/pdf", from: nil)
        batch.add(name: "b.jpg", type: "image/jpeg", from: try file("b", bytes(100)))
        batch.add(name: "c.jpg", type: "image/jpeg", from: try file("c", bytes(60)))
        batch.add(name: "d.jpg", type: "image/jpeg", from: try file("d", bytes(10, seed: 5)))
        batch.add(name: "e.jpg", type: "image/jpeg", from: try file("e", bytes(10)))
        XCTAssertTrue(batch.finish())
        let list = try XCTUnwrap(SharedInFiles.list(batch.id, root: root))
        XCTAssertEqual(list.map(\.skipped), ["too-large", nil, "unreadable", nil, "too-many", nil, "too-many"])
        XCTAssertNil(SharedInFiles.part(batch.id, file: 0, index: 0, root: root))
        XCTAssertEqual(SharedInFiles.part(batch.id, file: 5, index: 0, root: root), bytes(10, seed: 5))
        let onDisk = Set(try FileManager.default.contentsOfDirectory(atPath: batch.folder.path))
        XCTAssertEqual(onDisk, ["1", "3", "5", "manifest.json"])
    }

    func testAnIdTheStoreDidNotMakeReachesNothing() throws {
        let batch = try XCTUnwrap(SharedInFiles.Batch(root: root))
        batch.add(name: "a", type: "x/y", from: try file("a", bytes(10)))
        XCTAssertTrue(batch.finish())
        let secret = root.deletingLastPathComponent().appendingPathComponent("secret")
        try Data("private".utf8).write(to: secret)
        for bad in ["../secret", "..", "", batch.id.uppercased(), "\(batch.id)/..", "\(batch.id)/0"] {
            XCTAssertNil(SharedInFiles.list(bad, root: root), bad)
            XCTAssertNil(SharedInFiles.part(bad, file: 0, index: 0, root: root), bad)
            SharedInFiles.done(bad, root: root)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: secret.path))
        XCTAssertNotNil(SharedInFiles.list(batch.id, root: root))
        SharedInFiles.done(batch.id, root: root)
        XCTAssertNil(SharedInFiles.list(batch.id, root: root), "once the page has the files, the copy goes")
    }

    func testABatchNobodyOpenedGoesAfterTheLimit() throws {
        let old = try XCTUnwrap(SharedInFiles.Batch(root: root))
        XCTAssertTrue(old.finish())
        let fresh = try XCTUnwrap(SharedInFiles.Batch(root: root))
        XCTAssertTrue(fresh.finish())
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-SharedInFiles.maxAge - 60)],
                                              ofItemAtPath: old.folder.path)
        SharedInFiles.clearStale(root: root)
        XCTAssertNil(SharedInFiles.list(old.id, root: root))
        XCTAssertNotNil(SharedInFiles.list(fresh.id, root: root))
    }

    func testSharesWaitForTheAppInOrderAndExpire() throws {
        let a = try XCTUnwrap(SharedInFiles.Batch(root: root))
        XCTAssertTrue(a.finish())
        let b = try XCTUnwrap(SharedInFiles.Batch(root: root))
        XCTAssertTrue(b.finish())
        let now = Date()
        SharedInFiles.addPending(.init(batch: a.id, title: "Trip", body: "", createdAt: now.addingTimeInterval(-SharedInFiles.maxAge - 1)), root: root)
        SharedInFiles.addPending(.init(batch: b.id, title: "Receipts", body: "March", createdAt: now), root: root)
        XCTAssertEqual(SharedInFiles.peekPending(root: root, now: now)?.batch, b.id, "an expired share is dropped")
        XCTAssertNil(SharedInFiles.list(a.id, root: root), "with its files")
        SharedInFiles.removePending(batch: b.id, root: root)
        XCTAssertNil(SharedInFiles.peekPending(root: root, now: now))
    }

    /// A share stays queued until the page has its files: one offered to a page
    /// that could not take it (the account site asking for the password after a
    /// fresh sign-in) is offered again rather than lost.
    func testAShareStaysQueuedUntilThePageHasItsFiles() throws {
        let a = try XCTUnwrap(SharedInFiles.Batch(root: root))
        XCTAssertTrue(a.finish())
        let b = try XCTUnwrap(SharedInFiles.Batch(root: root))
        XCTAssertTrue(b.finish())
        let now = Date()
        SharedInFiles.addPending(.init(batch: a.id, title: "First", body: "", createdAt: now), root: root)
        SharedInFiles.addPending(.init(batch: b.id, title: "Second", body: "", createdAt: now), root: root)
        XCTAssertEqual(SharedInFiles.peekPending(root: root, now: now)?.batch, a.id)
        XCTAssertEqual(SharedInFiles.peekPending(root: root, now: now)?.batch, a.id, "looking takes nothing")
        SharedInFiles.removePending(batch: a.id, root: root)
        XCTAssertEqual(SharedInFiles.peekPending(root: root, now: now)?.batch, b.id, "the next one after the page has the first")
        SharedInFiles.removePending(batch: a.id, root: root)
        XCTAssertEqual(SharedInFiles.peekPending(root: root, now: now)?.batch, b.id, "removing one gone already changes nothing")
    }

    func testTheShellOffersAShareOnceToALoadedNotePage() {
        XCTAssertTrue(WebShellModel.shouldOffer("b1", offered: nil, pageReady: true, onNotePage: true))
        XCTAssertFalse(WebShellModel.shouldOffer("b1", offered: "b1", pageReady: true, onNotePage: true), "not twice to one page")
        XCTAssertTrue(WebShellModel.shouldOffer("b2", offered: "b1", pageReady: true, onNotePage: true), "the next share")
        XCTAssertFalse(WebShellModel.shouldOffer("b1", offered: nil, pageReady: false, onNotePage: true), "not while loading")
        XCTAssertFalse(WebShellModel.shouldOffer("b1", offered: nil, pageReady: true, onNotePage: false), "not to the account site")
    }

    func testAShareOfferedBeforeThePageHasItsHookIsOfferedAgainForTenSeconds() {
        XCTAssertEqual(WebShellModel.offerRetryDelay(after: 0), 0.25)
        XCTAssertEqual(WebShellModel.offerRetryDelay(after: 39), 0.25)
        XCTAssertNil(WebShellModel.offerRetryDelay(after: 40), "then it waits for the next load or foreground")
        let total = (0..<100).compactMap { WebShellModel.offerRetryDelay(after: $0) }.reduce(0, +)
        XCTAssertEqual(total, 10, accuracy: 0.001)
    }

    func testNamesAndTypes() {
        XCTAssertEqual(SharedInFiles.cleanName("../../a/b.jpg", 0), "b.jpg")
        XCTAssertEqual(SharedInFiles.cleanName("x\\c.pdf", 0), "c.pdf")
        XCTAssertEqual(SharedInFiles.cleanName(nil, 2), "file 3")
        XCTAssertEqual(SharedInFiles.cleanName(String(repeating: "a", count: 300), 0).count, 200)
        XCTAssertEqual(SharedInFiles.cleanType("image/heic"), "image/heic")
        XCTAssertEqual(SharedInFiles.cleanType("not a type"), "application/octet-stream")
        XCTAssertEqual(SharedInFiles.cleanType(nil), "application/octet-stream")
        XCTAssertEqual(SharedInFiles.fileName("IMG_0001", .heic), "IMG_0001.heic")
        XCTAssertEqual(SharedInFiles.fileName("Report.pdf", .pdf), "Report.pdf")
        XCTAssertEqual(SharedInFiles.fileName(nil, .jpeg), "shared.jpeg")
    }

    private func provider(_ types: [String]) -> NSItemProvider {
        let p = NSItemProvider()
        for t in types {
            p.registerDataRepresentation(forTypeIdentifier: t, visibility: .all) { done in
                done(Data(), nil)
                return nil
            }
        }
        return p
    }

    func testPhotosVideosAndPdfsAreKeptAsFilesAndNothingElse() {
        XCTAssertEqual(SharedInFiles.fileType(of: provider(["public.heic"])), .heic)
        XCTAssertEqual(SharedInFiles.fileType(of: provider(["com.apple.quicktime-movie"])), .quickTimeMovie)
        XCTAssertEqual(SharedInFiles.fileType(of: provider(["public.url", "com.adobe.pdf"])), .pdf)
        XCTAssertNil(SharedInFiles.fileType(of: provider(["public.url"])))
        XCTAssertNil(SharedInFiles.fileType(of: provider(["public.plain-text"])))
        XCTAssertNil(SharedInFiles.fileType(of: provider(["public.zip-archive"])))
    }

    /// The extension's activation rule, read from its Info.plist and run as
    /// the system runs it: Note is offered for words, links, photos, videos
    /// and PDFs, and not for other files.
    func testTheShareSheetOffersNoteForWhatItCanTake() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("NoteShareExt/Info.plist"))
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let attributes = try XCTUnwrap((plist["NSExtension"] as? [String: Any])?["NSExtensionAttributes"] as? [String: Any])
        let rule = try XCTUnwrap(attributes["NSExtensionActivationRule"] as? String)
        let predicate = NSPredicate(format: rule)
        func offered(_ types: [[String]]) -> Bool {
            let items = types.map { t -> NSExtensionItem in
                let item = NSExtensionItem()
                item.attachments = [provider(t)]
                return item
            }
            return predicate.evaluate(with: ["extensionItems": items])
        }
        XCTAssertTrue(offered([["public.plain-text"]]))
        XCTAssertTrue(offered([["public.url"]]))
        XCTAssertTrue(offered([["public.jpeg"]]))
        XCTAssertTrue(offered([["public.heic"], ["public.heic"]]))
        XCTAssertTrue(offered([["com.apple.quicktime-movie"]]))
        XCTAssertTrue(offered([["com.adobe.pdf"]]))
        XCTAssertFalse(offered([["public.zip-archive"]]))
        XCTAssertFalse(offered([["org.openxmlformats.wordprocessingml.document"]]))
    }

    /// The handler's side of a share: the list, the parts, and letting go.
    func testThePageReadsAShareThroughTheHandler() throws {
        let photo = bytes(SharedInFiles.partBytes + 10)
        let batch = try XCTUnwrap(SharedInFiles.Batch(root: root))
        batch.add(name: "p.jpg", type: "image/jpeg", from: try file("p", photo))
        XCTAssertTrue(batch.finish())
        let parts = WebSaveParts(dir: root.deletingLastPathComponent().appendingPathComponent("parts"))
        func ask(_ m: [String: Any]) throws -> [String: Any] {
            let body = String(data: try JSONSerialization.data(withJSONObject: m), encoding: .utf8)!
            let answer = parts.handle(body, shareDir: source, sharedRoot: root).answer
            return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(answer.utf8)) as? [String: Any])
        }
        let list = try ask(["op": "shared-list", "id": batch.id])
        XCTAssertEqual(list["ok"] as? Bool, true)
        XCTAssertEqual((list["files"] as? [[String: Any]])?.first?["name"] as? String, "p.jpg")
        var back = Data()
        for index in 0..<2 {
            let part = try ask(["op": "shared-part", "id": batch.id, "file": 0, "index": index])
            XCTAssertEqual(part["index"] as? Int, index)
            XCTAssertEqual(part["file"] as? Int, 0)
            back += try XCTUnwrap(Data(base64Encoded: XCTUnwrap(part["dataBase64"] as? String)))
        }
        XCTAssertEqual(back, photo)
        XCTAssertEqual(try ask(["op": "shared-part", "id": batch.id, "file": 0, "index": 2])["ok"] as? Bool, false)
        XCTAssertEqual(try ask(["op": "shared-list", "id": "../x"])["ok"] as? Bool, false)
        XCTAssertEqual(try ask(["op": "shared-done", "id": batch.id])["ok"] as? Bool, true)
        XCTAssertNil(SharedInFiles.list(batch.id, root: root))
    }

    func testTheAppOpensAShareInANewNoteWithItsWordsInTheFragment() {
        let id = "0b8e2f5c-3a7d-4c1e-9f60-2d4b8a1c7e93"
        let path = WebShellModel.newNotePath(for: .init(batch: id, title: "Trip & co", body: "it's 'here'\nnow", createdAt: Date()))
        XCTAssertTrue(path.hasPrefix("/new#shared=\(id)&title=Trip%20%26%20co&body="))
        XCTAssertFalse(path.contains("'"), "safe inside the script navigate(to:) builds")
        XCTAssertFalse(path.contains(" "))
        XCTAssertEqual(WebShellModel.newNotePath(for: .init(batch: id, title: "", body: "", createdAt: Date())), "/new#shared=\(id)")
    }
}
