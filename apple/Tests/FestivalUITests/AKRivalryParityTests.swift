#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import Testing
@testable import FestivalUI

// MARK: - Rivalry parity

/// - Parameter view: Root of the hosted native row.
/// - Returns: Image views below that root, including hidden ones.
@MainActor
private func rivalryParityImages(_ view: NSView) -> [NSImageView] {
    let image = (view as? NSImageView).map { [$0] } ?? []
    return image + view.subviews.flatMap(rivalryParityImages)
}

/// - Parameters:
///   - page: The hosted rivalry controller.
///   - id: The comparison row's stable identifier.
/// - Returns: The corresponding native cell, if present.
@MainActor
private func rivalryParityCell(_ page: AKRivalryController, id: String) -> AKRivalsCell? {
    for row in 0..<page.table.numberOfRows {
        guard let cell = page.table.view(atColumn: 0, row: row, makeIfNecessary: true) as? AKRivalsCell else { continue }
        if cell.accessibilityIdentifier() == id { return cell }
    }
    return nil
}

/// - Parameter view: Root of a mounted row.
/// - Returns: Native text fields, including decorative fields.
@MainActor
private func rivalryParityFields(_ view: NSView) -> [NSTextField] {
    let field = (view as? NSTextField).map { [$0] } ?? []
    return field + view.subviews.flatMap(rivalryParityFields)
}

/// - Parameters:
///   - image: A rendered native row.
///   - y: A vertical sample in points from the bitmap's top.
///   - height: The rendered row's height in points.
/// - Returns: Mean premultiplied RGBA in the quiet trailing part of the row.
@MainActor
private func rivalryParityLine(_ image: CGImage, y: CGFloat, height: CGFloat) throws -> [CGFloat] {
    let bitmap = NSBitmapImageRep(cgImage: image)
    let scale = CGFloat(image.height) / height
    let row = min(image.height - 1, max(0, Int(y * scale)))
    let start = Int(CGFloat(image.width) * 0.6)
    let end = Int(CGFloat(image.width) * 0.85)
    var sum = [CGFloat](repeating: 0, count: 4)
    for x in start..<end {
        let color = try #require(bitmap.colorAt(x: x, y: row)?.usingColorSpace(.deviceRGB))
        sum[0] += color.redComponent * color.alphaComponent
        sum[1] += color.greenComponent * color.alphaComponent
        sum[2] += color.blueComponent * color.alphaComponent
        sum[3] += color.alphaComponent
    }
    return sum.map { $0 / CGFloat(end - start) }
}

/// - Parameters:
///   - first: First rendered line.
///   - second: Second rendered line.
/// - Returns: Greatest component difference.
private func rivalryParityDifference(_ first: [CGFloat], _ second: [CGFloat]) -> CGFloat {
    zip(first, second).map { abs($0 - $1) }.max() ?? 0
}

/// - Parameters:
///   - image: A rendered native row.
///   - point: A sample in points from the bitmap's top-left.
///   - size: The rendered row's size in points.
/// - Returns: Premultiplied RGBA at the sample.
@MainActor
private func rivalryParityPixel(_ image: CGImage, point: CGPoint, size: CGSize) throws -> [CGFloat] {
    let bitmap = NSBitmapImageRep(cgImage: image)
    let x = min(image.width - 1, max(0, Int(point.x * CGFloat(image.width) / size.width)))
    let y = min(image.height - 1, max(0, Int(point.y * CGFloat(image.height) / size.height)))
    let color = try #require(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
    return [color.redComponent * color.alphaComponent, color.greenComponent * color.alphaComponent,
            color.blueComponent * color.alphaComponent, color.alphaComponent]
}

@Suite(.serialized)
struct AKRivalryGeometryParityTests {
    /// Checks the real comparison rows rather than a synthetic card or copied Duo layout.
    @MainActor
    @Test(arguments: [CGFloat(951), CGFloat(400)])
    func rivalryGroupsRowsAndAlignsTrailingDeltas(width: CGFloat) async throws {
        let (service, origin) = try await RivalsMockService.isolated(arguments: [])
        defer { service.terminate() }
        let session = try akJourneySession(origin: origin, account: ("fixture-riv", "Fixture Riv"))
        let navigator = AKStateNavigator()
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: navigator, section: .rivals)
        navigator.context = context
        let page = AKRivalryController(context: context, rivalId: "f1c749eb07c32578cfa3e59ec38c03a8",
                                       mode: "closest_battles", name: nil, scope: .song(instruments: ["Solo_Guitar"]))
        let window = akJourneyWindow(page, size: CGSize(width: width, height: 1100))
        defer { window.close() }

        let songs = ["fixture-drift", "fixture-pulse", "fixture-orbit", "fixture-echo"]
        let ids = songs.map { "fst.rivalry.song.\($0)|Solo_Guitar||" }
        try await akJourneyAwait {
            let rows = akJourneyReachableAX(page.view).filter { $0.id.hasPrefix("fst.rivalry.song.") }
            return rows.map(\.id) == ids && rows.map(\.role) == ["AXStaticText", "AXButton", "AXButton", "AXStaticText"]
        }
        page.view.layoutSubtreeIfNeeded()
        let nodes = akJourneyReachableAX(page.view)
        let rows = nodes.filter { $0.id.hasPrefix("fst.rivalry.song.") }
        #expect(rows.map(\.id) == ids)
        #expect(rows.map(\.enabled) == [false, true, true, false])
        #expect(rows.map(\.name) == [
            "Fixture Drift, Lead, you rank 30, Fixture Rival Golf ranks 30, tied",
            "Fixture Pulse, Lead, you rank 12, Fixture Rival Golf ranks 13, you lead",
            "Fixture Orbit, Lead, you rank 40, Fixture Rival Golf ranks 20, Fixture Rival Golf leads",
            "Fixture Echo, Lead, you rank 5, Fixture Rival Golf ranks 45, you lead",
        ])
        let titleIndex = try #require(nodes.firstIndex { $0.id == "fst.rivalry.title" })
        let firstRowIndex = try #require(nodes.firstIndex { $0.id == ids[0] })
        #expect(titleIndex < firstRowIndex)
        #expect(!nodes.contains { $0.id == "fst.rivals.section.closest_battles" })
        #expect(page.quickLinks?.isAvailable == false)

        let cells = try ids.map { try #require(rivalryParityCell(page, id: $0)) }
        let frames = cells.map { $0.convert($0.bounds, to: page.table) }
        #expect(frames[0].width >= width - 40, "Unexpected table width: \(frames[0].width), window: \(width)")
        for index in cells.indices {
            #expect(cells[index].bounds.height >= 44)
            #expect(akJourneyReachableAX(cells[index]).map(\.id) == [ids[index]])
            #expect(abs(frames[index].minX - frames[0].minX) < 1)
            #expect(abs(frames[index].width - frames[0].width) < 1)
            if index > 0 {
                #expect(abs(frames[index - 1].maxY - frames[index].minY) < 1)
            }
        }

        let badgeText = ["= 0", "▲ 1", "▼ 20", "▲ 40"]
        let badgeColors: [NSColor] = [.labelColor, BrandTokens.statusGreen.nsColor,
                                      RivalStatusText.readable(BrandTokens.statusRed).nsColor,
                                      BrandTokens.statusGreen.nsColor]
        var badgeFrames: [CGRect] = []
        for index in cells.indices {
            let cell = cells[index]
            cell.layoutSubtreeIfNeeded()
            let fields = rivalryParityFields(cell).filter { !$0.isHiddenOrHasHiddenAncestor }
            let badge = try #require(fields.first { $0.stringValue == badgeText[index] })
            let badgeFrame = badge.convert(badge.bounds, to: page.table)
            badgeFrames.append(badgeFrame)
            #expect(badge.textColor == badgeColors[index], "\(songs[index]) delta color")
            #expect(cell.bounds.contains(badge.convert(badge.bounds, to: cell)))
            let standings = fields.filter { $0.stringValue.hasPrefix("#") }
            #expect(standings.count == 2)
            for standing in standings {
                let frame = standing.convert(standing.bounds, to: page.table)
                #expect(frame.maxX <= badgeFrame.minX, "\(songs[index]) standing overlaps its trailing delta")
            }
        }
        let leadingEdges = badgeFrames.map(\.minX)
        let trailingEdges = badgeFrames.map(\.maxX)
        #expect((leadingEdges.max() ?? 0) - (leadingEdges.min() ?? 0) < 2
                || (trailingEdges.max() ?? 0) - (trailingEdges.min() ?? 0) < 2,
                "Delta column must align across rows: \(badgeFrames)")

        let images = try cells.map { cell in
            let rect = cell.convert(cell.bounds, to: page.view)
            try #require(page.view.bounds.contains(rect))
            return try nativeHostedCache(page.view, in: rect)
        }
        for index in cells.indices {
            let image = images[index]
            let height = cells[index].bounds.height
            if index > 0 {
                let upper = try rivalryParityLine(image, y: 6, height: height)
                let lower = try rivalryParityLine(image, y: height - 6, height: height)
                let edgeDifferences = try [CGFloat(0.5), 1, 1.5].flatMap { inset in
                    [rivalryParityDifference(try rivalryParityLine(image, y: inset, height: height), upper),
                     rivalryParityDifference(try rivalryParityLine(image, y: height - inset, height: height), lower)]
                }
                #expect((edgeDifferences.max() ?? 0) > 0.02,
                        "Missing rendered hairline before \(songs[index]) at width \(width)")
            }
            let size = cells[index].bounds.size
            let cornerDifferences = try [CGFloat(3), height - 3].map { y in
                rivalryParityDifference(try rivalryParityPixel(image, point: CGPoint(x: 2, y: y), size: size),
                                        try rivalryParityPixel(image, point: CGPoint(x: 20, y: y), size: size))
            }
            if index == 0 || index == cells.count - 1 {
                #expect((cornerDifferences.max() ?? 0) > 0.02, "Missing outside card corner for \(songs[index])")
            } else {
                #expect((cornerDifferences.max() ?? 0) < 0.02, "Unexpected per-row card corner for \(songs[index])")
            }
        }

    }

    /// The fixed column follows the actual table's trailing edge at both widths.
    @MainActor
    @Test func rivalryDeltaColumnTracksTableWidth() async throws {
        let (service, origin) = try await RivalsMockService.isolated(arguments: [])
        defer { service.terminate() }
        var gaps: [CGFloat] = []
        for width in [CGFloat(951), CGFloat(400)] {
            let session = try akJourneySession(origin: origin, account: ("fixture-riv", "Fixture Riv"))
            let navigator = AKStateNavigator()
            let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: navigator, section: .rivals)
            navigator.context = context
            let page = AKRivalryController(context: context, rivalId: "f1c749eb07c32578cfa3e59ec38c03a8",
                                           mode: "closest_battles", name: nil, scope: .song(instruments: ["Solo_Guitar"]))
            let window = akJourneyWindow(page, size: CGSize(width: width, height: 1100))
            defer { window.close() }
            let id = "fst.rivalry.song.fixture-drift|Solo_Guitar||"
            try await akJourneyAwait { rivalryParityCell(page, id: id) != nil }
            page.view.layoutSubtreeIfNeeded()
            let cell = try #require(rivalryParityCell(page, id: id))
            cell.layoutSubtreeIfNeeded()
            let badge = try #require(rivalryParityFields(cell).first {
                $0.stringValue == "= 0" && !$0.isHiddenOrHasHiddenAncestor
            })
            let rowFrame = cell.convert(cell.bounds, to: page.table)
            let badgeFrame = badge.convert(badge.bounds, to: page.table)
            #expect(abs(rowFrame.width - width) < 40)
            gaps.append(rowFrame.maxX - badgeFrame.maxX)
        }
        #expect(abs(gaps[0] - gaps[1]) < 2, "Delta column must remain trailing at both widths: \(gaps)")
    }
}

/// Checks chart presentation independently from catalogue-backed navigation.
@MainActor
@Test func rivalryShowsKnownChartIconsWithoutMakingUnresolvedSongsActionable() async throws {
    let origin = try await RivalsMockService.shared.baseURL()
    let session = try akJourneySession(origin: origin, account: ("fixture-riv", "Fixture Riv"))
    let navigator = AKStateNavigator()
    let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: navigator, section: .rivals)
    navigator.context = context
    let page = AKRivalryController(context: context, rivalId: "f1c749eb07c32578cfa3e59ec38c03a8",
                                   mode: "closest_battles", name: nil, scope: .song(instruments: ["Solo_Guitar"]))
    let window = akJourneyWindow(page, size: CGSize(width: 951, height: 669))
    defer { window.close() }

    let songs = ["fixture-drift", "fixture-pulse", "fixture-orbit", "fixture-echo"]
    let ids = songs.map { "fst.rivalry.song.\($0)|Solo_Guitar||" }
    try await akJourneyAwait {
        let rows = akJourneyReachableAX(page.view).filter { $0.id.hasPrefix("fst.rivalry.song.") }
        return rows.map(\.id) == ids && rows[1].role == "AXButton" && rows[2].role == "AXButton"
    }
    let rows = akJourneyReachableAX(page.view).filter { $0.id.hasPrefix("fst.rivalry.song.") }
    #expect(rows.map(\.id) == ids)
    #expect(rows.map(\.name) == [
        "Fixture Drift, Lead, you rank 30, Fixture Rival Golf ranks 30, tied",
        "Fixture Pulse, Lead, you rank 12, Fixture Rival Golf ranks 13, you lead",
        "Fixture Orbit, Lead, you rank 40, Fixture Rival Golf ranks 20, Fixture Rival Golf leads",
        "Fixture Echo, Lead, you rank 5, Fixture Rival Golf ranks 45, you lead",
    ])
    #expect(rows.map(\.role) == ["AXStaticText", "AXButton", "AXButton", "AXStaticText"])
    #expect(rows.map(\.enabled) == [false, true, true, false])

    page.view.layoutSubtreeIfNeeded()
    for (index, id) in ids.enumerated() {
        let cell = try #require(rivalryParityCell(page, id: id))
        let images = rivalryParityImages(cell).filter { !($0 is AKArtworkIconView) }
        let chart = try #require(images.count == 1 ? images.first : nil, "Expected one instrument image for \(songs[index])")
        #expect(!chart.isHiddenOrHasHiddenAncestor, "Missing visible Lead icon for \(songs[index])")
        #expect(chart.image != nil, "Missing Lead image for \(songs[index])")
        if !chart.isHiddenOrHasHiddenAncestor {
            #expect(cell.bounds.contains(chart.convert(chart.bounds, to: cell)), "Clipped Lead icon for \(songs[index])")
        }
        #expect(akJourneyReachableAX(cell).map(\.id) == [id])
    }

    for index in [0, 3] {
        let cell = try #require(rivalryParityCell(page, id: ids[index]))
        #expect(!cell.accessibilityPerformPress())
        #expect(navigator.pushed.isEmpty)
    }
    for index in [1, 2] {
        let cell = try #require(rivalryParityCell(page, id: ids[index]))
        #expect(cell.accessibilityPerformPress())
        guard case let .songDetail(song)? = navigator.pushed.last else {
            Issue.record("Resolved song did not open: \(songs[index])")
            continue
        }
        #expect(song.songId == songs[index])
    }
    #expect(navigator.pushed.count == 2)
}
#endif
