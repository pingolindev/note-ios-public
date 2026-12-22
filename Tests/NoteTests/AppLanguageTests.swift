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

import CryptoKit
import XCTest
@testable import Note

/// The language the app names, from what its screens show: to the page in the
/// shell (`window.__pingolinDevice.language`), to auth and Note
/// (`Pingolin-Language`), and to the website for the Terms and the Privacy
/// Policy.
final class AppLanguageTests: XCTestCase {

    private static let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()

    /// note ui's src/lib/i18n/shellLanguage.vectors.json, copied and
    /// pinned: what the page shows for each tag a shell sends. A change
    /// to the page's rule shows here; copy the file again and read it.
    func testThePageShowsTheLanguageTheAppShows() throws {
        let data = try Data(contentsOf: Self.here.appendingPathComponent("shellLanguage.vectors.json"))
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(digest, "58782cda4c4280e5b80962fd65a8b4c8ee12aa948b58548adbce3dd676313cf9")
        let doc = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let cases = try XCTUnwrap(doc["cases"] as? [[String: String]])
        // Every tag this app sends is a case, and the page shows that language.
        for tag in AppLanguage.tags {
            let page = cases.first { $0["shell"] == tag }?["page"]
            XCTAssertEqual(page, AppLanguage.code(tag), "the page and the app disagree on \(tag)")
        }
        // And the app reads every other tag as the page does.
        for c in cases {
            XCTAssertEqual(AppLanguage.code(AppLanguage.tag(c["shell"])), c["page"], c["shell"] ?? "")
        }
        XCTAssertEqual(AppLanguage.tag(nil), "en")
    }

    func testTheHeaderGoesToAuthAndNoteOnlyAndNeverOverACallersValue() {
        let hosts = ["https://api-auth.pingolindev.com", "https://api-note.pingolindev.com"]
        var signIn = URLRequest(url: URL(string: "https://api-auth.pingolindev.com/api/v1/auth/srp/init")!)
        AppLanguage.addHeader(to: &signIn, hosts: hosts, value: "fr")
        XCTAssertEqual(signIn.value(forHTTPHeaderField: "Pingolin-Language"), "fr", "sign-in included")
        var notes = URLRequest(url: URL(string: "https://API-NOTE.pingolindev.com/api/v1/items")!)
        AppLanguage.addHeader(to: &notes, hosts: hosts, value: "zh-Hans")
        XCTAssertEqual(notes.value(forHTTPHeaderField: "Pingolin-Language"), "zh-Hans")
        for other in ["https://geocoding.pingolin.com/manifest-v4.json", "https://pingolin.com/terms/fr",
                      "https://bucket.r2.cloudflarestorage.com/upload?X-Amz-Signature=x"] {
            var request = URLRequest(url: URL(string: other)!)
            AppLanguage.addHeader(to: &request, hosts: hosts, value: "fr")
            XCTAssertNil(request.value(forHTTPHeaderField: "Pingolin-Language"), other)
        }
        var named = URLRequest(url: URL(string: "https://api-auth.pingolindev.com/api/v1/auth/me")!)
        named.setValue("de", forHTTPHeaderField: "Pingolin-Language")
        AppLanguage.addHeader(to: &named, hosts: hosts, value: "fr")
        XCTAssertEqual(named.value(forHTTPHeaderField: "Pingolin-Language"), "de", "never over a caller's value")
    }

    /// Every request APIService sends passes the one place that adds it, with
    /// the app's two hosts; the finisher's requests (the app's and the
    /// notification extension's) carry it too.
    func testTheAppsOwnRequestsNameTheLanguage() throws {
        let source = try String(contentsOf: Self.here.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/Services/APIService.swift"), encoding: .utf8)
        XCTAssertEqual(source.components(separatedBy: "session.data(for:").count - 1, 1, "one place sends")
        XCTAssertTrue(source.contains("""
                    var req = req
                    AppLanguage.addHeader(to: &req, hosts: [config.apiBaseURL, config.authBaseURL])
                    let (data, response) = try await session.data(for: req)
            """))
        struct Nowhere: FinisherTransport {
            func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) { throw URLError(.notConnectedToInternet) }
        }
        let api = FinisherAPI(base: "https://api-note.test", token: "t", transport: Nowhere(),
                              deadline: Date().addingTimeInterval(20), now: Date.init)
        let request = try XCTUnwrap(api.request("/api/v1/notes/shares", method: "GET", body: nil))
        XCTAssertEqual(request.value(forHTTPHeaderField: "Pingolin-Language"), AppLanguage.current)
    }

    /// The Terms and the Privacy Policy open in the app's language once the
    /// website serves that translation (one HEAD of /terms/<lang>), in English
    /// until then, and in English for a language it doesn't translate.
    func testLegalPagesOpenInTheAppsLanguageOnceTheWebsiteHasThem() async {
        let published = PublishedTranslations(head: { _ in 200 })
        let notYet = PublishedTranslations(head: { _ in 404 })
        let offline = PublishedTranslations(head: { _ in nil })
        let terms = await StoreKitManager.Legal.resolved(.terms, language: "fr", translations: published)
        XCTAssertEqual(terms.absoluteString, "https://pingolin.com/terms/fr")
        let privacy = await StoreKitManager.Legal.resolved(.privacy, language: "zh", translations: published)
        XCTAssertEqual(privacy.absoluteString, "https://pingolin.com/privacy/zh")
        let english = await StoreKitManager.Legal.resolved(.terms, language: "fr", translations: notYet)
        XCTAssertEqual(english, StoreKitManager.Legal.terms)
        let away = await StoreKitManager.Legal.resolved(.privacy, language: "ja", translations: offline)
        XCTAssertEqual(away, StoreKitManager.Legal.privacy)
        let en = await StoreKitManager.Legal.resolved(.terms, language: "en", translations: published)
        XCTAssertEqual(en, StoreKitManager.Legal.terms)
        XCTAssertEqual(AppLanguage.code("zh-Hans"), "zh", "the website names Chinese zh")
    }
}
