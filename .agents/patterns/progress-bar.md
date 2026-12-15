# Progress bar

> **What:** shared service/sync progress with one accessible value. **Read when:** adding determinate or indeterminate work progress to Settings or another service surface.

Status: **current**.

## Rules

1. **R1. Use the canonical bar.** Apple uses `ServiceProgressBar` in SwiftUI and `UKServiceProgressBar` in UIKit; it is a purple capsule fill on the muted track. Do not add a parallel `UIProgressView` or feature-local bar.
2. **R2. Progress is one meaningful unit.** The title, count, percent, units and pause reason form one static-text accessibility element. The visual bar is hidden from accessibility; the combined value speaks `percent, cached of total covers` plus the pause reason.
3. **R3. Respect state and motion.** A determinate bar uses the supplied fraction and the existing short value animation. Unknown totals use the web sweep only while a visible scene allows motion; Reduce Motion, inactive/hidden windows and `FST_DEBUG_STILL_BACKGROUND` hold an empty track.
4. **R4. Settings expands only for real work.** The `Syncing` / `Sync Paused` row appears when Sync is ON, total is positive, cached is below total and sync is `.syncing` or `.paused`. Entering `.syncing` waits one second before opening; OFF or completion closes immediately. Use `FestivalAccordionContent` / `UKSettingsAccordionRow` and the canonical storage row outside the accordion.
5. **R5. Completion is announced once.** A visible Settings surface posts one `"Sync complete."` announcement for `.syncing → .complete`. Progress updates remain throttled to no more than four per second; phase transitions publish immediately.

## Canonical implementation

| Sub-behavior | Apple | Android | Windows |
|---|---|---|---|
| Visual bar | `ServiceProgressBar`; `UKServiceProgressBar` | `ServiceInfoSection.ProgressBar` | Settings `ProgressBar` |
| Sync Settings row | `ArtworkCacheSettingsRows`; `UKArtworkCacheSettingsRows` | — | — |

## Consumers and tests

Settings Service Info and Sync use the shared bar. `ArtworkSyncEngineTests` covers presentation/policy; `SettingsJourneyTests` covers the toggle, one-second accordion reveal, combined accessibility value, Cellular independence and `0 KB` purge confirmation.

## Guards

- `progress-bar/apple-uikit-settings-no-parallel-progress` prevents a raw `UIProgressView` in `UKSettingsViewController`.
