import UIKit
import XCTest

/// UIKit Songs section headers over the loopback fixture artwork.
final class UKSongsSectionHeaderPaintJourneyTests: XCTestCase {
    private static let fixtureService = ProcessInfo.processInfo.environment["FST_SONGS_SCROLL_FIXTURE_URL"]
        ?? ProcessInfo.processInfo.environment["FST_FIXTURE_URL"]
        ?? "http://127.0.0.1:8765"

    /// Decorated headings reveal artwork; both accessibility settings use an opaque
    /// heading surface while keeping the one native heading legible at its live pin edge.
    @MainActor
    func testPinnedHeadingPaintAndAccessibilityFallbacks() throws {
        continueAfterFailure = false
        guard #available(iOS 26.0, *) else {
            throw XCTSkip("The decorated pinned heading is the iOS 26+ path.")
        }

        let decorated = try captureHeading(lessTransparency: false, moreContrast: false, mode: "decorated")
        let flat = try captureHeading(
            lessTransparency: false, moreContrast: false, mode: "flat backdrop", flatBackdrop: true
        )
        XCTAssertEqual(decorated.frame, flat.frame, "Change the backdrop, not the heading geometry")
        let changedPixels = zip(decorated.pixels, flat.pixels).enumerated().count { offset, pixel in
            offset % 4 != 3 && abs(Int(pixel.0) - Int(pixel.1)) >= 8
        }
        XCTAssertGreaterThan(
            Double(changedPixels) / Double(decorated.pixels.count / 4 * 3), 0.5,
            "The same heading should reveal the changed backdrop over most of its non-glyph area"
        )

        for mode in [
            (true, false, "Reduce Transparency"),
            (false, true, "Increase Contrast"),
        ] {
            let opaque = try captureHeading(
                lessTransparency: mode.0, moreContrast: mode.1, mode: mode.2
            )
            XCTAssertGreaterThan(
                opaque.dominant, 0.97,
                "\(mode.2) did not make the heading surface opaque"
            )
            XCTAssertLessThanOrEqual(
                opaque.span, 6,
                "\(mode.2) leaked decorated or row pixels through the heading"
            )
        }
    }

    private struct HeadingCapture {
        let frame: CGRect
        let pixels: [UInt8]
        let dominant: Double
        let span: Int
    }

    /// Lands on P and captures the non-glyph part of the pinned heading.
    @MainActor
    private func captureHeading(
        lessTransparency: Bool, moreContrast: Bool, mode: String, flatBackdrop: Bool = false
    ) throws -> HeadingCapture {
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": Self.fixtureService,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_UI_TEST_RESET_VISUALS": "1",
            "FST_DEBUG_STILL_BACKGROUND": "1",
            "FST_DEBUG_BACKGROUND_PROBE": "1",
            "FST_DEBUG_TAB": "songs",
        ])
        if flatBackdrop { app.launchEnvironment["FST_DEBUG_FLAT_BACKDROP"] = "1" }
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue,
            "-fst.accessibility.lessTransparency", lessTransparency ? "YES" : "NO",
            "-fst.accessibility.moreContrast", moreContrast ? "YES" : "NO",
        ]
        app.launch()
        defer { app.terminate() }

        if !lessTransparency && !moreContrast && !flatBackdrop {
            let backdrop = app.descendants(matching: .any)["fst.debug.backgroundProbe"]
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
                guard let state = backdrop.value as? String else { return false }
                return state.contains("/__fixture__/art/") && !state.contains("raw=none")
            }, "The decorated sample needs actual fixture artwork, not the base gradient")
        }
        let rail = app.descendants(matching: .any)["fst.songs.section-index"]
        guard rail.waitForExistence(timeout: FestivalApp.budget(20)),
              rail.staticTexts.matching(NSPredicate(format: "label == 'P'")).firstMatch.exists
        else {
            throw XCTSkip("Needs \(Self.fixtureService) from tools/mock_service.py --large-catalogue.")
        }
        let sectionBar = app.staticTexts["fst.songs.section-bar"]
        rail.staticTexts.matching(NSPredicate(format: "label == 'P'")).firstMatch.tap()
        let landed = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                sectionBar.exists && sectionBar.label == "P"
            },
            object: nil
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [landed], timeout: FestivalApp.budget(8)),
            .completed,
            "\(mode): P did not become the native pinned heading"
        )
        XCTAssertEqual(
            app.staticTexts.matching(identifier: "fst.songs.section-bar").count, 1,
            "\(mode): Songs exposed more than one pinned heading"
        )
        let readingOrder = try FestivalApp.snapshotNodes(in: app) {
            $0.identifier == "fst.songs.section-bar"
                || ($0.identifier.hasPrefix("fst.songs.row.")
                    && $0.frame.minY >= sectionBar.frame.maxY - 1)
        }
        let headingIndex = try XCTUnwrap(
            readingOrder.firstIndex { $0.identifier == "fst.songs.section-bar" },
            "\(mode): pinned heading missing from the accessibility tree"
        )
        let firstRowIndex = try XCTUnwrap(
            readingOrder.firstIndex { $0.identifier.hasPrefix("fst.songs.row.") },
            "\(mode): no readable row after the pinned heading"
        )
        XCTAssertLessThan(
            headingIndex, firstRowIndex,
            "\(mode): a row reads before the pinned heading"
        )
        let navigation = app.navigationBars.firstMatch
        XCTAssertTrue(navigation.exists, "\(mode): no drawn navigation edge")
        XCTAssertEqual(
            sectionBar.frame.minY, navigation.frame.maxY, accuracy: 1,
            "\(mode): heading did not use the live pin edge"
        )
        Thread.sleep(forTimeInterval: FestivalApp.budget(1))

        let window = app.windows.firstMatch.frame
        let image = try SongsUITestSupport.uprightDuoBitmap(app.screenshot(), window: window)
        let headingFrame = sectionBar.frame
        let glyphFrame = CGRect(x: headingFrame.minX + 12, y: headingFrame.minY + 2,
                                width: 40, height: headingFrame.height - 4)
        let titlePixels = try pixels(
            in: glyphFrame, image: image, window: window, mode: mode
        )
        let contrast = try SongsUITestSupport.measuredTextContrast(in: titlePixels)
        XCTAssertGreaterThanOrEqual(contrast.ratio, 4.5, "\(mode): P text is not legible: \(contrast)")
        XCTAssertGreaterThan(contrast.brightPixels, 20, "\(mode): P text did not paint")

        let surfaceFrame = CGRect(
            x: sectionBar.frame.minX + 80,
            y: sectionBar.frame.minY + 3,
            width: sectionBar.frame.width - 92,
            height: max(4, sectionBar.frame.height - 6)
        )
        let surfacePixels = try pixels(in: surfaceFrame, image: image, window: window, mode: mode)
        var frequencies: [Int: Int] = [:]
        var minimum = [255, 255, 255]
        var maximum = [0, 0, 0]
        for offset in stride(from: 0, to: surfacePixels.count, by: 4) {
            let channels = [
                Int(surfacePixels[offset]),
                Int(surfacePixels[offset + 1]),
                Int(surfacePixels[offset + 2]),
            ]
            let red = channels[0], green = channels[1], blue = channels[2]
            let key = (red / 16) << 8 | (green / 16) << 4 | (blue / 16)
            frequencies[key, default: 0] += 1
            for index in channels.indices {
                minimum[index] = min(minimum[index], channels[index])
                maximum[index] = max(maximum[index], channels[index])
            }
        }
        let count = surfacePixels.count / 4
        XCTAssertGreaterThan(count, 0, "\(mode): empty heading surface")
        let dominant = Double(frequencies.values.max() ?? 0) / Double(max(count, 1))
        SongsUITestSupport.record(app, name: "songs-section-header-\(mode.lowercased().replacingOccurrences(of: " ", with: "-"))")
        return HeadingCapture(
            frame: surfaceFrame, pixels: surfacePixels,
            dominant: dominant,
            span: zip(maximum, minimum).map { $0.0 - $0.1 }.max() ?? 0
        )
    }

    /// Samples a window-relative screenshot region through the framebuffer scale.
    @MainActor
    private func pixels(
        in frame: CGRect, image: CGImage, window: CGRect, mode: String
    ) throws -> [UInt8] {
        XCTAssertTrue(window.contains(frame), "\(mode): heading frame is off screen: \(frame)")
        let scaleX = Double(image.width) / window.width
        let scaleY = Double(image.height) / window.height
        let crop = CGRect(
            x: (frame.minX - window.minX) * scaleX,
            y: (frame.minY - window.minY) * scaleY,
            width: frame.width * scaleX,
            height: frame.height * scaleY
        ).integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return try SongsUITestSupport.bitmapPixels(XCTUnwrap(image.cropping(to: crop)))
    }
}
