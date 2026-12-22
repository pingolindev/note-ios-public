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

/// A session that ends on the page's side, against the development servers:
/// "Sign out" on the waiting-for-a-parent page, and a session revoked from
/// another one. Both come back to the app's own sign-in, never to the account
/// site's sign-in page inside the app.
///
/// Throwaway accounts only, never a shared one. Everything reaches the runner
/// with the TEST_RUNNER_ prefix:
///   TEST_RUNNER_NOTE_WAITING_EMAIL / _PASSWORD: an account waiting for a parent
///   TEST_RUNNER_NOTE_REVOKED_EMAIL / _PASSWORD: an adult account
///   TEST_RUNNER_NOTE_REVOKER_TOKEN: an access token of another session of that
///     adult account, which revokes the app's session
final class SessionEndUITests: XCTestCase {

    override func setUpWithError() throws { continueAfterFailure = false }

    private static let authBase = "https://api-auth.pingolindev.com"

    private func setting(_ name: String) -> String {
        let env = ProcessInfo.processInfo.environment
        return env["NOTE_\(name)"] ?? env["TEST_RUNNER_NOTE_\(name)"] ?? ""
    }

    @MainActor
    private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    private func signIn(_ app: XCUIApplication, email: String, password: String) {
        let emailField = app.textFields["Email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 30), "no sign-in screen")
        emailField.tap(); emailField.typeText(email)
        let pw = app.secureTextFields["Password"]
        pw.tap(); pw.typeText(password)
        app.buttons["Sign In"].tap()
        dismissSavePasswordPromptIfPresent(app, timeout: 8)
    }

    /// The app's own sign-in screen.
    @MainActor
    private func showsAppSignIn(_ app: XCUIApplication) -> Bool {
        app.buttons["Sign In"].exists && app.staticTexts["Private notes"].exists
    }

    /// The account site's sign-in page, which must never show in the app.
    @MainActor
    private func showsAccountSiteSignIn(_ app: XCUIApplication) -> Bool {
        app.webViews.staticTexts["Sign in to Pingolin"].exists || app.webViews.buttons["Sign in"].exists
    }

    /// Waits for the app's sign-in, failing at once if the account site's
    /// sign-in page shows meanwhile. A sign-out confirmation is accepted.
    @MainActor
    private func expectAppSignIn(_ app: XCUIApplication, within timeout: TimeInterval, _ name: String) {
        let until = Date().addingTimeInterval(timeout)
        repeat {
            dismissSavePasswordPromptIfPresent(app, timeout: 0.2)
            if app.buttons["Logout"].exists, app.buttons["Logout"].isHittable { app.buttons["Logout"].tap() }
            if showsAppSignIn(app) { keep(app, "\(name): the app's sign-in"); return }
            if showsAccountSiteSignIn(app) {
                keep(app, "\(name): the account site's sign-in")
                XCTFail("\(name): the account site's sign-in page shows in the app")
                return
            }
            Thread.sleep(forTimeInterval: 0.5)
        } while Date() < until
        keep(app, "\(name): no sign-in")
        XCTFail("\(name): no sign-in screen within \(Int(timeout)) s:\n\(app.debugDescription)")
    }

    /// One request to the auth server, waited for.
    private func call(_ method: String, _ path: String, token: String) throws -> (Int, Data) {
        var request = URLRequest(url: URL(string: Self.authBase + path)!)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 30
        var result: (Int, Data)?
        var failure: Error?
        let done = expectation(description: "\(method) \(path)")
        URLSession.shared.dataTask(with: request) { data, response, error in
            failure = error
            result = ((response as? HTTPURLResponse)?.statusCode ?? 0, data ?? Data())
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 40)
        if let failure { throw failure }
        return result ?? (0, Data())
    }

    /// Revokes every session of the account but the token's own: the app's.
    private func revokeTheOtherSessions(token: String) throws -> Int {
        let (status, data) = try call("GET", "/api/v1/auth/sessions", token: token)
        XCTAssertEqual(status, 200, "the session list")
        let body = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let sessions = ((body?["data"] as? [String: Any])?["sessions"] as? [[String: Any]]) ?? []
        var revoked = 0
        for session in sessions where (session["is_current"] as? Bool) == false {
            guard let id = session["id"] as? String else { continue }
            let (gone, _) = try call("DELETE", "/api/v1/auth/sessions/\(id)", token: token)
            XCTAssertEqual(gone, 200, "revoking a session")
            revoked += 1
        }
        return revoked
    }

    /// "Sign out" on the waiting-for-a-parent page.
    @MainActor
    func testSignOutOnTheWaitingPageReturnsToTheAppsSignIn() throws {
        let email = setting("WAITING_EMAIL"), password = setting("WAITING_PASSWORD")
        try XCTSkipIf(email.isEmpty || password.isEmpty, "Set NOTE_WAITING_EMAIL and NOTE_WAITING_PASSWORD")

        let app = XCUIApplication()
        app.launchArguments += ["-UITestCleanState", "-StoreAgeFake", "ineligible"]
        app.launch()
        signIn(app, email: email, password: password)

        let waiting = app.webViews.staticTexts["A parent needs to approve this account"]
        XCTAssertTrue(waiting.waitForExistence(timeout: 60), "no waiting page:\n\(app.debugDescription)")
        keep(app, "the waiting page")
        let signOut = app.webViews.buttons["Sign out"]
        XCTAssertTrue(signOut.waitForExistence(timeout: 10), "no Sign out on the waiting page")
        // A touch at the button's centre, as a finger would: the element's own
        // tap() can land before the page listens.
        for _ in 0..<3 where signOut.exists {
            signOut.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            if !signOut.waitForExistence(timeout: 0) || app.buttons["Logout"].waitForExistence(timeout: 4) { break }
        }
        expectAppSignIn(app, within: 30, "Sign out on the waiting page")
    }

    /// A session revoked from another one while the app was away.
    @MainActor
    func testASessionRevokedWhileAwayReturnsToTheAppsSignIn() throws {
        let email = setting("REVOKED_EMAIL"), password = setting("REVOKED_PASSWORD")
        let token = setting("REVOKER_TOKEN")
        try XCTSkipIf(email.isEmpty || password.isEmpty || token.isEmpty,
                      "Set NOTE_REVOKED_EMAIL, NOTE_REVOKED_PASSWORD and NOTE_REVOKER_TOKEN")

        let app = XCUIApplication()
        app.launchArguments += ["-UITestCleanState", "-StoreAgeFake", "ineligible"]
        app.launch()
        signIn(app, email: email, password: password)
        XCTAssertTrue(app.webViews.buttons["Sign out"].waitForExistence(timeout: 60),
                      "no notes page:\n\(app.debugDescription)")
        keep(app, "the notes page")

        // Away: another app in front (the home button is not always taken on
        // the simulator).
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.activate()
        XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 15), "Settings did not open")
        XCTAssertTrue(app.wait(for: .runningBackgroundSuspended, timeout: 15) || app.state == .runningBackground,
                      "the app did not go to the background (\(app.state.rawValue))")
        XCTAssertGreaterThan(try revokeTheOtherSessions(token: token), 0, "nothing revoked")
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15), "the app did not come back")
        expectAppSignIn(app, within: 75, "a session revoked while away")
    }

    /// A session revoked from another one while the app stays open: the page's
    /// own re-check (once a minute) is the first to see it.
    @MainActor
    func testASessionRevokedWhileOpenReturnsToTheAppsSignIn() throws {
        let email = setting("REVOKED_EMAIL"), password = setting("REVOKED_PASSWORD")
        let token = setting("REVOKER_TOKEN")
        try XCTSkipIf(email.isEmpty || password.isEmpty || token.isEmpty,
                      "Set NOTE_REVOKED_EMAIL, NOTE_REVOKED_PASSWORD and NOTE_REVOKER_TOKEN")

        let app = XCUIApplication()
        app.launchArguments += ["-UITestCleanState", "-StoreAgeFake", "ineligible"]
        app.launch()
        signIn(app, email: email, password: password)
        XCTAssertTrue(app.webViews.buttons["Sign out"].waitForExistence(timeout: 60),
                      "no notes page:\n\(app.debugDescription)")
        XCTAssertGreaterThan(try revokeTheOtherSessions(token: token), 0, "nothing revoked")
        expectAppSignIn(app, within: 100, "a session revoked while open")
    }
}
