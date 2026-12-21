# Progress bar

> **What:** shared service/sync progress with one accessible value. **Read when:** adding determinate or indeterminate work progress to Settings or another service surface.

Status: **current**.

## Rules

1. **R1. Use the canonical bar.** Apple uses `UKServiceProgressBar` in UIKit and the native progress surface in `AKSettingsViewController` on Mac; it is a purple capsule fill on the muted track. Do not add a parallel `UIProgressView` or feature-local bar.
2. **R2. Progress is one meaningful unit.** The title, count, percent, units and pause reason form one static-text accessibility element. The visual bar is hidden from accessibility; the combined value speaks `percent, cached of total covers` plus the pause reason.
3. **R3. Respect state and motion.** A determinate bar uses the supplied fraction and the existing short value animation. Unknown totals use the web sweep only while a visible scene allows motion; Reduce Motion, inactive/hidden windows and `FST_DEBUG_STILL_BACKGROUND` hold an empty track.
4. **R4. Settings expands only for confirmed work.** A Sync pass reveals `Syncing` or `Sync Paused` only for a cold empty-disk pass, missing local objects, a repair, or a missing server delta. A fully synced 304/zero-item delta remains silent. Cold starts, paused work, debug overrides and at least ten missing covers reveal immediately; a smaller fresh micro-delta may wait only for the remainder of one second. The cold `.syncing(0, 0)` state remains visible as `Checking for updates…`; an empty nil-content completion tail never closes a row that already opened. OFF, idle and completion close it. Use `UKSettingsAccordionRow` and the canonical storage row outside the accordion; Mac Settings owns its native disclosure.
5. **R5. Completion is announced only for work-confirmed progress.** A visible Settings surface posts one `"Sync complete."` announcement only when that accordion revealed during the run and the next phase is `.complete` from `.syncing` or `.paused`. `revealedThisRun` survives a nil-content `.syncing(N, N)` tail and clears only on completion, idle, disabled or Sync OFF. Progress updates remain throttled to no more than four per second; phase transitions publish immediately.

**Decision R4/R5.** Layout stability and work-confirmed announcements are more important than exposing a foreground probe before work exists. Apple HIG [Progress indicators](https://developer.apple.com/design/human-interface-guidelines/progress-indicators) requires live, comprehensible progress, while VoiceOver guidance requires relevant, non-duplicative announcements; silent no-op foreground checks satisfy both. **Supersedes:** the prior always-debounced `.syncing` reveal and phase-only completion announcement.

## Canonical implementation

| Sub-behavior | Apple | Android | Windows |
|---|---|---|---|
| Visual bar | `UKServiceProgressBar`; `AKSettingsViewController` | `ServiceInfoSection.ProgressBar` | Settings `ProgressBar` |
| Sync Settings row | `UKArtworkCacheSettingsRows`; `AKSettingsViewController` | — | — |

## Consumers and tests

Settings Service Info and Sync use the shared bar. `ArtworkSyncEngineTests` covers presentation/policy; `SettingsJourneyTests` covers the toggle, one-second accordion reveal, combined accessibility value, Cellular independence and `0 KB` purge confirmation.

## Guards

- `progress-bar/apple-uikit-settings-no-parallel-progress` prevents a raw `UIProgressView` in `UKSettingsViewController`.
