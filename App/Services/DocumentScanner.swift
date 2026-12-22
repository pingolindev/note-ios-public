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


import UIKit
import VisionKit

/// What a scan gave the page: a PDF kept like a shared file (its batch), or nothing.
enum ScanOutcome: Equatable {
    case scanned(String)
    case cancelled
    case failed
}

/// Apple's document camera, for the page's Scan (note-ui lib/shellScan): it
/// finds a page's edges and takes as many pages as wanted. The pages become
/// one PDF (`ScanPDF`), kept like a shared file (`SharedInFiles`), and the
/// page is answered with its batch, which it reads like a share. Only on a
/// device with a camera (`isAvailable`): the marker script tells the page.
final class DocumentScanner: NSObject, VNDocumentCameraViewControllerDelegate {
    static var isAvailable: Bool { VNDocumentCameraViewController.isSupported }

    private var done: ((ScanOutcome) -> Void)?

    /// Open the camera over whatever is on screen; `done` once the person is.
    func scan(done: @escaping (ScanOutcome) -> Void) {
        guard self.done == nil, Self.isAvailable, let top = Self.topViewController() else {
            done(.failed)
            return
        }
        self.done = done
        let camera = VNDocumentCameraViewController()
        camera.delegate = self
        top.present(camera, animated: true)
    }

    private func finish(_ outcome: ScanOutcome) {
        let waiting = done
        done = nil
        waiting?(outcome)
    }

    func documentCameraViewController(_ controller: VNDocumentCameraViewController,
                                      didFinishWith scan: VNDocumentCameraScan) {
        controller.dismiss(animated: true)
        let now = Date()
        // The PDF is made off the main thread, a page at a time.
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = Self.keep(count: scan.pageCount, page: { scan.imageOfPage(at: $0) }, now: now)
            DispatchQueue.main.async { self.finish(outcome) }
        }
    }

    func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
        controller.dismiss(animated: true)
        finish(.cancelled)
    }

    func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
        controller.dismiss(animated: true)
        finish(.failed)
    }

    /// The pages as one PDF, kept as a batch the page can read.
    static func keep(count: Int, page: (Int) -> UIImage, root: URL? = SharedInFiles.root, now: Date = Date()) -> ScanOutcome {
        guard let root, count > 0, let pdf = ScanPDF.make(count: count, page: page) else { return .failed }
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent("scan-\(UUID().uuidString).pdf")
        defer { try? fm.removeItem(at: temp) }
        guard (try? pdf.write(to: temp)) != nil, let batch = SharedInFiles.Batch(root: root) else { return .failed }
        batch.add(name: ScanPDF.fileName(now), type: "application/pdf", from: temp)
        guard batch.entries.count == 1, batch.entries[0].skipped == nil, batch.finish() else {
            batch.discard()
            return .failed
        }
        return .scanned(batch.id)
    }

    /// The controller everything else is under (as InAppSafari finds it).
    private static func topViewController() -> UIViewController? {
        let window = UIApplication.shared
            .connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
        var top = window?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}

/// Scanned pages as one PDF: each page as wide as US Letter (612 pt) and as
/// tall as its scan's shape, its image a JPEG no more than `maxSide` pixels
/// on its long side. A page at a time, so a long scan never holds every
/// full-size image at once.
enum ScanPDF {
    static let pageWidth: CGFloat = 612

    static func make(count: Int, page: (Int) -> UIImage, maxSide: CGFloat = 2200, quality: CGFloat = 0.72) -> Data? {
        guard count > 0 else { return nil }
        var drawn = 0
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: pageWidth, height: pageWidth * 11 / 8.5))
        let data = renderer.pdfData { ctx in
            for i in 0..<count {
                autoreleasepool {
                    let image = page(i)
                    guard image.size.width > 0, image.size.height > 0 else { return }
                    let bounds = CGRect(x: 0, y: 0, width: pageWidth,
                                        height: (pageWidth * image.size.height / image.size.width).rounded())
                    ctx.beginPage(withBounds: bounds, pageInfo: [:])
                    let small = shrink(image, maxSide: maxSide)
                    (small.jpegData(compressionQuality: quality).flatMap { UIImage(data: $0) } ?? small).draw(in: bounds)
                    drawn += 1
                }
            }
        }
        return drawn > 0 ? data : nil
    }

    static func shrink(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let w = image.size.width * image.scale
        let h = image.size.height * image.scale
        let side = max(w, h)
        guard side > maxSide else { return image }
        let size = CGSize(width: (w * maxSide / side).rounded(), height: (h * maxSide / side).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    /// "Scan 2026-11-27 10.05.pdf"
    static func fileName(_ at: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm"
        let stamp = f.string(from: at)
        return String(localized: "Scan \(stamp).pdf")
    }
}
