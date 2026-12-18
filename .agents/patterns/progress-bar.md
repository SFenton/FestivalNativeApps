# Progress bar

> **What:** shared service/sync progress with one accessible value. **Read when:** adding determinate or indeterminate work progress to Settings or another service surface.

Status: **current**.

## Rules

1. **R1. Use the canonical bar.** Apple uses `ServiceProgressBar` in SwiftUI and `UKServiceProgressBar` in UIKit; it is a purple capsule fill on the muted track. Do not add a parallel `UIProgressView` or feature-local bar.
2. **R2. Progress is one meaningful unit.** The title, progress status, percent/units, and pause or error footnote form one static-text accessibility element. The visual bar is hidden from accessibility; Sync Settings speaks `"Sync, N percent, <areas>"` (or `"Syncing <areas>"` when indeterminate) plus any pause reason, while Service Info speaks its service progress summary.
3. **R3. Respect state and motion.** A determinate bar uses the supplied fraction and the existing short value animation. Unknown totals use the web sweep only while a visible scene allows motion; Reduce Motion, inactive/hidden windows and `FST_DEBUG_STILL_BACKGROUND` hold an empty track.
4. **R4. Settings expands only for confirmed work.** A Sync pass reveals progress only for active work (manual Sync Now, cold/bulk sync, confirmed delta work, paused, or failed runs). A fully synced 304/zero-item delta remains silent. Manual (`isManualRun`) and cold/bulk (`isColdOrBulk`) work reveal immediately; confirmed background work waits one second before revealing. Paused and failed footnotes reveal immediately without showing an active bar; idle and completion close the progress row. Use `FestivalAccordionContent` / `UKSettingsAccordionRow` and keep the canonical storage rows outside the progress accordion.
5. **R5. Completion is announced only for manual Sync Now.** A visible Settings surface posts one `"Sync complete."` announcement only when a manual Sync Now run (`lastRunWasManual`) reaches `.complete`; background sync runs never post unsolicited VoiceOver announcements. Progress updates remain throttled to no more than four per second; phase transitions publish immediately.
6. **R6. Sync Settings uses one general bar.** It aggregates Songs and enabled domains, not just Album Art. Manual and cold/bulk work reveals immediately; confirmed background work waits one second. The combined accessibility value is `"Sync, N percent, <areas>"` or `"Syncing <areas>"` for unknown progress. The bar never reveals for a silent 304. Within a run, a determinate fraction never regresses to indeterminate when another domain joins or reports unknown work; a new run may start indeterminate.

**Decision R4/R5/R6.** Layout stability, unified multi-domain progress, and quiet background sync are more important than exposing foreground probes or per-domain bars before work exists. Apple HIG [Progress indicators](https://developer.apple.com/design/human-interface-guidelines/progress-indicators) requires live, comprehensible progress, while VoiceOver guidance requires relevant, non-duplicative announcements; silent no-op foreground checks and manual-only completion announcements satisfy both. **Supersedes:** the prior artwork-only progress row, always-debounced `.syncing` reveal, and background completion announcements.

## Canonical implementation

| Sub-behavior | Apple | Android | Windows |
|---|---|---|---|
| Visual bar | `ServiceProgressBar`; `UKServiceProgressBar` | `ServiceInfoSection.ProgressBar` | Settings `ProgressBar` |
| Sync Settings row | `UnifiedSyncSettings`; `UKUnifiedSyncSettings` (`SyncSettingsProgress`) | — | — |

## Consumers and tests

Settings Service Info and Unified Sync Settings use the shared bar. `SyncSettingsTests` covers `OverallSyncProgress` aggregation, monotonic fractions, manual vs. background run flags, and `SyncSettingsProgress` presentation; `ArtworkSyncEngineTests` covers artwork sync presentation/policy; `SettingsJourneyTests` covers Settings navigation and storage purge flows.

## Guards

- `progress-bar/apple-uikit-settings-no-parallel-progress` prevents a raw `UIProgressView` in `UKSettingsViewController`.
- `progress-bar/sync-single-settings-bar` keeps one general Sync Settings progress bar.
