#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Foundation
import Testing
@testable import FestivalUI

// MARK: - Fixtures

@MainActor
private func akSuggestionRenderingSong(
    _ id: String = "fixture-pulse", title: String = "Fixture Pulse and the Unusually Long Suggestion Title",
    artist: String = "Fixture Artist and the Long Ensemble", artwork: String? = nil
) throws -> Song {
    let fields: [String: Any] = [
        "songId": id, "title": title, "artist": artist, "year": 2024,
        "albumArt": artwork as Any? ?? NSNull(), "difficulty": ["guitar": 3, "drums": 2],
    ]
    return try JSONDecoder().decode(Song.self, from: JSONSerialization.data(withJSONObject: fields))
}

@MainActor
private func akSuggestionRenderingCategory(_ key: String, title: String, type: SuggestionCategoryType,
                                           instrument: Instrument? = nil) -> SuggestionCategory {
    SuggestionCategory(key: key, title: title, description: "", type: type, instrument: instrument, songs: [])
}

@MainActor
private func akSuggestionRenderingPage(_ session: FestivalSession, navigator: AKStateNavigator? = nil) -> AKSuggestionsController {
    let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: navigator, section: .suggestions)
    navigator?.context = context
    return AKSuggestionsController(context: context)
}

@MainActor
private func akSuggestionRenderingFields(_ view: NSView) -> [NSTextField] {
    (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(akSuggestionRenderingFields)
}

@MainActor
private func akSuggestionRenderingImages(_ view: NSView) -> [NSImageView] {
    (view as? NSImageView).map { [$0] } ?? view.subviews.flatMap(akSuggestionRenderingImages)
}

@MainActor
private func akSuggestionRenderingRow(_ page: AKSuggestionsController, _ index: Int = 1) throws -> AKRivalsCell {
    page.table.scrollRowToVisible(index)
    page.view.layoutSubtreeIfNeeded()
    return try #require(page.table.view(atColumn: 0, row: index, makeIfNecessary: true) as? AKRivalsCell)
}

@MainActor
private func akSuggestionRenderingMount(_ page: AKSuggestionsController, _ category: SuggestionCategory,
                                        _ items: [SuggestionSongItem]) {
    page.setGroups([AKRivalsGroup(category.key, title: category.title, subtitle: category.description,
                                  items: items.map { page.suggestionRow($0, category: category) },
                                  identifier: "fst.suggestions.category.\(category.key)")])
    page.view.layoutSubtreeIfNeeded()
}

// MARK: - Native rendering and AX

@MainActor
@Suite(.serialized)
struct AKSuggestionsRenderingTests {
    @Test(arguments: [CGFloat(1), 1.75])
    func measuredCompetitiveRowsReserveTheImageAndTrailingDelta(scale: CGFloat) throws {
        let (session, _) = try akArtworkEquivalenceSession()
        let page = akSuggestionRenderingPage(session)
        page.textScale = scale
        let window = akJourneyWindow(page, size: CGSize(width: 320, height: 610))
        defer { window.close() }
        let names = ["#12 Player with a very long name", "#13 Rival with an even longer name"]
        let delta = "▲ 125"
        let short = AKRivalsItem("short", title: "Lead", symbol: "trophy", wraps: true)
        let long = AKRivalsItem("long", title: "Comparison", label: names.joined(separator: ", "),
                                symbol: "music.note", action: {}, wraps: true,
                                pills: names.map { .init(title: $0, status: 1) }, pillSamples: names, badge: delta)
        let smallDelta = AKRivalsItem("tie", title: "Tied comparison", symbol: "music.note", wraps: true,
                                      pills: long.pills, pillSamples: names, badge: "= 0")
        page.setGroups([AKRivalsGroup("ranks", title: "Ranks", items: [short, long, smallDelta])])
        page.view.layoutSubtreeIfNeeded()
        let first = try akSuggestionRenderingRow(page, 1)
        let icon = try #require(akSuggestionRenderingImages(first).first { !$0.isHidden })
        #expect(page.table.rect(ofRow: 1).height >= AKRivalsCell.artworkSize + 12)
        #expect(first.bounds.contains(icon.convert(icon.bounds, to: first)))
        let row = try akSuggestionRenderingRow(page, 2)
        row.layoutSubtreeIfNeeded()
        let fields = akSuggestionRenderingFields(row)
        let badge = try #require(fields.first { $0.stringValue == delta })
        let badgeRect = badge.convert(badge.bounds, to: row)
        #expect(badgeRect.maxX <= row.bounds.maxX - 12 && badgeRect.width >= badge.intrinsicContentSize.width - 1)
        let frames = try names.map { name in
            let text = try #require(fields.first { $0.stringValue == name })
            let pill = try #require(text.superview)
            #expect(text.maximumNumberOfLines == 1 && text.lineBreakMode == .byTruncatingTail)
            return pill.convert(pill.bounds, to: row)
        }
        #expect(frames[0].width == frames[1].width && !frames[0].intersects(frames[1]))
        let badgeAlignment = try #require(badge.superview).convert(badge.alignmentRect(forFrame: badge.frame), to: row)
        #expect(frames.allSatisfy { $0.minX >= 66 && $0.maxX + 6 <= badgeAlignment.minX && row.bounds.contains($0) },
                "row \(row.bounds), pills \(frames), delta \(badgeRect)")
        #expect(row.accessibilityLabel() == long.label && row.accessibilityRole() == .button)
        let tie = try akSuggestionRenderingRow(page, 3)
        let tiePill = try #require(akSuggestionRenderingFields(tie).first { $0.stringValue == names[0] }?.superview)
        #expect(tiePill.bounds.width == frames[0].width)
    }

    @Test func mountedPlaceholderRecoversFromLocalArtWithoutReusingTheRow() async throws {
        let (session, transport) = try akArtworkEquivalenceSession()
        let raw = "/__fixture__/art/late.png"
        let song = try akSuggestionRenderingSong(artwork: raw)
        let row = AKRivalsCell(identifier: .init("fixture.artwork"))
        row.session = session
        let window = nativeHostedWindow(row, size: CGSize(width: 430, height: 80))
        defer { window.close() }
        row.configure(AKRivalsItem("fixture.late", title: song.title, symbol: "music.note", action: {}, song: song))
        let icon = try #require(akSuggestionRenderingImages(row).first { !$0.isHidden })
        let placeholder = try #require(icon.image)
        let edge = ArtworkTile.decodedEdge(for: AKRivalsCell.artworkSize)
        await #expect(throws: FestivalAPIError.artworkNotCached) {
            try await session.preparedArtwork(raw: raw, maxPixels: edge, allowNetwork: false)
        }
        #expect(await transport.requested().isEmpty)
        try await akArtworkEquivalenceSeed(session, raw: raw)
        session.artwork.networkGate.notifyLocalCacheUpdated()
        session.artwork.networkGate.flushLocalCacheUpdates()
        try await akJourneyAwait {
            guard let cached = session.cachedArtwork(raw: raw, maxPixels: edge),
                  let image = icon.image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return false }
            return icon.image !== placeholder && image.width == cached.width && image.height == cached.height
        }
        #expect(await transport.requested() == [raw])
        #expect(!icon.isAccessibilityElement() && row.accessibilityLabel() == song.title)
        row.prepareForReuse()
        row.configure(AKRivalsGroup("heading", title: "Rivals"))
        session.artwork.networkGate.postGenerationChange()
        #expect(icon.isHidden && icon.image == nil)
    }

    /// Headings have no artwork slot; reused rows keep the image next to the native label.
    @Test(arguments: [CGFloat(390), 1_200])
    func competitiveRowKeepsArtAndTextTogetherAcrossReuse(width: CGFloat) throws {
        let cell = AKRivalsCell(identifier: .init("fixture.competitive-row"))
        let window = nativeHostedWindow(cell, size: CGSize(width: width, height: 90))
        defer { window.close() }
        let item = AKRivalsItem("fixture.item", title: "Fixture Rival", subtitle: "Lead", symbol: "person.circle",
                                action: {}, wraps: true)
        for scale: CGFloat in [1, 1.75] {
            cell.textScale = scale
            cell.configure(item)
            cell.layoutSubtreeIfNeeded()
            let image = try #require(akSuggestionRenderingImages(cell).first { !$0.isHidden && $0.image != nil })
            let title = try #require(akSuggestionRenderingFields(cell).first { $0.stringValue == item.title })
            let art = image.convert(image.bounds, to: cell)
            let text = title.convert(title.bounds, to: cell)
            #expect(abs(art.minX - 14) <= 1 && art.width == AKRivalsCell.artworkSize)
            #expect(abs(text.minX - art.maxX - 10) <= 2)
            #expect(cell.accessibilityLabel() == item.label && cell.accessibilityRole() == .button)
            cell.prepareForReuse()
            cell.configure(AKRivalsGroup("fixture", title: "Lead Rivals"))
            cell.layoutSubtreeIfNeeded()
            let heading = try #require(akSuggestionRenderingFields(cell).first { $0.stringValue == "Lead Rivals" })
            #expect(abs(heading.convert(heading.bounds, to: cell).minX - 14) <= 2)
            #expect(cell.accessibilityRoleDescription() == "heading" && cell.accessibilityLabel() == "Lead Rivals")
            #expect(!cell.accessibilityPerformPress())
            cell.prepareForReuse()
        }
    }

    /// The single-rival heading is separate; each real row names its song and spoken rank change once.
    @Test(arguments: [390, 700])
    func rivalRowsKeepSpokenRankChangesAndVisualBadges(width: Int) throws {
        let (session, _) = try akArtworkEquivalenceSession()
        let navigator = AKStateNavigator()
        let page = akSuggestionRenderingPage(session, navigator: navigator)
        let window = akJourneyWindow(page, size: CGSize(width: width, height: 720))
        defer { window.close() }
        let song = try akSuggestionRenderingSong()
        let second = try akSuggestionRenderingSong("fixture-orbit", title: "Fixture Orbit")
        let category = akSuggestionRenderingCategory("song_rival_spotlight_fixture-rival-1",
                                                     title: "Rival Spotlight: Fixture Rival", type: .songRivals)
        let rows = [SuggestionSongItem(song: song, instrument: .lead, rivalName: "Fixture Rival", rivalRankDelta: 3),
                    SuggestionSongItem(song: second, instrument: .lead, rivalName: "Fixture Rival", rivalRankDelta: -1)]
        akSuggestionRenderingMount(page, category, rows)
        let heading = try akSuggestionRenderingRow(page, 0)
        #expect(heading.accessibilityRoleDescription() == "heading")
        #expect(heading.accessibilityLabel() == "Rival Spotlight: Fixture Rival")
        for (index, expected) in ["3 ranks ahead of Fixture Rival", "1 rank behind Fixture Rival"].enumerated() {
            let row = try akSuggestionRenderingRow(page, index + 1)
            let name = try #require(row.accessibilityLabel())
            #expect(name.contains(expected) && name.components(separatedBy: "Fixture Rival").count - 1 == 1)
            #expect(!name.contains("+3") && !name.contains("-1"))
            #expect(name.contains(rows[index].song.title) && name.contains("Fixture Artist") && name.contains("Lead"))
            #expect(row.accessibilityRole() == .button && row.accessibilityPerformPress())
            #expect(akJourneyAX(row).filter(\.isElement).allSatisfy { $0.id == row.accessibilityIdentifier() })
            let detail = try #require(akSuggestionRenderingFields(row).first { $0.stringValue.contains("Lead") })
            #expect(detail.stringValue == (index == 0 ? "+3 · Lead" : "-1 · Lead"))
            #expect(!detail.stringValue.contains("Fixture Rival"))
            #expect(page.table.rect(ofRow: index + 1).height >= 48)
        }
        #expect(navigator.pushed == [.songDetail(song), .songDetail(second)])
        #expect(page.table.rect(ofRow: 1).maxY <= page.table.rect(ofRow: 2).minY + 0.5)

        let mixed = akSuggestionRenderingCategory("song_rival_battleground", title: "Battleground Songs", type: .songRivals)
        let mixedRows = [SuggestionSongItem(song: song, instrument: .lead, rivalName: "Battleground Champion", rivalRankDelta: 1),
                         SuggestionSongItem(song: second, instrument: .lead, rivalName: "Fixture Rival", rivalRankDelta: -1)]
        akSuggestionRenderingMount(page, mixed, mixedRows)
        for (index, expected) in ["1 rank ahead", "1 rank behind"].enumerated() {
            let row = try akSuggestionRenderingRow(page, index + 1)
            let name = try #require(row.accessibilityLabel())
            let rival = index == 0 ? "Battleground Champion" : "Fixture Rival"
            #expect(name.contains(rival) && name.contains(expected) && name.components(separatedBy: rival).count - 1 == 1)
            #expect(!name.contains("ahead of") && !name.contains("behind Fixture Rival"))
            let field = try #require(akSuggestionRenderingFields(row).first { $0.stringValue.contains(rival) })
            #expect(field.stringValue == "\(rival) · \(index == 0 ? "+1" : "-1") · Lead")
            #expect(!field.isHidden && !field.stringValue.contains("\u{2026}"))
        }

        let climb = akSuggestionRenderingCategory("song_rival_pct_push", title: "Climb Past Fixture Rival", type: .songRivals)
        akSuggestionRenderingMount(page, climb, [rows[1]])
        let climbHeading = try akSuggestionRenderingRow(page, 0)
        let climbRow = try akSuggestionRenderingRow(page)
        #expect(climbHeading.accessibilityLabel() == "Climb Past Fixture Rival")
        #expect(climbHeading.accessibilityRoleDescription() == "heading")
        #expect(climbRow.accessibilityRole() == .button)
        #expect(climbRow.accessibilityLabel()?.contains("1 rank behind Fixture Rival") == true)
        #expect(climbRow.accessibilityLabel()?.components(separatedBy: "Fixture Rival").count == 2)
        let order = akJourneyReachableAX(page.view)
        let headingIndex = try #require(order.firstIndex { $0.id == climbHeading.accessibilityIdentifier() })
        let rowIndex = try #require(order.firstIndex { $0.id == climbRow.accessibilityIdentifier() })
        #expect(headingIndex < rowIndex)

        let withoutAnnotation = SuggestionSongItem(song: second, instrument: .lead, rivalRankDelta: -1)
        akSuggestionRenderingMount(page, climb, [withoutAnnotation])
        let fallback = try akSuggestionRenderingRow(page)
        #expect(fallback.accessibilityLabel()?.contains("1 rank behind Fixture Rival") == true)
        #expect(fallback.accessibilityLabel()?.components(separatedBy: "Fixture Rival").count == 2)
    }

    /// The spotlight restacks its full native text at accessibility scale without overlapping rows.
    @Test func spotlightRowsRestackAtNativeAccessibilityScale() throws {
        let (session, _) = try akArtworkEquivalenceSession()
        let song = try akSuggestionRenderingSong()
        let second = try akSuggestionRenderingSong("fixture-orbit", title: "Fixture Orbit")
        let category = akSuggestionRenderingCategory("song_rival_spotlight_fixture-rival-1",
                                                     title: "Rival Spotlight: Fixture Rival", type: .songRivals)
        let items = [SuggestionSongItem(song: song, instrument: .lead, rivalName: "Fixture Rival", rivalRankDelta: 3),
                     SuggestionSongItem(song: second, instrument: .lead, rivalName: "Fixture Rival", rivalRankDelta: -1)]
        var heights: [CGFloat] = []
        var windows: [NSWindow] = []
        defer { windows.forEach { $0.close() } }
        for scale in [CGFloat(1), 2] {
            let page = akSuggestionRenderingPage(session)
            page.textScale = scale
            let window = akJourneyWindow(page, size: CGSize(width: 700, height: 720))
            windows.append(window)
            akSuggestionRenderingMount(page, category, items)
            let first = try akSuggestionRenderingRow(page)
            let second = try akSuggestionRenderingRow(page, 2)
            for (row, expected) in [(first, "3 ranks ahead of Fixture Rival"), (second, "1 rank behind Fixture Rival")] {
                let name = try #require(row.accessibilityLabel())
                #expect(name.contains(expected) && name.components(separatedBy: "Fixture Rival").count - 1 == 1)
                #expect(row.accessibilityRole() == .button)
                let field = try #require(akSuggestionRenderingFields(row).first { $0.stringValue.contains("Lead") })
                #expect(field.maximumNumberOfLines == 0 && field.lineBreakMode == .byWordWrapping)
            }
            let firstFrame = page.table.rect(ofRow: 1)
            let secondFrame = page.table.rect(ofRow: 2)
            #expect(firstFrame.maxY <= secondFrame.minY + 0.5)
            heights.append(firstFrame.height)
        }
        #expect(heights.count == 2 && heights[1] > heights[0] + 10)
    }

    /// The real row retains cached decorative art, full wrapping and metadata order at Mac accessibility scale.
    @Test func cachedArtworkAndMetadataGrowWithoutLosingTheSpokenRow() async throws {
        let (session, transport) = try akArtworkEquivalenceSession()
        let raw = "/__fixture__/art/pulse.png"
        try await akArtworkEquivalenceSeed(session, raw: raw)
        let edge = ArtworkTile.decodedEdge(for: 44)
        _ = try await session.preparedArtwork(raw: raw, maxPixels: edge, allowNetwork: false)
        let cached = try #require(session.cachedArtwork(raw: raw, maxPixels: edge))
        let song = try akSuggestionRenderingSong(artwork: raw)
        let category = akSuggestionRenderingCategory("star_gains", title: "Star Gains", type: .starProgress)
        let item = SuggestionSongItem(song: song, instrument: .lead, stars: 4)
        var heights: [CGFloat] = []
        var fonts: [CGFloat] = []
        var windows: [NSWindow] = []
        defer { windows.forEach { $0.close() } }
        for scale in [CGFloat(1), 2] {
            let page = akSuggestionRenderingPage(session)
            page.textScale = scale
            let window = akJourneyWindow(page, size: CGSize(width: 320, height: 640))
            windows.append(window)
            akSuggestionRenderingMount(page, category, [item])
            let row = try akSuggestionRenderingRow(page)
            let name = try #require(row.accessibilityLabel())
            let title = try #require(name.range(of: song.title))
            let artist = try #require(name.range(of: "\(song.artist ?? "") · 2024"))
            let stars = try #require(name.range(of: "4 stars"))
            let instrument = try #require(name.range(of: "Lead"))
            #expect(title.upperBound <= artist.lowerBound && artist.upperBound <= stars.lowerBound && stars.upperBound <= instrument.lowerBound)
            #expect(row.accessibilityRole() == .button && row.accessibilityPerformPress())
            #expect(akJourneyAX(row).filter(\.isElement).allSatisfy { $0.id == row.accessibilityIdentifier() })
            #expect(!akJourneyAX(page.view).contains { $0.name.contains("artwork") || $0.name == "music.note" })
            let fields = akSuggestionRenderingFields(row)
            let titleField = try #require(fields.first { $0.stringValue == song.title })
            let artistField = try #require(fields.first { $0.stringValue.hasPrefix("Fixture Artist") })
            let detail = try #require(fields.first { $0.stringValue == "Lead" })
            let rating = try #require(qzNativeControl("\(row.accessibilityIdentifier()).stars", in: row) as? AKStarRating)
            #expect(rating.arrangedSubviews.count == 4 && rating.toolTip == "4 stars")
            #expect(rating.frame.minY >= detail.frame.maxY - 0.5)
            #expect(artistField.frame.minY >= rating.frame.maxY - 0.5)
            #expect(titleField.maximumNumberOfLines == 0 && artistField.maximumNumberOfLines == 0 && detail.maximumNumberOfLines == 0)
            #expect(titleField.lineBreakMode == .byWordWrapping && artistField.lineBreakMode == .byWordWrapping
                    && detail.lineBreakMode == .byWordWrapping)
            #expect(titleField.frame.minY >= artistField.frame.maxY - 0.5)
            #expect(artistField.frame.minY >= detail.frame.maxY - 0.5)
            if scale == 2 {
                #expect(titleField.frame.height > (titleField.font?.pointSize ?? 0) * 1.25)
                #expect(artistField.frame.height > (artistField.font?.pointSize ?? 0) * 1.25)
            }
            let icon = try #require(akSuggestionRenderingImages(row).first { $0.image != nil })
            let rendered = try #require(icon.image?.cgImage(forProposedRect: nil, context: nil, hints: nil))
            #expect(rendered.width == cached.width && rendered.height == cached.height)
            #expect(!icon.isAccessibilityElement())
            #expect(page.table.rect(ofRow: 1).height >= 48 && page.table.rect(ofRow: 1).width <= 320)
            heights.append(page.table.rect(ofRow: 1).height)
            fonts.append(titleField.font?.pointSize ?? 0)
        }
        #expect(heights.count == 2 && heights[1] > heights[0] * 1.35)
        #expect(fonts.count == 2 && fonts[1] >= fonts[0] * 1.9)
        #expect(await transport.requested() == [raw])
    }

    /// Near-FC keeps independent FC/accuracy values; variety only adds a genuinely supplied chart.
    @Test func nearFCMetadataAndExplicitVarietyChartAreNativeAndSpoken() throws {
        let (session, _) = try akArtworkEquivalenceSession()
        let page = akSuggestionRenderingPage(session)
        let window = akJourneyWindow(page, size: CGSize(width: 380, height: 640))
        defer { window.close() }
        let song = try akSuggestionRenderingSong()
        let near = akSuggestionRenderingCategory("near_fc_any", title: "FC These Next!", type: .nearFC, instrument: .lead)
        for (percent, fullCombo, visible, spoken) in [
            (98.5, true, "FC · 98.5% · Lead", "Full combo, accuracy 98.5 percent"),
            (95.5, false, "95.5% · Lead", "accuracy 95.5 percent"),
        ] {
            let item = SuggestionSongItem(song: song, instrument: .lead, stars: 5, percent: percent, fullCombo: fullCombo)
            akSuggestionRenderingMount(page, near, [item])
            let row = try akSuggestionRenderingRow(page)
            let detail = try #require(akSuggestionRenderingFields(row).first { $0.stringValue == visible })
            #expect(!detail.isHidden)
            #expect(row.accessibilityLabel()?.contains(spoken) == true)
            #expect(row.accessibilityLabel()?.contains("Lead") == true)
            if !fullCombo { #expect(row.accessibilityLabel()?.contains("Full combo") == false) }
            #expect(!detail.stringValue.contains("stars"))
        }
        let variety = akSuggestionRenderingCategory("variety_pack", title: "Variety Pack", type: .varietyPack)
        let explicit = SuggestionSongItem(song: song, instrument: .drums, stars: 6, percent: 99, fullCombo: true)
        akSuggestionRenderingMount(page, variety, [explicit])
        let row = try akSuggestionRenderingRow(page)
        #expect(row.accessibilityLabel()?.contains("Drums") == true)
        #expect(row.accessibilityLabel()?.contains("99") == false && row.accessibilityLabel()?.contains("stars") == false)
        let detail = try #require(akSuggestionRenderingFields(row).first { $0.stringValue == "Drums" })
        #expect(!detail.isHidden)
        akSuggestionRenderingMount(page, variety, [SuggestionSongItem(song: song, stars: 6, percent: 99, fullCombo: true)])
        let chartless = try akSuggestionRenderingRow(page)
        #expect(chartless.accessibilityLabel()?.contains("Drums") == false)
        #expect(akSuggestionRenderingFields(chartless).allSatisfy { !$0.stringValue.contains("99") && !$0.stringValue.contains("stars") })
    }

    @Test func unfcAccuracyKeepsItsDecimalAndDoesNotClaimAFullCombo() throws {
        let (session, _) = try akArtworkEquivalenceSession()
        let page = akSuggestionRenderingPage(session)
        let window = akJourneyWindow(page, size: CGSize(width: 380, height: 640))
        defer { window.close() }
        let song = try akSuggestionRenderingSong()
        let category = akSuggestionRenderingCategory("unfc_Solo_Guitar", title: "Finish the FC", type: .nearFC, instrument: .lead)
        for (percent, visible) in [(98.5, "98.5%"), (98.54, "98.5%"), (99.9, "99.9%"), (100, "99.9%")] {
            let item = SuggestionSongItem(song: song, percent: percent, fullCombo: false)
            akSuggestionRenderingMount(page, category, [item])
            let row = try akSuggestionRenderingRow(page)
            #expect(akSuggestionRenderingFields(row).contains { $0.stringValue == visible && !$0.isHidden })
            #expect(row.accessibilityLabel()?.contains("Accuracy \(visible.dropLast()) percent") == true)
            #expect(row.accessibilityLabel()?.contains("Full combo") == false)
            #expect(row.accessibilityRole() == .button)
            #expect(akJourneyAX(row).filter(\.isElement).allSatisfy { $0.id == row.accessibilityIdentifier() })
        }
        for percent: Double? in [nil, 0, -1, .nan, .infinity] {
            akSuggestionRenderingMount(page, category, [SuggestionSongItem(song: song, percent: percent)])
            let row = try akSuggestionRenderingRow(page)
            #expect(row.accessibilityLabel() == "\(song.title), \(song.artist) · 2024")
            #expect(!akSuggestionRenderingFields(row).contains { $0.stringValue.contains("%") })
        }
    }

    /// The generator's actual near-FC score and variety discovery rows use the same native projection.
    @Test(arguments: [AKSuggestionsFixture.nearFC, .variety])
    func generatedDiscoveryMetadataReachesTheNativeRow(fixture: AKSuggestionsFixture) throws {
        let songs = try (0..<fixture.count).map {
            try JSONDecoder().decode(Song.self, from: JSONSerialization.data(withJSONObject: fixture.song($0)))
        }
        let scores = try JSONDecoder().decode([PlayerScore].self, from: JSONSerialization.data(withJSONObject: fixture.scores()))
        var index: [String: [Instrument: PlayerScore]] = [:]
        for score in scores { index[score.songId, default: [:]][score.instrument] = score }
        let generator = SuggestionGenerator(options: .init(seed: 7, disableSkipping: true, fixedDisplayCount: 3, currentSeason: 9))
        generator.setSource(songs: songs, scoresIndex: index)
        let key = fixture == .nearFC ? "near_fc_any" : "variety_pack"
        var category: SuggestionCategory?
        for _ in 0..<100 {
            let batch = generator.getNext(3)
            category = batch.first { $0.key == key }
            if category != nil || batch.isEmpty { break }
        }
        let generated = try #require(category)
        let (session, _) = try akArtworkEquivalenceSession()
        let page = akSuggestionRenderingPage(session)
        let window = akJourneyWindow(page, size: CGSize(width: 700, height: 720))
        defer { window.close() }
        akSuggestionRenderingMount(page, generated, generated.songs)
        let row = try akSuggestionRenderingRow(page)
        let item = try #require(generated.songs.first)
        #expect(row.accessibilityRole() == .button && row.accessibilityPerformPress())
        #expect(row.accessibilityLabel()?.contains(item.song.title) == true)
        if fixture == .nearFC {
            #expect(item.instrument == .lead && item.fullCombo == false && item.percent == 95.5)
            #expect(row.accessibilityLabel()?.contains("accuracy 95.5 percent") == true)
            #expect(akSuggestionRenderingFields(row).contains { $0.stringValue == "95.5% · Lead" && !$0.isHidden })
        } else {
            #expect(item.instrument == nil)
            #expect(row.accessibilityLabel()?.contains("Lead") == false && row.accessibilityLabel()?.contains("Drums") == false)
            #expect(akSuggestionRenderingFields(row).allSatisfy { !$0.stringValue.contains("%") && !$0.stringValue.contains("stars") })
        }
    }
}
#endif
