import SwiftUI
import UIKit

@MainActor
final class ScanOffer: NSObject, ObservableObject, NSUserActivityDelegate {
    @Published private(set) var message = ""
    @Published private(set) var active = false
    @Published private(set) var progress: Double?
    private var activity: NSUserActivity?
    private var channel: ScanChannel?
    private var pdf: Data?
    private var job: Task<Void, Never>?

    func offer(_ batch: CameraBatch) {
        guard !active else { return }
        active = true
        message = "Preparing scan…"
        job = Task {
            do {
                let worker = Task.detached(priority: .userInitiated) { try batch.makePDF() }
                let data = try await withTaskCancellationHandler(operation: {
                    try await worker.value
                }, onCancel: { worker.cancel() })
                try Task.checkCancellation()
                let descriptor = try ScanDescriptor(pdf: data)
                let activity = NSUserActivity(activityType: ScanDescriptor.activityType)
                activity.title = "Extract scanned pages in Textractor Pro"
                activity.isEligibleForHandoff = true
                activity.isEligibleForSearch = false
                activity.isEligibleForPublicIndexing = false
                activity.supportsContinuationStreams = true
                activity.userInfo = descriptor.info
                activity.requiredUserInfoKeys = ["size", "digest"]
                activity.delegate = self
                self.activity = activity
                pdf = data
                activity.becomeCurrent()
                message = "Click the Textractor Pro Handoff icon in the Mac Dock. Keep this screen open."
                try await Task.sleep(nanoseconds: 120_000_000_000)
                if channel == nil { stop(ScanError.timedOut.localizedDescription) }
            } catch is CancellationError { }
            catch { if !Task.isCancelled { stop(error.localizedDescription) } }
        }
    }

    nonisolated func userActivity(_ userActivity: NSUserActivity, didReceive inputStream: InputStream,
                                  outputStream: OutputStream) {
        Task { @MainActor [weak self] in
            guard let self, self.activity === userActivity, self.channel == nil,
                  let data = self.pdf, let descriptor = try? ScanDescriptor(info: userActivity.userInfo) else {
                inputStream.close()
                outputStream.close()
                return
            }
            let channel = ScanChannel(input: inputStream, output: outputStream, descriptor: descriptor, sending: data)
            self.channel = channel
            self.message = "Sending pages to Mac…"
            self.progress = 0
            channel.progress = { [weak self] value in self?.progress = value }
            channel.start { [weak self, weak channel] result in
                guard let self, let channel, self.channel === channel else { return }
                switch result {
                case .success: self.stop("Mac received the scan. Check Textractor on your Mac for the OCR result.")
                case .failure(let error): self.stop(error.localizedDescription)
                }
            }
        }
    }

    func stop(_ status: String = "") {
        job?.cancel()
        job = nil
        activity?.invalidate()
        activity = nil
        let current = channel
        channel = nil
        current?.cancel()
        pdf = nil
        active = false
        progress = nil
        message = status
    }
}

@MainActor
struct CameraReview: View {
    let batch: CameraBatch
    @EnvironmentObject private var store: ConversationStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @StateObject private var offer = ScanOffer()
    @State private var page = 0
    @State private var imported = 0
    @State private var importing = false
    @State private var importError: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                TabView(selection: $page) {
                    ForEach(batch.pages.indices, id: \.self) { index in
                        CameraPreview(data: batch.pages[index], index: index).tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(minHeight: 140)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if !offer.message.isEmpty { Text(offer.message).font(.callout).accessibilityAddTraits(.updatesFrequently) }
                        if let value = offer.progress { ProgressView(value: value) }
                        if offer.active {
                            Button("Stop Handoff", role: .cancel) { offer.stop() }
                        } else {
                            Button { offer.offer(batch) } label: {
                                Label("Continue on Mac", systemImage: "laptopcomputer").frame(maxWidth: .infinity)
                            }.buttonStyle(.borderedProminent).accessibilityIdentifier("mobile.camera.handoff")
                            Text("Use the same Apple Account with Handoff, Bluetooth and Wi-Fi on. Only these pages are sent. Your Mac extracts the text and copies it to the clipboard.")
                                .font(.footnote).foregroundStyle(.secondary)
                            if let importError { Text(importError).foregroundStyle(.orange) }
                            if importing {
                                ProgressView("Importing \(imported + 1) of \(batch.pages.count)…")
                            } else if store.loadFailed || batch.pages.count - imported > 50 - store.archive.sources.count {
                                Text("There isn’t space in this packet. You can still send the scan to your Mac.").font(.footnote)
                            } else {
                                Button(imported == 0 ? "Import into this packet" : "Resume import") { importPages() }
                                    .accessibilityIdentifier("mobile.camera.import")
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).disabled(importing)
                }.frame(maxHeight: 245)
            }
            .padding()
            .navigationTitle("Page \(page + 1) of \(batch.pages.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.disabled(importing) } }
        }
        .interactiveDismissDisabled(importing)
        .onDisappear { offer.stop() }
        .onChange(of: scene) { _, phase in
            if phase == .background && offer.active { offer.stop("Handoff stopped. Tap Continue on Mac to retry.") }
        }
    }

    private func importPages() {
        guard !importing else { return }
        importing = true
        importError = nil
        Task { @MainActor in
            defer { importing = false }
            do {
                while imported < batch.pages.count {
                    try await store.importImage(batch.pages[imported], name: "Camera page \(imported + 1).jpg")
                    imported += 1
                }
                dismiss()
            } catch { importError = "\(imported) imported. \(error.localizedDescription)" }
        }
    }
}

private struct CameraPreview: View {
    let data: Data
    let index: Int
    @State private var preview: CGImage?

    var body: some View {
        Group {
            if let preview {
                Image(preview, scale: 1, label: Text("Scanned page \(index + 1)"))
                    .resizable().scaledToFit()
            } else { ProgressView("Loading page…") }
        }
        .task {
            let image = await Task.detached(priority: .userInitiated) { [data] in
                ConversationStore.thumbnail(data: data, maximum: 960)
            }.value
            if !Task.isCancelled { preview = image }
        }
        .onDisappear { preview = nil }
    }
}
