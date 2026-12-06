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

/// A note's text as the widgets show it (WidgetText), read the way the note
/// cards read it. The cases come from one list, written out
/// as the Android app's WidgetTextTest too, so the two apps read a note alike.
final class WidgetTextTests: XCTestCase {
    func testATableReadsAsItsRowsCellsWithoutItsDelimiterRow() {
        XCTAssertEqual(WidgetText.plain("Shopping:\n| Item | Qty | Price |\n| :--- | :-: | ---: |\n| Milk | 2 | 1.20 |\n| Bread | 1 |  |\nDone."), "Shopping:\nItem · Qty · Price\nMilk · 2 · 1.20\nBread · 1\nDone.")
    }

    func testTheBareShapeAndAnEscapedPipe() {
        XCTAssertEqual(WidgetText.plain("a | b\n--- | ---\n1 | x\\|y"), "a · b\n1 · x|y")
    }

    func testMarksInsideCellsGoToo() {
        XCTAssertEqual(WidgetText.plain("| **Item** | [Qty](https://example.com) |\n| --- | --- |\n| `Milk` | 2 |"), "Item · Qty\nMilk · 2")
    }

    func testAPipeThatIsNotInATableIsNotReadAsOne() {
        XCTAssertEqual(WidgetText.plain("cost | 5\n----"), "cost | 5")
        XCTAssertEqual(WidgetText.plain("a | b"), "a | b")
        XCTAssertEqual(WidgetText.plain("```\n| a | b |\n| - | - |\n```"), "| a | b |\n| - | - |")
        XCTAssertEqual(WidgetText.plain("$$\n| a | b |\n| - | - |\n$$"), "| a | b |\n| - | - |")
        XCTAssertEqual(WidgetText.plain("# a | b\n| - | - |"), "a | b\n| - | - |")
    }

    func testAChecklistAsTheWebSavesIt() {
        XCTAssertEqual(WidgetText.plain("- [ ] Milk\n- [x] Eggs\n- [X] Tea\n- [ ] "), "☐\u{FE0E} Milk\n☑\u{FE0E} Eggs\n☑\u{FE0E} Tea\n☐\u{FE0E}")
    }

    func testBulletsNestedAndNumbered() {
        XCTAssertEqual(WidgetText.plain("* one\n  + two\n    - [ ] three\n1. four"), "• one\n  • two\n    ☐\u{FE0E} three\n1. four")
    }

    func testHeadingsAndEmphasisLoseTheirMarks() {
        XCTAssertEqual(WidgetText.plain("# Trip\n## Day 1\nPack the **tent**, _maps_ and ~~snacks~~ *food*."), "Trip\nDay 1\nPack the tent, maps and snacks food.")
    }

    func testStarsAndUnderscoresThatAreNotMarksStay() {
        XCTAssertEqual(WidgetText.plain("2 * 3 * 4, snake_case_name, ***both*** and __strong__"), "2 * 3 * 4, snake_case_name, both and strong")
    }

    func testLinksAndPicturesReadAsTheirTextAndAPicturesOwnLineGoes() {
        XCTAssertEqual(WidgetText.plain("See [the map](https://example.com/map).\n![photo.jpg](attachment:0b7e2c1a-3f4d-4e5f-8a9b-1c2d3e4f5a6b)\nHere is ![a logo](https://example.com/l.png)."), "See the map.\nHere is a logo.")
    }

    func testCodeAndMathStayAsTypedAndTheirFencesGo() {
        XCTAssertEqual(WidgetText.plain("Run:\n```sh\nnpm i **x**\n```\n$$\na_1 + b_1\n$$\nUse `**raw**` and $a*b*c$ for $5 or $10."), "Run:\nnpm i **x**\na_1 + b_1\nUse **raw** and $a*b*c$ for $5 or $10.")
    }

    func testQuotesCalloutsAndRules() {
        XCTAssertEqual(WidgetText.plain("> [!warning] Mind the gap\n> Stand **back**\n>\n---\n> [!note]\n> Body\n> > nested\nAfter"), "Mind the gap\nStand back\nBody\nnested\nAfter")
    }

    func testABackslashescapedMarkIsThatCharacter() {
        XCTAssertEqual(WidgetText.plain("\\# Not a heading\n\\- not a bullet\n2\\*3\\*4 and \\_x\\_ and \\**not bold**"), "# Not a heading\n- not a bullet\n2*3*4 and _x_ and **not bold**")
    }

    func testEmptyLinesAndWindowsLineEndsGo() {
        XCTAssertEqual(WidgetText.plain("\n\nOne\n\n\n  \nTwo\n"), "One\nTwo")
        XCTAssertEqual(WidgetText.plain("# A\r\n- [x] b\r\n"), "A\n☑\u{FE0E} b")
    }

    func testTheTextStopsOnceTheLimitIsInHand() {
        XCTAssertEqual(WidgetText.plain("one\ntwo\nthree", limit: 4), "one")
        XCTAssertEqual(WidgetText.plain("one\ntwo\nthree", limit: 5), "one\ntwo")
    }

    func testACellsMarksGo() {
        XCTAssertEqual(WidgetText.inline("**a** [b](https://c.example) `d`"), "a b d")
    }

    func testCellsSplitOnTheRowsPipesOuterOnesOptional() {
        XCTAssertEqual(WidgetText.cells("| a | b |"), ["a", "b"])
        XCTAssertEqual(WidgetText.cells("a | b"), ["a", "b"])
        XCTAssertEqual(WidgetText.cells("| x\\|y | z |"), ["x|y", "z"])
        XCTAssertTrue(WidgetText.isDelimiterRow("| :--- | :-: | ---: |"))
        XCTAssertFalse(WidgetText.isDelimiterRow("| a | --- |"))
        XCTAssertFalse(WidgetText.isDelimiterRow("|  |"))
    }
}
