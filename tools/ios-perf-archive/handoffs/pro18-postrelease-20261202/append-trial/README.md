# Stable Suggestions append trial

## Artifacts

- Base renderer: `apple/build/deploy/duo-suggestions-header-20261201/source`
- Base commit proven by the capture receipt: `e96f67e26b2e72c79e705ea9c54fe05c6b2153b8`
- Reference capture: `../captures/faster-release-reference`
- Plain patch: `stable-feed-append.patch`
- Enable only with `FST_TRIAL_STABLE_FEED_APPEND=1`

The patch leaves the stock `dataSource.apply(snapshot, animatingDifferences: false)` call in
place when the flag is absent or any eligibility check fails.

## Candidate

The patch is limited to compact Suggestions pagination. It captures the leading retained
non-footer collection item while the collection is settled, then arms
`UKSuggestionCompactLayout.targetContentOffset(forProposedContentOffset:)` once with the
pre-append offset. The existing diffable-data-source completion callback resolves that
same item after layout and performs at most one precise correction if UIKit did not honor
the target.

Eligibility requires all of the following:

- The append came from the existing continuation-claim ledger.
- Mix, filter, visible instruments and publication are unchanged.
- The batch generation changed and no retained category changed value.
- The compact phone layout and group size are unchanged.
- The collection is not tracking, dragging or decelerating.
- The old and new non-footer item sequences have an append-only relationship.
- The semantic leading visible item is retained and is not the footer.

The trial does not participate in replacements, filter/account/publication changes, layout
reflow, focus, explicit jumps, artwork, entrances, accessibility or reader-initiated motion.
There is no scroll callback correction and no synthetic input.

The HIG alignment is from `references/hig/collections.md` (dynamic collection-layout
changes should be easy to track and, when possible, should not change while people are
interacting) and `references/hig/motion.md` (feedback motion should be realistic,
consistent with gestures, and brief/precise).

## Reference discrepancy

`feed-boundaries.tsv` and `pro18-native-gesture.tsv` show:

```text
10 categories: claim y3324.67
10 categories: settled old bottom y3917
20 categories: installed y8118 (new bottom)
next contact: y8118
next release: y8326, then settlement back at y8118
```

Ordinary coasts travel about 875 points in about 2.6 seconds. The append therefore changes
the starting point of flick 4 by about 4,201 points, rather than merely extending the
remaining range from the retained reading position.

## Controlled checks completed

These checks used only the frozen source and an isolated copy under `validation/`:

```text
git apply --check                         PASS
git apply -R --check                      PASS (against isolated patched copy)
swiftc -frontend -parse                   PASS (arm64 iOS 17 target, DEBUG)
```

The patch includes a focused iOS test for append/reorder classification and one-shot
layout-target consumption. It was not run because this trial intentionally excludes
simulator and hardware execution.

## Physical A/B still required

The parent should compare the same frozen binary with the flag absent and set:

1. At the 10-to-20 append, report offset immediately before/after the installed boundary
   and the top retained item's painted y. The gated arm should remain at approximately
   `3917`, not jump to `8118`.
2. Confirm flick 4 begins near `3917`, travels into the appended rows, and does not overshoot
   to a one-step bounce at `8118`.
3. Repeat at least one 20-to-30 append and one appending update while already decelerating.
   The latter is expected to retain stock behavior in this narrow trial.
4. Exercise backward scrolling, filter/mix replacement, publication update, compact-layout
   reflow, and an explicit jump. Each must retain stock behavior under this flag.
5. Inspect painted frames around the apply callback, not just reported offsets, to decide
   whether the native target avoids a transient one-frame jump. A completion-only correction
   remains possible if UIKit does not invoke the target hook for this diff update.

No fix claim is supported by source inspection, patch applicability or parsing alone.
