# What's New changelog — iPhone notes

> **What:** the SwiftUI What's New sheet, its launch gate and Settings replay as built, decisions and open gaps. **Read when:** changing the changelog content, gate or sheet on iPhone. Spec: [spec.md](spec.md).

The UIKit sheet uses the same Duo dismissal policy: a vertical rail keeps Close and
removes the bottom Dismiss bar. The hidden footer releases its button's bottom
constraint so the remaining notes occupy the body without compressing a 44 pt control.
UIKit release notes wrap with the shared Dynamic Type-scaled `UKFont.swiftUILeading`,
and the compact Dismiss capsule preserves the SwiftUI cover's padded height.
The scroll view uses the modal's horizontal safe area so notes wrap before the Duo rail.
Its `UKPinnedFadeScrollView` adapts the direct release/group rows through
`UKPinnedFadeStack`, so they fade under the native sheet bar without masking the
viewport or the Dismiss bar.
Entry and section stacks align leading like the SwiftUI `VStack(alignment: .leading)`:
a heading hugs its text, and only section views and note rows are pinned to the column
width so notes wrap there. A heading stretched across a 794 pt iPad column read back as
rotated text in the AX5 journey's OCR (#712).
Apple HIG [Typography](https://developer.apple.com/design/human-interface-guidelines/typography)
preserves legibility as text scales; [Buttons](https://developer.apple.com/design/human-interface-guidelines/buttons)
calls for a hit region of at least 44×44 pt.

## Architecture

| Piece | File | Notes |
|---|---|---|
| Data + hash + seen store | `FestivalCore/Changelog.swift` | `Changelog.entries` decoded from the bundled `Apps/iOS/WhatsNew.json` (generated per release build; checked-in placeholder `2610.01.01`), `decode(_:)` bounds it; `hash(_:)` reproduces `calculateChangelogHash`; `emptyHash` never shows; `displayEntries` drops Manual; `ChangelogSeenStore` (`fst.changelog.seen.v1`, ≤1 KB, empty/oversized hash → unseen) |
| Sheet | `Features/WhatsNew/WhatsNewSheet.swift` | Each entry: Title 3 semibold heading (`Version …`, or for testers `Changes Since Release …` / `Changes So Far (No Release Yet)`) over Headline category headings from `groups` (none when every note is uncategorized, like TestFlight's text). `NavigationStack` inline title `What's New · <CFBundleShortVersionString>`, opaque `cardBackground` (page, nav bar, `presentationBackground`), bullets as primary text, **Dismiss** in an opaque `safeAreaInset(.bottom)` bar with a hairline (the list ends above it), toolbar ✕ |
| Launch gate | `Features/WhatsNew/WhatsNewModifier.swift` | `.whatsNew(session:)` over `WhatsNewLauncher.shared` (tests inject their own); resolves once per process; waits `settleDelay` (700 ms) so the launch page's `.firstRun` claims first, then claims `FirstRunCenter` slot `whats-new`; re-checks whenever `activeKey` returns to nil; `onDismiss` stores `{version, hash}` and releases the slot |
| Root hook | `App/FestivalRootView.swift` | One additive `.whatsNew(session: session)` line after the global-search sheet |
| Replay | `Features/Settings/SettingsScreen.swift` | Version card row `fst.settings.whats-new` ("Show") |
| Install channel | `FestivalCore/AppDistribution.swift` | `AppDistributionResolver.shared` (`@Observable`; issue #80): Debug answers `FST_DEBUG_DISTRIBUTION` (default `development`) without StoreKit; Release treats an `appStoreReceiptURL` named `sandboxReceipt` as TestFlight at once (iOS/iPadOS; macOS's `_MASReceipt/receipt` can't tell), else races `AppTransaction.environment` against 10 s. Only a definitive answer is cached. A timeout/error publishes a provisional `.appStore`; a timed-out probe keeps running and upgrades `channel`, and a failed one is retried on the next call. `channel == nil` is *pending*. `WhatsNewChannelSheet` (launch, Settings replay, Mac command) shows a spinner (`fst.whats-new.pending`) then, for TestFlight/development, the tester list; App Store installs never see it. The hash ignores tester sections |

## Debug (`FST_DEBUG_WHATS_NEW`)

| Value | Debug behavior (Release is always `on`) |
|---|---|
| unset / other | `off`: never auto-present |
| `on` | Real gate |
| `fresh` | Forget stored dismissal once at launch, then real gate |
| `force` | Present every launch |

`FST_DEBUG_DISTRIBUTION=appstore|testflight|development` (Debug only, default `development`) picks the channel for screenshots and tests.
`delayed-testflight` uses a synthetic slow result without contacting StoreKit. Replay from Settings before the answer to exercise the pending state; automatic presentation prefetches the channel. The native journey requires one named busy indicator and no notes until the answer, with Close still available. Use the shared large loading arc for this state ([HIG Loading](https://developer.apple.com/design/human-interface-guidelines/loading): clearly communicate when content is loading).

`FST_DEBUG_WHATS_NEW_FILE=<path>` (Debug only; `Changelog.resolveEntries`, same contract as Windows): a non-empty path replaces the bundled `WhatsNew.json` with that document; the show-once hash follows the loaded document, and an unreadable or invalid file gives no entries (never presented). Release ignores it. Fixture: `tools/windows/fixtures/whats-new-grouped.json` (#434).

## Decisions

- Gate on the content hash (web parity), not on the native app version; the title shows the native version because the card lives in the native app.
- Launch and Settings replay both use `whatsNewPresentation(isPresented:)`, built on the shared `festivalModalPresentation` ([modal-shell](../../patterns/modal-shell.md) R12, #368): a full-height `fullScreenCover` on iPhone (operator, 2026-09-28: the large sheet's curved bottom corners exposed the page and content scrolled visibly under Dismiss), a sheet on macOS. A cover has no system swipe-down, so `PullDownToDismiss` (iOS 18+) closes it when the list is pulled ≥ 80 pt past its top and released (operator batch 6, 6.14). Dismiss is full width with centred text (web parity; 6.14's centring was a Windows repro). Close is the shared `FestivalModal`'s system Close, top-right (issue #23 moved it from a leading hand-drawn ✕).
- Category groups (issue #80, owner scope update): render `groups` / `testflight.groups` exactly as `versioning.py` writes them (page order, prefixes stripped, null = "Other" last); never re-classify in the app. Documents without `groups` show flat notes. The old "New Since …" / "In This Build vs. Release …" pair is gone: testers see one list, the same as TestFlight's What to Test. HIG `apple-hig/references/hig/typography.md`: "Adjust weight, size and color as needed to emphasize important information and show hierarchy" (Title 3 over Headline, built-in styles for Dynamic Type); `loading.md`: "Show something quickly" (spinner while pending, never wrong notes).
- Natives no longer mirror the web changelog (operator, 2026-10-01): content is the iOS-only notes per released version. `WhatsNewLauncher` takes `changelogHash` (default `Changelog.currentHash`) because SwiftPM tests have no app bundle and would otherwise see an empty changelog.

## Tests

`FestivalCoreTests/ChangelogTests.swift` (decode/bounds (40 bullets per release entry, 120 in the tester list, 24 groups), category groups and tester list, bundled placeholder, hash, JSON escaping, Title Case, Manual filter, seen store, channel resolver: sandbox receipt, pending, timeout + late answer, error retry); `FestivalUITests/WhatsNewAndServiceInfoTests.swift` (debug-mode parse, pending gate, slot exclusion, hosted render with category headings and the pending spinner); `FestivalUITests/WhatsNewAccessibilityTests.swift` (#434, hosted AppKit tree; the same SwiftUI on iPhone, iPad, Duo and Mac): store, TestFlight and development installs read the version or tester heading, each category heading (`AXHeading`) then its bullets in page order and Dismiss last, with "•" hidden and no empty heading; reading order matches the visual order; the pending spinner is the named busy indicator `fst.whats-new.pending`; beside the Duo vertical bar the same notes without Dismiss; Dismiss is a full-width bottom bar outside the list (element ≥ 44 pt, visible button ≥ 28 pt on macOS); long notes and headings wrap rather than truncate in a 240 pt column (layout only: macOS hosting ignores Dynamic Type, so this is not AX5 evidence). `iOSUITests/WhatsNewAccessibilityJourneyTests.swift` (#434; runs in `apple-ci`'s "iPhone simulator journeys" step (portrait) and "iPad simulator journeys" step (portrait and landscape, iPad Pro 11-inch (M5)) with `ios_sim.py uitest --device <ci-device UDID> --fail-on-skip` against `tools/mock_service.py --large-catalogue` on 8765; locally `ios_sim.py uitest --only WhatsNewAccessibilityJourneyTests` with `TEST_RUNNER_FST_WHATS_NEW_FIXTURE_URL` for another port; fixture `tools/windows/fixtures/whats-new-grouped.json` via `FST_DEBUG_WHATS_NEW_FILE`) is the AX5 evidence: it launches the cover at the default size and at AX5, reveals every heading and bullet between the bars, requires each to read back whole (Vision OCR) with a recognized line height > 1.35× the default (measured ≥ 2.2× on iPhone and iPad), headings in reading order with the header trait, a scoped `performAccessibilityAudit` (Dynamic Type, clipped text, hit region, description) clean, Close and Dismiss hittable, Dismiss ≥ 44 pt on screen, its title > 1.35× taller (measured 2.35–2.44× on iPad) and closing the cover; an iOS 27.0 audit "partially unsupported" flag on a note or Dismiss passes only as `dynamic-type-grows` with that text's growth from the same run (#682); iPhone portrait (the iPhone app is portrait-only), iPad portrait and landscape (HIG Typography "Keep text truncation to a minimum as font size increases… Avoid truncating text in scrollable regions unless people can open a separate view for the rest"; Accessibility "Ideally, offer text enlargement of at least 200%"). A skipped or missing journey fails the step (`--fail-on-skip`), and `tools/tests/test_apple_ci_journeys.py` (contracts) keeps both forms listed. `iOSUITests/WhatsNewJourneyTests.swift` (launch → Dismiss → relaunch not shown; Settings replay; pull-down dismissal + centred Dismiss; needs `tools/mock_service.py --port 18791`).
