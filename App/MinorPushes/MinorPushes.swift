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
import UIKit
import UserNotifications

/// Whether this device is in Vermont, for an
/// account under 18, and what that means for
/// the notifications the app posts itself.
///
/// Only for a minor (/auth/me `minor`): an adult's app never asks. Note never
/// reads location: it asks the region Worker, which answers one yes or no
/// from the connection, at sign-in, at each start and return to the
/// foreground, and with the background polling, at most every half hour.
/// The answer goes to note-backend with the APNs registration, again when it
/// changes; note-workers holds the pushes. The device keeps the last answer,
/// when it was asked, what the registration last carried, and the kinds the
/// minor turned on. Can't tell: the last answer stands; never known: not in
/// Vermont. A sign-out forgets it all.
@MainActor
final class MinorPushes {
    static let shared = MinorPushes()

    struct State: Codable, Equatable {
        /// The account this is about; another account starts afresh.
        var account: String?
        var minor: Bool?
        var vermont: Bool?
        var checkedAt: Date?
        /// The `vermont` the APNs registration last carried.
        var reported: Bool?
        var kindsOn: [String] = []
    }

    // MARK: - What it works with (replaced in tests)

    var load: () -> State? = {
        guard let data = UserDefaults.standard.data(forKey: MinorPushes.stateKey) else { return nil }
        return try? JSONDecoder().decode(State.self, from: data)
    }
    var save: (State?) -> Void = { state in
        if let state, let data = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(data, forKey: MinorPushes.stateKey)
        } else {
            UserDefaults.standard.removeObject(forKey: MinorPushes.stateKey)
        }
    }
    var now: () -> Date = { Date() }
    var signedIn: () -> Bool = { AuthManager.shared.isAuthenticated }
    var accountId: () -> String? = { CanonicalId.of(KeychainService.shared.getString(for: .userId)) }
    /// Whether /auth/me says `minor`; nil when it can't be read.
    var readMinor: () async -> Bool? = {
        guard let me = try? await APIService.shared.getMe() else { return nil }
        return me.minor != nil
    }
    /// The region Worker's answer; nil when it can't be read.
    var askWorker: () async -> Bool? = { try? await APIService.shared.getVermont() }
    /// note-backend's `minor_pushes_on`; nil when it can't be read.
    var readKinds: () async -> [String]? = {
        guard let prefs = try? await APIService.shared.getNotificationPreferences() else { return nil }
        return prefs.minorPushesOn ?? []
    }
    /// Sends `vermont` with the APNs registration; false when there is none to
    /// send it with (polling, or no token yet: it goes with the next one).
    var report: (Bool) async -> Bool = { await PushNotificationManager.shared.reregister(vermont: $0) }
    var authorizationStatus: () async -> UNAuthorizationStatus = {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }
    /// The app's usual permission request and registration.
    var askPermission: () async -> Void = { await PushNotificationManager.shared.requestAuthorization() }
    /// A registration without asking for permission (APNs gives a token for
    /// pushes nobody sees), so the server knows the device and holds for it.
    var registerQuietly: () -> Void = {
        if AppConfiguration.shared.pushDeliveryMode == .apns {
            UIApplication.shared.registerForRemoteNotifications()
        }
    }
    /// Hands the page the device snapshot again, with the new answer.
    var snapshotChanged: () -> Void = { WebShellModel.shared.refreshDeviceSnapshot() }

    nonisolated static let stateKey = "minor_pushes.state"

    /// The refresh under way, which a second caller waits for.
    private var inFlight: Task<Void, Never>?

    // MARK: - The state

    /// This account's state, a fresh one for another account.
    private func current() -> State {
        let id = accountId()
        if let kept = load(), kept.account == id { return kept }
        return State(account: id)
    }

    private func update(_ change: (inout State) -> Void) {
        var state = current()
        change(&state)
        save(state)
    }

    /// A minor whose device's last answer is Vermont: the
    /// app's own notifications follow the Vermont rules.
    var vermontMinor: Bool {
        let state = current()
        return state.minor == true && state.vermont == true
    }

    var kindsOn: Set<String> { Set(current().kindsOn) }

    /// What becomes of a notification of `kind` the app would post at `date`.
    func post(_ kind: MinorPushKind, at date: Date? = nil) -> MinorPushRules.Post {
        MinorPushRules.post(kind, vermontMinor: vermontMinor, kindsOn: kindsOn, at: date ?? now())
    }

    // MARK: - When it asks

    /// An /auth/me the app read anyway (the launch's session check).
    func accountSeen(_ minor: MinorInfo?) {
        update { $0.minor = minor != nil }
    }

    /// At sign-in (`force`), each start and return to the foreground, and the
    /// background polling: the network answer at most every half hour, for a
    /// minor only, and the change sent. A minor's kinds are read at every
    /// foreground while the device is in Vermont, so the app's own gate
    /// follows the switches the page shows.
    func refresh(force: Bool = false) async {
        if let inFlight {
            await inFlight.value
            if !force { return }
        }
        let task = Task { await self.check(force: force) }
        inFlight = task
        await task.value
        if inFlight == task { inFlight = nil }
    }

    private func check(force: Bool) async {
        guard signedIn() else { return }
        var state = current()
        // A known adult costs nothing: the launch's session check says
        // `minor` anyway (`accountSeen`), and a sign-in asks again.
        if !force, state.minor == false, state.reported != true { return }
        if force || MinorPushRules.checkDue(lastCheck: state.checkedAt, now: now()) {
            if let minor = await readMinor() { state.minor = minor }
            if state.minor == true {
                if let answer = await askWorker() { state.vermont = answer }
                if state.vermont == true, let kinds = await readKinds() { state.kindsOn = kinds }
            } else if state.minor == false {
                // No longer a minor: nothing is asked any more.
                state.vermont = nil
                state.kindsOn = []
            }
            state.checkedAt = now()
        } else if state.minor == true, state.vermont == true, let kinds = await readKinds() {
            state.kindsOn = kinds
        }
        guard signedIn(), state.account == accountId() else { return }
        let shownBefore = MinorPushRules.snapshotValue(minor: current().minor, vermont: current().vermont)
        save(state)
        if MinorPushRules.snapshotValue(minor: state.minor, vermont: state.vermont) != shownBefore { snapshotChanged() }
        await reportIfChanged()
    }

    /// The page turned a kind on (its `notifications` nudge, a minor
    /// in Vermont): the kinds are read again, then the system
    /// permission asked, the one moment a minor in Vermont is asked.
    func kindTurnedOn() async {
        if let kinds = await readKinds() { update { $0.kindsOn = kinds } }
        if !kindsOn.isEmpty, await authorizationStatus() == .notDetermined {
            await askPermission()
        }
    }

    /// The `vermont` of the device snapshot, read from what this device keeps
    /// for the account signed in: callable from the shell's snapshot refresh
    /// whatever thread it runs on.
    nonisolated static func storedSnapshotValue(defaults: UserDefaults = .standard,
                                                accountId: String? = nil) -> Bool? {
        guard let data = defaults.data(forKey: stateKey),
              let state = try? JSONDecoder().decode(State.self, from: data) else { return nil }
        let account = accountId ?? CanonicalId.of(KeychainService.shared.getString(for: .userId))
        guard state.account == account else { return nil }
        return MinorPushRules.snapshotValue(minor: state.minor, vermont: state.vermont)
    }

    /// The `vermont` an APNs registration carries now.
    func registrationValue() -> Bool? {
        let state = current()
        return MinorPushRules.registrationValue(minor: state.minor, vermont: state.vermont, reported: state.reported)
    }

    /// Whether a registration has something new to say.
    var reportPending: Bool {
        guard let value = registrationValue() else { return false }
        return value != current().reported
    }

    /// A registration carrying `vermont` went through.
    func registered(vermont: Bool?) {
        guard let vermont else { return }
        update { $0.reported = vermont }
    }

    private func reportIfChanged() async {
        guard reportPending, let value = registrationValue() else { return }
        if await report(value) { registered(vermont: value) }
    }

    /// The app's ask for notification permission: never for a minor whose
    /// device is in Vermont until they turned a kind on. Then the device only
    /// registers, unprompted, so the server knows it and holds its pushes,
    /// and the page shows the switches. Everyone else gets the usual ask.
    func prepareNotifications() async {
        await refresh()
        if vermontMinor, kindsOn.isEmpty, await authorizationStatus() == .notDetermined {
            registerQuietly()
            return
        }
        await askPermission()
    }

    /// A sign-in: asked at once.
    func didSignIn() {
        Task { await refresh(force: true) }
    }

    /// Back in the foreground: the check when due, and the permission ask once
    /// the minor turned a kind on (in the page's settings) without one yet.
    func foreground() async {
        await refresh()
        if vermontMinor, !kindsOn.isEmpty, await authorizationStatus() == .notDetermined {
            await askPermission()
        }
    }

    /// The session ended: everything about it goes.
    func signedOut() {
        save(nil)
    }
}
