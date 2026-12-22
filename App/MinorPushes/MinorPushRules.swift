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

/// The kinds of notification a minor turns on: Note's
/// `Reminder` pushes, and its shares (`ShareInvite`,
/// `NotebookInvite`, `FinishShares`).
enum MinorPushKind: String, CaseIterable {
    case reminders
    case sharedNotes = "shared_notes"
}

/// Notifications for a minor whose device is in Vermont (9 V.S.A.
/// 2449d(a)(1)(H), 2449f(a)(5)): each kind off until the minor
/// turns it on, and none from 00:00 until 06:01 America/New_York.
/// The server holds the pushes; these are the rules for what the
/// app posts itself. Pure, so each is tested on its own.
enum MinorPushRules {
    /// Vermont's one zone.
    static let vermontZone = TimeZone(identifier: "America/New_York")!

    private static var vermontCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = vermontZone
        return calendar
    }

    /// Whether `date` falls in [00:00, 06:01) in Vermont: the statute's
    /// "between 12:00 midnight and 6:00 a.m.", 06:00 itself included.
    static func night(_ date: Date) -> Bool {
        let time = vermontCalendar.dateComponents([.hour, .minute], from: date)
        let hour = time.hour ?? 0
        return hour < 6 || (hour == 6 && (time.minute ?? 0) == 0)
    }

    /// 06:01 in Vermont on the day of `date`: when what the night held may
    /// show. Meant for a `date` in the night.
    static func morning(of date: Date) -> Date {
        var day = vermontCalendar.dateComponents([.year, .month, .day], from: date)
        day.hour = 6
        day.minute = 1
        day.second = 0
        return vermontCalendar.date(from: day) ?? date
    }

    /// What becomes of a notification the app would post at `date`.
    enum Post: Equatable {
        /// As anyone's.
        case asIs
        /// Held until this time (a reminder that falls in the night).
        case at(Date)
        /// Not posted.
        case never
    }

    /// The rule for one notification of `kind` at `date`. For a minor whose
    /// device is in Vermont: nothing of a kind they haven't turned on; in the
    /// night, a reminder waits for 06:01 and anything else is dropped, as the
    /// server drops a held push. For everyone else it is posted as usual.
    static func post(_ kind: MinorPushKind, vermontMinor: Bool, kindsOn: Set<String>, at date: Date) -> Post {
        guard vermontMinor else { return .asIs }
        guard kindsOn.contains(kind.rawValue) else { return .never }
        guard night(date) else { return .asIs }
        return kind == .reminders ? .at(morning(of: date)) : .never
    }

    /// How often the network answer is asked at most.
    static let checkEvery: TimeInterval = 30 * 60

    /// Whether to ask again: never asked, half an hour since, or a last check
    /// in the future (a clock moved back).
    static func checkDue(lastCheck: Date?, now: Date) -> Bool {
        guard let lastCheck else { return true }
        if lastCheck.timeIntervalSince(now) > 60 { return true }
        return now.timeIntervalSince(lastCheck) >= checkEvery
    }

    /// The `vermont` the device snapshot gives the page (`window.__pingolinDevice`),
    /// which the page prefers over the server's inside the app: a minor's
    /// answer, never known being not in Vermont; nothing for anyone else.
    static func snapshotValue(minor: Bool?, vermont: Bool?) -> Bool? {
        minor == true ? (vermont ?? false) : nil
    }

    /// The `vermont` a push registration carries: a minor's answer;
    /// for an account no longer a minor that last said true, false
    /// once; otherwise nothing. Never known is no answer to give.
    static func registrationValue(minor: Bool?, vermont: Bool?, reported: Bool?) -> Bool? {
        if minor == true { return vermont }
        return reported == true ? false : nil
    }
}
