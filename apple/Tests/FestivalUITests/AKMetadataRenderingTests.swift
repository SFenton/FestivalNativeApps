#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import Foundation
import QuartzCore
import Testing
@testable import FestivalUI

// MARK: - Hosted metadata fixtures

@MainActor
private func akMetadataDefaults() throws -> (String, UserDefaults) {
    let name = "fst.tests.ak-metadata-rendering.\(UUID().uuidString)"
    return (name, try #require(UserDefaults(suiteName: name)))
}

@MainActor
private func akMetadataPage(_ session: FestivalSession, defaults: UserDefaults, visible: Set<Instrument> = [.lead, .bass, .drums],
                            scale: CGFloat = 1) -> AKSongsViewController {
    AKSongsViewController(context: AKContext(model: MacAppModel(session: session, storage: nil),
                                             navigator: nil, visibleInstruments: visible),
                          preferences: PagePreferenceStore(defaults: defaults), textScale: scale)
}

@MainActor
private func akMetadataView(_ root: NSView, _ id: String) -> NSView? {
    if root.accessibilityIdentifier() == id { return root }
    return root.subviews.lazy.compactMap { akMetadataView($0, id) }.first
}

@MainActor
private func akMetadataCard(_ root: NSView, _ id: String = "fixture-pulse") throws -> NSView {
    try #require(akMetadataView(root, "fst.songs.row.\(id)"))
}

@MainActor
private func akMetadataNode(_ root: NSView, _ id: String) -> AKJourneyAXNode? {
    akJourneyAX(root).first { $0.id == id && ($0.role == "AXButton" || $0.role == "AXStaticText") && !$0.name.isEmpty }
}

@MainActor
private func akMetadataLabels(_ card: NSView) -> [NSTextField] {
    card.subviews.compactMap { $0 as? NSTextField }
}

@MainActor
private func akMetadataPills(_ card: NSView) -> [NSView] {
    card.subviews.filter { !($0 is AKArtworkTileView) && $0.layer?.cornerRadius == 6
        && $0.subviews.contains(where: { $0 is NSTextField }) }
}

@MainActor
private func akMetadataPill(_ card: NSView, _ text: String) -> NSView? {
    akMetadataPills(card).first { $0.subviews.compactMap { $0 as? NSTextField }.first?.stringValue == text }
}

@MainActor
private func akMetadataPulseEntry(_ id: String, highlight: ShopHighlight? = nil, member: Bool = false) -> AKSongsEntry {
    let status = member ? "Item Shop: \(highlight?.label ?? "Available")" : highlight?.label
    return AKSongsEntry(id: id, title: id, subtitle: "Synthetic Quartet", detail: nil, artwork: nil,
                        highlight: highlight, showsShopMembership: member, action: nil, actionID: nil,
                        identifier: "fst.songs.row.\(id)", accessibility: [id, status].compactMap { $0 }.joined(separator: ", "))
}

@MainActor
private func akMetadataPulseList(_ entries: [AKSongsEntry], grid: Bool = false) throws -> (AKSongsList, NSCollectionView, NSWindow) {
    let list = AKSongsList(identifier: "fst.songs.list")
    let controller = NSViewController()
    controller.view = list
    let window = akJourneyWindow(controller, size: CGSize(width: 820, height: 650))
    let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
    list.update([AKSongsGroup(id: "", title: "", entries: entries)], session: session, grid: grid)
    list.layoutSubtreeIfNeeded()
    return (list, try #require(list.scrollView.documentView as? NSCollectionView), window)
}

@MainActor
private func akMetadataPulse(_ card: NSView) -> ShopPulseView? {
    card.subviews.compactMap { $0 as? ShopPulseView }.first
}

@MainActor
private func akMetadataPulseShape(_ pulse: ShopPulseView) throws -> CALayer {
    try #require(pulse.layer?.sublayers?.first)
}

@MainActor
private func akMetadataPulseColor(_ color: CGColor?) throws -> (CGFloat, CGFloat, CGFloat) {
    let color = try #require(color.flatMap { NSColor(cgColor: $0) }?.usingColorSpace(.sRGB))
    return (color.redComponent, color.greenComponent, color.blueComponent)
}

@MainActor
private func akMetadataPulsePaint(_ shape: CALayer) throws -> Int {
    let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let context = try #require(CGContext(data: nil, width: 320, height: 120, bitsPerComponent: 8,
                                         bytesPerRow: 0, space: colorSpace,
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.scaleBy(x: 320 / shape.bounds.width, y: 120 / shape.bounds.height)
    shape.render(in: context)
    let expected = try akMetadataPulseColor(shape.borderColor)
    let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self)
    var painted = 0
    for y in 0..<context.height {
        for x in 0..<context.width {
            let index = y * context.bytesPerRow + x * 4
            let alpha = CGFloat(bytes[index + 3])
            guard alpha > 100 else { continue }
            let actual = (CGFloat(bytes[index]) / alpha, CGFloat(bytes[index + 1]) / alpha, CGFloat(bytes[index + 2]) / alpha)
            if abs(actual.0 - expected.0) < 0.06
                && abs(actual.1 - expected.1) < 0.06 && abs(actual.2 - expected.2) < 0.06 { painted += 1 }
        }
    }
    return painted
}

@MainActor
func akMetadataChips(_ card: NSView) -> [NSView] {
    card.subviews.filter { !($0 is AKArtworkTileView) && $0.layer?.cornerRadius == 6
        && $0.subviews.contains(where: { $0 is NSImageView }) && !$0.subviews.contains(where: { $0 is NSTextField }) }
}

@MainActor
private func akMetadataEntry(_ fields: [SongMetadataField] = [], filtered: Bool = false,
                             tiles: [SongProfilePanelTile] = [], badges: [SongInstrumentBadge] = []) -> AKSongsEntry {
    let spoken = fields.map(\.announcement) + badges.map(\.announcement)
    return AKSongsEntry(id: "fixture-pulse", title: "Fixture Pulse", subtitle: "Synthetic Quartet", detail: nil, artwork: nil,
                 highlight: nil, showsShopMembership: false, action: nil, actionID: nil,
                 identifier: "fst.songs.row.fixture-pulse",
                 accessibility: (["Fixture Pulse, Synthetic Quartet"] + spoken).joined(separator: ", "),
                 badges: badges, fields: fields, tiles: tiles, filteredChart: filtered)
}

@MainActor
private func akMetadataList(_ fields: [SongMetadataField] = [], filtered: Bool = false,
                            tiles: [SongProfilePanelTile] = [], badges: [SongInstrumentBadge] = [],
                            scale: CGFloat = 1) -> (AKSongsList, NSViewController, NSWindow) {
    let list = AKSongsList(identifier: "fst.songs.list")
    list.profileSelected = true
    list.textScale = scale
    let controller = NSViewController()
    controller.view = list
    let window = akJourneyWindow(controller, size: CGSize(width: 420, height: 760))
    let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
    list.update([AKSongsGroup(id: "", title: "", entries: [
        akMetadataEntry(fields, filtered: filtered, tiles: tiles, badges: badges),
    ])], session: session)
    list.layoutSubtreeIfNeeded()
    return (list, controller, window)
}

/// The native list owns its scrollbar and margins; measure and adjust the controller
/// until its actual reused collection item has the requested outer width.
@MainActor
private func akMetadataWidth(_ width: CGFloat, list: AKSongsList, controller: NSViewController,
                             window: NSWindow) throws -> NSView {
    var host = width + 51
    for _ in 0..<4 {
        controller.preferredContentSize = NSSize(width: host, height: 760)
        window.setContentSize(controller.preferredContentSize)
        controller.view.frame = CGRect(origin: .zero, size: CGSize(width: host, height: 760))
        controller.view.layoutSubtreeIfNeeded()
        let card = try akMetadataCard(list)
        let delta = width - card.bounds.width
        if abs(delta) < 0.5 { return card }
        host += delta
    }
    let card = try akMetadataCard(list)
    #expect(abs(card.bounds.width - width) < 0.5)
    return card
}

@MainActor
private func akMetadataSelect(_ session: FestivalSession) async throws {
    _ = try await session.catalog()
    let result = PlayerSearchResult(accountId: "fixture-player-2", displayName: "Fixture Player 2")
    try session.selectPlayer(result, from: await session.viewPlayer(result))
}

@MainActor
private func akMetadataFixtureSession(invalid: Bool = false) throws -> FestivalSession {
    let fixture = try shopFixtureBytes()
    var player = try #require(JSONSerialization.jsonObject(with: fixture.catalogue) as? [String: Any])
    var songs = try #require(player["songs"] as? [[String: Any]])
    if invalid {
        songs[0]["maxScores"] = ["Solo_Guitar": 50_000]
        player["songs"] = songs
    }
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    let data = try Data(contentsOf: root.appendingPathComponent("contracts/fixtures/player-demo.json"))
    let envelope = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let profiles = try #require(envelope["profiles"] as? [String: [String: Any]])
    var profile = try #require(profiles["fixture-player-2"])
    if invalid {
        var scores = try #require(profile["scores"] as? [[String: Any]])
        scores[0]["ml"] = 5
        scores[0]["vs"] = [["sc": 95_000, "acc": 950, "fc": false, "st": 5, "ml": 0]]
        profile["scores"] = scores
    }
    let transport = HostedShopTransport(scenario: .empty, offers: fixture.offers,
        catalogue: try JSONSerialization.data(withJSONObject: player),
        player: try JSONSerialization.data(withJSONObject: profile))
    let client = try FestivalAPI(baseURL: #require(URL(string: "http://127.0.0.1:8181")), transport: transport)
    return FestivalSession(factory: { client })
}

@MainActor
private func akMetadataPixels(_ image: CGImage, _ matches: (Int, Int, Int) -> Bool) -> Int {
    let pixels = NativeHostedPixels(image)
    return pixels.withBytes { bytes in
        var count = 0
        for y in 0..<pixels.height {
            for x in 0..<pixels.width {
                let index = (y * pixels.width + x) * 4
                if Int(bytes[index + 3]) > 150 && matches(Int(bytes[index]), Int(bytes[index + 1]), Int(bytes[index + 2])) { count += 1 }
            }
        }
        return count
    }
}

/// Sample the centre of a seven-bar meter, at the real AppKit backing scale.
@MainActor
private func akMetadataMeterPixel(_ image: CGImage, x: CGFloat, y: CGFloat) throws -> (brightness: Double, alpha: Int) {
    let pixels = NativeHostedPixels(image)
    let px = min(pixels.width - 1, max(0, Int((x * CGFloat(pixels.width) / 62).rounded(.down))))
    let py = min(pixels.height - 1, max(0, Int((y * CGFloat(pixels.height) / 24).rounded(.down))))
    return pixels.withBytes { bytes in
        let index = (py * pixels.width + px) * 4
        let alpha = Int(bytes[index + 3])
        let brightness = Double(bytes[index]) + Double(bytes[index + 1]) + Double(bytes[index + 2])
        return (brightness / 3, alpha)
    }
}

/// Compare the text-bearing part of the same native song row across real fixture states.
@MainActor
private func akMetadataDetailInk(_ card: NSView) throws -> Int {
    let subtitle = try #require(akMetadataLabels(card).first { $0.stringValue.contains("Synthetic Quartet") })
    let rect = CGRect(x: subtitle.frame.minX, y: card.bounds.height - subtitle.frame.minY + 6,
                      width: min(220, subtitle.frame.width), height: 10)
    let image = try nativeHostedImage(card, in: rect)
    return akMetadataPixels(image) { r, g, b in r > 160 && g > 160 && b > 160 }
}

/// The no-visible-chart warning occupies the same native detail region as a blank unscored row.
@MainActor
private func akMetadataDetailGoldInk(_ card: NSView) throws -> Int {
    let subtitle = try #require(akMetadataLabels(card).first { $0.stringValue.contains("Synthetic Quartet") })
    let rect = CGRect(x: subtitle.frame.minX, y: card.bounds.height - subtitle.frame.minY + 6,
                      width: min(220, subtitle.frame.width), height: 10)
    return akMetadataPixels(try nativeHostedImage(card, in: rect)) { r, g, b in r > 230 && g > 190 && b < 35 }
}

@MainActor
private func akMetadataStarAsset(_ image: NSImageView, _ asset: String) throws -> Bool {
    let rendered = try #require(image.image)
    let expected = try #require(StarRating.image(gold: asset == "star_gold"))
    return try #require(rendered.tiffRepresentation) == expected.tiffRepresentation
}

@MainActor
private func akMetadataGlyphBounds(_ pill: NSView) throws -> (left: CGFloat, right: CGFloat) {
    let label = try #require(pill.subviews.compactMap { $0 as? NSTextField }.first)
    let font = try #require(label.font)
    let size = (label.stringValue as NSString).size(withAttributes: [.font: font])
    let scale = max(1, CGFloat(try nativeHostedImage(pill).width) / pill.bounds.width)
    #expect(scale >= 2)
    #expect(size.width <= label.bounds.width + 1)
    return (label.frame.minX, pill.bounds.width - label.frame.maxX)
}

// MARK: - Native rows

@MainActor
@Suite(.serialized)
struct AKMetadataRenderingTests {
    @Test func nativeShopPulsePaintsOnlyEligibleSongsAndShopHighlightsWithoutAnAXStop() throws {
        for grid in [false, true] {
            let entries = [akMetadataPulseEntry("plain"), akMetadataPulseEntry("member", member: !grid),
                           akMetadataPulseEntry("new", highlight: .new),
                           akMetadataPulseEntry("leaving", highlight: .leavingTomorrow)]
            let (list, collection, window) = try akMetadataPulseList(entries, grid: grid)
            defer { window.close() }
            list.pulsePolicy = { _ in false }
            let plain = try #require(collection.item(at: IndexPath(item: 0, section: 0))?.view)
            #expect(akMetadataPulse(plain) == nil)
            #expect(akMetadataNode(plain, "fst.songs.row.plain")?.name == "plain")
            if grid {
                let member = try #require(collection.item(at: IndexPath(item: 1, section: 0))?.view)
                #expect(akMetadataPulse(member) == nil)
            }
            let tones: [(Int, ShopStatusTone)] = grid ? [(2, .new), (3, .leaving)] : [(1, .inShop), (2, .new), (3, .leaving)]
            for (index, tone) in tones {
                let card = try #require(collection.item(at: IndexPath(item: index, section: 0))?.view)
                let pulse = try #require(akMetadataPulse(card))
                #expect(!pulse.isHidden)
                #expect(card.layer?.borderWidth == 1 && pulse.frame == card.bounds)
                let shape = try akMetadataPulseShape(pulse)
                #expect(shape.animation(forKey: "pulse") == nil && shape.opacity == Float(ShopRowPulseBorder.peak))
                #expect(shape.borderWidth == 2 && shape.cornerRadius == 11)
                #expect(shape.frame == card.bounds.insetBy(dx: -1, dy: -1))
                let actual = try akMetadataPulseColor(shape.borderColor)
                let expected = try akMetadataPulseColor(tone.borderColor.nsColor.cgColor)
                #expect(abs(actual.0 - expected.0) < 0.01 && abs(actual.1 - expected.1) < 0.01 && abs(actual.2 - expected.2) < 0.01)
                #expect(try akMetadataPulsePaint(shape) > 100)
                #expect(pulse.hitTest(.zero) == nil && !pulse.isAccessibilityElement())
                #expect(pulse.accessibilityChildren()?.isEmpty == true)
                #expect(akJourneyAX(card).filter(\.isElement).map(\.id) == ["fst.songs.row.\(entries[index].id)"])
                #expect(akMetadataNode(card, "fst.songs.row.\(entries[index].id)")?.name.contains(
                    index == 1 ? "Item Shop: Available" : index == 2 ? "New" : "Leaving Tomorrow"
                ) == true)
            }
        }
    }

    @Test func nativeShopPulsePausesOnOcclusionMotionAndReuseAndRejoinsWithoutScrollWork() throws {
        let entries = [akMetadataPulseEntry("first", member: true),
                       akMetadataPulseEntry("second", highlight: .new), akMetadataPulseEntry("third")]
        let (list, collection, window) = try akMetadataPulseList(entries)
        defer { window.close() }
        var foreground = true, motion = false, checks = 0
        list.pulsePolicy = { candidate in
            checks += 1
            return candidate === window && foreground && !motion
        }
        let item = try #require(collection.item(at: IndexPath(item: 0, section: 0)))
        let second = try #require(collection.item(at: IndexPath(item: 1, section: 0))?.view)
        let first = item.view
        let pulse = try #require(akMetadataPulse(first))
        let shape = try akMetadataPulseShape(pulse)
        let secondPulse = try #require(akMetadataPulse(second))
        let secondShape = try akMetadataPulseShape(secondPulse)
        let animation = try #require(shape.animation(forKey: "pulse") as? CAKeyframeAnimation)
        let peer = try #require(secondShape.animation(forKey: "pulse") as? CAKeyframeAnimation)
        #expect(animation.duration == ShopRowPulseBorder.period && animation.repeatCount == .infinity)
        #expect(animation.calculationMode == .discrete && animation.isRemovedOnCompletion == false)
        #expect((animation.values?.count ?? 0) == Int(ShopPulseClock.framesPerSecond) * Int(ShopRowPulseBorder.period) + 1)
        #expect(abs(animation.beginTime - peer.beginTime) < 0.001
                || abs(abs(animation.beginTime - peer.beginTime) - ShopRowPulseBorder.period) < 0.001)
        let beforeScroll = checks
        let origin = animation.beginTime
        list.scrollView.contentView.scroll(to: NSPoint(x: 0, y: 2))
        list.scrollView.reflectScrolledClipView(list.scrollView.contentView)
        list.layoutSubtreeIfNeeded()
        #expect(checks == beforeScroll)
        #expect(shape.animation(forKey: "pulse")?.beginTime == origin)
        foreground = false
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        #expect(shape.animation(forKey: "pulse") == nil && shape.opacity == Float(ShopRowPulseBorder.peak))
        #expect(secondShape.animation(forKey: "pulse") == nil)
        foreground = true
        motion = true
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
        #expect(shape.animation(forKey: "pulse") == nil && shape.opacity == Float(ShopRowPulseBorder.peak))
        motion = false
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        #expect(shape.animation(forKey: "pulse") is CAKeyframeAnimation)
        list.isHidden = true
        #expect(shape.animation(forKey: "pulse") == nil)
        list.isHidden = false
        #expect(shape.animation(forKey: "pulse") is CAKeyframeAnimation)
        item.prepareForReuse()
        #expect(pulse.isHidden && shape.animation(forKey: "pulse") == nil && shape.opacity == 0)
        #expect(shape.borderColor == nil || shape.borderColor?.alpha == 0)
        #expect(!akJourneyAX(first).contains { $0.id == "fst.songs.row.first" })
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        list.update([AKSongsGroup(id: "", title: "", entries: [
            akMetadataPulseEntry("first"), entries[1], entries[2],
        ])], session: session)
        let rebound = try #require(collection.item(at: IndexPath(item: 0, section: 0))?.view)
        #expect(akMetadataPulse(rebound)?.isHidden ?? true)
        if let reboundPulse = akMetadataPulse(rebound) {
            let reboundShape = try akMetadataPulseShape(reboundPulse)
            #expect(reboundShape.animation(forKey: "pulse") == nil && reboundShape.opacity == 0)
        }
    }

    @Test func resizingMountsOnlyTheVisibleScoreHierarchyAndPreservesSelection() throws {
        let fields: [SongMetadataField] = [.score(99_800), .season(9, current: true)]
        let tile = SongProfilePanelTile(subject: .chart(.lead), fields: fields)
        let (list, controller, window) = akMetadataList(fields, filtered: true, tiles: [tile])
        defer { window.close() }
        list.selectedIndex = 0
        let panelID = "fst.songs.profile-panel.fixture-pulse"
        for width: CGFloat in [420, 900, 420, 600] {
            let card = try akMetadataWidth(width, list: list, controller: controller, window: window)
            let panel = try #require(akMetadataView(card, panelID))
            let expanded = width >= 600
            #expect(list.selectedIndex == 0 && card.isAccessibilitySelected())
            #expect(panel.isHidden == !expanded)
            #expect(panel.subviews.count == (expanded ? 1 : 0))
            #expect(akMetadataPills(card).count == (expanded ? 0 : fields.count))
            let tiles = akJourneyAX(card).filter { $0.id == "\(panelID).Solo_Guitar" }
            #expect(tiles.count == (expanded ? 1 : 0))
            if expanded {
                #expect(tiles.first?.name == tile.announcement)
            } else {
                #expect(akMetadataPill(card, "99,800")?.isHidden == false)
            }
        }
    }

    @Test func liveSettingsReplaceChipsWithTheFirstVisibleChartAndNumericFields() async throws {
        let (name, defaults) = try akMetadataDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let session = try await akJourneySession()
        try await akMetadataSelect(session)
        let page = akMetadataPage(session, defaults: defaults, visible: [.drums])
        let window = akJourneyWindow(page, size: CGSize(width: 420, height: 600))
        defer { window.close() }
        try await akJourneyAwait {
            akMetadataNode(page.view, "fst.songs.row.fixture-pulse")?.name.contains("Drums, scored") == true
        }
        let card = try akMetadataCard(page.view)
        #expect(akMetadataChips(card).count == 1)
        defaults.set(false, forKey: "fst.settings.showInstrumentIcons")
        try await akJourneyAwait {
            akMetadataNode(page.view, "fst.songs.row.fixture-pulse")?.name.contains("Score 88,800") == true
        }
        #expect(akMetadataChips(card).isEmpty)
        #expect(akMetadataPill(card, "88,800") != nil)
        let row = try #require(akMetadataNode(page.view, "fst.songs.row.fixture-pulse"))
        #expect(!row.name.contains("Lead") && row.name.contains("Score 88,800"))
        defaults.set(true, forKey: "fst.settings.showInstrumentIcons")
        try await akJourneyAwait { akMetadataChips(card).count == 1 }
        #expect(akMetadataPill(card, "88,800") == nil)
    }

    @Test func boundary600KeepsTheUnfilteredRowPlainAndFilteredChartReachable() async throws {
        let (name, defaults) = try akMetadataDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let session = try akMetadataFixtureSession()
        try await akMetadataSelect(session)
        let page = akMetadataPage(session, defaults: defaults)
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 600))
        defer { window.close() }
        let list = try #require(page.primaryList as? AKSongsList)
        try await akJourneyAwait { akMetadataView(page.view, "fst.songs.row.fixture-pulse") != nil }
        let card = try akMetadataWidth(600, list: list, controller: page, window: window)
        #expect(akMetadataView(card, "fst.songs.profile-panel.fixture-pulse")?.isHidden == true)
        #expect(akMetadataNode(card, "fst.songs.row.fixture-pulse")?.name.contains("Lead, full combo") == true)
        let second = try akMetadataFixtureSession()
        try await akMetadataSelect(second)
        let (otherName, other) = try akMetadataDefaults()
        defer { other.removePersistentDomain(forName: otherName) }
        PagePreferenceStore(defaults: other).set(PagePreferences.songsInstrument, .lead)
        let filtered = akMetadataPage(second, defaults: other)
        let filteredWindow = akJourneyWindow(filtered, size: CGSize(width: 900, height: 600))
        defer { filteredWindow.close() }
        let filteredList = try #require(filtered.primaryList as? AKSongsList)
        try await akJourneyAwait { akMetadataView(filtered.view, "fst.songs.profile-panel.fixture-pulse.Solo_Guitar") != nil }
        let filteredCard = try akMetadataWidth(600, list: filteredList, controller: filtered, window: filteredWindow)
        let panel = try #require(akMetadataView(filteredCard, "fst.songs.profile-panel.fixture-pulse"))
        #expect(!panel.isHidden && panel.bounds.width > 270)
        let lead = try #require(akMetadataView(panel, "fst.songs.profile-panel.fixture-pulse.Solo_Guitar"))
        #expect(lead.accessibilityLabel()?.contains("Score 99,800") == true)
        let score = try #require(akMetadataPill(lead, "99,800"))
        let season = try #require(akMetadataPill(lead, "S9"))
        #expect(season.frame.maxY < score.frame.minY)
        #expect(panel.bounds.contains(lead.frame))
        let pills = akMetadataPills(lead)
        for (index, pill) in pills.enumerated() {
            #expect(!pill.isHidden && !pill.frame.isEmpty && lead.bounds.contains(pill.frame),
                    "tile \(lead.bounds), field \(pill.frame)")
            #expect(!pills.prefix(index).contains { $0.frame.intersects(pill.frame) })
        }
        #expect(try akMetadataGlyphBounds(season).right >= 4)
        let rowNodes = akJourneyAX(filteredCard)
        let rowIndex = try #require(rowNodes.firstIndex { $0.id == "fst.songs.row.fixture-pulse" && $0.role == "AXButton" })
        let tileIndex = try #require(rowNodes.firstIndex { $0.id == "fst.songs.profile-panel.fixture-pulse.Solo_Guitar" })
        #expect(rowIndex < tileIndex)
    }

    @Test(arguments: [420, 900])
    func effectiveInvalidScoresKeepTheWarningAfterTheSongAtNativeTargets(width: Int) async throws {
        let (name, defaults) = try akMetadataDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: "fst.settings.filterInvalidScores")
        defaults.set(1.0, forKey: "fst.settings.leeway")
        PagePreferenceStore(defaults: defaults).set(PagePreferences.songsInstrument, .lead)
        let session = try akMetadataFixtureSession(invalid: true)
        try await akMetadataSelect(session)
        let page = akMetadataPage(session, defaults: defaults)
        let window = akJourneyWindow(page, size: CGSize(width: width, height: 600))
        defer { window.close() }
        let rowID = "fst.songs.row.fixture-pulse", warningID = "fst.songs.invalid-score.fixture-pulse"
        try await akJourneyAwait {
            akMetadataNode(page.view, rowID)?.name.contains("Score 95,000") == true
                && akMetadataView(page.view, warningID) != nil
        }
        let row = try #require(akMetadataNode(page.view, rowID))
        #expect(!row.name.contains("99,800") && row.name.contains("Score 95,000"))
        let warning = try #require(akMetadataView(page.view, warningID) as? NSButton)
        #expect(warning.frame.height >= 44 && warning.frame.width >= 44)
        #expect(warning.accessibilityLabel() == InvalidScoreWarning.title)
        let nodes = akJourneyAX(page.view)
        let rowIndex = try #require(nodes.firstIndex { $0.id == rowID && $0.role == "AXButton" })
        let warningIndex = try #require(nodes.firstIndex { $0.id == warningID })
        #expect(rowIndex < warningIndex)
        if width == 900 {
            let panel = try #require(akMetadataView(page.view, "fst.songs.profile-panel.fixture-pulse"))
            #expect(!panel.isHidden && warning.frame.maxX + SongProfilePanelPolicy.gap <= panel.frame.minX)
            let tileIndex = try #require(nodes.firstIndex { $0.id == "fst.songs.profile-panel.fixture-pulse.Solo_Guitar" })
            #expect(warningIndex < tileIndex)
            #expect(nodes[tileIndex].name.contains("95,000") && !nodes[tileIndex].name.contains("99,800"))
        }
        #expect(akJourneyNamedControls(nodes).isEmpty)
    }

    @Test func visibleChartsAndShopActionsRefreshOnTheSameCataloguePage() async throws {
        let (name, defaults) = try akMetadataDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let session = try await akJourneySession()
        try await akMetadataSelect(session)
        let page = akMetadataPage(session, defaults: defaults, visible: [.lead, .bass])
        let window = akJourneyWindow(page, size: CGSize(width: 420, height: 600))
        defer { window.close() }
        let id = "fst.songs.row.fixture-pulse"
        try await akJourneyAwait {
            guard let label = akMetadataNode(page.view, id)?.name else { return false }
            return label.contains("Lead") && label.contains("Bass") && session.currentShop != nil
        }
        let shop = try #require(akMetadataView(page.view, "fst.songs.shop") as? NSButton)
        #expect(!shop.isHiddenOrHasHiddenAncestor)
        page.context.visibleInstruments = [.lead]
        defaults.set(true, forKey: "fst.settings.hideShop")
        try await akJourneyAwait {
            guard let label = akMetadataNode(page.view, id)?.name else { return false }
            return shop.isHidden && !label.contains("Bass") && label.contains("Lead")
        }
        page.viewDidDisappear()
        page.context.visibleInstruments = [.bass]
        defaults.set(false, forKey: "fst.settings.hideShop")
        page.viewDidAppear()
        try await akJourneyAwait {
            guard let label = akMetadataNode(page.view, id)?.name else { return false }
            return !shop.isHidden && label.contains("Bass") && !label.contains("Lead")
        }
        #expect(akJourneyAX(page.view).contains { $0.id == "fst.songs.shop" && $0.enabled && $0.role == "AXButton" })
    }

    @Test(arguments: [420, 1100])
    func independentVisualOrderSwitchesNativePillsAndSpokenFCInPlace(width: Int) async throws {
        let (name, defaults) = try akMetadataDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(false, forKey: "fst.settings.showInstrumentIcons")
        defaults.set("stars,percentile,percentage,score,season,intensity,difficulty,lastPlayed", forKey: "fst.settings.songRowVisualOrder")
        let session = try await akJourneySession()
        try await akMetadataSelect(session)
        let page = akMetadataPage(session, defaults: defaults)
        let window = akJourneyWindow(page, size: CGSize(width: width, height: 600))
        defer { window.close() }
        let tileID = "fst.songs.profile-panel.fixture-pulse.Solo_Guitar"
        try await akJourneyAwait {
            akMetadataNode(page.view, "fst.songs.row.fixture-pulse")?.name.contains("Score 99,800, Full combo") == true
                && (width < 600 || akMetadataView(page.view, tileID)?.accessibilityLabel()?.hasPrefix("Lead: Score 99,800, Full combo") == true)
        }
        let card = try akMetadataCard(page.view)
        let off = akMetadataPills(card).map { $0.subviews.compactMap { $0 as? NSTextField }.first?.stringValue ?? "" }
        if width < 600 { #expect(Array(off.prefix(4)) == ["99,800", "97.9%", "Top 10%", "5"]) }
        else {
            let lead = try #require(akMetadataView(card, tileID))
            #expect(akMetadataPills(lead).map { $0.subviews.compactMap { $0 as? NSTextField }.first?.stringValue ?? "" } ==
                    ["99,800", "97.9%", "Top 10%", "5"])
        }
        defaults.set(true, forKey: "fst.settings.enableVisualOrder")
        try await akJourneyAwait {
            akMetadataNode(page.view, "fst.songs.row.fixture-pulse")?.name.contains("5 stars, Top 10%, Full combo") == true
                && (width < 600 || akMetadataView(page.view, tileID)?.accessibilityLabel()?.hasPrefix("Lead: 5 stars, Top 10%, Full combo") == true)
        }
        let on = akMetadataPills(card).map { $0.subviews.compactMap { $0 as? NSTextField }.first?.stringValue ?? "" }
        if width < 600 {
            #expect(Array(on.prefix(4)) == ["5", "Top 10%", "97.9%", "99,800"])
            #expect((on.firstIndex(of: "5") ?? 99) < (on.firstIndex(of: "99,800") ?? 99))
        } else {
            let lead = try #require(akMetadataView(card, tileID))
            #expect(akMetadataPills(lead).map { $0.subviews.compactMap { $0 as? NSTextField }.first?.stringValue ?? "" } ==
                    ["5", "Top 10%", "97.9%", "99,800"])
            #expect(lead.accessibilityLabel()?.contains("Score 99,800") == true)
        }
        #expect(akJourneyNamedControls(akJourneyAX(page.view)).isEmpty)
        defaults.set(false, forKey: "fst.settings.enableVisualOrder")
        try await akJourneyAwait {
            akMetadataNode(page.view, "fst.songs.row.fixture-pulse")?.name.contains("Score 99,800, Full combo") == true
                && (width < 600 || akMetadataView(page.view, tileID)?.accessibilityLabel()?.hasPrefix("Lead: Score 99,800, Full combo") == true)
        }
        if width < 600 {
            #expect(akMetadataPills(card).first?.subviews.compactMap { $0 as? NSTextField }.first?.stringValue == "99,800")
        } else {
            let lead = try #require(akMetadataView(card, tileID))
            #expect(akMetadataPills(lead).first?.subviews.compactMap { $0 as? NSTextField }.first?.stringValue == "99,800")
        }
    }

    @Test func allNativeMetadataFieldsWrapAtNarrowAndLargestTextWithoutClipping() throws {
        let fields: [SongMetadataField] = [.score(1_234_567), .accuracy(990_000, fullCombo: true, percentageVisible: true, tint: nil),
            .percentile("Top 1%", tier: .topOne), .stars(count: 5, gold: true), .season(9, current: true),
            .intensity(3), .difficulty(3), .lastPlayed("Sep 27, 2026")]
        for width in [CGFloat(280), 326, 420, 900] {
            for scale in [CGFloat(1), 1.75] {
                let (list, controller, window) = akMetadataList(fields, scale: scale)
                defer { window.close() }
                let card = try akMetadataWidth(width, list: list, controller: controller, window: window)
                let pills = akMetadataPills(card)
                #expect(pills.count == fields.count)
                #expect(pills.allSatisfy { !$0.isHidden && $0.frame.width > 0 && $0.frame.height >= 24 * scale - 0.5 })
                #expect(pills.allSatisfy { $0.frame.minX >= 0 && $0.frame.maxX <= card.bounds.width + 0.5 })
                for (index, pill) in pills.enumerated() {
                    for prior in pills.prefix(index) { #expect(!pill.frame.intersects(prior.frame)) }
                }
                let score = try #require(akMetadataPill(card, "1,234,567"))
                let date = try #require(akMetadataPill(card, "Sep 27, 2026"))
                let percentile = try #require(akMetadataPill(card, "Top 1%"))
                #expect(try akMetadataGlyphBounds(score).left >= 4)
                #expect(try akMetadataGlyphBounds(date).right >= 4)
                #expect(try akMetadataGlyphBounds(percentile).left >= 4)
                if width == 280 && scale > 1 {
                    #expect(Set(pills.map { $0.frame.minY }).count > 2)
                    #expect(date.frame.maxX <= card.bounds.width - 11)
                }
                if scale == 1 && width == 900 { #expect(Set(pills.map { $0.frame.minY }).count == 1) }
            }
        }
    }

    @Test func percentileTiersAndBundledGoldAndWhiteStarsPaintDistinctNativeArtwork() throws {
        let fields: [SongMetadataField] = [.percentile("Top 1%", tier: .topOne), .percentile("Top 5%", tier: .topFive),
                                           .percentile("Top 10%", tier: .ordinary), .stars(count: 5, gold: true)]
        let (list, controller, window) = akMetadataList(fields)
        defer { window.close() }
        let card = try akMetadataWidth(900, list: list, controller: controller, window: window)
        let one = try #require(akMetadataPill(card, "Top 1%"))
        let five = try #require(akMetadataPill(card, "Top 5%"))
        let ordinary = try #require(akMetadataPill(card, "Top 10%"))
        #expect(one.layer?.sublayers?.contains { $0.name == "gold-outline" } == true)
        #expect(five.layer?.sublayers?.contains { $0.name == "gold-outline" } != true)
        #expect(ordinary.layer?.sublayers?.contains { $0.name == "gold-outline" } != true)
        #expect(one.layer?.borderWidth == 0 && five.layer?.borderWidth == 1 && ordinary.layer?.borderWidth == 1)
        #expect(five.layer?.borderColor?.components != ordinary.layer?.borderColor?.components)
        let gold = try #require(akMetadataPill(card, "5"))
        let goldImages = gold.subviews.compactMap { $0 as? NSImageView }
        #expect(goldImages.count == 5)
        for image in goldImages { #expect(try akMetadataStarAsset(image, "star_gold")) }
        var goldPixels = 0
        for image in goldImages { goldPixels += akMetadataPixels(try nativeHostedImage(image)) { r, g, b in r > 160 && g > 110 && b < 100 } }
        #expect(goldPixels > 100)
        let (otherList, otherController, otherWindow) = akMetadataList([.stars(count: 3, gold: false)])
        defer { otherWindow.close() }
        let whiteCard = try akMetadataWidth(900, list: otherList, controller: otherController, window: otherWindow)
        let white = try #require(akMetadataPill(whiteCard, "3"))
        let whiteImages = white.subviews.compactMap { $0 as? NSImageView }
        #expect(whiteImages.count == 3)
        for image in whiteImages { #expect(try akMetadataStarAsset(image, "star_white")) }
        var whitePixels = 0
        for image in whiteImages { whitePixels += akMetadataPixels(try nativeHostedImage(image)) { r, g, b in r > 180 && g > 180 && b > 180 } }
        #expect(whitePixels > 100)
        #expect(gold.bounds.width > white.bounds.width)
    }

    @Test func allFourNativeDifficultyPillsPaintTheirSourceColors() throws {
        let colors = [(46, 204, 113), (198, 40, 40), (45, 130, 230), (124, 58, 237)]
        let fields = (0..<4).map { SongMetadataField.difficulty($0) }
        let (list, controller, window) = akMetadataList(fields)
        defer { window.close() }
        let card = try akMetadataWidth(900, list: list, controller: controller, window: window)
        for (index, label) in ["E", "M", "H", "X"].enumerated() {
            let pill = try #require(akMetadataPill(card, label))
            let image = try nativeHostedImage(pill)
            let color = colors[index]
            let painted = akMetadataPixels(image) { r, g, b in
                abs(r - color.0) <= 12 && abs(g - color.1) <= 12 && abs(b - color.2) <= 12
            }
            #expect(painted > 80)
        }
    }

    @Test func nativeDifficultyMeterPaintsAllSevenStatesAndMirrorsReadingDirection() throws {
        for filled in 1...7 {
            let (list, controller, window) = akMetadataList([.intensity(Double(filled - 1))])
            defer { window.close() }
            let card = try akMetadataWidth(420, list: list, controller: controller, window: window)
            let meter = try #require(akMetadataPill(card, "Intensity \(filled)"))
            #expect(meter.bounds.width == DifficultyMeter.size.width && meter.bounds.height == 24)
            #expect(!meter.isAccessibilityElement())
            #expect(akMetadataNode(card, "fst.songs.row.fixture-pulse")?.name.contains("Song intensity \(filled) of 7") == true)
            for direction in [NSUserInterfaceLayoutDirection.leftToRight, .rightToLeft] {
                meter.userInterfaceLayoutDirection = direction
                meter.needsDisplay = true
                let image = try nativeHostedImage(meter)
                #expect(image.width >= 124 && image.height >= 48)
                for index in 0..<DifficultyMeter.barCount {
                    let point = CGFloat(index) * DifficultyMeter.barPitch + 4
                    let x = direction == .rightToLeft ? DifficultyMeter.size.width - 1 - point : point
                    let pixel = try akMetadataMeterPixel(image, x: x, y: 12)
                    if index < filled {
                        #expect(pixel.brightness > 230 && pixel.alpha > 240, "level \(filled), direction \(direction), bar \(index): \(pixel)")
                    } else {
                        #expect(pixel.brightness > 75 && pixel.brightness < 145 && pixel.alpha > 75,
                                "level \(filled), direction \(direction), bar \(index): \(pixel)")
                    }
                }
            }
        }
    }

    @Test func nativeStatusChipsPaintFiveSourceStatesAsDistinctColors() throws {
        let states: [SongInstrumentStatus] = [.fullCombo, .scored, .noScore, .unavailable, .inconsistentFullCombo]
        let badges = zip(Instrument.allCases, states).map { SongInstrumentBadge.demo($0.0, $0.1) }
        let colors = [(255, 215, 0), (46, 204, 113), (198, 40, 40), (34, 48, 71), (245, 166, 35)]
        let (list, controller, window) = akMetadataList(badges: badges)
        defer { window.close() }
        let card = try akMetadataWidth(390, list: list, controller: controller, window: window)
        let chips = akMetadataChips(card)
        #expect(chips.count == states.count)
        let spoken = try #require(akMetadataNode(card, "fst.songs.row.fixture-pulse"))
        #expect(spoken.role == "AXButton")
        var last = spoken.name.startIndex
        for (index, chip) in chips.enumerated() {
            let range = try #require(spoken.name.range(of: badges[index].announcement, range: last..<spoken.name.endIndex))
            last = range.upperBound
            #expect(!chip.isAccessibilityElement() && chip.frame.width == 34 && chip.frame.height == 34)
            let image = try nativeHostedImage(chip)
            let pixels = colors.map { color in
                akMetadataPixels(image) { r, g, b in
                    abs(r - color.0) <= 3 && abs(g - color.1) <= 3 && abs(b - color.2) <= 3
                }
            }
            #expect(pixels[index] > 100, "state \(states[index]): \(pixels)")
            for other in colors.indices where other != index {
                #expect(pixels[other] < pixels[index], "state \(states[index]), color \(other): \(pixels)")
            }
        }
        let red = try #require(chips.dropFirst(2).first)
        let amber = try #require(chips.dropFirst(4).first)
        let redPixels = akMetadataPixels(try nativeHostedImage(red)) { r, g, b in
            abs(r - 198) <= 3 && abs(g - 40) <= 3 && abs(b - 40) <= 3
        }
        let amberPixels = akMetadataPixels(try nativeHostedImage(amber)) { r, g, b in
            abs(r - 198) <= 3 && abs(g - 40) <= 3 && abs(b - 40) <= 3
        }
        #expect(redPixels > 100 && amberPixels == 0)
    }

    @Test func nativeStatusChipsReflowAtNarrowAndLargestTextWidths() throws {
        let states: [SongInstrumentStatus] = [.fullCombo, .scored, .noScore, .unavailable,
                                               .inconsistentFullCombo, .unavailable, .noScore, .scored, .unavailable]
        let badges = zip(Instrument.allCases, states).map { SongInstrumentBadge.demo($0.0, $0.1) }
        for (width, scale, expected) in [(CGFloat(700), CGFloat(1), [9]), (390, 1, [9]), (232, 1, [5, 4]),
                                         (208, 1, [3, 3, 3]), (208, 1.75, [2, 2, 2, 2, 1])] {
            let (list, controller, window) = akMetadataList(badges: badges, scale: scale)
            defer { window.close() }
            let card = try akMetadataWidth(width, list: list, controller: controller, window: window)
            let chips = akMetadataChips(card)
            #expect(chips.count == 9)
            let rows = Dictionary(grouping: chips, by: { Int($0.frame.minY.rounded()) }).values
                .sorted { $0[0].frame.minY > $1[0].frame.minY }
            #expect(rows.map(\.count) == expected)
            for (line, row) in rows.enumerated() {
                let ordered = row.sorted { $0.frame.minX < $1.frame.minX }
                #expect(abs((ordered.first?.frame.minX ?? 0) + (ordered.last?.frame.maxX ?? 0) - card.bounds.width) <= 1)
                for (index, chip) in ordered.enumerated() {
                    #expect(chip.frame.width == 34 * scale && chip.frame.height == 34 * scale)
                    #expect(chip.frame.minX >= 11 && chip.frame.maxX <= card.bounds.width - 11)
                    #expect(chip.frame.minY >= 4 && chip.frame.maxY <= card.bounds.height)
                    #expect(!chip.isAccessibilityElement())
                    if index > 0 {
                        let gap = chip.frame.minX - ordered[index - 1].frame.maxX
                        #expect(abs(gap - 6) < 0.5)
                    }
                    if line > 0 { #expect(chip.frame.maxY < rows[line - 1][0].frame.minY) }
                }
            }
            let spoken = try #require(akMetadataNode(card, "fst.songs.row.fixture-pulse"))
            var last = spoken.name.startIndex
            for badge in badges {
                let range = try #require(spoken.name.range(of: badge.announcement, range: last..<spoken.name.endIndex))
                last = range.upperBound
            }
            let gold = try #require(chips.first)
            #expect(akMetadataPixels(try nativeHostedImage(gold)) { r, g, b in
                abs(r - 255) <= 3 && abs(g - 215) <= 3 && abs(b) <= 3
            } > 100)
        }
    }

    @Test func longNativeDateAndScoreWrapAndPaintAt130PointFieldWidth() throws {
        let fields: [SongMetadataField] = [.lastPlayed("Sep 20, 2026"), .score(1_234_567), .difficulty(3)]
        let (list, controller, window) = akMetadataList(fields)
        defer { window.close() }
        let card = try akMetadataWidth(208, list: list, controller: controller, window: window)
        #expect(card.bounds.width - 78 == 130)
        let date = try #require(akMetadataPill(card, "Sep 20, 2026"))
        let score = try #require(akMetadataPill(card, "1,234,567"))
        let difficulty = try #require(akMetadataPill(card, "X"))
        #expect(date.frame.minY > score.frame.maxY && date.frame.minY > difficulty.frame.maxY)
        #expect(date.frame.maxX <= card.bounds.width - 11 && score.frame.maxX <= card.bounds.width - 11)
        #expect(!score.frame.intersects(difficulty.frame))
        #expect(try akMetadataGlyphBounds(date).right >= 4)
        #expect(try akMetadataGlyphBounds(score).left >= 4)
        let dateLabel = try #require(date.subviews.compactMap { $0 as? NSTextField }.first)
        #expect(!dateLabel.isHidden && dateLabel.maximumNumberOfLines == 1)
        #expect(akMetadataPixels(try nativeHostedImage(date)) { r, g, b in r > 180 && g > 180 && b > 180 } > 30)
        #expect(akMetadataPixels(try nativeHostedImage(difficulty)) { r, g, b in
            abs(r - 124) <= 3 && abs(g - 58) <= 3 && abs(b - 237) <= 3
        } > 100)
        #expect(akMetadataNode(card, "fst.songs.row.fixture-pulse")?.name.contains("Score 1,234,567") == true)
    }

    @Test func wrappedLastPlayedPaintReachesTheTrailingEdgeAtEverySignedWidth() throws {
        for width in [CGFloat(280), 326, 360, 380, 420] {
            let fields: [SongMetadataField] = [.score(1_234_567), .accuracy(990_000, fullCombo: true, percentageVisible: true, tint: nil),
                                               .percentile("Top 1%", tier: .topOne), .difficulty(3), .lastPlayed("Sep 20, 2026")]
            let (list, controller, window) = akMetadataList(fields, scale: 1.75)
            defer { window.close() }
            let card = try akMetadataWidth(width, list: list, controller: controller, window: window)
            let date = try #require(akMetadataPill(card, "Sep 20, 2026"))
            let difficulty = try #require(akMetadataPill(card, "X"))
            let score = try #require(akMetadataPill(card, "1,234,567"))
            #expect(date.frame.maxY < score.frame.minY)
            #expect(date.frame.maxY < difficulty.frame.minY ||
                (date.frame.minY == difficulty.frame.minY && date.frame.minX >= difficulty.frame.maxX + 6))
            #expect(date.frame.maxX == card.bounds.width - 12)
            #expect(try akMetadataGlyphBounds(date).left >= 4)
            let image = try nativeHostedImage(date)
            let pixels = NativeHostedPixels(image)
            var right = -1
            pixels.withBytes { bytes in
                for y in 0..<pixels.height {
                    for x in 0..<pixels.width {
                        let index = (y * pixels.width + x) * 4
                        if Int(bytes[index + 3]) > 150 && abs(Int(bytes[index]) - 34) <= 8
                            && abs(Int(bytes[index + 1]) - 48) <= 8 && abs(Int(bytes[index + 2]) - 71) <= 8 { right = max(right, x) }
                    }
                }
            }
            #expect(right >= 0 && pixels.width - 1 - right <= 4)
        }
    }

    @Test func largeNativeBadgeGlyphsKeepFourPointInsets() throws {
        let fields: [SongMetadataField] = [.percentile("Top 100%", tier: .ordinary), .percentile("Top 1%", tier: .topOne),
                                           .season(9, current: true), .difficulty(3), .lastPlayed("Sep 27, 2026")]
        for scale in [CGFloat(1.25), 1.75] {
            let (list, controller, window) = akMetadataList(fields, scale: scale)
            defer { window.close() }
            let card = try akMetadataWidth(900, list: list, controller: controller, window: window)
            for text in ["Top 100%", "Top 1%", "S9", "X", "Sep 27, 2026"] {
                let pill = try #require(akMetadataPill(card, text))
                let insets = try akMetadataGlyphBounds(pill)
                #expect(insets.left >= 4 && insets.right >= 4)
            }
        }
    }

    @Test func nativeSelectedScoreFallbacksNeverInventMissingChartScores() async throws {
        let session = try akMetadataFixtureSession()
        try await akMetadataSelect(session)
        var unscoredDetailInk: Int?
        for (songID, chart, expected) in [
            ("fixture-pulse", Instrument.lead, "Score 99,800"),
            ("fixture-pulse", Instrument.bass, ""),
            ("fixture-orbit", Instrument.drums, ""),
        ] {
            let (name, defaults) = try akMetadataDefaults()
            defer { defaults.removePersistentDomain(forName: name) }
            defaults.set(false, forKey: "fst.settings.showInstrumentIcons")
            let page = akMetadataPage(session, defaults: defaults, visible: [chart])
            let window = akJourneyWindow(page, size: CGSize(width: 420, height: 600))
            defer { window.close() }
            try await akJourneyAwait { akMetadataNode(page.view, "fst.songs.row.\(songID)") != nil }
            let node = try #require(akMetadataNode(page.view, "fst.songs.row.\(songID)"))
            if expected.isEmpty {
                #expect(!node.name.contains("Score") && !node.name.contains("no score"))
                let card = try akMetadataCard(page.view, songID)
                let ink = try akMetadataDetailInk(card)
                #expect(ink == 0)
                if songID == "fixture-pulse" { unscoredDetailInk = ink }
            }
            else { #expect(node.name.contains(expected)) }
        }
        let (name, defaults) = try akMetadataDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(false, forKey: "fst.settings.showInstrumentIcons")
        let noCharts = akMetadataPage(session, defaults: defaults, visible: [])
        let window = akJourneyWindow(noCharts, size: CGSize(width: 420, height: 600))
        defer { window.close() }
        try await akJourneyAwait { akMetadataNode(noCharts.view, "fst.songs.row.fixture-pulse")?.name.contains("No visible instrument in Settings") == true }
        let node = try #require(akMetadataNode(noCharts.view, "fst.songs.row.fixture-pulse"))
        #expect(!node.name.contains("Score 99,800"))
        #expect(node.role == "AXButton" && node.isElement && node.enabled)
        let card = try akMetadataCard(noCharts.view)
        let warning = try #require(akMetadataLabels(card).first { $0.stringValue == "No visible instrument in Settings" })
        #expect(!warning.isHidden && !warning.isAccessibilityElement() && warning.frame.width > 100 && warning.frame.height >= 16)
        #expect(warning.textColor == BrandTokens.gold.nsColor)
        #expect(akMetadataPixels(try nativeHostedImage(warning)) { r, g, b in r > 230 && g > 190 && b < 35 } > 30)
        #expect(try akMetadataDetailGoldInk(card) > 30)
        #expect(try akMetadataDetailInk(card) == 0)
        #expect(try #require(unscoredDetailInk) == 0)
        #expect(akJourneyAX(card).filter { $0.id == "fst.songs.row.fixture-pulse" && $0.role == "AXButton" }.count == 1)
    }

    @Test func wrappedHistoryDatePaintsTheFullSecondLine() throws {
        let host = NSViewController()
        host.view = NSView()
        let window = akJourneyWindow(host, size: CGSize(width: 360, height: 240))
        defer { window.close() }
        let date = AKSongText()
        date.wraps = true
        date.textColor = .white
        date.text = "2024 2024"
        host.view.addSubview(date)
        for size: CGFloat in [13, 24] {
            date.font = NSFont.systemFont(ofSize: size)
            let single = ("2024" as NSString).size(withAttributes: [.font: date.font])
            date.frame.size = NSSize(width: ceil(single.width) + 2, height: ceil(single.height) * 2)
            date.frame.size.height = date.intrinsicContentSize.height
            let image = try nativeHostedImage(date)
            let half = image.height / 2
            let ink = try [0, half].map { y in
                let line = try #require(image.cropping(to: CGRect(x: 0, y: y, width: image.width, height: half)))
                return akMetadataPixels(line) { r, g, b in r > 170 && g > 170 && b > 170 }
            }
            let lighter = min(ink[0], ink[1])
            let darker = max(ink[0], ink[1])
            #expect(lighter > 40 && Double(lighter) > 0.85 * Double(darker), "Repeated year pixels \(ink)")
            #expect(!date.isAccessibilityElement())
        }
    }

    @Test func previewScoresFitTheNativeFieldWithoutTruncatingTheLastDigits() throws {
        let text = AKSongText()
        let window = nativeHostedWindow(text, size: CGSize(width: 400, height: 48))
        defer { window.close() }
        let field = try #require(text.subviews.first as? NSTextField)
        for rank in [1, 2, 5, 10] {
            text.text = "\(rank). Fixture Player \(rank) · \((100_000 - rank * 100).formatted())"
            window.setContentSize(NSSize(width: text.intrinsicContentSize.width, height: 48))
            window.layoutIfNeeded()
            text.layoutSubtreeIfNeeded()
            let cell = try #require(field.cell)
            #expect(field.bounds.width >= cell.cellSize.width)
            #expect(akJourneyReachableAX(text).isEmpty)
        }
    }

    @Test func retainedSongTextRemeasuresAndRepaintsWhenTheScoreChanges() throws {
        let text = AKSongText()
        text.wraps = true
        text.font = .systemFont(ofSize: 19)
        text.textColor = .white
        text.text = "2026"
        let window = nativeHostedWindow(text, size: CGSize(width: 72, height: 100))
        defer { window.close() }
        let first = try nativeHostedImage(text)
        let single = text.intrinsicContentSize.height
        text.text = "2026 2026"
        let wrapped = try nativeHostedImage(text)
        #expect(text.intrinsicContentSize.height > single * 1.8)
        #expect(nativeHostedSignature(first) != nativeHostedSignature(wrapped))
        text.textColor = .systemRed
        let red = try nativeHostedImage(text)
        #expect(akMetadataPixels(red) { r, g, b in r > 180 && g < 120 && b < 120 } > 30)
        window.setContentSize(NSSize(width: 210, height: 100))
        window.layoutIfNeeded()
        text.layoutSubtreeIfNeeded()
        #expect(text.intrinsicContentSize.height == single)
        let field = try #require(text.subviews.first as? NSTextField)
        #expect(!field.isHidden && field.stringValue == text.text)
        #expect(abs(field.frame.midY - text.bounds.midY) <= 2)
        #expect(!akJourneyAX(text, includeSubviews: false).contains { $0.isElement })
    }

    @Test func nativeWideHistoryAndTopSeasonRowsStayNamedAndReachable() async throws {
        let session = try await akJourneySession(player: true)
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil, visibleInstruments: [.lead])
        let page = AKSongDetailPage(song: song, context: context)
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 750))
        defer { window.close() }
        let topID = "fst.song-detail.preview-row.Solo_Guitar.fixture-player-1"
        let historyID = "fst.song-detail.history.row.0"
        try await akJourneyAwait {
            akMetadataView(page.view, topID)?.accessibilityLabel()?.contains("season") == true
                && akMetadataView(page.view, historyID)?.accessibilityLabel()?.contains("season") == true
        }
        for id in [topID, historyID] {
            let row = try #require(akMetadataView(page.view, id))
            let standardHeight = row.bounds.height
            #expect(row.bounds.height >= 48 && row.bounds.width > 700)
            #expect(row.accessibilityLabel()?.contains("season") == true)
            #expect(row.accessibilityLabel()?.contains("S39") != true)
            let node = try #require(akJourneyAX(page.view).first { $0.id == id })
            #expect(node.isElement && node.name == row.accessibilityLabel())
            func labels(in view: NSView) -> [AKSongText] {
                if let label = view as? AKSongText { return [label] }
                return view.subviews.flatMap { labels(in: $0) }
            }
            let fields = labels(in: row)
            let primary = try #require(fields.first)
            let season = try #require(fields.first { $0.text.hasPrefix("S") && Int($0.text.dropFirst()) != nil })
            let last = try #require(fields.last)
            let standardPrimary = primary.convert(primary.bounds, to: row)
            let standardSeason = season.convert(season.bounds, to: row)
            #expect(standardPrimary.maxX < standardSeason.minX)
            #expect(abs(standardPrimary.midY - standardSeason.midY) < 3)
            for field in fields {
                field.font = NSFontManager.shared.convert(field.font, toSize: field.font.pointSize * 1.75)
            }
            page.view.layoutSubtreeIfNeeded()
            let enlargedPrimary = primary.convert(primary.bounds, to: row)
            let enlargedSeason = season.convert(season.bounds, to: row)
            let enlargedLast = last.convert(last.bounds, to: row)
            if row.isFlipped {
                #expect(enlargedPrimary.maxY + 2 <= enlargedSeason.minY)
                #expect(enlargedSeason.maxY + 2 <= enlargedLast.minY)
            } else {
                #expect(enlargedPrimary.minY >= enlargedSeason.maxY + 2)
                #expect(enlargedSeason.minY >= enlargedLast.maxY + 2)
            }
            #expect(abs(enlargedPrimary.minX - enlargedSeason.minX) < 8)
            #expect(row.bounds.height > standardHeight + 10)
            if id == historyID { #expect(row.bounds.height >= standardHeight * 2 - 0.5) }
            #expect(row.bounds.width > 700)
            #expect(!season.isHiddenOrHasHiddenAncestor)
            #expect(season.bounds.width >= season.intrinsicContentSize.width - 0.5)
            #expect(season.bounds.height >= season.intrinsicContentSize.height - 0.5)
            #expect(row.bounds.contains(season.convert(season.bounds, to: row)))
            #expect(fields.allSatisfy { row.bounds.contains($0.convert($0.bounds, to: row)) })
            #expect(akJourneyAX(row).filter(\.isElement).map(\.name) == [node.name])
            #expect(akMetadataPixels(try nativeHostedImage(season)) { _, _, _ in true } > 20)
        }
    }

    @Test func nativeBundledStarsKeepFiveGoldAndThreeWhiteWithInlineGeometry() async throws {
        for (count, gold, asset) in [(5, true, "star_gold"), (3, false, "star_white")] {
            let (list, controller, window) = akMetadataList([.stars(count: count, gold: gold)])
            defer { window.close() }
            let card = try akMetadataWidth(420, list: list, controller: controller, window: window)
            let pill = try #require(akMetadataPill(card, "\(count)"))
            let images = pill.subviews.compactMap { $0 as? NSImageView }
            #expect(images.count == count)
            for image in images { #expect(try akMetadataStarAsset(image, asset)) }
            #expect(images.allSatisfy { !$0.isAccessibilityElement() && $0.frame.width == $0.frame.height })
            #expect(pill.frame.height == 24 && images.allSatisfy { $0.frame.width == 24 })
            let inline = AKFirstRunStarRow(count: gold ? 6 : 3)
            #expect(pill.frame.width > inline.width)
            #expect(AKFirstRunStarRow(count: 5).width > AKFirstRunStarRow(count: 3).width)
            #expect(images.map(\.frame.minY).allSatisfy { abs($0 - images[0].frame.minY) < 0.5 })
            for (index, image) in images.enumerated() {
                if index > 0 { #expect(abs(image.frame.minX - images[index - 1].frame.maxX) < 0.5) }
                let pixels = akMetadataPixels(try nativeHostedImage(image)) { r, g, b in
                    gold ? r > 160 && g > 110 && b < 100 : r > 180 && g > 180 && b > 180
                }
                #expect(pixels > 15)
            }
        }
        let (name, defaults) = try akMetadataDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let origin = try await RivalsMockService.shared.baseURL()
        let client = try FestivalAPI(baseURL: origin, transport: URLSessionHTTPTransport())
        let band = SelectedBandIdentity(bandType: .duets, teamKey: "fixture-player-1:fixture-player-2", displayName: "Fixture Duo")
        let session = FestivalSession(factory: { client }, debugSelectedBand: band)
        let page = akMetadataPage(session, defaults: defaults)
        let window = akJourneyWindow(page, size: CGSize(width: 420, height: 600))
        defer { window.close() }
        try await akJourneyAwait { akMetadataNode(page.view, "fst.songs.row.fixture-pulse")?.name.contains("5 gold stars") == true }
        let card = try akMetadataCard(page.view)
        let stars = try #require(akMetadataPill(card, "5"))
        #expect(stars.subviews.compactMap { $0 as? NSImageView }.count == 5)
        #expect(akJourneyAX(page.view).filter { $0.id == "fst.songs.row.fixture-pulse" && $0.role == "AXButton" }.count == 1)
    }
}
#endif
