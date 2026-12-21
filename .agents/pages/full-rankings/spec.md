# full-rankings (`/leaderboards/all`) — spec

> **What:** paginated solo, combo and family global rankings. **Read when:** changing board scope, metrics, selection or pager behavior.

## Rules

1. **R1. Guard `none`.** `?instrument=` defaults to `Solo_Guitar`; a recognized `?combo=` takes precedence over a recognized `?family=`. `?rankBy=` overrides saved Rank By; `?page=` is 1-based and defaults to 1. Instrument and metric changes reset page 1 and scroll top; `combo`/`family` scope keeps its route parameters. The web asserts any nonempty instrument string as the instrument type; it does not validate that string here. Native routes are typed. Source: `FortniteFestivalWeb/src/App.tsx:119`; `FortniteFestivalWeb/src/pages/leaderboards/FullRankingsPage.tsx:69-172`.
2. **R2. Data and safety.** Board and selected-player ranking use instrument, combo or solo-family reads with the metric and page size; selected-band member/solo footers and band ranking are separate. The page may retain prior rows for the same scope/metric while fetching. Keep native reads in [service safety](../../platforms/service-safety.md); never send selected-profile headers, never call the bare band-team ranking GET, and do not interpret a freeze 503 as empty. Source: `FortniteFestivalWeb/src/pages/leaderboards/FullRankingsPage.tsx:173-265`.
3. **R3. Pagination and spotlight.** The board uses `LEADERBOARD_PAGE_SIZE`; total pages derive from `totalAccounts`. Arrow Left/Right change page; out-of-range navigation is bounded. The selected player is pinned when available, including when in the current page. Selected-band solo footers can rotate member rankings; combo/family or band-context footers link to the appropriate profile. The web's `PaginatedLeaderboard` owns the common pager/empty/loading presentation. Source: `FortniteFestivalWeb/src/pages/leaderboards/FullRankingsPage.tsx:283-330,455-562`; [leaderboard-row](../../patterns/leaderboard-row.md).
4. **R4. Anonymous native correction.** Production rankings may include an empty `accountId` and no `displayName`. Every platform must decode it, show "Unknown User", make it non-interactive and give it a unique list identity; never reject the board. The web page's generic name fallback is not evidence for dropping the row.
5. **R5. Pinned delta.** `FullRankingsPage.tsx` is identical in `47090ef1` and `c9e5fba`. The previous native anonymous-row correction remains required; it is not a web-source delta.

## Accessibility and identifiers

Reading order: Back → scope title/metric → board rows → selected footer → pager left to right; native board rows share one plan per section. Contract: `fst.rankings.*` / `fst.full-rankings.*`; web: `combo-ranking-title-icons`, `selected-band-member-footer`. Shared rules: [leaderboard-row](../../patterns/leaderboard-row.md), [experimental-ranks](../../patterns/experimental-ranks.md).

## Test matrix

Instrument/combo/family; default/invalid metric; first/middle/last pages; selected in/out of page; selected-band members; anonymous row; empty/error/freeze; arrow navigation; scope and page return; large text.
