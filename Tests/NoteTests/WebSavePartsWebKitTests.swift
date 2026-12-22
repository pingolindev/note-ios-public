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

import WebKit
import XCTest
@testable import Note

/// A save in parts as WebKit runs it: the shell's own marker script and reply
/// handler in a WKWebView, and a page that posts `begin`, the parts and `end`
/// on `window.pingolinSave` and reads each answer on its `onmessage`, as the
/// page's lib/shellSave.ts does. The shim is JavaScript inside a Swift string,
/// so nothing else would show it working.
final class WebSavePartsWebKitTests: XCTestCase {
    private let origin = "https://note.pingolindev.com"

    @MainActor
    func testAPageSavesAFileInPartsThroughTheShim() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("WebSavePartsWebKitTests-\(UUID().uuidString)", isDirectory: true)
        let shareDir = root.appendingPathComponent("share", isDirectory: true)
        try FileManager.default.createDirectory(at: shareDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        var shared: [URL] = []
        let handler = WebSavePartsHandler(
            origin: origin, dir: root.appendingPathComponent("parts", isDirectory: true), shareDir: shareDir
        ) { shared.append($0) }
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: WebShellModel.markerScript(origin: origin), injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        controller.addScriptMessageHandler(handler, contentWorld: .page, name: WebSaveParts.handlerName)
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController = controller
        let web = WKWebView(frame: .zero, configuration: config)
        let loaded = expectation(description: "loaded")
        let delegate = FinishedLoading { loaded.fulfill() }
        web.navigationDelegate = delegate
        web.loadHTMLString("<html><body>x</body></html>", baseURL: URL(string: origin + "/")!)
        await fulfillment(of: [loaded], timeout: 20)

        let size = 5 * 1024 * 1024 + 7
        let answers = try await web.callAsyncJavaScript("""
            const hook = window.pingolinSave;
            if (!hook || window.__pingolinSaveParts !== 1) return 'no parts';
            const id = 'test-' + Math.random().toString(36).slice(2);
            const part = 2 * 1024 * 1024, parts = Math.ceil(size / part);
            const bytes = new Uint8Array(size);
            for (let i = 0; i < size; i++) bytes[i] = (i * 7 + 3) & 0xff;
            let waiting = null;
            hook.onmessage = (e) => {
              const a = JSON.parse(e.data);
              if (!waiting || a.id !== id || a.op !== waiting.op) return;
              if (waiting.index !== undefined && a.index !== waiting.index) return;
              const w = waiting; waiting = null; w.done(a.ok === true);
            };
            const ask = (m) => new Promise((done) => {
              waiting = { op: m.op, index: m.index, done };
              setTimeout(() => done('no answer'), 10000);
              hook.postMessage(JSON.stringify(m));
            });
            const b64 = (u8) => {
              let s = '';
              for (let i = 0; i < u8.length; i += 0x8000) s += String.fromCharCode.apply(null, u8.subarray(i, i + 0x8000));
              return btoa(s);
            };
            const steps = [await ask({ op: 'begin', id, filename: 'clip.mov', mimeType: 'video/quicktime', size, parts })];
            for (let i = 0; i < parts; i++) {
              steps.push(await ask({ op: 'part', id, index: i, dataBase64: b64(bytes.subarray(i * part, Math.min(size, (i + 1) * part))) }));
            }
            steps.push(await ask({ op: 'end', id }));
            return JSON.stringify(steps);
            """, arguments: ["size": size], contentWorld: .page) as? String
        _ = delegate

        XCTAssertEqual(answers, "[true,true,true,true,true]", "begin, three parts and end, each answered yes")
        XCTAssertEqual(shared.map(\.lastPathComponent), ["clip.mov"], "the file went to the share step once")
        let file = try Data(contentsOf: XCTUnwrap(shared.first))
        XCTAssertEqual(file.count, size)
        var expected = Data(count: size)
        expected.withUnsafeMutableBytes { raw in
            let p = raw.bindMemory(to: UInt8.self)
            for i in 0..<size { p[i] = UInt8((i &* 7 &+ 3) & 0xff) }
        }
        XCTAssertTrue(file == expected, "byte for byte")
    }

    /// A file shared into the app, read by a page the way lib/shellShared.ts
    /// reads it: the list, every part, then letting go, all through the
    /// shell's shim and reply handler.
    @MainActor
    func testAPageReadsASharedFileThroughTheShim() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("WebSavePartsWebKitTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let sharedRoot = base.appendingPathComponent("shared-in", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let size = 3 * 1024 * 1024 + 5
        var photo = Data(count: size)
        photo.withUnsafeMutableBytes { raw in
            let p = raw.bindMemory(to: UInt8.self)
            for i in 0..<size { p[i] = UInt8((i &* 7 &+ 3) & 0xff) }
        }
        let original = base.appendingPathComponent("photo")
        try photo.write(to: original)
        let batch = try XCTUnwrap(SharedInFiles.Batch(root: sharedRoot))
        batch.add(name: "photo.heic", type: "image/heic", from: original)
        XCTAssertTrue(batch.finish())

        var doneCount = 0
        var doneBatch: String?
        let handler = WebSavePartsHandler(
            origin: origin, dir: base.appendingPathComponent("parts", isDirectory: true), shareDir: base,
            sharedRoot: sharedRoot, onSharedDone: { doneCount += 1; doneBatch = $0 }, onFile: { _ in }
        )
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: WebShellModel.markerScript(origin: origin), injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        controller.addScriptMessageHandler(handler, contentWorld: .page, name: WebSaveParts.handlerName)
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController = controller
        let web = WKWebView(frame: .zero, configuration: config)
        let loaded = expectation(description: "loaded")
        let delegate = FinishedLoading { loaded.fulfill() }
        web.navigationDelegate = delegate
        web.loadHTMLString("<html><body>x</body></html>", baseURL: URL(string: origin + "/")!)
        await fulfillment(of: [loaded], timeout: 20)

        let read = try await web.callAsyncJavaScript("""
            const hook = window.pingolinSave;
            if (!hook || window.__pingolinSharedIn !== 1) return 'no shares';
            let waiting = null;
            hook.onmessage = (e) => {
              const a = JSON.parse(e.data);
              if (!waiting || a.id !== waiting.id || a.op !== waiting.op) return;
              if (waiting.index !== undefined && (a.index !== waiting.index || a.file !== waiting.file)) return;
              const w = waiting; waiting = null; w.done(a);
            };
            const ask = (m) => new Promise((done) => {
              waiting = { id: m.id, op: m.op, index: m.index, file: m.file, done };
              setTimeout(() => done(null), 10000);
              hook.postMessage(JSON.stringify(m));
            });
            const list = await ask({ op: 'shared-list', id: batch });
            const f = list.files[0];
            let total = 0, sum = 0;
            for (let i = 0; i < Math.max(1, Math.ceil(f.size / (2 * 1024 * 1024))); i++) {
              const a = await ask({ op: 'shared-part', id: batch, file: 0, index: i });
              const bin = atob(a.dataBase64);
              total += bin.length;
              for (let k = 0; k < bin.length; k += 4096) sum = (sum + bin.charCodeAt(k) * (k + 1)) % 1000000007;
            }
            await ask({ op: 'shared-done', id: batch });
            return JSON.stringify({ name: f.name, type: f.type, size: f.size, total, sum });
            """, arguments: ["batch": batch.id], contentWorld: .page) as? String
        _ = delegate

        let got = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(XCTUnwrap(read).utf8)) as? [String: Any])
        XCTAssertEqual(got["name"] as? String, "photo.heic")
        XCTAssertEqual(got["type"] as? String, "image/heic")
        XCTAssertEqual(got["size"] as? Int, size)
        XCTAssertEqual(got["total"] as? Int, size)
        // The same sum over the same bytes: every 4096th byte, weighted by its
        // place in its 2 MB part.
        var sum = 0
        for start in stride(from: 0, to: size, by: 2 * 1024 * 1024) {
            for k in stride(from: 0, to: min(2 * 1024 * 1024, size - start), by: 4096) {
                sum = (sum + Int(photo[start + k]) * (k + 1)) % 1_000_000_007
            }
        }
        XCTAssertEqual(got["sum"] as? Int, sum)
        XCTAssertEqual(doneCount, 1, "letting go of the share opens the next one")
        XCTAssertEqual(doneBatch, batch.id, "naming the share the page has, which leaves the queue")
        XCTAssertNil(SharedInFiles.list(batch.id, root: sharedRoot), "and the copy is gone")
    }

    /// The shim leaves a one-message save (a page from before parts) on the
    /// old handler: nothing reaches the parts handler.
    @MainActor
    func testAOneMessageSaveDoesNotGoToThePartsHandler() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("WebSavePartsWebKitTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let old = RecordingHandler()
        var shared: [URL] = []
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: WebShellModel.markerScript(origin: origin), injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        controller.add(old, name: "pingolinSave")
        controller.addScriptMessageHandler(
            WebSavePartsHandler(origin: origin, dir: root, shareDir: root) { shared.append($0) },
            contentWorld: .page, name: WebSaveParts.handlerName
        )
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController = controller
        let web = WKWebView(frame: .zero, configuration: config)
        let loaded = expectation(description: "loaded")
        let delegate = FinishedLoading { loaded.fulfill() }
        web.navigationDelegate = delegate
        web.loadHTMLString("<html><body>x</body></html>", baseURL: URL(string: origin + "/")!)
        await fulfillment(of: [loaded], timeout: 20)
        let got = expectation(description: "old handler")
        old.onMessage = { got.fulfill() }
        _ = try await web.evaluateJavaScript(
            "window.pingolinSave.postMessage(JSON.stringify({filename:'a.txt',mimeType:'text/plain',dataBase64:'aGk='})); 1"
        )
        await fulfillment(of: [got], timeout: 10)
        _ = delegate
        XCTAssertEqual(old.bodies.count, 1)
        XCTAssertTrue(old.bodies.first?.hasPrefix("{\"filename\"") == true)
        XCTAssertTrue(shared.isEmpty)
    }
}

private final class FinishedLoading: NSObject, WKNavigationDelegate {
    private let done: () -> Void
    init(_ done: @escaping () -> Void) { self.done = done }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done() }
}

private final class RecordingHandler: NSObject, WKScriptMessageHandler {
    var bodies: [String] = []
    var onMessage: (() -> Void)?
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        bodies.append(message.body as? String ?? "")
        onMessage?()
    }
}
