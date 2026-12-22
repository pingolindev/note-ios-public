//
// Copyright (c) 2026 Pingolin LLC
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
//

import XCTest
@testable import Note

/// The host the web page runs on in each build. The page decides some things
/// by its own host and nothing else: boards are offered on note.pingolin.com
/// and note.pingolindev.com (note ui lib/board/offered.ts), so the App Store
/// build offers boards because its shell loads https://note.pingolin.com.
/// Tests run a Debug build, so the Release rule is read from the source.
final class WebShellHostTests: XCTestCase {

    private func source(_ relative: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8)
    }

    func testEachEnvironmentLoadsItsOwnSite() {
        XCTAssertEqual(URL(string: AppEnvironment.production.webBaseURL)?.host, "note.pingolin.com")
        XCTAssertEqual(URL(string: AppEnvironment.development.webBaseURL)?.host, "note.pingolindev.com")
    }

    func testTheShellLoadsTheSiteOfItsBuild() throws {
        let shell = try source("App/Views/WebShellView.swift")
        XCTAssertTrue(shell.contains("private var origin: String { AppConfiguration.shared.webBaseURL }"),
                      "the shell's origin is the build's site")
        XCTAssertTrue(shell.contains("func loadHome() {\n        loadFailed = false\n        if let url = URL(string: origin) {\n            webView?.load(URLRequest(url: url))"),
                      "and the page it loads is there")
        let config = try source("App/Configuration.swift")
        let getter = config.components(separatedBy: "var environment: AppEnvironment {").dropFirst().first ?? ""
        let afterElse = getter.components(separatedBy: "#else\n").dropFirst().first ?? ""
        let release = afterElse.components(separatedBy: "#endif").first ?? ""
        XCTAssertTrue(release.contains("return .production"), "a Release build is production")
        XCTAssertFalse(release.contains("defaults."), "with no switch at run time")
    }
}
