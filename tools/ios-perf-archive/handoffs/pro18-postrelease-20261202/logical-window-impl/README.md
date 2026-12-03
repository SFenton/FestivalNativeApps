# Logical Suggestions page-lead trial

Base: `apple/build/deploy/duo-suggestions-header-20261201/source` at
`57e79276f3ef7897bad58044710a797b3f9af775`.

`logical-window.patch` is an applicable minimal diff for an independent scheduling
experiment. Set `FST_TRIAL_LOGICAL_PAGE_LEAD=1` to enable it on a standard compact
iPhone Suggestions list.

The trial replaces the 600 pt fallback only for the full, unfiltered first generated
page. During native forward dragging or deceleration, the existing grouped-cell
viewport scan records the furthest category card that actually intersects the
collection viewport and reuses `SuggestionsPaginationPolicy.shouldContinue(...)`'s
three-category boundary to call the existing single-claim `requestContinuation()`.

Eligibility requires the installed list mode, a foreground active scene, no covering
sheet, a visible collection, no reload overlay, loaded model state, a compact phone
layout, ten generated categories and ten visible categories. Layout, appearance,
stationary, backward, accessibility-size, wide-layout and already-continued contexts
cannot enter the trial path. Short filtered pages and later pages retain the existing
prefetch and distance fallbacks.

No model, snapshot, network, offset, landing, drawing, rate or scroll-speed behavior is
changed. The patch includes one focused policy test covering forward/stationary
demand, the trailing threshold, filtered short pages and subsequent generated pages.

Apply from the deployed source root with:

```sh
git apply logical-window.patch
```

The patch passed `git apply --check` against the stated base, the focused
`SuggestionsPaginationPolicyTests` suite, Swift parse validation for the UIKit
controller, and `git diff --check` in an isolated clone.
