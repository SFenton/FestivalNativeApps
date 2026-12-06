# Songs Sort (`fst.songs.sort`) — spec

> **What:** platform-neutral Sort modes, ordering, Shop sections and draft semantics. **Read when:** changing Songs sorting on any platform. Platform notes: [ios.md](ios.md) · [ipados.md](ipados.md).

Source: `FortniteFestivalWeb/src/pages/songs/SongsPage.tsx:554-584,1112-1150`, `src/pages/songs/modals/SortModal.tsx:44-213`, `src/components/modals/Modal.tsx:29-68`, `src/hooks/data/useFilteredSongs.ts:209-323`, `src/pages/songs/songQuickLinks.ts:55-115,205-218`, `src/utils/songSettings.ts:16-50`.

## Ordering and availability

- Sort runs after query matching and instrument filtering. Ascending default.
- Title/Artist from the catalogue; missing `year` / `durationSeconds` sort as zero. Catalogue-mode ties use title in both directions (natives add a stable `songId`).
- Item Shop: requires a validated feed from the **same observed publication** (including a known-empty feed). Ascending puts members first, descending last; ties title → artist → year → `songId`. Never infer empty membership from a failed feed.
- A selected player adds **Has FC** and **Last Played** to Sort Mode. Filtered Instrument Sort Mode follows the web order: **Score, Percentage, Percentile, Stars, Season, Intensity, Difficulty, Max Score %, Max Score Diff**. The first seven are hidden by their Settings metadata toggles; the two max-score modes are always offered with a player and one chart.
- Has FC uses the explicit chart when filtered, otherwise the first Settings-visible chart. Last Played uses the explicit chart when filtered, otherwise the newest play across visible charts. Missing, 202, 403 or publication-mismatched score inputs pause instead of becoming "no score".
- Score-family missing values sort last ascending and first descending. Intensity, max-score modes and unfiltered Last Played put measurable values first in both directions.
- Item Shop ties use the filtered chart's score before title → artist → year; with no chart they use the catalogue tie chain.
- Single-chart modes reset to Title A–Z when the chart is cleared. Player deselection also resets every player or single-chart mode, including Intensity.

## Sections

| Mode | Quick-link buckets |
|---|---|
| Has FC | FC / No FC / No Score |
| Last Played | Today / This Week / This Month / This Year / Older / Never Played |
| Percentage | 100% / 99% / 98% / 95–97% / 90–94% / <90% / No Score |
| Season | `S<n>` / No Season |
| Intensity | 1…7 / Unknown Intensity |
| Difficulty | Easy / Medium / Hard / Expert / Unknown Difficulty / No Score |
| Max Score % | 100% / 99%+ / 98%+ / 95%+ / 90%+ / <90% / Max Score Unavailable / No Score |
| Max Score Diff | At Max / <1k / <5k / <10k / <25k / <50k / 50k+ / Max Score Unavailable / No Score |

The active sort's row field leads. Max-score sorts show `score / max` and append a percent or signed difference pill; Last Played appears only under Last Played regardless of its metadata toggle.

## Shop sections

Sorted rows group by first-seen bucket: **Leaving Tomorrow**, **In Shop**, **Not In Shop** (a Leaving offer is never also In Shop). Headings only when ≥2 buckets are non-empty; within-bucket order preserved. Mirrors `buildSongQuickLinkSections` without the quick-link rail.

## Draft semantics

| Action | Behavior |
|---|---|
| Open | Current applied mode/direction; Apply disabled |
| Choose mode/direction | Draft changes; list unchanged until Apply |
| Cancel | Unchanged → close; changed → confirm discard |
| Reset | Restore defaults **in the draft**; Apply still required |
| Relaunch | Applied mode/direction restored |
| Shop hidden / feed unavailable | Hide removes the Shop choice; saved Shop sort **pauses** (Title order in the saved direction, visible notice) and resumes when valid membership returns; a failed refresh with retained matching data keeps sorting with an error notice |

On Apple, picking a usable mode or direction and Reset apply immediately, per [catalogue-sort](../../patterns/catalogue-sort.md) R4–R5. Close neither applies nor discards a draft.

## Item Shop consumer (#379)

The Item Shop page reuses this control; it is not a second sort mechanism. The rules both consumers share (one sort UI, one comparator, Reset and trigger state, separate persistence, one order for every layout, the Duration pause) and the #379 web decision are the [catalogue-sort](../../patterns/catalogue-sort.md) pattern; this section is the control-level summary. Modes are the four catalogue sorts only: **Title, Artist, Year, Duration** (no Item Shop, Has FC, Last Played or instrument modes: the page lists only Shop songs and has no player context). Ordering, missing-value and tie rules are the Songs ones above (Duration comes from a catalogue of the feed's publication; a catalogued offer without one sorts as zero, and a failed or older catalogue pauses Duration to title order with `fst.shop.sort-paused`, catalogue-sort R7). Grid and list share the order; filters apply before the sort. The choice applies live like Songs, Reset restores Title ↑, and it persists on its own (independent of the Songs sort, and kept when the player is cleared, since none of its modes need a player). The button shows the applied summary (`Duration ↓`) and is marked when it differs from Title ↑. IDs `fst.shop.sort{,.mode,.direction,.reset}`, `fst.shop.sort-paused`, page notes per platform. Web: the #379 agent decision (option B, owner may override; [catalogue-sort](../../patterns/catalogue-sort.md#decision-item-shop-sorts-on-native-and-web-379)) gives the web Shop the same four modes through `ShopSortModal`, built from its Songs `SortModal` pieces (SFenton/FortniteFestivalLeaderboardScraper#175, merged).

## Accessibility and IDs

Announce Sort Songs, mode choices, direction, Reset, Cancel, Apply; selection and disabled Apply perceivable. IDs `fst.songs.sort{,.mode,.direction,.reset,.cancel,.apply}`, `fst.songs.sort-paused`, `fst.songs.shop-section.*`.

## Consumers

The Item Shop sort (#379) reuses this control's UI and catalogue comparator with the Title, Artist, Year and Duration modes only: [shop/spec.md](../../pages/shop/spec.md#sort-native-and-web-agent-decision-379). Rules shared by both consumers (one sort UI, one comparator, direction section, Reset, saved per page): the [catalogue-sort](../../patterns/catalogue-sort.md) pattern.
