# Build contract

Three agents write this app in parallel with no shared conversation. This file
and `ios/App/Core/Types.swift` are frozen: code against the declarations exactly
as written, and do not edit files you do not own. Read `CLAUDE.md` and `SPEC.md`
first. iOS 17.0+, Swift 5 mode, no third-party packages. Do not touch git. Do
not run builds; the orchestrator compiles on a Mac afterwards.

Every `.swift` file under `ios/App/` is compiled into one module, so type names
must be unique across all agents: only declare the top-level types listed for
you, and make every helper `private`/`fileprivate` or nest it inside your types.

## Agent A: hiding (owns `ios/App/Hiding/`)

Port of `C:\devel\code\app-factory\prototypes\stowaway\main.js` (`findSpot`,
`hideCreature`, `drawCreature`, `photoSaturation`). Keep its numbers.

```swift
enum RoundBuilder {
    /// Scales `photo` to GameRules.maxSide, normalises orientation, finds a
    /// spot, draws the creature in. Safe to call off the main actor; does its
    /// heavy work off the main thread. nil if the image cannot be processed.
    static func build(from photo: UIImage) async -> PreparedRound?
}

enum CreatureArt {
    /// The creature on a transparent square, for the collection and results.
    /// `silhouette` draws it as a flat dark shape.
    static func image(species: Species, side: CGFloat, silhouette: Bool) -> UIImage
}
```

Nearness map source, in this order:
1. If the bundle contains `DepthAnythingV2SmallF16.mlmodelc`, run it through
   the generic `MLModel` API (no generated class; the model is NOT in the repo,
   so this path must compile and be skipped at run time when it is absent).
2. Otherwise Vision `VNGenerateForegroundInstanceMaskRequest`: build a
   NearnessMap with background low (about 40) and each subject instance high
   (150-230, instances lower in the frame nearer), so the prototype's edge
   search works unchanged.
3. If neither gives anything (also on the simulator), a flat map: the creature
   then sits in the open.

Allowed top-level type names: `RoundBuilder`, `CreatureArt`, `NearnessSource`,
`SpotFinder`, `Compositor`, `PixelImage`.

## Agent B: photos and game state (owns `ios/App/Photos/`, `ios/App/Game/`)

```swift
enum PhotoAccess { case unknown, granted, limited, denied }

struct PhotoRef: Hashable { let localIdentifier: String }

@MainActor final class PhotoLibrary: ObservableObject {
    @Published private(set) var access: PhotoAccess   // reflects current status at init
    init()
    func requestAccess() async                        // .readWrite level
    /// Up to `count` random still photos, screenshots excluded. Empty if none.
    func pickRandom(count: Int) async -> [PhotoRef]
    /// Longest side about GameRules.maxSide; iCloud download allowed. nil on failure.
    func load(_ ref: PhotoRef) async -> UIImage?
}

@MainActor final class GameStore: ObservableObject {  // persisted on the phone
    @Published private(set) var bestScore: Int
    @Published private(set) var gamesPlayed: Int
    @Published private(set) var streakDays: Int       // consecutive days with a finished game
    @Published private(set) var found: [String: Int]  // Species.id -> times found
    init()
    func record(results: [RoundResult], score: Int)
}

enum GameFailure: Equatable { case noAccess, noPhotos }

enum GamePhase: Equatable {
    case idle
    case preparing                 // first round not ready yet, or waiting for the next one
    case playing
    case roundOver(found: Bool)    // creature revealed, waiting for next()
    case finished                  // results are final and already recorded in the store
    case failed(GameFailure)
}

@MainActor final class GameSession: ObservableObject {
    @Published private(set) var phase: GamePhase
    @Published private(set) var round: PreparedRound?
    @Published private(set) var roundIndex: Int        // 0-based
    @Published private(set) var roundCount: Int
    @Published private(set) var timeLeft: Double       // seconds, counts down while .playing
    @Published private(set) var score: Int
    @Published private(set) var lastPoints: Int        // points of the round just ended
    @Published private(set) var results: [RoundResult]
    @Published private(set) var finishedRounds: [PreparedRound]  // same order as results
    @Published private(set) var hintCentre: CGPoint?   // image pixels; nil until the hint is used
    @Published private(set) var missCount: Int         // increments on every wrong tap

    init(library: PhotoLibrary, store: GameStore)
    func start() async                 // requests access if needed, picks photos, prepares round 1
    /// `point` is in image pixels. `minRadius` is a fingertip's radius in image
    /// pixels at the current zoom; the hit radius is max(target.radius, minRadius).
    /// Only acts while .playing. Returns true when the creature was found.
    @discardableResult func tap(at point: CGPoint, minRadius: Double) -> Bool
    func useHint()                     // once per round; ring centre is offset so the creature is inside but not centred
    func next() async                  // from .roundOver: next round, or .finished
    func quit()                        // back to .idle, nothing recorded
}
```

Uses `RoundBuilder.build(from:)` (Agent A). Photos that fail to load or build
are skipped. The timer pauses when the app is not active. Allowed top-level
type names: the ones above only.

## Agent C: screens, languages, docs (owns `ios/App/Views/`, `ios/App/ContentView.swift`, `ios/App/App.swift`, `ios/App/Localizable.xcstrings`, `ios/App/InfoPlist.xcstrings`, `ios/project.yml` info keys, `README.md`, `STORE_LISTING.md`)

- `App.swift` creates one `PhotoLibrary`, one `GameStore` and one `GameSession`
  as `@StateObject`s and injects them with `.environmentObject`.
- Screens per SPEC.md, driven only by the published state above.
- The photo view must report taps in image pixels plus the fingertip radius in
  image pixels (22 pt divided by the current points-per-pixel scale), and must
  not treat the end of a pinch or drag as a tap.
- Collection and result screens use `CreatureArt.image(species:side:silhouette:)`.
- Result crops: crop `PreparedRound.image` around `target`.
- Keep `FeedbackButton()` reachable from the home screen toolbar.
- All user-facing text through the String Catalog, in the 14 languages; species
  names are the keys `species.moss`, `species.ember`, `species.plum`,
  `species.dusk`, `species.biscuit`. `NSPhotoLibraryUsageDescription` goes in
  `project.yml` and is localised in `InfoPlist.xcstrings`.
- Allowed top-level type names: anything ending in `View`, plus `Haptics`,
  `Theme`; the app struct stays `StowawayApp`.
