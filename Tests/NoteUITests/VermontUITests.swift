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

/// A minor's phone in Vermont, inside the app, against the
/// development servers, with the development Worker told to answer
/// "in Vermont" (`-VermontPretend vermont`, debug builds only). On a
/// simulator that hasn't answered the notification permission yet.
///
/// The account must be a throwaway approved minor's, never a shared one,
/// with credentials that reach the runner only with the TEST_RUNNER_ prefix:
///
///   TEST_RUNNER_NOTE_VERMONT_EMAIL=... TEST_RUNNER_NOTE_VERMONT_PASSWORD=... \
///   xcodebuild test -only-testing:NoteUITests/VermontUITests ...
final class VermontUITests: XCTestCase {

    override func setUpWithError() throws { continueAfterFailure = false }

    /// The notification permission alert, whichever process presents it.
    @MainActor
    private func allowButton(_ app: XCUIApplication) -> XCUIElement? {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for button in [springboard.buttons["Allow"], app.buttons["Allow"]] where button.exists {
            return button
        }
        return nil
    }

    @MainActor
    private func waitForAllow(_ app: XCUIApplication, timeout: TimeInterval) -> XCUIElement? {
        let until = Date().addingTimeInterval(timeout)
        repeat {
            if let button = allowButton(app) { return button }
            Thread.sleep(forTimeInterval: 0.5)
        } while Date() < until
        return nil
    }

    @MainActor
    private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// No permission ask at sign-in, the page's per-kind switches from the
    /// app's own answer, and iOS asked once a kind is turned on.
    @MainActor
    func testAMinorInVermontIsAskedForNotificationsOnlyAfterTurningAKindOn() throws {
        let env = ProcessInfo.processInfo.environment
        let email = env["NOTE_VERMONT_EMAIL"] ?? env["TEST_RUNNER_NOTE_VERMONT_EMAIL"] ?? ""
        let password = env["NOTE_VERMONT_PASSWORD"] ?? env["TEST_RUNNER_NOTE_VERMONT_PASSWORD"] ?? ""
        try XCTSkipIf(email.isEmpty || password.isEmpty, "Set NOTE_VERMONT_EMAIL and NOTE_VERMONT_PASSWORD")

        let app = XCUIApplication()
        app.launchArguments += ["-UITestCleanState", "-VermontPretend", "vermont", "-StoreAgeFake", "ineligible"]
        app.launch()
        let emailField = app.textFields["Email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 30), "no sign-in screen")
        emailField.tap(); emailField.typeText(email)
        let pw = app.secureTextFields["Password"]
        pw.tap(); pw.typeText(password)
        app.buttons["Sign In"].tap()
        dismissSavePasswordPromptIfPresent(app, timeout: 8)

        // Nothing turned on yet: no ask for permission at sign-in.
        XCTAssertNil(waitForAllow(app, timeout: 15), "asked for notifications at sign-in")

        let web = app.webViews.firstMatch
        XCTAssertTrue(web.waitForExistence(timeout: 40), "no page")
        // The app's opening cover stays over the page until it has painted.
        XCTAssertTrue(app.otherElements["session-splash"].waitForNonExistence(timeout: 40), "the page never painted")
        let settings = web.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 40), "no Settings button in the page")
        // A tap while the page is still settling can do nothing: tapped again
        // until the panel's device section is there.
        let panel = web.staticTexts["DEVICE"]
        for _ in 0..<4 where !panel.exists {
            settings.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            if panel.waitForExistence(timeout: 10) { break }
        }
        XCTAssertTrue(panel.exists, "the page's settings did not open:\n\(app.debugDescription)")
        // The page shows a minor in Vermont one switch per kind, each off.
        let hint = web.staticTexts["None arrive between midnight and 6 a.m."]
        XCTAssertTrue(hint.waitForExistence(timeout: 30), "no per-kind switches:\n\(app.debugDescription)")
        let reminders = web.switches.matching(NSPredicate(format: "label BEGINSWITH %@", "Reminders")).firstMatch
        let shared = web.switches.matching(NSPredicate(format: "label BEGINSWITH %@", "Shared notes")).firstMatch
        XCTAssertTrue(reminders.exists && shared.exists, "no switch per kind")
        XCTAssertEqual(String(describing: reminders.value ?? ""), "0", "each kind off until turned on")
        XCTAssertEqual(String(describing: shared.value ?? ""), "0", "each kind off until turned on")
        keep(app, "1-vermont-switches")

        var swipes = 0
        while !reminders.isHittable && swipes < 8 { web.swipeUp(); swipes += 1 }
        reminders.tap()

        // The page tells the app at once ('notifications' on pingolinNudge);
        // with a page from before that, the next return to the foreground asks.
        var allow = waitForAllow(app, timeout: 15)
        var path = "at once"
        if allow == nil {
            XCUIDevice.shared.press(.home)
            Thread.sleep(forTimeInterval: 2)
            app.activate()
            allow = waitForAllow(app, timeout: 30)
            path = "at the next foreground"
        }
        let button = try XCTUnwrap(allow, "no permission ask after turning a kind on")
        keep(app, "2-permission-ask " + path)
        button.tap()
    }
}
