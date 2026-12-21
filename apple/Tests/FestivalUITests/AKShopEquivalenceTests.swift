#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Foundation
import Testing
@testable import FestivalUI

// MARK: - Fixtures

@MainActor
private func akShopFixture(
    scenario: HostedShopScenario = .populated, unlisted: Bool = false, unlistedLeaving: Bool = false,
    configure: (UserDefaults) -> Void = { _ in }
) throws -> (session: FestivalSession, transport: HostedShopTransport, preferences: PagePreferenceStore, suite: String) {
    let original = try shopFixtureBytes()
    var offers = try #require(try JSONSerialization.jsonObject(with: original.offers) as? [String: Any])
    var songs = try #require(offers["songs"] as? [[String: Any]])
    for index in songs.indices { songs[index]["albumArt"] = nil }
    if unlisted {
        songs.append([
            "songId": "fixture-unlisted",
            "title": "Fixture Unlisted Encore With A Deliberately Long Title That Runs Well Past The Row Edge",
            "artist": "Synthetic Ensemble Featuring A Long List Of Guest Performers",
            "shopUrl": "https://www.fortnite.com/item-shop/jam-tracks/fixture-unlisted",
            "isNew": false, "leavingTomorrow": unlistedLeaving,
        ])
    }
    offers["songs"] = songs
    offers["count"] = songs.count
    var catalogue = try #require(try JSONSerialization.jsonObject(with: original.catalogue) as? [String: Any])
    var tracks = try #require(catalogue["songs"] as? [[String: Any]])
    for index in tracks.indices { tracks[index]["albumArt"] = nil }
    catalogue["songs"] = tracks
    let suite = "fst.tests.ak-shop-equivalence.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defaults.set("list", forKey: PagePreferences.shopViewModeKey)
    configure(defaults)
    let transport = HostedShopTransport(scenario: scenario, offers: try JSONSerialization.data(withJSONObject: offers),
                                        catalogue: try JSONSerialization.data(withJSONObject: catalogue))
    let origin = try #require(URL(string: "http://127.0.0.1:8181"))
    let api = try FestivalAPI(baseURL: origin, transport: transport)
    return (FestivalSession(factory: { api }), transport, PagePreferenceStore(defaults: defaults), suite)
}

@MainActor
private func akShopPage(_ session: FestivalSession, _ preferences: PagePreferenceStore,
                        navigator: (any AKNavigating)? = nil, textScale: CGFloat = 1,
                        reduceMotion: @escaping @MainActor () -> Bool = { AKLayout.reduceMotion }) -> AKShopViewController {
    AKShopViewController(context: AKContext(model: MacAppModel(session: session, storage: nil),
                                           navigator: navigator, section: .shop), preferences: preferences,
                         textScale: textScale, reduceMotion: reduceMotion)
}

@MainActor
private func akShopCollection(_ page: AKShopViewController) throws -> NSCollectionView {
    try #require(page.activeScrollView?.documentView as? NSCollectionView)
}

@MainActor
private func akShopCards(_ page: AKShopViewController) throws -> [NSView] {
    page.view.layoutSubtreeIfNeeded()
    let collection = try akShopCollection(page)
    let count = page.primaryList?.selectionCount ?? 0
    return (0..<count).compactMap {
        collection.item(at: IndexPath(item: $0, section: 0))?.view
    }
}

@MainActor
private func akShopCard(_ page: AKShopViewController, _ id: String) throws -> NSView {
    try #require(try akShopCards(page).first { $0.accessibilityIdentifier() == id })
}

@MainActor
private func akShopReady(_ page: AKShopViewController, _ count: Int) async throws {
    try await akJourneyAwait {
        page.primaryList?.selectionCount == count && (try? akShopCards(page).count) == count
    }
}

@MainActor
private func akShopButton(_ root: NSView, _ id: String) throws -> NSButton {
    try #require(qzNativeControl(id, in: root) as? NSButton)
}

/// Checks the visible clock, official action, and their reachable accessibility order.
@MainActor
private func akShopListClockAndAction(_ page: AKShopViewController, id: String, stacked: Bool) throws {
    let cardID = "fst.shop.song.\(id)"
    let actionID = "fst.shop.external.\(id)"
    let card = try akShopCard(page, cardID)
    let action = try akShopButton(card, actionID)
    let clock = try #require(card.subviews.compactMap { $0 as? NSImageView }
        .first { !$0.isHidden && $0.image != nil })
    let clockFrame = clock.convert(clock.bounds, to: card)
    let actionFrame = action.convert(action.bounds, to: card)
    #expect(card.bounds.contains(clockFrame) && card.bounds.contains(actionFrame))
    #expect(actionFrame.height >= 44)
    #expect(!clockFrame.intersects(actionFrame), "\(id): clock \(clockFrame), action \(actionFrame)")
    if stacked {
        #expect(clockFrame.minY >= actionFrame.maxY, "Clock must precede the stacked action")
    } else {
        #expect(clockFrame.maxX <= actionFrame.minX, "Clock must precede the inline action")
        #expect(abs(clockFrame.midY - actionFrame.midY) <= 1, "Inline accessories must align")
    }
    #expect(!clock.isAccessibilityElement())
    let nodes = akJourneyReachableAX(page.view)
    let rowIndex = try #require(nodes.firstIndex { $0.id == cardID })
    let actionIndex = try #require(nodes.firstIndex { $0.id == actionID })
    #expect(nodes[rowIndex].name.contains("Leaving Tomorrow"))
    #expect(nodes[actionIndex].role == "AXButton" && nodes[actionIndex].enabled)
    #expect(nodes[actionIndex].name.contains("Open Official Item Shop"))
    #expect(rowIndex < actionIndex)
    #expect(!nodes.contains { $0.name == "clock" || $0.name == "Leaving Tomorrow" })
}

@MainActor
private func akShopStatus(_ card: NSView, _ text: String) -> NSTextField? {
    card.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == text && !$0.isHidden }
}

@MainActor
private func akShopVisibleText(_ view: NSView) -> [String] {
    guard !view.isHidden else { return [] }
    return ((view as? NSTextField).map { [$0.stringValue] } ?? []) + view.subviews.flatMap(akShopVisibleText)
}

@MainActor
private func akShopStatusPixels(_ view: NSView) throws -> (gold: Int, red: Int) {
    let card = try #require(view.superview)
    let frame = view.convert(view.bounds, to: card)
    let bitmap = try nativeHostedCache(card, in: frame)
    let pixels = NativeHostedPixels(bitmap)
    return pixels.withBytes { bytes in
        var gold = 0, red = 0
        for i in stride(from: 0, to: bytes.count, by: 4) {
            let r = CGFloat(bytes[i]) / 255
            let g = CGFloat(bytes[i + 1]) / 255
            let b = CGFloat(bytes[i + 2]) / 255
            if shopNewGold(r, g, b) { gold += 1 }
            if shopLeavingRed(r, g, b) { red += 1 }
        }
        return (gold, red)
    }
}

@MainActor
private func akShopSpinners(_ root: NSView) -> [NSProgressIndicator] {
    if root.isHiddenOrHasHiddenAncestor { return [] }
    let own = (root as? NSProgressIndicator).map { [$0] } ?? []
    return own + root.subviews.flatMap(akShopSpinners)
}

/// Sends a real collection key without opening a browser or mutating global state.
@MainActor
private func akShopKey(_ collection: NSCollectionView, _ window: NSWindow, _ keyCode: UInt16) throws {
    let characters = keyCode == 36 ? "\r" : ""
    let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
        isARepeat: false, keyCode: keyCode))
    collection.keyDown(with: event)
}

/// Capture the composited layer, since view-only caching omits Core Animation borders.
@MainActor
private func akShopTints(_ page: AKShopViewController, _ cards: [NSView]) throws -> (gold: Int, red: Int) {
    page.view.layoutSubtreeIfNeeded()
    var gold = 0, red = 0
    for card in cards {
        let layer = try #require(card.layer)
        try #require(!card.visibleRect.isEmpty && layer.bounds.width > 32)
        #expect(layer.borderWidth == 1)
        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil, width: Int(layer.bounds.width * 2), height: Int(layer.bounds.height * 2),
            bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.scaleBy(x: 2, y: 2)
        card.displayIfNeeded()
        layer.render(in: context)
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        for x in 24..<(context.width - 24) {
            let offset = context.bytesPerRow + x * 4
            let r = CGFloat(pixels[offset]) / 255
            let g = CGFloat(pixels[offset + 1]) / 255
            let b = CGFloat(pixels[offset + 2]) / 255
            if shopNewGold(r, g, b) { gold += 1 }
            if shopLeavingRed(r, g, b) { red += 1 }
        }
        withExtendedLifetime(context) {}
    }
    return (gold, red)
}

/// The visible card has a native semantic stroke, independently of its rendered pixels.
@MainActor
private func akShopBorder(_ card: NSView, _ matches: (CGFloat, CGFloat, CGFloat) -> Bool) throws {
    let stroke = try #require(card.layer?.borderColor)
    let color = try #require(NSColor(cgColor: stroke)?.usingColorSpace(.sRGB))
    #expect(matches(color.redComponent, color.greenComponent, color.blueComponent))
}

/// A held first Shop response may finish after cancellation; a fresh read must win its cache and ETag.
private actor AKShopHeldTransport: HTTPTransport {
    private var reads = 0
    private var held: CheckedContinuation<HTTPResult, Never>?
    private var waiting: CheckedContinuation<Void, Never>?
    private(set) var tags: [String?] = []

    func started() async {
        if held != nil { return }
        await withCheckedContinuation { waiting = $0 }
    }

    func release() {
        held?.resume(returning: shop(false, tag: "\"stale\""))
        held = nil
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let path = request.url?.path, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: {
                  $0.lowercased().hasPrefix("x-fst-selected-")
              }) != true else { throw FestivalAPIError.invalidResponse }
        switch path {
        case "/api/publication":
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":7,"publishedScrapeId":42,
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        case "/api/shop":
            reads += 1
            let tag = request.value(forHTTPHeaderField: "If-None-Match")
            tags.append(tag)
            if reads == 1 {
                return await withCheckedContinuation {
                    held = $0
                    waiting?.resume()
                    waiting = nil
                }
            }
            if reads >= 3 {
                if tag == "\"fresh\"" {
                    return HTTPResult(status: 304, data: Data(), headers: ["X-FST-Publication-Id": "7"])
                }
                return HTTPResult(status: 503, data: Data())
            }
            return shop(true, tag: "\"fresh\"")
        case "/api/songs":
            return HTTPResult(status: 200, data: Data("""
            {"count":1,"songs":[{"songId":"fixture-pulse","title":"Fixture Pulse",
             "artist":"Synthetic Quartet","difficulty":{"guitar":2}}]}
            """.utf8), headers: ["X-FST-Publication-Id": "7"])
        case "/api/leaderboard/fixture-pulse/bands/all":
            return HTTPResult(status: 200, data: Data(#"{"songId":"fixture-pulse","bands":[]}"#.utf8),
                              headers: ["X-FST-Publication-Id": "7"])
        default:
            return HTTPResult(status: 503, data: Data())
        }
    }

    private func shop(_ fresh: Bool, tag: String) -> HTTPResult {
        HTTPResult(status: 200, data: Data("""
        {"count":1,"songs":[{"songId":"fixture-pulse","title":"Fixture Pulse",
         "artist":"Synthetic Quartet","shopUrl":"https://www.fortnite.com/item-shop/jam-tracks/fixture-pulse",
         "leavingTomorrow":false,"isNew":\(fresh)}]}
        """.utf8), headers: ["X-FST-Publication-Id": "7", "ETag": tag])
    }
}

// MARK: - Native Shop equivalence

@MainActor
@Suite(.serialized)
struct AKShopEquivalenceTests {
    @Test(arguments: [0, 1, 2])
    func shopFilterPaintsTheRequestedOffers(_ scenario: Int) async throws {
        let fixture = try akShopFixture { defaults in
            switch scenario {
            case 1: defaults.set(ShopOfferFilter(leavingTomorrow: false).encoded(), forKey: ShopOfferFilter.storageKey)
            case 2: defaults.set(ShopOfferFilter(new: false).encoded(), forKey: ShopOfferFilter.storageKey)
            default: break
            }
        }
        defer { fixture.preferences.defaults.removePersistentDomain(forName: fixture.suite) }
        let page = akShopPage(fixture.session, fixture.preferences)
        let window = akJourneyWindow(page, size: CGSize(width: 402, height: 620))
        defer { window.close() }
        try await akShopReady(page, scenario == 0 ? 2 : 1)
        let expected = scenario == 0 ? ["fixture-orbit", "fixture-pulse"] :
            scenario == 1 ? ["fixture-pulse"] : ["fixture-orbit"]
        let ids = try akShopCards(page).map { $0.accessibilityIdentifier() }
        #expect(ids == expected.map { "fst.shop.song.\($0)" })
        let cards = try akShopCards(page)
        if scenario != 1 { try akShopBorder(try #require(cards.first { $0.accessibilityIdentifier() == "fst.shop.song.fixture-orbit" }), shopLeavingRed) }
        if scenario != 2 { try akShopBorder(try #require(cards.first { $0.accessibilityIdentifier() == "fst.shop.song.fixture-pulse" }), shopNewGold) }
        let pixels = try akShopTints(page, cards)
        #expect((pixels.red > 10) == (scenario != 1))
        #expect((pixels.gold > 10) == (scenario != 2))
        let paths = await fixture.transport.recordedPaths()
        #expect(paths.contains("/api/shop") && paths.contains("/api/songs"))
        #expect(paths.allSatisfy { $0 == "/api/shop" || $0 == "/api/songs" })
    }

    @Test(arguments: [false, true])
    func shopLoadsLegacyShowOnlySwitchesAsNativeRows(_ allOff: Bool) async throws {
        let fixture = try akShopFixture { defaults in
            if allOff {
                for key in [ShopOfferFilter.legacyNewKey, ShopOfferFilter.legacyAvailableKey,
                            ShopOfferFilter.legacyLeavingTomorrowKey] { defaults.set(false, forKey: key) }
            } else {
                defaults.set(true, forKey: ShopOfferFilter.legacyNewKey)
            }
        }
        defer { fixture.preferences.defaults.removePersistentDomain(forName: fixture.suite) }
        let page = akShopPage(fixture.session, fixture.preferences)
        let window = akJourneyWindow(page, size: CGSize(width: 402, height: 620))
        defer { window.close() }
        try await akShopReady(page, allOff ? 2 : 1)
        let ids = try akShopCards(page).map { $0.accessibilityIdentifier() }
        #expect(ids == (allOff ? ["fst.shop.song.fixture-orbit", "fst.shop.song.fixture-pulse"] :
                                    ["fst.shop.song.fixture-pulse"]))
        let cards = try akShopCards(page)
        if allOff { try akShopBorder(try #require(cards.first), shopLeavingRed) }
        try akShopBorder(try #require(cards.last), shopNewGold)
        let pixels = try akShopTints(page, cards)
        #expect(pixels.gold > 10)
        #expect((pixels.red > 10) == allOff)
    }

    @Test func shopFilteredEmptyCentersItsNativeCopyWithoutResetOrHighlights() async throws {
        let fixture = try akShopFixture { defaults in
            defaults.set(ShopOfferFilter(new: false, leavingTomorrow: false).encoded(), forKey: ShopOfferFilter.storageKey)
        }
        defer { fixture.preferences.defaults.removePersistentDomain(forName: fixture.suite) }
        let page = akShopPage(fixture.session, fixture.preferences)
        let window = akJourneyWindow(page, size: CGSize(width: 620, height: 620))
        defer { window.close() }
        try await akJourneyAwait {
            page.view.layoutSubtreeIfNeeded()
            return qzNativeControl("fst.shop.filter-empty", in: page.view) != nil
        }
        let host = try #require(qzNativeControl("fst.shop.filter-empty", in: page.view))
        let state = try #require(qzNativeControl("fst.status", in: host))
        #expect(state.accessibilityLabel() == "\(ShopEmptyCopy.filteredTitle). \(ShopEmptyCopy.filteredSubtitle)")
        #expect(akJourneyAX(page.view).filter { $0.id == "fst.status" && $0.role == "AXStaticText" }.map(\.name) ==
                ["\(ShopEmptyCopy.filteredTitle). \(ShopEmptyCopy.filteredSubtitle)"])
        #expect(state.subviews.first?.subviews.compactMap { $0 as? NSTextField }.contains {
            $0.stringValue == ShopEmptyCopy.filteredSubtitle
        } == true)
        let frame = state.convert(state.bounds, to: page.view)
        #expect(abs(frame.midX - page.view.bounds.midX) < 2)
        #expect(abs(frame.midY - page.view.bounds.midY) < 2)
        #expect(qzNativeControl("fst.status.retry", in: state)?.isHidden == true)
        #expect(qzNativeControl("fst.shop.filter.reset", in: page.view) == nil)
        #expect(page.primaryList == nil)
        let full = shopStatusPixels(try nativeHostedImage(page.view))
        #expect(full.gold == 0 && full.red == 0)
        #expect(try nativeHostedControlPixels(nativeHostedImage(page.view)).bright > 20)
    }

    @Test func shopFilterSheetPaintsLeavingOffAndResetsToDefault() throws {
        var saved = ShopOfferFilter(leavingTomorrow: false)
        let controller = AKShopFilterController(filter: saved) { saved = $0 }
        let window = akJourneyWindow(controller, size: CGSize(width: 420, height: 360))
        defer { window.close() }
        let nodes = akJourneyAX(controller.view)
        let expected = ["fst.shop.filter.title", "fst.shop.filter.new", "fst.shop.filter.available",
                        "fst.shop.filter.leavingTomorrow", "fst.shop.filter.reset", "fst.shop.filter.done"]
        #expect(nodes.filter { expected.contains($0.id) }.map(\.id) == expected)
        for (group, state) in [(ShopAvailability.new, NSControl.StateValue.on),
                               (.available, .on), (.leavingTomorrow, .off)] {
            let control = try akShopButton(controller.view, "fst.shop.filter.\(group.rawValue)")
            #expect(control.state == state && control.accessibilityLabel() == group.label)
            #expect(control.isEnabled && control.bounds.height >= 28)
        }
        let before = try nativeHostedImage(controller.view)
        #expect(nativeHostedControlPixels(before).bright > 20)
        try akJourneyPress(akShopButton(controller.view, "fst.shop.filter.reset"))
        #expect(saved == ShopOfferFilter())
        #expect(try akShopButton(controller.view, "fst.shop.filter.leavingTomorrow").state == .on)
        #expect(akJourneyNamedControls(akJourneyAX(controller.view)).isEmpty)
        let after = try nativeHostedImage(controller.view)
        #expect(nativeHostedControlPixels(after).bright > 20)
        #expect(nativeHostedSignature(before) != nativeHostedSignature(after))
    }

    @Test func shopRowsKeepNativeReadingOrderAndSeparateMatchedActions() async throws {
        let fixture = try akShopFixture(unlisted: true)
        defer { fixture.preferences.defaults.removePersistentDomain(forName: fixture.suite) }
        let page = akShopPage(fixture.session, fixture.preferences)
        let window = akJourneyWindow(page, size: CGSize(width: 402, height: 820))
        defer { window.close() }
        try await akShopReady(page, 3)
        let ids = ["fixture-orbit", "fixture-pulse"]
        let nodes = akJourneyAX(page.view)
        var order: [Int] = []
        var frames: [CGRect] = []
        for id in ids {
            let rowID = "fst.shop.song.\(id)"
            let actionID = "fst.shop.external.\(id)"
            let row = try #require(nodes.first { $0.id == rowID })
            let action = try #require(nodes.first { $0.id == actionID })
            let card = try akShopCard(page, rowID)
            #expect(card.isAccessibilityElement() && card.accessibilityRole() == .button)
            #expect(card.accessibilityLabel()?.contains("Synthetic Quartet") == true)
            #expect(card.accessibilityLabel()?.contains(id == "fixture-orbit" ? "Leaving Tomorrow" : "New") == true)
            #expect(action.role == "AXButton" && action.name.contains("Open Official Item Shop"))
            order.append(try #require(nodes.firstIndex(of: row)))
            order.append(try #require(nodes.firstIndex(of: action)))
            let button = try akShopButton(card, actionID)
            let rowFrame = card.frame
            let actionFrame = button.frame
            #expect(actionFrame.minX >= rowFrame.width / 2 && actionFrame.maxX <= rowFrame.width)
            #expect(actionFrame.minY >= 0 && actionFrame.maxY <= rowFrame.height)
            #expect(actionFrame.height > 0)
            frames.append(rowFrame)
        }
        #expect(order == order.sorted() && Set(order).count == order.count)
        #expect(frames[0].maxY <= frames[1].minY)
        let plain = try #require(nodes.first { $0.name.contains("Fixture Unlisted Encore") })
        #expect(plain.name.contains("Synthetic Ensemble Featuring A Long List Of Guest Performers"))
        let unlisted = try akShopCard(page, "fst.shop.song.fixture-unlisted")
        #expect(unlisted.accessibilityRole() == .staticText && !unlisted.accessibilityPerformPress())
        #expect(unlisted.accessibilityLabel()?.contains("Fixture Unlisted Encore") == true)
        let external = try #require(nodes.first { $0.id == "fst.shop.external.fixture-unlisted" })
        #expect(external.role == "AXButton" && external.name.contains("Open Official Item Shop"))
        #expect(try #require(nodes.firstIndex(of: plain)) < #require(nodes.firstIndex(of: external)))
        #expect(!nodes.contains { ["bag", "bag.fill", "chevron.forward", "clock", "sparkles", "Forward"].contains($0.name) })
        #expect(akJourneyNamedControls(nodes).isEmpty)
    }

    @Test(arguments: [false, true])
    func shopKeyboardRoutesMatchedRowsAndMapsUnmatchedExternalDestinations(_ grid: Bool) async throws {
        let fixture = try akShopFixture(unlisted: true) { defaults in
            defaults.set(grid ? "grid" : "list", forKey: PagePreferences.shopViewModeKey)
        }
        defer { fixture.preferences.defaults.removePersistentDomain(forName: fixture.suite) }
        let navigator = AKStateNavigator()
        navigator.context = AKContext(model: MacAppModel(session: fixture.session, storage: nil), navigator: navigator, section: .shop)
        let page = akShopPage(fixture.session, fixture.preferences, navigator: navigator)
        let window = akJourneyWindow(page, size: CGSize(width: 820, height: 820))
        defer { window.close() }
        try await akShopReady(page, 3)
        let list = try #require(page.primaryList as? AKSongsList)
        let collection = try akShopCollection(page)
        let payload = try await fixture.session.shop()
        let matched = try #require(payload.sortedSongs.first { $0.songId == "fixture-pulse" })
        let unmatched = try #require(payload.sortedSongs.first { $0.songId == "fixture-unlisted" })
        let catalogue = try await fixture.session.currentCatalog()
        let song = try #require(catalogue.catalog.songs.first { $0.songId == matched.songId })
        if !grid {
            list.selectedIndex = 1
            try akShopKey(collection, window, 36)
            #expect(navigator.pushed == [.songDetail(song)])
        }
        var activated: [URL] = []
        page.openURL = { activated.append($0) }
        list.selectedIndex = 2
        try akShopKey(collection, window, 36)
        #expect(activated == [unmatched.shopUrl])
        let button = try akShopButton(page.view, "fst.shop.external.\(unmatched.songId)")
        #expect(button.isEnabled && button.accessibilityLabel() == "\(unmatched.title), Open Official Item Shop")
        try akJourneyPress(button)
        #expect(activated == [unmatched.shopUrl, unmatched.shopUrl])
        if grid {
            var menus: [NSMenu] = []
            list.menuPresenter = { menu, _, _ in menus.append(menu) }
            try akShopKey(collection, window, 110)
            let native = try #require(menus.last)
            #expect(native.items.map(\.title) == ["Open Official Item Shop"])
            #expect(native.items.first?.identifier?.rawValue == "fst.context-menu.shop.open")
            let menu = AKContextMenu.shop(song: nil, url: unmatched.shopUrl)
                .menu(navigator: nil, openURL: page.openURL)
            let command = try #require(menu.item(withTitle: "Open Official Item Shop"))
            #expect(command.identifier == native.items.first?.identifier)
            let action = try #require(command.action)
            #expect(NSApplication.shared.sendAction(action, to: command.target, from: command))
            #expect(activated == Array(repeating: unmatched.shopUrl, count: 3))
        }
        #expect(navigator.pushed == (grid ? [] : [.songDetail(song)]))
    }

    @Test(arguments: [402, 820])
    func shopLongUnlistedOfferKeepsItsWholeNativeName(_ width: Int) async throws {
        let fixture = try akShopFixture(unlisted: true)
        defer { fixture.preferences.defaults.removePersistentDomain(forName: fixture.suite) }
        let page = akShopPage(fixture.session, fixture.preferences)
        let window = akJourneyWindow(page, size: CGSize(width: width, height: 820))
        defer { window.close() }
        try await akShopReady(page, 3)
        let nodes = akJourneyAX(page.view)
        let title = "Fixture Unlisted Encore With A Deliberately Long Title That Runs Well Past The Row Edge"
        let artist = "Synthetic Ensemble Featuring A Long List Of Guest Performers"
        let plain = try #require(nodes.first { $0.name.contains(title) })
        #expect(plain.name.contains(artist))
        #expect(plain.id == "fst.shop.song.fixture-unlisted" && plain.role == "AXStaticText")
        let action = try #require(nodes.first { $0.id == "fst.shop.external.fixture-unlisted" })
        #expect(action.role == "AXButton" && action.name == "\(title), Open Official Item Shop")
        #expect(try #require(nodes.firstIndex(of: plain)) < #require(nodes.firstIndex(of: action)))
        #expect(try akShopButton(page.view, "fst.shop.external.fixture-unlisted").isEnabled)
        #expect(akJourneyNamedControls(nodes).isEmpty)
    }

    @Test(arguments: [false, true])
    func shopStatusHasNoNewGlyphOrPillAndStillSpeaksNew(_ grid: Bool) async throws {
        let fixture = try akShopFixture { defaults in
            if grid { defaults.set("grid", forKey: PagePreferences.shopViewModeKey) }
        }
        defer { fixture.preferences.defaults.removePersistentDomain(forName: fixture.suite) }
        let page = akShopPage(fixture.session, fixture.preferences)
        let window = akJourneyWindow(page, size: CGSize(width: 820, height: 700))
        defer { window.close() }
        try await akShopReady(page, 2)
        let freshID = grid ? "fst.shop.external.fixture-pulse" : "fst.shop.song.fixture-pulse"
        let leavingID = grid ? "fst.shop.external.fixture-orbit" : "fst.shop.song.fixture-orbit"
        let fresh = try akShopCard(page, freshID)
        let leaving = try akShopCard(page, leavingID)
        #expect(!akShopVisibleText(fresh).contains("New"))
        #expect(!akShopVisibleText(fresh).contains("In Item Shop"))
        #expect(!fresh.subviews.contains { $0 is NSImageView && $0.accessibilityIdentifier() == "fst.shop.badge.new.fixture-pulse" })
        let reachable = akJourneyReachableAX(page.view)
        let freshNode = try #require(reachable.first { $0.id == freshID })
        let leavingNode = try #require(reachable.first { $0.id == leavingID })
        #expect(freshNode.role == "AXButton" && freshNode.name.contains("New"))
        #expect(leavingNode.role == "AXButton" && leavingNode.name.contains("Leaving Tomorrow"))
        #expect(!freshNode.name.contains("Leaving Tomorrow") && !leavingNode.name.contains("New"))
        #expect(!reachable.contains { $0.name == "New" || $0.name == "Leaving Tomorrow" })
        if grid {
            let leavingStatus = try #require(akShopStatus(leaving, "Leaving Tomorrow"))
            #expect(!leavingStatus.isAccessibilityElement())
            #expect(leavingStatus.drawsBackground)
            let pill = try #require(leavingStatus.backgroundColor?.usingColorSpace(.sRGB))
            #expect(shopLeavingRed(pill.redComponent, pill.greenComponent, pill.blueComponent))
            #expect(leavingStatus.textColor == .white)
            let frame = leavingStatus.convert(leavingStatus.bounds, to: leaving)
            #expect(frame.minX >= 12 && frame.maxX <= leaving.bounds.maxX - 12)
            #expect(frame.maxY <= leaving.bounds.maxY - 7)
            let action = try akShopButton(leaving, "fst.shop.detail.fixture-orbit")
            #expect(!frame.intersects(action.convert(action.bounds, to: leaving)))
            let pixels = try akShopStatusPixels(leavingStatus)
            #expect(pixels.red > 100, "Leaving Tomorrow paints its grid pill: \(pixels)")
        } else {
            #expect(!akShopVisibleText(leaving).contains("Leaving Tomorrow"))
            let clock = try #require(leaving.subviews.compactMap { $0 as? NSImageView }.first { !$0.isHidden && $0.image != nil })
            let freshClock = fresh.subviews.compactMap { $0 as? NSImageView }.first
            #expect(freshClock?.isHidden == true)
            #expect(!clock.isAccessibilityElement() && clock.image != nil)
            let frame = clock.convert(clock.bounds, to: leaving)
            #expect(frame.width >= 18 && frame.height >= 18)
            #expect(frame.minX >= 12 && frame.maxX <= leaving.bounds.maxX - 12)
            #expect(frame.maxY <= leaving.bounds.maxY - 5)
            let pixels = try akShopStatusPixels(clock)
            #expect(pixels.red > 100, "Leaving Tomorrow paints its list clock: \(pixels)")
        }
        try akShopBorder(fresh, shopNewGold)
        try akShopBorder(leaving, shopLeavingRed)
        let pixels = try akShopTints(page, [fresh, leaving])
        #expect(pixels.gold > 10 && pixels.red > 10)
    }

    @Test(arguments: [false, true])
    func shopHighlightSwitchClearsAndRestoresVisibleAndReachableStatus(_ grid: Bool) async throws {
        let fixture = try akShopFixture { defaults in
            defaults.set(grid ? "grid" : "list", forKey: PagePreferences.shopViewModeKey)
        }
        defer { fixture.preferences.defaults.removePersistentDomain(forName: fixture.suite) }
        let page = akShopPage(fixture.session, fixture.preferences)
        var opened: [URL] = []
        page.openURL = { opened.append($0) }
        let window = akJourneyWindow(page, size: CGSize(width: 820, height: 700))
        defer { window.close() }
        try await akShopReady(page, 2)
        let paths = await fixture.transport.recordedPaths()
        let freshID = grid ? "fst.shop.external.fixture-pulse" : "fst.shop.song.fixture-pulse"
        let leavingID = grid ? "fst.shop.external.fixture-orbit" : "fst.shop.song.fixture-orbit"
        for disabled in [true, false] {
            fixture.preferences.defaults.set(disabled, forKey: "fst.settings.disableShopHighlighting")
            NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: fixture.preferences.defaults)
            try await akShopReady(page, 2)
            let fresh = try akShopCard(page, freshID)
            let leaving = try akShopCard(page, leavingID)
            let reachable = akJourneyReachableAX(page.view)
            let freshNode = try #require(reachable.first { $0.id == freshID })
            let leavingNode = try #require(reachable.first { $0.id == leavingID })
            #expect(freshNode.name.contains("New") == !disabled)
            #expect(leavingNode.name.contains("Leaving Tomorrow") == !disabled)
            #expect(!akShopVisibleText(fresh).contains("New"))
            #expect(akShopVisibleText(leaving).contains("Leaving Tomorrow") == (grid && !disabled))
            let clock = leaving.subviews.compactMap { $0 as? NSImageView }.first
            #expect((clock != nil && clock?.isHidden == false) == (!grid && !disabled))
            let pixels = try akShopTints(page, [fresh, leaving])
            #expect((pixels.gold > 10) == !disabled && (pixels.red > 10) == !disabled)
            let actionID = grid ? "fst.shop.detail.fixture-orbit" : "fst.shop.external.fixture-orbit"
            let action = try #require(reachable.first { $0.id == actionID })
            #expect(action.role == "AXButton" && action.enabled)
            #expect(opened.isEmpty)
        }
        #expect(await fixture.transport.recordedPaths() == paths)
    }

    @Test func shopListGridListDoesNotRetainAnotherModesIndicator() async throws {
        let fixture = try akShopFixture()
        defer { fixture.preferences.defaults.removePersistentDomain(forName: fixture.suite) }
        let page = akShopPage(fixture.session, fixture.preferences, reduceMotion: { true })
        let window = akJourneyWindow(page, size: CGSize(width: 820, height: 760))
        defer { window.close() }
        try await akShopReady(page, 2)
        let paths = await fixture.transport.recordedPaths()
        let layout = try #require(page.pageMenus.page?.layout)
        var previous: NSView?
        for grid in [false, true, false] {
            if grid != (page.pageMenus.page?.layout?.isGrid ?? false) {
                layout.select(grid)
                try await akShopReady(page, 2)
            }
            let leaving = try akShopCard(page, grid ? "fst.shop.external.fixture-orbit" : "fst.shop.song.fixture-orbit")
            let fresh = try akShopCard(page, grid ? "fst.shop.external.fixture-pulse" : "fst.shop.song.fixture-pulse")
            if let previous { #expect(previous === leaving, "Exercise the same realized card across modes") }
            previous = leaving
            #expect(!akShopVisibleText(fresh).contains("New"))
            #expect(akShopVisibleText(leaving).contains("Leaving Tomorrow") == grid)
            let clock = leaving.subviews.compactMap { $0 as? NSImageView }.first
            #expect((clock != nil && clock?.isHidden == false) == !grid)
            let nodes = akJourneyReachableAX(page.view)
            #expect(nodes.contains { $0.id == leaving.accessibilityIdentifier() && $0.name.contains("Leaving Tomorrow") })
            #expect(nodes.contains { $0.id == fresh.accessibilityIdentifier() && $0.name.contains("New") })
            if !grid { try akShopListClockAndAction(page, id: "fixture-orbit", stacked: false) }
        }
        #expect(await fixture.transport.recordedPaths() == paths)
    }

    @Test(arguments: [CGFloat(402), CGFloat(820)], [CGFloat(1), CGFloat(1.75)])
    func shopListLeavingClockPrecedesOfficialAction(_ width: CGFloat, _ scale: CGFloat) async throws {
        let fixture = try akShopFixture(unlisted: true, unlistedLeaving: true)
        defer { fixture.preferences.defaults.removePersistentDomain(forName: fixture.suite) }
        let page = akShopPage(fixture.session, fixture.preferences, textScale: scale, reduceMotion: { true })
        let window = akJourneyWindow(page, size: CGSize(width: width, height: 1400))
        defer { window.close() }
        try await akShopReady(page, 3)
        try akShopListClockAndAction(page, id: "fixture-orbit", stacked: scale >= 1.4)
        try akShopListClockAndAction(page, id: "fixture-unlisted", stacked: true)
    }

    @Test(arguments: [CGFloat(1), CGFloat(1.75)])
    func shopGridLeavingPillsAvoidMatchedAndUnmatchedActions(_ scale: CGFloat) async throws {
        let fixture = try akShopFixture(unlisted: true, unlistedLeaving: true) {
            $0.set("grid", forKey: PagePreferences.shopViewModeKey)
        }
        defer { fixture.preferences.defaults.removePersistentDomain(forName: fixture.suite) }
        let page = akShopPage(fixture.session, fixture.preferences, textScale: scale)
        let window = akJourneyWindow(page, size: CGSize(width: 1100, height: 1100))
        defer { window.close() }
        try await akShopReady(page, 3)
        let reachable = akJourneyReachableAX(page.view)
        for (cardID, actionID) in [
            ("fst.shop.external.fixture-orbit", "fst.shop.detail.fixture-orbit"),
            ("fst.shop.song.fixture-unlisted", "fst.shop.external.fixture-unlisted"),
        ] {
            let card = try akShopCard(page, cardID)
            let pill = try #require(akShopStatus(card, "Leaving Tomorrow"))
            let action = try akShopButton(card, actionID)
            let pillFrame = pill.convert(pill.bounds, to: card)
            let actionFrame = action.convert(action.bounds, to: card)
            #expect(!pillFrame.intersects(actionFrame))
            #expect(try akShopStatusPixels(pill).red > 100)
            #expect(reachable.contains { $0.id == cardID && $0.name.contains("Leaving Tomorrow") })
            #expect(reachable.contains { $0.id == actionID && $0.role == "AXButton" && $0.enabled })
        }
    }

    @Test(arguments: [false, true])
    func shopContrastAppearanceRepaintsLikeFreshBinding(_ grid: Bool) async throws {
        let fixture = try akShopFixture { defaults in
            defaults.set(grid ? "grid" : "list", forKey: PagePreferences.shopViewModeKey)
        }
        defer { fixture.preferences.defaults.removePersistentDomain(forName: fixture.suite) }
        let page = akShopPage(fixture.session, fixture.preferences)
        let window = akJourneyWindow(page, size: CGSize(width: 820, height: 700))
        defer { window.close() }
        try await akShopReady(page, 2)
        let paths = await fixture.transport.recordedPaths()
        let leavingID = grid ? "fst.shop.external.fixture-orbit" : "fst.shop.song.fixture-orbit"
        let freshID = grid ? "fst.shop.external.fixture-pulse" : "fst.shop.song.fixture-pulse"
        for name in [NSAppearance.Name.accessibilityHighContrastDarkAqua, .darkAqua] {
            let appearance = try #require(NSAppearance(named: name))
            window.appearance = appearance
            appearance.performAsCurrentDrawingAppearance {
                NSWorkspace.shared.notificationCenter.post(
                    name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
            }
            page.view.layoutSubtreeIfNeeded()
            func colors() throws -> [CGColor] {
                let leaving = try akShopCard(page, leavingID)
                let fresh = try akShopCard(page, freshID)
                var result: [CGColor] = []
                for card in [leaving, fresh] {
                    result.append(try #require(card.layer?.borderColor))
                    let pulse = try #require(card.subviews.compactMap { $0 as? ShopPulseView }.first { !$0.isHidden })
                    result.append(try #require(pulse.layer?.sublayers?.first?.borderColor))
                }
                if grid {
                    let pill = try #require(akShopStatus(leaving, "Leaving Tomorrow"))
                    result.append(try #require(pill.backgroundColor?.cgColor))
                } else {
                    let clock = try #require(leaving.subviews.compactMap { $0 as? NSImageView }.first { !$0.isHidden })
                    result.append(try #require(clock.contentTintColor?.cgColor))
                }
                return result
            }
            var beforeResult: Result<[CGColor], Error>?
            appearance.performAsCurrentDrawingAppearance { beforeResult = Result { try colors() } }
            let before = try #require(beforeResult).get()
            appearance.performAsCurrentDrawingAppearance {
                fixture.preferences.defaults.set(true, forKey: "fst.settings.disableShopHighlighting")
                NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: fixture.preferences.defaults)
                fixture.preferences.defaults.set(false, forKey: "fst.settings.disableShopHighlighting")
                NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: fixture.preferences.defaults)
            }
            try await akShopReady(page, 2)
            var reboundResult: Result<[CGColor], Error>?
            appearance.performAsCurrentDrawingAppearance { reboundResult = Result { try colors() } }
            let rebound = try #require(reboundResult).get()
            #expect(before == rebound, "Live contrast repaint must match a fresh binding in \(name.rawValue)")
            let pixels = try akShopTints(page, [akShopCard(page, leavingID), akShopCard(page, freshID)])
            #expect(pixels.red > 10 && pixels.gold > 10)
        }
        #expect(await fixture.transport.recordedPaths() == paths)
    }

    @Test(arguments: [(402, CGFloat(1), false), (820, 1, true), (1100, 1, true),
                      (820, 1.75, false), (1100, 1.75, true)])
    func shopPopulatedNativeLayoutsUseOnlyShopAndSongs(_ width: Int, _ scale: CGFloat, _ grid: Bool) async throws {
        let fixture = try akShopFixture { defaults in
            defaults.set(grid ? "grid" : "list", forKey: PagePreferences.shopViewModeKey)
        }
        defer { fixture.preferences.defaults.removePersistentDomain(forName: fixture.suite) }
        let page = akShopPage(fixture.session, fixture.preferences, textScale: scale)
        let window = akJourneyWindow(page, size: CGSize(width: width, height: width == 1100 ? 760 : 900))
        defer { window.close() }
        try await akShopReady(page, 2)
        let cards = try akShopCards(page)
        #expect(cards.count == 2)
        if grid {
            #expect(cards[0].frame.maxX <= cards[1].frame.minX)
        } else {
            #expect(cards[0].frame.maxY <= cards[1].frame.minY)
            #expect(abs(cards[0].frame.minX - cards[1].frame.minX) <= 1)
            if scale > 1 {
                let fields = cards[0].subviews.compactMap { $0 as? NSTextField }
                let title = try #require(fields.first { $0.stringValue == "Fixture Orbit" })
                #expect(title.maximumNumberOfLines == 0 && title.lineBreakMode == .byWordWrapping)
                #expect(cards[0].frame.height >= 78)
                let action = try akShopButton(cards[0], "fst.shop.external.fixture-orbit")
                #expect(action.frame.height >= 44 && action.frame.width >= cards[0].frame.width - 21)
            }
        }
        try akShopBorder(try #require(cards.first), shopLeavingRed)
        try akShopBorder(try #require(cards.last), shopNewGold)
        let pixels = try akShopTints(page, cards)
        #expect(pixels.gold > 10 && pixels.red > 10)
        if scale > 1, !grid {
            let leaving = try #require(cards.first)
            #expect(leaving.accessibilityLabel()?.contains("Leaving Tomorrow") == true)
            #expect(!akShopVisibleText(leaving).contains("Leaving Tomorrow"))
            let clock = try #require(leaving.subviews.compactMap { $0 as? NSImageView }.first {
                !$0.isHidden && $0.image != nil
            })
            #expect(try akShopStatusPixels(clock).red > 100)
        }
        let paths = await fixture.transport.recordedPaths()
        #expect(paths.contains("/api/shop") && paths.contains("/api/songs"))
        #expect(paths.allSatisfy { $0 == "/api/shop" || $0 == "/api/songs" })
    }

    @Test(arguments: [true, false])
    func shopEmptyAndUnavailableRemainDistinctNativeStates(_ empty: Bool) async throws {
        let fixture = try akShopFixture(scenario: empty ? .empty : .unavailable)
        defer { fixture.preferences.defaults.removePersistentDomain(forName: fixture.suite) }
        let page = akShopPage(fixture.session, fixture.preferences)
        let window = akJourneyWindow(page, size: CGSize(width: 402, height: 620))
        defer { window.close() }
        let id = empty ? "fst.shop.empty" : "fst.shop.failed"
        try await akJourneyAwait { qzNativeControl(id, in: page.view) != nil }
        let host = try #require(qzNativeControl(id, in: page.view))
        let state = try #require(qzNativeControl("fst.status", in: host))
        #expect(state.accessibilityLabel() == (empty ? "\(ShopEmptyCopy.emptyTitle). \(ShopEmptyCopy.emptySubtitle)" : "Item Shop unavailable"))
        #expect(qzNativeControl(empty ? "fst.shop.failed" : "fst.shop.empty", in: page.view) == nil)
        #expect(page.primaryList == nil)
        let retry = try #require(qzNativeControl("fst.status.retry", in: state) as? NSButton)
        #expect(retry.isHidden == empty)
        if !empty {
            #expect(retry.isEnabled && retry.accessibilityLabel() == "Retry")
            let nodes = akJourneyAX(state)
            let title = try #require(nodes.firstIndex { $0.role == "AXHeading" && $0.name == "Item Shop unavailable" })
            let action = try #require(nodes.firstIndex { $0.id == "fst.status.retry" && $0.role == "AXButton" })
            #expect(title < action)
        }
        let paths = await fixture.transport.recordedPaths()
        #expect(paths.contains("/api/shop") && !paths.contains("/api/songs"))
        #expect(paths.allSatisfy { $0 == "/api/shop" })
        #expect(try nativeHostedControlPixels(nativeHostedImage(page.view)).bright > 20)
    }

    @Test(arguments: [700, 760, 1100])
    func shopListColumnsFollowNativeWidthWithoutRefetch(_ width: Int) async throws {
        let fixture = try akShopFixture()
        defer { fixture.preferences.defaults.removePersistentDomain(forName: fixture.suite) }
        let page = akShopPage(fixture.session, fixture.preferences)
        let window = akJourneyWindow(page, size: CGSize(width: width, height: width < 1100 ? 1000 : 760))
        defer { window.close() }
        try await akShopReady(page, 2)
        let cards = try akShopCards(page)
        if width >= 760 {
            #expect(abs(cards[0].frame.minY - cards[1].frame.minY) < 1)
            #expect(cards[1].frame.minX > cards[0].frame.maxX)
        } else {
            #expect(cards[1].frame.minY > cards[0].frame.maxY)
            #expect(abs(cards[0].frame.minX - cards[1].frame.minX) < 1)
        }
        #expect(page.view.bounds.width == CGFloat(width))
        let before = await fixture.transport.recordedPaths()
        let layout = try #require(page.pageMenus.page?.layout)
        layout.select(true)
        try await akShopReady(page, 2)
        let grid = try akShopCards(page)
        #expect(grid[0].frame.maxX <= grid[1].frame.minX)
        #expect(abs(grid[0].frame.width - grid[0].frame.height) < 1)
        layout.select(false)
        try await akShopReady(page, 2)
        #expect(await fixture.transport.recordedPaths() == before)
    }

    @Test func shopViewSwitchReadsOneNamedSpinnerThenOnlyGridCards() async throws {
        let fixture = try akShopFixture()
        defer { fixture.preferences.defaults.removePersistentDomain(forName: fixture.suite) }
        let page = akShopPage(fixture.session, fixture.preferences, reduceMotion: { true })
        let window = akJourneyWindow(page, size: CGSize(width: 820, height: 760))
        defer { window.close() }
        try await akShopReady(page, 2)
        let before = await fixture.transport.recordedPaths()
        #expect(akJourneyAX(page.view).contains { $0.id == "fst.shop.song.fixture-pulse" })
        #expect(akShopSpinners(page.view).isEmpty)
        let clock = ContinuousClock()
        let start = clock.now
        try #require(page.pageMenus.page?.layout).select(true)
        page.view.layoutSubtreeIfNeeded()
        page.view.displayIfNeeded()
        let indicator = try #require(akShopSpinners(page.view).first)
        #expect(akShopSpinners(page.view).count == 1)
        #expect(indicator.accessibilityIdentifier() == "fst.shop.loading" && indicator.accessibilityLabel() == "Loading Item Shop")
        #expect(indicator.isAccessibilityElement() && indicator.accessibilityRole() == .progressIndicator)
        #expect(indicator.style == .spinning && indicator.isIndeterminate)
        let busy = akJourneyAX(page.view).filter { $0.role == "AXProgressIndicator" }
        #expect(busy.count == 1 && busy.first?.name == "Loading Item Shop")
        #expect(!akJourneyAX(page.view).contains { $0.id.hasPrefix("fst.shop.song.") || $0.id.hasPrefix("fst.shop.external.") })
        #expect(page.primaryList == nil && page.copyText == nil && page.activeScrollView == nil)
        #expect(page.pageMenus.page?.layout?.isGrid == true)
        #expect(page.toolbarActions.first { $0.identifier.rawValue == "fst.mac.shop.layout" }?.title == "as List")
        try await akShopReady(page, 2)
        #expect(clock.now - start >= ReloadTransition.Timing.standard(reduceMotion: true).minimumSpinner)
        #expect(akShopSpinners(page.view).isEmpty)
        let grid = akJourneyAX(page.view)
        #expect(!grid.contains { $0.id.hasPrefix("fst.shop.song.") || $0.role == "AXProgressIndicator" })
        let card = try #require(grid.first { $0.id == "fst.shop.external.fixture-pulse" && $0.isElement && $0.role == "AXButton" })
        #expect(card.name.contains("Fixture Pulse") && card.name.hasSuffix("Open Official Item Shop"))
        #expect(grid.contains { $0.id == "fst.shop.detail.fixture-pulse" && $0.role == "AXButton" })
        #expect(await fixture.transport.recordedPaths() == before)
    }

    @Test func shopViewSwitchCancelsOnDisappearanceAndLatestSelectionWins() async throws {
        let fixture = try akShopFixture()
        defer { fixture.preferences.defaults.removePersistentDomain(forName: fixture.suite) }
        let page = akShopPage(fixture.session, fixture.preferences, reduceMotion: { true })
        let window = akJourneyWindow(page, size: CGSize(width: 820, height: 760))
        defer { window.close() }
        try await akShopReady(page, 2)
        let before = await fixture.transport.recordedPaths()
        let layout = try #require(page.pageMenus.page?.layout)
        layout.select(true)
        #expect(akShopSpinners(page.view).count == 1)
        layout.select(false)
        #expect(akShopSpinners(page.view).count == 1 && page.primaryList == nil)
        #expect(page.pageMenus.page?.layout?.isGrid == false)
        try await akShopReady(page, 2)
        #expect(akJourneyAX(page.view).contains { $0.id == "fst.shop.song.fixture-pulse" })
        #expect(!akJourneyAX(page.view).contains { $0.id == "fst.shop.detail.fixture-pulse" })
        layout.select(true)
        #expect(akShopSpinners(page.view).count == 1)
        page.viewDidDisappear()
        #expect(page.primaryList == nil && page.copyText == nil)
        #expect(akShopSpinners(page.view).isEmpty)
        page.viewDidAppear()
        #expect(page.primaryList?.selectionCount == 2)
        #expect(akJourneyAX(page.view).contains { $0.id == "fst.shop.external.fixture-pulse" })
        #expect(await fixture.transport.recordedPaths() == before)
    }

    @Test func shopResizeUsesSavedGridWithoutStartingAnotherLoadingGate() async throws {
        let fixture = try akShopFixture { $0.set("grid", forKey: PagePreferences.shopViewModeKey) }
        defer { fixture.preferences.defaults.removePersistentDomain(forName: fixture.suite) }
        let page = akShopPage(fixture.session, fixture.preferences, reduceMotion: { true })
        let window = akJourneyWindow(page, size: CGSize(width: 402, height: 760))
        defer { window.close() }
        try await akShopReady(page, 2)
        let before = await fixture.transport.recordedPaths()
        #expect(page.pageMenus.page?.layout == nil)
        #expect(akJourneyAX(page.view).contains { $0.id == "fst.shop.song.fixture-pulse" })
        page.preferredContentSize = NSSize(width: 820, height: 760)
        window.setContentSize(page.preferredContentSize)
        page.view.frame = CGRect(origin: .zero, size: CGSize(width: 820, height: 760))
        page.view.layoutSubtreeIfNeeded()
        #expect(akShopSpinners(page.view).isEmpty && page.primaryList?.selectionCount == 2)
        #expect(akJourneyAX(page.view).contains { $0.id == "fst.shop.external.fixture-pulse" })
        #expect(page.pageMenus.page?.layout?.isGrid == true)
        page.preferredContentSize = NSSize(width: 402, height: 760)
        window.setContentSize(page.preferredContentSize)
        window.layoutIfNeeded()
        #expect(page.view.bounds.width == 402)
        #expect(page.pageMenus.page?.layout == nil)
        page.view.layoutSubtreeIfNeeded()
        let collection = try akShopCollection(page)
        let second = try #require(collection.collectionViewLayout?.layoutAttributesForItem(at: IndexPath(item: 1, section: 0)))
        #expect(collection.visibleRect.contains(second.frame), "visible \(collection.visibleRect), second \(second.frame)")
        #expect(collection.numberOfItems(inSection: 0) == 2)
        let rows = try akShopCards(page)
        #expect(rows.map { $0.accessibilityIdentifier() } == ["fst.shop.song.fixture-orbit", "fst.shop.song.fixture-pulse"])
        #expect(akShopSpinners(page.view).isEmpty && page.primaryList?.selectionCount == 2)
        #expect(akJourneyAX(page.view).contains { $0.id == "fst.shop.song.fixture-pulse" })
        #expect(fixture.preferences.value(PagePreferences.shopViewMode) == "grid")
        #expect(await fixture.transport.recordedPaths() == before)
    }

    @Test func shopReloadGateRetainsMountedContentAndReportsTheLatestReveal() async throws {
        let gate = AKReloadGate(key: "initial", isLoading: false, spinnerLabel: "Loading board",
                                spinnerIdentifier: "fst.board.loading", retainsFrame: true, reduceMotion: { true })
        let controller = NSViewController()
        controller.view = gate
        let window = akJourneyWindow(controller, size: CGSize(width: 520, height: 440))
        defer { window.close() }
        let row = NSButton(title: "Board row", target: nil, action: nil)
        AKLayout.label(row, "fst.board.row", "Board row", role: .button)
        AKLayout.pin(row, in: gate.contentView)
        var reveals: [FestivalReloadReveal] = []
        gate.onRevealChange = { reveals.append($0) }
        gate.update(key: "superseded", isLoading: true)
        #expect(!gate.showsContent && gate.contentView.superview === gate)
        #expect(!akJourneyAX(gate).contains { $0.id == "fst.board.row" })
        #expect(akShopSpinners(gate).first?.accessibilityLabel() == "Loading board")
        gate.update(key: "latest", isLoading: false)
        try await akJourneyAwait { gate.showsContent }
        #expect(reveals == [FestivalReloadReveal(showsResult: false, generation: 0),
                            FestivalReloadReveal(showsResult: true, generation: 1)])
        #expect(akJourneyAX(gate).contains { $0.id == "fst.board.row" && $0.name == "Board row" })
        #expect(akShopSpinners(gate).isEmpty)
        gate.update(key: "cancelled", isLoading: true)
        #expect(!gate.showsContent && gate.contentView.superview === gate)
        gate.cancel()
        #expect(gate.showsContent && akShopSpinners(gate).isEmpty)
        #expect(akJourneyAX(gate).contains { $0.id == "fst.board.row" })
    }

    @Test func shopSortPopoverPaintsDefaultAndDurationDescendingSelections() throws {
        var choices: [(SongSortMode, Bool)] = []
        var captures: [Int] = []
        for choice in [ShopSortChoice(), ShopSortChoice(mode: .duration, ascending: false)] {
            let controller = AKSongsSortController(mode: choice.mode, ascending: choice.ascending,
                modes: ShopSortChoice.modes, instrumentModes: [], shopAvailable: false,
                identifier: "fst.shop.sort") { choices.append(($0, $1)) }
            let window = akJourneyWindow(controller, size: CGSize(width: 340, height: 470))
            defer { window.close() }
            let modes = akJourneyAX(controller.view).filter { $0.id.hasPrefix("fst.shop.sort.mode.") }
            #expect(modes.map(\.id) == ["title", "artist", "year", "duration"].map { "fst.shop.sort.mode.\($0)" })
            #expect(try akShopButton(controller.view, "fst.shop.sort.mode.\(choice.mode.rawValue)").state == .on)
            #expect(try akShopButton(controller.view, "fst.shop.sort.direction.\(choice.ascending ? "ascending" : "descending")")
                .isAccessibilitySelected())
            let bitmap = try nativeHostedImage(controller.view)
            #expect(nativeHostedControlPixels(bitmap).bright > 20)
            captures.append(nativeHostedSignature(bitmap))
        }
        #expect(captures.count == 2 && captures[0] != captures[1])
        #expect(choices.isEmpty)
    }

    @Test func detailShopLoadsAfterCancelledSongsReadWithoutStalePromotion() async throws {
        let transport = AKShopHeldTransport()
        let origin = try #require(URL(string: "http://127.0.0.1:8181"))
        let client = try FestivalAPI(baseURL: origin, transport: transport)
        let session = FestivalSession(factory: { client })
        let suite = "fst.tests.ak-shop-held.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil, visibleInstruments: [])
        let songs = AKSongsViewController(context: context, preferences: PagePreferenceStore(defaults: defaults))
        let songsWindow = akJourneyWindow(songs, size: CGSize(width: 820, height: 700))
        defer { songsWindow.close() }
        await transport.started()
        songsWindow.close()
        let song = try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture-pulse","title":"Fixture Pulse","artist":"Synthetic Quartet","difficulty":{"guitar":2}}
        """.utf8))
        let page = AKSongDetailPage(song: song, context: context)
        let window = akJourneyWindow(page, size: CGSize(width: 820, height: 700))
        defer { window.close() }
        try await akJourneyAwait {
            session.shopOffersById["fixture-pulse"]?.isNew == true &&
                page.toolbarActions.contains { $0.identifier.rawValue == "fst.song-detail.shop" }
        }
        #expect(await transport.tags.count == 2)
        await transport.release()
        #expect(session.shopOffersById["fixture-pulse"]?.isNew == true)
        #expect(page.toolbarActions.contains { $0.identifier.rawValue == "fst.song-detail.shop" })
        let next = try await session.shop()
        #expect(next.shop.songs.first?.isNew == true)
        #expect(await transport.tags == [nil, nil, "\"fresh\""])
        #expect(session.shopOffersById["fixture-pulse"]?.isNew == true)
        #expect(page.toolbarActions.contains { $0.identifier.rawValue == "fst.song-detail.shop" })
    }
}
#endif
