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

/// A file the page hands over in parts, put together before the share sheet
/// offers it (WebSaveParts; the page's lib/shellSave.ts; Android's
/// SaveAssembly.kt has the same rules).
final class WebSavePartsTests: XCTestCase {
    private var root: URL!
    private var dir: URL { root.appendingPathComponent("shell-save", isDirectory: true) }
    private var shareDir: URL { root.appendingPathComponent("share", isDirectory: true) }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("WebSavePartsTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: shareDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func leftovers() -> Int {
        (try? FileManager.default.contentsOfDirectory(atPath: dir.path).count) ?? 0
    }

    private func json(_ m: [String: Any]) -> String {
        String(data: try! JSONSerialization.data(withJSONObject: m), encoding: .utf8)!
    }

    private func answer(_ text: String) -> [String: Any] {
        (try! JSONSerialization.jsonObject(with: Data(text.utf8))) as! [String: Any]
    }

    func testBeginThePartsInOrderThenEndGiveTheFileBack() {
        let a = WebSaveParts(dir: dir)
        XCTAssertTrue(a.begin(id: "s1", filename: "video.mp4", mimeType: "video/mp4", size: 7, parts: 3))
        XCTAssertTrue(a.part(id: "s1", index: 0, bytes: Data([1, 2, 3])))
        XCTAssertTrue(a.part(id: "s1", index: 1, bytes: Data([4, 5])))
        XCTAssertTrue(a.part(id: "s1", index: 2, bytes: Data([6, 7])))
        let done = a.end(id: "s1")
        XCTAssertEqual(done?.filename, "video.mp4")
        XCTAssertEqual(try Data(contentsOf: done!.file), Data([1, 2, 3, 4, 5, 6, 7]))
        // Named here, not by the page.
        XCTAssertTrue(done!.file.lastPathComponent.hasSuffix(".part"))
        XCTAssertFalse(done!.file.lastPathComponent.contains("video"))
    }

    func testAnEmptyFileIsOneEmptyPart() {
        let a = WebSaveParts(dir: dir)
        XCTAssertTrue(a.begin(id: "e", filename: "empty.txt", mimeType: "text/plain", size: 0, parts: 1))
        XCTAssertTrue(a.part(id: "e", index: 0, bytes: Data()))
        XCTAssertNotNil(a.end(id: "e"))
    }

    func testAPartOutOfOrderOrOverTheSizeDropsTheFile() {
        let a = WebSaveParts(dir: dir)
        XCTAssertTrue(a.begin(id: "s", filename: "f", mimeType: "x/y", size: 4, parts: 2))
        XCTAssertFalse(a.part(id: "s", index: 1, bytes: Data([1, 2])))
        XCTAssertEqual(leftovers(), 0)
        XCTAssertNil(a.end(id: "s"))

        XCTAssertTrue(a.begin(id: "t", filename: "f", mimeType: "x/y", size: 3, parts: 2))
        XCTAssertTrue(a.part(id: "t", index: 0, bytes: Data([1, 2])))
        XCTAssertFalse(a.part(id: "t", index: 1, bytes: Data([3, 4])))
        XCTAssertEqual(leftovers(), 0)
    }

    func testEndBeforeEveryByteIsThereGivesNothingAndKeepsNothing() {
        let a = WebSaveParts(dir: dir)
        XCTAssertTrue(a.begin(id: "s", filename: "f", mimeType: "x/y", size: 4, parts: 2))
        XCTAssertTrue(a.part(id: "s", index: 0, bytes: Data([1, 2])))
        XCTAssertNil(a.end(id: "s"))
        XCTAssertEqual(leftovers(), 0)
    }

    func testANewBeginOrAnotherSavesPartDropsTheOpenFile() {
        let a = WebSaveParts(dir: dir)
        XCTAssertTrue(a.begin(id: "old", filename: "f", mimeType: "x/y", size: 4, parts: 2))
        XCTAssertTrue(a.begin(id: "new", filename: "g", mimeType: "x/y", size: 1, parts: 1))
        XCTAssertEqual(leftovers(), 1)
        XCTAssertFalse(a.part(id: "old", index: 0, bytes: Data([1])))
        XCTAssertEqual(leftovers(), 0)
    }

    func testAbortDropsItsOwnFileOnly() {
        let a = WebSaveParts(dir: dir)
        XCTAssertTrue(a.begin(id: "s", filename: "f", mimeType: "x/y", size: 2, parts: 1))
        a.abort(id: "other")
        XCTAssertEqual(leftovers(), 1)
        a.abort(id: "s")
        XCTAssertEqual(leftovers(), 0)
    }

    func testBeginRefusesWhatCannotBeRight() {
        let a = WebSaveParts(dir: dir)
        XCTAssertFalse(a.begin(id: "", filename: "f", mimeType: "x/y", size: 1, parts: 1))
        XCTAssertFalse(a.begin(id: "s", filename: "f", mimeType: "x/y", size: -1, parts: 1))
        XCTAssertFalse(a.begin(id: "s", filename: "f", mimeType: "x/y", size: WebSaveParts.maxBytes + 1, parts: 300))
        XCTAssertFalse(a.begin(id: "s", filename: "f", mimeType: "x/y", size: 10, parts: 0))
        XCTAssertFalse(a.begin(id: "s", filename: "f", mimeType: "x/y", size: WebSaveParts.maxBytes,
                               parts: WebSaveParts.maxParts + 1))
        XCTAssertFalse(a.begin(id: "s", filename: "f", mimeType: "x/y", size: 2, parts: 3))
        XCTAssertEqual(leftovers(), 0)
    }

    func testFilesLeftByAnUnfinishedSaveAreCleared() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data([1]).write(to: dir.appendingPathComponent("old.part"))
        WebSaveParts(dir: dir).clearLeftovers()
        XCTAssertEqual(leftovers(), 0)
    }

    func testThePagesFileNameStaysABasename() {
        XCTAssertEqual(WebSaveParts.safeName("photo.jpg"), "photo.jpg")
        XCTAssertEqual(WebSaveParts.safeName("/../../etc/passwd"), "passwd")
        XCTAssertEqual(WebSaveParts.safeName(".."), "download")
        XCTAssertEqual(WebSaveParts.safeName("/"), "_")
        XCTAssertEqual(WebSaveParts.safeName("image:297"), "image_297")
        XCTAssertEqual(WebSaveParts.safeName(".hidden"), "hidden")
        XCTAssertEqual(WebSaveParts.safeName(""), "download")
        XCTAssertEqual(WebSaveParts.safeName(String(repeating: "a", count: 300)).count, 120)
    }

    /// The page's messages, end to end: answers it can match, and the file
    /// under its own name for the share sheet.
    func testTheMessagesAndTheirAnswers() throws {
        let a = WebSaveParts(dir: dir)
        let begin = a.handle(json(["op": "begin", "id": "abc", "filename": "clip.mov", "mimeType": "video/quicktime",
                                   "size": 5, "parts": 2]), shareDir: shareDir)
        XCTAssertEqual(answer(begin.answer)["ok"] as? Bool, true)
        XCTAssertEqual(answer(begin.answer)["op"] as? String, "begin")
        XCTAssertEqual(answer(begin.answer)["id"] as? String, "abc")
        let p0 = a.handle(json(["op": "part", "id": "abc", "index": 0, "dataBase64": Data([1, 2, 3]).base64EncodedString()]),
                          shareDir: shareDir)
        XCTAssertEqual(answer(p0.answer)["index"] as? Int, 0)
        XCTAssertEqual(answer(p0.answer)["ok"] as? Bool, true)
        let bad = a.handle(json(["op": "part", "id": "abc", "index": 1, "dataBase64": "%%%"]), shareDir: shareDir)
        XCTAssertEqual(answer(bad.answer)["ok"] as? Bool, false)
        _ = a.handle(json(["op": "begin", "id": "abc", "filename": "clip.mov", "mimeType": "video/quicktime",
                           "size": 5, "parts": 2]), shareDir: shareDir)
        _ = a.handle(json(["op": "part", "id": "abc", "index": 0, "dataBase64": Data([1, 2, 3]).base64EncodedString()]),
                     shareDir: shareDir)
        _ = a.handle(json(["op": "part", "id": "abc", "index": 1, "dataBase64": Data([4, 5]).base64EncodedString()]),
                     shareDir: shareDir)
        let end = a.handle(json(["op": "end", "id": "abc"]), shareDir: shareDir)
        XCTAssertEqual(answer(end.answer)["ok"] as? Bool, true)
        XCTAssertEqual(end.shared?.lastPathComponent, "clip.mov")
        XCTAssertEqual(try Data(contentsOf: end.shared!), Data([1, 2, 3, 4, 5]))
        XCTAssertEqual(leftovers(), 0)
        let junk = a.handle("not json", shareDir: shareDir)
        XCTAssertEqual(answer(junk.answer)["ok"] as? Bool, false)
        XCTAssertNil(junk.shared)
    }

    /// The marker says the shell takes parts, and the shim sends them to the
    /// reply handler (read from the source).
    func testTheShellSaysItTakesParts() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("App/Views/WebShellView.swift"), encoding: .utf8)
        XCTAssertTrue(source.contains("window.__pingolinSaveParts=1;"))
        XCTAssertTrue(source.contains("window.__pingolinSharedIn=1;"))
        XCTAssertTrue(source.contains("window.webkit.messageHandlers.pingolinSaveParts"))
        XCTAssertTrue(source.contains("name: WebSaveParts.handlerName"))
        XCTAssertEqual(WebSaveParts.handlerName, "pingolinSaveParts")
    }
}
