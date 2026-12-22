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

/// The device-local settings snapshot handed to the web Settings panel.
///
/// A port of note-android's `WebAppDeviceState`, deliberately close to it: the
/// page reads one shape (`window.__pingolinDevice`) and must not be able to
/// tell the two shells apart.
///
/// ## Why the page needs this at all
///
/// App lock, push transport and notification detail cannot live inside the
/// page: they need the Keychain, LocalAuthentication and the APNs registrar.
/// So they live on the native settings screen, and the panel shows them as
/// real rows with their values, not one "App settings" button that says
/// nothing about what is behind it. That takes the whole contract:
/// `__pingolinShellSettings` without `__pingolinDevice` silently sends the
/// panel down its fallback branch.
///
/// ## What this must never become
///
/// A **push, never a pull**. No `WKScriptMessageHandler` is added for it, so
/// the page has nothing to call; the shell writes the object and returns,
/// behind the same single-origin guard every injected script here uses: the
/// account portal and every other origin the WebView visits never receive it.
///
/// It is also **read-only state, never a control surface**. Every write still
/// happens on the native screen behind the biometric prompt it already uses.
/// That matters because `decidePolicyFor` fires for any origin loaded in this
/// WebView, so a scheme that could switch app lock off would be a capability
/// handed to every page the WebView ever shows. The deep link can only ever
/// open a screen.
///
/// Values are display-ready strings built here rather than in the page: the
/// page has no business knowing what `.apns` means, and duplicating the
/// mapping in TypeScript is how the two drift apart.
enum WebAppDeviceState {

    /// Section ids the page may deep-link to; mirrored by `SettingsView`.
    /// The same five strings note-android uses: the page is shared, so these
    /// are a cross-platform contract, not an iOS detail.
    static let sectionSecurity = "security"
    static let sectionNotifications = "notifications"
    static let sectionDiagnostics = "diagnostics"
    /// Version and build. Separate from `diagnostics` rather than folded into
    /// it: they are different questions ("what am I running" vs "what is
    /// wrong"), and the sheet has to be able to title each correctly.
    static let sectionAbout = "about"
    /// Account-wide actions (deletion). The only section id the page itself
    /// interprets: the page's Settings panel filters `section === 'account'`
    /// out of the Device list and renders it under the page's Account heading
    /// instead, because "delete your account" under "These are set on this
    /// device" would be describing app-lock preferences. So this string is a
    /// real contract with the page, not just with the other shell.
    ///
    /// Where the row appears depends on the deployed page, and both placements
    /// are expected. Do not "fix" either from this side:
    ///  - page with that filter: under the panel's Account heading. Correct.
    ///  - page without it: under Device, above "These are set on this
    ///    device." Wrong group, but still reachable, which beats the row not
    ///    existing at all.
    /// The shell cannot influence the choice beyond this string, so an Account
    /// row under Device means the page has not caught up, not that this is
    /// wrong.
    static let sectionAccount = "account"

    /// The device values, lifted off configuration so the snapshot itself is
    /// pure. Same reason Android does it: a builder that takes a live manager
    /// can only be tested with a mock, which tests the mock.
    struct Device {
        let pushMode: PushDeliveryMode
        let appLockEnabled: Bool
        /// Display-ready "version (build)". Carried here rather than read in
        /// `snapshot` so the snapshot stays pure and testable.
        let appVersion: String
        /// A minor's Vermont answer on this device, which
        /// the page prefers over the server's; nil for
        /// anyone else, and then the snapshot leaves it out.
        var vermont: Bool? = nil
        /// The language the app's own screens show, as a BCP 47 tag: the page
        /// shows the same one (note ui src/lib/i18n/language.ts, its cases in
        /// shellLanguage.vectors.json). "en" when the app has none of the
        /// person's languages, as its screens then are in English.
        var language: String = "en"
        /// The phone's region (Locale.current), for what depends
        /// on where the person is rather than their language:
        /// the report screen's child helpline. Nil leaves it
        /// out, and the page reads navigator.languages instead.
        var region: String? = nil
    }

    static func from(_ config: AppConfiguration) -> Device {
        Device(
            pushMode: config.pushDeliveryMode,
            appLockEnabled: config.appLockEnabled,
            appVersion: "\(config.appVersion) (\(config.buildNumber))",
            vermont: MinorPushes.storedSnapshotValue(),
            language: shownLanguage(),
            region: Locale.current.region?.identifier
        )
    }

    /// The localization iOS picked for this app from the person's languages
    /// (Bundle.preferredLocalizations): the one its screens are in.
    static func shownLanguage(_ bundle: Bundle = .main) -> String {
        AppLanguage.tag(bundle.preferredLocalizations.first)
    }

    /// The snapshot itself: pure, so the unit test reads it directly.
    static func snapshot(_ device: Device) -> [String: Any] {
        let push: String
        switch device.pushMode {
        case .apns: push = String(localized: "Apple Push Notifications")
        case .polling: push = String(localized: "Polling")
        }

        // rows: [{id, label, value, section}]. The page renders them in this
        // order and interprets exactly one thing: `section === 'account'`,
        // which it pulls out of the Device list. Every other section id it
        // echoes straight back to the shell.
        //
        // Security carries NO value, matching Android: a summary like
        // "Face ID · Device integrity" describes a group rather than one
        // setting, and reads as noise next to a row like
        // "Push delivery · Apple Push Notifications" that names one thing.
        //
        // Notification detail is deliberately not a row: it sits inside the
        // screen Push delivery opens, so listing it separately would give the
        // panel two rows leading to the same place.
        //
        // The last three rows are what makes those sections reachable. The page
        // always calls `openDeviceSettings(r.section)` with a section, and its
        // no-section fallback renders only when there are no rows at all, so
        // `focus` is never nil on a working shell. Without these rows,
        // everything SettingsView gates on `focus == nil` or on
        // `shows(sectionDiagnostics)` could only be opened from the offline
        // retry view: the app version and build (the first thing any support
        // conversation asks for), the device id, and Delete Account, including
        // its warning that an App Store subscription must be cancelled by the
        // customer, which exists nowhere else.
        //
        // The About row carries the version as its value so the panel shows it
        // inline, which answers the common case without opening anything. The
        // other two carry none: a summary describes a group rather than one
        // setting, which is the same call the Security row already makes.
        //
        // `account` is the one id the page reads rather than echoes (see
        // sectionAccount). Sending account deletion under any other section
        // renders it beneath "These are set on this device", which is wrong
        // about what the button does.
        // Five rows, matching the Android app's `WebAppDeviceState` contract
        // exactly. Values and user-facing wording may differ where they are
        // platform facts; the row id and section remain the shared contract.
        let rows: [[String: String]] = [
            row(id: "security", label: String(localized: "Security"), value: "", section: sectionSecurity),
            row(id: "push", label: String(localized: "Push delivery"), value: push, section: sectionNotifications),
            row(id: "about", label: String(localized: "About"), value: device.appVersion, section: sectionAbout),
            row(id: "diagnostics", label: String(localized: "Diagnostics"), value: "", section: sectionDiagnostics),
            row(id: "account", label: String(localized: "Delete account"), value: "", section: sectionAccount),
        ]

        var snapshot: [String: Any] = [
            "platform": "ios",
            "rows": rows,
            "sections": [
                "security": sectionSecurity,
                "notifications": sectionNotifications,
                "diagnostics": sectionDiagnostics,
                "about": sectionAbout,
                "account": sectionAccount,
            ],
        ]
        if let vermont = device.vermont { snapshot["vermont"] = vermont }
        snapshot["language"] = device.language
        if let region = device.region { snapshot["region"] = region }
        // tel: and sms: links reach the system from this shell (WebShellModel
        // `isPhoneLink`): the page may show the helpline's numbers as links.
        snapshot["phoneLinks"] = true
        return snapshot
    }

    /// The JS that assigns `window.__pingolinDevice`.
    ///
    /// - Parameter onLoad: true for the document-start registration (assign
    ///   only), false for the in-place foreground refresh, which also fires
    ///   `pingolin-device-changed` so an open Settings panel re-reads a value
    ///   the person just changed natively.
    ///
    /// The origin guard is the first statement, as every injected script here
    /// must be: the document-start path goes through a `WKUserScript` on this
    /// shell's own content controller, but the refresh path goes through
    /// `evaluateJavaScript`, which has no allowlist of its own.
    static func buildScript(device: Device, origin: String, onLoad: Bool) -> String {
        let json = jsonString(snapshot(device))
        let notify = onLoad
            ? ""
            : "window.dispatchEvent(new CustomEvent('pingolin-device-changed'));"
        return "(function(){try{if(location.origin!==\(quote(origin)))return;"
            + "window.__pingolinDevice=\(json);\(notify)}catch(e){}})();"
    }

    // MARK: - Encoding

    private static func row(id: String, label: String, value: String, section: String)
        -> [String: String] {
        ["id": id, "label": label, "value": value, "section": section]
    }

    /// Serialised with `JSONSerialization` and `.sortedKeys` so the output is
    /// deterministic: an assertion on a whole snapshot string is otherwise at
    /// the mercy of dictionary ordering.
    static func jsonString(_ object: [String: Any]) -> String {
        guard
            let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
            let text = String(data: data, encoding: .utf8)
        else {
            // A snapshot that cannot encode must not take the page down with
            // it: an empty rows array puts the panel back on its fallback
            // button.
            return #"{"platform":"ios","rows":[]}"#
        }
        return text
    }

    /// JS string literal. `JSONSerialization` on a bare string would need
    /// `.fragmentsAllowed`; this is the same escaping Android's `quote` does.
    /// Also used by `IdentityRecheck.pageEventScript`.
    static func quote(_ value: String) -> String {
        var out = "\""
        for character in value.unicodeScalars {
            switch character {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            default:
                if character.value < 0x20 {
                    out += String(format: "\\u%04x", character.value)
                } else {
                    out.unicodeScalars.append(character)
                }
            }
        }
        return out + "\""
    }
}
