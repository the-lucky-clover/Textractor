import PDFKit
import UIKit
import XCTest
@testable import TextractorMobile

@MainActor
final class CameraBatchTests: XCTestCase {
    func testOrderedCapturePDFAndDescriptor() throws {
        let sizes = [CGSize(width: 240, height: 120), CGSize(width: 120, height: 240)]
        let batch = try CameraBatch(count: sizes.count) { index in
            let size = sizes[index]
            return UIGraphicsImageRenderer(size: size).image { renderer in
                UIColor.white.setFill()
                renderer.fill(CGRect(origin: .zero, size: size))
            }
        }
        XCTAssertEqual(batch.pages.count, 2)
        let data = try batch.makePDF()
        let descriptor = try ScanDescriptor(pdf: data)
        XCTAssertEqual(descriptor.info.count, 2)
        try ScanDescriptor(info: descriptor.info).verify(data)
        let document = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertEqual(document.pageCount, 2)
        let first = try XCTUnwrap(document.page(at: 0)).bounds(for: .mediaBox)
        let second = try XCTUnwrap(document.page(at: 1)).bounds(for: .mediaBox)
        XCTAssertGreaterThan(first.width, first.height)
        XCTAssertLessThan(second.width, second.height)
    }

    func testPageLimitsCheckedBeforeImageAccess() {
        for count in [0, 51] {
            XCTAssertThrowsError(try CameraBatch(count: count) { _ in
                XCTFail("Out-of-range scans must not load images")
                return UIImage()
            })
        }
    }
}
