#if os(iOS)
import FestivalCore
import FestivalDesign
import FentonUIKit
import UIKit

// MARK: - Scroll provider

/// A sheet page that has a scroll view whose offset drives the top edge fade under the
/// modal header (``ModalTopEdgeFadeModifier``).
@MainActor
protocol UKModalScrollProviding: UIViewController {
    /// The page's main scroll view (a collection or table view is one), or nil.
    var ukModalScrollView: UIScrollView? { get }
    /// The pane that scrolls under the header, excluding any fixed siblings.
    var ukModalFadingView: UIView { get }
    /// Use zero when the content takes over the ramp below its own pinned headings.
    var ukModalRampOverride: CGFloat? { get }
}

extension UKModalScrollProviding {
    var ukModalFadingView: UIView { view }
    var ukModalRampOverride: CGFloat? { nil }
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
    private var fades: [ObjectIdentifier: UKModalTopEdgeFade] = [:]
    private var backdrop: UIView?
    private var observer: UKAccessibilityObserver?
    private var registeredCoverage = false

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
        let close: UIBarButtonItem
        let action = UIAction { [weak self] _ in self?.close() }
        if #available(iOS 26.0, *) {
            close = UIBarButtonItem(systemItem: .close, primaryAction: action)
            close.style = .prominent
        } else {
            close = UIBarButtonItem(title: "Close", primaryAction: action)
            close.style = .done
        }
        close.accessibilityLabel = "Close"
        close.accessibilityIdentifier = closeIdentifier
        controller.navigationItem.rightBarButtonItem = close
    }

    private func configureFixedHeader(_ item: UINavigationItem) {
        item.largeTitleDisplayMode = .never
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
        if !registeredCoverage {
            registeredCoverage = true
            FestivalSheetCoverage.shared.begin()
        }
        installFade(for: topViewController)
        takeKeyboardCommands()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if registeredCoverage && (isBeingDismissed || presentingViewController == nil) {
            registeredCoverage = false
            FestivalSheetCoverage.shared.end()
            if let onDismiss {
                Task { @MainActor in onDismiss() }
            }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        fades.values.forEach { $0.layout() }
    }

    func navigationController(_ navigationController: UINavigationController, willShow viewController: UIViewController, animated: Bool) {
        configureFixedHeader(viewController.navigationItem)
        viewController.view.backgroundColor = viewController.view.backgroundColor ?? .clear
    }

    func navigationController(_ navigationController: UINavigationController, didShow viewController: UIViewController, animated: Bool) {
        installFade(for: viewController)
    }

    private func installFade(for controller: UIViewController?) {
        guard let provider = controller as? any UKModalScrollProviding, let scroll = provider.ukModalScrollView,
              fades[ObjectIdentifier(provider)] == nil else { return }
        let fade = UKModalTopEdgeFade(maskedView: provider.ukModalFadingView, scrollView: scroll)
        fade.rampOverride = provider.ukModalRampOverride
        fades[ObjectIdentifier(provider)] = fade
        fade.layout()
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
        switch coverage {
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
        let regular = presenter.traitCollection.horizontalSizeClass == .regular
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
    private var maxPull: CGFloat = 0
    private var fired = false

    /// Starts watching.
    ///
    /// - Parameters:
    ///   - scrollView: The sheet's scroll view.
    ///   - action: Called once when the pull qualifies.
    init(scrollView: UIScrollView, action: @escaping @MainActor () -> Void) {
        offsetObservation = scrollView.observe(\.contentOffset, options: [.new]) { [weak self] scroll, _ in
            MainActor.assumeIsolated {
                self?.maxPull = max(self?.maxPull ?? 0, -(scroll.contentOffset.y + scroll.adjustedContentInset.top))
            }
        }
        stateObservation = scrollView.panGestureRecognizer.observe(\.state, options: [.new]) { [weak self] pan, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                switch pan.state {
                case .began: self.maxPull = 0
                case .ended, .cancelled:
                    if PullDownToDismiss.shouldDismiss(pull: self.maxPull), !self.fired {
                        self.fired = true
                        action()
                    }
                    self.maxPull = 0
                default: break
                }
            }
        }
    }
}
#endif
