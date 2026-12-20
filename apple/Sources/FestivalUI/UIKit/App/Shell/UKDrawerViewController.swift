#if os(iOS)
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Drawer pill button

/// A visually small secondary action centred in a 44 pt target.
private final class UKDrawerPillButton: UIButton {
    init() {
        super.init(frame: .zero)
        var configuration = UIButton.Configuration.gray()
        configuration.title = "Deselect"
        configuration.baseForegroundColor = BrandUIColors.textPrimary
        configuration.buttonSize = .small
        configuration.cornerStyle = .fixed
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UKFont.font(.subheadline, weight: .semibold)
            return attributes
        }
        self.configuration = configuration
        titleLabel?.adjustsFontForContentSizeCategory = true
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard var configuration else { return }
        let pillHeight = min(bounds.height, (titleLabel?.intrinsicContentSize.height ?? 0) + 12)
        let verticalInset = max(0, (bounds.height - pillHeight) / 2)
        let insets = NSDirectionalEdgeInsets(
            top: verticalInset, leading: 0, bottom: verticalInset, trailing: 0
        )
        let cornerRadius = pillHeight / 2
        guard abs(configuration.background.backgroundInsets.top - insets.top) > 0.5
                || abs(configuration.background.backgroundInsets.bottom - insets.bottom) > 0.5
                || abs(configuration.background.cornerRadius - cornerRadius) > 0.5 else {
            return
        }
        configuration.background.backgroundInsets = insets
        configuration.background.cornerRadius = cornerRadius
        self.configuration = configuration
    }
}

// MARK: - Drawer

/// The leading slide-over navigation panel (iPhone drawer, iPad and iPhone Duo flyout) on
/// Liquid Glass: the UIKit counterpart of ``FestivalDrawer``.
///
/// Added over the window by the shell. A full-window touch shield stays in front of the
/// page until UIKit has settled every stage. The scrim fades first on open and last on
/// close; the intervening panel stage is a native spring on `transform`, or an `alpha`
/// fade under Reduce Motion. Both stages are compositor-driven, and reversing one
/// continues from its current presentation value. Dismisses on a shield tap, a leading
/// swipe, the close button, the VoiceOver escape gesture and, in the flyout, the
/// hardware Escape key.
@MainActor
final class UKDrawerViewController: UIViewController {
    // MARK: Inputs

    private let session: FestivalSession
    private let layoutProvider: () -> DeviceLayout
    /// Sections shown as tabs, for pushed-versus-selected destinations.
    private var visibleSections: [FestivalSection]
    private var hideShop: Bool
    private var selected: FestivalSection
    private var topRoute: AppRoute?
    private let showsSearch: Bool
    private var searchActive: Bool
    private let closesOnEscape: Bool
    private let footerScrollsAtAccessibilitySizes: Bool
    private let slides: Bool
    private let onIntent: (DrawerIntent) -> Void
    private let onClose: () -> Void
    private let onReopen: () -> Void
    private let onDismissed: () -> Void

    // MARK: Views

    private let shield = UIView()
    private let scrim = UIView()
    private let panel = UIView()
    private let glass = UKGlassView(.overlay, cornerRadius: DrawerCorners.legacyRadius)
    private let content = UIView()
    private let header = UIStackView()
    private let titleLabel = UILabel()
    private lazy var closeButton = UKSystemClose.button(
        label: "Close Navigation", identifier: "fst.shell.drawer.close",
        surface: .navigationFlyout
    ) { [weak self] in
        self?.onClose()
    }
    private let scroll = UKScrollView()
    private let rows = UIStackView()
    private let footer = UIStackView()
    private let focusAnchor = AccessibilityFocusAnchor.AnchorView()
    private var panelPan: UIPanGestureRecognizer?

    // MARK: State

    private var isPresented = false
    private var transition: UIViewPropertyAnimator?
    private var transitionPhase: UKDrawerMotion.Phase?
    private var transitionEndpointOpen = false
    private var scrimOpen = false
    private var panelOpen = false
    private var desiredOpen = false
    private var transitionAnnouncesOpening = false
    private var dragOffset: CGFloat = 0
    private var placement: DrawerPlacement?
    private var appliedCornerFloors: UKGlassCornerFloors?
    /// Creates a drawer.
    ///
    /// - Parameters:
    ///   - session: The shared session (selected player).
    ///   - layout: The current window layout.
    ///   - visibleSections: Sections shown as tabs.
    ///   - hideShop: Settings › Hide Item Shop.
    ///   - selected: The selected root section.
    ///   - topRoute: The route on top of the selected section's stack.
    ///   - showsSearch: A Search row heads the list (the iPad flyout).
    ///   - searchActive: Global search is showing.
    ///   - closesOnEscape: The hardware Escape key closes the panel.
    ///   - footerScrolls: The footer scrolls with the rows at accessibility sizes.
    ///   - slides: Whether the panel slides (false: it fades in place, Reduce Motion).
    ///   - onIntent: A row was chosen.
    ///   - onClose: Close without choosing.
    ///   - onReopen: Reverse an in-progress close when the shield takes a repeat tap.
    ///   - onDismissed: The close sequence finished.
    init(
        session: FestivalSession, layout: @escaping () -> DeviceLayout, visibleSections: [FestivalSection],
        hideShop: Bool, selected: FestivalSection, topRoute: AppRoute?, showsSearch: Bool, searchActive: Bool,
        closesOnEscape: Bool, footerScrolls: Bool, slides: Bool, onIntent: @escaping (DrawerIntent) -> Void,
        onClose: @escaping () -> Void, onReopen: @escaping () -> Void,
        onDismissed: @escaping () -> Void
    ) {
        self.session = session
        self.layoutProvider = layout
        self.visibleSections = visibleSections
        self.hideShop = hideShop
        self.selected = selected
        self.topRoute = topRoute
        self.showsSearch = showsSearch
        self.searchActive = searchActive
        self.closesOnEscape = closesOnEscape
        self.footerScrollsAtAccessibilitySizes = footerScrolls
        self.slides = slides
        self.onIntent = onIntent
        self.onClose = onClose
        self.onReopen = onReopen
        self.onDismissed = onDismissed
        super.init(nibName: nil, bundle: nil)
        overrideUserInterfaceStyle = .dark
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        shield.backgroundColor = .clear
        shield.isAccessibilityElement = false
        shield.accessibilityElementsHidden = true
        shield.isHidden = true
        shield.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(scrimTapped)))
        view.addSubview(shield)
        scrim.backgroundColor = .black
        scrim.alpha = 0
        scrim.isAccessibilityElement = false
        scrim.isUserInteractionEnabled = false
        view.addSubview(scrim)

        panel.layer.shadowColor = UIColor.black.cgColor
        panel.layer.shadowOpacity = 0.3
        panel.layer.shadowRadius = 20
        panel.layer.shadowOffset = CGSize(width: 4, height: 0)
        view.addSubview(panel)
        // The panel is `FestivalGlassModifier(role: .overlay)` on a concentric shape in
        // SwiftUI: the same surface, including the Reduce Transparency and Increase
        // Contrast fallbacks.
        glass.translatesAutoresizingMaskIntoConstraints = true
        glass.concentricMinimumRadius = DrawerCorners.minimumRadius
        glass.clipsToBounds = true
        panel.addSubview(glass)

        content.accessibilityIdentifier = "fst.shell.drawer"
        content.accessibilityViewIsModal = true
        glass.contentView.addSubview(content)
        content.clipsToBounds = true
        applyCorners(to: content, floors: nil)
        buildStructure()
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.delegate = self
        panel.addGestureRecognizer(pan)
        panelPan = pan
        focusAnchor.isUserInteractionEnabled = false
        focusAnchor.isAccessibilityElement = false
        content.addSubview(focusAnchor)
        reload()
        applyPanelEndpoint(open: false)
    }

    private func applyCorners(to target: UIView, floors: UKGlassCornerFloors?) {
        if #available(iOS 26.0, *) {
            if let floors {
                target.cornerConfiguration = .corners(
                    topLeftRadius: .containerConcentric(minimum: floors.topLeft),
                    topRightRadius: .containerConcentric(minimum: floors.topRight),
                    bottomLeftRadius: .containerConcentric(minimum: floors.bottomLeft),
                    bottomRightRadius: .containerConcentric(minimum: floors.bottomRight)
                )
            } else {
                target.cornerConfiguration = .corners(
                    radius: .containerConcentric(minimum: DrawerCorners.minimumRadius)
                )
            }
        } else {
            target.layer.cornerRadius = DrawerCorners.legacyRadius
            target.layer.cornerCurve = .continuous
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let layout = layoutProvider()
        let resolved = DrawerPlacement.resolve(
            size: view.bounds.size, uikitSafeArea: view.safeAreaInsets, layout: layout
        )
        placement = resolved
        shield.frame = view.bounds
        scrim.frame = view.bounds
        var frame = resolved.panelFrame(in: view.bounds.size)
        if view.effectiveUserInterfaceLayoutDirection == .rightToLeft {
            frame.origin.x = view.bounds.maxX - frame.maxX
        }
        panel.bounds = CGRect(origin: .zero, size: frame.size)
        panel.center = CGPoint(x: frame.midX, y: frame.midY)
        panel.layer.shadowOffset = CGSize(
            width: view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? -4 : 4,
            height: 0
        )
        glass.frame = panel.bounds
        applyCornerFloors(resolved)
        glass.layoutIfNeeded()
        content.frame = glass.contentView.bounds
        layoutContent(resolved)
        #if DEBUG
        logDebugCornerRadii(resolved, frame: frame)
        #endif
        if transition == nil {
            if dragOffset != 0 {
                applyDrag()
            } else {
                applyPanelEndpoint(open: panelOpen)
                scrim.alpha = scrimOpen ? DrawerMotion.scrimOpacity : 0
            }
        }
    }

    private func applyCornerFloors(_ placement: DrawerPlacement) {
        let logical = placement.cornerFloors
        let physical: UKGlassCornerFloors
        if view.effectiveUserInterfaceLayoutDirection == .rightToLeft {
            physical = UKGlassCornerFloors(
                topLeft: logical.topTrailing, topRight: logical.topLeading,
                bottomLeft: logical.bottomTrailing, bottomRight: logical.bottomLeading
            )
        } else {
            physical = UKGlassCornerFloors(
                topLeft: logical.topLeading, topRight: logical.topTrailing,
                bottomLeft: logical.bottomLeading, bottomRight: logical.bottomTrailing
            )
        }
        guard physical != appliedCornerFloors else { return }
        appliedCornerFloors = physical
        glass.concentricCornerFloors = physical
        applyCorners(to: content, floors: physical)
    }

    #if DEBUG
    private func logDebugCornerRadii(_ placement: DrawerPlacement, frame: CGRect) {
        guard ProcessInfo.processInfo.environment["FST_DEBUG_DRAWER_RADII"] == "1" else { return }
        let radii = glass.debugEffectiveCornerRadii()
        print(
            "FST_DRAWER_RADII frame=\(frame) overlay=\(placement.panelPadding) "
                + "topLeft=\(radii[0]) topRight=\(radii[1]) "
                + "bottomLeft=\(radii[2]) bottomRight=\(radii[3])"
        )
    }
    #endif

    private func layoutContent(_ placement: DrawerPlacement) {
        let inset = DrawerCorners.contentInset
        header.frame = .zero
        let top = placement.contentTop
        let bottom = placement.contentBottom
        // The placement's insets already clear the status bar and home indicator.
        content.insetsLayoutMarginsFromSafeArea = false
        content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: top, leading: inset, bottom: bottom, trailing: inset)
        focusAnchor.frame = content.bounds
        // Layout passes come often: move the footer only when its placement changed.
        if footerPlacedScrolling != footerScrolls { updateFooterPlacement() }
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        view.setNeedsLayout()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            reload()
        }
    }

    // MARK: Structure

    private func buildStructure() {
        titleLabel.text = "Festival Score Tracker"
        titleLabel.font = UKFont.font(.title3, weight: .bold)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = BrandUIColors.textPrimary
        titleLabel.numberOfLines = 0
        titleLabel.accessibilityTraits = .header
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        closeButton.setContentHuggingPriority(.required, for: .horizontal)

        header.axis = .horizontal
        header.alignment = .center
        header.spacing = 8
        header.isLayoutMarginsRelativeArrangement = true
        header.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 0)
        header.addArrangedSubview(titleLabel)
        header.addArrangedSubview(closeButton)

        rows.axis = .vertical
        rows.spacing = 2
        footer.axis = .vertical
        footer.spacing = 2

        scroll.alwaysBounceVertical = false
        scroll.contentInsetAdjustmentBehavior = .never

        let column = UIStackView(arrangedSubviews: [header, scroll, footer])
        column.axis = .vertical
        column.spacing = 12
        column.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(column)
        rows.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(rows)
        let guide = content.layoutMarginsGuide
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: guide.topAnchor),
            column.bottomAnchor.constraint(equalTo: guide.bottomAnchor),
            column.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            column.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            rows.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            rows.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            rows.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            rows.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
        ])
        scroll.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        // Only the scroll viewport takes spare height. Equaling its content height to the
        // viewport stretches one destination row when all the rows already fit.
        for fixed in [header, footer] as [UIView] {
            let shrink = fixed.heightAnchor.constraint(equalToConstant: 0)
            shrink.priority = UILayoutPriority(UILayoutPriority.defaultLow.rawValue + 1)
            shrink.isActive = true
        }
        titleLabel.setContentHuggingPriority(.required, for: .vertical)
    }

    private var profile: FestivalProfileKind {
        if session.selectedPlayer != nil { return .player }
        if session.selectedBand != nil { return .band }
        return .none
    }

    private var footerScrolls: Bool {
        footerScrollsAtAccessibilitySizes && traitCollection.preferredContentSizeCategory.isAccessibilityCategory
    }

    /// Rebuilds the rows for the current selection, profile and text size.
    func reload() {
        guard isViewLoaded else { return }
        let items = (showsSearch ? [DrawerMenu.search] : [])
            + DrawerMenu.browse(profile: profile, visibleSections: visibleSections, hideShop: hideShop)
        // The shell reloads on every session, settings and path change; rebuild only when the
        // rows would differ, or a refresh mid-tap swaps the touched control (Deselect lost taps).
        let signature = items.map { "\($0.id):\(isCurrent($0))" }.joined(separator: ",")
            + "|\(session.selectedPlayer?.accountId ?? "")/\(session.selectedPlayer?.displayName ?? "")|\(session.selectedBand?.id ?? "")|\(footerScrolls)|\(traitCollection.preferredContentSizeCategory.rawValue)"
        guard signature != shownSignature else { return }
        shownSignature = signature
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        footer.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for item in items { rows.addArrangedSubview(row(for: item)) }
        updateFooterPlacement()
    }

    private var shownSignature: String?

    /// Whether a row names the page on screen.
    private func isCurrent(_ item: DrawerItem) -> Bool {
        item.intent == .openSearch
            ? searchActive
            : !searchActive && DrawerMenu.isCurrent(item, selected: selected, topRoute: topRoute)
    }

    /// Whether the footer rows sit at the end of the scrolling rows, as last placed.
    private var footerPlacedScrolling: Bool?

    private func updateFooterPlacement() {
        guard isViewLoaded else { return }
        footerPlacedScrolling = footerScrolls
        footer.arrangedSubviews.forEach { $0.removeFromSuperview() }
        // Footer rows that scroll live at the end of the rows; otherwise pinned below.
        let scrolling = footerScrolls
        let target = scrolling ? rows : footer
        // Remove previously scrolled footer rows.
        rows.arrangedSubviews.filter { $0.tag == Self.footerTag }.forEach { $0.removeFromSuperview() }
        let views = footerViews()
        for (index, view) in views.enumerated() {
            view.tag = Self.footerTag
            if scrolling, target === rows {
                if index == 0 {
                    let spacer = UIView()
                    spacer.heightAnchor.constraint(equalToConstant: 6).isActive = true
                    spacer.tag = Self.footerTag
                    rows.addArrangedSubview(spacer)
                }
                rows.addArrangedSubview(view)
            } else {
                footer.addArrangedSubview(view)
            }
        }
    }

    private static let footerTag = 7_001

    private func footerViews() -> [UIView] {
        var views: [UIView] = [profileSection()]
        for item in DrawerMenu.more { views.append(row(for: item)) }
        return views
    }

    private func row(for item: DrawerItem) -> UKDrawerRow {
        let view = UKDrawerRow(title: item.title, symbol: item.symbol, isCurrent: isCurrent(item))
        view.accessibilityIdentifier = "fst.shell.drawer.\(item.id)"
        view.addAction(UIAction { [weak self] _ in self?.onIntent(item.intent) }, for: .touchUpInside)
        return view
    }

    private func profileSection() -> UIView {
        guard let player = session.selectedPlayer else {
            let view = UKDrawerRow(
                title: "Select Profile", symbol: "person.crop.circle.badge.plus", tint: BrandUIColors.accentBlue
            )
            view.accessibilityIdentifier = "fst.shell.drawer.select-profile"
            view.addAction(UIAction { [weak self] _ in self?.onIntent(.chooseProfile) }, for: .touchUpInside)
            return view
        }
        let name = UKDrawerRow(title: player.displayName, symbol: nil, avatar: player.displayName)
        name.accessibilityLabel = DrawerMenu.selectedPlayerAccessibilityLabel(player.displayName)
        name.accessibilityHint = "Opens your profile"
        name.accessibilityIdentifier = "fst.shell.drawer.view-profile"
        name.addAction(UIAction { [weak self] _ in
            self?.onIntent(.push(.player(accountId: player.accountId, displayName: player.displayName)))
        }, for: .touchUpInside)
        let deselect = UKDrawerPillButton()
        deselect.accessibilityLabel = "Deselect Profile"
        deselect.accessibilityIdentifier = "fst.shell.drawer.deselect-profile"
        deselect.setContentHuggingPriority(.required, for: .horizontal)
        deselect.addAction(UIAction { [weak self] _ in self?.confirmDeselect(from: deselect) }, for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [name, deselect])
        stack.axis = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? .vertical : .horizontal
        stack.alignment = stack.axis == .vertical ? .leading : .center
        stack.spacing = stack.axis == .vertical ? 4 : 8
        return stack
    }

    private func confirmDeselect(from source: UIView) {
        let name = session.selectedPlayer?.displayName ?? "Profile"
        let alert = UIAlertController(
            title: "Deselect \(name)?", message: "Scores and profile tabs will be hidden until you select a profile again.",
            preferredStyle: .actionSheet
        )
        alert.addAction(UIAlertAction(title: "Deselect Profile", style: .destructive) { [weak self] _ in
            self?.onIntent(.deselectProfile)
        })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        if let popover = alert.popoverPresentationController,
           !UKSheet.anchorPhoneConfirmation(popover, to: view, layout: layoutProvider(), edge: .bottom) {
            popover.sourceView = source
            popover.sourceRect = source.bounds
        }
        present(alert, animated: true)
    }

    /// Updates the highlighted destination and profile rows without rebuilding the panel.
    ///
    /// - Parameters:
    ///   - selected: The selected root section.
    ///   - topRoute: The route on top of its stack.
    ///   - searchActive: Whether Search shows.
    ///   - visibleSections: Sections shown as tabs.
    ///   - hideShop: Settings › Hide Item Shop.
    func update(selected: FestivalSection, topRoute: AppRoute?, searchActive: Bool, visibleSections: [FestivalSection], hideShop: Bool) {
        self.selected = selected
        self.topRoute = topRoute
        self.searchActive = searchActive
        self.visibleSections = visibleSections
        self.hideShop = hideShop
        reload()
    }

    // MARK: Gestures

    @objc private func scrimTapped() {
        if isClosing { onReopen() } else { onClose() }
    }

    @objc private func panned(_ gesture: UIPanGestureRecognizer) {
        let width = panel.bounds.width
        let translation = gesture.translation(in: view)
        let direction = slideDirection
        switch gesture.state {
        case .changed:
            dragOffset = UKDrawerMotion.closingOffset(
                translation: translation.x, direction: direction, width: width
            )
            applyDrag()
        case .ended:
            let velocity = gesture.velocity(in: view).x
            let predicted = translation.x + velocity * UKDrawerMotion.predictionInterval
            if UKDrawerMotion.dismisses(
                translation: translation.x, predicted: predicted,
                direction: direction, width: width
            ) {
                onClose()
            } else {
                animateDrag(to: 0)
            }
        case .cancelled:
            animateDrag(to: 0)
        default: break
        }
    }

    private func animateDrag(to value: CGFloat) {
        guard dragOffset != value else { return }
        transition?.stopAnimation(true)
        transition = nil
        transitionPhase = nil
        let token = UUID()
        transitionToken = token
        let animator = UIViewPropertyAnimator(duration: DrawerMotion.panelDuration, dampingRatio: 1)
        animator.addAnimations { [weak self] in
            guard let self else { return }
            dragOffset = value
            panel.transform = .identity
            panel.alpha = 1
            scrim.alpha = DrawerMotion.scrimOpacity
        }
        animator.addCompletion { [weak self] _ in
            guard let self, self.transitionToken == token else { return }
            self.transition = nil
            self.transitionPhase = nil
            let open = self.transitionEndpointOpen
            if open {
                self.dragOffset = 0
                self.scrimOpen = true
                self.panelOpen = true
            }
            self.beginNextPhase(towardOpen: self.desiredOpen)
        }
        transition = animator
        transitionEndpointOpen = true
        desiredOpen = true
        animator.startAnimation()
    }

    // MARK: Motion

    /// Shows the drawer open at once (a launch that starts with it open).
    func skipToOpen() {
        transition?.stopAnimation(true)
        transition = nil
        transitionPhase = nil
        transitionAnnouncesOpening = false
        isPresented = true
        dragOffset = 0
        desiredOpen = true
        scrimOpen = true
        panelOpen = true
        shield.isHidden = false
        panel.isHidden = false
        panel.isUserInteractionEnabled = true
        panel.transform = .identity
        panel.alpha = 1
        scrim.alpha = DrawerMotion.scrimOpacity
    }

    /// Runs the R16 scrim fade followed by the native panel spring/fade.
    func animateIn() {
        animate(to: true, announcesOpening: true)
    }

    /// Whether the panel is sliding shut (closed, still on screen).
    var isClosing: Bool { !isPresented }

    /// Reverses a close in progress: the panel slides back open from where it is.
    func reopen() {
        guard !isPresented else { return }
        isPresented = true
        desiredOpen = true
        panel.isUserInteractionEnabled = true
        content.accessibilityViewIsModal = true
        view.accessibilityElementsHidden = false
        animate(to: true, announcesOpening: true)
    }

    /// Runs the native panel spring/fade followed by the scrim fade.
    func animateOut() {
        isPresented = false
        desiredOpen = false
        panel.isUserInteractionEnabled = false
        content.accessibilityViewIsModal = false
        view.accessibilityElementsHidden = true
        animate(to: false, announcesOpening: false)
    }

    /// Retargets or reverses the active compositor animation so close→open keeps its
    /// current presentation value instead of restarting from the hidden frame.
    private func animate(to open: Bool, announcesOpening: Bool) {
        if open {
            isPresented = true
            panel.isUserInteractionEnabled = true
            content.accessibilityViewIsModal = true
            view.accessibilityElementsHidden = false
            shield.isHidden = false
            panel.isHidden = false
        }
        desiredOpen = open
        transitionAnnouncesOpening = open && announcesOpening
        if let transition, transitionPhase != nil {
            let effectiveEndpointOpen = transition.isReversed
                ? !transitionEndpointOpen
                : transitionEndpointOpen
            guard effectiveEndpointOpen != open else { return }
            transition.pauseAnimation()
            transition.isReversed.toggle()
            transition.continueAnimation(withTimingParameters: nil, durationFactor: 1)
            return
        }
        view.layoutIfNeeded()
        beginNextPhase(towardOpen: open)
    }

    /// Advances the next owner-approved R16 stage: scrim then panel on open; panel
    /// then scrim on close. Reversing the active animator preserves its current value.
    private func beginNextPhase(towardOpen open: Bool) {
        guard transition == nil else { return }
        guard let phase = UKDrawerMotion.nextPhase(
            towardOpen: open, scrimOpen: scrimOpen, panelOpen: panelOpen
        ) else {
            finishTransition(open: open)
            return
        }
        let token = UUID()
        transitionToken = token
        let duration = (phase == .scrim ? DrawerMotion.scrimDuration : DrawerMotion.panelDuration)
            * DrawerMotion.timeScale
        let animator: UIViewPropertyAnimator
        if phase == .scrim {
            animator = UIViewPropertyAnimator(duration: duration, curve: .easeInOut)
        } else if slides {
            animator = UIViewPropertyAnimator(duration: duration, dampingRatio: 1)
        } else {
            animator = UIViewPropertyAnimator(duration: duration, curve: .easeOut)
        }
        animator.scrubsLinearly = true
        animator.addAnimations { [weak self] in
            guard let self else { return }
            switch phase {
            case .scrim:
                scrim.alpha = open ? DrawerMotion.scrimOpacity : 0
            case .panel:
                if slides {
                    panel.transform = open
                        ? .identity
                        : CGAffineTransform(translationX: hiddenDistance * slideDirection, y: 0)
                    panel.alpha = 1
                } else {
                    panel.transform = .identity
                    panel.alpha = open ? 1 : 0
                }
                dragOffset = 0
            }
        }
        animator.addCompletion { [weak self] position in
            guard let self, self.transitionToken == token else { return }
            let endpointOpen = position == .end ? open : !open
            self.transition = nil
            self.transitionPhase = nil
            switch phase {
            case .scrim:
                self.scrimOpen = endpointOpen
                self.scrim.alpha = endpointOpen ? DrawerMotion.scrimOpacity : 0
            case .panel:
                self.panelOpen = endpointOpen
                self.applyPanelEndpoint(open: endpointOpen)
            }
            self.beginNextPhase(towardOpen: self.desiredOpen)
        }
        transition = animator
        transitionPhase = phase
        transitionEndpointOpen = open
        animator.startAnimation()
    }

    private func finishTransition(open: Bool) {
        guard open == desiredOpen else {
            beginNextPhase(towardOpen: desiredOpen)
            return
        }
        if open {
            dragOffset = 0
            if transitionAnnouncesOpening {
                UIAccessibility.post(notification: .screenChanged, argument: titleLabel)
            }
            transitionAnnouncesOpening = false
        } else {
            shield.isHidden = true
            panel.isHidden = true
            panel.transform = .identity
            panel.alpha = 1
            onDismissed()
        }
    }

    private func applyPanelEndpoint(open: Bool) {
        panel.transform = open
            ? .identity
            : (slides
                ? CGAffineTransform(translationX: hiddenDistance * slideDirection, y: 0)
                : .identity)
        panel.alpha = slides || open ? 1 : 0
        dragOffset = 0
    }

    private var transitionToken = UUID()

    private var slideDirection: CGFloat {
        view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? 1 : -1
    }

    private var hiddenDistance: CGFloat {
        let padding = placement?.panelPadding
        let edgeInset = slideDirection > 0 ? (padding?.trailing ?? 0) : (padding?.leading ?? 0)
        return edgeInset + panel.bounds.width + DrawerMotion.shadowClearance
    }

    private func applyDrag() {
        let progress = min(1, abs(dragOffset) / max(panel.bounds.width, 1))
        panel.transform = CGAffineTransform(translationX: dragOffset, y: 0)
        scrim.alpha = DrawerMotion.scrimOpacity * (1 - progress)
    }

    // MARK: Accessibility & keys

    override func accessibilityPerformEscape() -> Bool {
        onClose()
        return true
    }

    override var keyCommands: [UIKeyCommand]? {
        guard closesOnEscape, isPresented else { return nil }
        let command = UIKeyCommand(title: "Close Navigation", action: #selector(escapePressed), input: UIKeyCommand.inputEscape)
        command.wantsPriorityOverSystemBehavior = true
        return [command]
    }

    @objc private func escapePressed() { onClose() }
}

extension UKDrawerViewController: UIGestureRecognizerDelegate {
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
        let velocity = pan.velocity(in: view)
        return abs(velocity.x) > abs(velocity.y) && velocity.x * slideDirection > 0
    }
}

/// Pure input and timing rules for the drawer's native compositor transition.
@MainActor
enum UKDrawerMotion {
    static let predictionInterval: CGFloat = 0.2

    enum Phase: Equatable {
        case scrim
        case panel
    }

    /// The next R16 stage for a desired endpoint.
    static func nextPhase(
        towardOpen: Bool, scrimOpen: Bool, panelOpen: Bool
    ) -> Phase? {
        if towardOpen {
            if !scrimOpen { return .scrim }
            if !panelOpen { return .panel }
        } else {
            if panelOpen { return .panel }
            if scrimOpen { return .scrim }
        }
        return nil
    }

    static func closingOffset(translation: CGFloat, direction: CGFloat, width: CGFloat) -> CGFloat {
        let distance = min(max(translation * direction, 0), width)
        return distance * direction
    }

    static func dismisses(
        translation: CGFloat, predicted: CGFloat, direction: CGFloat, width: CGFloat
    ) -> Bool {
        translation * direction > width / 3 || predicted * direction > width / 2
    }
}

// MARK: - Row

/// A full-width drawer row with an SF Symbol (or the selected player's avatar), at least
/// 48 pt tall, highlighted while pressed and while it names the page on screen.
@MainActor
final class UKDrawerRow: UIControl {
    private let stack = UIStackView()
    private let iconView = UIImageView()
    private let label = UILabel()
    private var isCurrent: Bool
    private let tint: UIColor?

    /// Creates a row.
    ///
    /// - Parameters:
    ///   - title: Row title.
    ///   - symbol: SF Symbol name, or nil with an avatar.
    ///   - tint: Symbol tint; nil is the secondary text colour.
    ///   - isCurrent: Highlights the page on screen.
    ///   - avatar: The selected player's name; draws the monogram instead of a symbol.
    init(title: String, symbol: String?, tint: UIColor? = nil, isCurrent: Bool = false, avatar: String? = nil) {
        self.isCurrent = isCurrent
        self.tint = tint
        super.init(frame: .zero)
        layer.cornerRadius = DrawerCorners.rowRadius
        layer.cornerCurve = .continuous
        backgroundColor = isCurrent ? BrandUIColors.accentBlue.withAlphaComponent(0.28) : .clear
        isAccessibilityElement = true
        accessibilityLabel = title
        accessibilityTraits = isCurrent ? [.button, .selected] : .button
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = DrawerRowMetrics.iconSpacing
        stack.isUserInteractionEnabled = false
        stack.isLayoutMarginsRelativeArrangement = true
        stack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let column = UIFontMetrics(forTextStyle: .body).scaledValue(for: DrawerRowMetrics.iconWidth)
        iconView.contentMode = .center
        iconView.isAccessibilityElement = false
        if let avatar {
            iconView.image = UKMonogram.image(name: avatar, size: column, scale: UIScreen.main.scale)
            iconView.contentMode = .scaleAspectFit
        } else if let symbol {
            iconView.image = UIImage(
                systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(textStyle: .body, scale: .default)
                    .applying(UIImage.SymbolConfiguration(weight: .medium))
            )
            iconView.tintColor = tint ?? BrandUIColors.textSecondary
        }
        iconView.widthAnchor.constraint(equalToConstant: column).isActive = true
        iconView.setContentHuggingPriority(.required, for: .horizontal)
        label.text = title
        label.font = .preferredFont(forTextStyle: .body)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = BrandUIColors.textPrimary
        stack.addArrangedSubview(iconView)
        if avatar != nil {
            let name = UKRowLabel(title, font: UKFont.font(.body))
            name.isAccessibilityElement = false
            stack.addArrangedSubview(name)
        } else {
            label.numberOfLines = 0
            stack.addArrangedSubview(label)
        }
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 48),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isHighlighted: Bool {
        didSet {
            backgroundColor = isHighlighted
                ? UIColor.white.withAlphaComponent(0.12)
                : (isCurrent ? BrandUIColors.accentBlue.withAlphaComponent(0.28) : .clear)
        }
    }

    /// Updates the row's production current-page fill and selected accessibility trait.
    ///
    /// - Parameter current: Whether this row names the active example destination.
    func setCurrent(_ current: Bool) {
        guard current != isCurrent else { return }
        isCurrent = current
        backgroundColor = current ? BrandUIColors.accentBlue.withAlphaComponent(0.28) : .clear
        accessibilityTraits = current ? [.button, .selected] : .button
    }

    /// Hides and scopes decorative child snapshots under a named First Run parent.
    ///
    /// - Parameter prefix: Accessibility identifier prefix of the demonstration row.
    func setFirstRunDecorativeIdentifier(_ prefix: String) {
        iconView.accessibilityIdentifier = "\(prefix).icon"
        iconView.isAccessibilityElement = false
        iconView.accessibilityElementsHidden = true
        label.accessibilityIdentifier = "\(prefix).label"
        label.isAccessibilityElement = false
        label.accessibilityElementsHidden = true
    }
}
#endif
