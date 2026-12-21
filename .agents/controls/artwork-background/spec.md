# Artwork background (`fst.shell.artwork-background`) — spec

> **What:** platform-neutral behavior of the animated album-art backdrop. **Read when:** touching backgrounds, motion or transitions on any platform. Platform notes: [iOS](ios.md), [macOS](macos.md).

Source: `FortniteFestivalWeb/src/components/shell/AnimatedBackground.tsx:7-250`. `FortniteFestivalWeb/src/components/page/BackgroundImage.tsx` is absent at web pin `c9e5fba7`; the static song cover follows the native rule, not an absent web file.

Shared recovery, cache and consumer rules: [artwork-background pattern](../../patterns/artwork-background.md).

## Behavior

- Songs and Settings rotate at most **100 shuffled** album covers; Detail and Solo leaderboard show a **static, dimmed** song cover.
- Each image shows ~5,000 ms; switching takes a 1,000 ms crossfade; a slow 6,000 ms zoom/pan uses one of ten presets (scale ≤1.18, translation ≤18 logical units).
- The native launch and backdrop no-art base is pure black; art is dimmed by 0.7 (0.82 for Increase Contrast) and `BrandTokens.appBackground` remains reserved for chrome/cards. With no art the web renders no cover, represented natively by black.
- AppKit uses one art opacity over black, not an additional dimming layer. Live app and system Reduce Transparency hide the art; the fallback image cell and loading caption cell never add redundant VoiceOver stops (HIG `accessibility.md`, `voiceover.md`, `progress-indicators.md`).

## States

`no-art`, `animated`, `reduced-motion` (one still image plus its reveal), `save-data` (local disk art only; zero network), `not-visible` (timer/animation paused), `cold-boot-song`, `foreground-resume`, plus static detail art. Animation follows system accessibility and the app's additive overrides.

- `local-disk`: artwork resolves from the local store without a network request.
- `sync-off-readable`: Sync OFF preserves already-saved local art and visible mounted pixels.
- `sync-off-no-writes`: Sync OFF does not create or change artwork persistence, including at Quit; existing art stays readable.
- `clear-confirm-cancel`: cancelling either explicit Clear leaves disk state and mounted pixels unchanged and returns focus to its source.
- `clear-confirm-on`: confirming either Clear removes its domain; Sync ON permits artwork resync and Clear All also resyncs Songs.
- `clear-confirm-off`: confirming either Clear removes its domain; Sync OFF blocks artwork resync, while Clear All still resyncs Songs independently.

## Native requirements (all platforms)

- Use platform data-saver, visibility and low-power signals. Never download 100 images at once for visible playback; predecode to displayed size, keep memory bounded and persist uncapped SHA-addressed sync objects. A separate foreground bulk sync uses at most four workers. Visible cellular image art follows its own ON-by-default setting; the full library follows Sync on Cellular.
- Artwork is decorative: hidden from accessibility, never takes taps. Never bundle third-party art; only original synthetic fixtures.
- Failed covers are logged and skipped without stopping a valid successor; never replace a failure with success-shaped imagery.
- Every blocked or failed artwork tile uses a calm `music.note`; no broken-image glyph or endless spinner. Recovery is driven by connectivity/local-cache generations, not scene-activation generations.
- Recovery and generation notifications are session-scoped, so isolated hosts never broadcast app-wide.
- Retry pacing: at most three immediate attempts, then wait for the five-second deadline before up to two more within a five-failure publication-pool budget, so three 404s cannot hide a valid fourth cover. Tests measure the deadline from when playback **starts** (before the first GET), allow a busy host to observe four or five requests after the legal dwell, and never assert "exactly three when polled".
