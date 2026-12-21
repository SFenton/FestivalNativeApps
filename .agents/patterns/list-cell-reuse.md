# Native list-cell reuse

> **What:** how recycled list cells preserve identity without allowing rebinding cost to become scroll-time work. **Read when:** adding a native Apple list, changing a reuse identifier, cache, binding or self-sizing behavior.

Status: **current**, 2026-12-04. Provenance: I35; P4 Notifications device comparison; Apple WWDC 18 session 225 and WWDC 21 session 10252.

## Intent

Keep native collection-view recycling, but avoid rebuilding an expensive heterogeneous hierarchy for a different identity. Small finite lists can give each identity a bounded structural slot. Large lists keep structural reuse and skip only an unchanged binding.

## Rules

- **R1. Use `UICollectionViewDiffableDataSource` reconfiguration in place.** In-place rendered-input changes use `reconfigureItems`; replacing the cell class or structural kind is the only reason to reload that item.
- **R2. Small finite lists with expensive heterogeneous rows use identity-stable reuse identifiers.** Obtain them only from `UKIdentityReusePool`. Register every slot before the data source can dequeue, keep the mapping stable for the controller lifetime and choose a cap above the real list's normal working set.
- **R3. P4 overflow is deterministic.** The first `capacity - 1` identities keep dedicated slots. Every later identity shares the final registered slot. Overflow is a structural-rebind fallback, never an unbounded identity map or identifier set.
- **R4. Large lists use one identifier per shape plus `UKBindingKeyed`.** Songs, Shop, Search and board rows do not receive per-item identifiers. A binding key contains every rendered input, not merely the item ID.
- **R5. Equal bindings skip only expensive content work.** The action, accessibility proxy, loading state and reusable transient state must still point at the current invocation. A same-key early-out must not leave an old action, an accessibility label or a failed artwork load that is never retried. Songs calls the tile's retry-safe artwork entry point even on an equal binding; Shop grid's `loadImage` remains outside its early-out.
- **R6. Keep measured self-sizing paths on their accepted implementation.** Notifications retains P4's direct `availableWidth` update followed by `super.preferredLayoutAttributesFitting`; do not add a parallel height cache to that row. Other row measurers must still include every width, safe-area and trait input that can change their answer. R11 still applies: the pushed `availableWidth` is a pre-layout hint, and the chip flow re-derives its height from its laid-out width.
- **R7. Identity-owned native view caches are bounded LRUs.** Suggestions uses `UKIdentityLRU`; a new card cannot evict a visible or near-visible identity. The configured cap must be comfortably above the normal generated working set. Clamp stale visible logical indices to the current list before slicing the protection window.
- **R8. Purge identity caches on known invalidation and memory pressure.** Publication, account, mix and filter-input changes release stale cards. A memory warning retains only visible and near-visible identities and cancels pending warm-up work.
- **R9. Keep Search's deliberate structural rebinding.** Its slot-compatible rows intentionally cross identities; do not add identity IDs or an identity view cache without a new measured decision.
- **R10. Board rows remain structural.** `UKBoardView` gives only externally owned head/tail views identity-stable host cells. Leaderboard score-row rebinds remain on their cheap shape/kind paths unless a new device measurement identifies row binding as the cause.
- **R11. A row's measurement and its layout read the same inputs.** Every value that sizes a self-sizing row — content width, safe-area insets, trailing-column visibility and Dynamic Type — is computed by one function that both `preferredLayoutAttributesFitting` and `layoutSubviews` use, or the subview derives its height from its own laid-out width (`intrinsicContentSize` + invalidate on width change). A subview never sizes itself from one width and places children from another. Layout passes write constraints, priorities and line behaviour only when the value changes. Bind fresh cells with the collection's trait collection, not the cell's possibly unresolved traits.
- **R12. Sheet forms are bounded and modal-owned.** Today's sheet forms build every row up front. Pushed filter sub-pages must build lazily and cache their row views; each sub-page scroller registers through `UKModalScrollProviding` so it holds the passive 120 Hz preference. Perf page code 29 (`songs-filter-sub:<id>`) is live: it activates the root navigation row, and the driver/witness resolve the shared `fst.songs.filter.form` scroller only when an `UKModalSubpage` is the navigation stack's top controller above a Songs Filter root. The identifier alone never selects the covered root scroller.
- **R13. Retained collection sections keep stable ownership.** A finite section host whose item owns a retained native view gets its own stable slot from `UKIdentityReusePool`. A host detaches a remembered view only while that view's `superview` is still the host's own `contentView`; reusing or preparing the old host must never remove a view another cell has claimed. Before fitting the cell, prepare the retained subtree with the layout's proposed width so sizing and later layout read the same inputs.
- **R14. Collection navigation follows layout geometry, not window membership.** Pinned or virtualized section destinations use their collection item/supplementary layout attributes, including the unpinned position for a sticky title. A retained view outside the visible window is still a valid target; Quick Links must not reject it with `view.window == nil` and wait for a later realization.

- **R15. Native Mac row tracking follows the visible rect.** `AKRowView` installs one AppKit `.inVisibleRect` tracking area for the cell lifetime. Reuse clears hover, press and current-row paint, not the tracking area. Reapplying an unchanged state does not invalidate display.

## Canonical implementation

| Platform | Canonical owner | Consumers |
|---|---|---|
| iOS / iPadOS / iPhone Duo UIKit | `UKIdentityReuse.swift`: `UKIdentityReusePool`, `UKBindingKeyed`, `UKRenderedTraitInputs`, `UKIdentityLRU`; `UKRivalsViewController`: `UKRivalsSectionCell` and its collection Quick Links geometry | Notifications, Songs, Shop list/grid, Suggestions, `UKBoardView` head/tail hosts, Rivals hub section hosts |
| macOS AppKit | `apple/Sources/FestivalUI/Mac/AppKit/Common/AKListNavigable.swift` `AKListNavigable`; `apple/Sources/FestivalUI/Mac/AppKit/Features/Leaderboards/AKRankingTable.swift` `AKRankingTable`; `apple/Sources/FestivalUI/Mac/AppKit/Features/Songs/AKSongsList.swift` `AKSongsList` | Native AppKit table/collection seam; stable-ID board and Songs rows. UIKit's finite identifiers and caches are not copied to AppKit. |
| Android | Native RecyclerView stable-item and `itemViewType` policy, not the UIKit identity-identifier mechanism | No UIKit rule is copied into Compose or RecyclerView |
| Windows | Native `ItemsRepeater` / list virtualization and structural data-template policy | No UIKit rule is copied into WinUI |

## Surface policy

Native Mac: Songs and Shop list rows draw labels into the shared `AKCardView` backing store. Artwork keeps its independent layer. Restore separate label layers for Shop grid cells so text and the scrim stay above the artwork when a reused card changes layout.

`AKRankingTable` reuses one native cell shape across teams. Rebind `AKBandMemberLines` in place when the roster size, per-member score presence and icon counts match. Update names, scores, emphasis, instruments and identifiers together; rebuild the roster only for an incompatible shape. Remeasure stacking after a width or binding change, not every layout pass.

For Songs, construct only the metadata controls the measured card can show. Switch between inline chips/pills and the [profile panel](songs-profile-panel.md) at layout time. On rebind or a width transition, discard the previous score controls and their accessibility children without changing the selected song.

| Surface | Reuse policy |
|---|---|
| Notifications | 60-slot `UKIdentityReusePool`; P4 identifiers, overflow behavior and equal-binding semantics |
| Songs and Shop list | Structural `UKSongRowCell` plus binding-key early-out |
| Shop grid | Structural `UKShopGridCell` plus binding-key early-out |
| Suggestions | Shared 384-entry identity LRU; protect the visible logical cards and one 10-card page on either side |
| Song Board / `UKBoardView` | 12-slot identity pool for head/tail hosts; structural rows |
| Rivals hub sections | Three dedicated section slots plus an unused overflow slot; one card per item; owner-safe retained-host detach; proposed-width prepare and reconfiguration after gate-owned mounts |
| Search | Existing same-cell compatible-slot rebind |
| Stack pages, page tools and carousels | Not a reusable-list target for this pattern |

## Platform guidance and measured decision

Apple's HIG Collections guidance says to "Use the standard row or grid layout whenever possible" ([Collections](https://developer.apple.com/design/human-interface-guidelines/collections), **should**); I35 preserves the same native rows and grids. The technical default is structural: [WWDC 18 session 225](https://developer.apple.com/videos/play/wwdc2018/225/) says a reuse identifier describes a cell's kind (**should** for ordinary lists), and [WWDC 21 session 10252](https://developer.apple.com/videos/play/wwdc2021/10252/) keeps expensive binding and layout work outside the 120 Hz frame budget (**must** preserve native recycling and prefetch behavior). I35's identity identifier departs from the structural queue only where R2's finite-list precondition makes the departure bounded and measurable.

| Option | Measured result (Notifications) | Decision |
|---|---|---|
| A — P4 bounded per-identity reuse + binding key | 2/692 total slow; fast-coast 0; masked late 0 | **Chosen** |
| B — Apple row model, manual layout and prefetch | 3/683 total slow; fast-coast 2; masked late 5 | Rejected for this rollout |
| C — bounded identity content-view cache | 4/657 total slow; fast-coast 36; masked late 15 | Rejected for Notifications |

**Agent decision (I35, 2026-12-04; owner may override):** choose candidate A despite the Apple's structural-identifier recommendation because the physical iPhone 18 Pro comparison removed the measured Notifications hitches with the lowest app-late and fast-coast counts. Candidate B and C remain recorded alternatives, not fallback implementations. The same comparison does not authorize per-identity identifiers for long collections; R4 keeps their structural model.

**Supersedes:** the research draft's tentative preference for C. The later two-run-per-arm device evidence selected P4; C's bounded-cache idea remains in Suggestions only as the existing rendering path consolidated onto `UKIdentityLRU`.

## Tests and evidence

- `UIKitLayoutReuseTests`: exact P4 60-slot identifiers, cap, overflow slot, identity stability, reset, collection reuse, direct Notifications fitting, equal-binding and collision behavior, Suggestions identity-LRU protection, and Songs/Shop accessibility actions.
- `UKRivalsSectionLayoutTests`: stable retained-card ownership, proposed-width self-sizing across scroll/reuse, one accessible heading, and an offscreen Quick Links landing through collection layout attributes.
- `UKCardViewTests`: equal-key Songs rebind retries a failed artwork load without rebuilding the row hierarchy.
- Keep collection reuse, Dynamic Type and accessibility coverage on the native iOS simulator. The pattern is performance-only: it must not change labels, order, targets or routes.
