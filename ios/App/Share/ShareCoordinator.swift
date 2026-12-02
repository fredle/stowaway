import SwiftUI
import UIKit

/// Opens challenge links: fetches the challenge, builds the round and hands it
/// to the game session through its own entry point (never the normal start).
@MainActor final class ShareCoordinator: ObservableObject {
    @Published private(set) var isLoading = false
    /// Set when a link needs a decision because a game is in progress.
    @Published var pendingID: String?
    /// Plain-language problem to show in an alert.
    @Published var problemMessage: String?

    private let session: GameSession
    private var lastID: String?
    private var lastAt = Date.distantPast

    init(session: GameSession) {
        self.session = session
    }

    /// Called for both .onOpenURL and the browsing-web user activity; duplicates are dropped.
    func handle(_ url: URL) {
        guard ShareClient.isChallengeURL(url) else { return }
        guard let id = ShareClient.challengeID(in: url) else {
            problemMessage = ShareError.invalid.userMessage
            return
        }
        let now = Date()
        if id == lastID, now.timeIntervalSince(lastAt) < 5 { return }
        lastID = id
        lastAt = now
        guard !isLoading else { return }

        switch session.phase {
        case .preparing, .playing, .roundOver:
            pendingID = id
        case .idle, .finished, .failed:
            open(id: id)
        }
    }

    func confirmLeave(id: String) {
        pendingID = nil
        session.quit()
        open(id: id)
    }

    func cancelLeave() {
        pendingID = nil
    }

    private func open(id: String) {
        guard !isLoading else { return }
        isLoading = true
        Task {
            do {
                let remote = try await ShareClient.fetchChallenge(id: id)
                guard let species = Species.all.first(where: { $0.id == remote.species }),
                      remote.radius > 0 else { throw ShareError.invalid }
                let data = try await ShareClient.downloadImage(from: remote.imageUrl)
                guard let image = UIImage(data: data, scale: 1),
                      image.size.width >= 1, image.size.height >= 1 else { throw ShareError.invalid }
                let width = Int(image.size.width)
                let height = Int(image.size.height)
                let sx = remote.width > 0 ? Double(width) / remote.width : 1
                let sy = remote.height > 0 ? Double(height) / remote.height : 1
                let target = HiddenTarget(x: remote.x * sx, y: remote.y * sy,
                                          radius: remote.radius * sx,
                                          size: Int((remote.radius / 0.6).rounded()),
                                          species: species, behind: true)
                let round = PreparedRound(image: image, pixelWidth: width, pixelHeight: height, target: target)
                let context = ShareChallengeContext(id: remote.id,
                                                    senderName: ShareClient.cleanName(remote.senderName ?? ""),
                                                    senderSeconds: remote.senderSeconds)
                session.startChallenge(round: round, context: context)
                ShareClient.markChallengeSeen()
            } catch {
                problemMessage = ShareError.from(error).userMessage
            }
            isLoading = false
        }
    }
}
