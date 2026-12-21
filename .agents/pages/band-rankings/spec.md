# band-rankings (`/leaderboards/bands/:bandType`) — spec

> **What:** the paginated global band board with combo and metric filters. **Read when:** changing band sizes, filter scope, spotlight or pager behavior.

## Rules

1. **R1. Guard `none`; `bandType` is a route parameter.** The web coerces a size and shows "band not found" when invalid; accepted sizes are Duos, Trios and Quads. `?page=` is 1-based; `?rankBy=` overrides saved Rank By; `?combo=` may override the applied global band combo, including explicit All when a matching global filter exists. The combo catalogue is read for a valid size and cached for ten minutes. Source: `FortniteFestivalWeb/src/App.tsx:120`; `FortniteFestivalWeb/src/pages/leaderboards/BandRankingsPage.tsx:41-148`.
2. **R2. Inputs and safety.** The board reads `getBandRankings` for size, combo, metric, page and the selected player's account ID or matching selected band's team key. Selection is a query item only, never a header. The native band search allowlist is separate; never use `/api/bands/{bandId}` or the bare `/api/rankings/bands/{type}/{teamKey}` (both may write). Use the public board with `teamKey` for safe detail resolution. Source: `FortniteFestivalWeb/src/pages/leaderboards/BandRankingsPage.tsx:151-198`; `FortniteFestivalWeb/src/api/client.ts:688-705`; [service safety](../../platforms/service-safety.md).
3. **R3. Transitions and data.** Metric/combo changes reset to page 1 and scroll top; a loaded page beyond the last is replaced with the last, bounded to at least 1; Left/Right arrows change page. `selectedBandEntry ?? selectedPlayerEntry` supplies the selected footer; a footer opens its Band page. Empty says no band rankings; failure is a parsed API empty/error state. The selected footer and pager are distinct from rows. Source: `FortniteFestivalWeb/src/pages/leaderboards/BandRankingsPage.tsx:76-145,194-229,294-363`.
4. **R4. Layout and order.** Header: band size + rankings title, optional total teams and filter/Rank By tools; then band rows, selected footer if any, then pager only when there is more than one loaded page. Row columns remain [leaderboard-row](../../patterns/leaderboard-row.md), not a page-specific implementation; [experimental-ranks](../../patterns/experimental-ranks.md) gates metrics. Source: `FortniteFestivalWeb/src/pages/leaderboards/BandRankingsPage.tsx:233-368`.
5. **R5. Pinned delta.** `BandRankingsPage.tsx` is identical in `47090ef1` and `c9e5fba`; band combo filters and pagination were already present. The native safety and grouping rules remain separate corrections.

## Accessibility and identifiers

Reading order: Back → size/title and filters → rows → selected footer → first/previous/info/next/last pager. A band row names members and its band score; selected status is spoken, not only purple. Contract: `fst.band-rankings.*`; web: `band-rankings-card-list`, `band-rankings-entry-{index}`.

## Test matrix

Each size/invalid size; page 1/middle/last/out-of-range; combo catalogue and explicit All; metric gate; anonymous/player/band selection; empty/error/freeze; footer and pager; arrow keys; large text.
