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
    /// The theme of the current game; nil for the normal mixed game and challenges.
    @Published private(set) var theme: PhotoTheme?
    /// The rules of the current game: the saved choice when it started, always
    /// Normal for a friend's challenge.
    @Published private(set) var difficulty: Difficulty = .normal
    /// Easy only: the area around the creature glows once the round is old enough.
    @Published private(set) var glowing = false
    /// The current game uses the bundled sample photos, not the player's library.
    @Published private(set) var isSample = false
    /// The current game uses photos the player handed in (share sheet or
    /// "Choose photos"): every one of them, in order, no photo access.
    @Published private(set) var isShared = false
    /// The batch of the current shared game, for Play again.
    private(set) var sharedBatch: SharedBatch?

    /// Length of a round in the current game, seconds.
    var roundSeconds: Double { difficulty.roundSeconds }

    private let library: PhotoLibrary
    private let store: GameStore

    /// Bumped by start() and quit(); work from an older game checks it and stops.
    private var generation = 0
    private var refs: [PhotoRef] = []
    private var cursor = 0
    private var roundsBuilt = 0
    private var hintUsed = false
    /// The current themed game came from the Today's hunt card.
    private var isDailyHunt = false
    /// When each built round's photo was taken (for the On this day year).
    private var roundDates: [UUID: Date] = [:]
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

    /// The normal mixed game. The one entry point for starting a game, so a
    /// daily limit can later gate it in one place.
    func start() async {
        await start(theme: nil)
    }

    /// A game from one theme's photos (nil = mixed). Themed Plays are gated
    /// by `ThemeAccess`; one free game is used up when round 1 is shown.
    func start(theme: PhotoTheme?, isDailyHunt: Bool = false) async {
        generation += 1
        let gen = generation
        cancelTasks()
        resetState()
        if let theme, ThemeAccess.access(for: theme, isDailyHunt: isDailyHunt) == .locked {
            phase = .idle
            return
        }
        self.theme = theme
        self.isDailyHunt = isDailyHunt
        difficulty = Difficulty.stored
        timeLeft = difficulty.roundSeconds
        roundCount = difficulty.photosPerGame
        phase = .preparing

        if library.access == .unknown {
            await library.requestAccess()
            guard gen == generation else { return }
        }
        guard library.access == .granted || library.access == .limited else {
            phase = .failed(.noAccess)
            return
        }

        let picked = await library.pickSmart(count: difficulty.photosPerGame + 4, theme: theme)
        guard gen == generation else { return }
        // A themed game needs at least 3 photos; fewer than a full game plays shorter.
        guard theme == nil ? !picked.isEmpty : picked.count >= 3 else {
            phase = .failed(.noPhotos)
            return
        }
        refs = picked
        roundCount = min(difficulty.photosPerGame, picked.count)
        await advance(gen: gen)
    }

    /// A game from the bundled sample photos: no photo access, no permission
    /// prompt, no theme. Same rules, rounds, scoring and records as `start()`.
    func startSamples() async {
        generation += 1
        let gen = generation
        cancelTasks()
        resetState()
        isSample = true
        difficulty = Difficulty.stored
        timeLeft = difficulty.roundSeconds
        roundCount = difficulty.photosPerGame
        phase = .preparing
        // A few spare photos in case one fails to build, as in a library game.
        refs = SamplePhotos.pick(count: difficulty.photosPerGame + 4, gameSize: difficulty.photosPerGame)
        guard !refs.isEmpty else {
            phase = .failed(.noPhotos)
            return
        }
        roundCount = min(difficulty.photosPerGame, refs.count)
        await advance(gen: gen)
    }

    /// A game on exactly the photos of one shared batch (1 to 10 rounds). Same
    /// rules and scoring; found creatures join the collection, but the score
    /// does not count for best, games or streak (the player chose the photos).
    func startShared(_ batch: SharedBatch) async {
        generation += 1
        let gen = generation
        cancelTasks()
        resetState()
        isShared = true
        sharedBatch = batch
        difficulty = Difficulty.stored
        timeLeft = difficulty.roundSeconds
        refs = batch.refs
        roundCount = refs.count
        phase = .preparing
        SharedPhotos.markUsed(batch)
        SharedPhotos.cleanUp(keeping: batch.id)
        guard !refs.isEmpty else {
            phase = .failed(.noPhotos)
            return
        }
        await advance(gen: gen)
    }

    /// The year a round's photo was taken, for On this day games only.
    func photoYear(for round: PreparedRound) -> String? {
        guard theme == .onThisDay, let date = roundDates[round.id] else { return nil }
        return date.formatted(.dateTime.year())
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
            let seconds = min(max(roundSeconds - left, 0), roundSeconds)
            let points = GameRules.basePoints + GameRules.pointsPerSecondLeft * Int(left)
            endRound(found: true, seconds: seconds, points: points)
            return true
        }
        missCount += 1
        timeLeft -= difficulty.missPenalty
        if timeLeft <= 0 { timeOut() }
        return false
    }

    func useHint() {
        guard difficulty.hasHintButton, phase == .playing, !hintUsed, let round else { return }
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
        difficulty = .normal   // the creature is baked into the shared picture
        roundCount = 1
        roundsBuilt = 1
        round = built
        roundIndex = 0
        timeLeft = difficulty.roundSeconds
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
        timeLeft = difficulty.roundSeconds
        score = 0
        lastPoints = 0
        results = []
        finishedRounds = []
        hintCentre = nil
        missCount = 0
        challenge = nil
        theme = nil
        difficulty = .normal
        glowing = false
        isDailyHunt = false
        isSample = false
        isShared = false
        sharedBatch = nil
        roundDates = [:]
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
                let loaded: UIImage?
                if self.isSample {
                    loaded = await SamplePhotos.load(ref)
                } else if self.isShared {
                    loaded = await SharedPhotos.load(ref)
                } else {
                    loaded = await self.library.load(ref)
                }
                guard let image = loaded else { continue }
                if Task.isCancelled || self.generation != gen { return nil }
                if let built = await RoundBuilder.build(from: image, difficulty: self.difficulty, festive: self.theme == .festive) {
                    if self.generation == gen, let date = ref.creationDate { self.roundDates[built.id] = date }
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
        timeLeft = difficulty.roundSeconds
        hintCentre = nil
        hintUsed = false
        glowing = false
        phase = .playing
        startTimer(gen: gen)
        // A themed game counts as used as soon as its first round is shown.
        if roundsBuilt == 1, let theme { ThemeAccess.consume(theme: theme, isDailyHunt: isDailyHunt) }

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
        endRound(found: false, seconds: roundSeconds, points: 0)
    }

    private func finishGame() {
        guard case .roundOver = phase else { return }
        if isShared {
            for r in results where r.found { store.recordChallengeFound(r.species) }
        } else {
            store.record(results: results, score: score, difficulty: difficulty)
        }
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
        if timeLeft <= 0 {
            timeOut()
        } else if !glowing, let after = difficulty.glowAfter, roundSeconds - timeLeft >= after {
            glowing = true
        }
    }
}

#if DEBUG
extension GameSession {
    /// Store-screenshot staging (launch argument `-demo`): puts the session into
    /// the state of one screen, with no photo library and no timer running.
    func debugStage(_ screen: String, rounds: [PreparedRound]) {
        generation += 1
        cancelTasks()
        resetState()
        guard let first = rounds.first else { return }
        let species = Species.all
        roundCount = GameRules.photosPerGame
        switch screen {
        case "hunt":
            round = first
            roundIndex = 2
            score = 540
            timeLeft = 20
            phase = .playing
        case "hint":
            round = first
            roundIndex = 4
            score = 1020
            timeLeft = 14
            hintUsed = true
            let r = GameRules.hintRadiusFraction * Double(first.pixelWidth)
            hintCentre = CGPoint(x: min(max(first.target.x + 0.35 * r, 0), Double(first.pixelWidth)),
                                 y: min(max(first.target.y - 0.4 * r, 0), Double(first.pixelHeight)))
            phase = .playing
        case "found":
            round = first
            roundIndex = 3
            results = [
                RoundResult(found: true, seconds: 6.8, points: 340, species: species[0]),
                RoundResult(found: true, seconds: 9.1, points: 310, species: species[1]),
                RoundResult(found: true, seconds: 5.3, points: 360, species: species[3]),
                RoundResult(found: true, seconds: 4.2, points: 370, species: first.target.species),
            ]
            score = 1380
            lastPoints = 370
            timeLeft = 25.8
            phase = .roundOver(found: true)
        case "summary":
            let found = [true, true, false, true, true, false, true, true]
            let times = [6.8, 9.1, 30, 5.3, 12.4, 30, 4.2, 8.0]
            var list: [RoundResult] = []
            var built: [PreparedRound] = []
            for i in 0..<8 {
                let r = rounds[i % rounds.count]
                built.append(r)
                let pts = found[i] ? GameRules.basePoints + GameRules.pointsPerSecondLeft * Int(30 - times[i]) : 0
                list.append(RoundResult(found: found[i], seconds: times[i], points: pts, species: r.target.species))
            }
            results = list
            finishedRounds = built
            score = list.reduce(0) { $0 + $1.points }
            roundIndex = 7
            phase = .finished
        default:
            break
        }
    }
}
#endif
