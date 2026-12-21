# statistics (`/statistics`) — spec

> **What:** statistics for the selected profile, player or band. **Read when:** changing guard behavior, selected-account data or profile navigation.

## Rules

1. **R1. Guard `selection`.** No player or band selection redirects to Songs. A player renders `PlayerPage` with `accountId={player.accountId}`; a selected band renders `BandPage` with `statisticsBand={selectedBand}`. This is not a third renderer. Source: `FortniteFestivalWeb/src/App.tsx:48-51,94-105`; `FortniteFestivalWeb/src/components/page/RouteGuards.tsx:19-26`.
2. **R2. Player mode.** The selected player's data comes from `PlayerDataContext`; an arbitrary `/player/:accountId` instead uses its own query. The page shares overall/global statistics, visible-instrument statistics, Top Songs and Bands, plus profile selection/navigation behavior from [player-profile](../player-profile/spec.md). The web still calls player stats and may use fallback rankings; natives must not call the write-capable stats endpoint. Source: `FortniteFestivalWeb/src/pages/player/PlayerPage.tsx:38-70,103-185`; `FortniteFestivalWeb/src/pages/leaderboard/player/components/PlayerContent.tsx:443-535`.
3. **R3. Band mode.** The selected band is passed directly as team context; it does not require an `accountId` lookup. The page obtains ranking context, 30-day rank history and song previews; it shares Members, Summary, Statistics, Rank History and Songs with [bands](../bands/spec.md) and [band-detail](../band-detail/spec.md). Web band selection action is distinct from native selection: no native platform persists a selected band yet. Source: `FortniteFestivalWeb/src/pages/band/BandPage.tsx:78-132,222-228,385-418,497-514`.
4. **R4. Identity and gates.** Never show another account's validated payload when the selected account changes. A visible-chart Settings change reaggregates the current profile; a hidden chart cancels held reads. A selected player's availability, syncing or failure is not a missing-score success. Native selected-band support remains distinct from the web; do not add a new service read to bridge it. Shared policy: [service safety](../../platforms/service-safety.md), [experimental-ranks](../../patterns/experimental-ranks.md), [load-transition](../../patterns/load-transition.md).
5. **R5. Pinned delta.** The `47090ef1` and `c9e5fba` route trees already select PlayerPage versus BandPage identically. Pinned `PlayerPage.tsx` gates First Run on startup entrance completion (`:24-55,229-232`); the band page is unchanged. No platform certification is implied.

## Accessibility and identifiers

Reading order follows the selected mode's shared page: viewed account header and actions → global statistics → instrument/chart data → Top Songs → Bands; band mode: Members → Summary → Statistics → Rank History → Songs. Contract: `fst.statistics.*`; player-mode IDs also use `fst.player.*`; band-mode sections use `fst.bands.*`.

## Test matrix

Anonymous redirect; player and band selection; replacing the selected account; publication and chart changes; loading/error/syncing; safe player/band data; Back and large text.
