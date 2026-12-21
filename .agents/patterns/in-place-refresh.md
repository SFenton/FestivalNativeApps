# Silent in-place refresh

> **What:** coherent publication and sync updates preserve mounted Apple content. **Read when:** a background update changes rows, cards, counts, or nested data.

Status: **current**, 2026-12-17. Provenance: operator WS-7; [load transition](load-transition.md) R9.

## Rules

- **R1. Keep coherent content mounted.** Initial loads, explicit user-intent changes and empty/error recovery retain standard load transitions. A coherent publication update never remounts a page or starts a whole-page spinner.
- **R2. Observe only requested domains.** `SyncRefreshToken` is an ordered revision vector. Publication and songs are distinct; Shop, selected-player scores, selected-band scores and offline data are independently observable. UIKit uses two-phase `observe(track:apply:)` with `Equatable` model snapshots: track reads only owned domains; apply diffs and updates mounted views outside observation tracking. Never read shell chrome or Quick Links from a consumer's tracking closure.
- **R3. Preserve provenance.** Songs and score views adopt only coherent matching publications and score observations. A failed read retains the prior coherent data and its paused disclosure; never project newer Shop badges or scores onto older catalogue rows.
- **R4. Animate differences, not entrances.** In-place motion uses a 200 ms value crossfade and 280 ms layout change; Reduce Motion, inactive scenes without Keep Fades, and disabled fades suppress motion without losing the anchor.
- **R5. Defer interaction.** A reader tracking, dragging, decelerating, refreshing or holding a sheet defers adoption; settle flushes only the newest snapshot. `UKInPlaceRefreshGate` coalesces by key, preserves insertion order and retries bounded native settle flags; fetched data and concurrent render requests share an adoption key without dropping either.
- **R6. Diff logical identities.** Use stable semantic IDs and reconfigure only changed items; a cell-class swap is the only authorized reload. Retain a leading anchor and clamp restoration to 0.5 pt drift; never replay an entrance on reuse.
- **R7. Preserve focus silently.** Normal refresh posts no VoiceOver notification. A deleted focused logical ID moves focus once to the nearest surviving sibling. Chunked board rows are unchunked for VoiceOver.
- **R8. Reconcile mounted stack cards.** Reuse stable IDs and update surviving views in place; never fade a whole profile or replay a card's entrance.
- **R9. Keep fallback opt-in explicit.** `PublicationRefreshBoundary` retains its spinner/remount only for `adopt == nil` and `prepareAndAdopt == nil`; migrated screens explicitly opt in.
- **R10. Retain on failure.** A failed background fetch never clears coherent rendered data or enables the page-wide reload gate. User-intent changes may still show a standard load transition.

## Canonical implementation

| Platform | Canonical owner | Consumers |
|---|---|---|
| Apple | `FestivalCore/InPlaceRefreshPolicy.swift` (`InPlaceRefreshMotion`, `InPlaceDiffPlan`), `FestivalCore/SyncRefreshDomain.swift`, `FestivalUI/Common/InPlaceRefresh.swift`, `FestivalUI/Common/PublicationRefreshBoundary.swift`, `FestivalUI/UIKit/Common/UKInPlaceRefresh.swift` (`UKInPlaceRefreshGate`, `UKSyncRefreshObserver`), `FestivalUI/UIKit/Common/UKIdentityReuse.swift` | macOS data roots and pushed routes; UIKit data surfaces and native collection/stack hosts |
| Android | Follow-up: native diff and retained list policy | Cross-platform debt, not an Apple copy |
| Windows | Follow-up: native diff and retained list policy | Cross-platform debt, not an Apple copy |

## Decision and platform guidance

**Agent decision (WS-7, 2026-12-17):** the operator mandated “eliminating whole-page reloads on Songs and all other pages during background sync/publication updates in favor of silent, in-place animated component refreshes”. Option A retains R9 remounts; B silently reconciles coherent mounted content; C remounts only when data is incoherent. Chose B plus C's explicit incoherence fallback: the operator decision supersedes R9 for Apple coherent surfaces, while R2/R4 and the fallback remain. HIG Motion: “Add motion purposefully; gratuitous or excessive animation distracts and can cause physical discomfort” (**should**); HIG Accessibility: “Be cautious with fast-moving and blinking effects” (**should**); HIG VoiceOver focus guidance permits moving focus when a focused item disappears (**must**), never for normal silent refresh. The existing UIKit fade curve and native collection batch timing supply the two durations. `Supersedes:` `load-transition.md` R9 on coherent Apple surfaces only.

## Guards

- `in-place-refresh/no-reload-data`
- `in-place-refresh/no-unauthorized-reload-items`
- `in-place-refresh/no-pub-rev-in-loadkey`
- `in-place-refresh/uikit-two-phase-observe-common`
- `in-place-refresh/uikit-two-phase-observe-quick-links`
- `in-place-refresh/uikit-two-phase-observe-root`
- `in-place-refresh/uikit-two-phase-observe-song-detail`

## Tests

Use the core diff/motion tests, session revision isolation and retained error tests, UIKit identity/settle/VoiceOver tests, and SwiftUI boundary fallback and silent-adoption tests. UI journeys must retain row identity and scroll anchors.
