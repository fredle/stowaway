import SwiftUI
import UIKit

/// One challenge the player created, saved on the phone.
struct ShareEntry: Codable, Identifiable, Equatable {
    let id: String
    let url: String
    let ownerToken: String
    let species: String
    let createdAt: Date
    let expiresAt: Date
    let hasThumbnail: Bool
}

/// What the server last told us about a challenge's results.
struct ShareDetail: Equatable {
    var results: [ShareDetailResult] = []
    var reported = false
    var loaded = false
    var failed = false
}

struct ShareDetailResult: Equatable {
    let name: String
    let found: Bool
    let seconds: Double
}

/// The sender's challenges, persisted as JSON in Application Support with a
/// small thumbnail file per challenge.
@MainActor final class ShareBook: ObservableObject {
    @Published private(set) var entries: [ShareEntry] = []
    @Published private(set) var details: [String: ShareDetail] = [:]

    private var thumbnails: [String: UIImage] = [:]

    private static var directory: URL? {
        guard let base = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                      appropriateFor: nil, create: true) else { return nil }
        let dir = base.appendingPathComponent("StowawayShare", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var bookURL: URL? { ShareBook.directory?.appendingPathComponent("book.json") }

    private func thumbURL(_ id: String) -> URL? {
        ShareBook.directory?.appendingPathComponent("thumb-\(id).jpg")
    }

    init() {
        load()
    }

    // MARK: Persistence

    private func load() {
        guard let url = bookURL, let data = try? Data(contentsOf: url) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let stored = try? decoder.decode([ShareEntry].self, from: data) else { return }
        let now = Date()
        entries = stored.filter { $0.expiresAt > now }
        for expired in stored where expired.expiresAt <= now {
            removeThumbnail(expired.id)
        }
        if entries.count != stored.count { save() }
    }

    private func save() {
        guard let url = bookURL else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        if let data = try? encoder.encode(entries) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private func removeThumbnail(_ id: String) {
        thumbnails[id] = nil
        if let url = thumbURL(id) { try? FileManager.default.removeItem(at: url) }
    }

    // MARK: Changes

    @discardableResult
    func add(created: ShareCreated, species: String, thumbnail: Data?) -> ShareEntry {
        let now = Date()
        var hasThumb = false
        if let thumbnail = thumbnail, let url = thumbURL(created.id) {
            hasThumb = (try? thumbnail.write(to: url, options: .atomic)) != nil
        }
        let entry = ShareEntry(id: created.id, url: created.url, ownerToken: created.ownerToken,
                               species: species, createdAt: now,
                               expiresAt: ShareClient.parseDate(created.expiresAt) ?? now.addingTimeInterval(30 * 86400),
                               hasThumbnail: hasThumb)
        entries.removeAll { $0.id == entry.id }
        entries.insert(entry, at: 0)
        save()
        return entry
    }

    func thumbnail(for entry: ShareEntry) -> UIImage? {
        if let cached = thumbnails[entry.id] { return cached }
        guard entry.hasThumbnail, let url = thumbURL(entry.id), let image = UIImage(contentsOfFile: url.path) else { return nil }
        thumbnails[entry.id] = image
        return image
    }

    private func remove(id: String) {
        entries.removeAll { $0.id == id }
        details[id] = nil
        removeThumbnail(id)
        save()
    }

    // MARK: Server

    /// Reads one challenge's results. A 404/410 means it is gone: drop it.
    func refresh(_ entry: ShareEntry) async {
        do {
            let remote = try await ShareClient.fetchResults(id: entry.id, token: entry.ownerToken)
            var detail = ShareDetail()
            detail.results = remote.results.map {
                ShareDetailResult(name: $0.name ?? "", found: $0.found, seconds: $0.seconds ?? 0)
            }
            detail.reported = remote.reported ?? false
            detail.loaded = true
            details[entry.id] = detail
        } catch {
            let failure = ShareError.from(error)
            if failure == .notFound || failure == .expired {
                remove(id: entry.id)
            } else {
                var detail = details[entry.id] ?? ShareDetail()
                detail.failed = true
                details[entry.id] = detail
            }
        }
    }

    func refreshAll() async {
        let now = Date()
        for expired in entries where expired.expiresAt <= now { remove(id: expired.id) }
        for entry in entries {
            await refresh(entry)
        }
    }

    /// Deletes on the server, then locally. A 404 also removes locally.
    func delete(_ entry: ShareEntry) async throws {
        do {
            try await ShareClient.delete(id: entry.id, token: entry.ownerToken)
        } catch {
            let failure = ShareError.from(error)
            guard failure == .notFound || failure == .expired else { throw failure }
        }
        remove(id: entry.id)
    }
}
