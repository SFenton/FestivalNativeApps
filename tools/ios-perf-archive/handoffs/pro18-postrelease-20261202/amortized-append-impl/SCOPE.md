# Amortized compact append candidate

- Base: `feed-completion-ab/apple`
- Only production source in the patch: `apple/Sources/FestivalUI/UIKit/Features/Rivals/UKSuggestionsViewController.swift`
- Arm: `FST_TRIAL_AMORTIZED_FEED_APPEND=1`
- Variant independence: the existing prompt append arm remains intact; when this arm succeeds, the prompt branch is not also committed.
- Exact sizing: the live compact heading and song-height arithmetic is shared with attempt-local `UKSelfSizing` / `UKSuggestionContinuationCell.fittedBody` calls. No text-height approximation or mounted offscreen row is used.
- Bounded work: one-shot `UKOpeningFrame` yields, at most 12 exact measurements per turn, a 2 ms per-turn target, and at most 16 turns. Artwork is still deferred.
- Commit: one normal diffable snapshot after the complete measured result is merged into the existing height caches.
- Live guards: active forward deceleration, matching window/gate/presentation/account/publication/mix/batch/filter/instrument set/width/traits, foreground scene, compact layout, enabled page, no sheet/overlay/reflow, monotonic offset, and unchanged rendered claim.
- Fallback: settlement, reversal, tracking, cancellation, timeout, trait/width changes, page/sheet/scene changes, stale model state, or task cancellation discard the attempt-local geometry and retain the ordinary result.
- Offline validation: `swiftc -frontend -parse` and `git diff --check` only. No harness, device, simulator, network, fetch, artwork, or child-agent validation was run.
