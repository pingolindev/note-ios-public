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

/// What the widget data holds (WidgetSnapshotPublisher.plan) and where
/// "Note text in widgets" starts (AppConfiguration.widgetNoteText).
/// Note text is in widgets by default.
final class WidgetSnapshotTests: XCTestCase {
    private let ids = (1...10).map { "n\($0)" }

    func testTheFirstEightThenANoteAWidgetShowsFurtherDown() {
        XCTAssertEqual(WidgetSnapshotPublisher.plan(activeIds: ids, shownByWidgets: []), Array(ids.prefix(8)))
        XCTAssertEqual(WidgetSnapshotPublisher.plan(activeIds: ids, shownByWidgets: ["n10"]), Array(ids.prefix(8)) + ["n10"])
    }

    func testANoteAlreadyInTheFirstEightOrGoneIsNotAddedAgain() {
        XCTAssertEqual(WidgetSnapshotPublisher.plan(activeIds: ids, shownByWidgets: ["n2", "deleted"]), Array(ids.prefix(8)))
    }

    func testWidgetTextIsOnUnlessTurnedOffOrAnEarlierDetailChoiceKeptItOut() {
        XCTAssertTrue(AppConfiguration.widgetNoteText(stored: nil, detailRaw: nil))
        XCTAssertTrue(AppConfiguration.widgetNoteText(stored: nil, detailRaw: "full"))
        XCTAssertTrue(AppConfiguration.widgetNoteText(stored: nil, detailRaw: "unknown"))
        XCTAssertFalse(AppConfiguration.widgetNoteText(stored: nil, detailRaw: "titles"))
        XCTAssertFalse(AppConfiguration.widgetNoteText(stored: nil, detailRaw: "generic"))
        XCTAssertTrue(AppConfiguration.widgetNoteText(stored: true, detailRaw: "titles"))
        XCTAssertFalse(AppConfiguration.widgetNoteText(stored: false, detailRaw: nil))
    }
}
