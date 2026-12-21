#if os(macOS)
import AppKit
import FestivalAppSupport
import Foundation
import ImageIO
import Testing
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Orientation fixture

private actor AKPathOrientationTransport: HTTPTransport {
    private let upstream = URLSessionHTTPTransport()
    private let png: Data

    init(png: Data) { self.png = png }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, url.scheme == "http", url.host == "127.0.0.1",
              (url.port ?? 0) > 0, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: { $0.lowercased().hasPrefix("x-fst-selected-") }) != true
        else { throw FestivalAPIError.forbiddenRequestHeader }
        if url.path == "/api/paths/fixture-pulse/Solo_Guitar/expert" {
            return HTTPResult(status: 200, data: png, headers: ["X-FST-Publication-Id": "7"])
        }
        return try await upstream.send(request)
    }
}

/// Creates a PNG whose top red and green bands and blue bottom are independently recognizable.
@MainActor
private func akOrientationFixture() throws -> Data {
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let context = try #require(CGContext(data: nil, width: 64, height: 128, bitsPerComponent: 8,
                                         bytesPerRow: 0, space: space,
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 96, width: 64, height: 32))
    context.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 64, width: 64, height: 32))
    context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
    let image = try #require(context.makeImage())
    let bytes = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(bytes, "public.png" as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    try #require(CGImageDestinationFinalize(destination))
    let png = bytes as Data
    let decoded = try #require(NSBitmapImageRep(data: png))
    #expect(try #require(decoded.colorAt(x: 32, y: 16)).redComponent > 0.9)
    #expect(try #require(decoded.colorAt(x: 32, y: 48)).greenComponent > 0.9)
    #expect(try #require(decoded.colorAt(x: 32, y: 96)).blueComponent > 0.9)
    let reference = NSImageView(frame: CGRect(x: 0, y: 0, width: 64, height: 128))
    reference.image = try #require(NSImage(data: png))
    reference.imageScaling = .scaleNone
    let referenceWindow = nativeHostedWindow(reference, size: reference.bounds.size)
    defer { referenceWindow.close() }
    let referenceBitmap = NSBitmapImageRep(cgImage: try nativeHostedImage(reference))
    let top = try #require(referenceBitmap.colorAt(x: referenceBitmap.pixelsWide / 2, y: referenceBitmap.pixelsHigh / 8))
    let bottom = try #require(referenceBitmap.colorAt(x: referenceBitmap.pixelsWide / 2, y: referenceBitmap.pixelsHigh * 3 / 4))
    #expect(top.redComponent > top.blueComponent * 1.5, "Reference top: \(top)")
    #expect(bottom.blueComponent > bottom.redComponent * 1.5, "Reference bottom: \(bottom)")
    return png
}

/// Samples the mounted image at the centers of its three fixture bands.
@MainActor
private func akExpectOrientation(_ window: NSWindow, viewport: NSView, zoom: CGFloat, name: String) throws {
    let capture = try akJourneyBitmap(window, name: name, content: viewport)
    let bitmap = NSBitmapImageRep(cgImage: capture)
    let scale = CGFloat(capture.height) / viewport.bounds.height
    let x = capture.width / 2
    let red = try #require(bitmap.colorAt(x: x, y: Int(16 * zoom * scale)))
    let green = try #require(bitmap.colorAt(x: x, y: Int(48 * zoom * scale)))
    let blue = try #require(bitmap.colorAt(x: x, y: Int(96 * zoom * scale)))
    #expect(red.redComponent > 0.7 && red.redComponent > red.greenComponent * 1.5 && red.redComponent > red.blueComponent * 1.5, "Top red band at \(zoom)x: \(red)")
    #expect(green.greenComponent > 0.7 && green.greenComponent > green.redComponent * 1.5 && green.greenComponent > green.blueComponent * 1.5, "Upper green band at \(zoom)x: \(green)")
    #expect(blue.blueComponent > 0.7 && blue.blueComponent > blue.redComponent * 1.5 && blue.blueComponent > blue.greenComponent * 1.5, "Bottom blue band at \(zoom)x: \(blue)")
}

// MARK: - Mounted image

@MainActor
@Suite(.serialized)
struct AKPathOrientationTests {
    @Test func mountedPathKeepsTopAndBottomAtNormalAndZoomedSizes() async throws {
        let origin = try await RivalsMockService.shared.baseURL()
        try #require(origin.scheme == "http" && origin.host == "127.0.0.1" && (origin.port ?? 0) > 0)
        let transport = try AKPathOrientationTransport(png: akOrientationFixture())
        let api = try FestivalAPI(baseURL: origin, transport: transport)
        let session = FestivalSession(factory: { api }, selectionStorage: nil)
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil,
                                visibleInstruments: [.lead])
        let page = AKSongPathsController(song: song, context: context, instruments: [.lead], first: .lead,
                                         defaultDisplay: .image, warnAboutKaraoke: false, reduceMotion: { true })
        let window = akJourneyWindow(page, size: CGSize(width: 1000, height: 700))
        defer { window.close() }
        try await akJourneyAwait { qzNativeControl("fst.paths.image", in: page.view) != nil }
        let image = try #require(qzNativeControl("fst.paths.image", in: page.view))
        try #require(image.window === window)
        let viewport = try #require(qzNativeControl("fst.paths.image-viewport", in: page.view))
        let reachable = akJourneyReachableAX(page.view)
        #expect(reachable.contains { $0.id == "fst.paths.image" && $0.role == "AXImage" && $0.name == "Lead Expert CHOpt path" })
        #expect(reachable.contains { $0.id == "fst.paths.zoom-in" && $0.role == "AXButton" && $0.enabled })
        try akExpectOrientation(window, viewport: viewport, zoom: 1, name: "path-orientation-normal")
        let zoomIn = try #require(qzNativeControl("fst.paths.zoom-in", in: page.view) as? NSButton)
        try akJourneyPress(zoomIn)
        try await akJourneyAwait {
            qzNativeControl("fst.paths.zoom", in: page.view)?.accessibilityLabel() == "Zoom 150 percent"
        }
        #expect(akJourneyReachableAX(page.view).contains { $0.id == "fst.paths.image" && $0.role == "AXImage" })
        try akExpectOrientation(window, viewport: viewport, zoom: 1.5, name: "path-orientation-zoomed")
    }

    @Test func fixturePathZoomDifficultyAndTextSequence() async throws {
        let session = try await akJourneySession(player: true)
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil,
                                visibleInstruments: [.lead])
        let page = AKSongPathsController(song: song, context: context, instruments: [.lead], first: .lead,
                                         defaultDisplay: .image, warnAboutKaraoke: false, reduceMotion: { true })
        let window = akJourneyWindow(page, size: CGSize(width: 720, height: 620))
        defer { window.close() }
        try await akJourneyAwait {
            qzNativeControl("fst.paths.image", in: page.view)?.accessibilityLabel() == "Lead Expert CHOpt path"
        }
        let image = try #require(qzNativeControl("fst.paths.image", in: page.view))
        let viewport = try #require(qzNativeControl("fst.paths.image-viewport", in: page.view) as? NSScrollView)
        try #require(image.window === window && viewport.documentView === image)
        page.view.layoutSubtreeIfNeeded()
        let viewportSize = viewport.contentSize
        let initialHeight = image.frame.height
        #expect(abs(initialHeight - 960) < 1)
        #expect(qzNativeControl("fst.paths.zoom", in: page.view)?.accessibilityLabel() == "Zoom 100 percent")
        _ = try akJourneyBitmap(window, name: "edge-13-15-initial", reachableOnly: true)
        _ = try akJourneyBitmap(window, name: "edge-13-15-initial-viewport", content: viewport)

        try akJourneyPress(try #require(qzNativeControl("fst.paths.zoom-in", in: page.view) as? NSButton))
        try await akJourneyAwait {
            qzNativeControl("fst.paths.zoom", in: page.view)?.accessibilityLabel() == "Zoom 150 percent"
        }
        page.view.layoutSubtreeIfNeeded()
        #expect(viewport.documentView === image)
        #expect(viewport.contentSize == viewportSize)
        #expect(abs(image.frame.height - initialHeight * 1.5) < 1)
        _ = try akJourneyBitmap(window, name: "edge-13-15-zoomed", reachableOnly: true)
        _ = try akJourneyBitmap(window, name: "edge-13-15-zoomed-viewport", content: viewport)

        let difficulty = try #require(qzNativeControl("fst.paths.difficulty", in: page.view) as? NSPopUpButton)
        difficulty.selectItem(withTitle: "Hard")
        try #require(difficulty.selectedItem?.title == "Hard")
        try #require(difficulty.sendAction(difficulty.action, to: difficulty.target))
        try await akJourneyAwait {
            qzNativeControl("fst.paths.image", in: page.view)?.accessibilityLabel() == "Lead Hard CHOpt path"
        }
        let hardImage = try #require(qzNativeControl("fst.paths.image", in: page.view))
        let hardViewport = try #require(qzNativeControl("fst.paths.image-viewport", in: page.view) as? NSScrollView)
        page.view.layoutSubtreeIfNeeded()
        #expect(hardImage !== image && hardViewport.documentView === hardImage)
        #expect(hardViewport.contentSize == viewportSize)
        #expect(abs(hardImage.frame.height - initialHeight) < 1)
        #expect(qzNativeControl("fst.paths.zoom", in: page.view)?.accessibilityLabel() == "Zoom 100 percent")
        _ = try akJourneyBitmap(window, name: "edge-13-15-hard", reachableOnly: true)
        _ = try akJourneyBitmap(window, name: "edge-13-15-hard-viewport", content: hardViewport)

        let mode = try #require(qzNativeControl("fst.paths.view", in: page.view) as? NSPopUpButton)
        mode.selectItem(withTitle: "Text")
        try #require(mode.selectedItem?.title == "Text")
        try #require(mode.sendAction(mode.action, to: mode.target))
        try await akJourneyAwait {
            qzNativeControl("fst.paths.text.Solo_Guitar.hard", in: page.view) != nil
                && qzNativeControl("fst.paths.activation.2", in: page.view) != nil
        }
        let nodes = akJourneyReachableAX(page.view)
        let first = try #require(nodes.firstIndex { $0.id == "fst.paths.activation.1" })
        let second = try #require(nodes.firstIndex { $0.id == "fst.paths.activation.2" })
        #expect(first < second)
        #expect(nodes[first].name == "Activation 1" && nodes[first].value == "Frets green, red, beat 5.50, time 00:02:750, score 123, overdrive 75 percent")
        #expect(nodes[second].name == "Activation 2" && nodes[second].value == "Frets open, beat 11.50, time 00:06:250, score 700, overdrive 30 percent")
        _ = try akJourneyBitmap(window, name: "edge-13-15-text", reachableOnly: true)
    }
}
#endif
