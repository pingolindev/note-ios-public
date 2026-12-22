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

/// An age group as auth names it on the wire.
enum AgeGroup: String, CaseIterable, Comparable {
    case under13 = "under_13"
    case from13to15 = "13_15"
    case from16to17 = "16_17"
    case adult = "18_plus"

    private var rank: Int {
        switch self {
        case .under13: return 0
        case .from13to15: return 1
        case .from16to17: return 2
        case .adult: return 3
        }
    }

    static func < (a: AgeGroup, b: AgeGroup) -> Bool { a.rank < b.rank }
}

/// The store age checks: when the app asks the App Store
/// for the age range, what it does with the answer, and
/// the significant changes a parent consents to. Pure,
/// so every rule is tested without the store.
///
/// The rule for all of it: the younger age applies, a store never
/// moves anyone up, and the store's answer never leaves the phone.
enum StoreAgeRules {
    /// What the store said, held only while it is being used.
    enum Answer: Equatable {
        /// The age range was shared; its group.
        case group(AgeGroup)
        /// The person declined to share: an answer, and nothing happens.
        case declined
        /// An error: nothing happens and nothing is recorded, so the next
        /// trigger asks again.
        case failed
    }

    /// The store's group from the lower bound of the age range Apple
    /// shared: no lower bound (below the lowest gate) or below 13 is under
    /// 13, then 13 to 15, 16 to 17, 18 or older. A region with other bands
    /// is read by its lower bound too: the youngest the answer allows.
    static func storeGroup(lowerBound: Int?) -> AgeGroup {
        guard let lowerBound, lowerBound >= 13 else { return .under13 }
        if lowerBound < 16 { return .from13to15 }
        if lowerBound < 18 { return .from16to17 }
        return .adult
    }

    /// The account's group from /auth/me's `minor`: none is 18 or older (an
    /// adult, or an account from before age groups). A child's account whose
    /// group this app can't read is taken as the youngest, so a store can never
    /// read as younger than it.
    static func accountGroup(_ minor: MinorInfo?) -> AgeGroup {
        guard let minor else { return .adult }
        return minor.ageGroup.flatMap { AgeGroup(rawValue: $0.lowercased()) } ?? .under13
    }

    /// The younger-age screen's group, or nil when the store's group is the same
    /// as the account's or older: then nothing happens, and the app never
    /// suggests moving up.
    static func younger(store: AgeGroup, account: AgeGroup) -> AgeGroup? {
        store < account ? store : nil
    }

    /// Whether this account is waiting for a parent: anything but "approved".
    static func waitingForParent(_ minor: MinorInfo) -> Bool {
        minor.state?.lowercased() != "approved"
    }

    /// The confirm text before a move down, by what the account is
    /// now. Moving to under 13 ends an approval for an older group
    /// (it has no card check), so it reads as an adult's move does.
    static func confirmText(minor: MinorInfo?, target: AgeGroup) -> String {
        guard let minor else { return StoreAgeCopy.confirmEndsConsent }
        if waitingForParent(minor) { return StoreAgeCopy.confirmWaiting }
        return target == .under13 ? StoreAgeCopy.confirmEndsConsent : StoreAgeCopy.confirmApprovalStays
    }

    /// Whether to send this install's signed app transaction:
    /// /auth/me's `minor` says `store_install_wanted` (the
    /// approval in force covers keeping it), and auth hasn't
    /// kept it from this install yet, or a check sends it again.
    static func sendsInstall(minor: MinorInfo?, kept: Bool, refresh: Bool) -> Bool {
        minor?.storeInstallWanted == true && (refresh || !kept)
    }

    // MARK: - When the app asks

    /// What starts a check: the app opening, coming back to the foreground, or
    /// a sign-in.
    enum Trigger: Equatable {
        case launch, foreground, signIn
    }

    /// Which check a trigger starts.
    enum Check: Equatable {
        /// The first launch after install, signed in or not.
        case firstLaunch
        /// Each sign-in.
        case signIn
        /// Signed in, when the last ask was a year ago or more, or the store
        /// has answered none yet on this phone (Apple said the age features
        /// don't apply so far, or every ask failed). Not eligible records no
        /// ask: eligibility is read again at the next open, so the first day
        /// Apple says yes (California from 1 January 2027, say) asks.
        case yearly
    }

    /// A year, counted as 365 days.
    static let askInterval: TimeInterval = 365 * 24 * 60 * 60
    /// How long a first-launch answer serves a sign-in in the same process.
    static let firstLaunchReuse: TimeInterval = 10 * 60

    /// The check a trigger starts, or nil for none.
    static func check(for trigger: Trigger, signedIn: Bool, marks: StoreAgeMarks, now: Date) -> Check? {
        if trigger == .signIn { return .signIn }
        if !marks.launchedBefore { return .firstLaunch }
        guard signedIn else { return nil }
        guard let last = marks.lastAsk else { return .yearly }
        // A last ask more than a day in the future was made under a wrong clock.
        if last.timeIntervalSince(now) > 24 * 60 * 60 { return .yearly }
        return now.timeIntervalSince(last) >= askInterval ? .yearly : nil
    }

    /// Whether a sign-in uses the first launch's answer instead of asking:
    /// asked in this process less than ten minutes ago.
    static func reusesFirstLaunchAnswer(askedAt: Date?, now: Date) -> Bool {
        guard let askedAt else { return false }
        let age = now.timeIntervalSince(askedAt)
        return age >= 0 && age < firstLaunchReuse
    }

    // MARK: - Significant changes

    /// What Apple requires for a significant change, by
    /// `requiredRegulatoryFeatures` (iOS 26.4 and later).
    enum ChangeRule: Equatable {
        /// A parent consents through PermissionKit; until then the app shows
        /// one line and nothing else.
        case parentalConsent
        /// An adult sees Apple's acknowledgment sheet once.
        case adultNotification
        /// Nothing to do.
        case notRequired
    }

    /// The changes this phone still has to ask about, oldest first: in effect
    /// now, made after the app's first install on this Apple Account (someone
    /// who installed after a change has it already), and not answered on this
    /// phone.
    static func pendingChanges(_ changes: [SignificantChange], installedAt: Date, answered: Set<String>,
                               now: Date) -> [SignificantChange] {
        changes
            .filter { change in
                guard let effective = change.effectiveDate else { return false }
                return effective > installedAt && effective <= now && !answered.contains(change.id)
                    && !change.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            .sorted { ($0.effectiveDate ?? .distantPast) < ($1.effectiveDate ?? .distantPast) }
    }
}

/// The words of the store age screens.
/// Nothing about how the store knows,
/// and never a link to Apple's settings.
enum StoreAgeCopy {
    /// A whole sentence per group, so each language can word it its own way.
    static func title(_ group: AgeGroup) -> String {
        switch group {
        case .under13: return String(localized: "Your Apple Account says you're under 13.")
        case .from13to15: return String(localized: "Your Apple Account says you're 13 to 15.")
        case .from16to17: return String(localized: "Your Apple Account says you're 16 or 17.")
        case .adult: return ""
        }
    }
    static var text: String { String(localized: "This Pingolin account is set up for someone older.") }
    static func change(_ group: AgeGroup) -> String {
        switch group {
        case .under13: return String(localized: "Change this account to under 13")
        case .from13to15: return String(localized: "Change this account to 13 to 15")
        case .from16to17: return String(localized: "Change this account to 16 or 17")
        case .adult: return ""
        }
    }
    static var signOut: String { String(localized: "Sign out") }
    static var confirmEndsConsent: String {
        String(localized: "A parent will need to approve this account. You'll leave your circles, and circles you started will end.")
    }
    static var confirmWaiting: String { String(localized: "A parent will need to approve this account.") }
    static var confirmApprovalStays: String { String(localized: "Your parent's approval stays.") }
    static var confirm: String { String(localized: "Change") }
    static var cancel: String { String(localized: "Cancel") }
    static var failed: String { String(localized: "Something went wrong. Try again.") }
    /// auth's words for a guardian-held account, which can't be moved by its holder.
    static var guardianHeld: String { String(localized: "Ask the person who set up this account.") }
    static var parentNeeded: String { String(localized: "A parent needs to approve the latest changes.") }
    /// Sends the significant change's question to a parent again.
    static var askParent: String { String(localized: "Ask a parent") }
    /// The younger-age screen when the store's answer can't be had: the hold stays.
    static var cannotCheck: String { String(localized: "Can't check right now. Try again when you're online.") }
}

/// One entry of auth's public `GET /api/config`
/// `significantChanges`: its id, when it takes
/// effect, and what parents are shown.
struct SignificantChange: Decodable, Equatable {
    let id: String
    /// RFC 3339, as auth writes it.
    let effectiveAt: String
    let description: String

    var effectiveDate: Date? { Self.date(effectiveAt) }

    /// An RFC 3339 time, with or without fractions of a second.
    static func date(_ text: String) -> Date? {
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: text) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text)
    }
}

/// What the phone keeps for the store checks, and nothing else: the
/// first-launch mark, the time of the last ask, the significant changes
/// approved or acknowledged here and the one waiting for a parent, and
/// whether auth kept this install's app transaction for the account
/// signed in. Never the store's answer, and never the install's id.
struct StoreAgeMarks: Codable, Equatable {
    var launchedBefore = false
    var lastAsk: Date?
    var answeredChanges: [String] = []
    var pendingChange: String?
    var installKept = false

    init(launchedBefore: Bool = false, lastAsk: Date? = nil, answeredChanges: [String] = [],
         pendingChange: String? = nil, installKept: Bool = false) {
        self.launchedBefore = launchedBefore
        self.lastAsk = lastAsk
        self.answeredChanges = answeredChanges
        self.pendingChange = pendingChange
        self.installKept = installKept
    }

    private enum CodingKeys: String, CodingKey {
        case launchedBefore, lastAsk, answeredChanges, pendingChange, installKept
    }

    /// Each field on its own: a file from an earlier build reads with the
    /// fields it lacks at their defaults.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        launchedBefore = (try? c.decodeIfPresent(Bool.self, forKey: .launchedBefore)) ?? false
        lastAsk = (try? c.decodeIfPresent(Date.self, forKey: .lastAsk)) ?? nil
        answeredChanges = (try? c.decodeIfPresent([String].self, forKey: .answeredChanges)) ?? []
        pendingChange = (try? c.decodeIfPresent(String.self, forKey: .pendingChange)) ?? nil
        installKept = (try? c.decodeIfPresent(Bool.self, forKey: .installKept)) ?? false
    }
}
