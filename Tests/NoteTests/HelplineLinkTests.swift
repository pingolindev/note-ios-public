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

import WebKit
import XCTest
@testable import Note

/// The report screen's child helpline by region: the page shows
/// the numbers as tel: and sms: links once the shell says it can
/// open them, and picks the helpline from the phone's region.
final class HelplineLinkTests: XCTestCase {

    /// A tapped tel: or sms: link goes to the system (Phone, Messages, with the
    /// number and the words filled in); one the page starts by itself does not,
    /// and every other scheme keeps its own handling.
    func testOnlyATappedPhoneLinkReachesTheSystem() throws {
        let call = try XCTUnwrap(URL(string: "tel:+18006686868"))
        let text = try XCTUnwrap(URL(string: "sms:686868?&body=CONNECT"))
        for url in [call, text, try XCTUnwrap(URL(string: "SMS:686868"))] {
            XCTAssertTrue(WebShellModel.isPhoneLink(url), url.absoluteString)
            XCTAssertTrue(WebShellModel.opensPhoneLink(url, navigationType: .linkActivated), url.absoluteString)
            for unasked in [WKNavigationType.other, .formSubmitted, .reload, .backForward] {
                XCTAssertFalse(WebShellModel.opensPhoneLink(url, navigationType: unasked), url.absoluteString)
            }
        }
        for url in ["https://pingolin.com", "mailto:help@support.pingolin.com", "facetime:+18006686868",
                    "pingolin-settings://x", "telx:1"] {
            let other = try XCTUnwrap(URL(string: url))
            XCTAssertFalse(WebShellModel.isPhoneLink(other), url)
            XCTAssertFalse(WebShellModel.opensPhoneLink(other, navigationType: .linkActivated), url)
        }
    }

    /// The shell's policy hands the link over before anything else reads the
    /// URL, and cancels the navigation in every case.
    func testThePolicyCancelsEveryPhoneLink() throws {
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/Views/WebShellView.swift"), encoding: .utf8)
        XCTAssertTrue(source.contains("""
                    if Self.isPhoneLink(url) {
                        if Self.opensPhoneLink(url, navigationType: navigationAction.navigationType) {
                            Self.openPhoneLink(url)
                        }
                        decisionHandler(.cancel)
                        return
                    }
                    switch url.scheme {
            """))
    }

    func testTheSnapshotSaysTheRegionAndThatPhoneLinksWork() throws {
        var device = WebAppDeviceState.Device(pushMode: .apns, appLockEnabled: false, appVersion: "1.0.0 (8)")
        device.region = "CA"
        let snapshot = WebAppDeviceState.snapshot(device)
        XCTAssertEqual(snapshot["region"] as? String, "CA")
        XCTAssertEqual(snapshot["phoneLinks"] as? Bool, true)
        device.region = nil
        let noRegion = WebAppDeviceState.snapshot(device)
        XCTAssertNil(noRegion["region"], "no region: the page reads navigator.languages")
        XCTAssertEqual(noRegion["phoneLinks"] as? Bool, true)
        let js = try XCTUnwrap(String(data: try JSONSerialization.data(withJSONObject: snapshot), encoding: .utf8))
        XCTAssertTrue(js.contains(#""phoneLinks":true"#), js)
        XCTAssertEqual(WebAppDeviceState.from(AppConfiguration.shared).region, Locale.current.region?.identifier)
    }
}
