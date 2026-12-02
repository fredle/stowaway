import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Starts games on photos the player handed in: `stowaway://shared?batch=<id>`
/// from the share extension, a batch left waiting when the extension could not
/// switch apps, and photos chosen with the in-app picker.
@MainActor final class SharedPhotosCoordinator: ObservableObject {
    /// A batch that arrived during a game; the player decides whether to leave it.
    @Published var pendingBatch: SharedBatch?
    @Published private(set) var isImporting = false
    /// Shown in an alert when the photos could not be read.
    @Published var failed = false

    private let session: GameSession
    private var lastOpenedID: String?

    init(session: GameSession) {
        self.session = session
    }

    /// true when the URL was a shared-photos link (handled or not).
    @discardableResult
    func handle(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == SharedInbox.urlScheme else { return false }
        guard let id = SharedInbox.batchID(in: url), let batch = SharedPhotos.batch(id: id) else {
            // An old link whose batch was cleaned up: nothing to play.
            if SharedInbox.batchID(in: url) != lastOpenedID { failed = true }
            return true
        }
        offer(batch)
        return true
    }

    /// When the app comes to the front: a share whose app switch did not happen.
    func checkPending() {
        SharedPhotos.cleanUp(keeping: session.sharedBatch?.id)
        guard let batch = SharedPhotos.newestPending(), batch.id != lastOpenedID else { return }
        offer(batch)
    }

    func confirmLeave(_ batch: SharedBatch) {
        pendingBatch = nil
        session.quit()
        start(batch)
    }

    func cancelLeave() {
        if let batch = pendingBatch { SharedPhotos.markUsed(batch) }
        pendingBatch = nil
    }

    /// Photos from the in-app picker: copied into a batch like a share.
    func importPicked(_ results: [PHPickerResult]) {
        guard !results.isEmpty, !isImporting else { return }
        guard let root = SharedInbox.root(localFallback: true), let writer = SharedBatchWriter(root: root) else {
            failed = true
            return
        }
        isImporting = true
        let providers = Array(results.prefix(SharedInbox.maxPhotos)).map(\.itemProvider)
        Task {
            for provider in providers {
                _ = await Self.add(provider, to: writer)
            }
            let ok = writer.finish()
            isImporting = false
            if ok, let batch = SharedPhotos.batch(id: writer.id) {
                offer(batch)
            } else {
                failed = true
            }
        }
    }

    private func offer(_ batch: SharedBatch) {
        // Each share or pick is a new batch; the same one arrives twice when
        // both the link and the foreground check see it.
        guard batch.id != lastOpenedID else { return }
        switch session.phase {
        case .preparing, .playing, .roundOver:
            pendingBatch = batch
        case .idle, .finished, .failed:
            start(batch)
        }
    }

    private func start(_ batch: SharedBatch) {
        lastOpenedID = batch.id
        Task { await session.startShared(batch) }
    }

    private static func add(_ provider: NSItemProvider, to writer: SharedBatchWriter) async -> Bool {
        await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            _ = provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { url, _ in
                // The file is deleted when this handler returns, so read it here.
                guard let url else { cont.resume(returning: false); return }
                cont.resume(returning: writer.add(fileAt: url))
            }
        }
    }
}

/// The system photo picker (no library permission needed), up to 10 photos.
@MainActor
struct SharedPhotoPicker: UIViewControllerRepresentable {
    let onPick: ([PHPickerResult]) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = SharedInbox.maxPhotos
        config.selection = .ordered
        config.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    @MainActor
    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let onPick: ([PHPickerResult]) -> Void

        init(onPick: @escaping ([PHPickerResult]) -> Void) {
            self.onPick = onPick
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            onPick(results)
        }
    }
}

#if DEBUG
extension SharedPhotosCoordinator {
    /// `-sharedBatch N`: a batch made from the first N bundled sample photos,
    /// opened through its `stowaway://shared` link as if it came from the share sheet.
    func debugSimulateShare(count: Int) async {
        guard let root = SharedInbox.root(localFallback: true), let writer = SharedBatchWriter(root: root) else { return }
        let n = max(1, min(count, SharedInbox.maxPhotos))
        for id in SamplePhotos.allIDs.prefix(n) {
            guard let url = Bundle.main.url(forResource: id, withExtension: "jpg", subdirectory: "SamplePhotos")
                ?? Bundle.main.url(forResource: id, withExtension: "jpg") else { continue }
            writer.add(fileAt: url)
        }
        guard writer.finish(), let link = SharedInbox.url(forBatch: writer.id) else { return }
        handle(link)
    }
}
#endif
