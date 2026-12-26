# What's New changelog — iPhone notes

> **What:** the SwiftUI What's New sheet, its launch gate and Settings replay as built, decisions and open gaps. **Read when:** changing the changelog content, gate or sheet on iPhone. Spec: [spec.md](spec.md).

The UIKit sheet uses the same Duo dismissal policy: a vertical rail keeps Close and
removes the bottom Dismiss bar. The hidden footer releases its button's bottom
constraint so the remaining notes occupy the body without compressing a 44 pt control.
UIKit release notes wrap with the shared Dynamic Type-scaled `UKFont.swiftUILeading`,
and the compact Dismiss capsule preserves the SwiftUI cover's padded height. The `UKPinnedFadeCollectionView` uses `UICollectionViewFlowLayout` (`estimatedItemSize = .zero`)
with `UKWhatsNewLayoutCache` pre-computing exact item sizes and bullet `NSAttributedString`s once
per `(width, traits)`, eliminating mid-scroll self-sizing, R-tree updates and string allocation.
`UICollectionViewDiffableDataSource` realizes only visible heading and bullet items through
bounded `UKIdentityReusePool` slots (18 headings + 42 bullets = 60 slots, matching Notifications'
P4 cap) so scrolling back and forth early-outs in `UKBindingKeyed` without re-rasterizing `A8`
label textures. Both pooled `UKSelfSizingCell` classes use direct frame layout (zero Auto Layout
constraints, zero `UIStackView`s) with transparent `UILabel` backing stores (`A8` monochrome masks).
Heading labels remain leading-aligned, hug their text and wrap at the column width, while bullets
keep a decorative, hidden single-line dot 8 pt before the text aligned via exact ascender math.
`UKWhatsNewTypography` caches the entry heading, section heading, body and subheadline fonts,
bullet glyph dimensions/baseline offset and the SwiftUI-leading paragraph style by
`UKRenderedTraitInputs`; trait and hidden-pool refreshes keep reused cells current.
On iOS 26+, `UKSheetNavigationController` owns the native `UKScrollEdge` top edge and
there is no collection or cell `CAGradientLayer` mask and no scroll-offset observer for
the fade. Before iOS 26, `UKPinnedRowFade.update(in:)` runs from the collection layout
callback and the accessibility observer so only the visible crossing rows receive masks.
Each cell resets its legacy mask in `prepareForReuse()`.
The collection conforms to `UKScrollReflowSource` through stable note identifiers and
registers with `ukRegisterScrollReflow`, which also installs the page-owned
`UKNativeDragRate` binding. A fold captures the first visible semantic item and restores
its viewport offset when the new layout completes. `UKPullDownToDismiss` observes
`contentOffset` only from a `.began` pan through `.ended` or `.cancelled`, samples the
release once, then invalidates the observation before applying the 80 pt threshold.
An old heading stretched across a 794 pt iPad column read back as rotated text in the
AX5 journey's OCR (#712); the pooled heading keeps its accessibility frame text-sized.
Apple HIG [Typography](https://developer.apple.com/design/human-interface-guidelines/typography)
preserves legibility as text scales; [Buttons](https://developer.apple.com/design/human-interface-guidelines/buttons)
calls for a hit region of at least 44×44 pt. The routed list guidance is
`apple-hig/references/hig/lists-and-tables.md` ("Lists and tables" — prefer system
scroll/list behavior and preserve a clear reading order; should); its content-list
implementation remains native UIKit rather than web chrome.

## Architecture

| Piece | File | Notes |
|---|---|---|
| Notes | `FestivalCore/ReleaseNotes.swift` | Hardcoded (owner, 2026-12-07): iOS/iPadOS/Duo get one unheaded entry of category sections (Songs … Performance, General), macOS its first-release line. Edit with each App Store release |
| Data + hash + seen store | `FestivalCore/Changelog.swift` | `Changelog.entries` = `ReleaseNotes.entries`; `hash(_:)` reproduces `calculateChangelogHash`; `emptyHash` never shows; `displayEntries` drops Manual; `ChangelogSeenStore` (`fst.changelog.seen.v1`, ≤1 KB, empty/oversized hash → unseen) |
| Sheet | `Features/WhatsNew/WhatsNewSheet.swift` (macOS, hosted tests), `UIKit/Features/Settings/UKWhatsNew.swift` (iOS) | Each entry: an optional Title 3 semibold heading over Headline category headings (none for an unheaded section). UIKit accepts injected `entries` (default `Changelog.displayEntries()`), flattens them into stable semantic items and renders with `UKPinnedFadeCollectionView` + `UICollectionViewFlowLayout` + `UKWhatsNewLayoutCache` + bounded `UKIdentityReusePool` + diffable source. No pending state. `NavigationStack` inline title `What's New · <CFBundleShortVersionString>`, opaque `cardBackground` (page, nav bar, `presentationBackground`), bullets as primary text, **Dismiss** in an opaque `safeAreaInset(.bottom)` bar with a hairline (the list ends above it), toolbar ✕ |
| Launch gate | `Features/WhatsNew/WhatsNewModifier.swift` | `.whatsNew(session:)` over `WhatsNewLauncher.shared` (tests inject their own); resolves once per process; waits `settleDelay` (700 ms) so the launch page's `.firstRun` claims first, then claims `FirstRunCenter` slot `whats-new`; re-checks whenever `activeKey` returns to nil; `onDismiss` stores `{version, hash}` and releases the slot |
| Root hook | `App/FestivalRootView.swift` | One additive `.whatsNew(session: session)` line after the global-search sheet |
| Replay | `Features/Settings/SettingsScreen.swift` | Version card row `fst.settings.whats-new` ("Show") |

## Debug (`FST_DEBUG_WHATS_NEW`)

| Value | Debug behavior (Release is always `on`) |
|---|---|
| unset / other | `off`: never auto-present |
| `on` | Real gate |
| `fresh` | Forget stored dismissal once at launch, then real gate |
| `force` | Present every launch |

## Decisions

- **Hardcoded notes (owner, 2026-12-07).** The sheet lists `ReleaseNotes` on every install, replacing the per-build `WhatsNew.json`, the tester list and `AppDistributionResolver`'s TestFlight/App Store detection (and its pending spinner). Release-note trailers had produced 71 uncurated bullets for 2612.07 (over the 40-bullet cap, with duplicates and a trailer lost in a squash merge), so the owner approved a curated 37-note list and chose to ship it as code until a later release reads the notes from the service. The App Store and TestFlight text still come from trailers; keep them in step with this file.
- Gate on the content hash (web parity), not on the native app version; the title shows the native version because the card lives in the native app.
- Launch and Settings replay both use `whatsNewPresentation(isPresented:)`, built on the shared `festivalModalPresentation` ([modal-shell](../../patterns/modal-shell.md) R12, #368): a full-height `fullScreenCover` on iPhone (operator, 2026-09-28: the large sheet's curved bottom corners exposed the page and content scrolled visibly under Dismiss), a sheet on macOS (the Duo coverage is refined below, 2026-12-26). A cover has no system swipe-down, so `PullDownToDismiss` (iOS 18+) closes it when the list is pulled ≥ 80 pt past its top and released (operator batch 6, 6.14). Dismiss is full width with centred text (web parity; 6.14's centring was a Windows repro). Close is the shared `FestivalModal`'s system Close, top-right (issue #23 moved it from a leading hand-drawn ✕).
- **Sheet on every Duo pose (owner, 2026-12-26, refining the 2026-09-28 cover).** What's New and Privacy Policy present identically on the same window: `WhatsNewPresentationStyle.usesSheet(layout)` is `layout.pose != .standard`, so the folded outer display, the unfolded inner display and the book/tent fold all get the centred sheet; iPhone, iPad and standard-pose windows keep the full-screen cover. The folded-Duo cover was never an explicit owner decision — a side effect of the old regular-width coverage rule — and the owner chose to unify on one canonical `DeviceLayout` read. Both consumers read the same policy: the SwiftUI `whatsNewPresentation(isPresented:)` (via `festivalModalPresentation`) and the UIKit `UKWhatsNew.make` (sheet coverage plus `regularWidth: layout.windowWidthClass == .regular`, decoupled from coverage so the folded Duo gets the `.pageSheet` form, matching Privacy Policy there). `UKSheet.present` sizes from `presenter.ukWindowLayout.windowWidthClass` — the shell's published layout, the one every coverage decision reads — not the presenter's trait, so a sheet never sizes from a window the layout has already re-classified. HIG Sheets: a sheet presents "a scoped, context-related task people complete before returning to the parent view" (the changelog is a Settings-scoped task); HIG Designing for iPhone Duo: "Preserve functionality, element state, hierarchy, and access across displays/poses" (must). The material difference stays: Privacy Policy is glass (`.clear` background + `UKSheetNavigationController.applyBackground()`), What's New is the opaque `cardBackground` (sheet-fade Phase 0 constraint). Evidence: `WhatsNewPresentationStyleTests` (folded and book poses → sheet; iPhone and iPad → cover).
- Category headings (issue #80): page order (Songs … General), Title 3 over Headline. HIG `apple-hig/references/hig/typography.md`: "Adjust weight, size and color as needed to emphasize important information and show hierarchy" (built-in styles for Dynamic Type).
- Natives no longer mirror the web changelog (operator, 2026-10-01): content is the iOS-only notes per released version. `WhatsNewLauncher` takes `changelogHash` (default `Changelog.currentHash`) because SwiftPM tests have no app bundle and would otherwise see an empty changelog.

## Tests

`FestivalCoreTests/ChangelogTests.swift` (the hardcoded notes: one unheaded entry, unique sentences, Songs first and General last on iOS, shown unfiltered; hash, JSON escaping, Title Case, Manual filter, seen store); `FestivalUITests/WhatsNewAndServiceInfoTests.swift` (debug-mode parse, pending gate, slot exclusion, hosted render with headings); `FestivalUITests/WhatsNewAccessibilityTests.swift` (#434, hosted AppKit tree; the same SwiftUI on iPhone, iPad, Duo and Mac): each heading, each category heading (`AXHeading`) then its bullets in page order and Dismiss last, with "•" hidden and no empty heading; reading order matches the visual order; beside the Duo vertical bar the same notes without Dismiss; Dismiss is a full-width bottom bar outside the list (element ≥ 44 pt, visible button ≥ 28 pt on macOS); long notes and headings wrap rather than truncate in a 240 pt column (layout only: macOS hosting ignores Dynamic Type, so this is not AX5 evidence). `FestivalUITests/WhatsNewPresentationStyleTests.swift` pins the coverage policy: the folded and book Duo poses present a sheet, iPhone and iPad present the cover, and the assertions name the pose. `FestivalUITests/UKWhatsNewCollectionTests.swift` verifies the hosted UIKit architecture: virtualized collection and flat cells, equal-key `UKBindingKeyed` early-out, shared typography caching, iOS 26 native edge with no row masks, heading frames/header traits, hidden bullet glyphs, AX5 growth and wrapping, Duo Dismiss visibility, semantic reflow anchors and active-pan-only pull observation/threshold behavior. `iOSUITests/WhatsNewAccessibilityJourneyTests.swift` (#434; runs in `apple-ci`'s "iPhone simulator journeys" step (portrait) and "iPad simulator journeys" step (portrait and landscape, iPad Pro 11-inch (M5)) with `ios_sim.py uitest --device <ci-device UDID> --fail-on-skip` against `tools/mock_service.py --large-catalogue` on 8765; locally `ios_sim.py uitest --only WhatsNewAccessibilityJourneyTests` with `TEST_RUNNER_FST_WHATS_NEW_FIXTURE_URL` for another port; its `readingOrder` is a subset of the hardcoded notes, so update it when a listed note changes) is the AX5 evidence: it launches the cover at the default size and at AX5, verifies the initially materialized ordered prefix, scrolls forward to materialize later notes and checks their heading traits/no-glyph invariant, reveals every listed heading and bullet between the bars, requires each to read back whole (Vision OCR) with a recognized line height > 1.35× the default (measured ≥ 2.2× on iPhone and iPad), headings in reading order with the header trait, a scoped `performAccessibilityAudit` (Dynamic Type, clipped text, hit region, description) clean, Close and Dismiss hittable, Dismiss ≥ 44 pt on screen, its title > 1.35× taller (measured 2.35–2.44× on iPad) and closing the cover; an iOS 27.0 audit "partially unsupported" flag on a note or Dismiss passes only as `dynamic-type-grows` with that text's growth from the same run (#682); iPhone portrait (the iPhone app is portrait-only), iPad portrait and landscape (HIG Typography "Keep text truncation to a minimum as font size increases… Avoid truncating text in scrollable regions unless people can open a separate view for the rest"; Accessibility "Ideally, offer text enlargement of at least 200%"). A skipped or missing journey fails the step (`--fail-on-skip`), and `tools/tests/test_apple_ci_journeys.py` (contracts) keeps both forms listed. `iOSUITests/WhatsNewJourneyTests.swift` (launch → Dismiss → relaunch not shown; Settings replay; pull-down dismissal + centred Dismiss; the first hardcoded note wraps whole on the 402 pt iPhone and the folded Duo; needs `tools/mock_service.py --port 18791`).
