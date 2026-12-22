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

/// The page's "Delete account" row (`pingolin-settings://open?section=account`)
/// opens the delete screen itself, not Settings focused on an Account group that
/// held only that button. SwiftUI's sheet content cannot be driven from a unit
/// test here, so this reads the source, the way ServiceWorkersAtLaunchTests does.
final class DeleteAccountOpensDirectlyTests: XCTestCase {

    private func source(_ relative: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8)
    }

    func testTheAccountSectionPresentsTheDeleteScreenAndEverythingElseSettings() throws {
        let shell = try source("App/Views/WebShellView.swift")
        let sheet = shell.components(separatedBy: ".sheet(isPresented: $model.showSettings").dropFirst().first ?? ""
        let body = sheet.components(separatedBy: ".sheet(isPresented: $model.showPremium").first ?? ""
        XCTAssertTrue(body.contains("if model.settingsSection == WebAppDeviceState.sectionAccount {"),
                      "the account section is told apart")
        XCTAssertTrue(body.contains("NavigationStack { DeleteAccountSheet() }"),
                      "and gets the delete screen, in a navigation stack for its title and Cancel")
        XCTAssertTrue(body.contains("SettingsView(focus: model.settingsSection)"),
                      "every other section still gets Settings")
    }

    func testTheDeleteScreenStillCarriesItsOwnCancel() throws {
        // Presented as the sheet's root, its Cancel is the way back: it must
        // still dismiss, or the sheet could only be swiped away.
        let settings = try source("App/Views/SettingsView.swift")
        let screen = settings.components(separatedBy: "struct DeleteAccountSheet: View {").dropFirst().first ?? ""
        XCTAssertTrue(screen.contains("Button(\"Cancel\") { dismiss() }"))
    }

    /// No typed word: "DELETE" would be an English word in every language.
    /// The password, then a yes in an alert, as Note for Android and Track
    /// for iOS ask; the button is ready once a password is in.
    func testTheDeleteScreenAsksForThePasswordThenAYesAndNoTypedWord() throws {
        let settings = try source("App/Views/SettingsView.swift")
        let screen = settings.components(separatedBy: "struct DeleteAccountSheet: View {").dropFirst().first ?? ""
        XCTAssertFalse(screen.contains("DELETE"), "no typed word")
        XCTAssertFalse(screen.contains("confirmText"))
        XCTAssertTrue(screen.contains("SecureField(\"Your account password\", text: $password)"))
        XCTAssertTrue(screen.contains("return !password.isEmpty\n"), "ready once a password is in")
        // Whitespace aside, so the indentation of the source does not matter.
        func squeezed(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        XCTAssertTrue(squeezed(screen).contains(squeezed("""
            Button(role: .destructive) {
                confirming = true
            } label:
            """)), "the button asks first")
        XCTAssertTrue(squeezed(screen).contains(squeezed("""
            .alert("Delete Account", isPresented: $confirming) {
                Button("Delete", role: .destructive) { Task { await submit() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This cannot be undone.")
            }
            """)), "and the yes deletes")
    }
}
