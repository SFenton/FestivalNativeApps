# First-run experiences — iPhone notes

> **What:** the SwiftUI carousel, seen-state store and Settings replay as built, decisions and
> open gaps (Lane F). Spec: [spec.md](spec.md).

## UIKit live previews

- Every song-using guide reads the session-published `firstRunSongPool`, populated only
  when an app-owned catalogue request succeeds. A guide never calls `session.catalog()`
  or `session.shop()`: while the pool is absent it shows wordless redacted rows at the
  real measured height, then binds in place without a second entrance. The picker applies
  the shared Epic-first policy once; the Icons lesson is Epic-only with no fallback.
  HIG [Onboarding](https://developer.apple.com/design/human-interface-guidelines/onboarding)
  recommends teaching through the real interface, while [Loading](https://developer.apple.com/design/human-interface-guidelines/loading)
  permits placeholder graphics during unavailable content.
- The Song List, Instrument Icons and Metadata lessons use the canonical `UKSongRowView`
  guide examples, `UKCardView` and measured whole-row fit. They never scale, clamp type,
  crop a resting row or add a guide-only row style. Instrument Icons follows the visible
  Settings chart set; Metadata uses the structured row and the intensity meter (or
  "Intensity N of 7" when that meter cannot fit at AX text).
  [HIG Typography](https://developer.apple.com/design/human-interface-guidelines/typography)
  says to keep legibility and let content adapt as text grows.
- Only an active, visible slide can rotate, and decorative artwork stops under Low Data
  Mode or opaque presentation. Reduce Motion freezes rotation. HIG
  [Onboarding](https://developer.apple.com/design/human-interface-guidelines/onboarding)
  recommends onboarding that is optional and focused on the app's actual experience.
- The three Songs Shop slides share one truthful Shop row family on `UKSongRowView`:
  live rows use the production `GuideExample` bag and, for Leaving Tomorrow, the red
  clock. A named row and a green/gold/red tone exist only after a publication-matched,
  non-empty Shop snapshot is loaded. Without that proof the guide keeps wordless,
  redacted slots (or its load gate), never a fabricated Shop claim. Once valid Shop data
  exists, an empty New or Leaving cohort follows the web fallback from the other loaded
  rows and marks the result simulated in `"Some demo data may be simulated."`
  (`dataState == .live && isSimulated`). Highlighting-off uses plain redacted rows (the
  Highlights replay instead shows the preference-status card). One live bind owns the
  pulse epoch across reflow and resume. `UKRowPulseBorderView.configure(color:)` keeps
  the canonical outset geometry and a two-second CSS ease-in-out cycle; production
  rows retain their shared-clock style. Low Data suppresses artwork only, while
  inactive/opaque presentation holds the stroke at peak and Reduce Motion settles it
  still ([HIG Motion](https://developer.apple.com/design/human-interface-guidelines/motion);
  [shop-offer-status](../../patterns/shop-offer-status.md)).
- The Item Shop overview uses the modal's measured stage to solve a 2–5-column grid of
  whole `UKArtworkTileView` squares with the canonical 12 pt corners, 4 pt gap and
  loading arc. A publication-matched loaded Shop pool is shown without padding;
  otherwise the bounded catalogue pool is shuffled. Pose changes reuse and resize the
  mounted tiles, keeping the painted image while the exact-size cache entry re-decodes.
  The guide never fetches the catalogue or Shop feed.
- The three Item Shop row lessons share `UKFirstRunSongsPreview` with Songs 7–9:
  measured `UKSongRowView` cards, 4 pt gaps, truthful publication-matched New/Leaving/
  membership tones and the same one-epoch outset `UKRowPulseBorderView` style. Highlight
  uses 125 ms steps; New and Leaving use 80 ms. Preference-off replay is redacted and
  untoned, while missing matching data is redacted with static lesson rings. No named row
  claims a status the session cannot prove.
  HIG [Motion](https://developer.apple.com/design/human-interface-guidelines/motion)
  favours optional motion, while
  [VoiceOver](https://developer.apple.com/design/human-interface-guidelines/voiceover)
  supports hiding the inert demonstration while the narration carries the lesson.
- The Songs Instrument Icons and Song Metadata slides render the shared sample chips and
  score fields on catalogue rows. Their examples do not read the user's scores or apply
  the saved visual order. They rotate on the same clock as Song List. Both renderers
  keep those illustrative rows and their fields out of the accessibility tree; the
  narration explains them instead ([HIG VoiceOver](https://developer.apple.com/design/human-interface-guidelines/voiceover)).
- In both renderers, decorative catalogue rows keep artwork and illustrative Shop styling,
  but omit the active player's or band's score fields and load status. The Instrument Icons
  and Song Metadata lessons use their own sample scores. This does not change the publication
  checks for rows in the real Songs list.
- The Score History overview uses the [shared Score History row](../../patterns/leaderboard-row.md)
  with the same illustrative scores as SwiftUI. Rows cascade before the text and are
  visible immediately under Reduce Motion ([HIG Motion](https://developer.apple.com/design/human-interface-guidelines/motion)).
- Song Info's two chart lessons use one opt-in `.demo` configuration of the
  production `UKScoreHistoryChartView`: the same score domain, marks, colours,
  dates and axes, with no grid, no pager or gestures, a measured visible suffix
  and the [shared date axis](../../patterns/chart-date-axis.md). The detail
  lesson adds the production score row and a 3 pt purple bar stroke; it advances
  on a 2.5 s start-to-start clock with 150 ms fades around a 300 ms swap. Both
  hosts are inert and the narration is the only accessible element
  ([HIG Charts](https://developer.apple.com/design/human-interface-guidelines/charts):
  "Hide visible axis and tick text labels from assistive technologies").
  The demo reserves the legend's fitted wrapped height and the tallest visible
  production detail row, not fixed estimates. The demo's tick font grows with
  Dynamic Type only while it leaves at least 45% of the chart, or 96 pt, for the
  plot; measurement and Core Graphics drawing use the same resolved font. The Bar Select
  lesson exposes a tap-to-select interaction and `.adjustable` VoiceOver element. A tap
  permanently stops that visit's 2.5 s auto-selection clock; `.demo` disables the chart's
  horizontal swipe recognizers so a page swipe cannot compete with bar selection. Tight
  and accessibility layouts use the heading titles instead of spending two
  columns on rotated axis titles. The demo legend pins every wrapped label inside
  its fitted width. The selection lesson declares an honest 360 pt split minimum
  so the canonical chart uses its compact title chrome; its legend keeps the
  three full labels with a 4 pt row gap at standard text and stacks the accuracy
  items at accessibility sizes. The chart receives its host traits during
  construction, so an AX5 body-scroll layout cannot first measure the
  standard-text legend. The complete date, score and badge remain in the
  production row; a date that cannot fit one line chooses the compact chart date
  or explicitly reflows the full medium date.
  Reflow preserves a still-visible selection, otherwise it selects the newest
  visible score; inactive and opaque pauses retain the remaining ticker deadline
  (PR #897; [HIG Typography](https://developer.apple.com/design/human-interface-guidelines/typography)).
- Song Info score and ranking samples expose only the largest whole prefix whose
  measured card, heading and CTA fit the stage. A failed candidate never becomes
  the mounted card: the card restores the chosen row count and its fitted height
  before layout (PR #897).
- Optimal Paths uses the production Instrument and Difficulty pop-up-button row
  with local `FirstRunPathSample` paper art. The menu state is local, survives
  geometry changes and resets on remount. The scoped View menu is enabled for
  `.image` and `.text` only, so `.sideBySide` never appears in the guide; no mode
  auto-toggles, and changing modes performs no path request or spinner. A 300 ms
  CSS-ease fade out/in changes only the selection
  label and staves, while the menus and paper stay fixed. Instrument, Difficulty
  and one labelled chart image are exposed in that reading order. Note centres
  carry their glyph radius of clearance inside the staff, and a selector change
  applies the new label and staves only after the old content has faded out;
  re-selection during that fade retargets the pending commit (PR #897)
  ([HIG Menus](https://developer.apple.com/design/human-interface-guidelines/menus),
  [HIG VoiceOver](https://developer.apple.com/design/human-interface-guidelines/voiceover)).
- Song Info's three Item Shop lessons use `UKFirstRunBarSpecimen` around the real
  `UKSongDetailShopItemFactory` item in a transparent toolbar. The canonical Shop
  action, `.link` trait, tone and pulse are therefore identical to production and
  cannot invent a guide-only pill. The specimen is hidden from VoiceOver and the
  narration names the native **Item Shop button in the toolbar**
  ([HIG Motion](https://developer.apple.com/design/human-interface-guidelines/motion),
  [HIG Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars)).
- Suggestions' category lesson uses the production `UKSuggestionCardView` heading above one
  flush group, and fits the largest whole one-to-five-row sample into the published stage.
  It keeps the five-song template stride, production-format category keys, native pills and
  the shared 120 pt title-column guard; no guide scales, crops or substitutes a parallel
  card. The rotating card is centred and swaps on the monotonic five-second clock with a
  400 ms ease fade and an eight-point rise. Low Data stops artwork but keeps the non-artwork
  swap; an inactive scene or opaque card holds the committed template. Reduce Motion or the
  still override settles the Lead template
  ([HIG Motion](https://developer.apple.com/design/human-interface-guidelines/motion),
  [section headers](../../patterns/section-headers.md)).
- Suggestions' scrolling lesson uses the same native cards in one six-card track with
  24 pt gaps, or fewer complete two-song cards when the published session pool is short.
  It never calls `catalog()`. The viewport owns 36 pt
  [scroll-edge fades](../../patterns/scroll-edge.md), a 100 ms start, and a raw-display-clock
  30 pt/s glide at the display's preferred maximum cadence (including 120 Hz screens).
  Activation is retained until layout publishes overflow, so the display link starts after
  the track is measurable. Low Data continues text motion while suppressing artwork; Reduce Motion,
  still and opaque presentation hold at the top with artwork where allowed
  ([HIG Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility):
  "reduce automatic and repetitive animation"). An inactive scene pauses in place and
  resumes from the same offset ([HIG Multitasking](https://developer.apple.com/design/human-interface-guidelines/multitasking):
  "resume as if uninterrupted").
  Category and scrolling demo
  nodes remain outside the accessibility tree and never open a song
  ([HIG VoiceOver](https://developer.apple.com/design/human-interface-guidelines/voiceover)).
- Song Info's View Player Scores and Top Scores Per Instrument lessons use the
  production [score rows](../../patterns/leaderboard-row.md),
  [View All button](../../patterns/view-all-cta.md) and shared group card. They
  fit the largest whole prefix plus CTA, use the production Lead heading builder,
  and centre as one unit without scaling. Neither score card clips itself with a
  `surfaceTopFade`; `groupTop` remains the authoritative top edge, while Top Scores
  always keeps the Lead heading. The CTA's canonical
  `UKRowPulseBorderView` is 2 pt outset 1, peaks at 0.70, and keeps one 2 s guide
  epoch. Both demos refit their canonical rows on the measured stage width and
  current content size: Score History selects the full date, the chart's compact
  `M/D/YY` date, then a complete two-line row; Top Scores uses the production
  one-line-name fitter and stacks names, then drops the optional accuracy column
  if the remaining numeric line still cannot fit, before any rank or score can
  truncate. Their metrics reserve the measured heading/one-row/CTA minimum, so
  AX sizes enter the modal's body-overflow path instead of clipping the sample
  ([HIG Typography](https://developer.apple.com/design/human-interface-guidelines/typography):
  "Keep text truncation to a minimum as font size increases"). The examples are
  hidden and the narration adds no sample data
  ([HIG VoiceOver](https://developer.apple.com/design/human-interface-guidelines/voiceover),
  [HIG Motion](https://developer.apple.com/design/human-interface-guidelines/motion)).
- Global Rankings and Compete's Leaderboards slide share one measured Lead header and
  R9 grouped card of the production `UKRankingRowView`, with the songs slot omitted
  and no View All action. Whole rows are fitted at 1× from the published stage. The
  Lead header and first row are one minimum sample; if that sample does not fit, the
  modal's accessible body overflow takes over rather than showing a row-only card.
  Your Rank uses the same rows around #42, with the player's full purple band, the
  bare in-card [View All surface](../../patterns/view-all-cta.md), and the canonical
  outset `UKRowPulseBorderView` sharing one guide epoch. All decorative rows remain
  VoiceOver-hidden and inert; Global Rankings and Your Rank have one narration stop
  before the pager. The 80 ms row cascade never replays on a resize or fold.
  [HIG Onboarding](https://developer.apple.com/design/human-interface-guidelines/onboarding)
  recommends focusing lessons on the actual experience;
  [HIG Motion](https://developer.apple.com/design/human-interface-guidelines/motion)
  calls for making motion optional.
- The automatic Experimental Ranking Metrics lesson follows the same Settings gate as the
  Rank By menu; Settings can still replay the full guide. It is one flat interactive
  `UKSectionHeaderView` plus the production compact `UKRadioRow` list: tapping selects only
  local demo state, never Settings or a production metric. The complete heading, hint and
  four rows fit at Large; smaller stages keep a whole-row prefix, dropping the hint before
  rows. On short standard-size layouts the shell gets a measured three-row minimum so it
  never collapses the interactive lesson to a single choice; the live fit may then keep all
  four rows without the hint and scroll the narration. AX keeps the one-row floor.
  Selection advances every 5 s across only the visible rows, re-arms on a tap or
  visible-count change, and holds at the current selection while inactive, pressed,
  VoiceOver/Switch Control/Full Keyboard Access focused, or opaque. Re-entry resets to
  Adjusted. There is no card, ring-dot fork, row hint, scale or crop. The composition keeps
  8 pt clear of each side of the stage so the stage's 20 pt corner clip never cuts the
  heading's first letter or a row edge ([modal-shell R24](../../patterns/modal-shell.md)).
  Global Rankings' separators enter with their rows (same delay and rise). Compete Hub
  alternates complete ranking and canonical Above/Below groups on the fixed five-second
  clock, with the canonical Lead instrument header above the ranking phase; the
  complete phase is capped at 472 pt and centred inside a wider stage. Compete
  Leaderboards reuses Global Rankings' measured R9 specimen at full stage width. Compete
  Rivals and Your Rivals reuse the canonical `UKRivalRowView` group: the largest complete
  split fits first, then a labelled one-row compact sample, then modal overflow.
  Per-Instrument Rivals uses the same row group for complete instrument sections.
  Geometry-only reflow preserves committed windows and absolute deadlines; only a
  row-count or pool change re-arms. Head-to-Head uses `UKRivalSongRowView` in one grouped
  category card and only the session-published `firstRunSongPool`; unavailable songs are
  wordless redactions at the measured row height, never a raw song id. These previews
  do not query rivals, scores, catalogue or Shop state. Decorative samples stay hidden
  from VoiceOver; Rank By exposes its controls after narration. Reduce Motion holds at
  rest, while Low Data affects Head-to-Head artwork only
  ([HIG Onboarding](https://developer.apple.com/design/human-interface-guidelines/onboarding),
  [HIG Motion](https://developer.apple.com/design/human-interface-guidelines/motion),
  [HIG Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility),
  [HIG VoiceOver](https://developer.apple.com/design/human-interface-guidelines/voiceover)).
- Global Statistics and Per-Instrument Stats use production tile builders over shared
  session-free samples. UIKit's `UKStatGridView.maxRows` admits only complete rows
  chosen by `StatGridColumns.fittedRows`; the canonical tile, `.stat` columns, chevrons,
  instrument header, material and value formatting stay unchanged. Percentile Rankings
  uses the production table with links off and a measured header-plus-row prefix.
  `UKSelfSizing.withUnhiddenArrangedSubviews` measures all rows at the current Dynamic
  Type size, then restores the visible and accessible prefix before returning. The
  instrument header, tiles and table enter before narration and no sample action or
  identifier reaches VoiceOver
  ([HIG Onboarding](https://developer.apple.com/design/human-interface-guidelines/onboarding),
  [HIG Typography](https://developer.apple.com/design/human-interface-guidelines/typography),
  [HIG VoiceOver](https://developer.apple.com/design/human-interface-guidelines/voiceover)).
- Select Player Profile and the immediately following Apple-only Switch Player Profile
  slide use `UKFirstRunBarSpecimen` with the native `ProfileIdentityItemFactory`
  **Select** / **Switch** actions and their `person.crop.circle.badge.plus` /
  `arrow.left.arrow.right` symbols. Drill Into Your Data uses actual Statistics tiles and
  the canonical outset 2 pt row pulse only on linked tiles. Neither specimen changes
  selection or applies a filter
  ([HIG Motion](https://developer.apple.com/design/human-interface-guidelines/motion)).
- Highest and Lowest Rank Breakdown reuses the extracted Band
  `UKPercentileSongRowContent`: a separate 12 pt card per row, 44 pt art, artist/year
  text and the canonical percentile field. The largest measured whole-row prefix fills
  the stage. A 5 s start-to-start deadline swaps distinct session-published songs without
  calling `catalog()`; Low Data hides artwork only. No pool means wordless redacted row
  content with the lesson's sample percentile pill. The preview is decorative, so only
  narration reaches VoiceOver, and Reduce Motion, inactive scenes and opaque presentation
  keep the rows still
  ([HIG VoiceOver](https://developer.apple.com/design/human-interface-guidelines/voiceover),
  [HIG Motion](https://developer.apple.com/design/human-interface-guidelines/motion)).
- The UIKit pager starts an incoming slide's fade as soon as its movement is committed,
  not after the movement settles. Only the settled slide is readable and recorded as seen.
  Reduce Motion displays slides fully drawn with no entrance
  ([HIG Motion](https://developer.apple.com/design/human-interface-guidelines/motion)).
- Navigation's bottom/rail/flyout specimen is inert and derives its destinations from the
  production root tab definitions. The bottom specimen uses the system `UITabBar`; Duo
  rail and iPad flyout use the narrowly allowlisted `UKGlassView(.control)` fallback.
  The selected tab cycles every 2.5 s under `FirstRunDemoPausableDeadline`, stops
  permanently at the first tap, and pauses for Reduce Motion, VoiceOver, Switch Control,
  opaque presentation, a still backdrop or an inactive scene. The specimen never
  navigates, and its inert system tab bar is hidden from the accessibility tree (DD-02).
- Instrument rotation uses `FirstRunInstrumentRotation`: non-interactive P12/P23 demos
  cycle visible instruments every 5 s. Interactive P4/P21 filters stop permanently on the
  first touch, keep `required: false` and let `UKInstrumentSelectorView(compact: nil)`
  select its native compact form (DD-05).
- Settings' Show buttons keep their blue fill through the guide sheet's native backdrop
  dimming, like the explicitly tinted SwiftUI buttons. The backdrop stays noninteractive
  until the guide closes ([HIG Sheets](https://developer.apple.com/design/human-interface-guidelines/sheets)).
  UIKit centers the compact painted capsule within a minimum 44 pt hit target and lets
  the fill grow with the label ([HIG Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility)).
- Back keeps the guide's accent tint on both the horizontal navigation bar and the
  folded Duo rail. It stays a single native, named button, absent on the first
  lesson ([HIG Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars)).
- Every UIKit demo publishes stage requirements through `UKFirstRunDemoHosting`; the
  modal's measured ladder consumes them instead of applying a 170–320 pt type or a fixed
  preview crop. At standard and accessibility sizes, whole content reflows to fewer
  rows, a compact teaching minimum, narration/body scroll or the split-column branch.
  A resting card is never clipped ([HIG Typography](https://developer.apple.com/design/human-interface-guidelines/typography),
  [HIG Layout](https://developer.apple.com/design/human-interface-guidelines/layout)).
- Songs Sort, Navigation and Filter and both Suggestions filter lessons are deliberately
  interactive local demonstrations. They
  use `UKRadioRow`, `UKSortDirectionControl`, the shell's applied tab/rail/flyout set,
  `UKInstrumentSelectorView` and `UKToggleRow`—never a scaled child controller or a
  route. State resets on remount, survives a fold/rotation/reflow, and never writes
  `UKSettings` or production sort/filter state. The demo controls follow narration in
  the reading order and remain named, selected-state buttons/switches at full
  Dynamic Type. `UKFirstRunInstrumentFilterDemo` is also the Suggestions instrument
  lesson, configured with 13 category switches, a fixed "Per-Instrument Types" heading
  and the selected instrument's spoken announcement. Suggestions' global lesson fits the
  maximal whole switch-row prefix and keeps fitted-out values in its visit-local state.
  [HIG Onboarding](https://developer.apple.com/design/human-interface-guidelines/onboarding)
  supports learning through interaction; [HIG Tab bars](https://developer.apple.com/design/human-interface-guidelines/tab-bars)
  and   [HIG Toggles](https://developer.apple.com/design/human-interface-guidelines/toggles)
  supply the native semantics.
- `UKFirstRunDemoMetrics` publishes non-optional `minimumHeight`, `minimumWidth`,
  `preferredHeight` and `.reflow`/interactive behavior through the one stage API.
  The modal uses the active slide's metrics for split/stack sizing and the fitting
  sheet height, keeps title-to-description spacing at 10 pt and supplies
  pixel-rounded stages. When the measured ladder reaches combined body scrolling,
  `UKFirstRunDemoHosting.firstRunDemoBodyHeight(width:)` may raise the stage above
  its standard metrics to the height of the demo's smallest whole compact sample
  at the actual width and live traits. The modal runs that pure measurement after
  either a split or stacked candidate. A split whose measured sample does not fit
  re-solves to stacked body overflow rather than mounting a blank or clipped
  column; a plan whose published stage fits the sample stays unchanged. Body-height
  measurement must use detached views and never mutate mounted hierarchy, frames
  or layout. This keeps canonical rows, menus, headings and CTAs at 1× instead of
  cropping a fixed-size stage
  ([HIG Layout](https://developer.apple.com/design/human-interface-guidelines/layout);
  [HIG Typography](https://developer.apple.com/design/human-interface-guidelines/typography)
  says to let content reflow as text grows). Geometry-only re-applies keep demo
  state, pulse epoch and rotation deadlines; the carousel still pins Back, dots
  and Next/Done.
- Player History Score History is the canonical `UKBoardScoreHistoryRowView` in a measured
  prefix of the five relative-date samples. It never crops or shrinks a row: the fit admits
  the largest whole prefix with 4 pt gaps and 12 pt entrance clearance, and AX uses the
  complete 32 pt compact specimen when no row fits.
- Player History Sort uses the same interactive `UKFirstRunSortDemo` as Songs.
  It recomposes `UKRadioRow` and
  `UKSortDirectionControl` at the published stage size, keeps selection local, and
  resets it on remount. A horizontal press that moves more than 12 pt cancels the
  control, allowing the modal's 50 pt swipe to page. The form never reads or writes
  `PagePreferences.scoreHistorySort`.
- The Songs Navigation slide uses a native tab controller with the same sample
  sections as SwiftUI, but no routes, accessory or exposed actions ([HIG Tab bars](https://developer.apple.com/design/human-interface-guidelines/tab-bars)).
  Below accessibility sizes the tab/rail labels stay one line and shrink to their slot (minimum
  scale 0.6), like a compact system tab bar, with the full label in the Large Content Viewer.
  At accessibility sizes its labelled rows grow to the wrapped title (48 pt minimum) instead of
  overlapping; the stack scrolls when taller than the stage.

## Architecture

- **Core (pure logic, `FestivalCore/`):**
  - `FirstRun.swift` — `FirstRunGateContext`, `FirstRunGate` (enum predicate, not a closure, so
    slide definitions stay `Equatable`/`Sendable` and unit-testable), `FirstRunSlide` (data only —
    no `render`; the UI layer maps `id` to a view), `FirstRunHashing` (djb2, ported bit-for-bit
    from the web's `contentHash`), `FirstRunSeenRecord`, and `FirstRunSlideEvaluator` (the pure
    `isUnseen`/`unseenSlides`/`gatePassingSlides`/`allSlides` functions).
  - `FirstRunSeenStore.swift` — bounded (`maxRecords = 500`, oldest-`seenAt`-first eviction),
    validated `UserDefaults` JSON persistence (`fst.firstRun.seen.v1`). A fully-corrupt or
    oversized (>256 KB) blob resets to empty, matching the web's `catch { return {} }`;
    individually malformed records (negative version, empty/oversized hash or id) are dropped
    while the rest of the store is kept — stricter than the web, never weaker.
  - `FirstRunCatalog.swift` — the full, hand-ported slide catalog for all 9 registered pages
    (`FirstRunPageKey`: `songs`, `songinfo`, `playerhistory`, `statistics`, `suggestions`,
    `leaderboards`, `compete`, `rivals`, `shop` — the same `pageKey` strings the web registers
    from `SettingsPage.tsx`). Only the mobile copy variant is ported for slides that differ by
    `isMobile` on the web (this lane targets iPhone only); each keeps the web's `contentKey` so a
    future desktop port would share seen-state.
  - `FestivalCoreTests/FirstRunTests.swift` — 36 tests covering hashing, `isUnseen` (missing
    record, version bump, content-hash change, `contentKey` sharing, a defensive lower-stored-
    version case), slide selection (gates, `ready`, the "only the new slide shows" scenario,
    `alwaysShow`, `gatePassingSlides`, `allSlides`), and the seen store (round-trip, corrupt data,
    oversized payload, per-record validation, bounding/eviction, `resetPage`/`resetAll`).
- **UI (`FestivalUI/Features/FirstRun/`):**
  - `FirstRunCenter` (`@Observable`, `@MainActor`) — one per session, reached via
    `session.firstRunCenter` (added the same weakly-keyed-registry way as
    `FestivalSession+Artwork.swift`'s `backgroundCoordinator`, so no edit to
    `FestivalSession.swift` itself was needed). Owns the `FirstRunSeenStore` and arbitrates the
    single `activeKey` ("one carousel at a time") via `claim`/`release`. Also resolves
    `FirstRunDebugMode` from `FST_DEBUG_FIRST_RUN` once at session start. Its process-scoped
    `closedThisSession` set receives every offered slide id when a guide closes, so navigation,
    rotation, resizing and unrelated settings changes cannot re-present that guide; newly
    gate-passing slides remain eligible immediately. Force debug mode intentionally bypasses
    this set. `close` persists only viewed slides.
  - `.firstRun(page:session:)` (`FirstRunModifier.swift`) — the one seam every page needs.
    Evaluates gates from live `@AppStorage` settings + `session.selectedPlayer` on appear and on
    every relevant setting/profile change, presents a `.sheet` when unseen gate-passing slides
    exist and the shared slot can be claimed, and marks them seen (releasing the slot) in the
    sheet's `onDismiss` — so a swipe-to-dismiss is handled identically to Close/Done.
  - `FirstRunCarouselView.swift` — the paged carousel (operator batches 6–7): `TabView(.page)`
    with the system dots hidden and white `FirstRunPageDots` (current solid, others 35 %; one
    adjustable "Page, n of m" element); the system toolbar **Close** from the shared
    `FestivalModal` (`Button(role: .close)` glyph on iOS 26, issue #23; it replaced issue #4's
    text "Close", which itself replaced a hand-drawn ✕) beside an inline navigation title naming
    the page the guide explains (`FirstRunPageKey.guideTitle`, issue #24: the Settings row label,
    e.g. "Songs", "Score History"; all under 15 characters per HIG Toolbars), on launch and on a
    Settings replay alike. Controls follow Apple's onboarding layout (issue #25): a system
    toolbar **Back** chevron at the top leading edge (`fst.first-run.back`, label "Back");
    UIKit instead keeps symmetric 44×44 pt footer/rail **Previous** and **Next** controls
    around the dots (`fst.first-run.back` / `fst.first-run.next`). `Previous` hides on page zero
    and `Next` hides on the last page (`alpha = 0`, `scale = 0.8` in the footer while reserving
    each slot so the dots never shift; `isHidden = true` on the folded Duo rail), with no Done
    button or checkmark — Close finishes the guide. One large **Next/Done** is drawn with the app's prominent action,
    `festivalProminentButton()` (`.borderedProminent` on `AccentText.prominentFill` with its
    Increase Contrast pair; `.controlSize(.large)`, ≈48 pt on screen; #626). Apple has no
    **Skip** action or reserved Skip row: Close is the only early dismissal, and it records
    every displayed slide exactly as the removed Skip action did. A one-page guide shows only
    Done (`FirstRunControls` in `FestivalCore/FirstRunViewing.swift` has only
    `primaryTitle`, `primaryFinishes` and `showsBack`).
    Embedded real sheets in demos (Sort/Filter) set `festivalModalPreview`, so `FestivalModal`
    renders only their content: a nested `NavigationStack` would otherwise merge its title
    ("Sort By") and a second, working Close into the guide's bar. Presented at an 86 % detent
    (`FirstRunSheetStyle`) so tapping the dimmed page above it, or swiping down, dismisses.
    VoiceOver focus is left to the system on open, so the navigation title is announced first
    (HIG VoiceOver: a screen's title is announced first); `@AccessibilityFocusState` then moves
    focus to each new slide on a page change. Accessibility test (#429,
    `FirstRunJourneyTests.testGuideTitleIsReadFirstAtLargestText`, Songs and Leaderboards guides,
    in `apple-ci`'s simulator journeys), each guide launched at the default size and at AX5: the
    title is a heading named by its page; across the whole app snapshot (not just the bar) the
    guide reads title → Close → first slide in a horizontal bar; on folded Duo UIKit may put
    system Close in the vertical rail ahead of the title in the raw snapshot, matching the
    shared [modal shell](../../patterns/modal-shell.md) R24. Nothing of the page behind the
    sheet is in the tree; the title's ink grows
    ≥ 1.15× from default to AX5 (measured 1.22× "Leaderboards", 1.23× "Songs"; UIKit caps the
    inline bar title, `system-bar-title-size` in [accessibility](../../testing/apple/accessibility.md))
    and reads back whole at both sizes, wholly on screen beside a hittable Close; the AX5 bar
    audit, Dynamic Type included, is clean. The title is navigation-bar chrome a macOS-hosted view
    cannot reproduce (a hosted `NavigationStack` bridges no window title), so a simulator journey,
    not a hosted test, is its evidence. Animations skip under Reduce Motion. Each slide's
    title and description fade up after its demo cascade (`FirstRunMotion.textDelays`).
  - **UIKit modal shell:** `UKFirstRunPresentation` presents one standard `UKSheet` `.large`
    controller and keeps it through fold, unfold and rotation. UIKit owns the single detent,
    default form/page sizing and compact-height full-screen adaptation; the guide sets no
    grabber, `preferredContentSize`, page-sizing override or custom detent. The presented frame
    on SE 667×375 and Pro Max 956×440 equals the window bounds, verified by
    `testSlabLandscapePresentedFrameEqualsWindowBounds`.
  - **Duo chrome:** the sheet's native `UKSystemClose.barButton` remains untouched and Back is
    one accent-blue symbol `UIBarButtonItem`. Both keep automatic axis behavior, so folded Duo
    moves them to the system vertical rail without a custom visual, target wrapper or competing
    glass platter. `UITraitVerticalBarEdge` reflows the measured stage on rail-side changes.
    Folded portrait and both folded-landscape rotations use
    `testDuoGuideHeaderStaysClearOfFoldedRails` to verify placement, distinct controls,
    hittability and dismissal ([HIG Designing for iPhone
    Duo](https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo)).
  - **Demo stage:** a demo adopts `UKFirstRunDemoHosting` to receive a pixel-rounded
    `FirstRunStage(size:isSplit:reduceMotion:)`. The active slide alone is mounted.
    `UKFirstRunDemoSlot` publishes a nonzero size, hides decorative demos from VoiceOver and
    scales only non-interactive legacy fixed compositions with uncropped uniform fit (a 520 pt-wide
    design grown to the tallest measured content, minimum 300 pt, so tall stacks never clip). Interactive
    demos opt in through `FirstRunDemoMetrics.interactive`; they reflow at native control sizes,
    never receive a transform, and expose their own named controls after the narration in
    accessibility order.
  - **Motion and input:** page requests fade the committed demo/narration group over 200 ms
    `ease-in`, drop while busy, then remount the target and play 400 ms ease-out entrances
    (+12 pt, title at `125·N` ms and description at `125·(N+1)` ms). The rise and fade are
    presentation-only Core Animation (backwards fill); the model transform stays identity, so a
    demo or the narration that sets a frame mid-entrance never lands 12 pt high (sweep
    2026-12-10: clipped first-slide titles and the Statistics Lead icon). Before the presentation
    completes, every layout pass holds `UKFirstRunSlideView` in `.pending`: the entire demo stage
    is a zero-alpha curtain and dynamic entrance items are re-hidden after fitting. Activation
    changes the slide to `.entered` and lifts the curtain in the same transaction as the
    backwards-filled child entrances; once entered, later layout, fold and pose changes never
    re-hide or restart it. Demo playback settles only its own animations, preserving
    `fst.first-run.entrance.*`. A 50 pt body swipe and
    arrow keys feed the same state machine. Close remains active from every phase. System
    Reduce Motion settles instantly; app-only Reduce Motion and the Debug still override also
    present/dismiss without animation.
  - **Seen pages only**: the carousel records every page shown in a `FirstRunViewing` binding;
    the presenter's `onDismiss` marks only those seen (however it closed), so unviewed pages
    show next time (operator batch 6.7). Every offered slide is added to
    `FirstRunCenter.closedThisSession`, preventing same-session replay through an automatic page
    check. Settings replay uses the same viewed-only close path without resetting earlier
    seen-state; closing it early therefore cannot resurrect previously-seen slides.
  - `FirstRunDemoContent.swift` / `Demo/FirstRunSongsDemos.swift` — see the parity table below.
  - `FirstRunSettingsSection.swift` — the Settings "First Run Guides" section (web title): one
    "Show" row per `FirstRunPageKey` in the web's order (`settingsOrder`; Player History labelled
    "Score History" like the web's `history.title`), opening a carousel over `FirstRunSlideEvaluator.allSlides(...)` (gates and
    seen-state both ignored, matching `getAllSlides`). No "reset all" control — the web doesn't
    have one either. Apple deliberately diverges from the web in replay persistence (issue
    #608): `beginReplay` claims the slot and returns every slide without calling `resetPage`;
    dismissal persists only viewed slides into the existing store and suppresses the full offered
    set for the rest of the session.
- **Debug:** `FST_DEBUG_FIRST_RUN` — unset/anything else → `.off` in DEBUG (default, so other
  lanes' `ios_sim.py shot`/`drive` scripts aren't blocked by an unexpected sheet); `force` → shows
  every gate-passing slide on every page regardless of seen-state; `on` → real seen-state
  behavior in DEBUG. Release always behaves as `.normal` (real behavior), ignoring the env var
  entirely. No `FST_DEBUG_FIRST_RUN` handling existed anywhere on `master` at the time this landed
  (checked via `git log`/`grep` before starting), so there was nothing to reconcile with Lane X.
  `FST_DEBUG_ORIENTATIONS=all` is read only in a Debug build so the slab compact-height
  acceptance journey can rotate; Release and the Info.plist declaration remain unchanged.
  `FST_DEBUG_FIRST_RUN_DATE=YYYY-MM-DD` fixes the Player History sample anchor at local
  noon for captures; Release ignores the value, while ordinary presentations freeze one
  current-date anchor for their complete lifetime.

- **Slot sharing:** the launch What's New sheet claims `FirstRunCenter` slot `whats-new`, so a
  carousel and the changelog never present together ([whats-new](../whats-new/ios.md)).
- **Stars:** demos use the web's `star_white`/`star_gold` images (shared `Design/StarRating.swift`, wrapped by
  `Demo/FirstRunStar.swift`), never SF Symbol stars. Text is primary white; position is announced
  only through VoiceOver's `accessibilityValue` beside the page dots (no visible "Slide x of y").

## Seam edits (narrow, additive)

- `App/AppRouteDestination.swift` — `.firstRun(...)` appended to the 8 registered-page cases in
  the `switch` (`songDetail → .songInfo`, `playerHistory → .playerHistory`, `statistics`,
  `suggestions`, `leaderboards`, `compete`, `rivals`, `shop`); every other case (song leaderboards,
  player/band pages, rankings, licenses, …) is untouched — the web doesn't register those either.
- `App/FestivalRootView.swift` — the same 6 pages that are *also* tab roots (`songs`, `suggestions`,
  `leaderboards`, `compete`, `rivals`, `statistics`) get `.firstRun(...)` on their tab-root
  composition in `content(for:)` too, since reaching them as a tab never goes through
  `AppRouteDestination`. `FirstRunCenter.claim`/`release` make it safe for both the tab-root and a
  pushed-route instance of the same page to carry the modifier — only whichever is actually
  visible ever calls `onAppear`/succeeds at `claim` in practice.
- `App/FestivalSession+FirstRun.swift` — new file, following the established
  `FestivalSession+<Feature>.swift` convention; adds `session.firstRunCenter` without touching
  `FestivalSession.swift`.
- `Features/Settings/SettingsScreen.swift` — one line added to the section list:
  `FirstRunSettingsSection(session: session)`.

## Songs slide parity (9/9 — the app's real Songs UI, batch 7)

`Demo/FirstRunNativeSongsDemos.swift`. The presenter injects `\.firstRunSession`; demos show
three live catalogue songs with art (the cached keyless `/api/songs`, as the web demos switch to
catalogue songs once loaded). Existing demos remain decorative (no hit testing and hidden
from VoiceOver); follow-up demo agents may opt into the stage protocol above for real controls.

### Demo songs come from the catalogue (issue #26)

Every song-using demo (Songs, `statistics-top-songs`, `rivals-detail`,
`suggestions-category-card`, all four Shop demos) goes through
`FirstRunCatalogueSongs(count:source:content:)`; no demo ships invented titles.
- `FestivalCore.FirstRunDemoSongs.pick` ports the web's `useDemoSongs`/`useItemShopDemoSongs`:
  only songs with art; preferred IDs, then "Epic Games" artists, then the rest. Catalogue order
  replaces the web's shuffle so captures and tests stay deterministic (`FirstRunDemoSongsTests`).
- `.itemShop` prefers the session's already-loaded Shop songs only when Shop and catalogue
  observed publications match; demos never fetch the Shop.
- Loading, failure or no session: `FirstRunDemoSongs.placeholders` render as muted art tiles with
  `.redacted(.placeholder)` text (HIG Loading: "use placeholder text, graphics, or animations
  until content arrives"); the swap to live songs animates unless Reduce Motion is on
  (`FirstRunHostedTests.songDemosRenderPlaceholdersWithoutCatalogue`). Ranks and percentiles stay
  static `FirstRunDemoPool` numbers (Top Songs uses the web's `DEMO_PERCENTILES`).
- Song demos are decorative (HIG VoiceOver: "Exclude purely decorative images that convey no
  useful or actionable information"): placeholders and catalogue songs alike stay hidden, and
  the slide reads only "title. description", then dots and Next/Done. Pinned per song demo in both
  states, at Large and AX5, by `FirstRunDemoSongsAccessibilityTests` (#401), and on iOS at AX5
  with `performAccessibilityAudit` by `FirstRunJourneyTests.testSongDemoSlideAccessibleAtLargestText`
  (in `apple-ci`'s simulator journeys).
- At accessibility text sizes (`dynamicTypeSize.isAccessibilitySize`) the measured layout
  reserves the full Dynamic Type primary target, then scrolls narration (beside the demo when the
  body is wide enough to split, as on slab landscape; stacked otherwise); if the demo and one
  complete narration line cannot fit, the combined demo/narration body scrolls. Header and
  footer controls stay reachable. Grouped preview cards measure every candidate row prefix at
  its unconstrained height, without first hiding that prefix in a `UIStackView`: UIKit's
  `UISV-hiding` zero-height constraints may remain until the next constraint pass. UIKit score
  demos therefore use `UKGroupSectionView.fittedHeight(at:visibleRowCount:)` and commit exactly
  one final visibility prefix; every admitted row keeps its fitted label height at AX5. HIG
  Layout: "rows/containers may grow to avoid clipping/overlap and allow multiple lines." HIG
  Typography: "Keep text truncation to a minimum as font size increases."

| Slide id | Demo | Real UI used |
|---|---|---|
| `songs-song-list` | `FirstRunNativeSongListDemo` | `SongRowView` ×3 |
| `songs-sort` | `FirstRunNativeSortDemo` | `SongsSortSheet` (top, clipped) |
| `songs-navigation` | `FirstRunNativeNavigationDemo` | System `TabView` tab bar (Liquid Glass on 26) with the shell's `FestivalSection` titles and symbols; it sets `.tabViewStyle(.automatic)` because the carousel's `.page` style is inherited by nested tab views and would leave a blank pager with no tab bar, and on iOS 26.1 turns off the inherited page-tools bottom accessory and the tab-bar backdrop; each tab shows `BrandTokens.appBackground` inside `firstRunPreviewCard()` (fixed in #380) |
| `songs-filter` | `FirstRunNativeFilterDemo` | `SongsFilterSheet` (top, clipped) |
| `songs-icons` | `FirstRunNativeIconsDemo` | Row chrome + `SongInstrumentStatusChips` (`SongInstrumentBadge.demoPattern`) |
| `songs-metadata` | `FirstRunNativeMetadataDemo` | Row chrome + `SongMetadataFieldView` + `SongProfileMetadataPills` |
| `songs-shop-highlight` / `-new-in-shop` / `-leaving-tomorrow` | `FirstRunNativeShopDemo` | `SongRowView` with its Shop outline/badge |

Issue #380 moved the other pages' demos onto the app's real views where one exists (below);
the rest are still demo layouts built from the app's tokens.

## Native controls and web motion (issue #380)

Owner: "every single FRE needs a deep pass … to actually use platform UX that it's showing,
match web behaviors for animations, fades, infinite scrolls … and iOS needs a pass on
Next/Skip/Back". HIG Onboarding: "make onboarding fast, fun, and optional" and teach through the
app's own interface.

### Agent decision (FRE modal, 2026-12-11): standard native rail chrome

Question: should First Run retain its custom horizontal 44 pt targets and custom sheet sizing,
or return to the standard `UKSheet` contract?

| Option | What you'd see | HIG guidance and strength | Trade-off |
|---|---|---|---|
| **A (chosen)** | Standard native Close/Back items and the system large sheet; on folded Duo UIKit may move the items to the vertical rail | Designing for iPhone Duo: "in general, don't override the default bar placement" (guidance); Sheets: prefer standard presentation and components (guidance) | Matches every other `UKSheet`; the system owns rail placement and hit expansion. |
| B | Keep custom-view targets horizontal and hide the outer bar-button surface | Accessibility recommends 44×44 pt controls (recommended) | Keeps the double-platter visual defect, custom sizing and one divergent sheet. |
| C | Draw an inset card and complete header inside the sheet body | Duo reserved-region APIs permit custom components (guidance) | Broad modal treatment without an owner choice; unnecessary. |

**Chose A.** It supersedes the 2026-12-09 target-frame decision recorded in the
[modal shell](../../patterns/modal-shell.md): a custom `UIBarButtonItem(customView:)` produced
two glass platters, and forcing `.horizontalOnly` defeated the platform rail. Standard symbol
items keep their native names and functional hit regions across poses, while the unmodified
`.large` sheet removes the non-resizable grabber and custom detent. The source files are
`apple-hig/references/hig/designing-for-iphone-duo.md`, `sheets.md`, `toolbars.md`,
`accessibility.md` and `motion.md`.

- **Rule: a demo shows the real control.** When the page has a reusable view for what the slide
  teaches, the demo embeds it inert (`firstRunInert()`), and sheets go in a
  `firstRunSheetPreview(height:)` frame. Never add a look-alike copy to `Demo/`. If a page's view
  can't be built without a session, extract a small public view from it (as with
  `ProfileIdentityButton`, `SongDetailShopGlyph`, `ScoreHistoryEntry.init(songId:…)` and
  `PlayerPercentileBucket.init(topPercent:count:)`, `SongPathsSelectorRow`).
- **Web motion lives in Core:**
  - `FestivalCore/FirstRunMotion.swift` holds the web timings. The cascade steps 125 ms, rows
    80 ms, Item Shop tiles 60 ms, Rivals detail 100 ms, with a 200 ms exit.
  - Each slide's `contentStaggerCount` (one per `FirstRunCatalog` slide id; `FirstRunMotionTests`
    checks coverage) delays the title by count × 125 ms and the description one step more.
  - `FirstRunAutoScroll` glides at 30 pt/s after 100 ms and wraps to the top. Its 36 pt fades
    show only on edges that hide cards.
  - Unit tests: `FirstRunMotionTests` (every catalogue slide has a count). The hosted tests
    `FirstRunDemoCoverageTests` cover the Item Shop row phases and the six scroll templates.
- **Replays like the web.** The web remounts a slide whenever it becomes visible, so cascades
  replay each time a page is shown, keyed on `\.firstRunSlideActive`. The still override
  (`FST_DEBUG_STILL_BACKGROUND`) shows everything at rest.
- **Reduce Motion** (system or app; HIG Accessibility: "reduce automatic and repetitive
  animation"):
  - no cascade and no title fade;
  - the infinite scroll holds at the top;
  - pulses hold at 0.7;
  - rotating demos never tick: they rest on their first state with no fade or transition.
  - Every First Run motion reads the one `@FirstRunReduceMotion` value (system or app).
    Never read `accessibilityReduceMotion` alone in `FirstRun/`.
- **Pulses** reuse the Item Shop row pulse (`ShopPulseLayer`, `ShopRowPulseBorder`;
  `UKRowPulseBorderView`; see [Apple architecture](../../platforms/apple/architecture.md)).
  Accent blue marks a CTA. Your Rank supplies the guide's 2 s ease-in-out keyframes,
  0/.7/0 peak and one slide epoch to the canonical 2 pt/1 pt-outset border; a reflow,
  fold or resume keeps that phase. Song rows and the Song Details action pulse in their
  own Item Shop tone.
- **Skip removed (agent decision, FRE modal 2026-12-09; the owner may override).**
  - Close is the only early dismissal. It follows the same `closed()` bookkeeping path as the
    old Skip, so only committed/displayed slides are recorded.
  - `FirstRunControls` no longer exposes `showsSkip` or `reservesSkipRow`; the 48 pt row and its
    spacing are gone on the last slide as well as earlier slides.
  - Next/Done keep the app's prominent action and Back remains the leading native chevron.
    The white page dots stay (owner decision).
  - Rejected: retaining a no-op hidden row, or moving Skip into the toolbar where it would
    duplicate Close.
- **Next/Done use the app's prominent action (agent decision, #626; the owner may override with
  `/choose`).** The brand-blue `.glassProminent` Next failed `performAccessibilityAudit` contrast
  at AX5 on iOS 27 (iPhone and Duo folded), although its rendered fill measured about 4.95:1
  against the white label. Options: (A) `festivalProminentButton()`, the canonical prominent
  action (Choose Profile, [empty-error-states](../../patterns/empty-error-states.md) R5): white on
  `AccentText.prominentFill` (5.2:1) and a dark label on the white Increase Contrast tint;
  (B) keep `.glassProminent` with a darker tint; (C) keep the glass and accept the flag on a
  rendered measurement. Chose A: it passes the audit outright (verified on iOS 27 at AX5, iPhone
  and Duo folded), adds the Increase Contrast variant the glass lacked, and reuses one component
  instead of a First Run-only style; B is unproven against the audit's glass reading and C
  would keep a flagged control. HIG Buttons (should): "use a prominent style (accent-color
  background) for the most likely action"; HIG Accessibility (should): text at least 4.5:1, and
  "If not met by default, provide it when Increase Contrast is on"; HIG Materials: "Don't use
  Liquid Glass in the content layer". This narrows [Liquid Glass](../../design/apple/liquid-glass.md)'s
  "primary buttons in content" row for First Run.
- **Accessibility (#380, backfilled by #498).** HIG VoiceOver: "Exclude purely decorative images
  that convey no useful or actionable information".
  - Hosted (`FirstRunNativeDemosAccessibilityTests`, the shared SwiftUI of every Apple platform):
    - All 43 catalogue demos are checked, active with motion on and past their entrance. None
      exposes an element through `accessibilityChildren`.
    - The macOS real-control slides remain decorative, including Player History Sort, and
      read as one `AXStaticText` with no custom actions.
    - System and app Reduce Motion show the title and description at rest from the first frame;
      with motion allowed they fade in. Reduce Motion also holds the infinite scroll still.
    - Reduce Transparency, Less Transparency, Increase Contrast and More Contrast each remove
      its bottom fade while leaving the top unchanged ([scroll-edge](../../patterns/scroll-edge.md) R7).
  - iPhone and the simulated folded Duo at AX5
    (`FirstRunJourneyTests/testSongsGuideRealControlDemosAccessibleAtLargestText[DuoFolded]`,
    `apple-ci` journeys). The test walks all six Songs pages:
    - each slide's exact name;
    - no button, tab, toggle, cell or text from the real Sort sheet, tab bar or rows inside the
      slide;
    - reading order slide → dots → Next/Done;
    - named 44 pt Next and Done, and Back from page two;
    - `performAccessibilityAudit` on Sort, Navigation and the last page (clipped text, hit
      regions, descriptions, element detection, contrast), with no issue accepted.
  - **Rule: a real control's UIKit views need UIKit hiding.** `accessibilityHidden` is a SwiftUI
    modifier and never reaches a separate UIKit host. Each `Form`/`List` row is its own SwiftUI
    host in a collection-view cell, and a `TabView` is a `UITabBarController`. On iPhone the Sort
    Songs slide read the sheet's cells and its Title, Artist, Year and Duration buttons, and the
    Navigation slide read its tab bar and five tabs (found by #498, shipped since #380). On iOS,
    `firstRunInert()` therefore adds `FirstRunPlatformAccessibilityHider`, a background probe
    that marks every UIKit view inside the preview's frame `accessibilityElementsHidden`. It
    never marks its own ancestors (the carousel pager, the slide's AX5 scroll view). Every demo
    that shows a real control uses `firstRunInert()`, never a bare `accessibilityHidden`.
    Hosted macOS tests can't see this leak; only the XCUITest journey does.
  - **UIKit interactive sort exception.** Player History Sort opts into the modal demo stage's
    live-control contract. VoiceOver reads the narration, Mode, the optional hint, only the
    visible mode window, one "Sort Direction, …" copy element, both direction buttons, then
    Page and Done. The selected row and arrow carry `.selected`; every target is at least
    44×44 pt and the AX stacked direction keeps complete wrapping text. The score-list demo
    remains hidden from VoiceOver. HIG Onboarding (consider): "let people safely perform the
    action"; HIG Accessibility (recommended): 44×44 pt controls and state conveyed beyond
    colour; HIG VoiceOver (should): "inform VoiceOver of visible content or layout changes."

### Agent decision (Player History FRE, 2026-12-09): teach Sort with native local controls

Question: should the Player History lesson keep the cropped read-only production sheet, show
a slide-only lookalike, or recompose the production controls for local interaction?

| Option | What you'd see | Guidance (strength) | Web / native precedent | Trade-off |
|---|---|---|---|---|
| A | Cropped, inert production sheet | HIG Motion: make motion optional (should) | Existing baseline | Loses selected row and Direction in short stages; cannot teach safely |
| **B (chosen)** | Flat `UKRadioRow` / `UKSortDirectionControl` specimen with local state | HIG Onboarding: "teach interactively" (consider); Accessibility: recommended 44×44 pt (recommended); VoiceOver: expose meaningful controls (should) | Web `SortControlsDemo`; catalogue-sort R1 | More fit and accessibility states to test |
| C | First-run-only lookalike | No new native guidance | No canonical native precedent | Duplicates the shared row/direction treatment and can drift |

Chose **B** because web interaction and the canonical native controls agree, while measured
recomposition satisfies Dynamic Type without scale or clipping. HIG files:
`onboarding.md`, `accessibility.md`, `layout.md`, `voiceover.md` and `designing-for-iphone-duo.md`.
Owner may override with `/choose A` or `/choose C`.
  - **Rule:** `firstRunInert()` collapses the preview (`.accessibilityElement(children: .ignore)`)
    before `accessibilityHidden`. On macOS a menu-style `Picker`'s title label escaped
    `accessibilityHidden` alone: the Paths demo read "Instrument", "Difficulty" and "View"
    (found by #498; the carousel slide's combine had absorbed them). Test a demo's exposure with
    an `accessibilityChildren` walk: the Navigation demo's macOS `NSTabView` is an AppKit
    subview the host never lists, so `macAccessibilityTree`'s subview walk reports a tab group
    that VoiceOver doesn't reach.

### FREs reviewed (#380)

One shared implementation serves every Apple form factor. Every slide was checked against the web demo and its page's real view. Rotating slides hold still under system or app Reduce Motion.

| Page | Slides | Outcome |
|---|---|---|
| Songs (9) | song-list, sort, navigation, filter, icons, metadata, shop-highlight, new-in-shop, leaving-tomorrow | Already the real Songs UI (batch 7). The text cascade was added; Item Shop rows use the real pulse |
| Song Info (8) | chart, bar-select, view-all, top-scores, paths, shop-button, new-in-shop, leaving-tomorrow | Real score rows, `PurpleActionLabel`, the Paths sheet's real menus (`SongPathsSelectorRow`) and the real Item Shop action; web cascade |
| Player History (2) | score-list, sort | Five relative-date canonical rows; the live local-only `UKFirstRunSortDemo` |
| Statistics (7) | select-profile, switch-profile, drill-down, overview, instrument-breakdown, percentiles, top-songs | Real Select/Switch Profile actions, section header and percentile table; the stat grids use the page's cards |
| Suggestions (4) | category-card, global-filter, instrument-filter, infinite-scroll | Real filter sheet; the infinite scroll is ported |
| Leaderboards (3) | overview, experimental-metrics, your-rank | Web cascade (80 ms rows) |
| Compete (3) | hub, leaderboards, rivals | Web cascade |
| Rivals (3) | overview, instruments, detail | Real instrument headers; web cascade (80/100 ms) |
| Item Shop (4) | overview, highlighting, new-items, leaving-tomorrow | Real Songs rows with the Item Shop pulse; 60 ms tile cascade |

What's New has no demos, so it's not applicable. Android and Windows follow in their own
platform notes.

## Other pages (34 slides) — live native demos

Every remaining registered slide across Song Info (8), Player History (2), Statistics (7),
Suggestions (4), Leaderboards (3), Compete (3), Rivals (3) and Item Shop (4, `shop-views`
intentionally omitted — this lane's Shop screen has no grid/list view toggle yet) now renders a
live native mini-demo, ported from `pages/<page>/firstRun/demo/*.tsx` and the shared
`firstRun/demoData.ts`. All 43 catalog slides (9 Songs + 34 registered here) now resolve to a
live demo; `FirstRunDemoContent.hasLiveDemo(id:)` is unit-tested
(`FirstRunDemoCoverageTests.everyCatalogSlideHasALiveDemo`) against the full catalog so a future
slide added without a demo fails the build instead of silently falling back to
`FirstRunStaticIllustration`.

Shared building blocks live in `Features/FirstRun/Demo/`:
- `FirstRunDemoPool.swift` — hand-picked static sample numbers (rankings, rivals, score
  history, percentiles, rival rank/score comparisons), mirroring the shape of the web's
  `demoData.ts`. It holds no songs: song-using demos read the catalogue (see "Demo songs come
  from the catalogue" above).
- `FirstRunDemoSupport.swift` — `firstRunPulse(_:)` (the web's `pulseWrap`: a 2 pt border
  tracing the surface, opacity 0 → 0.7 → 0 over 2 s, drawn by the Item Shop row pulse's
  `ShopPulseLayer`; held at 0.7 under Reduce Motion and still on any slide but the visible one,
  via `\.firstRunSlideActive` and `FirstRunPulsePolicy`, because the paged `TabView` keeps
  neighbours alive; the sheet also pauses the backdrop, see [artwork background](../artwork-background/ios.md#power-and-frame-budget-issue-28)),
  `firstRunStagger(_:interval:)` (the web's cascading `FadeIn`, replayed each time the slide
  becomes the visible page and faded out over 0.2 s as it leaves; content appears at rest under
  Reduce Motion) and `firstRunFadeIn(delay:)` for slide text, plus shared row views
  (`FirstRunRankRow`, `FirstRunRivalRow`, `FirstRunViewAllRow`, `FirstRunInstrumentHeader`,
  `FirstRunSongArt`, which draws a real song's shared-cache artwork or a muted placeholder tile;
  `FirstRunViewAllRow` draws the real buttons' `PurpleActionSurface` and each demo passes it as
  its group card's `action:`, so it ends the card inside it like the real pages,
  [view-all-cta](../../patterns/view-all-cta.md) R1, #382)
  and `firstRunAccuracyTint(_:isFullCombo:)`, an accuracy-to-color
  ramp approximating the web's `accuracyColor` gradient.

`firstRunPulse`/`firstRunStagger` are pure SwiftUI (`withAnimation`/`repeatForever`), not
`Timer`/Combine. `firstRunStagger` uses the web `FadeIn` timing (0.4 s ease-out, 125 ms per row,
12 pt rise; `FirstRunDemoTiming`).

### Data-swap rotation (issue #27)

The web demos rotate to new data on a timer (`useSlideRotation`/`useRowSwaps`, CSS `ease` fades).
Before #27 iOS showed one static state per demo; now each rotating demo swaps like the web:
- **Core:** `FestivalCore/FirstRunDemoRotation.swift` holds the web timing (`FirstRunDemoTiming`: 5 s
  interval, 400 ms fade out → swap while hidden → 400 ms fade in), `FirstRunDemoRotation.swapCount`/
  `swapIndices` (web: 1 row per tick for up to 3 rows, 2 for 4–6, else 3, chosen at random; seeded SplitMix64 here for
  determinism), `FirstRunRowRotation` (swap rows to unused pool songs, never showing a duplicate),
  `FirstRunWindowRotation` (fixed-size windows over a pool) and `FirstRunDemoScorePattern` (the
  web's per-title `hashString` → FC/scored/none chips). Unit tests: `FirstRunDemoRotationTests`.
- **Driver:** `Demo/FirstRunDemoRotationViews.swift`. `FirstRunCarouselView` sets
  `\.firstRunDemoActive` only for the visible page while the scene is `.active`, so the
  `TabView(.page)` slides mounted off-screen run no timer (the reason rotation was skipped before).
  `.firstRunDemoTicker` is a `task(id:)` sleep loop; it also stops in Low Data Mode for demos that
  load artwork and under `FST_DEBUG_STILL_BACKGROUND`. `FirstRunDemoSwap.run` performs fade out →
  update without animation → fade in; `.firstRunSwapRow` hides the fading slots (opacity 0 plus the
  web's per-demo rise). Rows use positional identity so the same view fades instead of being
  replaced. Swapped-in artwork is prefetched into the shared bounded cache during the fade-out.
- **Reduce Motion** (system or app, `@FirstRunReduceMotion`; HIG Accessibility: "reduce
  automatic and repetitive animation"): the ticker stops (`FirstRunDemoTickerPolicy`), so each
  demo rests on its first state with no fade, rise or transition (#380, load-transition R6).
- Hosted tests: `FirstRunDemoRotationUITests` (swap order, ticker policy, cancellation
  completes, web pools/templates; an active bar-select demo advances while an inactive one
  stays still, and system or app Reduce Motion holds an active one still past its interval).
- Accessibility (#402): `FirstRunDemoRotationAccessibilityTests` hosts all 12 rotating demos
  active with motion on, samples through a swap and requires the picture to change while nothing
  becomes reachable (no element, song, placeholder or rival text). System or app Reduce Motion holds
  every one of them still. The Statistics carousel slide reads the same before and after a swap at
  Large and AX5: the same name, role, order and frames, and the targets still meet their minimum sizes.
  On iPhone at AX5, `FirstRunJourneyTests.testSongDemoRotationKeepsSlideAccessibleAtLargestText`
  (`FST_DEBUG_STILL_BACKGROUND=0`, an `apple-ci` journey) waits past a live swap and runs the AX5
  checks and `performAccessibilityAudit` again. **Rule:** a swapped-in tile's loading spinner
  (`ArtworkTile` → `FestivalLoadingView`) stays out of the accessibility children because the
  demo is `accessibilityHidden`. On macOS, `macAccessibilityTree` still lists the
  `NSProgressIndicator` behind it, because that walk also descends AppKit subviews, so test what
  VoiceOver reaches with an `accessibilityChildren` walk (as `ReloadGateAccessibilityTests.reachable`
  does).

| Slide | Rotation (web source) |
|---|---|
| `songs-song-list` | 1 row per 5 s from a 24-song pool (`SongListDemo`) |
| `songs-icons` | 2 rows, chips follow the per-title hash pattern (`SongIconsDemo`) |
| `songs-metadata` | 1 row; pills from the web `META_DATA` record picked by title hash (`MetadataDemo`) |
| `statistics-top-songs` | 4 rows, 2 per tick (`TopSongsDemo`) |
| `songinfo-bar-select` | Selection starts at bar 0 and moves every 2.5 s; detail card fades 300 ms (`BarSelectDemo`) |
| `suggestions-category-card` | The web's 4 templates in order, whole card fades with an 8 pt rise (`CategoryCardDemo`) |
| `leaderboards-experimental-metrics` | Selected metric advances every 5 s, no fade (`ExperimentalMetricsDemo`) |
| `compete-hub` | Alternates leaderboard and rivals layouts, 6 pt rise (`CompeteHubDemo`) |
| `compete-rivals` / `rivals-overview` | Above, then Below group swaps to the next window of the web's 6-rival pools, 4 pt rise |
| `rivals-instruments` | 6 rival slots, 2 per tick, each walking its own above/below pool |
| `rivals-detail` | Whole card fades; the category advances through the web's 6 and rows re-stagger |

The infinite-scroll demo's auto-scroll is ported in #380 (see below); Shop demos have no
rotation on the web either.

| Slide id | Live demo | Notes |
|---|---|---|
| `songinfo-chart` | `FirstRunSongInfoChartDemo` | Swift Charts `BarMark` (accuracy, gold when FC) with score annotated per bar |
| `songinfo-bar-select` | `FirstRunSongInfoBarSelectDemo` | Same chart; the selection stroke and detail card cycle bars like the web (see rotation table) |
| `songinfo-view-all` | `UKFirstRunSongScoresPreview` / `FirstRunSongInfoViewAllDemo` | Real `ScoreHistoryListRow`s (last one faded) + pulsing `PurpleActionLabel` "View All Scores" |
| `songinfo-top-scores` | `UKFirstRunSongScoresPreview` / `FirstRunSongInfoTopScoresDemo` | Instrument header + top leaderboard rows + pulsing "View full leaderboard" |
| `songinfo-paths` | `FirstRunSongInfoPathsDemo` | The Paths sheet's real Instrument/Difficulty/View menus (`SongPathsSelectorRow`, inert) below a still path-area placeholder (no network image fetch); selectors fade in first, as on the web |
| `songinfo-shop-button` | `FirstRunSongInfoShopPillDemo(tone: .shop)` | Song header card with the real Song Details Item Shop action (`SongDetailShopActionStyle`: breathing bag, or the titled `festivalCardCapsule` on a vertical section bar — a demo replica is a custom control, so never shipping glass (surface-materials `apple-glass-consumers`)); green |
| `songinfo-new-in-shop` | `FirstRunSongInfoShopPillDemo(tone: .new)` | Same, gold |
| `songinfo-leaving-tomorrow` | `FirstRunSongInfoShopPillDemo(tone: .leaving)` | Same, red |
| `playerhistory-score-list` | `FirstRunPlayerHistoryScoreListDemo` | macOS keeps its real `ScoreHistoryListRow`s; UIKit uses `UKFirstRunScoreListDemo` with the same five-entry pool |
| `playerhistory-sort` | `FirstRunPlayerHistorySortDemo` | macOS keeps the sheet preview; UIKit uses the live, local-only `UKFirstRunSortDemo` |
| `statistics-select-profile` | `FirstRunStatsSelectProfileDemo` / `UKFirstRunBarSpecimen` | Player card with the production Select Profile action |
| `statistics-switch-profile` | `FirstRunStatsSwitchProfileDemo` / `UKFirstRunBarSpecimen` | The production Switch Profile action on the second Statistics slide |
| `statistics-drill-down` | `FirstRunStatsDrillDownDemo` | 2-col stat grid; drillable cards pulse |
| `statistics-overview` | `FirstRunStatsOverviewDemo` | 2-col global summary stat grid |
| `statistics-instrument-breakdown` | `FirstRunStatsInstrumentBreakdownDemo` | Real `InstrumentSectionHeader` + 2-col stat grid |
| `statistics-percentiles` | `FirstRunStatsPercentilesDemo` | The real `PlayerPercentileTableCard` |
| `statistics-top-songs` | `FirstRunStatsTopSongsDemo` | 4 catalogue song rows (art, artist · year) with the web's demo percentile badges |
| `suggestions-category-card` | `FirstRunSuggestionsCategoryCardDemo` | Rotating themed card of 2 catalogue songs: the real `SuggestionCategoryCardView` with a session, else a redacted approximation |
| `suggestions-global-filter` | `FirstRunSuggestionsGlobalFilterDemo` | The real `SuggestionsFilterSheet` in a sheet preview |
| `suggestions-instrument-filter` | `FirstRunSuggestionsInstrumentFilterDemo` | The same sheet with its per-instrument sections |
| `suggestions-infinite-scroll` | `FirstRunSuggestionsInfiniteScrollDemo` | The web's 6 category cards glide up at 30 pt/s and loop, with 36 pt edge fades only on edges hiding cards (`FirstRunAutoScroll`); still under Reduce Motion |
| `leaderboards-overview` | `UKFirstRunRankingsPreview` / `FirstRunLeaderboardsOverviewDemo` | Shared instrument header + measured grouped native rows, no CTA |
| `leaderboards-experimental-metrics` | `UKFirstRunRankByPreview` / `FirstRunLeaderboardsExperimentalMetricsDemo` | Interactive production radio rows, local-only visible-row rotation, no card or row hints |
| `leaderboards-your-rank` | `UKFirstRunRankingsPreview` / `FirstRunLeaderboardsYourRankDemo` | Measured rank window, player band, bare canonical CTA and guide-epoch pulse |
| `compete-hub` | `FirstRunCompeteHubDemo` | Alternates compact rankings and rivals above/below, like the web |
| `compete-leaderboards` | `FirstRunCompeteLeaderboardsDemo` | Reuses `FirstRunLeaderboardsOverviewDemo` |
| `compete-rivals` | `FirstRunCompeteRivalsDemo` | Above/Below rival rows (2 each), rotating |
| `rivals-overview` | `FirstRunRivalsOverviewDemo` | Above/Below rival rows (3 each), staggered and rotating |
| `rivals-instruments` | `FirstRunRivalsInstrumentsDemo` | Per-instrument rival sections under the real `InstrumentSectionHeader`, rotating 2 slots per tick |
| `rivals-detail` | `FirstRunRivalsDetailDemo` | Category card ("Closest Battles" first) of 3 catalogue songs with demo rank comparisons; cycles the web's 6 categories |
| `shop-overview` | `UKFirstRunSongListPreview(.itemShopOverview)` | Measured 2–5-column grid of whole `UKArtworkTileView` tiles |
| `shop-highlighting` | `UKFirstRunSongsPreview(.itemShopRows(nil))` | Truthful membership alternates green and plain guide rows |
| `shop-new-items` | `UKFirstRunSongsPreview(.itemShopRows(.new))` | Truthful gold/green/plain guide rows, without the Songs caption |
| `shop-leaving-tomorrow` | `UKFirstRunSongsPreview(.itemShopRows(.leavingTomorrow))` | Truthful red/green/plain guide rows plus the simulation caption |

Simplified vs. the web on every demo: song-using demos show catalogue songs and their art, but
ranks, scores and percentiles are static demo numbers rather than the player's session data
(matching the web's own first-run pools). Player History Sort is the first UIKit demo opt-in to accessible interaction and native
recomposition; other offered demos remain inert until their own control's design record opts in.

## Known gaps / follow-ups

- `shop-views` slide omitted pending the Shop grid/list view toggle (add it back to
  `FirstRunCatalog.shop` once that toggle ships).
- `ready` is always `true`: `FestivalSession` resolves the selected-player identity synchronously
  from storage at init, so there's no async gap where gates could evaluate against stale data on
  this platform. Revisit if a future async gate dependency is added.
- XCUITest: `FirstRunJourneyTests.swift` (Next first and Back in the bar
  before the title (`testNextFirstThenBackAppears`), Done on the last page, ≥44 pt Next/Done
  frames and near-miss taps on Back/Next/Close read as buttons
  (`testControlsAcceptNearMissesAndReadAsButtons`), one Close and the guide title on every
  slide (`testEmbeddedSheetDemosKeepOneCloseAndTheGuideTitle`), native navigation-bar
  Close labelled "Close" (`testCloseIsNativeToolbarButton`), the page's navigation title on launch
  and on a Settings replay (`testGuideShowsPageTitleInNavigationBar`), slab and Duo rail
  geometry gates, swipe-down dismissal, viewed-pages-only across a relaunch; needs
  `mock_service.py --port 8765`).
- `contracts/product.json` has no `first-run` control entry yet (orchestrator-owned file, not
  edited by this lane) — `check_docs.py` reports the same pending "topic not in contracts"
  warning that `songs-section-index` already has on `master`.
