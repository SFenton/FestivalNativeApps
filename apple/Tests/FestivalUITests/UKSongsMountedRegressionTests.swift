#if os(iOS)
import CoreGraphics
import Foundation
import Testing
import UIKit
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Mounted Songs regressions

/// Walk mounted UIKit stops in container order. A non-container can return
/// `NSNotFound` rather than zero when accessibility services are active.
/// - Parameter root: The mounted subtree to inspect.
/// - Returns: Reachable view-backed stops, excluding hidden and duplicate branches.
@MainActor
func ukMountedAccessibilityStops(from root: UIView) -> [UIView] {
    var seen = Set<ObjectIdentifier>()
    func visit(_ view: UIView) -> [UIView] {
        guard seen.insert(ObjectIdentifier(view)).inserted, !view.isHidden,
              view.alpha > 0, !view.accessibilityElementsHidden else { return [] }
        var parent = view.superview
        while let ancestor = parent {
            guard !ancestor.isHidden, !ancestor.accessibilityElementsHidden else { return [] }
            parent = ancestor.superview
        }
        if view.isAccessibilityElement { return [view] }
        if let elements = view.accessibilityElements {
            return elements.compactMap { $0 as? UIView }.flatMap { visit($0) }
        }
        let count = view.accessibilityElementCount()
        if count > 0, count != NSNotFound {
            let elements = (0..<count).compactMap { view.accessibilityElement(at: $0) as? UIView }
            if !elements.isEmpty { return elements.flatMap { visit($0) } }
        }
        return view.subviews.flatMap { visit($0) }
    }
    return visit(root)
}

@MainActor
@Suite("UIKit mounted Songs regressions", .serialized)
struct UKSongsMountedRegressionTests {
    @Test func nonContainerSentinelFallsThroughToAccessibleSubviews() {
        final class NonContainer: UIView {
            override func accessibilityElementCount() -> Int { NSNotFound }
            override func accessibilityElement(at index: Int) -> Any? {
                preconditionFailure("A non-container has no indexed elements")
            }
        }
        let container = NonContainer()
        let row = UIView()
        row.isAccessibilityElement = true
        container.addSubview(row)
        #expect(ukMountedAccessibilityStops(from: container) == [row])
    }

    struct CutCase: CustomTestStringConvertible, Sendable {
        let name: String
        let largest: Bool
        let hardEdge: Bool

        var testDescription: String { name }
        static let standard = Self(name: "default", largest: false, hardEdge: false)
        static let ax5 = Self(name: "AX5 hard edge", largest: true, hardEdge: true)
    }

    /// T1860: a mounted list's wholly covered row is not an AX stop; a partially covered
    /// row and the current heading remain reachable, in that order, at default and AX5.
    @Test(arguments: [CutCase.standard, .ax5])
    func mountedRowsUnderTheSectionBarFollowAccessibilityTraversal(_ testCase: CutCase) async throws {
        let category: UIContentSizeCategory = testCase.largest ? .accessibilityExtraExtraExtraLarge : .large
        let host = try mount(payload: catalogue(), category: category, hardEdge: testCase.hardEdge)
        defer { host.close() }
        let songs = host.songs
        let collection = songs.collectionView
        try await settle(host) {
            collection.numberOfSections >= 2 && collection.numberOfItems(inSection: 0) >= 4
                && collection.supplementaryView(
                    forElementKind: UKSongsSectionHeaderView.kind, at: IndexPath(item: 0, section: 0)
                ) != nil
        }
        collection.updateTraitsIfNeeded()
        songs.refreshScrollChromePolicy()
        #expect(collection.traitCollection.preferredContentSizeCategory == category)
        #expect(songs.scrollChromeUsesHardEdge == testCase.hardEdge)
        let rows = try (0..<4).map { index in
            try #require(collection.layoutAttributesForItem(at: IndexPath(item: index, section: 0))).frame
        }
        let header = try #require(collection.layoutAttributesForSupplementaryElement(
            ofKind: UKSongsSectionHeaderView.kind, at: IndexPath(item: 0, section: 0)
        ))
        let headerHeight = header.frame.height
        let pinInset = max(0, collection.adjustedContentInset.top)
        let gap = rows[3].minY - rows[2].maxY
        #expect(gap >= 0)
        #expect(headerHeight > gap + 2, "\(testCase.name): no room for the preceding row in the cut")
        let targetOffset = rows[3].minY - pinInset - headerHeight + min(8, (headerHeight - gap) / 2)
        collection.setContentOffset(CGPoint(x: 0, y: targetOffset), animated: false)
        collection.layoutIfNeeded()
        songs.scrollViewDidScroll(collection)
        try await settle(host) {
            collection.visibleCells.contains { $0 is UKSongRowCell && $0.accessibilityElementsHidden }
                && collection.supplementaryView(
                    forElementKind: UKSongsSectionHeaderView.kind, at: IndexPath(item: 0, section: 0)
                )?.accessibilityIdentifier == "fst.songs.section-bar"
        }

        let pinned = try #require(collection.supplementaryView(
            forElementKind: UKSongsSectionHeaderView.kind, at: IndexPath(item: 0, section: 0)
        ) as? UKSongsSectionHeaderView)
        let edge = try #require(songs.sectionFadeEdge)
        let visibleTop = songs.sectionFadeVisibleTop
        let covered = try #require(collection.cellForItem(at: IndexPath(item: 2, section: 0)) as? UKSongRowCell)
        let partial = try #require(collection.cellForItem(at: IndexPath(item: 3, section: 0)) as? UKSongRowCell)
        let following = try #require(collection.cellForItem(at: IndexPath(item: 0, section: 1)) as? UKSongRowCell)
        #expect(covered.frame.maxY > visibleTop && covered.frame.maxY <= edge + 0.5)
        #expect(partial.frame.minY < edge && partial.frame.maxY > edge + 0.5)
        #expect(covered.accessibilityElementsHidden)
        #expect(!partial.accessibilityElementsHidden)
        #expect(covered.contentView.layer.mask is CAGradientLayer)
        #expect(partial.contentView.layer.mask is CAGradientLayer)
        #expect(!pinned.accessibilityElementsHidden && pinned.isAccessibilityElement)
        #expect(pinned.accessibilityTraits.contains(.header) && pinned.accessibilityLabel == "A")
        #expect(pinned.layer.mask == nil)

        let traversal = ukMountedAccessibilityStops(from: songs.view)
        let coveredID = "fst.songs.row.a-2"
        let partialID = "fst.songs.row.a-3"
        let followingID = "fst.songs.row.b-0"
        #expect(!traversal.contains { $0.accessibilityIdentifier == coveredID })
        #expect(!traversal.contains { $0.accessibilityIdentifier?.hasPrefix("fst.songs.row.a-2.") == true })
        #expect(proxy(coveredID, in: covered) != nil, "the native proxy still exists in the mounted cell")
        let barIndex = try #require(traversal.firstIndex { $0 === pinned })
        let partialIndex = try #require(traversal.firstIndex { $0.accessibilityIdentifier == partialID })
        let followingIndex = try #require(traversal.firstIndex { $0.accessibilityIdentifier == followingID })
        let nextHeading = try #require(traversal.firstIndex {
            $0.accessibilityTraits.contains(.header) && $0.accessibilityLabel == "B"
        })
        let stops = try #require(collection.accessibilityElements as? [UIView])
        #expect(stops.first === pinned && !stops.contains(covered))
        #expect(barIndex < partialIndex && partialIndex < nextHeading && nextHeading < followingIndex)
        var currentHeading: String?
        for element in traversal {
            if element.accessibilityTraits.contains(.header) {
                currentHeading = element.accessibilityLabel
            } else if let id = element.accessibilityIdentifier, id.hasPrefix("fst.songs.row.") {
                let section = id.dropFirst("fst.songs.row.".count).prefix(1).uppercased()
                #expect(currentHeading == section, "\(id) follows \(currentHeading ?? "no heading")")
            }
        }
        let barFrame = pinned.convert(pinned.bounds, to: host.window)
        let partialFrame = traversal[partialIndex].convert(traversal[partialIndex].bounds, to: host.window)
        let followingFrame = traversal[followingIndex].convert(traversal[followingIndex].bounds, to: host.window)
        #expect(traversal[barIndex].accessibilityTraits.contains(.header))
        #expect(barFrame.midY < partialFrame.midY, "Heading \(barFrame), visible score \(partialFrame)")
        #expect(partialFrame.midY < followingFrame.midY, "Score \(partialFrame), next \(followingFrame)")
        #expect(partialFrame.maxY > barFrame.maxY)
        #expect(traversal.filter { $0.accessibilityIdentifier == "fst.songs.section-bar" }.count == 1)
        let proxy = try #require(self.proxy(partialID, in: partial))
        #expect(proxy.accessibilityTraits.contains(.button))
        #expect(proxy.accessibilityLabel?.contains("A 3") == true)
        #expect(proxy.accessibilityLabel?.contains("Fixture Artist") == true)
        #expect(proxy.bounds.width >= 44 && proxy.bounds.height >= 44)
        #expect(self.proxy(followingID, in: following)?.accessibilityTraits.contains(.button) == true)
        #expect(songs.sectionFadeDepth == (testCase.hardEdge ? 0 : PinnedHeaderEdgeFade.height))

        if testCase.hardEdge {
            let mask = try #require(partial.contentView.layer.mask as? CAGradientLayer)
            let locations = try #require(mask.locations)
            #expect(locations.count == 4)
            #expect(locations.first?.doubleValue == 0 && locations.last?.doubleValue == 1)
            if locations.count == 4 {
                #expect(locations[1] == locations[2] && locations[1].doubleValue > 0 && locations[1].doubleValue < 1)
            }
        }
        let lastPath = IndexPath(item: 3, section: 2)
        try #require(collection.numberOfSections > lastPath.section)
        try #require(collection.numberOfItems(inSection: lastPath.section) > lastPath.item)
        collection.scrollToItem(at: lastPath, at: .bottom, animated: false)
        try await settle(host) {
            if !collection.indexPathsForVisibleItems.contains(lastPath) {
                collection.scrollToItem(at: lastPath, at: .bottom, animated: false)
                return false
            }
            return ukMountedAccessibilityStops(from: songs.view).contains { $0.accessibilityIdentifier == "fst.songs.row.c-3" }
        }
        let end = ukMountedAccessibilityStops(from: songs.view)
        let lastHeading = try #require(end.firstIndex { $0.accessibilityTraits.contains(.header) && $0.accessibilityLabel == "C" })
        let lastRow = try #require(end.firstIndex { $0.accessibilityIdentifier == "fst.songs.row.c-3" })
        #expect(lastHeading < lastRow)
        collection.setContentOffset(CGPoint(x: 0, y: -collection.adjustedContentInset.top), animated: false)
        collection.layoutIfNeeded()
        songs.scrollViewDidScroll(collection)
        try await settle(host) {
            collection.cellForItem(at: IndexPath(item: 2, section: 0))?.accessibilityElementsHidden == false
        }
        #expect(ukMountedAccessibilityStops(from: songs.view).contains { $0.accessibilityIdentifier == coveredID })
        let restored = try #require(collection.cellForItem(at: IndexPath(item: 2, section: 0)) as? UKSongRowCell)
        #expect(restored.contentView.layer.mask == nil)
    }

    /// T1806: the mounted native Title and Artist index paints distinct real glyphs, including
    /// the shared "#" bucket, at standard size and AX5.
    @Test func titleAndArtistIndexPaintRealMountedGlyphs() async throws {
        let titleSongs: [(String, String, String, Int?)] = [
            ("number", "24K Magic", "Fixture Artist", nil),
            ("a", "A Song", "Fixture Artist", nil),
            ("f", "F Song", "Fixture Artist", nil),
            ("p", "P Song", "Fixture Artist", nil),
        ]
        let artistSongs: [(String, String, String, Int?)] = [
            ("f", "First Song", "Fixture Artist", nil),
            ("s", "Second Song", "Second Artist", nil),
        ]
        for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
            let title = try mount(payload: catalogue(titleSongs), category: category, mode: .title)
            defer { title.close() }
            try await settle(title) { title.songs.showsIndex && title.songs.indexView.bounds.height > 0 }
            #expect(title.songs.indexSections.map(\.label) == ["#", "A", "F", "P"])
            #expect(!title.songs.indexView.isHidden)
            let titleLabels = drawnLabels(in: title.songs.indexView)
            #expect(titleLabels.first == "#")
            if category == .large { #expect(titleLabels == ["#", "A", "F", "P"]) }
            let titlePaint = try paintIndex(title.songs.indexView, labels: titleLabels)
            #expect(titlePaint.bands.allSatisfy { $0 > 4 })
            #expect(titlePaint.placeholder == 0)
            title.close()

            let artist = try mount(payload: catalogue(artistSongs), category: category, mode: .artist)
            defer { artist.close() }
            try await settle(artist) { artist.songs.showsIndex && artist.songs.indexView.bounds.height > 0 }
            #expect(artist.songs.indexSections.map(\.label) == ["F", "S"])
            #expect(!artist.songs.indexView.isHidden)
            let artistLabels = drawnLabels(in: artist.songs.indexView)
            #expect(artistLabels.first == "F")
            if category == .large { #expect(artistLabels == ["F", "S"]) }
            let artistPaint = try paintIndex(artist.songs.indexView, labels: artistLabels)
            #expect(artistPaint.bands.allSatisfy { $0 > 0 })
            #expect(artistPaint.placeholder == 0)
            #expect(titlePaint.pixels != artistPaint.pixels)
        }
    }

    /// T1807: numeric Year labels and a missing-year "#" paint real pixels in the native
    /// index. Songs' current Year sort itself uses Quick Links rather than showing that rail.
    @Test func yearIndexPaintsNumericLabelsAndMissingYearMarker() async throws {
        let data = try catalogue([
            ("unknown", "Unknown Song", "Fixture Artist", nil),
            ("2019", "Old Song", "Fixture Artist", 2019),
            ("2024", "Middle Song", "Fixture Artist", 2024),
            ("2026", "New Song", "Fixture Artist", 2026),
        ])
        for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
            let host = try mount(payload: data, category: category, mode: .year)
            defer { host.close() }
            try await settle(host) { host.songs.groups?.count == 3 }
            #expect(!host.songs.showsIndex && host.songs.indexView.isHidden)
            #expect(host.songs.groups?.map(\.label) == ["Unknown Year", "2010s", "2020s"])
            let index = host.songs.indexView
            index.isHidden = false
            let labels = ["#", "2019", "2024", "2026"]
            let sections = labels.enumerated().map { SongSection(id: $0.offset, label: $0.element, songs: []) }
            _ = index.configure(sections: sections, availableHeight: 200)
            index.frame = CGRect(x: 0, y: 0, width: category == .large ? 60 : 80, height: 140)
            index.setNeedsLayout()
            index.layoutIfNeeded()
            let rendered = drawnLabels(in: index)
            #expect(rendered.first == "#")
            if category == .large { #expect(rendered == labels) }
            let paint = try paintIndex(index, labels: rendered)
            #expect(paint.bands.allSatisfy { $0 > 4 })
            #expect(paint.placeholder == 0)
            if category != .large {
                // AX5 condenses a multi-entry rail; render each numeric label as a single
                // native entry as well, without claiming the page's Year sort shows a rail.
                for label in labels.dropFirst() {
                    _ = index.configure(
                        sections: [SongSection(id: 0, label: label, songs: [])], availableHeight: 200
                    )
                    index.setNeedsLayout()
                    index.layoutIfNeeded()
                    #expect(drawnLabels(in: index) == [label])
                    let numeric = try paintIndex(index, labels: [label])
                    #expect(numeric.bands.allSatisfy { $0 > 4 })
                    #expect(numeric.placeholder == 0)
                }
            }
        }
    }

    // MARK: - Fixture and traversal

    private struct Host {
        let window: UIWindow
        let owner: UIViewController
        let songs: UKSongsViewController

        /// Releases the controller, its native observations and the test window.
        func close() {
            songs.cancelTasks()
            songs.cancelDeferredPublication()
            songs.isVisible = false
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    /// Mounts real Songs, with no service or artwork requests and a retained native window.
    private func mount(
        payload: CatalogPayload, category: UIContentSizeCategory, mode: SongSortMode = .title,
        hardEdge: Bool = false
    ) throws -> Host {
        let selection = try #require(UserDefaults(suiteName: "fst.uk-songs-mounted.\(UUID().uuidString)"))
        let session = FestivalSession(
            factory: { throw FestivalAPIError.invalidResource }, selectionStorage: selection
        )
        let songs = UKSongsViewController(context: UKContext(session: session))
        songs.settings = SongsSettings()
        songs.settings.hideShop = true
        songs.settings.sortMode = mode
        let owner = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 1060))
        window.overrideUserInterfaceStyle = .dark
        window.traitOverrides.accessibilityContrast = hardEdge ? .high : .normal
        window.rootViewController = owner
        owner.view.traitOverrides.preferredContentSizeCategory = category
        owner.addChild(songs)
        songs.view.frame = owner.view.bounds
        owner.view.addSubview(songs.view)
        songs.didMove(toParent: owner)
        songs.view.traitOverrides.preferredContentSizeCategory = category
        songs.collectionView.traitOverrides.preferredContentSizeCategory = category
        songs.collectionView.traitOverrides.accessibilityContrast = hardEdge ? .high : .normal
        songs.refreshScrollChromePolicy()
        songs.indexView.traitOverrides.preferredContentSizeCategory = category
        songs.loadViewIfNeeded()
        songs.isVisible = true
        songs.state = .loaded(payload)
        songs.recompute()
        window.makeKeyAndVisible()
        songs.cancelTasks()
        return Host(window: window, owner: owner, songs: songs)
    }

    /// Settles native sizing and the diffable collection on actual display frames.
    private func settle(_ host: Host, sourceLocation: SourceLocation = #_sourceLocation,
                        _ condition: @escaping @MainActor () -> Bool) async throws {
        let ready = await FrameTicker.wait(timeout: 4) {
            host.owner.view.setNeedsLayout()
            host.owner.view.layoutIfNeeded()
            host.songs.view.setNeedsLayout()
            host.songs.view.layoutIfNeeded()
            host.songs.collectionView.setNeedsLayout()
            host.songs.collectionView.layoutIfNeeded()
            host.songs.cancelTasks()
            return host.songs.gate.showsContent && condition()
        }
        let collection = host.songs.collectionView
        try #require(ready != nil, "Offset \(collection.contentOffset), visible \(collection.indexPathsForVisibleItems)",
                     sourceLocation: sourceLocation)
    }

    /// Finds a row's native UIKit proxy, which is separate from its decorative card.
    private func proxy(_ identifier: String, in row: UIView) -> UIView? {
        if row.accessibilityIdentifier == identifier { return row }
        return row.subviews.lazy.compactMap { proxy(identifier, in: $0) }.first
    }

    /// Creates an in-process Songs wire payload (no network, art or selected player).
    private func catalogue(
        _ entries: [(String, String, String, Int?)]? = nil
    ) throws -> CatalogPayload {
        let fixtures: [(String, String, String, Int?)] = entries ?? ["a", "b", "c"].flatMap { letter in
            (0..<4).map { index in
                ("\(letter)-\(index)", "\(letter.uppercased()) \(index)", "Fixture Artist", 2024)
            }
        }
        let songs = fixtures.map { id, title, artist, year in
            var object: [String: Any] = ["songId": id, "title": title, "artist": artist]
            if let year { object["year"] = year }
            return object
        }
        let data = try JSONSerialization.data(withJSONObject: ["count": songs.count, "currentSeason": 9, "songs": songs])
        let response = try JSONDecoder().decode(SongsResponse.self, from: data)
        try response.validate()
        return CatalogPayload(catalog: response, publicationId: 7, observedPublicationId: 7, isStale: false)
    }

    // MARK: - Real index pixels

    private struct Paint {
        let bands: [Int]
        let placeholder: Int
        let pixels: Data
    }

    /// The native rail's currently painted (not merely configured) labels.
    private func drawnLabels(in index: UKSongSectionIndexView) -> [String] {
        descendants(in: index).compactMap { $0 as? UILabel }
            .filter { !$0.isHidden }.compactMap(\.text)
    }

    /// Renders the mounted UIKit rail at 2x with explicit RGBA bytes, never an image placeholder.
    /// Counts glyphs inside each native label's band, excluding the capsule rim.
    private func paintIndex(_ index: UKSongSectionIndexView, labels: [String]) throws -> Paint {
        index.setNeedsLayout()
        index.layoutIfNeeded()
        let views = descendants(in: index).compactMap { $0 as? UILabel }.filter { !$0.isHidden && $0.text != nil }
        #expect(views.compactMap(\.text) == labels)
        #expect(views.count == labels.count)
        let canvas = index.bounds.size
        let scale: CGFloat = 2
        let width = Int(canvas.width * scale)
        let height = Int(canvas.height * scale)
        let stride = width * 4
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: stride,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(red: 0.04, green: 0.04, blue: 0.07, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        let image = UIGraphicsImageRenderer(size: canvas, format: format).image { _ in
            #expect(index.drawHierarchy(in: index.bounds, afterScreenUpdates: true))
        }
        context.draw(try #require(image.cgImage), in: CGRect(x: 0, y: 0, width: width, height: height))
        let storage = try #require(context.data)
        let bytes = storage.assumingMemoryBound(to: UInt8.self)
        let pixels = Data(bytes: UnsafeRawPointer(bytes), count: stride * height)
        var placeholder = 0
        for y in 0..<height {
            for x in 0..<width {
                let offset = y * stride + x * 4
                if bytes[offset] > 200 && bytes[offset + 1] > 150 && bytes[offset + 2] < 65 {
                    placeholder += 1
                }
            }
        }
        let bands = views.map { label -> Int in
            let frame = index.convert(label.bounds, from: label)
            let left = max(0, Int((frame.minX + 2) * scale))
            let right = min(width, Int((frame.maxX - 2) * scale))
            let top = max(0, Int(frame.minY * scale))
            let bottom = min(height, Int(frame.maxY * scale))
            var bright = 0
            guard left < right, top < bottom else { return bright }
            for y in top..<bottom {
                for x in left..<right {
                    let offset = y * stride + x * 4
                    if bytes[offset] > 190 && bytes[offset + 1] > 190 && bytes[offset + 2] > 190 {
                        bright += 1
                    }
                }
            }
            return bright
        }
        return Paint(bands: bands, placeholder: placeholder, pixels: pixels)
    }

    private func descendants(in view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants(in: $0) }
    }
}
#endif
