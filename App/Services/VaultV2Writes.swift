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

/// Whether this app's own writes under the account's vault key go under v2 (post-quantum),
/// decided as Note web decides it (ui lib/vaultWriter.ts): writers on for this build (the
/// development servers, as for the share seals), and the account reads v2, that is every
/// active session of it has reported bit 2 (`pq_reads.note` of /auth/me), in a reading taken
/// in the last ten minutes. An older reading, or none, asks for a new one and the write goes
/// under v1 meanwhile. One session that cannot read v2 (an older app, a script) keeps the
/// account at v1.
enum VaultV2Writes {
    /// `pq_reads` bit: reads Note vault key v2.
    static let readsVaultV2 = 2
    /// How long a reading is trusted.
    static let freshFor: TimeInterval = 10 * 60

    /// Writers on for this build. Tests swap it.
    static var enabled: () -> Bool = {
        InvitationFinisher.pqSealWritersEnabled(apiBase: AppConfiguration.shared.apiBaseURL)
    }

    /// This account's `pq_reads.note`, or nil with no answer (set by AuthManager).
    static var fetchNoteReads: () async -> Int? = { nil }

    static var now: () -> Date = { Date() }

    private static let lock = NSLock()
    private static var reading: (at: Date, note: Int)?
    /// Moved on by `forget`, so an answer asked for before it is dropped.
    private static var generation = 0
    private static var inFlight: Task<Void, Never>?

    /// True when a write under the current vault key may go under v2 now.
    static func allowed() -> Bool {
        guard enabled() else { return false }
        lock.lock()
        let held = reading
        lock.unlock()
        guard let held, now().timeIntervalSince(held.at) < freshFor else {
            refresh()
            return false
        }
        return held.note & readsVaultV2 != 0
    }

    /// A reading from a /auth/me reply this app already holds, checked as this account's.
    static func learned(_ note: Int?) {
        guard let note else { return }
        lock.lock()
        reading = (now(), note)
        lock.unlock()
    }

    /// Ask for a new reading, one at a time.
    static func refresh() {
        lock.lock()
        defer { lock.unlock() }
        guard inFlight == nil else { return }
        let asked = generation
        let fetch = fetchNoteReads
        inFlight = Task.detached {
            let note = await fetch()
            lock.lock()
            if let note, asked == generation { reading = (now(), note) }
            inFlight = nil
            lock.unlock()
        }
    }

    /// Waits for a reading asked for (tests, and a caller that wants the answer first).
    static func settle() async {
        lock.lock()
        let pending = inFlight
        lock.unlock()
        await pending?.value
    }

    /// Forget the reading (a sign-out, or another account).
    static func forget() {
        lock.lock()
        generation += 1
        reading = nil
        lock.unlock()
    }
}
