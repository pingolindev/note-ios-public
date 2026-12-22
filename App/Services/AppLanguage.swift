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

/// The language Note's own screens show: the localization iOS picked for this
/// bundle from the person's languages (`Bundle.preferredLocalizations`), which
/// is English when the app has none of them. One of the catalogs' codes: en,
/// fr, de, es, ja, ko, pt (Brazilian) or zh-Hans. Built into the app and the
/// notification extension.
enum AppLanguage {
    /// The catalogs' codes.
    static let tags: [String] = ["en", "fr", "de", "es", "ja", "ko", "pt", "zh-Hans"]

    /// A localization ("zh-Hans", "pt", "fr-CA") as one of `tags`; "en" for a
    /// language the app doesn't have.
    static func tag(_ localization: String?) -> String {
        guard let localization else { return "en" }
        if tags.contains(localization) { return localization }
        let base = String(localization.prefix { $0 != "-" && $0 != "_" }).lowercased()
        if base == "zh" {
            let lower = localization.lowercased()
            let traditional = ["hant", "tw", "hk", "mo"].contains { lower.contains("-\($0)") || lower.contains("_\($0)") }
            return traditional ? "en" : "zh-Hans"
        }
        return tags.contains(base) ? base : "en"
    }

    /// The language the screens show.
    static var current: String { tag(Bundle.main.preferredLocalizations.first) }

    /// The language as the servers and the website name it: "zh" for zh-Hans,
    /// the others as they are.
    static func code(_ tag: String) -> String { tag == "zh-Hans" ? "zh" : tag }

    /// `Pingolin-Language`: the language the screens show, on this app's own
    /// requests to auth and Note (sign-in included). Auth keeps it as the
    /// language the account last used and writes its emails in it. The page in
    /// the shell sends the same header on its own requests.
    static let headerField = "Pingolin-Language"

    /// Adds the header to a request bound for one of `hosts` (base URLs), unless
    /// the request already names a language: never to another host, and never
    /// over a caller's value.
    static func addHeader(to request: inout URLRequest, hosts: [String], value: String = current) {
        let allowed = hosts.compactMap { URL(string: $0)?.host?.lowercased() }
        guard let host = request.url?.host?.lowercased(), allowed.contains(host),
              request.value(forHTTPHeaderField: headerField) == nil else { return }
        request.setValue(value, forHTTPHeaderField: headerField)
    }
}
