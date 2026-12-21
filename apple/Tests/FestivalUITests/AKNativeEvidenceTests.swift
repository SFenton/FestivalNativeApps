#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import Foundation
import QuartzCore
import Testing
@testable import FestivalUI

// MARK: - Native animation evidence

@MainActor
private func akEvidenceElement(_ id: String, in root: NSView) -> NSView? {
    if root.accessibilityIdentifier() == id { return root }
    return root.subviews.lazy.compactMap { akEvidenceElement(id, in: $0) }.first
}

@MainActor
private func akEvidenceKey(_ window: NSWindow, _ target: NSView, keyCode: UInt16, characters: String) throws {
    try #require(window.firstResponder === target)
    for type in [NSEvent.EventType.keyDown, .keyUp] {
        let event = try #require(NSEvent.keyEvent(
            with: type, location: .zero, modifierFlags: characters == "\u{19}" ? [.shift] : [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode
        ))
        window.sendEvent(event)
    }
}

@MainActor
private func akEvidenceRows(_ count: Int) -> [AKRankingRow] {
    (0..<count).map { index in
        AKRankingRow(id: "player-\(index)", rank: index + 1, name: "Player \(index)", songs: "4 of 8 songs",
                     value: "120,000", detail: nil, selected: index == 9) {}
    }
}

@MainActor
private func akEvidenceImage(_ view: NSView) throws -> CGImage {
    try nativeHostedImage(view)
}

@MainActor
private func akEvidenceTable(_ table: AKRankingTable, size: CGSize) -> (NSScrollView, NSWindow) {
    let scroll = NSScrollView(frame: NSRect(origin: .zero, size: size))
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.hasHorizontalScroller = false
    scroll.documentView = table
    table.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
    let window = nativeHostedWindow(scroll, size: size)
    scroll.layoutSubtreeIfNeeded()
    table.sizeLastColumnToFit()
    return (scroll, window)
}

@MainActor
private func akEvidenceRow(_ table: AKRankingTable, _ index: Int) throws -> NSView {
    try #require(table.view(atColumn: 0, row: index, makeIfNecessary: true))
}

@MainActor
func akEvidenceCards(_ view: NSView) -> [AKCardView] {
    if let card = view as? AKCardView { return [card] }
    return view.subviews.flatMap(akEvidenceCards)
}

@MainActor
private func akEvidenceFade(_ view: NSView) throws -> CABasicAnimation {
    let layer = try #require(view.layer)
    let animation = try #require(layer.animation(forKey: AKNativeEntrance.key) as? CABasicAnimation)
    #expect(animation.keyPath == "opacity")
    #expect(animation.fromValue as? NSNumber == 0)
    #expect(animation.toValue as? NSNumber == 1)
    #expect(abs(animation.duration - FestivalFadeIn.duration) < 0.000_001)
    #expect(animation.fillMode == .backwards)
    #expect(layer.opacity == 1)
    return animation
}

/// A selected native ranking row is reached without losing its name or changing its identity.
@MainActor
@Test func akNativeSelectedRowRevealFadesTheRowItReaches() async throws {
    let table = AKRankingTable(identifier: "fst.full-rankings.rows", title: "Lead Rankings", reduceMotion: { false })
    let (scroll, window) = akEvidenceTable(table, size: CGSize(width: 500, height: 260))
    defer { window.close() }
    // Pause only the table's local layer clock. The enclosing clip still scrolls,
    // but a busy test process cannot discard the destination fade before inspection.
    table.wantsLayer = true
    let clock = try #require(table.layer)
    clock.timeOffset = clock.convertTime(CACurrentMediaTime(), from: nil)
    clock.speed = 0
    table.setRows(akEvidenceRows(25))
    table.selectedIndex = 9
    scroll.layoutSubtreeIfNeeded()
    let row = try akEvidenceRow(table, 9)
    #expect(!row.isAccessibilityElement())
    #expect(row.accessibilityIdentifier() == "fst.rankings.row.player-9")
    #expect(row.accessibilityRole() == .button)
    #expect(row.accessibilityLabel() == "Your rank, 10th, Player 9, 4 of 8 songs, 120,000")
    #expect(table.selectedIndex == 9 && table.selectionCount == 25 && table.numberOfSelectedRows == 1)
    #expect(scroll.contentView.bounds.minY < 1)
    let before = try akEvidenceFade(row)
    #expect(before.beginTime > 0)
    try await akJourneyAwait {
        let rect = table.convert(table.rect(ofRow: 9), to: scroll.documentView)
        return abs(rect.midY - scroll.contentView.documentVisibleRect.midY) < 3
    }
    let reached = try akEvidenceRow(table, 9)
    #expect(reached.isAccessibilityElement() && reached.accessibilityIdentifier() == "fst.rankings.row.player-9")
    #expect(reached.accessibilityRole() == .button)
    let fade = try akEvidenceFade(reached)
    // The main actor can resume after the original stagger has already expired.
    // The visible row must get a new entrance with no further stagger.
    #expect(fade.beginTime != before.beginTime)
    #expect(fade.beginTime - (reached.layer?.convertTime(CACurrentMediaTime(), from: nil) ?? 0) < 0.15)
    let frame = table.convert(table.rect(ofRow: 9), to: scroll.documentView)
    #expect(scroll.contentView.documentVisibleRect.intersects(frame))
    #expect(abs(frame.midY - scroll.contentView.documentVisibleRect.midY) < 3)
    #expect(table.selectedIndex == 9 && table.rows[9].id == "player-9")
    #expect(fade.isRemovedOnCompletion)
    let image = try akEvidenceImage(reached)
    #expect(nativeHostedContent(image).inkFraction > 0)
}

/// Native ranking rows retain their stagger while real native pixels and AX are reachable.
@MainActor
@Test func akNativeStaggeredListRowsFadeInRatherThanPop() async throws {
    let table = AKRankingTable(identifier: "fst.test.staggered.rows", title: "Staggered Rankings", reduceMotion: { false })
    let (scroll, window) = akEvidenceTable(table, size: CGSize(width: 500, height: 650))
    defer { window.close() }
    let start = CACurrentMediaTime()
    table.setRows(akEvidenceRows(6))
    scroll.layoutSubtreeIfNeeded()
    let rows = try (0..<6).map { try akEvidenceRow(table, $0) }
    let fades = try rows.map(akEvidenceFade)
    let first = try #require(fades.first)
    #expect(first.beginTime - start >= 0.08 && first.beginTime - start < 1)
    for (index, fade) in fades.enumerated() {
        #expect(abs(fade.beginTime - first.beginTime - Double(index) * FestivalFadeIn.staggerInterval) < 0.08)
        #expect(rows[index].accessibilityLabel()?.contains("Player \(index)") == true)
    }
    #expect(rows.allSatisfy { $0.bounds.width > 400 && $0.bounds.height >= 48 }, "\(rows.map(\.bounds))")
    #expect(fades.allSatisfy { $0.isRemovedOnCompletion })
    let images = try rows.map(akEvidenceImage)
    #expect(images.allSatisfy { nativeHostedContent($0).inkFraction > 0 })
    #expect(table.rows.count == 6)
}

/// Reduce Motion shows real rows without an opacity entrance and scrolls a selected row at once.
@MainActor
@Test func akNativeRankingEntrancesHonorReduceMotion() throws {
    let table = AKRankingTable(identifier: "fst.full-rankings.rows", title: "Lead Rankings", reduceMotion: { true })
    let (scroll, window) = akEvidenceTable(table, size: CGSize(width: 500, height: 260))
    defer { window.close() }
    table.setRows(akEvidenceRows(25))
    table.selectedIndex = 9
    scroll.layoutSubtreeIfNeeded()
    let row = try akEvidenceRow(table, 9)
    #expect(row.layer?.animation(forKey: AKNativeEntrance.key) == nil)
    #expect(row.layer?.opacity == 1)
    #expect(scroll.contentView.bounds.minY > 1)
    let frame = table.convert(table.rect(ofRow: 9), to: scroll.documentView)
    #expect(abs(frame.midY - scroll.contentView.documentVisibleRect.midY) < 3)
    #expect(row.accessibilityLabel()?.contains("Your rank") == true)
    let image = try akEvidenceImage(row)
    #expect(nativeHostedContent(image).inkFraction > 0)
}

@MainActor
private func akEvidenceService() throws -> SettingsServiceInfoModel.Phase {
    let body = try JSONDecoder().decode(ServiceInfo.self, from: Data("""
    {"lastCompletedUpdate":{"publishedAt":"2026-01-01T12:00:00Z"},
     "currentUpdate":{"status":"updating","startedAt":null,"phase":"Scraping",
      "subOperation":null,"phaseId":"scrape.leaderboards","subphaseId":"deep_scraping"},
     "workerStatus":{"status":"online"},"nextScheduledUpdateAt":null}
    """.utf8))
    return .loaded(ServiceInfoSnapshot(info: body, freezeReasonHeader: nil),
                    ServiceProgressReducer.reduce(nil, body).display)
}

/// Host the actual Settings pane, with the same reduced poll data its service task supplies.
@MainActor
private func akEvidenceServicePane() throws -> (AKSettingsViewController, NSWindow, AKServiceProgressBar) {
    let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
    let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil,
                            section: .settings, surface: .settingsWindow)
    let controller = AKSettingsViewController(context: context, pane: .service)
    let window = akEvidenceServiceWindow(controller.view)
    controller.renderService(try akEvidenceService())
    controller.view.layoutSubtreeIfNeeded()
    let bar = try #require(akEvidenceElement("fst.settings.service-info.progress", in: controller.view) as? AKServiceProgressBar)
    #expect(bar.bounds.width > 100 && bar.bounds.height == 10)
    #expect(!bar.isAccessibilityElement())
    return (controller, window, bar)
}

/// Controls only this offscreen window's visibility, not application or user preferences.
@MainActor
private final class AKEvidenceServiceWindow: NSWindow {
    var simulatedVisible = true
    override var occlusionState: NSWindow.OcclusionState { simulatedVisible ? .visible : [] }
}

@MainActor
private func akEvidenceServiceWindow(_ view: NSView) -> AKEvidenceServiceWindow {
    nativeHostedEnableAccessibility()
    let size = CGSize(width: 860, height: 620)
    let window = AKEvidenceServiceWindow(
        contentRect: NSRect(x: -10_000, y: -10_000, width: size.width, height: size.height),
        styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: .darkAqua)
    window.contentView = view
    window.orderOut(nil)
    view.layoutSubtreeIfNeeded()
    return window
}

@MainActor
private func akEvidenceSweep(_ bar: AKServiceProgressBar) -> ServiceProgressSweepView? {
    bar.subviews.first { $0 is ServiceProgressSweepView } as? ServiceProgressSweepView
}

@MainActor
private func akEvidenceServiceDefaults() throws -> (UserDefaults, String) {
    let suite = "fst.tests.ak-service-motion.\(UUID().uuidString)"
    return (try #require(UserDefaults(suiteName: suite)), suite)
}

/// The shared layer stays empty under Reduce Motion while the native Settings row remains spoken.
@MainActor
@Test func akNativeServiceInfoIndeterminateBarHoldsStillUnderReduceMotion() throws {
    let phase = try akEvidenceService()
    let rows = ServiceInfoRows.make(phase)
    #expect(rows.barPercent == .some(nil))
    #expect(!ServiceProgressBar.sweeps(percent: rows.barPercent ?? nil, reduceMotion: true, sceneActive: true, still: false))
    #expect(!ServiceProgressBar.sweeps(percent: rows.barPercent ?? nil, reduceMotion: false, sceneActive: false, still: false))
    #expect(!ServiceProgressBar.sweeps(percent: rows.barPercent ?? nil, reduceMotion: false, sceneActive: true, still: true))
    let (controller, window, bar) = try akEvidenceServicePane()
    defer { window.close() }
    let native = try #require(akEvidenceElement("fst.settings.service-info.phase", in: controller.view))
    #expect(native.accessibilityRole() == .staticText)
    #expect(native.accessibilityValue() as? String == ServiceInfoText.progressIndeterminate)
    bar.updateMotion(active: true, reduceMotion: false, still: false)
    let sweep = try #require(bar.subviews.first as? ServiceProgressSweepView)
    bar.updateMotion(active: true, reduceMotion: true, still: false)
    #expect(sweep.superview == nil)
    #expect(sweep.segmentLayer.animation(forKey: ServiceProgressSweepView.animationKey) == nil)
    #expect(sweep.segmentLayer.affineTransform().tx < 0)
    controller.renderService(.failed)
    #expect(akEvidenceElement("fst.settings.service-info.progress", in: controller.view) == nil)
}

/// The mounted bar observes isolated app and system inputs without writing either global setting.
@MainActor
@Test func akNativeServiceInfoMountedBarObservesTheActualMotionPreferences() throws {
    let (defaults, suite) = try akEvidenceServiceDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let inputs = AKLayout.DisplayInputs(defaults: defaults)
    try AKLayout.$displayInputs.withValue(inputs) { try checkServiceMotion(inputs) }
}

/// Exercise native notifications through the mounted bar's default scene and motion readers.
@MainActor
private func checkServiceMotion(_ inputs: AKLayout.DisplayInputs) throws {
    let defaults = inputs.defaults
    let (controller, hosted, bar) = try akEvidenceServicePane()
    let window = try #require(hosted as? AKEvidenceServiceWindow)
    defer { window.close() }
    let native = try #require(akEvidenceElement("fst.settings.service-info.phase", in: controller.view))
    #expect(native.accessibilityRole() == .staticText && native.accessibilityValue() as? String == ServiceInfoText.progressIndeterminate)
    let sweep = try #require(akEvidenceSweep(bar))
    sweep.layoutSubtreeIfNeeded()
    #expect(sweep.segmentLayer.animation(forKey: ServiceProgressSweepView.animationKey) != nil)
    for (name, app) in [(UserDefaults.didChangeNotification, true), (NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, false)] {
        let stopped = try #require(akEvidenceSweep(bar))
        if app {
            defaults.set(true, forKey: "fst.accessibility.reduceMotion")
            NotificationCenter.default.post(name: name, object: defaults)
        } else {
            inputs.reduceMotion = true
            NSWorkspace.shared.notificationCenter.post(name: name, object: NSWorkspace.shared)
        }
        #expect(akEvidenceSweep(bar) == nil)
        #expect(stopped.segmentLayer.animation(forKey: ServiceProgressSweepView.animationKey) == nil)
        if app {
            defaults.set(false, forKey: "fst.accessibility.reduceMotion")
            NotificationCenter.default.post(name: name, object: defaults)
        } else {
            inputs.reduceMotion = false
            NSWorkspace.shared.notificationCenter.post(name: name, object: NSWorkspace.shared)
        }
        let restarted = try #require(akEvidenceSweep(bar))
        restarted.layoutSubtreeIfNeeded()
        #expect(restarted === stopped)
        #expect(restarted.segmentLayer.animation(forKey: ServiceProgressSweepView.animationKey) != nil)
    }
    inputs.active = false
    NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
    #expect(akEvidenceSweep(bar) == nil)
    inputs.active = true
    NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
    #expect(akEvidenceSweep(bar) != nil)
    window.simulatedVisible = false
    NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
    #expect(akEvidenceSweep(bar) == nil)
    window.simulatedVisible = true
    NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
    #expect(akEvidenceSweep(bar) === sweep)
    inputs.still = true
    NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: defaults)
    #expect(akEvidenceSweep(bar) == nil)
    inputs.still = false
    NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: defaults)
    #expect(akEvidenceSweep(bar) === sweep)
}

/// The real native sweep is a wall-clock phased, infinite Core Animation, not a timed label.
@MainActor
@Test func akNativeServiceInfoIndeterminateBarSweepsWithMotion() throws {
    let rows = ServiceInfoRows.make(try akEvidenceService())
    #expect(ServiceProgressBar.sweeps(percent: rows.barPercent ?? nil, reduceMotion: false, sceneActive: true, still: false))
    let (controller, window, bar) = try akEvidenceServicePane()
    defer { window.close() }
    bar.updateMotion(active: true, reduceMotion: false, still: false)
    let sweep = try #require(bar.subviews.first as? ServiceProgressSweepView)
    sweep.layoutSubtreeIfNeeded()
    let animation = try #require(sweep.segmentLayer.animation(forKey: ServiceProgressSweepView.animationKey) as? CAKeyframeAnimation)
    #expect(animation.keyPath == "transform.translation.x" && animation.repeatCount == .infinity)
    #expect(animation.duration == 1.25 && animation.keyTimes?.map(\.doubleValue) == [0, 0.5, 1])
    #expect(abs(sweep.segmentLayer.bounds.width - bar.bounds.width * 0.38) < 0.001)
    #expect(abs(sweep.segmentLayer.affineTransform().tx + bar.bounds.width * 0.418) < 0.001)
    #expect(!sweep.isAccessibilityElement())
    #expect(controller.view.window === window)
    bar.updateMotion(active: false, reduceMotion: false, still: false)
    #expect(sweep.segmentLayer.animation(forKey: ServiceProgressSweepView.animationKey) == nil)
}

/// Rehosting the actual layer re-adds the same wall-clock phase; polls do not restart it.
@MainActor
@Test func akNativeServiceInfoIndeterminateBarKeepsSweepingThroughPollsAndRehosting() throws {
    let (defaults, suite) = try akEvidenceServiceDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let inputs = AKLayout.DisplayInputs(defaults: defaults)
    try AKLayout.$displayInputs.withValue(inputs) { try checkRehostedSweep(inputs) }
}

/// Run rehosting with a visible fixture window and real production motion decisions.
@MainActor
private func checkRehostedSweep(_ inputs: AKLayout.DisplayInputs) throws {
    let (controller, hosted, bar) = try akEvidenceServicePane()
    let window = try #require(hosted as? AKEvidenceServiceWindow)
    defer { window.close() }
    let sweep = try #require(bar.subviews.first as? ServiceProgressSweepView)
    sweep.layoutSubtreeIfNeeded()
    let first = try #require(sweep.segmentLayer.animation(forKey: ServiceProgressSweepView.animationKey))
    controller.renderService(try akEvidenceService())
    controller.view.layoutSubtreeIfNeeded()
    #expect(sweep.window === window)
    #expect(sweep.segmentLayer.animation(forKey: ServiceProgressSweepView.animationKey)?.beginTime == first.beginTime)
    window.contentView = nil
    #expect(sweep.segmentLayer.animation(forKey: ServiceProgressSweepView.animationKey) == nil)
    window.contentView = controller.view
    controller.view.layoutSubtreeIfNeeded()
    #expect(akEvidenceSweep(bar) === sweep)
    let next = try #require(sweep.segmentLayer.animation(forKey: ServiceProgressSweepView.animationKey))
    try #require(first.duration == ServiceProgressSweep.period && next.duration == first.duration)
    let phaseError = (next.beginTime - first.beginTime).remainder(dividingBy: first.duration)
    #expect(abs(phaseError) < 0.01)
    let other = AKSettingsViewController(context: controller.context, pane: .general)
    window.contentView = other.view
    other.view.layoutSubtreeIfNeeded()
    #expect(sweep.window == nil && sweep.segmentLayer.animation(forKey: ServiceProgressSweepView.animationKey) == nil)
    window.contentView = controller.view
    controller.view.layoutSubtreeIfNeeded()
    #expect(akEvidenceSweep(bar) === sweep)
    let returnedBar = try #require(sweep.segmentLayer.animation(forKey: ServiceProgressSweepView.animationKey))
    #expect(returnedBar.repeatCount == .infinity && returnedBar.duration == ServiceProgressSweep.period)
    let returnedError = (returnedBar.beginTime - first.beginTime).remainder(dividingBy: first.duration)
    #expect(abs(returnedError) < 0.01)
    inputs.reduceMotion = true
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: NSWorkspace.shared)
    #expect(akEvidenceSweep(bar) == nil)
    window.contentView = nil
    window.contentView = controller.view
    controller.view.layoutSubtreeIfNeeded()
    #expect(akEvidenceSweep(bar) == nil)
    inputs.reduceMotion = false
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: NSWorkspace.shared)
    #expect(akEvidenceSweep(bar) === sweep)
    let afterPreference = try #require(sweep.segmentLayer.animation(forKey: ServiceProgressSweepView.animationKey))
    #expect(abs((afterPreference.beginTime - first.beginTime).remainder(dividingBy: first.duration)) < 0.01)
    let standalone = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 10))
    let nativeSweep = ServiceProgressSweepView(frame: standalone.bounds)
    nativeSweep.apply(color: BrandTokens.accentPurple.cgColor)
    standalone.addSubview(nativeSweep)
    window.contentView = standalone
    standalone.layoutSubtreeIfNeeded()
    let automatic = try #require(nativeSweep.segmentLayer.animation(forKey: ServiceProgressSweepView.animationKey))
    #expect(automatic.repeatCount == .infinity && automatic.duration == ServiceProgressSweep.period)
    window.contentView = nil
    #expect(nativeSweep.segmentLayer.animation(forKey: ServiceProgressSweepView.animationKey) == nil)
    window.contentView = standalone
    standalone.layoutSubtreeIfNeeded()
    let returned = try #require(nativeSweep.segmentLayer.animation(forKey: ServiceProgressSweepView.animationKey))
    #expect(returned.repeatCount == .infinity && returned.duration == ServiceProgressSweep.period)
}

/// Song Detail's scrolled native cards are ready in the same scroll update; no replayed fade.
@MainActor
@Test(arguments: [false, true])
func akNativeSongDetailCardsScrolledIntoViewAreReadyAtOnce(reduceMotion: Bool) async throws {
    let session = try await akJourneySession(player: true)
    let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
    let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil,
                            section: .songs, visibleInstruments: [.lead, .bass, .drums, .vocals])
    let page = AKSongDetailPage(song: song, context: context)
    let window = akJourneyWindow(page, size: CGSize(width: 402, height: 700))
    defer { window.close() }
    let scroll = try #require(page.activeScrollView as? AKSongScroll)
    scroll.reduceMotion = { reduceMotion }
    // Freeze the document's local clock until the first frame can be inspected, even
    // when concurrent suites keep the main actor busy longer than the fade lasts.
    scroll.document.wantsLayer = true
    let clock = try #require(scroll.document.layer)
    clock.timeOffset = clock.convertTime(CACurrentMediaTime(), from: nil)
    clock.speed = 0
    scroll.entrance.freezeClock(at: ProcessInfo.processInfo.systemUptime)
    try await akJourneyAwait {
        page.view.layoutSubtreeIfNeeded()
        return akEvidenceElement("fst.song-detail.hero-title", in: page.view) != nil
            && akEvidenceElement("fst.song-detail.band.Band_Quad", in: page.view) != nil
    }
    let band = try #require(akEvidenceElement("fst.song-detail.band.Band_Quad", in: page.view))
    let old = try #require(akEvidenceCards(band).first)
    if reduceMotion {
        #expect(old.layer?.animation(forKey: AKNativeEntrance.key) == nil)
        #expect(old.layer?.opacity == 1)
    } else if SelectedRowReveal.loadFadesPlay {
        _ = try akEvidenceFade(old)
    }
    clock.speed = 1
    clock.timeOffset = 0
    scroll.entrance.freezeClock(at: ProcessInfo.processInfo.systemUptime + 2)
    page.jumpToSection("band-Band_Quad")
    scroll.layoutSubtreeIfNeeded()
    #expect(scroll.contentView.bounds.minY > 1)
    #expect(!scroll.entrance.isOpen)
    #expect(page.quickLinks?.activeID == "band-Band_Quad")
    let heading = try #require(akEvidenceElement("fst.song-detail.band-header.Band_Quad", in: page.view))
    let frame = heading.convert(heading.bounds, to: scroll.documentView)
    #expect(scroll.contentView.documentVisibleRect.intersects(frame))
    let headingImage = try akEvidenceImage(heading)
    #expect(nativeHostedContent(headingImage).inkFraction > 0)
    let nodes = akJourneyAX(page.view)
    let headings = nodes.filter { $0.role == "AXHeading" && $0.id.hasPrefix("fst.song-detail.band-header.") }
    #expect(headings.map(\.id) == BandType.allCases.map { "fst.song-detail.band-header.\($0.rawValue)" })
    #expect(headings.allSatisfy { !$0.name.isEmpty })
    #expect(akJourneyNamedControls(nodes).isEmpty)
    let allHeadings = nodes.filter { $0.role == "AXHeading" }.map(\.id)
    #expect(allHeadings.first == "fst.song-detail.hero-title")
    let instrumentHeadings = [Instrument.lead, .bass, .drums, .vocals].map { "fst.song-detail.card-header.\($0.rawValue)" }
    let expectedHeadings = ["fst.song-detail.hero-title"] + instrumentHeadings
        + BandType.allCases.map { "fst.song-detail.band-header.\($0.rawValue)" }
    #expect(allHeadings.filter(expectedHeadings.contains) == expectedHeadings)
    for instrument in [Instrument.lead, .bass, .drums, .vocals] {
        let node = try #require(nodes.first { $0.id == "fst.song-detail.card-header.\(instrument.rawValue)" })
        #expect(node.role == "AXHeading" && node.name == instrument.label)
    }
    let duos = try #require(akEvidenceElement("fst.song-detail.band.Band_Duets", in: page.view))
    let duosCard = try #require(akEvidenceCards(duos).first)
    let duosAction = try #require(akEvidenceElement("fst.song-detail.band-row.Band_Duets.0", in: duos) as? NSButton)
    let quads = try #require(akEvidenceElement("fst.song-detail.band.Band_Quad", in: page.view))
    let quadsCard = try #require(akEvidenceCards(quads).first)
    let standardHeight = quadsCard.bounds.height
    let empty = try #require(akEvidenceElement("fst.song-detail.band-empty.Band_Quad", in: quads))
    #expect(!empty.isHidden && empty.bounds.height >= 24)
    page.jumpToSection("band-Band_Duets")
    scroll.layoutSubtreeIfNeeded()
    let actionFrame = duosAction.convert(duosAction.bounds, to: scroll.documentView)
    #expect(scroll.contentView.documentVisibleRect.intersects(actionFrame))
    #expect(duosAction.isEnabled && duosAction.bounds.height >= 44 && duosAction.bounds.width >= 44)
    #expect(akJourneyAX(page.view).contains { $0.id == "fst.song-detail.band-row.Band_Duets.0" && $0.role == "AXButton" && $0.name.hasPrefix("Rank 1, ") })
    #expect(duosAction.accessibilityPerformPress())
    #expect(duosCard.layer?.opacity == 1)
    page.jumpToSection("band-Band_Quad")
    scroll.layoutSubtreeIfNeeded()
    let field = try #require(empty.subviews.compactMap { $0 as? NSStackView }.first?.arrangedSubviews
        .compactMap { $0 as? NSTextField }.first)
    let font = try #require(field.font)
    field.font = NSFontManager.shared.convert(font, toSize: font.pointSize * 1.75)
    field.invalidateIntrinsicContentSize()
    page.view.layoutSubtreeIfNeeded()
    #expect(quadsCard.bounds.height > standardHeight + 10)
    #expect(akJourneyAX(page.view).contains { $0.name.hasPrefix("When Quads scores are submitted") && $0.role == "AXStaticText" })
    await page.refresh()
    page.view.layoutSubtreeIfNeeded()
    let refreshedBand = try #require(akEvidenceElement("fst.song-detail.band.Band_Quad", in: page.view))
    let replacement = try #require(akEvidenceCards(refreshedBand).first)
    #expect(replacement !== old)
    #expect(replacement.layer?.animation(forKey: AKNativeEntrance.key) == nil)
    #expect(replacement.layer?.opacity == 1)
    let refreshedDuos = try #require(akEvidenceElement("fst.song-detail.band.Band_Duets", in: page.view))
    let replacementDuos = try #require(akEvidenceCards(refreshedDuos).first)
    #expect(replacementDuos !== duosCard)
    #expect(replacementDuos.layer?.animation(forKey: AKNativeEntrance.key) == nil)
    #expect(replacementDuos.layer?.opacity == 1)
    #expect(akJourneyAX(page.view).contains { $0.id == "fst.song-detail.band-row.Band_Duets.0" && $0.role == "AXButton" && $0.enabled })
    let cardImage = try akEvidenceImage(replacement)
    #expect(nativeHostedContent(cardImage).inkFraction > 0)
}

/// Require the OS setting on the dedicated CI runner; never change the operator's settings.
@MainActor
private func akKeyboardNavigation() throws -> Bool {
    let enabled = NSApplication.shared.isFullKeyboardAccessEnabled
    if ProcessInfo.processInfo.environment["FST_REQUIRE_KEYBOARD_NAVIGATION"] == "1" {
        try #require(enabled, "Keyboard navigation must be enabled before starting the CI test process")
    }
    return enabled
}

/// The real toolbar's forward and reverse traversal leads to the attached Filter sheet.
@MainActor
@Test func akNativeSongsToolbarKeyboardOrder() async throws {
    let enabled = try akKeyboardNavigation()
    let owner = AKMainWindowController(model: MacAppModel(session: try await akJourneySession(), storage: nil, initial: .songs))
    let window = try #require(owner.window)
    defer { owner.close() }
    let toolbar = try #require(window.toolbar)
    try await akJourneyAwait { toolbar.items.contains { $0.itemIdentifier.rawValue == "fst.songs.filter" && $0.isEnabled } }
    let tools = toolbar.items.filter { ["fst.songs.sort", "fst.songs.filter"].contains($0.itemIdentifier.rawValue) }
    try #require(tools.map(\.label) == ["Sort", "Filter"])
    let sort = try #require(tools.first?.view as? NSButton)
    let filter = try #require(tools.last?.view as? NSButton)
    #expect(sort.nextKeyView === filter && filter.previousKeyView === sort)
    try #require(window.makeFirstResponder(sort))
    if enabled {
        try akEvidenceKey(window, sort, keyCode: 48, characters: "\t")
        try akEvidenceKey(window, filter, keyCode: 48, characters: "\u{19}")
        try akEvidenceKey(window, sort, keyCode: 48, characters: "\t")
        try akEvidenceKey(window, filter, keyCode: 49, characters: " ")
        let sheet = try #require(window.attachedSheet)
        defer { if window.attachedSheet === sheet { window.endSheet(sheet) } }
        #expect(sheet.contentViewController is AKSongsFilterController)
        let content = try #require(sheet.contentView)
        #expect(akEvidenceElement("fst.songs.filter.year", in: content) != nil)
    } else {
        #expect(sort.accessibilityLabel() == "Sort" && filter.accessibilityLabel() == "Filter")
    }
}

/// Tab/Shift-Tab and Space operate real native Songs Filter disclosures and checkboxes.
@MainActor
@Test func akNativeSongsFilterByKeyboardAlone() async throws {
    let enabled = try akKeyboardNavigation()
    let songs = try JSONDecoder().decode([Song].self, from: Data("""
    [{"songId":"older","title":"First","artist":"Artist","year":1994,"durationSeconds":180},
     {"songId":"newer","title":"Second","artist":"Artist","year":2024,"durationSeconds":180}]
    """.utf8))
    let suite = "fst.tests.keyboard.\(UUID())"
    let storage = try #require(UserDefaults(suiteName: suite))
    defer { storage.removePersistentDomain(forName: suite) }
    var general = SongGeneralFilter()
    let filter = AKSongsFilterController(general: general, player: SongPlayerScoreFilter(), instrument: nil,
        visible: [], songs: songs, showShop: true, shopAvailable: true, selectedPlayer: false,
        scoreAvailable: false, invalid: false, seasons: []) { value, _, _ in
            general = value
            PagePreferenceStore(defaults: storage).set(PagePreferences.songsGeneralFilter, try value.encoded())
        }
    let owner = AKMainWindowController(model: MacAppModel(
        session: FestivalSession(factory: { throw FestivalAPIError.invalidResource }), storage: nil
    ))
    defer { owner.close() }
    let parent = try #require(owner.window)
    owner.presentSheet(filter)
    let window = try #require(parent.attachedSheet)
    defer { if parent.attachedSheet === window { parent.endSheet(window) } }
    filter.view.layoutSubtreeIfNeeded()
    func button(_ key: String) throws -> NSButton {
        try #require(akEvidenceElement("fst.songs.filter.\(key)", in: filter.view) as? NSButton, "\(key) missing")
    }
    func press(_ id: String) throws {
        try akEvidenceKey(window, button(id), keyCode: 49, characters: " ")
        filter.view.layoutSubtreeIfNeeded()
    }
    func tab(_ from: String, _ to: String, reverse: Bool = false) throws {
        try akEvidenceKey(window, button(from), keyCode: 48, characters: reverse ? "\u{19}" : "\t")
        let destination = try button(to)
        try #require(window.firstResponder === destination, "Expected \(to) after \(from), got \(String(describing: window.firstResponder))")
    }
    func checkLoop(_ keys: [String]) throws {
        for (from, to) in zip(keys, keys.dropFirst() + keys.prefix(1)) {
            let first = try button(from), next = try button(to)
            #expect(first.nextKeyView === next && next.previousKeyView === first, "\(from) ↔ \(to)")
            #expect(first.accessibilityLabel()?.isEmpty == false && first.bounds.height >= 20)
        }
    }
    let collapsed = ["year", "duration", "shop", "double-bass", "reset", "done"]
    let year = try button("year")
    #expect(year.bezelStyle == .disclosure && year.state == .off)
    #expect(year.accessibilityLabel() == "Year")
    try #require(window.makeFirstResponder(year))
    try checkLoop(collapsed)
    if enabled {
        for (from, to) in zip(collapsed, collapsed.dropFirst()) { try tab(from, to) }
        for (from, to) in zip(collapsed, collapsed.dropFirst()).reversed() { try tab(to, from, reverse: true) }
    }
    try press("year")
    try await akJourneyAwait { year.nextKeyView?.accessibilityIdentifier() == "fst.songs.filter.year.all" }
    let expanded = ["year", "year.all", "year.none", "year.1990", "year.2020"] + collapsed.dropFirst()
    try checkLoop(Array(expanded))
    #expect(try button("year").state == .on)
    // Without system Keyboard Navigation the native loop intentionally skips buttons.
    guard enabled else { return }
    try tab("year", "year.all")
    try tab("year.all", "year.none")
    try press("year.none")
    #expect(general.excludedDecades == [1990, 2020])
    try tab("year.none", "year.all", reverse: true)
    try press("year.all")
    #expect(general.excludedDecades.isEmpty)
    try tab("year.all", "year.none")
    try tab("year.none", "year.1990")
    try press("year.1990")
    #expect(general.excludedDecades == [1990])
    #expect(try button("year.2020").state == .on)
    let remaining = ["year.1990", "year.2020", "duration", "shop", "double-bass", "reset"]
    for (from, to) in zip(remaining, remaining.dropFirst()) { try tab(from, to) }
    try press("reset")
    #expect(try button("year").state == .on)
    #expect(try button("year.1990").state == .on)
    let saved = try #require(storage.data(forKey: SongGeneralFilter.storageKey))
    #expect(try SongGeneralFilter.decodeSaved(saved) == SongGeneralFilter())
    try tab("reset", "done")
    try press("done")
    #expect(parent.attachedSheet == nil)
}

/// The native sheet closes through its actual parent for both Space on Done and Escape.
@MainActor
@Test func akNativeSongsFilterCloseByKeyboard() throws {
    let enabled = try akKeyboardNavigation()
    for escape in [false, true] {
        let owner = AKMainWindowController(model: MacAppModel(
            session: FestivalSession(factory: { throw FestivalAPIError.invalidResource }), storage: nil
        ))
        let parent = try #require(owner.window)
        defer { owner.close() }
        let filter = AKSongsFilterController(general: SongGeneralFilter(), player: SongPlayerScoreFilter(),
            instrument: nil, visible: [], songs: [], showShop: true, shopAvailable: true,
            selectedPlayer: false, scoreAvailable: false, invalid: false, seasons: []) { _, _, _ in }
        owner.presentSheet(filter)
        let sheet = try #require(parent.attachedSheet)
        defer { if parent.attachedSheet === sheet { parent.endSheet(sheet) } }
        let year = try #require(akEvidenceElement("fst.songs.filter.year", in: filter.view) as? NSButton)
        let done = try #require(akEvidenceElement("fst.songs.filter.done", in: filter.view) as? NSButton)
        if escape {
            try #require(sheet.makeFirstResponder(year))
            try akEvidenceKey(sheet, year, keyCode: 53, characters: "\u{1b}")
        } else {
            if enabled {
                try #require(sheet.makeFirstResponder(year))
                try akEvidenceKey(sheet, year, keyCode: 48, characters: "\u{19}")
            } else {
                try #require(sheet.makeFirstResponder(done))
            }
            try akEvidenceKey(sheet, done, keyCode: 49, characters: " ")
        }
        #expect(parent.attachedSheet == nil)
    }
}
#endif
