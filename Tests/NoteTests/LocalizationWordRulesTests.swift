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

/// The words the catalogs may and may not say, as Track for iOS's
/// and the Android apps' tests hold them: each language's register
/// (de du, es tú, fr vous, pt Brazilian, zh 你, ja サインイン, ko without
/// 당신), no word for keys but "passkey" (and "recovery key"), no
/// "SOS" and no emergency word the English doesn't have, Pingolin
/// and Track kept, and every corrected phrase Reviewed.json lists.
final class LocalizationWordRulesTests: XCTestCase {

    /// Every value of every catalog, by key: [key: [language: value]].
    private static func values() throws -> [(path: String, key: String, english: String, values: [String: String])] {
        var out: [(String, String, String, [String: String])] = []
        for path in LocalizationTests.catalogs + Array(LocalizationTests.infoPlistCatalogs.keys) {
            for (key, entry) in try LocalizationTests.catalog(path) {
                var values: [String: String] = [:]
                for lang in LocalizationTests.languages { values[lang] = LocalizationTests.value(entry, lang) }
                out.append((path, key, LocalizationTests.value(entry, "en") ?? key, values))
            }
        }
        return out
    }

    private static func finds(_ pattern: String, in text: String, caseInsensitive: Bool = true) -> Bool {
        let rx = try! NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : [])
        return rx.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    // MARK: - Register

    /// What only the other register says (Track for iOS's and Android's lists).
    static let otherRegister: [String: String] = [
        "es": #"(?<!\p{L})(?:ustedes|usted|Guárdela|Descárguela|Póngase|Inténtelo|Compruébelo|Asegúrese)(?!\p{L})|(?:^|[.!?:]\s+|[¿¡])(?:Toque|Pulse|Seleccione|Elija|Vuelva|Introduzca|Ingrese|Escriba|Abra|Active|Desactive|Permita)(?!\p{L})"#,
        "pt": #"palavras?-passe|telemóve|(?<!\p{L})(?:ficheiros?|ecrã|numa?|Introduza|enviámos|separador|Definições|registo|registou|registar|contacte|secção|para si)(?!\p{L})|encriptad|subscriç|Ser-lhe-á|(?<!\p{L})a funcionar(?!\p{L})"#,
        "fr": #"(?<!\p{L})(?:tu|toi|ton|ta|tes)(?!\p{L})"#,
        "zh-Hans": "您",
        "ja": "ログイン|ログアウト|リカバリーキー",
        "ko": "당신",
    ]

    func testEachLanguageKeepsItsRegister() throws {
        let germanFormal = #"(?<!\p{L})(?:Sie|Ihnen|Ihr|Ihre|Ihren|Ihrem|Ihrer|Ihres)(?!\p{L})"#
        let formal = try NSRegularExpression(pattern: germanFormal)
        var wrong: [String] = []
        for row in try Self.values() {
            for (lang, pattern) in Self.otherRegister {
                if let text = row.values[lang], Self.finds(pattern, in: text) {
                    wrong.append("\(lang) \(row.key.prefix(50)): \(text.prefix(60))")
                }
            }
            if let text = row.values["de"] {
                for match in formal.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                    let before = text[..<Range(match.range, in: text)!.lowerBound].trimmingCharacters(in: .whitespaces)
                    // "Sie" starting a sentence is "they".
                    if let last = before.last, !".!?:\n„\"(".contains(last) {
                        wrong.append("de \(row.key.prefix(50)): formal mid-sentence: \(text.prefix(60))")
                    }
                }
            }
        }
        XCTAssertEqual(wrong.sorted(), [])
    }

    // MARK: - Keys, SOS and emergencies

    /// Key words, and the only ones a person may read: their language's
    /// "recovery key" and "passkey" (and Japanese's URLスキーム, a scheme).
    static let keyWords: [String: (String, [String])] = [
        "de": (#"(?<!ver)(?<!ent)schlüssel"#, ["wiederherstellungsschlüssel"]),
        "es": (#"(?<!\p{L})(?:claves?|llaves?)(?!\p{L})"#, ["claves de recuperación", "clave de recuperación", "llaves de acceso", "llave de acceso"]),
        "fr": (#"(?<!\p{L})(?:clés?|clefs?)(?!\p{L})"#, ["clés de récupération", "clé de récupération", "clés d'accès", "clé d'accès"]),
        "pt": (#"(?<!\p{L})chaves?(?!\p{L})"#, ["chaves de recuperação", "chave de recuperação", "chaves de acesso", "chave de acesso"]),
        "ja": ("キー|鍵", ["復旧キー", "パスキー", "スキーム"]),
        "ko": ("키|열쇠", ["복구 키", "패스키"]),
        "zh-Hans": ("密钥|钥匙|秘钥", ["恢复密钥", "通行密钥"]),
    ]

    /// An emergency word only where the English names an emergency.
    static let emergency: [String: String] = [
        "de": "Notfall|Notruf", "es": "emergencia", "fr": "urgence", "pt": "emergência", "ja": "緊急", "ko": "긴급|비상",
        "zh-Hans": "紧急",
    ]

    func testNoLanguageTalksAboutKeysSOSOrEmergenciesTheEnglishDoesNot() throws {
        var wrong: [String] = []
        for row in try Self.values() {
            let englishSaysKey = row.english.range(of: "key", options: .caseInsensitive) != nil
            let englishSaysEmergency = row.english.range(of: "emergency", options: .caseInsensitive) != nil
            for lang in LocalizationTests.languages {
                guard let text = row.values[lang] else { continue }
                let (word, allowed) = Self.keyWords[lang]!
                let rest = allowed.reduce(text.lowercased()) { $0.replacingOccurrences(of: $1, with: " ") }
                if !englishSaysKey, Self.finds(word, in: rest) { wrong.append("\(lang) key word: \(row.key.prefix(50))") }
                if text.contains("SOS"), !row.english.contains("SOS") { wrong.append("\(lang) SOS: \(row.key.prefix(50))") }
                if !englishSaysEmergency, Self.finds(Self.emergency[lang]!, in: text) {
                    wrong.append("\(lang) emergency word: \(row.key.prefix(50))")
                }
            }
        }
        XCTAssertEqual(wrong.sorted(), [])
    }

    // MARK: - Names

    func testPingolinAndTrackKeepTheirNames() throws {
        var wrong: [String] = []
        for row in try Self.values() {
            for brand in ["Pingolin", "Track"] {
                // Not \b: kana, Hangul and hanzi count as word characters next to "Track" ("Trackで").
                let own = "(?<![A-Za-z0-9])\(brand)(?![A-Za-z0-9])"
                guard Self.finds(own, in: row.english, caseInsensitive: false) else { continue }
                for lang in LocalizationTests.languages where !Self.finds(own, in: row.values[lang] ?? "", caseInsensitive: false) {
                    wrong.append("\(row.path) \(lang) \(brand): \(row.key.prefix(50))")
                }
            }
        }
        XCTAssertEqual(wrong.sorted(), [])
    }

    // MARK: - Corrected phrases stay

    /// Every corrected phrase stays in: Reviewed.json names each as a
    /// part of a key's value ("has"), and the replaced phrases that
    /// are always wrong in that language ("absent"), with the terms
    /// every app shares. A merge from an older copy, or a tool that
    /// rewrites the catalogs, then fails here instead of undoing a
    /// correction unseen. An entry changes only with the English it
    /// translates or a later correction: say which in the commit, and
    /// lower the counts below only for an entry taken out.
    func testEveryReviewFixIsStillInPlace() throws {
        let url = LocalizationTests.root.appendingPathComponent("Tests/NoteTests/Reviewed.json")
        let doc = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let fixes = try XCTUnwrap(doc["fixes"] as? [[String: String]])
        let absent = try XCTUnwrap(doc["absent"] as? [[String: String]])
        let rows = try Self.values()
        var problems: [String] = []
        for fix in fixes {
            let (lang, key, has, from) = (fix["lang"]!, fix["key"]!, fix["has"]!, fix["from"]!)
            let held = rows.filter { $0.key == key }
            if held.isEmpty { problems.append("\(lang) \(key.prefix(40)) (\(from)): the string is gone"); continue }
            for row in held where !(row.values[lang] ?? "").contains(has) {
                problems.append("\(row.path) \(lang) \(key.prefix(40)) (\(from)): lost “\(has)”")
            }
        }
        for entry in absent {
            let (lang, text, from) = (entry["lang"]!, entry["text"]!, entry["from"]!)
            for row in rows where (row.values[lang] ?? "").contains(text) {
                problems.append("\(row.path) \(lang) \(row.key.prefix(40)) (\(from)): “\(text)” is back")
            }
        }
        XCTAssertEqual(problems, [])
        XCTAssertGreaterThanOrEqual(fixes.count, 52, "no entry dropped from Reviewed.json")
        XCTAssertGreaterThanOrEqual(absent.count, 39, "no entry dropped from Reviewed.json")
    }

    // MARK: - Words a server names

    /// The server sends the `finish_shares` alert with its English body as the
    /// loc-key (its `FINISH_ALERT_BODY`): iOS shows
    /// the app catalog's words for it, so the key is the server's sentence,
    /// letter for letter, with every language.
    func testTheFinishAlertsWordsAreTheServersKeyInEveryLanguage() throws {
        let key = String(describing: ServerPushWords.finishShares.key)
        XCTAssertEqual(key, "Someone you invited has joined Pingolin.")
        let entry = try XCTUnwrap(try LocalizationTests.catalog("App/Localizable.xcstrings")[key])
        for lang in LocalizationTests.languages {
            let words = try XCTUnwrap(LocalizationTests.value(entry, lang), lang)
            XCTAssertNotEqual(words, key, "\(lang) says it in English")
            XCTAssertTrue(words.contains("Pingolin"), lang)
            XCTAssertFalse(words.contains("%"), "\(lang): a loc-key's words are a format string")
        }
    }
}
