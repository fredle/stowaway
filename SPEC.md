# Stowaway Hunt

A small creature hides in your own photos. Find it before the clock runs out.

App Store name: "Stowaway: Photo Hide & Seek". Name under the icon: "Stowaway Hunt".

## Problem

Hidden-object games are one of the biggest casual genres, and every one of them
needs hand-drawn scenes. Stowaway uses the player's own camera roll as the
scenes: endless, free, and personal. A working web prototype of the hiding is in
`C:\devel\code\app-factory\prototypes\stowaway\main.js`; the app ports it.

## Features (1.0)

- Home screen: Play, best score, day streak, link to the collection, feedback button.
- Photo access: asks for photo library read access with a plain explanation;
  works with full or limited access; clear screens for "denied" (with a button
  to open Settings) and "no usable photos".
- A game is 8 rounds. Each round shows one of the player's photos (random,
  still photos only, no screenshots) with one creature hidden in it.
- Hiding: the creature is tucked behind a foreground subject found on the
  device, partly covered by it, and takes on the photo's tone range, colour
  cast, focus, grain and a contact shadow so it does not look pasted on. When a
  photo has no usable subject the creature sits in the open, small and
  camouflaged, with a ground shadow.
- Round: 30 second timer bar. Pinch to zoom and drag to pan the photo. Tap the
  creature to find it. A wrong tap costs 3 seconds and shows a red ripple.
  A hint (once per round, costs 5 seconds) draws a ring that contains the creature.
- Scoring: 100 points plus 10 per second left. Time out: the creature is
  revealed with a ring and the round scores nothing.
- The next photo is prepared while the current round is played.
- End of game: score, found count, average find time, a zoomed crop of each
  hiding spot.
- Collection: the five species (Moss, Ember, Plum, Dusk, Biscuit) with how many
  times each has been found; unfound ones shown as silhouettes.
- Haptics on find, miss and time out.
- 14 languages: en, de, fr, es, it, pt, nl, pl, tr, ru, ja, ko, zh-Hans, zh-Hant.
- Everything runs on the phone. Photos stay on the device unless the player
  shares one as a challenge (see SHARE_CONTRACT.md).
- Challenge a friend (1.0): share a link; the friend plays in the browser or,
  with the app, in the app; results come back under My challenges.

## Non-goals

- No ads or accounts. The only in-app purchase is the themes unlock.
- No iMessage app extension (the link challenge works in any messenger).
- No network use apart from challenge sharing and the optional feedback note.
- No bundled depth model in 1.0 (the code leaves a slot for one, see CONTRACT.md).

## In-app purchase: Themes unlock (built)

- One non-consumable, `org.highbough.stowaway.themes`, "Stowaway Themes", price set
  in App Store Connect (GBP 2.99); the UI shows `product.displayPrice`. Family Sharing on.
- Free: the normal mixed game (unlimited), friend challenges (unlimited, a separate
  path that never goes through the gate), 3 themed games in total (any theme) and
  Today's hunt once per calendar day (it does not use up one of the 3).
- A themed game counts as used when round 1 is shown. The used-games counter is a
  Keychain generic-password item (survives reinstall), cached in UserDefaults; the
  "daily hunt played on <day>" flag is in UserDefaults.
- `Store` (`ios/App/Purchases/`): StoreKit 2 product, purchase (success, pending,
  cancelled, failed), `Transaction.updates` from launch, entitlement from
  `Transaction.currentEntitlements` (verified, not revoked), `restore()` via `AppStore.sync()`.
- `ThemeAccess.access(for:isDailyHunt:)` is the one gate: purchased -> allowed; Today's
  hunt unplayed today -> allowedFree; free games left -> allowedFree; else locked.
  `consume` runs from `GameSession.start(theme:isDailyHunt:)` after round 1.
- Locked Play opens `PaywallView` (themes list, price button, Restore, pending/failed
  states); success closes it and starts the game. The Themes screen shows free games
  left, an "Unlock all themes" button, lock icons when nothing is free, and Restore.
- Local testing: `ios/StowawayStoreKit.storekit`, referenced from the run scheme.
  DEBUG `-resetThemeTrial` resets the counter and daily flag.
- No "free" or "forever" promise about the app as a whole anywhere in the UI.

## Themed hunts (1.1)

Besides the mixed game, a game's 8 photos can come from one theme. All on the
phone; nothing new is uploaded.

- Themes (`PhotoTheme`, `ios/App/Themes/`): label themes pets, beach, food,
  nature, snow, city, sunsets (Vision `VNClassifyImageRequest` labels, any
  theme label with confidence >= 0.3; candidate identifiers are listed in one
  table and only those in `supportedIdentifiers()` are used); metadata themes
  favourites, portraits, onThisDay (+/- 3 days, earlier years), lastYear (same
  month last year) from PhotoKit alone.
- `PhotoIndex` (actor): theme ids per asset identifier in a JSON file in
  Application Support (excluded from backup, protection until first unlock).
  Scans newest first from ~299 px thumbnails at `.utility` priority, 3 photos at
  a time, saves every 50, at most 1500 new photos per launch, paused while a
  game is on screen, entries for deleted photos dropped. `ThemeModel` publishes
  per-theme counts and "scanned x of y".
- `pickSmart(count:theme:)`: the pool is the theme's photos, then sampled and
  scored as usual. Playable with >= 8 photos; `GameSession.start(theme:)` plays a
  shorter game with 3-7, nothing below 3. `start()` is the mixed game;
  challenges stay theme-less. Summary and the in-game bar show the theme.
- Daily hunt: one theme per day, chosen from the playable ones and stored with
  the date; "Today's hunt" card on Home, "Themes" screen with a card per theme.
- Access: see "In-app purchase" above. On this day shows the photo's year next to
  the theme name in the game bar and under each summary crop (PHAsset creationDate,
  carried on `PhotoRef`, kept per round in `GameSession`).
- DEBUG launch arguments: `-themeDebug` (prints identifiers kept/dropped, index
  progress, counts), `-demoThemes themes|home` (staged screens).

## Rediscover (built)

A gallery of the player's own photos, reached from a Rediscover button on Home.
Browsing is never paywalled; only the hunt button goes through `ThemeAccess`.
Built after the Android version (`C:\devel\code\stowaway-android`, CONTRACT.md
"Addendum: Rediscover"), where it is the core-purpose case for Google Play's
photo-permission declaration; same behaviour here.

- `ios/App/Rediscover/RediscoverModel.swift`: `RediscoverSection` (On this day,
  Favourites, Portraits, one per label theme, Recent), `RediscoverPhotos` (lazy,
  PHFetchResult-backed; views never touch PHAsset), `RediscoverModel` (sections
  with at least one photo, in that order, label themes by count) and
  `RediscoverThumbs` (one `PHCachingImageManager` for grid thumbnails and large
  viewer images; the first 60 thumbnails of a section are pre-cached).
- Sections: On this day (earlier years, within 3 days of today, newest year
  first), Favourites, Portraits, label themes from `PhotoIndex` (so they fill up
  while it scans; the list refreshes as the scan advances), Recent (newest first,
  screenshots excluded). Works with limited access: PhotoKit only returns what
  the player allowed. Nothing is fetched before access is granted (a fetch would
  raise the system prompt); without access the screen offers "Allow photo
  access", or Open Settings when it was denied.
- `RediscoverView` lists the sections (cover, name, count). The count uses String
  Catalog plural variations (`rediscover.count`). `RediscoverSectionView` is a lazy
  grid (On this day under year headers) with "Hunt in these photos":
  `Store.play(theme)` through the `ThemeAccess` gate, Recent starts the normal
  mixed game; themed hunts need at least 3 photos.
- `RediscoverViewer`: full screen, swipe between photos (lazy paging scroll view),
  pinch and double-tap zoom, the date as the only caption, close button.
- DEBUG launch argument `-demoRediscover list|section|viewer -demoPhotos a.jpg,...`
  stages the screens from image files (no photo access needed); `-demoThemes`
  no longer lets `refreshMetadataCounts` overwrite its staged counts.

## Sample photos (built)

A bundled pack so the game is playable without photo access. Sources and licence: `SAMPLE_PHOTOS.md`.

- 24 Unsplash-licensed JPEGs (longest side 1280, no EXIF, under 6 MB total) in
  `ios/App/Resources/SamplePhotos/`, bundled as a folder reference (`project.yml`).
- `SamplePhotos` (`ios/App/Photos/SamplePhotos.swift`): `pick(count:gameSize:)` returns distinct
  random photos, those from the previous sample game last (remembered in UserDefaults), and
  `load(_:)`. No PhotoKit use, so no permission prompt.
- `GameSession.startSamples()`: like `start()` (current difficulty decides the photo count, same
  `RoundBuilder`, scoring, collection, best score, Challenge a friend), but no theme, no
  `ThemeAccess`, `isSample` true. Play again on the summary replays a sample game.
- Entry points: "Play with sample photos" on NoAccessView and NoPhotosView, and on Home under Play
  only when access is denied/restricted (not on first launch, where Play asks for access).
  Themes, Today's hunt and Rediscover stay library-only.
- The game bar shows a small "Sample photo" label. DEBUG launch argument `-samples`.

## Evidence of demand

- Hidden-object is a top-grossing casual genre (June's Journey and others).
- Prior-art check on 2026-12-02 found camera-roll guessing games but no app
  that hides a character inside the user's own photos.
