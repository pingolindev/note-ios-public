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

/// The microphone, for voice recordings, goes to the note page alone
/// (WebShellModel.mediaCaptureDecision); nothing else is granted.
final class MediaCaptureDecisionTests: XCTestCase {
    private let note = "https://note.pingolindev.com"

    func testTheNotePageGetsTheMicrophone() {
        XCTAssertEqual(
            WebShellModel.mediaCaptureDecision(scheme: "https", host: "note.pingolindev.com", port: 0, type: .microphone, noteOrigin: note),
            .grant
        )
    }

    func testNoOtherOriginGetsIt() {
        for (scheme, host, port) in [
            ("https", "account.pingolindev.com", 0),
            ("https", "note.pingolindev.com.evil.example", 0),
            ("http", "note.pingolindev.com", 0),
            ("https", "note.pingolindev.com", 8443),
        ] {
            XCTAssertEqual(
                WebShellModel.mediaCaptureDecision(scheme: scheme, host: host, port: port, type: .microphone, noteOrigin: note),
                .deny, "\(scheme)://\(host):\(port)"
            )
        }
    }

    func testNothingButTheMicrophone() {
        for type in [WKMediaCaptureType.camera, .cameraAndMicrophone] {
            XCTAssertEqual(
                WebShellModel.mediaCaptureDecision(scheme: "https", host: "note.pingolindev.com", port: 0, type: type, noteOrigin: note),
                .deny
            )
        }
    }

    func testTheAppSaysWhyItAsks() throws {
        let plist = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") as? String)
        XCTAssertFalse(plist.isEmpty)
    }
}
