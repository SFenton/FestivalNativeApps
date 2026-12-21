#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import QuartzCore
import Testing
@testable import FestivalUI

// MARK: - Shared native states

@MainActor
private func akSharedFind(_ root: NSView, _ id: String) -> NSView? {
    if root.accessibilityIdentifier() == id { return root }
    return root.subviews.lazy.compactMap { akSharedFind($0, id) }.first
}

@MainActor
private func akSharedIndex(_ nodes: [AKJourneyAXNode], _ id: String) throws -> Int {
    try #require(nodes.firstIndex { $0.id == id }, "Missing \(id): \(nodes.map(\.id))")
}

@MainActor
private func akSharedHost(_ view: NSView, size: CGSize = CGSize(width: 500, height: 400)) -> (NSViewController, NSWindow) {
    let controller = NSViewController()
    controller.view = view
    return (controller, akJourneyWindow(controller, size: size))
}

@MainActor
private func akSharedSpinners(_ root: NSView) -> [NSProgressIndicator] {
    if let indicator = root as? NSProgressIndicator { return [indicator] }
    return root.subviews.flatMap(akSharedSpinners)
}

@MainActor
private func akSharedText(_ root: NSView) -> [NSTextField] {
    let own = (root as? NSTextField).map { [$0] } ?? []
    return own + root.subviews.flatMap(akSharedText)
}

@MainActor
private func akSharedContext(_ session: FestivalSession, section: FestivalSection = .songs) -> AKContext {
    AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil, section: section)
}

@MainActor
private func akSharedScroll(_ scroll: NSScrollView, to y: CGFloat) {
    scroll.contentView.scroll(to: CGPoint(x: 0, y: y))
    scroll.reflectScrolledClipView(scroll.contentView)
    scroll.layoutSubtreeIfNeeded()
}

@MainActor
private final class AKSharedPressCounter: NSObject {
    var presses = 0

    @objc func press(_ sender: Any?) { presses += 1 }
}

@MainActor
private func akSharedClick(_ point: NSPoint, in view: NSView, window: NSWindow) throws {
    let location = view.convert(point, to: nil)
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let event = try #require(NSEvent.mouseEvent(
            with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        window.sendEvent(event)
    }
}

@MainActor
@Suite(.serialized)
struct AKSharedEquivalenceTests {
    @Test(arguments: ["Loading song", "Adding media…"])
    func loadingHasOneNamedBusyIndicatorAndNoDuplicateStatus(message: String) throws {
        let state = AKStateView(.loading(message))
        state.setAccessibilityIdentifier("fst.shared.loading")
        let (_, window) = akSharedHost(state)
        defer { window.close() }
        state.layoutSubtreeIfNeeded()
        let indicators = akSharedSpinners(state)
        #expect(indicators.count == 1)
        let spinner = try #require(indicators.first)
        #expect(spinner.style == .spinning && spinner.controlSize == .regular)
        #expect(spinner.isIndeterminate && spinner.isDisplayedWhenStopped == false)
        #expect(spinner.bounds.width == 28 && spinner.bounds.height == 28)
        #expect(spinner.accessibilityLabel() == message)
        #expect(spinner.isAccessibilityElement())
        #expect(spinner.accessibilityRole() == NSAccessibility.Role(rawValue: "AXBusyIndicator"))
        let nodes = akJourneyAX(state).filter(\.isElement)
        #expect(nodes.filter { $0.role == "AXBusyIndicator" }.count == 1)
        #expect(nodes.filter { $0.name == message && $0.role == "AXBusyIndicator" }.count == 1)
        #expect(!nodes.contains { $0.role == "AXStaticText" && $0.name == message })
        #expect(akSharedText(state).filter { $0.stringValue == message }.count == 1)
        #expect(akSharedText(state).first { $0.stringValue == message }?.isAccessibilityElement() == false)
    }

    @Test(arguments: [false, true])
    func nativeLoadingAndEmptyCentresInItsAvailableRegion(loading: Bool) throws {
        let size = CGSize(width: 520, height: 420)
        let state = AKStateView(loading ? .loading("Loading song") : .empty("No Results", "Try a different search."))
        let (_, window) = akSharedHost(state, size: size)
        defer { window.close() }
        let stack = try #require(state.subviews.compactMap { $0 as? NSStackView }.first)
        let frame = stack.convert(stack.bounds, to: state)
        #expect(abs(frame.midX - state.bounds.midX) < 1)
        #expect(abs(frame.midY - state.bounds.midY) < 1)
        if loading {
            let spinner = try #require(akSharedSpinners(state).first)
            #expect(abs(spinner.convert(spinner.bounds, to: state).midX - state.bounds.midX) < 1)
        } else {
            let title = try #require(akSharedText(state).first { $0.stringValue == "No Results" })
            let detail = try #require(akSharedText(state).first { $0.stringValue == "Try a different search." })
            #expect(abs(title.convert(title.bounds, to: state).midX - state.bounds.midX) < 1)
            #expect(abs(detail.convert(detail.bounds, to: state).midX - state.bounds.midX) < 1)
            #expect(title.convert(title.bounds, to: nil).minY >= detail.convert(detail.bounds, to: nil).maxY)
        }
        #expect(nativeHostedContent(try akJourneyBitmap(window, name: loading ? "shared-loading" : "shared-empty")).inkFraction > 0)
    }

    @Test(arguments: [320, 620])
    func nativeInlineServiceFailureKeepsMessageAndRetryStackedAndReachable(width: Int) throws {
        let state = AKStateView(.failed(.other(message: "Fixture service status with enough detail to wrap across a narrow native region."), "Unavailable")) {}
        let (_, window) = akSharedHost(state, size: CGSize(width: width, height: 360))
        defer { window.close() }
        let title = try #require(akSharedText(state).first { $0.stringValue == "Unavailable" })
        let detail = try #require(akSharedText(state).first { $0.stringValue.hasPrefix("Fixture service status") })
        let retry = try #require(akSharedFind(state, "fst.status.retry") as? NSButton)
        let titleFrame = title.convert(title.bounds, to: state)
        let detailFrame = detail.convert(detail.bounds, to: state)
        let retryFrame = retry.convert(retry.bounds, to: state)
        #expect(titleFrame.minY >= detailFrame.maxY - 1)
        #expect(detailFrame.minY >= retryFrame.maxY - 1)
        #expect(retry.isEnabled && retry.accessibilityRole() == .button && retry.accessibilityLabel() == "Retry")
        #expect(retry.bounds.height >= 28 && retry.bounds.width >= 28)
        #expect(state.bounds.insetBy(dx: -1, dy: -1).contains(retryFrame))
        #expect(state.bounds.insetBy(dx: -1, dy: -1).contains(detailFrame))
        #expect(nativeHostedContent(try akJourneyBitmap(window, name: "shared-inline-\(width)")).inkFraction > 0)
    }

    @Test func nativeFilterDisclosureImmediatelyRemovesRowsAndNamesItsRequestedState() async throws {
        let filter = AKSongsFilterController(general: SongGeneralFilter(), player: SongPlayerScoreFilter(), instrument: nil,
            visible: [.lead], songs: [], showShop: true, shopAvailable: true, selectedPlayer: true, scoreAvailable: true,
            invalid: false, seasons: []) { _, _, _ in }
        let window = akJourneyWindow(filter, size: CGSize(width: 560, height: 640))
        defer { window.close() }
        let id = "fst.songs.filter.shop"
        let rowID = "fst.songs.filter.shop-available"
        func button() throws -> NSButton { try #require(akSharedFind(filter.view, id) as? NSButton) }
        #expect(try button().accessibilityValue() as? String == "Collapsed")
        let triangle = try button()
        let caption = try #require(akSharedFind(filter.view, id + ".group") as? NSTextField)
        #expect(triangle.superview === caption.superview)
        #expect(triangle.frame.maxX <= caption.frame.minX && abs(triangle.frame.midY - caption.frame.midY) < 2)
        #expect(triangle.bounds.width >= 28 && triangle.title.isEmpty)
        #expect(caption.stringValue == "Item Shop" && caption.bounds.width >= caption.intrinsicContentSize.width)
        #expect(akJourneyReachableAX(filter.view).filter { $0.name == "Item Shop" }.map(\.id) == [id])
        #expect(akSharedFind(filter.view, rowID) == nil)
        try button().performClick(nil)
        let open = try button()
        #expect(open.accessibilityValue() as? String == "Expanded")
        let row = try #require(akSharedFind(filter.view, rowID) as? NSButton)
        let body = try #require(row.superview?.superview as? AKAccordionView)
        #expect(!body.interactive && body.keyViews.isEmpty)
        #expect(body.hitTest(.zero) == nil)
        #expect(!akJourneyAX(body, includeSubviews: false).contains { $0.id == rowID })
        try await akJourneyAwait { body.interactive }
        #expect(row.isEnabled && row.cell?.isAccessibilityElement() == true)
        let previous = row.state
        row.performClick(nil)
        let updated = try #require(akSharedFind(filter.view, rowID) as? NSButton)
        #expect(updated.state != previous)
        let nodes = akJourneyAX(filter.view)
        let disclosure = try akSharedIndex(nodes, id)
        let action = try akSharedIndex(nodes, rowID)
        #expect(disclosure < action && nodes[disclosure].role == "AXDisclosureTriangle")
        #expect(nodes[action].name == "Available in Item Shop")
        try button().performClick(nil)
        #expect(try button().accessibilityValue() as? String == "Collapsed")
        #expect(!body.interactive && body.keyViews.isEmpty)
        #expect(!akJourneyAX(body, includeSubviews: false).contains { $0.id == rowID })
        try await akJourneyAwait { akSharedFind(filter.view, rowID) == nil }
        #expect(akSharedFind(filter.view, rowID) == nil)
        #expect(!akJourneyAX(filter.view).contains { $0.id == rowID })
    }

    @Test(arguments: [false, true])
    func nativeAccordionReversesWithoutExposingTransparentChoices(reduced: Bool) async throws {
        let presses = AKSharedPressCounter()
        let choice = NSButton(checkboxWithTitle: "Lead", target: presses, action: #selector(AKSharedPressCounter.press(_:)))
        choice.setAccessibilityIdentifier("fst.test.lead")
        let body = AKAccordionView(expanded: false, reduceMotion: { reduced }) { [choice] }
        let stack = NSStackView(views: [body])
        stack.orientation = .vertical
        let (_, window) = akSharedHost(stack)
        defer { window.close() }
        window.orderFrontRegardless()
        body.follow(true)
        #expect(!body.interactive && body.keyViews.isEmpty)
        let point = choice.convert(NSPoint(x: 18, y: choice.bounds.midY), to: body)
        #expect(body.hitTest(body.convert(point, to: stack)) == nil)
        try akSharedClick(point, in: body, window: window)
        #expect(presses.presses == 0)
        body.follow(false)
        body.follow(true)
        try await akJourneyAwait { body.interactive }
        #expect(body.keyViews == [choice])
        #expect(akJourneyAX(body, includeSubviews: false).contains { $0.role == "AXCheckBox" })
        let openPoint = choice.convert(NSPoint(x: 18, y: choice.bounds.midY), to: body)
        #expect(abs(point.x - openPoint.x) < 1 && abs(point.y - openPoint.y) < 1)
        #expect(body.hitTest(body.convert(openPoint, to: stack)) === choice)
        try akSharedClick(openPoint, in: body, window: window)
        #expect(presses.presses == 1)
        body.follow(false)
        #expect(body.hitTest(.zero) == nil && body.keyViews.isEmpty)
        try akSharedClick(openPoint, in: body, window: window)
        #expect(presses.presses == 1)
        body.follow(true)
        try await akJourneyAwait { body.interactive }
        #expect(body.keyViews == [choice])
        try akSharedClick(openPoint, in: body, window: window)
        #expect(presses.presses == 2)
        body.follow(false)
        try await akJourneyAwait { choice.superview == nil }
        #expect(body.keyViews.isEmpty && !body.interactive)
    }

    @Test(arguments: [false, true])
    func nativeAccordionOpensBeforeRevealingAndHidesBeforeCollapsing(reduced: Bool) async throws {
        let choice = NSButton(checkboxWithTitle: "Lead", target: nil, action: nil)
        choice.wantsLayer = true
        choice.layer?.backgroundColor = NSColor.white.cgColor
        let body = AKAccordionView(expanded: false, reduceMotion: { reduced }) { [choice] }
        let stack = NSStackView(views: [body])
        stack.orientation = .vertical
        let (_, window) = akSharedHost(stack)
        defer { window.close() }
        #expect(body.bounds.height == 0 && choice.superview == nil)
        var opacityWhenHidden: [CGFloat] = []
        var heightsWhenHidden: [CGFloat] = []
        var hiddenBoundaries: [ContinuousClock.Instant] = []
        var opacityWhenExposed: CGFloat?
        var brightWhenHidden: [Int] = []
        var firstExpansionOpacity: CGFloat?
        body.postsFrameChangedNotifications = true
        let expansion = NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification, object: body, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                if firstExpansionOpacity == nil, body.bounds.height > 0 {
                    firstExpansionOpacity = choice.superview?.alphaValue
                }
            }
        }
        defer { NotificationCenter.default.removeObserver(expansion) }
        body.follow(true)
        #expect(choice.superview != nil && !body.interactive && body.keyViews.isEmpty)
        let content = try #require(choice.superview)
        #expect(content.alphaValue == 0)
        stack.layoutSubtreeIfNeeded()
        if reduced {
            #expect(body.bounds.height >= choice.bounds.height)
            #expect(nativeHostedControlPixels(try nativeHostedImage(body)).bright == 0)
        } else {
            #expect(body.bounds.height < choice.bounds.height)
        }
        var heightWhenExposed: CGFloat?
        body.onInteractionChanged = { [weak body] in
            guard let body else { return }
            if body.interactive {
                heightWhenExposed = body.bounds.height
                opacityWhenExposed = content.alphaValue
            } else {
                hiddenBoundaries.append(.now)
                heightsWhenHidden.append(body.bounds.height)
                opacityWhenHidden.append(content.alphaValue)
                if body.bounds.height > 0, let bitmap = try? nativeHostedImage(body) {
                    brightWhenHidden.append(nativeHostedControlPixels(bitmap).bright)
                }
            }
        }
        try await akJourneyAwait { body.interactive }
        #expect(firstExpansionOpacity == 0)
        #expect(try #require(heightWhenExposed) >= choice.bounds.height)
        #expect(try #require(opacityWhenExposed) == 1)
        #expect(choice.superview != nil)
        #expect(body.keyViews == [choice])
        #expect(nativeHostedControlPixels(try nativeHostedImage(body)).bright > 20)
        let openHeight = body.bounds.height
        body.follow(false)
        #expect(choice.superview != nil && !body.interactive && body.keyViews.isEmpty)
        #expect(body.bounds.height >= openHeight - 1)
        #expect(try #require(opacityWhenHidden.last) == 1)
        #expect(try #require(brightWhenHidden.last) > 20)
        try await akJourneyAwait { choice.superview == nil && body.bounds.height == 0 }
        #expect(!body.interactive && body.keyViews.isEmpty)
        // The shared driver withdraws interaction at fade-out and again just before resizing.
        try #require(hiddenBoundaries.count == 2)
        #expect(hiddenBoundaries[0].duration(to: hiddenBoundaries[1]) >= .seconds(AccordionChoreography.fadeDuration))
        #expect(heightsWhenHidden.allSatisfy { abs($0 - openHeight) < 1 })
        #expect(opacityWhenHidden == [1, 0])
        #expect(brightWhenHidden.count == 2 && brightWhenHidden.last == 0)
        #expect(content.alphaValue == 0)
    }

    @Test(arguments: [false, true])
    func nativeCardControlsRetainNamesTargetsAndActionsUnderAppearance(highContrast: Bool) throws {
        var actions: [String] = []
        let row = AKSongViews.button("Song row", id: "fst.shared.row") { actions.append("row") }
        let viewAll = AKViewAllButton("View All", identifier: "fst.shared.view-all", name: "View All songs") { actions.append("all") }
        let card = AKCardView.grouped([row], action: viewAll)
        let (_, window) = akSharedHost(card)
        defer { window.close() }
        window.appearance = NSAppearance(named: highContrast ? .accessibilityHighContrastDarkAqua : .darkAqua)
        card.layoutSubtreeIfNeeded()
        let nodes = akJourneyAX(card)
        let rowIndex = try akSharedIndex(nodes, "fst.shared.row")
        let actionIndex = try akSharedIndex(nodes, "fst.shared.view-all")
        #expect(rowIndex < actionIndex)
        #expect(nodes[rowIndex].role == "AXButton" && nodes[rowIndex].name == "Song row" && nodes[rowIndex].enabled)
        #expect(nodes[actionIndex].role == "AXButton" && nodes[actionIndex].name == "View All songs" && nodes[actionIndex].enabled)
        #expect(!nodes.contains { $0.isElement && $0.id.isEmpty && $0.name.isEmpty })
        #expect(row.bounds.height >= 28 && viewAll.bounds.height >= 48)
        #expect(card.convert(card.bounds, to: nil).contains(row.convert(row.bounds, to: nil)))
        #expect(row.accessibilityPerformPress() && viewAll.accessibilityPerformPress())
        #expect(actions == ["row", "all"])
        #expect(nativeHostedContent(try akJourneyBitmap(window, name: highContrast ? "shared-card-contrast" : "shared-card")).inkFraction > 0)
    }

    @Test(arguments: [false, true])
    func nativePagerActionsAndAccessibleSizesStayStableUnderAppearance(highContrast: Bool) throws {
        let pager = AKRankingsPager()
        pager.show(RankingsPagerState(page: 2, totalPages: 3), prefix: "fst.shared")
        var requests: [Int] = []
        pager.onChange = { requests.append($0) }
        let (_, window) = akSharedHost(pager, size: CGSize(width: 500, height: 100))
        defer { window.close() }
        window.appearance = NSAppearance(named: highContrast ? .accessibilityHighContrastDarkAqua : .darkAqua)
        pager.layoutSubtreeIfNeeded()
        let nodes = akJourneyAX(pager)
        let names = ["first", "previous", "info", "next", "last"].map { "fst.shared.page-\($0)" }
        let indices = try names.map { try akSharedIndex(nodes, $0) }
        #expect(indices == indices.sorted())
        #expect(indices.map { nodes[$0].name } == ["First Page", "Previous Page", "Page", "Next Page", "Last Page"])
        #expect(nodes[indices[2]].value == "2 of 3")
        let badge = try #require(akSharedFind(pager, "fst.shared.page-info"))
        #expect(badge.accessibilityRole() == .incrementor && badge.isAccessibilityElement())
        for name in ["first", "previous", "next", "last"] {
            let control = try #require(akSharedFind(pager, "fst.shared.page-\(name)") as? NSButton)
            #expect(control.bounds.width >= 44 && control.bounds.height >= 44 && control.isEnabled)
            #expect(nodes.contains { $0.id == "fst.shared.page-\(name)" && $0.isElement && $0.role == "AXButton" })
            control.performClick(nil)
        }
        #expect(requests == [1, 1, 3, 3])
        #expect(badge.accessibilityPerformIncrement())
        pager.request(3)
        #expect(!badge.accessibilityPerformIncrement())
        #expect(badge.accessibilityPerformDecrement())
        pager.request(1)
        #expect(!badge.accessibilityPerformDecrement())
        #expect(badge.accessibilityPerformIncrement())
        #expect(requests == [1, 1, 3, 3, 3, 2, 2])
    }

    @Test(arguments: [false, true])
    func nativeListScrollMakesNewRowsReachableWithoutReplayingTheirEntrance(tableScroll: Bool) async throws {
        let client = try FestivalAPI(baseURL: #require(URL(string: "http://127.0.0.1:48123")), transport: LongRankingsTransport())
        let session = FestivalSession(factory: { client })
        let board = AKFullRankingsViewController(context: akSharedContext(session, section: .leaderboards),
                                                instrument: .lead, metric: "totalscore", page: 1, focus: false)
        let window = akJourneyWindow(board, size: CGSize(width: 520, height: 360))
        defer { window.close() }
        try await akJourneyAwait {
            board.view.layoutSubtreeIfNeeded()
            return board.table.selectionCount == 25 && board.table.bounds.height + 1 >= board.table.rect(ofRow: 24).maxY
                && board.table.view(atColumn: 0, row: 0, makeIfNecessary: false)?.isAccessibilityElement() == true
        }
        let table = board.table
        let old = try #require(table.view(atColumn: 0, row: 0, makeIfNecessary: true))
        let originalID = old.accessibilityIdentifier()
        let oldFrame = old.convert(old.bounds, to: board.scroll.documentView)
        #expect(oldFrame.minY < board.scroll.contentView.bounds.maxY)
        let last = table.selectionCount - 1
        let middle = last / 2
        let middleFrame = table.rect(ofRow: middle)
        akSharedScroll(board.scroll, to: middleFrame.minY)
        #expect(board.scroll.contentView.bounds.minY > 0 && board.scroll.contentView.bounds.minY < table.rect(ofRow: last).minY)
        #expect(board.scroll.contentView.documentVisibleRect.intersects(middleFrame))
        let target = table.rect(ofRow: last)
        if tableScroll { table.scrollRowToVisible(last) }
        else { akSharedScroll(board.scroll, to: target.minY) }
        table.layoutSubtreeIfNeeded()
        let row = try #require(table.view(atColumn: 0, row: last, makeIfNecessary: true))
        let frame = row.convert(row.bounds, to: board.scroll.documentView)
        #expect(board.scroll.contentView.documentVisibleRect.intersects(frame))
        #expect(row.accessibilityRole() == .button && row.isAccessibilityElement())
        #expect(row.accessibilityLabel()?.isEmpty == false)
        #expect(row.bounds.height >= 48)
        #expect(row.layer?.opacity ?? 1 == 1)
        try await akJourneyAwait { (row.layer?.presentation()?.opacity ?? 1) >= 0.99 }
        #expect(nativeHostedContent(try nativeHostedImage(row)).inkFraction > 0)
        #expect(board.scroll.contentView.bounds.minY > 0)
        #expect(akJourneyAX(board.view).contains { $0.id == row.accessibilityIdentifier() })
        akSharedScroll(board.scroll, to: 0)
        #expect(board.scroll.contentView.bounds.minY == 0)
        #expect(table.view(atColumn: 0, row: 0, makeIfNecessary: true)?.accessibilityIdentifier() == originalID)
    }

    @Test(arguments: [false, true])
    func notificationsShortSheetKeepsHeadingRowsAndCloseInNativeOrder(highContrast: Bool) async throws {
        let fixture = await scrollingNotificationsSession(newCount: 3, olderCount: 20)
        defer { forgetScrollingAccount(fixture.accountId) }
        let context = AKContext(model: MacAppModel(session: fixture.session, storage: nil), navigator: nil, surface: .sheet)
        let sheet = AKNotificationsSheetController(context: context)
        let window = akJourneyWindow(sheet, size: CGSize(width: 620, height: 360))
        defer { window.close() }
        window.appearance = NSAppearance(named: highContrast ? .accessibilityHighContrastDarkAqua : .darkAqua)
        let scroll = try #require(listScrollView(in: sheet.view))
        let table = try #require(scroll.documentView as? NSTableView)
        try await akJourneyAwait { table.numberOfRows == 25 }
        let close = try #require(akSharedFind(sheet.view, "fst.notifications.close") as? NSButton)
        let title = try #require(akSharedFind(sheet.view, "fst.notifications.close.title"))
        #expect(close.bounds.width >= 28 && close.bounds.height >= 28)
        let contentTop = scroll.convert(scroll.bounds, to: nil).maxY
        #expect(title.convert(title.bounds, to: nil).minY >= contentTop)
        #expect(close.convert(close.bounds, to: nil).minY >= contentTop)
        let initial = akJourneyAX(sheet.view)
        #expect(try akSharedIndex(initial, "fst.notifications.close.title") < akSharedIndex(initial, "fst.notifications.new"))
        #expect(try akSharedIndex(initial, "fst.notifications.new") < akSharedIndex(initial, "fst.notifications.older"))
        #expect(try akSharedIndex(initial, "fst.notifications.older") < akSharedIndex(initial, "fst.notifications.close"))
        let initialRows = initial.filter { $0.id.hasPrefix("fst.notifications.row.") }
        for node in initialRows {
            #expect(node.name.contains("Fixture Anthem") && node.name.contains("Rank Up"))
            let frame = try #require(nativeHostedAccessibilityFrame(node.id, in: sheet.view))
            #expect(frame.height >= 28)
        }
        table.scrollRowToVisible(24)
        sheet.view.layoutSubtreeIfNeeded()
        let end = akJourneyAX(sheet.view)
        #expect(end.filter { $0.id == "fst.notifications.close" }.count == 1)
        #expect(end.filter { $0.id == "fst.notifications.close.title" }.count == 1)
        #expect(NSLocationInRange(24, table.rows(in: scroll.contentView.bounds)))
        let rows = end.filter { $0.id.hasPrefix("fst.notifications.row.") }
        #expect(!rows.isEmpty && rows.allSatisfy { $0.role == "AXButton" && $0.enabled })
        #expect(rows.allSatisfy { $0.name.contains("Fixture Anthem") && $0.name.contains("Rank Up") })
        let indices = try rows.map { node in
            try #require(Int(node.id.split(separator: "-").last ?? ""))
        }
        #expect(indices == indices.sorted() && indices.allSatisfy { $0 >= 3 })
        #expect(indices.contains(22))
        let older = try akSharedIndex(end, "fst.notifications.older")
        let first = try #require(rows.first)
        let firstIndex = try akSharedIndex(end, first.id)
        #expect(older < firstIndex)
        for node in rows {
            let frame = try #require(nativeHostedAccessibilityFrame(node.id, in: sheet.view))
            #expect(frame.height >= 28)
        }
    }

    @Test func oversizedNotificationsSheetFitsTheScreenAndKeepsTitleAndCloseReachable() async throws {
        let fixture = await scrollingNotificationsSession(newCount: 3, olderCount: 20)
        defer { forgetScrollingAccount(fixture.accountId) }
        let screen = try #require(NSScreen.main)
        let available = screen.visibleFrame.height
        try #require(available >= MacSheetMetrics.shortestHeight + 80)
        let suite = "fst.tests.ak-shared-sheet.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let launcher = WhatsNewLauncher(store: ChangelogSeenStore(defaults: defaults), environment: [:])
        let model = MacAppModel(session: fixture.session, storage: nil)
        let owner = AKMainWindowController(model: model, launcher: launcher) { _, _ in NSViewController() }
        let parent = try #require(owner.window)
        parent.setFrameAutosaveName("")
        parent.setContentSize(NSSize(width: 900, height: min(820, max(540, available - 48))))
        parent.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        parent.alphaValue = 0
        parent.ignoresMouseEvents = true
        parent.orderFrontRegardless()
        defer { withExtendedLifetime(owner) { parent.close() } }
        let sheet = AKNotificationsSheetController(context: owner.context.with(surface: .sheet))
        _ = sheet.view
        sheet.preferredContentSize = NSSize(width: 620, height: available + 120)
        owner.presentSheet(sheet)
        let presented = try #require(parent.attachedSheet)
        try #require(presented.contentViewController === sheet, "Unexpected sheet: \(presented.title)")
        presented.alphaValue = 0
        presented.ignoresMouseEvents = true
        defer { owner.dismissSheet() }
        try await akJourneyAwait {
            sheet.view.window === presented && sheet.view.bounds.height > 0
        }
        let size = sheet.view.bounds.size
        #expect(presented.contentRect(forFrameRect: presented.frame).height <= available + 1)
        #expect(size.height <= available + 1 && size.height >= MacSheetMetrics.shortestHeight)
        let title = try #require(akSharedFind(sheet.view, "fst.notifications.close.title"))
        let close = try #require(akSharedFind(sheet.view, "fst.notifications.close") as? NSButton)
        let scroll = try #require(listScrollView(in: sheet.view))
        let titleFrame = try #require(nativeHostedAccessibilityFrame(of: title, in: sheet.view))
        let closeFrame = try #require(nativeHostedAccessibilityFrame(of: close, in: sheet.view))
        let scrollFrame = scroll.convert(scroll.bounds, to: sheet.view)
        let listTop = sheet.view.isFlipped ? scrollFrame.minY : size.height - scrollFrame.maxY
        #expect(titleFrame.minY >= 0 && titleFrame.maxY <= listTop + 1)
        #expect(closeFrame.minY >= 0 && closeFrame.maxY <= listTop + 1)
        let closeName = close.accessibilityLabel()
        #expect(close.isEnabled && closeName == "Close")
        let nodes = akJourneyAX(sheet.view)
        #expect(nodes.first { $0.isElement }?.name == "Notifications")
        #expect(nodes.filter(\.isElement).last?.id == "fst.notifications.close")
    }

    @Test(arguments: [false, true])
    func nativeBoardLoadingHidesRowsWhileRetainedHeadingAndSelectorRemainReachable(songBoard: Bool) async throws {
        let session = try await akJourneySession()
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let context = akSharedContext(session, section: .leaderboards)
        let board: AKRankingsPage
        if songBoard {
            board = AKSongLeaderboardViewController(context: context, song: song, instrument: .lead, page: 1, focus: false)
        } else {
            board = AKFullRankingsViewController(context: context, instrument: .lead, metric: "totalscore", page: 1, focus: false)
        }
        let window = akJourneyWindow(board)
        defer { window.close() }
        try await akJourneyAwait { board.table.selectionCount > 0 }
        let headingID = songBoard ? "fst.song-leaderboard.header" : "fst.full-rankings.title"
        let loadingID = songBoard ? "fst.song-leaderboard.loading" : "fst.full-rankings.loading"
        let heading = try #require(akSharedFind(board.view, headingID))
        let old = board.table.rows.map(\.id)
        #expect(!old.isEmpty)
        board.show(.loading("Loading scores"), identifier: loadingID)
        board.view.layoutSubtreeIfNeeded()
        let loading = try #require(akSharedFind(board.view, loadingID))
        #expect(board.table.rows.isEmpty)
        #expect(akSharedFind(board.view, headingID) === heading)
        #expect(heading.isHiddenOrHasHiddenAncestor == false)
        #expect(akSharedSpinners(loading).count == 1)
        let nodes = akJourneyAX(board.view)
        #expect(try akSharedIndex(nodes, headingID) < akSharedIndex(nodes, loadingID))
        #expect(!nodes.contains { $0.id.hasPrefix("fst.rankings.row.") })
        if !songBoard { #expect(board.pageMenus.instrument?.select != nil) }
        board.show(nil)
        #expect(akSharedFind(board.view, loadingID) == nil)
        let failureID = songBoard ? "fst.song-leaderboard.error" : "fst.full-rankings.error"
        board.show(.failed(.other(message: "Fixture failure"), "Unavailable"), retry: {}, identifier: failureID)
        board.view.layoutSubtreeIfNeeded()
        let failure = try #require(akSharedFind(board.view, failureID))
        let failureFrame = failure.convert(failure.bounds, to: board.view)
        let headingFrame = heading.convert(heading.bounds, to: board.view)
        #expect(board.view.bounds.height - failureFrame.maxY >= board.view.bounds.height - headingFrame.minY - 1)
        #expect(akSharedFind(failure, "fst.status.retry")?.isHiddenOrHasHiddenAncestor == false)
        #expect(akSharedFind(board.view, headingID) === heading)
        board.show(nil)
        #expect(akSharedFind(board.view, failureID) == nil)
    }
}
#endif
