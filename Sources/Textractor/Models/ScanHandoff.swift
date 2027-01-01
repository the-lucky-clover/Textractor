import Foundation
import CryptoKit

/// Handoff advertises only a descriptor. The PDF travels over the continuation streams
/// after someone accepts the activity on the Mac.
struct ScanDescriptor {
    static let activityType = "com.stevenpounds.textractor.scan"
    static let maxBytes = 32 * 1024 * 1024
    static let maxPages = 50
    let length: Int
    let digest: Data

    init(pdf: Data) throws {
        guard pdf.count <= Self.maxBytes else { throw ScanError.tooLarge }
        guard pdf.starts(with: "%PDF-".utf8) else { throw ScanError.invalid }
        length = pdf.count
        digest = Data(SHA256.hash(data: pdf))
    }

    init(info: [AnyHashable: Any]?) throws {
        guard let size = info?["size"] as? Int, (5...Self.maxBytes).contains(size),
              let hash = info?["digest"] as? Data, hash.count == 32 else { throw ScanError.invalid }
        length = size
        digest = hash
    }

    var info: [AnyHashable: Any] { ["size": length, "digest": digest] }

    func verify(_ data: Data) throws {
        guard data.count == length, data.starts(with: "%PDF-".utf8),
              Data(SHA256.hash(data: data)) == digest else { throw ScanError.invalid }
    }
}

enum ScanError: LocalizedError {
    case invalid, tooLarge, disconnected, timedOut
    var errorDescription: String? {
        switch self {
        case .invalid: return "The scan was incomplete or invalid. Send it again."
        case .tooLarge: return "Send up to 50 pages and 32 MB at a time. Try a smaller scan."
        case .disconnected: return "The connection closed. Keep both devices nearby and try again."
        case .timedOut: return "Handoff timed out. Open Textractor on both devices and try again."
        }
    }
}

/// Both endpoints schedule on the main run loop. Never block waiting for data
/// or assume a stream write sends an entire page.
final class ScanChannel: NSObject, StreamDelegate {
    private let input: InputStream
    private let output: OutputStream
    private let descriptor: ScanDescriptor
    private let sending: Bool
    private var outgoing: Data
    private var incoming = Data()
    private var written = 0
    private var timer: Timer?
    private var completion: ((Result<Data, Error>) -> Void)?
    var progress: ((Double) -> Void)?

    init(input: InputStream, output: OutputStream, descriptor: ScanDescriptor, sending pdf: Data? = nil) {
        self.input = input
        self.output = output
        self.descriptor = descriptor
        sending = pdf != nil
        outgoing = pdf ?? Data()
    }

    func start(_ completion: @escaping (Result<Data, Error>) -> Void) {
        self.completion = completion
        for stream in [input as Stream, output as Stream] {
            stream.delegate = self
            stream.schedule(in: .main, forMode: .common)
            stream.open()
        }
        let timeout = Timer(timeInterval: 120, repeats: false) { [weak self] _ in
            self?.finish(.failure(ScanError.timedOut))
        }
        timer = timeout
        RunLoop.main.add(timeout, forMode: .common)
    }

    func cancel() { finish(.failure(CancellationError())) }

    private func finish(_ result: Result<Data, Error>) {
        guard let action = completion else { return }
        completion = nil
        timer?.invalidate()
        for stream in [input as Stream, output as Stream] {
            stream.delegate = nil
            stream.remove(from: .main, forMode: .common)
            stream.close()
        }
        action(result)
    }

    func stream(_ stream: Stream, handle event: Stream.Event) {
        guard completion != nil else { return }
        do {
            if event == .errorOccurred { throw stream.streamError ?? ScanError.disconnected }
            if event == .hasBytesAvailable && stream === input {
                var buffer = [UInt8](repeating: 0, count: 64 * 1024)
                let n = input.read(&buffer, maxLength: 64 * 1024)
                guard n > 0 else { throw ScanError.disconnected }
                if sending {
                    guard written == outgoing.count, n == 1, buffer[0] == 1 else { throw ScanError.invalid }
                    finish(.success(Data()))
                    return
                }
                guard incoming.count + n <= descriptor.length else { throw ScanError.invalid }
                incoming.append(contentsOf: buffer.prefix(n))
                progress?(Double(incoming.count) / Double(descriptor.length))
                if incoming.count == descriptor.length {
                    try descriptor.verify(incoming)
                    outgoing = Data([1]) // Receipt confirms bytes, not OCR success.
                }
            }
            if event == .endEncountered { throw ScanError.disconnected }
            if written < outgoing.count && output.hasSpaceAvailable {
                let size = min(64 * 1024, outgoing.count - written)
                let n = outgoing.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> Int in
                    guard let ptr = bytes.bindMemory(to: UInt8.self).baseAddress else { return -1 }
                    return output.write(ptr.advanced(by: written), maxLength: size)
                }
                guard n > 0 else { throw ScanError.disconnected }
                written += n
                if sending { progress?(Double(written) / Double(descriptor.length)) }
                else if written == outgoing.count { finish(.success(incoming)) }
            }
        } catch { finish(.failure(error)) }
    }
}
