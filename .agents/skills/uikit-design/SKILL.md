---
name: uikit-design
description: Apply Apple HIG to native FestivalMobile UIKit design on iPhone, iPadOS and iPhone Duo, including adaptive layouts, system chrome, controls, focus, accessibility and visual evidence. Use for mobile UI decisions, not native Mac AppKit.
---

# Skill: UIKit design

> **What:** native mobile design guidance for `FestivalMobile`. **Read when:** choosing UIKit controls, adapting a page or control, or reviewing mobile layout/chrome. Architecture and source rights: [UIKit architecture](../uikit-architecture/SKILL.md).

## Before deciding

1. Read the owning [pattern](../../patterns/README.md), page/control spec and the correct platform notes (`ios.md`, `ipados.md`, `duo.md`). Run `python3 tools/pattern_guard.py which <file>`. Read the web for behavior/states and the design tokens for branded content; never copy web chrome into a native app.
2. Run `python3 ~/.claude/skills/apple-hig/scripts/hig_route.py --request-file -` with the exact request and read every routed reference. For iPhone, iPadOS and Duo, route the actual platform and named components; `designing-for-ios`, `designing-for-ipados`, `layout`, `focus-and-selection`, `accessibility`, `materials` and `motion` are useful starting points. For an explicit Duo adaptation, the installed skill's `/duo` workflow is the sanctioned native-only sequence. The vetted HIG pin and license boundary are [here](../appkit-architecture/SKILL.md#sources-and-rights).
3. Use [consistency-sweep](../consistency-sweep/SKILL.md) and [design-decision](../design-decision/SKILL.md) when a rule, chrome or material conflicts with web or platform guidance. Record the HIG clause and strength (must, prefer/should or consider) in the page/control note. Apple HIG wins over Fluent; preserve explicit owner decisions. The repo's mobile and Mac renderers are distinct: do not adopt native Mac toolbar, split or pointer geometry as a mobile default.

## Layout and native chrome

- Start with the actual width/size class and safe areas, not a device name or orientation heuristic. Keep iPhone compact navigation readable; iPadOS adapts to regular/compact and windowed/multitasking space. For Duo use the sanctioned `/duo` workflow and [Duo design](../../design/apple/duo.md); never assume a folded, unfolded or landscape viewport is equivalent to iPad or Mac.
- Use native `UINavigationController`/`UISplitViewController` and native bars, tab chrome and accessibility semantics as appropriate for the platform. Existing product patterns own page tools and navigation placement; do not add a feature-local toolbar, nav accessory or material. Preserve distinct iPhone, iPad and Duo layout evidence.
- The root, route adapters and shared renderer-independent policies are canonical. `UKRouteDestination` and the feature `UK…Routes` map destinations; never copy a UIKit view into Mac AppKit or import SwiftUI into the mobile tree.
- Use native `UITableView`/`UICollectionView` and reusable cells/items for ordered content; custom surfaces must remain native and respect safe areas and platform interaction. Preserve focus/selection and reading anchor through scrolling, updates and supported pose transitions. Prefer system selection/focus effects rather than a custom focus implementation.
- Use system materials for navigation/chrome; use shared `festivalCard`/`festivalRowCard`/`festivalCardCapsule` policies for content and never apply Liquid Glass to content. Semantic tokens are for branded content, not for overriding native navigation. Respect contrast, Dynamic Type, Reduce Motion and Reduce Transparency; art is decorative and not a source of text contrast.

## Accessibility and evidence

- Every meaningful interactive element needs a registry-backed identifier, a label (including icon-only controls), semantic role and accurate state/value. Do not duplicate a parent/child action in the accessibility tree. Preserve reading order, focus and target size; iOS/iPadOS default 44×44 pt (HIG minimum 28×28 pt) is not a Mac default.
- Exercise native AX and keyboard focus where supported, including focus groups, hardware keyboard navigation and the mobile/Duo reading order. At large text, verify wrapping and that no control clips or hides another; do not lower text size to force a layout to fit.
- Add UI/AX tests for every changed surface: real UIKit views, state transitions, navigation, faults/retry and snapshots at representative widths. For Duo use the supported folded/unfolded/landscape journeys, and keep evidence separate from iPhone and iPad. Use explicit [loopback fixtures](../../testing/fixtures.md), not a live service or a mock that hides broken states.
- Follow [Apple architecture](../../platforms/apple/architecture.md) and [testing strategy](../../testing/strategy.md); use `tools/ios_sim.py` for serialized simulator work. Report which device family was actually exercised; compilation, a SwiftUI host or another renderer does not certify UIKit behavior.

## Official references

- [Apple HIG: Designing for iOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-ios), [Designing for iPadOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-ipados), [Layout](https://developer.apple.com/design/human-interface-guidelines/layout), [Focus and selection](https://developer.apple.com/design/human-interface-guidelines/focus-and-selection), [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility).
- [UIKit framework](https://developer.apple.com/documentation/uikit), [UIViewController](https://developer.apple.com/documentation/uikit/uiviewcontroller), [UITableView](https://developer.apple.com/documentation/uikit/uitableview), [UICollectionView](https://developer.apple.com/documentation/uikit/uicollectionview). The pinned independent HIG skill and Apple/third-party rights are recorded [here](../appkit-architecture/SKILL.md#sources-and-rights).
