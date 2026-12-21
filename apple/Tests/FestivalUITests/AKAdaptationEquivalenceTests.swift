#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Testing
@testable import FestivalUI

// MARK: - Native adaptation evidence

@MainActor
private func akAdaptationView(_ root: NSView, _ id: String) -> NSView? {
    if root.accessibilityIdentifier() == id { return root }
    return root.subviews.lazy.compactMap { akAdaptationView($0, id) }.first
}

@MainActor
private func akAdaptationFrame(_ view: NSView, in root: NSView) -> CGRect {
    view.convert(view.bounds, to: root)
}

@MainActor
private func akAdaptationTop(_ view: NSView, in root: NSView) -> CGFloat {
    root.bounds.height - akAdaptationFrame(view, in: root).maxY
}

// MARK: - Pager accessibility probe

@MainActor
private struct AKPagerProbeCell {
    let physical: Int
    let column: Int
    let row: NSTableRowView
    let cell: NSView
    let model: AKRankingRow?
}

/// Enumerates existing native rows without causing table realization.
@MainActor
private func akPagerProbeCells(_ table: AKRankingTable) -> [AKPagerProbeCell] {
    var result: [AKPagerProbeCell] = []
    table.enumerateAvailableRowViews { row, physical in
        for column in table.tableColumns.indices {
            guard let rawCell = row.view(atColumn: column) else { continue }
            guard let cell = rawCell as? NSView else {
                print("PAGER PROBE unexpected cell physical=\(physical) column=\(column) type=\(type(of: rawCell))")
                continue
            }
            let model = Mirror(reflecting: cell).descendant("model") as? AKRankingRow
            result.append(AKPagerProbeCell(physical: physical, column: column, row: row, cell: cell, model: model))
        }
    }
    return result
}

/// Reports raw attributes separately; they are not interchangeable with reachable stops.
@MainActor
private func akPagerProbeSnapshot(_ board: AKRankingsPage, window: NSWindow, label: String) {
    let table = board.table
    let clip = board.scroll.contentView
    func attribute(_ object: NSObject, _ key: String) -> Any? {
        object.responds(to: NSSelectorFromString(key)) ? object.value(forKey: key) : nil
    }
    func identity(_ object: NSObject) -> String {
        "\(type(of: object))@\(ObjectIdentifier(object))"
    }
    func describe(_ object: NSObject) -> String {
        let parent = (attribute(object, "accessibilityParent") as? NSObject).map(identity) ?? "nil"
        let id = attribute(object, "accessibilityIdentifier") as? String ?? ""
        return "\(identity(object)){id=\(id),parent=\(parent)}"
    }
    func array(_ object: NSObject, _ key: String) -> String {
        guard let value = attribute(object, key) else { return "nil" }
        guard let elements = value as? [Any] else { return "non-array:\(type(of: value))" }
        return elements.isEmpty ? "empty" : elements.map {
            ($0 as? NSObject).map(describe) ?? "non-object:\(type(of: $0))"
        }.joined(separator: ", ")
    }
    func text(_ object: NSObject, _ key: String) -> String {
        switch attribute(object, key) {
        case let value as String: value
        case let value as NSAttributedString: value.string
        case let value as NSNumber: value.stringValue
        default: ""
        }
    }
    print("PAGER PROBE \(label) table=\(identity(table)) window=\(identity(window)) "
          + "tableInRoot=\(table.convert(table.bounds, to: board.view)) "
          + "clipInRoot=\(clip.convert(clip.bounds, to: board.view)) visibleRect=\(table.visibleRect)")
    let cells = akPagerProbeCells(table)
    var physicalRows: [Int] = []
    table.enumerateAvailableRowViews { row, index in
        physicalRows.append(index)
        print("PAGER PROBE \(label) availableRow=\(index) \(identity(row)) window=\(row.window === window) "
              + "hidden=\(row.isHiddenOrHasHiddenAncestor) frame=\(row.frame)")
    }
    print("PAGER PROBE \(label) physicalRows=\(physicalRows.sorted())")
    for item in cells {
        let cell = item.cell
        let model = item.model
        print("PAGER PROBE \(label) physical=\(item.physical) column=\(item.column) "
              + "row=\(identity(item.row)) rowWindow=\(item.row.window === window) "
              + "rowHidden=\(item.row.isHiddenOrHasHiddenAncestor) rowFrame=\(item.row.frame) "
              + "cell=\(identity(cell)) cellWindow=\(cell.window === window) "
              + "cellHidden=\(cell.isHiddenOrHasHiddenAncestor) cellInRoot=\(cell.convert(cell.bounds, to: board.view)) "
              + "id=\(cell.accessibilityIdentifier()) modelID=\(model?.id ?? "<unavailable>") "
              + "modelIdentifier=\(model?.identifier ?? "<unavailable>") "
              + "role=\(String(describing: cell.accessibilityRole())) label=\(cell.accessibilityLabel() ?? "") "
              + "element=\(cell.isAccessibilityElement()) parent=\((attribute(cell, "accessibilityParent") as? NSObject).map(identity) ?? "nil")")
    }
    var ancestor: NSView? = table
    while let view = ancestor {
        print("PAGER PROBE \(label) ancestor=\(describe(view)) hidden=\(view.isHiddenOrHasHiddenAncestor) "
              + "navigation=\(array(view, "accessibilityChildrenInNavigationOrder")) "
              + "children=\(array(view, "accessibilityChildren"))")
        if view === board.view { break }
        ancestor = view.superview
    }
    print("PAGER PROBE \(label) AXRows=\(array(table, "accessibilityRows")) "
          + "AXVisibleRows=\(array(table, "accessibilityVisibleRows"))")
    print("PAGER PROBE \(label) reachable=\(akJourneyReachableAX(board.view))")
    var seen = Set<ObjectIdentifier>()
    func trace(_ object: NSObject, depth: Int) {
        let objectID = ObjectIdentifier(object)
        guard depth < 100 else {
            print("PAGER PROBE \(label) trace depth-limit \(describe(object))")
            return
        }
        guard seen.insert(objectID).inserted else {
            print("PAGER PROBE \(label) trace duplicate \(describe(object))")
            return
        }
        if let cell = object as? NSButtonCell, cell.isAccessibilityElement(),
           let button = cell.controlView as? NSButton, button.cell === cell {
            print("PAGER PROBE \(label) trace button-cell \(describe(cell)) -> \(describe(button))")
            trace(button, depth: depth + 1)
            return
        }
        if let view = object as? NSView, view.isHiddenOrHasHiddenAncestor {
            print("PAGER PROBE \(label) trace hidden \(describe(object))")
            return
        }
        print("PAGER PROBE \(label) trace visit depth=\(depth) \(describe(object))")
        if let proxy = (object as? NSButton)?.cell, proxy.isAccessibilityElement() {
            seen.insert(ObjectIdentifier(proxy))
        }
        let navigation = attribute(object, "accessibilityChildrenInNavigationOrder") as? [Any]
        let children = navigation ?? (attribute(object, "accessibilityChildren") as? [Any]) ?? []
        for child in children.compactMap({ $0 as? NSObject }) {
            let id = text(child, "accessibilityIdentifier")
            let name = text(child, "accessibilityLabel")
            let role = text(child, "accessibilityRole")
            if object is NSButton || object is NSScroller, !(child is NSView),
               id.isEmpty, name.isEmpty,
               ["AXButton", "AXCheckBox", "AXRadioButton", "AXDisclosureTriangle"].contains(role) {
                print("PAGER PROBE \(label) trace filtered-proxy \(describe(child))")
                continue
            }
            trace(child, depth: depth + 1)
        }
        if let nativeTable = object as? NSTableView, navigation == nil {
            let rows = (attribute(nativeTable, "accessibilityVisibleRows") as? [Any])
                ?? (attribute(nativeTable, "accessibilityRows") as? [Any]) ?? []
            for row in rows.compactMap({ $0 as? NSObject }) { trace(row, depth: depth + 1) }
        }
    }
    trace(board.view, depth: 0)
    print("PAGER PROBE \(label) diagnosticSubviews=\(akJourneyAX(board.view))")
}

/// Finds a freshly enumerated, correctly bound cell intersecting the actual clip.
@MainActor
private func akPagerProbeReady(_ board: AKRankingsPage, window: NSWindow, index: Int) -> Bool {
    guard board.table.rows.indices.contains(index) else { return false }
    let expected = board.table.rows[index]
    let clip = board.scroll.contentView
    return akPagerProbeCells(board.table).contains { item in
        item.cell.window === window && item.row.window === window
            && !item.cell.isHiddenOrHasHiddenAncestor && !item.row.isHiddenOrHasHiddenAncestor
            && item.cell.convert(item.cell.bounds, to: clip).intersects(clip.bounds)
            && item.row.frame.intersects(board.table.visibleRect)
            && item.model?.id == expected.id && item.cell.accessibilityIdentifier() == expected.identifier
            && item.cell.isAccessibilityElement()
    }
}

@MainActor
@Suite(.serialized)
struct AKAdaptationEquivalenceTests {
    @Test(arguments: [834.0, 744.0, 644.0, 643.0])
    func songsPortraitMatchesSignedIPadColumns(width: Double) {
        let layout = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: width, height: 1194), widthClass: .regular, heightClass: .regular, usesSidebarShell: true
        ))
        let columns = width >= 644 ? 2 : 1
        #expect(SongGridPolicy.columns(layout: layout) == columns)
        #expect(SongGridPolicy.columns(layout: layout.column(width: width)) == columns)
        #expect(SongGridPolicy.rows([1, 2, 3, 4, 5], columns: columns) == (columns == 2 ? [[1, 2], [3, 4], [5]] : [[1], [2], [3], [4], [5]]))
    }

    @Test(arguments: [2, 4])
    func flatHingeGridKeepsAnEvenNumberPerSide(count: Int) {
        #expect(HingeColumns.perSide(count: count) == .columns(count / 2))
        #expect(HingeColumns.perSide(count: 1, adaptiveMinimum: 210) == .fit(minimum: 210))
    }

    @Test func portraitSettingsPolicyStacksEvenWhenItsWidthCouldHoldTwoColumns() {
        #expect(WideColumns.count(size: CGSize(width: 860, height: 2_600)) == 1)
        #expect(WideColumns.count(size: CGSize(width: 860, height: 620)) == 2)
        #expect(WideColumns.readable(2, typeSize: .accessibility3) == 1)
    }

    @Test func nativeListHighlightsOnlyTheSelectedRow() async throws {
        let model = MacAppModel(session: try await akJourneySession(), storage: nil)
        let page = AKRivalsController(context: AKContext(model: model, navigator: nil, section: .rivals))
        let window = akJourneyWindow(page, size: CGSize(width: 620, height: 520))
        defer { window.close() }
        page.setGroups([AKRivalsGroup("fixture", title: "Fixture", items: [
            AKRivalsItem("fst.test.first", title: "First", action: {}),
            AKRivalsItem("fst.test.second", title: "Second", action: {}),
        ])])
        page.view.layoutSubtreeIfNeeded()
        let first = try #require(page.table.view(atColumn: 0, row: 1, makeIfNecessary: true) as? AKRivalsCell)
        let second = try #require(page.table.view(atColumn: 0, row: 2, makeIfNecessary: true) as? AKRivalsCell)
        #expect(!first.isCurrent && !second.isCurrent)
        page.selectedIndex = 0
        page.tableViewSelectionDidChange(Notification(name: Notification.Name("AKAdaptationSelection")))
        #expect(first.isCurrent && !second.isCurrent)
        page.selectedIndex = 1
        page.tableViewSelectionDidChange(Notification(name: Notification.Name("AKAdaptationSelection")))
        #expect(!first.isCurrent && second.isCurrent)
        page.selectedIndex = nil
        page.tableViewSelectionDidChange(Notification(name: Notification.Name("AKAdaptationSelection")))
        #expect(!first.isCurrent && !second.isCurrent)
        #expect(akJourneyAX(page.view).contains { $0.id == "fst.test.first" && $0.role == "AXButton" })
    }

    @Test(arguments: [false, true])
    func splitDividerIsDecorativeAndOnlyContrastDrawsAMidpoint(contrast: Bool) async throws {
        let model = MacAppModel(session: try await akJourneySession(), storage: nil)
        let stack = AKSectionStack(section: .rivals, context: AKContext(model: model, navigator: nil, section: .rivals))
        let window = akJourneyWindow(stack, size: CGSize(width: 1_100, height: 720))
        defer { window.close() }
        model.navigation.paths[.rivals] = [.rivalDetail(rivalId: "fixture-player-2", name: "Fixture Player 2", scope: nil)]
        stack.apply(width: 1_100)
        stack.view.layoutSubtreeIfNeeded()
        let pane = try #require(akAdaptationView(stack.view, "fst.split.trailing"))
        #expect(!pane.isHidden && pane.accessibilityRole() == .group)
        #expect(pane.accessibilityLabel() == "Detail")
        let midpoint = try #require(OnDemandSplitPolicy.geometry(.init(
            container: stack.view.bounds, isLandscape: true, isRegular: true
        )))
        let hinge = try #require(OnDemandSplitPolicy.geometry(.init(
            container: stack.view.bounds, isLandscape: true, isRegular: true,
            hinge: CGRect(x: 540, y: 0, width: 20, height: 720)
        )))
        #expect(OnDemandSplitPolicy.drawsDividerLine(midpoint, increasedContrast: contrast) == contrast)
        #expect(!OnDemandSplitPolicy.drawsDividerLine(hinge, increasedContrast: contrast))
        #expect(!akJourneyAX(stack.view).contains { $0.role == "AXSplitter" })
        if !AKLayout.increasedContrast {
            #expect(!stack.view.subviews.contains { $0.accessibilityIdentifier() == "fst.split.divider" })
        }
    }

    @Test(arguments: [false, true])
    func nativeSettingsGeneralColumnsAndPortraitStack(wide: Bool) async throws {
        let model = MacAppModel(session: try await akJourneySession(), storage: nil)
        let context = AKContext(model: model, navigator: nil, section: .settings, surface: .settingsWindow)
        let page = AKSettingsViewController(context: context, pane: .general)
        let size = CGSize(width: wide ? 1_100 : 680, height: wide ? 720 : 1_500)
        let window = akJourneyWindow(page, size: size)
        defer { window.close() }
        let motion = try #require(akAdaptationView(page.view, "fst.settings.reduce-motion"))
        let reset = try #require(akAdaptationView(page.view, "fst.settings.reset"))
        let motionFrame = akAdaptationFrame(motion, in: page.view)
        let resetFrame = akAdaptationFrame(reset, in: page.view)
        if wide {
            #expect(motionFrame.maxX < resetFrame.minX)
            #expect(motionFrame.maxX < page.view.bounds.midX)
            #expect(resetFrame.minX > page.view.bounds.midX)
        } else {
            #expect(abs(motionFrame.minX - resetFrame.minX) < 1)
            #expect(akAdaptationTop(reset, in: page.view) > akAdaptationTop(motion, in: page.view))
        }
        let nodes = akJourneyAX(page.view)
        #expect(nodes.contains { $0.id == "fst.settings.reduce-motion" && $0.role == "AXCheckBox" })
        #expect(nodes.contains { $0.id == "fst.settings.reset" && $0.role == "AXButton" })
        #expect(akJourneyNamedControls(nodes).isEmpty)
        _ = try akJourneyBitmap(window, name: "adaptation-settings-\(wide)")
    }

    @Test(arguments: [false, true], [false, true])
    func nativeSongBoardPagerRemainsBelowRowsAndNamesItsActions(band: Bool, reduceMotion: Bool) async throws {
        let session = try await akJourneySession(player: true)
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil, section: .songs)
        let board: AKRankingsPage = band
            ? AKSongBandLeaderboardViewController(context: context, song: song, type: BandType.duets.rawValue, page: 1, focus: nil,
                                                   reduceMotion: { reduceMotion })
            : AKSongLeaderboardViewController(context: context, song: song, instrument: .lead, page: 1, focus: false,
                                               reduceMotion: { reduceMotion })
        let window = akJourneyWindow(board, size: CGSize(width: 620, height: 740))
        defer { window.close() }
        let prefix = band ? "fst.song-band-leaderboard" : "fst.song-leaderboard"
        try await akJourneyAwait { board.table.rows.first?.rank == 1 && !board.pager.isHidden }
        let rows = try #require(akAdaptationView(board.view, "\(prefix).rows"))
        let next = try #require(akAdaptationView(board.pager, "\(prefix).page-next") as? NSButton)
        let previous = try #require(akAdaptationView(board.pager, "\(prefix).page-previous") as? NSButton)
        let page = try #require(akAdaptationView(board.pager, "\(prefix).page-info"))
        let hidden = NSButton(title: "Hidden probe", target: nil, action: nil)
        hidden.setAccessibilityIdentifier("fst.pager-probe.hidden")
        hidden.setAccessibilityElement(true)
        hidden.isHidden = true
        board.view.addSubview(hidden)
        let detached = NSButton(title: "Detached probe", target: nil, action: nil)
        detached.setAccessibilityIdentifier("fst.pager-probe.detached")
        detached.setAccessibilityElement(true)
        #expect(detached.window == nil)
        let mode = reduceMotion ? "reduced" : "motion"
        #expect(akAdaptationTop(board.pager, in: board.view) >= akAdaptationTop(rows, in: board.view))
        #expect(next.accessibilityLabel() == "Next Page" && next.isEnabled)
        #expect(previous.accessibilityLabel() == "Previous Page" && !previous.isEnabled)
        #expect(page.accessibilityRole() == .incrementor && page.accessibilityLabel() == "Page")
        #expect(page.accessibilityValue() as? String == "1 of 2")
        func awaitReady(_ index: Int, label: String) async -> Bool {
            do {
                try await akJourneyAwait { akPagerProbeReady(board, window: window, index: index) }
                akPagerProbeSnapshot(board, window: window, label: "\(label)-ready")
                return true
            } catch {
                print("PAGER PROBE \(label) readiness error: \(error)")
                akPagerProbeSnapshot(board, window: window, label: "\(label)-timeout")
                return false
            }
        }
        func checkPage(_ number: Int, rank: Int, name: String, previousEnabled: Bool, nextEnabled: Bool) async throws {
            try await akJourneyAwait {
                board.table.rows.first?.rank == rank
                    && page.accessibilityValue() as? String == "\(number) of 2"
            }
            let row = try #require(board.table.rows.first)
            #expect(row.name.contains(name))
            let label = "\(band ? "band" : "solo")-\(mode)-page\(number)"
            akPagerProbeSnapshot(board, window: window, label: "\(label)-before-realize")
            board.table.scrollToVisible(board.table.rectForRank(at: 0))
            _ = board.table.view(atColumn: 0, row: 0, makeIfNecessary: true)
            board.view.layoutSubtreeIfNeeded()
            akPagerProbeSnapshot(board, window: window, label: "\(label)-after-realize")
            let ready = await awaitReady(0, label: label)
            let image = try akJourneyBitmap(window, name: "probe-\(label)", reachableOnly: true)
            #expect(nativeHostedContent(image).inkFraction > 0)
            let nodes = akJourneyReachableAX(board.view)
            let rowNode = nodes.first { $0.id == row.identifier }
            #expect(rowNode?.role == "AXButton" && rowNode?.name.contains(name) == true)
            #expect(!nodes.contains { $0.id == "fst.pager-probe.hidden" || $0.id == "fst.pager-probe.detached" })
            let reachableRanks = nodes.compactMap { node in
                board.table.rows.firstIndex { $0.identifier == node.id }
            }
            #expect(reachableRanks == reachableRanks.sorted() && Set(reachableRanks).count == reachableRanks.count)
            let previousNode = try #require(nodes.first { $0.id == "\(prefix).page-previous" })
            let nextNode = try #require(nodes.first { $0.id == "\(prefix).page-next" })
            let pageNodes = nodes.filter { $0.id == "\(prefix).page-info" }
            #expect(previousNode.role == "AXButton" && previousNode.name == "Previous Page"
                && previousNode.enabled == previousEnabled)
            #expect(nextNode.role == "AXButton" && nextNode.name == "Next Page"
                && nextNode.enabled == nextEnabled)
            #expect(pageNodes.count == 1 && pageNodes.first?.role == "AXIncrementor"
                && pageNodes.first?.value == "\(number) of 2")
            #expect(akJourneyNamedControls(nodes).isEmpty)

            guard ready && number == 1 else { return }
            let last = board.table.rows.count - 1
            let lastRow = try #require(board.table.rows.last)
            try #require(last > 0 && !board.table.rectForRank(at: last).intersects(board.table.visibleRect),
                         "the hosted viewport did not provide an offscreen control")
            #expect(!nodes.contains { $0.id == lastRow.identifier })
            board.table.scrollToVisible(board.table.rectForRank(at: last))
            board.view.layoutSubtreeIfNeeded()
            akPagerProbeSnapshot(board, window: window, label: "\(label)-last-before-wait")
            let lastReady = await awaitReady(last, label: "\(label)-last")
            if lastReady {
                let lastNodes = akJourneyReachableAX(board.view)
                #expect(lastNodes.contains { $0.id == lastRow.identifier && $0.role == "AXButton"
                    && $0.name == lastRow.accessibilityLabel })
                let ordered = (board.table.accessibilityChildrenInNavigationOrder() ?? [])
                    .compactMap { ($0 as? NSView)?.accessibilityIdentifier() }
                let indices = ordered.compactMap { id in board.table.rows.firstIndex { $0.identifier == id } }
                #expect(indices.count == ordered.count && indices == indices.sorted()
                    && Set(indices).count == indices.count)
            }
            board.table.scrollToVisible(board.table.rectForRank(at: 0))
            board.view.layoutSubtreeIfNeeded()
            let firstReadyAgain = await awaitReady(0, label: "\(label)-return-first")
            if firstReadyAgain {
                let returned = akJourneyReachableAX(board.view)
                #expect(returned.contains { $0.id == row.identifier && $0.role == "AXButton" })
                #expect(!returned.contains { $0.id == lastRow.identifier })
            }
        }

        try akJourneyPress(next)
        try await checkPage(2, rank: 26, name: band ? "Band 26 Member A" : "Fixture Player 26",
                            previousEnabled: true, nextEnabled: false)
        try akJourneyPress(previous)
        try await checkPage(1, rank: 1, name: band ? "Band 1 Member A" : "Fixture Player 1",
                            previousEnabled: false, nextEnabled: true)
    }

    @Test func nativeCompeteLeaderboardsReadBeforeRivals() async throws {
        let session = try await akJourneySession(player: true)
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil, section: .compete)
        let page = AKCompeteController(context: context)
        let window = akJourneyWindow(page, size: CGSize(width: 1_000, height: 850))
        defer { window.close() }
        try await akJourneyAwait {
            page.table.numberOfRows > 1
                && (0..<page.table.numberOfRows).contains {
                    page.tableView(page.table, viewFor: nil, row: $0)?.accessibilityIdentifier() == "fst.rivals.section.rivals"
                }
                && akJourneyAX(page.view).contains { $0.id.hasPrefix("fst.compete.ranking.") }
        }
        let rows = (0..<page.table.numberOfRows).compactMap { page.tableView(page.table, viewFor: nil, row: $0) }
        let boards = try #require(rows.firstIndex { $0.accessibilityIdentifier() == "fst.rivals.section.leaderboards" })
        let rivals = try #require(rows.firstIndex { $0.accessibilityIdentifier() == "fst.rivals.section.rivals" })
        #expect(boards < rivals)
        #expect(rows[boards].accessibilityLabel() == "Leaderboards" && rows[rivals].accessibilityLabel() == "Rivals")
        #expect(rows[boards..<rivals].contains { $0.accessibilityIdentifier().hasPrefix("fst.compete.ranking.") })
        page.jump(to: "rivals")
        try await akJourneyAwait { akJourneyAX(page.view).contains { $0.id == "fst.rivals.section.rivals" } }
        #expect(akJourneyNamedControls(akJourneyAX(page.view)).isEmpty)
    }
}
#endif
