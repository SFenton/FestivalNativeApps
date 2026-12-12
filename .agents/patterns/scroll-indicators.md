# Scroll indicators

> **What:** scroll-indicator policy for app-owned scroll surfaces: iPhone, iPad and iPhone Duo hide every UIKit indicator, while macOS follows the system scroll-bar preference. **Read when:** adding or changing a scroll view or text view, or asking where the policy lives.

Status: **current**, 2026-12-07. Provenance: iOS owner decision (S1), #356, #279.

## Intent

On iPhone, iPad and iPhone Duo, no app screen shows a scroll indicator. Scrollability stays apparent through [scroll-edge](scroll-edge.md) fades and cut-off content. On Mac, scroll bars follow the system Show scroll bars setting.

## Web source (behavior reference)

| Web | Behavior |
|---|---|
| `FortniteFestivalWeb/src/index.css` (`* { scrollbar-width: none; }`, `::-webkit-scrollbar { display: none; }`) | The web hides every browser scroll bar. iOS matches that behavior; macOS keeps the native system setting. |

## Rules

- **R1. iOS, iPadOS and Duo: no indicators, ever.** Every app-owned UIKit `UIScrollView`, `UICollectionView` and `UITextView`, including paged, horizontal, zoomable and non-scrolling text views, hides both indicators. Construct them as `UKScrollView`, `UKCollectionView` or `UKTextView`, or subclass one of those bases. Their initializers apply `UKScrollIndicators` in `UKScrollSurfaces`; never write either indicator flag or indicator insets elsewhere. A package-owned scroll view the app adopts calls `ukApplyScrollIndicatorPolicy()`. Alerts, menus, Safari, the photo picker, the keyboard and system search suggestions are outside app ownership. Guards: `apple-uikit-indicator-write`, `apple-uikit-raw-scroll-surface`.
- **R2. No in-app scroll-bar setting.** Settings has no scroll-bar toggle; HIG Settings says to honor systemwide settings rather than duplicate scrolling choices (should).
- **R3. macOS keeps system indicators.** SwiftUI uses `.automatic`, so System Settings › Show scroll bars decides. Only paged carousels, the attachment strip and the Paths chart hide indicators with `.hidden`, never `.never`. Hidden content remains reachable to VoiceOver with 44 pt targets (`FeedbackAttachmentStripAccessibilityTests`, #486). Guard: `apple-hidden`.
- **R4. Every scrollable surface shows that it scrolls without a bar.** Each edge with more iOS content gets a [scroll-edge](scroll-edge.md) fade or a cut-off row/card. HIG Scroll views: "Make it apparent when content is scrollable… displaying partial content at the edge of a view indicates that there's more content."
- **R5. Scroll only when content overflows (owner request, 2026-12-06).** UIKit calls `ukScrollsOnlyWhenOverflowing(keepsPullGesture:)`; never force `alwaysBounceVertical = true` at a call site. Force bounce only for an installed `UIRefreshControl` or another owned pull gesture, then re-evaluate after adding or removing it. SwiftUI uses `.scrollBounceBehavior(.basedOnSize)`. Guard: `apple-forced-bounce`. A nested (non-root) UIKit scroller that runs under a sheet header sets `contentInsetAdjustmentBehavior = .always`: with bounce off, fitting content is not vertically scrollable, so `.automatic` drops the top safe-area inset and the first row rests under the header (Paths, #714).

**Owner decision (2026-12-07, iOS bug pass 2 S1; supersedes #356's R1/R3 for iOS/iPadOS/Duo).** "I want *no* screens in the app to show the scrollbar. Find the best way to genericize this to as few sources to edit as possible."

Options weighed for the mechanism: per-site writes were rejected because about 30 sites would regress independently; `UIScrollView.appearance()` was rejected because the properties are not `UI_APPEARANCE_SELECTOR`s and it reaches system UI; swizzling was rejected as global and fragile; a hierarchy walker was rejected because it misses transient surfaces and adds per-layout work; app base classes plus one constant and guards were chosen, so a policy change touches one file and CI blocks raw construction.

macOS keeps system bars under HIG Settings' systemwide-preference rule. VoiceOver, Full Keyboard Access and Switch Control scrolling are unaffected. The indicator's drag-to-scrub is lost on iOS and is mitigated by section indexes, pagers and R4 cues. The owner may override with `/choose`.

## Canonical implementation

| Sub-behavior | Apple implementation | Android | Windows |
|---|---|---|---|
| iOS: no indicators (R1) | `apple/Sources/FestivalUI/UIKit/Common/UKScrollSurfaces.swift`: `UKScrollIndicators`, `UKScrollView`, `UKCollectionView`, `UKTextView` | — | — |
| macOS: system bars (R3) | SwiftUI `.automatic`; existing `HorizontalCarousel`, `FeedbackAttachmentStrip` and `SongPathsSheet` `.hidden` exceptions | — | — |
| Overflow-only bounce (R5) | `apple/Sources/FestivalUI/UIKit/Common/UKScrollOverflow.swift` | — | — |

`TODO(orchestrator)`: owner 2026-12-07 asked for iOS only. Decide whether Android/Windows follow the web (no bars) or the platform.

## Known debt

None on Apple.

## Guards (`tools/pattern_guard.py`)

- `scroll-indicators/apple-uikit-indicator-write`: only `UKScrollSurfaces` writes UIKit indicator flags or insets (R1).
- `scroll-indicators/apple-uikit-raw-scroll-surface`: UIKit scroll surfaces must use a UK base (R1).
- `scroll-indicators/apple-hidden`: macOS keeps only the three existing `.hidden` exceptions (R3).
- `scroll-indicators/apple-forced-bounce`: bounce is owned by `UKScrollOverflow` (R5).
