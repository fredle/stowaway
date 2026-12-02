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
- Everything runs on the phone. Photos never leave the device.

## Non-goals

- No in-app purchases, ads or accounts in 1.0.
- No sharing or iMessage challenge in 1.0.
- No network use apart from the optional feedback note.
- No bundled depth model in 1.0 (the code leaves a slot for one, see CONTRACT.md).

## Evidence of demand

- Hidden-object is a top-grossing casual genre (June's Journey and others).
- Prior-art check on 2026-12-02 found camera-roll guessing games but no app
  that hides a character inside the user's own photos.
