#if os(iOS)
import FestivalCore
import FestivalDesign
@preconcurrency import ObjectiveC
import UIKit

// MARK: - Carousel

/// The single-stage UIKit first-run carousel. A request first fades the committed
/// slide, then remounts only the incoming slide; the chrome remains fixed.
@MainActor
final class UKFirstRunCarouselViewController: UIViewController, UIGestureRecognizerDelegate {
    private let page: FirstRunPageKey
    private let slides: [FirstRunSlide]
    private let session: FestivalSession
    private let scoreHistoryEntries: [ScoreHistoryEntry]
    private let onFinish: () -> Void
    private let body = UIView()
    private let dots: UKFirstRunDots
    private let primary: UIButton
    private let primaryLabel: UKLabel
    private var state: FirstRunCarouselState
    private var activeSlide: UKFirstRunSlideView?
    private var previewController: UIViewController?
    private var fadeAnimator: UIViewPropertyAnimator?
    private var accessibilityObserver: UKAccessibilityObserver?
    private var lastLayout = ""
    private(set) var viewing: FirstRunViewing
    private(set) var appliedPlan: FirstRunModalLayout?

    /// Called after a measured layout change so the presentation can update detents.
    var geometryDidChange: (() -> Void)?

    /// Maximum narration height at a given width for all offered slides.
    func measuredNarrationHeight(width: CGFloat) -> CGFloat {
        slides.map { measuredNarrationHeight(for: $0, width: width) }.max() ?? 0
    }

    /// Footer needed by the current text scale.
    func stackedFooterHeight(regularWidth: Bool) -> CGFloat {
        guard slides.count > 1 else { return primaryTargetHeight + 20 }
        return primaryTargetHeight + 44 + (regularWidth ? 16 : 12)
    }

    /// Inline-footer height needed by the current primary label.
    func inlineFooterHeight() -> CGFloat { primaryTargetHeight + 16 }

    /// Preferred stage budget published by the mounted slide's demo.
    var preferredDemoHeight: Double {
        Double(activeSlide?.demoMetrics.preferredHeight ?? 300)
    }

    /// Pages shown so far.
    var viewedSlides: [FirstRunSlide] { viewing.seenSlides(slides) }

    /// Creates the carousel.
    init(
        page: FirstRunPageKey, slides: [FirstRunSlide], session: FestivalSession,
        onFinish: @escaping () -> Void
    ) {
        self.page = page
        self.slides = slides
        self.session = session
        let calendar = Calendar.current
        let anchor = FirstRunDemoPool.scoreHistoryDemoAnchor(calendar: calendar)
        scoreHistoryEntries = FirstRunDemoPool.scoreHistoryDemo(now: anchor, calendar: calendar)
        self.onFinish = onFinish
        state = FirstRunCarouselState(count: slides.count)
        viewing = FirstRunViewing(slides: slides)
        dots = UKFirstRunDots(count: slides.count)
        primary = UKSettingsButtons.prominent(
            "", font: UKFont.font(.headline), identifier: "fst.first-run.next", verticalPadding: 12
        ) {}
        primaryLabel = UKLabel("Next", style: .headline, alignment: .center)
        primaryLabel.textColor = UKAccentText.prominentColors(
            increasedContrast: UKAccessibility.moreContrast
        ).label
        primaryLabel.isAccessibilityElement = false
        super.init(nibName: nil, bundle: nil)
        title = page.guideTitle
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        navigationItem.largeTitleDisplayMode = .never
        primary.translatesAutoresizingMaskIntoConstraints = true
        dots.translatesAutoresizingMaskIntoConstraints = true
        // The frame-laid split footer stretches the wrapping title label, so pin it centered.
        primary.configuration?.titleAlignment = .center
        primary.contentHorizontalAlignment = .center
        primary.titleLabel?.textAlignment = .center
        primary.addSubview(primaryLabel)
        NSLayoutConstraint.activate([
            primaryLabel.leadingAnchor.constraint(
                greaterThanOrEqualTo: primary.leadingAnchor, constant: 12
            ),
            primaryLabel.trailingAnchor.constraint(
                lessThanOrEqualTo: primary.trailingAnchor, constant: -12
            ),
            primaryLabel.centerXAnchor.constraint(equalTo: primary.centerXAnchor),
            primaryLabel.centerYAnchor.constraint(equalTo: primary.centerYAnchor),
        ])
        body.accessibilityIdentifier = "fst.first-run.body"
        body.addSubview(dots)
        body.addSubview(primary)
        view.addSubview(body)
        dots.isHidden = slides.count <= 1
        dots.onSelect = { [weak self] position in self?.go(to: position) }
        primary.addAction(UIAction { [weak self] _ in self?.primaryTapped() }, for: .touchUpInside)

        let swipe = UIPanGestureRecognizer(target: self, action: #selector(swiped(_:)))
        swipe.cancelsTouchesInView = false
        swipe.delegate = self
        body.addGestureRecognizer(swipe)
        registerForTraitChanges([
            UITraitPreferredContentSizeCategory.self,
            UITraitHorizontalSizeClass.self,
            UITraitVerticalSizeClass.self,
        ]) { (self: UKFirstRunCarouselViewController, _) in
            self.cancelPendingFade()
            self.configureRailChrome()
            self.view.setNeedsLayout()
            self.geometryDidChange?()
            Task { @MainActor [weak self] in
                await Task.yield()
                guard let self else { return }
                self.view.setNeedsLayout()
                self.view.layoutIfNeeded()
                self.geometryDidChange?()
            }
        }
        accessibilityObserver = UKAccessibilityObserver { [weak self] in
            guard let self else { return }
            self.primaryLabel.textColor = UKAccentText.prominentColors(
                increasedContrast: UKAccessibility.moreContrast
            ).label
            if UKAccessibility.reduceMotion {
                self.cancelPendingFade()
                self.activeSlide?.alpha = 1
                self.activeSlide?.cancelEntrance()
            }
            self.applyLayout()
            self.geometryDidChange?()
        }

        configureRailChrome()
        // The first slide stays at its entrance start until the sheet finishes presenting
        // (`presentationDidFinish`), so its settled state never flashes before the entrance.
        mount(at: 0, animated: false, activates: false)
        updateControls(animated: false)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let safe = view.safeAreaLayoutGuide.layoutFrame
        body.frame = safe
        applyLayout()
    }

    override func viewWillTransition(
        to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator
    ) {
        cancelPendingFade()
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate { _ in self.applyLayout() } completion: { _ in
            self.geometryDidChange?()
        }
    }

    // MARK: Lifecycle

    /// Starts the initial entrance in the presentation transition's completion.
    func presentationDidFinish(animated: Bool) {
        configureRailChrome()
        guard state.finishOpening() else { return }
        activeSlide?.setActive(true, animated: animated && !UKAccessibility.reduceMotion)
    }

    /// Cancels outstanding work exactly once before the owning sheet dismisses.
    @discardableResult
    func beginDismissal() -> Bool {
        guard state.dismiss() else { return false }
        fadeAnimator?.stopAnimation(true)
        fadeAnimator?.finishAnimation(at: .current)
        fadeAnimator = nil
        activeSlide?.cancelEntrance()
        return true
    }

    // MARK: Layout

    private func applyLayout() {
        guard body.bounds.width > 0, body.bounds.height > 0 else { return }
        let width = Double(body.bounds.width)
        let height = Double(body.bounds.height)
        var railLeading = false
        var railTrailing = false
        if #available(iOS 27.1, *) {
            switch traitCollection.verticalBarEdge {
            case .leading: railLeading = true
            case .trailing: railTrailing = true
            default: break
            }
        }
        let leading = railLeading ? 0.0 : 24.0
        let trailing = railTrailing ? 0.0 : 24.0
        let regular = traitCollection.horizontalSizeClass == .regular
        let stackedFooter = Double(stackedFooterHeight(regularWidth: regular))
        let stackedWidth = max(0, min(720, width - leading - trailing))
        let metrics = activeSlide?.demoMetrics ?? FirstRunDemoMetrics()
        let maximumDemoWidth = min(360, max(0, stackedWidth - 16 - 220))
        let preferredDemoWidth = min(
            360, 0.52 * max(0, stackedWidth - 16), maximumDemoWidth
        )
        let demoWidth = min(
            maximumDemoWidth,
            max(Double(metrics.minimumWidth), preferredDemoWidth)
        )
        let splitWidth = max(220, stackedWidth - 16 - demoWidth)
        let stackedTextHeight = activeSlide?.measuredNarrationHeight(
            width: CGFloat(max(0, stackedWidth - 48))
        ) ?? measuredNarrationHeight(width: CGFloat(max(0, stackedWidth - 48)))
        let splitTextHeight = activeSlide?.measuredNarrationHeight(
            width: CGFloat(max(0, splitWidth - 48))
        ) ?? measuredNarrationHeight(width: CGFloat(max(0, splitWidth - 48)))
        let narrowDemoWidth = FirstRunModalLayout.splitNarrowDemoWidth(
            minimumDemoWidth: Double(metrics.minimumWidth)
        )
        let narrowSplitWidth = max(220, stackedWidth - 16 - narrowDemoWidth)
        let narrowSplitTextHeight: Double? = narrowSplitWidth > splitWidth
            ? activeSlide.map { Double($0.measuredNarrationHeight(width: CGFloat(max(0, narrowSplitWidth - 48)))) }
            : nil
        let layoutInput = FirstRunModalLayout.Input(
            width: width, height: height, leadingMargin: leading, trailingMargin: trailing,
            stackedNarrationHeight: stackedTextHeight,
            splitNarrationHeight: splitTextHeight,
            narrowSplitNarrationHeight: narrowSplitTextHeight,
            minimumNarrationLineHeight: minimumNarrationLineHeight,
            minimumDemoHeight: Double(metrics.minimumHeight),
            minimumDemoWidth: Double(metrics.minimumWidth),
            preferredDemoHeight: Double(metrics.preferredHeight),
            stackedFooterHeight: stackedFooter,
            inlineFooterHeight: Double(inlineFooterHeight()),
            singleSlide: slides.count == 1
        )
        var plan = FirstRunModalLayout.solve(layoutInput)
        if let measured = activeSlide?.demoBodyHeight(width: CGFloat(plan.stage.width)),
           measured > metrics.minimumHeight,
           measured > CGFloat(plan.stage.height) {
            plan = FirstRunModalLayout.solve(.init(
                width: layoutInput.width, height: layoutInput.height,
                leadingMargin: layoutInput.leadingMargin,
                trailingMargin: layoutInput.trailingMargin,
                stackedNarrationHeight: layoutInput.stackedNarrationHeight,
                splitNarrationHeight: layoutInput.splitNarrationHeight,
                narrowSplitNarrationHeight: layoutInput.narrowSplitNarrationHeight,
                minimumNarrationLineHeight: layoutInput.minimumNarrationLineHeight,
                minimumDemoHeight: max(
                    Double(metrics.minimumHeight), Double(measured)
                ),
                minimumDemoWidth: layoutInput.minimumDemoWidth,
                preferredDemoHeight: layoutInput.preferredDemoHeight,
                stackedFooterHeight: layoutInput.stackedFooterHeight,
                inlineFooterHeight: layoutInput.inlineFooterHeight,
                singleSlide: layoutInput.singleSlide
            ))
        }
        appliedPlan = plan
        activeSlide?.frame = body.bounds
        activeSlide?.apply(plan)
        layoutFooter(plan)
        body.bringSubviewToFront(dots)
        body.bringSubviewToFront(primary)

        let signature = "\(Int(width.rounded()))|\(Int(height.rounded()))|\(traitCollection.preferredContentSizeCategory.rawValue)|\(plan)"
        if signature != lastLayout {
            lastLayout = signature
            geometryDidChange?()
        }
    }

    private func layoutFooter(_ plan: FirstRunModalLayout) {
        let footer = CGRect(plan.footer)
        switch plan.footerArrangement {
        case .single:
            dots.isHidden = true
            primary.frame = CGRect(
                x: footer.minX, y: footer.minY + 8,
                width: footer.width, height: primaryTargetHeight
            )
        case .stacked:
            dots.frame = CGRect(
                x: footer.minX, y: footer.minY + 0,
                width: footer.width, height: 44
            )
            primary.frame = CGRect(
                x: footer.minX, y: footer.minY + 44,
                width: footer.width, height: primaryTargetHeight
            )
        case .inline:
            if plan.arrangement == .split {
                let planDemoWidth = CGFloat(plan.stage.width)
                let demoCenter = footer.minX + planDemoWidth / 2
                let positionWidth = min(footer.width, planDemoWidth)
                dots.frame = CGRect(
                    x: demoCenter - positionWidth / 2,
                    y: footer.minY + (footer.height - 44) / 2,
                    width: positionWidth, height: 44
                )
                primary.frame = CGRect(
                    x: CGFloat(plan.narration.x), y: footer.minY + 8,
                    width: CGFloat(plan.narration.width), height: primaryTargetHeight
                )
            } else {
                let actionWidth = max(160, footer.width * 0.52)
                let positionWidth = max(0, footer.width - actionWidth - 8)
                dots.frame = CGRect(
                    x: footer.minX,
                    y: footer.minY + (footer.height - 44) / 2,
                    width: positionWidth, height: 44
                )
                primary.frame = CGRect(
                    x: footer.maxX - actionWidth, y: footer.minY + 8,
                    width: actionWidth, height: primaryTargetHeight
                )
            }
        }
        dots.setNeedsLayout()
    }

    private var minimumNarrationLineHeight: Double {
        Double(ceil(UKFont.font(.subheadline).lineHeight))
    }

    private var primaryTargetHeight: CGFloat {
        let width = max(44, body.bounds.width - 32)
        let measured = primaryLabel.sizeThatFits(
            CGSize(width: width, height: .greatestFiniteMagnitude)
        ).height
        return max(50, ceil(measured + 24))
    }

    private func measuredNarrationHeight(for slide: FirstRunSlide, width: CGFloat) -> CGFloat {
        guard width > 0 else { return 0 }
        let title = UKLabel(slide.title, style: .title2, weight: .bold, alignment: .center)
        let copy = FirstRunCopy.touch(slideID: slide.id, catalogue: slide.description)
        let description = UKLabel(copy, style: .subheadline, alignment: .center)
        title.adjustsFontForContentSizeCategory = true
        description.adjustsFontForContentSizeCategory = true
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineSpacing = 2
        description.attributedText = NSAttributedString(
            string: copy, attributes: [.paragraphStyle: paragraph]
        )
        let size = CGSize(width: width, height: .greatestFiniteMagnitude)
        return ceil(title.sizeThatFits(size).height + 10 + description.sizeThatFits(size).height)
    }

    // MARK: Paging

    private var controls: FirstRunControls { FirstRunControls.forPage(state.index, of: slides.count) }

    private func primaryTapped() {
        guard state.phase == .idle else { return }
        if controls.primaryFinishes { finish() } else { go(to: state.index + 1) }
    }

    private func goBack() { go(to: state.index - 1) }

    private func go(to position: Int) {
        guard state.request(position) else { return }
        if UKAccessibility.reduceMotion || DebugAnimationOverride.stillBackground {
            commitFade()
            return
        }
        activeSlide?.allowsInteraction = false
        let animator = UIViewPropertyAnimator(
            duration: FirstRunMotion.exitSeconds,
            controlPoint1: CGPoint(x: 0.42, y: 0),
            controlPoint2: CGPoint(x: 1, y: 1)
        ) {
            self.activeSlide?.alpha = 0
        }
        animator.addCompletion { [weak self] position in
            guard position == .end, let self else { return }
            self.commitFade()
        }
        fadeAnimator = animator
        animator.startAnimation()
    }

    private func commitFade() {
        guard let index = state.commitFade() else { return }
        fadeAnimator = nil
        unmount()
        mount(at: index, animated: true)
        viewing.view(index, of: slides)
        dots.setIndex(index, animated: true)
        updateControls(animated: true)
        if let narration = activeSlide?.narrationAccessibilityElement {
            UIAccessibility.post(notification: .layoutChanged, argument: narration)
        }
    }

    private func cancelPendingFade() {
        guard state.cancelFade() else { return }
        fadeAnimator?.stopAnimation(true)
        fadeAnimator?.finishAnimation(at: .start)
        fadeAnimator = nil
        activeSlide?.alpha = 1
        activeSlide?.allowsInteraction = true
    }

    private func finish() {
        onFinish()
    }

    private func mount(at index: Int, animated: Bool, activates: Bool = true) {
        guard slides.indices.contains(index) else { return }
        let preview = UKFirstRunControllerPreview.make(for: slides[index].id)
        if let controller = preview?.controller {
            addChild(controller)
            previewController = controller
        }
        let slide = UKFirstRunSlideView(
            page: page, slide: slides[index], session: session,
            scoreHistoryEntries: scoreHistoryEntries, preview: preview
        ) { [weak self] in
            self?.ukWindowLayout ?? .standardPhone
        }
        activeSlide = slide
        slide.translatesAutoresizingMaskIntoConstraints = true
        slide.frame = body.bounds
        slide.alpha = 1
        slide.setActive(false, animated: false)
        body.insertSubview(slide, at: 0)
        body.accessibilityElements = [slide, dots, primary]
        preview?.controller.didMove(toParent: self)
        slide.geometryDidChange = { [weak self, weak slide] in
            guard let self, self.activeSlide === slide else { return }
            Task { @MainActor [weak self] in
                await Task.yield()
                guard let self else { return }
                self.view.setNeedsLayout()
                self.view.layoutIfNeeded()
                self.geometryDidChange?()
            }
        }
        applyLayout()
        if activates { slide.setActive(true, animated: animated) }
    }

    private func unmount() {
        previewController?.willMove(toParent: nil)
        previewController?.removeFromParent()
        previewController = nil
        activeSlide?.removeFromSuperview()
        activeSlide = nil
    }

    private func updateControls(animated: Bool) {
        let value = controls
        primaryLabel.text = value.primaryTitle
        primary.accessibilityLabel = value.primaryTitle
        primaryLabel.invalidateIntrinsicContentSize()
        primary.setNeedsLayout()
        primary.accessibilityIdentifier = value.primaryFinishes
            ? "fst.first-run.done" : "fst.first-run.next"
        navigationItem.setLeftBarButton(
            makeLeftItem(showsBack: value.showsBack),
            animated: animated
        )
    }

    private var hasVerticalBar: Bool {
        guard #available(iOS 27.1, *) else { return false }
        switch traitCollection.verticalBarEdge {
        case .leading, .trailing: return true
        default: return false
        }
    }

    /// Uses the gate-failure custom-view ladder only when the Duo bar is vertical.
    private func configureRailChrome() {
        navigationController?.navigationBar.clipsToBounds = !hasVerticalBar
        configureRailTitle()
        let close = if hasVerticalBar {
            UIBarButtonItem(customView: UKFirstRunRailTarget(
                visual: UKSystemClose.button(identifier: "") {},
                identifier: "fst.first-run.close", label: "Close"
            ) { [weak self] in self?.finish() })
        } else {
            UKSystemClose.barButton(identifier: "fst.first-run.close") { [weak self] in self?.finish() }
        }
        if #available(iOS 27.1, *) { close.axisBehavior = .horizontalOnly }
        navigationItem.rightBarButtonItem = close
        navigationItem.setLeftBarButton(
            makeLeftItem(showsBack: controls.showsBack),
            animated: false
        )
    }

    private func configureRailTitle() {
        guard hasVerticalBar else {
            navigationItem.titleView = nil
            return
        }
        if let label = navigationItem.titleView as? UKLabel {
            label.text = title
            return
        }
        let label = UKLabel(
            title ?? "",
            style: .headline,
            weight: .semibold,
            lines: 1,
            alignment: .center
        )
        label.accessibilityIdentifier = "fst.first-run.title"
        label.accessibilityTraits = .header
        navigationItem.titleView = label
    }

    private func makeLeftItem(showsBack: Bool) -> UIBarButtonItem? {
        if showsBack { return makeBackItem() }
        return nil
    }

    private func makeBackItem() -> UIBarButtonItem {
        let item: UIBarButtonItem
        if hasVerticalBar {
            var configuration = UIButton.Configuration.plain()
            configuration.image = UIImage(systemName: "chevron.backward")
            configuration.baseForegroundColor = BrandUIColors.accentBlue
            configuration.contentInsets = .zero
            item = UIBarButtonItem(customView: UKFirstRunRailTarget(
                visual: UIButton(configuration: configuration),
                identifier: "fst.first-run.back", label: "Back"
            ) { [weak self] in self?.goBack() })
        } else {
            item = UIBarButtonItem(
                title: "Back", image: UIImage(systemName: "chevron.backward"),
                primaryAction: UIAction { [weak self] _ in self?.goBack() }
            )
            item.tintColor = BrandUIColors.accentBlue
            item.accessibilityIdentifier = "fst.first-run.back"
            item.accessibilityLabel = "Back"
        }
        if #available(iOS 27.1, *) { item.axisBehavior = .horizontalOnly }
        return item
    }

    // MARK: Gestures and keys

    @objc private func swiped(_ recognizer: UIPanGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        let translation = recognizer.translation(in: body)
        guard abs(translation.x) >= FirstRunMotion.swipeThreshold,
              abs(translation.x) > abs(translation.y)
        else { return }
        let leftMovesForward = traitCollection.layoutDirection == .leftToRight
        let next = leftMovesForward ? translation.x < 0 : translation.x > 0
        go(to: state.index + (next ? 1 : -1))
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }

    override var keyCommands: [UIKeyCommand]? {
        let back = UIKeyCommand(
            title: "Previous guide page", action: #selector(previousPage), input: UIKeyCommand.inputLeftArrow
        )
        let next = UIKeyCommand(
            title: "Next guide page", action: #selector(nextPage), input: UIKeyCommand.inputRightArrow
        )
        back.wantsPriorityOverSystemBehavior = true
        next.wantsPriorityOverSystemBehavior = true
        return (super.keyCommands ?? []) + [back, next]
    }

    @objc private func previousPage() { go(to: state.index - 1) }
    @objc private func nextPage() { go(to: state.index + 1) }
}

/// A 44 pt horizontal-bar target around a standard visual control.
@MainActor
private final class UKFirstRunRailTarget: UIControl {
    override var intrinsicContentSize: CGSize { CGSize(width: 44, height: 44) }
    override var accessibilityFrame: CGRect {
        get {
            let frame = super.accessibilityFrame
            return frame.height < 44
                ? frame.insetBy(dx: 0, dy: -((44 - frame.height) / 2)) : frame
        }
        set { super.accessibilityFrame = newValue }
    }

    init(
        visual: UIButton, identifier: String, label: String,
        action: @escaping () -> Void
    ) {
        super.init(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityIdentifier = identifier
        accessibilityLabel = label
        visual.isAccessibilityElement = false
        visual.isUserInteractionEnabled = false
        visual.translatesAutoresizingMaskIntoConstraints = false
        addSubview(visual)
        NSLayoutConstraint.activate([
            visual.centerXAnchor.constraint(equalTo: centerXAnchor),
            visual.centerYAnchor.constraint(equalTo: centerYAnchor),
            visual.widthAnchor.constraint(equalToConstant: 44),
            visual.heightAnchor.constraint(equalToConstant: 44),
        ])
        addAction(UIAction { _ in action() }, for: .touchUpInside)
        setContentHuggingPriority(.required, for: .horizontal)
        setContentHuggingPriority(.required, for: .vertical)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func sizeThatFits(_ size: CGSize) -> CGSize { intrinsicContentSize }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let expansion = max(0, (44 - bounds.height) / 2)
        return bounds.insetBy(dx: 0, dy: -expansion).contains(point)
    }
}

private extension CGRect {
    init(_ rect: FirstRunModalLayout.Rect) {
        self.init(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
    }
}

// MARK: - Page dots

/// White page dots: the current page is solid and enlarged; others are translucent.
/// Direct taps are enabled only when every hit slot is at least 44 points wide.
@MainActor
final class UKFirstRunDots: UIView {
    private let count: Int
    private let dotViews: [UIView]
    private let slots: [UIView]
    private var directTaps = false
    /// Called with the tapped page.
    var onSelect: ((Int) -> Void)?
    /// The current page.
    private(set) var index = 0

    /// Creates the dots.
    ///
    /// - Parameter count: Number of pages.
    init(count: Int) {
        self.count = count
        dotViews = (0..<count).map { _ in
            let dot = UIView()
            dot.layer.cornerRadius = 4
            dot.translatesAutoresizingMaskIntoConstraints = false
            dot.widthAnchor.constraint(equalToConstant: 8).isActive = true
            dot.heightAnchor.constraint(equalToConstant: 8).isActive = true
            return dot
        }
        slots = dotViews.enumerated().map { position, dot in
            let slot = UIView()
            slot.translatesAutoresizingMaskIntoConstraints = true
            slot.tag = position
            return slot
        }
        super.init(frame: .zero)
        for (slot, dot) in zip(slots, dotViews) {
            slot.addSubview(dot)
            NSLayoutConstraint.activate([
                dot.centerXAnchor.constraint(equalTo: slot.centerXAnchor),
                dot.centerYAnchor.constraint(equalTo: slot.centerYAnchor),
            ])
            slot.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
            addSubview(slot)
        }
        isAccessibilityElement = true
        accessibilityTraits = .adjustable
        accessibilityLabel = "Page"
        accessibilityIdentifier = "fst.first-run.dots"
        setIndex(0, animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard count > 0 else { return }
        directTaps = bounds.width / CGFloat(count) >= 44
        let spacing = directTaps ? min(44, bounds.width / CGFloat(count)) : 12
        let groupWidth = spacing * CGFloat(count)
        let start = (bounds.width - groupWidth) / 2
        for (position, slot) in slots.enumerated() {
            slot.frame = CGRect(
                x: start + CGFloat(position) * spacing,
                y: directTaps ? 0 : 8,
                width: spacing,
                height: directTaps ? 44 : 28
            )
            slot.isUserInteractionEnabled = directTaps
        }
    }

    /// Sets the page and optionally animates colour and scale with the web's CSS ease.
    func setIndex(_ value: Int, animated: Bool) {
        guard (0..<count).contains(value) else { return }
        let old = index
        index = value
        accessibilityValue = "\(index + 1) of \(count)"
        let animations = {
            for (position, dot) in self.dotViews.enumerated() {
                dot.backgroundColor = UIColor.white.withAlphaComponent(position == value ? 1 : 0.35)
                dot.transform = position == value
                    ? CGAffineTransform(scaleX: FirstRunMotion.activeDotScale, y: FirstRunMotion.activeDotScale)
                    : .identity
            }
        }
        if !animated || old == value {
            animations()
        } else {
            UIViewPropertyAnimator(
                duration: FirstRunMotion.dotSeconds,
                controlPoint1: CGPoint(x: 0.25, y: 0.1),
                controlPoint2: CGPoint(x: 0.25, y: 1),
                animations: animations
            ).startAnimation()
        }
    }

    @objc private func tapped(_ recognizer: UITapGestureRecognizer) {
        guard directTaps, let tag = recognizer.view?.tag else { return }
        onSelect?(tag)
    }

    override func accessibilityIncrement() {
        onSelect?(min(count - 1, index + 1))
    }

    override func accessibilityDecrement() {
        onSelect?(max(0, index - 1))
    }
}

// MARK: - One slide

/// One active slide. Its measured demo receives the stage publication, while one
/// static-text narration combines the title and description for VoiceOver.
@MainActor
final class UKFirstRunSlideView: UIView {
    private let slide: FirstRunSlide
    private let layoutProvider: () -> DeviceLayout
    private let contentScroll = UKScrollView()
    private let narrationScroll = UKScrollView()
    private let demoSlot: UKFirstRunDemoSlot
    private let songsPreview: UKFirstRunSongsPreview?
    private let cataloguePreview: UKFirstRunSongListPreview?
    private let rankingsPreview: UKFirstRunRankingsPreview?
    private let songScoresPreview: UKFirstRunSongScoresPreview?
    private let rivalsPreview: UKFirstRunRivalPlaybackView?
    private let competitionPreview: UKFirstRunCompetitionPreview?
    private let statisticsPreview: UKFirstRunStatisticsPreview?
    private let topSongsPreview: UKFirstRunTopSongsPreview?
    private let songChartPreview: UKFirstRunSongChartPreview?
    private let pathsPreview: UKFirstRunPathsPreview?
    private let pillPreview: UKFirstRunPillSpecimen?
    private let titleLabel: UKLabel
    private let descriptionLabel: UKLabel
    private var narrationHeight: CGFloat = 0

    /// Enables or disables touch in an opted-in interactive demo during a fade.
    var allowsInteraction = true {
        didSet {
            demoSlot.setInteractionAllowed(allowsInteraction)
            demoSlot.setActive(
                allowsInteraction && isActiveSlide, animated: allowsInteraction && isActiveSlide
            )
        }
    }

    /// The one narration accessibility stop.
    var narrationAccessibilityElement: UIView {
        demoSlot.isInteractive ? narrationScroll : self
    }

    /// Stage metrics for the mounted demo.
    var demoMetrics: FirstRunDemoMetrics { demoSlot.metrics }
    /// The mounted demo changed a stage-size requirement after trait reflow.
    var geometryDidChange: (() -> Void)?
    /// Body-mode height measured at the actual stage width.
    func demoBodyHeight(width: CGFloat) -> CGFloat? {
        demoSlot.bodyHeight(width: width)
    }

    /// Whether this slide is the page on screen.
    private(set) var isActiveSlide = false

    /// Creates the slide.
    ///
    /// - Parameters:
    ///   - page: The guide's page.
    ///   - slide: The slide.
    ///   - session: The session supplying catalogue songs for previews.
    ///   - scoreHistoryEntries: The presentation's frozen Score History samples.
    ///   - preview: An optional read-only preview with its child already attached.
    ///   - layout: The window layout provider (compact height shortens the demo).
    init(
        page: FirstRunPageKey, slide: FirstRunSlide, session: FestivalSession,
        scoreHistoryEntries: [ScoreHistoryEntry],
        preview: UKFirstRunControllerPreview?, layout: @escaping () -> DeviceLayout
    ) {
        self.slide = slide
        songsPreview = switch slide.id {
        case "songs-song-list": UKFirstRunSongsPreview(session: session, kind: .songList)
        case "songs-icons": UKFirstRunSongsPreview(session: session, kind: .instrumentIcons)
        case "songs-metadata": UKFirstRunSongsPreview(session: session, kind: .metadata)
        case "songs-shop-highlight": UKFirstRunSongsPreview(session: session, kind: .shop(.highlights))
        case "songs-new-in-shop": UKFirstRunSongsPreview(session: session, kind: .shop(.new))
        case "songs-leaving-tomorrow": UKFirstRunSongsPreview(session: session, kind: .shop(.leaving))
        case "shop-highlighting": UKFirstRunSongsPreview(session: session, kind: .itemShopRows(nil))
        case "shop-new-items": UKFirstRunSongsPreview(session: session, kind: .itemShopRows(.new))
        case "shop-leaving-tomorrow": UKFirstRunSongsPreview(session: session, kind: .itemShopRows(.leavingTomorrow))
        case "suggestions-category-card":
            UKFirstRunSongsPreview(session: session, kind: .suggestions(.category))
        case "suggestions-infinite-scroll":
            UKFirstRunSongsPreview(session: session, kind: .suggestions(.scrolling))
        default: nil
        }
        cataloguePreview = switch slide.id {
        case "shop-overview": UKFirstRunSongListPreview(session: session, kind: .itemShopOverview)
        default: nil
        }
        rankingsPreview = UKFirstRunRankingsPreview(slideID: slide.id)
        songScoresPreview = UKFirstRunSongScoresPreview(slideID: slide.id)
        rivalsPreview = switch slide.id {
        case "compete-rivals": UKFirstRunRivalGroupsPreview(slideID: "compete-rivals")
        case "rivals-overview": UKFirstRunRivalGroupsPreview()
        case "rivals-instruments": UKFirstRunRivalInstrumentsPreview()
        case "rivals-detail": UKFirstRunRivalsDetailPreview(session: session)
        default: nil
        }
        competitionPreview = slide.id == "compete-hub"
            ? UKFirstRunCompetitionPreview(frame: .zero) : nil
        statisticsPreview = UKFirstRunStatisticsPreview(slideID: slide.id, layout: layout)
        topSongsPreview = slide.id == "statistics-top-songs"
            ? UKFirstRunTopSongsPreview(session: session) : nil
        songChartPreview = UKFirstRunSongChartPreview(slideID: slide.id)
        pathsPreview = slide.id == "songinfo-paths" ? UKFirstRunPathsPreview(layout: layout) : nil
        pillPreview = switch slide.id {
        case "statistics-select-profile":
            UKFirstRunPillSpecimen(tone: .selectProfile, slideID: slide.id)
        case "songinfo-shop-button":
            UKFirstRunPillSpecimen(tone: .inShop, slideID: slide.id)
        case "songinfo-new-in-shop":
            UKFirstRunPillSpecimen(tone: .new, slideID: slide.id)
        case "songinfo-leaving-tomorrow":
            UKFirstRunPillSpecimen(tone: .leaving, slideID: slide.id)
        default:
            nil
        }
        layoutProvider = layout
        let description = FirstRunCopy.touch(slideID: slide.id, catalogue: slide.description)
        titleLabel = UKLabel(slide.title, style: .title2, weight: .bold, alignment: .center)
        descriptionLabel = UKLabel(description, style: .subheadline, alignment: .center)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineSpacing = 2
        descriptionLabel.attributedText = NSAttributedString(string: description, attributes: [.paragraphStyle: paragraph])
        let demo: UIView
        if let songsPreview {
            demo = songsPreview
        } else if slide.id == "songs-sort" {
            demo = UKFirstRunSortDemo(session: session)
        } else if slide.id == "songs-navigation" {
            demo = UKFirstRunNavigationDemo(session: session, layout: layout)
        } else if slide.id == "songs-filter" {
            demo = UKFirstRunInstrumentFilterDemo()
        } else if slide.id == "suggestions-global-filter" {
            demo = UKFirstRunSuggestionTypesDemo()
        } else if slide.id == "suggestions-instrument-filter" {
            demo = UKFirstRunInstrumentFilterDemo(lesson: .suggestions)
        } else if slide.id == "leaderboards-experimental-metrics" {
            demo = UKFirstRunRankByPreview()
        } else if let rivalsPreview {
            demo = rivalsPreview
        } else if let cataloguePreview {
            demo = cataloguePreview
        } else if let rankingsPreview {
            demo = rankingsPreview
        } else if let songScoresPreview {
            demo = songScoresPreview
        } else if let competitionPreview {
            demo = competitionPreview
        } else if let statisticsPreview {
            demo = statisticsPreview
        } else if let topSongsPreview {
            demo = topSongsPreview
        } else if let songChartPreview {
            demo = songChartPreview
        } else if let pathsPreview {
            demo = pathsPreview
        } else if slide.id == "playerhistory-score-list" {
            demo = UKFirstRunScoreListDemo(entries: scoreHistoryEntries)
        } else if slide.id == "playerhistory-sort" {
            demo = UKFirstRunSortDemo(configuration: .playerHistory)
        } else if let pillPreview {
            demo = pillPreview
        } else if let preview {
            demo = preview
        } else {
            let card = UKCardView(cornerRadius: 20)
            let icon = UIImageView(image: UIImage(systemName: page.firstRunSymbolName))
            icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 64, weight: .semibold)
            icon.tintColor = BrandUIColors.accentBlue
            icon.contentMode = .center
            card.embed(icon)
            demo = card
        }
        demoSlot = UKFirstRunDemoSlot(demo: demo)
        super.init(frame: .zero)
        demoSlot.geometryDidChange = { [weak self] in self?.geometryDidChange?() }
        translatesAutoresizingMaskIntoConstraints = true
        contentScroll.contentInsetAdjustmentBehavior = .never
        contentScroll.alwaysBounceVertical = false
        narrationScroll.contentInsetAdjustmentBehavior = .never
        narrationScroll.alwaysBounceVertical = false
        addSubview(contentScroll)
        contentScroll.addSubview(demoSlot)
        contentScroll.addSubview(narrationScroll)
        narrationScroll.addSubview(titleLabel)
        narrationScroll.addSubview(descriptionLabel)
        titleLabel.translatesAutoresizingMaskIntoConstraints = true
        descriptionLabel.translatesAutoresizingMaskIntoConstraints = true
        isAccessibilityElement = true
        accessibilityTraits = [.staticText, .header]
        accessibilityIdentifier = "fst.first-run.narration"
        accessibilityLabel = "\(slide.title). \(description)"
        titleLabel.isAccessibilityElement = false
        descriptionLabel.isAccessibilityElement = false
        narrationScroll.isAccessibilityElement = true
        narrationScroll.accessibilityTraits = [.staticText, .header]
        narrationScroll.accessibilityIdentifier = "fst.first-run.narration"
        narrationScroll.accessibilityLabel = "\(slide.title). \(description)"
        updateAccessibility()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func updateAccessibility() {
        if demoSlot.isInteractive {
            isAccessibilityElement = false
            narrationScroll.isAccessibilityElement = true
            accessibilityElements = [narrationScroll, demoSlot.accessibilityRoot]
        } else {
            isAccessibilityElement = true
            narrationScroll.isAccessibilityElement = false
            accessibilityElements = nil
        }
    }

    override var accessibilityFrame: CGRect {
        get {
            guard !demoSlot.isInteractive else { return super.accessibilityFrame }
            let union = demoSlot.frame.union(narrationScroll.frame)
            let visible = union.intersection(contentScroll.bounds)
            return UIAccessibility.convertToScreenCoordinates(visible, in: contentScroll)
        }
        set { super.accessibilityFrame = newValue }
    }

    /// Applies a pure body plan, then publishes the resulting stage.
    func apply(_ plan: FirstRunModalLayout) {
        if let superview {
            frame = CGRect(
                x: 0, y: 0, width: superview.bounds.width, height: CGFloat(plan.footer.y)
            )
        }
        contentScroll.frame = CGRect(
            x: 0, y: 0, width: bounds.width, height: bounds.height
        )
        let bodyMode = plan.scrollMode == .body
        contentScroll.isScrollEnabled = bodyMode
        if bodyMode {
            let width = bounds.width - 32
            let stageHeight = max(
                CGFloat(180), demoMetrics.minimumHeight, demoMetrics.preferredHeight,
                demoBodyHeight(width: width) ?? 0
            )
            demoSlot.frame = CGRect(x: 16, y: 8, width: width, height: stageHeight)
            narrationScroll.frame = CGRect(
                x: 16, y: stageHeight + 16, width: width,
                height: measuredNarrationHeight(width: max(0, width - 48))
            )
            contentScroll.contentSize = CGSize(
                width: bounds.width, height: narrationScroll.frame.maxY + 8
            )
        } else {
            demoSlot.frame = CGRect(plan.stage)
            narrationScroll.frame = CGRect(plan.narration)
            contentScroll.contentSize = contentScroll.bounds.size
            contentScroll.contentOffset = .zero
        }
        layoutNarration(allowsScrolling: plan.scrollMode == .narration)
        demoSlot.apply(.init(
            size: demoSlot.bounds.size,
            isSplit: plan.arrangement == .split,
            reduceMotion: UKAccessibility.reduceMotion
        ))
        if let description = demoSlot.narrationDescription {
            updateNarrationDescription(description)
        }
        narrationScroll.accessibilityValue = demoSlot.narrationValue
        accessibilityValue = demoSlot.narrationValue
        updateAccessibility()
    }

    private func layoutNarration(allowsScrolling: Bool) {
        let width = max(0, narrationScroll.bounds.width - 48)
        let titleSize = titleLabel.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let descriptionSize = descriptionLabel.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        setUntransformedFrame(
            titleLabel,
            CGRect(x: 24, y: 0, width: width, height: ceil(titleSize.height))
        )
        let descriptionY = titleLabel.bounds.height + 10
        setUntransformedFrame(
            descriptionLabel,
            CGRect(
                x: 24, y: descriptionY,
                width: width, height: ceil(descriptionSize.height)
            )
        )
        narrationHeight = descriptionY + descriptionLabel.bounds.height
        narrationScroll.contentSize = CGSize(
            width: narrationScroll.bounds.width,
            height: max(narrationScroll.bounds.height, narrationHeight)
        )
        narrationScroll.isScrollEnabled = allowsScrolling
        if !allowsScrolling {
            narrationScroll.setContentOffset(.zero, animated: false)
        }
    }

    private func setUntransformedFrame(_ view: UIView, _ frame: CGRect) {
        view.bounds = CGRect(origin: .zero, size: frame.size)
        view.center = CGPoint(x: frame.midX, y: frame.midY)
    }

    func measuredNarrationHeight(width: CGFloat) -> CGFloat {
        let titleSize = titleLabel.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let descriptionSize = descriptionLabel.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return ceil(titleSize.height + 10 + descriptionSize.height)
    }

    private func updateNarrationDescription(_ description: String) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineSpacing = 2
        descriptionLabel.attributedText = NSAttributedString(
            string: description, attributes: [.paragraphStyle: paragraph]
        )
        accessibilityLabel = "\(slide.title). \(description)"
        narrationScroll.accessibilityLabel = accessibilityLabel
        setNeedsLayout()
    }

    /// Marks the slide as the page on screen: it plays its entrance (title and description
    /// fade in after the demo cascade) and is exposed to VoiceOver.
    ///
    /// - Parameters:
    ///   - active: Whether the slide is on screen.
    ///   - animated: Whether to play the entrance.
    ///   - keepsEntrance: Whether movement has already started this slide's entrance.
    func setActive(_ active: Bool, animated: Bool, keepsEntrance: Bool = false) {
        isActiveSlide = active
        accessibilityElementsHidden = !active
        cataloguePreview?.setActive(active)
        demoSlot.setActive(active, animated: active && animated)
        allowsInteraction = active
        if !keepsEntrance { positionEntrance(visible: active, animated: active && animated) }
    }

    /// Whether a body swipe starts inside an opted-in interactive demo.
    func interactiveDemoContains(_ point: CGPoint) -> Bool {
        demoSlot.isInteractive && demoSlot.frame.contains(point)
            && demoSlot.claimsHorizontalPan(at: point)
    }
    /// Cancels all entrance work and settles the committed page at rest.
    func cancelEntrance() {
        for view in entranceViews {
            view.layer.removeAllAnimations()
            view.alpha = 1
            view.transform = .identity
        }
    }

    private func positionEntrance(visible: Bool, animated: Bool) {
        let motionEnabled = FirstRunMotion.entranceAnimates(
            reduceMotion: UKAccessibility.reduceMotion, stillBackground: DebugAnimationOverride.stillBackground
        ) && !UKAccessibility.cardIsOpaque
        let delays = slide.id == "shop-highlighting"
            ? (title: 3 * FirstRunMotion.staggerSeconds,
               description: 4 * FirstRunMotion.staggerSeconds)
            : demoSlot.narrationDelays ?? FirstRunMotion.textDelays(slideId: slide.id)
        func place(
            _ view: UIView, delay: Double,
            rise: CGFloat = CGFloat(FirstRunMotion.entranceRise)
        ) {
            Self.enter(
                view, delay: delay, visible: visible || !motionEnabled,
                animated: animated && motionEnabled, rise: rise
            )
        }
        for entrance in cataloguePreview?.entrances ?? [] {
            place(
                entrance.view, delay: entrance.delay,
                rise: cataloguePreview?.firstRunDemoEntranceRise(for: entrance.view)
                    ?? CGFloat(FirstRunMotion.entranceRise)
            )
        }
        for entrance in demoSlot.entranceItems {
            place(
                entrance.view, delay: entrance.delay,
                rise: demoSlot.entranceRise(for: entrance.view)
            )
        }
        place(titleLabel, delay: delays.title)
        place(descriptionLabel, delay: delays.description)
    }

    private var entranceViews: [UIView] {
        var views = cataloguePreview?.entrances.map(\.view) ?? []
        views += demoSlot.entranceItems.map(\.view)
        views += [titleLabel, descriptionLabel]
        return views
    }

    /// Positions an illustration before or after the carousel's staggered entrance.
    ///
    /// The rise and fade live only on the presentation layer (backwards-filled, so the view
    /// holds its start state through `delay`). The model transform stays identity, so a demo
    /// or the narration that sets a frame mid-entrance lands where it asked rather than
    /// `rise` points higher once the entrance ends.
    ///
    /// - Parameters:
    ///   - view: The entrance item.
    ///   - delay: Seconds before this item starts.
    ///   - visible: Whether the item rests shown when not animated.
    ///   - animated: Whether to play the staggered rise and fade.
    ///   - rise: The start offset below the resting position.
    static func enter(
        _ view: UIView, delay: Double, visible: Bool, animated: Bool,
        rise: CGFloat = CGFloat(FirstRunMotion.entranceRise)
    ) {
        view.layer.removeAllAnimations()
        view.transform = .identity
        view.alpha = animated || visible ? 1 : 0
        guard animated else { return }
        let begin = view.layer.convertTime(CACurrentMediaTime(), from: nil) + delay
        let timing = CAMediaTimingFunction(controlPoints: 0, 0, 0.58, 1)
        let lift = CABasicAnimation(keyPath: "transform.translation.y")
        lift.fromValue = rise
        lift.toValue = 0
        lift.isAdditive = true
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        for (animation, key) in [(lift, entranceRiseKey), (fade, entranceFadeKey)] {
            animation.beginTime = begin
            animation.duration = FirstRunMotion.entranceSeconds
            animation.timingFunction = timing
            animation.fillMode = .backwards
            view.layer.add(animation, forKey: key)
        }
    }

    private static let entranceRiseKey = "fst.first-run.entrance.rise"
    private static let entranceFadeKey = "fst.first-run.entrance.fade"
}

// MARK: - Embedded previews

/// An inert preview of a native form or tab bar, fitted in full rather than cropped.
@MainActor
final class UKFirstRunControllerPreview: UIView, UKFirstRunDemoHosting {
    let controller: UIViewController
    private let previewHeight: CGFloat
    private var previewView: UIView?

    static func firstRunDemoMetrics(for traits: UITraitCollection) -> FirstRunDemoMetrics {
        FirstRunDemoMetrics(interactive: false)
    }

    func firstRunDemoAvailableSizeDidChange(_ stage: FirstRunStage) {
        guard let previewView else { return }
        let design = CGSize(width: 520, height: previewHeight)
        previewView.transform = .identity
        previewView.frame = CGRect(origin: .zero, size: design)
        let fit = FirstRunDemoFit.fittedRect(
            availableWidth: stage.size.width, availableHeight: stage.size.height,
            designWidth: design.width, designHeight: design.height
        )
        previewView.center = CGPoint(
            x: fit.x + fit.width / 2,
            y: fit.y + fit.height / 2
        )
        let scale = fit.width / design.width
        previewView.transform = CGAffineTransform(scaleX: scale, y: scale)
    }

    /// Returns a read-only child controller preview with its fixed design height.
    ///
    /// - Parameter slideID: The guide slide's catalogue identifier.
    static func make(for slideID: String) -> UKFirstRunControllerPreview? {
        switch slideID {
        default: nil
        }
    }

    private init(_ controller: UIViewController, height: CGFloat) {
        self.controller = controller
        previewHeight = height
        super.init(frame: .zero)
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Embeds the preview after its controller joins the carousel's containment hierarchy.
    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        guard superview != nil, let preview = controller.view, preview.superview == nil else { return }
        if let scroll = (controller as? any UKModalScrollProviding)?.ukModalScrollView {
            scroll.contentInsetAdjustmentBehavior = .never
            scroll.isScrollEnabled = false
        }
        preview.layer.cornerRadius = 22
        preview.layer.cornerCurve = .continuous
        preview.layer.borderWidth = 1
        preview.layer.borderColor = BrandUIColors.glassBorder.cgColor
        preview.clipsToBounds = true
        preview.translatesAutoresizingMaskIntoConstraints = true
        addSubview(preview)
        previewView = preview
        firstRunDemoAvailableSizeDidChange(.init(
            size: bounds.size, isSplit: false, reduceMotion: UKAccessibility.reduceMotion
        ))
    }
}

// MARK: - Presentation

/// One carousel presentation: the slides offered, the pages actually viewed, and the
/// bookkeeping when it closes by any route (Done, Close or swipe).
@MainActor
final class UKFirstRunPresentation: NSObject, UISheetPresentationControllerDelegate {
    private let carousel: UKFirstRunCarouselViewController
    private let navigation: UKSheetNavigationController
    private let slides: [FirstRunSlide]
    private weak var presenter: UIViewController?
    private var finished = false
    private var sizingScheduled = false
    private let sizing = UKFirstRunSheetSizing()
    private let onClosed: ([FirstRunSlide]) -> Void

    /// Presents a carousel.
    ///
    /// - Parameters:
    ///   - page: The guide's page.
    ///   - slides: Slides offered.
    ///   - session: The shared session used by live previews.
    ///   - presenter: The controller to present from.
    ///   - onClosed: Runs once with the slides actually viewed, however the sheet closed.
    init(page: FirstRunPageKey, slides: [FirstRunSlide], session: FestivalSession, presenter: UIViewController, onClosed: @escaping ([FirstRunSlide]) -> Void) {
        self.slides = slides
        self.onClosed = onClosed
        var finish: () -> Void = {}
        carousel = UKFirstRunCarouselViewController(page: page, slides: slides, session: session) { finish() }
        navigation = UKSheet.make(
            carousel, title: page.guideTitle, closeIdentifier: "fst.first-run.close", size: .large,
            regularWidth: presenter.traitCollection.horizontalSizeClass == .regular, onClose: { finish() }
        )
        super.init()
        finish = { [weak self] in self?.dismiss() }
        if let sheet = navigation.sheetPresentationController {
            let metrics = sizing
            sheet.detents = [.custom(identifier: .init("fst.first-run")) { [weak metrics] context in
                guard let metrics else { return FirstRunModalSizing.compactDetent(maximum: context.maximumDetentValue, needed: 0) }
                return metrics.resolvedDetent(maximum: context.maximumDetentValue)
            }]
            sheet.selectedDetentIdentifier = .init("fst.first-run")
            sheet.prefersGrabberVisible = true
            navigation.isModalInPresentation = false
            sheet.prefersScrollingExpandsWhenScrolledToEdge = false
            if #available(iOS 18.0, *) { sheet.prefersPageSizing = false }
            sheet.delegate = self
        }
        self.presenter = presenter
        if #available(iOS 27.1, *) {
            carousel.navigationItem.rightBarButtonItem?.axisBehavior = .horizontalOnly
        }
        carousel.geometryDidChange = { [weak self] in self?.scheduleSizing() }
        refreshSizing()
        objc_setAssociatedObject(navigation, &presentationKey, self, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        let presenting = presenter.presentedViewController ?? presenter
        let animated = !(UKAccessibility.appReduceMotion || DebugAnimationOverride.stillBackground)
        presenting.present(navigation, animated: animated) { [weak self] in
            self?.carousel.presentationDidFinish(animated: animated)
        }
    }

    private func dismiss() {
        guard carousel.beginDismissal() else { return }
        let animated = !(UKAccessibility.appReduceMotion || DebugAnimationOverride.stillBackground)
        navigation.dismiss(animated: animated) { [weak self] in self?.closed() }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        carousel.beginDismissal()
        closed()
    }

    private func closed() {
        guard !finished else { return }
        finished = true
        onClosed(carousel.viewedSlides)
    }

    private func scheduleSizing() {
        guard !sizingScheduled else { return }
        sizingScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.sizingScheduled = false
            self.refreshSizing()
        }
    }

    private func refreshSizing() {
        guard let presenter else { return }
        let regular = presenter.traitCollection.horizontalSizeClass == .regular
            || carousel.traitCollection.horizontalSizeClass == .regular
            || navigation.traitCollection.horizontalSizeClass == .regular
        let safe = presenter.view.safeAreaLayoutGuide.layoutFrame
        let window = presenter.view.bounds.size
        let barHeight = max(44, navigation.navigationBar.bounds.height)
        let width = max(0, min(520, safe.width - 48))
        let textWidth = max(0, width - 48)
        let textHeight = carousel.measuredNarrationHeight(width: textWidth)
        let preferredDemoHeight = carousel.preferredDemoHeight
        let regularSize = FirstRunModalSizing.regular(
            windowWidth: window.width, windowHeight: window.height,
            safeWidth: safe.width, safeHeight: safe.height,
            navigationBarHeight: barHeight,
            narrationHeight: textHeight, preferredDemoHeight: preferredDemoHeight,
            footerHeight: carousel.stackedFooterHeight(regularWidth: true)
        )
        sizing.regular = regular
        sizing.regularHeight = regularSize.height
        sizing.compactNeeded = FirstRunModalSizing.compactNeeded(
            navigationBarHeight: barHeight, narrationHeight: textHeight,
            preferredDemoHeight: preferredDemoHeight,
            footerHeight: carousel.stackedFooterHeight(regularWidth: false)
        )
        if regular {
            navigation.preferredContentSize = CGSize(
                width: regularSize.width, height: regularSize.height
            )
        }
        navigation.sheetPresentationController?.invalidateDetents()
    }
}

/// Mutable sizing box captured weakly by the custom-detent resolver.
@MainActor
private final class UKFirstRunSheetSizing {
    var regular = false
    var regularHeight: Double = 0
    var compactNeeded: Double = 0

    /// Resolves the one fitting first-run detent.
    func resolvedDetent(maximum: CGFloat) -> CGFloat {
        regular
            ? min(maximum, CGFloat(regularHeight))
            : CGFloat(FirstRunModalSizing.compactDetent(
                maximum: maximum, needed: compactNeeded
            ))
    }
}

nonisolated(unsafe) private var presentationKey: UInt8 = 0

// MARK: - Settings section

/// The Settings "First Run Guides" section (``FirstRunSettingsSection``): one "Show" row per
/// registered page that replays its entire slide catalog, ignoring gates and seen-state.
@MainActor
final class UKFirstRunSettingsSection: UIView {
    private let session: FestivalSession

    /// Creates the section.
    ///
    /// - Parameters:
    ///   - session: Shared session (first-run coordinator and seen-state store).
    ///   - titled: Show the section title (false on its own page).
    init(session: FestivalSession, titled: Bool = true) {
        self.session = session
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let section = UKSettingsSection("First Run Guides", titled: titled)
        section.setRows(FirstRunSettingsSection.settingsOrder.map(row))
        section.translatesAutoresizingMaskIntoConstraints = false
        addSubview(section)
        NSLayoutConstraint.activate([
            section.leadingAnchor.constraint(equalTo: leadingAnchor), section.trailingAnchor.constraint(equalTo: trailingAnchor),
            section.topAnchor.constraint(equalTo: topAnchor), section.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func row(_ page: FirstRunPageKey) -> UIView {
        let label = UKSettingLabel(FirstRunSettingsSection.rowLabel(page))
        let button = UKSettingsButtons.prominent(
            "Show", font: UKFont.font(.subheadline, weight: .semibold),
            identifier: "fst.settings.first-run.\(page.rawValue)", compactCapsule: true
        ) { [weak self] in self?.replay(page) }
        // The sheet already dims its backdrop. Keep the branded fill, as SwiftUI's explicit tint does.
        button.tintAdjustmentMode = .normal
        button.accessibilityLabel = "Show \(FirstRunSettingsSection.rowLabel(page)) guide"
        button.accessibilityHint = "Shows every first-run guide slide for \(FirstRunSettingsSection.rowLabel(page))"
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [label, button])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 8
        return row
    }

    /// Reset the page's seen-state (as the web's `open()` calling `resetPage` first) and present
    /// its full, ungated slide catalog.
    private func replay(_ page: FirstRunPageKey) {
        guard let presenter = nearestViewController() else { return }
        let slides = FirstRunCatalog.slides(for: page)
        session.firstRunCenter.store.resetPage(slides.map(\.id))
        let replay = FirstRunSettingsSection.replaySlides(page)
        let center = session.firstRunCenter
        _ = UKFirstRunPresentation(page: page, slides: replay, session: session, presenter: presenter) { viewed in
            center.store.markSeen(viewed)
        }
    }
}

extension UIView {
    /// The view controller whose view contains this view.
    func nearestViewController() -> UIViewController? {
        var responder: UIResponder? = self
        while let current = responder {
            if let controller = current as? UIViewController { return controller }
            responder = current.next
        }
        return nil
    }
}

// MARK: - Page watcher

/// Shows a page's first-run carousel when the page appears and has unseen, gate-passing slides
/// (``FirstRunPageModifier``), re-evaluating when the selected player or an app setting a gate
/// depends on changes, and releasing the shared "one carousel at a time" slot when the page goes.
@MainActor
final class UKFirstRunPageWatcher {
    private let page: FirstRunPageKey
    private let session: FestivalSession
    private weak var host: UIViewController?
    private var presentation: UKFirstRunPresentation?
    private var shown: [FirstRunSlide] = []
    private let observations = UKObservationBag()
    nonisolated(unsafe) private var defaultsObserver: NSObjectProtocol?
    private var lastGate: [Bool]?
    private var visible = false

    /// Creates the watcher.
    ///
    /// - Parameters:
    ///   - page: The page whose catalogue to evaluate.
    ///   - session: Shared session.
    ///   - host: The page's controller, which presents the carousel.
    init(page: FirstRunPageKey, session: FestivalSession, host: UIViewController) {
        self.page = page
        self.session = session
        self.host = host
        observations.observe { [weak self] in
            _ = self?.session.selectedPlayer
            self?.evaluate()
        }
        defaultsObserver = NotificationCenter.default.addObserver(forName: UKSettings.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let gate = self.gateFlags()
                guard gate != self.lastGate else { return }
                self.evaluate()
            }
        }
    }

    deinit {
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
    }

    private func gateFlags() -> [Bool] {
        [
            UKSettings.bool("fst.settings.hideShop", default: false),
            UKSettings.bool("fst.settings.disableShopHighlighting", default: false),
            UKSettings.bool(ExperimentalRanks.storageKey, default: ExperimentalRanks.defaultValue),
        ]
    }

    /// The page appeared.
    func appeared() {
        visible = true
        evaluate()
    }

    /// The page went away: free the slot.
    func disappeared() {
        visible = false
        session.firstRunCenter.release(page.rawValue)
    }

    /// Recompute which slides (if any) should show, and claim the shared slot if so.
    func evaluate() {
        let center = session.firstRunCenter
        lastGate = gateFlags()
        guard visible, center.debugMode != .off, presentation == nil, let host, host.view.window != nil else { return }
        let flags = gateFlags()
        let context = FirstRunPresentationPolicy.gateContext(
            hasPlayer: session.selectedPlayer != nil, hideShop: flags[0], disableShopHighlighting: flags[1],
            experimentalRanks: flags[2], alwaysShow: center.debugMode == .force
        )
        let slides = FirstRunPresentationPolicy.slides(for: page, debugMode: center.debugMode, context: context, seen: center.store.load())
        guard !slides.isEmpty, center.claim(page.rawValue) else { return }
        shown = slides
        presentation = UKFirstRunPresentation(page: page, slides: slides, session: session, presenter: host) { [weak self] viewed in
            guard let self else { return }
            center.store.markSeen(viewed)
            center.release(page.rawValue)
            shown = []
            presentation = nil
        }
    }
}
#endif
