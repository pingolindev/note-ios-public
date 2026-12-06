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


import PDFKit
import UIKit
import XCTest
@testable import Note

/// The page's Scan: the scanned pages as one PDF, kept as a batch the page
/// reads like a share (DocumentScanner, ScanPDF, WebSaveParts.scanAnswer).
final class DocumentScanTests: XCTestCase {
    private func image(_ w: CGFloat, _ h: CGFloat, _ color: UIColor) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format).image { ctx in
            color.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        }
    }

    func testEachPageKeepsItsScansShape() throws {
        let pages = [image(300, 400, .red), image(400, 300, .blue)]
        let data = try XCTUnwrap(ScanPDF.make(count: pages.count, page: { pages[$0] }))
        let doc = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertEqual(doc.pageCount, 2)
        let first = try XCTUnwrap(doc.page(at: 0)).bounds(for: .mediaBox)
        let second = try XCTUnwrap(doc.page(at: 1)).bounds(for: .mediaBox)
        XCTAssertEqual(first.width, 612)
        XCTAssertEqual(first.height, 816)
        XCTAssertEqual(second.width, 612)
        XCTAssertEqual(second.height, 459)
    }

    func testABigScanIsShrunkToItsLongSide() {
        let small = ScanPDF.shrink(image(4000, 3000, .gray), maxSide: 2200)
        XCTAssertEqual(small.size.width * small.scale, 2200)
        XCTAssertEqual(small.size.height * small.scale, 1650)
        let kept = image(800, 600, .gray)
        XCTAssertTrue(ScanPDF.shrink(kept, maxSide: 2200) === kept)
    }

    func testTheScanIsKeptAsABatchThePageCanRead() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("scan-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let pages = [image(300, 400, .red)]
        var at = DateComponents()
        (at.year, at.month, at.day, at.hour, at.minute) = (2026, 11, 27, 10, 5)
        let now = try XCTUnwrap(Calendar.current.date(from: at))
        guard case .scanned(let batch) = DocumentScanner.keep(count: 1, page: { pages[$0] }, root: root, now: now) else {
            return XCTFail("not kept")
        }
        let entries = try XCTUnwrap(SharedInFiles.list(batch, root: root))
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].name, "Scan 2026-11-27 10.05.pdf")
        XCTAssertEqual(entries[0].type, "application/pdf")
        XCTAssertGreaterThan(entries[0].size, 0)
        XCTAssertNil(entries[0].skipped)
    }

    func testNoPagesNoBatch() {
        XCTAssertEqual(DocumentScanner.keep(count: 0, page: { _ in UIImage() }, root: FileManager.default.temporaryDirectory), .failed)
        XCTAssertEqual(DocumentScanner.keep(count: 1, page: { _ in UIImage() }, root: nil), .failed)
    }

    func testThePageIsAnsweredWithTheBatchOrWhyNot() throws {
        func json(_ s: String) throws -> [String: Any] {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any])
        }
        let scanned = try json(WebSaveParts.scanAnswer(id: "r1", .scanned("b1")))
        XCTAssertEqual(scanned["id"] as? String, "r1")
        XCTAssertEqual(scanned["op"] as? String, "scan")
        XCTAssertEqual(scanned["ok"] as? Bool, true)
        XCTAssertEqual(scanned["shared"] as? String, "b1")
        let cancelled = try json(WebSaveParts.scanAnswer(id: "r2", .cancelled))
        XCTAssertEqual(cancelled["ok"] as? Bool, false)
        XCTAssertEqual(cancelled["cancelled"] as? Bool, true)
        let failed = try json(WebSaveParts.scanAnswer(id: "r3", .failed))
        XCTAssertEqual(failed["ok"] as? Bool, false)
        XCTAssertNil(failed["cancelled"])
    }

    func testThePageIsToldItCanScanOnlyWhereItCan() {
        XCTAssertTrue(WebShellModel.markerScript(origin: "https://note.pingolindev.com", scan: true).contains("window.__pingolinScan=1;"))
        XCTAssertFalse(WebShellModel.markerScript(origin: "https://note.pingolindev.com").contains("__pingolinScan"))
    }
}
