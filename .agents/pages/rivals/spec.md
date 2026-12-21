# rivals (`/rivals`) — spec

> **What:** the selected player's song and leaderboard rival hub. **Read when:** changing scopes, tabs, previews, rival search or navigation.

## Rules

1. **R1. Guard `player`.** The web redirects to Songs when there is no tracked player; a selected band does not satisfy it. The route's own no-player message is defensive. `?tab=leaderboard` selects Leaderboard; default is Song. `?rankBy=` is used only on Leaderboard and is coerced to supported metrics when Experimental Ranks is off. Source: `FortniteFestivalWeb/src/App.tsx:48-51,62-69`; `FortniteFestivalWeb/src/components/page/RouteGuards.tsx:9-17`; `FortniteFestivalWeb/src/pages/rivals/RivalsPage.tsx:58-96`.
2. **R2. Scope and ordering.** Fetch each Settings-visible instrument and the optional combo/Pro Drums family scope. The Common Rivals intersection requires at least two loaded instruments and a rival present in every loaded chart; direction is a majority vote, ties above, with the best shared-song summary and rival-score descending within each direction. The page waits for eligible scopes. Previews take up to three above then three below for Common, combo, and each chart, in that order; empty sections disappear. Source: `FortniteFestivalWeb/src/pages/rivals/RivalsPage.tsx:117-235,269-302,479-610`.
3. **R3. Find Rival and navigation.** The header action opens a players-only search; selecting a player opens Rival Detail with Settings scope and `allowLiveFallback: true`. Hub rows open Rival Detail with their scope, not a guessed row instrument; Common currently carries the derived `combo`, and native hub rows must preserve their Settings scope as corrected in [rival-detail](../rival-detail/spec.md). Section headers and View All open All Rivals for Common, combo or that instrument. Song/Leaderboard toggles in place; the Leaderboard tab has its own metric and content. Source: `FortniteFestivalWeb/src/pages/rivals/RivalsPage.tsx:255-269,397-476,485-620`.
4. **R4. Network and native correction.** Use the allowed pure rivals-list and `rivals/all` reads; do not send selected-profile headers. Find Rival is players-only and must never call band search. A failure in a chart is explicit, never an empty intersection; a native retry is scoped to the failed card, preserving settled results. A returning page with unchanged inputs keeps rows, selection and scroll. Source: `FortniteFestivalWeb/src/pages/rivals/RivalsPage.tsx:119-160`; [service safety](../../platforms/service-safety.md), [rival-rows](../../patterns/rival-rows.md), [back-keeps-place](../../patterns/back-keeps-place.md).
5. **R5. Pinned delta.** `c9e5fba` replaces "See All" with `common.viewAll` and gives each hub View All Rivals CTA a section-qualified accessible name (`viewAllCtaName`); it also marks the instrument header icon decorative. The `47090ef1` page has the same scopes, previews and routing. Source: `FortniteFestivalWeb/src/pages/rivals/RivalsPage.tsx:493-605`; `FortniteFestivalWeb/src/utils/viewAllCtaName.ts:1-10`. Follow [view-all-cta](../../patterns/view-all-cta.md), including visible "View All" and label-first spoken names.

## Accessibility and identifiers

Reading order: page/tab controls and Find Rival → populated Common, combo, chart cards → each card's rows then its View All action. Quick Links, when available, use the same populated order. Contract: `fst.rivals.*`; web: `rivals` Quick Links prefix. No band selection or unproven empty intersection is an eligible rival state.

## Test matrix

Anonymous/band/player guard; Song/Leaderboard; metric gate; 0/1/2+ charts; intersection, failed chart and retry; Find Rival; Common/combo/chart row and View All; return position; accessible names and large text.
