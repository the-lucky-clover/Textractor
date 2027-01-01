import AppKit
import PDFKit

/// AppKit's Continuity Camera service returns a private pasteboard to this responder.
/// No file picker is presented as a substitute for the device camera.
@MainActor
final class ContinuityCameraController: NSObject, NSWindowDelegate {
    static let shared = ContinuityCameraController()
    private var panel: NSPanel?
    private var pending: CheckedContinuation<[URL], Error>?

    private var transfer: ScanChannel?
    private var request: NSUserActivity?
    private var timeout: Task<Void, Never>?
    var isWaiting: Bool { pending != nil && request == nil }

    func capture(activity: NSUserActivity? = nil) async throws -> [URL] {
        guard pending == nil else { throw ScreenshotError.processingFailed("Camera import is already open.") }
        return try await withCheckedThrowingContinuation { continuation in
            pending = continuation
            let view = CameraImportView(frame: NSRect(x: 0, y: 0, width: 480, height: 310))
            view.onImport = { [weak self] result in self?.finish(result) }
            let window = NSPanel(contentRect: view.frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "Import from iPhone or iPad"
            window.contentView = view
            window.delegate = self
            window.isReleasedWhenClosed = false
            window.hidesOnDeactivate = false
            window.level = .floating
            panel = window
            window.center()
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(view)
            if let activity { _ = receive(activity) }
        }
    }

    func receive(_ activity: NSUserActivity) -> Bool {
        guard isWaiting, let view = panel?.contentView as? CameraImportView else { return false }
        guard activity.activityType == ScanDescriptor.activityType,
              let descriptor = try? ScanDescriptor(info: activity.userInfo) else {
            finish(.failure(ScanError.invalid))
            return false
        }
        request = activity
        view.receiving("Connecting to your iPhone or iPad…")
        timeout = Task { @MainActor [weak self, weak activity] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            guard !Task.isCancelled, let self, let activity, self.request === activity else { return }
            self.finish(.failure(ScanError.timedOut))
        }
        activity.getContinuationStreams { [weak self, weak activity] input, output, error in
            Task { @MainActor in
                guard let self, let activity, self.request === activity else {
                    input?.close()
                    output?.close()
                    return
                }
                self.timeout?.cancel()
                guard let input, let output, error == nil else {
                    input?.close()
                    output?.close()
                    self.finish(.failure(error ?? ScanError.disconnected))
                    return
                }
                let channel = ScanChannel(input: input, output: output, descriptor: descriptor)
                self.transfer = channel
                channel.progress = { [weak view] fraction in
                    view?.receiving("Receiving scan · \(Int(fraction * 100))%")
                }
                channel.start { [weak self, weak channel] result in
                    guard let self, let channel, self.transfer === channel else { return }
                    self.finish(result.flatMap { data in Result { try CameraImportDecoder.decodePDF(data) } })
                }
            }
        }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === panel else { return }
        (closing.contentView as? CameraImportView)?.onImport = nil
        panel = nil
        finish(.failure(CancellationError()))
    }
    private func finish(_ result: Result<[URL], Error>) {
        guard let continuation = pending else { return }
        pending = nil
        timeout?.cancel()
        timeout = nil
        request = nil
        let current = transfer
        transfer = nil
        current?.cancel()
        (panel?.contentView as? CameraImportView)?.onImport = nil
        panel?.delegate = nil
        panel?.close()
        panel = nil
        continuation.resume(with: result)
    }
}

@MainActor
private final class CameraImportView: NSView, NSServicesMenuRequestor {
    var onImport: ((Result<[URL], Error>) -> Void)?
    private let status = NSTextField(wrappingLabelWithString: "Already scanned in Textractor on iPhone? Tap Continue on Mac there, then click the Handoff icon in the Mac Dock.")
    private lazy var button = NSButton(title: "Choose device…", target: self, action: #selector(chooseDevice))
    override var acceptsFirstResponder: Bool { true }

    func receiving(_ message: String) {
        button.isEnabled = false
        status.stringValue = message
    }

    override func cancelOperation(_ sender: Any?) { window?.performClose(nil) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        let title = NSTextField(labelWithString: "Take a photo or scan a document")
        title.font = .systemFont(ofSize: 20, weight: .semibold)
        let help = NSTextField(wrappingLabelWithString: "Click Choose device, then select your iPhone or iPad. Use the same Apple Account with two-factor authentication, Wi-Fi and Bluetooth enabled, and keep devices nearby. If no device appears, close this window and import a saved image instead.")
        button.setAccessibilityIdentifier("continuity.chooseDevice")
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelImport))
        cancel.keyEquivalent = "\u{1b}"
        let buttons = NSStackView(views: [button, cancel])
        let stack = NSStackView(views: [title, help, buttons, status])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            help.widthAnchor.constraint(equalTo: stack.widthAnchor),
            status.widthAnchor.constraint(equalTo: stack.widthAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 24)
        ])
    }
    required init?(coder: NSCoder) { nil }

    @objc private func cancelImport() { window?.performClose(nil) }

    @objc private func chooseDevice() {
        window?.makeFirstResponder(self)
        guard let event = NSApp.currentEvent else { return }
        // AppKit inserts the device submenu for an image-capable requestor.
        NSMenu.popUpContextMenu(NSMenu(title: "Import from device"), with: event, for: self)
    }
    override func rightMouseDown(with event: NSEvent) {
        guard button.isEnabled else { return }
        window?.makeFirstResponder(self)
        NSMenu.popUpContextMenu(NSMenu(title: "Import from device"), with: event, for: self)
    }
    override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
        if button.isEnabled, let type = returnType, NSImage.imageTypes.contains(type.rawValue) || type == .pdf { return self }
        return super.validRequestor(forSendType: sendType, returnType: returnType)
    }
    func readSelection(from pasteboard: NSPasteboard) -> Bool {
        guard button.isEnabled, onImport != nil else { return false }
        do {
            let files = try CameraImportDecoder.decode(pasteboard)
            onImport?(.success(files))
            return true
        } catch {
            onImport?(.failure(error))
            return false
        }
    }
}

@MainActor
enum CameraImportDecoder {
    static let maximumPages = ScanDescriptor.maxPages
    static func decode(_ pasteboard: NSPasteboard) throws -> [URL] {
        if let data = pasteboard.data(forType: .pdf) { return try decodePDF(data) }
        guard let image = NSImage(pasteboard: pasteboard) else {
            throw ScreenshotError.processingFailed("The device returned an unsupported image or document.")
        }
        return try render(document: nil, photo: image)
    }

    static func decodePDF(_ data: Data) throws -> [URL] {
        guard let document = PDFDocument(data: data), !document.isLocked else { throw ScanError.invalid }
        return try render(document: document, photo: nil)
    }

    private static func render(document: PDFDocument?, photo: NSImage?) throws -> [URL] {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("TextractorCamera-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var urls: [URL] = []
        func write(_ image: NSImage) throws {
            guard let tiff = image.tiffRepresentation,
                  let bitmap = NSBitmapImageRep(data: tiff),
                  let png = bitmap.representation(using: .png, properties: [:]) else { throw ScreenshotError.encodingFailed }
            let url = directory.appendingPathComponent("page-\(urls.count + 1).png")
            try png.write(to: url, options: .atomic)
            urls.append(url)
        }
        do {
            if let document {
                guard (1...maximumPages).contains(document.pageCount) else {
                    throw ScreenshotError.processingFailed("Import 1–50 scanned pages at a time.")
                }
                for index in 0..<document.pageCount {
                    guard let page = document.page(at: index) else { throw ScreenshotError.encodingFailed }
                    let bounds = page.bounds(for: .mediaBox)
                    guard bounds.width.isFinite, bounds.height.isFinite, bounds.width > 0, bounds.height > 0 else { throw ScreenshotError.encodingFailed }
                    let scale = min(2.5, 2400 / max(bounds.width, bounds.height))
                    try autoreleasepool {
                        try write(page.thumbnail(of: NSSize(width: bounds.width * scale, height: bounds.height * scale), for: .mediaBox))
                    }
                }
            } else if let image = photo {
                try write(image)
            } else { throw ScreenshotError.processingFailed("The device returned an unsupported image or document.") }
            return urls
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }
}
