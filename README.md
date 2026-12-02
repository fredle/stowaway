# Stowaway Hunt

A small creature hides in your own photos. Find it before the clock runs out.

App Store name: "Stowaway: Photo Hide & Seek". Name under the icon: "Stowaway Hunt".
By Highbough (FBL Consulting Ltd).

## What it does

Hidden-object games need hand-drawn scenes. Stowaway uses your camera roll as
the scenes: endless and personal.

- A game is 8 rounds. Each round shows one of your photos with one creature
  hidden in it. Pinch to zoom, drag to pan, tap the creature to find it.
- The creature tucks itself behind a foreground subject found on the phone
  (using Apple's Vision framework), or sits camouflaged in the open when a
  photo has no clear subject. It takes on the photo's tones, colour cast,
  focus and grain so it does not look pasted on.
- 30 seconds per round. A wrong tap costs 3 seconds. One hint per round costs
  5 seconds and draws a ring that contains the creature.
- Score: 100 points plus 10 per second left. A time-out reveals the creature
  and scores nothing.
- The next photo is prepared while you play the current one.
- At the end: score, found count, average find time and a zoomed crop of each
  hiding spot. A collection page shows the five species (Moss, Ember, Plum,
  Dusk, Biscuit); ones you have not found yet are silhouettes.
- Themes are a paid unlock (StoreKit 2, non-consumable
  `org.highbough.stowaway.themes`, Family Sharing). Free: the normal game,
  friend challenges, 3 themed games in total and Today's hunt once a day.
  Paywall, Restore purchases, `ios/StowawayStoreKit.storekit` for local tests
  (wired into the run scheme). DEBUG launch argument `-resetThemeTrial`.
- On this day shows the year each photo was taken (in-game bar and summary).
- Rediscover (button on Home): browse your own photos by On this day (grouped
  by year), Favourites, Portraits, each theme and Recent, with a grid, a
  full-screen viewer (swipe, pinch to zoom, date caption) and a "Hunt in these
  photos" button per section that starts the matching hunt (themed hunts follow
  the same unlock rules as the Themes screen; browsing never needs a purchase).
  Works with limited photo access. Code in `ios/App/Rediscover/`.
- Sample photos: 24 bundled Unsplash photos (see `SAMPLE_PHOTOS.md`) for players who decline
  photo access or have too few photos. "Play with sample photos" appears on the no-access and
  too-few-photos screens, and on Home once access has been refused. Same rounds, difficulty,
  scoring and collection; the game bar shows "Sample photo". Never triggers the permission prompt.
  DEBUG launch argument `-samples` starts a sample game.
- Shared photos: Photos > Share > Stowaway (share extension `ios/ShareExtension/`, 1-10 images)
  or "Choose photos to play" on Home (system picker, no permission) starts a game on exactly
  those photos, one round each, with Challenge a friend on every round (even a miss). The
  extension downscales to 2048 px with no EXIF/location into the App Group
  `group.org.highbough.stowaway` (`ios/Shared/SharedInbox.swift`) and opens
  `stowaway://shared?batch=<id>`; if the app switch does not happen, the app picks the batch
  up when it next comes to the front. Found creatures join the collection; best score, games
  and streak are untouched. Batches are deleted once played (or after 3 days). DEBUG launch
  argument `-sharedBatch N` simulates a share of N sample photos.
- Haptics on find, miss and time-out. Dark theme, Dynamic Type supported.
- 14 languages: English, German, French, Spanish, Italian, Portuguese, Dutch,
  Polish, Turkish, Russian, Japanese, Korean, Simplified and Traditional Chinese.

## Install

- TestFlight: join through the invite link from the developer (Highbough).
- App Store: search for "Stowaway: Photo Hide & Seek" once released.
- Requires iOS 17 or later, iPhone only.

The first time you press Play the app asks for read access to your photo
library. Full or limited access both work. If you decline, the app explains
why it needs access and offers a button that opens Settings. It also offers a game with the
bundled sample photos.

## Where data lives

Game data is stored on the phone, in the app's own container: best score,
games played, day streak and the per-species found counts (in the app's
preferences). Photos are read from the system photo library and are never
copied out of it; the picture with the creature drawn in exists only in memory
while you play. Challenges you create are saved in Application Support
(`StowawayShare/`: a JSON list with each challenge's link, owner token and a
small thumbnail), and your optional first name in the app's preferences.

## Sharing

After a round, "Challenge a friend" uploads that one finished picture (a fresh
JPEG without EXIF or location, creature already drawn in), a link-preview
image and the creature's position to `https://hunt.highbough.org`, then opens
the share sheet with a link. Friends play it in a browser or, with the app
installed, in the app (universal link `/c/<id>`). Their first name and time
come back to you under "My challenges", where you can delete a challenge at
any time. Challenges expire after 30 days. Playing a friend's challenge is a
separate one-round path that does not count towards best score or streak.

## Privacy

- Your photos stay on your phone unless you choose to share one. Hiding the
  creature runs entirely on-device. Themed hunts sort your photos into themes
  on the phone too; the list of which photos match which theme never leaves it.
- No accounts, no ads, no analytics, no tracking.
- Network calls: the optional "What would make this better?" note (the text
  you type and the app version, anonymously, to Highbough's feedback server),
  and, only when you share or open a challenge, the challenge server above.
  Sharing sends the one picture, the creature's position, your optional first
  name and your language; friends send back an optional first name and time.
  No device identifier is sent.
- App Privacy answer: Photos or Videos and Other User Content collected for App
  Functionality, not linked to the user, not used for tracking.
- Privacy policy: `https://hunt.highbough.org/privacy`.

## Building

The Xcode project is generated by XcodeGen from `ios/project.yml`; CI builds
and uploads to TestFlight (see `.github/workflows/ios.yml`). Sources are in
`ios/App/`: `Views/` (screens), `Game/` and `Photos/` (game state, photo
library), `Share/` (challenge client, saved challenges, link handling),
`Hiding/` (placing the creature), `Core/Types.swift` (shared types),
`Localizable.xcstrings` and `InfoPlist.xcstrings` (the 14 languages).
`SPEC.md` is the product spec and `CONTRACT.md` the module contract.
