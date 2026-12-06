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

import Foundation

/// A note's text for a glance: the widgets' snippet.
///
/// As typed, a note's text would show its marks: a table as `| Milk | 2
/// |` rows, a checklist as `- [ ] Milk`, a picture in the text as
/// `![photo.jpg](attachment:…)`, `**bold**` and
/// `# Heading`.
///
/// Read the way the note cards read it (note ui lib/markdown.ts,
/// renderMarkdown), as text: a table's rows as their cells ("Milk · 2"), no
/// delimiter row; checkboxes as ☐ and ☑ in text style (U+FE0E: Samsung's
/// font draws them as emoji otherwise), bullets as •; headings, quotes and
/// callouts without their marks; a picture's own line, a `---` rule, empty
/// lines and code and math fences left out (what is inside a fence stays as
/// typed); links and pictures in a line as their text; bold, italic and
/// strike without their marks, code spans and `$math$` as typed. A
/// backslash-escaped character is that character, as the cards show it.
/// The Android app does the same (WidgetText.kt), with the same test cases.
enum WidgetText {
    /// A row's cells: one leading and one trailing pipe go; `\|` is a pipe in a cell.
    static func cells(_ row: String) -> [String] {
        var s = Substring(row.trimmingCharacters(in: .whitespaces))
        if s.hasPrefix("|") { s = s.dropFirst() }
        if s.hasSuffix("|") && !s.hasSuffix("\\|") { s = s.dropLast() }
        var out: [String] = []
        var cell = ""
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            let next = s.index(after: i)
            if c == "\\", next < s.endIndex, s[next] == "|" {
                cell.append("|")
                i = s.index(after: next)
                continue
            }
            if c == "|" {
                out.append(cell.trimmingCharacters(in: .whitespaces))
                cell = ""
            } else {
                cell.append(c)
            }
            i = next
        }
        out.append(cell.trimmingCharacters(in: .whitespaces))
        return out
    }

    /// Pipes, dashes, colons and spaces only, each cell `-`, `:-`, `-:` or `:-:`
    /// with at least one dash: `| --- | :-: |`, `--- | ---`.
    static func isDelimiterRow(_ line: String) -> Bool {
        guard line.allSatisfy({ "|-: \t".contains($0) }) else { return false }
        return cells(line).allSatisfy { cell in
            var s = Substring(cell)
            if s.hasPrefix(":") { s = s.dropFirst() }
            if s.hasSuffix(":") { s = s.dropLast() }
            return !s.isEmpty && s.allSatisfy { $0 == "-" }
        }
    }

    private static func isHeading(_ line: String) -> Bool {
        let hashes = line.prefix(while: { $0 == "#" }).count
        return (1...6).contains(hashes) && line.dropFirst(hashes).hasPrefix(" ") && line.count > hashes + 1
    }

    /// The text, or once `limit` characters are in hand, no more lines.
    static func plain(_ body: String, limit: Int = .max) -> String {
        let lines = body.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        var out: [String] = []
        var count = 0
        var inCode = false
        var inMath = false
        var i = 0
        func keep(_ text: String) {
            let t = rtrim(text)
            guard !t.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            out.append(t)
            count += t.count + 1
        }
        while i < lines.count && count < limit {
            let line = lines[i]
            i += 1
            if inCode {
                if line.hasPrefix("```") { inCode = false } else { keep(line) }
            } else if inMath {
                if matches(mathFence, line) { inMath = false } else { keep(line) }
            } else if matches(mathFence, line) {
                inMath = true
            } else if line.hasPrefix("```") {
                inCode = true
            } else if line.contains("|"), !isHeading(line), i < lines.count,
                      isDelimiterRow(lines[i]), cells(line).count == cells(lines[i]).count {
                keep(rowText(line))
                i += 1
                while i < lines.count, lines[i].contains("|"),
                      !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                    keep(rowText(lines[i]))
                    i += 1
                }
            } else if let text = blockLine(line) {
                keep(text)
            }
        }
        return out.joined(separator: "\n")
    }

    private static func rowText(_ row: String) -> String {
        cells(row).map(inline).filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// One line outside a fence or table, or nil when it is left out.
    private static func blockLine(_ raw: String) -> String? {
        if matches(pictureLine, raw) { return nil }
        var line = raw
        if let title = groups(calloutOpen, line)?[1] {
            line = title
        } else {
            while line.hasPrefix(">") {
                line.removeFirst()
                if line.hasPrefix(" ") { line.removeFirst() }
            }
        }
        var p = protect(line)
        if let heading = groups(headingLine, p) {
            p = heading[2]
        } else if matches(ruleLine, p) {
            return nil
        } else {
            p = replace(p, uncheckedBox) { "\($0[1])☐\u{FE0E} " }
            p = replace(p, checkedBox) { "\($0[1])☑\u{FE0E} " }
            p = replace(p, bullet) { "\($0[1])• " }
        }
        return restore(inlineMarks(p))
    }

    /// A line's inline marks gone (a table cell's).
    static func inline(_ text: String) -> String {
        restore(inlineMarks(protect(text)))
    }

    // MARK: - Backslash escapes, as lib/markdown.ts protectEscapes

    private static let escapeBase: UInt32 = 0xE100

    /// Each backslash-escaped ASCII punctuation character becomes a
    /// private-use character (U+E100 + its code), so no rule sees it; an
    /// escaped `` ` ``, `*`, `_` or `~` takes the rest of its run with it.
    /// A code span is copied as it is.
    private static func protect(_ line: String) -> String {
        let chars = Array(line)
        var out = ""
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch == "`" {
                var run = 0
                while i + run < chars.count && chars[i + run] == "`" { run += 1 }
                if let close = findRun(chars, run: run, from: i + run),
                   close + run >= chars.count || chars[close + run] != "`" {
                    out += String(chars[i..<(close + run)])
                    i = close + run
                } else {
                    out += String(repeating: "`", count: run)
                    i += run
                }
                continue
            }
            if ch == "\\", i + 1 < chars.count, let ascii = chars[i + 1].asciiValue, isPunctuation(ascii) {
                let escaped = Character(UnicodeScalar(escapeBase + UInt32(ascii))!)
                out.append(escaped)
                i += 2
                if "`*_~".contains(chars[i - 1]) {
                    while i < chars.count && chars[i] == chars[i - 1] { out.append(escaped); i += 1 }
                }
                continue
            }
            out.append(ch)
            i += 1
        }
        return out
    }

    /// Where the first run of `run` backticks starts at or after `from`.
    private static func findRun(_ chars: [Character], run: Int, from: Int) -> Int? {
        var j = from
        while j + run <= chars.count {
            if (0..<run).allSatisfy({ chars[j + $0] == "`" }) { return j }
            j += 1
        }
        return nil
    }

    private static func isPunctuation(_ c: UInt8) -> Bool {
        (0x21...0x2F).contains(c) || (0x3A...0x40).contains(c) || (0x5B...0x60).contains(c) || (0x7B...0x7E).contains(c)
    }

    private static func restore(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { scalar in
            (escapeBase...(escapeBase + 0x7F)).contains(scalar.value)
                ? UnicodeScalar(scalar.value - escapeBase)! : scalar
        }))
    }

    // MARK: - Inline marks, in lib/markdown.ts inlineFormat's order

    private static func inlineMarks(_ text: String) -> String {
        var kept: [String] = []
        func stash(_ s: String) -> String {
            kept.append(s)
            return "\u{E200}\(kept.count - 1)\u{E200}"
        }
        var s = text
        s = replace(s, inlineMath) { stash($0[0]) }
        s = replace(s, codeSpan) { stash($0[1]) }
        s = replace(s, picture) { stash($0[1]) }
        s = replace(s, link) { stash($0[1]) }
        s = replace(s, strongUnderscore) { $0[1] }
        s = replace(s, emUnderscore) { $0[1] }
        s = replace(s, strongStar) { $0[1] }
        s = replace(s, strike) { $0[1] }
        s = replace(s, emStar) { $0[1] }
        return replace(s, stashed) { Int($0[1]).map { kept[$0] } ?? "" }
    }

    // MARK: - Patterns (ASCII word characters, as JavaScript's \w)

    private static func re(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern)
    }
    private static let mathFence = re(#"^\$\$\s*$"#)
    private static let pictureLine = re(#"^\s*!\[[^\]\n]*\]\(attachment:[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\)\s*$"#)
    private static let calloutOpen = re(#"^> \[![A-Za-z0-9_]+\]\s?(.*)$"#)
    private static let headingLine = re(#"^(#{1,6}) (.+)$"#)
    private static let ruleLine = re(#"^ {0,3}(?:-{3,}|\*{3,}|_{3,})\s*$"#)
    private static let uncheckedBox = re(#"^(\s*)[*+-] \[ \](?: |$)"#)
    private static let checkedBox = re(#"^(\s*)[*+-] \[[xX]\](?: |$)"#)
    private static let bullet = re(#"^(\s*)[*+-] (?=\S)"#)
    private static let inlineMath = re(#"(?<![\\$])\$[^\s$](?:[^$\n]*?[^\s$])?\$(?![0-9])"#)
    private static let codeSpan = re(#"`([^`]+)`"#)
    private static let picture = re(#"!\[([^\]\n]*)\]\([^)\s]*\)"#)
    private static let link = re(#"\[(.+?)\]\((.+?)\)"#)
    private static let strongUnderscore = re(#"(?<![A-Za-z0-9_])__(.+?)__(?![A-Za-z0-9_])"#)
    private static let emUnderscore = re(#"(?<![A-Za-z0-9_])_(?!_)(.+?)(?<!_)_(?![A-Za-z0-9_])"#)
    private static let strongStar = re(#"\*\*(.+?)\*\*"#)
    private static let strike = re(#"~~(.+?)~~"#)
    private static let emStar = re(#"\*(?!\s)(.+?)(?<!\s)\*"#)
    private static let stashed = re(#"\x{E200}([0-9]+)\x{E200}"#)

    private static func matches(_ re: NSRegularExpression, _ s: String) -> Bool {
        re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    /// The first match's groups (0 = the whole match), or nil.
    private static func groups(_ re: NSRegularExpression, _ s: String) -> [String]? {
        guard let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return captured(m, in: s as NSString)
    }

    private static func captured(_ m: NSTextCheckingResult, in ns: NSString) -> [String] {
        (0..<m.numberOfRanges).map { g in
            let r = m.range(at: g)
            return r.location == NSNotFound ? "" : ns.substring(with: r)
        }
    }

    /// Every match replaced by what `with` makes of its groups.
    private static func replace(_ s: String, _ re: NSRegularExpression, with: ([String]) -> String) -> String {
        let ns = s as NSString
        var out = ""
        var last = 0
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            out += with(captured(m, in: ns))
            last = m.range.location + m.range.length
        }
        return out + ns.substring(from: last)
    }

    private static func rtrim(_ s: String) -> String {
        var t = Substring(s)
        while let last = t.last, last == " " || last == "\t" { t = t.dropLast() }
        return String(t)
    }
}
