import SwiftUI
import UIKit

enum GameFailure: Equatable { case noAccess, noPhotos }

enum GamePhase: Equatable {
    case idle
    case preparing
    case playing
    case roundOver(found: Bool)
    case finished
    case failed(GameFailure)
}

@MainActor final class GameSession: ObservableObject {
    @Published private(set) var phase: GamePhase = .idle
    @Published private(set) var round: PreparedRound?
    @Published private(set) var roundIndex: Int = 0
    @Published private(set) var roundCount: Int = GameRules.photosPerGame
    @Published private(set) var timeLeft: Double = GameRules.roundSeconds
    @Published private(set) var score: Int = 0
    @Published private(set) var lastPoints: Int = 0
    @Published private(set) var results: [RoundResult] = []
    @Published private(set) var finishedRounds: [PreparedRound] = []
    @Published private(set) var hintCentre: CGPoint?
    /// Wrong taps in the whole game; increments on every miss.
    @Published private(set) var missCount: Int = 0
    /// Non-nil while playing a friend's challenge link (a one-round game that
    /// does not touch best score or streak).
    @Published private(set) var challenge: ShareChallengeContext?

    private let library: PhotoLibrary
    private let store: GameStore

    /// Bumped by start() and quit(); work from an older game checks it and stops.
    private var generation = 0
    private var refs: [PhotoRef] = []
    private var cursor = 0
    private var roundsBuilt = 0
    private var hintUsed = false
    private var pendingTask: Task<PreparedRound?, Never>?
    private var timerTask: Task<Void, Never>?
    private var lastTick: TimeInterval = 0

    init(library: PhotoLibrary, store: GameStore) {
        self.library = library
        self.store = store
        NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.lastTick = ProcessInfo.processInfo.systemUptime
            }
        }
    }

    // MARK: - Public API

    func start() async {
        generation += 1
        let gen = generation
        cancelTasks()
        resetState()
        phase = .preparing

        if library.access == .unknown {
            await library.requestAccess()
            guard gen == generation else { return }
        }
        guard library.access == .granted || library.access == .limited else {
            phase = .failed(.noAccess)
            return
        }

        let picked = await library.pickRandom(count: GameRules.photosPerGame + 4)
        guard gen == generation else { return }
        guard !picked.isEmpty else {
            phase = .failed(.noPhotos)
            return
        }
        refs = picked
        roundCount = min(GameRules.photosPerGame, picked.count)
        await advance(gen: gen)
    }

    @discardableResult
    func tap(at point: CGPoint, minRadius: Double) -> Bool {
        guard phase == .playing, let round else { return false }
        let target = round.target
        let dx = Double(point.x) - target.x
        let dy = Double(point.y) - target.y
        let distance = (dx * dx + dy * dy).squareRoot()
        let radius = max(target.radius, minRadius)
        if distance <= radius {
            let left = max(timeLeft, 0)
            let seconds = min(max(GameRules.roundSeconds - left, 0), GameRules.roundSeconds)
            let points = GameRules.basePoints + GameRules.pointsPerSecondLeft * Int(left)
            endRound(found: true, seconds: seconds, points: points)
            return true
        }
        missCount += 1
        timeLeft -= GameRules.missPenalty
        if timeLeft <= 0 { timeOut() }
        return false
    }

    func useHint() {
        guard phase == .playing, !hintUsed, let round else { return }
        hintUsed = true
        timeLeft -= GameRules.hintPenalty
        if timeLeft <= 0 {
            timeOut()
            return
        }
        let width = Double(round.pixelWidth)
        let height = Double(round.pixelHeight)
        let ringRadius = GameRules.hintRadiusFraction * width
        let distance = Double.random(in: (0.25 * ringRadius)...(0.7 * ringRadius))
        let angle = Double.random(in: 0..<(2 * Double.pi))
        let cx = min(max(round.target.x + distance * cos(angle), 0), width)
        let cy = min(max(round.target.y + distance * sin(angle), 0), height)
        hintCentre = CGPoint(x: cx, y: cy)
    }

    /// Plays one prepared round from a challenge link. A separate path from
    /// `start()`: no photo access, no library, nothing recorded except the
    /// found species. Any game in progress is abandoned.
    func startChallenge(round built: PreparedRound, context: ShareChallengeContext) {
        generation += 1
        cancelTasks()
        resetState()
        challenge = context
        roundCount = 1
        roundsBuilt = 1
        round = built
        roundIndex = 0
        timeLeft = GameRules.roundSeconds
        phase = .playing
        startTimer(gen: generation)
    }

    func next() async {
        if challenge != nil {
            quit()
            return
        }
        guard case .roundOver = phase else { return }
        let gen = generation
        if roundIndex + 1 >= roundCount {
            finishGame()
            return
        }
        await advance(gen: gen)
    }

    func quit() {
        generation += 1
        cancelTasks()
        resetState()
        phase = .idle
    }

    // MARK: - Rounds

    private func resetState() {
        refs = []
        cursor = 0
        roundsBuilt = 0
        hintUsed = false
        round = nil
        roundIndex = 0
        roundCount = GameRules.photosPerGame
        timeLeft = GameRules.roundSeconds
        score = 0
        lastPoints = 0
        results = []
        finishedRounds = []
        hintCentre = nil
        missCount = 0
        challenge = nil
    }

    private func cancelTasks() {
        pendingTask?.cancel()
        pendingTask = nil
        timerTask?.cancel()
        timerTask = nil
    }

    /// Builds the next round from the remaining photos, skipping ones that fail.
    private func makeBuildTask(gen: Int) -> Task<PreparedRound?, Never> {
        Task { @MainActor [weak self] () -> PreparedRound? in
            while let self, !Task.isCancelled, self.generation == gen, self.cursor < self.refs.count {
                let ref = self.refs[self.cursor]
                self.cursor += 1
                guard let image = await self.library.load(ref) else { continue }
                if Task.isCancelled || self.generation != gen { return nil }
                if let built = await RoundBuilder.build(from: image) {
                    return built
                }
            }
            if let self, self.generation == gen, self.roundsBuilt > 0 {
                // Out of usable photos: the game is shorter than planned.
                self.roundCount = min(self.roundCount, self.roundsBuilt)
            }
            return nil
        }
    }

    private func advance(gen: Int) async {
        phase = .preparing
        let task = pendingTask ?? makeBuildTask(gen: gen)
        pendingTask = nil
        let built = await task.value
        guard gen == generation else { return }

        guard let built else {
            if roundsBuilt == 0 {
                phase = .failed(.noPhotos)
            } else {
                roundCount = roundsBuilt
                finishGame()
            }
            return
        }

        roundsBuilt += 1
        round = built
        roundIndex = roundsBuilt - 1
        timeLeft = GameRules.roundSeconds
        hintCentre = nil
        hintUsed = false
        phase = .playing
        startTimer(gen: gen)

        if roundsBuilt < roundCount {
            pendingTask = makeBuildTask(gen: gen)
        }
    }

    private func endRound(found: Bool, seconds: Double, points: Int) {
        guard phase == .playing, let round else { return }
        timerTask?.cancel()
        timerTask = nil
        lastPoints = points
        score += points
        results.append(RoundResult(found: found, seconds: seconds, points: points, species: round.target.species))
        finishedRounds.append(round)
        if let challenge = challenge {
            // Challenge rounds count the species but not score or streak.
            if found { store.recordChallengeFound(round.target.species) }
            ShareClient.markChallengeSeen()
            let id = challenge.id
            let name = ShareClient.firstName
            Task {
                _ = try? await ShareClient.postResult(id: id, name: name, found: found, seconds: seconds)
            }
        }
        phase = .roundOver(found: found)
    }

    private func timeOut() {
        timeLeft = 0
        endRound(found: false, seconds: GameRules.roundSeconds, points: 0)
    }

    private func finishGame() {
        guard case .roundOver = phase else { return }
        store.record(results: results, score: score)
        phase = .finished
    }

    // MARK: - Timer

    private func startTimer(gen: Int) {
        timerTask?.cancel()
        lastTick = ProcessInfo.processInfo.systemUptime
        timerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 50_000_000)
                guard let self, !Task.isCancelled, self.generation == gen, self.phase == .playing else { return }
                self.tick()
            }
        }
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now - lastTick
        lastTick = now
        // Paused while the app is not active; the cap also swallows time spent suspended.
        guard UIApplication.shared.applicationState == .active else { return }
        timeLeft -= min(max(elapsed, 0), 0.5)
        if timeLeft <= 0 { timeOut() }
    }
}
