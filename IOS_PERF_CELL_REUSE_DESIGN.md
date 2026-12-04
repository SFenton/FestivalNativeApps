# iOS list-cell reuse: is P4 a recognized pattern, and what should the app standardize on?

Status: design only (research agent, 2026). No app code, device or simulator use. Baseline: `users/stefen/ios-perf` HEAD `6c7e74470` (T28: 12/12 pages pass on device). The orchestrator commits this file.

## 1. Short answer

**Partly.** P4 combines two well-known techniques with one unusual mechanism.

| P4 ingredient | Recognized? | Where else |
|---|---|---|
| Keep the view that last showed item X, and show X again without rebinding | **Yes, standard** | Android RecyclerView `mCachedViews` with stable IDs, which re-attaches without `onBindViewHolder`. Texture `ASCellNode` is per item and not reused. Signal-iOS "dedicated" cells. UIKit's own iOS 15 prepared-cell "waiting state" (WWDC21 10252). The Suggestions card cache in this app. |
| Skip configuration when the bound inputs are equal (the binding-key early-out) | **Yes, standard** | Epoxy `ItemModel` ("content must be equatable"), `React.memo`, SwiftUI `EquatableView`, RecyclerView DiffUtil payloads. |
| Implement identity affinity by **using the item's identity as the UIKit reuse identifier** | **Unconventional** | Apple, Epoxy, Signal, RecyclerView `viewType` and FlashList `getItemType` all key reuse queues by **structure or style**, not by identity. No project we found uses per-item reuse IDs. It is legal: the reuse queue simply becomes a per-identity slot. Its costs are that each identifier keeps its own unbounded queue that cannot be purged, and memory is bounded only by the pool size (59 + overflow). |

UIKit **forbids** the textbook RecyclerView form, an external cell cache consulted before dequeue: "Expected dequeued view to be returned to the collection view in preparation for display… Avoid dequeuing views without a request" ([SO 79183200](https://stackoverflow.com/questions/79183200)). On UIKit, identity affinity is therefore legal at only two levels:
1. the **cell**, through the reuse identifier (P4), or
2. the **content view**, through an identity cache hosted inside whatever cell is dequeued. This is the Texture, Signal and Suggestions approach.

**Recommendation.** Replace the reuse-identifier pool with option **C**, a bounded, identity-keyed *content-view* LRU hosted in a single-reuse-ID host cell, behind one shared canonical component. Keep P4's binding-key early-out as part of that component. P4 stays the fallback if C does not match it on device. C combines the industry-recognized form (RecyclerView view cache, Texture nodes, Signal dedicated cells) with Apple's rule of structural reuse IDs. It also fixes two P4 weaknesses: memory is purgeable and has an explicit bound, and the mechanism already exists unbounded in Suggestions, so one component removes a parallel implementation. Option **B**, the pure Apple and Epoxy recipe with no identity cache, is the long-term ideal, but it is a rewrite of the Notifications row. It cannot drop below the measured 1.4–2.9 ms fresh-build cost unless layout is also made manual. Test it only if C fails.

## 2. Research (sources)

### Apple

| Source | What it says that matters here |
|---|---|
| WWDC21 10252, *Make blazing fast lists and collection views* — https://developer.apple.com/videos/play/wwdc2021/10252/ (notes: https://wwdcnotes.com/documentation/wwdc21-10252-make-blazing-fast-lists-and-collection-views/) | iOS 15 **cell prefetching** applies to UICollectionView, including compositional and list layouts, and to UITableView. After a commit, UIKit prepares the next cell, giving "up to twice the amount of time to prepare each cell". Prepared cells enter a **waiting state**: "it's no longer the case that a cell will be immediately added to the reuse pool when it ends displaying… the same cell can be displayed more than once for the same index path". This is a small built-in identity affinity. "On devices with a higher frame rate, it's still possible… to have hitches", so prefetching does not hide a single bind longer than about 8 ms at 120 Hz, and it cannot hide one during finger contact (R14). Use **`reconfigureItems`** rather than `reloadItems`: it reruns configuration on the existing cell instead of dequeuing a new one. Use **`prepareForDisplay` / `byPreparingForDisplay` / `preparingThumbnail`** to decode images off the main thread, and cache them sparingly because of memory. Keep configuration and layout cheap, which also saves power. |
| `reconfigureItems(_:)` — https://developer.apple.com/documentation/uikit/nsdiffabledatasourcesnapshot/reconfigureitems(_:) | Reconfigures the existing cells in place without replacing them. |
| `byPreparingForDisplay()` — https://developer.apple.com/documentation/uikit/uiimage/bypreparingfordisplay() | Off-main image decode. |
| WWDC20 10027, *Modern cell configuration* — https://developer.apple.com/videos/play/wwdc2020/10027/ | `UIContentConfiguration` is a lightweight value that a content view applies. `CellRegistration` creates **one internal reuse identifier per registration**, and iOS 15 asserts when a registration is created inside the cell provider. Configurations are cheap to compare, which is a natural place for an equality early-out. |
| WWDC16 219, *What's new in UICollectionView in iOS 10* — https://developer.apple.com/videos/play/wwdc2016/219/ | Introduced cell prefetching (`isPrefetchingEnabled`, on by default) and `UICollectionViewDataSourcePrefetching` / `UITableViewDataSourcePrefetching`. These are **data** prefetch hooks for starting expensive model and image work early; they do not provide cells. |
| WWDC18 225, *A Tour of UICollectionView* — https://developer.apple.com/videos/play/wwdc2018/225/ | Reuse identifiers describe a cell's **kind**. Keep `cellForItemAt` cheap. |
| Tech Talk 10855, *Explore UI animation hitches and the render loop* — https://developer.apple.com/videos/play/tech-talks/10855/ | Commit-phase hitches come from layout and text work on the main thread, which is our 6.4–9.5 ms rebind. |
| SwiftUI `EquatableView` — https://developer.apple.com/documentation/swiftui/equatableview | Apple's own equality early-out. |
| UIKit dequeue assertion — https://stackoverflow.com/questions/79183200 | An external cell cache, or dequeuing without a request, is illegal. |

### OSS and other platforms

| Project | Technique | Maps to |
|---|---|---|
| Android **RecyclerView** — https://developer.android.com/reference/androidx/recyclerview/widget/RecyclerView#setItemViewCacheSize(int), https://stackoverflow.com/questions/49460762 | Four cache levels. Scrap, then **`mCachedViews`** (default 2, raised with `setItemViewCacheSize`), which is matched by position or by ID with `setHasStableIds(true)` and **re-attaches without rebinding**. Then `ViewCacheExtension`, then `RecycledViewPool` (5 per `viewType`, which rebinds). GapWorker prefetches. `getItemViewType` keeps structurally different rows apart. | Identity cache: **C**, or P4. viewType: **B**. |
| **Compose LazyColumn** — https://developer.android.com/develop/ui/compose/lists | `key` for identity plus `contentType` for structural reuse. | **B** + **C** |
| **Airbnb Epoxy (iOS)** — https://github.com/airbnb/epoxy-ios/wiki/EpoxyCollectionView | `ItemModel` with `dataID` and Equatable content. The reuse ID comes from the view type plus `styleID`, so it is structural. Configuration is skipped for equal content. | **B** plus the early-out |
| **Signal-iOS** conversation view — https://github.com/signalapp/Signal-iOS/blob/main/Signal/ConversationView/CVCell.swift, …/Components/CVComponent.swift, …/Loading/CVLoader.swift, SignalUI/Views/ManualStackView.swift | `CVCellReuseIdentifier` is a small enum of structural kinds. `CVLoader` builds immutable `CVRenderItem` values with a `CVCellMeasurement` off the main thread. Layout is manual (`ManualStackView`) using precomputed measurements. `isDedicatedCell` keeps the component view across reuse. | **B**; the dedicated cell is like **C** |
| **Texture / AsyncDisplayKit** — https://github.com/TextureGroup/Texture/blob/master/docs/_docs/faq.md, intelligent-preloading.md | "ASCellNodes are not reusable": each item gets its own node, and layout and drawing happen asynchronously off the main thread. Range controllers (preload, display, visible, measured in screenfuls) purge nodes outside the range. | **C** with a range-based memory bound |
| **IGListKit** working range — https://instagram.github.io/IGListKit/working-range.html | `sectionControllerWillEnterWorkingRange` and `DidExit` prepare data and images ahead of display. This does **not** cache cells. | Prefetch for **B** and **C** |
| **LinkedIn LayoutKit** (archived) — https://github.com/linkedin/LayoutKit | Immutable layouts computed and cached on a background thread. | **B** (manual layout) |
| **Shopify FlashList** — https://shopify.github.io/flash-list/docs/fundamentals/performance/ | Recycles components. `getItemType` gives each structural type its own pool, and changing `key` forces re-creation. | **B** |
| **React.memo** — https://react.dev/reference/react/memo | Equality early-out. | early-out |
| Telegram-iOS | A ListView built on `ASDisplayNode` with asynchronous item layout. Not verified in depth. | **B** / Texture |
| Mastodon / Ice Cubes | No primary source was found that shows a distinct technique. They use standard diffable data sources and SwiftUI lists. Not cited. | — |

**Consensus.** Reuse queues are keyed by structure. Item models are immutable and Equatable, with an equality early-out. Expensive work such as measurement, attributed text and image decode is precomputed or cached outside the cell. When rebinding is too expensive, a **small, bounded, purgeable identity cache of views** is used. UIKit only allows that cache at the content-view level.

## 3. App inventory (UIKit, `apple/Sources/FestivalUI/UIKit/**`)

Every recycled list is a `UICollectionView` (no `UITableView`). Six pages are `UIScrollView` + `UIStackView` with fully retained content, so cell reuse does not apply to them.

| Page / surface | Container | Reuse-ID strategy | Configure cost | Rebinds across identities? | Prefetch | Early-outs / caches | T28 slow |
|---|---|---|---|---|---|---|---|
| **Notifications** (`Features/Settings/UKNotifications.swift`) | Compositional list | **P4**: 60 manual per-identity IDs (`UKNotificationReuseIdentifierPool`) | Auto Layout + `UIStackView`. Cross-identity rebind took 6.4–9.5 ms; a fresh build takes 1.4–2.9 ms. | No (P4), except overflow after 59 identities | None | `BindingKey` (identity, unread, session, 8 trait inputs). `setRail` early-out. `reconfigureItems`. **No height cache**: `UKSelfSizing.fittingHeight` runs on every pass. | 0, 1 |
| **Songs** (`Features/Songs/UKSongsViewController+List.swift`, `UKSongRowCell.swift`, `UKSongRowView.swift`) | Compositional list, long catalogue | `CellRegistration` (structural) | Cheap. The row uses arithmetic manual frames and rebinds dynamic views compatibly. | Yes, cheaply | Artwork prefetch | Height from `row.height(forWidth:)`. `reconfigureItems`. **No binding early-out** in `UKSongRowCell.configure` (line 187). | 0 |
| **Shop** (`Features/Songs/UKShopViewController.swift`) | Compositional list / grid | `CellRegistration` (`UKSongRowCell`, `UKShopGridCell`) | Cheap | Yes | Artwork | Grid image early-out (`raw != self.raw`). `reloadItems` only when the List/Grid mode changes (correct: the cell class changes). `reconfigureItems` otherwise. | 0 |
| **Suggestions** (`Features/Rivals/UKSuggestionsViewController.swift`) | Compositional list | Manual **structural** IDs per row kind (`suggestions.row.<kind>`) + `UKSuggestionInitialBatchCell` | Card build is expensive and is warmed with `SuggestionCardWarmupPolicy` (16 ms yields) | **No**: cards come from the identity cache | `prefetchDataSource` for pagination | **Identity-keyed content-view cache** `cards: [String: (category, view)]`, **unbounded**, cleared only on reset (lines 144, 632, 1217). `measuredCell` and `rowHeights` height caches. **This is already option C**, without a bound. | 1, 1 |
| **Search** (`App/Search/UKGlobalSearchViewController.swift`) | Compositional list | `CellRegistration` `UKSearchContentCell` with slots | Moderate. Compatible slot hierarchies are rebound. | Yes, **deliberately**: the result card "is retained only by this collection cell, never by result identity" (commit 46be1d5fa) | — | `reconfigureItems` (line 578). | 2 |
| **UKBoardView** (`Features/Leaderboards/UKBoardView.swift`, `UKLeaderboardKit.swift`): Song Leaderboard, Full Rankings, Band Rankings, Score History | Compositional list | Structural IDs: `UKLeaderboardRowCell`, `UKBoardHostCell`, `UKBoardBareRow`, `UKScoreBlockCell` (4 rows per cell) | Rows rebuild content only when `kind` changes, otherwise `row.apply` | Yes (rows). Heads: no. | — | Structural `kind` early-out. Head views are identity-retained (`heads[id]`, hosted with `cell.host`). `reconfigureItems` (444, 496). | 3, 1 (Song LB); **10 masked late app frames** |
| Player Bands (`UKPlayerBandsViewController`) | Collection view | `CellRegistration` | Moderate | Yes | — | Batches | (not a gated page) |
| `UKPageToolMenu`, `UKCarousel` | Collection views | Registration | Small, finite | — | — | — | — |
| Leaderboards, Rivals, Compete, Player Profile, Song Detail, Settings | `UIScrollView` + `UIStackView` | n/a | n/a | n/a (all retained) | — | — | 1, 1, 0, 1, 1, 2 |

**Shared canonical components that list cells already go through:**
- `UKSelfSizingCell` and `UKFittedCardBatchCell` in `UIKit/Common/UKPageChrome.swift` (around lines 405–445).
- `UKSelfSizing.fittingHeight`.
- `UKRowHostView`, `UKLeaderboardRowCell` and `UKBoardHostCell` in `Features/Leaderboards/UKLeaderboardKit.swift` / `UKBoardView.swift`.
- The "host an externally owned view" idea appears three times: `UKSuggestionCell.show(card)`, `UKBoardHostCell.host(_:)` and `UKSongsNoticeCell.host(_:)`.

There is **no pattern record** for cell reuse in `.agents/patterns` or `contracts/patterns.json`. The only rule is `.agents/testing/apple/uikit-perf.md` line 178, "Bounded collection-cell identity", which describes P4.

## 4. Candidates

All three candidates keep the parts that are already proven:
- the **binding-key early-out**, which still refreshes accessibility actions and `proxy.onActivate`;
- `reconfigureItems` for in-place updates; and
- unanimated applies.

### A. Generalize P4 (per-identity reuse identifiers)

**Mechanism.** One shared `UKIdentityReusePool` maps an item identity to one of N reuse identifiers, either manual identifiers or a pre-created array of N `CellRegistration`s. Identities stay stable until reset. Overflow shares the last slot. A `UKBindable` protocol adds the `BindingKey` early-out. Add a fitted-height cache keyed by `(bindingKey, width, contentSizeCategory)`.

**Memory bound.** Up to N cells plus UIKit's visible and prepared cells. Each cell keeps its text backing stores, roughly 0.3–1 MB per row at 3x (to be measured). At N = 60 that is about 20–60 MB worst case. UIKit's per-identifier queues **cannot be purged** on a memory warning. The only reset is replacing the collection view or data source.

**Risks.**
- Not idiomatic, and Apple does not document how many reuse identifiers are acceptable.
- Fixed N: lists longer than N fall back to cross-identity rebinds in the overflow slot, which defeats the fix.
- Registering all N `CellRegistration`s up front increases launch and `viewDidLoad` cost.
- Trait changes must rebind every pooled cell (already handled with `rebindForTraitChange`).

**Code size.** About 120 lines of shared code plus about 30 lines per consumer.

**Generalization.** Only to *small, finite, heterogeneous* lists. It is wrong for Songs, Search or other long lists.

**File plan.**
- New `apple/Sources/FestivalUI/UIKit/Common/UKIdentityReuse.swift`:
  - `UKIdentityReusePool<ID: Hashable>`, lifted from `UKNotificationReuseIdentifierPool`, with capacity, `identifier(for:)`, `allIdentifiers`, `reset()`.
  - `protocol UKBindable { associatedtype BindingKey: Equatable; var bindingKey: BindingKey? { get } }`.
  - `UKFittedHeightCache<Key: Hashable>`: bounded LRU of `CGFloat`, purged on a content-size change.
- `UKNotifications.swift`: replace the private pool with the shared one, and add a height cache in `UKNotificationCell.preferredLayoutAttributesFitting`.
- Optional consumer: `UKBoardView.swift` head cells. Rows already reuse structurally and cheaply.
- Tests: move the P4 tests in `apple/Tests/FestivalUITests/UIKitLayoutReuseTests.swift` (lines 1154–1321+) onto the generic pool, and add height-cache invalidation tests.

### B. Apple-, Signal- and Epoxy-aligned: structural reuse IDs + precomputed immutable models + manual layout

**Mechanism.**
1. **Structural reuse IDs** per row shape: `rail kind × flag-layout class`, for example `notif.row.badge.noFlags` or `notif.row.media.flags`. Each queue then holds only cells whose subview hierarchy already matches, so no `setRail` rebuild is needed.
2. An immutable **`UKNotificationRowModel`**, built in `render()` or `prefetchItemsAt` and cached by `(id, width, contentSizeCategory, traits)`. It holds the attributed message, the chip strings and their **measured sizes** (cached per chip text and size category, replacing per-chip `systemLayoutSizeFitting`), the rail model and the final height.
3. The row uses **manual frame layout** from the model, like `UKSongRowView` (Signal `ManualStackView`). This removes the Auto Layout solve that P3 showed dominates the rebind.
4. Plus the binding-key early-out, `reconfigureItems`, `prefetchDataSource` to warm models, and `byPreparingForDisplay` for rail images.

**Memory bound.** The standard UIKit pool (visible + ~2–4 cells per structural ID), plus a model cache of about 1–2 KB per item. This is the smallest of the three options.

**Risks.**
- The largest rewrite: the Notifications row becomes arithmetic layout, about 400–600 lines changed.
- Text still has to be redrawn on every rebind. The fresh-build path is 1.4–2.9 ms, and a manual-layout rebind should beat that but has not been measured.
- Dynamic Type and accessibility sizes must be supported in the arithmetic layout (Songs already does this; use it as the reference).
- Larger accessibility sizes must reflow chips.

**Code size.** Large for Notifications. Shared helpers are about 150 lines (`UKTextMeasureCache`, a model cache).

**Generalization.** The idiomatic pattern for every recycled list. Songs and Shop are already close: they have an arithmetic row and only lack an early-out. Search already uses structural slots.

**File plan.**
- New `UIKit/Common/UKRowModelCache.swift`: a bounded LRU keyed by `(id, width, sizeCategory)`, cleared on publication change.
- New `UIKit/Common/UKTextMeasureCache.swift`: chip and label size per `(string, font, sizeCategory)`.
- `UKNotifications.swift`:
  - Add `UKNotificationRowModel`.
  - Replace `UKChipFlowView`'s per-chip `systemLayoutSizeFitting` with the cached sizes.
  - Use manual `layoutSubviews`.
  - Register the structural IDs and drop the pool.
  - Set `prefetchDataSource` to warm the models.
  - Return `preferredLayoutAttributesFitting` from `model.height`.
- `UKSongRowCell.swift`: add a binding-key early-out in `configure` (line 187). Low risk, and it also helps Shop.
- Tests:
  - Model height equals fitted height across sizes, including AX5.
  - The structural ID partitions do not rebuild the rail.
  - Accessibility labels and order are unchanged.

### C. Identity-keyed bounded content-view LRU in a single-ID host cell (recommended first)

**Mechanism.**
- A shared `UKIdentityViewCache<ID: Hashable, View: UIView>`, an LRU holding item content views keyed by identity, with these properties:
  - capacity: `max(2 × visibleCount, 24)`, configurable, for example 32 on Notifications;
  - entries are evicted when the visible-plus-prepared window moves away;
  - purged on `didReceiveMemoryWarning`, on a publication change or reset, and on a trait change (content size, layout direction, accessibility contrast).
- A shared **`UKIdentityHostCell`** (one structural reuse ID per page) generalizes `UKSuggestionCell.show(card)` and `UKBoardHostCell.host(_:)`. In the cell provider:
  1. `view = cache.view(for: id) ?? makeFresh(item)`. A miss takes the measured **fresh-build** path (1.4–2.9 ms), never a cross-identity rebind (6.4–9.5 ms).
  2. If the view is currently hosted by another cell (UIKit's waiting-state cell), detach it from that cell first. The host cell's `prepareForReuse` releases its view only if it still owns it.
  3. `view.bind(item)` with the `BindingKey` early-out (a no-op for unchanged items).
  4. `cell.host(view)` pins it with constraints that are created once per hosting, or with manual frames.
- Height comes from a `(id, bindingKey, width, sizeCategory)` cache filled when the view is first fitted.

**Why it should match P4.**
- Every visible or nearly visible identity keeps its own built view, exactly as with P4.
- Hosting a cached view in a different cell costs one `addSubview` plus constraint activation. That should be far below a rebind, but it **must be measured** because it is the main unknown.
- The early-out is the same as P4's.

**Memory bound.** Explicit, purgeable and observable: capacity × the per-view footprint, plus the normal small cell pool. Content views without their cells are lighter than P4's whole cells.

**Risks.**
- **Accessibility.** The accessible element is the hosted view (or the cell proxy), so it must be refreshed on every host. The existing `proxy.onActivate` refresh moves to `host`. VoiceOver focus must not land on detached views, so the cache must remove views from their superview on eviction.
- **Dynamic Type and traits.** Purge on a trait change, or rebind with the trait key, as P4 does.
- **State leakage.** Highlight, selection, entrance fade, `hiddenInCut` and scroll-edge fade state belong to the *cell*, not the cached view. Reset them in `UKIdentityHostCell.prepareForReuse`.
- **View moving between cells.** UIKit may display the waiting cell again (the WWDC21 note), so the host must check `view.superview === contentView` before releasing it.
- **Animated diffs.** The page applies without animation (current behavior), so no cross-fade snapshots of moved views are needed.
- Suggestions already does exactly this, which lowers the risk.

**Code size.** About 200 lines shared (cache, host cell, height cache), about 60 lines changed in Notifications, and Suggestions *loses* code by migrating onto the shared cache.

**Generalization.** One canonical component for every "expensive, heterogeneous row" list:
- Notifications.
- Suggestions: migrate the unbounded `cards` dictionary and gain a bound.
- UKBoardView head views (`heads[id]`) and, if measured worthwhile, Song Leaderboard rows.
- Pages with cheap rows (Songs, Shop, Search) stay on structural reuse plus the early-out, the same split as RecyclerView: identity cache in front of a typed recycled pool.

**File plan.**
- New `apple/Sources/FestivalUI/UIKit/Common/UKIdentityViewCache.swift`. It contains:
  - A pure `UKIdentityLRU<ID>` policy: order, capacity, `touch`, `evict`, `purge`. It has no UIKit, so it is unit-testable on the host.
  - `UKIdentityViewCache<ID, View>`, which wraps the policy and removes views from their superview on eviction.
  - A memory-warning observer.
  - `func view(for:make:) -> (View, isFresh: Bool)`.
- New `UKIdentityHostCell` in `UIKit/Common/UKPageChrome.swift`, next to `UKSelfSizingCell` and subclassing it:
  - `host(_ view:)` and `prepareForReuse` with the ownership check.
  - Cell-state resets.
  - Height from `UKFittedHeightCache` (shared with A) in `preferredLayoutAttributesFitting`.
- New `UKFittedHeightCache` (shared helper, same as in A).
- `UKNotifications.swift`:
  - Split `UKNotificationCell` into `UKNotificationRowView`, which is the existing content plus `BindingKey`, `setRail` and flags, moved as-is.
  - Register one `UKIdentityHostCell` ID and delete `UKNotificationReuseIdentifierPool` (lines 7–32) and the per-identity registration at 130–143.
  - In `render()`, purge evicted identities when the feed changes.
  - `rebindForTraitChange` becomes cache purge + `reconfigureItems`.
- `UKSuggestionsViewController.swift`: replace `cards` (line 144), `card(for:)` (775) and the reset clears (632, 1217) with `UKIdentityViewCache`. Keep `SuggestionCardWarmupPolicy` as the fill path. The capacity has to cover the initial batch of 10 plus the window. Do this after C wins on Notifications.
- `UKBoardView.swift`: `heads[id]` → `UKIdentityViewCache` (bounded). Rows are left alone unless the Song Leaderboard captures show that rebinds cause its masked late frames.
- Tests:
  - New `apple/Tests/FestivalUITests/UKIdentityViewCacheTests.swift`:
    - LRU order and capacity.
    - A memory-warning purge.
    - Trait purge.
    - Eviction removes the view from its superview.
    - Showing the same identity again returns the same view instance with no rebind (spy counter).
    - A view moved from cell A to B leaves A empty, and A's `prepareForReuse` does not detach it from B.
  - Port the P4 tests in `UIKitLayoutReuseTests.swift` (no-op rebind; collisions are impossible, so the overflow test becomes "a cache miss builds fresh, never rebinds a different identity").
  - An accessibility test: hosted rows keep their label, traits and activation action after moving cells.

### Comparison

| | A (generalize P4) | B (structural + models + manual layout) | C (identity view LRU) |
|---|---|---|---|
| Recognized as | Unconventional | Apple / Signal / Epoxy idiom | RecyclerView view cache / Texture / Signal dedicated cells |
| Worst-case cost on a miss | Cross-identity rebind (overflow) | Model-driven rebind (est. < 2 ms, unmeasured) | Fresh build, 1.4–2.9 ms |
| Memory | N whole cells, cannot be purged | Smallest | Bounded content views, can be purged |
| Rewrite size | Small | Large | Medium |
| Applies to long lists | No | Yes | Yes, with bounded capacity |
| Removes the parallel implementation in Suggestions | No | No | **Yes** |

## 5. Recommendation and A/B order

1. **C vs P4 on Notifications**. The control is the current HEAD `6c7e74470`, and the treatment is C. Two captures per arm at 3,800 pt/s. **Accept C** only if all of the following hold:
   - Both captures pass the contact and fast-coast gates.
   - The slow count is ≤ P4's (P4: 0 and 1).
   - Contact p99 is not worse than P4 by more than 0.1 ms.
   - The physical footprint after the deep-flick run is ≤ P4's (Xcode Memory gauge or `footprint`/`vmmap --summary` on the device process at the end of each run).
   - If tied on frames, prefer C for its bounded memory and single canonical component.
2. If C fails, try **B on Notifications** against P4 with the same gates. B is also worth doing later as a margin improvement once C has landed, but it is not required.
3. If both fail, **keep P4**, move it to the shared `UKIdentityReusePool` (A), and record it as the canonical pattern with its limit: small, finite lists only.
4. Land the winner's early-out on **`UKSongRowCell.configure`** independently. It is low risk and helps Songs and Shop. Capture Songs and Shop once each to show no regression.

### Device capture plan (one device at a time; `tools/ios_flick_ab.sh` serializes through devcap)

```
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
FST_PERF_DEVICE_UDID=00008160-00022D8230914036 \
tools/ios_flick_ab.sh <rev> <label> --page <page> --workload deep-flicks --driver inapp
```

| Step | Rev / label | Pages (velocity) | Runs |
|---|---|---|---|
| 0 Control | `6c7e74470` / `p4-baseline` | Notifications (3,800) | 2 |
| 1 C | `<C rev>` / `c-idcache` | Notifications (3,800) | 2, plus a memory footprint for each |
| 2 B (only if C fails) | `<B rev>` / `b-structural` | Notifications (3,800) | 2 |
| 3 Rollout: Suggestions | winner / `c-suggestions` | Suggestions (4,500) | 2. Must stay ≤ 1 slow, with no worse first-page entrance (check that warm-up still covers the initial batch). |
| 4 Rollout: Song Leaderboard heads (+ rows if measured) | winner / `c-songlb` | Song Leaderboard (3,000, stroke 0.74→0.10) | 2. Goal: slow ≤ 1 and fewer masked late app frames than T28's 10. |
| 5 Early-out on song rows | winner / `songrow-eo` | Songs (4,500), Shop (4,500) | 1 each |
| 6 Regression sweep | final rev / `cell-reuse-sweep` | All 12: Songs, Suggestions, Leaderboards, Rivals, Compete, Shop, Settings, Song Detail, Player Profile at 4,500; Search 3,000; Notifications 3,800; Song Leaderboard 3,000 with stroke 0.74→0.10 | 1 each (re-run any page that crosses the gate). Compare with the T28 slow counts. |

### Where to apply the winner

| Page | Decision | Why |
|---|---|---|
| Notifications | **Apply** (the A/B subject) | Expensive heterogeneous rows. This is the original problem. |
| Suggestions | **Apply (consolidate)** | It already has an unbounded version of C. Gaining a bound and one canonical component is a code-quality and memory win. Frame time must not regress. |
| Song Leaderboard / UKBoardView | **Apply to heads; rows only if they help in measurement** | Masked late frames of 10 and slow counts of 3, 1 leave the least margin. Rows are cheap structural rebinds, so measure before changing them. |
| Songs, Shop | **Early-out only** | Long lists of cheap arithmetic rows with 0 slow. An identity cache adds memory for no measurable gain. |
| Search | **Leave alone** | Its decision to rebind structural slots (46be1d5fa) stands, and it passes with 0–2 slow. Revisit only if captures show cross-identity card rebinds above 5 ms. |
| Leaderboards, Rivals, Compete, Player Profile, Song Detail, Settings | **N/A** | These are stack pages with retained content and no cell reuse. |
| Player Bands, page tool menu, carousel | Leave alone | Not gated, and the lists are small or cheap. |

## 6. Documentation and design-decision follow-up (for the implementation agent)

- Use the **design-decision** skill to choose the canonical reuse pattern. Post the options table from §4 and the device results on the issue.
- Add `.agents/patterns/list-cell-reuse.md` and a `contracts/patterns.json` entry with:
  - Rule: structural reuse IDs, plus an Equatable binding-key early-out, plus `reconfigureItems`.
  - Rule: expensive heterogeneous rows use the bounded `UKIdentityViewCache` + `UKIdentityHostCell`.
  - Rule: never use an external cell cache.
  - Rule: never rebind a different identity into an expensive hierarchy.
  - The canonical iOS component names.
  - Android equivalents: `setItemViewCacheSize` + stable IDs; Compose `key` + `contentType`.
- Update `.agents/testing/apple/uikit-perf.md` line 178 ("Bounded collection-cell identity") to point to the pattern and the winning mechanism.
- Update `IOS_PERF_CODE_MAP.md` §9 with the new shared files.
- Add a log entry to `IOS_PERF_120HZ_LOG.md` with the A/B results.
- Run `python3 .agents/_tools/check_docs.py --fix` and `python3 tools/pattern_guard.py`. Consider a pattern-guard rule that flags reuse identifiers built from item IDs outside `UKIdentityReuse.swift`.
