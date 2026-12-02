# Sharing contract (1.0, before first App Review)

Two agents build sharing in parallel against this file. It is frozen: code to
it exactly. Read `CLAUDE.md`, `SPEC.md` and `CONTRACT.md` first. Do not touch
git, do not deploy, do not edit files the other agent owns.

## What the feature does

A player who found a creature (or any finished round) taps **Challenge a
friend**. The app uploads the finished image (creature already drawn in; it
is a fresh JPEG encode, so no EXIF/GPS) plus a teaser image and where the
creature is, gets a short link, and opens the share sheet. The friend opens
the link:

- **without the app**: a web page plays the round in the browser (30 s timer,
  zoom, taps, miss penalty), shows their time against the sender's, and offers
  **Hide one in your own photos** to the App Store. The page has a Smart App
  Banner.
- **with the app**: the Universal Link opens the same challenge in the app as
  a one-round game.

Either way the friend may type a first name and their result is sent back. The
sender sees results under **My challenges** in the app and can delete a
challenge. Anyone can report a challenge from the web page; a reported
challenge is hidden at once. Challenges expire 30 days after creation.

Origin: `https://hunt.highbough.org` (the app reads it from the Info.plist key
`ShareURL`). Links: `https://hunt.highbough.org/c/<id>`, `<id>` = 8 chars of
`[A-Za-z0-9]`.

## HTTP API (Agent S implements, Agent I calls)

All JSON is UTF-8. Errors: JSON `{"error": "<code>"}` with a 4xx/5xx status.
CORS is not needed (same origin for the web page; the app is not a browser).

### `POST /api/challenges` - create

`multipart/form-data` with three parts:

| part | type | limit |
|---|---|---|
| `image` | `image/jpeg`, the finished round image, longest side <= 1280 | 2 MB |
| `teaser` | `image/jpeg`, 1200 x 630 link-preview image | 600 KB |
| `meta` | `application/json`, see below | 2 KB |

`meta`:

```json
{
  "species": "plum",            // one of moss, ember, plum, dusk, biscuit
  "x": 812.5, "y": 401.0,       // creature centre, image pixels
  "radius": 54.0,               // hit radius, image pixels
  "width": 1280, "height": 960, // image pixel size
  "senderName": "Freddie",      // optional, trimmed, <= 24 chars, may be ""
  "senderSeconds": 6.2,         // optional, sender's own find time, null if not found
  "lang": "en"                  // sender's app language code, for the default page language
}
```

`201` response:

```json
{ "id": "x7Kq2aB9", "url": "https://hunt.highbough.org/c/x7Kq2aB9",
  "ownerToken": "<32+ random url-safe chars>", "expiresAt": "2027-01-01T12:00:00Z" }
```

Errors: `400 bad_request` (missing/invalid part), `413 too_large`,
`429 rate_limited` (more than 30 creates per IP per UTC day).

### `GET /api/challenges/<id>` - challenge for in-app play

`200`:

```json
{ "id": "x7Kq2aB9", "imageUrl": "https://hunt.highbough.org/c/x7Kq2aB9/image.jpg",
  "species": "plum", "x": 812.5, "y": 401.0, "radius": 54.0,
  "width": 1280, "height": 960, "senderName": "Freddie", "senderSeconds": 6.2,
  "expiresAt": "2027-01-01T12:00:00Z" }
```

`404 not_found` (unknown, deleted, or hidden after a report), `410 expired`.

### `POST /api/challenges/<id>/results` - a friend's result

Body `{"name": "Emma", "found": true, "seconds": 4.8, "source": "web"}`
(`name` optional, <= 24 chars; `seconds` 0-60; `source` is `web` or `app`).
`204`. At most 100 results are kept per challenge; extra ones are dropped
silently. Same 404/410 as above.

### `GET /api/challenges/<id>/results` - sender reads results

Header `Authorization: Bearer <ownerToken>`. `200`:

```json
{ "results": [ { "name": "Emma", "found": true, "seconds": 4.8, "source": "web",
                 "at": "2026-12-02T14:03:00Z" } ],
  "reported": false, "expiresAt": "2027-01-01T12:00:00Z" }
```

`401 unauthorized` on a wrong token. Works for a reported (hidden) challenge
too, so the sender can see `reported: true`. `404` once deleted or expired.

### `DELETE /api/challenges/<id>` - sender deletes

Header `Authorization: Bearer <ownerToken>`. `204`; deletes the image, teaser,
meta and results. `401`, `404` as above.

### `POST /api/challenges/<id>/report`

Body `{"reason": "inappropriate" | "not_mine" | "other", "note": "<= 300 chars"}`.
`204`. The challenge is hidden immediately (its page and API return 404 to
everyone except the owner's results call) and the report is kept for review.

### Pages and files

- `GET /c/<id>` - the HTML player page (Agent S). Head must include
  `<meta name="apple-itunes-app" content="app-id=6841965560, app-argument=https://hunt.highbough.org/c/<id>">`,
  Open Graph / Twitter tags with `og:image` = `/c/<id>/teaser.jpg`
  (absolute URL), title like "Can you find Plum?" in the page language.
  Expired: a friendly "this challenge has expired" page with the App Store button.
- `GET /c/<id>/image.jpg`, `GET /c/<id>/teaser.jpg` - the stored JPEGs
  (`Cache-Control: public, max-age=86400`), 404/410 as the API.
- `GET /.well-known/apple-app-site-association` - JSON, `Content-Type: application/json`:
  `{"applinks":{"details":[{"appIDs":["R53MF3F498.org.highbough.stowaway"],"components":[{"/":"/c/*"}]}]}}`
- `GET /` - short landing page with the App Store button.
- `GET /privacy` - privacy policy for the app (what is uploaded when you share,
  30-day expiry, deletion, reports, the anonymous feedback note, nothing else;
  operator Highbough, FBL Consulting Ltd; contact via the in-app feedback note).
- App Store URL: `https://apps.apple.com/app/id6841965560`.

## Agent S: server and web player (owns `share/`)

Cloudflare Worker in `C:\devel\code\stowaway\share\` (TypeScript or plain JS
ES modules, no npm runtime dependencies; `wrangler` dev-dependency only).

- `wrangler.toml`: name `stowaway-share`, R2 binding `SHARES` -> bucket
  `stowaway-shares`, KV binding `LIMITS` (rate limiting; leave `id` as
  `REPLACE_WITH_KV_ID`, the orchestrator creates it), custom domain
  `hunt.highbough.org` (`routes = [{ pattern = "hunt.highbough.org", custom_domain = true }]`),
  `compatibility_date = "2026-11-01"`.
- Storage keys: `c/<id>/image.jpg`, `c/<id>/teaser.jpg`, `c/<id>/meta.json`
  (meta + `createdAt`, `expiresAt`, sha-256 of `ownerToken`, `reported`, `results`),
  `reports/<id>/<timestamp>.json`. Store only the token hash. Compare tokens
  in constant time.
- Validate every field (types, ranges, species list, JPEG magic bytes FF D8 FF,
  sizes). Never trust `width`/`height` beyond 4096.
- Web player: one self-contained HTML page (inline CSS and JS, no external
  requests) served by the Worker. Reuse the look and the zoom/pan/tap code of
  `C:\devel\code\app-factory\prototypes\stowaway\index.html` and `main.js`
  (game parts only; no depth model, the creature is already in the image).
  Rules: 30 s, a miss costs 3 s with a red ripple, fingertip-size minimum hit
  radius, no hint. A Start button first (so the timer starts when they are
  ready). After the round: found time or "Time's up" with the creature
  ringed, comparison with `senderName`/`senderSeconds` when present, an
  optional first-name field with Send (posts the result once), a big
  App Store button "Hide one in your own photos", a small Report link (reason
  picker, posts the report), and a link to `/privacy`.
- Page text in 14 languages (en de fr es it pt nl pl tr ru ja ko zh-Hans
  zh-Hant), chosen from `Accept-Language`, falling back to the challenge's
  `lang`, then English. Species names: Moss, Ember, Plum, Dusk, Biscuit and
  their translations (read `ios/App/Localizable.xcstrings`, keys
  `species.*`, and use the same names).
- Tests with `node:test` for the pure parts (validation, id/token, language
  choice, expiry) runnable with `node --test`.
- `share/README.md`: endpoints, deploy steps (create bucket, KV namespace,
  R2 lifecycle rule deleting `c/` objects after 31 days, `wrangler deploy`).

## Agent I: the app side (owns everything under `ios/` except `ios/App/Hiding/`)

You may change Game/, Photos/, Views/, ContentView, App, the string catalogs,
`ios/project.yml` (add, don't change factory-owned settings) and
`PrivacyInfo.xcprivacy`, plus `STORE_LISTING.md` and `README.md`.

- `ios/project.yml`: Info.plist key `ShareURL: https://hunt.highbough.org`;
  entitlements via XcodeGen (`entitlements: path: App/Stowaway.entitlements`,
  `properties: com.apple.developer.associated-domains: [applinks:hunt.highbough.org]`).
  The orchestrator enables the Associated Domains capability on the bundle ID.
- `ShareClient` (API above, `URLSession`, multipart built by hand, 20 s
  timeouts, typed errors).
- `ShareBook`: the sender's challenges saved on the phone (id, url,
  ownerToken, species, createdAt, expiresAt, a small thumbnail file). Drop
  expired ones.
- Challenge a friend: on the round-over card when found, and on each crop in
  the summary. First time only: a sheet explaining what is uploaded (only this
  picture, no location, deleted after 30 days, you can delete it sooner,
  friends' first names come back to you) with an optional first name to show
  friends (saved). Then render the teaser (1200 x 630: the photo filled and
  darkened, "Can you find <Species>?" big, the creature art from
  `CreatureArt.image`, "Stowaway Hunt" small), upload with a progress state,
  then `UIActivityViewController` / `ShareLink` with the URL and the text
  "I hid <Species> in one of my photos. Can you find it in 30 seconds?".
  Errors (offline, 429) shown plainly.
- Opening links: handle `https://hunt.highbough.org/c/<id>` via `.onOpenURL`
  and `.onContinueUserActivity(NSUserActivityTypeBrowsingWeb)`. Fetch the
  challenge, download the image, build a `PreparedRound` directly (image from
  the JPEG at scale 1, `HiddenTarget` from x/y/radius/species, `size` =
  radius / 0.6 rounded, `behind: true`) and play it as a one-round game in
  the existing game screen: add `GameSession.startChallenge(_:)` (or similar)
  without breaking the normal game. The round result screen shows the
  sender's time when given and posts the result (`source: "app"`, the saved
  first name). Challenge rounds do not count towards best score or streak but
  do count the species as found. Invalid/expired/removed links: a clear
  message and back home. A link opened mid-game asks before leaving the game.
- My challenges: from Home (only shown once there is at least one), list with
  thumbnail, species, age, results (refresh on open and pull-to-refresh),
  share again, delete (swipe, confirm; calls DELETE then removes locally;
  a 404 also removes locally). Show "Reported and hidden" when `reported`.
- Home: a small line "Got a challenge link? Open it again after installing."
  until the first challenge has been played or created.
- Every new string in `Localizable.xcstrings` in all 14 languages; validate
  the JSON and the 14-language coverage with node as before.
- `PrivacyInfo.xcprivacy`: add collected types `NSPrivacyCollectedDataTypePhotosorVideos`
  and `NSPrivacyCollectedDataTypeOtherUserContent` (first name), not linked,
  not tracking, purpose App Functionality. `STORE_LISTING.md`: update the
  description, promo text and App Privacy answers (Photos and Other User
  Content collected, not linked to the user, not tracking; privacy policy URL
  `https://hunt.highbough.org/privacy`), and the "photos never leave your
  phone" wording everywhere (app, README) becomes "photos stay on your phone
  unless you choose to share one".
- Keep the `#if DEBUG` test hooks in ContentView working.
- Must compile first time with Xcode (iOS 17 deployment target, Swift 5 mode):
  re-read every file; new top-level type names must not clash with existing
  ones (grep `ios/App` first).
