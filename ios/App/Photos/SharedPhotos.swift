import UIKit

/// A batch of photos handed in from the share sheet or the in-app picker
/// (see `SharedInbox`). Shared refs reuse `PhotoRef`, with the file's path as
/// identifier; nothing here touches PhotoKit, so no permission is needed.
struct SharedBatch: Equatable {
    let id: String
    let folder: URL
    let photos: [URL]
    let created: Date

    var refs: [PhotoRef] { photos.map { PhotoRef(localIdentifier: $0.path) } }
}

enum SharedPhotos {
    /// The batch with this id, if it is complete and still on disk.
    static func batch(id: String) -> SharedBatch? {
        guard SharedInbox.isValidID(id), let root = SharedInbox.root(localFallback: true) else { return nil }
        return read(folder: root.appendingPathComponent(id, isDirectory: true))
    }

    /// The newest complete batch that has not been played yet and is less than
    /// a day old: a share whose app switch did not happen.
    static func newestPending() -> SharedBatch? {
        let fm = FileManager.default
        guard let root = SharedInbox.root(localFallback: true),
              let folders = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return nil }
        let now = Date()
        return folders
            .filter { !fm.fileExists(atPath: $0.appendingPathComponent(SharedInbox.usedName).path) }
            .compactMap(read(folder:))
            .filter { now.timeIntervalSince($0.created) < SharedInbox.pendingLifetime }
            .max { $0.created < $1.created }
    }

    /// Marks a batch as played, so it is not offered again on the next launch.
    static func markUsed(_ batch: SharedBatch) {
        FileManager.default.createFile(atPath: batch.folder.appendingPathComponent(SharedInbox.usedName).path,
                                       contents: Data())
    }

    /// Deletes played batches (except `keeping`, which may still be replayed),
    /// anything past its keep time, and half-written folders older than an hour.
    static func cleanUp(keeping: String?) {
        let fm = FileManager.default
        guard let root = SharedInbox.root(localFallback: true),
              let folders = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey]) else { return }
        let now = Date()
        for folder in folders where folder.lastPathComponent != keeping {
            let created = (try? folder.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            let age = now.timeIntervalSince(created)
            let complete = fm.fileExists(atPath: folder.appendingPathComponent(SharedInbox.manifestName).path)
            let used = fm.fileExists(atPath: folder.appendingPathComponent(SharedInbox.usedName).path)
            if used || age > SharedInbox.keepLifetime || (!complete && age > 3600) {
                try? fm.removeItem(at: folder)
            }
        }
    }

    private static func read(folder: URL) -> SharedBatch? {
        let fm = FileManager.default
        guard SharedInbox.isValidID(folder.lastPathComponent),
              let data = fm.contents(atPath: folder.appendingPathComponent(SharedInbox.manifestName).path),
              let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return nil }
        let photos = files
            .filter { $0.pathExtension.lowercased() == "jpg" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !photos.isEmpty else { return nil }
        let created = (manifest["created"] as? Double).map { Date(timeIntervalSince1970: $0) } ?? .distantPast
        return SharedBatch(id: folder.lastPathComponent, folder: folder,
                           photos: Array(photos.prefix(SharedInbox.maxPhotos)), created: created)
    }

    /// The photo as an image, longest side at most `GameRules.maxSide`. nil if missing.
    static func load(_ ref: PhotoRef) async -> UIImage? {
        let path = ref.localIdentifier
        return await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let image = UIImage(contentsOfFile: path) else { return nil }
            let longest = max(image.size.width, image.size.height) * image.scale
            guard longest > CGFloat(GameRules.maxSide) else { return image }
            let k = CGFloat(GameRules.maxSide) / longest
            let size = CGSize(width: (image.size.width * image.scale * k).rounded(),
                              height: (image.size.height * image.scale * k).rounded())
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return UIGraphicsImageRenderer(size: size, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
        }.value
    }
}
