# Difficulty (1.2): Easy / Normal / Hard

Same rules on iOS and Android. Owner decided 2026-12-02.

## Setting

- `Difficulty`: `easy`, `normal` (default, today's game), `hard`. Persisted on the
  device. Changed from Home (a small control under Play, e.g. a segmented
  picker or a "Difficulty" row in a settings sheet). Easy is described as
  "Great for younger players".
- Applies to the normal game and themed hunts (and hunts started from
  Rediscover). Friend challenges always use Normal rules (30 s, 3 s miss
  penalty): the creature is baked into the shared picture.

## Numbers

| | Easy | Normal | Hard |
|---|---|---|---|
| Creature size multiplier (behind and in the open) | 1.5 | 1.0 | 0.75 |
| Visible fraction window when tucked behind | 0.75 - 0.95 | 0.38 - 0.80 | 0.20 - 0.50 |
| Eyes visible fraction, at least | 0.80 | 0.35 | 0.25 |
| Camouflage (blend toward local colour), behind / open | 0.15 / 0.30 | 0.40 / 0.60 | 0.60 / 0.80 |
| Round timer | 60 s | 30 s | 20 s |
| Miss penalty | 0 s (gentle "try again" ripple, not red) | 3 s | 5 s |
| Help | after 15 s the area around the creature glows softly (no cost, no button) | Hint button, -5 s | none (no hint button) |
| Photos per game | 5 | 8 | 8 |

If the spot finder finds no spot within Easy's or Hard's visibility window,
fall back to the next-closer window rather than straight to "in the open".
Tap target radius: keep `max(S * 0.6, W * 0.035)` with the scaled S; the
fingertip minimum stays.

Scoring is unchanged (100 + 10 per second left). Best score is kept **per
difficulty** (Home and Summary show the best for the current difficulty);
games played, streak and the species collection are shared.

## Grown-ups gate on Easy

On Easy, these actions first show the app's grown-ups check (iOS: the gate
used by `FeedbackButton(grownUpsOnly: true)` in Feedback.swift; Android: an
equivalent simple maths question gate): Challenge a friend, opening the
Themes paywall (buying), opening Rediscover. Passing it once keeps it open
for that screen visit only.

## Strings

All new text in the 14 languages.
