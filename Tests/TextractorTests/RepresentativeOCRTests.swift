import XCTest
import AppKit
import Vision
@testable import Textractor

/// Opt-in real-image corpus. Missing assets or unsupported languages never become passing samples.
@MainActor
final class RepresentativeOCRTests: XCTestCase {
    private struct Corpus: Decodable {
        let schema_version: Int
        let id: String
        let kind: String
        let cases: [Sample]
    }
    private struct Sample: Decodable {
        let id: String
        let image: String
        let category: String
        let expected: String
        let languages: [String]
    }

    func testRepresentativeImageCorpus() async throws {
        guard let path = ProcessInfo.processInfo.environment["TEXTRACTOR_OCR_CORPUS"] else {
            throw XCTSkip("Representative image corpus is not configured; release signoff remains blocked.")
        }
        let manifestURL = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        let corpus = try JSONDecoder().decode(Corpus.self, from: Data(contentsOf: manifestURL))
        XCTAssertEqual(corpus.schema_version, 1)
        XCTAssertEqual(corpus.kind, "representative")
        XCTAssertFalse(corpus.cases.isEmpty)
        XCTAssertEqual(Set(corpus.cases.map(\.id)).count, corpus.cases.count)
        let root = manifestURL.deletingLastPathComponent().path + "/"
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        let supported = try request.supportedRecognitionLanguages()
        var samples: [[String: Any]] = []
        for sample in corpus.cases {
            let url = manifestURL.deletingLastPathComponent().appendingPathComponent(sample.image).resolvingSymlinksInPath()
            guard url.path.hasPrefix(root) else {
                XCTFail("Corpus image must remain beneath its manifest directory: \(sample.id)")
                continue
            }
            guard sample.languages.allSatisfy({ supported.contains($0) }) else {
                XCTFail("Unsupported requested language on this OS: \(sample.id)")
                continue
            }
            let image = try XCTUnwrap(NSImage(contentsOf: url), "Missing image: \(sample.id)")
            let raster = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
            for iteration in 0...3 {
                let start = ProcessInfo.processInfo.systemUptime
                let result = await OCRService.shared.recognizeText(in: raster, preferredLanguages: sample.languages)
                let duration = (ProcessInfo.processInfo.systemUptime - start) * 1000
                if iteration > 0 {
                    samples.append(["case_id": sample.id, "iteration": iteration,
                        "expected": sample.expected, "actual": result.joinedText,
                        "latency_ms": duration, "languages": sample.languages, "status": "measured"])
                }
            }
        }
        let environment: [String: Any] = [
            "hardware": ProcessInfo.processInfo.hostName,
            "os": ProcessInfo.processInfo.operatingSystemVersionString,
            "corpus": corpus.id, "runner": "swift-test (not signed-app acceptance)",
            "source_commit": ProcessInfo.processInfo.environment["TEXTRACTOR_QA_COMMIT"] ?? "unrecorded",
            "vision_languages": supported
        ]
        let directory = URL(fileURLWithPath: ProcessInfo.processInfo.environment["TEXTRACTOR_QA_OUTPUT"] ?? NSTemporaryDirectory())
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: ["environment": environment, "samples": samples], options: [.prettyPrinted, .sortedKeys])
        try data.write(to: directory.appendingPathComponent("representative-ocr.json"), options: .atomic)
        // Accuracy and coverage are enforced by scripts/ocr_quality_gate.py against this manifest.
    }
}
