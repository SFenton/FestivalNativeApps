#if os(macOS)
import AppKit
import FestivalCore
import Foundation
import Testing
@testable import FestivalUI

// MARK: - Scrolling fixture

@MainActor
private func headingParityViews(_ root: NSView) -> [NSView] {
    [root] + root.subviews.flatMap(headingParityViews)
}

@MainActor
private func headingParityFeed() async throws -> (AKNotificationsSheetController, NotificationsCenter) {
    let account = "heading-parity-\(UUID().uuidString)"
    let items = (0..<24).map { index in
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
    let client = try FestivalAPI(baseURL: try #require(URL(string: "http://127.0.0.1")), transport: transport)
    let selection = try #require(AKHostedPreferences(id: UUID()))
    let identity = try SelectedPlayerIdentity(
        searchResult: PlayerSearchResult(accountId: account, displayName: "Fixture Player")
    )
    selection.set(try JSONEncoder().encode(identity), forKey: SelectedPlayerIdentity.storageKey)
    let session = FestivalSession(factory: { client }, selectionStorage: selection)
    let defaults = try #require(AKHostedPreferences(id: UUID()))
    let center = NotificationsCenter(seenDefaults: defaults)
    await center.refresh(session: session)
    try #require(center.state == .loaded && center.notifications.count == 24)
    center.markSeen(center.notifications.map(\.id))
    let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil, surface: .sheet)
    return (AKNotificationsSheetController(context: context, center: center), center)
}

@MainActor
private func headingParityScroll(_ table: AKSheetsTable, to y: CGFloat) {
    table.scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
    table.scroll.reflectScrolledClipView(table.scroll.contentView)
    table.layoutSubtreeIfNeeded()
}

@MainActor
private func headingParityVisibleRow(
    _ table: AKSheetsTable, index: Int, id: String, window: NSWindow
) throws {
    let row = try #require(table.table.view(atColumn: 0, row: index, makeIfNecessary: false) as? AKSheetCell)
    let title = try #require(row.subviews.compactMap { $0 as? NSTextField }
        .first { $0.stringValue == "Fixture Anthem · Lead" })
    let rowFrame = table.table.rect(ofRow: index)
    let titleFrame = row.convert(title.bounds, from: title)
    #expect(table.scroll.contentView.bounds.contains(rowFrame))
    #expect(row.bounds.contains(titleFrame))
    #expect(!row.isHidden && row.layer?.mask == nil)
    let nodes = akJourneyReachableAX(table)
    let node = try #require(nodes.first { $0.id == id })
    #expect(node.role == "AXButton" && node.enabled && node.value == "Read")
    #expect(node.name.contains("Fixture Anthem"))
    #expect(!nodes.contains { $0.id == "fst.notifications.new" || $0.id == "fst.notifications.older" })
    let root = try #require(window.contentView)
    let frame = title.convert(title.bounds, to: root)
    let topFrame = CGRect(x: frame.minX, y: root.isFlipped ? frame.minY : root.bounds.height - frame.maxY,
                          width: frame.width, height: frame.height)
    let image = try akJourneyBitmap(window, name: "notification-heading-scroll-\(index)", reachableOnly: true)
    #expect(nativeHostedBrightSamples(in: topFrame, of: image, hostSize: root.bounds.size) > 0)
}

@MainActor
private func headingParityMaskedRows(
    _ table: AKSheetsTable, notifications: [AppNotification]
) throws -> (AKSheetCell, AKSheetCell) {
    let unreadRows: [AKSheetsRow] = notifications.map {
        .notification($0, true, "fst.notifications.row.\($0.id)")
    }
    table.setRows([.header("New", "fst.notifications.new")] + unreadRows)
    table.layoutSubtreeIfNeeded()
    let first = table.table.rect(ofRow: 1)
    let heading = table.table.rect(ofRow: 0).height
    headingParityScroll(table, to: first.maxY - heading + 1)
    let covered = try #require(table.table.view(atColumn: 0, row: 1, makeIfNecessary: true) as? AKSheetCell)
    let partial = try #require(table.table.view(atColumn: 0, row: 2, makeIfNecessary: true) as? AKSheetCell)
    try #require(covered.isHidden)
    try #require(!partial.isHidden && partial.layer?.mask != nil)
    return (covered, partial)
}

@MainActor
private final class HeadingParityReuseTable: NSTableView {
    let reusedCell: AKSheetCell

    init(cell: AKSheetCell) {
        reusedCell = cell
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func makeView(withIdentifier identifier: NSUserInterfaceItemIdentifier, owner: Any?) -> NSView? {
        #expect(identifier == reusedCell.identifier)
        return reusedCell
    }
}

// MARK: - Heading parity

/// A heading-free feed must not apply a phantom pinned-heading cut to its first row.
@MainActor
@Test(arguments: [false, true])
func akNotificationHeadingParity(unread: Bool) async throws {
    let session = try await akJourneySession(player: true)
    let defaults = try #require(AKHostedPreferences(id: UUID()))
    let center = NotificationsCenter(seenDefaults: defaults)
    await center.refresh(session: session)
    try #require(center.state == .loaded)
    let ids = center.notifications.map(\.id)
    try #require(ids == ["fixture-notif-1", "fixture-notif-2"])
    if !unread { center.markSeen(ids) }
    #expect(center.unreadCount == (unread ? 2 : 0))

    let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil, surface: .sheet)
    let sheet = AKNotificationsSheetController(context: context, center: center)
    let window = akJourneyWindow(sheet, size: CGSize(width: 620, height: 680))
    defer { window.close() }
    try await akJourneyAwait {
        sheet.view.layoutSubtreeIfNeeded()
        return akJourneyReachableAX(sheet.view).contains { $0.id == "fst.notifications.row.fixture-notif-1" }
    }
    let scroll = try #require(listScrollView(in: sheet.view))
    let table = try #require(scroll.documentView as? NSTableView)
    let index = unread ? 1 : 0
    let row = try #require(table.view(atColumn: 0, row: index, makeIfNecessary: false) as? AKSheetCell)
    let title = try #require(row.subviews.compactMap { $0 as? NSTextField }
        .first { $0.stringValue == "Fixture Pulse · Lead" })
    let titleFrame = row.convert(title.bounds, from: title)
    let rowFrame = table.rect(ofRow: index)
    let nodes = akJourneyReachableAX(sheet.view)
    let first = try #require(nodes.firstIndex { $0.id == "fst.notifications.row.fixture-notif-1" })
    let second = try #require(nodes.firstIndex { $0.id == "fst.notifications.row.fixture-notif-2" })
    #expect(first < second)
    #expect(nodes[first].role == "AXButton" && nodes[first].enabled)
    #expect(nodes[first].name.contains("Fixture Pulse") && nodes[first].value == (unread ? "Unread" : "Read"))
    #expect(scroll.contentView.bounds.contains(rowFrame))
    #expect(row.bounds.contains(titleFrame))
    if unread {
        let heading = try #require(nodes.firstIndex { $0.id == "fst.notifications.new" })
        #expect(nodes[heading].role == "AXHeading" && heading < first)
    } else {
        #expect(!nodes.contains { $0.id == "fst.notifications.new" || $0.id == "fst.notifications.older" })
        let visibleTitleTop = row.isFlipped ? titleFrame.minY : row.bounds.maxY - titleFrame.maxY
        if let mask = row.layer?.mask {
            let gradient = try #require(mask as? CAGradientLayer)
            let opaqueStart = try #require(gradient.locations?.last?.doubleValue)
            let maskedDepth = CGFloat(opaqueStart) * row.bounds.height
            #expect(visibleTitleTop >= maskedDepth,
                    "Title starts \(visibleTitleTop)pt from top, but mask extends \(maskedDepth)pt into row \(rowFrame)")
        }
    }
    _ = try akJourneyBitmap(window, name: "notification-heading-\(unread ? "unread" : "read")", reachableOnly: true)
}

/// A real all-read sheet stays unmasked and accessible after scrolling away and back.
@MainActor
@Test func akNotificationHeadingParityScrollsWithoutHeadings() async throws {
    let (sheet, center) = try await headingParityFeed()
    let window = akJourneyWindow(sheet, size: CGSize(width: 620, height: 440))
    defer { sheet.onSheetClose = nil; window.close() }
    let table = try #require(headingParityViews(sheet.view).compactMap { $0 as? AKSheetsTable }.first)
    try await akJourneyAwait { table.rows.count == 24 && table.table.numberOfRows == 24 }
    table.seen = nil
    let ids = center.notifications.map { "fst.notifications.row.\($0.id)" }
    sheet.view.layoutSubtreeIfNeeded()
    try headingParityVisibleRow(table, index: 0, id: ids[0], window: window)
    let initial = akJourneyReachableAX(table)
    let first = try #require(initial.firstIndex { $0.id == ids[0] })
    let second = try #require(initial.firstIndex { $0.id == ids[1] })
    #expect(first < second && initial[second].role == "AXButton" && initial[second].value == "Read")
    headingParityScroll(table, to: table.table.rect(ofRow: 12).minY)
    sheet.view.layoutSubtreeIfNeeded()
    #expect(table.scroll.contentView.bounds.minY > 0)
    try headingParityVisibleRow(table, index: 12, id: ids[12], window: window)
    headingParityScroll(table, to: 0)
    sheet.view.layoutSubtreeIfNeeded()
    try headingParityVisibleRow(table, index: 0, id: ids[0], window: window)
}

/// A real table transition from headed to heading-free rows remains visible and accessible.
@MainActor
@Test func akNotificationHeadingParityTransitionsWithoutHeadings() async throws {
    let (sheet, center) = try await headingParityFeed()
    let window = akJourneyWindow(sheet, size: CGSize(width: 620, height: 440))
    defer { sheet.onSheetClose = nil; window.close() }
    let table = try #require(headingParityViews(sheet.view).compactMap { $0 as? AKSheetsTable }.first)
    try await akJourneyAwait { table.rows.count == 24 && table.table.numberOfRows == 24 }
    table.seen = nil
    let notifications = center.notifications
    let readRows: [AKSheetsRow] = notifications.map {
        .notification($0, false, "fst.notifications.row.\($0.id)")
    }
    _ = try headingParityMaskedRows(table, notifications: notifications)
    sheet.view.layoutSubtreeIfNeeded()
    let headedAX = akJourneyReachableAX(table)
    #expect(headedAX.contains { $0.id == "fst.notifications.new" && $0.role == "AXHeading" })
    #expect(headedAX.contains { $0.id == "fst.notifications.row.\(notifications[1].id)" && $0.value == "Unread" })
    table.setRows(readRows)
    headingParityScroll(table, to: 0)
    sheet.view.layoutSubtreeIfNeeded()
    try headingParityVisibleRow(table, index: 0, id: "fst.notifications.row.\(notifications[0].id)", window: window)
}

/// The real masked cell is returned by a deterministic reuse source to the production delegate.
@MainActor
@Test func akNotificationHeadingParityReusesMaskedRowsWithoutHeadings() async throws {
    let (sheet, center) = try await headingParityFeed()
    let window = akJourneyWindow(sheet, size: CGSize(width: 620, height: 440))
    defer { sheet.onSheetClose = nil; window.close() }
    let table = try #require(headingParityViews(sheet.view).compactMap { $0 as? AKSheetsTable }.first)
    try await akJourneyAwait { table.rows.count == 24 && table.table.numberOfRows == 24 }
    table.seen = nil
    let notifications = center.notifications
    let (_, partial) = try headingParityMaskedRows(table, notifications: notifications)
    partial.prepareForReuse()
    #expect(!partial.isHidden && partial.layer?.mask == nil)

    let readRows: [AKSheetsRow] = notifications.map {
        .notification($0, false, "fst.notifications.row.\($0.id)")
    }
    table.setRows(readRows)
    headingParityScroll(table, to: 0)
    let reuseTable = HeadingParityReuseTable(cell: partial)
    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("heading-parity"))
    reuseTable.addTableColumn(column)
    let configured = try #require(table.tableView(reuseTable, viewFor: column, row: 0) as? AKSheetCell)
    #expect(configured === partial)
    configured.layoutSubtreeIfNeeded()
    #expect(!configured.isHidden && configured.layer?.mask == nil)
    #expect(configured.accessibilityIdentifier() == "fst.notifications.row.\(notifications[0].id)")
    #expect(configured.accessibilityRole() == .button && configured.accessibilityValue() as? String == "Read")
}
#endif
