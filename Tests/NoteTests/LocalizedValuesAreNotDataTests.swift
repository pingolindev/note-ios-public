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

/// A word in the app's language is for a person to read. Matched
/// against the server's text, stored, sent, or compared to decide
/// something, it works in English and breaks in every other language.
/// The same checks as Track for iOS's LocalizedValuesAreNotDataTests.
/// The words Note writes into a note on purpose (a conflict copy's
/// title, a scan's or a shared file's name) are text a person reads
/// there, in the language shown when they were written.
final class LocalizedValuesAreNotDataTests: XCTestCase {

    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// Comparisons of a translated value that are right, each with why. None today.
    static let allowed: [String: String] = [:]

    private static func sources() throws -> [(name: String, text: String)] {
        try LocalizationTests.sourceFiles().map { file in
            ((file as NSString).lastPathComponent, try LocalizationTests.read(file))
        }
    }

    /// The code alone: a comment says "class" and "struct" too.
    private static func code(_ text: String) -> String {
        text.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces).hasPrefix("//") ? "" : $0 }.joined(separator: "\n")
    }

    /// Every translated constant (`static let x = String(localized: …)`,
    /// `static var x: String { String(localized: …) }`, a LocalizedStringResource),
    /// by the type it is declared in.
    private static func translatedConstants(_ sources: [(name: String, text: String)]) throws
        -> [(type: String, name: String, file: String)] {
        let declaration = try NSRegularExpression(pattern:
            #"\b(?:nonisolated\s+)?static\s+(?:nonisolated\s+)?(?:let|var)\s+(\w+)\s*"#
            + #"(?::\s*(?:String|LocalizedStringResource)\s*)?(?:=|\{)\s*\n?\s*(?:String\(localized:|")"#)
        let typeName = try NSRegularExpression(pattern: #"\b(?:enum|struct|class|extension|actor)\s+(\w+)"#)
        var out: [(String, String, String)] = []
        for (file, text) in sources {
            let code = Self.code(text)
            let ns = code as NSString
            for match in declaration.matches(in: code, range: NSRange(location: 0, length: ns.length)) {
                let declared = ns.substring(with: match.range)
                // `static let name = "…"` is a translated constant only as a LocalizedStringResource.
                if declared.hasSuffix("\""), !declared.contains("LocalizedStringResource") { continue }
                let name = ns.substring(with: match.range(at: 1))
                let before = NSRange(location: 0, length: match.range.location)
                let type = typeName.matches(in: code, range: before).last.map { ns.substring(with: $0.range(at: 1)) } ?? ""
                out.append((type, name, file))
            }
        }
        return out
    }

    /// A translated constant compared with anything: `==`, `!=`, `contains`,
    /// `hasPrefix`, `hasSuffix`.
    func testNoTranslatedConstantIsMatched() throws {
        let sources = try Self.sources()
        let constants = try Self.translatedConstants(sources)
        XCTAssertGreaterThanOrEqual(constants.count, 20, "the scan found the translated constants")
        XCTAssertTrue(constants.contains { $0.type == "StoreAgeCopy" && $0.name == "guardianHeld" })
        XCTAssertTrue(constants.contains { $0.type == "ServerPushWords" && $0.name == "finishShares" })
        var offending: [String] = []
        for (file, text) in sources {
            for (index, line) in Self.code(text).components(separatedBy: "\n").enumerated() {
                if Self.allowed.keys.contains(where: { line.contains($0) }) { continue }
                for constant in constants where line.contains(constant.name) {
                    let owner = constant.file == file ? "(?:\(constant.type)\\.|Self\\.)?" : "\(constant.type)\\."
                    let operand = "\(owner)\(constant.name)\\b(?:\\.lowercased\\(\\))?"
                    let pattern = "(?:==|!=)\\s*\(operand)|(?<![\\w.])\(operand)\\s*(?:==|!=)"
                        + "|\\.(?:contains|hasPrefix|hasSuffix)\\(\\s*\(operand)"
                    if line.range(of: pattern, options: .regularExpression) != nil {
                        offending.append("\(file):\(index + 1): \(line.trimmingCharacters(in: .whitespaces))")
                    }
                }
            }
        }
        XCTAssertEqual(offending, [], "a translated value decides something: use the server's English or a value")
    }

    /// No decision compares with a literal a catalog translates: on screen it
    /// is that literal's translation.
    func testNoShownWordIsComparedWithItsEnglish() throws {
        var keys = Set<String>()
        for path in LocalizationTests.catalogs { keys.formUnion(try LocalizationTests.catalog(path).keys) }
        let comparison = try NSRegularExpression(pattern:
            #"(?:==|!=)\s*"((?:[^"\\\n]|\\.)*)"|"((?:[^"\\\n]|\\.)*)"\s*(?:==|!=)|\.(?:contains|hasPrefix|hasSuffix)\(\s*"((?:[^"\\\n]|\\.)*)""#)
        var offending: [String] = []
        for (file, text) in try Self.sources() {
            for (index, line) in Self.code(text).components(separatedBy: "\n").enumerated() {
                let ns = line as NSString
                for match in comparison.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
                    let range = (1...3).map { match.range(at: $0) }.first { $0.location != NSNotFound }!
                    let literal = ns.substring(with: range)
                    if keys.contains(literal), literal.range(of: "[A-Za-z]{2}", options: .regularExpression) != nil {
                        offending.append("\(file):\(index + 1): \(line.trimmingCharacters(in: .whitespaces))")
                    }
                }
            }
        }
        XCTAssertEqual(offending, [])
    }

    /// No translated word is stored or sent: not into UserDefaults or the
    /// keychain, not into a request, a header or a notification's userInfo.
    func testNoTranslatedWordIsStoredOrSent() throws {
        let sink = #"UserDefaults|\.set\(|setValue\(|httpBody|\.encode\(|userInfo|[Kk]eychain|\.write\("#
        var offending: [String] = []
        for (file, text) in try Self.sources() {
            for (index, line) in Self.code(text).components(separatedBy: "\n").enumerated()
            where line.contains("String(localized:") && line.range(of: sink, options: .regularExpression) != nil {
                offending.append("\(file):\(index + 1): \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
        XCTAssertEqual(offending, [])
    }

    /// The finish alert's words are the server's English, which is also the key
    /// iOS looks up: the one place a server's sentence and the catalog meet.
    func testTheServersSentenceIsTheKeyNotAMatch() {
        XCTAssertEqual(ServerPushWords.finishShares.key, "Someone you invited has joined Pingolin.")
    }
}
