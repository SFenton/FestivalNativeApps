#if os(iOS)
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UIKit
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Fixtures

/// The original schema-2 fixture and an original PNG, with no live service fallback.
private actor UKPathsPaintFixture: HTTPTransport {
    private let text: Data
    private let image: Data
    private var paths: [String] = []

    init(text: Data, image: Data) {
        self.text = text
        self.image = image
    }

    /// - Parameter request: The native viewer's keyless public GET.
    /// - Returns: The publication or the requested validated artifact.
    /// - Throws: An unexpected request, header or generation.
    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: {
                  $0.lowercased().hasPrefix("x-fst-selected-")
              }) != true else { throw FestivalAPIError.invalidResponse }
        if url.path == "/api/publication" {
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":7,"publishedScrapeId":42,
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8), headers: ["X-FST-Publication-Id": "7"])
        }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard query.filter({ $0.name != "appVersion" }) == [URLQueryItem(name: "generationId", value: "fixture-generation")],
              request.value(forHTTPHeaderField: "X-FST-Publication-Id") == nil else {
            Issue.record("Unexpected artifact generation or publication pin: \(url.path), \(url.query ?? "none")")
            throw FestivalAPIError.invalidPublication
        }
        let bytes: Data
        switch url.path {
        case "/api/paths/fixture-pulse/Solo_Guitar/expert/data": bytes = text
        case "/api/paths/fixture-pulse/Solo_Guitar/expert": bytes = image
        default:
            Issue.record("Unexpected artifact request: \(url.path)")
            throw FestivalAPIError.invalidResource
        }
        paths.append(url.path)
        return HTTPResult(status: 200, data: bytes, headers: ["X-FST-Publication-Id": "7"])
    }

    /// - Returns: The actual ordered artifact requests, excluding publication bootstrap.
    func recordedPaths() -> [String] { paths }
}

// MARK: - Hosted painted pixels

@MainActor
@Suite("UIKit Paths painted-pixel regression", .serialized)
struct UKPathsPaintRegressionTests {
    private static let imagePath = "/api/paths/fixture-pulse/Solo_Guitar/expert"
    private static let textPath = "/api/paths/fixture-pulse/Solo_Guitar/expert/data"

    /// The same public GETs as the retired hosted sheet must paint real UIKit text and image.
    @Test func pathSheetPaintsValidatedTextAndImageArtifacts() async throws {
        let song = try song()
        let transport = try UKPathsPaintFixture(text: textFixture(), image: imageFixture())
        let client = try FestivalAPI(
            baseURL: #require(URL(string: "http://127.0.0.1:48123")), transport: transport
        )
        let session = FestivalSession(factory: { client })

        let textSize = CGSize(width: 820, height: 1180)
        let textHost = host(display: .text, size: textSize, song: song, session: session)
        defer {
            textHost.isHidden = true
            textHost.rootViewController = nil
        }
        let textImage = try await loaded(.text, window: textHost, transport: transport)
        let textPixels = try pixels(in: textImage)
        #expect(textPixels.bright > 20)
        #expect(textPixels.green > 10 && textPixels.red > 10)
        #expect(await transport.recordedPaths().contains(Self.textPath))
        let textPane = try #require(view("fst.paths.text.Solo_Guitar.expert", in: textHost))
        let cards = descendants(of: textPane).compactMap { $0 as? UKPathActivationCardView }
        #expect(cards.map(\.accessibilityIdentifier) == ["fst.paths.activation.1", "fst.paths.activation.2"])
        #expect(cards.first?.accessibilityLabel == "Activation 1")
        #expect(cards.first?.accessibilityValue?.contains("beat 5.5") == true)
        #expect(cards.first?.accessibilityValue?.contains("green, red") == true)
        #expect(cards.allSatisfy { $0.accessibilityTraits.contains(.staticText) })
        _ = try png(textImage, filename: "paths-loaded-text.png")
        textHost.isHidden = true
        textHost.rootViewController = nil

        let imageSize = CGSize(width: 390, height: 844)
        let imageHost = host(display: .image, size: imageSize, song: song, session: session)
        defer {
            imageHost.isHidden = true
            imageHost.rootViewController = nil
        }
        let image = try await loaded(.image, window: imageHost, transport: transport)
        let imagePixels = try pixels(in: image)
        #expect(imagePixels.bright > 20)
        #expect(imagePixels.orange > 100)
        #expect(await transport.recordedPaths().contains(Self.imagePath))
        let imageView = try #require(view("fst.paths.image", in: imageHost) as? UIImageView)
        #expect(imageView.image?.size == CGSize(width: 240, height: 180))
        #expect(imageView.accessibilityLabel == "Lead Expert CHOpt path")
        #expect(imageView.accessibilityTraits.contains(.image))
        let viewport = try #require(view("fst.paths.image-viewport", in: imageHost))
        let viewportFrame = viewport.convert(viewport.bounds, to: imageHost)
        let orange = try orangeColumns(in: image)
        let columns = try #require(orange)
        let scale = CGFloat(image.width) / imageSize.width
        let leftMargin = CGFloat(columns.min)
        let rightMargin = CGFloat(image.width - 1 - columns.max)
        #expect(abs(leftMargin - rightMargin) <= 2 * scale, "Margins \(leftMargin) vs \(rightMargin)")
        #expect(abs(leftMargin - viewportFrame.minX * scale) <= 2 * scale)
        #expect(abs(rightMargin - (imageSize.width - viewportFrame.maxX) * scale) <= 2 * scale)
        _ = try png(image, filename: "paths-loaded-image.png")
    }

    /// The real book-pose viewer paints both validated forms, leaving the reported fold clear.
    @Test func bookPosePaintsImageAndTextOnEitherSideOfTheHinge() async throws {
        let size = CGSize(width: 951, height: 669)
        let fold = CGRect(x: 455, y: 0, width: 40, height: size.height)
        let layout = DeviceLayout.resolve(LayoutSignals(
            size: size, widthClass: .regular, verticalBarEdge: .trailing,
            hinge: .partiallyOpen, divisions: [fold]
        ))
        let transport = try UKPathsPaintFixture(text: textFixture(), image: imageFixture())
        let client = try FestivalAPI(
            baseURL: #require(URL(string: "http://127.0.0.1:48123")), transport: transport
        )
        let session = FestivalSession(factory: { client })
        let window = host(display: .image, size: size, song: try song(), session: session, layout: layout)
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        let mounted = await FrameTicker.wait(timeout: 8) {
            window.layoutIfNeeded()
            guard let image = self.view("fst.paths.image", in: window) as? UIImageView,
                  image.image != nil, let text = self.view("fst.paths.text.Solo_Guitar.expert", in: window),
                  self.descendants(of: text).filter({ $0 is UKPathActivationCardView }).count == 2 else { return false }
            return self.opaque(image) && self.opaque(text) && self.descendants(of: window).allSatisfy {
                !($0 is UIActivityIndicatorView)
            }
        }
        let recorded = await transport.recordedPaths()
        try #require(mounted != nil, "The book panes never finished painting: \(recorded)")
        let page = try #require(window.rootViewController as? UKSongPathsViewController)
        let image = try #require(view("fst.paths.image", in: window) as? UIImageView)
        let text = try #require(view("fst.paths.text.Solo_Guitar.expert", in: window))
        let columns = try #require(descendants(of: window).compactMap { $0 as? UKHingeColumnsView }.first {
            $0.stacksAcrossHorizontalFold
        })
        #expect(columns.leadingContent.convert(columns.leadingContent.bounds, to: window).maxX <= fold.minX)
        #expect(columns.trailingContent.convert(columns.trailingContent.bounds, to: window).minX >= fold.maxX)
        #expect(image.convert(image.bounds, to: window).maxX <= fold.minX)
        #expect(text.convert(text.bounds, to: window).minX >= fold.maxX)
        #expect(view("fst.paths.display", in: page.view) == nil)
        let requests = await transport.recordedPaths()
        #expect(requests.contains(Self.imagePath) && requests.contains(Self.textPath))
        let bitmap = try capture(window)
        let scale = CGFloat(bitmap.width) / size.width
        let leading = try #require(bitmap.cropping(to: CGRect(
            x: 0, y: 0, width: (fold.minX - 8) * scale, height: CGFloat(bitmap.height)
        )))
        let trailing = try #require(bitmap.cropping(to: CGRect(
            x: (fold.maxX + 8) * scale, y: 0,
            width: CGFloat(bitmap.width) - (fold.maxX + 8) * scale, height: CGFloat(bitmap.height)
        )))
        let clear = try #require(bitmap.cropping(to: CGRect(
            x: (fold.midX - 4) * scale, y: 0, width: 8 * scale, height: CGFloat(bitmap.height) * 0.8
        )))
        #expect(try pixels(in: leading).orange > 100)
        let trailingPixels = try pixels(in: trailing)
        #expect(trailingPixels.green > 10 && trailingPixels.red > 10)
        let onFold = try pixels(in: clear)
        #expect(onFold.orange + onFold.green + onFold.red == 0, "Content on the fold: \(onFold)")
        _ = try png(bitmap, filename: "paths-book-side-by-side.png")
    }

    // MARK: - Hosting

    /// - Parameters:
    ///   - display: The mode opened by the public Settings default.
    ///   - size: The old hosted sheet's size in points.
    ///   - song: The publication-scoped chart fixture.
    ///   - session: The loopback-only client and its in-process caches.
    ///   - layout: An optional reported Duo window layout.
    /// - Returns: A visible window retaining the real UIKit controller until the caller hides it.
    private func host(
        display: PathDisplayMode, size: CGSize, song: Song, session: FestivalSession,
        layout: DeviceLayout? = nil
    ) -> UIWindow {
        let shell = UKShellState()
        shell.layout = layout ?? DeviceLayout.resolve(LayoutSignals(
            size: size, widthClass: size.width > 768 ? .regular : .compact
        ))
        let context = UKContext(session: session).with { $0.shell = shell }
        let page = UKSongPathsViewController(
            song: song, context: context, instruments: [.lead, .drums], firstInstrument: .lead,
            defaultDisplay: display, warnAboutKaraoke: false,
            coverage: layout.map(SongPathsPolicy.coverage) ?? .sheet
        )
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.backgroundColor = .black
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = page
        window.makeKeyAndVisible()
        page.view.setNeedsLayout()
        page.view.layoutIfNeeded()
        return window
    }

    /// Waits for the real view, then for its native fade to finish before sampling its pixels.
    ///
    /// - Parameters:
    ///   - display: The public artifact that must reach the pane.
    ///   - window: The live, retained UIKit host.
    /// - Returns: The composited window, at 2x, after the content paints.
    /// - Throws: No mounted content or no rendered bitmap.
    private func loaded(_ display: PathDisplayMode, window: UIWindow, transport: UKPathsPaintFixture) async throws -> CGImage {
        let mounted = await FrameTicker.wait(timeout: 8) {
            window.layoutIfNeeded()
            switch display {
            case .text:
                guard let pane = self.view("fst.paths.text.Solo_Guitar.expert", in: window) else { return false }
                return self.descendants(of: pane).filter { $0 is UKPathActivationCardView }.count == 2
            case .image:
                let image = self.view("fst.paths.image", in: window) as? UIImageView
                return image?.image != nil
            }
        }
        let paths = await transport.recordedPaths()
        let ids = descendants(of: window).compactMap(\.accessibilityIdentifier)
        try #require(mounted != nil, "Validated \(display.label) path never mounted: \(paths), \(ids)")
        try await Task.sleep(for: .milliseconds(350))
        return try capture(window)
    }

    /// - Parameter window: The live, retained UIKit host.
    /// - Returns: Its composited bitmap at 2x with the native layer hierarchy.
    /// - Throws: An unavailable rendered bitmap.
    private func capture(_ window: UIWindow) throws -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: format)
        let image = renderer.image { context in
            window.layoutIfNeeded()
            window.layer.render(in: context.cgContext)
        }
        return try #require(image.cgImage)
    }

    /// - Parameter view: The mounted content at the start of a native fade.
    /// - Returns: Whether it and every ancestor have finished becoming opaque.
    private func opaque(_ view: UIView) -> Bool {
        var current: UIView? = view
        while let view = current {
            if view.alpha < 0.99 { return false }
            current = view.superview
        }
        return true
    }

    /// - Parameters:
    ///   - identifier: The exact production accessibility identifier.
    ///   - root: The hosted UIKit subtree.
    /// - Returns: The mounted view, including the root.
    private func view(_ identifier: String, in root: UIView) -> UIView? {
        if root.accessibilityIdentifier == identifier { return root }
        return root.subviews.lazy.compactMap { view(identifier, in: $0) }.first
    }

    /// - Parameter root: The hosted UIKit subtree.
    /// - Returns: All descendants in native hierarchy order.
    private func descendants(of root: UIView) -> [UIView] {
        root.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    // MARK: - Pixel and fixture helpers

    /// - Returns: The exact catalogue identity and path generation used by the public fixture.
    /// - Throws: Invalid local song fixture.
    private func song() throws -> Song {
        try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture-pulse","title":"Fixture Pulse","artist":"Synthetic Quartet",
         "pathArtifactGenerationId":"fixture-generation"}
        """.utf8))
    }

    /// - Returns: The checked-in synthetic schema-2 path used by the retired hosted regression.
    /// - Throws: An unreadable fixture.
    private func textFixture() throws -> Data {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try Data(contentsOf: root.appendingPathComponent("contracts/fixtures/path-demo.json"))
    }

    /// - Returns: The same 240x180 solid-orange PNG as the retired hosted regression.
    /// - Throws: No local image context or PNG encoder.
    private func imageFixture() throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: 240, height: 180, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0.95, green: 0.42, blue: 0.05, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 240, height: 180))
        let image = try #require(context.makeImage())
        let bytes = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(bytes, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        try #require(CGImageDestinationFinalize(destination))
        return bytes as Data
    }

    /// - Parameters:
    ///   - image: The rendered UIKit window at its actual backing scale.
    ///   - filename: The retired regression's deterministic evidence name.
    /// - Returns: PNG bytes from the real capture, optionally retained outside the worktree.
    /// - Throws: No PNG encoder or an explicitly requested output-write failure.
    private func png(_ image: CGImage, filename: String) throws -> Data {
        let bytes = try #require(UIImage(cgImage: image).pngData())
        if let directory = ProcessInfo.processInfo.environment["FST_PATH_RENDER_OUT"] {
            try bytes.write(to: URL(fileURLWithPath: directory, isDirectory: true).appendingPathComponent(filename),
                            options: .atomic)
        }
        return bytes
    }

    /// - Parameter image: The rendered UIKit window.
    /// - Returns: Counts sampled every fourth pixel, like the retired native snapshot helper.
    /// - Throws: An unavailable normalized UIKit bitmap.
    private func pixels(in image: CGImage) throws -> (bright: Int, green: Int, red: Int, orange: Int) {
        var counts = (bright: 0, green: 0, red: 0, orange: 0)
        try samples(image, xStride: 4, yStride: 4) { _, _, r, g, b in
            if min(r, g, b) > 0.7 { counts.bright += 1 }
            if g > 0.55 && g > r * 1.4 && g > b * 1.2 { counts.green += 1 }
            if r > 0.55 && r > g * 1.5 && r > b * 1.4 { counts.red += 1 }
            if r > 0.7 && g > 0.25 && g < 0.6 && b < 0.25 { counts.orange += 1 }
        }
        return counts
    }

    /// - Parameter image: The rendered UIKit image mode.
    /// - Returns: The leftmost and rightmost orange columns in rows spanning the chart, not small glyphs.
    /// - Throws: An unavailable normalized UIKit bitmap.
    private func orangeColumns(in image: CGImage) throws -> (min: Int, max: Int)? {
        var bounds: (min: Int, max: Int)?
        var rows: [Int: (min: Int, max: Int, count: Int)] = [:]
        try samples(image, xStride: 1, yStride: 8) { x, y, r, g, b in
            guard r > 0.7, g > 0.25, g < 0.6, b < 0.25 else { return }
            let row = rows[y]
            rows[y] = (row?.min ?? x, x, (row?.count ?? 0) + 1)
        }
        for row in rows.values where row.count > 100 {
            bounds = (min(bounds?.min ?? row.min, row.min), max(bounds?.max ?? row.max, row.max))
        }
        return bounds
    }

    /// Normalizes UIKit's capture to top-left RGBA so layout and pixel coordinates agree.
    ///
    /// - Parameters:
    ///   - image: The rendered UIKit window.
    ///   - xStride: Horizontal sample interval in pixels.
    ///   - yStride: Vertical sample interval in pixels.
    ///   - visit: Every pixel's coordinates and unpremultiplied sRGB components.
    /// - Throws: An unavailable normalized UIKit bitmap.
    private func samples(
        _ image: CGImage, xStride: Int, yStride: Int,
        _ visit: (Int, Int, CGFloat, CGFloat, CGFloat) -> Void
    ) throws {
        let width = image.width, height = image.height
        let rowBytes = width * 4
        var bytes = [UInt8](repeating: 0, count: rowBytes * height)
        let drawn = bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: rowBytes, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        try #require(drawn, "Could not normalize the rendered UIKit bitmap")
        for y in stride(from: 0, to: height, by: yStride) {
            for x in stride(from: 0, to: width, by: xStride) {
                let index = y * rowBytes + x * 4
                let opacity = CGFloat(bytes[index + 3]) / 255
                guard opacity > 0 else { continue }
                visit(x, y, CGFloat(bytes[index]) / (255 * opacity),
                      CGFloat(bytes[index + 1]) / (255 * opacity),
                      CGFloat(bytes[index + 2]) / (255 * opacity))
            }
        }
    }
}
#endif
