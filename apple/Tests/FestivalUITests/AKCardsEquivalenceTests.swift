#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import Foundation
import QuartzCore
import Testing
@testable import FestivalUI

// MARK: - Native card fixtures

private struct AKCardsHistoryTransport: HTTPTransport {
    let upstream = URLSessionHTTPTransport()

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: { $0.lowercased().hasPrefix("x-fst-selected-") }) != true else {
            throw FestivalAPIError.forbiddenRequestHeader
        }
        guard url.path == "/api/player/fixture-player-1/history" else { return try await upstream.send(request) }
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
private final class AKCardsColorSwatch: NSView {
    override func draw(_ dirtyRect: NSRect) {
        BrandTokens.accentPurple.nsColor.setFill()
        NSBezierPath(rect: bounds).fill()
        super.draw(dirtyRect)
    }
}

@MainActor
private func akCardsView(_ root: NSView, _ id: String) -> NSView? {
    if root.accessibilityIdentifier() == id { return root }
    return root.subviews.lazy.compactMap { akCardsView($0, id) }.first
}

@MainActor
private func akCardsOverviewRows(_ page: AKLeaderboardsViewController) throws -> [NSView] {
    page.view.layoutSubtreeIfNeeded()
    let table = try #require(akCardsView(page.view, "fst.leaderboards.instrument:Solo_Guitar.rows") as? AKRankingTable)
    return try (0..<3).map { try akCardsCell(table, $0) }
}

@MainActor
private func akCardsOverviewReady(_ table: AKRankingTable) -> Bool {
    guard table.rows.count == 3 else { return false }
    return (0..<3).allSatisfy { index in
        guard let row = table.view(atColumn: 0, row: index, makeIfNecessary: true) else { return false }
        return row.accessibilityIdentifier() == table.rows[index].identifier && row.isAccessibilityElement()
    }
}

@MainActor
private func akCardsIndex(_ nodes: [AKJourneyAXNode], _ id: String) throws -> Int {
    try #require(nodes.firstIndex { $0.id == id }, "Missing \(id)")
}

@MainActor
private func akCardsBetween(_ nodes: [AKJourneyAXNode], _ heading: Int, _ action: Int) throws -> ArraySlice<AKJourneyAXNode> {
    try #require(heading < action, "Heading \(heading) must precede action \(action)")
    return nodes[(heading + 1)..<action]
}

/// The action is a single named, enabled, unselected button, not a second loose label.
@MainActor
func akCardsAction(_ nodes: [AKJourneyAXNode], _ id: String, _ title: String, _ name: String, selected: Bool = false) throws -> Int {
    let matches = nodes.filter { $0.isElement && $0.id == id }
    try #require(matches.count == 1, "\(id): \(matches)")
    let action = try #require(nodes.firstIndex { $0.isElement && $0.id == id }, "Missing \(id)")
    #expect(nodes[action].role == "AXButton" && nodes[action].name == name)
    #expect(nodes[action].name.hasPrefix(title) && nodes[action].enabled && nodes[action].selected == selected)
    #expect(nodes.filter { $0.isElement && $0.name == name }.count == 1)
    #expect(!nodes.contains { $0.isElement && $0.role == "AXStaticText" && $0.name == title })
    return action
}

/// Exercises the common native action's label at larger text without global preferences.
@MainActor
private func akCardsActionScale(_ button: AKViewAllButton, _ scale: CGFloat) throws {
    button.layoutSubtreeIfNeeded()
    let font = try #require(button.attributedTitle.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
    #expect(abs(font.pointSize - NSFont.preferredFont(forTextStyle: .body).pointSize * scale) < 0.1)
    #expect(font.fontDescriptor.symbolicTraits == NSFont.systemFont(ofSize: font.pointSize, weight: .semibold).fontDescriptor.symbolicTraits)
    #expect(button.bounds.height >= 48 && button.bounds.width >= 44)
    #expect(button.isAccessibilityElement() && button.accessibilityRole() == .button)
}

/// The common card ends at the same inset as its real action, after its last row.
@MainActor
private func akCardsActionGeometry(_ button: AKViewAllButton) throws {
    var parent = button.superview
    while let view = parent, !(view is AKCardView) { parent = view.superview }
    guard let card = parent else { return }
    let stack = try #require(button.superview as? NSStackView)
    let index = try #require(stack.arrangedSubviews.firstIndex(of: button))
    let prior = try #require(stack.arrangedSubviews.indices.contains(index - 1) ? stack.arrangedSubviews[index - 1] : nil)
    let last = prior.convert(prior.bounds, to: card)
    let frame = button.convert(button.bounds, to: card)
    let inset = FestivalGroupCardMetrics.actionInset
    #expect(abs(frame.minY - last.maxY - inset) <= 1)
    #expect(abs(frame.minX - inset) <= 1 && abs(card.bounds.maxX - frame.maxX - inset) <= 1)
    #expect(abs(card.bounds.maxY - frame.maxY - inset) <= 1)
    #expect(card.bounds.insetBy(dx: -1, dy: -1).contains(frame))
}

/// The real overview card owns the native table and each flush row, then its inset action.
@MainActor
private func akCardsOverviewGeometry(_ page: AKLeaderboardsViewController, _ button: NSButton) throws {
    page.view.layoutSubtreeIfNeeded()
    let card = try #require(akCardsView(page.view, "fst.leaderboards.card.Solo_Guitar"))
    let table = try #require(akCardsView(card, "fst.leaderboards.instrument:Solo_Guitar.rows") as? AKRankingTable)
    let rows = try akCardsOverviewRows(page)
    let frames = rows.map { $0.convert($0.bounds, to: card) }
    let action = button.convert(button.bounds, to: card)
    let tableFrame = table.convert(table.bounds, to: card)
    #expect(abs(tableFrame.minX - card.bounds.minX) <= 1 && abs(tableFrame.maxX - card.bounds.maxX) <= 1)
    #expect(frames.allSatisfy { $0.height >= 48 && abs($0.minX - tableFrame.minX) <= 1
        && abs($0.maxX - tableFrame.maxX) <= 1 })
    #expect(frames.allSatisfy { $0.width >= card.bounds.width - 1 })
    #expect(frames.allSatisfy { $0.width >= action.width + 2 * FestivalGroupCardMetrics.actionInset - 1 })
    #expect(zip(frames, frames.dropFirst()).allSatisfy { upper, lower in
        abs(upper.minX - lower.minX) <= 0.5 && abs(upper.width - lower.width) <= 0.5
            && lower.minY - upper.maxY >= -0.5 && lower.minY - upper.maxY <= FestivalLeadingHairline.height + 0.5
    })
    let last = try #require(frames.last)
    #expect(action.minY >= last.maxY - 0.5 && action.height >= 48)
    #expect(abs(action.minY - last.maxY - FestivalGroupCardMetrics.actionInset) <= 1)
    #expect(abs(action.minX - card.bounds.minX - FestivalGroupCardMetrics.actionInset) <= 1)
    #expect(abs(card.bounds.maxX - action.maxX - FestivalGroupCardMetrics.actionInset) <= 1)
    #expect(abs(card.bounds.maxY - action.maxY - FestivalGroupCardMetrics.actionInset) <= 1)
    #expect(card.bounds.insetBy(dx: -1, dy: -1).contains(action))
}

@MainActor
private func akCardsColor(_ image: CGImage, x: Int, y: Int) throws -> NSColor {
    try #require(NSBitmapImageRep(cgImage: image).colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
}

@MainActor
private func akCardsSceneColor(_ image: CGImage, root: NSView, point: NSPoint) throws -> NSColor {
    let x = Int(point.x * CGFloat(image.width) / root.bounds.width)
    let y = Int((root.bounds.height - point.y) * CGFloat(image.height) / root.bounds.height)
    return try akCardsColor(image, x: x, y: y)
}

/// Hosts a real native view with an optional outer page margin.
/// - Parameters:
///   - view: The native view under test.
///   - width: The host width in points.
///   - height: The host height in points.
///   - inset: The horizontal page margin.
/// - Returns: The retained, offscreen native window.
@MainActor
private func akCardsHost(_ view: NSView, width: CGFloat, height: CGFloat = 650, inset: CGFloat = 0) -> NSWindow {
    let controller = NSViewController()
    controller.view = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
    view.translatesAutoresizingMaskIntoConstraints = false
    controller.view.addSubview(view)
    NSLayoutConstraint.activate([
        view.leadingAnchor.constraint(equalTo: controller.view.leadingAnchor, constant: inset),
        view.trailingAnchor.constraint(equalTo: controller.view.trailingAnchor, constant: -inset),
        view.topAnchor.constraint(equalTo: controller.view.topAnchor),
    ])
    if view is NSScrollView {
        view.bottomAnchor.constraint(equalTo: controller.view.bottomAnchor).isActive = true
    }
    let window = akJourneyWindow(controller, size: CGSize(width: width, height: height))
    controller.view.layoutSubtreeIfNeeded()
    return window
}

/// Hosts the real ranking table with an explicit local motion preference.
/// - Parameters:
///   - identifier: The native board or test identifier.
///   - width: The native column width.
///   - scale: The font scale for native row layout.
///   - reduced: Whether row entrances are suppressed.
/// - Returns: The table, enclosing scroll and retained window.
@MainActor
private func akCardsTable(_ identifier: String = "fst.test.cards.rows", width: CGFloat = 520, scale: CGFloat = 1,
                          reduced: Bool = true) -> (AKRankingTable, NSScrollView, NSWindow) {
    let table = AKRankingTable(identifier: identifier, title: "Cards", textScale: scale, reduceMotion: { reduced })
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: 650))
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.scrollerStyle = .overlay
    scroll.documentView = table
    table.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
    let window = akCardsHost(scroll, width: width)
    scroll.layoutSubtreeIfNeeded()
    table.sizeLastColumnToFit()
    return (table, scroll, window)
}

@MainActor
private func akCardsCell(_ table: AKRankingTable, _ index: Int) throws -> NSView {
    try #require(table.view(atColumn: 0, row: index, makeIfNecessary: true))
}

@MainActor
private func akCardsFields(_ cell: NSView) -> [NSTextField] {
    cell.subviews.compactMap { $0 as? NSTextField }
}

@MainActor
private func akCardsNestedFields(_ cell: NSView) -> [NSTextField] {
    cell.subviews.flatMap { child in
        (child as? NSTextField).map { [$0] } ?? akCardsNestedFields(child)
    }
}

@MainActor
private func akCardsScore(_ rank: Int, _ name: String, _ score: Int, selected: Bool = false,
                          season: Int? = 8) -> AKRankingRow {
    AKRankingRow.score(LeaderboardEntry(accountId: "cards-\(rank)", displayName: name, score: score, rank: rank,
        localRank: nil, accuracy: 980_000, isFullCombo: false, stars: 5, season: season, difficulty: 3),
        selected: selected) {}
}

@MainActor
private func akCardsRank(_ index: Int, _ name: String, selected: Bool = false) -> AKRankingRow {
    AKRankingRow(id: "cards-rank-\(index)", rank: index == 1 ? 9 : index == 2 ? 10 : 1_234,
                 name: name, songs: "4 of 8 songs", value: "120,000", detail: nil, selected: selected) {}
}

/// Builds native history rows from their actual wire shape.
/// - Parameter scores: The score and optional accuracy for each row.
/// - Returns: The decoded history entries.
@MainActor
private func akCardsHistory(_ scores: [(Int, Int?)]) throws -> [ScoreHistoryEntry] {
    let rows = scores.map { score, accuracy in
        """
        {"songId":"fixture-pulse","instrument":"Solo_Guitar","newScore":\(score),"newRank":4,
         "accuracy":\(accuracy.map(String.init) ?? "null"),"isFullCombo":false,"season":8,
         "changedAt":"2026-02-08T00:00:00Z"}
        """
    }
    return try JSONDecoder().decode([ScoreHistoryEntry].self, from: Data("[\(rows.joined(separator: ","))]".utf8))
}

/// Builds a native song-band row with independently named members.
/// - Parameters:
///   - rank: The band's stable rank.
///   - name: The first member's display name.
/// - Returns: A real band row model decoded from fixture wire data.
@MainActor
private func akCardsBand(_ rank: Int, _ name: String) throws -> AKRankingRow {
    let data = Data("""
    {"bandId":"cards-band-\(rank)","bandType":"Band_Duets","teamKey":"cards-team-\(rank)",
     "members":[{"accountId":"member-\(rank)","displayName":"\(name)","instruments":["Solo_Guitar"]},
                {"accountId":"partner-\(rank)","displayName":"Partner","instruments":["Solo_Bass"]}],
     "score":900000,"rank":\(rank),"accuracy":980000,"isFullCombo":false,"stars":5,"season":8,
     "difficulty":3,"percentile":0.1}
    """.utf8)
    return AKRankingRow.songBand(try JSONDecoder().decode(SongBandLeaderboardEntry.self, from: data), selected: false) {}
}

@MainActor
private func akCardsContext(_ session: FestivalSession, navigator: AKStateNavigator? = nil, section: FestivalSection = .songs) -> AKContext {
    let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: navigator, section: section,
                            visibleInstruments: [.lead, .bass])
    navigator?.context = context
    return context
}

// MARK: - Native grouped cards

@MainActor
@Suite(.serialized)
struct AKCardsEquivalenceTests {
    @Test(arguments: [false, true])
    func boardCardsArriveTogetherAndExposeRealRows(reduced: Bool) async throws {
        for identifier in ["fst.song-leaderboard.rows", "fst.full-rankings.rows", "fst.song-band-leaderboard.rows"] {
            let (table, scroll, window) = akCardsTable(identifier, width: 520, reduced: reduced)
            defer { window.close() }
            table.wantsLayer = true
            let clock = try #require(table.layer)
            clock.timeOffset = clock.convertTime(CACurrentMediaTime(), from: nil)
            clock.speed = 0
            table.setRows((1...3).map { akCardsRank($0, "Player \($0)", selected: $0 == 2) })
            scroll.layoutSubtreeIfNeeded()
            let cells = try (0..<3).map { try akCardsCell(table, $0) }
            let frames = cells.map { $0.convert($0.bounds, to: table) }
            #expect(frames.allSatisfy { $0.width > 450 && $0.height >= 48 })
            #expect(Set(frames.map(\.minX)).count == 1 && Set(frames.map(\.width)).count == 1)
            let rects = (0..<3).map { table.rect(ofRow: $0) }
            #expect(zip(frames, rects).allSatisfy { abs($0.midY - $1.midY) < 1 })
            if table.isFlipped {
                #expect(frames[0].minY < frames[1].minY && frames[1].minY < frames[2].minY)
            } else {
                #expect(frames[0].minY > frames[1].minY && frames[1].minY > frames[2].minY)
            }
            #expect(cells.map { $0.accessibilityIdentifier() } == (1...3).map { "fst.rankings.row.cards-rank-\($0)" })
            #expect(cells[1].accessibilityLabel()?.hasPrefix("Your rank") == true)
            #expect(cells.allSatisfy { $0.accessibilityRole() == .button })
            let fades = cells.map { $0.layer?.animation(forKey: AKNativeEntrance.key) as? CABasicAnimation }
            if reduced {
                #expect(fades.allSatisfy { $0 == nil })
                #expect(cells.allSatisfy { $0.isAccessibilityElement() })
            } else {
                let animations = try fades.map { try #require($0) }
                let starts = animations.map(\.beginTime)
                #expect((starts.max() ?? 0) - (starts.min() ?? 0) < 0.02, "\(identifier): \(starts)")
                #expect(starts.allSatisfy { $0 > 0 })
                #expect(animations.allSatisfy {
                    $0.keyPath == "opacity" && $0.fromValue as? NSNumber == 0 && $0.toValue as? NSNumber == 1
                        && abs($0.duration - FestivalFadeIn.duration) < 0.000_001
                })
            }
            try await akJourneyAwait { cells.allSatisfy { $0.isAccessibilityElement() } }
        }
    }

    @Test(arguments: [CGFloat(1), 1.75], [nil as Bool?, false, true])
    func actualBoardsKeepNamedRowsAndActionsInRankOrder(scale: CGFloat, preference: Bool?) async throws {
        let suite = "fst.tests.board-motion.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(preference ?? false, forKey: "fst.accessibility.reduceMotion")
        let inputs = preference.map { _ in AKLayout.DisplayInputs(defaults: defaults) }
        try await AKLayout.$displayInputs.withValue(inputs) {
            try await checkBoardEntrances(scale: scale, preference: preference)
        }
    }

    /// Check native board entrances without replacing the controller's motion policy.
    private func checkBoardEntrances(scale: CGFloat, preference: Bool?) async throws {
        let session = try await akBoardRowsFixtureSession()
        for kind in [AKBoardRowsBoard.solo, .full, .songBand] {
            let board = try await kind.controller(session, scale: scale)
            let window = akJourneyWindow(board, size: CGSize(width: 520, height: 700))
            defer { window.close() }
            board.table.wantsLayer = true
            let clock = try #require(board.table.layer)
            clock.timeOffset = clock.convertTime(CACurrentMediaTime(), from: nil)
            clock.speed = 0
            let motionOff = preference ?? AKLayout.reduceMotion
            if preference == nil {
                #expect(motionOff == (NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                    || UserDefaults.standard.bool(forKey: "fst.accessibility.reduceMotion")))
            }
            try await akJourneyAwait {
                board.view.layoutSubtreeIfNeeded()
                guard board.table.rows.count >= 3 else { return false }
                return (0..<3).allSatisfy { board.table.view(atColumn: 0, row: $0, makeIfNecessary: true) != nil }
            }
            let cells = try (0..<3).map { try akCardsCell(board.table, $0) }
            #expect(cells.map { $0.accessibilityIdentifier() } == (1...3).map(kind.rowID))
            let animations = cells.map { $0.layer?.animation(forKey: AKNativeEntrance.key) as? CABasicAnimation }
            if motionOff {
                #expect(animations.allSatisfy { $0 == nil }, "\(kind): no native entrance in Reduce Motion")
                #expect(cells.allSatisfy { $0.isAccessibilityElement() }, "\(kind): initial rows are reachable in Reduce Motion")
            } else {
                #expect(cells.allSatisfy { !$0.isAccessibilityElement() }, "\(kind): the loaded native card is still waiting")
                let fades = try animations.map { try #require($0) }
                let starts = fades.map(\.beginTime)
                #expect((starts.max() ?? 0) - (starts.min() ?? 0) < 0.02, "\(kind): \(starts)")
                #expect(starts.allSatisfy { $0 > 0 })
                #expect(fades.allSatisfy {
                    $0.keyPath == "opacity" && $0.fromValue as? NSNumber == 0 && $0.toValue as? NSNumber == 1
                        && abs($0.duration - FestivalFadeIn.duration) < 0.000_001
                })
            }
            #expect(cells.allSatisfy { $0.bounds.height >= 48 && $0.accessibilityRole() == .button && $0.accessibilityLabel()?.isEmpty == false })
            #expect(cells.map(\.frame.width).allSatisfy { abs($0 - cells[0].frame.width) < 1 })
            #expect(zip(board.table.rows.map(\.rank), board.table.rows.dropFirst().map(\.rank)).allSatisfy { first, next in
                guard let first, let next else { return false }; return first < next
            })
            if kind == .full, preference == true {
                #expect(motionOff == AKLayout.reduceMotion, "Full's native controller follows the actual system/app policy")
            }
            try await akJourneyAwait { cells.allSatisfy { $0.isAccessibilityElement() } }
            let nodes = akJourneyAX(board.view, includeSubviews: false).filter { $0.isElement && $0.id.hasPrefix(kind.rowPrefix) }
            #expect(nodes.prefix(3).map(\.id) == (1...3).map(kind.rowID))
            #expect(nodes.prefix(3).allSatisfy { $0.role == "AXButton" && !$0.name.isEmpty && !$0.name.contains("fst.") })
        }
    }

    @Test(arguments: [false, true])
    func nativeRankingNameTypographyAndGeometry(selected: Bool) throws {
        let long = "GingerNINZ-IN_JPN The Extremely Long Display Name Of Doom"
        for width in [CGFloat(520), 820] {
            let (table, _, window) = akCardsTable(width: width)
            defer { window.close() }
            table.setRows([akCardsRank(1, "Short", selected: selected), akCardsRank(2, long, selected: selected)])
            table.layoutSubtreeIfNeeded()
            let cells = try (0..<2).map { try akCardsCell(table, $0) }
            let fields = cells.map(akCardsFields)
            #expect(fields[1][1].stringValue == long && fields[0][1].stringValue == "Short")
            #expect(fields[1][1].frame.width <= cells[1].bounds.width)
            #expect(fields[1][1].frame.maxX <= cells[1].bounds.maxX)
            #expect(cells[1].accessibilityLabel()?.contains(long) == true)
            #expect(fields[0][1].font?.fontDescriptor.symbolicTraits.contains(.bold) == selected)
            #expect(fields[1][1].font?.fontDescriptor.symbolicTraits.contains(.bold) == selected)
            #expect(abs(cells[0].bounds.height - cells[1].bounds.height) < 1)
            #expect(cells.allSatisfy { $0.bounds.height >= 48 })
        }
    }

    @Test(arguments: [CGFloat(390), 820])
    func nativeScoreColumnsAlignNamesAndScores(width: CGFloat) throws {
        let (table, _, window) = akCardsTable(width: width)
        defer { window.close() }
        table.setRows([akCardsScore(9, "Name 9", 99_800), akCardsScore(10, "Name 10", 1_234_567),
                       akCardsScore(1_234, "Name 1234", 708_315, selected: true)])
        table.layoutSubtreeIfNeeded()
        let cells = try (0..<3).map { try akCardsCell(table, $0) }
        let fields = cells.map(akCardsFields)
        #expect(fields.allSatisfy { $0.count == 5 })
        #expect(Set(fields.map { $0[1].frame.minX }).count == 1)
        #expect(Set(fields.map { $0[3].frame.maxX }).count == 1)
        #expect(fields[0][3].stringValue == "99,800" && fields[1][3].stringValue == "1,234,567")
        #expect(fields[2][3].stringValue == "708,315")
        #expect(cells.map { $0.accessibilityLabel() }.allSatisfy { $0?.isEmpty == false })
        #expect(Set(cells.compactMap { $0.accessibilityIdentifier() }).count == 3)
        #expect(cells[2].accessibilityLabel()?.contains("Your rank") == true)
        let nodes = akJourneyAX(table).filter(\.isElement)
        let widest = try #require(nodes.first { $0.id == cells[1].accessibilityIdentifier() })
        #expect(nodes.filter { $0.name == "1,234,567" }.isEmpty)
        #expect(nodes.filter { $0.name.components(separatedBy: ", ").filter { $0 == "1,234,567" }.count == 1 }.map(\.id) == [widest.id])
        let pinned = try #require(nodes.first { $0.id == cells[2].accessibilityIdentifier() })
        #expect(pinned.name.hasPrefix("Your rank, \(RankingFormatting.ordinal(1_234)),"))
        #expect(nodes.filter { $0.name == "#1,234" || $0.name == RankingFormatting.ordinal(1_234) }.isEmpty)
        #expect(nodes.filter { $0.name.hasPrefix("Your rank,") }.map(\.id) == [pinned.id])
        #expect(cells[2].accessibilityChildren()?.isEmpty != false)
        #expect(cells.allSatisfy { $0.bounds.height >= 48 })
        if width == 820 { #expect(fields.allSatisfy { $0[4].stringValue.contains("Season 8") }) }
    }

    @Test(arguments: [false, true])
    func nativeLongScoreNameFitsAndAccessibilityGrows(selected: Bool) throws {
        let long = "GingerNINZ-IN_JPN The Extremely Long Display Name Of Doom"
        var heights: [CGFloat] = []
        for scale in [CGFloat(1), 1.75] {
            let (table, _, window) = akCardsTable(width: 390, scale: scale)
            defer { window.close() }
            table.setRows([akCardsScore(5, "uwphe", 118_633), akCardsScore(10, long, 118_633, selected: selected)])
            table.layoutSubtreeIfNeeded()
            let short = try akCardsCell(table, 0)
            let row = try akCardsCell(table, 1)
            let name = try #require(akCardsFields(row).first { $0.stringValue == long })
            #expect(name.frame.maxX <= row.bounds.maxX && name.frame.minX >= row.bounds.minX)
            #expect(row.bounds.width <= 390 && row.accessibilityLabel()?.contains(long) == true)
            #expect(abs(row.bounds.height - short.bounds.height) < 1)
            let (shortTable, _, shortWindow) = akCardsTable(width: 390, scale: scale)
            defer { shortWindow.close() }
            shortTable.setRows([akCardsScore(5, "uwphe", 118_633)])
            shortTable.layoutSubtreeIfNeeded()
            let shortOnly = try akCardsCell(shortTable, 0)
            if scale == 1.75 { #expect(row.bounds.height > shortOnly.bounds.height && row.bounds.height > 48) }
            heights.append(row.bounds.height)
        }
        #expect(heights[1] > heights[0])
    }

    @Test(arguments: [CGFloat(1), 1.2, 1.75])
    func nativeNarrowRankingRowsFitTheirLongSelectedName(scale: CGFloat) throws {
        let long = "GingerNINZ-IN_JPN The Extremely Long Display Name Of Doom"
        let (table, _, window) = akCardsTable("fst.full-rankings.rows", width: 140, scale: scale)
        defer { window.close() }
        table.setRows([akCardsRank(1, "Short"), akCardsRank(2, long, selected: true)])
        table.layoutSubtreeIfNeeded()
        let row = try akCardsCell(table, 1)
        let fields = akCardsFields(row)
        let name = try #require(fields.first { $0.stringValue == long })
        #expect(row.bounds.width <= 140 && row.bounds.height > 48)
        #expect(name.frame.minX >= row.bounds.minX && name.frame.maxX <= row.bounds.maxX)
        #expect(fields[3].frame.maxX <= row.bounds.maxX && fields[3].stringValue == "120,000")
        #expect(row.accessibilityLabel()?.contains(long) == true && row.accessibilityRole() == .button)
        if scale > 1 {
            let (ordinary, _, ordinaryWindow) = akCardsTable("fst.full-rankings.rows", width: 140)
            defer { ordinaryWindow.close() }
            ordinary.setRows([akCardsRank(1, "Short"), akCardsRank(2, long, selected: true)])
            ordinary.layoutSubtreeIfNeeded()
            let ordinaryRow = try akCardsCell(ordinary, 1)
            #expect(row.bounds.height > ordinaryRow.bounds.height)
        }
    }

    @Test func nativeHistoryColumnsKeepActualScoresAndOneStopPerRow() throws {
        let entries = try akCardsHistory([(99_800, 980_000), (1_234_567, 991_200), (708_315, nil)])
        for scale in [CGFloat(1), 1.75] {
            let width: CGFloat = scale == 1 ? 620 : 390
            let (table, _, window) = akCardsTable("fst.history.rows", width: width, scale: scale)
            defer { window.close() }
            table.setRows(entries.enumerated().map { index, entry in
                AKRankingRow.history(entry, index: index, best: index == 1)
            })
            table.layoutSubtreeIfNeeded()
            let cells = try (0..<3).map { try akCardsCell(table, $0) }
            let fields = cells.map(akCardsFields)
            #expect(cells.map { $0.accessibilityIdentifier() } == (0..<3).map { "fst.history.row.\($0)" })
            #expect(cells.allSatisfy { $0.accessibilityRole() == .staticText && $0.bounds.height >= 48 && $0.bounds.maxX <= width })
            #expect(Set(cells.compactMap { $0.accessibilityLabel() }).count == 3)
            for (index, entry) in entries.enumerated() {
                #expect(cells[index].accessibilityLabel()?.contains("score \(entry.newScore.formatted())") == true)
            }
            #expect(cells[1].accessibilityLabel()?.hasSuffix(", best score") == true)
            #expect(cells[2].accessibilityLabel()?.contains("accuracy") == false)
            let scores = fields.map { $0[3] }
            #expect(scores.map(\.stringValue) == entries.map { $0.newScore.formatted() })
            #expect(Set(scores.map(\.frame.maxX)).count == 1, "score column at \(scale): \(scores.map(\.frame))")
            let nodes = akJourneyAX(table).filter { $0.isElement }
            let ids = (0..<3).map { "fst.history.row.\($0)" }
            #expect(nodes.filter { $0.id.hasPrefix("fst.history.row.") }.map(\.id) == ids)
            for id in ids { #expect(nodes.filter { $0.id == id }.count == 1) }
            #expect(nodes.filter { !$0.name.isEmpty && $0.id != "fst.history.rows" }.map(\.id) == ids)
            #expect(nodes.filter { $0.name == "1,234,567" }.isEmpty)
            let frames = try ids.map { id in
                try #require(nativeHostedAccessibilityFrame(id, in: table), "\(scale), \(id)")
            }
            #expect(frames.allSatisfy { $0.height >= 48 })
            #expect(zip(frames, frames.dropFirst()).allSatisfy { $0.minY < $1.minY })
        }
    }

    @Test func nativeSongAndBandRowsReflowTogetherAtNarrowWidths() throws {
        let long = "GingerNINZ-IN_JPN The Extremely Long Display Name Of Doom"
        let short = "Band Member"
        for (width, rows) in [
            (CGFloat(360), [akCardsScore(1, "Row 1", 99_800), akCardsScore(3, long, 708_315, selected: true)]),
            (CGFloat(520), [akCardsScore(1, "Row 1", 99_800), akCardsScore(3, long, 708_315, selected: true)]),
            (900, [akCardsScore(1, "Row 1", 99_800), akCardsScore(3, long, 708_315, selected: true)]),
            (520, [akCardsScore(1, "Row 1", 99_800), akCardsScore(3, "Row 3", 708_315, selected: true)]),
        ] {
            let (table, _, window) = akCardsTable("fst.song-leaderboard.rows", width: width)
            defer { window.close() }
            table.setRows(rows)
            table.layoutSubtreeIfNeeded()
            let cells = try (0..<2).map { try akCardsCell(table, $0) }
            #expect(abs(cells[0].bounds.height - cells[1].bounds.height) < 1)
            if width == 900 || rows[1].name == "Row 3" { #expect(cells.allSatisfy { $0.bounds.height == 48 }) }
            if width <= 520 && rows[1].name == long {
                #expect(cells.allSatisfy { $0.bounds.height > 48 })
                let fields = akCardsFields(cells[1])
                #expect(fields[1].frame.maxY <= fields[0].frame.minY)
                #expect(abs(fields[0].frame.midY - fields[3].frame.midY) <= 1)
                #expect(fields[1].frame.minX <= fields[0].frame.minX + 1)
                if width == 360 { #expect(fields[1].frame.height > 30) }
            }
            #expect(cells[1].accessibilityLabel()?.contains(rows[1].name) == true)
        }
        let (rankings, _, rankWindow) = akCardsTable("fst.full-rankings.rows", width: 820)
        defer { rankWindow.close() }
        rankings.setRows([akCardsRank(1, "Short"), akCardsRank(2, "Other")])
        rankings.layoutSubtreeIfNeeded()
        let (scores, _, scoreWindow) = akCardsTable("fst.song-leaderboard.rows", width: 820)
        defer { scoreWindow.close() }
        scores.setRows([akCardsScore(1, "Short", 99_800), akCardsScore(2, "Other", 99_700)])
        scores.layoutSubtreeIfNeeded()
        #expect(rankings.tableView(rankings, heightOfRow: 0) == scores.tableView(scores, heightOfRow: 0))
        #expect(rankings.tableView(rankings, heightOfRow: 0) == 48)
        for width in [CGFloat(370), 820] {
            let (table, _, window) = akCardsTable("fst.full-rankings.rows", width: width)
            defer { window.close() }
            table.setRows([akCardsRank(1, "Player One"), akCardsRank(2, "Player One", selected: true)])
            table.layoutSubtreeIfNeeded()
            let plain = try akCardsCell(table, 0), selected = try akCardsCell(table, 1)
            #expect(plain.bounds.height == 48 && selected.bounds.height == plain.bounds.height)
            #expect(selected.accessibilityLabel()?.hasPrefix("Your rank") == true)
        }
        var heights: [CGFloat] = []
        for (width, name) in [(CGFloat(420), long), (820, long), (420, short), (820, short)] {
            let (table, _, window) = akCardsTable("fst.song-band-leaderboard.rows", width: width)
            defer { window.close() }
            table.setRows([try akCardsBand(1, "Band Member"), try akCardsBand(3, name)])
            table.layoutSubtreeIfNeeded()
            let rows = try (0..<2).map { try akCardsCell(table, $0) }
            let field = try #require(akCardsNestedFields(rows[1]).first { !$0.isHiddenOrHasHiddenAncestor && $0.stringValue.contains(name) })
            #expect(field.frame.maxX <= rows[1].bounds.maxX && rows[1].accessibilityLabel()?.contains(name) == true,
                    "\(width), \(name): \(field.frame) vs \(rows[1].bounds)")
            #expect(rows[1].bounds.height >= 48)
            heights.append(rows[1].bounds.height)
        }
        #expect(heights[0] > heights[1], "\(heights)")
    }

    @Test func nativeUngroupedRankingSelectionKeepsRoundedCorners() throws {
        let (table, _, window) = akCardsTable("fst.test.cards.ungrouped", width: 520)
        defer { window.close() }
        table.setRows([akCardsRank(1, "First"), akCardsRank(2, "Selected", selected: true)])
        table.layoutSubtreeIfNeeded()
        let row = try akCardsCell(table, 1)
        let image = try nativeHostedImage(row)
        let bitmap = NSBitmapImageRep(cgImage: image)
        let corner = try #require(bitmap.colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB))
        let inside = try #require(bitmap.colorAt(x: image.width / 20, y: image.height / 2)?.usingColorSpace(.sRGB))
        #expect(inside.blueComponent - inside.greenComponent > corner.blueComponent - corner.greenComponent + 0.05)
        #expect(row.accessibilityLabel()?.hasPrefix("Your rank") == true)
    }

    @Test(arguments: [false, true], [CGFloat(1), 1.75])
    func nativeGroupedCardActionHasTheExactHeightAndOpaqueSurface(action: Bool, scale: CGFloat) throws {
        let rows = (0..<3).map { _ -> NSView in
            let row = NSView()
            row.heightAnchor.constraint(equalToConstant: 48).isActive = true
            return row
        }
        let button = action ? AKViewAllButton("View All", identifier: "fst.test.cards.action", name: "View All, Cards",
                                              textScale: scale) {} : nil
        let card = AKCardView.grouped(rows, action: button)
        card.surfaceSettings = { (false, false, false, false) }
        let window = akCardsHost(card, width: 320, height: 300, inset: 20)
        defer { window.close() }
        if let button { try akCardsActionScale(button, scale) }
        let height = action ? CGFloat(3 * 48 + 68) : 3 * 48
        #expect(abs(card.bounds.height - height) <= 1)
        if let button {
            try akCardsActionGeometry(button)
            let root = try #require(window.contentView)
            #expect(button.bounds.height >= 48 && button.accessibilityLabel() == "View All, Cards")
            #expect(abs(button.frame.minX - FestivalGroupCardMetrics.actionInset) <= 1)
            #expect(abs(card.bounds.maxX - button.frame.maxX - FestivalGroupCardMetrics.actionInset) <= 1)
            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                window.appearance = NSAppearance(named: appearance)
                card.surfaceSettings = { (false, false, false, false) }
                let swatch = AKCardsColorSwatch(frame: NSRect(x: 0, y: 0, width: 48, height: 48))
                swatch.heightAnchor.constraint(equalToConstant: 48).isActive = true
                let reference = akCardsHost(swatch, width: 48, height: 48)
                defer { reference.close() }
                reference.appearance = window.appearance
                let expectedImage = try nativeHostedImage(swatch)
                let purple = try akCardsColor(expectedImage, x: expectedImage.width / 2, y: expectedImage.height / 2)
                root.layer?.backgroundColor = BackdropPresentation.baseColor
                root.needsDisplay = true
                root.layoutSubtreeIfNeeded()
                let image = try nativeHostedImage(button)
                let colors = try [image.width / 8, image.width / 4].map {
                    try akCardsColor(image, x: $0, y: image.height / 2)
                }
                #expect(colors.allSatisfy {
                    $0.alphaComponent > 0.99 && abs($0.redComponent - purple.redComponent) < 0.08
                        && abs($0.greenComponent - purple.greenComponent) < 0.08
                        && abs($0.blueComponent - purple.blueComponent) < 0.08
                })
                let marginPoint = card.convert(NSPoint(x: 5, y: button.frame.midY), to: root)
                let outerPoint = NSPoint(x: 10, y: marginPoint.y)
                let normal = try nativeHostedImage(root)
                let normalMargin = try akCardsSceneColor(normal, root: root, point: marginPoint)
                let normalOuter = try akCardsSceneColor(normal, root: root, point: outerPoint)
                #expect(max(abs(normalMargin.redComponent - normalOuter.redComponent),
                            abs(normalMargin.greenComponent - normalOuter.greenComponent),
                            abs(normalMargin.blueComponent - normalOuter.blueComponent)) > 0.08)
                #expect(normalMargin.blueComponent - normalMargin.greenComponent < 0.3)
                #expect(normalOuter.alphaComponent > 0.99 && normalOuter.redComponent < 0.02)

                card.surfaceSettings = { (true, false, false, false) }
                root.layer?.backgroundColor = (appearance == .aqua ? NSColor.white : NSColor.black).cgColor
                root.needsDisplay = true
                root.layoutSubtreeIfNeeded()
                let opaque = try nativeHostedImage(root)
                let opaqueMargin = try akCardsSceneColor(opaque, root: root, point: marginPoint)
                let opaqueOuter = try akCardsSceneColor(opaque, root: root, point: outerPoint)
                #expect(opaqueMargin.alphaComponent > 0.99)
                #expect(max(abs(opaqueMargin.redComponent - opaqueOuter.redComponent),
                            abs(opaqueMargin.greenComponent - opaqueOuter.greenComponent),
                            abs(opaqueMargin.blueComponent - opaqueOuter.blueComponent)) > 0.08)
                #expect(opaqueMargin.blueComponent - opaqueMargin.greenComponent < 0.3)
                let still = try nativeHostedImage(button)
                let stillPurple = try akCardsColor(still, x: still.width / 4, y: still.height / 2)
                #expect(abs(stillPurple.redComponent - purple.redComponent) < 0.08
                        && abs(stillPurple.greenComponent - purple.greenComponent) < 0.08
                        && abs(stillPurple.blueComponent - purple.blueComponent) < 0.08)
            }
        }
    }

    @Test(arguments: [CGFloat(1), 1.75])
    func nativeSongPreviewAndHistoryReadBeforeActionsAndRoute(scale: CGFloat) async throws {
        let session = try await akJourneySession(player: true)
        let navigator = AKStateNavigator()
        let context = akCardsContext(session, navigator: navigator)
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let page = AKSongDetailPage(song: song, context: context, textScale: scale)
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 750))
        defer { window.close() }
        try await akJourneyAwait {
            page.view.layoutSubtreeIfNeeded()
            return akCardsView(page.view, "fst.song-detail.leaderboard.Solo_Guitar") != nil
                && akCardsView(page.view, "fst.song-detail.band-row.Band_Duets.0") != nil
        }
        let button = try #require(akCardsView(page.view, "fst.song-detail.leaderboard.Solo_Guitar") as? AKViewAllButton)
        try akCardsActionScale(button, scale)
        try akCardsActionGeometry(button)
        let nodes = akJourneyAX(page.view, includeSubviews: false)
        let header = try akCardsIndex(nodes, "fst.song-detail.card-header.Solo_Guitar")
        let action = try akCardsAction(nodes, "fst.song-detail.leaderboard.Solo_Guitar",
                                       "View Full Leaderboard", "View Full Leaderboard, Lead")
        let rows = (1...3).map { "fst.song-detail.preview-row.Solo_Guitar.fixture-player-\($0)" }
        let indices = try rows.map { try akCardsIndex(nodes, $0) }
        #expect(indices == indices.sorted() && indices.allSatisfy { $0 > header && $0 < action })
        #expect(indices.allSatisfy { nodes[$0].role == "AXButton" && nodes[$0].name.contains("Fixture Player") })
        #expect(nodes[action].name == "View Full Leaderboard, Lead" && nodes[action].role == "AXButton")
        #expect(button.bounds.height >= 48)
        #expect(button.accessibilityPerformPress())
        #expect(navigator.details.last == .songLeaderboard(song, .lead, 1))
        let band = try #require(akCardsView(page.view, "fst.song-detail.band-row.Band_Duets.0"))
        #expect(band.bounds.height >= 48 && band.accessibilityRole() == .button)
        #expect(band.accessibilityLabel()?.isEmpty == false)
    }

    @Test(arguments: [CGFloat(1), 1.75])
    func nativeHistoryCardKeepsBestScoreChartGeometryAndNamedStops(scale: CGFloat) async throws {
        let origin = try await RivalsMockService.shared.baseURL()
        let client = try FestivalAPI(baseURL: origin, transport: AKCardsHistoryTransport())
        let identity = try SelectedPlayerIdentity(searchResult: PlayerSearchResult(accountId: "fixture-player-1", displayName: "Fixture Player 1"))
        let session = FestivalSession(factory: { client }, selectionStorage: nil, debugSelectedPlayer: identity)
        let navigator = AKStateNavigator()
        let context = akCardsContext(session, navigator: navigator)
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let page = AKSongDetailPage(song: song, context: context, textScale: scale)
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 750))
        defer { window.close() }
        try await akJourneyAwait { akCardsView(page.view, "fst.song-detail.history.view-all") != nil }
        let button = try #require(akCardsView(page.view, "fst.song-detail.history.view-all") as? AKViewAllButton)
        try akCardsActionScale(button, scale)
        try akCardsActionGeometry(button)
        let nodes = akJourneyAX(page.view, includeSubviews: false)
        let heading = try akCardsIndex(nodes, "fst.song-detail.history.heading")
        let chart = try akCardsIndex(nodes, "fst.song-detail.history.chart")
        let action = try akCardsAction(nodes, "fst.song-detail.history.view-all", "View All Scores", "View All Scores, Lead Score History")
        let indices = try (0..<5).map { try akCardsIndex(nodes, "fst.song-detail.history.row.\($0)") }
        let last = try #require(indices.last)
        #expect(heading < chart && chart < indices[0] && last < action)
        #expect(indices == indices.sorted() && indices.allSatisfy { nodes[$0].role == "AXStaticText" && !nodes[$0].name.isEmpty })
        #expect(nodes[indices[0]].name.contains("600,000") && nodes[indices[0]].name.hasSuffix("best score"))
        let between = try akCardsBetween(nodes, chart, action)
        #expect(between.allSatisfy { !$0.name.isEmpty })
        #expect(nodes[action].name == "View All Scores, Lead Score History")
        let chartView = try #require(akCardsView(page.view, "fst.song-detail.history.chart"))
        let first = try #require(akCardsView(page.view, "fst.song-detail.history.row.0"))
        let chartFrame = chartView.convert(chartView.bounds, to: page.view)
        let rowFrame = first.convert(first.bounds, to: page.view)
        #expect(rowFrame.maxY <= chartFrame.minY && button.bounds.height >= 48)
        #expect(button.accessibilityPerformPress())
        #expect(navigator.details.last == .playerHistory(song, .lead))
    }

    @Test(arguments: [CGFloat(1), 1.75])
    func nativeLeaderboardsOverviewNamesRowsAndOpensTheFullBoard(scale: CGFloat) async throws {
        let session = try await akJourneySession(player: true)
        let navigator = AKStateNavigator()
        let context = akCardsContext(session, navigator: navigator, section: .leaderboards)
        let page = AKLeaderboardsViewController(context: context, textScale: scale)
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 750))
        defer { window.close() }
        let actionID = "fst.leaderboards.card.Solo_Guitar.view-all"
        try await akJourneyAwait { akCardsView(page.view, actionID) != nil }
        let lead = try #require(akCardsView(page.view, "fst.leaderboards.instrument:Solo_Guitar.rows") as? AKRankingTable)
        try await akJourneyAwait { akCardsOverviewReady(lead) }
        let button = try #require(akCardsView(page.view, actionID) as? AKViewAllButton)
        try akCardsActionScale(button, scale)
        let nodes = akJourneyAX(page.view, includeSubviews: false)
        let heading = try #require(nodes.firstIndex { $0.name == "Lead" && $0.role == "AXHeading" })
        let action = try akCardsAction(nodes, actionID, "View All Rankings (3)", "View All Rankings (3), Lead")
        let rows = try akCardsBetween(nodes, heading, action).filter { $0.id.hasPrefix("fst.rankings.row.") }
        let ids = ["fixture-player-1", "fixture-player-2", "fixture-rank-3"].map { "fst.rankings.row.\($0)" }
        try #require(rows.count == 3, "\(rows)")
        #expect(rows.map(\.id) == ids, "\(nodes.prefix(26).map { ($0.id, $0.role, $0.name.prefix(16)) })")
        #expect(rows.allSatisfy { $0.role == "AXButton" && $0.name.contains("Fixture") })
        #expect(rows.filter { $0.name.hasPrefix("Your rank") }.map(\.id) == [ids[0]])
        #expect(rows[0].name.hasPrefix("Your rank, 1st, Fixture Player 1"))
        #expect(rows[1].name.hasPrefix("2nd, Fixture Player 2"))
        #expect(rows[2].name.hasPrefix("3rd, Fixture Rank 3"))
        #expect(nodes[action].name == "View All Rankings (3), Lead" && nodes[action].role == "AXButton")
        let realizedWide = try akCardsOverviewRows(page)
        if scale > 1 {
            let name = try #require(akCardsFields(realizedWide[0]).first { $0.stringValue == "Fixture Player 1" })
            #expect(try #require(name.font).pointSize >= NSFont.preferredFont(forTextStyle: .body).pointSize * scale - 0.1)
            let headingView = try #require((akCardsView(page.view, "fst.leaderboards.card.Solo_Guitar") as? NSView)?.subviews
                .flatMap(akCardsNestedFields).first { $0.stringValue == "Lead" })
            #expect(try #require(headingView.font).pointSize >= NSFont.preferredFont(forTextStyle: .title3).pointSize * scale - 0.1)
        }
        try akCardsOverviewGeometry(page, button)
        #expect(button.bounds.height >= 48 && button.accessibilityPerformPress())
        #expect(navigator.details.last == .fullRankings(instrument: .lead, rankBy: "totalscore"))
        #expect(button.isAccessibilitySelected() && page.copyText == nil)
        page.preferredContentSize = NSSize(width: 360, height: 750)
        window.setContentSize(page.preferredContentSize)
        try await akJourneyAwait {
            page.view.layoutSubtreeIfNeeded()
            return abs(page.view.bounds.width - 360) < 2 && akCardsOverviewReady(lead)
        }
        let narrow = akJourneyAX(page.view, includeSubviews: false)
        let narrowHeading = try #require(narrow.firstIndex { $0.name == "Lead" && $0.role == "AXHeading" })
        let narrowAction = try akCardsAction(narrow, actionID, "View All Rankings (3)", "View All Rankings (3), Lead", selected: true)
        let narrowStops = try akCardsBetween(narrow, narrowHeading, narrowAction).filter { $0.isElement }
        let tableID = "fst.leaderboards.instrument:Solo_Guitar.rows"
        #expect(narrowStops.filter { $0.id == tableID }.count == 1)
        let narrowRows = narrowStops.filter { $0.id != tableID }
        try #require(narrowRows.count == 3, "\(narrowStops)")
        #expect(narrowRows.map(\.id) == ids, "\(narrowStops)")
        #expect(narrowRows.allSatisfy { $0.role == "AXButton" && !$0.selected })
        #expect(narrowRows.filter { $0.name.hasPrefix("Your rank") }.map(\.id) == [ids[0]])
        let realized = try akCardsOverviewRows(page)
        #expect(realized.allSatisfy { $0.bounds.height >= 48 })
        if scale > 1 {
            let name = try #require(akCardsFields(realized[0]).first { $0.stringValue == "Fixture Player 1" })
            #expect(try #require(name.font).pointSize >= NSFont.preferredFont(forTextStyle: .body).pointSize * scale - 0.1)
        }
        try akCardsOverviewGeometry(page, button)
        let card = try #require(akCardsView(page.view, "fst.leaderboards.card.Solo_Guitar"))
        let cardStops = akJourneyAX(card, includeSubviews: false).filter(\.isElement)
        #expect(cardStops.last?.id == actionID)
        #expect(cardStops.last?.selected == true && cardStops.last?.enabled == true)
        #expect(akCardsView(page.view, actionID) === button)
        let middle = try #require(akCardsView(page.view, "fst.rankings.row.fixture-player-2"))
        #expect(middle.accessibilityPerformPress())
        #expect(navigator.pushed.last == .player(accountId: "fixture-player-2", displayName: "Fixture Player 2"))
    }

    @Test(arguments: [CGFloat(1), 1.75])
    func nativeLeaderboardsOverviewActionsAreNamedSingleAXStopsInKeyboardOrder(scale: CGFloat) async throws {
        let session = try await akJourneySession()
        let page = AKLeaderboardsViewController(context: akCardsContext(session, section: .leaderboards), textScale: scale)
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 750))
        defer { window.close() }
        let actionIDs = [Instrument.lead, .bass].map { "fst.leaderboards.card.\($0.rawValue).view-all" }
            + BandType.allCases.map { "fst.leaderboards.band-card.\($0.rawValue).view-all" }
        try await akJourneyAwait { actionIDs.allSatisfy { akCardsView(page.view, $0) != nil } }
        let nodes = akJourneyAX(page.view, includeSubviews: false)
        let actions = try actionIDs.map { try akCardsIndex(nodes, $0) }
        let names = ["Lead", "Bass"] + BandType.allCases.map(\.label)
        #expect(actions == actions.sorted())
        for (index, action) in actionIDs.enumerated() {
            let button = try #require(akCardsView(page.view, action) as? AKViewAllButton)
            try akCardsActionScale(button, scale)
            let node = nodes[actions[index]]
            #expect(node.role == "AXButton" && node.name.hasSuffix(", \(names[index])") && node.enabled && !node.selected)
            #expect(nodes.filter { $0.isElement && $0.id == action }.count == 1)
            #expect(button.bounds.height >= 48 && button.accessibilityPerformPress())
            #expect(button.isAccessibilitySelected() && page.copyText == nil)
            let selected = akJourneyAX(page.view, includeSubviews: false).filter { $0.id == action && $0.isElement }
            #expect(selected.map(\.selected) == [true])
        }
    }

    @Test(arguments: [CGFloat(1), 1.75])
    func nativeRivalCategoryReadsRowsThenItsNamedAction(scale: CGFloat) async throws {
        let session = try await akJourneySession(player: true)
        let navigator = AKStateNavigator()
        let context = akCardsContext(session, navigator: navigator, section: .rivals)
        let page = AKRivalDetailController(context: context, rivalId: "f1c749eb07c32578cfa3e59ec38c03a8",
                                           name: "Fixture Rival Golf", scope: nil)
        page.textScale = scale
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 750))
        defer { window.close() }
        let actionID = "fst.rival-detail.category.closest_battles.view-all"
        try await akJourneyAwait { akCardsView(page.view, actionID) != nil }
        let alternate: CGFloat = scale == 1 ? 1.75 : 1
        page.textScale = alternate
        page.view.layoutSubtreeIfNeeded()
        try akCardsActionScale(try #require(akCardsView(page.view, actionID) as? AKViewAllButton), alternate)
        page.textScale = scale
        page.view.layoutSubtreeIfNeeded()
        let button = try #require(akCardsView(page.view, actionID) as? AKViewAllButton)
        try akCardsActionScale(button, scale)
        let table = try #require(akCardsView(page.view, "fst.rivals.list") as? NSTableView)
        let frame = button.convert(button.bounds, to: table)
        #expect(frame.minX >= 0 && frame.maxX <= table.bounds.maxX && frame.width >= 44)
        let nodes = akJourneyAX(page.view, includeSubviews: false)
        let heading = try #require(nodes.firstIndex {
            $0.id == "fst.rivals.section.closest_battles" && $0.role == "AXHeading"
        })
        let action = try akCardsAction(nodes, actionID, "View All", "View All, Closest Battles")
        let rows = try akCardsBetween(nodes, heading, action).filter { $0.id.hasPrefix("fst.rivalry.song.") }
        #expect(rows.allSatisfy { !$0.name.isEmpty })
        #expect(rows.contains { $0.id.hasPrefix("fst.rivalry.song.fixture-pulse|") && $0.role == "AXButton" })
        #expect(rows.contains { $0.id.hasPrefix("fst.rivalry.song.fixture-drift|") && $0.role == "AXStaticText" })
        #expect(nodes[action].name == "View All, Closest Battles" && nodes[action].role == "AXButton")
        let actionRow = table.row(for: button)
        try #require(actionRow > 0 && window.makeFirstResponder(table))
        table.selectRowIndexes(IndexSet(integer: actionRow - 1), byExtendingSelection: false)
        try akChromeKey(window, "down")
        try #require(page.selectedItem?.id == actionID)
        #expect(navigator.pushed.isEmpty && page.copyText == nil && button.isAccessibilitySelected())
        try akChromeKey(window, "return")
        #expect(navigator.pushed.count == 1)
        #expect(button.bounds.height >= 48 && button.accessibilityPerformPress())
        #expect(navigator.pushed.count == 2 && navigator.pushed.first == navigator.pushed.last)
        guard case let .rivalry(_, mode, _, _)? = navigator.pushed.last else {
            Issue.record("Rival category did not open its full list")
            return
        }
        #expect(mode == "closest_battles")
    }

    @Test func nativeCompeteRankingsKeepTheRoomySongCountVisible() async throws {
        let session = try await akJourneySession(player: true)
        let context = akCardsContext(session, section: .compete)
        let page = AKCompeteController(context: context)
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 750))
        defer { window.close() }
        let expected = [("fixture-player-1", 39, "89,000,000"), ("fixture-player-2", 38, "88,000,000"),
                        ("fixture-rank-3", 37, "87,000,000")]
        let ids = expected.map { "fst.compete.ranking.Solo_Guitar.\($0.0)" }
        try await akJourneyAwait { ids.allSatisfy { id in
            guard let row = akCardsView(page.view, id) else { return false }
            return !row.isHiddenOrHasHiddenAncestor && akCardsNestedFields(row).contains { $0.stringValue.contains(" / 50") }
        } }
        for (id, value) in zip(ids, expected) {
            let row = try #require(akCardsView(page.view, id))
            let fields = akCardsNestedFields(row)
            #expect(row.accessibilityRole() == .button && row.accessibilityLabel()?.contains("Fixture") == true)
            #expect(row.accessibilityLabel()?.contains("\(value.1) of 50 songs") == true)
            #expect(fields.contains { $0.stringValue == "\(value.1) / 50 · \(value.2)" && !$0.isHidden },
                    "\(id): \(fields.map(\.stringValue))")
        }
    }

    @Test func nativeSettingsAndProfileExposeExactContent() async throws {
        let session = try await akJourneySession()
        for (pane, id, name) in [(SettingsPane.songs, "fst.settings.show-instrument-icons", "Show Instrument Icons"),
                                 (.paths, "fst.settings.filter-invalid-scores", "Filter Invalid Scores")] {
            let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil,
                                    section: .settings, surface: .settingsWindow)
            let page = AKSettingsViewController(context: context, pane: pane)
            let window = akJourneyWindow(page, size: CGSize(width: 900, height: 750))
            defer { window.close() }
            let control = try #require(akCardsView(page.view, id))
            #expect(control.accessibilityLabel() == name && control.accessibilityRole() == .checkBox)
        }
        let profile = AKPlayerProfileController(context: akCardsContext(session, section: .statistics),
                                                accountId: "fixture-player-1", displayName: "Fixture Player 1")
        let window = akJourneyWindow(profile, size: CGSize(width: 900, height: 750))
        defer { window.close() }
        try await akJourneyAwait { akCardsView(profile.view, "fst.player.stat.overview.avg-accuracy") != nil }
        let accuracy = try #require(akCardsView(profile.view, "fst.player.stat.overview.avg-accuracy"))
        #expect(accuracy.accessibilityLabel() == "Avg Accuracy" && accuracy.accessibilityRole() == .staticText)
        #expect((accuracy.accessibilityValue() as? String)?.isEmpty == false)
        let names = akJourneyAX(profile.view).map(\.name)
        #expect(!names.contains("Public Profile") && !names.contains("This Is Me"))
    }
}
#endif
