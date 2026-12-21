#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import Foundation
import Testing
@testable import FestivalUI

// MARK: - Rival Detail geometry

@MainActor
@Suite(.serialized)
struct AKRivalDetailGeometryTests {
    private let rival = "f1c749eb07c32578cfa3e59ec38c03a8"
    private let scope = RivalScope.song(instruments: ["Solo_Guitar"])

    /// Mounts the settled fixture-backed detail in an offscreen native window.
    private func mount() async throws -> (AKRivalDetailController, NSWindow) {
        let origin = try await RivalsMockService.shared.baseURL()
        let session = try akJourneySession(origin: origin, account: ("fixture-riv", "Fixture Viewer"))
        let model = MacAppModel(session: session, storage: nil)
        let page = AKRivalDetailController(context: AKContext(model: model, navigator: nil, section: .rivals),
                                           rivalId: rival, name: "Fixture Rival Golf", scope: scope)
        let window = akJourneyWindow(page, size: CGSize(width: 800, height: 900))
        try await akJourneyAwait {
            let nodes = akJourneyReachableAX(page.view)
            return nodes.contains { $0.id == "fst.rival-detail.category.closest_battles.view-all" }
                && nodes.contains { $0.name.hasPrefix("Fixture Pulse, Lead,") && $0.role == "AXButton" }
        }
        page.view.layoutSubtreeIfNeeded()
        return (page, window)
    }

    private func row(_ page: AKRivalsListController, id: String) throws -> (Int, NSView) {
        let index = try #require((0..<page.table.numberOfRows).first {
            page.table.view(atColumn: 0, row: $0, makeIfNecessary: true)?.accessibilityIdentifier() == id
        }, "Missing native row \(id)")
        return (index, try #require(page.table.view(atColumn: 0, row: index, makeIfNecessary: true)))
    }

    private func fields(_ view: NSView) -> [NSTextField] {
        ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap(fields)
    }

    /// Samples rendered row pixels away from artwork, text and selection.
    private func sample(_ image: CGImage, x: CGFloat, y: CGFloat) throws -> NSColor {
        let bitmap = NSBitmapImageRep(cgImage: image)
        return try #require(bitmap.colorAt(x: Int(CGFloat(image.width - 1) * x),
                                           y: Int(CGFloat(image.height - 1) * y))?.usingColorSpace(.sRGB))
    }

    @Test func categoryPaintsGroupedRowsAndInsetAction() async throws {
        let (page, window) = try await mount()
        defer { window.close() }
        let first = try row(page, id: "fst.rivalry.song.fixture-drift|Solo_Guitar||")
        let second = try row(page, id: "fst.rivalry.song.fixture-pulse|Solo_Guitar||")
        let action = try row(page, id: "fst.rival-detail.category.closest_battles.view-all")
        let button = try #require(action.1 as? AKViewAllButton)
        let rowRect = page.table.rect(ofRow: action.0)
        let buttonRect = button.convert(button.bounds, to: page.table)
        #expect(rowRect.height >= 68)
        #expect(buttonRect.height >= 48)
        let image = try nativeHostedImage(button)
        let edge = try sample(image, x: 4 / button.bounds.width, y: 0.5)
        let inside = try sample(image, x: 18 / button.bounds.width, y: 0.5)
        let purple = try #require(BrandTokens.accentPurple.nsColor.usingColorSpace(.sRGB))
        func distance(_ color: NSColor) -> CGFloat {
            abs(color.redComponent - purple.redComponent) + abs(color.greenComponent - purple.greenComponent)
                + abs(color.blueComponent - purple.blueComponent)
        }
        #expect(distance(inside) < 0.25 && distance(edge) > 0.25,
                "The visible View All fill must be inset inside the card")

        let nodes = akJourneyReachableAX(page.view)
        let heading = try #require(nodes.firstIndex { $0.id == "fst.rivals.section.closest_battles" && $0.role == "AXHeading" })
        let end = try #require(nodes.firstIndex { $0.id == "fst.rival-detail.category.closest_battles.view-all" })
        let rows = nodes[(heading + 1)..<end].filter { $0.id.hasPrefix("fst.rivalry.song.") }
        #expect(rows.map(\.role) == ["AXStaticText", "AXButton", "AXButton", "AXStaticText"])
        #expect(rows.map(\.enabled) == [false, true, true, false])
        #expect(nodes[end].role == "AXButton" && nodes[end].name == "View All, Closest Battles")
        #expect(rows.allSatisfy { $0.name.contains("Lead") && $0.name.contains("you rank") })

        for (index, cell) in [first, second] {
            page.table.scrollRowToVisible(index)
            page.view.layoutSubtreeIfNeeded()
            let image = try nativeHostedImage(cell)
            let center = try sample(image, x: 0.96, y: 0.5)
            let corner = try sample(image, x: 0.001, y: 0.001)
            #expect(center.alphaComponent > 0.05, "A real category row needs visible grouped backing")
            if index == first.0 {
                #expect(center.alphaComponent > corner.alphaComponent + 0.05,
                        "The first segment needs a painted rounded corner")
            }
        }
        let secondImage = try nativeHostedImage(second.1)
        let interior = try sample(secondImage, x: 0.7, y: 0.1)
        let edges = try [CGFloat(0.005), 0.015, 0.985, 0.995].map {
            try sample(secondImage, x: 0.7, y: $0)
        }
        let differences = edges.map {
            max(abs($0.redComponent * $0.alphaComponent - interior.redComponent * interior.alphaComponent),
                abs($0.greenComponent * $0.alphaComponent - interior.greenComponent * interior.alphaComponent),
                abs($0.blueComponent * $0.alphaComponent - interior.blueComponent * interior.alphaComponent),
                abs($0.alphaComponent - interior.alphaComponent))
        }
        #expect((differences.max() ?? 0) > 0.02, "Adjacent song segments need a rendered separator")
    }

    @Test func deltaColumnAlignsAndUsesReadableStatusColorsAtBothScales() async throws {
        let (page, window) = try await mount()
        defer { window.close() }
        let samples = [
            ("fixture-drift", "= 0"),
            ("fixture-pulse", "▲ 1"),
            ("fixture-orbit", "▼ 20"),
            ("fixture-echo", "▲ 40"),
        ]
        for scale in [CGFloat(1), 1.75] {
            page.textScale = scale
            page.view.layoutSubtreeIfNeeded()
            var frames: [CGRect] = []
            for (song, value) in samples {
                let (index, cell) = try row(page, id: "fst.rivalry.song.\(song)|Solo_Guitar||")
                page.table.scrollRowToVisible(index)
                page.view.layoutSubtreeIfNeeded()
                let field = try #require(fields(cell).first { $0.stringValue == value && !$0.isHiddenOrHasHiddenAncestor })
                let frame = field.convert(field.bounds, to: page.table)
                let cellFrame = cell.convert(cell.bounds, to: page.table)
                frames.append(frame)
                #expect(cellFrame.insetBy(dx: -1, dy: -1).contains(frame), "\(value) clipped at scale \(scale)")
                #expect(cellFrame.maxX - frame.maxX <= 24, "\(value) must occupy the trailing column: \(frame), \(cellFrame)")
                if value.hasPrefix("▲") {
                    #expect(field.textColor == BrandTokens.statusGreen.nsColor)
                } else if value.hasPrefix("▼") {
                    #expect(field.textColor == RivalStatusText.readable(BrandTokens.statusRed).nsColor)
                }
            }
            let edges = frames.map(\.maxX)
            #expect((edges.max() ?? 0) - (edges.min() ?? 0) <= 1, "Delta trailing edges must align: \(edges)")
        }
    }

    @Test func keyboardSelectionOpensRealSplitAndKeepsLeadingFocus() async throws {
        let origin = try await RivalsMockService.shared.baseURL()
        let session = try akJourneySession(origin: origin, account: ("fixture-riv", "Fixture Viewer"))
        let model = MacAppModel(session: session, storage: nil, initial: .rivals)
        model.navigation.paths[.rivals] = [.allRivals(scope: scope)]
        let owner = AKMainWindowController(model: model)
        let window = try #require(owner.window)
        window.isReleasedWhenClosed = false
        window.orderOut(nil)
        window.setContentSize(NSSize(width: 1280, height: 820))
        defer { withExtendedLifetime(owner) { window.close() } }
        let root = try #require(window.contentView)
        try await akJourneyAwait {
            akJourneyReachableAX(root).contains { $0.name.hasPrefix("Fixture Rival Golf,") && $0.role == "AXButton" }
        }
        let tables = descendants(root).compactMap { $0 as? AKRivalsTable }
        let table = try #require(tables.first { table in
            (table.delegate as? AKRivalsListController)?.rivalRow(account: rival, scope: scope) != nil
        })
        let page = try #require(table.delegate as? AKRivalsListController)
        let index = try #require(page.rivalRow(account: rival, scope: scope))
        try #require(window.makeFirstResponder(table))
        table.deselectAll(nil)
        let arrow = String(try #require(UnicodeScalar(UInt16(NSDownArrowFunctionKey))))
        let down = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad],
                                                  timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                  characters: arrow, charactersIgnoringModifiers: arrow,
                                                  isARepeat: false, keyCode: 125))
        table.keyDown(with: down)
        try #require(table.selectedRow == index, "Fixture Golf must be the first selectable row")
        let id = try #require(page.selectedItem?.id)
        let enter = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                   windowNumber: window.windowNumber, context: nil,
                                                   characters: "\r", charactersIgnoringModifiers: "\r",
                                                   isARepeat: false, keyCode: 36))
        table.keyDown(with: enter)
        try await akJourneyAwait {
            let nodes = akJourneyReachableAX(root)
            return nodes.contains { $0.id == "fst.split.trailing" }
                && nodes.contains { $0.id == "fst.rival-detail.title" && $0.name == "Fixture Rival Golf, Lead Rivals" }
        }
        #expect(page.selectedItem?.id == id)
        #expect(akJourneyReachableAX(root).contains { $0.id == id && $0.selected })
        #expect(window.firstResponder === table)
    }

    private func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }
}
#endif
