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

import XCTest
@testable import Note

/// The store age checks' rules: the groups, the
/// younger-age decision, the confirm text, when the app
/// asks, and the significant changes still to answer.
final class StoreAgeRulesTests: XCTestCase {

    // MARK: - Groups

    func testTheStoresGroupIsReadFromTheLowerBound() {
        let cases: [(Int?, AgeGroup)] = [
            (nil, .under13), (0, .under13), (12, .under13),
            (13, .from13to15), (14, .from13to15), (15, .from13to15),
            (16, .from16to17), (17, .from16to17),
            (18, .adult), (21, .adult),
        ]
        for (bound, group) in cases {
            XCTAssertEqual(StoreAgeRules.storeGroup(lowerBound: bound), group, "\(String(describing: bound))")
        }
    }

    func testTheAccountsGroup() {
        XCTAssertEqual(StoreAgeRules.accountGroup(nil), .adult, "no minor: an adult, or an account from before age groups")
        XCTAssertEqual(StoreAgeRules.accountGroup(MinorInfo(ageGroup: "13_15", state: "approved")), .from13to15)
        XCTAssertEqual(StoreAgeRules.accountGroup(MinorInfo(ageGroup: "16_17", state: "awaiting_parent")), .from16to17)
        XCTAssertEqual(StoreAgeRules.accountGroup(MinorInfo(ageGroup: "18_plus", state: "approved")), .adult)
        XCTAssertEqual(StoreAgeRules.accountGroup(MinorInfo(ageGroup: "UNDER_13")), .under13)
        // A child's account whose group can't be read is the youngest: a store
        // can never read as younger than it.
        XCTAssertEqual(StoreAgeRules.accountGroup(MinorInfo()), .under13)
        XCTAssertEqual(StoreAgeRules.accountGroup(MinorInfo(ageGroup: "12_14")), .under13)
    }

    /// Only a younger store group shows the screen; the same or older does
    /// nothing, and nothing ever moves an account up.
    func testOnlyAYoungerStoreGroupShowsTheScreen() {
        for store in AgeGroup.allCases {
            for account in AgeGroup.allCases {
                let younger = StoreAgeRules.younger(store: store, account: account)
                XCTAssertEqual(younger, store < account ? store : nil, "\(store) vs \(account)")
            }
        }
        XCTAssertTrue(AgeGroup.under13 < .from13to15 && AgeGroup.from13to15 < .from16to17 && AgeGroup.from16to17 < .adult)
    }

    // MARK: - Words

    func testTheScreensWordsAreTheContracts() {
        XCTAssertEqual(StoreAgeCopy.title(.under13), "Your Apple Account says you're under 13.")
        XCTAssertEqual(StoreAgeCopy.title(.from13to15), "Your Apple Account says you're 13 to 15.")
        XCTAssertEqual(StoreAgeCopy.title(.from16to17), "Your Apple Account says you're 16 or 17.")
        XCTAssertEqual(StoreAgeCopy.text, "This Pingolin account is set up for someone older.")
        XCTAssertEqual(StoreAgeCopy.change(.under13), "Change this account to under 13")
        XCTAssertEqual(StoreAgeCopy.change(.from13to15), "Change this account to 13 to 15")
        XCTAssertEqual(StoreAgeCopy.change(.from16to17), "Change this account to 16 or 17")
        XCTAssertEqual(StoreAgeCopy.signOut, "Sign out")
        XCTAssertEqual(StoreAgeCopy.confirm, "Change")
        XCTAssertEqual(StoreAgeCopy.cancel, "Cancel")
        XCTAssertEqual(StoreAgeCopy.failed, "Something went wrong. Try again.")
        XCTAssertEqual(StoreAgeCopy.parentNeeded, "A parent needs to approve the latest changes.")
        XCTAssertEqual(StoreAgeCopy.askParent, "Ask a parent")
        XCTAssertEqual(StoreAgeCopy.cannotCheck, "Can't check right now. Try again when you're online.")
    }

    /// No words about keys, no dashes as pauses, no menu paths, and nothing
    /// that sends the person to Apple's settings.
    func testTheScreensWordsFollowTheCopyRules() throws {
        let banned = try NSRegularExpression(
            pattern: #"\bkeys?\b|—|–|->|→|\bSettings\b|\bApple ID\b|verify|verif"#,
            options: [.caseInsensitive])
        var lines = [StoreAgeCopy.text, StoreAgeCopy.signOut, StoreAgeCopy.confirmEndsConsent,
                     StoreAgeCopy.confirmWaiting, StoreAgeCopy.confirmApprovalStays, StoreAgeCopy.failed,
                     StoreAgeCopy.guardianHeld, StoreAgeCopy.parentNeeded, StoreAgeCopy.askParent,
                     StoreAgeCopy.cannotCheck]
        for group in [AgeGroup.under13, .from13to15, .from16to17] {
            lines += [StoreAgeCopy.title(group), StoreAgeCopy.change(group)]
        }
        for line in lines {
            XCTAssertNil(banned.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)), line)
        }
    }

    /// The confirm text by what the account is now.
    func testTheConfirmTextFollowsTheAccount() {
        let ends = "A parent will need to approve this account. You'll leave your circles, and circles you started will end."
        let waiting = "A parent will need to approve this account."
        let stays = "Your parent's approval stays."
        XCTAssertEqual(StoreAgeRules.confirmText(minor: nil, target: .from16to17), ends, "an adult")
        XCTAssertEqual(StoreAgeRules.confirmText(minor: nil, target: .under13), ends, "an adult")
        XCTAssertEqual(StoreAgeRules.confirmText(minor: MinorInfo(ageGroup: "16_17", state: "awaiting_parent"),
                                                 target: .from13to15), waiting)
        XCTAssertEqual(StoreAgeRules.confirmText(minor: MinorInfo(ageGroup: "16_17"), target: .from13to15), waiting,
                       "no state is not approved")
        XCTAssertEqual(StoreAgeRules.confirmText(minor: MinorInfo(ageGroup: "16_17", state: "approved"),
                                                 target: .from13to15), stays)
        XCTAssertEqual(StoreAgeRules.confirmText(minor: MinorInfo(ageGroup: "18_plus", state: "approved"),
                                                 target: .from16to17), stays)
        XCTAssertEqual(StoreAgeRules.confirmText(minor: MinorInfo(ageGroup: "13_15", state: "approved"),
                                                 target: .under13), ends, "an approval for 13 and up ends below 13")
    }

    /// Sent when the approval covers it and auth hasn't kept it from this
    /// install, and again at a check while it is wanted.
    func testAnInstallIsSentWhileTheApprovalWantsIt() {
        let wanted = MinorInfo(ageGroup: "13_15", state: "approved", storeInstallWanted: true)
        let notWanted = MinorInfo(ageGroup: "13_15", state: "approved", storeInstallWanted: false)
        XCTAssertTrue(StoreAgeRules.sendsInstall(minor: wanted, kept: false, refresh: false))
        XCTAssertFalse(StoreAgeRules.sendsInstall(minor: wanted, kept: true, refresh: false), "kept already")
        XCTAssertTrue(StoreAgeRules.sendsInstall(minor: wanted, kept: true, refresh: true), "a check sends it again")
        XCTAssertFalse(StoreAgeRules.sendsInstall(minor: notWanted, kept: false, refresh: true))
        XCTAssertFalse(StoreAgeRules.sendsInstall(minor: MinorInfo(ageGroup: "13_15"), kept: false, refresh: true),
                       "an auth from before the field")
        XCTAssertFalse(StoreAgeRules.sendsInstall(minor: nil, kept: false, refresh: true), "an adult")
    }

    // MARK: - When the app asks

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let day: TimeInterval = 24 * 60 * 60

    func testWhenAppOpeningAsks() {
        let fresh = StoreAgeMarks()
        XCTAssertEqual(StoreAgeRules.check(for: .launch, signedIn: false, marks: fresh, now: now), .firstLaunch,
                       "the first launch asks, signed in or not")
        XCTAssertEqual(StoreAgeRules.check(for: .launch, signedIn: true, marks: fresh, now: now), .firstLaunch)
        XCTAssertEqual(StoreAgeRules.check(for: .foreground, signedIn: false, marks: fresh, now: now), .firstLaunch,
                       "a first launch whose check never finished asks again")

        let launched = StoreAgeMarks(launchedBefore: true, lastAsk: now.addingTimeInterval(-10 * day))
        XCTAssertNil(StoreAgeRules.check(for: .launch, signedIn: false, marks: launched, now: now))
        XCTAssertNil(StoreAgeRules.check(for: .foreground, signedIn: true, marks: launched, now: now))

        let neverAsked = StoreAgeMarks(launchedBefore: true, lastAsk: nil)
        XCTAssertEqual(StoreAgeRules.check(for: .foreground, signedIn: true, marks: neverAsked, now: now), .yearly)
        XCTAssertNil(StoreAgeRules.check(for: .foreground, signedIn: false, marks: neverAsked, now: now),
                     "signed out, only the first launch asks")
    }

    func testOnceAYear() {
        func check(_ last: TimeInterval) -> StoreAgeRules.Check? {
            StoreAgeRules.check(for: .foreground, signedIn: true,
                                marks: StoreAgeMarks(launchedBefore: true, lastAsk: now.addingTimeInterval(last)), now: now)
        }
        XCTAssertNil(check(-364 * day))
        XCTAssertEqual(check(-365 * day), .yearly)
        XCTAssertEqual(check(-800 * day), .yearly)
        XCTAssertNil(check(3600), "an hour ahead: a clock a little off")
        XCTAssertEqual(check(2 * day), .yearly, "far in the future: written under a wrong clock")
    }

    func testEachSignInAsks() {
        let recent = StoreAgeMarks(launchedBefore: true, lastAsk: now.addingTimeInterval(-60))
        XCTAssertEqual(StoreAgeRules.check(for: .signIn, signedIn: true, marks: recent, now: now), .signIn)
        XCTAssertEqual(StoreAgeRules.check(for: .signIn, signedIn: true, marks: StoreAgeMarks(), now: now), .signIn)
    }

    func testASignInUsesAFirstLaunchAnswerForTenMinutes() {
        XCTAssertFalse(StoreAgeRules.reusesFirstLaunchAnswer(askedAt: nil, now: now))
        XCTAssertTrue(StoreAgeRules.reusesFirstLaunchAnswer(askedAt: now, now: now))
        XCTAssertTrue(StoreAgeRules.reusesFirstLaunchAnswer(askedAt: now.addingTimeInterval(-599), now: now))
        XCTAssertFalse(StoreAgeRules.reusesFirstLaunchAnswer(askedAt: now.addingTimeInterval(-600), now: now))
        XCTAssertFalse(StoreAgeRules.reusesFirstLaunchAnswer(askedAt: now.addingTimeInterval(60), now: now))
    }

    // MARK: - Significant changes

    private func change(_ id: String, _ at: String, _ text: String = "Our Privacy Policy changed.") -> SignificantChange {
        SignificantChange(id: id, effectiveAt: at, description: text)
    }

    func testTheChangesStillToAnswer() throws {
        let installed = try XCTUnwrap(SignificantChange.date("2027-01-01T00:00:00Z"))
        let today = try XCTUnwrap(SignificantChange.date("2027-03-01T00:00:00Z"))
        let list = [
            change("later", "2027-02-10T00:00:00Z"),
            change("before-install", "2026-12-20T00:00:00Z"),
            change("privacy-1.1", "2027-01-05T00:00:00.250Z"),
            change("future", "2027-04-01T00:00:00Z"),
            change("answered", "2027-01-20T00:00:00Z"),
            change("no-words", "2027-01-21T00:00:00Z", "  "),
            change("bad-date", "next week"),
        ]
        let pending = StoreAgeRules.pendingChanges(list, installedAt: installed, answered: ["answered"], now: today)
        XCTAssertEqual(pending.map(\.id), ["privacy-1.1", "later"], "in effect, after the install, unanswered, oldest first")
    }

    func testAuthsTimesAreRead() {
        XCTAssertNotNil(SignificantChange.date("2027-01-05T00:00:00Z"))
        XCTAssertNotNil(SignificantChange.date("2027-01-05T00:00:00.123456Z"))
        XCTAssertNotNil(SignificantChange.date("2027-01-05T01:00:00+01:00"))
        XCTAssertNil(SignificantChange.date("2027-01-05"))
    }

    // MARK: - On the wire

    /// auth's public config as it serves it: camelCase, no envelope.
    func testTheConfigsSignificantChangesDecode() throws {
        let body = #"{"turnstileSiteKey":null,"paddleClientToken":null,"paddleEnvironment":"sandbox","legacySrpRetry":false,"termsVersion":"1.0","significantChanges":[{"id":"privacy-1.1","effectiveAt":"2027-01-05T00:00:00Z","description":"Our Privacy Policy changed."}]}"#
        let config: AuthPublicConfig = try APIService.decodeSuccessBody(Data(body.utf8), using: APIService.makeWireDecoder())
        XCTAssertEqual(config.significantChanges, [change("privacy-1.1", "2027-01-05T00:00:00Z")])
        let old: AuthPublicConfig = try APIService.decodeSuccessBody(Data(#"{"termsVersion":"1.0"}"#.utf8),
                                                                    using: APIService.makeWireDecoder())
        XCTAssertNil(old.significantChanges, "an auth from before the list")
    }

    /// `minor` of /auth/me never fails the read, whatever it holds.
    func testMinorIsReadFromMe() throws {
        func me(_ minor: String) throws -> MeResponse {
            let body = #"{"success":true,"data":{"id":"6f1c2c1e-1d5c-4b47-9d1b-1c0c6a3b2f10","email":"a@b.c","minor":"# + minor + "}}"
            return try APIService.decodeSuccessBody(Data(body.utf8), using: APIService.makeWireDecoder())
        }
        let approved = try me(#"{"age_group":"13_15","state":"approved","approved_by":"Sam","approved_at":"2026-12-01T00:00:00Z","pending_request":false,"reconfirm_due":false,"store_install_wanted":true}"#)
        XCTAssertEqual(approved.minor, MinorInfo(ageGroup: "13_15", state: "approved", approvedBy: "Sam", pendingRequest: false,
                                                 storeInstallWanted: true))
        XCTAssertNil(try me("null").minor)
        XCTAssertEqual(try me(#""odd""#).minor, MinorInfo(), "not an object: a child's account with nothing known")
        XCTAssertEqual(try me(#"{"age_group":7,"state":"awaiting_parent"}"#).minor, MinorInfo(state: "awaiting_parent"))
        let absent: MeResponse = try APIService.decodeSuccessBody(
            Data(#"{"success":true,"data":{"id":"6f1c2c1e-1d5c-4b47-9d1b-1c0c6a3b2f10","email":"a@b.c"}}"#.utf8),
            using: APIService.makeWireDecoder())
        XCTAssertNil(absent.minor)
    }

    func testTheRequestsCarryAuthsFieldNames() throws {
        let encoder = APIService.makeWireEncoder()
        let lower = try JSONSerialization.jsonObject(
            with: encoder.encode(LowerAgeGroupRequest(ageGroup: "13_15", reauthToken: "t"))) as? [String: String]
        XCTAssertEqual(lower, ["age_group": "13_15", "reauth_token": "t"])
        let install = try JSONSerialization.jsonObject(
            with: encoder.encode(StoreInstallRequest(platform: "apple", signedAppTransaction: "a.b.c"))) as? [String: String]
        XCTAssertEqual(install, ["platform": "apple", "signed_app_transaction": "a.b.c"])
        let answer: LowerAgeGroupResponse = try APIService.decodeSuccessBody(
            Data(#"{"success":true,"data":{"minor":{"age_group":"13_15","state":"awaiting_parent","approved_by":null,"approved_at":null,"pending_request":false}}}"#.utf8),
            using: APIService.makeWireDecoder())
        XCTAssertEqual(answer.minor?.ageGroup, "13_15")
        XCTAssertEqual(answer.minor?.state, "awaiting_parent")
        let answers: [(String, Bool, String?)] = [
            (#"{"kept":true,"reason":null}"#, true, nil),
            (#"{"kept":false,"reason":"parent_notice_pending"}"#, false, "parent_notice_pending"),
            (#"{"kept":false,"reason":"not_a_minor"}"#, false, "not_a_minor"),
        ]
        for (body, kept, reason) in answers {
            let install: StoreInstallResponse = try APIService.decodeSuccessBody(
                Data((#"{"success":true,"data":"# + body + "}").utf8), using: APIService.makeWireDecoder())
            XCTAssertEqual(install.kept, kept, body)
            XCTAssertEqual(install.reason, reason, body)
        }
    }

    // MARK: - Nothing kept but the marks

    /// What the phone keeps: the first-launch mark, the last ask,
    /// the changes answered here. Nothing of the store's answer.
    func testTheMarksFileHoldsOnlyTheMarksAndIsLeftOutOfBackups() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("store-age-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = StoreAgeMarksFile(directory: dir)
        XCTAssertEqual(file.read(), StoreAgeMarks(), "nothing written: no marks")
        let marks = StoreAgeMarks(launchedBefore: true, lastAsk: now, answeredChanges: ["privacy-1.1"],
                                  pendingChange: "terms-2", installKept: true)
        file.write(marks)
        XCTAssertEqual(file.read(), marks)
        let url = dir.appendingPathComponent("marks.json")
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["launchedBefore", "lastAsk", "answeredChanges", "pendingChange", "installKept"])
        XCTAssertEqual(try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        XCTAssertEqual(try dir.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        try Data(#"{"launchedBefore":true}"#.utf8).write(to: url)
        XCTAssertEqual(file.read(), StoreAgeMarks(launchedBefore: true), "an earlier file reads with defaults")
        try Data("not json".utf8).write(to: url)
        XCTAssertEqual(file.read(), StoreAgeMarks(), "unreadable: the app asks again")
    }

    /// The younger-age hold: one file holding the account's id and nothing
    /// else, out of backups.
    func testTheHoldFileHoldsOnlyTheAccountId() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("store-age-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let hold = StoreAgeHoldFile(directory: dir)
        XCTAssertNil(hold.read())
        hold.write("6F1C2C1E-1D5C-4B47-9D1B-1C0C6A3B2F10")
        XCTAssertEqual(hold.read(), "6f1c2c1e-1d5c-4b47-9d1b-1c0c6a3b2f10", "its one form")
        let url = dir.appendingPathComponent("hold")
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "6f1c2c1e-1d5c-4b47-9d1b-1c0c6a3b2f10")
        XCTAssertEqual(try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        hold.write("not an id")
        XCTAssertEqual(hold.read(), "6f1c2c1e-1d5c-4b47-9d1b-1c0c6a3b2f10", "nothing but an account id is written")
        hold.remove()
        XCTAssertNil(hold.read())
    }

    /// The answer is never logged: the store age code writes no log line at all.
    func testTheStoreAgeCodeLogsNothing() throws {
        let dir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/StoreAge")
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThanOrEqual(files.count, 4)
        let logging = try NSRegularExpression(pattern: #"\b(Logger|os_log|NSLog|print|debugPrint|dump)\s*\("#)
        for file in files {
            for line in try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n") {
                let code = line.trimmingCharacters(in: .whitespaces)
                if code.hasPrefix("//") || code.hasPrefix("///") { continue }
                XCTAssertNil(logging.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                             "\(file.lastPathComponent): \(code)")
            }
        }
    }
}

// MARK: - The check, with a fake store

@MainActor
private final class FakeStore: AgeRangeStore {
    var supported = true
    var eligible: Bool? = true
    var answer: StoreAgeRules.Answer? = .group(.from13to15)
    var rule: StoreAgeRules.ChangeRule? = .notRequired
    var transaction: AppTransactionFacts? = AppTransactionFacts(jws: "header.payload.signature",
                                                                originalPurchaseDate: .distantPast)
    var askParentResult = true
    var acknowledgmentResult = true
    /// When set, `requestAgeRange` waits until `release()`.
    var holdAsk = false
    private var held: CheckedContinuation<Void, Never>?

    private(set) var eligibilityAsks = 0
    private(set) var rangeAsks = 0
    private(set) var parentAsks: [String] = []
    private(set) var acknowledgments: [String] = []

    func isEligible() async -> Bool? {
        eligibilityAsks += 1
        return eligible
    }

    func requestAgeRange() async -> StoreAgeRules.Answer? {
        rangeAsks += 1
        if holdAsk { await withCheckedContinuation { held = $0 } }
        return answer
    }

    func release() {
        held?.resume()
        held = nil
    }

    var isHolding: Bool { held != nil }

    func changeRule() async -> StoreAgeRules.ChangeRule? { rule }
    func appTransaction() async -> AppTransactionFacts? { transaction }

    func askParent(_ description: String) async -> Bool {
        parentAsks.append(description)
        return askParentResult
    }

    func showAcknowledgment(_ description: String) async -> Bool {
        acknowledgments.append(description)
        return acknowledgmentResult
    }

    func parentAnswers() -> AsyncStream<ParentAnswer> { AsyncStream { $0.finish() } }
}

private final class MemoryMarks: StoreAgeMarksStore {
    var marks = StoreAgeMarks()
    func read() -> StoreAgeMarks { marks }
    func write(_ marks: StoreAgeMarks) { self.marks = marks }
}

private final class MemoryHold: StoreAgeHoldStore {
    var id: String?
    func read() -> String? { id }
    func write(_ accountId: String) { id = CanonicalId.of(accountId) }
    func remove() { id = nil }
}

@MainActor
final class StoreAgeCheckTests: XCTestCase {
    private var store: FakeStore!
    private var marks: MemoryMarks!
    private var hold: MemoryHold!
    private var check: StoreAgeCheck!
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)
    private var signedIn = true
    private var foreground = true
    private var accountId: String? = "6f1c2c1e-1d5c-4b47-9d1b-1c0c6a3b2f10"
    private var account: StoreAgeAccount? = StoreAgeAccount(minor: nil)
    private var installs: [String] = []
    private var installKept: Bool? = true
    private var lowered: [(AgeGroup, String)] = []
    private var lowerResult: Result<MinorInfo?, Error> = .success(MinorInfo(ageGroup: "13_15", state: "awaiting_parent"))
    private var reauthResult: Result<String, Error> = .success("reauth-token")
    private var accountChanges = 0
    private var changes: [SignificantChange]? = []
    private var configReads = 0

    /// A check with the fake store and in-memory marks; every test starts here.
    private func make() {
        store = FakeStore()
        marks = MemoryMarks()
        hold = MemoryHold()
        check = StoreAgeCheck(store: store, marks: marks, holds: hold)
        check.now = { [unowned self] in self.clock }
        check.signedIn = { [unowned self] in self.signedIn }
        check.inForeground = { [unowned self] in self.foreground }
        check.currentAccountId = { [unowned self] in self.accountId }
        check.readAccount = { [unowned self] in self.account }
        check.reauthenticate = { [unowned self] _ in try self.reauthResult.get() }
        check.lower = { [unowned self] group, token in
            self.lowered.append((group, token))
            let minor = try self.lowerResult.get()
            if let minor { self.account = StoreAgeAccount(minor: minor) }
            return minor
        }
        check.sendInstall = { [unowned self] jws in
            self.installs.append(jws)
            return self.installKept
        }
        check.significantChanges = { [unowned self] in
            self.configReads += 1
            return self.changes
        }
        check.accountChanged = { [unowned self] in self.accountChanges += 1 }
    }

    private let wantedMinor = MinorInfo(ageGroup: "13_15", state: "approved", storeInstallWanted: true)

    // MARK: - When it asks, and what it keeps

    func testBeforeIOS26Point2NothingHappensAndNothingIsKept() async {
        make()
        store.supported = false
        await check.handle(.launch)
        await check.handle(.signIn)
        XCTAssertEqual(store.eligibilityAsks, 0)
        XCTAssertEqual(marks.marks, StoreAgeMarks(), "after an OS update the next launch is the first")
    }

    func testNotEligibleMarksTheFirstLaunchButNoAsk() async {
        make()
        store.eligible = false
        await check.handle(.launch)
        XCTAssertEqual(store.rangeAsks, 0, "not eligible: no ask and no sheet")
        XCTAssertNil(check.held)
        XCTAssertEqual(marks.marks, StoreAgeMarks(launchedBefore: true))
        await check.handle(.foreground)
        XCTAssertEqual(store.eligibilityAsks, 2, "eligibility is read again at the next open")
        store.eligible = true
        store.answer = .group(.adult)
        await check.handle(.foreground)
        XCTAssertEqual(store.rangeAsks, 1, "the first open Apple says yes asks")
        XCTAssertEqual(marks.marks.lastAsk, clock)
    }

    func testAnErrorRecordsNothing() async {
        make()
        store.eligible = nil
        await check.handle(.launch)
        XCTAssertEqual(marks.marks, StoreAgeMarks())
        store.eligible = true
        store.answer = .failed
        await check.handle(.launch)
        XCTAssertEqual(store.rangeAsks, 1)
        XCTAssertEqual(marks.marks, StoreAgeMarks(), "the next trigger tries again")
        XCTAssertNil(check.held)
    }

    func testADeclineIsAnAnswerAndChangesNothing() async {
        make()
        store.answer = .declined
        await check.handle(.launch)
        XCTAssertNil(check.held)
        XCTAssertEqual(marks.marks, StoreAgeMarks(launchedBefore: true, lastAsk: clock))
    }

    func testNotAskedLeavesNothingRecorded() async {
        make()
        store.answer = nil
        await check.handle(.launch)
        XCTAssertEqual(marks.marks, StoreAgeMarks(), "no window to ask over: asked at the next trigger")
    }

    func testNothingIsAskedFromTheBackground() async {
        make()
        foreground = false
        await check.handle(.launch)
        await check.handle(.signIn)
        XCTAssertEqual(store.eligibilityAsks, 0)
        XCTAssertEqual(marks.marks, StoreAgeMarks())
    }

    func testAnAccountThatCantBeReadIsComparedAtTheNextTrigger() async {
        make()
        account = nil
        await check.handle(.launch)
        XCTAssertNil(check.held)
        XCTAssertEqual(marks.marks, StoreAgeMarks())
    }

    func testOnceAYearSignedIn() async {
        make()
        marks.marks = StoreAgeMarks(launchedBefore: true, lastAsk: clock.addingTimeInterval(-100 * 24 * 3600))
        await check.handle(.foreground)
        XCTAssertEqual(store.eligibilityAsks, 0, "asked 100 days ago")
        marks.marks.lastAsk = clock.addingTimeInterval(-366 * 24 * 3600)
        store.answer = .group(.adult)
        await check.handle(.foreground)
        XCTAssertEqual(store.rangeAsks, 1)
        XCTAssertEqual(marks.marks, StoreAgeMarks(launchedBefore: true, lastAsk: clock))
    }

    func testASignInRightAfterTheFirstLaunchUsesItsAnswer() async {
        make()
        signedIn = false
        store.answer = .group(.from16to17)
        await check.handle(.launch)
        XCTAssertNil(check.held, "signed out: nothing to compare")
        XCTAssertEqual(marks.marks, StoreAgeMarks(launchedBefore: true, lastAsk: clock))
        clock = clock.addingTimeInterval(9 * 60)
        signedIn = true
        await check.handle(.signIn)
        XCTAssertEqual(store.rangeAsks, 1, "asked once")
        XCTAssertEqual(check.held, .younger(.from16to17, nil))
    }

    func testASignInAfterTenMinutesAsksAgain() async {
        make()
        signedIn = false
        await check.handle(.launch)
        clock = clock.addingTimeInterval(10 * 60)
        signedIn = true
        store.answer = .group(.adult)
        await check.handle(.signIn)
        XCTAssertEqual(store.rangeAsks, 2)
        XCTAssertNil(check.held)
        XCTAssertEqual(marks.marks.lastAsk, clock)
    }

    func testASignInDuringTheFirstLaunchsAskWaitsAndUsesItsAnswer() async {
        make()
        signedIn = false
        store.holdAsk = true
        store.answer = .group(.from13to15)
        let launch = Task { await check.handle(.launch) }
        while !store.isHolding { await Task.yield() }
        signedIn = true
        await check.handle(.signIn)
        store.holdAsk = false
        store.release()
        await launch.value
        XCTAssertEqual(store.rangeAsks, 1, "the sign-in used the first launch's answer")
        XCTAssertEqual(check.held, .younger(.from13to15, nil))
    }

    // MARK: - The younger-age hold

    func testAYoungerAnswerHoldsTheAccount() async {
        make()
        await check.handle(.launch)
        XCTAssertEqual(check.held, .younger(.from13to15, nil))
        XCTAssertTrue(check.holdsApp)
        XCTAssertEqual(hold.id, accountId, "the hold file holds the account's id")
        XCTAssertEqual(marks.marks, StoreAgeMarks(launchedBefore: true, lastAsk: clock), "nothing of the answer kept")
    }

    func testTheSameGroupOrOlderNeverHoldsOrMovesUp() async {
        make()
        account = StoreAgeAccount(minor: MinorInfo(ageGroup: "13_15", state: "approved"))
        for group in [AgeGroup.from13to15, .from16to17, .adult] {
            store.answer = .group(group)
            marks.marks = StoreAgeMarks()
            await check.handle(.launch)
            XCTAssertNil(check.held, "\(group)")
            XCTAssertNil(hold.id)
        }
        XCTAssertEqual(lowered.count, 0)
    }

    func testTheHoldComesBackAfterARestart() async {
        make()
        await check.handle(.launch)
        XCTAssertNotNil(hold.id)
        // A new process: only the hold file is left.
        let kept = hold.id
        make()
        hold.id = kept
        marks.marks = StoreAgeMarks(launchedBefore: true, lastAsk: clock)
        check.restoreHolds()
        XCTAssertEqual(check.held, .checking, "held from the first frame, before any ask")
        store.answer = .group(.from13to15)
        await check.handle(.launch)
        XCTAssertEqual(check.held, .younger(.from13to15, nil), "the group from the fresh answer")
        XCTAssertEqual(store.rangeAsks, 1, "the store asked again at the open")
    }

    func testTheFreshAnswerDecidesTheGroup() async {
        make()
        await check.handle(.launch)
        store.answer = .group(.under13)
        await check.recheckHold()
        XCTAssertEqual(check.held, .younger(.under13, nil))
    }

    func testAFailedAskKeepsTheHold() async {
        make()
        await check.handle(.launch)
        for failure in [StoreAgeRules.Answer.failed, .declined] {
            store.answer = failure
            await check.recheckHold()
            XCTAssertEqual(check.held, .cannotCheck, "\(failure)")
            XCTAssertNotNil(hold.id, "never let go on a failure")
        }
        store.answer = nil
        await check.recheckHold()
        XCTAssertEqual(check.held, .cannotCheck)
        store.answer = .group(.from13to15)
        store.eligible = false
        await check.recheckHold()
        XCTAssertEqual(check.held, .cannotCheck, "not eligible any more is no answer")
        store.eligible = true
        account = nil
        await check.recheckHold()
        XCTAssertEqual(check.held, .cannotCheck, "the account unread is no answer")
        account = StoreAgeAccount(minor: nil)
        await check.recheckHold()
        XCTAssertEqual(check.held, .younger(.from13to15, nil), "back once the store answers")
    }

    func testTheSameGroupOrOlderLetsTheHoldGo() async {
        make()
        await check.handle(.launch)
        store.answer = .group(.adult)
        await check.recheckHold()
        XCTAssertNil(check.held)
        XCTAssertNil(hold.id)
    }

    func testNoReAskWhileThePasswordIsTyped() async {
        make()
        await check.handle(.launch)
        check.confirming = true
        store.answer = .failed
        await check.recheckHold()
        await check.handle(.foreground)
        XCTAssertEqual(check.held, .younger(.from13to15, nil))
        XCTAssertEqual(store.rangeAsks, 1)
    }

    func testWhileHeldNoOtherCheckRuns() async {
        make()
        await check.handle(.launch)
        clock = clock.addingTimeInterval(400 * 24 * 3600)
        await check.handle(.foreground)
        XCTAssertEqual(store.rangeAsks, 2, "the hold's own re-ask, not a second check")
        XCTAssertEqual(check.held, .younger(.from13to15, nil))
    }

    func testAnotherAccountsHoldGoes() async {
        make()
        hold.id = "11111111-2222-3333-4444-555555555555"
        store.eligible = false
        await check.handle(.foreground)
        XCTAssertNil(hold.id)
        XCTAssertNil(check.held)
        // And an id that can't be read decides nothing.
        make()
        await check.handle(.launch)
        accountId = nil
        store.answer = .group(.from13to15)
        await check.recheckHold()
        XCTAssertNotNil(hold.id)
        XCTAssertNotNil(check.held)
    }

    func testSigningOutLetsTheHoldGo() async {
        make()
        await check.handle(.launch)
        signedIn = false
        check.signedOut()
        XCTAssertNil(check.held)
        XCTAssertNil(hold.id)
        XCTAssertFalse(check.holdsApp)
    }

    // MARK: - Moving the account down

    func testChangingTheAccountMovesItDownAndLetsTheHoldGo() async {
        make()
        await check.handle(.launch)
        let line = await check.changeAccount(password: "pa$$ word\"'\\")
        XCTAssertNil(line)
        XCTAssertEqual(lowered.map(\.0), [.from13to15])
        XCTAssertEqual(lowered.map(\.1), ["reauth-token"])
        XCTAssertNil(check.held)
        XCTAssertNil(hold.id)
        XCTAssertEqual(accountChanges, 1, "Note's page reads /auth/me at once")
    }

    func testNotLowerCountsAsDone() async {
        make()
        await check.handle(.launch)
        lowerResult = .failure(APIError(code: "age_group_not_lower", message: "x", status: 400))
        account = nil
        let line = await check.changeAccount(password: "pw")
        XCTAssertNil(line)
        XCTAssertNil(check.held)
        XCTAssertNil(hold.id)
    }

    func testAWrongPasswordIsSaidAsInAccountDeletion() async {
        make()
        await check.handle(.launch)
        reauthResult = .failure(AuthManager.AuthError.reauthWrongPassword)
        let line = await check.changeAccount(password: "wrong")
        XCTAssertEqual(line, "Invalid password")
        XCTAssertEqual(lowered.count, 0)
        XCTAssertNotNil(check.held)
    }

    func testRefusalsKeepTheHold() async {
        make()
        await check.handle(.launch)
        let cases: [(APIError, String)] = [
            (APIError(code: "reauth_required", message: "x", status: 401), StoreAgeCopy.failed),
            (APIError(code: "guardian_held", message: "x", status: 409), StoreAgeCopy.guardianHeld),
            (APIError(code: "http_500", message: "x", status: 500), StoreAgeCopy.failed),
            (APIError(code: "network_error", message: "x"), StoreAgeCopy.failed),
        ]
        for (error, expected) in cases {
            lowerResult = .failure(error)
            let line = await check.changeAccount(password: "pw")
            XCTAssertEqual(line, expected, error.code)
            XCTAssertEqual(check.held, .younger(.from13to15, nil), error.code)
            XCTAssertNotNil(hold.id, error.code)
        }
    }

    func testTheConfirmTextComesFromTheAccountTheCheckRead() async {
        make()
        account = StoreAgeAccount(minor: MinorInfo(ageGroup: "16_17", state: "approved"))
        await check.handle(.launch)
        XCTAssertEqual(check.held, .younger(.from13to15, MinorInfo(ageGroup: "16_17", state: "approved")))
    }

    // MARK: - The store install

    func testAWantedInstallIsSentUntilKept() async {
        make()
        await check.installCheck(minor: wantedMinor, refresh: false)
        XCTAssertEqual(installs, ["header.payload.signature"])
        XCTAssertTrue(marks.marks.installKept, "the phone keeps only that it was kept")
        await check.installCheck(minor: wantedMinor, refresh: false)
        XCTAssertEqual(installs.count, 1, "kept: not sent again at every launch")
        await check.installCheck(minor: wantedMinor, refresh: true)
        XCTAssertEqual(installs.count, 2, "a check sends it again")
    }

    func testNotYetIsSentAgainNextTime() async {
        make()
        installKept = false
        await check.installCheck(minor: wantedMinor, refresh: false)
        XCTAssertFalse(marks.marks.installKept)
        installKept = true
        await check.installCheck(minor: wantedMinor, refresh: false)
        XCTAssertEqual(installs.count, 2)
        XCTAssertTrue(marks.marks.installKept)
    }

    func testAnInstallNotWantedIsNeverSent() async {
        make()
        marks.marks.installKept = true
        await check.installCheck(minor: MinorInfo(ageGroup: "13_15", state: "awaiting_parent", storeInstallWanted: false),
                                 refresh: true)
        await check.installCheck(minor: nil, refresh: true)
        XCTAssertEqual(installs, [])
        XCTAssertFalse(marks.marks.installKept, "no longer wanted: sent again once it is")
    }

    func testChecksSendAWantedInstallWhateverTheStoreSays() async {
        make()
        account = StoreAgeAccount(minor: wantedMinor)
        store.eligible = false
        await check.handle(.launch)
        XCTAssertEqual(installs.count, 1, "the first launch, without an age ask")
        await check.handle(.signIn)
        XCTAssertEqual(installs.count, 2, "each sign-in")
        await check.handle(.foreground)
        XCTAssertEqual(installs.count, 2, "an open that doesn't ask sends nothing more")
    }

    func testAnInstallWithoutATransactionIsNotSent() async {
        make()
        store.transaction = nil
        await check.installCheck(minor: wantedMinor, refresh: true)
        XCTAssertEqual(installs, [])
    }

    func testSigningOutForgetsTheKeptFlag() async {
        make()
        marks.marks.installKept = true
        check.signedOut()
        XCTAssertFalse(marks.marks.installKept)
    }

    // MARK: - Significant changes

    private func pendingChange() -> SignificantChange {
        SignificantChange(id: "privacy-1.1", effectiveAt: "2027-01-05T00:00:00Z", description: "Our Privacy Policy changed.")
    }

    func testNoRuleNoQuestion() async {
        make()
        changes = [pendingChange()]
        await check.checkChanges()
        XCTAssertFalse(check.parentNeeded)
        XCTAssertEqual(configReads, 0, "nothing read when Apple asks for nothing")
    }

    func testAParentsConsentHoldsTheAppUntilItComes() async {
        make()
        store.rule = .parentalConsent
        changes = [pendingChange()]
        await check.checkChanges()
        XCTAssertTrue(check.parentNeeded)
        XCTAssertEqual(marks.marks.pendingChange, "privacy-1.1", "kept, so the hold survives a restart")
        XCTAssertEqual(store.parentAsks, ["Our Privacy Policy changed."], "asked once on its own")
        await check.checkChanges()
        XCTAssertEqual(store.parentAsks.count, 1)
        await check.askParentAgain()
        XCTAssertEqual(store.parentAsks.count, 2, "\"Ask a parent\" sends it again")
        await check.parentAnswered(ParentAnswer(description: "Our Privacy Policy changed.", approved: false))
        XCTAssertTrue(check.parentNeeded, "declined: the same screen stays")
        await check.parentAnswered(ParentAnswer(description: "Our Privacy Policy changed.", approved: true))
        XCTAssertFalse(check.parentNeeded)
        XCTAssertEqual(marks.marks.answeredChanges, ["privacy-1.1"])
        XCTAssertNil(marks.marks.pendingChange)
    }

    func testTheConsentHoldComesBackAfterARestartAndIsNotAskedOnItsOwnAgain() async {
        make()
        marks.marks.pendingChange = "privacy-1.1"
        check.restoreHolds()
        XCTAssertTrue(check.parentNeeded, "held from the first frame")
        store.rule = .parentalConsent
        changes = [pendingChange()]
        await check.checkChanges()
        XCTAssertTrue(check.parentNeeded)
        XCTAssertEqual(store.parentAsks, [], "asked before this run: only the button sends it")
    }

    func testTheConsentHoldDoesNotDependOnTheSession() async {
        make()
        store.rule = .parentalConsent
        changes = [pendingChange()]
        signedIn = false
        await check.checkChanges()
        XCTAssertTrue(check.parentNeeded, "the consent belongs to the Apple Account")
        check.signedOut()
        XCTAssertTrue(check.parentNeeded, "a sign-out doesn't end it")
    }

    func testWhenAppleCantSayTheHoldStays() async {
        make()
        store.rule = .parentalConsent
        changes = [pendingChange()]
        await check.checkChanges()
        store.rule = nil
        await check.checkChanges()
        XCTAssertTrue(check.parentNeeded)
        store.rule = .parentalConsent
        changes = nil
        await check.checkChanges()
        XCTAssertTrue(check.parentNeeded, "the list unread changes nothing")
        changes = [pendingChange()]
        store.transaction = nil
        await check.checkChanges()
        XCTAssertTrue(check.parentNeeded, "the install date unread changes nothing")
    }

    func testWhenAppleNoLongerAsksTheHoldGoes() async {
        make()
        store.rule = .parentalConsent
        changes = [pendingChange()]
        await check.checkChanges()
        store.rule = .notRequired
        await check.checkChanges()
        XCTAssertFalse(check.parentNeeded)
        XCTAssertNil(marks.marks.pendingChange)
    }

    func testAChangeBeforeTheInstallOrNotYetInEffectIsNotAsked() async {
        make()
        store.rule = .parentalConsent
        store.transaction = AppTransactionFacts(jws: "j", originalPurchaseDate: SignificantChange.date("2027-02-01T00:00:00Z")!)
        changes = [pendingChange()]
        await check.checkChanges()
        XCTAssertFalse(check.parentNeeded)
        store.transaction = AppTransactionFacts(jws: "j", originalPurchaseDate: .distantPast)
        changes = [SignificantChange(id: "later", effectiveAt: "2030-01-01T00:00:00Z", description: "Later.")]
        await check.checkChanges()
        XCTAssertFalse(check.parentNeeded)
        XCTAssertEqual(store.parentAsks, [])
    }

    func testAnAdultAcknowledgesOnce() async {
        make()
        store.rule = .adultNotification
        changes = [pendingChange()]
        await check.checkChanges()
        XCTAssertFalse(check.parentNeeded)
        XCTAssertEqual(store.acknowledgments, ["Our Privacy Policy changed."])
        XCTAssertEqual(marks.marks.answeredChanges, ["privacy-1.1"])
        await check.checkChanges()
        XCTAssertEqual(store.acknowledgments.count, 1, "once")
    }

    func testAnAcknowledgmentNotShownIsAskedAgain() async {
        make()
        store.rule = .adultNotification
        store.acknowledgmentResult = false
        changes = [pendingChange()]
        await check.checkChanges()
        XCTAssertEqual(marks.marks.answeredChanges, [])
        await check.checkChanges()
        XCTAssertEqual(store.acknowledgments.count, 2)
    }

    /// One sheet at a time, and the account first: a change check asked for
    /// while the younger-age screen is up runs once it is settled.
    func testAChangeCheckWaitsForTheYoungerScreen() async {
        make()
        await check.handle(.launch)
        store.rule = .adultNotification
        changes = [pendingChange()]
        await check.checkChanges()
        XCTAssertEqual(store.acknowledgments, [])
        let line = await check.changeAccount(password: "pw")
        XCTAssertNil(line)
        XCTAssertEqual(store.acknowledgments, ["Our Privacy Policy changed."])
    }
}
