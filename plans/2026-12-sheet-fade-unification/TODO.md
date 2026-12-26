# Heading-less sheet fade: fix, pre-26 verification, unification, perf (December 2026)

Living work file. Add work as it comes; check items off as they complete. Never delete a
checked item — it is the record of what shipped.

- Branch/worktree: `t3/privacy-policy-modal-header-fade` (base `e4e285488`)
- Scope: iOS only. The heading-less **sheet-bar** fade path (Privacy Policy, Feedback,
  `UKFormViewController`, What's New). Pinned-heading lists (Notifications, Rivals,
  `UKModalList`) are a **different edge kind** and must not be gated on 26+.
- Hard constraints (owner + review):
  - Privacy Policy background stays `.clear` + `UKSheetNavigationController.applyBackground()`;
    do **not** copy What's New's `BrandUIColors.cardBackground`.
  - Preserve each consumer's distinct covered-row accessibility policy exactly
    (stack rows = visual-only; What's New = accessibility-only, pre-26;
    `UKModalRowCell`/Rivals = hide + disable interaction; Notifications = proxy hook).
  - Never gate pinned-title lists. Never add a collection/viewport-level mask.
  - Level 2 (convert stack consumers to `UICollectionView`) is **out of scope** — it is
    feature work, not a fade refactor. If the deployment target ever rises to 26, delete
    the legacy path instead of unifying it.

---

## Phase 0 — Shipped fix (done)

- [x] Root-cause the Privacy Policy modal hard-cut under the header.
      Cause: `UKPinnedFadeStack` was ungated, so on iOS 26+ its row masks ran on top of the
      native `UKScrollEdge` and cut content. What's New already gated with
      `#unavailable(iOS 26.0)`; the stack did not.
- [x] Gate `UKPinnedFadeStack` to pre-iOS 26 and add the pre-26 `contentOffset` KVO fast
      path (`updateMasksOnly()`), mirroring What's New's gate. One gate fixes Privacy,
      Feedback and the Songs form together.
- [x] Tests green: `PinnedRowFadeEngineTests`, `FormSheetRowFadeTests`,
      `UKWhatsNewCollectionTests` (18 passed).
- [x] Visual verification on iOS 27.3 sim (blur under header, matches What's New).
- [x] Docs: `.agents/controls/privacy-policy/ios.md`, S5 in `.agents/patterns/scroll-edge.md`.
- [x] `pattern_guard.py` + `check_docs.py` clean.
- [x] Committed `b604bdccd` — "iOS: Privacy Policy modal fades under header via native
      UKScrollEdge".

## Phase 1 — Pre-iOS 26 test runtime (urgent; blocks everything below)

The deployment target is 17.0 (`apple/project.yml`), so iOS 17–25 still need the legacy
path — but the only installed runtime is iOS 27.3, so the pre-26 KVO/`updateMasksOnly`
branch added in Phase 0 has **zero execution coverage** locally. This is the most pressing
item; it validates the shipped fix.

- [x] Confirm installed runtimes: only iOS 27.3 (24C64) present.
- [x] Determine whether a pre-iOS 26 simulator runtime is obtainable with Xcode 27.3.
      **Finding (probed 2026-12-26):** `xcodebuild -downloadPlatform iOS -buildVersion`
      offers **iOS 26.0 (23A343)** and up, but **iOS 17.0 / 18.0 / 18.5 are "not available
      for download."** Apple jumped 18→26, so the only pre-26 runtimes are iOS 17.x/18.x,
      and Xcode 27.3 will not serve them. iOS 26.0 does **not** help: `#available(iOS 26.0)`
      is true on 26.0, so it takes the 26+ branch, not the legacy one. Only one Xcode
      (27.3) is installed; no pre-26 `.simruntime` on disk. **A true pre-26 runtime needs an
      older Xcode (16.x).** Disk headroom is ample (918 GiB free); AGENTS.md pins
      `DEVELOPER_DIR` per command, so coexistence is safe.
- [x] Regression guard is **already written**: `PinnedRowFadeEngineTests`,
      `FormSheetRowFadeTests`, `UKWhatsNewCollectionTests` all branch on
      `#available(iOS 26.0, *)` — the 26+ arm asserts masks stay off
      (`layer.mask == nil`, `debugLayerWriteCount == 0`); the pre-26 arm asserts a
      `CAGradientLayer` mask and, in `stackFadeFollowsContentOffsetWithoutLayout`, that the
      `contentOffset` KVO path fires (`debugLayerWriteCount > 0`). All three are wired into
      `FestivalMobileUnitTests`. The gap is purely **runtime**: the pre-26 `else` arms never
      execute on 27.3.
- [x] **Decision (owner, 2026-12-26): proceed without a pre-26 runtime.** Verify the 26+
      gate on 27.3, keep the pre-26 arms compile-checked and reviewed, and do the Phase 3
      unification. The thin pre-26 KVO wiring is an accepted, documented limitation.
- [x] Pre-26 runtime provisioning: **not feasible** with Xcode 27.3 (no iOS 17.x/18.x
      served); older Xcode declined by owner. Recorded as a limitation, not a blocker.
- [x] Establish the 27.3 baseline: `PinnedRowFadeEngineTests` + `FormSheetRowFadeTests` +
      `UKWhatsNewCollectionTests` → **18 passed, 0 skipped, 0 failed** (27.3, iphone
      74DBB2B3). The 26+ arms (masks off, `debugLayerWriteCount == 0`) all pass.
- [x] Confirm the pre-26 `else` arms still **compile**: they build as part of
      `FestivalMobileUnitTests`, which built and ran clean — compile confirmed. Their logic
      is re-reviewed under Phase 3 (cannot execute here).
- [x] Run on a pre-26 sim: **skipped by decision** — documented limitation. The legacy
      KVO/`updateMasksOnly` wiring is verified by review + the directly-tested engine, not
      by runtime execution.

### Phase 1 decision note (2026-12-26)

The shipped bug fix (masks off on 26+) is fully testable and tested on 27.3. What is
**unexercised locally** is only the pre-26 residue: `UKPinnedFadeStack.init` installing the
`contentOffset` KVO observation, and `update()`/`updateMasksOnly()` actually reconciling and
applying masks. That residue is thin — it delegates to `UKPinnedRowFade.update(in:rows:)`,
which the engine tests call directly on 27.3. Two honest paths:

- **A — older Xcode (Xcode 16.x):** ~17 GB (Xcode + iOS 18 runtime). Disk is fine,
  `DEVELOPER_DIR` pinning keeps it from disturbing the 27.3 lane. Gives real execution
  evidence for the branched tests' pre-26 arms, including the KVO path. Most rigorous.
- **B — proceed without it:** verify the 26+ gate on 27.3 now, keep the pre-26 arms
  compile-checked and reviewed, and do Phase 3 unification (its 26+ behavior is fully
  verifiable). Document the pre-26 KVO wiring as an accepted limitation unless/until a
  pre-26 defect appears.

Recommendation: **A** if you want the legacy branch actually proven (you flagged it urgent);
**B** if you'd rather bank progress now and treat the thin KVO wiring as reviewed-but-not-
runtime-proven. Phase 3 can proceed under either.

## Phase 2 — Regression guard (already present; verified on 27.3)

Prevent the exact bug class: a heading-less sheet adapter whose masks run on 26+.

- [x] The guard already exists: `PinnedRowFadeEngineTests`, `FormSheetRowFadeTests`, and
      `UKWhatsNewCollectionTests` branch on `#available(iOS 26.0, *)`. The 26+ arms assert
      masks stay off (`layer.mask == nil`, `debugLayerWriteCount == 0`);
      `UKWhatsNewCollectionTests/nativeEdgeReplacesGradientMasks` is the What's New
      sheet-bar guard (scrolls, then expects `contentView.layer.mask == nil` on 26+).
- [x] Wired into `FestivalMobileUnitTests` via `apple/project.yml` (sources lines 162-164).
- [x] Run on 27.3: **18 passed** (the 26+ arms execute). Pre-26 arms compile-checked; not
      runtime-run per the Phase 1 decision.

## Phase 3 — Level 1 unification (reduce adapter boilerplate; NOT container conversion)

Goal: one legacy driver + one wiring pattern, so the next gate change has a single site to
forget. Keep it small; the legacy path is shrinking.

**Scoping note (decision B):** a single *generic* driver spanning both the stack and the
collection was deliberately **not** built — under decision B the pre-26 legacy path cannot
be runtime-verified, so a risky rewrite of it is not worth it. Instead each surface got a
consolidated driver and the gate duplication was collapsed. What's New went **5 gates → 1**;
the stack driver now owns gate + KVO + accessibility observer.

Clean part:
- [x] **Driver gate consolidated.** What's New: new `updateSheetRowFade()` is the single
      `#unavailable(iOS 26.0)` gate; `didLayOutRows` and the (now unconditional)
      `fadeObserver` both route through it. Stack: `UKPinnedFadeStack` keeps its gate and
      now also owns the accessibility observer (`settingsObserver`).
- [x] **Three stack consumers migrated.** `UKSettingsPages`/Privacy, `UKFeedback`,
      `UKSongsForm`/`UKFormViewController` dropped their identical `fadeObserver` property +
      wiring (the stack owns it now); they keep only `rowFade?.update()` at content-change
      points and the `didLayOutRows` hook.
- [x] **What's New migrated.** Its separate gates in `didLayOutRows`, `updatePinnedRows()`
      (renamed `updateSheetRowFade()`) and the observer setup are gone; one gate remains.
- [x] **What's New's two identical cells hoisted.** New `UKWhatsNewCellEdgeFade` holder owns
      the lazy `UKPinnedHeaderEdgeFade`, the covered-row decision, reuse reset, layout and
      debug counter. `UKWhatsNewHeadingCell`/`UKWhatsNewBulletCell` delegate to it. The
      reuse-aware list cells (`UKModalRowCell`, Rivals, Notifications) were left alone.

Messy part (descoped by design):
- [x] Row-fade holder **not** parameterized across all four covered-row policies — that
      would flatten distinct accessibility behaviors and touch the reuse-aware list cells.
      `UKWhatsNewCellEdgeFade` covers only the What's New `.accessibilityOnly` pattern, which
      is the cleanly hoistable slice. The other policies stay where they are.

Sweep:
- [x] Remove per-cell `#unavailable(iOS 26)` guards: the two What's New cells no longer
      carry a version check (the driver is the only gate). Stack rows never had one.
- [x] Update S5 decision + UIKit modal edge rule (R5) in `.agents/patterns/scroll-edge.md`.
- [x] `pattern_guard.py` + `check_docs.py` clean (0 errors; warnings pre-existing).
- [x] Run all fade suites: 27.3 → 18 passed (pre-26 skipped per decision; engine covered by
      direct unit tests).
- [x] Visual smoke on the 27.3 sim (iPhone 18 Pro, `ios_sim.py drive`):
      - **Privacy Policy** (stack consumer, the headline fix): presents from Settings and
        content **blurs under the header** on scroll (native iOS 26+ `UKScrollEdge`), title
        and Close crisp, lower content opaque — confirmed at rest and scrolled.
      - **What's New** (most-changed file; collection path): presents from Settings › Version
        topic and blurs under the header on scroll — confirmed at rest and scrolled.
      - **Songs filter form sheet** (`UKFormViewController`, the file whose `fadeObserver`
        boilerplate was removed; opened via `FST_DEBUG_SHEET=songs-filter`): renders cleanly
        (title, Close, filter rows, Reset). Find Rival and Feedback share this same
        `UKFormViewController` path (Find Rival needs the Rivals page; Feedback is
        feature-flag gated), so the refactored form path is confirmed.
      - App builds, launches and renders Songs + Settings without regression.

## Phase 4 — Performance pass (after Phase 3)

Instruments-style CPU/mem/GPU measurement on the simulator, using the existing harness.
Note: `xctrace --trace`/`--attach` cannot attach to simulator apps on this host
(Xcode 27.3) — simulator CPU/mem go through `apple_perf.py` + macOS `sample`/`footprint`;
GPU/frames through `--fling`. `--trace` works for the Mac target only.

Measurement setup: iPhone 18 Pro sim 74DBB2B3 (iOS 27.3), Release-probe build
(`apple_perf.py build ipad --configuration Release --probe`, lane-probe), Songs page
(the heaviest reachable scroll surface; its filter/sort sheets share the refactored
`UKFormViewController`). The heading-less sheet modals (Privacy, What's New) are not
directly flingable by the tab/route harness, and on iOS 26+ their legacy row fade is
gated off, so a fling measures the native `UKScrollEdge` + scroll view, not the inert
legacy code.

- [x] **Baseline (Release-probe, Songs fling):** 2702 frames, **mean 2.0 ms/frame,
      0 frames over 16 ms, 2 over 8 ms, 5 late, 7.5 hitch-ms/s, 0 stalls**, worst frame
      work 11 ms. (Debug baseline for contrast: 47 late, 36.5 hitch-ms/s, 1×140 ms
      data-load stall — Release optimization removes the hitches.) Scroll is healthy.
- [x] **Memory:** `footprint` **phys_footprint 60 MB at rest** on Songs (probe). RSS reads
      ~414 MB but that counts shared/clean framework pages; phys_footprint is the
      authoritative iOS app-memory metric.
- [x] **CPU call tree (Release `sample`, Songs scroll window):** the dominant cost is the
      **artwork pipeline** — AppleJPEG/ImageIO JPEG decode (~128 samples),
      `ArtworkDecoding.prepare` / `ArtworkCache.load` / `FestivalSession.performThumbnailLoad`
      and CoreGraphics image draw — as album art loads for newly-visible rows (decoded off
      the main thread; rendering is inherent to showing art). The native
      `_UIScrollEdgeEffectLayerDelegate` (the `UKScrollEdge` effect) also appears. The
      **pinned-title row fade** (`UKPinnedHeaderEdgeFade.updateRow` → `UKEdgeFadeMask.apply/
      write`, the shared engine, correctly *not* gated on 26+) is a **minor ~7-sample**
      contributor. The heading-less sheet-fade code does not appear (gated off on 26+).
- [x] **Optimization assessment:** the sheet-fade unification is **perf-neutral** — on 26+
      the legacy path is gated off (zero scroll-time cost) and the engine is already tight
      when it runs (pre-26 KVO fast path avoids layout per scroll tick; `UKEdgeFadeMask`
      de-duplicates identical stops so unchanged geometry issues no Core Animation write;
      the structural changes — observer ownership, lazy `UKWhatsNewCellEdgeFade` holder,
      single gate — add no per-scroll work). **No in-scope optimization is warranted.**
      The real hotspot (artwork JPEG decode + thumbnail rendering) is the album-art
      pipeline, already bounded by the shared decoded cache + `ArtworkDiskStore`, and is
      **out of scope** for this task and risky to touch. Recorded as a follow-up observation,
      not actioned.
- [x] Fade suites re-verified green after the pass (no code changed; 18 passed).
- [x] Findings recorded here; no durable pattern rule changed (the fade engine's
      de-dup/fast-path design is already documented in scroll-edge.md "Apple mask
      stability (#383)").

## Phase 5 — Duo sheet presentation unification (owner, 2026-12-26: "1 & 2a")

Goal: What's New and Privacy Policy present identically on the same window — one
canonical `DeviceLayout` read decides coverage and sizing; What's New becomes a sheet
on every Duo pose (the folded-Duo cover was a width-class side effect, never an
explicit owner decision). iPhone and iPad keep the documented full-screen cover.
The material difference (Privacy glass vs What's New opaque `cardBackground`) is a
Phase 0 constraint and stays; flagged to the owner, not part of this change.

- [x] Owner decision recorded: **B + 2a** — both modals decide coverage/sizing from one
      canonical `DeviceLayout` read; What's New is a sheet on every Duo pose.
- [x] `WhatsNewPresentationStyle.usesSheet` → `layout.pose != .standard` (all Duo poses →
      sheet; iPhone/iPad/standard-pose windows → cover), with the owner-refined doc.
- [x] `UKSheet.present` sizes from `presenter.ukWindowLayout.windowWidthClass` (the
      shell's published layout — the same one every coverage decision reads), not the
      presenter's trait, so a sheet never sizes from a re-classified window.
- [x] `UKWhatsNew.make` decouples `regularWidth` (`layout.windowWidthClass == .regular`)
      from coverage (`usesSheet`), so the folded Duo gets the `.pageSheet` form, matching
      Privacy Policy there. Both consumers (SwiftUI `whatsNewPresentation`, UIKit
      `UKWhatsNew.make`) read the same policy.
- [x] `WhatsNewPresentationStyleTests` rewritten (folded + book poses → sheet; iPhone/iPad
      → cover; pose assertions) and **registered in `apple/project.yml`** — the file was
      dead/unwired before; `xcodegen generate` after the edit.
- [x] Flake root-caused: `PinnedRowFadeEngineTests.scrollOffsetDepthMatchesLegacy`
      (`fadeDepth == 0`) was **pre-existing** (reproduced on a clean tree with the changes
      stashed). Cause: simulator app-container pollution —
      `fst.accessibility.lessTransparency => true` in the container plist made
      `UKAccessibility.hardEdge` true → fade depth 0. No repo test pollutes
      `UserDefaults.standard` (all use isolated suites or defer-restore); the pollution
      came from an app run/screenshot session. Key removed via Python plistlib (plutil
      mis-parses dotted keys; `simctl spawn defaults read` misleadingly says "Domain not
      found" — the app domain lives in the container, not top-level Preferences). Sim
      system `com.apple.Accessibility` verified clean.
- [x] `scrollOffsetDepthMatchesLegacy` hardened hermetically: saves, sets both
      `fst.accessibility.*` keys to `false` and restores in `defer` (the sibling
      `hardEdgeGivesZeroDepth` pattern) — cannot recur from simulator state.
- [x] All four suites green after hardening: **21 passed, 0 failed** (27.3, iphone
      74DBB2B3).
- [x] Guards: `pattern_guard.py` 0 errors / 2 pre-existing warnings; `check_docs.py`
      0 errors / 8 pre-existing warnings.
- [x] Docs: modal-shell.md R12 contrast bullet (sheet on every Duo pose, owner
      2026-12-26; one canonical `DeviceLayout` read); whats-new/ios.md new decision
      bullet + Tests mention; `contracts/patterns.json` checked — the modal-shell
      summary never mentions What's New coverage, no change needed. apple-hig skill is
      not installed on this host; HIG references cited are the ones already established
      in modal-shell.md (Sheets, Modality, Designing for iPhone Duo).
- [x] Visual verification on the Duo sim (alias `duo`, 1E71F09C), `ios_sim.py drive`
      with `FST_DEBUG_DUO_POSE=unfolded-portrait` and `half-portrait`: **both modals
      present as inset sheets with identical geometry** in both poses — same rounded
      card, margins and top offset, page visible around the edges (captures in
      `…/T/opencode/duo-sheet-verify/{privacy,whatsnew}-{unfolded,half}.png`). The
      material difference shows as designed (Privacy glass-dark vs What's New opaque
      `cardBackground`).
- [x] Folded-Duo pose: **no sim pose override exists** (`FST_DEBUG_DUO_POSE` supports
      only the two portrait poses) and Device Hub UI scripting (`--set-pose`) is
      blocked — the host app lacks the macOS Accessibility grant, and granting it
      requires quitting/reopening the host. Folded parity therefore rests on
      `WhatsNewPresentationStyleTests.duoFoldedAndBookPosesUseASheet`; a physical-Duo
      redeploy was offered to the user for visual confirmation.
- [x] Commits: test hardening `3123d3c14`; unification (code + tests + project.yml)
      `b5d611549`; docs `b75c00d0a`; this deploy record follows. Branch push/PR
      remains the user's call.
- [x] Physical-Duo redeploy for the folded-pose confirmation: Release build from head
      `b75c00d0a` (BUILD SUCCEEDED, 98.8 s), **install OK**; launch denied — device
      locked (exit 6). User launches it themselves from the Home screen; the folded-
      pose visual check is theirs.

## Backlog (add as it comes)

- [x] Deploy current build to the physical Duo (`00008160-000E30D934C00036`):
      `deploy_app.py deploy duo-device --json` — full Release build from head
      `fc502ec3c` (BUILD SUCCEEDED, 114 s), install OK, launch OK
      (`installed: true`, `launched: true`). The earlier exit 6 (device locked)
      is resolved.

---

## Done this session

- [x] Simulator cleanup: deleted 8 unused, unaliased, shutdown, untracked devices
      (iPhone 17e, iPhone Air, iPhone 17, iPad mini, iPad Pro 13", iPad Air 13",
      iPad Air 11", iPad A16). Verified zero repo references first. Kept the test-matrix
      aliases (`iphone`/`iphone27`→74DBB2B3, `ipad`→FE763A5C, `duo`→1E71F09C,
      `promax`→BB072796) and all 6 `native-home`-tagged pool sims (another project —
      AGENTS.md invariant forbids touching them).