# iOS performance source archive

The branch builds the accepted native app. The experiments here are **not enabled**
in that build. [P99_PROGRESS.md](../../P99_PROGRESS.md) records the iPhone 18 Pro
results and qualification limits; [DUO_REGRESSIONS.md](../../DUO_REGRESSIONS.md)
records the Duo work. A restored or archived change is not necessarily a change
that improved performance.

## Find an experiment

- [`variants.json`](variants.json) indexes the December 2 study sources: full Swift
  variants, sparse overlays such as the shifted-input driver, and standalone analysis
  tools. The `parent` field describes **patch reconstruction**, not experiment order.
  Each entry records the expected Git tree after applying its patch.
- [`handoffs/`](handoffs/) contains the original local source patches from the Duo and
  Pro studies, including rejected proposals. A handoff can predate the version
  actually measured. For instance, `deadline-prefit-impl` is the proposal and
  `deadline-callback-physical` is the exercised callback-order correction.
- [`build-revisions.tsv`](build-revisions.tsv) maps the recorded local source hashes
  in the ledgers to the published commits. The publication copy uses the author's
  GitHub noreply address; the corresponding file trees are identical.

From the repository root, with Git and Python 3.9 or later:

```sh
python3 tools/ios-perf-archive/restore_variant.py --list
python3 tools/ios-perf-archive/restore_variant.py --verify
python3 tools/ios-perf-archive/restore_variant.py \
  --restore deadline-callback-physical --output /tmp/fst-deadline-source
```

The output directory must be new. Restoration starts from the published source
revision, applies the patch chain to a temporary Git index, verifies the tree,
and writes the files there. It does not check out another branch, alter the
current index, run a capture, or contact a service.

## What stays local

This is a **source** archive, not a signed fixture kit or redistribution of device
evidence. The overlays retain the Swift implementations, their accompanying
tests, standalone input-driver sources, and the available December 2 grading
code. Historical patches keep the paths and prerequisites of their original
study. Device-specific scripts in the archive use `FST_PERF_DEVICE_UDID` instead
of an operator's device identifier. Physical execution still requires the separate
sealed fixture resources and authorized local host setup; restoring sources is
not authorization to run a production workload.

Raw Instruments/XCTest captures, local receipts and identifiers, artwork and
fixture response archives, build products, provisioning/signing material,
private installation scripts, and duplicated worktrees are not published.
