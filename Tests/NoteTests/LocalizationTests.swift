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

/// The app's own words are in the String Catalogs, in all eight languages:
/// every localized literal has its entry, every entry has every language with
/// the same placeholders, and no prose literal stays outside the catalogs
/// unless NotUserFacing.json says why it is not for a person (a log line, a
/// header, a protocol code).
///
/// Catalogs, by where the code runs: App/Localizable (the app), NoteShareExt,
/// NoteWidgets (each extension its own), table "Finisher" (App/Finisher, in
/// the app and the notification extension) and table "Shared" (Shared/, in the
/// app and both extensions that compile it), plus InfoPlist catalogs.
final class LocalizationTests: XCTestCase {

    static let languages = ["fr", "de", "es", "ja", "ko", "pt", "zh-Hans"]
    static let sourceFolders = ["App", "Shared", "NoteShareExt", "NoteWidgets", "NotificationExtension"]
    static let tables = ["Finisher": "App/Finisher/Finisher.xcstrings", "Shared": "Shared/Shared.xcstrings"]
    static let catalogs = [
        "App/Localizable.xcstrings", "App/Finisher/Finisher.xcstrings", "Shared/Shared.xcstrings",
        "NoteShareExt/Localizable.xcstrings", "NoteWidgets/Localizable.xcstrings",
    ]
    static let infoPlistCatalogs = [
        "App/InfoPlist.xcstrings": "App/Info.plist",
        "NoteShareExt/InfoPlist.xcstrings": "NoteShareExt/Info.plist",
    ]

    // MARK: - Every entry, every language

    func testEveryEntryHasEveryLanguageWithTheSamePlaceholders() throws {
        for path in Self.catalogs + Array(Self.infoPlistCatalogs.keys) {
            let strings = try Self.catalog(path)
            XCTAssertFalse(strings.isEmpty, "\(path) is empty")
            for (key, entry) in strings {
                let english = Self.value(entry, "en") ?? key
                for lang in Self.languages {
                    guard let value = Self.value(entry, lang), !value.isEmpty else {
                        XCTFail("\(path): \(lang) missing for \(key)")
                        continue
                    }
                    let state = Self.state(entry, lang)
                    XCTAssertTrue(["translated", "needs_review"].contains(state), "\(path): \(lang) is \(state) for \(key)")
                    XCTAssertEqual(Self.specifiers(value), Self.specifiers(english),
                                   "\(path): \(lang) placeholders differ for \(key)")
                }
            }
        }
    }

    // MARK: - Every localized literal has its entry, and every entry a use

    func testEveryLocalizedLiteralIsInItsCatalogsAndEveryEntryIsUsed() throws {
        var used: [String: Set<String>] = [:]
        for file in try Self.sourceFiles() {
            let text = Self.stripped(try Self.read(file))
            for (key, table) in Self.localizedLiterals(in: text) {
                for path in Self.catalogs(for: file, table: table) {
                    used[path, default: []].insert(key)
                }
            }
        }
        for path in Self.catalogs {
            let keys = Set(try Self.catalog(path).keys.map(Self.normalized))
            let wanted = used[path] ?? []
            for key in wanted.subtracting(keys).sorted() { XCTFail("\(path) has no entry for “\(key)”") }
            for key in keys.subtracting(wanted).sorted() { XCTFail("\(path): “\(key)” is used nowhere") }
        }
        XCTAssertNil(used["NotificationExtension/Localizable.xcstrings"],
                     "the notification extension has its own words now: give it a catalog")
    }

    // MARK: - No prose outside the catalogs

    func testNoUserFacingLiteralStaysOutsideTheCatalogs() throws {
        let allowed = try Self.notUserFacing()
        var outside: [String] = []
        var stillThere = Set<String>()
        for file in try Self.sourceFiles() {
            let text = Self.stripped(try Self.read(file))
            let covered = Self.localizedLiteralStarts(in: text)
            var offset = 0
            for line in text.components(separatedBy: "\n") {
                defer { offset += (line as NSString).length + 1 }
                if Self.match(Self.logLine, line) { continue }
                for m in Self.literal.matches(in: line, range: NSRange(location: 0, length: (line as NSString).length)) {
                    let inner = m.range(at: 1)
                    if covered.contains(offset + inner.location) { continue }
                    let raw = (line as NSString).substring(with: inner)
                    let before = (line as NSString).substring(to: m.range.location)
                        .trimmingCharacters(in: .whitespaces)
                    if Self.match(Self.codeArgument, before) { continue }
                    guard Self.isProse(raw) else { continue }
                    let id = "\(file)\t\(raw)"
                    if allowed.contains(id) { stillThere.insert(id); continue }
                    outside.append("\(file): “\(raw)”")
                }
            }
        }
        XCTAssertTrue(outside.isEmpty, """
            These look like words for a person but are not in a String Catalog. Use String(localized:) \
            (or a SwiftUI literal), or add them to NotUserFacing.json with the reason:
            \(outside.joined(separator: "\n"))
            """)
        let gone = allowed.subtracting(stillThere)
        XCTAssertTrue(gone.isEmpty, "NotUserFacing.json lists text that is gone:\n\(gone.sorted().joined(separator: "\n"))")
    }

    // MARK: - The built app

    /// The app as built answers every key in every language with the
    /// catalog's words: the catalogs are compiled into each target's .lproj
    /// folders, the extensions' into their own bundles, with the tables they
    /// share (Finisher in the notification extension, Shared in the share
    /// extension and the widgets).
    func testTheBuiltAppAnswersEveryKeyInEveryLanguage() throws {
        let plugins = (try? FileManager.default.contentsOfDirectory(at: try XCTUnwrap(Bundle.main.builtInPlugInsURL),
                                                                     includingPropertiesForKeys: nil)) ?? []
        func bundle(_ id: String) -> Bundle? {
            plugins.compactMap { Bundle(url: $0) }.first { $0.bundleIdentifier == id }
        }
        let checks: [(Bundle?, String, String)] = [
            (Bundle.main, "App/Localizable.xcstrings", "Localizable"),
            (Bundle.main, "App/Finisher/Finisher.xcstrings", "Finisher"),
            (Bundle.main, "Shared/Shared.xcstrings", "Shared"),
            (Bundle.main, "App/InfoPlist.xcstrings", "InfoPlist"),
            (bundle("com.pingolin.note.NotificationExtension"), "App/Finisher/Finisher.xcstrings", "Finisher"),
            (bundle("com.pingolin.note.share"), "NoteShareExt/Localizable.xcstrings", "Localizable"),
            (bundle("com.pingolin.note.share"), "NoteShareExt/InfoPlist.xcstrings", "InfoPlist"),
            (bundle("com.pingolin.note.share"), "Shared/Shared.xcstrings", "Shared"),
            (bundle("com.pingolin.note.widgets"), "NoteWidgets/Localizable.xcstrings", "Localizable"),
            (bundle("com.pingolin.note.widgets"), "Shared/Shared.xcstrings", "Shared"),
        ]
        for (owner, path, table) in checks {
            let target = try XCTUnwrap(owner, "no bundle for \(path)")
            let strings = try Self.catalog(path)
            for lang in Self.languages {
                guard let lproj = target.path(forResource: lang, ofType: "lproj"), let localized = Bundle(path: lproj) else {
                    XCTFail("\(path): no \(lang).lproj in \(target.bundleURL.lastPathComponent)")
                    continue
                }
                for (key, entry) in strings {
                    XCTAssertEqual(localized.localizedString(forKey: key, value: "\u{1}missing", table: table),
                                   Self.value(entry, lang), "\(path) [\(lang)]: \(key)")
                }
            }
        }
    }

    // MARK: - Info.plist strings

    func testInfoPlistStringsAreInTheirCatalogsInEnglishAsInThePlist() throws {
        for (path, plistPath) in Self.infoPlistCatalogs {
            let strings = try Self.catalog(path)
            let data = try Data(contentsOf: Self.root.appendingPathComponent(plistPath))
            let plist = try XCTUnwrap(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
            for (key, value) in plist {
                guard let text = value as? String, key.hasSuffix("UsageDescription") else { continue }
                XCTAssertEqual(strings[key].flatMap { Self.value($0, "en") }, text, "\(path): \(key)")
            }
            for key in strings.keys {
                XCTAssertEqual(strings[key].flatMap { Self.value($0, "en") }, plist[key] as? String,
                               "\(path): \(key) is not what \(plistPath) says")
            }
        }
    }

    /// The rule the scans use, on the shapes that broke it before.
    func testTheScanReadsTheShapesThatMatter() {
        let text = """
        Text("Plain words")
        Button(flag ? String(localized: "One way") : String(localized: "Other way")) {}
        let x = String(localized: "\\(count) reminders", table: "Finisher")
        .alert(
            "On the next line",
        Text(verbatim: "Note")
        """
        let found = Self.localizedLiterals(in: text)
        XCTAssertTrue(found.contains { $0.key == "Plain words" && $0.table == nil })
        XCTAssertTrue(found.contains { $0.key == "One way" })
        XCTAssertTrue(found.contains { $0.key == "Other way" })
        XCTAssertTrue(found.contains { $0.key == "% reminders" && $0.table == "Finisher" })
        XCTAssertTrue(found.contains { $0.key == "On the next line" })
        XCTAssertFalse(found.contains { $0.key == "Note" }, "verbatim is not looked up")
        XCTAssertTrue(Self.isProse("Tap to view your notes"))
        XCTAssertTrue(Self.isProse("Reminder"))
        XCTAssertFalse(Self.isProse("reminder-id"))
        XCTAssertFalse(Self.isProse("DELETE"))
        XCTAssertFalse(Self.isProse("https://note.pingolin.com"))
        XCTAssertFalse(Self.isProse("\\(a) (\\(b))"))
        XCTAssertEqual(Self.stripped("#if DEBUG\nText(\"Debug only\")\n#endif\nText(\"Kept\") // \"note\""),
                       "\n\n\nText(\"Kept\") ")
    }

    // MARK: - The scan

    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static func read(_ path: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    static func sourceFiles() throws -> [String] {
        let rootPath = root.resolvingSymlinksInPath().path
        var out: [String] = []
        for folder in sourceFolders {
            let base = root.appendingPathComponent(folder)
            let walker = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil)
            while let url = walker?.nextObject() as? URL {
                guard url.pathExtension == "swift" else { continue }
                let path = url.resolvingSymlinksInPath().path
                guard path.hasPrefix(rootPath + "/") else { continue }
                out.append(String(path.dropFirst(rootPath.count + 1)))
            }
        }
        XCTAssertGreaterThan(out.count, 50, "the scan found too few source files: is the repo where the test thinks?")
        return out.sorted()
    }

    static func catalog(_ path: String) throws -> [String: [String: Any]] {
        let data = try Data(contentsOf: root.appendingPathComponent(path))
        let doc = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any], path)
        return try XCTUnwrap(doc["strings"] as? [String: [String: Any]], path)
    }

    static func unit(_ entry: [String: Any], _ lang: String) -> [String: Any]? {
        ((entry["localizations"] as? [String: Any])?[lang] as? [String: Any])?["stringUnit"] as? [String: Any]
    }

    static func value(_ entry: [String: Any], _ lang: String) -> String? { unit(entry, lang)?["value"] as? String }
    static func state(_ entry: [String: Any], _ lang: String) -> String { unit(entry, lang)?["state"] as? String ?? "none" }

    static func notUserFacing() throws -> Set<String> {
        let data = try Data(contentsOf: root.appendingPathComponent("Tests/NoteTests/NotUserFacing.json"))
        let rows = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [[String: String]])
        for row in rows { XCTAssertFalse((row["why"] ?? "").isEmpty, "NotUserFacing.json: no reason for \(row)") }
        return Set(rows.compactMap { row in row["file"].flatMap { f in row["text"].map { "\(f)\t\($0)" } } })
    }

    /// Which catalogs a file's keys go to: a table's own, or the Localizable
    /// of every target that compiles the file.
    static func catalogs(for file: String, table: String?) -> [String] {
        if let table { return tables[table].map { [$0] } ?? ["(no catalog for table \(table))"] }
        if file == "NoteWidgets/SingleNoteIntent.swift" {
            return ["App/Localizable.xcstrings", "NoteWidgets/Localizable.xcstrings"]
        }
        if file.hasPrefix("Shared/") {
            return ["App/Localizable.xcstrings", "NoteShareExt/Localizable.xcstrings", "NoteWidgets/Localizable.xcstrings"]
        }
        if file.hasPrefix("NoteWidgets/") { return ["NoteWidgets/Localizable.xcstrings"] }
        if file.hasPrefix("NoteShareExt/") { return ["NoteShareExt/Localizable.xcstrings"] }
        if file.hasPrefix("NotificationExtension/") { return ["NotificationExtension/Localizable.xcstrings"] }
        return ["App/Localizable.xcstrings"]
    }

    static let literalPattern = #""((?:[^"\\\n]|\\.)*)""#
    static let literal = try! NSRegularExpression(pattern: literalPattern)
    static let calls = #"Text|Button|Label|Toggle|Section|TextField|SecureField|Picker|Link|LabeledContent|NavigationLink|Menu|"#
        + #"ProgressView|\.navigationTitle|\.alert|\.confirmationDialog|\.configurationDisplayName|\.description|"#
        + #"\.help|\.accessibilityLabel|\.accessibilityHint|IntentDescription|LocalizedStringResource|"#
        + #"TypeDisplayRepresentation\(name:|DisplayRepresentation\(title:|@Parameter\(title:"#
    static let localizedCall = try! NSRegularExpression(pattern: #"String\(\s*localized:\s*"# + literalPattern
                                                         + #"(?:\s*,\s*table:\s*"([A-Za-z]+)")?"#)
    static let swiftUICall = try! NSRegularExpression(pattern: #"(?<![A-Za-z0-9_])(?:"# + calls + #")\(?\s*"# + literalPattern)
    static let resourceLet = try! NSRegularExpression(pattern: #"LocalizedStringResource\s*=\s*"# + literalPattern)
    static let displayTernary = try! NSRegularExpression(pattern: #"DisplayRepresentation\(title:[^\n]*\?\s*"# + literalPattern)
    static let verbatim = try! NSRegularExpression(pattern: #"Text\(verbatim:\s*"# + literalPattern)
    static let logLine = try! NSRegularExpression(pattern:
        #"\b(print|NSLog|debugPrint|os_log|assertionFailure|fatalError|precondition|preconditionFailure|assert)\s*\("#
        + #"|\.(debug|info|notice|warning|error|fault|log|trace|critical)\(|\bnote\(|\blog\(|Logger\("#)
    static let codeArgument = try! NSRegularExpression(pattern:
        #"(table:|Image\(|forResource:|named:|domain:|identifier:|withExtension:|forKey:|bundleIdentifier:|"#
        + #"systemImage:|systemName:|kind: String =|let kind =|Notification\.Name\(|subsystem:|category:|"#
        + #"httpMethod =|forHTTPHeaderField:)$"#)

    static func match(_ rx: NSRegularExpression, _ s: String) -> Bool {
        rx.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil
    }

    /// Each localized literal's key (interpolations as "%") and table.
    static func localizedLiterals(in text: String) -> [(key: String, table: String?)] {
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        let skipped = Set(verbatim.matches(in: text, range: full).map { $0.range(at: 1).location })
        var out: [(key: String, table: String?)] = []
        var seen = Set<Int>()
        for rx in [localizedCall, swiftUICall, resourceLet, displayTernary] {
            for m in rx.matches(in: text, range: full) {
                let inner = m.range(at: 1)
                guard !skipped.contains(inner.location), seen.insert(inner.location).inserted else { continue }
                let key = normalized(unescape(ns.substring(with: inner)))
                guard key.rangeOfCharacter(from: .letters) != nil, key != "%" else { continue }
                var table: String?
                if m.numberOfRanges > 2, m.range(at: 2).location != NSNotFound { table = ns.substring(with: m.range(at: 2)) }
                out.append((key, table))
            }
        }
        return out
    }

    static func localizedLiteralStarts(in text: String) -> Set<Int> {
        let full = NSRange(location: 0, length: (text as NSString).length)
        var out = Set<Int>()
        for rx in [localizedCall, swiftUICall, resourceLet, displayTernary, verbatim] {
            for m in rx.matches(in: text, range: full) { out.insert(m.range(at: 1).location) }
        }
        return out
    }

    /// A literal as the catalog spells it: escapes undone, `\(…)` as "%".
    static func unescape(_ raw: String) -> String {
        var out = ""
        var chars = Array(raw)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "\\", i + 1 < chars.count {
                let n = chars[i + 1]
                if n == "(" {
                    var depth = 1, j = i + 2
                    while j < chars.count, depth > 0 {
                        if chars[j] == "(" { depth += 1 } else if chars[j] == ")" { depth -= 1 }
                        j += 1
                    }
                    out += "%"
                    i = j
                    continue
                }
                switch n {
                case "n": out += "\n"
                case "t": out += "\t"
                default: out.append(n)
                }
                i += 2
                continue
            }
            out.append(c)
            i += 1
        }
        chars.removeAll()
        return out
    }

    /// Placeholders as "%", whatever their type or position.
    static func normalized(_ s: String) -> String {
        s.replacingOccurrences(of: #"%(\d+\$)?(@|lld|ld|d|lf|f)"#, with: "%", options: .regularExpression)
    }

    static func specifiers(_ s: String) -> [String] {
        let rx = try! NSRegularExpression(pattern: #"%(?:\d+\$)?(@|lld|ld|d|lf|f)"#)
        let ns = s as NSString
        return rx.matches(in: s, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range(at: 1)) }.sorted()
    }

    /// Words a person reads, rather than a key, a path, a code or a format.
    static func isProse(_ raw: String) -> Bool {
        let t = raw.replacingOccurrences(of: #"\\\([^)]*\)"#, with: "#", options: .regularExpression)
        let letters = t.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        guard letters >= 2 else { return false }
        if t.range(of: #"^[A-Z0-9_\-]+$"#, options: .regularExpression) != nil { return false }
        if !t.contains(" "), let first = t.first, !first.isUppercase { return false }
        if t.range(of: #"^(https?:|com\.|group\.|noteapp:|pingolin|application/|image/|text/|video/|audio/|SELECT |INSERT |UPDATE |DELETE FROM|CREATE |\^)"#,
                   options: .regularExpression) != nil { return false }
        for code in ["window.", "function(", "document.", "=>", "{", "}", ";", "\\\\"] where t.contains(code) { return false }
        return true
    }

    /// The source without `#if DEBUG` code and without `//` comments, line for line.
    static func stripped(_ text: String) -> String {
        var out: [String] = []
        var depth = 0
        for line in text.components(separatedBy: "\n") {
            let st = line.trimmingCharacters(in: .whitespaces)
            if st.hasPrefix("#if DEBUG") { depth += 1; out.append(""); continue }
            if depth > 0, st.hasPrefix("#if") { depth += 1 }
            if depth > 0, st.hasPrefix("#endif") { depth -= 1; out.append(""); continue }
            if depth == 1, st.hasPrefix("#else") { depth = 0; out.append(""); continue }
            if depth > 0 { out.append(""); continue }
            var kept = ""
            var inString = false
            var previous: Character = " "
            var iterator = Array(line)
            var k = 0
            while k < iterator.count {
                let ch = iterator[k]
                if ch == "\"", previous != "\\" { inString.toggle() }
                if !inString, ch == "/", k + 1 < iterator.count, iterator[k + 1] == "/" { break }
                kept.append(ch)
                previous = ch
                k += 1
            }
            iterator.removeAll()
            out.append(kept)
        }
        return out.joined(separator: "\n")
    }
}
