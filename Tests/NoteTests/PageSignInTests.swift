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

/// The page going for the account site's sign-in (its own sign-out, or a
/// session ended elsewhere that its re-check saw first): the app asks the auth
/// server itself and shows its own sign-in, never that page inside the app.
final class PageSignInTests: XCTestCase {

    private let dev = "https://account.pingolindev.com"

    func testTheAccountSitesSignInPageIsRecognised() {
        for (address, expected) in [
            ("https://account.pingolindev.com/login", true),
            ("https://account.pingolindev.com/login?redirect=https%3A%2F%2Fnote.pingolindev.com%2F", true),
            ("https://account.pingolindev.com/login/", true),
            ("https://ACCOUNT.pingolindev.com/Login", true),
            ("https://account.pingolindev.com/", false),
            ("https://account.pingolindev.com/family", false),
            ("https://account.pingolindev.com/login-help", false),
            ("https://account.pingolindev.com/settings/login", false),
            ("https://note.pingolindev.com/login", false),
            ("http://account.pingolindev.com/login", false),
            ("https://account.pingolindev.com:8443/login", false),
            ("https://account.pingolindev.com.example.net/login", false),
            ("https://account.pingolin.com/login", false),
        ] {
            XCTAssertEqual(WebShellModel.isAccountSiteSignIn(URL(string: address)!, accountBase: dev), expected, address)
        }
        XCTAssertTrue(WebShellModel.isAccountSiteSignIn(URL(string: "http://localhost:3001/login")!,
                                                        accountBase: "http://localhost:3001"))
        XCTAssertFalse(WebShellModel.isAccountSiteSignIn(URL(string: "http://localhost:3000/login")!,
                                                         accountBase: "http://localhost:3001"))
    }

    /// Refused: the session ends here. Alive: the page loads again, twice a
    /// minute at most. Nothing learnt, or a refusal that ended nothing: the
    /// retry screen.
    @MainActor
    func testWhatTheAppDoesWithItsOwnCheck() {
        var asked = 0
        let ends = { () -> Bool in asked += 1; return true }
        let endsNothing = { () -> Bool in asked += 1; return false }

        XCTAssertEqual(WebShellModel.pageSignInStep(.refused, ended: ends, reloadsLately: 0), .signedOut)
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(WebShellModel.pageSignInStep(.refused, ended: endsNothing, reloadsLately: 0), .retry)
        XCTAssertEqual(asked, 2)

        asked = 0
        XCTAssertEqual(WebShellModel.pageSignInStep(.refreshed, ended: ends, reloadsLately: 0), .reload)
        XCTAssertEqual(WebShellModel.pageSignInStep(.refreshed, ended: ends, reloadsLately: 1), .reload)
        XCTAssertEqual(WebShellModel.pageSignInStep(.refreshed, ended: ends, reloadsLately: 2), .retry)
        XCTAssertEqual(WebShellModel.pageSignInStep(.noAnswer, ended: ends, reloadsLately: 0), .retry)
        XCTAssertEqual(asked, 0, "only a refusal ends the session")
        XCTAssertEqual(WebShellModel.pageSignInReloadLimit, 2)
        XCTAssertEqual(WebShellModel.pageSignInReloadWindow, 60)
        XCTAssertEqual(WebShellModel.pageSignInCheckLimit, 20)
    }

    /// The navigation is cancelled and the app's check runs before any rule
    /// lets the account site render in the app; the check is the foreground's.
    func testTheShellChecksBeforeTheAccountSiteCanRender() throws {
        let shell = try source("App/Views/WebShellView.swift")
        let http = try XCTUnwrap(shell.range(of: "case \"http\", \"https\":"))
        let rest = String(shell[http.upperBound...])
        assertInOrder(rest, [
            "if navigationAction.targetFrame?.isMainFrame != false,",
            "Self.isAccountSiteSignIn(url, accountBase: AppConfiguration.shared.accountBaseURL) {",
            "decisionHandler(.cancel)",
            "pageWentForSignIn()",
            "return",
            "let portal = AppConfiguration.shared.accountBaseURL",
        ], "the sign-in page rule comes first")

        let check = try body(shell, "private func pageWentForSignIn() {")
        assertInOrder(check, [
            "guard AuthManager.shared.isAuthenticated, !checkingPageSignIn else { return }",
            "let stamp = AuthManager.SessionStamp.current()",
            "await Self.bounded(Self.pageSignInCheckLimit) {",
            "answer.outcome = await APIService.shared.checkSessionOnReturn(within: 120)",
            "let outcome = settled ? answer.outcome : .noAnswer",
            "ended: { AuthManager.shared.expireSessionRefusedByServer(since: stamp) },",
            "case .reload:",
            "await self.seedCookies(refreshFirst: false)",
            "self.loadHome()",
            "case .retry:",
            "self.loadFailed = true",
        ], "the app's own check")
    }

    // MARK: - Helpers

    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    /// The body of `func <name>` up to the next `\n    }\n` at its depth.
    private func body(_ text: String, _ signature: String) throws -> String {
        let start = try XCTUnwrap(text.range(of: signature), "no \(signature)")
        let rest = text[start.upperBound...]
        let end = try XCTUnwrap(rest.range(of: "\n    }\n"), "no end of \(signature)")
        return String(rest[..<end.lowerBound])
    }

    private func assertInOrder(_ text: String, _ marks: [String], _ what: String,
                               file: StaticString = #filePath, line: UInt = #line) {
        var at = text.startIndex
        for mark in marks {
            guard let r = text.range(of: mark, range: at..<text.endIndex) else {
                return XCTFail("\(what): \(mark) missing or out of order", file: file, line: line)
            }
            at = r.upperBound
        }
    }
}
