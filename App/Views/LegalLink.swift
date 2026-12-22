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

import SwiftUI

/// A link to the Terms or the Privacy Policy, opened in the app's language once
/// the website publishes that translation and in English until then
/// (`StoreKitManager.Legal.resolved`). The same rule as Track for iOS.
struct LegalLink<Label: View>: View {
    let document: StoreKitManager.Legal.Document
    @ViewBuilder let label: () -> Label
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            Task { openURL(await StoreKitManager.Legal.resolved(document)) }
        } label: {
            label()
        }
        .accessibilityAddTraits(.isLink)
    }
}

/// Whether pingolin.com serves its legal translations in a language yet: built,
/// they answer 404 until published. One HEAD of /terms/<lang> a session, with no
/// cookie and no account header, as Track web's `publishedTranslation` asks: a
/// 2xx says yes, any other answer says no for the session, and no answer
/// (offline) says no this time only.
actor PublishedTranslations {
    static let shared = PublishedTranslations()

    private let head: @Sendable (URL) async -> Int?
    private var answers: [String: Bool] = [:]
    private var asking: [String: Task<Int?, Never>] = [:]

    init(head: @escaping @Sendable (URL) async -> Int? = PublishedTranslations.head) {
        self.head = head
    }

    func published(_ language: String) async -> Bool {
        if let known = answers[language] { return known }
        let question = asking[language] ?? Task { [head] in
            await head(URL(string: "https://pingolin.com/terms/\(language)")!)
        }
        asking[language] = question
        let status = await question.value
        asking[language] = nil
        guard let status else { return false }
        let yes = (200..<300).contains(status)
        answers[language] = yes
        return yes
    }

    /// The status of one HEAD, or nil without an answer.
    static func head(_ url: URL) async -> Int? {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        request.httpMethod = "HEAD"
        request.httpShouldHandleCookies = false
        guard let (_, response) = try? await TrustBlocklist.shared.data(for: request) else { return nil }
        return (response as? HTTPURLResponse)?.statusCode
    }
}
