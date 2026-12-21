---
name: uikit-architecture
description: Build or review native UIKit architecture for FestivalMobile on iPhone, iPadOS and iPhone Duo, including root and route boundaries, lifecycle, stable-ID reuse, concurrency and fixture-backed tests. Use for mobile renderer work, not native Mac AppKit.
---

# Skill: UIKit architecture

> **What:** repo-native renderer architecture for iPhone, iPadOS and Duo. **Read when:** implementing or reviewing mobile shell, feature adapters, route integration or native view lifecycles; use [UIKit design](../uikit-design/SKILL.md) for presentation.

## Boundaries

1. `FestivalMobile` uses UIKit for iOS/iPadOS (including iPhone Duo); its deployment baseline is iOS 17, not a blanket iOS 26 API assumption. Put the renderer under `apple/Sources/FestivalUI/UIKit/` and the application/scene delegates under `apple/Apps/iOS/`; do not import or host SwiftUI in the UIKit tree. `FestivalDesktop` is a separate native AppKit renderer; do not move Mac presentation into UIKit.
2. Keep shared `FestivalSession`, `FestivalCore` policies, `FestivalAppSupport` routes/sections/launch policy and renderer-independent commands. Do not duplicate these in a feature or renderer. The route assembly is `UKRouteDestination`; feature adapters are `UK{Songs,SongDetail,Leaderboards,Profile,Rivals,Settings}Routes`. Follow their existing typed seams, not a separate controller factory for each screen.
3. The UIKit root owns mobile navigation, split/push containment and scene restoration. `UKSceneDelegate` must be declared in the scene manifest; restore only when the scene has neither the UIKit delegate nor a normal root controller, without resetting preferences or replacing a working window. Keep shell-specific menus, controls and layout separate from the Mac shell. Read [Apple architecture](../../platforms/apple/architecture.md) for the existing constraints and shared route policies.
4. Controllers own view lifecycle, actions and composition; data and feature policies are renderer-independent. Keep the root/scene and the selected-player/account state distinct from viewed entities. `AppRoute` identifies destinations; renderer views adapt route state instead of storing a second canonical route graph.
5. Respect Swift 6 concurrency: `@MainActor` for controllers, UI state and UIKit mutation; return values rather than views from off-main work. Keep ownership explicit, avoid callback/observation retain cycles and retain a scene/window owner for its lifetime. A controller that disappears must not apply stale UI work.

## Rendering and data

- Prefer native `UITableView`/`UICollectionView` with stable identifiers and reused cells/items where lists and grids are needed; use `UITableViewDiffableDataSource`/`UICollectionViewDiffableDataSource` when appropriate. Keep data outside cells; clear reused selection, art and actions, preserve anchor/selection on updates and do not reload an entire list in scroll callbacks.
- Bound off-main projections and decoded artwork; use `ArtworkCache` and local-first disk policy, never third-party art bundled for pages. `SongsSyncStore` is independent of artwork preference/energy gates. Keep the shared publication, selected-player and Shop safety invariants; paused state is explicit, not a missing-score or empty success fallback.
- Guard async responses by generation, route/entity, account and observed publication. Re-resolve a changed song, preserve currently visible detail when valid, and show unavailable rather than popping or projecting newer metadata onto an older catalogue. A selected player's availability never gates independent public Shop membership filtering.
- Keep action, focus and accessibility state aligned; when a route or entity changes, ensure no old accessible content remains reachable. Preserve scroll/selection anchor across navigation and supported split/pose changes; never take Mac fixed-divider choices as mobile requirements.
- Swift DocC `///` for functions (parameters/return), `// MARK: -` regions and meaningful comments only. Check target-SDK availability before choosing newer controls; guard newer appearance APIs and preserve the iOS 17 baseline.

## Verification

- Start with the pattern and page/control spec; `python3 tools/pattern_guard.py which <file>` identifies known regressions. Use [consistency-sweep](../consistency-sweep/SKILL.md) for shared behavior and [UIKit design](../uikit-design/SKILL.md) for native decisions.
- Use explicit loopback fixtures for reads and journeys; follow [fixture guidance](../../testing/fixtures.md) and [service safety](../../platforms/service-safety.md). Do not use production, privileged headers or a default live fallback.
- Add policy tests for new non-UX logic and real UIKit hosted/AX or simulator journeys for every changed UI surface: names/roles/states, ordering, target size, scaling, navigation and fault/retry. A SwiftUI hosted test or a different device family does not certify UIKit or Duo. Distinguish compiled from executed tests and separate iPhone, iPadOS and Duo evidence.
- Pin `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` and use `python3 tools/ios_sim.py` for serialized builds/simulator work; never call `simctl` directly while lanes run. The [Apple build guide](../../platforms/apple/build-and-run.md) describes the local workflow.

## Official sources

- [UIKit framework](https://developer.apple.com/documentation/uikit), [UIViewController](https://developer.apple.com/documentation/uikit/uiviewcontroller), [UITableView](https://developer.apple.com/documentation/uikit/uitableview), [UICollectionView](https://developer.apple.com/documentation/uikit/uicollectionview), [UIKit accessibility](https://developer.apple.com/documentation/uikit/accessibility-for-uikit).
- [Apple HIG: Designing for iOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-ios), [Designing for iPadOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-ipados), [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility). The vetted independent HIG pin, upstream licenses and Apple-owned rights boundary are recorded in [AppKit sources and rights](../appkit-architecture/SKILL.md#sources-and-rights); this is a reference only, not a different renderer or HIG implementation.
