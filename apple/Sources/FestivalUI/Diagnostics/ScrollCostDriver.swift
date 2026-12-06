#if os(iOS)
import QuartzCore
import UIKit

// MARK: - Scroll cost driver

/// Scrolls the front scroll view by itself for a fixed time and reports what that cost.
///
/// The scroll is a `CADisplayLink` setting the content offset each frame, so none of the cost is an XCUITest swipe or the
/// accessibility snapshot it asks for, and it needs no SwiftUI view or UIKit controller: it finds the scroll view in the
/// key window, so the same code measures the SwiftUI app and the UIKit port. The idle run (same length, no motion) is the
/// floor to subtract.
@MainActor
final class ScrollCostDriver {
    /// The largest top inset any run saw, carried to the next run (which may start with the large title already collapsed).
    private var restingTop: CGFloat = 0
    private var link: CADisplayLink?
    private var target: DisplayLinkTarget?
    private let config: PerfConfig
    private var selectionFailure: String?

    /// Creates a driver.
    ///
    /// - Parameter config: Run length, speed and axis.
    init(config: PerfConfig) { self.config = config }

    /// Runs one measurement.
    ///
    /// - Parameter scrolling: Drag the front scroll view, or wait without touching anything.
    /// - Returns: The cost summary line, or nil when scrolling was asked for and no scroll view is on screen.
    func run(scrolling: Bool) async -> String? {
        var scrollView: UIScrollView?
        var selectedWindow: UIWindow?
        selectionFailure = nil
        if scrolling {
            let lookup = Self.frontScrollLookup(
                horizontal: config.horizontal, accessibilityIdentifier: config.scrollID
            )
            guard let selected = lookup.scrollView else {
                selectionFailure = lookup.diagnostic
                return nil
            }
            scrollView = selected
            selectedWindow = selected.window
        }
        let meter = MainThreadCostMeter()
        let end = ContinuousClock.now + .seconds(config.seconds)
        // Let the previous turn settle before counting.
        try? await Task.sleep(for: .milliseconds(300))
        meter.begin()
        let pacer = FramePacer()
        pacer.begin()
        let wallStart = Date().timeIntervalSince1970
        let machStart = mach_absolute_time()
        var distance = 0.0
        if let scrollView {
            let mover = Mover(
                scrollView: scrollView, speed: config.speed, horizontal: config.horizontal,
                reverseEvery: config.reverseEvery
            )
            mover.restingTop = restingTop
            start(mover)
            try? await Task.sleep(until: end, clock: .continuous)
            stop()
            restingTop = mover.restingTop
            distance = mover.travelled
        } else {
            try? await Task.sleep(until: end, clock: .continuous)
        }
        let machEnd = mach_absolute_time()
        pacer.finish()
        let wallEnd = Date().timeIntervalSince1970
        var report = meter.finish()
        report.travelledPoints = distance
        var metadata = ""
        if let scrollView, let selectedWindow {
            metadata = Self.targetSummary(scrollView, in: selectedWindow)
                + " no_op=\(distance > 0 ? 0 : 1)"
        }
        // The wall-clock window lets the host's GPU and render-server samples (`tools/perf_sampler.py`) be matched to this run.
        report.note = metadata + (metadata.isEmpty ? "" : " ") + pacer.summary
            + " t0=\(String(format: "%.3f", wallStart)) t1=\(String(format: "%.3f", wallEnd))"
            + " mach_t0=\(machStart) mach_t1=\(machEnd)"
        return report.summary
    }

    /// The current run's no-scroll diagnostic, including only identifiers and numeric view facts.
    func noScrollSummary() -> String {
        "no scroll view: " + (selectionFailure ?? "reason=no-qualifying-target") + "; " + Self.describeScrollViews()
    }

    private func start(_ mover: Mover) {
        let target = DisplayLinkTarget(mover: mover)
        let link = CADisplayLink(target: target, selector: #selector(DisplayLinkTarget.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.target = target
        self.link = link
    }

    private func stop() {
        link?.invalidate()
        link = nil
        target = nil
    }

    // MARK: Finding the page

    /// The key window of the foreground scene.
    static func keyWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return nil }
        return scene.keyWindow ?? scene.windows.first
    }

    /// A lookup outcome used by the driver and focused UIKit tests.
    struct ScrollLookup {
        /// The selected scroll view, or nil when the request must be reported as no scroll.
        let scrollView: UIScrollView?
        /// Why the view could not be selected.
        let diagnostic: String
    }

    /// Finds the strict named target, or the legacy largest qualifying target when no identifier was requested.
    ///
    /// - Parameters:
    ///   - horizontal: Select a horizontal rather than vertical scroll view.
    ///   - accessibilityIdentifier: Exact target identifier; nil preserves the original heuristic.
    /// - Returns: One selected view, or a diagnostic failure.
    static func frontScrollLookup(
        horizontal: Bool = false, accessibilityIdentifier: String? = nil
    ) -> ScrollLookup {
        guard let window = keyWindow() else {
            return ScrollLookup(scrollView: nil, diagnostic: "reason=no-window")
        }
        return scrollLookup(horizontal: horizontal, accessibilityIdentifier: accessibilityIdentifier, in: window)
    }

    /// The visible scroll view that covers the most of the front-most presented screen.
    ///
    /// - Parameter horizontal: Look for a sideways carousel or rail instead of a vertical page.
    /// - Returns: The scroll view, or nil when none qualifies.
    static func frontScrollView(
        horizontal: Bool = false, accessibilityIdentifier: String? = nil
    ) -> UIScrollView? {
        frontScrollLookup(horizontal: horizontal, accessibilityIdentifier: accessibilityIdentifier).scrollView
    }

    /// Selects a scroll view inside one window, independent of the process's active scene for tests.
    ///
    /// - Parameters:
    ///   - horizontal: Select a sideways scroll range instead of a vertical page.
    ///   - accessibilityIdentifier: Exact identifier to require, or nil for the legacy area heuristic.
    ///   - window: Window whose front presented screen is searched.
    /// - Returns: The target or a diagnostic failure.
    static func scrollLookup(
        horizontal: Bool, accessibilityIdentifier: String?, in window: UIWindow
    ) -> ScrollLookup {
        var controller = window.rootViewController
        while let presented = controller?.presentedViewController { controller = presented }
        let root: UIView = controller?.view ?? window
        var scrolls: [UIScrollView] = []
        var stack: [UIView] = [root]
        while let view = stack.popLast() {
            stack.append(contentsOf: view.subviews)
            if let scroll = view as? UIScrollView { scrolls.append(scroll) }
        }

        if let accessibilityIdentifier {
            let safeID = diagnosticIdentifier(accessibilityIdentifier)
            let matches = scrolls.filter { $0.accessibilityIdentifier == accessibilityIdentifier }
            guard !matches.isEmpty else {
                return ScrollLookup(
                    scrollView: nil, diagnostic: "reason=id-not-found requested_id=\(safeID) matches=0"
                )
            }
            guard matches.count == 1 else {
                return ScrollLookup(
                    scrollView: nil,
                    diagnostic: "reason=ambiguous-id requested_id=\(safeID) matches=\(matches.count)"
                )
            }
            let target = matches[0]
            guard effectivelyVisible(target, in: window),
                  visibleArea(of: target, horizontal: horizontal, in: window) != nil else {
                return ScrollLookup(
                    scrollView: nil,
                    diagnostic: "reason=no-qualifying-target requested_id=\(safeID) matches=1"
                )
            }
            return ScrollLookup(scrollView: target, diagnostic: "")
        }

        var best: (view: UIScrollView, area: CGFloat)?
        for scroll in scrolls {
            guard let area = visibleArea(of: scroll, horizontal: horizontal, in: window) else { continue }
            if best == nil || area > best!.area { best = (scroll, area) }
        }
        return ScrollLookup(
            scrollView: best?.view,
            diagnostic: best == nil ? "reason=no-qualifying-target" : ""
        )
    }

    /// Every scroll view in the key window with the facts ``frontScrollView(horizontal:)`` judges, for a run that finds none.
    static func describeScrollViews() -> String {
        guard let window = keyWindow() else { return "no window" }
        var found: [String] = []
        var stack: [UIView] = [window]
        while let view = stack.popLast() {
            stack.append(contentsOf: view.subviews)
            guard let scroll = view as? UIScrollView else { continue }
            let frame = scroll.convert(scroll.bounds, to: window)
            let id = diagnosticIdentifier(scroll.accessibilityIdentifier)
            let horizontalRange = scrollRange(scroll, horizontal: true)
            let verticalRange = scrollRange(scroll, horizontal: false)
            found.append(
                "\(type(of: scroll)) id=\(id) frame=\(format(frame)) "
                    + "content=\(format(scroll.contentSize)) offset=\(format(scroll.contentOffset)) "
                    + "range_x=\(format(horizontalRange)) range_y=\(format(verticalRange)) "
                    + "alpha=\(PerfFormat.number(Double(scroll.alpha))) hidden=\(scroll.isHidden) window=\(scroll.window != nil)"
            )
        }
        let presented = window.rootViewController?.presentedViewController.map { "\(type(of: $0))" } ?? "none"
        return "presented=\(presented) " + found.joined(separator: "; ")
    }

    private static func visibleArea(of scroll: UIScrollView, horizontal: Bool, in window: UIWindow) -> CGFloat? {
        guard !scroll.isHidden, scroll.alpha > 0.01, scroll.window != nil else { return nil }
        let visible = scroll.convert(scroll.bounds, to: window).intersection(window.bounds)
        if horizontal {
            // A carousel or rail: wider content than the view, and not the page.
            guard visible.width > 200, visible.height > 20,
                  scroll.contentSize.width > scroll.bounds.width + 1,
                  scroll.contentSize.height <= scroll.bounds.height + 1 else { return nil }
        } else {
            guard visible.width > 200, visible.height > 200,
                  scroll.contentSize.height > scroll.bounds.height + 1 else { return nil }
        }
        return visible.width * visible.height
    }

    private static func effectivelyVisible(_ scroll: UIScrollView, in window: UIWindow) -> Bool {
        var current: UIView? = scroll
        while let view = current {
            guard !view.isHidden, view.alpha > 0.01 else { return false }
            if view === window { return true }
            current = view.superview
        }
        return false
    }

    private static func targetSummary(_ scroll: UIScrollView, in window: UIWindow) -> String {
        let frame = scroll.convert(scroll.bounds, to: window)
        return [
            "target_id=\(diagnosticIdentifier(scroll.accessibilityIdentifier))",
            "target_x=\(PerfFormat.number(Double(frame.minX)))",
            "target_y=\(PerfFormat.number(Double(frame.minY)))",
            "target_w=\(PerfFormat.number(Double(frame.width)))",
            "target_h=\(PerfFormat.number(Double(frame.height)))",
            "range_x=\(PerfFormat.number(Double(scrollRange(scroll, horizontal: true))))",
            "range_y=\(PerfFormat.number(Double(scrollRange(scroll, horizontal: false))))",
        ].joined(separator: " ")
    }

    private static func scrollRange(_ scroll: UIScrollView, horizontal: Bool) -> CGFloat {
        let inset = scroll.adjustedContentInset
        if horizontal {
            let start = -inset.left
            return max(0, max(start, scroll.contentSize.width - scroll.bounds.width + inset.right) - start)
        }
        let start = -inset.top
        return max(0, max(start, scroll.contentSize.height - scroll.bounds.height + inset.bottom) - start)
    }

    private static func diagnosticIdentifier(_ identifier: String?) -> String {
        guard let identifier, !identifier.isEmpty else { return "none" }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._:-"))
        return String(identifier.unicodeScalars.prefix(160).map { allowed.contains($0) ? Character($0) : "_" })
    }

    private static func format(_ point: CGPoint) -> String {
        "\(PerfFormat.number(Double(point.x))),\(PerfFormat.number(Double(point.y)))"
    }

    private static func format(_ size: CGSize) -> String {
        "\(PerfFormat.number(Double(size.width))),\(PerfFormat.number(Double(size.height)))"
    }

    private static func format(_ frame: CGRect) -> String {
        "\(PerfFormat.number(Double(frame.minX))),\(PerfFormat.number(Double(frame.minY))),"
            + "\(PerfFormat.number(Double(frame.width))),\(PerfFormat.number(Double(frame.height)))"
    }

    private static func format(_ value: CGFloat) -> String { PerfFormat.number(Double(value)) }

    // MARK: Mover

    /// Moves a scroll view up and down at a steady speed, one step per frame.
    @MainActor
    final class Mover {
        let scrollView: UIScrollView
        let speed: Double
        let horizontal: Bool
        private(set) var travelled = 0.0
        private var direction = 1.0
        private var last: CFTimeInterval?
        private let reverseEvery: Double
        private var reversePeriods = 0
        private var startedAt: CFTimeInterval?
        var restingTop: CGFloat = 0

        init(
            scrollView: UIScrollView, speed: Double, horizontal: Bool = false,
            reverseEvery: Double = 0
        ) {
            self.scrollView = scrollView
            self.speed = speed
            self.horizontal = horizontal
            self.reverseEvery = reverseEvery
        }

        func step(_ link: CADisplayLink) {
            defer { last = link.timestamp }
            guard let last else { startedAt = link.timestamp; return }
            if reverseEvery > 0, let startedAt {
                let nextPeriod = Int((link.timestamp - startedAt) / reverseEvery)
                while reversePeriods < nextPeriod {
                    direction *= -1
                    reversePeriods += 1
                }
            }
            move(by: min(link.timestamp - last, 0.1) * speed)
        }

        /// Applies one requested delta, counting only the content offset UIKit committed.
        ///
        /// - Parameter delta: Requested travel in points.
        func move(by delta: Double) {
            let inset = scrollView.adjustedContentInset
            if horizontal {
                let start = -inset.left
                let end = max(start, scrollView.contentSize.width - scrollView.bounds.width + inset.right)
                let before = scrollView.contentOffset.x
                var x = before + direction * delta
                if x >= end { x = end; direction = -1 } else if x <= start { x = start; direction = 1 }
                scrollView.setContentOffset(CGPoint(x: x, y: scrollView.contentOffset.y), animated: false)
                travelled += ScrollTravel.distance(
                    before: Double(before), after: Double(scrollView.contentOffset.x)
                )
                return
            }
            // The page's real top is the largest top inset seen (the large title expanded). The scroll goes back to it every
            // pass, so the title collapses and expands each pass like a hand's flick does.
            restingTop = max(restingTop, inset.top)
            let top = -restingTop
            let bottom = max(top, scrollView.contentSize.height - scrollView.bounds.height + inset.bottom)
            let before = scrollView.contentOffset.y
            var y = before + direction * delta
            if y >= bottom { y = bottom; direction = -1 } else if y <= top { y = top; direction = 1 }
            scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: y), animated: false)
            travelled += ScrollTravel.distance(
                before: Double(before), after: Double(scrollView.contentOffset.y)
            )
        }
    }

    private final class DisplayLinkTarget: NSObject {
        let mover: Mover
        init(mover: Mover) { self.mover = mover }
        @MainActor @objc func tick(_ link: CADisplayLink) { mover.step(link) }
    }
}
#endif
