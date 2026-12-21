#if os(macOS)
import AppKit
import Foundation
import FestivalCore
import Testing
@testable import FestivalUI

@MainActor
struct AKRetirementTests {
    @Test func nativeWindowAcquiresOneLiveTokenOnlyWhileVisibleAndActive() throws {
        let app = NSApplication.shared
        let connection = PublicationLiveConnection(
            socket: UnsupportedRetirementHints(),
            legacySocket: HeldRetirementPublication(),
            allowsLoopbackHints: true,
            sleep: { try await Task.sleep(for: $0) },
            randomUnit: { 0 }
        )
        let client = try FestivalAPI(baseURL: #require(URL(string: "http://127.0.0.1:9")), transport: URLSessionHTTPTransport())
        let session = FestivalSession(factory: { client }, liveConnection: connection)
        let center = NotificationCenter()
        var visible = false
        var active = false
        var observedWindow: Int?
        let controller = AKMainWindowController(
            model: MacAppModel(session: session, storage: nil),
            windowState: { window in
                observedWindow = window?.windowNumber
                return (visible, active)
            }, notificationCenter: center
        )
        let window = try #require(controller.window)
        window.setFrameAutosaveName("")
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        window.orderOut(nil)
        defer { withExtendedLifetime(controller) { window.close() } }
        #expect(!window.isVisible && !window.occlusionState.contains(.visible))
        active = true
        center.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        #expect(observedWindow == window.windowNumber)
        #expect(!connection.isRunning)
        visible = true
        active = false
        center.post(name: NSApplication.didResignActiveNotification, object: app)
        #expect(!connection.isRunning)
        active = true
        center.post(name: NSApplication.didBecomeActiveNotification, object: app)
        #expect(connection.isRunning)
        center.post(name: NSApplication.didBecomeActiveNotification, object: app)
        #expect(connection.isRunning)
        active = false
        center.post(name: NSApplication.didResignActiveNotification, object: app)
        #expect(connection.isRunning)
        visible = false
        center.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        #expect(!connection.isRunning)
        visible = true
        active = true
        center.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        #expect(connection.isRunning)
        center.post(name: NSApplication.didHideNotification, object: app)
        #expect(!connection.isRunning)
        center.post(name: NSApplication.didBecomeActiveNotification, object: app)
        center.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        #expect(!connection.isRunning, "Occlusion and activation cannot revive a hidden window")
        center.post(name: NSApplication.didUnhideNotification, object: app)
        #expect(connection.isRunning)
        center.post(name: NSApplication.didUnhideNotification, object: app)
        #expect(connection.isRunning)
        window.close()
        #expect(!connection.isRunning)
        controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        #expect(!connection.isRunning)
        center.post(name: NSApplication.didBecomeActiveNotification, object: app)
        center.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        #expect(!connection.isRunning, "A late visibility callback cannot revive a closed window")
        visible = false
        active = false
        center.post(name: NSApplication.didResignActiveNotification, object: app)
        #expect(!connection.isRunning)
    }

    @Test func neutralLayoutPrimitivesPreserveInsetsDirectionAndDynamicSize() {
        let insets = FestivalEdgeInsets(top: 1, leading: 2, bottom: 3, trailing: 4)
        #expect(insets.nsInsets.top == 1 && insets.nsInsets.left == 2)
        #expect(insets.nsInsets.bottom == 3 && insets.nsInsets.right == 4)
        #expect(FestivalEdgeInsets(insets.nsInsets) == insets)
        #expect(FestivalEdgeInsets.zero == FestivalEdgeInsets())
        #expect(FestivalLayoutDirection(.rightToLeft) == .rightToLeft)
        #expect(FestivalLayoutDirection.leftToRight.nsDirection == .leftToRight)
        #expect(FestivalEdgeSet.all == [.horizontal, .vertical])
        #expect(FestivalEdgeSet.horizontal.contains(.leading))
        #expect(!FestivalEdgeSet.horizontal.contains(.top))
        #expect(FestivalDynamicTypeSize.xxxLarge < .accessibility1)
        #expect(!FestivalDynamicTypeSize.xxxLarge.isAccessibilitySize)
        #expect(FestivalDynamicTypeSize.accessibility1.isAccessibilitySize)
        #expect(FestivalDynamicTypeSize.allCases.count == 12)
        #expect(QuickLinkAnchor(x: 0, y: -0.5) == .point(x: 0, y: -0.5))
        #expect(QuickLinkAnchor.top.y == 0)
        #expect(QuickLinkAnchor.top.x == 0.5)
        #expect(QuickLinkAnchor.center.x == 0.5)
        #expect(HingeColumns.perSide(count: 2) == .columns(1))
        #expect(HingeColumns.perSide(count: 1, adaptiveMinimum: 210) == .fit(minimum: 210))
    }
}

private struct UnsupportedRetirementHints: SyncHintSocket {
    func connect(to url: URL) -> AsyncThrowingStream<SyncHintSocketEvent, any Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.unsupported)
            continuation.finish()
        }
    }
}

private struct HeldRetirementPublication: PublicationLiveSocket {
    func connect(to url: URL) -> AsyncThrowingStream<PublicationSocketEvent, any Error> {
        AsyncThrowingStream { _ in }
    }
}
#endif

#if os(iOS)
import CoreGraphics
import UIKit
import Testing
@testable import FestivalUI

@MainActor
struct UKRetirementMeterTests {
    @Test func nativeDifficultyMeterPaintsAllSevenStatesAndMirrorsReadingDirection() throws {
        for filled in 1...7 {
            for rightToLeft in [false, true] {
                let meter = UKDifficultyMeterView(level: Double(filled))
                meter.frame = CGRect(x: 0, y: 0, width: 62, height: 20)
                meter.semanticContentAttribute = rightToLeft ? .forceRightToLeft : .forceLeftToRight
                let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
                let context = try #require(CGContext(
                    data: nil, width: 62, height: 20, bitsPerComponent: 8,
                    bytesPerRow: 62 * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ))
                defer { withExtendedLifetime(context) {} }
                UIGraphicsPushContext(context)
                meter.draw(meter.bounds)
                UIGraphicsPopContext()
                let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self)
                for index in 0..<7 {
                    let x = index * 9 + 4
                    let pixel = (rightToLeft ? 61 - x : x) * 4 + 10 * 62 * 4
                    let expected: UInt8 = index < filled ? 255 : 102
                    #expect(abs(Int(bytes[pixel]) - Int(expected)) <= 2)
                    #expect(bytes[pixel + 3] == 255)
                }
                #expect(meter.accessibilityIdentifier == "fst.songs.difficulty-meter")
                #expect(meter.accessibilityLabel == "Difficulty \(filled) of 7")
            }
        }
    }
}
#endif
