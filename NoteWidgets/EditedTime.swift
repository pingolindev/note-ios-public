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

import SwiftUI

/// When a note was last changed: "now", "7 minutes ago", "yesterday",
/// "last month".
///
/// A relative date would count seconds ("6 min, 35 sec"). iOS 18
/// and later move it on by itself, a minute at a time; iOS 17 shows the date
/// and time, which stays true without that.
struct EditedTime: View {
    let date: Date

    var body: some View {
        if #available(iOS 18.0, *) {
            Text(.currentDate, format: .reference(to: date, thresholdField: .year))
        } else {
            Text(date, format: .dateTime.month(.abbreviated).day().hour().minute())
        }
    }
}
