import Testing
@testable import FestivalUI
#if os(iOS)
import UIKit
#endif

/// The pure parts of the A/B perf probes (`Diagnostics/`): report math, statistics, configuration and result lines.
@MainActor
struct PerfProbeTests {
    @Test func reportCountsTurnsOverEachBudgetAndFindsThePercentiles() {
        let turns = (1...100).map { MainThreadCostMeter.Turn(cpuMs: Double($0)) }
        let report = MainThreadCostMeter.report(
            seconds: 8, process: .init(instructions: 5_000_000, cpuSeconds: 1.5), mainSeconds: 1.25, turns: turns
        )
        #expect(report.turns == 100)
        #expect(report.turnsOver4 == 96)
        #expect(report.turnsOver8 == 92)
        #expect(report.turnsOver16 == 84)
        #expect(report.worstTurnMs == 100)
        #expect(report.p95TurnMs == 96)
        #expect(report.megaInstructions == 5)
        #expect(report.processCPUSeconds == 1.5)
    }

    @Test func emptyRunReportsZeros() {
        let report = MainThreadCostMeter.report(seconds: 1, process: .zero, mainSeconds: 0, turns: [])
        #expect(report.turns == 0 && report.worstTurnMs == 0 && report.p95TurnMs == 0)
    }

    @Test func summaryIsKeyValueAndAppendsTheNote() {
        var report = MainThreadCostMeter.report(
            seconds: 2, process: .init(instructions: 0, cpuSeconds: 0.5), mainSeconds: 0.25,
            turns: [.init(cpuMs: 3), .init(cpuMs: 9)]
        )
        report.travelledPoints = 1800.7
        report.note = "fps=60.0"
        #expect(report.summary == "seconds=2.00 minstr=0.00 cpu_ms=500.00 main_ms=250.00 turns=2 over4=1 over8=1 over16=0 "
            + "worst_ms=9.00 p95_ms=9.00 travelled=1800 fps=60.0")
    }

    @Test func processCountersDifferenceWrapsInstructions() {
        let delta = ProcessCPU.Snapshot(instructions: 10, cpuSeconds: 3) - ProcessCPU.Snapshot(instructions: 4, cpuSeconds: 1)
        #expect(delta.instructions == 6 && delta.cpuSeconds == 2)
    }

    @Test func medianAndPercentile() {
        #expect(PerfStats.median([3, 1, 2]) == 2)
        #expect(PerfStats.median([4, 1, 2, 3]) == 2.5)
        #expect(PerfStats.median([]) == 0)
        #expect(PerfStats.percentile([1, 2, 3, 4], 0.5) == 3)
        #expect(PerfStats.percentile([1, 2, 3, 4], 1) == 4)
        #expect(PerfStats.percentile([], 0.9) == 0)
    }

    @Test func hitchTallyCountsMissedRefreshesAndLateTime() {
        var tally = HitchTally()
        let frame = 1.0 / 60
        tally.record(timestamp: 0, expected: frame)
        tally.record(timestamp: frame, expected: frame)
        tally.record(timestamp: frame * 4, expected: frame)  // two refreshes missed
        tally.record(timestamp: frame * 5, expected: frame)
        #expect(tally.frames == 4)
        #expect(tally.dropped == 2)
        #expect(abs(tally.hitchSeconds - 2 * frame) < 1e-9)
    }

    @Test func hitchTallyIgnoresUnknownRefreshInterval() {
        var tally = HitchTally()
        tally.record(timestamp: 0, expected: 0)
        tally.record(timestamp: 1, expected: 0)
        #expect(tally.frames == 2 && tally.dropped == 0)
    }

    @Test func configRequiresTheAutorunKeyAndDefaults() {
        #expect(PerfConfig(environment: [:]) == nil)
        #expect(PerfConfig(environment: ["FST_PERF_AUTORUN": "soon"]) == nil)
        let config = PerfConfig(environment: ["FST_PERF_AUTORUN": "9"])
        #expect(config?.settle == 9)
        #expect(config?.seconds == 8 && config?.speed == 900 && config?.horizontal == false)
        #expect(config?.coldScroll == false)
        #expect(config?.reverseEvery == 0)
        #expect(config?.scrollID == nil)
        #expect(config?.navRoutes == [] && config?.navCycles == 6)
        #expect(config?.file == nil && config?.name == "surface")
        #if DEBUG
        #expect(config?.layerCensus == false)
        #endif
    }

    @Test func configReadsEveryKey() {
        let config = PerfConfig(environment: [
            "FST_PERF_AUTORUN": "12", "FST_PERF_FILE": "/tmp/x.tsv", "FST_PERF_NAME": "Songs", "FST_PERF_SECONDS": "0.1",
            "FST_PERF_SPEED": "450", "FST_PERF_AXIS": "horizontal", "FST_PERF_SCROLL_ID": "fst.player.available",
            "FST_PERF_COLD_SCROLL": "1",
            "FST_PERF_REVERSE_EVERY": "1.25",
            "FST_PERF_NAV": "leaderboards;rivals",
            "FST_PERF_NAV_CYCLES": "0",
            "FST_PERF_LAYER_CENSUS": "1",
        ])
        #expect(config?.file == "/tmp/x.tsv" && config?.name == "Songs")
        #expect(config?.seconds == 0.5)  // clamped
        #expect(config?.speed == 450 && config?.horizontal == true)
        #expect(config?.coldScroll == true)
        #expect(config?.reverseEvery == 1.25)
        #expect(config?.scrollID == "fst.player.available")
        #expect(config?.navRoutes == ["leaderboards", "rivals"])
        #expect(config?.navCycles == 1)  // clamped
        #if DEBUG
        #expect(config?.layerCensus == true)
        #endif
    }

    @Test func actualScrollTravelExcludesClippedDistance() {
        #expect(ScrollTravel.distance(before: 50, after: 100) == 50)
        #expect(ScrollTravel.distance(before: 100, after: 100) == 0)
        #expect(ScrollTravel.distance(before: 100, after: 75) == 25)
    }

    @Test func resultRowsAreOneTabSeparatedLine() {
        #expect(PerfLine.row(name: "Songs", kind: "idle", summary: "a=1 b=2") == "FSTPERF\tSongs\tidle\ta=1 b=2\n")
        #expect(PerfLine.row(name: "S", kind: "scroll", summary: "bad\tline\nbreak") == "FSTPERF\tS\tscroll\tbad line break\n")
        #expect(PerfLine.done == "FSTPERF_DONE")
    }

    #if os(iOS)
    #if DEBUG
    @Test func uikitArtworkSpinnerCounterResetsWithTheProbe() {
        UIKitLayoutCostProbe.beginTesting()
        defer { UIKitLayoutCostProbe.endTesting() }
        UIKitLayoutCostProbe.record(.artworkSpinnerStart)
        UIKitLayoutCostProbe.record(.artworkSpinnerStart)
        #expect(UIKitLayoutCostProbe.summary.contains("artwork_spinner_starts=2"))
        UIKitLayoutCostProbe.reset()
        #expect(UIKitLayoutCostProbe.summary.contains("artwork_spinner_starts=0"))
    }

    @Test func songsArtworkLookaheadReportsCountAndTime() {
        UIKitLayoutCostProbe.beginTesting()
        defer { UIKitLayoutCostProbe.endTesting() }
        let measurement = UIKitLayoutCostProbe.begin(.songsArtworkLookahead)
        UIKitLayoutCostProbe.end(measurement)
        #expect(UIKitLayoutCostProbe.summary.contains("songs_artwork_lookaheads=1"))
        #expect(UIKitLayoutCostProbe.summary.contains("songs_artwork_lookahead_ms="))
    }

    @Test func suggestionsCountersReportGenerationAndListCostSeparately() {
        UIKitLayoutCostProbe.beginTesting()
        defer { UIKitLayoutCostProbe.endTesting() }
        let generation = UIKitLayoutCostProbe.begin(.suggestionGeneration)
        UIKitLayoutCostProbe.end(generation)
        UIKitLayoutCostProbe.record(.suggestionCardBuild)
        UIKitLayoutCostProbe.record(.suggestionWarmupCancellation)
        #expect(UIKitLayoutCostProbe.summary.contains("suggestions_generations=1"))
        #expect(UIKitLayoutCostProbe.summary.contains("suggestions_generation_ms="))
        #expect(UIKitLayoutCostProbe.summary.contains("suggestions_card_builds=1"))
        #expect(UIKitLayoutCostProbe.summary.contains("suggestions_warmup_cancellations=1"))
    }

    @Test func sheetCostsReportRecomputeAndFormBuildTime() {
        UIKitLayoutCostProbe.beginTesting()
        defer { UIKitLayoutCostProbe.endTesting() }
        let recompute = UIKitLayoutCostProbe.begin(.songsRecompute)
        UIKitLayoutCostProbe.end(recompute)
        let form = UIKitLayoutCostProbe.begin(.formBuild)
        UIKitLayoutCostProbe.end(form)
        #expect(UIKitLayoutCostProbe.summary.contains("songs_recomputes=1"))
        #expect(UIKitLayoutCostProbe.summary.contains("songs_recompute_ms="))
        #expect(UIKitLayoutCostProbe.summary.contains("form_builds=1"))
        #expect(UIKitLayoutCostProbe.summary.contains("form_build_ms="))
    }
    #endif

    @Test func paintCensusSeparatesBlendedOpaqueAndClippedArea() {
        let root = CALayer()
        root.bounds = CGRect(x: 0, y: 0, width: 200, height: 100)
        root.backgroundColor = UIColor.black.cgColor
        root.isOpaque = true
        let translucent = CALayer()
        translucent.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        translucent.backgroundColor = UIColor.white.withAlphaComponent(0.5).cgColor
        root.addSublayer(translucent)
        let offscreen = CALayer()
        offscreen.frame = CGRect(x: 150, y: 0, width: 100, height: 100)
        offscreen.backgroundColor = UIColor.red.withAlphaComponent(0.5).cgColor
        root.addSublayer(offscreen)
        let hidden = CALayer()
        hidden.frame = root.bounds
        hidden.backgroundColor = UIColor.blue.withAlphaComponent(0.5).cgColor
        hidden.isHidden = true
        root.addSublayer(hidden)
        let clip = CALayer()
        clip.frame = CGRect(x: 0, y: 0, width: 40, height: 40)
        clip.cornerRadius = 8
        clip.masksToBounds = true
        for _ in 0..<2 {
            let child = CALayer()
            child.frame = CGRect(x: 0, y: 0, width: 80, height: 80)
            child.backgroundColor = UIColor.green.cgColor
            clip.addSublayer(child)
        }
        root.addSublayer(clip)
        let outline = CALayer()
        outline.frame = CGRect(x: 100, y: 0, width: 50, height: 50)
        outline.borderWidth = 1
        outline.borderColor = UIColor.white.cgColor
        root.addSublayer(outline)

        let value = PaintCensus.snapshot(root: root)
        #expect(abs(value.screenArea - 20_000) < 1)
        // The root, plus two opaque children clipped to the 40 x 40 rounded group.
        #expect(abs((value.opaque[.other] ?? 0) - (20_000 + 2 * 1_600)) < 1)
        // 10,000 translucent + 5,000 of the half off-screen layer; the hidden layer counts for nothing.
        // plus a border-only layer, counted as its 200 pt perimeter, not its 2,500 pt² bounds.
        #expect(abs((value.blended[.other] ?? 0) - (10_000 + 5_000 + 200)) < 1)
        #expect(value.roundedClipGroups == 1 && abs(value.roundedClipArea - 1_600) < 1)
        #expect(value.effectViews == 0 && value.backdropLayers == 0 && value.filtered == 0)
        #expect(PaintCensus.summary(root: root).contains("paint_blended_x100=76"))
    }

    @Test func layerCensusCountsCostsIncludingMasksAndRimSubtrees() {
        let root = CALayer()
        root.bounds = CGRect(x: 0, y: 0, width: 320, height: 240)
        let child = CALayer()
        child.bounds = CGRect(x: 0, y: 0, width: 100, height: 80)
        child.opacity = 0.5
        child.shouldRasterize = true
        child.shadowOpacity = 0.25
        let grandchild = CALayer()
        grandchild.bounds = CGRect(x: 0, y: 0, width: 80, height: 40)
        let mask = CALayer()
        mask.bounds = child.bounds
        child.mask = mask
        child.addSublayer(grandchild)
        child.add(CABasicAnimation(keyPath: "opacity"), forKey: "pulse")
        root.addSublayer(child)

        let value = LayerTreeCensus.snapshot(root: root)
        #expect(value.total == 4)
        #expect(value.visible == 4)
        #expect(value.masks == 1 && value.maskedArea == 8_000)
        #expect(value.rasterized == 1 && value.groupOpacity == 1)
        #expect(value.shadowsWithoutPath == 1 && value.runningAnimations == 1)
        #expect(value.rimMasks == 0 && value.rimMaskedArea == 0)

        let rim = UKRimView(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        rim.layoutIfNeeded()
        let rimValue = LayerTreeCensus.snapshot(root: rim.layer)
        // The rim is one bordered layer: nothing for the render server to mask.
        #expect(rimValue.rimMasks == 0 && rimValue.masks == 0)
        #expect(rimValue.rimMaskedArea == 0)
    }

    @Test func moverCountsOnlyCommittedOffsetTravelOnBothAxes() {
        let vertical = UIScrollView(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        vertical.contentInsetAdjustmentBehavior = .never
        vertical.contentSize = CGSize(width: 300, height: 300)
        vertical.contentOffset = CGPoint(x: 0, y: 50)
        let verticalMover = ScrollCostDriver.Mover(scrollView: vertical, speed: 900)
        verticalMover.move(by: 100)
        #expect(verticalMover.travelled == 50)
        #expect(vertical.contentOffset.y == 100)

        let horizontal = UIScrollView(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        horizontal.contentInsetAdjustmentBehavior = .never
        horizontal.contentSize = CGSize(width: 500, height: 200)
        horizontal.contentOffset = CGPoint(x: 100, y: 0)
        let horizontalMover = ScrollCostDriver.Mover(
            scrollView: horizontal, speed: 900, horizontal: true
        )
        horizontalMover.move(by: 150)
        #expect(horizontalMover.travelled == 100)
        #expect(horizontal.contentOffset.x == 200)
    }

    @Test func moverReportsBlockedOffsetAsNoTravel() {
        let blocked = BlockingPerfScrollView(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        blocked.contentInsetAdjustmentBehavior = .never
        blocked.contentSize = CGSize(width: 300, height: 600)
        blocked.contentOffset = CGPoint(x: 0, y: 100)
        let mover = ScrollCostDriver.Mover(scrollView: blocked, speed: 900)
        mover.move(by: 50)
        #expect(mover.travelled == 0)
        #expect(blocked.contentOffset.y == 100)
    }

    @Test func explicitScrollIDSelectsOnlyItsVisiblePaneAndNeverFallsBack() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 800, height: 700))
        let root = UIViewController()
        root.view.frame = window.bounds
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        let leading = qualifyingScroll(frame: CGRect(x: 0, y: 0, width: 400, height: 700))
        let trailing = qualifyingScroll(frame: CGRect(x: 400, y: 0, width: 400, height: 700))
        trailing.accessibilityIdentifier = "fst.test.trailing"
        root.view.addSubview(leading)
        root.view.addSubview(trailing)

        let strict = ScrollCostDriver.scrollLookup(
            horizontal: false, accessibilityIdentifier: "fst.test.trailing", in: window
        )
        #expect(strict.scrollView === trailing)

        let wrong = ScrollCostDriver.scrollLookup(
            horizontal: false, accessibilityIdentifier: "fst.test.missing", in: window
        )
        #expect(wrong.scrollView == nil)
        #expect(wrong.diagnostic.contains("reason=id-not-found"))

        trailing.isHidden = true
        let hidden = ScrollCostDriver.scrollLookup(
            horizontal: false, accessibilityIdentifier: "fst.test.trailing", in: window
        )
        #expect(hidden.scrollView == nil)
        #expect(hidden.diagnostic.contains("reason=no-qualifying-target"))
        trailing.isHidden = false

        leading.accessibilityIdentifier = "fst.test.trailing"
        let ambiguous = ScrollCostDriver.scrollLookup(
            horizontal: false, accessibilityIdentifier: "fst.test.trailing", in: window
        )
        #expect(ambiguous.scrollView == nil)
        #expect(ambiguous.diagnostic.contains("reason=ambiguous-id"))
    }

    @Test func unnamedScrollKeepsLargestVisibleHeuristic() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 800, height: 700))
        let root = UIViewController()
        root.view.frame = window.bounds
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let smaller = qualifyingScroll(frame: CGRect(x: 0, y: 0, width: 250, height: 400))
        let larger = qualifyingScroll(frame: CGRect(x: 250, y: 0, width: 500, height: 700))
        root.view.addSubview(smaller)
        root.view.addSubview(larger)

        let lookup = ScrollCostDriver.scrollLookup(
            horizontal: false, accessibilityIdentifier: nil, in: window
        )
        #expect(lookup.scrollView === larger)
    }

    private func qualifyingScroll(frame: CGRect) -> UIScrollView {
        let scroll = UIScrollView(frame: frame)
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.contentSize = CGSize(width: frame.width, height: frame.height + 600)
        return scroll
    }
    #endif
}

#if os(iOS)
@MainActor
private final class BlockingPerfScrollView: UIScrollView {
    override func setContentOffset(_ contentOffset: CGPoint, animated: Bool) {}
}
#endif
