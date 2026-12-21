#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Foundation
import Testing
@testable import FestivalUI

// MARK: - Fixtures

private struct AKCardHistoryTransport: HTTPTransport {
    let upstream = URLSessionHTTPTransport()

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: { $0.lowercased().hasPrefix("x-fst-selected-") }) != true else {
            throw FestivalAPIError.forbiddenRequestHeader
        }
        guard url.path == "/api/player/fixture-player-1/history" else {
            return try await upstream.send(request)
        }
        let publication = try #require(request.value(forHTTPHeaderField: "X-FST-Publication-Id"))
        let entries = (1...6).map { day in
            """
            {"songId":"fixture-pulse","instrument":"Solo_Guitar","newScore":\(day * 100000),
             "newRank":\(7 - day),"accuracy":990000,"changedAt":"2024-01-0\(day)T00:00:00Z"}
            """
        }.joined(separator: ",")
        return HTTPResult(status: 200, data: Data("""
        {"accountId":"fixture-player-1","count":6,"history":[\(entries)]}
        """.utf8), headers: ["X-FST-Publication-Id": publication])
    }
}

@MainActor
private final class AKCardNavigator: AKNavigating {
    private var storedContext: AKContext?
    var context: AKContext {
        get { storedContext! }
        set { storedContext = newValue }
    }
    var pushed: [AppRoute] = []
    var details: [AppRoute] = []
    func push(_ route: AppRoute) { pushed.append(route) }
    func pop() {}
    func select(_ section: FestivalSection) {}
    func replaceTop(with route: AppRoute) {}
    func selectDetail(_ route: AppRoute) { details.append(route) }
    func closeDetail() -> Bool { false }
    func presentSheet(_ controller: NSViewController) {}
    func dismissSheet() {}
    func openSettings(_ pane: SettingsPane, topic: SettingsTopic?) {}
    func showLicenses() {}
    func presentPopover(_ controller: NSViewController, from anchor: AKPopoverAnchor) {}
}

@MainActor
private func akCardView(_ root: NSView, _ id: String) -> NSView? {
    if root.accessibilityIdentifier() == id { return root }
    return root.subviews.lazy.compactMap { akCardView($0, id) }.first
}

@MainActor
private func akCardAncestor(_ view: NSView) -> AKCardView? {
    var current = view.superview
    while let parent = current {
        if let card = parent as? AKCardView { return card }
        current = parent.superview
    }
    return nil
}

@MainActor
private func akCardIndex(_ nodes: [AKJourneyAXNode], _ id: String) throws -> Int {
    let matches = nodes.indices.filter { nodes[$0].id == id && nodes[$0].isElement }
    try #require(matches.count == 1, "\(id): \(matches)")
    return try #require(matches.first, "Missing AX stop \(id)")
}

@MainActor
private func akCardFields(_ view: NSView) -> [NSTextField] {
    let own = (view as? NSTextField).map { [$0] } ?? []
    return own + view.subviews.flatMap(akCardFields)
}

@MainActor
private func akCardImages(_ view: NSView) -> [NSImageView] {
    let own = (view as? NSImageView).map { [$0] } ?? []
    return own + view.subviews.flatMap(akCardImages)
}

@MainActor
private func akCardBandMember(_ root: NSView, _ name: String) throws -> (field: NSTextField, icons: [NSImageView]) {
    let field = try #require(akCardFields(root).first { $0.stringValue == name })
    let line = try #require(field.superview as? NSStackView)
    return (field, akCardImages(line))
}

@MainActor
private func akCardBandBelow(_ root: NSView, _ first: CGRect, _ second: CGRect) -> Bool {
    root.isFlipped ? first.maxY <= second.minY + 1 : first.minY >= second.maxY - 1
}

@MainActor
private func akCardBandEntry() throws -> PlayerBandEntry {
    try JSONDecoder().decode(PlayerBandEntry.self, from: Data("""
    {"bandId":"fixture-associated","teamKey":"fixture-associated-team","bandType":"Band_Duets","appearanceCount":42,
     "members":[{"accountId":"first","displayName":"First Member","instruments":["Solo_Guitar","Solo_Bass"]},
                {"accountId":"second","displayName":"Second Member","instruments":["Solo_Drums"]}]}
    """.utf8))
}

@MainActor
private func akCardBandIcons(_ icons: [NSImageView], _ instruments: [Instrument]) throws {
    #expect(icons.count == instruments.count)
    for (icon, instrument) in zip(icons, instruments) {
        let expected = try #require(InstrumentIcon.menuPlatformImage(for: instrument, keyboard: false, side: 22))
        #expect(icon.image?.tiffRepresentation == expected.tiffRepresentation)
        #expect(!icon.isAccessibilityElement())
    }
}

/// Check the actual mounted rows, not their intrinsic sizes or a detached layout probe.
@MainActor
private func akCheckGroupedRows(_ identifiers: [String], before action: NSButton) throws {
    let card = try #require(akCardAncestor(action))
    var previous: CGRect?
    for id in identifiers {
        let row = try #require(akCardView(card, id))
        // AppKit text fields extend their frame two points past each aligned edge.
        let frame = row.convert(row.alignmentRect(forFrame: row.bounds), to: card)
        #expect(frame.height >= 48 && abs(frame.width - card.bounds.width) <= 1)
        if let previous { #expect(abs(previous.maxY - frame.minY) <= 1) }
        previous = frame
    }
    let last = try #require(previous)
    let inset = FestivalGroupCardMetrics.actionInset
    let frame = action.convert(action.bounds, to: card)
    #expect(frame.minY >= last.maxY && frame.height >= 48)
    #expect(abs(frame.width + 2 * inset - card.bounds.width) <= 1)
    #expect(abs(frame.maxY + inset - card.bounds.height) <= 1)
}

// MARK: - Grouped native content

@MainActor
@Suite(.serialized)
struct AKCardParityTests {
    @Test func profileBandGroupsExposeRowsAndActionsInOrderAndRouteByAXPress() async throws {
        let session = try await akJourneySession()
        let navigator = AKCardNavigator()
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: navigator, section: .statistics)
        navigator.context = context
        let page = AKPlayerProfileController(context: context, accountId: "fixture-player-1", displayName: "Fixture Player 1")
        let window = akJourneyWindow(page, size: CGSize(width: 1024, height: 750))
        defer { window.close() }
        try await akJourneyAwait { akCardView(page.view, "fst.player.bands.group.quads") != nil }

        for width in [CGFloat(1024), 420, 1024] {
            page.preferredContentSize = NSSize(width: width, height: 750)
            window.setContentSize(page.preferredContentSize)
            window.layoutIfNeeded()
            page.view.layoutSubtreeIfNeeded()
            try #require(page.view.bounds.width == width)
            let nodes = akJourneyAX(page.view, includeSubviews: false)
            let section = try akCardIndex(nodes, "fst.player.bands.heading")
            let all = try akCardIndex(nodes, "fst.player.bands-link")
            let duos = try akCardIndex(nodes, "fst.player.bands.group.duos.heading")
            let trios = try akCardIndex(nodes, "fst.player.bands.group.trios.heading")
            let quads = try akCardIndex(nodes, "fst.player.bands.group.quads.heading")
            #expect(section < all && all < duos && duos < trios && trios < quads)
            #expect([section, duos, trios, quads].allSatisfy { nodes[$0].role == "AXHeading" && !nodes[$0].name.isEmpty })
            #expect(nodes[all].role == "AXButton" && nodes[all].name == "View All")
            let groupFrames = try ["duos", "trios", "quads"].map { key in
                let view = try #require(akCardView(page.view, "fst.player.bands.group.\(key)"))
                return view.convert(view.bounds, to: page.view)
            }
            if width == 1024 {
                #expect(groupFrames[0].maxX < groupFrames[1].minX)
                #expect(abs(groupFrames[0].maxY - groupFrames[1].maxY) < 1)
                #expect(abs(groupFrames[0].minX - groupFrames[2].minX) < 1)
                #expect(abs(groupFrames[0].width - groupFrames[2].width) < 1)
            } else {
                #expect(groupFrames.allSatisfy { $0.width >= width - 60 })
                #expect(groupFrames[0].minY > groupFrames[1].maxY && groupFrames[1].minY > groupFrames[2].maxY)
            }
            for (group, first, last) in [
                ("duos", "fixture-band-1", "fixture-pband-duo-6"),
                ("trios", "fixture-pband-trio-1", "fixture-pband-trio-6"),
                ("quads", "fixture-pband-quad-1", "fixture-pband-quad-4"),
            ] {
                let groupView = try #require(akCardView(page.view, "fst.player.bands.group.\(group)"))
                let card = try #require(akCardView(groupView, "fst.player.bands.card.\(group)") as? AKCardView)
                let count = group == "quads" ? 4 : 6
                var previous = try akCardIndex(nodes, "fst.player.bands.group.\(group).heading")
                var bottom: CGFloat = 0
                for number in 1...count {
                    let key = number == 1 ? first : "fixture-pband-\(group.dropLast())-\(number)"
                    let id = "fst.player.bands.row.\(key)"
                    let index = try akCardIndex(nodes, id)
                    let control = try #require(akCardView(card, id) as? NSButton)
                    let frame = control.convert(control.bounds, to: card)
                    #expect(index > previous && nodes[index].enabled && nodes[index].role == "AXButton")
                    #expect(nodes[index].value == "12 songs together" && !nodes[index].name.isEmpty)
                    #expect(nodes[index].name == control.accessibilityLabel())
                    #expect(control.accessibilityHelp() == "Opens band")
                    #expect(abs(frame.minY - bottom) <= 1 && abs(frame.width - card.bounds.width) <= 1)
                    #expect(frame.height >= 48)
                    previous = index
                    bottom = frame.maxY
                }
                let row = try #require(akCardView(groupView, "fst.player.bands.row.\(first)") as? NSButton)
                let lastRow = try #require(akCardView(groupView, "fst.player.bands.row.\(last)") as? NSButton)
                let rowIndex = try akCardIndex(nodes, "fst.player.bands.row.\(first)")
                let lastIndex = try akCardIndex(nodes, "fst.player.bands.row.\(last)")
                #expect(nodes[rowIndex].role == "AXButton" && !nodes[rowIndex].name.isEmpty)
                #expect(nodes[rowIndex].value == "12 songs together" && rowIndex <= lastIndex)
                let rowFrame = row.convert(row.bounds, to: groupView)
                let lastFrame = lastRow.convert(lastRow.bounds, to: groupView)
                #expect(rowFrame.width > 0 && rowFrame.height >= 28)
                #expect(groupView.bounds.insetBy(dx: -1, dy: -1).contains(rowFrame))
                if first != last { #expect(!rowFrame.intersects(lastFrame)) }
                if group != "quads" {
                    let id = "fst.player.bands.view-all.\(group)"
                    let button = try #require(akCardView(groupView, id) as? AKViewAllButton)
                    let index = try akCardIndex(nodes, id)
                    #expect(lastIndex < index && nodes[index].role == "AXButton")
                    #expect(nodes[index].name.hasPrefix("View All") && nodes[index].name.contains(group == "duos" ? "Duos" : "Trios"))
                    #expect(button.bounds.height >= 48)
                    let frame = button.convert(button.bounds, to: groupView)
                    #expect(groupView.bounds.insetBy(dx: -1, dy: -1).contains(frame))
                    #expect(!frame.intersects(lastFrame))
                    let inset = FestivalGroupCardMetrics.actionInset
                    let actionFrame = button.convert(button.bounds, to: card)
                    #expect(abs(actionFrame.maxY + inset - card.bounds.maxY) <= 1)
                    #expect(abs(actionFrame.width + 2 * inset - card.bounds.width) <= 1)
                } else {
                    #expect(akCardView(groupView, "fst.player.bands.view-all.quads") == nil)
                    #expect(abs(bottom - card.bounds.height) <= 1)
                }
            }
        }
        let viewAll = try #require(akCardView(page.view, "fst.player.bands.view-all.duos") as? NSButton)
        #expect(viewAll.accessibilityPerformPress())
        #expect(navigator.pushed == [.playerBands(accountId: "fixture-player-1", displayName: "Fixture Player 1", group: .duos)])
        let allBands = try #require(akCardView(page.view, "fst.player.bands-link") as? NSButton)
        #expect(allBands.accessibilityPerformPress())
        #expect(navigator.pushed.last == .playerBands(accountId: "fixture-player-1", displayName: "Fixture Player 1"))
        let row = try #require(akCardView(page.view, "fst.player.bands.row.fixture-band-1") as? NSButton)
        #expect(row.accessibilityPerformPress())
        let route = try #require(navigator.pushed.last)
        guard case let .band(bandId, _, bandType, teamKey) = route else {
            Issue.record("Band row did not push Band Detail")
            return
        }
        #expect(bandId == "fixture-band-1" && bandType == "Band_Duets" && teamKey == "fixture-team-1")
    }

    @Test(arguments: [CGFloat(1), 1.75])
    func bandPreviewKeepsEachMembersInstrumentsAndOneActionAtNativeSizes(scale: CGFloat) throws {
        let entry = try akCardBandEntry()
        var opened = 0
        let row = AKProfileUI.bandPreviewRow(entry, scale: scale) { opened += 1 }
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 250))
        host.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            row.topAnchor.constraint(equalTo: host.topAnchor),
        ])
        let window = nativeHostedWindow(host, size: CGSize(width: 420, height: 250))
        defer { window.close() }
        row.layoutSubtreeIfNeeded()
        let first = try akCardBandMember(row, "First Member")
        let second = try akCardBandMember(row, "Second Member")
        try akCardBandIcons(first.icons, [.lead, .bass])
        try akCardBandIcons(second.icons, [.drums])
        let firstFrame = first.field.convert(first.field.bounds, to: row)
        let secondFrame = second.field.convert(second.field.bounds, to: row)
        #expect(abs(firstFrame.minX - secondFrame.minX) < 1)
        #expect(akCardBandBelow(row, firstFrame, secondFrame))
        for member in [first, second] {
            var previous: CGRect?
            for icon in member.icons {
                let frame = icon.convert(icon.bounds, to: row)
                let name = member.field.convert(member.field.alignmentRect(forFrame: member.field.bounds), to: row)
                if scale == 1 { #expect(frame.minX >= name.maxX) }
                else {
                    if let previous {
                        #expect(frame.minX >= previous.maxX && abs(frame.midY - previous.midY) < 1)
                    } else {
                        #expect(abs(frame.minX - name.minX) < 1, "icon \(frame), name \(name)")
                    }
                    #expect(akCardBandBelow(row, name, frame))
                }
                previous = frame
                #expect(row.bounds.insetBy(dx: -1, dy: -1).contains(frame))
            }
        }
        let count = try #require(akCardFields(row).first { $0.stringValue == "42 songs together" })
        #expect(akCardBandBelow(row, secondFrame, count.convert(count.bounds, to: row)))
        #expect(row.bounds.height >= 48 && row.bounds.height >= AKProfileUI.bandRowHeight(entry, width: 420, scale: scale) - 5)
        let stops = akJourneyAX(row).filter { $0.isElement && !$0.name.isEmpty }
        #expect(stops.map(\.id) == ["fst.player.bands.row.fixture-associated"])
        #expect(stops.first?.name == "First Member + Second Member" && stops.first?.value == "42 songs together")
        #expect(stops.first?.role == "AXButton" && stops.first?.enabled == true)
        #expect(row.accessibilityPerformPress() && opened == 1)
        if scale == 1 {
            window.setContentSize(NSSize(width: 170, height: 250))
            host.frame.size = NSSize(width: 170, height: 250)
            host.layoutSubtreeIfNeeded()
            row.layoutSubtreeIfNeeded()
            #expect(abs(row.bounds.width - 170) < 1)
            let narrow = try akCardBandMember(row, "Second Member")
            let icon = try #require(narrow.icons.first)
            let name = narrow.field.convert(narrow.field.alignmentRect(forFrame: narrow.field.bounds), to: row)
            let iconFrame = icon.convert(icon.bounds, to: row)
            #expect(abs(name.minX - iconFrame.minX) < 1 && akCardBandBelow(row, name, iconFrame), "icon \(iconFrame), name \(name)")
            #expect(AKProfileUI.bandRowHeight(entry, width: 170, scale: scale) > AKProfileUI.bandRowHeight(entry, width: 420, scale: scale))
        }
    }

    @Test func playerBandsTableUsesTheSameMemberAssociationCountAndAdaptiveSizing() async throws {
        let session = try await akJourneySession()
        let navigator = AKCardNavigator()
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: navigator, section: .statistics)
        navigator.context = context
        let page = AKPlayerBandsController(context: context, accountId: "fixture-player-1", displayName: "Fixture Player 1",
                                           group: .all, textScale: 1.75)
        let window = akJourneyWindow(page, size: CGSize(width: 420, height: 750))
        defer { window.close() }
        try await akJourneyAwait { page.selectionCount > 0 && akCardView(page.view, "fst.player-bands.row.fixture-band-1") != nil }
        let scroll = try #require(page.view.subviews.compactMap { $0 as? NSScrollView }.first)
        let table = try #require(scroll.documentView as? NSTableView)
        let row = try #require(table.view(atColumn: 0, row: 0, makeIfNecessary: true))
        let first = try akCardBandMember(row, "fixture-team-1 Member 0")
        let second = try akCardBandMember(row, "fixture-team-1 Member 1")
        try akCardBandIcons(first.icons, [.lead])
        try akCardBandIcons(second.icons, [.bass])
        let firstName = first.field.convert(first.field.bounds, to: row)
        let secondName = second.field.convert(second.field.bounds, to: row)
        #expect(abs(firstName.minX - secondName.minX) < 1 && akCardBandBelow(row, firstName, secondName))
        for member in [first, second] {
            let icon = try #require(member.icons.first)
            let name = member.field.convert(member.field.bounds, to: row)
            #expect(akCardBandBelow(row, name, icon.convert(icon.bounds, to: row)))
        }
        #expect(row.accessibilityIdentifier() == "fst.player-bands.row.fixture-band-1")
        #expect(row.accessibilityLabel() == "fixture-team-1 Member 0 + fixture-team-1 Member 1")
        #expect(row.accessibilityValue() as? String == "12 songs together")
        #expect(row.accessibilityHelp() == "Opens band")
        #expect(akCardFields(row).contains { $0.stringValue == "12 songs together" })
        #expect(akJourneyAX(row).filter { $0.isElement && !$0.name.isEmpty }.map(\.id) == ["fst.player-bands.row.fixture-band-1"])
        #expect(row.bounds.height >= 100)
        #expect(abs(row.bounds.height - table.frameOfCell(atColumn: 0, row: 0).height) <= 1)
        #expect(row.accessibilityPerformPress())
        #expect(navigator.pushed.last == .band(bandId: "fixture-band-1", name: "fixture-team-1 Member 0 + fixture-team-1 Member 1",
                                              bandType: "Band_Duets", teamKey: "fixture-team-1"))
    }

    @Test func emptyBandGroupsReadTheirHeadingBeforeTheEmptyState() async throws {
        let session = try await akJourneySession()
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil, section: .statistics)
        let page = AKPlayerProfileController(context: context, accountId: "fixture-player-2", displayName: "Fixture Player 2")
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 750))
        defer { window.close() }
        try await akJourneyAwait { akCardView(page.view, "fst.player.bands.empty.quads") != nil }
        let nodes = akJourneyAX(page.view, includeSubviews: false)
        for group in ["duos", "trios", "quads"] {
            let heading = try akCardIndex(nodes, "fst.player.bands.group.\(group).heading")
            let empty = try akCardIndex(nodes, "fst.player.bands.empty.\(group)")
            #expect(heading < empty && nodes[heading].role == "AXHeading")
            #expect(nodes[empty].role == "AXStaticText"
                && nodes[empty].name == "No Bands Yet, Band lineups will appear here once this player posts band scores.")
            #expect(akCardView(page.view, "fst.player.bands.view-all.\(group)") == nil)
        }
    }

    @Test func scoreHistoryCardReadsChartThenRowsThenActionAndOpensByAXPress() async throws {
        let origin = try await RivalsMockService.shared.baseURL()
        let client = try FestivalAPI(baseURL: origin, transport: AKCardHistoryTransport())
        let identity = try SelectedPlayerIdentity(searchResult: PlayerSearchResult(accountId: "fixture-player-1", displayName: "Fixture Player 1"))
        let session = FestivalSession(factory: { client }, selectionStorage: nil, debugSelectedPlayer: identity)
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let navigator = AKCardNavigator()
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: navigator, section: .songs)
        navigator.context = context
        let page = AKSongDetailPage(song: song, context: context)
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 750))
        defer { window.close() }
        try await akJourneyAwait { akCardView(page.view, "fst.song-detail.history.view-all") != nil }

        for width in [CGFloat(900), 420] {
            page.preferredContentSize = NSSize(width: width, height: 750)
            window.setContentSize(page.preferredContentSize)
            window.layoutIfNeeded()
            page.view.layoutSubtreeIfNeeded()
            try #require(page.view.bounds.width == width)
            let nodes = akJourneyAX(page.view, includeSubviews: false)
            let chartIndex = try akCardIndex(nodes, "fst.song-detail.history.chart")
            let rowIndex = try akCardIndex(nodes, "fst.song-detail.history.row.0")
            let actionIndex = try akCardsAction(nodes, "fst.song-detail.history.view-all",
                                                "View All Scores", "View All Scores, Lead Score History")
            let heading = try akCardIndex(nodes, "fst.song-detail.history.heading")
            #expect(heading < chartIndex && chartIndex < rowIndex && rowIndex < actionIndex)
            let indices = try (0..<SongScoreHistoryModel.listLimit).map {
                try akCardIndex(nodes, "fst.song-detail.history.row.\($0)")
            }
            #expect(indices == indices.sorted() && indices.allSatisfy { $0 > chartIndex && $0 < actionIndex })
            for (index, position) in indices.enumerated() {
                #expect(nodes[position].role == "AXStaticText")
                #expect(nodes[position].name.hasSuffix("best score") == (index == 0))
            }
            #expect(nodes[chartIndex].role == "AXImage" && nodes[chartIndex].name == "Lead score and accuracy history")
            #expect(nodes[chartIndex].value.contains("percent"))
            #expect(nodes[actionIndex].role == "AXButton" && nodes[actionIndex].name == "View All Scores, Lead Score History")
            let chart = try #require(akCardView(page.view, "fst.song-detail.history.chart"))
            let row = try #require(akCardView(page.view, "fst.song-detail.history.row.0"))
            let action = try #require(akCardView(page.view, "fst.song-detail.history.view-all") as? AKViewAllButton)
            try akCheckGroupedRows(indices.map { nodes[$0].id }, before: action)
            let card = try #require(akCardAncestor(action))
            #expect(akCardAncestor(chart) === card && akCardAncestor(row) === card)
            let frame = action.convert(action.bounds, to: card)
            #expect(action.bounds.height >= 48 && card.bounds.insetBy(dx: -1, dy: -1).contains(frame))
            #expect(!frame.intersects(row.convert(row.bounds, to: card)))
            let chartImage = try nativeHostedImage(chart)
            #expect(nativeHostedBrightSamples(in: chart.bounds, of: chartImage, hostSize: chart.bounds.size) > 0)
            let preview = try #require(akCardView(page.view, "fst.song-detail.leaderboard.Solo_Guitar") as? AKViewAllButton)
            let top = try akCardIndex(nodes, "fst.song-detail.card-header.Solo_Guitar")
            let full = try akCardsAction(nodes, "fst.song-detail.leaderboard.Solo_Guitar",
                                         "View Full Leaderboard", "View Full Leaderboard, Lead")
            let rows = (1...10).map { "fst.song-detail.preview-row.Solo_Guitar.fixture-player-\($0)" }
            let stops = try rows.map { try akCardIndex(nodes, $0) }
            #expect(stops == stops.sorted() && stops.allSatisfy {
                $0 > top && $0 < full && nodes[$0].enabled && nodes[$0].role == "AXButton"
            })
            #expect(nodes[stops[0]].name.hasPrefix("Your rank"))
            try akCheckGroupedRows(rows, before: preview)
        }
        let action = try #require(akCardView(page.view, "fst.song-detail.history.view-all") as? NSButton)
        #expect(action.accessibilityPerformPress())
        #expect(navigator.details == [.playerHistory(song, .lead)])
    }

    @Test func rankHistoryPointsRemainChronologicalAndControlsTrackThePage() throws {
        let points = (1...28).map {
            AKProfileHistory.Point(date: String(format: "2026-02-%02d", $0), rank: $0, value: Double($0 * 1000), total: 100)
        }
        let chart = AKProfileHistory(points: points, identifier: "fst.test.card-history")
        let window = nativeHostedWindow(chart, size: CGSize(width: 340, height: 200))
        defer { window.close() }
        chart.layoutSubtreeIfNeeded()
        let latest = akJourneyAX(chart, includeSubviews: false)
        let last = try #require(latest.first { $0.id == "fst.test.card-history.2026-02-28" })
        #expect(last.isElement && last.role == "AXStaticText" && !last.name.isEmpty)
        #expect(last.value.contains("28") && last.value.contains(28_000.formatted()))
        let pointIDs = latest.map(\.id).filter { $0.hasPrefix("fst.test.card-history.2026-02-") }
        #expect(pointIDs == pointIDs.sorted() && pointIDs.last == last.id)
        let frames = latest.filter { pointIDs.contains($0.id) }.map(\.frame)
        #expect(frames.count > 1 && frames.allSatisfy { $0.width > 0 && $0.height > 0 })
        for (first, next) in zip(frames, frames.dropFirst()) {
            #expect(first.maxX <= next.minX + 0.5 && first.midY == next.midY)
        }
        let bitmap = try nativeHostedImage(chart)
        #expect(nativeHostedBrightSamples(in: chart.bounds, of: bitmap, hostSize: chart.bounds.size) > 0)
        let older = try #require(akCardView(chart, "fst.test.card-history.older") as? NSButton)
        let newer = try #require(akCardView(chart, "fst.test.card-history.newer") as? NSButton)
        #expect(older.isEnabled && !newer.isEnabled)
        #expect(!newer.accessibilityPerformPress())
        #expect(older.accessibilityPerformPress())
        let previous = akJourneyAX(chart, includeSubviews: false)
        #expect(!previous.contains { $0.id == last.id })
        #expect(newer.isEnabled && previous.contains { $0.id.hasPrefix("fst.test.card-history.2026-02-") })
        #expect(newer.accessibilityPerformPress())
        #expect(akJourneyAX(chart, includeSubviews: false).contains { $0.id == last.id && $0.isElement })
        #expect(!newer.isEnabled)
    }
}
#endif
