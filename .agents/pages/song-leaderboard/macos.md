# Song leaderboard — macOS

> **What:** native solo song board rules. **Read when:** changing a Mac song leaderboard.

- Use the [shared in-page marquee](../../patterns/song-header.md) for standalone song identity. HIG `motion.md` requires optional motion and `typography.md` recommends avoiding large-text truncation.

- The native song board keeps song title and artist above the chart; it owns 25-row paging, a selected score footer and safe Retry. The selected footer jumps off-page and opens Statistics on-page; other rows open their player.
- Use the catalogue’s current season for the “Current season” label in solo rows and the selected footer. With no matching season, announce the known positive season normally; never invent a missing season. HIG `accessibility.md` (should): give the same meaning to visible and spoken metadata.
- At 520 pt and wider, invert the current season's native pill and outline older seasons; below the breakpoint the season is not drawn. A full combo uses a gold skewed accuracy outline; when accuracy is missing, draw "FC" and speak "Full combo; accuracy unavailable" without a second FC stop. HIG `color.md` (should): do not rely solely on color; `labels.md` (should): keep labels short and meaningful.
- Require a matching selected score observation and use the board's active leeway with `InvalidScorePolicy.filtered`. Display the valid alternate and navigate by its rank; omit the footer when the score drops or has no usable rank. A change of filter retires the old content before the next read.
- During a pending page read, a score refresh updates only the pinned row. A failed or syncing index removes the button and its action immediately; a matching available index may restore it without redisplaying the previous page.
- A same-board page failure keeps the known pager after the error and Retry, without retaining old scores or a pinned action. Retry requests the failed page and the user can select another page instead. First-load failures have no pager. HIG `references/hig/feedback.md` (should): keep recovery next to the failed content.
- A changed publication re-resolves the song by stable ID, retaining the active page without replaying a consumed focus request. An absent song stays explicitly unavailable without popping; a failed resolution keeps Retry.
- Standalone, the [shared board heading](../../patterns/song-leaderboard-header.md) opens Song Detail. HIG `designing-for-macos.md` (should): support keyboard and pointer input. Beside Song Detail, only the chart and optional positive total appear; no song action repeats.
- `AKSongLeaderboardViewController` uses `AKRankingTable` and `AKRankingsPager`. HIG `references/hig/lists-and-tables.md`: "Provide appropriate selection feedback"; shared [song leaderboard header](../../patterns/song-leaderboard-header.md) and [leaderboard row](../../patterns/leaderboard-row.md).
- HIG `references/hig/typography.md`: keep text legible and adapt to all font sizes (must); `references/hig/lists-and-tables.md`: provide appropriate selection feedback (should). The in-page title wraps at larger text sizes and narrow split widths; a standalone title stays on one line at standard size.
