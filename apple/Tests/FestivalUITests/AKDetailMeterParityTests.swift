#if os(macOS)
import AppKit
import FestivalCore
import Foundation
import Testing
@testable import FestivalUI

// MARK: - Hosted meter evidence

@MainActor
private final class AKMeterParityBacking: NSView {
    let gray: CGFloat

    init(gray: CGFloat) {
        self.gray = gray
        super.init(frame: NSRect(x: 0, y: 0, width: 110, height: 20))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(srgbRed: gray, green: gray, blue: gray, alpha: 1).setFill()
        bounds.fill()
        NSColor(srgbRed: 0.4, green: 0.4, blue: 0.4, alpha: 1).setFill()
        NSRect(x: 66, y: 0, width: 10, height: 20).fill()
        NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1).setFill()
        NSRect(x: 78, y: 0, width: 10, height: 20).fill()
        NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.4).setFill()
        NSRect(x: 90, y: 0, width: 10, height: 20).fill()
    }
}

@MainActor
private final class AKMeterReusableDrawing: NSView {
    var level: Double = 0 {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        AKDifficultyMeter.drawBars(level: level, in: self)
    }
}

@MainActor
private func akMeterParityImage(_ level: Double, backingGray: CGFloat = 0.2) throws -> (AKDifficultyMeter, NSWindow, NSBitmapImageRep) {
    let backing = AKMeterParityBacking(gray: backingGray)
    let meter = AKDifficultyMeter(instrument: .lead, level: level)
    meter.frame = NSRect(x: 0, y: 0, width: 62, height: 20)
    backing.addSubview(meter)
    let window = nativeHostedWindow(backing, size: backing.bounds.size)
    let image = try nativeHostedImage(backing)
    return (meter, window, NSBitmapImageRep(cgImage: image))
}

@MainActor
private func akMeterParityColor(_ bitmap: NSBitmapImageRep, x: CGFloat) throws -> NSColor {
    let x = Int((x / 110) * CGFloat(bitmap.pixelsWide))
    let y = bitmap.pixelsHigh / 2
    return try #require(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
}

private func akMeterParityDistance(_ lhs: NSColor, _ rhs: NSColor) -> CGFloat {
    max(abs(lhs.redComponent - rhs.redComponent),
        abs(lhs.greenComponent - rhs.greenComponent),
        abs(lhs.blueComponent - rhs.blueComponent))
}

@MainActor
private func akMeterParityViews(_ root: NSView) -> [NSView] {
    [root] + root.subviews.flatMap(akMeterParityViews)
}

// MARK: - Actual Detail meters

@MainActor
@Suite(.serialized)
struct AKDetailMeterParityTests {
    @Test(arguments: [0.1, 0.2, 0.7])
    func referenceSwatchesDistinguishOpaqueGrayFromTranslucentWhite(backing: Double) throws {
        let (_, window, bitmap) = try akMeterParityImage(0, backingGray: CGFloat(backing))
        defer { window.close() }
        let gray = try akMeterParityColor(bitmap, x: 71)
        let white = try akMeterParityColor(bitmap, x: 83)
        let translucent = try akMeterParityColor(bitmap, x: 95)
        #expect(akMeterParityDistance(gray, white) > 3.0 / 255.0)
        #expect(akMeterParityDistance(gray, translucent) > 3.0 / 255.0,
                "The negative control must distinguish translucent white on backing \(backing)")
    }

    @Test(arguments: Array(0...6), [0.1, 0.2, 0.7])
    func sevenLevelsSpeakAndPaintOnNonblackBacking(raw: Int, backing: Double) throws {
        let (meter, window, bitmap) = try akMeterParityImage(Double(raw), backingGray: CGFloat(backing))
        defer { window.close() }
        let gray = try akMeterParityColor(bitmap, x: 71)
        let white = try akMeterParityColor(bitmap, x: 83)
        #expect(meter.accessibilityRole() == .image)
        #expect(meter.accessibilityIdentifier() == "fst.songs.difficulty-meter")
        #expect(meter.accessibilityLabel() == "Lead, Difficulty \(raw + 1) of 7")
        for bar in 0..<7 {
            let color = try akMeterParityColor(bitmap, x: CGFloat(4 + 9 * bar))
            let expected = bar <= raw ? white : gray
            #expect(akMeterParityDistance(color, expected) <= 3.0 / 255.0,
                    "raw \(raw), backing \(backing), bar \(bar): \(color), reference \(expected)")
        }
    }

    @Test(arguments: [-Double.infinity, Double.infinity, Double.nan])
    func nonfiniteInputsShowReadableUnavailableAndOneAccessibleElement(raw: Double) throws {
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 50))
        let meter = AKDifficultyMeter(instrument: .lead, level: raw)
        meter.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(meter)
        NSLayoutConstraint.activate([
            meter.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            meter.centerYAnchor.constraint(equalTo: host.centerYAnchor),
            meter.trailingAnchor.constraint(lessThanOrEqualTo: host.trailingAnchor),
            meter.topAnchor.constraint(greaterThanOrEqualTo: host.topAnchor),
            meter.bottomAnchor.constraint(lessThanOrEqualTo: host.bottomAnchor),
        ])
        let window = nativeHostedWindow(host, size: host.bounds.size)
        defer { window.close() }
        let nodes = akJourneyReachableAX(meter)
        #expect(nodes.count == 1)
        #expect(nodes.first?.id == "fst.songs.difficulty-unavailable")
        #expect(nodes.first?.name == "Lead, Difficulty unavailable")
        let text = try #require(akMeterParityViews(meter).compactMap { $0 as? NSTextField }
            .first { !$0.isHiddenOrHasHiddenAncestor && $0.stringValue == "Difficulty unavailable" })
        #expect(text.bounds.width >= text.fittingSize.width && text.bounds.height >= text.fittingSize.height)
        #expect(meter.bounds.contains(text.convert(text.bounds, to: meter)))
    }

    @Test(arguments: [(-10.0, 1), (-1.0, 1), (7.0, 7), (98.0, 7), (99.0, 7)])
    func finiteValuesClampAtMeterBoundary(raw: Double, expected: Int) throws {
        let (meter, window, bitmap) = try akMeterParityImage(raw)
        defer { window.close() }
        let gray = try akMeterParityColor(bitmap, x: 71)
        let white = try akMeterParityColor(bitmap, x: 83)
        #expect(meter.accessibilityIdentifier() == "fst.songs.difficulty-meter")
        #expect(meter.accessibilityLabel() == "Lead, Difficulty \(expected) of 7")
        for bar in 0..<7 {
            let color = try akMeterParityColor(bitmap, x: CGFloat(4 + 9 * bar))
            #expect(akMeterParityDistance(color, bar < expected ? white : gray) <= 3.0 / 255.0,
                    "raw \(raw), bar \(bar), RGB \(color)")
        }
    }

    @Test func reusedDrawingOwnerRepaintsChangedLevels() throws {
        let backing = AKMeterParityBacking(gray: 0.2)
        let drawing = AKMeterReusableDrawing(frame: NSRect(x: 0, y: 0, width: 62, height: 20))
        backing.addSubview(drawing)
        let window = nativeHostedWindow(backing, size: backing.bounds.size)
        defer { window.close() }
        for raw in [0, 6, 2, 0] {
            drawing.level = Double(raw)
            let bitmap = NSBitmapImageRep(cgImage: try nativeHostedImage(backing))
            let gray = try akMeterParityColor(bitmap, x: 71)
            let white = try akMeterParityColor(bitmap, x: 83)
            for bar in 0..<7 {
                let color = try akMeterParityColor(bitmap, x: CGFloat(4 + 9 * bar))
                #expect(akMeterParityDistance(color, bar <= raw ? white : gray) <= 3.0 / 255.0,
                        "reuse raw \(raw), bar \(bar): \(color)")
            }
        }
    }

    @Test func fixtureSong54DetailShowsFourAccessibleLevels() async throws {
        let (fixture, origin) = try await RivalsMockService.isolated(arguments: ["--large-catalogue"])
        defer { fixture.terminate() }
        let session = try akJourneySession(origin: origin, account: ("fixture-player-1", "Fixture Player 1"))
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-song-54" })
        #expect(song.title == "Mirage Run")
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil,
                                visibleInstruments: Set(Instrument.allCases))
        let page = AKSongDetailPage(song: song, context: context)
        let window = akJourneyWindow(page, size: CGSize(width: 951, height: 669))
        defer { window.close() }
        try await akJourneyAwait {
            akMeterParityViews(page.view).contains { $0.accessibilityIdentifier() == "fst.song-detail.intensity" }
        }
        let card = try #require(akMeterParityViews(page.view).first {
            $0.accessibilityIdentifier() == "fst.song-detail.intensity"
        })
        let meters = akJourneyReachableAX(card).filter { $0.id == "fst.songs.difficulty-meter" }
        #expect(meters.map(\.name) == [
            "Lead, Difficulty 6 of 7", "Bass, Difficulty 1 of 7",
            "Drums, Difficulty 3 of 7", "Tap Vocals, Difficulty 7 of 7",
        ])
        #expect(meters.count == 4 && meters.allSatisfy { $0.isElement && $0.role == "AXImage" })
        let image = try akJourneyBitmap(window, name: "difficulty-meter-song-54", reachableOnly: true)
        let content = nativeHostedContent(image)
        #expect(content.nonBackgroundFraction > 0.001 && content.inkFraction > 0.0001)
        #expect(akMeterParityViews(card).compactMap { $0 as? AKDifficultyMeter }.count == 4)
    }
}
#endif
