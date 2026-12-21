#if os(macOS)
import AppKit
import Testing
@testable import FestivalCore
@testable import FestivalUI

/// Native AppKit equivalents for the page gate and its retained frame.
@MainActor
@Suite(.serialized)
struct ReloadGateAccessibilityTests {
    @Test func nativeReloadKeepsSelectorsAndRetainedHeadingOutsideTheContent() throws {
        let root = NSView(frame: CGRect(x: 0, y: 0, width: 402, height: 520))
        let selector = NSButton(title: "Lead", target: nil, action: nil)
        selector.setAccessibilityIdentifier("fst.gate-a11y.option.0")
        selector.setAccessibilityLabel("Lead")
        let heading = NSTextField(labelWithString: "Song leaderboard")
        AKLayout.heading(heading)
        heading.setAccessibilityIdentifier("fst.gate-a11y.header")
        let content = NSView()
        for view in [selector, heading, content] { root.addSubview(view) }
        selector.frame = CGRect(x: 8, y: 448, width: 80, height: 44)
        heading.frame = CGRect(x: 8, y: 400, width: 380, height: 44)
        content.frame = CGRect(x: 8, y: 20, width: 386, height: 360)
        let window = nativeHostedWindow(root, size: root.bounds.size)
        defer { window.close() }
        let row = NSButton(title: "Row 1", target: nil, action: nil)
        row.setAccessibilityIdentifier("fst.gate-a11y.row.0")
        row.frame = content.bounds
        content.addSubview(row)
        var gate = ReloadTransition(isLoading: false)
        gate.reload()
        content.subviews.forEach { $0.removeFromSuperview() }
        let spinner = AKStateView(.loading("Loading leaderboard"))
        spinner.frame = content.bounds
        content.addSubview(spinner)
        #expect(gate.showsSpinner)
        #expect(content.subviews.contains { $0.accessibilityIdentifier() == "fst.status" })
        #expect(!content.subviews.contains { $0.accessibilityIdentifier() == "fst.gate-a11y.row.0" })
        #expect(root.subviews.contains { $0 === selector && $0.accessibilityLabel() == "Lead" })
        #expect(root.subviews.contains { $0 === heading && $0.accessibilityRoleDescription() == "heading" })
        #expect(selector.frame.height >= 44)
        gate.setLoading(false)
        gate.timerFired(.minimumSpinner)
        gate.timerFired(.spinnerOut)
        #expect(gate.showsContent && gate.hasShownContent && gate.generation == 1)
        content.subviews.forEach { $0.removeFromSuperview() }
        content.addSubview(row)
        #expect(content.subviews.contains { $0 === row })
    }

    @Test func nativeReloadMinimumIsIndependentOfReduceMotion() {
        for reduce in [false, true] {
            let timing = ReloadTransition.Timing.standard(reduceMotion: reduce)
            #expect(timing.minimumSpinner == .milliseconds(400))
            #expect(timing.spinnerOut == (reduce ? .zero : .milliseconds(500)))
        }
    }
}
#endif
