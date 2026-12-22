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

import Foundation
import WebKit

/// A file the page hands over in parts (`begin`, `part` after `part`, `end`;
/// the page's lib/shellSave.ts), put together in the app's temporary folder
/// and then offered in the share sheet, as a one-message `pingolinSave` is.
///
/// Why parts: a one-message save crosses the bridge as one base64 string, so
/// the page stops it at 18 MB, and a video over that could not be saved from
/// the app at all. In parts, one 2 MB part is on the bridge at a time and each
/// is answered before the next goes. The page sends parts only to a shell that
/// sets `window.__pingolinSaveParts` (the marker script), because the page
/// comes from the server and an app from before this has no handler for them.
///
/// One file at a time: a new `begin` drops the one still open, as does any
/// step out of order. The parts go into a file named here, never by the page.
/// The rules are the Android app's (SaveAssembly.kt), and have their own tests.
final class WebSaveParts {
    static let handlerName = "pingolinSaveParts"
    /// As the page's SHELL_SAVE_PARTS_MAX_BYTES.
    static let maxBytes: Int64 = 512 * 1024 * 1024
    /// 512 MB in the page's 2 MB parts is 256; room for smaller parts.
    static let maxParts = 4096

    struct Finished {
        let filename: String
        let mimeType: String
        let file: URL
        let size: Int64
    }

    private struct Open {
        let id: String
        let filename: String
        let mimeType: String
        let size: Int64
        let parts: Int
        let file: URL
        var next = 0
        var written: Int64 = 0
    }

    private let dir: URL
    private var open: Open?

    init(dir: URL) {
        self.dir = dir
    }

    /// Files left by a save the app did not live to finish.
    func clearLeftovers() {
        let fm = FileManager.default
        for url in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] {
            try? fm.removeItem(at: url)
        }
    }

    func begin(id: String, filename: String, mimeType: String, size: Int64, parts: Int) -> Bool {
        drop()
        guard !id.isEmpty, (0...Self.maxBytes).contains(size), (1...Self.maxParts).contains(parts),
              // Each part carries something, except the one part of an empty file.
              Int64(parts) <= max(1, size)
        else { return false }
        let fm = FileManager.default
        guard (try? fm.createDirectory(at: dir, withIntermediateDirectories: true)) != nil else { return false }
        let file = dir.appendingPathComponent("\(UUID().uuidString).part")
        guard fm.createFile(atPath: file.path, contents: nil) else { return false }
        open = Open(id: id, filename: filename, mimeType: mimeType, size: size, parts: parts, file: file)
        return true
    }

    /// False drops the file: a part out of order, too many bytes, a write that failed.
    func part(id: String, index: Int, bytes: Data) -> Bool {
        guard var o = open else { return false }
        guard o.id == id, index == o.next, index < o.parts, o.written + Int64(bytes.count) <= o.size else {
            drop()
            return false
        }
        do {
            let handle = try FileHandle(forWritingTo: o.file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: bytes)
        } catch {
            drop()
            return false
        }
        o.next += 1
        o.written += Int64(bytes.count)
        open = o
        return true
    }

    /// The finished file, every part in and every byte there, or nil (and
    /// nothing kept). The caller moves or deletes `file`.
    func end(id: String) -> Finished? {
        guard let o = open else { return nil }
        open = nil
        let length = ((try? FileManager.default.attributesOfItem(atPath: o.file.path))?[.size] as? NSNumber)?.int64Value
        guard o.id == id, o.next == o.parts, o.written == o.size, length == o.size else {
            try? FileManager.default.removeItem(at: o.file)
            return nil
        }
        return Finished(filename: o.filename, mimeType: o.mimeType, file: o.file, size: o.size)
    }

    func abort(id: String) {
        if open?.id == id { drop() }
    }

    private func drop() {
        if let file = open?.file { try? FileManager.default.removeItem(at: file) }
        open = nil
    }

    /// The page names the file; the shell puts that name on the filesystem:
    /// a basename only, no colon, no leading dot, at most 120 characters.
    static func safeName(_ raw: String) -> String {
        var name = (raw as NSString).lastPathComponent
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        while name.hasPrefix(".") { name.removeFirst() }
        name = String(name.prefix(120))
        return name.isEmpty ? "download" : name
    }

    /// One request on the file channel. The answer is the JSON the page reads
    /// on `pingolinSave.onmessage`; `shared` is a saved file, under its own
    /// name in `shareDir`, when `end` wrote it. The `shared-*` requests read
    /// the files shared into the app (SharedInFiles, in `sharedRoot`).
    func handle(_ body: String, shareDir: URL, sharedRoot: URL? = SharedInFiles.root) -> (answer: String, shared: URL?) {
        guard let data = body.data(using: .utf8),
              let m = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let op = m["op"] as? String
        else { return (Self.answer(id: "", op: "", index: nil, ok: false), nil) }
        let id = m["id"] as? String ?? ""
        switch op {
        case "begin":
            let size = (m["size"] as? NSNumber)?.int64Value ?? -1
            let count = (m["parts"] as? NSNumber)?.intValue ?? 0
            let mime = (m["mimeType"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "application/octet-stream"
            let ok = begin(id: id, filename: Self.safeName(m["filename"] as? String ?? ""), mimeType: mime,
                           size: size, parts: count)
            return (Self.answer(id: id, op: op, index: nil, ok: ok), nil)
        case "part":
            let index = (m["index"] as? NSNumber)?.intValue ?? -1
            let bytes = (m["dataBase64"] as? String).flatMap { Data(base64Encoded: $0) }
            let ok = bytes.map { part(id: id, index: index, bytes: $0) } ?? false
            return (Self.answer(id: id, op: op, index: index, ok: ok), nil)
        case "end":
            guard let done = end(id: id) else { return (Self.answer(id: id, op: op, index: nil, ok: false), nil) }
            // The share sheet shows the file's own name, so it moves to that.
            let fm = FileManager.default
            let dest = shareDir.appendingPathComponent(done.filename)
            try? fm.removeItem(at: dest)
            do {
                try fm.moveItem(at: done.file, to: dest)
            } catch {
                try? fm.removeItem(at: done.file)
                return (Self.answer(id: id, op: op, index: nil, ok: false), nil)
            }
            return (Self.answer(id: id, op: op, index: nil, ok: true), dest)
        case "abort":
            abort(id: id)
            return (Self.answer(id: id, op: op, index: nil, ok: true), nil)
        case "shared-list":
            guard let sharedRoot, let entries = SharedInFiles.list(id, root: sharedRoot) else {
                return (Self.answer(id: id, op: op, index: nil, ok: false), nil)
            }
            let files: [[String: Any]] = entries.map { e in
                var f: [String: Any] = ["name": e.name, "type": e.type, "size": e.size]
                if let skipped = e.skipped { f["skipped"] = skipped }
                return f
            }
            return (Self.answer(id: id, op: op, index: nil, ok: true, more: ["files": files]), nil)
        case "shared-part":
            let file = (m["file"] as? NSNumber)?.intValue ?? -1
            let index = (m["index"] as? NSNumber)?.intValue ?? -1
            guard let sharedRoot, let data = SharedInFiles.part(id, file: file, index: index, root: sharedRoot) else {
                return (Self.answer(id: id, op: op, index: index, ok: false, more: ["file": file]), nil)
            }
            return (Self.answer(id: id, op: op, index: index, ok: true,
                                more: ["file": file, "dataBase64": data.base64EncodedString()]), nil)
        case "shared-done":
            if let sharedRoot { SharedInFiles.done(id, root: sharedRoot) }
            return (Self.answer(id: id, op: op, index: nil, ok: true), nil)
        default:
            return (Self.answer(id: id, op: op, index: nil, ok: false), nil)
        }
    }

    /// The answer to the page's scan (op "scan", note-ui lib/shellScan): the
    /// PDF's batch, read like a share, or why there is none.
    static func scanAnswer(id: String, _ outcome: ScanOutcome) -> String {
        switch outcome {
        case .scanned(let batch): return answer(id: id, op: "scan", index: nil, ok: true, more: ["shared": batch])
        case .cancelled: return answer(id: id, op: "scan", index: nil, ok: false, more: ["cancelled": true])
        case .failed: return answer(id: id, op: "scan", index: nil, ok: false)
        }
    }

    static func answer(id: String, op: String, index: Int?, ok: Bool, more: [String: Any] = [:]) -> String {
        var m: [String: Any] = ["id": id, "op": op, "ok": ok]
        if let index { m["index"] = index }
        for (k, v) in more { m[k] = v }
        guard let data = try? JSONSerialization.data(withJSONObject: m),
              let text = String(data: data, encoding: .utf8)
        else { return "{}" }
        return text
    }
}

/// WebKit adapter: the same origin gate as the key bridge (the main frame of
/// exactly the note origin), then the parts, one message at a time, off the
/// main thread. A finished file goes to `onFile`, which shows the share sheet.
final class WebSavePartsHandler: NSObject, WKScriptMessageHandlerWithReply {
    private let origin: String
    private let parts: WebSaveParts
    private let shareDir: URL
    private let sharedRoot: URL?
    private let queue = DispatchQueue(label: "com.pingolin.note.save-parts")
    private let onFile: (URL) -> Void
    private let onSharedDone: (String?) -> Void
    /// Opens the document camera (DocumentScanner); answers once the person is done.
    private let onScan: ((@escaping (ScanOutcome) -> Void) -> Void)?

    init(
        origin: String,
        dir: URL = FileManager.default.temporaryDirectory.appendingPathComponent("shell-save", isDirectory: true),
        shareDir: URL = FileManager.default.temporaryDirectory,
        sharedRoot: URL? = SharedInFiles.root,
        onSharedDone: @escaping (String?) -> Void = { _ in },
        onScan: ((@escaping (ScanOutcome) -> Void) -> Void)? = nil,
        onFile: @escaping (URL) -> Void
    ) {
        self.origin = origin
        self.parts = WebSaveParts(dir: dir)
        self.shareDir = shareDir
        self.sharedRoot = sharedRoot
        self.onSharedDone = onSharedDone
        self.onScan = onScan
        self.onFile = onFile
        super.init()
        queue.async { [parts] in parts.clearLeftovers() }
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage,
        replyHandler: @escaping (Any?, String?) -> Void
    ) {
        let frame = message.frameInfo
        let so = frame.securityOrigin
        guard WebKeyBridge.isAllowed(isMainFrame: frame.isMainFrame, scheme: so.protocol,
                                     host: so.host, port: so.port, origin: origin)
        else {
            replyHandler(nil, WebKeyBridge.Failure.originNotAllowed.rawValue)
            return
        }
        guard let body = message.body as? String else {
            replyHandler(WebSaveParts.answer(id: "", op: "", index: nil, ok: false), nil)
            return
        }
        // A document scan: answered when the person is done with the camera,
        // which may be minutes; the page waits for it.
        if body.hasPrefix("{\"op\":\"scan\"") {
            let id = ((try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any])?["id"] as? String ?? ""
            guard let onScan else {
                replyHandler(WebSaveParts.scanAnswer(id: id, .failed), nil)
                return
            }
            onScan { outcome in replyHandler(WebSaveParts.scanAnswer(id: id, outcome), nil) }
            return
        }
        // The page has the files of a share: the next one waiting, if any, opens.
        let sharedDone = body.hasPrefix("{\"op\":\"shared-done\"")
        // Which share: the page's message names its batch (`id`).
        let doneBatch = sharedDone
            ? ((try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any])?["id"] as? String
            : nil
        queue.async { [parts, shareDir, sharedRoot, onFile, onSharedDone] in
            let (answer, shared) = parts.handle(body, shareDir: shareDir, sharedRoot: sharedRoot)
            DispatchQueue.main.async {
                if let shared { onFile(shared) }
                replyHandler(answer, nil)
                if sharedDone { onSharedDone(doneBatch) }
            }
        }
    }
}
