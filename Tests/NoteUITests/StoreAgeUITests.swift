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

/// The store age screens against the development servers,
/// with the debug build's scenario store in place of the
/// App Store (simulators can't answer Declared Age Range).
///
/// The move-down case moves the account down to 13 to 15. A throwaway
/// adult account only, never a shared one, with credentials that
/// reach the runner only with the TEST_RUNNER_ prefix:
///
///   TEST_RUNNER_NOTE_STORE_AGE_EMAIL=... TEST_RUNNER_NOTE_STORE_AGE_PASSWORD=... \
///   xcodebuild test -only-testing:NoteUITests/StoreAgeUITests ...
final class StoreAgeUITests: XCTestCase {

    override func setUpWithError() throws { continueAfterFailure = false }

    private func credentials() throws -> (String, String) {
        let env = ProcessInfo.processInfo.environment
        let email = env["NOTE_STORE_AGE_EMAIL"] ?? env["TEST_RUNNER_NOTE_STORE_AGE_EMAIL"] ?? ""
        let password = env["NOTE_STORE_AGE_PASSWORD"] ?? env["TEST_RUNNER_NOTE_STORE_AGE_PASSWORD"] ?? ""
        try XCTSkipIf(email.isEmpty || password.isEmpty, "Set NOTE_STORE_AGE_EMAIL and NOTE_STORE_AGE_PASSWORD")
        return (email, password)
    }

    @MainActor
    private func signIn(_ app: XCUIApplication, _ email: String, _ password: String) {
        let emailField = app.textFields["Email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 30), "no sign-in screen")
        emailField.tap(); emailField.typeText(email)
        let pw = app.secureTextFields["Password"]
        pw.tap(); pw.typeText(password)
        app.buttons["Sign In"].tap()
        dismissSavePasswordPromptIfPresent(app, timeout: 8)
        allowNotificationsIfAsked()
    }

    /// The notification permission alert a sign-in raises, answered so it
    /// covers nothing.
    @MainActor
    private func allowNotificationsIfAsked(timeout: TimeInterval = 6) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons["Allow"]
        if allow.waitForExistence(timeout: timeout) { allow.tap() }
    }

    /// Types into a field once it has keyboard focus: a sheet still moving in
    /// takes the first tap without focusing it, and a second tap on a focused
    /// secure field opens its menu instead (which then eats the next tap).
    @MainActor
    private func type(_ text: String, into field: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no field")
        func focused() -> Bool { (field.value(forKey: "hasKeyboardFocus") as? Bool) == true }
        for _ in 0..<4 where !focused() {
            field.tap()
            let until = Date().addingTimeInterval(3)
            while !focused(), Date() < until { Thread.sleep(forTimeInterval: 0.2) }
        }
        field.typeText(text)
    }

    @MainActor
    private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// A significant change a parent has to approve holds the whole app on one
    /// line, signed in or not (the consent belongs to the Apple Account), until
    /// the approval comes. No account needed.
    @MainActor
    func testAParentsApprovalOpensTheApp() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-UITestCleanState", "-StoreAgeFake", "18_plus",
                                "-StoreAgeChangeRule", "consent", "-StoreAgeParentAnswer", "approve",
                                "-StoreAgeTestChange", "Our Privacy Policy changed."]
        app.launch()

        let line = app.staticTexts["store-age-parent-needed"]
        XCTAssertTrue(line.waitForExistence(timeout: 30), "no hold:\n\(app.debugDescription)")
        XCTAssertEqual(line.label, "A parent needs to approve the latest changes.")
        XCTAssertEqual(app.buttons["store-age-ask-parent"].label, "Ask a parent")
        XCTAssertFalse(app.buttons["Sign out"].exists, "the consent belongs to the Apple Account")
        XCTAssertFalse(app.textFields["Email"].exists, "nothing of the app behind it")
        keep(app, "1-parent-needed")

        // The scenario's parent approves a few seconds after the ask.
        XCTAssertTrue(line.waitForNonExistence(timeout: 30), "the approval did not open the app")
        XCTAssertTrue(app.textFields["Email"].waitForExistence(timeout: 20), "no app after the approval")
        keep(app, "2-approved")
    }

    /// An adult account the App Store calls 13 to 15: the screen in place of
    /// the notes, a wrong password refused as in account deletion, then the
    /// move down, after which Note's page shows its own waiting screen.
    @MainActor
    func testAnAdultAccountTheStoreCallsYoungerMovesDown() throws {
        let (email, password) = try credentials()
        let app = XCUIApplication()
        app.launchArguments += ["-UITestCleanState", "-StoreAgeFake", "13_15"]
        app.launch()
        signIn(app, email, password)

        let title = app.staticTexts["store-age-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 40), "no store age screen:\n\(app.debugDescription)")
        XCTAssertEqual(title.label, "Your Apple Account says you're 13 to 15.")
        XCTAssertTrue(app.staticTexts["This Pingolin account is set up for someone older."].exists)
        XCTAssertEqual(app.buttons["store-age-change"].label, "Change this account to 13 to 15")
        XCTAssertEqual(app.buttons["store-age-sign-out"].label, "Sign out")
        XCTAssertFalse(app.webViews.firstMatch.exists, "no notes behind it")
        keep(app, "1-younger")

        app.buttons["store-age-change"].tap()
        let text = app.staticTexts["store-age-confirm-text"]
        XCTAssertTrue(text.waitForExistence(timeout: 10), "no confirm")
        XCTAssertEqual(text.label, "A parent will need to approve this account. "
            + "You'll leave your circles, and circles you started will end.")
        type("not the password", into: app.secureTextFields["store-age-password"], in: app)
        app.buttons["store-age-confirm"].tap()
        // iOS offers to save a password typed into a password field; it covers the sheet.
        dismissSavePasswordPromptIfPresent(app, timeout: 8)
        let error = app.staticTexts.matching(identifier: "store-age-error").firstMatch
        XCTAssertTrue(error.waitForExistence(timeout: 30), "no refusal shown:\n\(app.debugDescription)")
        XCTAssertTrue(error.label.contains("Invalid password"), error.label)
        keep(app, "2-wrong-password")

        // Cancel keeps the screen; a fresh confirm takes the right password.
        app.buttons["store-age-cancel"].tap()
        XCTAssertTrue(app.buttons["store-age-cancel"].waitForNonExistence(timeout: 10), "the confirm stayed")
        let change = app.buttons["store-age-change"]
        let until = Date().addingTimeInterval(10)
        while !change.isHittable, Date() < until { Thread.sleep(forTimeInterval: 0.2) }
        change.tap()
        type(password, into: app.secureTextFields["store-age-password"], in: app)
        app.buttons["store-age-confirm"].tap()
        dismissSavePasswordPromptIfPresent(app, timeout: 8)

        XCTAssertTrue(title.waitForNonExistence(timeout: 40), "the screen stayed")
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.waitForExistence(timeout: 40), "no page after the change")
        let waiting = web.staticTexts["A parent needs to approve this account"]
        XCTAssertTrue(waiting.waitForExistence(timeout: 60), "Note's waiting screen did not come:\n\(app.debugDescription)")
        keep(app, "3-waiting-for-a-parent")
    }
}
