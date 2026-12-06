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

/// Note vault key v2 (post-quantum): the vault key derived from the account's root, which
/// newer clients of this account wrap content keys and seal items under. A read under this
/// account's current vault key tries v2 right after it, as Note web does; a read under a
/// previous identity's vault key never does. A v2 open counts as the key in use. A write
/// under the current vault key goes under v2 once `VaultV2Writes` allows it
/// (`forWrite`).
enum VaultV2 {
    /// This account's current vault key and its v2, base64, as the Keychain keeps them
    /// (`SDKCrypto.keepVaultKeyV2`). Tests swap it.
    static var keys: () -> (current: String?, v2: String?) = {
        (KeychainService.shared.getString(for: .vaultKey), KeychainService.shared.getString(for: .vaultKeyV2))
    }

    /// v2 when `vaultKey` is this account's current vault key and v2 is kept; else nil.
    static func forCurrent(_ vaultKey: Data) -> Data? {
        let kept = keys()
        guard let currentB64 = kept.current, let current = Data(base64Encoded: currentB64), current == vaultKey,
              let v2B64 = kept.v2, let v2 = Data(base64Encoded: v2B64), v2.count == 32
        else { return nil }
        return v2
    }

    /// The key a write under `vaultKey` goes under: v2 when `vaultKey` is this account's current
    /// vault key, v2 is kept and `VaultV2Writes` allows it; else `vaultKey` itself (v1, or a
    /// previous identity's key, which a write never moves).
    static func forWrite(_ vaultKey: Data) -> Data {
        guard VaultV2Writes.enabled(), let v2 = forCurrent(vaultKey), VaultV2Writes.allowed() else { return vaultKey }
        return v2
    }
}
