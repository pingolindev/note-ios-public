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
import WidgetKit

/// Publishes the widget snapshot from the local store at the end of every
/// sync cycle. With the web shell as the note UI there is no native list to
/// publish after each mutation, but every mutation reaches the store through
/// the same funnel (web edit → `pingolinNudge` → `SyncService.sync()` pull,
/// or a share-extension draft → dirty create → the same sync), so the end of
/// `sync()` is the single point where the store is fresh.
///
/// The snapshot persists decrypted text to a data-protected, backup-excluded
/// file in the app-group container (see `SharedAppGroup.writeSnapshot`):
/// note text only while "Note text in widgets" is on (the default), and none
/// at all, nor titles, at "Generic" or with App Lock on.
enum WidgetSnapshotPublisher {
    /// The notes the widget data holds, in the order the widgets show them:
    /// the first 8 (the Recent Notes widget, and what the Single Note
    /// widget's picker offers), then any further note a Single Note widget
    /// shows. Without those, a note picked for a widget would drop out of the
    /// data once 8 others came before it, and the widget would say it was gone.
    static func plan(activeIds: [String], shownByWidgets: Set<String>) -> [String] {
        Array(activeIds.prefix(8)) + activeIds.dropFirst(8).filter { shownByWidgets.contains($0) }
    }

    private static let lock = NSLock()
    /// Moved on by `clear()` at sign-out, so a publish begun before it, still
    /// waiting for the widget list, writes nothing afterwards.
    private static var generation = 0

    static func publish() {
        let begun = lock.withLock { generation }
        Task.detached(priority: .utility) {
            // The completion form: `currentConfigurations()` is iOS 18 only.
            let widgets: [WidgetInfo] = await withCheckedContinuation { done in
                WidgetCenter.shared.getCurrentConfigurations { result in
                    done.resume(returning: (try? result.get()) ?? [])
                }
            }
            let shown = Set(widgets.compactMap {
                $0.widgetConfigurationIntent(of: SingleNoteIntent.self)?.selectedNote?.id
            })
            lock.withLock {
                guard generation == begun else { return }
                write(shownByWidgets: shown)
            }
        }
    }

    /// Sign-out: an empty snapshot, and no publish already under way writes
    /// the account's notes back.
    static func clear() {
        lock.withLock {
            generation += 1
            SharedAppGroup.writeSnapshot([])
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    private static func write(shownByWidgets: Set<String>) {
        let config = AppConfiguration.shared
        // App Lock keeps every widget to "Note", as Android's widgets do.
        let detail: NotificationDetailLevel = config.appLockEnabled ? .generic : config.notificationDetail
        let withText = config.widgetNoteText && detail != .generic
        // activeNotesRequest already filters to live, unarchived notes and
        // orders pinned → drag order → recency, the order the widget
        // shows.
        let active = NoteStore.shared.fetchActiveNotes()
        let byId = Dictionary(active.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let entries = plan(activeIds: active.map(\.id), shownByWidgets: shownByWidgets).compactMap { id -> NoteSnapshotEntry? in
            guard let record = byId[id] else { return nil }
            return NoteSnapshotEntry(
                id: record.id,
                title: detail == .generic ? String(localized: "Note") : (record.title ?? String(localized: "Untitled")),
                updatedAt: record.updatedAt,
                isPinned: record.isPinned,
                bodySnippet: withText ? bodySnippet(of: record) : nil
            )
        }
        SharedAppGroup.writeSnapshot(entries)
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// The denormalized columns carry no body, so the snippet comes from the
    /// row's local-only decrypted JSON: a plain decode, no vault key needed.
    /// Rows cached without plaintext (an undecrypted conflict copy) just get
    /// no snippet.
    private static func bodySnippet(of record: ItemRecord) -> String? {
        guard let json = record.decryptedContent,
              let note = try? DecodedNote.decode(from: Data(json.utf8))
        else { return nil }
        // Read as the cards read it, before the cut (WidgetText).
        return String(WidgetText.plain(note.body, limit: 200).prefix(200))
    }
}
