# Band Rankings — macOS

> **What:** native band board rules. **Read when:** changing Mac Band Rankings.

- Duos, Trios and Quads share one native board. Band Size and Rank By publish the same actions in toolbar and menu; band metrics never offer Max Score.
- Changing size or metric retires the old selection, row actions and pager before loading. The heading and accessible table name follow the chosen size, even if the request fails. Retry loads the new board, never the old one.
- The first content line below the heading is the shared `RankingsCountText.rankedBands` total: `fst.band-rankings.ranked-count`. It is a single static-text AX element before the rows, including zero on an empty board; hide it while loading or failed, and show it when the current board commits. It is not a toolbar or pinned footer. HIG `references/hig/accessibility.md` (should): describe content for VoiceOver; `references/hig/typography.md` (should): maintain hierarchy when text scales.
- The 25-row pager stays below the rows, hides for a single page, and corrects out-of-range links without replacing the route. Roster rows open Band Detail with the known band type and team key.
- `BoardBottomChromeReadingOrderTests` verifies the native rows precede the pinned controls, Home/End reach both extremes of the current page, arrow-key selection stays above the pager, and Return opens the highlighted team. Expose each actionable row as enabled and report its actual keyboard selection separately from the selected account's rank.
- `AKBandRankingsViewController` uses `AKRankingTable` and `AKRankingsPager`. HIG `references/hig/lists-and-tables.md`: "Provide appropriate selection feedback"; shared [leaderboard row](../../patterns/leaderboard-row.md).
- The live experimental gate and metric preference share a domain; changing the gate reloads the effective metric without changing the selected size. The band board never offers Max Score.
