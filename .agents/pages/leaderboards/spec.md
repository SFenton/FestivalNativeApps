# leaderboards (`/leaderboards`) — spec

> **What:** the global rankings overview and selected-profile spotlight. **Read when:** changing solo/band cards, metrics, rank history or navigation.

## Rules

1. **R1. Guard `none`.** The overview is public. `?rankBy=` overrides saved leaderboard Rank By; apply saves and replaces the URL, scrolling to top. A selected band coerces to band-supported metrics; otherwise normal player metrics apply. Experimental Ranks gates the metric action and unsupported metric fallback. Source: `FortniteFestivalWeb/src/App.tsx:118`; `FortniteFestivalWeb/src/pages/leaderboards/LeaderboardsOverviewPage.tsx:91-136`.
2. **R2. Inputs and queries.** Load top ten for each Settings-visible instrument and for Duos/Trios/Quads; band boards may carry selected account/team key and a combo filter. A selected player fetches per-instrument player ranks and history; a selected band fetches its own team rank and member ranks. Page-wide loading waits for cards and applicable history/member reads; all failed boards produce a parsed full-page error, while a single failed board remains independent. Use public rankings reads only; never use a selected-profile header or the bare band-team-ranking GET. Source: `FortniteFestivalWeb/src/pages/leaderboards/LeaderboardsOverviewPage.tsx:137-235`; [service safety](../../platforms/service-safety.md).
3. **R3. Order and navigation.** Selected-player Rank History comes first; a selected band's size is promoted ahead of the instrument grid, followed by remaining band sizes. Cards show top ten, selection/spotlight when applicable and a View All action to the corresponding full board; player and band rows open their profiles. Quick Links follow Rank History when present, promoted band, visible instruments, remaining bands; require at least two links. Source: `FortniteFestivalWeb/src/pages/leaderboards/LeaderboardsOverviewPage.tsx:282-386,431-485`.
4. **R4. Native rules.** Preserve row columns and spotlight/pager policy in [leaderboard-row](../../patterns/leaderboard-row.md); previews hide an extra footer when the selected player is already in the top rows. Independent Retry is scoped to the current metric, charts, selection and publication; a replacement must not be overwritten by an older read. The page is a data-backed dashboard, not a placeholder; docs alone do not certify it. See [view-all-cta](../../patterns/view-all-cta.md), [quick-links](../../patterns/quick-links.md), [load-transition](../../patterns/load-transition.md).
5. **R5. Pinned delta.** `LeaderboardsOverviewPage.tsx` is identical in `47090ef1` and `c9e5fba`; no change to overview data, metric or ordering. The shell's pinned startup/route-owner changes do not change this page's behavior (`FortniteFestivalWeb/src/App.tsx:790-807,1005-1019`).

## Accessibility and identifiers

Reading order: page/metric → rank history if present → each card's heading, rows and View All → next card. Spotlights are spoken as selection, never only color; failures are named and retryable. Contract: `fst.leaderboards.*`, `fst.leaderboards.loading`; web: `leaderboards-instrument-grid`, `leaderboards-promoted-band-section-stack`, `leaderboards-band-section-stack`.

## Test matrix

Anonymous/player/band; all/hidden charts; metric gate and saved metric; top ten/empty/one failed/all failed; selected in/out of top ten; promoted band and remaining sizes; history and Quick Links; Back; large text.
