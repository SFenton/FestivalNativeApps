#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import Foundation
import Testing
@testable import FestivalUI

// MARK: - Shared native states and cards

@MainActor
private func akSharedClosureFind(_ root: NSView, _ id: String) -> NSView? {
    if root.accessibilityIdentifier() == id { return root }
    return root.subviews.lazy.compactMap { akSharedClosureFind($0, id) }.first
}

@MainActor
private func akSharedClosureHost(_ root: NSView, size: CGSize = CGSize(width: 500, height: 320)) -> NSWindow {
    let controller = NSViewController()
    controller.view = NSView(frame: CGRect(origin: .zero, size: size))
    AKLayout.pin(root, in: controller.view)
    return akJourneyWindow(controller, size: size)
}

@MainActor
private func akSharedClosureColor(_ image: CGImage, _ x: Int, _ y: Int) throws -> NSColor {
    try #require(NSBitmapImageRep(cgImage: image).colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
}

@MainActor
private func akSharedClosurePoint(_ view: NSView, x: CGFloat, y: CGFloat, in root: NSView) -> NSPoint {
    view.convert(NSPoint(x: x, y: y), to: root)
}

@MainActor
private func akSharedClosureSceneColor(_ image: CGImage, root: NSView, point: NSPoint) throws -> NSColor {
    let x = Int(point.x * CGFloat(image.width) / root.bounds.width)
    let y = Int((root.bounds.height - point.y) * CGFloat(image.height) / root.bounds.height)
    return try akSharedClosureColor(image, x, y)
}

@MainActor
private func akSharedClosureDistance(_ a: NSColor, _ b: NSColor) -> CGFloat {
    max(abs(a.redComponent - b.redComponent), abs(a.greenComponent - b.greenComponent), abs(a.blueComponent - b.blueComponent))
}

@MainActor
private func akSharedClosureTable(_ identifier: String, width: CGFloat) -> (AKRankingTable, NSScrollView, NSWindow) {
    let table = AKRankingTable(identifier: identifier, title: "Material rankings", reduceMotion: { true })
    let scroll = NSScrollView()
    scroll.drawsBackground = false
    scroll.documentView = table
    table.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
    let window = akSharedClosureHost(scroll, size: CGSize(width: width, height: 320))
    return (table, scroll, window)
}

@MainActor
private func akSharedClosureSettings(_ defaults: UserDefaults) -> (AKSettingsViewController, NSWindow) {
    let session = FestivalSession(factory: { throw URLError(.unsupportedURL) }, selectionStorage: defaults)
    let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil,
                            section: .settings, surface: .settingsWindow)
    let settings = AKSettingsViewController(context: context, pane: .general, topic: .accessibility, preferences: defaults)
    return (settings, akJourneyWindow(settings, size: CGSize(width: 500, height: 500)))
}

@MainActor
private func akSharedClosureSetPreference(_ id: String, _ key: String, in root: NSView, defaults: UserDefaults,
                                          enabled: Bool) async throws {
    let toggle = try #require(AKSettingsControls.find(id, in: root) as? AKSettingsToggle)
    let value = try #require(toggle.accessibilityValue() as? NSNumber)
    #expect(value.boolValue != enabled)
    #expect(toggle.accessibilityPerformPress())
    try await akJourneyAwait { defaults.bool(forKey: key) == enabled }
    let updated = try #require(toggle.accessibilityValue() as? NSNumber)
    #expect(updated.boolValue == enabled)
}

@MainActor
@Suite(.serialized)
struct AKSharedClosureTests {
    @Test func emptyReadsOnceAndFailureKeepsItsHeadingMessageAndRetry() throws {
        let empty = AKStateView(.empty("No Results", "Try a different search."))
        let emptyWindow = akSharedClosureHost(empty)
        defer { emptyWindow.close() }
        let nodes = akJourneyAX(empty).filter(\.isElement)
        #expect(nodes.count == 1)
        #expect(nodes.first?.role == "AXStaticText")
        #expect(nodes.first?.name == "No Results. Try a different search.")
        #expect(!nodes.contains { $0.role == "AXButton" })
        empty.setAccessibilityElement(false)
        let children = akJourneyAX(empty).filter(\.isElement)
        #expect(children.count == 1 && children.first?.name == "No Results. Try a different search.")

        var retried = false
        let failure = AKStateView(.failed(.other(message: "Fixture failure"), "Unavailable")) { retried = true }
        let failureWindow = akSharedClosureHost(failure)
        defer { failureWindow.close() }
        let order = akJourneyAX(failure).filter(\.isElement)
        #expect(order.map(\.role) == ["AXHeading", "AXStaticText", "AXButton"])
        #expect(order.map(\.name) == ["Unavailable", "Fixture failure", "Retry"])
        let retry = try #require(akSharedClosureFind(failure, "fst.status.retry") as? NSButton)
        #expect(retry.bounds.height >= 28 && retry.bounds.width >= 28)
        try akJourneyPress(retry)
        #expect(retried)
    }

    @Test func mountedOrdinaryFullPageFailureAnnouncesOnceWithHeadingAndMessage() async throws {
        var spoken: [String] = []
        var attempts = 0
        let state = AKStateView(.failed(.offline, "Unavailable")) { attempts += 1 }
        state.announcement = { spoken.append($0) }
        let window = akSharedClosureHost(state)
        defer { window.close() }
        #expect(spoken == ["You're offline. Check your connection and try again."])
        #expect(akJourneyAX(state).filter(\.isElement).map(\.name) == [
            "You're offline", "Check your connection and try again.", "Retry",
        ])
        state.removeFromSuperview()
        let host = try #require(window.contentView)
        AKLayout.pin(state, in: host)
        await Task.yield()
        #expect(spoken == ["You're offline. Check your connection and try again."])
        let retry = try #require(akSharedClosureFind(state, "fst.status.retry") as? NSButton)
        try akJourneyPress(retry)
        #expect(attempts == 1)
        #expect(spoken.count == 1)

        let withoutRetry = AKStateView(.failed(.unavailable(retryAfter: 2), "Rankings unavailable"))
        withoutRetry.announcement = { spoken.append($0) }
        let secondWindow = akSharedClosureHost(withoutRetry)
        defer { secondWindow.close() }
        #expect(spoken.last == "Rankings unavailable. The service is temporarily unavailable. Try again in 2 seconds.")
        #expect(akJourneyAX(withoutRetry).filter(\.isElement).map(\.role) == ["AXHeading", "AXStaticText"])
        #expect(spoken.count == 2)
    }

    @Test func mountedInlineOrdinaryFailureStaysSilentWithReadableParts() async throws {
        var spoken: [String] = []
        let state = AKStateView(.failed(.other(message: "Fixture failure"), "Unavailable")) {}
        state.announcement = { spoken.append($0) }
        let card = AKCardView()
        AKLayout.pin(state, in: card)
        let window = akSharedClosureHost(card)
        defer { window.close() }
        await Task.yield()
        #expect(spoken.isEmpty)
        #expect(akJourneyAX(state).filter(\.isElement).map(\.name) == ["Unavailable", "Fixture failure", "Retry"])

        let sectionState = AKStateView(.failed(.offline, "Unavailable")) {}
        sectionState.announcement = { spoken.append($0) }
        let section = NSStackView(views: [NSTextField(labelWithString: "A section"), sectionState])
        section.orientation = .vertical
        section.setAccessibilityIdentifier("fst.shared.closure.section")
        section.setAccessibilityRole(.group)
        let sectionWindow = akSharedClosureHost(section)
        defer { sectionWindow.close() }
        await Task.yield()
        #expect(spoken.isEmpty)
    }

    @Test func constrainedFailureScrollsWithoutClippingItsHeadingMessageOrRetry() throws {
        let message = Array(repeating: "A fixture failure that needs room to wrap and remain readable.", count: 8).joined(separator: " ")
        let state = AKStateView(.failed(.other(message: message), "A long fixture heading that also needs room")) {}
        let window = akSharedClosureHost(state, size: CGSize(width: 260, height: 110))
        defer { window.close() }
        state.layoutSubtreeIfNeeded()
        let scroll = try #require(state.subviews.first { $0 is NSScrollView } as? NSScrollView)
        let title = try #require(akSharedClosureFind(state, "fst.status.title") as? NSTextField)
        let retry = try #require(akSharedClosureFind(state, "fst.status.retry") as? NSButton)
        #expect(!scroll.isHidden && !scroll.hasHorizontalScroller)
        #expect(title.maximumNumberOfLines == 0)
        let nodes = akJourneyAX(state).filter { $0.isElement && [title.stringValue, message, "Retry"].contains($0.name) }
        #expect(nodes.map(\.role) == ["AXHeading", "AXStaticText", "AXButton"])
        #expect(nodes.map(\.name) == [title.stringValue, message, "Retry"])
        let document = try #require(scroll.documentView)
        #expect(document.frame.height > scroll.contentView.bounds.height)
        #expect(title.convert(title.bounds, to: scroll.contentView).minY >= 0)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: document.frame.height - scroll.contentView.bounds.height))
        scroll.reflectScrolledClipView(scroll.contentView)
        #expect(retry.convert(retry.bounds, to: scroll.contentView).maxY <= scroll.contentView.bounds.maxY + 1)
        #expect(retry.bounds.height >= 28 && retry.bounds.width >= 28)
        let expanded = NSSize(width: 260, height: 540)
        window.contentViewController?.preferredContentSize = expanded
        window.setContentSize(expanded)
        window.contentView?.setFrameSize(expanded)
        window.contentView?.layoutSubtreeIfNeeded()
        state.layoutSubtreeIfNeeded()
        #expect(state.bounds.height > state.intrinsicContentSize.height)
        #expect(scroll.isHidden, "host \(state.bounds), document \(document.frame), ideal \(state.intrinsicContentSize)")
        #expect(akJourneyAX(state).filter { $0.isElement && [title.stringValue, message, "Retry"].contains($0.name) }
            .map(\.role) == ["AXHeading", "AXStaticText", "AXButton"])
    }

    @Test func mountedFreezeCountsDownAndRetriesButGenericOutageWaitsForRetry() async throws {
        let clock = ManualTestClock()
        let scope = "fst.shared.closure.freeze.\(UUID().uuidString)"
        var attempts = 0
        let freeze = AKStateView(.failed(.scrapeInProgress(retryAfter: 2), "Unavailable")) { attempts += 1 }
        freeze.clock = clock
        freeze.setAccessibilityIdentifier(scope)
        let freezeWindow = akSharedClosureHost(freeze)
        defer { freezeWindow.close() }
        let countdown = try #require(akSharedClosureFind(freeze, "fst.service-status.countdown") as? NSTextField)
        try await akJourneyAwait { !countdown.isHidden && countdown.stringValue == "Trying again in 0:02" }
        #expect(akJourneyAX(freeze).filter(\.isElement).map(\.name) == [
            "Scores are updating", "New scores are being published. This page will try again automatically.",
            "Trying again automatically in 2 seconds", "Retry",
        ])
        _ = await clock.sleepers(atLeast: 1)
        clock.advance(by: .seconds(1))
        try await akJourneyAwait { countdown.stringValue == "Trying again in 0:01" }
        #expect(attempts == 0)
        _ = await clock.sleepers(atLeast: 1)
        clock.advance(by: .seconds(1))
        try await akJourneyAwait { attempts == 1 }
        #expect(attempts == 1)

        let genericClock = ManualTestClock()
        let generic = AKStateView(.failed(.unavailable(retryAfter: 2), "Unavailable")) { attempts += 1 }
        generic.clock = genericClock
        let genericWindow = akSharedClosureHost(generic)
        defer { genericWindow.close() }
        genericClock.advance(by: .seconds(20))
        #expect(genericClock.pendingDeadlines.isEmpty)
        #expect(attempts == 1)
        let genericCountdown = try #require(akSharedClosureFind(generic, "fst.service-status.countdown") as? NSTextField)
        #expect(genericCountdown.isHidden)
        let retry = try #require(akSharedClosureFind(generic, "fst.status.retry") as? NSButton)
        try akJourneyPress(retry)
        #expect(attempts == 2)
    }

    @Test func manualRetryCancelsTheMountedCountdown() async throws {
        let clock = ManualTestClock()
        var attempts = 0
        let state = AKStateView(.failed(.scrapeInProgress(retryAfter: 2), "Unavailable")) { attempts += 1 }
        state.clock = clock
        state.setAccessibilityIdentifier("fst.shared.closure.manual.\(UUID().uuidString)")
        let window = akSharedClosureHost(state)
        defer { window.close() }
        let countdown = try #require(akSharedClosureFind(state, "fst.service-status.countdown") as? NSTextField)
        try await akJourneyAwait { !countdown.isHidden }
        _ = await clock.sleepers(atLeast: 1)
        let retry = try #require(akSharedClosureFind(state, "fst.status.retry") as? NSButton)
        try akJourneyPress(retry)
        #expect(attempts == 1)
        try await akJourneyAwait { clock.pendingDeadlines.isEmpty }
        clock.advance(by: .seconds(20))
        #expect(attempts == 1)
    }

    @Test func concurrentFullAndInlineFreezeRetriesShareOneClockButGenericOutageWaits() async throws {
        let clock = ManualTestClock()
        let scope = "fst.shared.closure.concurrent.\(UUID().uuidString)"
        var fullAttempts = 0, inlineAttempts = 0, genericAttempts = 0
        let full = AKStateView(.failed(.scrapeInProgress(retryAfter: 1), "Rankings unavailable")) { fullAttempts += 1 }
        full.clock = clock
        full.setAccessibilityIdentifier(scope)
        let fullWindow = akSharedClosureHost(full)
        defer { fullWindow.close() }
        let generic = AKStateView(.failed(.unavailable(retryAfter: 1), "Rankings unavailable")) { genericAttempts += 1 }
        generic.clock = clock
        let genericWindow = akSharedClosureHost(generic)
        defer { genericWindow.close() }
        let inline = AKStateView(.failed(.scrapeInProgress(retryAfter: 1), "Rankings unavailable")) { inlineAttempts += 1 }
        inline.clock = clock
        inline.setAccessibilityIdentifier("\(scope).inline")
        let card = AKCardView()
        AKLayout.pin(inline, in: card)
        let inlineWindow = akSharedClosureHost(card, size: CGSize(width: 390, height: 160))
        defer { inlineWindow.close() }
        let fullCountdown = try #require(akSharedClosureFind(full, "fst.service-status.countdown") as? NSTextField)
        let inlineCountdown = try #require(akSharedClosureFind(inline, "fst.service-status.countdown") as? NSTextField)
        let genericCountdown = try #require(akSharedClosureFind(generic, "fst.service-status.countdown") as? NSTextField)
        try await akJourneyAwait { !fullCountdown.isHidden && !inlineCountdown.isHidden && clock.pendingDeadlines.count == 2 }
        #expect(clock.pendingDeadlines == [ManualTestClock.Instant(offset: .seconds(1)),
                                           ManualTestClock.Instant(offset: .seconds(1))])
        #expect(fullCountdown.stringValue == "Trying again in 0:01" && inlineCountdown.stringValue == "Trying again in 0:01")
        #expect(genericCountdown.isHidden && fullAttempts == 0 && inlineAttempts == 0 && genericAttempts == 0)
        let fullImage = try nativeHostedImage(full), genericImage = try nativeHostedImage(generic)
        #expect(fullImage != genericImage)
        clock.advance(by: .seconds(1))
        try await akJourneyAwait { fullAttempts == 1 && inlineAttempts == 1 && clock.pendingDeadlines.isEmpty }
        #expect(genericAttempts == 0 && genericCountdown.isHidden)
        let retry = try #require(akSharedClosureFind(generic, "fst.status.retry") as? NSButton)
        try akJourneyPress(retry)
        #expect(genericAttempts == 1 && fullAttempts == 1 && inlineAttempts == 1)
    }

    @Test func liveCardFallbackPreservesControlsAndItsOuterRim() async throws {
        let row = AKSongViews.button("Song row", id: "fst.shared.closure.row") {}
        let action = AKViewAllButton("View All", identifier: "fst.shared.closure.action", name: "View All songs") {}
        let card = AKCardView.grouped([row, AKSongViews.button("Second row", id: "fst.shared.closure.second") {}], action: action)
        var settings = (systemTransparency: false, systemContrast: false, lessTransparency: false, moreContrast: false)
        card.surfaceSettings = { settings }
        let window = akSharedClosureHost(card, size: CGSize(width: 400, height: 240))
        defer { window.close() }
        let initial = akJourneyAX(card).filter(\.isElement)
        let rowFrame = row.frame
        let actionFrame = action.frame
        let translucent = try nativeHostedImage(card)
        let inside = try akSharedClosureColor(translucent, translucent.width / 2, translucent.height / 2)
        #expect(inside.alphaComponent < 0.99)

        settings.systemTransparency = true
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        try await akJourneyAwait { card.usesOpaqueFill }
        let opaque = try nativeHostedImage(card)
        let opaqueInside = try akSharedClosureColor(opaque, opaque.width / 2, opaque.height / 2)
        #expect(opaqueInside.alphaComponent > 0.99)
        #expect(row.frame == rowFrame)
        #expect(action.frame == actionFrame)
        #expect(akJourneyAX(card).filter(\.isElement) == initial)
        #expect(row.accessibilityPerformPress())
        #expect(action.accessibilityPerformPress())

        settings = (false, true, false, false)
        card.refreshSurface()
        let contrast = try nativeHostedImage(card)
        #expect(try akSharedClosureColor(contrast, contrast.width / 2, contrast.height / 2).alphaComponent < 0.99)
        settings = (false, false, true, false)
        card.refreshSurface()
        let inApp = try nativeHostedImage(card)
        #expect(try akSharedClosureColor(inApp, inApp.width / 2, inApp.height / 2).alphaComponent > 0.99)
        #expect(row.frame == rowFrame)
        #expect(action.frame == actionFrame)
        #expect(akJourneyAX(card).filter(\.isElement) == initial)
        #expect(row.accessibilityPerformPress())
        #expect(action.accessibilityPerformPress())
        settings = (false, false, false, true)
        card.refreshSurface()
        let more = try nativeHostedImage(card)
        #expect(try akSharedClosureColor(more, more.width / 2, more.height / 2).alphaComponent > 0.99)
        #expect(row.frame == rowFrame)
        #expect(action.frame == actionFrame)
        #expect(akJourneyAX(card).filter(\.isElement) == initial)
        #expect(row.accessibilityPerformPress())
        #expect(action.accessibilityPerformPress())

        let plain = AKCardView()
        plain.surfaceSettings = { (false, false, false, false) }
        let plainWindow = akSharedClosureHost(plain, size: CGSize(width: 240, height: 140))
        defer { plainWindow.close() }
        let image = try nativeHostedImage(plain)
        let rim = try akSharedClosureColor(image, 2, image.height / 2)
        let interior = try akSharedClosureColor(image, 20, image.height / 2)
        #expect(abs(rim.redComponent - interior.redComponent) > 0.01)

        let grouped = AKCardView.grouped((0..<3).map { _ in
            let row = NSView()
            row.heightAnchor.constraint(equalToConstant: 48).isActive = true
            return row
        }, action: nil)
        grouped.surfaceSettings = { (false, false, false, false) }
        let groupedWindow = akSharedClosureHost(grouped, size: CGSize(width: 240, height: 144))
        defer { groupedWindow.close() }
        let groupedImage = try nativeHostedImage(grouped)
        let boundary = try akSharedClosureColor(groupedImage, 20, groupedImage.height / 3)
        let unseparated = try akSharedClosureColor(groupedImage, 20, groupedImage.height / 3 + 8)
        #expect(abs(boundary.redComponent - unseparated.redComponent) < 0.02)
        #expect(abs(boundary.greenComponent - unseparated.greenComponent) < 0.02)
        #expect(abs(boundary.blueComponent - unseparated.blueComponent) < 0.02)
    }

    @Test func nativePreferenceReadersKeepIsolatedAppAndSystemInputsSeparate() throws {
        let suite = "fst.tests.ak-shared-readers.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let standard = UserDefaults.standard
        let workspace = NSWorkspace.shared
        let live = AKLayout.cardSurface
        #expect(live.systemTransparency == workspace.accessibilityDisplayShouldReduceTransparency)
        #expect(live.systemContrast == workspace.accessibilityDisplayShouldIncreaseContrast)
        #expect(live.lessTransparency == standard.bool(forKey: "fst.accessibility.lessTransparency"))
        #expect(live.moreContrast == standard.bool(forKey: "fst.accessibility.moreContrast"))
        #expect(AKLayout.reduceMotion == (workspace.accessibilityDisplayShouldReduceMotion
            || standard.bool(forKey: "fst.accessibility.reduceMotion")))
        for system in [false, true] {
            for app in [false, true] {
                defaults.set(app, forKey: "fst.accessibility.reduceMotion")
                defaults.set(app, forKey: "fst.accessibility.lessTransparency")
                defaults.set(!app, forKey: "fst.accessibility.moreContrast")
                #expect(AKLayout.reduceMotion(defaults: defaults, system: system) == (system || app))
                let surface = AKLayout.cardSurface(defaults: defaults, systemTransparency: system, systemContrast: !system)
                #expect(surface.systemTransparency == system && surface.systemContrast == !system)
                #expect(surface.lessTransparency == app && surface.moreContrast == !app)
            }
        }
    }

    @Test(arguments: ["fst.accessibility.lessTransparency", "fst.accessibility.moreContrast"])
    func mountedCardsSectionsCapsulesAndRankingRowsFollowIsolatedSettings(key: String) async throws {
        let suite = "fst.tests.ak-shared-surfaces.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: "fst.accessibility.lessTransparency")
        defaults.set(false, forKey: "fst.accessibility.moreContrast")
        let inputs = AKLayout.DisplayInputs(defaults: defaults)
        try await AKLayout.$displayInputs.withValue(inputs) {
            try await checkMountedSurfaces(inputs, key: key)
        }
    }

    /// Exercise the real Settings toggles and default surface bindings in one preference domain.
    private func checkMountedSurfaces(_ inputs: AKLayout.DisplayInputs, key: String) async throws {
        let defaults = inputs.defaults
        let (settings, settingsWindow) = akSharedClosureSettings(defaults)
        defer { settingsWindow.close() }
        let id = key == "fst.accessibility.lessTransparency" ? "fst.settings.less-transparency" : "fst.settings.more-contrast"
        var sectionPresses = 0, cardPresses = 0, ordinaryPresses = 0, selectedPresses = 0
        let section = AKSettingsControls.section("Fixture section", rows: [
            AKSongViews.button("Fixture action", id: "fst.shared.closure.preference-action") { sectionPresses += 1 },
        ])
        let sectionWindow = akSharedClosureHost(section)
        defer { sectionWindow.close() }
        let sectionCard = try #require(section.subviews.first { $0 is AKCardView } as? AKCardView)
        let sectionAction = try #require(akSharedClosureFind(section, "fst.shared.closure.preference-action"))
        let pager = AKRankingsPager()
        pager.show(RankingsPagerState(page: 2, totalPages: 3))
        let pagerWindow = akSharedClosureHost(pager, size: CGSize(width: 500, height: 56))
        defer { pagerWindow.close() }
        let pagerIDs = ["first", "previous", "info", "next", "last"].map { "fst.rankings.page-\($0)" }
        let controls = try pagerIDs.map { try #require(akSharedClosureFind(pager, $0)) }
        let capsules = try controls.map { try #require($0.superview as? AKCardView) }
        let card = AKCardView.grouped([AKSongViews.button("Fixture row", id: "fst.shared.closure.preference-row") { cardPresses += 1 }], action: nil)
        let cardWindow = akSharedClosureHost(card)
        defer { cardWindow.close() }
        let cardRow = try #require(akSharedClosureFind(card, "fst.shared.closure.preference-row"))
        let (table, _, tableWindow) = akSharedClosureTable("fst.full-rankings.rows", width: 520)
        defer { tableWindow.close() }
        table.setRows((0..<4).map { index in
            AKRankingRow(id: "preference-\(index)", rank: index + 1, name: "Preference \(index)",
                         songs: nil, value: "120,000", detail: nil, selected: index == 1) {
                if index == 0 { ordinaryPresses += 1 }
                if index == 1 { selectedPresses += 1 }
            }
        })
        let ordinary = try #require(table.view(atColumn: 0, row: 0, makeIfNecessary: true))
        let selected = try #require(table.view(atColumn: 0, row: 1, makeIfNecessary: true))
        try await akJourneyAwait { akBoardRowReady(table, 0) && akBoardRowReady(table, 1) }
        let surfaces = [sectionCard, card] + capsules
        let nodes = akJourneyAX(section).filter(\.isElement)
        let cardNodes = akJourneyAX(card).filter(\.isElement)
        let pagerNodes = akJourneyAX(pager, includeSubviews: false).filter(\.isElement)
        let rows = akJourneyAX(table).filter(\.isElement)
        let sectionFrame = sectionAction.convert(sectionAction.bounds, to: section)
        let cardFrame = cardRow.convert(cardRow.bounds, to: card)
        let pagerFrames = controls.map { $0.convert($0.bounds, to: pager) }
        let rowFrames = [ordinary, selected].map { $0.convert($0.bounds, to: table) }
        #expect(surfaces.allSatisfy { !$0.usesOpaqueFill })
        let initialRow = try nativeHostedImage(ordinary)
        #expect(try akSharedClosureColor(initialRow, 6, initialRow.height / 2).alphaComponent < 0.99)
        try await akSharedClosureSetPreference(id, key, in: settings.view, defaults: defaults, enabled: true)
        try await akJourneyAwait { surfaces.allSatisfy(\.usesOpaqueFill) }
        for surface in surfaces {
            let image = try nativeHostedImage(surface)
            let color = try akSharedClosureColor(image, 6, image.height / 2)
            #expect(color.alphaComponent > 0.99 && max(color.redComponent, color.greenComponent, color.blueComponent) < 0.2)
        }
        let rowImage = try nativeHostedImage(ordinary)
        let selectedImage = try nativeHostedImage(selected)
        let ordinaryColor = try akSharedClosureColor(rowImage, 6, rowImage.height / 2)
        let selectedColor = try akSharedClosureColor(selectedImage, 6, selectedImage.height / 2)
        #expect(ordinaryColor.alphaComponent > 0.99 && selectedColor.alphaComponent > 0.99)
        #expect(selectedColor.blueComponent - selectedColor.greenComponent > ordinaryColor.blueComponent - ordinaryColor.greenComponent + 0.08)
        #expect(akJourneyAX(section).filter(\.isElement) == nodes)
        #expect(akJourneyAX(card).filter(\.isElement) == cardNodes)
        #expect(akJourneyAX(pager, includeSubviews: false).filter(\.isElement) == pagerNodes)
        #expect(akJourneyAX(table).filter(\.isElement) == rows)
        #expect(sectionAction.convert(sectionAction.bounds, to: section) == sectionFrame)
        #expect(cardRow.convert(cardRow.bounds, to: card) == cardFrame)
        #expect(controls.map { $0.convert($0.bounds, to: pager) } == pagerFrames)
        #expect([ordinary, selected].map { $0.convert($0.bounds, to: table) } == rowFrames)
        #expect(sectionAction.accessibilityPerformPress())
        #expect(cardRow.accessibilityPerformPress())
        #expect(ordinary.accessibilityPerformPress())
        #expect(selected.accessibilityPerformPress())
        #expect(sectionPresses == 1 && cardPresses == 1 && ordinaryPresses == 1 && selectedPresses == 1)
        try await akSharedClosureSetPreference(id, key, in: settings.view, defaults: defaults, enabled: false)
        try await akJourneyAwait { surfaces.allSatisfy { !$0.usesOpaqueFill } }
        let clearedRow = try nativeHostedImage(ordinary)
        #expect(try akSharedClosureColor(clearedRow, 6, clearedRow.height / 2).alphaComponent < 0.99)
        inputs.increaseContrast = true
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: NSWorkspace.shared)
        try await akJourneyAwait { surfaces.allSatisfy { !$0.usesOpaqueFill } }
        let contrastedRow = try nativeHostedImage(ordinary)
        #expect(try akSharedClosureColor(contrastedRow, 6, contrastedRow.height / 2).alphaComponent < 0.99)
        inputs.reduceTransparency = true
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: NSWorkspace.shared)
        try await akJourneyAwait { surfaces.allSatisfy(\.usesOpaqueFill) }
        let systemRow = try nativeHostedImage(ordinary)
        #expect(try akSharedClosureColor(systemRow, 6, systemRow.height / 2).alphaComponent > 0.99)
    }

    @Test func pagerCardsPreserveContrastAndActionOrderAcrossLiveAppearanceChanges() throws {
        let pager = AKRankingsPager()
        pager.show(RankingsPagerState(page: 2, totalPages: 3))
        let window = akSharedClosureHost(pager, size: CGSize(width: 500, height: 56))
        defer { window.close() }
        let ids = ["first", "previous", "info", "next", "last"].map { "fst.rankings.page-\($0)" }
        let controls = try ids.map { try #require(akSharedClosureFind(pager, $0)) }
        let cards = try controls.map { try #require($0.superview as? AKCardView) }
        let frames = controls.map { $0.convert($0.bounds, to: pager) }
        let nodes = akJourneyAX(pager, includeSubviews: false).filter { ids.contains($0.id) }
        #expect(nodes.map(\.id) == ids && nodes.allSatisfy(\.isElement))
        for mode in [(false, false, false, false), (true, false, false, false),
                     (false, false, true, false), (false, false, false, true)] {
            for card in cards {
                card.surfaceSettings = { mode }
                let image = try nativeHostedImage(card)
                let background = try akSharedClosureColor(image, image.width / 2, image.height / 6)
                if mode.0 || mode.2 || mode.3 {
                    #expect(background.alphaComponent > 0.99)
                    #expect(max(background.redComponent, background.greenComponent, background.blueComponent) < 0.2)
                } else {
                    #expect(background.alphaComponent < 0.99)
                }
            }
            #expect(controls.map { $0.convert($0.bounds, to: pager) } == frames)
            #expect(akJourneyAX(pager, includeSubviews: false).filter { ids.contains($0.id) } == nodes)
            guard mode.0 || mode.2 || mode.3 else { continue }
            let ratios = try cards.map { try pagerContrast($0) }
            for (index, ratio) in ratios.enumerated() {
                #expect(ratio >= (index == 2 ? 4.5 : 3))
            }
            pager.request(1)
            for index in 0...1 {
                let dim = try pagerContrast(cards[index])
                #expect(dim >= 1.3 && dim * 1.5 <= ratios[index])
            }
            pager.request(2)
        }
    }

    /// - Parameter card: A real page badge or arrow on its opaque backing.
    /// - Returns: The minimum contrast of its twenty brightest interior pixels.
    private func pagerContrast(_ card: AKCardView) throws -> Double {
        let pixels = NativeHostedPixels(try nativeHostedImage(card))
        return try pixels.withBytes { data in
            func linear(_ byte: UInt8) -> Double {
                let value = Double(byte) / 255
                return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            func luminance(_ x: Int, _ y: Int) -> Double {
                let i = (y * pixels.width + x) * 4
                return 0.2126 * linear(data[i]) + 0.7152 * linear(data[i + 1]) + 0.0722 * linear(data[i + 2])
            }
            let background = luminance(pixels.width / 2, pixels.height / 6)
            var samples: [Double] = []
            for y in pixels.height / 4 ..< 3 * pixels.height / 4 {
                for x in pixels.width / 8 ..< 7 * pixels.width / 8 {
                    samples.append(luminance(x, y))
                }
            }
            let ink = try #require(samples.sorted(by: >).dropFirst(19).first)
            return (ink + 0.05) / (background + 0.05)
        }
    }

    @Test func nativeSettingsSectionUsesTheLiveOpaqueCard() throws {
        let section = AKSettingsControls.section("Fixture section", rows: [
            AKSongViews.button("Fixture action", id: "fst.shared.closure.settings") {},
        ])
        let window = akSharedClosureHost(section)
        defer { window.close() }
        func card(in root: NSView) -> AKCardView? {
            if let card = root as? AKCardView { return card }
            return root.subviews.lazy.compactMap { card(in: $0) }.first
        }
        let surface = try #require(card(in: section))
        surface.surfaceSettings = { (true, false, false, false) }
        let before = akJourneyAX(section).filter(\.isElement)
        let image = try nativeHostedImage(surface)
        #expect(try akSharedClosureColor(image, image.width / 2, image.height / 2).alphaComponent > 0.99)
        #expect(before.contains { $0.id == "fst.shared.closure.settings" && $0.role == "AXButton" })
        #expect(akJourneyAX(section).filter(\.isElement) == before)
    }

    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func nativeSectionAndPagerCapsuleCaptureTheirSurroundings(appearance: NSAppearance.Name) throws {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 320))
        root.wantsLayer = true
        var activated = false
        let section = AKSettingsControls.section("Fixture section", rows: [
            AKSongViews.button("Fixture action", id: "fst.shared.closure.material-action") { activated = true },
        ])
        let pager = AKRankingsPager()
        pager.show(RankingsPagerState(page: 2, totalPages: 3))
        for view in [section, pager] { view.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(view) }
        NSLayoutConstraint.activate([
            section.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            section.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            section.topAnchor.constraint(equalTo: root.topAnchor, constant: 24),
            pager.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            pager.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            pager.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -24),
        ])
        let window = akSharedClosureHost(root)
        defer { window.close() }
        window.appearance = NSAppearance(named: appearance)
        let sectionCard = try #require(section.subviews.first { $0 is AKCardView } as? AKCardView)
        let badge = try #require(akSharedClosureFind(pager, "fst.rankings.page-info"))
        let capsule = try #require(badge.superview as? AKCardView)
        #expect(capsule.bounds.width >= 52 && capsule.bounds.height >= 44)
        #expect(badge.accessibilityRole() == .incrementor && badge.accessibilityLabel() == "Page")
        let action = try #require(akSharedClosureFind(section, "fst.shared.closure.material-action") as? NSButton)
        let before = akJourneyAX(section).filter(\.isElement)
        let sectionPoint = akSharedClosurePoint(sectionCard, x: 6, y: sectionCard.bounds.midY, in: root)
        let capsulePoint = akSharedClosurePoint(capsule, x: 3, y: capsule.bounds.midY, in: root)
        let outside = NSPoint(x: 10, y: 160)
        let colors = [NSColor(srgbRed: 0.92, green: 0.18, blue: 0.14, alpha: 1),
                      NSColor(srgbRed: 0.12, green: 0.48, blue: 0.92, alpha: 1)]

        func capture(_ backdrop: NSColor) throws -> (outside: NSColor, section: NSColor, capsule: NSColor) {
            root.layer?.backgroundColor = backdrop.cgColor
            root.needsDisplay = true
            root.layoutSubtreeIfNeeded()
            let scene = try nativeHostedImage(root)
            return (try akSharedClosureSceneColor(scene, root: root, point: outside),
                    try akSharedClosureSceneColor(scene, root: root, point: sectionPoint),
                    try akSharedClosureSceneColor(scene, root: root, point: capsulePoint))
        }

        sectionCard.surfaceSettings = { (false, false, false, false) }
        capsule.surfaceSettings = { (false, false, false, false) }
        let warm = try capture(colors[0]), cool = try capture(colors[1])
        #expect(akSharedClosureDistance(warm.outside, cool.outside) > 0.65)
        #expect(akSharedClosureDistance(warm.section, cool.section) > 0.04)
        #expect(akSharedClosureDistance(warm.capsule, cool.capsule) > 0.04)
        #expect(akSharedClosureDistance(warm.outside, warm.section) > 0.15)
        #expect(akSharedClosureDistance(warm.outside, warm.capsule) > 0.15)
        #expect(try akSharedClosureColor(nativeHostedImage(sectionCard), 6, 24).alphaComponent < 0.99)
        #expect(try akSharedClosureColor(nativeHostedImage(capsule), 6, 24).alphaComponent < 0.99)
        #expect(akJourneyAX(section).filter(\.isElement) == before)
        try akJourneyPress(action)
        #expect(activated)

        sectionCard.surfaceSettings = { (true, false, false, false) }
        capsule.surfaceSettings = { (true, false, false, false) }
        let opaqueWarm = try capture(colors[0]), opaqueCool = try capture(colors[1])
        #expect(akSharedClosureDistance(opaqueWarm.outside, opaqueCool.outside) > 0.65)
        #expect(akSharedClosureDistance(opaqueWarm.section, opaqueCool.section) < 0.02)
        #expect(akSharedClosureDistance(opaqueWarm.capsule, opaqueCool.capsule) < 0.02)
        #expect(akSharedClosureDistance(opaqueWarm.section, opaqueWarm.capsule) < 0.02)
        #expect(try akSharedClosureColor(nativeHostedImage(sectionCard), 6, 24).alphaComponent > 0.99)
        #expect(try akSharedClosureColor(nativeHostedImage(capsule), 6, 24).alphaComponent > 0.99)
        #expect(akJourneyAX(section).filter(\.isElement) == before)
    }

    @Test(arguments: ["fst.full-rankings.rows", "fst.song-leaderboard.rows", "fst.song-band-leaderboard.rows",
                      "fst.band-rankings.rows"], [false, true])
    func nativeRankingRowsUseTheLiveOpaqueMaterial(identifier: String, wide: Bool) throws {
        let (table, scroll, window) = akSharedClosureTable(identifier, width: wide ? 1000 : 520)
        defer { window.close() }
        var settings = (systemTransparency: false, systemContrast: false, lessTransparency: false, moreContrast: false)
        table.surfaceSettings = { settings }
        table.setRows((0..<4).map { index in
            AKRankingRow(id: "material-\(index)", rank: index + 1, name: "Material Player \(index)",
                         songs: "4 of 8 songs", value: "120,000", detail: nil, selected: index == 1) {}
        })
        scroll.layoutSubtreeIfNeeded()
        #expect(table.numberOfColumns == (wide ? 2 : 1))
        let ordinary = try #require(table.view(atColumn: 0, row: 0, makeIfNecessary: true))
        let selected = try #require(table.view(atColumn: 0, row: 1, makeIfNecessary: true))
        let before = akJourneyAX(table).filter(\.isElement)
        let frames = [ordinary, selected].map { $0.convert($0.bounds, to: table) }
        let action = try #require(ordinary.accessibilityLabel())
        #expect(action.contains("Material Player 0") && ordinary.accessibilityRole() == .button)
        #expect(selected.accessibilityLabel()?.hasPrefix("Your rank") == true && selected.accessibilityRole() == .button)

        func sample(_ row: NSView) throws -> NSColor {
            let image = try nativeHostedImage(row)
            let x = Int(6 * CGFloat(image.width) / row.bounds.width)
            return try akSharedClosureColor(image, x, image.height / 2)
        }
        let normal = try sample(ordinary)
        #expect(normal.alphaComponent > 0.7 && normal.alphaComponent < 0.99)
        #expect(try sample(selected).alphaComponent < 0.999)
        let modes = [(true, false, false, false), (false, false, true, false), (false, false, false, true)]
        for mode in modes {
            settings = mode
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
            ordinary.displayIfNeeded()
            selected.displayIfNeeded()
            let ordinaryOpaque = try sample(ordinary)
            let selectedOpaque = try sample(selected)
            #expect(ordinaryOpaque.alphaComponent > 0.99)
            #expect(selectedOpaque.alphaComponent > 0.99)
            #expect(selectedOpaque.blueComponent - selectedOpaque.greenComponent > ordinaryOpaque.blueComponent - ordinaryOpaque.greenComponent + 0.08)
            #expect(akJourneyAX(table).filter(\.isElement) == before)
            #expect([ordinary, selected].map { $0.convert($0.bounds, to: table) } == frames)
            #expect(ordinary.accessibilityPerformPress() && selected.accessibilityPerformPress())
            settings = (false, false, false, false)
            table.surfaceSettings = { settings }
            #expect(try sample(ordinary).alphaComponent < 0.99)
        }
        settings = (false, true, false, false)
        table.surfaceSettings = { settings }
        let contrast = try sample(ordinary)
        #expect(contrast.alphaComponent > normal.alphaComponent && contrast.alphaComponent < 0.99)
    }

    @Test func nativeUngroupedRankingSelectionKeepsItsOwnOpaqueFallback() throws {
        let (table, scroll, window) = akSharedClosureTable("fst.test.material.ungrouped", width: 520)
        defer { window.close() }
        var settings = (systemTransparency: false, systemContrast: false, lessTransparency: false, moreContrast: false)
        table.surfaceSettings = { settings }
        table.setRows([
            AKRankingRow(id: "ordinary", rank: 1, name: "Ordinary", songs: nil, value: "120,000", detail: nil, selected: false) {},
            AKRankingRow(id: "selected", rank: 2, name: "Selected", songs: nil, value: "110,000", detail: nil, selected: true) {},
        ])
        scroll.layoutSubtreeIfNeeded()
        let ordinary = try #require(table.view(atColumn: 0, row: 0, makeIfNecessary: true))
        let selected = try #require(table.view(atColumn: 0, row: 1, makeIfNecessary: true))
        func sample(_ row: NSView) throws -> NSColor {
            let image = try nativeHostedImage(row)
            return try akSharedClosureColor(image, image.width / 2, image.height / 2)
        }
        #expect(try sample(selected).alphaComponent < 0.99)
        #expect(selected.accessibilityLabel()?.hasPrefix("Your rank") == true)
        settings = (false, false, true, false)
        table.surfaceSettings = { settings }
        #expect(try sample(selected).alphaComponent > 0.99)
        #expect(try sample(ordinary).alphaComponent < 0.1)
        #expect(ordinary.accessibilityPerformPress() && selected.accessibilityPerformPress())
    }
}
#endif
