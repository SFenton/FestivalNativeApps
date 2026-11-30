#if os(iOS)
import Foundation
import Testing
import UIKit
import FestivalCore
import FestivalDesign
@testable import FestivalUI

private actor UKArtworkPrefetchFixtureTransport: HTTPTransport {
    private let data: Data

    init(data: Data) {
        self.data = data
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        HTTPResult(
            status: 200, data: data, headers: ["Content-Type": "image/png"]
        )
    }
}

private actor UKArtworkHoldingFixtureTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> HTTPResult {
        try await Task.sleep(for: .seconds(60))
        return HTTPResult(status: 200, data: Data(), headers: [:])
    }
}

private actor UKArtworkFailingFixtureTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> HTTPResult {
        throw URLError(.badServerResponse)
    }
}

@MainActor
@Suite("UIKit card surface", .serialized)
struct UKCardViewTests {
    @Test("Mounting the first compact Suggestions batch preserves individual heights without demanding offscreen covers")
    func initialSuggestionsBatchDemandsOnlyTheShownCard() async throws {
        let data = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).pngData {
            _ in UIColor.systemBlue.setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let session = try fixtureSession(artwork: UKArtworkPrefetchFixtureTransport(data: data))
        func card(_ id: String) throws -> UKSuggestionCardView {
            let song = try JSONDecoder().decode(Song.self, from: Data("""
                {"songId":"\(id)","title":"Fixture \(id)","artist":"Fixture artist","albumArt":"/__fixture__/art/\(id).png"}
                """.utf8))
            let category = SuggestionCategory(key: id, title: id, description: "Fixture description", type: .unplayed,
                                              instrument: nil, songs: [SuggestionSongItem(song: song)])
            return UKSuggestionCardView(category: category, session: session, defersArtwork: true)
        }
        let top = try card("first")
        let bottom = try card("second")
        let cell = UKSuggestionInitialBatchCell(frame: CGRect(x: 0, y: 0, width: 370, height: 1))
        cell.show([top, bottom])
        let proposed = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: 0, section: 0))
        proposed.size = cell.bounds.size
        let fit = cell.preferredLayoutAttributesFitting(proposed)
        cell.bounds.size = fit.size
        cell.layoutIfNeeded()
        #expect(top.frame.height == UKSelfSizing.fittingHeight(of: top, width: 370))
        #expect(bottom.frame.minY == top.frame.maxY + UKSuggestionInitialBatchCell.spacing)
        #expect(bottom.frame.maxY == fit.size.height)
        top.beginDeferredArtwork()
        let first = "/__fixture__/art/first.png", second = "/__fixture__/art/second.png"
        for _ in 0..<100 {
            if session.cachedArtwork(raw: first, maxPixels: 132) != nil { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(session.cachedArtwork(raw: first, maxPixels: 132) != nil)
        #expect(session.cachedArtwork(raw: second, maxPixels: 132) == nil)
        let single = UKSuggestionCell()
        single.show(bottom)
        cell.prepareForReuse()
        #expect(bottom.superview === single.contentView)
        #expect(top.superview == nil)
    }

    @Test("A covered page blocks speculation but not a visible tile's own artwork load")
    func coveredPageStillLoadsVisibleTile() async throws {
        let data = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).pngData {
            _ in UIColor.systemBlue.setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let transport = UKArtworkPrefetchFixtureTransport(data: data)
        let client = try FestivalAPI(
            baseURL: URL(string: "http://127.0.0.1:8765")!, transport: transport
        )
        let session = FestivalSession(
            factory: { client }, artwork: ArtworkCache(transport: transport)
        )
        FestivalSheetCoverage.shared.begin()
        defer { FestivalSheetCoverage.shared.end() }
        #expect(!UKThumbnailArtworkPolicy.current(visible: true).mayLoad)

        let raw = "/__fixture__/art/visible-covered-tile.png"
        let tile = UKArtworkTileView(size: 44)
        tile.configure(raw: raw, session: session)
        for _ in 0..<100 {
            if session.cachedArtwork(raw: raw, maxPixels: 132) != nil { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(session.cachedArtwork(raw: raw, maxPixels: 132) != nil)
        let shown = descendants(of: tile).compactMap { $0 as? UIImageView }
            .first { !$0.isHidden && $0.image != nil }
        #expect(shown != nil, "Visible artwork did not acquire the speculative policy")
    }

    @Test("A tile configured after prefetch draws immediately without an artwork spinner")
    func prefetchedTileShowsItsCachedImageWithoutSpinning() async throws {
        let data = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).pngData {
            _ in UIColor.systemPurple.setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let transport = UKArtworkPrefetchFixtureTransport(data: data)
        let client = try FestivalAPI(
            baseURL: URL(string: "http://127.0.0.1:8765")!, transport: transport
        )
        let session = FestivalSession(
            factory: { client }, artwork: ArtworkCache(transport: transport)
        )
        let raw = "/__fixture__/art/prefetched-tile.png"
        let policy = ArtworkPlaybackPolicy(
            activeScene: true, visiblePage: true, reduceMotion: false,
            disableAnimation: false, reduceTransparency: false, saveData: false,
            lowPower: false, artCount: 1
        )
        #expect(session.prefetchArtwork(
            raw: raw, maxPixels: 132, policy: policy, owner: UUID()
        ) != nil)
        for _ in 0..<100 {
            if session.cachedArtwork(raw: raw, maxPixels: 132) != nil { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(session.cachedArtwork(raw: raw, maxPixels: 132) != nil)

        #if DEBUG
        UIKitLayoutCostProbe.beginTesting()
        defer { UIKitLayoutCostProbe.endTesting() }
        #endif
        let tile = UKArtworkTileView(size: 44)
        tile.configure(raw: raw, session: session)
        let arcs = descendants(of: tile).compactMap { $0 as? UKArcView }
        #expect(arcs.count == 1)
        let arc = try #require(arcs.first)
        let shown = descendants(of: tile).compactMap { $0 as? UIImageView }
            .first { !$0.isHidden && $0.image != nil }
        #expect(shown != nil)
        #expect(arc.isHidden)
        #expect(descendants(of: tile).allSatisfy { !($0 is UIActivityIndicatorView) })
        #if DEBUG
        #expect(UIKitLayoutCostProbe.summary.contains("artwork_spinner_starts=0"))
        #endif
        expectDecorative(tile)
    }

    @Test("A loading tile builds one small shared arc and no system activity indicator")
    func loadingTileUsesOneDecorativeSharedArc() throws {
        let transport = UKArtworkHoldingFixtureTransport()
        let session = try fixtureSession(artwork: transport)
        let tile = UKArtworkTileView(size: 44)
        tile.configure(raw: "/__fixture__/art/held-loading.png", session: session)

        let arcs = descendants(of: tile).compactMap { $0 as? UKArcView }
        #expect(arcs.count == 1)
        let arc = try #require(arcs.first)
        #expect(!arc.isHidden)
        #expect(arc.bounds.width == FestivalArcMetrics.small.diameter)
        #expect(arc.bounds.height == FestivalArcMetrics.small.diameter)
        tile.bounds.size = CGSize(width: 72, height: 54)
        tile.setNeedsLayout()
        tile.layoutIfNeeded()
        #expect(arc.center == CGPoint(x: tile.bounds.midX, y: tile.bounds.midY))
        #expect(arc.bounds.size == CGSize(width: FestivalArcMetrics.small.diameter, height: FestivalArcMetrics.small.diameter))
        #expect(descendants(of: tile).allSatisfy { !($0 is UIActivityIndicatorView) })
        expectDecorative(tile)
    }

    @Test("Showing a loading tile twice changes no hierarchy or animation")
    func repeatedLoadingStateKeepsOneArcAndAnimation() throws {
        let transport = UKArtworkHoldingFixtureTransport()
        let session = try fixtureSession(artwork: transport)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 120, height: 120))
        let tile = UKArtworkTileView(size: 44)
        let raw = "/__fixture__/art/held-reuse.png"
        window.addSubview(tile)
        window.isHidden = false
        #if DEBUG
        UIKitLayoutCostProbe.beginTesting()
        defer { UIKitLayoutCostProbe.endTesting() }
        #endif
        tile.configure(raw: raw, session: session)
        window.layoutIfNeeded()
        let before = hierarchyState(of: tile)
        tile.configure(raw: raw, session: session)
        let after = hierarchyState(of: tile)
        #expect(after == before)
        #expect(tile.subviews.count == 3)
        #if DEBUG
        #expect(UIKitLayoutCostProbe.summary.contains("artwork_spinner_starts=2"))
        #endif
        let arc = try #require(descendants(of: tile).compactMap { $0 as? UKArcView }.first)
        #expect((arc.layer.sublayers ?? []).compactMap { $0.animation(forKey: "spin") }.count
            == (DebugAnimationOverride.stillBackground ? 0 : 1))
        tile.removeFromSuperview()
        #expect(spinAnimation(in: arc) == nil)
        let detached = hierarchyState(of: tile)
        #expect(detached.views == after.views && detached.sublayers == after.sublayers)
        window.addSubview(tile)
        let reattached = hierarchyState(of: tile)
        #expect(reattached.views == after.views && reattached.sublayers == after.sublayers)
        #expect((spinAnimation(in: arc) != nil) == !DebugAnimationOverride.stillBackground)
        window.isHidden = true
    }

    @Test("Tiles created at different times keep the shared wall-clock phase")
    func staggeredLoadingTilesUseTheSameArcPhase() async throws {
        let transport = UKArtworkHoldingFixtureTransport()
        let session = try fixtureSession(artwork: transport)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 160, height: 160))
        let first = UKArtworkTileView(size: 44)
        first.configure(raw: "/__fixture__/art/held-first.png", session: session)
        window.addSubview(first)
        try await Task.sleep(for: .milliseconds(170))
        let second = UKArtworkTileView(size: 44)
        second.configure(raw: "/__fixture__/art/held-second.png", session: session)
        window.addSubview(second)
        defer { window.isHidden = true }

        let arcs = try [first, second].map { tile in
            try #require(descendants(of: tile).compactMap { $0 as? UKArcView }.first)
        }
        let expected = FestivalArcMetrics.angle(at: Date.timeIntervalSinceReferenceDate)
        if DebugAnimationOverride.stillBackground {
            #expect(arcs.allSatisfy { spinAnimation(in: $0) == nil })
            return
        }
        let mediaTime = CACurrentMediaTime()
        for arc in arcs {
            let animation = try #require(spinAnimation(in: arc) as? CABasicAnimation)
            let layer = try #require(arc.layer.sublayers?.first {
                $0.animation(forKey: "spin") != nil
            })
            let elapsed = layer.convertTime(mediaTime, from: nil) - animation.beginTime
            let phase = elapsed.truncatingRemainder(dividingBy: animation.duration)
                / animation.duration * 360
            #expect(animation.beginTime > 0)
            #expect(abs((phase - expected).remainder(dividingBy: 360)) < 6)
        }
    }

    @Test("A tile arc pauses for an inactive scene and restarts in phase")
    func loadingTileArcRefreshesAcrossSceneActivity() throws {
        let transport = UKArtworkHoldingFixtureTransport()
        let session = try fixtureSession(artwork: transport)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 120, height: 120))
        let tile = UKArtworkTileView(size: 44)
        tile.configure(raw: "/__fixture__/art/held-scene.png", session: session)
        window.addSubview(tile)
        let arc = try #require(descendants(of: tile).compactMap { $0 as? UKArcView }.first)
        defer { window.isHidden = true }

        arc.refreshAnimation(sceneActive: false)
        #expect(spinAnimation(in: arc) == nil)
        arc.refreshAnimation(sceneActive: true)
        let resumed = spinAnimation(in: arc) as? CABasicAnimation
        #expect((resumed != nil) == !DebugAnimationOverride.stillBackground)
        if let resumed {
            let layer = try #require(arc.layer.sublayers?.first {
                $0.animation(forKey: "spin") != nil
            })
            let expected = FestivalArcMetrics.angle(at: Date.timeIntervalSinceReferenceDate)
            let elapsed = layer.convertTime(CACurrentMediaTime(), from: nil) - resumed.beginTime
            let phase = elapsed.truncatingRemainder(dividingBy: resumed.duration)
                / resumed.duration * 360
            #expect(abs((phase - expected).remainder(dividingBy: 360)) < 6)
        }
    }

    @Test("Songs' held-cover row paints the small arc in a hosted snapshot")
    func songsRowHostedSnapshotPaintsLoadingArc() throws {
        let transport = UKArtworkHoldingFixtureTransport()
        let session = try fixtureSession(artwork: transport)
        let song = try JSONDecoder().decode(Song.self, from: Data("""
            {
              "songId": "fixture-loading-song",
              "title": "Fixture Loading Song",
              "artist": "Fixture Artist",
              "year": 2026,
              "durationSeconds": 180,
              "albumArt": "/__fixture__/art/held-row.png"
            }
            """.utf8))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 180))
        let row = UKSongRowView()
        row.configure(
            UKSongRowInput(song: song, instrument: nil, session: session),
            width: 366, traits: .init(userInterfaceStyle: .dark),
            guideExample: .instrumentIcons([])
        )
        let height = row.height(forWidth: 366)
        row.frame = CGRect(x: 0, y: 0, width: 366, height: height)
        window.addSubview(row)
        row.layoutIfNeeded()
        defer { window.isHidden = true }

        let tile = try #require(descendants(of: row).compactMap {
            $0 as? UKArtworkTileView
        }.first)
        let arc = try #require(descendants(of: tile).compactMap { $0 as? UKArcView }.first)
        #expect(!arc.isHidden)
        #expect(abs(arc.center.x - tile.bounds.midX) < 1)
        #expect(abs(arc.center.y - tile.bounds.midY) < 1)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(bounds: row.bounds, format: format).image { context in
            row.layer.render(in: context.cgContext)
        }
        let bright = brightPixels(in: image, inside: tile.convert(tile.bounds, to: row))
        #expect(bright > 20, "The Songs held-cover snapshot did not paint the white arc")
    }

    @Test("A tile stays decorative through no-art, loading and failure states")
    func everyArtworkTileStateIsDecorative() async throws {
        let unavailable = try fixtureSession(artwork: UKArtworkFailingFixtureTransport())
        let noArt = UKArtworkTileView(size: 44)
        noArt.configure(raw: nil, session: unavailable)
        expectDecorative(noArt)
        #expect(descendants(of: noArt).compactMap { $0 as? UKArcView }.first?.isHidden == true)

        let held = try fixtureSession(artwork: UKArtworkHoldingFixtureTransport())
        let loading = UKArtworkTileView(size: 44)
        loading.configure(raw: "/__fixture__/art/held-accessibility.png", session: held)
        expectDecorative(loading)

        let failed = UKArtworkTileView(size: 44)
        failed.configure(raw: "/__fixture__/art/failed-accessibility.png", session: unavailable)
        for _ in 0..<100 {
            let arc = descendants(of: failed).compactMap { $0 as? UKArcView }.first
            if arc?.isHidden == true { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(descendants(of: failed).compactMap { $0 as? UKArcView }.first?.isHidden == true)
        #expect(descendants(of: failed).compactMap { $0 as? UIImageView }.contains {
            !$0.isHidden && $0.image != nil
        })
        expectDecorative(failed)
    }

    @Test("The shipping card is tint, content and rim without an effect view")
    func shippingStructureHasNoEffectView() {
        let card = UKCardView()
        #expect(card.subviews.count == 3)
        #expect(card.subviews.contains(card.contentView))
        #expect(card.subviews.contains { $0 is UKRimView })
        #expect(descendants(of: card).allSatisfy { !($0 is UIVisualEffectView) })
        #expect(layerCount(card.layer, includeMask: true) == 5)
    }

    @Test("The normal and system Increase Contrast surfaces keep the approved tint and rim")
    func translucentStatesKeepTintAndRim() {
        let normal = UKCardView()
        normal.applySurface(increasedContrast: true)
        expectSurface(normal, tint: UKCardView.tint(increasedContrast: true),
                      rimTop: UKCardView.rimColor, rimBottom: UKCardView.rimColor)

        let card = UKCardView(segment: FestivalGroupSegment(isFirst: false, isLast: false))
        expectSurface(card, tint: UKCardView.tint(increasedContrast: false),
                      rimTop: UKCardView.rimColor, rimBottom: UKCardView.rimColor)
    }

    @Test("The in-app accessibility fallbacks keep the opaque card and border")
    func appAccessibilityFallbackIsOpaque() {
        let keys = ["fst.accessibility.lessTransparency", "fst.accessibility.moreContrast"]
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        defer {
            for (index, key) in keys.enumerated() {
                if let value = saved[index] { UserDefaults.standard.set(value, forKey: key) }
                else { UserDefaults.standard.removeObject(forKey: key) }
            }
            NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
        }

        for key in keys {
            keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
            UserDefaults.standard.set(true, forKey: key)
            NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
            expectSurface(UKCardView(), tint: BrandUIColors.cardBackground,
                          rimTop: BrandUIColors.borderSubtle, rimBottom: BrandUIColors.borderSubtle)
        }
    }

    @Test("Primary and secondary text clear WCAG AA over the brightest dimmed artwork")
    func textClearsContrastWorstCase() throws {
        let surfaces = [
            (UKCardView.tint(increasedContrast: false), BackdropPresentation.dimming(
                appMoreContrast: false, systemIncreased: false
            )),
            (UKCardView.tint(increasedContrast: true), BackdropPresentation.dimming(
                appMoreContrast: false, systemIncreased: true
            )),
            (BrandUIColors.surfaceFrosted, BackdropPresentation.dimming(
                appMoreContrast: false, systemIncreased: false
            )),
            (BrandUIColors.surfaceFrosted, BackdropPresentation.dimming(
                appMoreContrast: false, systemIncreased: true
            )),
        ]
        for (tint, dimming) in surfaces {
            let artwork = try #require(composite(tint, over: (1 - dimming, 1 - dimming, 1 - dimming)))
            for text in [BrandUIColors.textPrimary, BrandUIColors.textSecondary] {
                let foreground = try #require(rgb(text))
                #expect(contrast(foreground, artwork) >= 4.5)
                #expect(contrast(foreground, artwork) >= 3, "The large-text threshold also clears")
            }
        }
    }

    private func expectSurface(
        _ card: UKCardView, tint: UIColor, rimTop: UIColor, rimBottom: UIColor
    ) {
        let fill = card.subviews.first { $0 !== card.contentView && !($0 is UKRimView) }
        let rim = card.subviews.compactMap { $0 as? UKRimView }.first
        expectEqual(fill?.backgroundColor, tint)
        // One bordered layer in one colour: no gradient and no mask (owner, 2026-11-27).
        #expect(rimTop == rimBottom)
        #expect(rim?.layer.sublayers?.count == 1)
        #expect(rim?.layer.sublayers?.allSatisfy { !($0 is CAGradientLayer) && $0.mask == nil } == true)
        let border = rim?.layer.sublayers?.first?.borderColor.map { UIColor(cgColor: $0) }
        expectEqual(border, rimTop)
    }

    private func expectEqual(_ actual: UIColor?, _ expected: UIColor) {
        guard let actual else {
            #expect(actual != nil)
            return
        }
        var actualRed: CGFloat = 0, actualGreen: CGFloat = 0, actualBlue: CGFloat = 0, actualAlpha: CGFloat = 0
        var expectedRed: CGFloat = 0, expectedGreen: CGFloat = 0, expectedBlue: CGFloat = 0, expectedAlpha: CGFloat = 0
        actual.getRed(&actualRed, green: &actualGreen, blue: &actualBlue, alpha: &actualAlpha)
        expected.getRed(&expectedRed, green: &expectedGreen, blue: &expectedBlue, alpha: &expectedAlpha)
        for (left, right) in zip(
            [actualRed, actualGreen, actualBlue, actualAlpha],
            [expectedRed, expectedGreen, expectedBlue, expectedAlpha]
        ) {
            #expect(abs(left - right) < 0.002)
        }
    }

    private func descendants(of view: UIView) -> [UIView] {
        view.subviews + view.subviews.flatMap(descendants(of:))
    }

    private func layerCount(_ layer: CALayer, includeMask: Bool) -> Int {
        var count = 1
        count += (layer.sublayers ?? []).reduce(0) { $0 + layerCount($1, includeMask: includeMask) }
        if includeMask, let mask = layer.mask { count += layerCount(mask, includeMask: includeMask) }
        return count
    }

    private func composite(_ foreground: UIColor, over background: (Double, Double, Double)) -> (Double, Double, Double)? {
        guard let color = rgb(foreground) else { return nil }
        var alpha: CGFloat = 1
        foreground.getRed(nil, green: nil, blue: nil, alpha: &alpha)
        return (
            color.0 * Double(alpha) + background.0 * Double(1 - alpha),
            color.1 * Double(alpha) + background.1 * Double(1 - alpha),
            color.2 * Double(alpha) + background.2 * Double(1 - alpha)
        )
    }

    private func rgb(_ color: UIColor) -> (Double, Double, Double)? {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return nil }
        return (red, green, blue)
    }

    private func contrast(_ first: (Double, Double, Double), _ second: (Double, Double, Double)) -> Double {
        func luminance(_ color: (Double, Double, Double)) -> Double {
            func channel(_ value: Double) -> Double {
                value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel(color.0) + 0.7152 * channel(color.1) + 0.0722 * channel(color.2)
        }
        let firstLight = luminance(first), secondLight = luminance(second)
        return (max(firstLight, secondLight) + 0.05) / (min(firstLight, secondLight) + 0.05)
    }

    private func fixtureSession(artwork: any HTTPTransport) throws -> FestivalSession {
        let client = try FestivalAPI(
            baseURL: URL(string: "http://127.0.0.1:8765")!, transport: artwork
        )
        return FestivalSession(factory: { client }, artwork: ArtworkCache(transport: artwork))
    }

    private func expectDecorative(_ tile: UKArtworkTileView) {
        #expect(!tile.isAccessibilityElement)
        #expect(tile.accessibilityElementsHidden)
    }

    private struct HierarchyState: Equatable {
        let views: Int
        let sublayers: Int
        let animations: Int
    }

    private func hierarchyState(of view: UIView) -> HierarchyState {
        let views = [view] + descendants(of: view)
        let layers = views.map(\.layer).flatMap(descendantLayers)
        return HierarchyState(
            views: views.count,
            sublayers: layers.count - 1,
            animations: layers.reduce(0) { $0 + ($1.animationKeys()?.count ?? 0) }
        )
    }

    private func descendantLayers(of layer: CALayer) -> [CALayer] {
        [layer] + (layer.sublayers ?? []).flatMap(descendantLayers)
    }

    private func spinAnimation(in arc: UKArcView) -> CAAnimation? {
        arc.layer.sublayers?.compactMap { $0.animation(forKey: "spin") }.first
    }

    private func brightPixels(in image: UIImage, inside rect: CGRect) -> Int {
        guard let source = image.cgImage,
              let data = source.dataProvider?.data
        else { return 0 }
        let bytes = CFDataGetBytePtr(data)
        let length = CFDataGetLength(data)
        let bytesPerPixel = 4
        let rowBytes = source.bytesPerRow
        let xRange = max(0, Int(rect.minX))..<min(source.width, Int(rect.maxX.rounded(.up)))
        let yRange = max(0, Int(rect.minY))..<min(source.height, Int(rect.maxY.rounded(.up)))
        var bright = 0
        for y in yRange {
            for x in xRange {
                let offset = y * rowBytes + x * bytesPerPixel
                guard offset + 3 < length, let bytes else { continue }
                if bytes[offset] > 200, bytes[offset + 1] > 200, bytes[offset + 2] > 200 {
                    bright += 1
                }
            }
        }
        return bright
    }
}
#endif
