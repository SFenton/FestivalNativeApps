#if os(macOS)
import AppKit
import Testing
@testable import FestivalAppSupport
@testable import FestivalCore
@testable import FestivalUI

@MainActor
private func chipGeometryView(_ root: NSView, id: String) -> NSView? {
    if root.accessibilityIdentifier() == id { return root }
    return root.subviews.lazy.compactMap { chipGeometryView($0, id: id) }.first
}

@MainActor
@Test func akSongChipGeometryKeepsArtworkClearThroughCompactReflow() async throws {
    let session = try await akJourneySession(player: true)
    let model = MacAppModel(session: session, storage: nil)
    let page = AKSongsViewController(context: AKContext(model: model, navigator: nil, section: .songs))
    let window = akJourneyWindow(page, size: CGSize(width: 444, height: 669))
    defer { window.close() }
    let id = "fst.songs.row.fixture-pulse"
    try await akJourneyAwait {
        chipGeometryView(page.view, id: id)?.accessibilityLabel()?.contains("Bass, no score") == true
    }

    for width: CGFloat in [444, 260] {
        page.preferredContentSize = NSSize(width: width, height: 669)
        window.setContentSize(page.preferredContentSize)
        page.view.frame.size = page.preferredContentSize
        try await akJourneyAwait {
            page.view.layoutSubtreeIfNeeded()
            guard let card = chipGeometryView(page.view, id: id) else { return false }
            return width == 444 ? card.bounds.width > 350 : card.bounds.width < 260
        }
        let card = try #require(chipGeometryView(page.view, id: id))
        card.layoutSubtreeIfNeeded()
        let art = try #require(card.subviews.first { $0 is AKArtworkTileView })
        let chips = card.subviews.filter {
            !($0 is AKArtworkTileView) && !$0.isHiddenOrHasHiddenAncestor
                && $0.subviews.contains { $0 is NSImageView }
                && !$0.subviews.contains { $0 is NSTextField }
        }
        try #require(chips.count == 9, "Expected all fixture chart chips at host width \(width)")
        #expect(art.window === window && art.frame.width == 44 && art.frame.height == 44)
        let lines = Set(chips.map { Int($0.frame.midY.rounded()) })
        #expect(width == 444 ? lines.count == 1 : lines.count > 1)
        for chip in chips {
            #expect(chip.window === window && chip.frame.width > 0 && chip.frame.height > 0)
            #expect(!chip.frame.intersects(art.frame),
                    "Host width \(width): chip \(chip.frame) overlaps artwork \(art.frame)")
            #expect(!chip.isAccessibilityElement())
        }
        let rows = akJourneyReachableAX(page.view).filter { $0.id == id }
        try #require(rows.count == 1, "The song must be one reachable accessibility row")
        #expect(rows[0].role == "AXButton" && rows[0].enabled)
        #expect(rows[0].name.contains("Lead, scored") && rows[0].name.contains("Bass, no score"))
    }
}
#endif
