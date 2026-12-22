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

/// The account as a check reads it from /auth/me.
struct StoreAgeAccount: Equatable {
    /// /auth/me's `minor`: nil for an adult.
    let minor: MinorInfo?
}

/// The store age checks (Texas
/// SB 2420, California AB 1043).
///
/// When the App Store says the person is younger than their Pingolin account,
/// the app is held for that account: one screen in place of the notes until
/// they move the account down or sign out. The hold survives a restart as one
/// file holding the account's id and nothing else (`StoreAgeHoldFile`); the
/// screen asks the store again at each open and every minute while it is up,
/// and shows what the fresh answer says. A failed ask never lets it go.
///
/// The store's answer is held in memory only while it is used: to show the
/// screen, and a first launch's answer for ten minutes so a sign-in right
/// after it doesn't ask again. It is never stored, sent or logged. What
/// reaches the server is the group the person chooses and, for a minor's
/// account whose approval covers it, the install's signed app transaction.
///
/// A significant change a parent has to consent to holds the app on one line
/// until the consent comes (it belongs to the Apple Account, not to the
/// Pingolin account); an adult sees Apple's acknowledgment once.
@MainActor
final class StoreAgeCheck: ObservableObject {
    static let shared: StoreAgeCheck = {
        let check = StoreAgeCheck()
        check.restoreHolds()
        return check
    }()

    /// The younger-age screen while the account is held.
    enum Held: Equatable {
        /// Asking the store again.
        case checking
        /// The fresh answer is younger than the account: the store's group, and
        /// the account as /auth/me said.
        case younger(AgeGroup, MinorInfo?)
        /// The ask failed or got no answer: the hold stays.
        case cannotCheck
    }

    @Published private(set) var held: Held?
    /// A significant change waits for a parent's consent.
    @Published private(set) var parentNeeded = false

    /// Whether a screen stands in place of the app.
    var holdsApp: Bool { held != nil || parentNeeded }

    /// Set by the confirm sheet while it is open: the screen's re-asks wait,
    /// so nothing changes under the person typing their password.
    var confirming = false

    // MARK: - What it works with (replaced in tests)

    var store: AgeRangeStore
    var marks: StoreAgeMarksStore
    var holds: StoreAgeHoldStore
    var now: () -> Date = { Date() }
    var signedIn: () -> Bool = { AuthManager.shared.isAuthenticated }
    /// Whether the app has a window in the
    /// foreground: the store is asked only then.
    var inForeground: () -> Bool = { StoreAgePresenter.activeScene() != nil }
    /// The id of the account signed in on this phone.
    var currentAccountId: () -> String? = { KeychainService.shared.getString(for: .userId) }
    /// /auth/me for the account signed in on this phone; nil when it can't be
    /// read now.
    var readAccount: () async -> StoreAgeAccount? = { await StoreAgeCheck.liveAccount() }
    /// The password check of account deletion: a reauth token.
    var reauthenticate: (String) async throws -> String = { try await AuthManager.shared.reauthenticate(password: $0) }
    /// `POST /api/v1/family/lower-age-group`: the account's `minor` after it.
    var lower: (AgeGroup, String) async throws -> MinorInfo? = { group, token in
        try await APIService.shared.lowerAgeGroup(ageGroup: group.rawValue, reauthToken: token).minor
    }
    /// `PUT /api/v1/family/store-install`: whether auth kept it; nil when the
    /// call failed.
    var sendInstall: (String) async -> Bool? = { jws in
        guard let answer = try? await APIService.shared.putStoreInstall(signedAppTransaction: jws) else { return nil }
        return answer.kept == true
    }
    /// auth's `significantChanges`; nil when it can't be read now.
    var significantChanges: () async -> [SignificantChange]? = {
        guard let config = try? await APIService.shared.getAuthConfig() else { return nil }
        return config.significantChanges ?? []
    }
    /// Tells Note's page that the account changed, so it shows its own
    /// waiting screen at once.
    var accountChanged: () -> Void = { WebShellModel.shared.notifyAccountMayHaveChanged() }

    init(store: AgeRangeStore? = nil, marks: StoreAgeMarksStore = StoreAgeMarksFile.shared,
         holds: StoreAgeHoldStore = StoreAgeHoldFile.shared) {
        #if DEBUG
        self.store = store ?? ScenarioAgeRange.fromLaunchArguments() ?? AppStoreAgeRange()
        #else
        self.store = store ?? AppStoreAgeRange()
        #endif
        self.marks = marks
        self.holds = holds
        #if DEBUG
        // The simulator's significant change, in place of auth's list (debug builds only).
        if store == nil, let text = UserDefaults.standard.string(forKey: "StoreAgeTestChange") {
            significantChanges = {
                [SignificantChange(id: "debug-change", effectiveAt: "2026-01-01T00:00:00Z", description: text)]
            }
        }
        #endif
    }

    /// At start-up, before anything is shown: what a restart must not lose.
    /// The hold of the account signed in on this phone, and a significant
    /// change still waiting for a parent.
    func restoreHolds() {
        if let holdId = holds.read(), let me = currentAccountId(), CanonicalId.same(holdId, me) {
            held = .checking
        }
        if marks.read().pendingChange != nil { parentNeeded = true }
    }

    // MARK: - The age check

    private var running = false
    private var signInQueued = false
    private var rechecking = false
    /// A first launch's answer, for a sign-in within ten minutes.
    private var firstLaunchAnswer: (answer: StoreAgeRules.Answer, at: Date)?

    /// Starts what a trigger calls for, one after the other so no two of the
    /// store's sheets meet: the age check, then any significant change.
    func trigger(_ trigger: StoreAgeRules.Trigger) {
        Task {
            await handle(trigger)
            await checkChanges()
        }
    }

    /// The check a trigger calls for, run to its end. A held account is asked
    /// again instead; a sign-in while a check runs waits for it.
    func handle(_ trigger: StoreAgeRules.Trigger) async {
        guard inForeground() else { return }
        if running {
            if trigger == .signIn { signInQueued = true }
            return
        }
        if held != nil || holds.read() != nil {
            await recheckHold()
            if held != nil { return }
        }
        guard store.supported,
              let check = StoreAgeRules.check(for: trigger, signedIn: signedIn(), marks: marks.read(), now: now())
        else { return }
        running = true
        await run(check)
        running = false
        if signInQueued {
            signInQueued = false
            if held == nil, signedIn() { await handle(.signIn) }
        }
        await runWantedChangeCheck()
    }

    private func run(_ check: StoreAgeRules.Check) async {
        var answer: StoreAgeRules.Answer?
        var askedAt: Date?
        if check == .signIn, let first = firstLaunchAnswer,
           StoreAgeRules.reusesFirstLaunchAnswer(askedAt: first.at, now: now()) {
            answer = first.answer
            askedAt = first.at
        } else {
            // An error records nothing: the next trigger tries again.
            guard let eligible = await store.isEligible() else { return }
            if eligible {
                let at = now()
                // Not asked (no window by then), or an error: nothing recorded.
                guard let asked = await store.requestAgeRange(), asked != .failed else { return }
                answer = asked
                askedAt = at
                if check == .firstLaunch { keepFirstLaunchAnswer(asked, at: at) }
            }
        }

        var storeGroup: AgeGroup?
        if case .group(let group)? = answer { storeGroup = group }
        // A sign-in and the first launch send a wanted install again whatever
        // the store said; the yearly check when it asked.
        let refreshInstall = check != .yearly || askedAt != nil
        var account: StoreAgeAccount?
        if signedIn(), storeGroup != nil || refreshInstall {
            account = await readAccount()
            // Without the account's group nothing can be compared: nothing is
            // recorded, and the next trigger asks again.
            if account == nil, storeGroup != nil { return }
        }
        settle(check, askedAt: askedAt)
        if let account { await installCheck(minor: account.minor, refresh: refreshInstall) }

        guard let storeGroup, let account, signedIn(),
              let target = StoreAgeRules.younger(store: storeGroup, account: StoreAgeRules.accountGroup(account.minor))
        else { return }
        if let id = currentAccountId() { holds.write(id) }
        held = .younger(target, account.minor)
    }

    private func keepFirstLaunchAnswer(_ answer: StoreAgeRules.Answer, at: Date) {
        firstLaunchAnswer = (answer, at)
        // Dropped once it can no longer serve a sign-in.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(StoreAgeRules.firstLaunchReuse))
            if let self, self.firstLaunchAnswer?.at == at { self.firstLaunchAnswer = nil }
        }
    }

    /// Writes what the phone keeps for a check that reached the store: the
    /// first-launch mark, and the time of an ask the store answered.
    private func settle(_ check: StoreAgeRules.Check, askedAt: Date?) {
        var kept = marks.read()
        let before = kept
        if check == .firstLaunch { kept.launchedBefore = true }
        if let askedAt { kept.lastAsk = askedAt }
        if kept != before { marks.write(kept) }
    }

    // MARK: - The hold

    /// The screen's re-ask, at each open and every minute while it is up: the
    /// store is asked again and the screen shows what the fresh answer says.
    /// The same group or older lets the hold go; a failure keeps it.
    func recheckHold() async {
        guard !confirming, !rechecking, inForeground() else { return }
        let holdId = holds.read()
        guard holdId != nil || held != nil else { return }
        // Signed out, or another account's: the hold goes (a sign-out takes it;
        // this is the backstop). An id that can't be read decides nothing.
        guard signedIn() else { return release() }
        if let holdId, let me = currentAccountId(), !CanonicalId.same(holdId, me) { return release() }
        rechecking = true
        defer { rechecking = false }
        if held == nil { held = .checking }

        var fresh: (AgeGroup, StoreAgeAccount)?
        if store.supported, await store.isEligible() == true, let answer = await store.requestAgeRange() {
            if answer != .failed { settleAsk() }
            if case .group(let group) = answer, let account = await readAccount() { fresh = (group, account) }
        }
        // Moved down, signed out, or a confirm opened meanwhile: that decides.
        guard held != nil, !confirming, signedIn() else { return }
        guard let fresh else {
            held = .cannotCheck
            return
        }
        let (group, account) = fresh
        if let target = StoreAgeRules.younger(store: group, account: StoreAgeRules.accountGroup(account.minor)) {
            held = .younger(target, account.minor)
        } else {
            release()
            await runWantedChangeCheck()
        }
    }

    /// The time of an ask the store answered, for the yearly check.
    private func settleAsk() {
        var kept = marks.read()
        kept.lastAsk = now()
        marks.write(kept)
    }

    private func release() {
        holds.remove()
        held = nil
    }

    // MARK: - The screen's two ways out

    /// "Change this account to …", after the password: the account moves down
    /// to the store's group. Nil when done (the hold goes, and Note's page
    /// shows its waiting screen or the notes), else the line to show.
    func changeAccount(password: String) async -> String? {
        guard case .younger(let target, let shownMinor)? = held else { return nil }
        let token: String
        do {
            token = try await reauthenticate(password)
        } catch {
            // As in account deletion: a wrong password is said as such.
            return error.plainText
        }
        var minor = shownMinor
        do {
            minor = try await lower(target, token)
        } catch let refused as APIError where refused.code == "age_group_not_lower" {
            // Not younger than the account is now: the change is done all the same.
        } catch let refused as APIError where refused.code == "guardian_held" {
            return StoreAgeCopy.guardianHeld
        } catch {
            // 401 reauth_required included: the password is asked again.
            return StoreAgeCopy.failed
        }
        release()
        accountChanged()
        let account = await readAccount()
        await installCheck(minor: account?.minor ?? minor, refresh: false)
        await runWantedChangeCheck()
        return nil
    }

    /// The session ended (the screen's "Sign out", or any other end): the
    /// account's hold goes with it, and so does the install's kept flag. A
    /// significant change's hold stays: the consent belongs to the Apple
    /// Account. The next sign-in checks again.
    func signedOut() {
        release()
        var kept = marks.read()
        if kept.installKept {
            kept.installKept = false
            marks.write(kept)
        }
        Task { await runWantedChangeCheck() }
    }

    // MARK: - The store install

    private var sendingInstall = false

    /// An /auth/me the app read anyway (the launch's session check): a wanted
    /// install not kept yet is sent now.
    func accountSeen(_ minor: MinorInfo?) {
        Task { await installCheck(minor: minor, refresh: false) }
    }

    /// Sends this install's signed app transaction when the account's approval
    /// covers keeping it and auth hasn't kept it from this install yet, or a
    /// check sends it again. The phone keeps only whether it was kept, never
    /// the id. "Not yet" (a parent who hasn't agreed to the notice that covers
    /// it) keeps nothing, and the next launch sends it again.
    func installCheck(minor: MinorInfo?, refresh: Bool) async {
        var kept = marks.read()
        guard minor?.storeInstallWanted == true else {
            if kept.installKept {
                kept.installKept = false
                marks.write(kept)
            }
            return
        }
        guard StoreAgeRules.sendsInstall(minor: minor, kept: kept.installKept, refresh: refresh),
              !sendingInstall else { return }
        sendingInstall = true
        defer { sendingInstall = false }
        guard let facts = await store.appTransaction(), !facts.jws.isEmpty,
              await sendInstall(facts.jws) == true else { return }
        kept = marks.read()
        kept.installKept = true
        marks.write(kept)
    }

    // MARK: - Significant changes

    private var checkingChanges = false
    /// Set when an answer arrives during a change check: it runs once more.
    private var changesAgain = false
    /// A change check asked for while the age check ran or its screen was up:
    /// one sheet at a time, and the account first.
    private var changesWanted = false
    /// Approved descriptions not yet matched to a change of auth's list.
    private var approvedDescriptions: Set<String> = []
    /// auth's list as last read, for "Ask a parent".
    private var lastChanges: [SignificantChange] = []
    private var listening = false

    /// Listens for parents' answers for the life of the app.
    func startListening() {
        guard !listening else { return }
        listening = true
        let answers = store.parentAnswers()
        Task { [weak self] in
            for await answer in answers {
                await self?.parentAnswered(answer)
            }
        }
    }

    func parentAnswered(_ answer: ParentAnswer) async {
        // Declined: the same screen stays.
        guard answer.approved else { return }
        approvedDescriptions.insert(answer.description)
        await checkChanges()
    }

    /// "Ask a parent": the question of the change waiting, sent again.
    func askParentAgain() async {
        guard let pending = marks.read().pendingChange else { return }
        if !lastChanges.contains(where: { $0.id == pending }), let list = await significantChanges() {
            lastChanges = list
        }
        guard let change = lastChanges.first(where: { $0.id == pending }) else { return }
        _ = await store.askParent(change.description)
    }

    /// Asks, where Apple says a significant change needs it: a parent's
    /// consent (the app holds until it comes) or an adult's acknowledgment. In
    /// the foreground, signed in or not.
    func checkChanges() async {
        guard inForeground() else { return }
        guard !running, held == nil else {
            changesWanted = true
            return
        }
        guard !checkingChanges else {
            changesAgain = true
            return
        }
        checkingChanges = true
        repeat {
            changesAgain = false
            await checkChangesOnce()
        } while changesAgain
        checkingChanges = false
    }

    private func runWantedChangeCheck() async {
        guard changesWanted, !running, held == nil else { return }
        changesWanted = false
        await checkChanges()
    }

    private func checkChangesOnce() async {
        // Apple couldn't say: whatever is held stays.
        guard let rule = await store.changeRule() else { return }
        if rule == .notRequired {
            var kept = marks.read()
            if kept.pendingChange != nil {
                kept.pendingChange = nil
                marks.write(kept)
            }
            parentNeeded = false
            return
        }
        // The install date or the list can't be read now: nothing changes.
        guard let facts = await store.appTransaction(), let list = await significantChanges() else { return }
        lastChanges = list
        var kept = marks.read()
        let before = kept
        for change in list where approvedDescriptions.contains(change.description)
            && !kept.answeredChanges.contains(change.id) {
            kept.answeredChanges.append(change.id)
        }
        let pending = StoreAgeRules.pendingChanges(list, installedAt: facts.originalPurchaseDate,
                                                   answered: Set(kept.answeredChanges), now: now())
        if rule == .parentalConsent, let next = pending.first {
            let firstAsk = kept.pendingChange != next.id
            kept.pendingChange = next.id
            if kept != before { marks.write(kept) }
            parentNeeded = true
            // Asked once on its own; "Ask a parent" sends it again.
            if firstAsk { _ = await store.askParent(next.description) }
            return
        }
        kept.pendingChange = nil
        if kept != before { marks.write(kept) }
        parentNeeded = false
        guard rule == .adultNotification else { return }
        for change in pending {
            guard await store.showAcknowledgment(change.description) else { break }
            var answered = marks.read()
            if !answered.answeredChanges.contains(change.id) { answered.answeredChanges.append(change.id) }
            marks.write(answered)
        }
    }

    // MARK: - The live account

    /// /auth/me's `minor`, only for the account this phone is signed in to.
    static func liveAccount() async -> StoreAgeAccount? {
        guard let me = try? await APIService.shared.getMe(),
              let stored = KeychainService.shared.getString(for: .userId),
              CanonicalId.same(me.id, stored) else { return nil }
        return StoreAgeAccount(minor: me.minor)
    }
}
