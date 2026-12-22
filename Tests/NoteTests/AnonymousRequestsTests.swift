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

/// A request without a token that creates no session names no device: the
/// region Worker's Vermont check (asked only for a minor), auth's public config
/// and App Attest carry the app's name and version alone, and no
/// Authorization. Sign-in, its second factor and the refresh keep the device's
/// User-Agent: auth names the session in the account's device list from it.
/// Track for iOS's rule.
final class AnonymousRequestsTests: XCTestCase {

    /// The calls made without a token that create no session.
    static let sessionless = ["getVermont", "getAuthConfig", "getAttestationStatus", "getAttestationChallenge",
                              "verifyAppleAttestation"]
    /// The calls made without a token that sign in or keep a session going.
    static let namingTheDevice = ["srpStep1", "srpStep2", "verify2FA", "refreshToken"]

    private static let source: String = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("App/Services/APIService.swift")
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }()

    /// A member function of APIService, from its `func` to its closing brace.
    private static func function(_ name: String) throws -> Range<String.Index> {
        let start = try XCTUnwrap(source.range(of: "    func \(name)("), "no func \(name)")
        let end = try XCTUnwrap(source.range(of: "\n    }\n", range: start.upperBound..<source.endIndex), name)
        return start.lowerBound..<end.upperBound
    }

    func testTheSessionlessCallsNameNoDeviceAndCarryNoToken() throws {
        let config = AppConfiguration.shared
        XCTAssertEqual(config.anonymousUserAgent, "Note/\(config.appVersion) urlsession")
        for name in Self.sessionless {
            let body = Self.source[try Self.function(name)]
            XCTAssertTrue(body.contains("auth: false"), "\(name) is made without a token")
            XCTAssertFalse(body.contains("identifyDevice: true"), "\(name) names no device")
        }
        // What such a call carries, from the code addHeaders runs for it.
        var request = URLRequest(url: URL(string: config.regionBaseURL + "/v1/vermont")!)
        APIService.applyHeaders(to: &request, token: nil, identifyDevice: false,
                                deviceUA: config.userAgent, anonymousUA: config.anonymousUserAgent)
        let agent = try XCTUnwrap(request.value(forHTTPHeaderField: "User-Agent"))
        XCTAssertEqual(agent, config.anonymousUserAgent)
        XCTAssertFalse(agent.contains("("), "no model: auth's parser reads it from the comment")
        XCTAssertFalse(agent.contains("iOS"), "no iOS version")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
    }

    func testSignInAndTheRefreshStillNameTheDevice() throws {
        let config = AppConfiguration.shared
        XCTAssertTrue(config.userAgent.hasPrefix("Note/\(config.appVersion) ("), "the device's form names the model")
        for name in Self.namingTheDevice {
            let body = Self.source[try Self.function(name)]
            XCTAssertTrue(body.contains("auth: false"), name)
            XCTAssertTrue(body.contains("identifyDevice: true"), "\(name) names the device for the session list")
        }
        var signIn = URLRequest(url: URL(string: config.authBaseURL + "/api/v1/auth/srp/step1")!)
        APIService.applyHeaders(to: &signIn, token: nil, identifyDevice: true,
                                deviceUA: config.userAgent, anonymousUA: config.anonymousUserAgent)
        XCTAssertEqual(signIn.value(forHTTPHeaderField: "User-Agent"), config.userAgent)
        XCTAssertNil(signIn.value(forHTTPHeaderField: "Authorization"))
        var signedIn = URLRequest(url: URL(string: config.apiBaseURL + "/api/v1/items")!)
        APIService.applyHeaders(to: &signedIn, token: "t", identifyDevice: false,
                                deviceUA: config.userAgent, anonymousUA: config.anonymousUserAgent)
        XCTAssertEqual(signedIn.value(forHTTPHeaderField: "User-Agent"), config.userAgent)
        XCTAssertEqual(signedIn.value(forHTTPHeaderField: "Authorization"), "Bearer t")
    }

    /// Every call made without a token is one of the two kinds above, so a new
    /// one has to be sorted into one of them.
    func testEveryCallWithoutATokenIsSorted() throws {
        let known = try (Self.sessionless + Self.namingTheDevice).map { try Self.function($0) }
        var unsorted: [String] = []
        var searchFrom = Self.source.startIndex
        while let hit = Self.source.range(of: "auth: false", range: searchFrom..<Self.source.endIndex) {
            if !known.contains(where: { $0.contains(hit.lowerBound) }) {
                let line = Self.source[..<hit.lowerBound].components(separatedBy: "\n").count
                unsorted.append("APIService.swift:\(line)")
            }
            searchFrom = hit.upperBound
        }
        XCTAssertEqual(unsorted, [])
    }
}
