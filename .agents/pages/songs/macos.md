# Songs — macOS notes

> **What:** macOS-specific Songs behavior. Behavior: [spec.md](spec.md); iPhone: [ios.md](ios.md).

- SwiftUI Songs owns publication refresh through `PublicationRefreshBoundary`. `SongsVisibleInputs` is frozen in a non-observable rendered box only while the shown and session revisions match and the page is not in a manual refresh.
- An equal post-commit projection adopts silently through the boundary's synchronous `adopt` hook: `PublicationRefreshTransition.generation` does not change, so the `List`, scroll, cells and focus stay mounted with no fade, spinner, page anchor or announcement.
- A visible change runs R9 immediately. SwiftUI Songs does not defer for scroll because its rows derive from the live session; waiting could expose a paused/reordered projection. The macOS 14 floor has no `.onScrollPhaseChange`.
- Same-publication equal payloads update provenance without `catalogRevision`, artwork reconciliation or row work (load-transition R18).
- HIG `motion.md`: omit motion that communicates no state change; `loading.md`: show current content as soon as possible; `focus-and-selection.md`: do not move focus without a perceivable reason.
