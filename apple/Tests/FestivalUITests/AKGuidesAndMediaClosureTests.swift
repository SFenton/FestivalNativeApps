#if os(macOS)
import AppKit
import FestivalAppSupport
import Foundation
import ImageIO
import QuartzCore
import Testing
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Paths fixtures

/// Only named path reads are intercepted; catalogue and publication remain on loopback.
private actor AKPathsClosureTransport: HTTPTransport {
    private let upstream = URLSessionHTTPTransport()
    private let image: Data
    private let text: Data
    private var held: Set<String> = []
    private var failures: Set<String> = []
    private var pending: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var counts: [String: Int] = [:]
    private var waiters: [String: [Int: [CheckedContinuation<Void, Never>]]] = [:]

    init(image: Data, text: Data) {
        self.image = image
        self.text = text
    }

    func hold(_ key: String) { held.insert(key) }
    func fail(_ key: String) { failures.insert(key) }
    func recover(_ key: String) { failures.remove(key) }
    func count(_ key: String) -> Int { counts[key, default: 0] }

    func release(_ key: String) {
        held.remove(key)
        pending.removeValue(forKey: key)?.forEach { $0.resume() }
    }

    func releaseAll() { for key in held { release(key) } }

    func wait(_ key: String, count: Int) async {
        if counts[key, default: 0] >= count { return }
        await withCheckedContinuation { waiters[key, default: [:]][count, default: []].append($0) }
    }

    func cancelWaiters() {
        for group in waiters.values { for list in group.values { list.forEach { $0.resume() } } }
        waiters.removeAll()
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: { $0.lowercased().hasPrefix("x-fst-selected-") }) != true
        else { throw FestivalAPIError.forbiddenRequestHeader }
        let key = url.path
        guard key.hasPrefix("/api/paths/fixture-pulse/") else { return try await upstream.send(request) }
        counts[key, default: 0] += 1
        let thresholds = waiters[key]?.keys.filter { $0 <= counts[key, default: 0] } ?? []
        for threshold in thresholds { waiters[key]?.removeValue(forKey: threshold)?.forEach { $0.resume() } }
        if held.contains(key) { await withCheckedContinuation { pending[key, default: []].append($0) } }
        if failures.contains(key) { return HTTPResult(status: 503, data: Data()) }
        var data = key.hasSuffix("/data") ? text : image
        if key.hasSuffix("/data"), let difficulty = url.pathComponents.dropLast().last, difficulty != "expert" {
            guard var payload = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw FestivalAPIError.invalidPathData
            }
            payload["difficulty"] = difficulty
            data = try JSONSerialization.data(withJSONObject: payload)
        }
        return HTTPResult(status: 200, data: data,
                          headers: ["X-FST-Publication-Id": "7"])
    }
}

@MainActor
private func akPathsClosureTransport() throws -> AKPathsClosureTransport {
    let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("contracts/fixtures/path-demo.json")
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let context = try #require(CGContext(data: nil, width: 96, height: 60, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(red: 1, green: 0.38, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 96, height: 60))
    let image = try #require(context.makeImage())
    let bytes = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(bytes, "public.png" as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    try #require(CGImageDestinationFinalize(destination))
    return try AKPathsClosureTransport(image: bytes as Data, text: Data(contentsOf: fixture))
}

@MainActor
private func akPathsClosureSession(_ transport: AKPathsClosureTransport) async throws -> FestivalSession {
    let origin = try await RivalsMockService.shared.baseURL()
    let api = try FestivalAPI(baseURL: origin, transport: transport)
    return FestivalSession(factory: { api }, selectionStorage: nil)
}

@MainActor
private func akPathsClosurePage(_ session: FestivalSession, _ mode: PathDisplayMode,
                                reduceMotion: Bool = true) async throws -> AKSongPathsController {
    let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
    let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil,
                            visibleInstruments: [.lead, .bass])
    return AKSongPathsController(song: song, context: context, instruments: [.lead, .bass], first: .lead,
                                 defaultDisplay: mode, warnAboutKaraoke: false, reduceMotion: { reduceMotion })
}

@MainActor
private func akPathsClosureView(_ root: NSView, _ id: String) -> NSView? {
    root.layoutSubtreeIfNeeded()
    return qzNativeControl(id, in: root)
}

@MainActor
private func akPathsClosureSpinner(_ root: NSView) -> [String] {
    let own = (root as? NSProgressIndicator).flatMap { $0.isHiddenOrHasHiddenAncestor ? nil : $0.accessibilityLabel() }
    return (own.map { [$0] } ?? []) + root.subviews.flatMap(akPathsClosureSpinner)
}

@MainActor
private func akPathsClosureLoading(_ root: NSView) -> NSView? {
    if let indicator = root as? NSProgressIndicator, indicator.accessibilityLabel() == "Loading text path" {
        return indicator.superview?.superview
    }
    return root.subviews.lazy.compactMap(akPathsClosureLoading).first
}

@MainActor
private func akPathsClosureWait(_ transport: AKPathsClosureTransport, _ key: String, _ count: Int) async throws {
    var reached = false
    let task = Task { @MainActor in await transport.wait(key, count: count); reached = true }
    defer { task.cancel(); Task { await transport.cancelWaiters() } }
    try await akJourneyAwait { reached }
    #expect(await transport.count(key) >= count)
}

@MainActor
private func akPathsClosureMenu(_ root: NSView, _ id: String, _ index: Int) throws -> NSPopUpButton {
    let menu = try #require(akPathsClosureView(root, id) as? NSPopUpButton)
    menu.selectItem(at: index)
    try #require(menu.sendAction(menu.action, to: menu.target))
    return menu
}

// MARK: - Native Paths

@MainActor
@Suite(.serialized)
struct AKGuidesAndMediaClosureTests {
    @Test func pathsSizesItsStandaloneSheetAndFollowsOnlyTheSuppliedParent() async throws {
        let transport = try akPathsClosureTransport()
        let page = try await akPathsClosurePage(akPathsClosureSession(transport), .image)
        #expect(page.preferredContentSize == NSSize(width: 560, height: 480))
        page.preferredContentSize = NSSize(width: 400, height: 300)
        #expect(page.preferredContentSize == NSSize(width: 560, height: 480))
        page.preferredContentSize = NSSize(width: 1280, height: 748)
        #expect(page.preferredContentSize == NSSize(width: 1280, height: 748))
        let window = akJourneyWindow(page, size: CGSize(width: 480, height: 480))
        defer { window.close() }
        #expect(page.preferredContentSize == NSSize(width: 560, height: 480))
        window.setContentSize(NSSize(width: 480, height: 480))
        page.view.frame = CGRect(origin: .zero, size: CGSize(width: 480, height: 480))
        page.view.layoutSubtreeIfNeeded()
        #expect(page.view.bounds.size == NSSize(width: 560, height: 480))
    }

    @Test(arguments: [false, true])
    func pathsReadsCloseSelectorsSpinnerAndCardsInStableNativeOrder(reduceMotion: Bool) async throws {
        let transport = try akPathsClosureTransport()
        let path = "/api/paths/fixture-pulse/Solo_Guitar/expert/data"
        await transport.hold(path)
        defer { Task { await transport.releaseAll() } }
        let page = try await akPathsClosurePage(akPathsClosureSession(transport), .text, reduceMotion: reduceMotion)
        let window = akJourneyWindow(page, size: CGSize(width: 480, height: 520))
        defer { window.close() }
        window.setContentSize(NSSize(width: 480, height: 520))
        page.view.frame = CGRect(origin: .zero, size: CGSize(width: 480, height: 520))
        page.view.layoutSubtreeIfNeeded()
        try await akPathsClosureWait(transport, path, 1)
        #expect(akPathsClosureSpinner(page.view) == ["Loading text path"])
        let loading = akJourneyAX(page.view)
        let ids = ["fst.paths.close", "fst.paths.instrument", "fst.paths.difficulty", "fst.paths.view"]
        let indices = try ids.map { id in try #require(loading.firstIndex { $0.id == id }) }
        let spinner = try #require(loading.firstIndex { $0.name == "Loading text path" && $0.role == "AXBusyIndicator" })
        #expect(indices == indices.sorted() && indices[3] < spinner)
        let close = try #require(akPathsClosureView(page.view, ids[0]))
        let menus = try ids.dropFirst().map { try #require(akPathsClosureView(page.view, $0) as? NSPopUpButton) }
        #expect(close.frame.height >= 28)
        #expect(menus.allSatisfy { $0.isEnabled && $0.frame.height >= 28 })
        #expect(menus.map { $0.accessibilityLabel() } == ["Instrument: Lead", "Difficulty: Expert", "View: Text"])
        #expect(close.convert(close.bounds, to: page.view).maxY >= menus[0].convert(menus[0].bounds, to: page.view).maxY - 1)
        #expect(akJourneyNamedControls(loading).isEmpty)
        await transport.release(path)
        try await akJourneyAwait { akPathsClosureView(page.view, "fst.paths.activation.2") != nil }
        let loaded = akJourneyAX(page.view)
        let first = try #require(loaded.firstIndex { $0.id == "fst.paths.activation.1" })
        let second = try #require(loaded.firstIndex { $0.id == "fst.paths.activation.2" })
        let view = try #require(loaded.firstIndex { $0.id == "fst.paths.view" })
        #expect(view < first && first < second)
        #expect(loaded[first].name == "Activation 1" && loaded[first].value.contains("green, red"))
        #expect(loaded[second].value.contains("score 700"))
    }

    @Test func pathsLatestDifficultyWinsAndModeSwitchKeepsTheImagePane() async throws {
        let transport = try akPathsClosureTransport()
        let image = "/api/paths/fixture-pulse/Solo_Guitar/expert"
        let expert = image + "/data"
        let hard = "/api/paths/fixture-pulse/Solo_Guitar/hard/data"
        await transport.hold(expert)
        await transport.hold(hard)
        defer { Task { await transport.releaseAll() } }
        let page = try await akPathsClosurePage(akPathsClosureSession(transport), .text)
        let window = akJourneyWindow(page, size: CGSize(width: 1000, height: 700))
        defer { window.close() }
        try await akPathsClosureWait(transport, expert, 1)
        _ = try akPathsClosureMenu(page.view, "fst.paths.difficulty", 2)
        try await akPathsClosureWait(transport, hard, 1)
        #expect(akPathsClosureView(page.view, "fst.paths.text.Solo_Guitar.expert") == nil)
        await transport.release(hard)
        try await akJourneyAwait { akPathsClosureView(page.view, "fst.paths.text.Solo_Guitar.hard") != nil }
        #expect(akPathsClosureView(page.view, "fst.paths.text.Solo_Guitar.hard") != nil)
        #expect(akPathsClosureView(page.view, "fst.paths.activation.2") != nil)
        await transport.release(expert)
        #expect(akPathsClosureView(page.view, "fst.paths.text.Solo_Guitar.expert") == nil)
        _ = try akPathsClosureMenu(page.view, "fst.paths.difficulty", 3)
        try await akJourneyAwait { akPathsClosureView(page.view, "fst.paths.text.Solo_Guitar.expert") != nil }
        _ = try akPathsClosureMenu(page.view, "fst.paths.view", 2)
        try await akJourneyAwait { akPathsClosureView(page.view, "fst.paths.image") != nil }
        let original = try #require(akPathsClosureView(page.view, "fst.paths.image"))
        _ = try akPathsClosureMenu(page.view, "fst.paths.view", 0)
        #expect(akPathsClosureView(page.view, "fst.paths.image") === original)
        #expect(await transport.count(image) == 1)
        _ = try akPathsClosureMenu(page.view, "fst.paths.view", 2)
        #expect(akPathsClosureView(page.view, "fst.paths.image") === original)
        #expect(await transport.count(image) == 1)
    }

    @Test(arguments: [false, true])
    func pathsRetryLoadsOnlyTheFailedPaneAndCentersANarrowImage(reduceMotion: Bool) async throws {
        let transport = try akPathsClosureTransport()
        let image = "/api/paths/fixture-pulse/Solo_Guitar/expert"
        let text = image + "/data"
        await transport.fail(text)
        let page = try await akPathsClosurePage(akPathsClosureSession(transport), .image, reduceMotion: reduceMotion)
        let window = akJourneyWindow(page, size: CGSize(width: 1000, height: 700))
        defer { window.close() }
        try await akJourneyAwait { akPathsClosureView(page.view, "fst.paths.image") != nil }
        let picture = try #require(akPathsClosureView(page.view, "fst.paths.image"))
        let bitmap = try nativeHostedImage(picture)
        let scale = CGFloat(bitmap.width) / picture.bounds.width
        let fixtureWidth = 96 * scale
        let left = Int(((CGFloat(bitmap.width) - fixtureWidth) / 2 - 8).rounded())
        let right = Int(((CGFloat(bitmap.width) + fixtureWidth) / 2 + 8).rounded())
        let pixels = NSBitmapImageRep(cgImage: bitmap)
        let orange: (Int) -> Bool = { x in
            for y in stride(from: 0, to: bitmap.height, by: 4) {
                guard let color = pixels.colorAt(x: x, y: y) else { continue }
                if color.redComponent > 0.85 && color.greenComponent > 0.3
                    && color.greenComponent < 0.55 && color.blueComponent < 0.22 { return true }
            }
            return false
        }
        #expect(!orange(left) && !orange(right))
        #expect(orange(bitmap.width / 2))
        _ = try akPathsClosureMenu(page.view, "fst.paths.view", 2)
        try await akJourneyAwait { akPathsClosureView(page.view, "fst.paths.error") != nil }
        let failed = try #require(akPathsClosureView(page.view, "fst.paths.error"))
        let retry = try #require(failed.subviews.flatMap { $0.subviews }.compactMap { $0 as? NSButton }.first { $0.title == "Retry" })
        await transport.recover(text)
        await transport.hold(text)
        page.view.wantsLayer = true
        let clock = try #require(page.view.layer)
        clock.timeOffset = clock.convertTime(CACurrentMediaTime(), from: nil)
        clock.speed = 0
        retry.performClick(nil)
        try await akPathsClosureWait(transport, text, 2)
        #expect(akPathsClosureView(page.view, "fst.paths.image") === picture)
        #expect(await transport.count(image) == 1)
        #expect(akPathsClosureSpinner(page.view) == ["Loading text path"])
        if !reduceMotion {
            try await akJourneyAwait { akPathsClosureLoading(page.view)?.layer?.animation(forKey: "fst.paths.fade") != nil }
        } else {
            #expect(akPathsClosureLoading(page.view)?.layer?.animation(forKey: "fst.paths.fade") == nil)
        }
        await transport.release(text)
        try await akJourneyAwait { akPathsClosureView(page.view, "fst.paths.activation.2") != nil }
        #expect(akPathsClosureView(page.view, "fst.paths.image") === picture)
        #expect(await transport.count(image) == 1)
    }
}
#endif
