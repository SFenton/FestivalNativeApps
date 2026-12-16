# all-rivals (`/rivals/all`) — semantic spec

> **What:** the selected player's full rival list for a song, leaderboard,
> combo or common scope. **Read when:** changing the route, list, row copy,
> section chrome or navigation on any platform.

## Rules

1. **R1. Preserve the typed scope and player guard.** The route carries the
   selected song, leaderboard metric, combo or Settings-derived common scope.
   A page without a selected player shows the shared Choose Profile state.
2. **R2. Split loaded rows by direction.** Keep `above` rows under **Ahead**
   (`id = ahead`) and `below` rows under **Behind** (`id = behind`), in that
   order. Omit an empty bucket and its heading.
3. **R3. Compose one card per bucket.** Every row in Ahead/Behind belongs to
   one rounded grouped card with hairlines only between its rows. Never draw a
   card per row or add columns to this page. Follow
   [rival-rows R6](../../patterns/rival-rows.md).
4. **R4. Pin the direction heading.** Use the platform's canonical
   sticky-section implementation from
   [section-headers](../../patterns/section-headers.md). The heading is a
   level-two landmark with
   `fst.all-rivals.section.ahead` or
   `fst.all-rivals.section.behind`.
5. **R5. Add two-section Quick Links.** Ahead then Behind use the native
   up/down glyphs. Show the chooser only when both buckets are populated.
   Follow [quick-links R3/R12](../../patterns/quick-links.md).
6. **R6. Keep row behavior shared.** Rival status chips capitalize `Ahead` and
   `Behind`, while VoiceOver/TalkBack/Narrator and longer summary prose stay
   lowercase. Selecting a row preserves its scope and the platform's split-pane
   or push behavior.
7. **R7. Preserve page states and title chrome.** Loading, failure/retry,
   unknown scope and No Rivals states remain full-page states. The scope title
   and subtitle are page chrome, not extra section headings.

## Identifiers

- Page: `fst.all-rivals.*`; preserve existing title, pinned-title, list, row,
  subtitle and state identifiers.
- Sections: `fst.all-rivals.section.ahead` /
  `fst.all-rivals.section.behind`.
- Windows pinned copy: `fst.all-rivals.section-header`.

## Platform notes

- [Apple UIKit/iOS/iPadOS/Duo](ios.md)
- [Android](android.md)
- [Windows](windows.md)
