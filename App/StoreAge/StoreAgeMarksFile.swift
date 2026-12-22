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

/// Where the store checks keep their marks.
protocol StoreAgeMarksStore: AnyObject {
    func read() -> StoreAgeMarks
    func write(_ marks: StoreAgeMarks)
}

/// The marks in one small file in Application Support, left out of
/// backups: a restore onto another phone must not bring back the
/// first-launch mark. Never UserDefaults, which are in iCloud backups,
/// so a restored phone would skip the first-launch ask. A file that is
/// missing or unreadable reads as no marks: the app asks again.
final class StoreAgeMarksFile: StoreAgeMarksStore {
    static let shared = StoreAgeMarksFile()

    private let directory: URL?

    init(directory: URL? = nil) {
        self.directory = directory ?? StoreAgeFolder.url
    }

    private var fileURL: URL? { directory?.appendingPathComponent("marks.json") }

    func read() -> StoreAgeMarks {
        guard let url = fileURL, let data = try? Data(contentsOf: url),
              let marks = try? Self.decoder.decode(StoreAgeMarks.self, from: data) else { return StoreAgeMarks() }
        return marks
    }

    func write(_ marks: StoreAgeMarks) {
        guard let directory, let url = fileURL, let data = try? Self.encoder.encode(marks) else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: url, options: [.atomic])
        } catch {
            return
        }
        StoreAgeFolder.excludeFromBackup(directory, url)
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }()
}

/// The folder both files live in: Application Support/StoreAge, out of backups.
enum StoreAgeFolder {
    static var url: URL? {
        (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                      appropriateFor: nil, create: true))?
            .appendingPathComponent("StoreAge", isDirectory: true)
    }

    /// Both the folder and the file: an atomic write replaces the file, and the
    /// folder's flag covers whatever is written in it.
    static func excludeFromBackup(_ items: URL...) {
        for item in items {
            var target = item
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? target.setResourceValues(values)
        }
    }
}

/// Where the younger-age hold is kept.
protocol StoreAgeHoldStore: AnyObject {
    /// The account held, in its one form; nil when none is.
    func read() -> String?
    func write(_ accountId: String)
    func remove()
}

/// The younger-age hold: while the screen is up, one file holding
/// only the account's id, so the screen comes back at every open, a
/// restart included. No age, group, source, install id or date. In
/// Application Support, out of backups; never UserDefaults or iCloud.
final class StoreAgeHoldFile: StoreAgeHoldStore {
    static let shared = StoreAgeHoldFile()

    private let directory: URL?

    init(directory: URL? = nil) {
        self.directory = directory ?? StoreAgeFolder.url
    }

    private var fileURL: URL? { directory?.appendingPathComponent("hold") }

    func read() -> String? {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return nil }
        return CanonicalId.of(String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func write(_ accountId: String) {
        guard let directory, let url = fileURL, let id = CanonicalId.of(accountId) else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(id.utf8).write(to: url, options: [.atomic])
        } catch {
            return
        }
        StoreAgeFolder.excludeFromBackup(directory, url)
    }

    func remove() {
        guard let url = fileURL else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
