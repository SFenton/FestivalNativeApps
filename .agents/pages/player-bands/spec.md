# player-bands (`/bands/player/:accountId`) — spec

> **What:** the paginated bands of a specific player. **Read when:** changing group filters, band rows or entry points.

## Rules

1. **R1. Guard `none`; `accountId` is the URL identity.** `?group=` accepts `all`, `duos`, `trios`, `quads`, defaulting invalid values to `all`; `?page=` is 1-based, default 1. Optional `?name=` names the title. Canonicalizing group/page replaces the URL, preserving name. Source: `FortniteFestivalWeb/src/App.tsx:121`; `FortniteFestivalWeb/src/pages/band/PlayerBandsPage.tsx:26-71`.
2. **R2. Safe read and pagination.** The web calls `getPlayerBandsList(accountId, group, page, 25)` and caches it for five minutes. The native public player-bands list is a pure keyless GET; a missing projection is an empty page, not a reason to rebuild state. `totalPages = max(1, ceil(totalCount / 25))`; a nonempty response beyond the last page corrects to the last. Group/filter changes reset page 1 and scroll top; page changes preserve group and name. Source: `FortniteFestivalWeb/src/pages/band/PlayerBandsPage.tsx:81-128`; `FortniteFestivalWeb/src/api/client.ts:553-560`; [service safety](../../platforms/service-safety.md).
3. **R3. Content and navigation.** The header uses name + title when `name` exists, then group and count. The group modal is a draft with Cancel/Reset/Apply; web Reset is All. Loaded cards name members, instruments and appearance count; tapping a row opens Band Detail with type/team key and account context so native detail need not call the blocked detail GET. The pager appears only when more than one page exists. Source: `FortniteFestivalWeb/src/pages/band/PlayerBandsPage.tsx:111-230`.
4. **R4. States and native correction.** Loading waits for the initial data; an error is a full-page failed-to-load message, and an empty group is explicit. Native landing/profile entries can open a seeded group; profile View All opens All and a group CTA opens that group. Apple uses a native segmented group picker instead of a modal (fixed four options); existing native `?name=` carry-through may be platform-specific, not a reason to drop web behavior. Source: `FortniteFestivalWeb/src/pages/band/PlayerBandsPage.tsx:164-230`; [leaderboard-row](../../patterns/leaderboard-row.md), [load-transition](../../patterns/load-transition.md).
5. **R5. Pinned delta.** `PlayerBandsPage.tsx` is identical in `47090ef1` and `c9e5fba`; `?name=`, group filtering and 25-row paging were already present.

## Accessibility and identifiers

Reading order: Back → title/subtitle → group filter → cards → pager. Cards expose members, instruments and appearances once and open the band; the pager reads first/previous/info/next/last. Contract: native `fst.player-bands.group-picker`, `fst.player-bands.row.<bandId-or-teamKey>`, `fst.player-bands.page-first|page-previous|page-info|page-next|page-last`; web `player-bands-card-grid`.

## Test matrix

All/each group; invalid group; first/middle/last/out-of-range; name present/absent; empty/error/loading; reset/apply/cancel; profile/landing entry; band row context and Back; large text.
