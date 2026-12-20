# Offline availability

> **What:** shared copy and CTA for explicitly synced offline surfaces. **Read when:** a surface cannot show committed offline data.

Status: **current**, 2026-12-17.

## Rules

- **R1.** Use `OfflineSyncAvailability.make(surface:reason:)`; titles and one actionable sentence are owned by `OfflineSyncCopy.swift`.
- **R2.** Publication provenance pauses precede committed snapshots; only an offline surface without either shows unavailable. The symbol is `wifi.slash`.
- **R3.** Disabled domains and excluded instruments offer `Open Sync Settings`; not-yet-synced data gives connection guidance without a Settings action.
- **R4.** Use `OfflineSyncUnavailableView` / `UKOfflineSyncUnavailableView` with the canonical service status, not an empty state. A page announces once; an inline state does not announce. The CTA stacks at AX sizes and is at least 44 pt.
- **R5.** HIG [Progress indicators](https://developer.apple.com/design/human-interface-guidelines/progress-indicators) and [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility) require stable, meaningful state and accessible actions.
- **R6.** The initial Songs consumer uses this outcome only when its catalogue read fails offline and no committed snapshot or publication pause exists. The canonical status provides `wifi.slash` for page and inline placements; the offline guard forbids duplicate type declarations, not calls to the canonical views.
- **R7.** A failed cold Songs page recovers from a committed live catalogue revision for the current publication, without a pending publication or stale disk snapshot. Keep the failed state until that boundary is satisfied; never project mismatched rows onto it.
- **R8.** Recheck committed catalogue provenance after any suspension before adopting rows; a rollover or pending publication observed during the wait invalidates the earlier candidate in both Apple renderers.
- **R9.** Structured offline data uses the canonical SQLite writer and separate reader gate. `offline-meta` owns only ledger keys; `subject_status:*` and `local:*` are never truncated. Offline engines never consult the artwork network gate or Album Art Sync preference.
- **R10.** `DataSourceRouter` is the Apple read boundary. Prefer fresh committed data, preserve stale committed data offline, and only live HTTP may advance the observed publication. A cold launch matches non-nil catalogue and related committed IDs; missing provenance never matches. Combo-filtered song band boards are live-only: an unfiltered committed board cannot stand in for them.
- **R11.** Canonical `ServiceStatusView` / `UKServiceStatusView` and their inline variants own all offline unavailability. The WS-5 wrappers delegate to them; never nest a second status. Full song solo and band boards are online-only: the calm unavailable state offers Retry only and never `View Top` or Top 200. Global rankings retain Top 200; their page 8 footers omit the boundary action, and a global deep link may offer `View Top 200`.
- **R12.** A leaderboard summary is not a selected subject pack. A 24-hour-lagged account without a profile-stat row is absent; never synthesize zero statistics. Non-selected profiles cannot switch identity offline, even when their live identity was previously proven. Gated score and percentile links keep their data, fixed chevron inset and accessibility element; only disclosure and activation disappear.
- **R13.** Online stale paged boards try live first; transport fallback re-evaluates offline. Exhausted boards clamp to a valid page; online leeway-truncated boards propagate the transport error instead of serving empty or truncated rows. Offline Song Detail solo `.preview` is the exception: render the valid filtered prefix (including an empty filtered state) plus an inline footnote naming the valid offline count and reconnect guidance, when a committed board exists. Full song boards remain online-only; global instrument/combo and band boards retain their existing behavior. `RankingSnapshotReconciliation` checks atomic post-read facts and permits one correction; if consecutive rollovers exhaust the one-reread budget with a mismatched page, it never adopts the wrong/empty page (falling through live online with `fallbackPage: nil`, or reporting unavailable offline / propagating transport error in fallback).
- **R14.** Ranking boards and Song Detail band previews use `RankingBoardDisclosure`: an online publication mismatch (comparing retained board provenance against `max(session.publicationId, session.unresolvedPublicationId)`) says updates are loading; offline or transport-fallback stale data uses `OfflineDisclosure` and only response-proven IDs. Negative player-rank 404s preserve verified or unverified provenance; an unverified negative never supplies a current rank or advances publication. UIKit cards, Full/Band Rankings, and Song Detail band previews react to committed/unresolved publication and connectivity, and empty cards retain their selected-player spotlight. HIG `references/hig/accessibility.md`: describe state for VoiceOver; `references/hig/designing-for-ios.md`: adapt to Dynamic Type.

## Canonical implementation

Apple: `OfflineSyncCopy.swift`, `OfflineRoutingPolicy.swift`, `DataSourceRouter.swift`, `OfflineSyncUnavailableView.swift`, `UKOfflineSyncUnavailableView.swift`, `ServiceStatusView.swift`, `UKStates.swift`, `OfflineSQLiteStore.swift`.

## Guards

- `offline-availability/offline-single-component`
- `offline-availability/sync-offline-guard`
- `offline-availability/meta-ledger`
- `offline-availability/offline-network-policy`
- `offline-availability/offline-local-publication`
- `offline-availability/offline-router-boundary`
