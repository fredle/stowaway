import Photos
import UIKit
import Vision

/// What the UI shows about the index.
struct ThemeIndexSnapshot: Sendable {
    var scanned = 0
    var total = 0
    /// Matching photos per label theme (PhotoTheme.rawValue).
    var counts: [String: Int] = [:]
    var scanning = false
}

/// On-device index of which label themes each photo matches. Holds only theme
/// ids per photo identifier (no images, no labels), in a file in Application
/// Support that is excluded from backups. Scans newest photos first at utility
/// priority, a few at a time, saving as it goes so it resumes after relaunch.
actor PhotoIndex {
    static let shared = PhotoIndex()

    /// New photos scanned in one app session; the rest resumes next launch.
    static let sessionCap = 1500
    static let batchSize = 3
    static let saveEvery = 50
    static let thumbSide: CGFloat = 299

    private struct Entry: Codable {
        var t: [String]
        var d: Date
    }

    private struct Stored: Codable {
        var version: Int
        var signature: String
        var entries: [String: Entry]
    }

    private var entries: [String: Entry] = [:]
    private var counts: [String: Int] = [:]
    private var loaded = false
    private var total = 0
    private var enabled = false
    private var paused = false
    private var sessionDone = false
    private var sessionScanned = 0
    private var unsaved = 0
    private var runID = 0
    private var scanTask: Task<Void, Never>?
    private var observer: (@Sendable (ThemeIndexSnapshot) -> Void)?

    // MARK: - Control

    func setObserver(_ observer: @escaping @Sendable (ThemeIndexSnapshot) -> Void) {
        self.observer = observer
        loadIfNeeded()
        publish()
    }

    /// Loads the file and reads the library size so counts show before scanning starts.
    func prepare() {
        loadIfNeeded()
        total = Self.libraryCount()
        publish()
    }

    /// `enabled`: photo access is granted. `paused`: a game is being played.
    func configure(enabled: Bool, paused: Bool) {
        self.enabled = enabled
        self.paused = paused
        reconcile()
    }

    func identifiers(for theme: PhotoTheme) -> [String] {
        let raw = theme.rawValue
        return entries.compactMap { $0.value.t.contains(raw) ? $0.key : nil }
    }

    /// Drops entries for photos that are gone.
    func forget(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        for id in ids { remove(id) }
        save()
        publish()
    }

    func snapshot() -> ThemeIndexSnapshot {
        ThemeIndexSnapshot(scanned: min(entries.count, max(total, entries.count)), total: max(total, entries.count),
                           counts: counts, scanning: scanTask != nil)
    }

    private func reconcile() {
        if enabled && !paused {
            guard scanTask == nil, !sessionDone else { return }
            runID += 1
            let id = runID
            scanTask = Task(priority: .utility) { await self.run(id: id) }
        } else if let task = scanTask {
            task.cancel()
            scanTask = nil
            runID += 1
            save()
            publish()
        }
    }

    // MARK: - Scanning

    private func run(id: Int) async {
        loadIfNeeded()
        let ids = Self.fetchIdentifiers()
        guard id == runID else { return }
        total = ids.count
        if !ids.isEmpty {
            let known = Set(ids)
            let stale = entries.keys.filter { !known.contains($0) }
            for key in stale { remove(key) }
            if !stale.isEmpty { unsaved += 1 }
        }
        publish()

        let pending = ids.filter { entries[$0] == nil }
        var next = 0
        while next < pending.count, sessionScanned < Self.sessionCap {
            guard id == runID, enabled, !paused, !Task.isCancelled else { save(); return }
            let end = min(next + Self.batchSize, pending.count)
            let batch = Array(pending[next..<end])
            next = end

            let results = await withTaskGroup(of: (String, [String]).self) { group -> [(String, [String])] in
                for assetID in batch {
                    group.addTask(priority: .utility) { (assetID, await PhotoIndex.classify(assetID)) }
                }
                var out: [(String, [String])] = []
                for await item in group { out.append(item) }
                return out
            }
            guard id == runID else { save(); return }
            for (assetID, themes) in results where entries[assetID] == nil {
                add(assetID, themes: themes)
                sessionScanned += 1
                unsaved += 1
            }
            if unsaved >= Self.saveEvery { save() }
            publish()
        }
        save()
        if id == runID {
            sessionDone = true
            scanTask = nil
            publish()
        }
    }

    /// Theme ids for one photo; empty when it matches none or its thumbnail
    /// is not on the device (iCloud-only photos are not downloaded).
    private static func classify(_ assetID: String) async -> [String] {
        guard let thumb = await PhotoScorer.thumbnail(assetID, side: thumbSide), let cg = thumb.cgImage else { return [] }
        return ThemeLabels.themes(for: PhotoScorer.classify(cg)).map { $0.rawValue }
    }

    private static func baseOptions() -> PHFetchOptions {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(
            format: "(mediaSubtypes & %d) == 0",
            PHAssetMediaSubtype.photoScreenshot.rawValue
        )
        return options
    }

    private static func libraryCount() -> Int {
        PHAsset.fetchAssets(with: .image, options: baseOptions()).count
    }

    /// Still photos without screenshots, newest first.
    private static func fetchIdentifiers() -> [String] {
        let options = baseOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let result = PHAsset.fetchAssets(with: .image, options: options)
        var ids: [String] = []
        ids.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in ids.append(asset.localIdentifier) }
        return ids
    }

    // MARK: - Entries and counts

    private func add(_ id: String, themes: [String]) {
        remove(id)
        entries[id] = Entry(t: themes, d: Date())
        for theme in themes { counts[theme, default: 0] += 1 }
    }

    private func remove(_ id: String) {
        guard let old = entries.removeValue(forKey: id) else { return }
        for theme in old.t { counts[theme, default: 1] -= 1 }
    }

    private func publish() {
        observer?(snapshot())
    }

    // MARK: - File

    private static var fileURL: URL? {
        guard let dir = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                     appropriateFor: nil, create: true) else { return nil }
        return dir.appendingPathComponent("StowawayThemeIndex.json")
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let url = Self.fileURL, let data = try? Data(contentsOf: url),
              let stored = try? JSONDecoder().decode(Stored.self, from: data),
              stored.version == 1, stored.signature == ThemeLabels.resolved.signature else { return }
        entries = stored.entries
        counts = [:]
        for entry in entries.values {
            for theme in entry.t { counts[theme, default: 0] += 1 }
        }
    }

    private func save() {
        unsaved = 0
        guard loaded, var url = Self.fileURL else { return }
        let stored = Stored(version: 1, signature: ThemeLabels.resolved.signature, entries: entries)
        guard let data = try? JSONEncoder().encode(stored) else { return }
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try url.setResourceValues(values)
        } catch {
            #if DEBUG
            print("THEME index save failed: \(error)")
            #endif
        }
    }
}
