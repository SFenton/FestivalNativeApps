# Row text

> **What:** long primary text in UIKit list and card rows: song titles, artists,
> notification titles, player and rival names, band-member names, and score-row
> names. **Read when:** drawing or changing a UIKit row/card line that can contain
> more text than its column.

Status: **current**, 2026-11-27. Provenance: owner performance decision (no issue).
**Supersedes:** the UIKit row-name and row-title marquee rules dated before
2026-11-27; [song-header](song-header.md) is the explicit exception.

## Rules

1. **R1. Standard text truncates in place.** At ordinary text sizes every UIKit
   row/card primary line is one line, uses `.byTruncatingTail`, allows the
   system's default tightening, and never shrinks its font. The shared
   `UKRowLabel` supplies the font through `UKFont`, colour, line limit and
   truncation; rows do not configure these properties independently. Supporting
   descriptions (Settings rows and section headers) are not primary lines: they
   always wrap.
2. **R2. Accessibility text grows the row.** At the same
   `UKFont.isAccessibilitySize` threshold already used by each row, `UKRowLabel`
   switches to unlimited lines and word wrapping. Layout, estimated height and
   reuse behaviour stay with the row's existing plan, including detached
   collection-cell measurement. A row whose title shares a vertical stack with
   compressible siblings sets `UKRowLabel.keepsVerticalSize`, so a short row clips
   padding instead of its title (Notifications, 2026-12 R5).
3. **R3. Accessibility receives the whole string.** A visually truncated label
   keeps the complete `accessibilityLabel`; combined row controls continue to
   speak one full name in their reading order. Player names use a tail ellipsis,
   never middle truncation.
4. **R4. The song header is not a row.** In-page song identity and its compact
   pinned song title keep `UKMarqueeLabel` / `UKMarqueeSyncGroup`
   ([song-header](song-header.md) R2–R4). `UKMarqueeLabel(` is forbidden
   everywhere else in `FestivalUI/UIKit`.
5. **R5. Other platforms are out of scope.** This decision changes UIKit only.
   AppKit uses static list rows and reserves marquee motion for [song headers](song-header.md).
   Android and Windows keep their own pattern rules.

## Owner decision: UIKit rows stop marquing (2026-11-27)

Owner: "In the UIKit app, text in list rows no longer scrolls as a marquee. It is
one line, with the system's default tightening, then a tail ellipsis. This
applies to every list and card row... The song page header keeps its marquee."

| Option | What people see | Guidance and evidence | Trade-off |
|---|---|---|---|
| A. Keep row marquees | Long names scroll continuously; tapping a row opens the full detail | Reuses the web's motion but adds one animated compositor track per overflowing row | The physical iPhone Duo showed one Rankings name holding the compositor at 120 frames per second and 35% GPU at rest |
| **B. Tail-truncate UIKit rows (chosen)** | One-line tail ellipsis at standard size; full wrapping at accessibility sizes | Explicit owner choice; Apple guidance accepts list truncation when the detail is reachable (App Store Connect, "Larger Text evaluation criteria"; HIG `layout.md`, let rows grow at larger text sizes) | A long name is not wholly visible until detail or text enlargement |
| C. Wrap every standard-size row | Full text in the list at every size | HIG typography minimizes truncation as text grows, but does not require standard-size rows to grow | Changes standard row height, density and the measured reuse/estimate contract |

**Chose B.** The owner's explicit choice wins under the design precedence table.
A 30 fps marquee cap reduced the rest GPU figure from 35% to 16% on the physical
Duo but the owner chose not to ship the cap. Song identity remains one tap away
through the still-marqueeing song header.

**Agent decision (R5, 2026-12-06): required-priority title height is an
opt-in.** Options were A, give a `UKRowLabel` opt-in to `.required` vertical
compression resistance; B, lower sibling compression-resistance per row; or C,
restore `UKMarqueeLabel` for notification titles. A keeps title legibility,
clips the row's expendable padding when constraints conflict and leaves every
other `UKRowLabel` consumer on row-text's existing priority. It follows the HIG
Layout recommendation to let text grow at larger sizes (**should**) without
reintroducing marquee compositor work. Owner may override.

## Canonical implementation

| Platform | Component |
|---|---|
| UIKit | `apple/Sources/FestivalUI/UIKit/Design/UKFont.swift` `UKRowLabel` |
| AppKit | Native list rows stay static. Only [song headers](song-header.md) use `AKSongHeaderField`. |
| Android / Windows | no change |

UIKit consumers: Songs and Shop rows, all ranking/score rows, Global Search,
Notifications, Rivals and Suggestions, band/member rows, the drawer's selected
player, and the non-song page/title/gallery examples previously using
`UKMarqueeLabel`.

`UKRowLabel.keepsVerticalSize` is additive and default-off; only a row-title that
shares a stack with more compressible content opts in.

### R5 self-sizing stack audit

| Consumer | Shape | `keepsVerticalSize` |
|---|---|---|
| Notifications | Title over a required-height message/flags stack | yes |
| Global Search song result | Title/subtitle have equal vertical priorities in one card stack | no |
| Suggestions song row | Compact manual layout; fallback title/subtitle stack has equal vertical priorities | no |
| Leaderboard ranking row | Manual horizontal columns; accessibility switches to a non-`UKRowLabel` wrapping name | no |
| Band member rows | Horizontal name/icon line | no |
| Find Rival result | Horizontal symbol/name line with a 44 pt button minimum | no |

## Guards (`tools/pattern_guard.py`)

- `row-text/uikit-marquee-song-header-only`: direct `UKMarqueeLabel(` calls are
  allowed only in `UKPageChrome.swift`'s song header text and
  `UKSongHeaderRow.swift`'s pinned song title.
