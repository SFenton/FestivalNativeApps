#if os(macOS)
import AppKit

// MARK: - In-place disclosures

/// A clipped, lazily mounted body. The native disclosure button owns the requested
/// state; this view owns only layout, visibility and interaction during the sequence.
@MainActor
final class AKAccordionView: NSView {
    private var state: FestivalAccordionState<Bool>
    private let makeRows: () -> [NSView]
    private let reduceMotion: () -> Bool
    private var sequence: Task<Void, Never>?
    private var generation = 0
    private lazy var height = heightAnchor.constraint(equalToConstant: 0)
    private let body = NSStackView()
    private(set) var interactive = false
    var onInteractionChanged: (() -> Void)?
    var keyViews: [NSView] { interactive ? body.arrangedSubviews : [] }
    override var isFlipped: Bool { true }

    /// - Parameters:
    ///   - expanded: Whether restored choices are already visible.
    ///   - reduceMotion: Current system and application motion policy.
    ///   - makeRows: Creates native controls only when their group opens.
    init(expanded: Bool, reduceMotion: @escaping () -> Bool = { AKLayout.reduceMotion },
         makeRows: @escaping () -> [NSView]) {
        state = .init(expanded: expanded)
        self.makeRows = makeRows
        self.reduceMotion = reduceMotion
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        setAccessibilityElement(false)
        body.orientation = .vertical
        body.alignment = .leading
        body.spacing = 6
        body.translatesAutoresizingMaskIntoConstraints = false
        addSubview(body)
        let bottom = body.bottomAnchor.constraint(equalTo: bottomAnchor)
        bottom.priority = .defaultHigh
        NSLayoutConstraint.activate([
            body.leadingAnchor.constraint(equalTo: leadingAnchor),
            body.trailingAnchor.constraint(equalTo: trailingAnchor),
            body.topAnchor.constraint(equalTo: topAnchor), bottom,
        ])
        if expanded { mount() } else { height.isActive = true }
        body.alphaValue = expanded ? 1 : 0
        expose(expanded)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    isolated deinit { sequence?.cancel() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        interactive ? super.hitTest(point) : nil
    }

    /// - Parameter expanded: The requested state, including a reversal during either phase.
    func follow(_ expanded: Bool) {
        guard state.isExpanded != expanded else { return }
        generation &+= 1
        sequence?.cancel()
        state.request(expanded ? true : nil)
        let reduced = reduceMotion()
        let plan = AccordionChoreography.plan(expanded: expanded, from: state.phase, reduceMotion: reduced)
        sequence = AccordionChoreography.run(plan, reduceMotion: reduced) { [weak self] change in
            self?.apply(change, reduced: reduced)
        }
    }

    private func mount() {
        guard body.arrangedSubviews.isEmpty else { return }
        for row in makeRows() {
            body.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
        }
    }

    private func expose(_ visible: Bool) {
        interactive = visible
        setAccessibilityChildren(visible ? body.arrangedSubviews : [])
        setAccessibilityChildrenInNavigationOrder(visible ? body.arrangedSubviews : [])
        onInteractionChanged?()
    }

    private func apply(_ change: AccordionChoreography.Change, reduced: Bool) {
        state.apply(change)
        let revision = generation
        let duration = AccordionChoreography.animation(for: change, reduceMotion: reduced) ?? 0
        let resizing = change == .open || change == .close
        if change == .open { mount() }
        if !state.showsContent { expose(false) }
        if change == .showContent {
            // The delayed step can run before AppKit delivers the resize completion.
            // Commit the natural height before the fade exposes any interactive rows.
            height.isActive = false
            superview?.layoutSubtreeIfNeeded()
        }
        if resizing {
            height.constant = bounds.height
            height.isActive = true
            layoutSubtreeIfNeeded()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            if resizing {
                let target = state.shown == nil ? 0 : body.fittingSize.height
                if duration == 0 { height.constant = target }
                else { height.animator().constant = target }
            } else {
                body.animator().alphaValue = state.showsContent ? 1 : 0
            }
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == revision else { return }
                switch change {
                case .showContent:
                    self.superview?.layoutSubtreeIfNeeded()
                    self.expose(true)
                case .close:
                    for row in self.body.arrangedSubviews { row.removeFromSuperview() }
                case .open, .hideContent: break
                }
            }
        }
    }
}
#endif
