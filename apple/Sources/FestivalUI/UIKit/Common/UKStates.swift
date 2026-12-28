#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Fold-avoiding fill

/// A scroll view that centres its content in the larger side of an iPhone Duo hinge
/// (``FestivalCentredFill`` and ``FoldAvoidingPlacement``): content is `padding` inset,
/// at least as tall as the region, and bounces only when it overflows.
final class UKCentredFillView: UKScrollView {
    /// The centred content.
    let contentContainer = UIView()
    /// The hinge in window coordinates, or nil while there is no fold
    /// (`DeviceLayout.splitHinge`).
    var hingeProvider: (() -> CGRect?)?
    private let padding: CGFloat

    /// Creates the fill.
    ///
    /// - Parameter padding: Inset around the content (24 pt for empty states).
    init(padding: CGFloat) {
        self.padding = padding
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        alwaysBounceVertical = false
        keyboardDismissMode = .onDrag
        addSubview(contentContainer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let visibleWidth = max(bounds.width - adjustedContentInset.left - adjustedContentInset.right, 0)
        let visibleHeight = max(bounds.height - adjustedContentInset.top - adjustedContentInset.bottom, 0)
        guard visibleWidth > 0 else { return }
        let visible = CGRect(
            x: bounds.origin.x + adjustedContentInset.left,
            y: bounds.origin.y + adjustedContentInset.top,
            width: visibleWidth,
            height: visibleHeight
        )
        let container = window == nil ? CGRect(origin: .zero, size: visible.size) : convert(visible, to: nil)
        // FoldAvoidingPlacement.region returns coordinates local to `visible` (0..<visibleWidth, 0..<visibleHeight).
        let region = FoldAvoidingPlacement.region(container: container, fold: hingeProvider?())
        let width = max(region.width - padding * 2, 1)
        let fitted = contentContainer.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
        )
        let top = region.minY + max(padding, (region.height - fitted.height) / 2)
        contentContainer.frame = CGRect(x: region.minX + padding, y: top, width: width, height: fitted.height)
        contentSize = CGSize(width: visibleWidth, height: max(visibleHeight, top + fitted.height + padding))
        alwaysBounceVertical = contentSize.height > visibleHeight + 0.5
    }

    override func adjustedContentInsetDidChange() {
        super.adjustedContentInsetDidChange()
        setNeedsLayout()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        setNeedsLayout()
    }
}

// MARK: - Empty state

/// The shared empty state (``FestivalEmptyState``): an optional large symbol, a bold
/// centred title (heading), a centred body subtitle and optional actions. `fill` centres
/// it in the page, avoiding an iPhone Duo hinge; `inline` sits in a list with 48 pt
/// vertical padding. A `combined` reading speaks title and subtitle as one static text.
final class UKEmptyStateView: UIView {
    /// ``FestivalEmptyState/Placement``.
    typealias Placement = FestivalEmptyStatePlacement
    /// ``FestivalEmptyState/Reading``.
    typealias Reading = FestivalEmptyStateReading

    /// Spacing inside the state.
    static let spacing: CGFloat = 12
    /// Padding around a `fill` state and beside an `inline` one.
    static let fillPadding: CGFloat = 24
    /// Vertical padding of an `inline` state.
    static let inlineVerticalPadding: CGFloat = 48

    /// Hinge provider for `fill` placement.
    var hingeProvider: (() -> CGRect?)? {
        get { fill?.hingeProvider }
        set {
            fill?.hingeProvider = newValue
            fill?.setNeedsLayout()
        }
    }

    private var fill: UKCentredFillView?

    /// Creates an empty state.
    ///
    /// - Parameters:
    ///   - title: Title Case title.
    ///   - systemImage: SF Symbol name above the title.
    ///   - subtitle: Supporting line.
    ///   - placement: Centred `fill` or `inline`.
    ///   - reading: Whether title and subtitle read as one element.
    ///   - identifier: Accessibility identifier of the state (or of the combined text).
    ///   - actions: Buttons shown under the text.
    init(
        _ title: String, systemImage: String? = nil, subtitle: String? = nil, placement: Placement = .fill,
        reading: Reading = .separate, identifier: String? = nil, actions: [UIView] = []
    ) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let content = UIStackView()
        content.axis = .vertical
        content.alignment = .fill
        content.spacing = Self.spacing
        content.translatesAutoresizingMaskIntoConstraints = false
        if let systemImage {
            let image = UIImageView(image: UIImage(systemName: systemImage))
            image.tintColor = BrandUIColors.textPrimary
            image.contentMode = .scaleAspectFit
            image.preferredSymbolConfiguration = UIImage.SymbolConfiguration(font: UKFont.font(.largeTitle))
            image.isAccessibilityElement = false
            image.accessibilityElementsHidden = true
            content.addArrangedSubview(image)
        }
        let texts = UIStackView(arrangedSubviews: [UKStateTitleLabel(title)] + (subtitle.map { [UKStateSubtitleLabel($0)] } ?? []))
        texts.axis = .vertical
        texts.spacing = Self.spacing
        content.addArrangedSubview(texts)
        actions.forEach(content.addArrangedSubview)
        switch reading {
        case .separate:
            content.accessibilityContainerType = .semanticGroup
            content.accessibilityIdentifier = identifier
        case .combined:
            texts.isAccessibilityElement = true
            texts.accessibilityLabel = FestivalEmptyStateCopy.accessibilityLabel(title: title, subtitle: subtitle)
            texts.accessibilityTraits = .staticText
            texts.accessibilityIdentifier = identifier
        }
        switch placement {
        case .fill:
            let fill = UKCentredFillView(padding: Self.fillPadding)
            fill.contentContainer.addSubview(content)
            NSLayoutConstraint.activate([
                content.leadingAnchor.constraint(equalTo: fill.contentContainer.leadingAnchor),
                content.trailingAnchor.constraint(equalTo: fill.contentContainer.trailingAnchor),
                content.topAnchor.constraint(equalTo: fill.contentContainer.topAnchor),
                content.bottomAnchor.constraint(equalTo: fill.contentContainer.bottomAnchor),
            ])
            addSubview(fill)
            NSLayoutConstraint.activate([
                fill.leadingAnchor.constraint(equalTo: leadingAnchor), fill.trailingAnchor.constraint(equalTo: trailingAnchor),
                fill.topAnchor.constraint(equalTo: topAnchor), fill.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
            self.fill = fill
        case .inline:
            addSubview(content)
            NSLayoutConstraint.activate([
                content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.fillPadding),
                content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.fillPadding),
                content.topAnchor.constraint(equalTo: topAnchor, constant: Self.inlineVerticalPadding),
                content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.inlineVerticalPadding),
            ])
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

/// Bold, centred state title (``FestivalStateTitle``).
final class UKStateTitleLabel: UILabel {
    /// Creates the title.
    init(_ text: String) {
        super.init(frame: .zero)
        self.text = text
        font = UKFont.font(.title2, weight: .bold)
        adjustsFontForContentSizeCategory = true
        textColor = BrandUIColors.textPrimary
        textAlignment = .center
        numberOfLines = 0
        accessibilityTraits.insert(.header)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

/// Centred body state subtitle (``FestivalStateSubtitle``).
final class UKStateSubtitleLabel: UILabel {
    /// Creates the subtitle.
    init(_ text: String) {
        super.init(frame: .zero)
        self.text = text
        font = UKFont.font(.body)
        adjustsFontForContentSizeCategory = true
        textColor = BrandUIColors.textPrimary
        textAlignment = .center
        numberOfLines = 0
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

// MARK: - Loading view

extension UIView {
    /// The lower edge a loading region ends at while this view is bottom chrome (a search row
    /// above the keyboard), in window coordinates: its top minus the shared row padding, or
    /// nil while hidden or out of a window (load-transition R15).
    ///
    /// The one rule for ``UKBottomSearchField`` and the system search field. The gap is
    /// included, so consumers never subtract it again.
    var ukLoadingChromeTop: CGFloat? {
        guard !isHidden, let window else { return nil }
        return convert(bounds, to: window).minY - BottomSearchFieldPlacement.rowPadding
    }

    /// The software keyboard's top edge in window coordinates while it covers this
    /// controller view's safe area, else nil. The keyboard is not a safe-area inset.
    var ukActiveKeyboardTop: CGFloat? {
        guard let window else { return nil }
        let keyboard = convert(keyboardLayoutGuide.layoutFrame, to: window)
        let safe = convert(safeAreaLayoutGuide.layoutFrame, to: window)
        return keyboard.minY < safe.maxY - 1 ? keyboard.minY : nil
    }
}

/// The white arc spinner (``FestivalLoadingView``, ``FestivalArcProgressStyle``): a 10%
/// white track (25% under increased contrast) and a quarter-circle white arc turning once
/// per 0.8 s. With a `status` it sits beside a white label (small control size); without
/// one it is spoken as "Loading" (or `accessibilityLabel`).
final class UKLoadingView: UIView {
    /// Spinner size (SwiftUI control size).
    enum Size {
        case micro, navHeader, small, medium, large

        var metrics: FestivalArcMetrics.Size {
            switch self {
            case .micro: FestivalArcMetrics.inlineSubtitle
            case .navHeader: FestivalArcMetrics.navHeader
            case .small: FestivalArcMetrics.small
            case .medium: FestivalArcMetrics.medium
            case .large: FestivalArcMetrics.large
            }
        }
    }

    /// Where a loading view sits (``FestivalLoadingView/Placement``).
    typealias Placement = FestivalLoadingView.Placement

    private let arc: UKArcView
    /// Prefers display-rate motion only while this arc replaces a scrolling result.
    var prefersDisplayRate: Bool {
        get { arc.prefersDisplayRate }
        set { arc.prefersDisplayRate = newValue }
    }
    private let placement: Placement
    private let usesPageRegion: Bool
    /// Hinge provider for `fill` placement.
    var hingeProvider: (() -> CGRect?)?
    /// The top of visible bottom chrome in window coordinates, or nil when there is none.
    var bottomChromeTopProvider: (() -> CGFloat?)?

    /// Creates a loading view.
    ///
    /// - Parameters:
    ///   - accessibilityLabel: Spoken label of the bare spinner.
    ///   - placement: `inline` or centred `fill` (large spinner, fold-aware).
    ///   - status: Optional text beside the spinner.
    ///   - identifier: Accessibility identifier of the named busy indicator.
    ///   - size: An explicit arc size, or nil for the size implied by placement and status.
    ///   - usesPageRegion: Intersect the host with its safe area and active fold. False
    ///     preserves a result viewer that has already supplied the exact region.
    init(
        accessibilityLabel: String = "Loading", placement: Placement = .inline,
        status: String? = nil, identifier: String? = nil, size: Size? = nil,
        usesPageRegion: Bool = true
    ) {
        self.placement = placement
        self.usesPageRegion = usesPageRegion
        // `layoutSubviews` alone positions a fill arc. Under Auto Layout it would have a size
        // but no position, and the engine resets such a view to the host's origin after the
        // first pass, leaving the arc in the page's top-left corner until a later layout.
        arc = UKArcView(
            size: size ?? (placement == .fill ? .large : (status == nil ? .medium : .small)),
            frameSized: placement == .fill && status == nil
        )
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        if let status {
            let label = UKLabel(status)
            let stack = UIStackView(arrangedSubviews: [arc, label])
            stack.axis = .horizontal
            stack.spacing = 12
            stack.alignment = .center
            stack.translatesAutoresizingMaskIntoConstraints = false
            addSubview(stack)
            pin(stack)
            arc.isAccessibilityElement = false
            stack.isAccessibilityElement = true
            stack.accessibilityLabel = status
            stack.accessibilityIdentifier = identifier
            stack.accessibilityTraits = .updatesFrequently
        } else {
            addSubview(arc)
            arc.exposeAsActivityIndicator(label: accessibilityLabel, identifier: identifier)
            if placement == .inline {
                pin(arc)
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func pin(_ view: UIView) {
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: leadingAnchor), view.trailingAnchor.constraint(equalTo: trailingAnchor),
            view.topAnchor.constraint(equalTo: topAnchor), view.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard placement == .fill, arc.superview === self else { return }
        let viewport = window == nil
            ? CGRect(origin: .zero, size: bounds.size)
            : convert(bounds, to: nil)
        let region: CGRect
        if usesPageRegion {
            let usable = window == nil
                ? viewport
                : convert(safeAreaLayoutGuide.layoutFrame, to: nil)
            region = LoadingRegionPolicy.region(
                viewport: viewport, usable: usable, fold: resolvedHinge(),
                keyboardTop: activeKeyboardTop() ?? UKDebugSimulatedKeyboard.top(in: window),
                bottomChromeTop: bottomChromeTopProvider?()
            )
        } else {
            region = FoldAvoidingPlacement.region(container: viewport, fold: hingeProvider?())
        }
        arc.center = CGPoint(x: region.midX, y: region.midY)
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsLayout()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        setNeedsLayout()
        if window != nil { installKeyboardObservers() }
    }

    // MARK: Keyboard-aware fill centre

    private var keyboardObserversInstalled = false

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// The keyboard's top over the owning controller's view, or nil while hidden. Read from
    /// the host because a gate view sits above the page's safe area.
    private func activeKeyboardTop() -> CGFloat? {
        var responder: UIResponder? = next
        while let current = responder {
            if let host = (current as? UIViewController)?.viewIfLoaded { return host.ukActiveKeyboardTop }
            responder = current.next
        }
        return nil
    }

    /// Re-centres while the keyboard animates in and out; the guide's frame changes
    /// outside our own bounds, so one layout pass cannot follow it.
    private func installKeyboardObservers() {
        guard !keyboardObserversInstalled else { return }
        keyboardObserversInstalled = true
        for name in [
            UIResponder.keyboardWillChangeFrameNotification,
            UIResponder.keyboardDidChangeFrameNotification,
            UIResponder.keyboardDidHideNotification,
        ] {
            NotificationCenter.default.addObserver(
                self, selector: #selector(keyboardFrameChanged), name: name, object: nil
            )
        }
    }

    @objc private func keyboardFrameChanged() {
        setNeedsLayout()
    }

    private func resolvedHinge() -> CGRect? {
        if let hingeProvider { return hingeProvider() }
        var responder: UIResponder? = self
        while let current = responder?.next {
            if let controller = current as? UIViewController { return controller.ukLayout.splitHinge }
            responder = current
        }
        return nil
    }

    #if DEBUG
    /// The arc's frame in window coordinates, for hosted geometry assertions of the
    /// fill centre (load-transition tests); nil while unplaced or off the fill path.
    var debugArcFrameInWindow: CGRect? {
        guard let window, arc.superview === self else { return nil }
        return arc.convert(arc.bounds, to: window)
    }
    #endif
}

/// The spinning arc.
final class UKArcView: UIView {
    var prefersDisplayRate = false {
        didSet { if prefersDisplayRate != oldValue { refreshAnimation() } }
    }
    private let track = CAShapeLayer()
    private let arc = CAShapeLayer()
    private let metrics: FestivalArcMetrics.Size
    nonisolated(unsafe) private var sceneObservers: [NSObjectProtocol] = []

    /// Creates an arc of a size.
    ///
    /// - Parameters:
    ///   - size: The shared track and diameter.
    ///   - frameSized: The host positions the fixed-size arc without Auto Layout.
    init(size: UKLoadingView.Size, frameSized: Bool = false) {
        metrics = size.metrics
        super.init(frame: CGRect(x: 0, y: 0, width: metrics.diameter, height: metrics.diameter))
        translatesAutoresizingMaskIntoConstraints = frameSized
        if !frameSized {
            NSLayoutConstraint.activate([
                widthAnchor.constraint(equalToConstant: metrics.diameter), heightAnchor.constraint(equalToConstant: metrics.diameter),
            ])
        }
        let inset = metrics.lineWidth / 2
        let rect = CGRect(x: 0, y: 0, width: metrics.diameter, height: metrics.diameter).insetBy(dx: inset, dy: inset)
        let circle = UIBezierPath(ovalIn: rect)
        for shape in [track, arc] {
            shape.fillColor = nil
            shape.lineWidth = metrics.lineWidth
            shape.frame = bounds
            layer.addSublayer(shape)
        }
        track.path = circle.cgPath
        arc.path = circle.cgPath
        arc.strokeStart = 0
        arc.strokeEnd = CGFloat(FestivalArcMetrics.sweep)
        arc.strokeColor = UIColor.white.cgColor
        arc.lineCap = .butt
        arc.transform = CATransform3DMakeRotation(Self.restingAngle, 0, 0, 1)
        registerForTraitChanges([UITraitAccessibilityContrast.self]) { (self: UKArcView, _) in self.applyTrack() }
        applyTrack()
        let center = NotificationCenter.default
        sceneObservers = [UIScene.didActivateNotification, UIScene.willDeactivateNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let changedSceneID = (note.object as? UIScene).map(ObjectIdentifier.init)
                MainActor.assumeIsolated {
                    guard let self, let ownScene = self.window?.windowScene,
                          let changedSceneID,
                          ObjectIdentifier(ownScene) == changedSceneID
                    else { return }
                    self.refreshAnimation(sceneActive: name == UIScene.didActivateNotification)
                }
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { sceneObservers.forEach { NotificationCenter.default.removeObserver($0) } }

    /// Speaks the arc as a busy indicator named `label`. XCUITest types an element by its
    /// class, and only a `UIActivityIndicatorView` is an `activityIndicator` (SwiftUI's
    /// `ProgressView` is one), so an invisible one carries the label over the drawn arc.
    ///
    /// - Parameters:
    ///   - label: The spoken name ("Loading text path").
    ///   - identifier: Accessibility identifier of the named busy indicator.
    func exposeAsActivityIndicator(label: String, identifier: String? = nil) {
        isAccessibilityElement = false
        let indicator = UIActivityIndicatorView(style: .medium)
        indicator.color = .clear
        indicator.hidesWhenStopped = false
        indicator.translatesAutoresizingMaskIntoConstraints = false
        indicator.isAccessibilityElement = true
        indicator.accessibilityLabel = label
        indicator.accessibilityIdentifier = identifier
        indicator.accessibilityTraits = .updatesFrequently
        addSubview(indicator)
        NSLayoutConstraint.activate([
            indicator.leadingAnchor.constraint(equalTo: leadingAnchor), indicator.trailingAnchor.constraint(equalTo: trailingAnchor),
            indicator.topAnchor.constraint(equalTo: topAnchor), indicator.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        if !DebugAnimationOverride.stillBackground { indicator.startAnimating() }
    }

    private func applyTrack() {
        let opacity = FestivalArcMetrics.trackOpacity(increasedContrast: UKAccessibility.systemIncreasedContrast(traitCollection))
        track.strokeColor = UIColor.white.withAlphaComponent(CGFloat(opacity)).cgColor
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        refreshAnimation()
    }

    /// Refreshes the repeating animation from the shared wall clock.
    ///
    /// Visibility changes never call this: a hidden arc keeps its animation and the
    /// render server simply has nothing to draw. Window and scene transitions call it.
    ///
    /// - Parameter sceneActive: An explicit scene state, or nil to read the owning window.
    func refreshAnimation(sceneActive: Bool? = nil) {
        arc.removeAnimation(forKey: "spin")
        arc.transform = CATransform3DMakeRotation(Self.restingAngle, 0, 0, 1)
        let active = sceneActive ?? (
            window?.windowScene?.activationState == .foregroundActive
                || window?.windowScene == nil
        )
        guard window != nil, active, FestivalArcMetrics.turns(
            still: DebugAnimationOverride.stillBackground
        ) else { return }
        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = Self.restingAngle
        spin.toValue = Self.restingAngle + 2 * .pi
        spin.duration = FestivalArcMetrics.period
        if prefersDisplayRate, !UKAccessibility.reduceMotion, !ProcessInfo.processInfo.isLowPowerModeEnabled,
           let maximum = window?.windowScene?.screen.maximumFramesPerSecond, maximum > 60 {
            spin.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: Float(maximum), preferred: Float(maximum))
        }
        spin.timingFunction = CAMediaTimingFunction(name: .linear)
        // Anchor the layer timeline to the phase used by SwiftUI's wall clock.
        let fraction = FestivalArcMetrics.angle(at: Date.timeIntervalSinceReferenceDate) / 360
        spin.beginTime = arc.convertTime(CACurrentMediaTime(), from: nil) - fraction * spin.duration
        spin.repeatCount = .infinity
        spin.isRemovedOnCompletion = false
        arc.add(spin, forKey: "spin")
    }

    private static let restingAngle = -135.0 * .pi / 180
}

// MARK: - Sync download arc

/// The sync busy composite: the app's standard small arc (24 pt diameter, 3 pt stroke)
/// with a static, strictly decorative download glyph centred in its hole (owner decision
/// 2026-12-23, R46 of `page-tools-and-nav-chrome`). The arc remains the app's standard
/// small arc and the slot geometry is unchanged; the glyph is the owner-chosen
/// differentiator that separates sync activity from generic loading, which stays a bare
/// ``UKArcView``.
///
/// The glyph never moves (no symbol effect) and fades with the composite's alpha, so it
/// adds zero motion. The busy-indicator contract is unchanged: forwards
/// ``exposeAsActivityIndicator(label:identifier:)`` to the inner arc and exposes its
/// carrier for visibility-driven accessibility toggling. Consumers: the header
/// ``UKSyncActivityIndicator`` and the Sync Settings status row.
final class UKSyncDownloadArcView: UIView {
    /// The glyph's SF Symbol name. An owner override is a one-line change here.
    static let glyphSymbolName = "arrow.down"

    /// The glyph's symbol configuration (size and weight). An owner override is a
    /// one-line change here.
    static let glyphConfiguration = UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)

    /// The standard small arc drawn inside the composite.
    let arc = UKArcView(size: .small)

    /// The hidden activity-indicator carrier, set by
    /// ``exposeAsActivityIndicator(label:identifier:)``.
    private(set) var activityIndicator: UIActivityIndicatorView?

    private let glyph = UIImageView()

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 24, height: 24))
        glyph.translatesAutoresizingMaskIntoConstraints = false
        glyph.image = UIImage(systemName: Self.glyphSymbolName, withConfiguration: Self.glyphConfiguration)
        glyph.tintColor = BrandUIColors.textPrimary
        glyph.contentMode = .scaleAspectFit
        glyph.isAccessibilityElement = false
        addSubview(arc)
        addSubview(glyph)
        // The arc carries its own 24x24 constraints; pinning the edges sizes the
        // composite to the slot without a second intrinsic-size source.
        NSLayoutConstraint.activate([
            arc.leadingAnchor.constraint(equalTo: leadingAnchor),
            arc.trailingAnchor.constraint(equalTo: trailingAnchor),
            arc.topAnchor.constraint(equalTo: topAnchor),
            arc.bottomAnchor.constraint(equalTo: bottomAnchor),
            glyph.centerXAnchor.constraint(equalTo: centerXAnchor),
            glyph.centerYAnchor.constraint(equalTo: centerYAnchor),
            // Stay inside the 18 pt hole (24 pt diameter minus the 3 pt stroke).
            glyph.widthAnchor.constraint(lessThanOrEqualToConstant: 18),
            glyph.heightAnchor.constraint(lessThanOrEqualToConstant: 18),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Speaks the inner arc as a busy indicator named `label` (see
    /// ``UKArcView/exposeAsActivityIndicator(label:identifier:)``) and captures the
    /// carrier so the header can toggle its accessibility with visibility.
    ///
    /// - Parameters:
    ///   - label: The spoken name ("Syncing").
    ///   - identifier: Accessibility identifier of the named busy indicator.
    func exposeAsActivityIndicator(label: String, identifier: String? = nil) {
        arc.exposeAsActivityIndicator(label: label, identifier: identifier)
        activityIndicator = arc.subviews.compactMap { $0 as? UIActivityIndicatorView }.first
    }

    /// Refreshes the inner arc's repeating animation from the shared wall clock.
    ///
    /// - Parameter sceneActive: An explicit scene state, or nil to read the owning window.
    func refreshAnimation(sceneActive: Bool? = nil) {
        arc.refreshAnimation(sceneActive: sceneActive)
    }
}

// MARK: - Service status

/// The full-page service status (``ServiceStatusView``): symbol, heading, message, a
/// monospaced-digit countdown when the issue retries by itself and a Retry / Retry Now
/// button (44 pt minimum). Counts down through ``ServiceRetryScheduler`` (announcements
/// and backoff are the shared ones) and calls `retry` when it reaches zero.
final class UKServiceStatusView: UIView {
    private let issue: ServiceIssue
    private let scope: String
    private let retry: () -> Void
    private var action: StatusAction? = nil
    private var messageOverride: String? = nil
    private let fallbackTitle: String
    private let countdownLabel = UKLabel(style: .body, monospacedDigit: true, lines: 0, alignment: .center)
    private let retryButton = UIButton(type: .system)
    private let scroll: UKScrollView
    private var task: Task<Void, Never>?
    private var remaining: Int?
    /// Clock the countdown sleeps on (a test clock in tests).
    var clock: any Clock<Duration> = ContinuousClock()
    var hingeProvider: (() -> CGRect?)? {
        get { (scroll as? UKCentredFillView)?.hingeProvider }
        set { (scroll as? UKCentredFillView)?.hingeProvider = newValue; scroll.setNeedsLayout() }
    }

    /// Creates the status view.
    ///
    /// - Parameters:
    ///   - issue: The service issue.
    ///   - title: Heading when the issue has none.
    ///   - scope: Backoff scope (defaults to the title).
    ///   - systemImage: Symbol override.
    ///   - retry: Called by the button and when the countdown ends.
    init(_ issue: ServiceIssue, title: String, scope: String? = nil, systemImage: String? = nil, retry: @escaping () -> Void,
         message: String? = nil, action: StatusAction? = nil, titleIdentifier: String = "fst.service-status.title",
         messageIdentifier: String = "fst.service-status.message", navigator: (any UKNavigating)? = nil,
         onViewTop: (() -> Void)? = nil) {
        self.issue = issue
        self.scope = scope ?? title
        self.retry = retry
        self.fallbackTitle = title
        self.messageOverride = message
        self.action = action ?? Self.offlineAction(issue, navigator: navigator, onViewTop: onViewTop)
        let resolvedMessage = message ?? Self.offlineMessage(issue)
        let resolvedImage = systemImage ?? Self.offlineSymbol(issue)
        let resolvedTitleID = Self.offlineTitleID(issue) ?? titleIdentifier
        let resolvedMessageID = Self.offlineMessageID(issue) ?? messageIdentifier
        scroll = resolvedMessage == nil ? UKScrollView() : UKCentredFillView(padding: 24)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let heading = issue.title ?? title
        let symbol = UIImageView(image: UIImage(systemName: resolvedImage ?? ServiceStatusView.symbolName(for: issue)))
        symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(font: UKFont.font(.largeTitle))
        symbol.tintColor = issue.retriesAutomatically ? BrandUIColors.gold : BrandUIColors.textPrimary
        symbol.contentMode = .scaleAspectFit
        symbol.isAccessibilityElement = false
        if issue.retriesAutomatically && !UKAccessibility.reduceMotion && !DebugAnimationOverride.stillBackground {
            symbol.addSymbolEffect(.pulse, options: .repeating)
        }
        let titleLabel = UKLabel(heading, style: .title2, weight: .bold, alignment: .center).asHeader()
        titleLabel.accessibilityIdentifier = resolvedTitleID
        let messageLabel = UKLabel(resolvedMessage ?? issue.message, style: .body, alignment: .center)
        messageLabel.accessibilityIdentifier = resolvedMessageID
        countdownLabel.accessibilityIdentifier = "fst.service-status.countdown"
        countdownLabel.isHidden = true
        var configuration = UIButton.Configuration.plain()
        configuration.baseForegroundColor = BrandUIColors.textPrimary
        configuration.background.backgroundColor = BrandUIColors.cardBackground
        configuration.background.cornerRadius = 10
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12)
        configureRetryButton(&configuration)
        let stack = UIStackView(arrangedSubviews: [symbol, titleLabel, messageLabel, countdownLabel, retryButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = false
        addSubview(scroll)
        if let fill = scroll as? UKCentredFillView {
            fill.contentContainer.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: fill.contentContainer.leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: fill.contentContainer.trailingAnchor),
                stack.topAnchor.constraint(equalTo: fill.contentContainer.topAnchor),
                stack.bottomAnchor.constraint(equalTo: fill.contentContainer.bottomAnchor),
            ])
        } else {
            scroll.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 24),
                stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -24),
                stack.topAnchor.constraint(greaterThanOrEqualTo: scroll.contentLayoutGuide.topAnchor, constant: 24),
                stack.bottomAnchor.constraint(lessThanOrEqualTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
                stack.centerYAnchor.constraint(equalTo: scroll.contentLayoutGuide.centerYAnchor),
                stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -48),
                scroll.contentLayoutGuide.heightAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.heightAnchor),
            ])
        }
        let holder = UILayoutGuide()
        scroll.addLayoutGuide(holder)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor), scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor), scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        retryButton.configuration = configuration
        updateRetryTitle()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    static func offlineAction(_ issue: ServiceIssue, navigator: (any UKNavigating)?, onViewTop: (() -> Void)?) -> StatusAction? {
        StatusAction.offline(issue, openSettings: { [weak navigator] in navigator?.openSyncSettings(focusRequest: $0) }, onViewTop: onViewTop)
    }
    static func offlineMessage(_ issue: ServiceIssue) -> String? {
        if case .offlineUnavailable(.sync) = issue { return issue.message }
        if case .offlineUnavailable(.publicationMismatchPaused) = issue { return issue.message }
        if case .offlineUnavailable(.beyondTopN) = issue { return issue.message }
        return nil
    }
    static func offlineSymbol(_ issue: ServiceIssue) -> String? {
        if case let .offlineUnavailable(state) = issue { return state.symbolName }
        return nil
    }
    static func offlineTitleID(_ issue: ServiceIssue) -> String? {
        if case .offlineUnavailable(.sync) = issue { return OfflineSyncAccessibility.title }
        if case let .offlineUnavailable(.profileDetailRequiresConnection(kind)) = issue {
            return OfflineUnavailability.profileDetailRequiresConnection(kind).identifier
        }
        return nil
    }
    static func offlineMessageID(_ issue: ServiceIssue) -> String? {
        if case .offlineUnavailable(.sync) = issue { return OfflineSyncAccessibility.message }
        return nil
    }

    private func configureRetryButton(_ configuration: inout UIButton.Configuration) {
        retryButton.accessibilityIdentifier = action?.identifier ?? "fst.service-status.retry"
        retryButton.isHidden = action?.title == nil && action != nil
        retryButton.addAction(UIAction { [weak self] _ in
            if let handler = self?.action?.handler { handler() } else { self?.retry() }
        }, for: .primaryActionTriggered)
        retryButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            retryButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
            retryButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
    }

    private func updateRetryTitle() {
        var configuration = retryButton.configuration ?? .plain()
        configuration.title = action?.title ?? (remaining == nil ? "Retry" : "Retry Now")
        configuration.titleTextAttributesTransformer = UKFont.titleTransformer(.body)
        retryButton.configuration = configuration
        retryButton.titleLabel?.adjustsFontForContentSizeCategory = true
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        task?.cancel()
        guard window != nil else { return }
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            await ServiceRetryScheduler.countdown(
                issue: self.issue, scope: self.scope, announcing: self.issue.title ?? self.fallbackTitle, clock: self.clock,
                update: { [weak self] in self?.setRemaining($0) }, retry: { [weak self] in self?.retry() }
            )
        }
    }

    private func setRemaining(_ seconds: Int?) {
        let changed = (remaining == nil) != (seconds == nil)
        remaining = seconds
        if let seconds {
            let apply = { [self] in
                countdownLabel.text = "Trying again in \(ServiceStatusView.clock(seconds))"
                countdownLabel.accessibilityLabel = "Trying again automatically in \(seconds) seconds"
            }
            if UKAccessibility.reduceMotion || countdownLabel.isHidden {
                apply()
            } else {
                UIView.transition(with: countdownLabel, duration: 0.25, options: .transitionCrossDissolve, animations: apply)
            }
        }
        countdownLabel.isHidden = seconds == nil
        if changed { updateRetryTitle() }
    }
}

/// The compact service status for inside a page or card (``ServiceStatusInline``): a
/// gold symbol, a footnote title (stacked on accessibility sizes), the countdown and an
/// optional 44 pt Retry button.
final class UKServiceStatusInlineView: UIView {
    private let issue: ServiceIssue
    private let scope: String
    private let retry: () -> Void
    private let titleText: String
    private let countdown = UKLabel(style: .footnote, monospacedDigit: true)
    private let retryButton = UIButton(type: .system)
    private let showsRetryButton: Bool
    private var action: StatusAction?
    private var messageOverride: String?
    private let systemImage: String?
    private var task: Task<Void, Never>?
    private var remaining: Int?
    private var horizontalConstraints: [NSLayoutConstraint] = []
    private var stackedConstraints: [NSLayoutConstraint] = []
    private var activeConstraints: [NSLayoutConstraint] = []
    private var firstLineAlignment: NSLayoutConstraint?
    /// Clock the countdown sleeps on (a test clock in tests).
    var clock: any Clock<Duration> = ContinuousClock()
    private var spokenTitleAndMessage: String {
        guard let messageOverride, !messageOverride.isEmpty, messageOverride != titleText else { return titleText }
        return titleText.hasSuffix(".") ? "\(titleText) \(messageOverride)" : "\(titleText). \(messageOverride)"
    }

    /// Creates the inline status.
    ///
    /// - Parameters:
    ///   - issue: The issue.
    ///   - scope: Backoff scope.
    ///   - showsRetryButton: Show the Retry button.
    ///   - fallbackTitle: Text when the issue has no title.
    ///   - retry: Called by the button and when the countdown ends.
    init(_ issue: ServiceIssue, scope: String, showsRetryButton: Bool = true, fallbackTitle: String? = nil, retry: @escaping () -> Void,
         action: StatusAction? = nil, message: String? = nil, systemImage: String? = nil, titleIdentifier: String = "fst.service-status.title",
         messageIdentifier: String = "fst.service-status.message", navigator: (any UKNavigating)? = nil,
         onViewTop: (() -> Void)? = nil) {
        self.issue = issue
        self.scope = scope
        self.retry = retry
        self.showsRetryButton = showsRetryButton
        self.action = action ?? UKServiceStatusView.offlineAction(issue, navigator: navigator, onViewTop: onViewTop)
        let resolvedMessage = message ?? UKServiceStatusView.offlineMessage(issue)
        self.messageOverride = resolvedMessage
        self.systemImage = systemImage ?? UKServiceStatusView.offlineSymbol(issue)
        titleText = issue.title ?? fallbackTitle ?? issue.message
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        accessibilityContainerType = .semanticGroup
        accessibilityIdentifier = "fst.service-status.inline"
        let symbol = UIImageView(image: UIImage(systemName: systemImage ?? ServiceStatusView.symbolName(for: issue)))
        symbol.tintColor = BrandUIColors.gold
        symbol.setContentHuggingPriority(.required, for: .horizontal)
        symbol.setContentCompressionResistancePriority(.required, for: .horizontal)
        symbol.isAccessibilityElement = false
        let title = UKLabel(titleText, style: .footnote)
        title.accessibilityIdentifier = UKServiceStatusView.offlineTitleID(issue) ?? titleIdentifier
        countdown.isHidden = true
        var textViews: [UIView] = [title]
        if let message = resolvedMessage {
            let body = UKLabel(message, style: .footnote)
            body.accessibilityIdentifier = UKServiceStatusView.offlineMessageID(issue) ?? messageIdentifier
            textViews.append(body)
        }
        textViews.append(countdown)
        let texts = UIStackView(arrangedSubviews: textViews)
        texts.axis = .vertical
        texts.spacing = 2
        let lead = UIStackView(arrangedSubviews: [symbol, texts])
        lead.axis = .horizontal
        lead.alignment = .firstBaseline
        lead.spacing = 10
        lead.translatesAutoresizingMaskIntoConstraints = false
        addSubview(lead)
        lead.leadingAnchor.constraint(equalTo: leadingAnchor).isActive = true
        if showsRetryButton && (self.action?.title != nil || self.action == nil) {
            retryButton.accessibilityIdentifier = action?.identifier ?? "fst.service-status.retry"
            retryButton.addAction(UIAction { [weak self] _ in
                if let handler = self?.action?.handler { handler() } else { self?.retry() }
            }, for: .primaryActionTriggered)
            retryButton.translatesAutoresizingMaskIntoConstraints = false
            retryButton.setContentHuggingPriority(.defaultHigh, for: .horizontal)
            retryButton.setContentCompressionResistancePriority(.required, for: .horizontal)
            retryButton.setContentCompressionResistancePriority(.required, for: .vertical)
            addSubview(retryButton)
            accessibilityElements = textViews + [retryButton]
            NSLayoutConstraint.activate([
                retryButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
                retryButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            ])
            let firstLine = retryButton.centerYAnchor.constraint(equalTo: title.topAnchor)
            firstLineAlignment = firstLine
            horizontalConstraints = [
                retryButton.trailingAnchor.constraint(equalTo: trailingAnchor),
                lead.trailingAnchor.constraint(lessThanOrEqualTo: retryButton.leadingAnchor, constant: -28),
                firstLine,
            ]
            // A first-line-aligned button and multiline message can each overhang the other.
            for view in [lead, retryButton] as [UIView] {
                horizontalConstraints += [
                    view.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
                    view.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
                ]
                let top = view.topAnchor.constraint(equalTo: topAnchor)
                let bottom = view.bottomAnchor.constraint(equalTo: bottomAnchor)
                top.priority = .defaultLow
                bottom.priority = .defaultLow
                horizontalConstraints += [top, bottom]
            }
            stackedConstraints = [
                lead.trailingAnchor.constraint(equalTo: trailingAnchor),
                lead.topAnchor.constraint(equalTo: topAnchor),
                retryButton.leadingAnchor.constraint(equalTo: leadingAnchor),
                retryButton.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
                retryButton.topAnchor.constraint(equalTo: lead.bottomAnchor, constant: 4),
                retryButton.bottomAnchor.constraint(equalTo: bottomAnchor),
            ]
            updateRetryTitle()
        } else {
            isAccessibilityElement = true
            accessibilityTraits = .staticText
            accessibilityLabel = spokenTitleAndMessage
            NSLayoutConstraint.activate([
                lead.trailingAnchor.constraint(equalTo: trailingAnchor),
                lead.topAnchor.constraint(equalTo: topAnchor),
                lead.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }
        applyAxis(lead, symbol: symbol)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: UKServiceStatusInlineView, _) in
            if self.showsRetryButton { self.updateRetryTitle() }
            self.applyAxis(lead, symbol: symbol)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func applyAxis(_ lead: UIStackView, symbol: UIImageView) {
        let stacked = UKFont.isAccessibilitySize(traitCollection)
        lead.alignment = stacked ? .top : .firstBaseline
        symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(
            font: UIFont.preferredFont(forTextStyle: .body, compatibleWith: traitCollection)
        )
        NSLayoutConstraint.deactivate(activeConstraints)
        firstLineAlignment?.constant =
            UIFont.preferredFont(forTextStyle: .footnote, compatibleWith: traitCollection).lineHeight / 2
        activeConstraints = stacked ? stackedConstraints : horizontalConstraints
        NSLayoutConstraint.activate(activeConstraints)
    }

    private func updateRetryTitle() {
        var configuration = UIButton.Configuration.plain()
        configuration.contentInsets = .zero
        configuration.baseForegroundColor = BrandUIColors.accentBlue
        configuration.title = action?.title ?? (remaining == nil ? "Retry" : "Retry Now")
        configuration.titleTextAttributesTransformer = UKFont.titleTransformer(.footnote, weight: .semibold)
        retryButton.configuration = configuration
        retryButton.titleLabel?.adjustsFontForContentSizeCategory = true
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        task?.cancel()
        guard window != nil else { return }
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            await ServiceRetryScheduler.countdown(
                issue: self.issue, scope: self.scope, announcing: nil, clock: self.clock,
                update: { [weak self] in self?.setRemaining($0) }, retry: { [weak self] in self?.retry() }
            )
        }
    }

    private func setRemaining(_ seconds: Int?) {
        let changed = (remaining == nil) != (seconds == nil)
        remaining = seconds
        countdown.isHidden = seconds == nil
        if let seconds {
            countdown.text = "Trying again in \(ServiceStatusView.clock(seconds))"
            countdown.accessibilityLabel = "Trying again automatically in \(seconds) seconds"
        }
        if showsRetryButton {
            if changed { updateRetryTitle() }
        } else {
            accessibilityLabel = seconds.map { "\(spokenTitleAndMessage) Trying again automatically in \($0) seconds." } ?? spokenTitleAndMessage
        }
    }
}

// MARK: - Disclosures

/// A gold notice on a `cardBackground` plate (``FreshnessDisclosure``), spoken as its
/// message.
final class UKFreshnessDisclosureView: UIView {
    /// Creates the notice.
    ///
    /// - Parameters:
    ///   - message: Text.
    ///   - symbol: SF Symbol name.
    ///   - identifier: Optional accessibility identifier for the notice.
    init(message: String, symbol: String, identifier: String? = nil) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        accessibilityIdentifier = identifier
        backgroundColor = BrandUIColors.cardBackground
        layer.cornerRadius = 12
        layer.cornerCurve = .continuous
        let icon = UIImageView(image: UIImage(systemName: symbol))
        icon.tintColor = BrandUIColors.gold
        icon.contentMode = .scaleAspectFit
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .body)
        icon.adjustsImageSizeForAccessibilityContentSizeCategory = true
        icon.translatesAutoresizingMaskIntoConstraints = false
        // Keep the decorative glyph from claiming the wrapping message's width during fitting.
        icon.widthAnchor.constraint(equalToConstant: 24).isActive = true
        let label = UKLabel(message, style: .body, color: BrandUIColors.gold)
        func updateLeading(_ label: UKLabel) {
            let traits = label.traitCollection
            // At accessibility sizes the preferred line metrics already provide SwiftUI's pitch.
            let paragraph = UKFont.isAccessibilitySize(traits)
                ? NSParagraphStyle.default : UKFont.swiftUILeading(.body, traits: traits)
            label.attributedText = NSAttributedString(string: message, attributes: [.paragraphStyle: paragraph])
        }
        updateLeading(label)
        label.registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (label: UKLabel, _) in
            updateLeading(label)
        }
        let stack = UIStackView(arrangedSubviews: [icon, label])
        stack.spacing = 12
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12), stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 20), stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -20),
        ])
        isAccessibilityElement = true
        accessibilityLabel = message
        accessibilityTraits = .staticText
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

/// The "Update failed" line (``RefreshErrorBanner``): a gold warning symbol and message,
/// identifier `fst.songs.refresh-error`.
final class UKRefreshErrorBanner: UIView {
    /// Creates the banner.
    ///
    /// - Parameter message: The failure reason.
    init(message: String) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let icon = UIImageView(image: UIImage(systemName: "exclamationmark.triangle"))
        icon.tintColor = BrandUIColors.gold
        icon.setContentHuggingPriority(.required, for: .horizontal)
        let label = UKLabel("Update failed: \(message)", color: BrandUIColors.gold)
        let stack = UIStackView(arrangedSubviews: [icon, label])
        stack.spacing = 6
        stack.alignment = .firstBaseline
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        isAccessibilityElement = true
        accessibilityLabel = "Update failed: \(message)"
        accessibilityIdentifier = "fst.songs.refresh-error"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
#endif
