import AVFoundation
import SwiftUI
import UIKit
import VisionKit

enum CameraMode: String, Identifiable {
    case photo, document
    var id: String { rawValue }
    @MainActor var supported: Bool {
        switch self {
        case .photo: return UIImagePickerController.isSourceTypeAvailable(.camera)
        case .document: return VNDocumentCameraViewController.isSupported
        }
    }
}

struct CameraBatch: Identifiable {
    let id = UUID()
    let pages: [Data]

    /// Re-render upright, with a bounded long edge and no source EXIF or location.
    @MainActor init(count: Int, image: (Int) -> UIImage) throws {
        guard (1...ScanDescriptor.maxPages).contains(count) else { throw ScanError.tooLarge }
        var bytes = 0
        var result: [Data] = []
        for index in 0..<count {
            let page: Data = try autoreleasepool {
                let source = image(index)
                let edge = max(source.size.height, source.size.width)
                guard edge > 0 else { throw ConversationError.invalidImage }
                let scale = min(source.scale, 2400 / edge)
                let size = CGSize(width: source.size.width * scale, height: source.size.height * scale)
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                format.opaque = true
                return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.86) { _ in
                    source.draw(in: CGRect(origin: .zero, size: size))
                }
            }
            bytes += page.count
            guard bytes <= ScanDescriptor.maxBytes else { throw ScanError.tooLarge }
            result.append(page)
        }
        pages = result
    }

    func makePDF() throws -> Data {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let pdf = CGContext(consumer: consumer, mediaBox: nil, nil) else { throw ScanError.invalid }
        for page in pages {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let provider = CGDataProvider(data: page as CFData),
                      let image = CGImage(jpegDataProviderSource: provider, decode: nil,
                                          shouldInterpolate: true, intent: .defaultIntent) else { throw ScanError.invalid }
                var bounds = CGRect(x: 0, y: 0, width: CGFloat(image.width) / 2, height: CGFloat(image.height) / 2)
                pdf.beginPage(mediaBox: &bounds)
                pdf.draw(image, in: bounds)
                pdf.endPage()
            }
            if data.length > ScanDescriptor.maxBytes { throw ScanError.tooLarge }
        }
        pdf.closePDF()
        guard data.length <= ScanDescriptor.maxBytes else { throw ScanError.tooLarge }
        return data as Data
    }
}

@MainActor
struct DeviceCamera: UIViewControllerRepresentable {
    let mode: CameraMode
    let done: (Result<CameraBatch, Error>?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(done) }

    func makeUIViewController(context: Context) -> UIViewController {
        if mode == .document {
            let scanner = VNDocumentCameraViewController()
            scanner.delegate = context.coordinator
            return scanner
        }
        let camera = UIImagePickerController()
        camera.sourceType = .camera
        camera.cameraCaptureMode = .photo
        camera.delegate = context.coordinator
        return camera
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {}

    @MainActor final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate,
                                        UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (Result<CameraBatch, Error>?) -> Void
        init(_ done: @escaping (Result<CameraBatch, Error>?) -> Void) { self.done = done }
        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { done(nil) }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done(nil) }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            done(.failure(error))
        }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            done(Result { try CameraBatch(count: scan.pageCount) { scan.imageOfPage(at: $0) } })
        }
        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            guard let photo = info[.originalImage] as? UIImage else {
                done(.failure(ConversationError.invalidImage))
                return
            }
            done(Result { try CameraBatch(count: 1) { _ in photo } })
        }
    }
}

@MainActor
struct CameraActions: View {
    @EnvironmentObject private var store: ConversationStore
    @State private var mode: CameraMode?
    @State private var pending: CameraBatch?
    @State private var review: CameraBatch?
    @State private var permission = false
    @State private var requesting = false

    var body: some View {
        Section {
            Button { open(.document) } label: { Label("Scan documents", systemImage: "doc.viewfinder") }
                .accessibilityIdentifier("mobile.camera.scan")
            Button { open(.photo) } label: { Label("Take a photo", systemImage: "camera") }
                .accessibilityIdentifier("mobile.camera.photo")
        } header: { Text("Continuity Camera") }
          footer: { Text("Review pages here, then import them or use Handoff to extract text on your Mac.") }
        .disabled(requesting)
        .fullScreenCover(item: $mode, onDismiss: {
            review = pending
            pending = nil
        }) { selected in
            DeviceCamera(mode: selected) { result in
                mode = nil
                do { pending = try result?.get() }
                catch { store.error = error.localizedDescription }
            }.ignoresSafeArea()
        }
        .sheet(item: $review) { batch in CameraReview(batch: batch).environmentObject(store) }
        .alert("Camera access is off", isPresented: $permission) {
            Button("Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Allow camera access in Settings to take a photo or scan documents.") }
    }

    private func open(_ selected: CameraMode) {
        guard selected.supported else {
            store.error = "This camera mode is unavailable on this device. You can still import images from Photos or Files."
            return
        }
        requesting = true
        Task { @MainActor in
            defer { requesting = false }
            let status = AVCaptureDevice.authorizationStatus(for: .video)
            var allowed = status == .authorized
            if status == .notDetermined { allowed = await AVCaptureDevice.requestAccess(for: .video) }
            if allowed { mode = selected } else { permission = true }
        }
    }
}
