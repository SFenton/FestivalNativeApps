#if os(macOS)
import AppKit
import FestivalCore
import Foundation
import QuartzCore
import Testing
@testable import FestivalUI

// MARK: - Fixtures

@MainActor
private func akClosureViews(_ root: NSView) -> [NSView] {
    [root] + root.subviews.flatMap(akClosureViews)
}

@MainActor
private func akClosureFind(_ root: NSView, _ id: String) -> NSView? {
    akClosureViews(root).first { $0.accessibilityIdentifier() == id }
}

@MainActor
private func akClosureIndex(_ nodes: [AKJourneyAXNode], _ id: String) throws -> Int {
    try #require(nodes.firstIndex { $0.id == id }, "Missing \(id): \(nodes.map(\.id))")
}

@MainActor
private func akClosureScroll(_ scroll: NSScrollView, _ y: CGFloat) {
    scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
    scroll.reflectScrolledClipView(scroll.contentView)
    scroll.layoutSubtreeIfNeeded()
}

@MainActor
private func akClosureTopFrame(_ view: NSView, in root: NSView) -> CGRect {
    let frame = view.convert(view.alignmentRect(forFrame: view.bounds), to: root)
    return CGRect(x: frame.minX, y: root.bounds.height - frame.maxY, width: frame.width, height: frame.height)
}

@MainActor
private func akClosureBand(_ sheet: NSView, _ table: AKSheetsTable, _ row: Int) -> CGRect {
    let heading = table.table.rect(ofRow: row).height
    let scroll = akClosureTopFrame(table.scroll, in: sheet)
    return CGRect(x: 110, y: scroll.minY + 2, width: sheet.bounds.width - 150, height: heading - 6)
}

@MainActor
private func akClosureInk(_ sheet: NSView, _ band: CGRect) throws -> Int {
    let reference = try nativeHostedImage(sheet, in: CGRect(x: 130, y: 3, width: 70, height: 2))
    let color = nativeHostedContent(reference).background
    let threshold = (color.r + color.g + color.b) / 3 + 10
    return nativeHostedBrightSamples(in: band, of: try nativeHostedImage(sheet), hostSize: sheet.bounds.size,
                                     threshold: threshold)
}

@MainActor
private func akClosureNotifications(navigator: AKSheetsSpy? = nil, olderCount: Int = 9) async throws -> (AKNotificationsSheetController, UserDefaults, String) {
    let account = "ak-closure-\(UUID().uuidString)"
    let suite = "fst.tests.ak-closure.\(account)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let total = 3 + olderCount
    let items = (0..<total).map { index in
        """
        {"eventId":\(index + 1),"notificationGuid":"\(account)-\(index)","accountId":"\(account)",
         "eventKind":"player_song_rank_improved","songId":"fixture-song","instrument":"Solo_Guitar",
         "oldRank":\(400 + index),"newRank":\(index + 1),
         "detectedAt":"2024-01-05T00:00:00Z","expiresAt":"2024-02-05T00:00:00Z"}
        """
    }
    let data = Data("""
    {"generatedAt":"2024-01-05T00:00:00Z","expiresAfterHours":72,"sourceRunId":1,
     "sourceCompletedAt":"2024-01-05T00:00:00Z","notificationsGenerated":true,
     "items":[\(items.joined(separator: ","))]}
    """.utf8)
    let transport = ScrollingNotificationsTransport(accountId: account, notificationsBody: data)
    let client = try FestivalAPI(baseURL: try #require(URL(string: "http://localhost")), transport: transport)
    let selection = try #require(UserDefaults(suiteName: "\(suite).selection"))
    let identity = try SelectedPlayerIdentity(searchResult: PlayerSearchResult(accountId: account, displayName: "Fixture Player"))
    selection.set(try JSONEncoder().encode(identity), forKey: SelectedPlayerIdentity.storageKey)
    let session = FestivalSession(factory: { client }, selectionStorage: selection)
    let center = NotificationsCenter(seenDefaults: defaults)
    NotificationSeenStore.markSeen(
        (3..<total).map { "\(account)-\($0)" }, current: (0..<total).map { "\(account)-\($0)" },
        accountId: account, defaults: defaults
    )
    let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: navigator, surface: .sheet)
    navigator?.sheetContext = context
    let sheet = AKNotificationsSheetController(context: context, center: center)
    return (sheet, defaults, suite)
}

// MARK: - Native sheet closure

@MainActor
@Suite(.serialized)
struct AKSheetsClosureTests {
    @Test func visibleNotificationsBecomeSeenWithoutMovingTheKeyboardSelection() async throws {
        let spy = AKSheetsSpy()
        let (sheet, defaults, suite) = try await akClosureNotifications(navigator: spy)
        defer { defaults.removePersistentDomain(forName: suite); defaults.removePersistentDomain(forName: "\(suite).selection") }
        let window = akJourneyWindow(sheet, size: CGSize(width: 620, height: 680))
        defer { window.close() }
        let account = try #require(sheet.context.session.selectedPlayer?.accountId)
        let results = try #require(akClosureViews(sheet.view).compactMap { $0 as? AKSheetsTable }.first)
        try await akJourneyAwait { results.rows.count == 14 && !results.isHidden }
        try #require(window.makeFirstResponder(results.table))
        try akChromeKey(window, "down")
        #expect(results.table.selectedRow == 1)
        try akChromeKey(window, "down")
        try akChromeKey(window, "down")
        try akChromeKey(window, "down")
        #expect(results.table.selectedRow == 5)
        try akChromeKey(window, "up")
        try await akJourneyAwait {
            NotificationSeenStore.seenIds(accountId: account, defaults: defaults).count == 12
        }
        #expect(results.table.selectedRow == 3)
        let selected = try #require(results.table.view(atColumn: 0, row: 3, makeIfNecessary: true))
        #expect(selected.accessibilityIdentifier() == "fst.notifications.row.\(account)-2")
        #expect(selected.isAccessibilitySelected())
        #expect(spy.pushed.isEmpty)
        try akChromeKey(window, "return")
        try await akJourneyAwait { spy.pushed.count == 1 }
        guard case let .songDetail(song) = spy.pushed.first else {
            Issue.record("A song notification must open Song Detail")
            return
        }
        #expect(song.songId == "fixture-song")
        #expect(spy.dismissed == 1)
    }

    @Test func notificationsReadBothHeadingsBeforeTheirRowsAndKeepThePinnedPushInOrder() async throws {
        let (sheet, defaults, suite) = try await akClosureNotifications()
        defer { defaults.removePersistentDomain(forName: suite); defaults.removePersistentDomain(forName: "\(suite).selection") }
        let window = akJourneyWindow(sheet, size: CGSize(width: 620, height: 680))
        defer { sheet.onSheetClose = nil; window.close() }
        let table = try #require(akClosureViews(sheet.view).compactMap { $0 as? AKSheetsTable }.first)
        try await akJourneyAwait { table.rows.count == 14 && table.table.numberOfRows == 14 }
        let account = try #require(sheet.context.session.selectedPlayer?.accountId)
        let initial = akJourneyAX(sheet.view)
        let new = try akClosureIndex(initial, "fst.notifications.new")
        let first = try akClosureIndex(initial, "fst.notifications.row.\(account)-0")
        let older = try akClosureIndex(initial, "fst.notifications.older")
        let olderFirst = try akClosureIndex(initial, "fst.notifications.row.\(account)-3")
        #expect(new < first && first < older && older < olderFirst)
        #expect(initial[new].role == "AXHeading" && initial[older].role == "AXHeading")
        #expect(initial.filter { $0.id == "fst.notifications.new" }.count == 1)
        #expect(initial.filter { $0.id == "fst.notifications.older" }.count == 1)

        let olderY = table.table.rect(ofRow: 4).minY
        akClosureScroll(table.scroll, olderY - 10)
        sheet.view.layoutSubtreeIfNeeded()
        let push = akJourneyAX(sheet.view)
        let outgoing = try akClosureIndex(push, "fst.notifications.new")
        let incoming = try akClosureIndex(push, "fst.notifications.older")
        let next = try akClosureIndex(push, "fst.notifications.row.\(account)-3")
        #expect(outgoing < incoming && incoming < next)
        #expect(push.filter { $0.id == "fst.notifications.new" }.count == 1)
        #expect(push.filter { $0.id == "fst.notifications.older" }.count == 1)
        let outgoingView = try #require(akClosureFind(sheet.view, "fst.notifications.new"))
        let incomingView = try #require(akClosureFind(sheet.view, "fst.notifications.older"))
        let outgoingFrame = outgoingView.convert(outgoingView.bounds, to: table)
        let incomingFrame = incomingView.convert(incomingView.bounds, to: table)
        #expect(abs(outgoingFrame.minY - incomingFrame.maxY) < 1)

        akClosureScroll(table.scroll, olderY + 2)
        sheet.view.layoutSubtreeIfNeeded()
        let end = akJourneyAX(sheet.view)
        #expect(!end.contains { $0.id == "fst.notifications.new" })
        #expect(end.filter { $0.id == "fst.notifications.older" }.count == 1)
        #expect(try akClosureIndex(end, "fst.notifications.older") < akClosureIndex(end, "fst.notifications.row.\(account)-3"))
    }

    @Test(arguments: [false, true])
    func notificationsHideOnlyWhollyCoveredRowsAndKeepSeparatorsInTheNativeMask(hard: Bool) async throws {
        let (sheet, defaults, suite) = try await akClosureNotifications()
        defer { defaults.removePersistentDomain(forName: suite); defaults.removePersistentDomain(forName: "\(suite).selection") }
        let window = akJourneyWindow(sheet, size: CGSize(width: 620, height: 440))
        defer { sheet.onSheetClose = nil; window.close() }
        let table = try #require(akClosureViews(sheet.view).compactMap { $0 as? AKSheetsTable }.first)
        try await akJourneyAwait { table.rows.count == 14 }
        table.surfaceSettings = { (hard, false, false, false) }
        let resting = akJourneyAX(sheet.view).filter { $0.id.hasPrefix("fst.notifications.") }.map(\.id)
        let account = try #require(sheet.context.session.selectedPlayer?.accountId)
        let row = table.table.rect(ofRow: 1)
        let header = table.table.rect(ofRow: 0).height
        akClosureScroll(table.scroll, row.maxY - header + 1)
        sheet.view.layoutSubtreeIfNeeded()
        let covered = try #require(table.table.view(atColumn: 0, row: 1, makeIfNecessary: true))
        let partial = try #require(table.table.view(atColumn: 0, row: 2, makeIfNecessary: true))
        #expect(covered.isHidden)
        #expect(!partial.isHidden)
        let nodes = akJourneyAX(sheet.view)
        #expect(!nodes.contains { $0.id == "fst.notifications.row.\(account)-0" })
        #expect(nodes.contains { $0.id == "fst.notifications.row.\(account)-1" && $0.role == "AXButton" })
        let pixels = try akJourneyBitmap(window, name: hard ? "closure-notifications-hard" : "closure-notifications-ramp")
        #expect(nativeHostedContent(pixels).inkFraction > 0)
        if hard {
            let mask = try #require(partial.layer?.mask as? CAGradientLayer)
            let stops = try #require(mask.locations)
            try #require(stops.count == 2)
            #expect(stops[0] == stops[1] && stops[0].doubleValue > 0)
        } else {
            let mask = try #require(partial.layer?.mask as? CAGradientLayer)
            #expect(mask.frame.height == partial.bounds.height)
            let locations = try #require(mask.locations)
            #expect(locations.count == 2 && locations[0] != locations[1])
        }
        let rowPixels = try nativeHostedImage(partial)
        #expect(nativeHostedContent(rowPixels).inkFraction > 0)
        let separator = try nativeHostedImage(partial, in: CGRect(
            x: 100, y: partial.bounds.height - 4, width: partial.bounds.width - 140, height: 4
        ))
        #expect(nativeHostedContent(separator).nonBackgroundFraction > 0.05)
        akClosureScroll(table.scroll, 0)
        sheet.view.layoutSubtreeIfNeeded()
        #expect(!covered.isHidden)
        #expect(partial.layer?.mask == nil)
        #expect(akJourneyAX(sheet.view).filter { $0.id.hasPrefix("fst.notifications.") }.map(\.id) == resting)
    }

    @Test(arguments: [false, true])
    func notificationsPinnedBandsExcludeRowTextAndSeparatorsInBothNativeEdges(hard: Bool) async throws {
        let (sheet, defaults, suite) = try await akClosureNotifications(olderCount: 20)
        defer { defaults.removePersistentDomain(forName: suite); defaults.removePersistentDomain(forName: "\(suite).selection") }
        let window = akJourneyWindow(sheet, size: CGSize(width: 620, height: 440))
        defer { sheet.onSheetClose = nil; window.close() }
        let table = try #require(akClosureViews(sheet.view).compactMap { $0 as? AKSheetsTable }.first)
        try await akJourneyAwait { table.rows.count == 25 }
        table.surfaceSettings = { (hard, false, false, false) }
        let scrollFrame = akClosureTopFrame(table.scroll, in: sheet.view)
        for (heading, row) in [(0, 1), (4, 5)] {
            let headingID = heading == 0 ? "fst.notifications.new" : "fst.notifications.older"
            let headerHeight = table.table.rect(ofRow: heading).height
            let covered = table.table.rect(ofRow: row)
            let cut = covered.maxY - headerHeight + 1
            for delta in [0, 9, 18] {
                akClosureScroll(table.scroll, cut + CGFloat(delta))
                sheet.view.layoutSubtreeIfNeeded()
                let pinned = try #require(akClosureFind(sheet.view, headingID))
                let pinnedElement = pinned.isAccessibilityElement()
                #expect(!pinned.isHidden && pinnedElement)
                let band = akClosureBand(sheet.view, table, heading)
                let bandInk = try akClosureInk(sheet.view, band)
                #expect(bandInk == 0)
                let sheetHeader = CGRect(x: 140, y: 4, width: sheet.view.bounds.width - 250, height: scrollFrame.minY - 8)
                let headerInk = try akClosureInk(sheet.view, sheetHeader)
                #expect(headerInk == 0)
                let below = CGRect(x: 120, y: band.maxY + 8, width: 300, height: 85)
                let image = try nativeHostedImage(sheet.view)
                let belowInk = nativeHostedBrightSamples(in: below, of: image, hostSize: sheet.view.bounds.size)
                #expect(belowInk > 0)
                let hidden = try #require(table.table.view(atColumn: 0, row: row, makeIfNecessary: true))
                let partial = try #require(table.table.view(atColumn: 0, row: row + 1, makeIfNecessary: true))
                #expect(hidden.isHidden && !partial.isHidden)
                let account = try #require(sheet.context.session.selectedPlayer?.accountId)
                let nodes = akJourneyAX(sheet.view)
                #expect(!nodes.contains { $0.id == "fst.notifications.row.\(account)-\(row - (heading == 0 ? 1 : 2))" })
                let partialID = "fst.notifications.row.\(account)-\(row + 1 - (heading == 0 ? 1 : 2))"
                let node = try #require(nodes.first { $0.id == partialID })
                #expect(node.role == "AXButton" && node.name.contains("Fixture Anthem") && node.name.contains("Rank Up"))
                let headingIndex = try akClosureIndex(nodes, headingID)
                let partialIndex = try akClosureIndex(nodes, partialID)
                #expect(headingIndex < partialIndex)
                let clear = try #require(table.table.view(atColumn: 0, row: row + 2, makeIfNecessary: true))
                let separator = CGRect(x: 100, y: clear.bounds.height - 4, width: clear.bounds.width - 140, height: 4)
                let pixels = try nativeHostedImage(clear, in: separator)
                #expect(nativeHostedContent(pixels).nonBackgroundFraction > 0.05)
            }
        }
    }

    @Test func notificationsPinnedRowsKeepTheirSpokenLabelsFeedOrderAndStableNativeFrames() async throws {
        let (sheet, defaults, suite) = try await akClosureNotifications(olderCount: 20)
        defer { defaults.removePersistentDomain(forName: suite); defaults.removePersistentDomain(forName: "\(suite).selection") }
        let window = akJourneyWindow(sheet, size: CGSize(width: 620, height: 440))
        defer { sheet.onSheetClose = nil; window.close() }
        let table = try #require(akClosureViews(sheet.view).compactMap { $0 as? AKSheetsTable }.first)
        try await akJourneyAwait { table.rows.count == 25 }
        let account = try #require(sheet.context.session.selectedPlayer?.accountId)
        let prefix = "fst.notifications.row.\(account)-"
        var clear: [String: CGRect] = [:]
        var partiallyCovered = Set<String>()
        var spoken = Set<Int>()
        for offset in [0, 10, 40, 90, 130, 200, 280, 350] {
            akClosureScroll(table.scroll, CGFloat(offset))
            sheet.view.layoutSubtreeIfNeeded()
            let nodes = akJourneyAX(table.table, includeSubviews: false).filter { $0.id.hasPrefix("fst.notifications.") && $0.isElement }
            let rows = nodes.filter { $0.id.hasPrefix(prefix) }
            let indices = try rows.map { row in try #require(Int(row.id.dropFirst(prefix.count))) }
            #expect(indices == indices.sorted() && Set(indices).count == indices.count)
            var heading: String?
            for node in nodes {
                if node.role == "AXHeading" {
                    heading = node.name
                    continue
                }
                guard node.id.hasPrefix(prefix), let index = Int(node.id.dropFirst(prefix.count)) else { continue }
                #expect(node.role == "AXButton" && node.enabled)
                let unread = index < 3 ? "Unread. " : ""
                #expect(node.name == "\(unread)Fixture Anthem · Lead. You climbed from #\(400 + index) to #\(index + 1) on Lead for Fixture Anthem. Rank Up.")
                spoken.insert(index)
                if let heading { #expect(heading == (index < 3 ? "New" : "Older")) }
                let native = try #require(akClosureFind(sheet.view, node.id))
                let frame = try #require(nativeHostedAccessibilityFrame(of: native, in: sheet.view))
                let sheetWidth = sheet.view.bounds.width
                #expect(frame.height >= 44 && frame.width >= sheetWidth - 30)
                let top = akClosureTopFrame(table.scroll, in: sheet.view).minY
                let edge = top + table.table.rect(ofRow: 0).height
                if frame.minY >= edge + 40 {
                    clear[node.id] = clear[node.id] ?? frame
                } else if frame.maxY > edge, let previous = clear[node.id] {
                    partiallyCovered.insert(node.id)
                    #expect(abs(frame.height - previous.height) < 0.5 && abs(frame.width - previous.width) < 0.5)
                }
            }
        }
        #expect(!partiallyCovered.isEmpty)
        #expect(spoken.count >= 8 && (0..<4).allSatisfy { spoken.contains($0) })
        #expect((spoken.max() ?? 0) >= 6)
    }

    @Test func notificationsHardAndSoftEdgesKeepTheCompleteAXOrderAtTheSameScrollPositions() async throws {
        let (sheet, defaults, suite) = try await akClosureNotifications(olderCount: 20)
        defer { defaults.removePersistentDomain(forName: suite); defaults.removePersistentDomain(forName: "\(suite).selection") }
        let window = akJourneyWindow(sheet, size: CGSize(width: 620, height: 440))
        defer { sheet.onSheetClose = nil; window.close() }
        let table = try #require(akClosureViews(sheet.view).compactMap { $0 as? AKSheetsTable }.first)
        try await akJourneyAwait { table.rows.count == 25 }
        let newCut = table.table.rect(ofRow: 1).maxY - table.table.rect(ofRow: 0).height + 1
        let olderCut = table.table.rect(ofRow: 5).maxY - table.table.rect(ofRow: 4).height + 1
        let maximum = max(0, table.table.rect(ofRow: 24).maxY - table.scroll.contentView.bounds.height)
        for offset in [0, 20, newCut, 200, olderCut, min(650, maximum)] {
            var readings: [[AKJourneyAXNode]] = []
            for hard in [false, true] {
                table.surfaceSettings = { (hard, false, false, false) }
                table.needsLayout = true
                akClosureScroll(table.scroll, offset)
                sheet.view.layoutSubtreeIfNeeded()
                readings.append(akJourneyAX(sheet.view))
            }
            #expect(readings[0] == readings[1])
        }
    }

    @Test func notificationNativeHardEdgeTracksCurrentSettingsAndResolvesTheirCombinations() async throws {
        let (sheet, defaults, suite) = try await akClosureNotifications()
        defer { defaults.removePersistentDomain(forName: suite); defaults.removePersistentDomain(forName: "\(suite).selection") }
        let inputs = AKLayout.DisplayInputs(defaults: defaults)
        try await AKLayout.$displayInputs.withValue(inputs) {
            try await checkNotificationEdge(sheet, inputs: inputs)
        }
    }

    /// Exercise the mounted sheet's default material binding across system and app changes.
    private func checkNotificationEdge(_ sheet: AKNotificationsSheetController, inputs: AKLayout.DisplayInputs) async throws {
        let defaults = inputs.defaults
        let window = akJourneyWindow(sheet, size: CGSize(width: 620, height: 440))
        defer { sheet.onSheetClose = nil; window.close() }
        let table = try #require(akClosureViews(sheet.view).compactMap { $0 as? AKSheetsTable }.first)
        try await akJourneyAwait { table.rows.count == 14 }
        let row = table.table.rect(ofRow: 1)
        let header = table.table.rect(ofRow: 0).height
        akClosureScroll(table.scroll, row.maxY - header + 1)
        sheet.view.layoutSubtreeIfNeeded()
        func isHardEdge() -> Bool? {
            guard let partial = table.table.view(atColumn: 0, row: 2, makeIfNecessary: false),
                  let mask = partial.layer?.mask as? CAGradientLayer,
                  let stops = mask.locations, stops.count == 2 else { return nil }
            return stops[0] == stops[1]
        }
        defaults.set(false, forKey: "fst.accessibility.lessTransparency")
        defaults.set(false, forKey: "fst.accessibility.moreContrast")
        sheet.view.layoutSubtreeIfNeeded()
        #expect(isHardEdge() == false)
        for system in [false, true] {
            for contrastSystem in [false, true] {
                for app in [false, true] {
                    for contrastApp in [false, true] {
                        inputs.reduceTransparency = system
                        inputs.increaseContrast = contrastSystem
                        defaults.set(app, forKey: "fst.accessibility.lessTransparency")
                        defaults.set(contrastApp, forKey: "fst.accessibility.moreContrast")
                        if system || contrastSystem {
                            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                                                                       object: NSWorkspace.shared)
                        } else {
                            NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: UserDefaults.standard)
                        }
                        let hard = ScrollEdgeHardEdge.resolve(reduceTransparency: system || app, increaseContrast: contrastSystem || contrastApp)
                        try await akJourneyAwait { isHardEdge() == hard }
                    }
                }
            }
        }
        inputs.reduceTransparency = false
        inputs.increaseContrast = false
        defaults.set(false, forKey: "fst.accessibility.lessTransparency")
        defaults.set(false, forKey: "fst.accessibility.moreContrast")
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: UserDefaults.standard)
        try await akJourneyAwait { isHardEdge() == false }
    }

    @Test func notificationFadeGrowsAndReturnsToRestWithItsNativeRowMask() async throws {
        let (sheet, defaults, suite) = try await akClosureNotifications()
        defer { defaults.removePersistentDomain(forName: suite); defaults.removePersistentDomain(forName: "\(suite).selection") }
        let window = akJourneyWindow(sheet, size: CGSize(width: 620, height: 440))
        defer { sheet.onSheetClose = nil; window.close() }
        let table = try #require(akClosureViews(sheet.view).compactMap { $0 as? AKSheetsTable }.first)
        try await akJourneyAwait { table.rows.count == 14 }
        table.surfaceSettings = { (false, false, false, false) }
        let row = try #require(table.table.view(atColumn: 0, row: 1, makeIfNecessary: true))
        #expect(row.layer?.mask == nil)
        for (offset, expected) in [(10.0, 10.0), (40.0, 40.0), (0.0, 0.0)] {
            akClosureScroll(table.scroll, CGFloat(offset))
            sheet.view.layoutSubtreeIfNeeded()
            if expected == 0 {
                #expect(row.layer?.mask == nil)
            } else {
                let mask = try #require(row.layer?.mask as? CAGradientLayer)
                let stops = try #require(mask.locations)
                #expect(abs(table.scroll.contentView.bounds.minY - offset) < 1)
                let heading = table.table.rect(ofRow: 0).height
                let top = table.table.convert(table.table.rect(ofRow: 1), to: table.scroll.contentView).minY
                    - table.scroll.contentView.bounds.minY
                let cut = max(0, heading - top)
                let visibleRamp = min(row.bounds.height - cut, expected)
                #expect(abs(stops[0].doubleValue * Double(row.bounds.height) - Double(cut)) < 1)
                #expect(abs((stops[1].doubleValue - stops[0].doubleValue) * Double(row.bounds.height) - Double(visibleRamp)) < 1)
            }
        }
    }

    @Test func notificationHeadingFontScalesTheNativePinnedBandAndItsRows() async throws {
        let (sheet, defaults, suite) = try await akClosureNotifications()
        defer { defaults.removePersistentDomain(forName: suite); defaults.removePersistentDomain(forName: "\(suite).selection") }
        let window = akJourneyWindow(sheet, size: CGSize(width: 620, height: 440))
        defer { sheet.onSheetClose = nil; window.close() }
        let table = try #require(akClosureViews(sheet.view).compactMap { $0 as? AKSheetsTable }.first)
        try await akJourneyAwait { table.rows.count == 14 }
        let ordinary = table.table.rect(ofRow: 0).height
        table.headingFont = NSFont.systemFont(ofSize: 28, weight: .bold)
        sheet.view.layoutSubtreeIfNeeded()
        let height = table.table.rect(ofRow: 0).height
        #expect(height > ordinary + 12)
        let heading = try #require(table.table.view(atColumn: 0, row: 0, makeIfNecessary: true))
        let text = try #require(akClosureViews(heading).compactMap { $0 as? NSTextField }.first)
        #expect(text.font?.pointSize == 28)
        akClosureScroll(table.scroll, 3)
        sheet.view.layoutSubtreeIfNeeded()
        let pinned = try #require(akClosureFind(sheet.view, "fst.notifications.new"))
        #expect(pinned.bounds.height == height)
        let nodes = akJourneyAX(sheet.view)
        #expect(nodes.filter { $0.id == "fst.notifications.new" }.count == 1)
        #expect(nodes.contains { $0.id == "fst.notifications.new" && $0.role == "AXHeading" })
        let row = table.table.rect(ofRow: 1)
        akClosureScroll(table.scroll, row.maxY - height + 1)
        sheet.view.layoutSubtreeIfNeeded()
        let enlarged = try #require(akClosureFind(sheet.view, "fst.notifications.new"))
        let pinnedFrame = akClosureTopFrame(enlarged, in: sheet.view)
        let visible = try #require(table.table.view(atColumn: 0, row: 2, makeIfNecessary: true))
        let rowFrame = akClosureTopFrame(visible, in: sheet.view)
        let title = try #require(akClosureViews(visible).compactMap { $0 as? NSTextField }.first { $0.stringValue.hasPrefix("Fixture Anthem") })
        let titleFrame = akClosureTopFrame(title, in: sheet.view)
        #expect(rowFrame.minY < pinnedFrame.maxY && rowFrame.maxY > pinnedFrame.maxY)
        #expect(titleFrame.minY >= pinnedFrame.maxY + 2)
        let bandInk = try akClosureInk(sheet.view, akClosureBand(sheet.view, table, 0))
        #expect(bandInk == 0)
    }

    @Test func whatsNewUsesNativeHeadingsDecorativeBulletsAndAFixed44PointDismiss() async throws {
        let context = AKContext(model: MacAppModel(session: try await akJourneySession(), storage: nil),
                                navigator: nil, surface: .sheet)
        let long = String(repeating: "A complete native release note that wraps without clipping. ", count: 8)
        let items = (0..<18).map { "Fixture note \($0). \(long)" }
        let entries = [
            ChangelogEntry(heading: "VERSION ONE", sections: [ChangelogSection(title: "SONGS", items: Array(items.prefix(2)))]),
            ChangelogEntry(heading: "VERSION TWO", sections: [
                ChangelogSection(title: "GENERAL", items: Array(items.dropFirst(2))),
                ChangelogSection(title: "", items: ["Last unheaded note"]),
            ]),
        ]
        let sheet = AKWhatsNewSheetController(context: context, entries: entries)
        let window = akJourneyWindow(sheet, size: CGSize(width: 402, height: 560))
        defer { sheet.onSheetClose = nil; window.close() }
        let nodes = akJourneyAX(sheet.view)
        let expected = [("AXHeading", "Version One"), ("AXHeading", "Songs")]
            + items.prefix(2).map { ("AXStaticText", $0) }
            + [("AXHeading", "Version Two"), ("AXHeading", "General")]
            + items.dropFirst(2).map { ("AXStaticText", $0) }
            + [("AXStaticText", "Last unheaded note"), ("AXButton", "Dismiss")]
        let readable = nodes.filter { node in
            node.isElement && (["fst.whats-new.entry", "fst.whats-new.section", "fst.whats-new.item"]
                .contains { node.id == $0 || node.id.hasPrefix($0 + ".") } || node.id == "fst.whats-new.dismiss")
        }
        #expect(readable.map(\.role) == expected.map(\.0))
        #expect(readable.map(\.name) == expected.map(\.1))
        #expect(readable.last?.id == "fst.whats-new.dismiss")
        #expect(!nodes.contains { $0.isElement && ($0.name == "•" || ($0.role == "AXHeading" && $0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)) })
        #expect(akJourneyNamedControls(nodes).isEmpty)
        let first = try #require(akClosureViews(sheet.view).compactMap { $0 as? NSTextField }.first { $0.stringValue == items[0] })
        let next = try #require(akClosureViews(sheet.view).compactMap { $0 as? NSTextField }.first { $0.stringValue == items[1] })
        #expect(first.maximumNumberOfLines == 0 && first.frame.height > 20)
        #expect(first.lineBreakMode == .byWordWrapping && next.maximumNumberOfLines == 0)
        let dismiss = try #require(akClosureFind(sheet.view, "fst.whats-new.dismiss") as? NSButton)
        let scroll = try #require(akClosureViews(sheet.view).compactMap { $0 as? NSScrollView }.first)
        let dismissFrame = dismiss.convert(dismiss.bounds, to: sheet.view)
        let fields = try expected.dropLast().map { _, name in
            try #require(akClosureViews(sheet.view).compactMap { $0 as? NSTextField }.first { $0.stringValue == name }, "\(name)")
        }
        let frames = fields.map { akClosureTopFrame($0, in: sheet.view) }
        for (previous, next) in zip(frames, frames.dropFirst()) {
            #expect(previous.maxY <= next.minY + 0.5)
        }
        #expect(frames.allSatisfy { $0.minX >= 20 && $0.maxX <= sheet.view.bounds.width - 19 }, "\(frames), \(sheet.view.bounds)")
        #expect(dismissFrame.height >= 44 && dismissFrame.width >= sheet.view.bounds.width - 40)
        #expect(abs(dismissFrame.minX - 20) < 0.5 && abs(sheet.view.bounds.width - dismissFrame.maxX - 20) < 0.5)
        #expect(abs(dismissFrame.minY - 16) < 0.5)
        #expect(dismiss.isEnabled && dismiss.title == "Dismiss")
        let scrollFrame = akClosureTopFrame(scroll, in: sheet.view)
        let dismissTop = akClosureTopFrame(dismiss, in: sheet.view)
        #expect(scrollFrame.maxY <= dismissTop.minY - 11)
        let target = try #require(nativeHostedAccessibilityFrame(of: dismiss, in: sheet.view))
        #expect(target.contains(dismissTop) && dismissTop.insetBy(dx: -1, dy: -1).contains(target),
                "AX \(target) must cover the button and stay within its focus ring \(dismissTop)")
        #expect(nativeHostedContent(try nativeHostedImage(sheet.view, in: dismissTop)).inkFraction > 0)
        let document = try #require(scroll.documentView)
        akClosureScroll(scroll, max(0, document.bounds.height - scroll.contentView.bounds.height))
        sheet.view.layoutSubtreeIfNeeded()
        #expect(dismiss.convert(dismiss.bounds, to: sheet.view) == dismissFrame)
        #expect(scroll.contentView.bounds.minY > 0)
        let end = akJourneyAX(sheet.view)
        #expect(end.filter { $0.id == "fst.whats-new.dismiss" }.count == 1)
        #expect(end.contains { $0.name == "Last unheaded note" && $0.role == "AXStaticText" })
        let last = try #require(fields.last)
        let lastFrame = akClosureTopFrame(last, in: sheet.view)
        #expect(lastFrame.minY >= scrollFrame.minY && lastFrame.maxY <= scrollFrame.maxY + 0.5)
        #expect(lastFrame.maxY <= dismissTop.minY - 11)
        #expect(akClosureTopFrame(dismiss, in: sheet.view) == dismissTop)

        let note = "Songs now keep your place when you return from Song Details, even after the catalogue refreshes in the background while you were away."
        let narrow = AKWhatsNewSheetController(context: context, entries: [ChangelogEntry(
            heading: "Changes so far (no release yet)",
            sections: [ChangelogSection(title: "Songs", items: ["Short note.", note])]
        )])
        let narrowWindow = akJourneyWindow(narrow, size: CGSize(width: 240, height: 700))
        defer { narrow.onSheetClose = nil; narrowWindow.close() }
        func field(_ name: String) throws -> NSTextField {
            try #require(akClosureViews(narrow.view).compactMap { $0 as? NSTextField }.first { $0.stringValue == name }, "\(name)")
        }
        let short = try field("Short note.")
        let wrapped = try field(note)
        let heading = try field("Changes So Far (No Release Yet)")
        let section = try field("Songs")
        let narrowDismiss = try #require(akClosureFind(narrow.view, "fst.whats-new.dismiss") as? NSButton)
        let shortFrame = akClosureTopFrame(short, in: narrow.view)
        let wrappedFrame = akClosureTopFrame(wrapped, in: narrow.view)
        let headingFrame = akClosureTopFrame(heading, in: narrow.view)
        let sectionFrame = akClosureTopFrame(section, in: narrow.view)
        let narrowDismissFrame = akClosureTopFrame(narrowDismiss, in: narrow.view)
        #expect(wrapped.maximumNumberOfLines == 0 && wrapped.lineBreakMode == .byWordWrapping)
        #expect(wrappedFrame.height > shortFrame.height * 3)
        #expect(heading.maximumNumberOfLines == 0 && headingFrame.height > sectionFrame.height * 1.5)
        #expect(headingFrame.maxY <= sectionFrame.minY + 0.5 && sectionFrame.maxY <= shortFrame.minY + 0.5)
        #expect(shortFrame.maxY <= wrappedFrame.minY + 0.5)
        #expect(wrappedFrame.maxX <= narrow.view.bounds.width - 19 && headingFrame.maxX <= narrow.view.bounds.width - 19)
        #expect(narrow.view.bounds.contains(wrappedFrame) && narrow.view.bounds.contains(headingFrame))
        #expect(narrowDismissFrame.maxY <= narrow.view.bounds.height - 15 && narrowDismissFrame.minY >= wrappedFrame.maxY + 11)
    }

    @Test func historyRetainsAUniqueSpokenBestAndAChartTitleInTheTrailingPane() async throws {
        let session = try await akJourneySession(player: true)
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        for trailing in [false, true] {
            let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil,
                                    surface: trailing ? .trailingPane : .page)
            let page = AKPlayerHistoryViewController(context: context, song: song, instrument: .lead)
            let window = akJourneyWindow(page, size: CGSize(width: 900, height: 750))
            defer { window.close() }
            try await akJourneyAwait {
                !page.table.rows.isEmpty && page.table.rows.indices.allSatisfy { index in
                    page.table.view(atColumn: 0, row: index, makeIfNecessary: true)?.accessibilityIdentifier()
                        == "fst.history.row.\(index)"
                        && akJourneyAX(page.view).contains { $0.id == "fst.history.row.\(index)" }
                }
            }
            let nodes = akJourneyAX(page.view)
            let rows = nodes.filter { $0.id.hasPrefix("fst.history.row.") }
            #expect(rows.count == page.table.rows.count)
            #expect(rows.filter { $0.name.contains("best score") }.count == 1)
            #expect(rows.allSatisfy { $0.name.lowercased().contains("score") })
            let heading = try akClosureIndex(nodes, trailing ? "fst.history.board-title" : "fst.history.header")
            if trailing {
                #expect(nodes[heading].name == "Lead, Score History")
                #expect(page.title == "Lead")
                #expect(!nodes.contains { $0.name == song.title || $0.name == song.artist })
            } else {
                #expect(nodes[heading].name == song.title)
            }
        }
    }
}
#endif
