#if os(macOS)
import AppKit
import FestivalCore
import QuartzCore

// MARK: - Native page states

/// The native layer entrance shared by ranking rows and Song Detail's scrolled cards.
@MainActor
enum AKNativeEntrance {
    static let key = "fst.load-entrance"

    /// - Parameters:
    ///   - layer: The native content layer.
    ///   - delay: The page's scheduled start, in seconds, or nil for immediate display.
    static func apply(to layer: CALayer, delay: TimeInterval?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.removeAnimation(forKey: key)
        layer.opacity = 1
        CATransaction.commit()
        guard let delay else { return }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = 0
        animation.toValue = 1
        animation.duration = FestivalFadeIn.duration
        // Immediate reveals start at commit, after AppKit attaches a reused cell to
        // its destination layer tree. Only a stagger needs an explicit local time.
        if delay > 0 { animation.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay }
        animation.timingFunction = CAMediaTimingFunction(controlPoints: 0, 0, 0.58, 1)
        animation.fillMode = .backwards
        layer.add(animation, forKey: key)
    }
}

/// The single AppKit loading, empty, failure and paused treatment.
@MainActor
final class AKStateView: NSView {
    enum State {
        case loading(String)
        case empty(String, String)
        case failed(ServiceIssue, String)
        case paused(String)
    }

    private let title = NSTextField(wrappingLabelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let countdown = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()
    private let retry = NSButton(title: "Retry", target: nil, action: nil)
    private let stack = NSStackView()
    private let scroll = NSScrollView()
    private let document = AKScrollDocument()
    private var centred: [NSLayoutConstraint] = []
    private var scrollable: [NSLayoutConstraint] = []
    private var action: (() -> Void)?
    private var issue: ServiceIssue?
    private var fallback = ""
    private var combinedEmpty = false
    private var announced = false
    private var retryTask: Task<Void, Never>?
    private var retryScope: String?
    /// The countdown clock; set before mounting to control native retry timing in a test.
    var clock: any Clock<Duration> = ContinuousClock()
    /// The native announcement for a full-page failure; inline sections never call it.
    var announcement: (String) -> Void = { message in
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: message])
    }

    override var intrinsicContentSize: NSSize {
        guard issue != nil else { return super.intrinsicContentSize }
        return NSSize(width: NSView.noIntrinsicMetric, height: stack.fittingSize.height + 24)
    }

    /// - Parameters:
    ///   - state: The status to draw.
    ///   - retry: The explicit retry action, when the state permits one.
    ///   - retryHeight: Minimum native action height for the owning surface.
    ///   - retryTitle: The visible and spoken action when a more specific label is needed.
    init(_ state: State, retry: (() -> Void)? = nil, retryHeight: CGFloat = 28, retryTitle: String = "Retry") {
        super.init(frame: .zero)
        action = retry
        spinner.style = .spinning
        spinner.controlSize = .regular
        spinner.isDisplayedWhenStopped = false
        spinner.translatesAutoresizingMaskIntoConstraints = false
        title.font = .preferredFont(forTextStyle: .title2)
        title.alignment = .center
        title.maximumNumberOfLines = 0
        detail.font = .preferredFont(forTextStyle: .body)
        detail.alignment = .center
        detail.maximumNumberOfLines = 0
        detail.textColor = .secondaryLabelColor
        countdown.font = .monospacedDigitSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .body).pointSize, weight: .regular)
        countdown.alignment = .center
        countdown.isHidden = true
        AKLayout.label(countdown, "fst.service-status.countdown", "", role: .staticText)
        self.retry.target = self
        self.retry.action = #selector(retryTapped)
        self.retry.title = retryTitle
        AKLayout.label(self.retry, "fst.status.retry", retryTitle, role: .button)
        self.retry.heightAnchor.constraint(greaterThanOrEqualToConstant: retryHeight).isActive = true
        self.retry.isHidden = retry == nil
        for part in [spinner, title, detail, countdown, self.retry] { stack.addArrangedSubview(part) }
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.setAccessibilityElement(false)
        scroll.isHidden = true
        addSubview(scroll)
        AKLayout.pin(scroll, in: self)
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document
        centred = [
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ]
        scrollable = [
            stack.centerXAnchor.constraint(equalTo: document.centerXAnchor),
            stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: document.bottomAnchor, constant: -12),
        ]
        NSLayoutConstraint.activate([
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
            stack.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.8),
            spinner.widthAnchor.constraint(equalToConstant: 28),
            spinner.heightAnchor.constraint(equalToConstant: 28),
            title.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor),
            detail.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            document.heightAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.heightAnchor),
        ])
        NSLayoutConstraint.activate(centred)
        switch state {
        case let .loading(message):
            title.stringValue = message
            spinner.setAccessibilityLabel(message)
            title.setAccessibilityElement(false)
            title.cell?.setAccessibilityElement(false)
            title.setAccessibilityChildren([])
            detail.isHidden = true
            spinner.startAnimation(nil)
            setAccessibilityRole(.group)
            setAccessibilityElement(false)
        case let .empty(heading, message):
            title.stringValue = heading
            detail.stringValue = message
            spinner.isHidden = true
            combinedEmpty = true
            title.isHidden = heading.isEmpty
            let combined = [heading, message].filter { !$0.isEmpty }.joined(separator: ". ")
            setAccessibilityLabel(combined)
            title.setAccessibilityLabel(combined)
            detail.setAccessibilityLabel(combined)
            title.setAccessibilityRole(.staticText)
            detail.setAccessibilityRole(.staticText)
            title.cell?.setAccessibilityElement(false)
            detail.cell?.setAccessibilityElement(false)
            setAccessibilityElement(retry == nil)
        case let .failed(issue, fallback):
            self.issue = issue
            self.fallback = fallback
            title.stringValue = issue.title ?? fallback
            title.setAccessibilityIdentifier("fst.status.title")
            title.setAccessibilityLabel(title.stringValue)
            detail.stringValue = issue.message
            detail.setAccessibilityLabel(issue.message)
            detail.setAccessibilityRole(.staticText)
            detail.setAccessibilityElement(true)
            spinner.isHidden = true
            AKLayout.heading(title)
            title.cell?.setAccessibilityElement(false)
            detail.cell?.setAccessibilityElement(false)
            setAccessibilityRole(.group)
            setAccessibilityElement(false)
        case let .paused(message):
            title.stringValue = "Updates paused"
            detail.stringValue = message
            spinner.isHidden = true
            AKLayout.heading(title)
            setAccessibilityRole(.group)
            setAccessibilityElement(false)
        }
        setAccessibilityIdentifier("fst.status")
        if !combinedEmpty { setAccessibilityLabel(title.stringValue) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    /// Keeps a single combined empty element even when a caller exposes a state as children.
    override func setAccessibilityElement(_ accessibilityElement: Bool) {
        super.setAccessibilityElement(accessibilityElement)
        guard combinedEmpty else { return }
        setAccessibilityRole(accessibilityElement ? .staticText : .group)
        title.setAccessibilityElement(!accessibilityElement && !title.stringValue.isEmpty)
        detail.setAccessibilityElement(!accessibilityElement && title.stringValue.isEmpty)
    }

    override func layout() {
        let width = min(420, max(0, bounds.width * 0.8))
        if width > 0 {
            title.preferredMaxLayoutWidth = width
            detail.preferredMaxLayoutWidth = width
        }
        let overflows = bounds.height > 0 && stack.fittingSize.height + 24 > bounds.height
        if overflows == scroll.isHidden {
            NSLayoutConstraint.deactivate(overflows ? centred : scrollable)
            if overflows { document.addSubview(stack) } else { addSubview(stack) }
            NSLayoutConstraint.activate(overflows ? scrollable : centred)
            scroll.isHidden = !overflows
            if overflows {
                scroll.contentView.scroll(to: .zero)
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
        super.layout()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        retryTask?.cancel()
        retryTask = nil
        guard window != nil, let issue else { return }
        let inline = isInline
        guard action != nil, issue.retriesAutomatically else {
            if !inline, !announced {
                announced = true
                announcement("\(title.stringValue). \(issue.message)")
            }
            return
        }
        let scope = retryScope ?? scopeID()
        retryScope = scope
        retryTask = Task { @MainActor [weak self, clock] in
            guard let self else { return }
            let heading = inline || self.announced ? nil : self.title.stringValue
            if heading != nil { self.announced = true }
            await ServiceRetryScheduler.countdown(
                issue: issue, scope: scope, announcing: heading, clock: clock,
                update: { [weak self] seconds in self?.setRemaining(seconds) },
                retry: { [weak self] in self?.retryTapped() }
            )
        }
    }

    private var isInline: Bool {
        let id = accessibilityIdentifier()
        if id == "fst.service-status.inline" || id.hasSuffix(".inline") { return true }
        var parent = superview
        while let view = parent {
            if view is AKCardView || view is NSTableCellView { return true }
            if view is NSStackView, view.accessibilityRole() == .group, !view.accessibilityIdentifier().isEmpty { return true }
            parent = view.superview
        }
        return false
    }

    private func scopeID() -> String {
        let id = accessibilityIdentifier()
        if id != "fst.status", !id.isEmpty { return id }
        var parent = superview
        while let view = parent {
            let parentID = view.accessibilityIdentifier()
            if !parentID.isEmpty { return "\(parentID).\(fallback)" }
            parent = view.superview
        }
        return fallback
    }

    private func setRemaining(_ seconds: Int?) {
        countdown.isHidden = seconds == nil
        if let seconds {
            countdown.stringValue = "Trying again in \(ServiceStatusView.clock(seconds))"
            countdown.setAccessibilityLabel("Trying again automatically in \(seconds) seconds")
        }
    }

    @objc private func retryTapped() {
        retryTask?.cancel()
        retryTask = nil
        action?()
    }
}

/// A native explicit unavailable page for a song that cannot be re-resolved in place.
@MainActor
final class AKStateController: AKPageController {
    private let state: AKStateView.State
    private let retry: (() -> Void)?

    /// - Parameters:
    ///   - state: The status that must remain visible.
    ///   - context: The owning feature context.
    ///   - retry: The explicit retry action.
    init(_ state: AKStateView.State, context: AKContext, retry: (() -> Void)? = nil) {
        self.state = state
        self.retry = retry
        super.init(context: context)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func loadView() { view = AKStateView(state, retry: retry) }
}
#endif
