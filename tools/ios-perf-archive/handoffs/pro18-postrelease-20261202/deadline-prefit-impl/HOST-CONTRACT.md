# iOS deadline-prefit implementation host contract

## Scope

- Base: the private sealed `exact-vs-installed` checkout at the read-only A/B state.
- Apply: `patch -p1 < deadline-prefit.patch` from a disposable copy of that checkout.
- One production source in the patch: `UKSuggestionsViewController.swift`.
- Control: `FST_TRIAL_AMORTIZED_FEED_APPEND=1` only, retaining the existing `UKOpeningFrame()` candidate.
- Treatment: control plus `FST_TRIAL_DEADLINE_PREFIT=1`.
- iOS 17 falls back to the control path. Nothing changes without
  `FST_TRIAL_AMORTIZED_FEED_APPEND=1`.

No input, native physics, frame-rate preference, viewport, publication, account,
content, artwork visibility, or network policy changes.

## UIKit clock and callback contract

The installed iPhoneOS 27.3 public headers are the authority:

- `UIUpdateInfo.h` says `modelTime` “Uses same units as `CACurrentMediaTime()`” and
  `completionDeadlineTime` is the time by which render-server submission must be
  complete; missing it presents late.
- `UIUpdateLink.h` says the link is passive unless `requiresContinuousUpdates` is
  enabled. This implementation explicitly leaves it false and does not set a rate.
- `UIUpdateActionPhase.h` says `afterUpdateComplete` is the end of the update and is
  “generally safe” for idle opportunistic work only while
  `completionDeadlineTime` still has time.

The patch therefore uses `UIUpdateLink` for `afterUpdateComplete` only. It compares
`updateLink.currentUpdateInfo()` with the callback object and records a skipped turn
when that check does not identify the current update. Each accepted turn subtracts
`CACurrentMediaTime()` from `completionDeadlineTime`. Exact fitting remains on the
callback's main-actor stack. It is never dispatched or awaited into a later task
with a stale deadline. The one task in this patch is a one-shot 300 ms cancellation,
never a work queue or recurring timer.

## Limits and failure behavior

- Work: 16 update turns maximum, 12 atomic exact-size items per accepted turn, and
  the existing 43-item continuation workload maximum.
- Start gate: 2 ms of work grant plus 0.5 ms completion reserve.
- Final gate: 5 ms for the one diffable apply plus the 0.5 ms reserve.
- Between atomic items, headroom is re-read. UIKit layout itself is non-preemptible;
  the grant is a measured experiment, not a guarantee that any arbitrary item must
  finish before the deadline. If an item crosses the reserved deadline, its local
  geometry is discarded and the attempt is cancelled.
- Wall time: one passive observer and one 300 ms absolute timeout. Exceeding either
  the timeout or update-turn limit cancels.
- Existing liveness checks remain authoritative for release/coast, gesture epoch,
  offset direction, token/generation, publication, account, mix, filter/instruments,
  traits, width, foreground scene, sheet coverage, reflow, gate and presentation.
  New gesture, coverage, trait/layout registration, scene departure, reset/build and
  settled coast cancel immediately where those events are observed; all other
  changes are rejected at the next callback or the timeout.
- The ordinary model observer and normal on-demand sizing remain untouched. No
  retry, refresh, network request or forced UI update is added.

The 5 ms apply grant is not a new p99 or frame-timing promise. It is only an explicit
opt-in threshold for this host experiment.

## Numeric stage receipts

The fixture's `count` column is overloaded exactly as follows:

| `kind` | `count` |
| --- | --- |
| `deadline-prefit-work` | Exact items fitted in that callback |
| `deadline-prefit-skipped` | Remaining deadline headroom in integer microseconds; `0` means stale/missing callback info |
| `deadline-prefit-cancelled` | `1` timeout, `2` turn limit, `3` state changed, `4` new gesture, `5` item deadline overrun, `6` invalid clock |
| `deadline-prefit-success` | Total exact items committed before the single ordinary diffable apply |

The existing `amortized-prepare-begin`, `amortized-commit`, `before-apply`,
`after-apply` and `amortized-fallback` receipts are retained.

## Offline validation

`python3 test_deadline_prefit.py` applies the patch in a temporary copy, parses the
complete controller, compiles/runs 12 assertions against the exact policy extracted
from the patched source, and typechecks the exact `UIUpdateLink` observer against the
installed iPhoneOS SDK. It uses no simulator, device, signing, network, fixture
capture or production checkout.
