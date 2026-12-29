#if os(iOS)
import FestivalCore
import FestivalDesign
import FentonUIKit
import UIKit

// MARK: - Scroll provider

/// Identifies the content scrolling beneath a sheet's navigation bar.
@MainActor
protocol UKModalScrollProviding: UIViewController {
    /// The page's main scroll view (a collection or table view is one), or nil.
    var ukModalScrollView: UIScrollView? { get }
}

// MARK: - Sheet navigation controller

/// The inside of a Festival sheet (``FestivalModal`` + ``View/festivalSheet(_:sizing:)``):
/// a navigation stack with a transparent bar, an inline title and a Close button
/// (the system close button on iOS 26, a "Close" text button before), dark appearance,
/// accent-blue tint, the sheet background (Liquid Glass on iOS 26; the frosted material
/// and `cardBackground` tint before it; opaque `cardBackground` under Reduce
/// Transparency or the in-app toggles) and the top edge fade under the header.
final class UKSheetNavigationController: UINavigationController, UINavigationControllerDelegate {
    /// Runs after a completed dismissal, once UIKit has restored the presenting controller.
    var onDismiss: (() -> Void)?

    private let closeIdentifier: String
    private let closeAction: (() -> Void)?
    private let sheetTitle: String?
    private weak var headerScrollView: UIScrollView?
    private var headerEdge: UKScrollEdge?
    private var backdrop: UIView?
    private var observer: UKAccessibilityObserver?
    /// Ends with the sheet even when its window is torn down without a disappearance.
    private let coverage = UKSheetCoverageToken()
    private var coversPage = false
    #if FST_PERF_TOUCH_DRIVER
    private(set) var ukPerfHasAppeared = false
    #endif

    /// Creates the sheet's stack.
    ///
    /// - Parameters:
    ///   - root: The first page.
    ///   - title: Inline title, or nil for none.
    ///   - closeIdentifier: Accessibility identifier of the Close button.
    ///   - onClose: Replaces the default dismissal.
    init(root: UIViewController, title: String?, closeIdentifier: String, onClose: (() -> Void)? = nil) {
        self.closeIdentifier = closeIdentifier
        self.closeAction = onClose
        self.sheetTitle = title
        super.init(rootViewController: root)
        delegate = self
        overrideUserInterfaceStyle = .dark
        configureBar(for: root)
        applyBackground()
        observer = UKAccessibilityObserver { [weak self] in self?.applyBackground() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: Chrome

    private func configureBar(for controller: UIViewController) {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        appearance.titleTextAttributes = [.foregroundColor: BrandUIColors.textPrimary]
        navigationBar.standardAppearance = appearance
        navigationBar.scrollEdgeAppearance = appearance
        navigationBar.compactAppearance = appearance
        navigationBar.prefersLargeTitles = false
        decorate(controller)
    }

    /// Gives a page the sheet's title mode and, on the first page, title and Close.
    private func decorate(_ controller: UIViewController) {
        configureFixedHeader(controller.navigationItem)
        guard controller === viewControllers.first else { return }
        if let sheetTitle { controller.navigationItem.title = sheetTitle }
        let close = UKSystemClose.barButton(identifier: closeIdentifier) { [weak self] in
            self?.close()
        }
        controller.navigationItem.rightBarButtonItem = close
    }

    private func configureFixedHeader(_ item: UINavigationItem) {
        item.largeTitleDisplayMode = .never
        item.backButtonDisplayMode = .minimal
        if #available(iOS 27.0, *) {
            item.navigationBarMinimization.minimizationBehavior = .never
        }
    }

    /// Closes the sheet as its Close button does: the replacement action when one was
    /// given (the feedback form's discard confirmation), otherwise a plain dismissal.
    func close() {
        if let closeAction { closeAction() } else { dismiss(animated: true) }
    }

    // MARK: Keyboard and VoiceOver dismissal

    /// The iPadOS menu bar's View › Close (Escape, ``UKMenuBar``) and the sheet's own ⌘. close
    /// the sheet like its Close button (modal-shell R3).
    @objc func ukCloseOverlay() { close() }

    /// ⌘. ("Cancel an operation", HIG Keyboards) always closes the sheet; Escape too when no
    /// menu bar offers it (an iPhone with a hardware keyboard). A SwiftUI sheet's cancel
    /// action answered both; a UIKit sheet answers neither by itself (#710).
    override var keyCommands: [UIKeyCommand]? {
        let cancel = UIKeyCommand(title: "Close", action: #selector(ukCloseOverlay), input: ".", modifierFlags: .command)
        cancel.wantsPriorityOverSystemBehavior = true
        var commands = (super.keyCommands ?? []) + [cancel]
        if !MenuBarCommandsSupport.isAvailable {
            commands.append(UIKeyCommand(title: "Close", action: #selector(ukCloseOverlay), input: UIKeyCommand.inputEscape))
        }
        return commands
    }

    override var canBecomeFirstResponder: Bool { true }

    /// Takes the keyboard from the page behind once shown, so the sheet's commands are on
    /// the responder chain (a field inside it that takes focus keeps the sheet on its chain).
    private func takeKeyboardCommands() {
        if presentedViewController == nil, !Self.holdsFirstResponder(view) { becomeFirstResponder() }
    }

    private static func holdsFirstResponder(_ view: UIView) -> Bool {
        view.isFirstResponder || view.subviews.contains(where: holdsFirstResponder)
    }

    /// The VoiceOver escape gesture (two-finger scrub) closes the sheet like Close.
    override func accessibilityPerformEscape() -> Bool {
        close()
        return true
    }

    // MARK: Background

    private func applyBackground() {
        backdrop?.removeFromSuperview()
        backdrop = nil
        view.backgroundColor = nil
        let increasedContrast = UKAccessibility.moreContrast || UKAccessibility.systemIncreasedContrast(traitCollection)
        view.tintColor = increasedContrast ? BrandUIColors.textPrimary : BrandUIColors.accentBlue
        if UKAccessibility.lessTransparency || UKAccessibility.moreContrast || UKAccessibility.systemReduceTransparency {
            view.backgroundColor = BrandUIColors.cardBackground
        } else if !FestivalGlassSurface.glassAvailable {
            let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
            let tint = UIView()
            tint.backgroundColor = BrandUIColors.cardBackground.withAlphaComponent(FestivalSheetBackground.frostedTintOpacity)
            blur.contentView.addSubview(tint)
            tint.frame = blur.bounds
            tint.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            blur.frame = view.bounds
            blur.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            blur.isUserInteractionEnabled = false
            view.insertSubview(blur, at: 0)
            backdrop = blur
        }
    }

    // MARK: Lifecycle

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        #if FST_PERF_TOUCH_DRIVER
        ukPerfHasAppeared = true
        #endif
        coversPage = true
        coverage.begin()
        registerHeaderScrollView(for: topViewController)
        takeKeyboardCommands()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if coversPage && (isBeingDismissed || presentingViewController == nil) {
            coversPage = false
            coverage.end()
            if let onDismiss {
                Task { @MainActor in onDismiss() }
            }
        }
    }

    func navigationController(_ navigationController: UINavigationController, willShow viewController: UIViewController, animated: Bool) {
        configureFixedHeader(viewController.navigationItem)
        viewController.view.backgroundColor = viewController.view.backgroundColor ?? .clear
        registerHeaderScrollView(for: viewController)
    }

    func navigationController(_ navigationController: UINavigationController, didShow viewController: UIViewController, animated: Bool) {
        registerHeaderScrollView(for: viewController)
    }

    private func registerHeaderScrollView(for controller: UIViewController?) {
        let scroll = (controller as? any UKModalScrollProviding)?.ukModalScrollView
        guard scroll !== headerScrollView else { return }
        headerScrollView = scroll
        controller?.setContentScrollView(scroll, for: .top)
        headerEdge = scroll.flatMap { UKScrollEdge(scrollView: $0) }
    }
}

// MARK: - Presentation

/// Presents content in a Festival sheet or full-screen cover
/// (``FestivalSheetModifier``, ``FestivalModalPresentation``).
@MainActor
enum UKSheet {
    /// The presenting surface edge for a portrait-phone confirmation.
    enum ConfirmationEdge { case top, bottom }

    /// Attach a native confirmation to the presenting surface on portrait phones.
    ///
    /// - Parameters:
    ///   - popover: The action sheet's popover presentation controller.
    ///   - view: The page or drawer root, not the action's button.
    ///   - layout: The current device pose and orientation.
    ///   - edge: The edge where the SwiftUI confirmation attaches.
    /// - Returns: Whether a phone anchor was set. Wider layouts keep their invoking control.
    static func anchorPhoneConfirmation(
        _ popover: UIPopoverPresentationController, to view: UIView, layout: DeviceLayout, edge: ConfirmationEdge
    ) -> Bool {
        let portrait = layout.pose == .folded || (layout.pose == .standard && layout.orientation == .portrait)
        guard view.traitCollection.userInterfaceIdiom == .phone, portrait else { return false }
        let y = edge == .top ? view.bounds.minY : view.bounds.maxY
        let x = view.safeAreaLayoutGuide.layoutFrame.midX
        popover.sourceView = view
        popover.sourceRect = CGRect(x: x, y: y, width: 0, height: 0)
        popover.permittedArrowDirections = []
        return true
    }

    /// The sheet's navigation controller around `content`, configured but not presented.
    ///
    /// - Parameters:
    ///   - content: The page to show.
    ///   - title: Inline title, or nil.
    ///   - closeIdentifier: Close button identifier.
    ///   - size: Both presets open large; `compact` also allows a medium detent and shows a grabber.
    ///   - sizing: Page / form sizing (iOS 18+; the Duo / iPad regular-width rule).
    ///   - regularWidth: Whether the window is regular width.
    ///   - coverage: `sheet`, or `fullScreen` (opaque card background).
    ///   - onClose: Replaces the default dismissal.
    /// - Returns: The controller to present.
    static func make(
        _ content: UIViewController, title: String?, closeIdentifier: String, size: FestivalSheetSize = .large,
        sizing: FestivalSheetSizing = .automatic, regularWidth: Bool = false,
        coverage: FestivalModalCoverage = .sheet, onClose: (() -> Void)? = nil
    ) -> UKSheetNavigationController {
        let navigation = UKSheetNavigationController(root: content, title: title, closeIdentifier: closeIdentifier, onClose: onClose)
        let effectiveCoverage: FestivalModalCoverage
        #if DEBUG
        effectiveCoverage = ProcessInfo.processInfo.environment["FST_UI_TEST_FULL_SCREEN_SHEETS"] == "1"
            ? .fullScreen : coverage
        #else
        effectiveCoverage = coverage
        #endif
        switch effectiveCoverage {
        case .fullScreen:
            navigation.modalPresentationStyle = .fullScreen
            navigation.view.backgroundColor = BrandUIColors.cardBackground
        case .sheet:
            let usesSharedNativeSizing = sizing == .page || sizing == .regularPage
            if usesSharedNativeSizing {
                FentonSheetPresenter.configure(
                    navigation,
                    configuration: .init(
                        heightPolicy: size == .compact ? .mediumAndLarge : .large,
                        showsGrabber: size == .compact,
                        placement: .system
                    )
                )
            } else {
                navigation.modalPresentationStyle = presentationStyle(sizing: sizing, regularWidth: regularWidth)
                if let sheet = navigation.sheetPresentationController {
                    sheet.detents = size == .compact ? [.medium(), .large()] : [.large()]
                    sheet.prefersGrabberVisible = size == .compact
                }
            }
            if let sheet = navigation.sheetPresentationController {
                sheet.selectedDetentIdentifier = .large
                sheet.prefersScrollingExpandsWhenScrolledToEdge = true
            }
        }
        return navigation
    }

    /// Presents `content` in a sheet from `presenter`.
    ///
    /// - Parameters:
    ///   - content: The page to show.
    ///   - presenter: The controller to present from.
    ///   - title: Inline title, or nil.
    ///   - closeIdentifier: Close button identifier.
    ///   - size: `compact` or `large`.
    ///   - sizing: Page / form sizing.
    ///   - coverage: `sheet` or `fullScreen`.
    ///   - onClose: Replaces the default dismissal.
    ///   - completion: Called when the presentation finishes.
    /// - Returns: The presented sheet.
    @discardableResult
    static func present(
        _ content: UIViewController, from presenter: UIViewController, title: String?, closeIdentifier: String,
        size: FestivalSheetSize = .large, sizing: FestivalSheetSizing = .automatic,
        coverage: FestivalModalCoverage = .sheet, onClose: (() -> Void)? = nil, completion: (() -> Void)? = nil
    ) -> UKSheetNavigationController {
        // One source of truth for sheet sizing: the shell's published DeviceLayout — the
        // same layout every coverage decision (WhatsNewPresentationStyle, SongPathsPolicy)
        // reads — not the presenter's trait, so a sheet never sizes from a window the
        // layout has already re-classified (modal-shell R12).
        let regular = presenter.ukWindowLayout.windowWidthClass == .regular
        // The sheet's glass chrome takes its style from the window, which the app delegate
        // makes dark at launch; this covers a window created elsewhere (the Design gallery).
        presenter.view.window?.overrideUserInterfaceStyle = .dark
        let sheet = make(
            content, title: title, closeIdentifier: closeIdentifier, size: size, sizing: sizing,
            regularWidth: regular, coverage: coverage, onClose: onClose
        )
        presenter.present(sheet, animated: true, completion: completion)
        return sheet
    }

    /// The presentation style for a sizing choice (`presentationSizing`): `.form` at regular
    /// width for `automatic`, `.page` for `page`, `.page` at regular width for `regularPage`.
    ///
    /// - Parameters:
    ///   - sizing: The sizing choice.
    ///   - regularWidth: Whether the window is regular width.
    static func presentationStyle(sizing: FestivalSheetSizing, regularWidth: Bool) -> UIModalPresentationStyle {
        switch sizing {
        case .page: .pageSheet
        case .automatic: regularWidth ? .formSheet : .pageSheet
        case .regularPage: .pageSheet
        }
    }
}

// MARK: - Pull down to dismiss

/// Dismisses a sheet when the user pulls its scroll view down past 80 pt and lets go
/// (``PullDownToDismiss``).
@MainActor
final class UKPullDownToDismiss {
    private var offsetObservation: NSKeyValueObservation?
    private var stateObservation: NSKeyValueObservation?
    private weak var scrollView: UIScrollView?
    private let action: @MainActor () -> Void
    private var maxPull: CGFloat = 0
    private var fired = false

    /// Starts watching.
    ///
    /// - Parameters:
    ///   - scrollView: The sheet's scroll view.
    ///   - action: Called once when the pull qualifies.
    init(scrollView: UIScrollView, action: @escaping @MainActor () -> Void) {
        self.scrollView = scrollView
        self.action = action
        stateObservation = scrollView.panGestureRecognizer.observe(\.state, options: [.new]) {
            [weak self] pan, _ in
            MainActor.assumeIsolated {
                self?.panStateDidChange(pan.state)
            }
        }
    }

    private func panStateDidChange(_ state: UIGestureRecognizer.State) {
        guard let scrollView else { return }
        switch state {
        case .began:
            maxPull = 0
            offsetObservation?.invalidate()
            offsetObservation = scrollView.observe(\.contentOffset, options: [.new]) {
                [weak self] scroll, _ in
                MainActor.assumeIsolated { self?.samplePull(in: scroll) }
            }
            samplePull(in: scrollView)
        case .ended, .cancelled:
            samplePull(in: scrollView)
            offsetObservation?.invalidate()
            offsetObservation = nil
            if PullDownToDismiss.shouldDismiss(pull: maxPull), !fired {
                fired = true
                action()
            }
            maxPull = 0
        case .failed:
            offsetObservation?.invalidate()
            offsetObservation = nil
            maxPull = 0
        default:
            break
        }
    }

    private func samplePull(in scrollView: UIScrollView) {
        let pull = -(scrollView.contentOffset.y + scrollView.adjustedContentInset.top)
        guard pull > 0 else { return }
        maxPull = max(maxPull, pull)
    }

    #if DEBUG
    /// Simulates a pan transition for hosted gesture tests without synthetic touches.
    func debugPanStateDidChange(_ state: UIGestureRecognizer.State) {
        panStateDidChange(state)
    }

    /// Whether a content-offset observation is currently attached.
    var debugObservesContentOffset: Bool { offsetObservation != nil }
    /// The largest sampled pull in the active gesture.
    var debugMaxPull: CGFloat { maxPull }
    #endif
}
#endif
