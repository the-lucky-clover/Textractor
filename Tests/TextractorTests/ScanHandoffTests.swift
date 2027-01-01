import AppKit
import PDFKit
import XCTest
@testable import Textractor

@MainActor
final class ScanHandoffTests: XCTestCase {
    private func pair() throws -> (InputStream, OutputStream) {
        var input: InputStream?
        var output: OutputStream?
        Stream.getBoundStreams(withBufferSize: 4096, inputStream: &input, outputStream: &output)
        return (try XCTUnwrap(input), try XCTUnwrap(output))
    }

    func testDescriptorRejectsOversizeAndChangedData() throws {
        let data = Data("%PDF-test".utf8)
        let descriptor = try ScanDescriptor(pdf: data)
        let received = try ScanDescriptor(info: descriptor.info)
        XCTAssertNoThrow(try received.verify(data))
        XCTAssertThrowsError(try received.verify(Data("%PDF-fail".utf8)))
        XCTAssertThrowsError(try received.verify(Data(data.dropLast())))
        XCTAssertThrowsError(try ScanDescriptor(info: ["size": ScanDescriptor.maxBytes + 1, "digest": descriptor.digest]))
        XCTAssertThrowsError(try ScanDescriptor(info: ["size": 10, "digest": Data()]))
        XCTAssertThrowsError(try ScanDescriptor(info: nil))
    }

    func testPartialWritesAndAcknowledgement() async throws {
        let (macInput, phoneOutput) = try pair()
        let (phoneInput, macOutput) = try pair()
        let data = Data("%PDF-".utf8) + Data(repeating: 7, count: 256_001)
        let descriptor = try ScanDescriptor(pdf: data)
        let sender = ScanChannel(input: phoneInput, output: phoneOutput, descriptor: descriptor, sending: data)
        let receiver = ScanChannel(input: macInput, output: macOutput, descriptor: descriptor)
        defer { sender.cancel(); receiver.cancel() }
        let received = expectation(description: "All bytes arrived in order")
        let confirmed = expectation(description: "Sender received acknowledgement")
        receiver.start { result in
            XCTAssertEqual(try? result.get(), data)
            received.fulfill()
        }
        sender.start { result in
            XCTAssertEqual(try? result.get(), Data())
            confirmed.fulfill()
        }
        await fulfillment(of: [received, confirmed], timeout: 10)
    }

    func testCancellationCompletesOnce() throws {
        let (input, output) = try pair()
        let descriptor = try ScanDescriptor(pdf: Data("%PDF-test".utf8))
        let channel = ScanChannel(input: input, output: output, descriptor: descriptor)
        var count = 0
        channel.start { result in
            count += 1
            guard case .failure(let error) = result, error is CancellationError else {
                XCTFail("Expected cancellation")
                return
            }
        }
        channel.cancel()
        channel.cancel()
        XCTAssertEqual(count, 1)
    }

    func testPDFAndNativePasteboardPreservePageOrder() throws {
        let doc = PDFDocument()
        for size in [NSSize(width: 200, height: 100), NSSize(width: 100, height: 200)] {
            let image = NSImage(size: size, flipped: false) { rect in
                NSColor.white.setFill()
                rect.fill()
                return true
            }
            doc.insert(try XCTUnwrap(PDFPage(image: image)), at: doc.pageCount)
        }
        let pdf = try XCTUnwrap(doc.dataRepresentation())
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setData(pdf, forType: .pdf)
        for native in [true, false] {
            let files = try native ? CameraImportDecoder.decode(board) : CameraImportDecoder.decodePDF(pdf)
            let first = try XCTUnwrap(files.first)
            defer { try? FileManager.default.removeItem(at: first.deletingLastPathComponent()) }
            XCTAssertEqual(files.map(\.lastPathComponent), ["page-1.png", "page-2.png"])
            let landscape = try XCTUnwrap(NSImage(contentsOf: first))
            let portrait = try XCTUnwrap(NSImage(contentsOf: XCTUnwrap(files.last)))
            XCTAssertGreaterThan(landscape.size.width, landscape.size.height)
            XCTAssertLessThan(portrait.size.width, portrait.size.height)
        }
        XCTAssertThrowsError(try CameraImportDecoder.decodePDF(Data("bad input".utf8)))
    }
}
