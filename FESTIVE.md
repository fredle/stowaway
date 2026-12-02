# Festive (Christmas) theme: spec for iOS 1.3.0 and the Android port

iOS reference: `ios/App/Themes/Festive.swift` (all dates and rules), `PhotoTheme.festive`.

## Dates (device local date, Gregorian calendar)

| Name | Rule |
|---|---|
| Season / free window | 1 December to 6 January, both inclusive |
| Smart-pick boost | only while the current month is December |

Dates live in one place (`Festive` on iOS); change them there only.

## Free-window rule

- Inside the season, the Festive theme is playable by everyone with no purchase. It uses up no free themed game and not the daily hunt.
- Outside the season, Festive behaves like any other paid theme (themes unlock, free themed games, daily hunt).
- Players who bought themes are never affected.
- Copy must stay honest: "Free until 6 January". Never say the app or themes are free forever. The date is formatted in the player's language (day + full month name) and inserted into the string.
- Festive needs photo access like every other theme (the Themes entry only exists with access). Sample photos are not festive.

## What the theme includes

1. Theme `festive` (metadata theme, no image labels). Photos: taken from 1 December 00:00 to 7 January 00:00 of any year, for the last 40 seasons (so 1 Dec to 6 Jan inclusive; early January belongs to the previous year's December). Screenshots excluded. Playable with at least 8 photos like other themes.
   Symbol on iOS: `gift.fill`.
2. Creature look in Festive games: a Santa hat drawn into the creature sprite (not a sticker), so it takes the same blur, grain, rotation, mirror and camouflage as the body. Geometry in the creature's unit square (y down, 0..1):
   - cone: from (0.31,0.31), quad curve to tip (0.71,0.11) with control (0.33,0.07), quad curve to (0.69,0.31) with control (0.70,0.22), closed; fill red; shade ellipse centre (0.74,0.27) radii (0.12,0.20), red x0.72, clipped to the cone
   - brim: shade ellipse (0.5,0.325) radii (0.20,0.03), white x0.82; brim ellipse (0.5,0.305) radii (0.20,0.038), white
   - pom-pom: ellipse (0.715,0.115) radius 0.055 white; shade ellipse (0.73,0.13) radius 0.03 white x0.82
   - colours: red 196,42,50; white 246,244,238. In a hidden creature each colour is mixed toward the local photo colour by the same camouflage factor as the body, so the hat does not make the creature easier to find.
   - The hat is only on the creature hidden in Festive games.
3. Find moment (Festive games only): gentle snow over the photo while the "found" result card is showing. About 30 flakes, 1.4 to 4 pt radius, white at 0.45 to 0.95 alpha (x0.8), falling 3.5 to 8.5 % of the screen height per second with a slow sideways sway. Reduce Motion: the flakes are drawn once and do not move.
4. Home, during the season only: the Home creature wears the same hat and light snow (about 22 flakes, x0.6 alpha) falls behind taps (not interactive). Reduce Motion: still.
5. Themes screen, during the season: Festive card first; a banner "Festive hunts are free for everyone until 6 January." (not shown if the player bought themes); the Festive card and Today's hunt card show "Free until 6 January".
6. Rediscover, during December: a "Festive" section is listed first (same photos as the theme).

## Smart-pick boost

While the current month is December, a photo scores +0.25 in smart picks if it was taken on 20 to 31 December of an earlier year (not the current year). Other signals for scale: portrait +0.3, favourite +0.3, has location +0.1; scores also get +/-0.08 random jitter. Applies to every smart-pick game (mixed and themed).

## Debug

iOS DEBUG builds: launch argument `-festive on|off` forces the season, free window and boost on or off (anything else follows the date). Android: provide an equivalent debug switch.

## String keys (14 languages: en de fr es it pt nl pl tr ru ja ko zh-Hans zh-Hant)

| Key | English |
|---|---|
| `theme.festive.name` | Festive |
| `theme.festive.desc` | Christmas and New Year photos |
| `festive.freeUntil` | Free until %1$@ (the date, e.g. "6 January") |
| `festive.banner` | Festive hunts are free for everyone until %1$@. |

Translations: `ios/App/Localizable.xcstrings`. What's New text for 1.3: `store-listing/listing.json` (`whatsNew`, all locales).

## Assets

No image assets: the hat, snow and gift symbol are drawn in code. No alternate app icon in 1.3.0.
