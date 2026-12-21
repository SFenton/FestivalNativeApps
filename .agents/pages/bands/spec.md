# bands (`/bands`) — spec

> **What:** the band lookup landing and contextual band route. **Read when:** changing band lookup, selected-profile navigation or band detail fallback.

## Rules

1. **R1. Guard `none`.** The web maps `/bands` and `/bands/:bandId` to the same `BandPage`. Without a band ID or a valid `?bandType=&teamKey=` context, `/bands` shows "Band not found" with the missing-ID message; it does not render a distinct search field. `?accountId=` with team context allows a player-bands lookup; `?names=` supplies a fallback title. Source: `FortniteFestivalWeb/src/App.tsx:121-123`; `FortniteFestivalWeb/src/pages/band/BandPage.tsx:78-132,156-170,477-495`.
2. **R2. Lookup and safety.** The web resolves team context from account bands or band ranking, then may replace with `/bands/:bandId` carrying context and names. A raw ID without team context calls band detail. Natives must not call `/api/bands/{bandId}` or the bare team-ranking GET; resolve through `/api/rankings/bands/{bandType}?teamKey=` and preserve type/team key through navigation. Band search by member name is read-only only where the #320 deployment is present, using the [service safety](../../platforms/service-safety.md) allowlist; it belongs to global search's Bands/All scopes and profile scopes, never the players-only Find Rival picker. Source: `FortniteFestivalWeb/src/pages/band/BandPage.tsx:94-165,205-220`.
3. **R3. Native landing correction.** The existing native landing has no search field: a selected player sees "Your Bands" to Player Bands; Band Rankings links open Duos/Trios/Quads. It is not a web search field or recent-lookup list; global search covers member-name lookup. Keep that distinction explicit rather than treating a native landing as web certification. Source for the web lookup boundary: `FortniteFestivalWeb/src/pages/band/BandPage.tsx:156-170`; native identifiers: `fst.bands.screen`, `fst.bands.your-bands`, `fst.bands.rankings.<bandType>`.
4. **R4. Contextual detail and navigation.** Once resolved, the shared Band page renders Members, Summary, Statistics, Rank History and Songs; members open Player Profile, rankings actions open Band Rankings, and a selected-band action opens Statistics on web. The web's Back fallback uses account context → Player Bands, band type → Band Rankings, otherwise Leaderboards. Source: `FortniteFestivalWeb/src/pages/band/BandPage.tsx:316-358,385-418,497-514,565-690`; `FortniteFestivalWeb/src/App.tsx:323-330`; [band-detail](../band-detail/spec.md).
5. **R5. Pinned delta.** `BandPage.tsx` is identical in `47090ef1` and `c9e5fba`. The route still points at `BandPage`; global search's safe-band policy and native landing are separate from this web revision.

## Accessibility and identifiers

Reading order (native landing): Back → title → Your Bands (when selected) → Duos/Trios/Quads Band Rankings → explanatory copy. Contextual detail follows [band-detail](../band-detail/spec.md). Contract: `fst.bands.*`; web detail IDs include `band-section-members|summary|statistics|rank-history|songs`.

## Test matrix

No context/missing ID; player vs band context; safe team lookup; raw ID failure; global Bands/All search; landing with/without player; ranking links; detail and Back fallback; large text.
