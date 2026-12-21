# compete (`/compete`) — spec

> **What:** the selected player's ranking and rival previews per supported scope. **Read when:** changing scope resolution, preview actions or rival drill-down.

## Rules

1. **R1. Guard `player`.** A missing tracked player redirects to Songs; a band selection alone is insufficient. Settings-visible instruments produce supported solo and combo scopes; each eligible family combo precedes its constituent charts. Source: `FortniteFestivalWeb/src/App.tsx:48-51,124-131`; `FortniteFestivalWeb/src/components/page/RouteGuards.tsx:9-17`; `FortniteFestivalWeb/src/pages/compete/CompetePage.tsx:84-115`.
2. **R2. Data and scope.** For each scope, fetch top ten rankings and the selected player's rank in `totalscore`, plus that scope's rivals. The web previews up to three above and three below; leaderboard previews include a separate selected-player row when outside the top. Leaderboards and Rivals are separate sections, in that order; only a failure of all leaderboard queries produces a page-wide error. Natives preserve independent rival failures and retry only failed reads on return. No selected-profile headers; use allowed public reads. Source: `FortniteFestivalWeb/src/pages/compete/CompetePage.tsx:96-194,305-475`; [service safety](../../platforms/service-safety.md).
3. **R3. Navigation.** A section header or View Full Leaderboards opens the scope's full board (instrument or combo); a Rivals header or View All Rivals opens All Rivals for that scope. Rows open player profiles; rival rows open Rival Detail with scope and name. Native owner-approved correction (#370): a separate outside-top "your rank" row opens the full board at that rank and reveals it, rather than opening the profile; an inside-top selected row still opens profile. Source: `FortniteFestivalWeb/src/pages/compete/CompetePage.tsx:213-240,333-465`; [leaderboard-row](../../patterns/leaderboard-row.md) R7.
4. **R4. States and order.** Keep no-visible-charts guidance explicit; do not fabricate boards. Scope cards keep empty/error states distinct, and do not expose a View All action when the corresponding data is unavailable. Quick Links name Leaderboards then Rivals; native populated-group policy is recorded in platform notes, not a new global certification. Source: `FortniteFestivalWeb/src/pages/compete/CompetePage.tsx:180-205,305-475`.
5. **R5. Pinned delta.** `c9e5fba` replaces "See All" with `common.viewAll`, qualifies the two bottom CTA accessible names with their scope via `viewAllCtaName`, and makes the scope's instrument icon decorative; `47090ef1` has the same scope and navigation. Source: `FortniteFestivalWeb/src/pages/compete/CompetePage.tsx:339-400,425-469,559-565`; `FortniteFestivalWeb/src/utils/viewAllCtaName.ts:1-10`; [view-all-cta](../../patterns/view-all-cta.md), [rival-rows](../../patterns/rival-rows.md).

## Accessibility and identifiers

Reading order: title/Quick Links → Leaderboards, each scope's heading, preview rows and View Full Leaderboards → Rivals, each scope's heading, preview rows and View All Rivals. Actions name their scope; selection and rank are spoken. Contract: `fst.compete.*`, `fst.compete.leaderboard-card.*`; web Quick Links prefix `compete`.

## Test matrix

Player/band/anonymous guard; no/one/multiple charts; combo precedence; selected in/out of top; empty/all-failed/partial failure and return retry; full board, All Rivals, rival detail, profile; large text and focus.
