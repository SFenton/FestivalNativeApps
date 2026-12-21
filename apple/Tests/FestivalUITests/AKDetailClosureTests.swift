#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Foundation
import QuartzCore
import Testing
@testable import FestivalUI

// MARK: - Native Song Detail closure

@MainActor
private final class AKDetailClosureNavigator: AKNavigating {
    var context: AKContext
    var details: [AppRoute] = []

    init(_ context: AKContext) { self.context = context }

    func push(_ route: AppRoute) { context.model.navigation.push(route) }
    func pop() { context.model.navigation.goBack() }
    func select(_ section: FestivalSection) {}
    func replaceTop(with route: AppRoute) { context.model.navigation.paths[.songs] = [route] }
    func selectDetail(_ route: AppRoute) {
        details.append(route)
        let path = context.model.navigation.currentPath
        context.model.navigation.paths[.songs] = path.isEmpty ? [route] : [path[0], route]
    }
    func closeDetail() -> Bool { false }
    func presentSheet(_ controller: NSViewController) {}
    func dismissSheet() {}
    func openSettings(_ pane: SettingsPane, topic: SettingsTopic?) {}
    func showLicenses() {}
    func presentPopover(_ controller: NSViewController, from anchor: AKPopoverAnchor) {}
}

@MainActor
private func akDetailClosureControl(_ id: String, _ page: AKSongDetailPage) -> NSView? {
    page.view.layoutSubtreeIfNeeded()
    return qzNativeControl(id, in: page.view)
}

@MainActor
private func akDetailClosureFrame(_ id: String, _ page: AKSongDetailPage) throws -> CGRect {
    let view = try #require(akDetailClosureControl(id, page))
    return view.convert(view.bounds, to: page.view)
}

@MainActor
private func akDetailClosureContext(_ session: FestivalSession) -> AKContext {
    AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil, visibleInstruments: [.lead, .bass])
}

@MainActor
private func akDetailClosureScale(_ view: NSView, by scale: CGFloat) {
    if let field = view as? AKSongText {
        field.font = NSFontManager.shared.convert(field.font, toSize: field.font.pointSize * scale)
        field.invalidateIntrinsicContentSize()
        return // The decorative native field already acquired the scaled font.
    } else if let field = view as? NSTextField, !field.isHidden, let font = field.font {
        field.font = NSFontManager.shared.convert(font, toSize: font.pointSize * scale)
        field.invalidateIntrinsicContentSize()
    } else if let button = view as? NSButton, let font = button.font {
        let scaled = NSFontManager.shared.convert(font, toSize: font.pointSize * scale)
        button.font = scaled
        if button.attributedTitle.length > 0 {
            let title = NSMutableAttributedString(attributedString: button.attributedTitle)
            title.addAttribute(.font, value: scaled, range: NSRange(location: 0, length: title.length))
            button.attributedTitle = title
        }
        button.invalidateIntrinsicContentSize()
    }
    for child in view.subviews { akDetailClosureScale(child, by: scale) }
}

@MainActor
private func akDetailClosureTexts(_ view: NSView) -> [AKSongText] {
    if let field = view as? AKSongText { return [field] }
    return view.subviews.flatMap(akDetailClosureTexts)
}

@MainActor
private func akDetailClosureBandID(_ node: AKJourneyAXNode) -> String? {
    guard node.isElement else { return nil }
    if node.id.hasPrefix("fst.song-detail.band-header.") || node.id.hasPrefix("fst.song-detail.band-row.")
        || node.id.hasPrefix("fst.song-detail.band-selected.") || node.id.hasPrefix("fst.song-detail.band-leaderboard.")
        || node.id.hasPrefix("fst.song-detail.band-empty.") {
        return node.id
    }
    if node.name.hasPrefix("When Trios scores are submitted") { return "fst.song-detail.band-empty.Band_Trios" }
    if node.name.hasPrefix("When Quads scores are submitted") { return "fst.song-detail.band-empty.Band_Quad" }
    return nil
}

@MainActor
private func akDetailClosureBandOrder(_ nodes: [AKJourneyAXNode]) -> [String] {
    var result: [String] = []
    for node in nodes {
        if let id = akDetailClosureBandID(node), !result.contains(id) { result.append(id) }
    }
    return result
}

@MainActor
private func akDetailClosureBadgePixels(_ image: CGImage) -> (gold: Int, green: Int, red: Int) {
    let bitmap = NSBitmapImageRep(cgImage: image)
    var gold = 0, green = 0, red = 0
    for y in 0..<image.height {
        for x in 0..<image.width {
            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), color.alphaComponent > 0 else { continue }
            let r = color.redComponent, g = color.greenComponent, b = color.blueComponent
            if r > 0.72 && g > 0.52 && b < 0.27 { gold += 1 }
            if g > 0.18 && g > r + 0.09 && g > b + 0.015 { green += 1 }
            if r > 0.17 && r > g + 0.08 && r > b + 0.05 { red += 1 }
        }
    }
    return (gold, green, red)
}

@MainActor
@Suite(.serialized)
struct AKDetailClosureTests {
    @Test func adaptiveSectionsKeepRowMajorGeometryAndNativeReadingOrder() async throws {
        let session = try await akJourneySession(player: true)
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let page = AKSongDetailPage(song: song, context: akDetailClosureContext(session))
        let window = akJourneyWindow(page, size: CGSize(width: 1000, height: 750))
        defer { window.close() }
        try await akJourneyAwait {
            guard let heading = akDetailClosureControl("fst.song-detail.band-header.Band_Quad", page),
                  let lead = akDetailClosureControl("fst.song-detail.card.Solo_Guitar", page),
                  let bass = akDetailClosureControl("fst.song-detail.card.Solo_Bass", page) else { return false }
            let leading = lead.convert(lead.bounds, to: page.view)
            let trailing = bass.convert(bass.bounds, to: page.view)
            return heading.bounds.width > 0 && leading.width > 0 && trailing.minX > leading.minX
        }
        let lead = try #require(akDetailClosureControl("fst.song-detail.card.Solo_Guitar", page))
        let bass = try #require(akDetailClosureControl("fst.song-detail.card.Solo_Bass", page))
        let duos = try #require(akDetailClosureControl("fst.song-detail.band.Band_Duets", page))
        let trios = try #require(akDetailClosureControl("fst.song-detail.band.Band_Trios", page))
        let quads = try #require(akDetailClosureControl("fst.song-detail.band.Band_Quad", page))
        let leading = lead.convert(lead.bounds, to: page.view)
        let trailing = bass.convert(bass.bounds, to: page.view)
        #expect(abs(leading.maxY - trailing.maxY) < 1 && leading.maxX < trailing.minX)
        #expect(abs(leading.width - trailing.width) < 1)
        let bandFrames = [duos, trios, quads].map { $0.convert($0.bounds, to: page.view) }
        #expect(abs(bandFrames[0].maxY - bandFrames[1].maxY) < 1 && bandFrames[0].maxX < bandFrames[1].minX)
        #expect(abs(bandFrames[0].minX - bandFrames[2].minX) < 1 && bandFrames[2].maxY <= bandFrames[0].minY)
        #expect(abs(bandFrames[0].width - bandFrames[1].width) < 1 && abs(bandFrames[0].width - bandFrames[2].width) < 1)
        let ids = ["fst.song-detail.card-header.Solo_Guitar", "fst.song-detail.card-header.Solo_Bass",
                   "fst.song-detail.band-header.Band_Duets", "fst.song-detail.band-header.Band_Trios",
                   "fst.song-detail.band-header.Band_Quad"]
        let wide = akJourneyAX(page.view, includeSubviews: false).filter { $0.isElement && ids.contains($0.id) }.map(\.id)
        #expect(wide == ids)
        let expected = ["fst.song-detail.band-header.Band_Duets", "fst.song-detail.band-row.Band_Duets.0",
                        "fst.song-detail.band-row.Band_Duets.1", "fst.song-detail.band-selected.Band_Duets",
                        "fst.song-detail.band-leaderboard.Band_Duets", "fst.song-detail.band-header.Band_Trios",
                        "fst.song-detail.band-empty.Band_Trios", "fst.song-detail.band-header.Band_Quad",
                        "fst.song-detail.band-empty.Band_Quad"]
        func sequence(_ page: AKSongDetailPage) throws -> [String] {
            let nodes = akJourneyAX(page.view, includeSubviews: false)
            let band = akDetailClosureBandOrder(nodes)
            #expect(band == expected, "\(band)")
            #expect(expected.allSatisfy { id in nodes.filter { akDetailClosureBandID($0) == id }.count == 1 })
            let cards = ["fst.song-detail.card-header.Solo_Guitar", "fst.song-detail.card-header.Solo_Bass"]
            let headingIndices = try cards.map { id in try #require(nodes.firstIndex { $0.id == id && $0.isElement }) }
            let firstBand = try #require(nodes.firstIndex { $0.id == expected[0] && $0.isElement })
            #expect(headingIndices.allSatisfy { $0 < firstBand })
            #expect(headingIndices.allSatisfy { nodes[$0].role == "AXHeading" && !nodes[$0].name.isEmpty })
            return nodes.compactMap { node in
                guard let id = akDetailClosureBandID(node), expected.contains(id) else { return nil }
                return "\(id)|\(node.role)|\(node.name)"
            }
        }
        let wideSequence = try sequence(page)
        for band in BandType.allCases {
            let heading = try #require(akDetailClosureControl("fst.song-detail.band-header.\(band.rawValue)", page))
            #expect(heading.accessibilityRole() == .staticText || heading.accessibilityRole()?.rawValue == "AXHeading")
            #expect(heading.accessibilityLabel() == band.label)
        }
        page.preferredContentSize = NSSize(width: 420, height: 750)
        window.setContentSize(page.preferredContentSize)
        page.view.frame = CGRect(origin: .zero, size: CGSize(width: 420, height: 750))
        try await akJourneyAwait {
            page.view.layoutSubtreeIfNeeded()
            let a = lead.convert(lead.bounds, to: page.view)
            let b = bass.convert(bass.bounds, to: page.view)
            return abs(a.minX - b.minX) < 1 && b.maxY <= a.minY
        }
        #expect(akDetailClosureControl("fst.song-detail.card.Solo_Guitar", page) === lead)
        #expect(akDetailClosureControl("fst.song-detail.band.Band_Duets", page) === duos)
        #expect(akJourneyAX(page.view, includeSubviews: false).filter { $0.isElement && ids.contains($0.id) }.map(\.id) == wide)
        let narrow = [duos, trios, quads].map { $0.convert($0.bounds, to: page.view) }
        #expect(narrow[0].minX == narrow[1].minX && narrow[1].minX == narrow[2].minX)
        #expect(narrow[0].minY >= narrow[1].maxY && narrow[1].minY >= narrow[2].maxY)
        #expect(try sequence(page) == wideSequence)
        for band in [duos, trios, quads] { akDetailClosureScale(band, by: 1.75) }
        page.view.layoutSubtreeIfNeeded()
        #expect(try sequence(page) == wideSequence)
        let buttons = expected.filter { $0.contains(".band-row.") || $0.contains(".band-selected.") || $0.contains(".band-leaderboard.") }
        for id in buttons {
            let button = try #require(akDetailClosureControl(id, page) as? NSButton)
            let frame = button.convert(button.bounds, to: page.view)
            let column = duos.convert(duos.bounds, to: page.view)
            #expect(button.isEnabled && button.bounds.width >= 44 && button.bounds.height >= 44)
            #expect(frame.minX >= column.minX - 0.5 && frame.maxX <= column.maxX + 0.5)
            #expect(frame.minX >= 0 && frame.maxX <= page.view.bounds.width + 0.5,
                    "\(id): \(frame) in \(page.view.bounds), column \(column)")
            let node = try #require(akJourneyAX(page.view, includeSubviews: false).first { $0.id == id && $0.isElement })
            #expect(node.role == "AXButton" && node.enabled && !node.name.isEmpty && !node.name.contains("fst."))
        }
        let nodes = akJourneyAX(page.view, includeSubviews: false)
        for band in BandType.allCases {
            let node = try #require(nodes.first { $0.id == "fst.song-detail.band-header.\(band.rawValue)" && $0.isElement })
            #expect(node.role == "AXHeading" && node.name == band.label)
        }
        #expect(nodes.first { $0.id == "fst.song-detail.band-row.Band_Duets.0" }?.name.hasPrefix("Rank 1, ") == true)
        #expect(nodes.first { $0.id == "fst.song-detail.band-selected.Band_Duets" }?.name.hasPrefix("Your band, Rank 29, ") == true)
        #expect(nodes.first { $0.id == "fst.song-detail.band-leaderboard.Band_Duets" }?.name
            == PurpleActionName.spoken("View Full Leaderboard", card: BandType.duets.label))
        for band in [BandType.trios, .quad] {
            let empty = try #require(akDetailClosureControl("fst.song-detail.band-empty.\(band.rawValue)", page))
            let stops = nodes.filter { $0.name.hasPrefix("When \(band.label) scores are submitted") && $0.isElement }
            #expect(stops.count == 1 && stops.first?.role == "AXStaticText")
            #expect(akDetailClosureControl("fst.song-detail.band-leaderboard.\(band.rawValue)", page) == nil)
            #expect(!empty.isHidden)
        }
    }

    @Test func instrumentCardsReadWholeBeforeTheNextCardAndGrowAtLargeText() async throws {
        let session = try await akJourneySession(player: true)
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let page = AKSongDetailPage(song: song, context: akDetailClosureContext(session))
        let window = akJourneyWindow(page, size: CGSize(width: 1000, height: 750))
        defer { window.close() }
        let leadID = "fst.song-detail.card.Solo_Guitar"
        let bassID = "fst.song-detail.card.Solo_Bass"
        let rows = (1...10).map { "fst.song-detail.preview-row.Solo_Guitar.fixture-player-\($0)" }
        let action = "fst.song-detail.leaderboard.Solo_Guitar"
        let leadHeading = "fst.song-detail.card-header.Solo_Guitar"
        let bassHeading = "fst.song-detail.card-header.Solo_Bass"
        try await akJourneyAwait {
            akDetailClosureControl(rows[9], page) != nil && akDetailClosureControl(action, page) != nil
        }
        let lead = try #require(akDetailClosureControl(leadID, page))
        let bass = try #require(akDetailClosureControl(bassID, page))
        let first = try #require(akDetailClosureControl(rows[0], page) as? NSButton)
        let cta = try #require(akDetailClosureControl(action, page) as? NSButton)
        let initial = first.bounds.height
        let standardLead = lead.bounds.height
        for id in [leadID, bassID] {
            let card = try #require(akDetailClosureControl(id, page))
            #expect(card.accessibilityRole() == .group)
        }
        let nodes = akJourneyAX(page.view, includeSubviews: false)
        let ordered = nodes.filter { $0.isElement && ($0.id == leadHeading || rows.contains($0.id) || $0.id == action || $0.id == bassHeading) }.map(\.id)
        #expect(ordered == [leadHeading] + rows + [action, bassHeading])
        #expect(nodes.first { $0.id == leadHeading }?.role == "AXHeading")
        #expect(nodes.first { $0.id == bassHeading }?.role == "AXHeading")
        #expect(nodes.first { $0.id == rows[0] }?.name.hasPrefix("Your rank, 1st, Fixture Player 1") == true)
        let actionNode = try #require(nodes.first { $0.id == action && $0.isElement })
        #expect(actionNode.role == "AXButton" && actionNode.name == PurpleActionName.spoken("View Full Leaderboard", card: "Lead"))
        #expect(nodes.first { $0.isElement && $0.name.hasPrefix("When scores are submitted for Bass") }?.role == "AXStaticText")
        #expect(rows.allSatisfy { id in nodes.contains { $0.id == id && $0.isElement && $0.role == "AXButton" } })
        #expect(first.bounds.height >= 44 && cta.bounds.height >= 44)
        let leadFrame = lead.convert(lead.bounds, to: page.view)
        let bassFrame = bass.convert(bass.bounds, to: page.view)
        #expect(abs(leadFrame.maxY - bassFrame.maxY) < 1 && leadFrame.maxX < bassFrame.minX)
        let empty = try #require(bass.subviews.compactMap { $0 as? AKCardView }.first)
        let standardCard = empty.bounds.height
        akDetailClosureScale(lead, by: 1.75)
        akDetailClosureScale(bass, by: 1.75)
        page.view.layoutSubtreeIfNeeded()
        #expect(empty.bounds.height > standardCard + 10)
        #expect(bass.bounds.height > empty.bounds.height)
        #expect(lead.bounds.height > standardLead + 10)
        #expect(first.bounds.height >= initial)
        #expect(akJourneyAX(page.view, includeSubviews: false).filter {
            $0.isElement && ($0.id == leadHeading || rows.contains($0.id) || $0.id == action || $0.id == bassHeading)
        }.map(\.id) == ordered)
    }

    @Test func historyBarsSelectTheScoreAndExposeItsNativeDetail() async throws {
        let session = try await akJourneySession(player: true)
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let page = AKSongDetailPage(song: song, context: akDetailClosureContext(session))
        let window = akJourneyWindow(page, size: CGSize(width: 420, height: 750))
        defer { window.close() }
        try await akJourneyAwait {
            (akDetailClosureControl("fst.song-detail.history.bar.1", page)?.bounds.width ?? 0) > 0
                && (akDetailClosureControl("fst.song-detail.history.bar.0", page)?.bounds.width ?? 0) > 0
        }
        let first = try #require(akDetailClosureControl("fst.song-detail.history.bar.0", page) as? NSButton)
        let second = try #require(akDetailClosureControl("fst.song-detail.history.bar.1", page) as? NSButton)
        #expect(first.accessibilityRole() == .button && first.accessibilityLabel()?.contains("700,000") == true)
        #expect(first.isEnabled && first.bounds.width > 0 && second.bounds.width > 0)
        #expect(first.accessibilityPerformPress())
        try await akJourneyAwait { akDetailClosureControl("fst.song-detail.history.detail", page)?.isHidden == false }
        let detail = try #require(akDetailClosureControl("fst.song-detail.history.detail", page))
        #expect(detail.accessibilityRole() == .staticText)
        #expect(detail.accessibilityLabel()?.contains("season 39, score 700,000") == true)
        let badgeID = "fst.song-detail.history.detail.accuracy"
        #expect(qzNativeControl(badgeID, in: detail)?.toolTip == "95.5%")
        #expect(akDetailClosureTexts(detail).contains { $0.text == "700,000" })
        #expect(first.isAccessibilitySelected() && !second.isAccessibilitySelected())
        #expect(second.accessibilityPerformPress())
        #expect(second.isAccessibilitySelected() && !first.isAccessibilitySelected())
        #expect(detail.accessibilityLabel()?.contains("season 40, score 850,000") == true)
        let badge = try #require(qzNativeControl(badgeID, in: detail))
        #expect(badge.toolTip == "99.1%" && !badge.isAccessibilityElement())
        #expect(akJourneyReachableAX(detail).map(\.id) == ["fst.song-detail.history.detail"])
        #expect(akDetailClosureControl("fst.song-detail.history.detail", page) === detail)
        let nodes = akJourneyAX(page.view, includeSubviews: false)
        let chart = try #require(nodes.firstIndex { $0.id == "fst.song-detail.history.chart" && $0.isElement })
        let selected = try #require(nodes.firstIndex { $0.id == "fst.song-detail.history.detail" && $0.isElement })
        let row = try #require(nodes.firstIndex { $0.id == "fst.song-detail.history.row.0" && $0.isElement })
        #expect(chart < selected && selected < row)
        #expect(nodes[try #require(nodes.firstIndex { $0.id == "fst.song-detail.history.row.0" })].name.contains("season") == false)
    }

    @Test func bandActionsTrackTheOpenBoardAndJumpWithOneNativeSelection() async throws {
        let session = try await akJourneySession(player: true)
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let context = akDetailClosureContext(session)
        let navigator = AKDetailClosureNavigator(context)
        context.navigator = navigator
        context.model.navigation.paths[.songs] = [.songDetail(song), .songLeaderboard(song, .lead, 1)]
        let page = AKSongDetailPage(song: song, context: context)
        let window = akJourneyWindow(page, size: CGSize(width: 1000, height: 750))
        defer { window.close() }
        try await akJourneyAwait { akDetailClosureControl("fst.song-detail.band-selected.Band_Duets", page) != nil }
        let solo = try #require(akDetailClosureControl("fst.song-detail.leaderboard.Solo_Guitar", page) as? NSButton)
        let cta = try #require(akDetailClosureControl("fst.song-detail.band-leaderboard.Band_Duets", page) as? NSButton)
        let jump = try #require(akDetailClosureControl("fst.song-detail.band-selected.Band_Duets", page) as? NSButton)
        #expect(solo.isAccessibilitySelected() && !cta.isAccessibilitySelected() && !jump.isAccessibilitySelected())
        #expect(jump.accessibilityLabel()?.hasPrefix("Your band, Rank 29") == true)
        #expect(jump.accessibilityHelp() == "Jumps to your band's position in the full leaderboard")
        #expect(cta.accessibilityPerformPress())
        try await akJourneyAwait { cta.isAccessibilitySelected() }
        #expect(!solo.isAccessibilitySelected() && !jump.isAccessibilitySelected())
        #expect(navigator.details.last == .songBandLeaderboard(song, bandType: BandType.duets.rawValue))
        #expect(jump.accessibilityPerformPress())
        try await akJourneyAwait { jump.isAccessibilitySelected() }
        #expect(!cta.isAccessibilitySelected())
        guard case let .songBandLeaderboard(_, _, pageNumber, focus)? = navigator.details.last else {
            Issue.record("Band jump did not open its board"); return
        }
        #expect(pageNumber == 2 && focus?.teamKey == "fixture-team-fixture-player-1")
        #expect(akJourneyAX(page.view, includeSubviews: false).filter { $0.id == "fst.song-detail.band-selected.Band_Duets" && $0.isElement }.count == 1)
    }

    @Test func heroUsesItsFullColumnAndWrapsOnlyForLargeText() async throws {
        let session = try await akJourneySession()
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let page = AKSongDetailPage(song: song, context: akDetailClosureContext(session))
        let window = akJourneyWindow(page, size: CGSize(width: 520, height: 750))
        defer { window.close() }
        try await akJourneyAwait { akDetailClosureControl("fst.song-detail.hero-title", page) != nil }
        let hero = try #require(akDetailClosureControl("fst.song-detail.hero", page))
        let title = try #require(akDetailClosureControl("fst.song-detail.hero-title", page) as? AKSongHeaderField)
        let group = try #require(title.marquee)
        group.active = { _ in true }
        group.reduceMotion = { false }
        group.refresh()
        let normal = title.convert(title.bounds, to: hero)
        #expect(abs(title.alignmentRect(forFrame: title.frame).width - (hero.bounds.width - 112)) < 1)
        #expect(title.maximumNumberOfLines == 1 && akMarqueeTrack(title) == nil)
        title.stringValue = "A deliberately much longer fixture song title that must wrap for accessibility rather than clipping"
        #expect(akMarqueeTrack(title) != nil)
        title.font = .systemFont(ofSize: 34)
        page.view.layoutSubtreeIfNeeded()
        #expect(title.maximumNumberOfLines == 0 && title.lineBreakMode == .byWordWrapping)
        #expect(akMarqueeTrack(title) == nil)
        #expect(title.convert(title.bounds, to: hero).height > normal.height)
    }

    /// Both lines use one clock and two copies at the real window scale, without duplicate AX text.
    @Test func marqueeTrackRendersAtDisplayScale() async throws {
        let session = try await akJourneySession()
        let name = String(repeating: "Orbit at midnight ", count: 5) + "live"
        let artist = String(repeating: "Synthetic Quartet and the Festival Orchestra ", count: 5) + "live"
        let song = try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture-pulse","title":"\(name)","artist":"\(artist)","year":2026}
        """.utf8))
        let page = NSViewController()
        page.view = AKSongDetailHero(song: song, session: session)
        let window = akJourneyWindow(page, size: CGSize(width: 520, height: 140))
        defer { window.close() }
        let title = try #require(qzNativeControl("fst.song-detail.hero-title", in: page.view) as? AKSongHeaderField)
        let caption = try #require(title.superview?.subviews.compactMap { $0 as? AKSongHeaderField }.first { $0 !== title })
        let group = try #require(title.marquee)
        #expect(group === caption.marquee)
        group.active = { _ in true }
        group.reduceMotion = { false }
        group.refresh()
        try #require(title.stringValue == name && caption.stringValue == artist)
        let tracks = try [title, caption].map { field in
            try #require(akMarqueeTrack(field), "\(field.stringValue.prefix(12)) \(field.frame), hidden: \(field.isHiddenOrHasHiddenAncestor)")
        }
        let animations = try tracks.map { try #require($0.animation(forKey: AKSongHeaderField.animationKey) as? CAKeyframeAnimation) }
        #expect(animations[0].beginTime == animations[1].beginTime)
        let widths = tracks.compactMap { $0.sublayers?.first?.bounds.width }
        let distance = try #require(widths.max()) + 28
        for (track, animation) in zip(tracks, animations) {
            #expect(animation.duration == 8 && animation.repeatCount.isInfinite)
            #expect(animation.values as? [Double] == [0, 0, -Double(distance), -Double(distance)])
            let copies = try #require(track.sublayers)
            try #require(copies.count == 2)
            #expect(copies[1].frame.minX - copies[0].frame.minX == distance)
            let first = copies[0]
            #expect(first.contentsScale == window.backingScaleFactor)
            let image = try #require(first.contents)
            try #require(CFGetTypeID(image as CFTypeRef) == CGImage.typeID)
            let bitmap = image as! CGImage
            #expect(bitmap.width == Int(ceil(first.bounds.width * window.backingScaleFactor)))
            #expect(bitmap.height == Int(ceil(first.bounds.height * window.backingScaleFactor)))
            #expect(first.bounds.width > 20 && first.bounds.height > 5)
            #expect(nativeHostedContent(bitmap).inkFraction > 0)
        }
        let nodes = akJourneyAX(page.view, includeSubviews: false)
        #expect(nodes.filter { $0.name == name && $0.role == "AXHeading" }.count == 1)
        #expect(nodes.filter { $0.name == artist && $0.role == "AXStaticText" }.count == 1)
        caption.stringValue = "Short"
        #expect(akMarqueeTrack(caption) == nil)
        let single = try #require(akMarqueeTrack(title)?.sublayers)
        #expect(single[1].frame.minX == single[0].bounds.width + 28)
        group.reduceMotion = { true }
        group.refresh()
        #expect(akMarqueeTrack(title) == nil && title.lineBreakMode == .byTruncatingTail)
        #expect(title.accessibilityLabel() == name)
        group.reduceMotion = { false }
        group.active = { _ in false }
        group.refresh()
        #expect(akMarqueeTrack(title) == nil)
        group.active = { _ in true }
        caption.stringValue = artist
        caption.font = .systemFont(ofSize: 20)
        page.view.layoutSubtreeIfNeeded()
        #expect([title, caption].allSatisfy { $0.maximumNumberOfLines == 0 && akMarqueeTrack($0) == nil })
    }

    private func akMarqueeTrack(_ field: AKSongHeaderField) -> CALayer? {
        field.layer?.sublayers?.first { $0.animation(forKey: AKSongHeaderField.animationKey) != nil }
    }

    @Test func scoreAccuracyPaintsDistinctNativeBadgesAndKeepsTheirNamesOnTheRow() throws {
        let inputs: [(Double?, Bool?, String?)] = [(nil, nil, nil), (nil, true, "FC"),
                                                   (0, false, "0%"), (980_000, nil, "98%"),
                                                   (980_000, true, "98%"), (1_000_000, true, "100%")]
        for (index, input) in inputs.enumerated() {
            let entry = LeaderboardEntry(accountId: "fixture", displayName: "Fixture", score: 1234, rank: 1,
                                          accuracy: input.0, isFullCombo: input.1, stars: nil, season: 9, difficulty: nil)
            let id = "fst.detail-closure.score.\(index)"
            let button = AKSongViews.score(entry, id: id, selected: false, currentSeason: 9) {}
            let window = nativeHostedWindow(button, size: CGSize(width: 600, height: 60))
            defer { window.close() }
            button.layoutSubtreeIfNeeded()
            let badge = qzNativeControl("\(id).accuracy", in: button)
            #expect(badge?.toolTip == input.2)
            if let badge {
                #expect(badge.bounds.width >= 48 && badge.bounds.height >= 24)
                let image = try nativeHostedImage(badge)
                #expect(nativeHostedContent(image).inkFraction > 0)
                let pixels = akDetailClosureBadgePixels(image)
                if input.1 == true {
                    #expect(pixels.gold > 40 && pixels.green == 0, "\(input): \(pixels)")
                } else if input.0 == 0 {
                    #expect(pixels.gold == 0 && pixels.red > 80, "\(input): \(pixels)")
                } else if input.0 != nil {
                    #expect(pixels.gold == 0 && pixels.green > 80, "\(input): \(pixels)")
                }
            } else {
                let pixels = akDetailClosureBadgePixels(try nativeHostedImage(button))
                #expect(pixels.gold == 0 && pixels.green == 0 && pixels.red == 0, "\(input): \(pixels)")
            }
            #expect(qzNativeControl("\(id).season", in: button)?.toolTip == "S9")
            #expect(akJourneyAX(button, includeSubviews: false).filter { $0.role == "AXButton" && $0.isElement }.count == 1)
            #expect(button.accessibilityLabel()?.contains("Fixture") == true)
        }
    }

    @Test func topAndHistorySeasonNamesFollowTheRealMeasuredWidth() async throws {
        let session = try await akJourneySession(player: true)
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil, visibleInstruments: [.lead])
        let page = AKSongDetailPage(song: song, context: context)
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 750))
        defer { window.close() }
        let id = "fst.song-detail.preview-row.Solo_Guitar.fixture-player-1"
        try await akJourneyAwait {
            akDetailClosureControl(id, page)?.accessibilityLabel()?.contains("season") == true
                && akDetailClosureControl("fst.song-detail.history.row.0", page)?.accessibilityLabel()?.contains("season") == true
        }
        let row = try #require(akDetailClosureControl(id, page) as? NSButton)
        let history = try #require(akDetailClosureControl("fst.song-detail.history.row.0", page))
        let name = try #require(row.accessibilityLabel())
        let player = try #require(name.range(of: "Fixture Player 1"))
        let season = try #require(name.range(of: "season"))
        let score = try #require(name.range(of: "score"))
        #expect(player.lowerBound < season.lowerBound && season.lowerBound < score.lowerBound)
        #expect(qzNativeControl("\(id).season", in: row)?.isHidden == false)
        page.preferredContentSize = NSSize(width: 420, height: 750)
        window.setContentSize(page.preferredContentSize)
        page.view.frame = CGRect(origin: .zero, size: CGSize(width: 420, height: 750))
        try await akJourneyAwait {
            page.view.layoutSubtreeIfNeeded()
            return row.accessibilityLabel()?.contains("season") == false
                && history.accessibilityLabel()?.contains("season") == false
        }
        #expect(qzNativeControl("\(id).season", in: row)?.isHidden == true)
        #expect(akJourneyAX(page.view, includeSubviews: false).filter { $0.id == id && $0.isElement }.count == 1)
    }

    @Test func wideTopScoreRestacksAtEnlargedTextWithoutLosingItsNativeFields() throws {
        let entry = LeaderboardEntry(accountId: "fixture", displayName: "Fixture Player", score: 99_800, rank: 1,
                                      accuracy: 980_000, isFullCombo: false, stars: nil, season: 9, difficulty: nil)
        let id = "fst.song-detail.preview-row.Solo_Guitar.fixture"
        let row = AKSongViews.score(entry, id: id, selected: false, currentSeason: 9) {}
        row.setScoreSpoken(prefix: "Rank 1, Fixture Player", season: "season 9", suffix: "score 99,800")
        let controller = NSViewController()
        controller.view = NSView()
        let card = AKSongViews.card([row])
        card.translatesAutoresizingMaskIntoConstraints = false
        controller.view.addSubview(card)
        NSLayoutConstraint.activate([
            card.leadingAnchor.constraint(equalTo: controller.view.leadingAnchor, constant: 12),
            card.trailingAnchor.constraint(equalTo: controller.view.trailingAnchor, constant: -12),
            card.topAnchor.constraint(equalTo: controller.view.topAnchor, constant: 12),
        ])
        let window = akJourneyWindow(controller, size: CGSize(width: 600, height: 250))
        defer { window.close() }
        row.layoutSubtreeIfNeeded()
        let baseline = row.bounds.height
        let fields = akDetailClosureTexts(row)
        let primary = try #require(fields.first)
        let season = try #require(fields.first { $0.text == "S9" })
        let accuracy = try #require(fields.first { $0.text == "98%" })
        let initial = primary.convert(primary.bounds, to: row)
        let initialSeason = season.convert(season.bounds, to: row)
        #expect(row.bounds.width > 520 && baseline >= 48)
        #expect(initial.maxX < initialSeason.minX && abs(initial.midY - initialSeason.midY) < 3)
        akDetailClosureScale(row, by: 1.75)
        controller.view.layoutSubtreeIfNeeded()
        let stacked = primary.convert(primary.bounds, to: row)
        let stackedSeason = season.convert(season.bounds, to: row)
        let stackedAccuracy = accuracy.convert(accuracy.bounds, to: row)
        #expect(row.bounds.height > baseline + 10 && row.bounds.width > 520)
        #expect(stacked.maxY + 2 <= stackedSeason.minY && stackedSeason.maxY + 2 <= stackedAccuracy.minY)
        #expect(abs(stacked.minX - stackedSeason.minX) < 8)
        #expect(fields.allSatisfy { row.bounds.contains($0.convert($0.bounds, to: row)) })
        #expect(!season.isHiddenOrHasHiddenAncestor && season.bounds.width >= season.intrinsicContentSize.width - 0.5)
        #expect(akJourneyAX(controller.view, includeSubviews: false).filter { $0.id == id && $0.isElement }.map(\.name)
            == ["Rank 1, Fixture Player, season 9, score 99,800"])
    }

    @Test func narrowSelectedHistoryKeepsSeasonAndScaledRowsInsideTheirNativeCard() throws {
        let entry = try JSONDecoder().decode(ScoreHistoryEntry.self, from: Data("""
        {"songId":"fixture-pulse","instrument":"Solo_Guitar","newScore":700000,"newRank":9,
         "accuracy":954500,"isFullCombo":false,"season":39,"changedAt":"2024-01-08T12:00:00Z",
         "scoreAchievedAt":"2024-01-08T12:00:00Z"}
        """.utf8))
        for (detail, width) in [(true, CGFloat(393)), (true, 300), (false, 600), (false, 393)] {
            let controller = NSViewController()
            let scroll = NSScrollView(frame: NSRect(origin: .zero, size: CGSize(width: width, height: 250)))
            scroll.drawsBackground = false
            let document = NSView()
            document.translatesAutoresizingMaskIntoConstraints = false
            scroll.documentView = document
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
            document.heightAnchor.constraint(equalTo: scroll.contentView.heightAnchor).isActive = true
            let row = AKSongViews.historyRow(entry, index: 1, currentSeason: 40, detail: detail)
            let card = AKSongViews.card([row])
            card.translatesAutoresizingMaskIntoConstraints = false
            document.addSubview(card)
            NSLayoutConstraint.activate([
                card.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 12),
                card.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -12),
                card.topAnchor.constraint(equalTo: document.topAnchor, constant: 12),
            ])
            controller.view = scroll
            let window = akJourneyWindow(controller, size: CGSize(width: width, height: 250))
            defer { window.close() }
            row.layoutSubtreeIfNeeded()
            let baseline = row.bounds.height
            let fields = akDetailClosureTexts(row)
            let displayedDate = try #require(entry.displayDate).formatted(date: .abbreviated, time: .omitted)
            let date = try #require(fields.first { $0.text == displayedDate })
            let score = try #require(fields.first { $0.text.contains("700,000") })
            let season = try #require(fields.first { $0.text == "S39" })
            if width >= 520 {
                let dateFrame = date.convert(date.bounds, to: row)
                let seasonFrame = season.convert(season.bounds, to: row)
                #expect(dateFrame.maxX < seasonFrame.minX && abs(dateFrame.midY - seasonFrame.midY) < 3)
            }
            #expect(date.wraps && !score.wraps)
            #expect(row.accessibilityRole() == .staticText && row.isAccessibilityElement())
            #expect(row.accessibilityLabel()?.contains("season 39") == (detail || width >= 520))
            #expect(row.accessibilityLabel()?.contains("score 700,000") == true)
            #expect(season.isHiddenOrHasHiddenAncestor == (!detail && width < 520))
            akDetailClosureScale(row, by: 1.75)
            row.layoutSubtreeIfNeeded()
            controller.view.layoutSubtreeIfNeeded()
            #expect(row.bounds.height >= 44 && row.bounds.height >= baseline)
            if width >= 520 {
                let dateFrame = date.convert(date.bounds, to: row)
                let seasonFrame = season.convert(season.bounds, to: row)
                let scoreFrame = score.convert(score.bounds, to: row)
                #expect(row.bounds.height >= baseline * 2 - 0.5)
                #expect(dateFrame.minY >= seasonFrame.maxY + 2 && seasonFrame.minY >= scoreFrame.maxY + 2)
                #expect(abs(dateFrame.minX - seasonFrame.minX) < 8 && abs(seasonFrame.minX - scoreFrame.minX) < 8)
            }
            #expect(row.bounds.maxX <= card.bounds.maxX && row.bounds.minX >= card.bounds.minX)
            #expect(row.convert(row.bounds, to: controller.view).maxX <= width + 0.5)
            #expect(akJourneyAX(controller.view, includeSubviews: false).filter {
                $0.id == (detail ? "fst.song-detail.history.detail" : "fst.song-detail.history.row.1") && $0.isElement
            }.count == 1)
            #expect(!akJourneyAX(row, includeSubviews: false).contains { $0.isElement && $0.name == "S39" })
            #expect(date.bounds.width > 0 && date.bounds.height >= date.intrinsicContentSize.height - 0.5)
            #expect(score.bounds.width > 0 && score.bounds.height >= score.intrinsicContentSize.height - 0.5)
            #expect(fields.allSatisfy { $0.isHiddenOrHasHiddenAncestor || row.bounds.contains($0.convert($0.bounds, to: row)) })
            if detail {
                #expect(!season.isHiddenOrHasHiddenAncestor)
                #expect(season.bounds.width >= season.intrinsicContentSize.width - 0.5)
                #expect(row.bounds.contains(season.convert(season.bounds, to: row)))
                #expect(row.accessibilityLabel()?.contains("season 39") == true)
                #expect(nativeHostedContent(try nativeHostedImage(season)).inkFraction > 0)
            }
            if width <= 320 {
                #expect(date.bounds.height > date.font.pointSize * 1.5)
            }
            if width >= 520 {
                #expect(row.accessibilityLabel()?.hasPrefix("\(displayedDate), season 39, score 700,000") == true)
            }
        }
    }
}
#endif
