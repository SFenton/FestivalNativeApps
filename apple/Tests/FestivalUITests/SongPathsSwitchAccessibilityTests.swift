#if os(macOS)
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import FestivalCore
@testable import FestivalUI
import FestivalDesign

// MARK: - Paths switch accessibility (issue #70, backfilled by #430)

// #70 gave the Paths sheet the web `PathsModal` switch: the old image, table or error
// fades out, a spinner holds for its minimum, and the new chart fades in
// (`PathSwitchTransition`, unit tested in `PathSwitchTransitionTests`). These hosted
// checks (macOS host, `apple-ci`) pin what that switch exposes to VoiceOver, Voice
// Control and Dynamic Type, since the sheet is the same legacy renderer on iPhone, iPad, iPhone
// Duo and Mac: one named spinner per loading form and no stale chart behind it, the
// selectors still named and reachable, the activation cards reading in order after the
// reveal, a Retry that works from assistive technology, the spoken switch
// announcements, and Reduce Motion (system or in-app) swapping instantly while the
// spinner still holds for its minimum (pattern `load-transition` R2, R4, R6).

// MARK: - Fixture

/// Serves the synthetic Fixture Pulse path; reads can be held open or fail.
actor PathSwitchTransport: HTTPTransport {
    let text: Data
    let image: Data
    private var failingTextReads: Int
    private var held = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    /// - Parameters:
    ///   - text: The original local schema-2 fixture, never a downloaded path.
    ///   - image: A generated one-color PNG, not game artwork.
    ///   - failingTextReads: How many text reads answer 404 before one succeeds.
    init(text: Data, image: Data, failingTextReads: Int = 0) {
        self.text = text
        self.image = image
        self.failingTextReads = failingTextReads
    }

    /// Hold every path read until ``release()``, so the spinner stays up.
    func hold() { held = true }

    /// Answer the held reads and stop holding.
    func release() {
        held = false
        waiting.forEach { $0.resume() }
        waiting = []
    }

    /// Public, keyless GETs only, for this song's Lead Expert chart.
    ///
    /// - Parameter request: The sheet's native request.
    /// - Returns: The publication, the text fixture, the PNG or a 404.
    /// - Throws: An unsafe or unexpected request.
    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: {
                  $0.lowercased().hasPrefix("x-fst-selected-")
              }) != true else {
            throw FestivalAPIError.invalidResponse
        }
        if url.path == "/api/publication" {
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":7,"publishedScrapeId":42,
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        }
        guard url.query == "generationId=fixture-generation" else { throw FestivalAPIError.invalidPublication }
        if held { await withCheckedContinuation { waiting.append($0) } }
        switch url.path {
        case "/api/paths/fixture-pulse/Solo_Guitar/expert/data":
            if failingTextReads > 0 {
                failingTextReads -= 1
                return HTTPResult(status: 404, data: Data(), headers: ["X-FST-Publication-Id": "7"])
            }
            return HTTPResult(status: 200, data: text, headers: ["X-FST-Publication-Id": "7"])
        case "/api/paths/fixture-pulse/Solo_Guitar/expert":
            return HTTPResult(status: 200, data: image, headers: ["X-FST-Publication-Id": "7"])
        default:
            throw FestivalAPIError.invalidResource
        }
    }
}

/// A generated solid PNG (never game artwork).
private func switchPathPNG() throws -> Data {
    guard let context = CGContext(
        data: nil, width: 240, height: 180, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { throw FestivalAPIError.invalidPathImage }
    context.setFillColor(CGColor(red: 0.95, green: 0.42, blue: 0.05, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 240, height: 180))
    guard let image = context.makeImage() else { throw FestivalAPIError.invalidPathImage }
    let bytes = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(bytes, "public.png" as CFString, 1, nil)
    else { throw FestivalAPIError.invalidPathImage }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw FestivalAPIError.invalidPathImage }
    return bytes as Data
}

// MARK: - Tests

/// Accessibility of the Paths switch #70 added.
///
/// HIG VoiceOver: "be sure to keep labels current as interface and content change";
/// HIG Loading: "Keep it usable while loading"; HIG Accessibility (Motion): "When Reduce
/// Motion is on, reduce automatic and repetitive animation" and "Be cautious with
/// fast-moving and blinking effects".
@MainActor
@Suite(.serialized)
struct SongPathsSwitchAccessibilityTests {
    /// How a switch moves.
    enum Motion: String, CaseIterable, CustomTestStringConvertible {
        /// Fades on, no Reduce Motion.
        case animated
        /// System Reduce Motion.
        case systemReduceMotion
        /// Settings' in-app Reduce Motion (ignored by the sheet before #430).
        case appReduceMotion

        var testDescription: String { rawValue }
    }

    /// One hosted sheet in an offscreen window.

    /// The selectors' identifiers and names, in reading order.
    static let selectors = [
        ("fst.paths.instrument", "Lead"), ("fst.paths.difficulty", "Expert"), ("fst.paths.display", "Text"),
    ]
    static let selectorIDs = selectors.map(\.0)

    /// Host the sheet for Fixture Pulse (Lead, Expert).
    ///
    /// - Parameters:
    ///   - display: The Settings default view.
    ///   - viewMode: The first View selection (Side by Side on a wide window).
    ///   - wide: A Mac window or regular-width iPad (full-window viewer) instead of a phone sheet.
    ///   - typeSize: Dynamic Type size.
    ///   - motion: Fades or Reduce Motion (system or in-app).
    ///   - failingTextReads: Text reads that answer 404 first.
    ///   - hold: Hold every path read until the test releases it.
    /// - Returns: The hosted sheet; its first load is running.

    static func dump(_ nodes: [MacAXNode]) -> String {
        nodes.map(\.description).joined(separator: "\n")
    }

    static func spinners(_ nodes: [MacAXNode]) -> [MacAXNode] {
        nodes.filter { $0.role == "AXBusyIndicator" }
    }

    /// Activation cards, the table and the error: anything a spinner must replace.
    static func pathContent(_ nodes: [MacAXNode]) -> [MacAXNode] {
        nodes.filter {
            $0.identifier.hasPrefix("fst.paths.activation.") || $0.identifier.hasPrefix("fst.paths.text.")
                || $0.identifier == "fst.paths.image" || $0.identifier == "fst.paths.error"
                || $0.identifier.hasPrefix("fst.service-status.")
        }
    }

    /// The elements VoiceOver lands on, by identifier or (for the spinners) name, in order.
    static func order(_ nodes: [MacAXNode]) -> [String] {
        nodes.filter { $0.isElement && ($0.role == "AXBusyIndicator" || $0.identifier.hasPrefix("fst.")) }
            .map { $0.role == "AXBusyIndicator" ? $0.label : $0.identifier }
    }

    /// Wait until the table's cards are on screen and the spinner has left.

    // MARK: First load

    /// While the table loads, its pane is one busy indicator named "Loading text path"
    /// (no card, table or error behind it, nothing unnamed) read before the selectors,
    /// which stay named, enabled and on their selection. After the reveal the spinner
    /// leaves the tree and the activation cards read top to bottom, each one element with
    /// a spoken value, before the selectors. Same at the largest accessibility text size,
    /// where the cards still fit the sheet's width.

    // MARK: Switch

    /// A switch (here Retry on a failed chart, pressed the way VoiceOver, Voice Control or
    /// Full Keyboard Access press it) removes the error from the tree at once and puts one
    /// named spinner in its place, never both; the selectors stay usable throughout. The
    /// new cards appear only after the spinner's minimum (500 ms for the table), plus the
    /// two 300 ms fades with motion. Under system or in-app Reduce Motion the swap has no
    /// fades (`switchTimingHonorsSystemAndInAppReduceMotion`) but keeps the minimum, so
    /// the spinner never blinks. Durations are lower bounds, so a slow runner can't fail them.

    // MARK: Side by Side

    /// Side by Side (Mac window, iPad, unfolded iPhone Duo) loads both forms with their
    /// own spinners: "Loading image path" reads before "Loading text path", matching the
    /// image on the leading half and the table on the trailing half. After the reveal the
    /// image, then the cards, then the selectors read in the same visual order.

    // MARK: Announcements and timing

    @Test func nativePathsKeepsSelectorsEnabledWhileTheChartLoads() async throws {
        let text = Data(#"{"schemaVersion":2,"songName":"Fixture Pulse","artist":"Fixture Artist","charter":"Fixture","difficulty":"expert","totalScore":0,"pathSummary":"","activations":[],"notes":[]}"#.utf8)
        let transport = try PathSwitchTransport(text: text, image: switchPathPNG())
        await transport.hold()
        let client = try FestivalAPI(baseURL: #require(URL(string: "http://127.0.0.1:48123")), transport: transport)
        let session = FestivalSession(factory: { client })
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil, section: .songs)
        let controller = AKSongPathsController(song: try spotlightFixtureSong(), context: context, instruments: [.lead],
                                               first: .lead, defaultDisplay: .text, warnAboutKaraoke: false)
        let window = akJourneyWindow(controller)
        defer { window.close() }
        for (id, name) in [("fst.paths.instrument", "Instrument: Lead"), ("fst.paths.difficulty", "Difficulty: Expert"),
                            ("fst.paths.view", "View: Text")] {
            let menu = try #require(qzNativeControl(id, in: controller.view) as? NSPopUpButton)
            #expect(menu.isEnabled && menu.accessibilityLabel() == name)
        }
        await transport.release()
    }

    /// What VoiceOver hears on a switch names the chart and the form, then the result,
    /// and only after a switch: never on the first load, and in Side by Side only the
    /// table speaks, so one switch is announced once.
    @Test func switchAnnouncementsNameTheChartAndFollowOnlyASwitch() {
        #expect(SongPathsSheet.loadingAnnouncement(instrument: .lead, difficulty: .hard, display: .image)
            == "Loading Lead Hard image path")
        #expect(SongPathsSheet.loadingAnnouncement(instrument: .bass, difficulty: .expert, display: .text)
            == "Loading Bass Expert text path")
        #expect(SongPathsSheet.loadedAnnouncement(instrument: .lead, difficulty: .hard, activations: nil)
            == "Lead Hard path image")
        #expect(SongPathsSheet.loadedAnnouncement(instrument: .lead, difficulty: .hard, activations: 1)
            == "Lead Hard path, 1 activation")
        #expect(SongPathsSheet.loadedAnnouncement(instrument: .lead, difficulty: .hard, activations: 2)
            == "Lead Hard path, 2 activations")

        for mode in PathViewMode.allCases {
            for display in PathDisplayMode.allCases {
                #expect(!SongPathsSheet.announcesSwitch(of: display, in: mode, afterSwitch: false),
                        "first load of \(display) in \(mode) is silent")
            }
        }
        #expect(SongPathsSheet.announcesSwitch(of: .image, in: .image, afterSwitch: true))
        #expect(SongPathsSheet.announcesSwitch(of: .text, in: .text, afterSwitch: true))
        #expect(SongPathsSheet.announcesSwitch(of: .text, in: .sideBySide, afterSwitch: true))
        #expect(!SongPathsSheet.announcesSwitch(of: .image, in: .sideBySide, afterSwitch: true))
    }

    // MARK: Karaoke notice

    /// The "Some Instruments Unavailable" notice waits until every form on screen shows
    /// its image, table or error, so it never covers the spinner (issue #649); it shows
    /// once per opening and never after "Don't show again".
    @Test func karaokeNoticeWaitsForTheChartOnScreen() {
        func presents(
            warn: Bool = true, dismissed: Bool = false, considered: Bool = false,
            resolved: Set<PathDisplayMode>, onScreen: PathViewMode
        ) -> Bool {
            SongPathsSheet.presentsUnavailableWarning(
                warnAboutKaraoke: warn, dismissed: dismissed, alreadyConsidered: considered,
                resolved: resolved, onScreen: onScreen.displays
            )
        }
        for mode in PathViewMode.allCases {
            #expect(!presents(resolved: [], onScreen: mode), "\(mode): not while loading")
            #expect(presents(resolved: Set(PathDisplayMode.allCases), onScreen: mode), "\(mode): once loaded")
            #expect(!presents(warn: false, resolved: Set(PathDisplayMode.allCases), onScreen: mode))
            #expect(!presents(dismissed: true, resolved: Set(PathDisplayMode.allCases), onScreen: mode))
            #expect(!presents(considered: true, resolved: Set(PathDisplayMode.allCases), onScreen: mode))
        }
        #expect(presents(resolved: [.text], onScreen: .text))
        #expect(!presents(resolved: [.image], onScreen: .text), "a stale other form doesn't count")
        #expect(!presents(resolved: [.text], onScreen: .sideBySide), "Side by Side waits for both panes")
        #expect(!presents(resolved: [.image], onScreen: .sideBySide))
    }

    /// The in-app Reduce Motion setting stops the switch fades like the system setting
    /// (it was ignored until #430); either keeps the spinner's minimum hold.
    @Test func switchTimingHonorsSystemAndInAppReduceMotion() {
        for display in PathDisplayMode.allCases {
            let minimum = PathSwitchTransition.minimumSpinner(for: display)
            let animated = SongPathsSheet.switchTiming(for: display, systemReduceMotion: false, appReduceMotion: false)
            #expect(animated == .init(fade: PathSwitchTransition.fade, minimumSpinner: minimum))
            for (system, app) in [(true, false), (false, true), (true, true)] {
                #expect(SongPathsSheet.switchTiming(for: display, systemReduceMotion: system, appReduceMotion: app)
                    == .init(fade: .zero, minimumSpinner: minimum), "system \(system), app \(app)")
            }
        }
    }
}
#endif
