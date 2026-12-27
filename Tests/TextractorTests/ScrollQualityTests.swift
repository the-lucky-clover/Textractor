import XCTest
import CoreGraphics
@testable import Textractor

/// Exact raster oracles: detect omitted/duplicated rows, horizontal corruption and seams.
/// These do not certify the experimental automatic scroll-distance estimator.
final class ScrollQualityTests: XCTestCase {
    private func raster(start: Int, rows: Int, width: Int = 7) throws -> CGImage {
        var pixels: [UInt8] = []
        pixels.reserveCapacity(rows * width * 4)
        for row in start..<(start + rows) {
            let green = UInt8((row * 7) % 256)
            for column in 0..<width {
                let red = UInt8((row * 17 + column * 3) % 256)
                let blue = UInt8((column * 31) % 256)
                pixels.append(red)
                pixels.append(green)
                pixels.append(blue)
                pixels.append(255)
            }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(pixels) as CFData))
        return try XCTUnwrap(CGImage(width: width, height: rows, bitsPerComponent: 8,
            bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    private func assertRaster(_ actual: CGImage, equals expected: CGImage,
                              file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(actual.width, expected.width, file: file, line: line)
        XCTAssertEqual(actual.height, expected.height, file: file, line: line)
        guard actual.width == expected.width, actual.height == expected.height else { return }
        let a = try XCTUnwrap(actual.dataProvider?.data) as Data
        let e = try XCTUnwrap(expected.dataProvider?.data) as Data
        for row in 0..<expected.height {
            let ai = row * actual.bytesPerRow, ei = row * expected.bytesPerRow
            XCTAssertEqual(Array(a[ai..<(ai + actual.width * 4)]),
                           Array(e[ei..<(ei + expected.width * 4)]),
                           "Pixel mismatch at row \(row)", file: file, line: line)
        }
    }

    func testAllOverlapSizesReconstructExactImage() throws {
        for width in [1, 7, 16] {
            for overlap in 0..<12 {
                let top = try raster(start: 0, rows: 12, width: width)
                let bottom = try raster(start: 12 - overlap, rows: 12, width: width)
                let output = try ScrollImageComposer.append(top: top, bottom: bottom, overlap: overlap)
                try assertRaster(output, equals: raster(start: 0, rows: 24 - overlap, width: width))
            }
        }
    }

    func testSuccessiveUnequalScrollStepsPreserveEveryRow() throws {
        var output = try raster(start: 0, rows: 12)
        for start in [3, 8, 9, 19, 25] {
            let overlap = output.height - start
            output = try ScrollImageComposer.append(top: output,
                bottom: raster(start: start, rows: 12), overlap: overlap)
            try assertRaster(output, equals: raster(start: 0, rows: start + 12))
        }
    }

    func testOverlapCannotExceedPreviousImage() throws {
        XCTAssertThrowsError(try ScrollImageComposer.append(top: raster(start: 0, rows: 2),
            bottom: raster(start: 0, rows: 12), overlap: 3))
        let output = try ScrollImageComposer.append(top: raster(start: 0, rows: 2),
            bottom: raster(start: 0, rows: 12), overlap: 2)
        try assertRaster(output, equals: raster(start: 0, rows: 12))
    }

    func testDuplicateFrameCannotBeAppendedAsAllOverlap() throws {
        let frame = try raster(start: 0, rows: 12)
        XCTAssertThrowsError(try ScrollImageComposer.append(top: frame, bottom: frame, overlap: 12))
    }
}
