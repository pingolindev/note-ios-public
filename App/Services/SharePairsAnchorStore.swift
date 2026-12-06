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

/// Requiring signature pairs for Note's shares, from each item's anchor.
protocol SharePairsAnchor {
    /// Whether a seal of `itemId` at `generation` needs its ML-DSA half here.
    func halfRequired(_ itemId: String, _ generation: UInt32) -> Bool
    /// A seal of `itemId` at `generation` came with a half that verified: the anchor comes down to it.
    func noteVerifiedHalf(_ itemId: String, _ generation: UInt32)
}

/// Per account and item (a note or a notebook), the lowest content-key generation at which this
/// phone saw a share seal whose ML-DSA half verified under the sender's pinned ML-DSA key. From it
/// on, the native inbox sets a seal without its half aside (the box stands) or, for a seal alone,
/// opens nothing; below it, the Ed25519 half decides, as before. It only goes down and comes from
/// nothing but a verified half. Kept like the pins (SenderKeyPinStore): one blob per account in
/// `UserDefaults`, bound by `switchUser`, every account's kept at sign-out. Unbound, nothing is
/// required and nothing kept.
final class SharePairsAnchorStore: SharePairsAnchor {
    static let shared = SharePairsAnchorStore()

    private let defaults: UserDefaults
    private let queue = DispatchQueue(label: "com.pingolin.note.share-pairs-from")
    private var account: String?
    private let storageKey = "pingolin.note.pairs_from"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Binds the store to `userId`'s anchors (its one form; an id that isn't a UUID binds none).
    func switchUser(_ userId: String?) {
        let id = CanonicalId.of(userId)
        queue.sync { account = id }
    }

    /// Sign-out: unbinds. Every account's anchors stay, as the pins do.
    func reset() {
        queue.sync { account = nil }
    }

    /// Must be called on `queue`.
    private func anchors(_ account: String) -> [String: UInt32] {
        guard let data = defaults.data(forKey: "\(storageKey).\(account)"),
              let map = try? JSONDecoder().decode([String: UInt32].self, from: data) else { return [:] }
        return map
    }

    func halfRequired(_ itemId: String, _ generation: UInt32) -> Bool {
        queue.sync {
            guard let account, let item = CanonicalId.of(itemId), let from = anchors(account)[item] else { return false }
            return generation >= from
        }
    }

    func noteVerifiedHalf(_ itemId: String, _ generation: UInt32) {
        queue.sync {
            guard let account, let item = CanonicalId.of(itemId) else { return }
            var map = anchors(account)
            if let from = map[item], from <= generation { return }
            map[item] = generation
            if let data = try? JSONEncoder().encode(map) {
                defaults.set(data, forKey: "\(storageKey).\(account)")
            }
        }
    }
}
