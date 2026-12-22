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

/// The app in each of its languages: the sign-in screen, and the screen that
/// holds the app while a parent approves a change (no account needed). The
/// words shown are the catalog's for that language, and a screenshot of each
/// is kept for a person to look at.
final class LocalizedScreensUITests: XCTestCase {

    static let languages = ["fr", "de", "es", "ja", "ko", "pt", "zh-Hans"]

    override func setUpWithError() throws { continueAfterFailure = true }

    private static let catalog: [String: [String: Any]] = {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard let data = try? Data(contentsOf: root.appendingPathComponent("App/Localizable.xcstrings")),
              let doc = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let strings = doc["strings"] as? [String: [String: Any]] else { return [:] }
        return strings
    }()

    /// The catalog's words for `key` in `lang`.
    private func words(_ key: String, _ lang: String) -> String {
        let unit = ((Self.catalog[key]?["localizations"] as? [String: Any])?[lang] as? [String: Any])?["stringUnit"]
        return (unit as? [String: Any])?["value"] as? String ?? "(no \(lang) for \(key))"
    }

    @MainActor
    private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func launchArguments(_ lang: String) -> [String] {
        ["-AppleLanguages", "(\(lang))", "-AppleLocale", lang.replacingOccurrences(of: "-", with: "_"), "-UITestCleanState"]
    }

    /// All the sign-in screens first: the parent hold survives a relaunch by
    /// design (the pending change is kept on the phone), so it comes last.
    @MainActor
    func testTheSignInAndTheParentHoldInEveryLanguage() throws {
        XCTAssertFalse(Self.catalog.isEmpty, "the catalog was not found beside the tests")
        for lang in Self.languages {
            let app = XCUIApplication()
            app.launchArguments += launchArguments(lang)
            app.launch()
            XCTAssertTrue(app.staticTexts[words("Private notes", lang)].waitForExistence(timeout: 30),
                          "\(lang): no sign-in screen in \(lang):\n\(app.debugDescription)")
            XCTAssertTrue(app.buttons[words("Sign In", lang)].exists, "\(lang): the Sign In button")
            XCTAssertTrue(app.staticTexts["Note"].exists, "\(lang): the app's name stays as it is")
            keep(app, "\(lang) sign-in")
            app.terminate()
        }
        for lang in Self.languages {
            let held = XCUIApplication()
            held.launchArguments += launchArguments(lang) + [
                "-StoreAgeFake", "18_plus", "-StoreAgeChangeRule", "consent", "-StoreAgeTestChange", "A change.",
            ]
            held.launch()
            let line = held.staticTexts["store-age-parent-needed"]
            XCTAssertTrue(line.waitForExistence(timeout: 30), "\(lang): no hold:\n\(held.debugDescription)")
            XCTAssertEqual(line.label, words("A parent needs to approve the latest changes.", lang), lang)
            XCTAssertEqual(held.buttons["store-age-ask-parent"].label, words("Ask a parent", lang), lang)
            keep(held, "\(lang) parent hold")
            held.terminate()
        }

        // The change waits for a parent on this simulator until a launch whose
        // store needs no consent clears it, so the tests after this one get the app.
        let clean = XCUIApplication()
        clean.launchArguments += ["-UITestCleanState", "-StoreAgeFake", "18_plus"]
        clean.launch()
        XCTAssertTrue(clean.textFields["Email"].waitForExistence(timeout: 30),
                      "the change still waits:\n\(clean.debugDescription)")
        XCTAssertFalse(clean.staticTexts["store-age-parent-needed"].exists)
        clean.terminate()
    }
}
