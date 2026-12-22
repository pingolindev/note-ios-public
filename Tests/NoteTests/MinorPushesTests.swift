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

import UserNotifications
import XCTest
@testable import Note

/// A minor's notifications on a device in Vermont:
/// the night [00:00, 06:01) America/New_York, the
/// kinds, and what a registration carries.
final class MinorPushRulesTests: XCTestCase {

    private func at(_ text: String) -> Date { SignificantChange.date(text)! }

    /// Cases in winter and summer, and at both 2027 clock changes.
    func testTheNightIsMidnightUntil0601InVermont() {
        let held = ["2027-01-15T05:00:00Z", "2027-01-15T11:00:59Z", "2027-07-15T04:00:00Z", "2027-07-15T10:00:59Z",
                    "2027-03-14T05:00:00Z", "2027-03-14T10:00:59Z", "2027-11-07T04:00:00Z", "2027-11-07T11:00:59Z"]
        let sent = ["2027-01-15T04:59:59Z", "2027-01-15T11:01:00Z", "2027-07-15T03:59:59Z", "2027-07-15T10:01:00Z",
                    "2027-03-14T04:59:59Z", "2027-03-14T10:01:00Z", "2027-11-07T03:59:59Z", "2027-11-07T11:01:00Z"]
        for time in held { XCTAssertTrue(MinorPushRules.night(at(time)), time) }
        for time in sent { XCTAssertFalse(MinorPushRules.night(at(time)), time) }
    }

    func testWhatTheNightHoldsShowsAt0601ThatMorning() {
        XCTAssertEqual(MinorPushRules.morning(of: at("2027-01-15T07:00:00Z")), at("2027-01-15T11:01:00Z"), "02:00 EST")
        XCTAssertEqual(MinorPushRules.morning(of: at("2027-07-15T05:00:00Z")), at("2027-07-15T10:01:00Z"), "01:00 EDT")
        XCTAssertEqual(MinorPushRules.morning(of: at("2027-03-14T06:00:00Z")), at("2027-03-14T10:01:00Z"),
                       "01:00 EST, the clocks go forward before 06:01")
        XCTAssertEqual(MinorPushRules.morning(of: at("2027-11-07T05:30:00Z")), at("2027-11-07T11:01:00Z"),
                       "01:30 EDT, the clocks go back before 06:01")
    }

    func testTheAppsOwnNotifications() {
        let day = at("2027-01-15T15:00:00Z")
        let night = at("2027-01-15T07:00:00Z")
        let both: Set<String> = ["reminders", "shared_notes"]
        XCTAssertEqual(MinorPushRules.post(.reminders, vermontMinor: false, kindsOn: [], at: night), .asIs, "anyone else")
        XCTAssertEqual(MinorPushRules.post(.reminders, vermontMinor: true, kindsOn: ["shared_notes"], at: day), .never,
                       "a kind not turned on")
        XCTAssertEqual(MinorPushRules.post(.sharedNotes, vermontMinor: true, kindsOn: ["reminders"], at: day), .never)
        XCTAssertEqual(MinorPushRules.post(.reminders, vermontMinor: true, kindsOn: both, at: day), .asIs)
        XCTAssertEqual(MinorPushRules.post(.sharedNotes, vermontMinor: true, kindsOn: both, at: day), .asIs)
        XCTAssertEqual(MinorPushRules.post(.reminders, vermontMinor: true, kindsOn: both, at: night),
                       .at(at("2027-01-15T11:01:00Z")), "a reminder waits for 06:01")
        XCTAssertEqual(MinorPushRules.post(.sharedNotes, vermontMinor: true, kindsOn: both, at: night), .never,
                       "anything else at night is dropped")
        XCTAssertEqual(MinorPushKind.allCases.map(\.rawValue), ["reminders", "shared_notes"])
    }

    func testTheNetworkAnswerIsAskedAtMostEveryHalfHour() {
        let now = at("2027-01-15T15:00:00Z")
        XCTAssertTrue(MinorPushRules.checkDue(lastCheck: nil, now: now))
        XCTAssertFalse(MinorPushRules.checkDue(lastCheck: now.addingTimeInterval(-29 * 60), now: now))
        XCTAssertTrue(MinorPushRules.checkDue(lastCheck: now.addingTimeInterval(-30 * 60), now: now))
        XCTAssertTrue(MinorPushRules.checkDue(lastCheck: now.addingTimeInterval(3600), now: now), "a clock moved back")
    }

    func testWhatARegistrationCarries() {
        XCTAssertEqual(MinorPushRules.registrationValue(minor: true, vermont: true, reported: nil), true)
        XCTAssertEqual(MinorPushRules.registrationValue(minor: true, vermont: false, reported: true), false)
        XCTAssertNil(MinorPushRules.registrationValue(minor: true, vermont: nil, reported: nil), "never known")
        XCTAssertEqual(MinorPushRules.registrationValue(minor: false, vermont: nil, reported: true), false,
                       "no longer a minor: false once")
        XCTAssertNil(MinorPushRules.registrationValue(minor: false, vermont: nil, reported: false))
        XCTAssertNil(MinorPushRules.registrationValue(minor: nil, vermont: nil, reported: nil), "an adult says nothing")
    }

    /// What the page reads from the device snapshot inside the app:
    /// a minor's answer, never known being false; an adult's
    /// snapshot leaves it out, and the page then uses the server's.
    func testTheDeviceSnapshotCarriesAMinorsAnswer() throws {
        XCTAssertEqual(MinorPushRules.snapshotValue(minor: true, vermont: true), true)
        XCTAssertEqual(MinorPushRules.snapshotValue(minor: true, vermont: nil), false, "never known: not in Vermont")
        XCTAssertNil(MinorPushRules.snapshotValue(minor: false, vermont: true))
        XCTAssertNil(MinorPushRules.snapshotValue(minor: nil, vermont: nil))
        let device = WebAppDeviceState.Device(pushMode: .polling, appLockEnabled: false, appVersion: "1 (1)", vermont: true)
        XCTAssertEqual(WebAppDeviceState.snapshot(device)["vermont"] as? Bool, true)
        let script = WebAppDeviceState.buildScript(device: device, origin: "https://note.pingolindev.com", onLoad: false)
        XCTAssertTrue(script.contains(#""vermont":true"#), "a JSON boolean, which the page requires")
        let adult = WebAppDeviceState.Device(pushMode: .apns, appLockEnabled: false, appVersion: "1 (1)")
        XCTAssertNil(WebAppDeviceState.snapshot(adult)["vermont"])
        XCTAssertFalse(WebAppDeviceState.buildScript(device: adult, origin: "https://note.pingolindev.com", onLoad: true)
            .contains("vermont"))
    }

    func testTheSnapshotValueIsReadFromWhatThisDeviceKeepsForTheAccount() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "minor-pushes-\(UUID().uuidString)"))
        let id = "6f1c2c1e-1d5c-4b47-9d1b-1c0c6a3b2f10"
        XCTAssertNil(MinorPushes.storedSnapshotValue(defaults: defaults, accountId: id))
        let state = MinorPushes.State(account: id, minor: true, vermont: true)
        defaults.set(try JSONEncoder().encode(state), forKey: MinorPushes.stateKey)
        XCTAssertEqual(MinorPushes.storedSnapshotValue(defaults: defaults, accountId: id), true)
        XCTAssertNil(MinorPushes.storedSnapshotValue(defaults: defaults, accountId: "11111111-2222-3333-4444-555555555555"),
                     "another account's answer is not this one's")
    }

    /// Debug builds alone may ask the development Worker to pretend.
    func testTheWorkerPathPretendsOnlyWhenAskedForAKnownAnswer() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "vermont-path-\(UUID().uuidString)"))
        XCTAssertEqual(APIService.vermontPath(defaults: defaults), "/v1/vermont")
        defaults.set("vermont", forKey: "VermontPretend")
        XCTAssertEqual(APIService.vermontPath(defaults: defaults), "/v1/vermont?pretend=vermont")
        defaults.set("elsewhere", forKey: "VermontPretend")
        XCTAssertEqual(APIService.vermontPath(defaults: defaults), "/v1/vermont?pretend=elsewhere")
        defaults.set("x&y=1", forKey: "VermontPretend")
        XCTAssertEqual(APIService.vermontPath(defaults: defaults), "/v1/vermont")
    }

    /// The page's nudge after turning a kind on, told apart from its sync nudge.
    func testThePagesNotificationsNudge() {
        XCTAssertTrue(WebShellModel.nudgeAsksForNotifications("notifications"))
        XCTAssertFalse(WebShellModel.nudgeAsksForNotifications("sync"))
        XCTAssertFalse(WebShellModel.nudgeAsksForNotifications(["notifications"]))
    }

    func testTheRegistrationCarriesVermontOnlyWhenThereIsSomethingToSay() throws {
        let encoder = APIService.makeWireEncoder()
        let plain = try JSONSerialization.jsonObject(with: encoder.encode(
            APNsRegisterRequest(deviceId: "d", apnsToken: "t", bundleId: "b", appVersion: nil))) as? [String: Any]
        XCTAssertNil(plain?["vermont"])
        let marked = try JSONSerialization.jsonObject(with: encoder.encode(
            APNsRegisterRequest(deviceId: "d", apnsToken: "t", bundleId: "b", appVersion: nil, vermont: true))) as? [String: Any]
        XCTAssertEqual(marked?["vermont"] as? Bool, true)
        let answer: VermontAnswer = try APIService.decodeSuccessBody(Data(#"{"vermont":true}"#.utf8),
                                                                    using: APIService.makeWireDecoder())
        XCTAssertTrue(answer.vermont)
        let prefs: NotificationPreferences = try APIService.decodeSuccessBody(
            Data(#"{"success":true,"data":{"reminders_push":true,"shared_notes_push":true,"email_enabled":false,"reminders_email":false,"shared_notes_email":false,"minor_pushes_on":["reminders"],"vermont":true}}"#.utf8),
            using: APIService.makeWireDecoder())
        XCTAssertEqual(prefs.minorPushesOn, ["reminders"])
    }
}

@MainActor
final class MinorPushesTests: XCTestCase {
    private var pushes: MinorPushes!
    private var stored: MinorPushes.State?
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)
    private var signedIn = true
    private var account: String? = "6f1c2c1e-1d5c-4b47-9d1b-1c0c6a3b2f10"
    private var minor: Bool? = true
    private var worker: Bool? = true
    private var kinds: [String]? = []
    private var reportWorks = true
    private var status: UNAuthorizationStatus = .notDetermined
    private var workerAsks = 0
    private var kindReads = 0
    private var reports: [Bool] = []
    private var permissionAsks = 0
    private var quietRegistrations = 0
    private var snapshots = 0

    private func make() {
        pushes = MinorPushes()
        pushes.load = { [unowned self] in self.stored }
        pushes.save = { [unowned self] in self.stored = $0 }
        pushes.now = { [unowned self] in self.clock }
        pushes.signedIn = { [unowned self] in self.signedIn }
        pushes.accountId = { [unowned self] in self.account }
        pushes.readMinor = { [unowned self] in self.minor }
        pushes.askWorker = { [unowned self] in
            self.workerAsks += 1
            return self.worker
        }
        pushes.readKinds = { [unowned self] in
            self.kindReads += 1
            return self.kinds
        }
        pushes.report = { [unowned self] value in
            self.reports.append(value)
            return self.reportWorks
        }
        pushes.authorizationStatus = { [unowned self] in self.status }
        pushes.askPermission = { [unowned self] in self.permissionAsks += 1 }
        pushes.registerQuietly = { [unowned self] in self.quietRegistrations += 1 }
        pushes.snapshotChanged = { [unowned self] in self.snapshots += 1 }
    }

    func testAnAdultIsNeverAsked() async {
        make()
        minor = false
        await pushes.refresh(force: true)
        XCTAssertEqual(workerAsks, 0)
        // A known adult isn't asked even for /auth/me again until a sign-in.
        var minorReads = 0
        pushes.readMinor = { minorReads += 1; return false }
        clock = clock.addingTimeInterval(3600)
        await pushes.refresh()
        XCTAssertEqual(minorReads, 0)
        XCTAssertFalse(pushes.vermontMinor)
        XCTAssertEqual(pushes.post(.reminders, at: SignificantChange.date("2027-01-15T07:00:00Z")!), .asIs)
        XCTAssertEqual(reports, [])
    }

    func testAMinorInVermontIsAskedReportsAndHolds() async {
        make()
        kinds = ["reminders"]
        await pushes.refresh(force: true)
        XCTAssertEqual(workerAsks, 1)
        XCTAssertTrue(pushes.vermontMinor)
        XCTAssertEqual(pushes.kindsOn, ["reminders"])
        XCTAssertEqual(reports, [true], "sent with the registration")
        XCTAssertEqual(stored?.reported, true)
        XCTAssertEqual(pushes.post(.sharedNotes, at: SignificantChange.date("2027-01-15T15:00:00Z")!), .never)
        // Within the half hour: no new ask, nothing sent again; the kinds are read again.
        clock = clock.addingTimeInterval(10 * 60)
        kinds = ["reminders", "shared_notes"]
        await pushes.refresh()
        XCTAssertEqual(workerAsks, 1)
        XCTAssertEqual(reports, [true])
        XCTAssertEqual(pushes.kindsOn, ["reminders", "shared_notes"])
        // Leaving Vermont, half an hour later: the change is sent.
        clock = clock.addingTimeInterval(30 * 60)
        worker = false
        await pushes.refresh()
        XCTAssertEqual(workerAsks, 2)
        XCTAssertEqual(reports, [true, false])
        XCTAssertFalse(pushes.vermontMinor)
    }

    func testCantTellKeepsTheLastAnswer() async {
        make()
        await pushes.refresh(force: true)
        worker = nil
        minor = nil
        clock = clock.addingTimeInterval(3600)
        await pushes.refresh()
        XCTAssertTrue(pushes.vermontMinor)
        XCTAssertEqual(reports, [true])
    }

    func testNoLongerAMinorSaysFalseOnceAndStops() async {
        make()
        await pushes.refresh(force: true)
        minor = false
        await pushes.refresh(force: true)
        XCTAssertEqual(reports, [true, false])
        XCTAssertFalse(pushes.vermontMinor)
        await pushes.refresh(force: true)
        XCTAssertEqual(reports, [true, false], "once")
        XCTAssertEqual(workerAsks, 1, "nothing asked any more")
    }

    func testWithoutARegistrationTheNextOneCarriesIt() async {
        make()
        reportWorks = false
        await pushes.refresh(force: true)
        XCTAssertTrue(pushes.reportPending)
        XCTAssertEqual(pushes.registrationValue(), true)
        pushes.registered(vermont: true)
        XCTAssertFalse(pushes.reportPending)
    }

    func testAnotherAccountStartsAfreshAndSignOutForgets() async {
        make()
        await pushes.refresh(force: true)
        account = "11111111-2222-3333-4444-555555555555"
        XCTAssertFalse(pushes.vermontMinor, "another account's answer is not this one's")
        account = "6f1c2c1e-1d5c-4b47-9d1b-1c0c6a3b2f10"
        pushes.signedOut()
        XCTAssertNil(stored)
        XCTAssertFalse(pushes.vermontMinor)
    }

    func testNoPermissionAskForAMinorInVermontUntilAKindIsOn() async {
        make()
        await pushes.prepareNotifications()
        XCTAssertEqual(permissionAsks, 0, "never prompted")
        XCTAssertEqual(quietRegistrations, 1, "registered so the server holds and the page shows the switches")
        kinds = ["reminders"]
        clock = clock.addingTimeInterval(60)
        await pushes.foreground()
        XCTAssertEqual(permissionAsks, 1, "asked once the minor turned a kind on")
    }

    func testEveryoneElseIsAskedAsBefore() async {
        make()
        minor = false
        await pushes.prepareNotifications()
        XCTAssertEqual(permissionAsks, 1)
        stored = nil
        make()
        minor = true
        worker = false
        await pushes.prepareNotifications()
        XCTAssertEqual(permissionAsks, 2, "a minor outside Vermont")
        stored = nil
        make()
        worker = true
        status = .authorized
        await pushes.prepareNotifications()
        XCTAssertEqual(permissionAsks, 3, "decided already: no prompt is shown, the registration goes on")
    }

    func testThePageGetsTheNewAnswer() async {
        make()
        await pushes.refresh(force: true)
        XCTAssertEqual(snapshots, 1, "a minor in Vermont: the page is told")
        clock = clock.addingTimeInterval(10 * 60)
        await pushes.refresh()
        XCTAssertEqual(snapshots, 1, "nothing new")
        clock = clock.addingTimeInterval(30 * 60)
        worker = false
        await pushes.refresh()
        XCTAssertEqual(snapshots, 2, "left Vermont")
    }

    /// The page's nudge after a kind was turned on: the kinds read again, and
    /// iOS asked for permission then, never before.
    func testTurningAKindOnAsksForThePermission() async {
        make()
        await pushes.prepareNotifications()
        XCTAssertEqual(permissionAsks, 0)
        kinds = ["shared_notes"]
        await pushes.kindTurnedOn()
        XCTAssertEqual(pushes.kindsOn, ["shared_notes"])
        XCTAssertEqual(permissionAsks, 1)
        status = .authorized
        await pushes.kindTurnedOn()
        XCTAssertEqual(permissionAsks, 1, "decided already: nothing to ask")
        kinds = []
        status = .notDetermined
        await pushes.kindTurnedOn()
        XCTAssertEqual(permissionAsks, 1, "nothing on: nothing asked")
    }

    func testSignedOutNothingIsAsked() async {
        make()
        signedIn = false
        await pushes.refresh(force: true)
        XCTAssertEqual(workerAsks, 0)
        XCTAssertNil(stored)
    }
}
