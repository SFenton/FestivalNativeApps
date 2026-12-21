# Star rating — macOS

> **What:** native inline score artwork and VoiceOver. **Read when:** rendering ratings on an AppKit score row, suggestion or profile tile. [Shared spec](spec.md).

- `AKStarRating` uses `StarRating.display` and the bundled white and gold assets. `StarRating.scoreLabel` omits missing and nonpositive scores, uses “1 star” for one and “5 gold stars” for six or more. A decorative first-run example may explicitly request the defensive one-star minimum; an earned score may not.
- The enclosing action or static row owns the accessible rating once. Its `<row-id>.stars` decoration is neither a hit target nor a separate accessibility stop. Reusing a row for an unrated score removes the images and the spoken count. HIG `accessibility.md` (should): describe essential information; `color.md` (should): do not rely on color alone.
- On solo song boards the shared `LeaderboardRowColumns` width gate controls the visible artwork, not the spoken rating. Band scores and player history retain the artwork at narrow widths. Measure the largest strip with the other [board columns](../../patterns/leaderboard-row.md), including the pinned row. Song Detail's instrument preview does not add a column; its band previews use the inline strip.
