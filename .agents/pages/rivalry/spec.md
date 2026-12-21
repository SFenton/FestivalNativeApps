# rivalry (`/rivals/:rivalId/rivalry`) — spec

> **What:** the full song list for one head-to-head rival category. **Read when:** changing category routing, comparisons or reading order.

## Rules

1. **R1. Guard `player`; inputs are `rivalId` and `?mode=`.** The default is `closest_battles`; known modes are `closest_battles`, `almost_passed`, `slipping_away`, `barely_winning`, `pulling_forward`, `dominating_them`. An unknown mode uses the raw mode as title and has no category rows. Navigation state supplies song scope, `allowLiveFallback`, leaderboard source/instrument/rank, and optional name; absent song scope derives from Settings. Source: `FortniteFestivalWeb/src/App.tsx:86-93`; `FortniteFestivalWeb/src/components/page/RouteGuards.tsx:9-17`; `FortniteFestivalWeb/src/pages/rivals/RivalryPage.tsx:38-115`.
2. **R2. Data is the same comparison as Rival Detail.** Song mode fetches all eligible scopes through the combined detail helper; leaderboard mode requests that instrument/rival/metric. Keep the freeze and `rivals/all` recovery rules in [rival-detail](../rival-detail/spec.md); never send selected-profile headers. Data is then categorized locally, and only the selected mode's songs render. Source: `FortniteFestivalWeb/src/pages/rivals/RivalryPage.tsx:76-139`; [service safety](../../platforms/service-safety.md).
3. **R3. Layout and navigation.** The page title is the category, followed by a View Profile action when a name is available and the platform has room. Empty/missing category shows the no-songs state; each row opens Song Detail and keeps its song/chart identity. Returning to Rival Detail preserves scope and position. Web mobile Quick Links are per-song; native cross-platform correction: no Quick Links for this single list (owner #545); View Profile is its only page tool. Source: `FortniteFestivalWeb/src/pages/rivals/RivalryPage.tsx:142-245`; [rival-rows](../../patterns/rival-rows.md), [back-keeps-place](../../patterns/back-keeps-place.md).
4. **R4. Pinned delta.** `RivalryPage.tsx` is identical in `47090ef1` and `c9e5fba`; the route/guard and categories are unchanged. The native single-list Quick Links correction remains intentional, not a web delta.

## Accessibility and identifiers

Reading order: Back → category title → View Profile, when shown → song rows in category order, with art decorative and player/rival data spoken. Contract: `fst.rivalry.*`; native title identifier `fst.rivalry.title`; web mobile Quick Links prefix `rivalry`. No row or page certification follows from this spec.

## Test matrix

Guard; each known mode and unknown mode; empty/error/freeze; Settings-derived and forwarded scope; leaderboard mode; row identity; profile and Back; large text and no native Quick Links.
