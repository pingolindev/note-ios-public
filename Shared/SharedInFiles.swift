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
import UniformTypeIdentifiers

/// Files shared into the app through the share extension, kept in the app
/// group until the page has them.
///
/// The extension copies each file it is given into a folder of its own (a
/// lowercase UUID, the batch), lists them in manifest.json with their name,
/// type and size, and for a file it did not keep why (`too-large`,
/// `too-many`, `unreadable`), and queues the batch with the words the user
/// saved with it. The next time the app is active it opens
/// `/new#shared=<id>`, and the page reads the files through
/// WebSavePartsHandler (`shared-list`, `shared-part`, `shared-done`; the
/// page's lib/shellShared.ts), then seals and uploads them into a new note as
/// it does a pick. Android keeps shares the same way (SharedInStore.kt).
///
/// The files are the user's own and unencrypted, so they are written as the
/// pending text draft is (protected until first unlock, kept out of backups),
/// and a batch nobody opened goes after `maxAge`.
enum SharedInFiles {
    /// One part of a file the page reads, as the page asks for them.
    static let partBytes = 2 * 1024 * 1024
    /// As the page's upload limit (MAX_FILE_SIZE).
    static let maxFileBytes: Int64 = 100 * 1024 * 1024
    static let maxTotalBytes: Int64 = 512 * 1024 * 1024
    static let maxFiles = 20
    /// The app opens a share only when the user next opens it, so a share
    /// waits a day rather than the half hour a text draft does.
    static let maxAge: TimeInterval = 24 * 60 * 60

    struct Entry: Codable, Equatable {
        let name: String
        let type: String
        let size: Int64
        var skipped: String?
    }

    /// A share waiting for the app to open it, with the words saved with it.
    struct Pending: Codable, Equatable {
        let batch: String
        let title: String
        let body: String
        let createdAt: Date
    }

    static var root: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: SharedAppGroup.identifier)?
            .appendingPathComponent("shared-in", isDirectory: true)
    }

    /// A batch id as `Batch` makes them, and nothing else (it names a folder).
    static func isBatch(_ s: String) -> Bool {
        s.range(of: "^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", options: .regularExpression) != nil
    }

    /// The sharing app's name for a file: no folders, not too long.
    static func cleanName(_ raw: String?, _ n: Int) -> String {
        let base = (raw ?? "").components(separatedBy: "/").last?
            .components(separatedBy: "\\").last?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = String(base.prefix(200))
        let number = n + 1
        return name.isEmpty ? String(localized: "file \(number)", table: "Shared") : name
    }

    /// The type a shared item is kept as, when it is a photo, a video or a
    /// PDF (the share extension keeps those as files).
    static func fileType(of provider: NSItemProvider) -> UTType? {
        for id in provider.registeredTypeIdentifiers {
            guard let type = UTType(id) else { continue }
            if type.conforms(to: .image) || type.conforms(to: .movie) || type.conforms(to: .pdf) { return type }
        }
        return nil
    }

    /// The sharing app's name for a file, with the extension of its type when it has none.
    static func fileName(_ suggested: String?, _ type: UTType) -> String? {
        guard let suggested, !suggested.isEmpty else {
            return type.preferredFilenameExtension.map { "shared.\($0)" }
        }
        if (suggested as NSString).pathExtension.isEmpty, let ext = type.preferredFilenameExtension {
            return "\(suggested).\(ext)"
        }
        return suggested
    }

    static func cleanType(_ raw: String?) -> String {
        guard let raw, raw.range(of: "^[A-Za-z0-9.+-]+/[A-Za-z0-9.+*-]+$", options: .regularExpression) != nil
        else { return "application/octet-stream" }
        return raw
    }

    private static let protection: [FileAttributeKey: Any] =
        [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]

    private static func excludeFromBackup(_ url: URL) {
        var u = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? u.setResourceValues(values)
    }

    /// A share being written by the extension.
    final class Batch {
        let id: String
        let folder: URL
        private(set) var entries: [Entry] = []
        private var offered = 0
        private var total: Int64 = 0
        private let maxFileBytes: Int64
        private let maxTotalBytes: Int64
        private let maxFiles: Int

        init?(root: URL, maxFileBytes: Int64 = SharedInFiles.maxFileBytes,
              maxTotalBytes: Int64 = SharedInFiles.maxTotalBytes, maxFiles: Int = SharedInFiles.maxFiles) {
            id = UUID().uuidString.lowercased()
            folder = root.appendingPathComponent(id, isDirectory: true)
            self.maxFileBytes = maxFileBytes
            self.maxTotalBytes = maxTotalBytes
            self.maxFiles = maxFiles
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                        attributes: SharedInFiles.protection)
            } catch {
                return nil
            }
            SharedInFiles.excludeFromBackup(root)
        }

        /// Keep a copy of `file` (the system's temporary copy of a shared
        /// item), or list it with why not. Files are stored under their place
        /// in the list, never under a name the sharing app chose.
        func add(name: String?, type: String?, from file: URL?) {
            let index = entries.count
            let name = SharedInFiles.cleanName(name, offered)
            let type = SharedInFiles.cleanType(type)
            offered += 1
            if offered > maxFiles {
                entries.append(Entry(name: name, type: type, size: 0, skipped: "too-many"))
                return
            }
            guard let file,
                  let size = ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber)?.int64Value
            else {
                entries.append(Entry(name: name, type: type, size: 0, skipped: "unreadable"))
                return
            }
            if size > maxFileBytes {
                entries.append(Entry(name: name, type: type, size: 0, skipped: "too-large"))
                return
            }
            if total + size > maxTotalBytes {
                entries.append(Entry(name: name, type: type, size: 0, skipped: "too-many"))
                return
            }
            let dest = folder.appendingPathComponent(String(index), isDirectory: false)
            do {
                try FileManager.default.copyItem(at: file, to: dest)
                try? FileManager.default.setAttributes(SharedInFiles.protection, ofItemAtPath: dest.path)
            } catch {
                entries.append(Entry(name: name, type: type, size: 0, skipped: "unreadable"))
                return
            }
            total += size
            entries.append(Entry(name: name, type: type, size: size, skipped: nil))
        }

        /// A file that could not even be handed over.
        func skip(name: String?, type: String?, reason: String) {
            entries.append(Entry(name: SharedInFiles.cleanName(name, offered), type: SharedInFiles.cleanType(type),
                                 size: 0, skipped: reason))
            offered += 1
        }

        /// Write the list; false (and nothing kept) when it cannot be written.
        func finish() -> Bool {
            guard let data = try? JSONEncoder().encode(entries) else {
                discard()
                return false
            }
            do {
                try data.write(to: folder.appendingPathComponent("manifest.json"),
                               options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                return true
            } catch {
                discard()
                return false
            }
        }

        func discard() {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    /// What a batch holds, or nil when there is no such batch.
    static func list(_ batch: String, root: URL) -> [Entry]? {
        guard isBatch(batch),
              let data = try? Data(contentsOf: root.appendingPathComponent(batch).appendingPathComponent("manifest.json"))
        else { return nil }
        return try? JSONDecoder().decode([Entry].self, from: data)
    }

    /// Part `index` of file `file` (`partBytes` at a time), or nil when there is no such part.
    static func part(_ batch: String, file: Int, index: Int, root: URL) -> Data? {
        guard let entries = list(batch, root: root), file >= 0, file < entries.count else { return nil }
        let entry = entries[file]
        guard entry.skipped == nil, index >= 0 else { return nil }
        let parts = max(1, (entry.size + Int64(partBytes) - 1) / Int64(partBytes))
        guard Int64(index) < parts else { return nil }
        let url = root.appendingPathComponent(batch).appendingPathComponent(String(file))
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard (try? handle.seekToEnd()) == UInt64(entry.size) else { return nil }
        let start = Int64(index) * Int64(partBytes)
        let length = Int(min(Int64(partBytes), entry.size - start))
        do {
            try handle.seek(toOffset: UInt64(start))
            let data = try handle.read(upToCount: length) ?? Data()
            return data.count == length ? data : nil
        } catch {
            return nil
        }
    }

    /// The page has the files: the copy goes.
    static func done(_ batch: String, root: URL) {
        guard isBatch(batch) else { return }
        try? FileManager.default.removeItem(at: root.appendingPathComponent(batch))
    }

    /// Batches no page claimed, older than `maxAge`.
    static func clearStale(root: URL, now: Date = Date()) {
        let fm = FileManager.default
        let items = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for url in items where isBatch(url.lastPathComponent) {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let modified, now.timeIntervalSince(modified) > maxAge { try? fm.removeItem(at: url) }
        }
    }

    // MARK: - Shares waiting for the app

    private static func pendingURL(_ root: URL) -> URL { root.appendingPathComponent("pending.json") }

    private static func readPending(_ root: URL) -> [Pending] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: pendingURL(root)) else { return [] }
        return (try? decoder.decode([Pending].self, from: data)) ?? []
    }

    private static func writePending(_ list: [Pending], _ root: URL) {
        if list.isEmpty {
            try? FileManager.default.removeItem(at: pendingURL(root))
            return
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(list) else { return }
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: protection)
        try? data.write(to: pendingURL(root), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        excludeFromBackup(root)
    }

    /// Queue a finished batch for the app to open.
    static func addPending(_ pending: Pending, root: URL) {
        writePending(readPending(root) + [pending], root)
    }

    /// The oldest share still waiting, left on the queue: it goes only when the
    /// page says it has the files (`removePending`, on `shared-done`), so a
    /// share offered to a page that could not take it (the account site asking
    /// for the password after a fresh sign-in) is offered again, not lost. Ones
    /// past `maxAge` are dropped with their files.
    static func peekPending(root: URL, now: Date = Date()) -> Pending? {
        var list = readPending(root)
        let expired = list.filter { now.timeIntervalSince($0.createdAt) > maxAge || !isBatch($0.batch) }
        if !expired.isEmpty {
            for p in expired where isBatch(p.batch) { done(p.batch, root: root) }
            list.removeAll { p in expired.contains(p) }
            writePending(list, root)
        }
        return list.first
    }

    /// The page has `batch`'s files: off the queue.
    static func removePending(batch: String, root: URL) {
        let list = readPending(root)
        let kept = list.filter { $0.batch != batch }
        if kept.count != list.count { writePending(kept, root) }
    }
}
