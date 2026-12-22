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

/// Words a server's push names by their English (the APNs alert's `loc-key`):
/// iOS shows this catalog's words for the key, in the language the app shows,
/// and a build without the entry shows the key itself, which is the English.
/// The server keeps the English body in the payload too. Listed here so the
/// catalog keeps them while no screen of the app uses them.
enum ServerPushWords {
    /// The `finish_shares` alert's body (the server's
    /// `FINISH_ALERT_BODY`): the notification extension rewrites it to say who
    /// can now open what, and leaves it when it finished nothing.
    static let finishShares: LocalizedStringResource = "Someone you invited has joined Pingolin."
}
