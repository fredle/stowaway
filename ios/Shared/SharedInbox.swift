import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// Photos handed to Stowaway from outside the library: the share extension
/// (Photos > Share > Stowaway) and the in-app "Choose photos" picker.
/// Compiled into both the app and the extension.
///
/// Each hand-over is a batch folder `SharedPhotos/<id>/` in the App Group
/// container: `01.jpg ... NN.jpg` (downscaled, orientation applied, no EXIF or
/// location), then `batch.json` written last, so a half-written batch is never
/// picked up. The app writes `used` into a batch once it has played it.
enum SharedInbox {
    static let appGroup = "group.org.highbough.stowaway"
    static let urlScheme = "stowaway"
    static let urlHost = "shared"
    static let maxPhotos = 10
    static let maxPixel = 2048

    static let manifestName = "batch.json"
    static let usedName = "used"
    /// A batch not opened within this time is no longer offered.
    static let pendingLifetime: TimeInterval = 24 * 3600
    /// Anything older than this is deleted.
    static let keepLifetime: TimeInterval = 3 * 24 * 3600

    /// `SharedPhotos/` in the App Group container. With `localFallback` (the app
    /// only), the caches folder stands in when the group container is missing,
    /// as in an unsigned simulator build; the picker still works then.
    static func root(localFallback: Bool) -> URL? {
        let fm = FileManager.default
        var base = fm.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
        if base == nil, localFallback {
            base = fm.urls(for: .cachesDirectory, in: .userDomainMask).first
        }
        guard let base else { return nil }
        let root = base.appendingPathComponent("SharedPhotos", isDirectory: true)
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    /// `stowaway://shared?batch=<id>`
    static func url(forBatch id: String) -> URL? {
        var parts = URLComponents()
        parts.scheme = urlScheme
        parts.host = urlHost
        parts.queryItems = [URLQueryItem(name: "batch", value: id)]
        return parts.url
    }

    /// The batch id in a `stowaway://shared?batch=<id>` link, nil for anything else.
    static func batchID(in url: URL) -> String? {
        guard url.scheme?.lowercased() == urlScheme, url.host?.lowercased() == urlHost,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let id = parts.queryItems?.first(where: { $0.name == "batch" })?.value,
              isValidID(id) else { return nil }
        return id
    }

    /// Batch ids are lower-case UUIDs; anything else (a path, "..") is refused.
    static func isValidID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 64 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }

    static func newID() -> String { UUID().uuidString.lowercased() }
}

/// Writes one batch: add photos, then `finish()`. Callers add one photo at a
/// time (each from a loader callback, awaited before the next), so it is never
/// used from two threads at once.
final class SharedBatchWriter: @unchecked Sendable {
    let id: String
    let folder: URL
    private(set) var count = 0

    init?(root: URL) {
        id = SharedInbox.newID()
        folder = root.appendingPathComponent(id, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            return nil
        }
    }

    var isFull: Bool { count >= SharedInbox.maxPhotos }

    @discardableResult
    func add(fileAt url: URL) -> Bool {
        guard !isFull, let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
        return add(source: source)
    }

    @discardableResult
    func add(data: Data) -> Bool {
        guard !isFull, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return add(source: source)
    }

    @discardableResult
    func add(image: UIImage) -> Bool {
        guard let data = image.jpegData(compressionQuality: 0.95) else { return false }
        return add(data: data)
    }

    /// Downscales with ImageIO (never decodes the full-size photo), applies the
    /// orientation and writes a JPEG with no metadata: EXIF and GPS are dropped.
    private func add(source: CGImageSource) -> Bool {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: SharedInbox.maxPixel,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              image.width >= 16, image.height >= 16 else { return false }
        let out = folder.appendingPathComponent(String(format: "%02d.jpg", count + 1))
        guard let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            return false
        }
        let props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.88]
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            try? FileManager.default.removeItem(at: out)
            return false
        }
        count += 1
        return true
    }

    /// Writes the manifest that makes the batch visible. false (and the folder
    /// removed) when no photo could be read.
    func finish() -> Bool {
        guard count > 0 else {
            discard()
            return false
        }
        let manifest: [String: Any] = ["created": Date().timeIntervalSince1970, "count": count]
        guard let data = try? JSONSerialization.data(withJSONObject: manifest) else {
            discard()
            return false
        }
        do {
            try data.write(to: folder.appendingPathComponent(SharedInbox.manifestName), options: .atomic)
            return true
        } catch {
            discard()
            return false
        }
    }

    func discard() {
        try? FileManager.default.removeItem(at: folder)
    }
}
