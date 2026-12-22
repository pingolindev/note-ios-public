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

/// The App Store build ships a language only once its translation has
/// been checked, and only the languages named here. ship-languages.sh
/// keeps PINGOLIN_SHIPPED_LANGUAGES' .lproj folders in a Release
/// build and fails the build if any other is left; ReleaseDev and
/// Debug carry all eight. A language joins by adding its code to
/// project.yml and here, together. The same gate as Track for iOS.
final class ShippedLanguagesTests: XCTestCase {

    /// The App Store's languages, in the order project.yml names them.
    static let shipped = ["en", "de", "ko", "zh-Hans", "es", "ja", "fr", "pt"]

    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func source(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8)
    }

    func testTheAppStoreShipsOnlyTheApprovedLanguages() throws {
        let project = try source("project.yml")
        let line = try XCTUnwrap(project.components(separatedBy: "\n")
            .first { $0.trimmingCharacters(in: .whitespaces).hasPrefix("PINGOLIN_SHIPPED_LANGUAGES:") })
        let value = line.components(separatedBy: ":").dropFirst().joined(separator: ":")
            .trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        XCTAssertEqual(value.split(separator: " ").map(String.init), Self.shipped)
        XCTAssertEqual(project.components(separatedBy: "PINGOLIN_SHIPPED_LANGUAGES:").count - 1, 1, "one flag")
        for code in Self.shipped {
            XCTAssertTrue(AppLanguage.tags.contains(code), "\(code) is not one of the catalogs' codes")
        }
    }

    /// Every bundle a person reads words from runs the script: the app, the
    /// notification extension, the share extension and the widgets.
    func testTheAppAndEveryExtensionRunTheScript() throws {
        let project = try source("project.yml")
        XCTAssertEqual(project.components(separatedBy: "        script: '\"${SRCROOT}/ship-languages.sh\"'").count - 1, 4)
        XCTAssertEqual(project.components(separatedBy: "        ENABLE_USER_SCRIPT_SANDBOXING: NO").count - 1, 4)
    }

    /// The script acts on Release alone, keeps the flag's languages, and fails a
    /// build that still holds another.
    func testTheScriptKeepsTheFlagsLanguagesInRelease() throws {
        let script = try source("ship-languages.sh")
        XCTAssertTrue(script.contains(#"[ "${CONFIGURATION:-}" = "Release" ] || exit 0"#))
        XCTAssertTrue(script.contains(#"keep=" Base ${PINGOLIN_SHIPPED_LANGUAGES:-en} ""#))
        XCTAssertTrue(script.contains("exit 1"))
    }

    /// A Debug or ReleaseDev build (this one) carries every language.
    func testThisBuildCarriesEveryLanguage() {
        XCTAssertEqual(Set(Bundle.main.localizations).subtracting(["Base"]), Set(AppLanguage.tags))
    }
}
