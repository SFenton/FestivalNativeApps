#if os(macOS)
import AppKit
import Testing
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Harness self-tests

/// An AppKit probe with independent, real accessibility and backing pixels.
@MainActor
private func snapshotProbe(_ size: CGSize, color: NSColor, text: String? = nil) -> NSView {
    let view = NSView(frame: CGRect(origin: .zero, size: size))
    view.wantsLayer = true
    view.layer?.backgroundColor = color.cgColor
    if let text {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 28, weight: .bold)
        label.textColor = .white
        label.frame = CGRect(x: 15, y: 70, width: size.width - 30, height: 60)
        label.setAccessibilityIdentifier("fst.harness.text")
        label.setAccessibilityLabel(text)
        label.setAccessibilityElement(true)
        view.addSubview(label)
    }
    return view
}

/// Readiness budgets keep the Mac value and scale only on a VM such as `apple-ci`.
@Test func hostedReadinessBudgetScalesOnlyInVirtualMachines() {
    #expect(nativeHostedReadinessBudget(.seconds(20), inVirtualMachine: false) == .seconds(20))
    #expect(nativeHostedReadinessBudget(.seconds(20), inVirtualMachine: true) == .seconds(80))
    #expect(nativeHostedReadinessBudget(.seconds(60), inVirtualMachine: true) == .seconds(240))
}

/// A poll budget charges the requested interval and the wait's own work, but not the
/// time a starved main actor delays the poll, so a saturated parallel run stretches a
/// readiness wait instead of failing it.
@MainActor
@Test func hostedPollBudgetChargesOwnTimeNotStarvation() async throws {
    var budget = NativeHostedPollBudget(.milliseconds(100), inVirtualMachine: false)
    #expect(budget.limit == .milliseconds(100))
    let start = ContinuousClock.now
    // Another job holds the main actor far longer than the whole budget while one poll sleeps.
    let blocker = Task { @MainActor in _ = usleep(300_000) }
    try await budget.sleep(for: .milliseconds(20))
    await blocker.value
    #expect(ContinuousClock.now - start >= .milliseconds(300))
    try await budget.sleep(for: .milliseconds(20))
    #expect(budget.spent < .milliseconds(100), "starvation is not charged: \(budget.spent)")
    #expect(!budget.isExhausted)
    // The wait's own work between polls is charged.
    _ = usleep(80_000)
    try await budget.sleep(for: .milliseconds(20))
    #expect(budget.spent >= .milliseconds(140))
    #expect(budget.isExhausted)
}

/// An animation-evidence deadline is short and wall-clock (issue #327): a responsive
/// journey that runs past it expires as a failure, a starved one as inconclusive.
@Test func hostedEvidenceDeadlineExpiresAndJudgesStarvation() throws {
    #expect(NativeHostedEvidenceDeadline.limit <= .seconds(10))
    #expect(NativeHostedEvidenceDeadline.responsiveLimit < NativeHostedEvidenceDeadline.limit)
    #expect(!NativeHostedEvidenceDeadline().isExpired)
    try NativeHostedEvidenceDeadline().check("not yet expired")

    // Prompt polls (a 20 ms poll resumes about 5 ms late on a responsive Mac) are not stalls,
    // however many there are.
    var responsive = NativeHostedEvidenceDeadline(limit: .zero)
    for _ in 0..<1000 { responsive.record(lateBy: .milliseconds(5)) }
    responsive.record(lateBy: .milliseconds(-3))
    #expect(responsive.stalled == .zero)
    #expect(responsive.starved == nil)
    #expect(responsive.isExpired)
    do {
        try responsive.check("the row")
        Issue.record("the deadline has passed")
    } catch let expired as NativeHostedEvidenceExpired {
        #expect(expired.starved == nil)
        #expect(expired.description.contains("the row"))
        #expect(expired.description.contains("responsive host"))
    }

    // One poll resumed past the starved lag.
    var late = NativeHostedEvidenceDeadline(limit: .zero)
    late.record(lateBy: nativeHostedStarvedLag + .milliseconds(1))
    #expect(late.starved != nil)
    do {
        try late.check("the row")
        Issue.record("the deadline has passed")
    } catch let expired as NativeHostedEvidenceExpired {
        #expect(expired.starved != nil)
        #expect(expired.description.contains("starved host"))
    }

    // Moderate stalls, each under the starved lag, add up to a starved host.
    var stalls = NativeHostedEvidenceDeadline()
    for _ in 0..<5 { stalls.record(lateBy: .milliseconds(200)) }
    #expect(stalls.worstLag < nativeHostedStarvedLag)
    #expect(stalls.starved == nil, "one second of stalls is not yet starved")
    stalls.record(lateBy: .milliseconds(200))
    #expect(stalls.stalled > .seconds(1))
    #expect(stalls.starved != nil)
}

/// A deadline's poll records how late it resumed when another job holds the main actor.
@MainActor
@Test func hostedEvidenceDeadlinePollRecordsItsLag() async throws {
    var deadline = NativeHostedEvidenceDeadline()
    // Another job holds the main actor well past the starved lag while one poll sleeps.
    let blocker = Task { @MainActor in _ = usleep(400_000) }
    try await deadline.sleep(for: .milliseconds(10))
    await blocker.value
    #expect(deadline.worstLag > nativeHostedStarvedLag)
    #expect(deadline.starved != nil)
}

/// A region capture renders only that rect of the host, at least 2x, in top-left points.
@MainActor
@Test(arguments: [false, true])
func hostedRegionCaptureRendersOnlyItsRect(flipped: Bool) async throws {
    let size = CGSize(width: 300, height: 200)
    let host = flipped ? AKScrollDocument(frame: CGRect(origin: .zero, size: size)) : snapshotProbe(size, color: .black)
    host.wantsLayer = true
    host.layer?.backgroundColor = NSColor.black.cgColor
    let whiteView = snapshotProbe(CGSize(width: 100, height: 50), color: .white)
    whiteView.frame.origin = CGPoint(x: 0, y: flipped ? 0 : 150)
    host.addSubview(whiteView)
    let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = host
    defer { window.orderOut(nil) }
    host.layoutSubtreeIfNeeded()
    host.displayIfNeeded()
    let white = CGRect(x: 0, y: 0, width: 100, height: 50)
    let image = try nativeHostedImage(host, in: white)
    #expect(image.width >= 200 && image.height >= 100)
    let all = nativeHostedBrightSamples(in: CGRect(origin: .zero, size: white.size), of: image, hostSize: white.size)
    #expect(all >= (image.width / 2) * (image.height / 2) * 9 / 10, "the white rect is drawn (\(all))")
    let black = CGRect(x: 150, y: 120, width: 100, height: 50)
    let none = nativeHostedBrightSamples(
        in: CGRect(origin: .zero, size: black.size),
        of: try nativeHostedImage(host, in: black),
        hostSize: black.size
    )
    #expect(none == 0)
}

/// A transparent, never-painted capture measures as blank; native text paints.
@MainActor
@Test func hostedContentAssertionRejectsBlankAndAcceptsText() async throws {
    let size = CGSize(width: 300, height: 200)
    let blank = snapshotProbe(size, color: .clear)
    let blankImage = try nativeHostedCache(blank, in: blank.bounds)
    #expect(nativeHostedContent(blankImage).nonBackgroundFraction == 0)
    #expect(!nativeHostedAccessibility(blank).contains("Anything"))
    withKnownIssue("The render assertion must reject a transparent capture") {
        assertRendersContent(blank, image: blankImage)
    }
    let text = snapshotProbe(size, color: .black, text: "Visible Evidence")
    let textImage = try nativeHostedCache(text, in: text.bounds)
    let measured = assertRendersContent(text, image: textImage, containing: ["Visible Evidence"], notContaining: ["Loading"])
    #expect(measured.inkFraction > 0.01)
    withKnownIssue("A painted view must still fail if required text is missing") {
        assertRendersContent(text, image: textImage, containing: ["Missing Evidence"])
    }
    #expect(nativeHostedAccessibility(text).contains("Visible Evidence"))
    #expect(!nativeHostedAccessibility(text).contains("Loading"))
}

/// Native controls remain reachable through AppKit subviews.
@MainActor
@Test func hostedAccessibilityReadsAppKitListRows() async throws {
    let size = CGSize(width: 320, height: 300)
    let host = NSScrollView(frame: CGRect(origin: .zero, size: size))
    let table = AKRankingTable(identifier: "fst.harness.list", title: "Rows", reduceMotion: { true })
    host.documentView = table
    table.widthAnchor.constraint(equalTo: host.contentView.widthAnchor).isActive = true
    let window = nativeHostedWindow(host, size: size)
    defer { window.close() }
    table.setRows(["Alpha Row", "Beta Row"].map {
        AKRankingRow(id: $0, rank: nil, name: $0, songs: nil, value: "1", detail: nil, selected: false, action: nil)
    })
    _ = try await nativeHostedSettle(host, untilText: ["Alpha Row", "Beta Row"])
    let tree = nativeHostedAccessibility(host)
    #expect(tree.contains("Alpha Row") && tree.contains("Beta Row"))
}

/// A readiness predicate that never holds is reported rather than silently captured.
@MainActor
@Test func hostedSettleReportsReadinessTimeout() async throws {
    let host = snapshotProbe(CGSize(width: 100, height: 40), color: .black)
    await withKnownIssue("A never-ready view must record a readiness failure") {
        _ = try await nativeHostedSettle(host, timeout: .milliseconds(20)) { false }
    }
}

/// Every recognizer plan reads the probe's "850,000" whole on a Mac, so the CPU fallbacks
/// `nativeHostedRecognizedText` uses in a VM are known to work. Inside a VM a plan that
/// reads nothing is reported as a known issue naming Vision's error, as diagnostics.
@MainActor
@Test(arguments: NativeHostedTextRecognitionPlan.allCases)
func hostedTextRecognitionReadsTheProbe(plan: NativeHostedTextRecognitionPlan) throws {
    let image = try nativeHostedTextRecognitionProbeImage()
    let outcome: Result<[String], any Error> = Result { try nativeHostedRecognizeText(image, plan: plan) }
    let lines = (try? outcome.get()) ?? []
    let reads = lines.contains { nativeHostedDigits($0) == "850000" }
    if nativeHostedIsVirtualMachine && !reads {
        withKnownIssue("Vision reads no probe text in this VM with \(plan): \(outcome)") {
            Issue.record("\(plan) read \(lines)")
        }
    } else {
        #expect(reads, "\(plan) reads 850,000 whole: \(outcome)")
    }
}
#endif
