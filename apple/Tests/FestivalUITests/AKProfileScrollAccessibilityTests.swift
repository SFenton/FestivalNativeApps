#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import FestivalAppSupport
@testable import FestivalCore
@testable import FestivalUI

private struct AKProfileRawAXEntry {
    let object: NSObject
    let ancestors: [ObjectIdentifier]
    let role: String
    let identifier: String
    let isElement: Bool
}

/// Traverses the actual navigation children without filtering elements or falling back to subviews.
@MainActor
private func akProfileRawAX(_ root: NSObject) -> [AKProfileRawAXEntry] {
    var entries: [AKProfileRawAXEntry] = []
    func attribute(_ object: NSObject, _ key: String) -> Any? {
        object.responds(to: NSSelectorFromString(key)) ? object.value(forKey: key) : nil
    }
    func walk(_ object: NSObject, ancestors: [ObjectIdentifier]) {
        let identity = ObjectIdentifier(object)
        guard ancestors.count < 100, !ancestors.contains(identity) else { return }
        entries.append(AKProfileRawAXEntry(
            object: object,
            ancestors: ancestors,
            role: attribute(object, "accessibilityRole") as? String ?? "",
            identifier: attribute(object, "accessibilityIdentifier") as? String ?? "",
            isElement: attribute(object, "isAccessibilityElement") as? Bool ?? false
        ))
        let children = (attribute(object, "accessibilityChildrenInNavigationOrder") as? [Any])
            ?? (attribute(object, "accessibilityChildren") as? [Any]) ?? []
        for child in children.compactMap({ $0 as? NSObject }) {
            walk(child, ancestors: ancestors + [identity])
        }
    }
    walk(root, ancestors: [])
    return entries
}

/// The real profile's scroller and value indicator follow all document content and remain usable.
@MainActor
@Test(.serialized, arguments: [CGSize(width: 951, height: 669), CGSize(width: 1280, height: 800)])
func akProfileScrollAccessibilityRetainsNativeScroller(size: CGSize) async throws {
    let origin = try await RivalsMockService.shared.baseURL()
    let session = try akJourneySession(origin: origin, account: ("fixture-player-1", "Fixture Player 1"))
    let model = MacAppModel(session: session, storage: nil)
    let context = AKContext(model: model, navigator: nil, section: .songs)
    let page = AKRouteDestination.make(
        .player(accountId: "fixture-player-2", displayName: "Fixture Player 2"), context: context
    )
    let window = akJourneyWindow(page, size: size)
    defer { window.close() }
    try await akJourneyAwait {
        let nodes = akJourneyReachableAX(page.view)
        return ["Solo_Guitar", "Solo_Drums"].allSatisfy { instrument in
            nodes.contains { $0.id == "fst.player.rank-history.\(instrument).2026-09-27" }
        }
    }
    page.view.layoutSubtreeIfNeeded()

    let profile = try #require(page as? AKProfilePage)
    let scroll = profile.scroll
    let document = try #require(scroll.documentView)
    let scroller = try #require(scroll.verticalScroller)
    let clip = scroll.contentView
    try #require(scroll.hasVerticalScroller && !scroller.isHiddenOrHasHiddenAncestor)
    try #require(document.frame.height > clip.bounds.height + 100)

    let entries = akProfileRawAX(page.view)
    let scrollIndices = entries.indices.filter { entries[$0].object === scroller }
    let scrollIndex = try #require(scrollIndices.first)
    #expect(scrollIndices.count == 1)
    #expect(entries[scrollIndex].role == "AXScrollBar" && entries[scrollIndex].isElement)
    let documentID = ObjectIdentifier(document)
    let scrollerID = ObjectIdentifier(scroller)
    let contentIndices = entries.indices.filter { entries[$0].ancestors.contains(documentID) }
    try #require(!contentIndices.isEmpty)
    #expect(contentIndices.allSatisfy { $0 < scrollIndex })
    for instrument in ["Solo_Guitar", "Solo_Drums"] {
        let point = try #require(entries.firstIndex {
            $0.identifier == "fst.player.rank-history.\(instrument).2026-09-27" && $0.isElement
        })
        let statistic = try #require(entries.firstIndex {
            $0.identifier == "fst.player.stat.\(instrument).songs-played" && $0.isElement
        })
        #expect(point < statistic && statistic < scrollIndex)
    }
    let indicators = entries.indices.filter {
        entries[$0].ancestors.contains(scrollerID) && entries[$0].role == "AXValueIndicator"
    }
    let indicator = try #require(indicators.first)
    #expect(indicators.count == 1 && indicator > scrollIndex && entries[indicator].isElement)

    func indicatorValue() throws -> Double {
        let current = akProfileRawAX(page.view).first {
            $0.ancestors.contains(scrollerID) && $0.role == "AXValueIndicator"
        }
        let object = try #require(current?.object)
        try #require(object.responds(to: NSSelectorFromString("accessibilityValue")))
        return try #require(object.value(forKey: "accessibilityValue") as? NSNumber).doubleValue
    }

    let initialY = clip.bounds.minY
    let initialValue = scroller.doubleValue
    let initialIndicator = try indicatorValue()
    let wheel = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                     wheel1: -120, wheel2: 0, wheel3: 0))
    let event = try #require(NSEvent(cgEvent: wheel))
    scroll.scrollWheel(with: event)
    scroll.reflectScrolledClipView(clip)
    let wheelY = clip.bounds.minY
    #expect(wheelY > initialY)
    #expect(scroller.doubleValue > initialValue)
    #expect(try indicatorValue() > initialIndicator)

    let wheelIndicator = try indicatorValue()
    let selector = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    try #require(scroller.responds(to: selector))
    _ = scroller.perform(selector, with: NSNumber(value: 0.9), with: "AXValue")
    scroll.reflectScrolledClipView(clip)
    #expect(clip.bounds.minY > wheelY)
    #expect(scroller.doubleValue > 0.8)
    #expect(try indicatorValue() > wheelIndicator)
}
#endif
