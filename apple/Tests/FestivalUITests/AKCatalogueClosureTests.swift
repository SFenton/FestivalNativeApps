#if os(macOS)
import AppKit
import FestivalAppSupport
@testable import FestivalCore
import Foundation
import Testing
@testable import FestivalUI

@MainActor
private func akCatalogueClosureEntry(_ id: String = "fixture-pulse", title: String = "Fixture Pulse",
                                     shop: Bool = false, fields: [SongMetadataField] = [],
                                     badges: [SongInstrumentBadge] = [], membership: Bool = false) -> AKSongsEntry {
    AKSongsEntry(id: id, title: title, subtitle: "Synthetic Quartet", detail: nil, artwork: nil,
                 highlight: shop ? .leavingTomorrow : nil, showsShopMembership: membership,
                 action: shop ? "Open Official Item Shop" : nil, actionID: shop ? "fst.shop.external.\(id)" : nil,
                 identifier: membership ? "fst.songs.row.\(id)" : "fst.shop.song.\(id)",
                 accessibility: "\(title), Synthetic Quartet",
                 actionAccessibility: shop ? "\(title), Open Official Item Shop" : nil,
                 rowIsButton: !shop || membership, badges: badges, fields: fields)
}

@MainActor
private func akCatalogueClosureCard(_ list: AKSongsList, _ index: Int = 0) throws -> NSView {
    let collection = try #require(list.scrollView.documentView as? NSCollectionView)
    return try #require(collection.item(at: IndexPath(item: index, section: 0))?.view)
}

@MainActor
@Suite(.serialized)
struct AKCatalogueClosureTests {
    @Test func mixedCatalogueRowsRemeasureWrappedTitlesWithoutChangingPlainNeighbours() throws {
        let list = AKSongsList(identifier: "fst.songs.list")
        let controller = NSViewController()
        controller.view = list
        let window = akJourneyWindow(controller, size: CGSize(width: 410, height: 850))
        defer { window.close() }
        let title = "A long title that wraps onto multiple lines only when text is enlarged"
        let entries = [
            akCatalogueClosureEntry("first", title: "First"),
            akCatalogueClosureEntry("score", badges: [.init(instrument: .lead, status: .fullCombo)]),
            akCatalogueClosureEntry("long", title: title),
            akCatalogueClosureEntry("last", title: "Last"),
        ]
        list.update([AKSongsGroup(id: "", title: "", entries: entries)],
                    session: FestivalSession(factory: { throw FestivalAPIError.invalidResource }))
        for scale in [CGFloat(1), 1.75, 1] {
            list.textScale = scale
            list.layoutSubtreeIfNeeded()
            let frames = try entries.indices.map { try akCatalogueClosureCard(list, $0).frame }
            #expect(frames[0].height == frames[3].height)
            #expect(frames[1].height > frames[0].height)
            if scale > 1 { #expect(frames[2].height > frames[0].height) }
            else { #expect(frames[2].height == frames[0].height) }
            for index in 1..<frames.count { #expect(frames[index].minY > frames[index - 1].maxY) }
            let row = try #require(akJourneyAX(list, includeSubviews: false).first { $0.isElement && $0.id == entries[2].identifier })
            #expect(row.role == "AXButton" && row.name == "\(title), Synthetic Quartet")
        }
    }

    @Test func catalogueTextGrowsAndKeepsItsNativeActionSeparate() throws {
        let title = "A deliberately long catalogue title that should wrap instead of being cut off when text is enlarged"
        var heights: [CGFloat] = []
        var sizes: [CGFloat] = []
        for scale in [CGFloat(1), 1.75] {
            let list = AKSongsList(identifier: "fst.shop.list")
            list.textScale = scale
            let controller = NSViewController()
            controller.view = list
            let window = akJourneyWindow(controller, size: CGSize(width: 900, height: 650))
            defer { window.close() }
            let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
            list.update([AKSongsGroup(id: "", title: "", entries: [
                akCatalogueClosureEntry(title: title, shop: true), akCatalogueClosureEntry("fixture-orbit", title: "Orbit"),
            ])], session: session)
            list.layoutSubtreeIfNeeded()
            let card = try akCatalogueClosureCard(list)
            let field = try #require(card.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == title })
            let action = try #require(qzNativeControl("fst.shop.external.fixture-pulse", in: card) as? NSButton)
            let nodes = akJourneyAX(list, includeSubviews: false)
            let row = try #require(nodes.firstIndex { $0.id == "fst.shop.song.fixture-pulse" && $0.isElement })
            let actionIndex = try #require(nodes.firstIndex { $0.id == "fst.shop.external.fixture-pulse" && $0.isElement })
            #expect(nodes.filter { $0.id == "fst.shop.song.fixture-pulse" && $0.isElement }.count == 1)
            #expect(nodes.filter { $0.id == "fst.shop.external.fixture-pulse" && $0.isElement }.count == 1)
            #expect(nodes[row].role == "AXStaticText" && nodes[row].name == "\(title), Synthetic Quartet")
            #expect(nodes[actionIndex].role == "AXButton" && nodes[actionIndex].enabled
                && nodes[actionIndex].name == "\(title), Open Official Item Shop")
            #expect(row < actionIndex)
            #expect(!card.accessibilityPerformPress())
            #expect(action.frame.height >= 44 && abs(action.frame.width - (card.bounds.width - 20)) < 1)
            #expect(field.maximumNumberOfLines == (scale == 1 ? 1 : 0))
            #expect(field.frame.maxY < card.bounds.height)
            if scale > 1 {
                #expect(field.frame.height > 20)
                let second = try akCatalogueClosureCard(list, 1)
                #expect(second.frame.minY > card.frame.maxY)
                list.selectedIndex = 0
                list.textScale = 1.8
                list.layoutSubtreeIfNeeded()
                #expect(list.selectedIndex == 0)
                #expect(try akCatalogueClosureCard(list).isAccessibilitySelected())
            } else {
                #expect(field.lineBreakMode == .byTruncatingTail)
            }
            heights.append(card.bounds.height); sizes.append(field.font?.pointSize ?? 0)
        }
        #expect(heights[1] > heights[0] && sizes[1] > sizes[0] * 1.6)
    }

    @Test func catalogueNativeScoreChipsAndPillsRetainTheirTypedState() throws {
        let badges = [SongInstrumentBadge(instrument: .lead, status: .scored),
                      SongInstrumentBadge(instrument: .bass, status: .noScore),
                      SongInstrumentBadge(instrument: .drums, status: .inconsistentFullCombo)]
        let fields: [SongMetadataField] = [.score(99900), .accuracy(995000, fullCombo: false, percentageVisible: true,
                                                                     tint: try ScoreFormatting.accuracyTint(995000)),
                                          .season(9, current: true)]
        var colors: [[CGFloat]] = []
        let variants: [([SongMetadataField], [SongInstrumentBadge])] = [([], badges), (fields, [])]
        for data in variants {
            let list = AKSongsList(identifier: "fst.songs.list")
            let controller = NSViewController()
            controller.view = list
            let window = akJourneyWindow(controller, size: CGSize(width: 420, height: 420))
            defer { window.close() }
            let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
            let entry = akCatalogueClosureEntry(fields: data.0, badges: data.1)
            list.update([AKSongsGroup(id: "", title: "", entries: [entry])], session: session)
            list.layoutSubtreeIfNeeded()
            let card = try akCatalogueClosureCard(list)
            let rendered = card.subviews.filter { !($0 is AKArtworkTileView) && $0.layer?.cornerRadius == 6 && $0.frame.width > 0 }
            #expect(rendered.count == (data.1.isEmpty ? fields.count : badges.count))
            if !data.1.isEmpty {
                colors = rendered.map { $0.layer?.backgroundColor?.components ?? [] }
                #expect(rendered.allSatisfy { $0.frame.width >= 34 && !$0.isAccessibilityElement() })
            } else {
                let labels = rendered.compactMap { $0.subviews.compactMap { $0 as? NSTextField }.first?.stringValue }
                #expect(labels == ["99,900", "99.5%", "S9"])
            }
        }
        #expect(colors.count == 3 && colors[0] != colors[1] && colors[1] != colors[2])
    }

    @Test(arguments: [356, 420])
    func catalogueShopAccessoryDoesNotMoveNativeChipLines(width: Int) throws {
        var frames: [[CGRect]] = []
        var pixels: [[CGRect]] = []
        for shop in [false, true] {
            let list = AKSongsList(identifier: "fst.songs.list")
            let controller = NSViewController()
            controller.view = list
            let window = akJourneyWindow(controller, size: CGSize(width: CGFloat(width) + 51, height: 420))
            defer { window.close() }
            let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
            let badges = [SongInstrumentBadge(instrument: .lead, status: .fullCombo),
                          SongInstrumentBadge(instrument: .bass, status: .noScore)]
            let entry = akCatalogueClosureEntry(badges: badges, membership: shop)
            list.update([AKSongsGroup(id: "", title: "", entries: [entry])], session: session)
            list.layoutSubtreeIfNeeded()
            let card = try akCatalogueClosureCard(list)
            let chips = akMetadataChips(card)
            #expect(chips.count == 2 && chips.allSatisfy { $0.frame.width >= 34 && !$0.isAccessibilityElement() })
            #expect(card.accessibilityRole() == .button && card.accessibilityPerformPress())
            let badge = card.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == "In Item Shop" }
            if shop {
                let badge = try #require(badge)
                #expect(!badge.isHiddenOrHasHiddenAncestor)
            } else {
                #expect(badge?.isHiddenOrHasHiddenAncestor ?? true)
            }
            frames.append(chips.map { CGRect(x: $0.frame.minX, y: card.bounds.height - $0.frame.maxY,
                                             width: $0.frame.width, height: $0.frame.height) })
            let image = try nativeHostedImage(card)
            let bitmap = NativeHostedPixels(image)
            let sample = bitmap.withBytes { bytes -> (Int, Int, Int, Int, Int) in
                var minX = bitmap.width, minY = bitmap.height, maxX = 0, maxY = 0, count = 0
                for y in 0..<bitmap.height {
                    for x in 0..<bitmap.width {
                        let index = (y * bitmap.width + x) * 4
                        let r = Int(bytes[index]), g = Int(bytes[index + 1]), b = Int(bytes[index + 2])
                        if Int(bytes[index + 3]) > 150 &&
                            ((r > 215 && g > 170 && b < 50) || (r > 150 && g < 65 && b < 65)) {
                            minX = min(minX, x); minY = min(minY, y)
                            maxX = max(maxX, x); maxY = max(maxY, y); count += 1
                        }
                    }
                }
                return (minX, minY, maxX, maxY, count)
            }
            #expect(sample.4 > 500)
            pixels.append([CGRect(x: sample.0, y: sample.1, width: sample.2 - sample.0 + 1,
                                  height: sample.3 - sample.1 + 1)])
        }
        #expect(frames[0] == frames[1])
        #expect(pixels[0] == pixels[1])
    }

    @Test func catalogueLongHeadingWrapsAndUsesSpokenTitle() throws {
        let title = "A deliberately long section title that remains readable as a heading at enlarged text sizes"
        for width: CGFloat in [200, 420] {
            let list = AKSongsList(identifier: "fst.songs.list")
            list.textScale = 1.75
            let controller = NSViewController()
            controller.view = list
            let window = akJourneyWindow(controller, size: CGSize(width: width, height: 720))
            defer { window.close() }
            let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
            list.update([
                AKSongsGroup(id: "a", title: title, entries: [akCatalogueClosureEntry()], spokenTitle: "Spoken section"),
                AKSongsGroup(id: "b", title: "B", entries: [akCatalogueClosureEntry("fixture-orbit")]),
            ], session: session)
            list.layoutSubtreeIfNeeded()
            let collection = try #require(list.scrollView.documentView as? NSCollectionView)
            let header = try #require(collection.supplementaryView(forElementKind: NSCollectionView.elementKindSectionHeader,
                                                                   at: IndexPath(item: 0, section: 0)))
            let text = try #require(header.subviews.compactMap { $0 as? NSTextField }.first)
            let short = try #require(collection.supplementaryView(forElementKind: NSCollectionView.elementKindSectionHeader,
                                                                   at: IndexPath(item: 0, section: 1)))
            let shortText = try #require(short.subviews.compactMap { $0 as? NSTextField }.first)
            #expect(short.bounds.height >= 34 && text.maximumNumberOfLines == 0)
            #expect(header.bounds.height > short.bounds.height && text.frame.height > shortText.frame.height)
            if width == 200 { #expect(header.bounds.height > short.bounds.height * 1.8) }
            #expect(header.accessibilityLabel() == "Spoken section")
            let nodes = akJourneyAX(list, includeSubviews: false)
            let heading = try #require(nodes.firstIndex { $0.id == "fst.songs.section.a" && $0.isElement })
            let row = try #require(nodes.firstIndex { $0.id == "fst.shop.song.fixture-pulse" && $0.isElement })
            #expect(nodes[heading].role == "AXHeading" && nodes[heading].name == "Spoken section")
            #expect(nodes[row].role == "AXButton" && heading < row)
        }
    }

    @Test func shopUnmatchedOffersHaveASeparateNativeOfficialAction() async throws {
        let fixture = try shopFixtureBytes()
        var offers = try #require(try JSONSerialization.jsonObject(with: fixture.offers) as? [String: Any])
        var songs = try #require(offers["songs"] as? [[String: Any]])
        songs.append(["songId": "fixture-unlisted", "title": "Fixture Unlisted", "artist": "Synthetic Quartet",
                      "shopUrl": "https://www.fortnite.com/item-shop/jam-tracks/fixture-unlisted",
                      "isNew": false, "leavingTomorrow": false])
        offers["songs"] = songs
        offers["count"] = songs.count
        let transport = HostedShopTransport(scenario: .populated, offers: try JSONSerialization.data(withJSONObject: offers),
                                            catalogue: fixture.catalogue)
        let origin = try #require(URL(string: "http://127.0.0.1:8181"))
        let api = try FestivalAPI(baseURL: origin, transport: transport)
        let session = FestivalSession(factory: { api })
        let suite = "fst.tests.ak-catalogue-closure.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("list", forKey: PagePreferences.shopViewModeKey)
        let page = AKShopViewController(context: AKContext(model: MacAppModel(session: session, storage: nil),
                                                           navigator: nil, section: .shop),
                                        preferences: PagePreferenceStore(defaults: defaults), textScale: 1.75)
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 720))
        defer { window.close() }
        try await akJourneyAwait { qzNativeControl("fst.shop.external.fixture-unlisted", in: page.view) != nil }
        let staticRow = try #require(qzNativeControl("fst.shop.song.fixture-unlisted", in: page.view))
        let action = try #require(qzNativeControl("fst.shop.external.fixture-unlisted", in: page.view) as? NSButton)
        #expect(staticRow.accessibilityRole() == .staticText && !staticRow.accessibilityPerformPress())
        #expect(action.accessibilityLabel() == "Fixture Unlisted, Open Official Item Shop")
        #expect(action.frame.height >= 44 && action.frame.width > 700)
        let matched = try #require(qzNativeControl("fst.shop.external.fixture-pulse", in: page.view) as? NSButton)
        #expect(matched.accessibilityLabel()?.contains("Fixture Pulse, Open Official Item Shop") == true)
        #expect(matched.frame.height >= 44)
    }
}
#endif
