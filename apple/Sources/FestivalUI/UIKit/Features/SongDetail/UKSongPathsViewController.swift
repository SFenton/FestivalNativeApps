#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Pane

/// One Paths pane (image or text): a spinner that fades in and out between charts, and the
/// loaded content (image viewport, activation cards or a status view with Retry) that fades
/// over it. Image and Text load independently.
@MainActor
private final class UKPathPane: UIView {
    let display: PathDisplayMode
    private let stateHost = UKPageStateHost()
    private var spinner: UKLoadingView?
    /// Full-bleed scroll/content slot installed by the canonical state host.
    var content: UIView? { stateHost.contentView }

    init(display: PathDisplayMode) {
        self.display = display
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        addSubview(stateHost)
        ukPin(stateHost)
        setSpinner(visible: true, fade: 0)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Shows or hides the spinner, fading over `fade` seconds.
    func setSpinner(visible: Bool, fade: TimeInterval) {
        if visible {
            guard spinner == nil else { return }
            let loading = UKLoadingView(
                accessibilityLabel: "Loading \(display.label.lowercased()) path", placement: .fill, size: .medium,
                usesPageRegion: false
            )
            loading.alpha = fade > 0 ? 0 : 1
            stateHost.setState(loading)
            spinner = loading
            if fade > 0 { UIView.animate(withDuration: fade) { loading.alpha = 1 } }
        } else if let loading = spinner {
            spinner = nil
            if fade > 0 {
                UIView.animate(withDuration: fade, animations: { loading.alpha = 0 }, completion: { [weak self] _ in
                    if self?.stateHost.stateView === loading {
                        self?.stateHost.setState(nil)
                    } else {
                        loading.removeFromSuperview()
                    }
                })
            } else if stateHost.stateView === loading {
                stateHost.setState(nil)
            } else {
                loading.removeFromSuperview()
            }
        }
    }

    /// Replaces the content, fading the new one in (or out when nil).
    func setContent(_ view: UIView?, isState: Bool = false, fade: TimeInterval) {
        if let view {
            view.alpha = fade > 0 ? 0 : 1
            if isState {
                spinner = nil
                stateHost.setContent(nil)
                stateHost.setState(view)
            } else {
                if stateHost.stateView !== spinner {
                    stateHost.setState(nil)
                }
                stateHost.setContent(view)
            }
            if fade > 0 { UIView.animate(withDuration: fade) { view.alpha = 1 } }
        } else {
            stateHost.setContent(nil)
            if stateHost.stateView !== spinner {
                stateHost.setState(nil)
            }
        }
    }

    /// Return the scroll owned by this pane, if its current full-bleed content has one.
    var activeScrollView: UIScrollView? {
        content.flatMap(Self.scrollView(in:))
    }

    private static func scrollView(in view: UIView) -> UIScrollView? {
        if let scroll = view as? UIScrollView { return scroll }
        return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }
}

// MARK: - Image viewport

/// The zoomable path image: fills the viewport at 100% and scrolls both ways when zoomed
/// wider. Pinch changes the zoom, 1x to 3x.
private final class UKPathImageScrollView: UKScrollView {
    let imageView = UIImageView()
    private let image: CGImage
    var zoom: CGFloat = 1 { didSet { if zoom != oldValue { setNeedsLayout() } } }
    var onPinch: ((CGFloat, Bool) -> Void)?

    init(image: CGImage, label: String) {
        self.image = image
        super.init(frame: .zero)
        imageView.image = UIImage(cgImage: image)
        imageView.layer.minificationFilter = .trilinear
        imageView.isAccessibilityElement = true
        imageView.accessibilityLabel = label
        imageView.accessibilityTraits = .image
        imageView.accessibilityIdentifier = "fst.paths.image"
        imageView.isUserInteractionEnabled = true
        addSubview(imageView)
        ukScrollsOnlyWhenOverflowing()
        accessibilityIdentifier = "fst.paths.image-viewport"
        addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:))))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0 else { return }
        let width = bounds.width * zoom
        let height = width * (CGFloat(image.height) / CGFloat(image.width))
        contentSize = CGSize(width: width, height: max(height, bounds.height))
        imageView.frame = CGRect(x: 0, y: 0, width: width, height: height)
        if width <= bounds.width + 0.5, contentOffset.x != 0 { contentOffset.x = 0 }
    }

    private var origin: CGFloat = 1

    @objc private func pinched(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began: origin = zoom
        case .changed: onPinch?(min(3, max(1, origin * gesture.scale)), false)
        case .ended, .cancelled: onPinch?(min(3, max(1, origin * gesture.scale)), true)
        default: break
        }
    }
}

// MARK: - Page

/// The CHOpt Paths viewer (``SongPathsSheet``): the path image or activation table filling
/// the sheet, zoom controls in the bar, and a selector row (Instrument, Difficulty, View) at
/// the bottom. Image and Text load independently, so Side by Side (the iPhone Duo inner
/// display, iPad) shows both; switching reloads only the form that appears, fading through a
/// spinner (``PathSwitchTransition``). A Karaoke notice follows the first loaded chart.
final class UKSongPathsViewController: UIViewController, UKModalScrollProviding {
    private let song: Song
    private let context: UKContext
    private let instruments: [Instrument]
    private let warnAboutKaraoke: Bool
    private let defaultDisplay: PathDisplayMode
    private let coverage: FestivalModalCoverage

    private var instrument: Instrument
    private var difficulty = PathDifficulty.expert
    private var viewMode: PathViewMode
    private var shown: [PathDisplayMode: SongPathsLoadState] = [:]
    private var spinnerHidden: Set<PathDisplayMode> = []
    private var announcesSwitches = false
    private var retryRevision = 0
    private var zoom: CGFloat = 1
    private var warningConsidered = false
    private var requestKeys: [PathDisplayMode: String] = [:]
    private var tasks: [PathDisplayMode: Task<Void, Never>] = [:]
    private let observations = UKObservationBag()
    private var lastSyncToken: SyncRefreshToken?
    private struct ObservedInputs: Equatable {
        let syncToken: SyncRefreshToken
        let layout: DeviceLayout?
    }
    private var lastObservedInputs: ObservedInputs?
    private var pendingObservedInputs: ObservedInputs?
    private var pullDowns: [UKPullDownToDismiss] = []
    private var lastShownMode: PathViewMode?
    private var lastLayout: DeviceLayout?

    private let panesHolder = UIView()
    private let imagePane = UKPathPane(display: .image)
    private let textPane = UKPathPane(display: .text)
    private let columns = UKHingeColumnsView()
    private let selectorHolder = UIView()
    private var selectorStack: UIView?
    private let zoomLabel = UILabel()

    /// The active single-pane scroll view; side-by-side panes keep independent edges.
    var ukModalScrollView: UIScrollView? {
        guard shownMode.displays.count == 1 else { return nil }
        return pane(shownMode.displays[0]).activeScrollView
    }

    /// Creates the viewer.
    ///
    /// - Parameters:
    ///   - song: The song.
    ///   - context: The page's context.
    ///   - instruments: Offered instruments (visible, non-Karaoke).
    ///   - firstInstrument: The initial instrument.
    ///   - defaultDisplay: Settings' Path Default View.
    ///   - warnAboutKaraoke: Karaoke is visible in Settings (the notice applies).
    ///   - coverage: Sheet or the whole window (the full-window cover pulls down to dismiss).
    ///   - viewMode: Initial View selection; defaults to `defaultDisplay`.
    init(
        song: Song, context: UKContext, instruments: [Instrument], firstInstrument: Instrument,
        defaultDisplay: PathDisplayMode, warnAboutKaraoke: Bool, coverage: FestivalModalCoverage, viewMode: PathViewMode? = nil
    ) {
        self.song = song
        self.context = context
        self.instruments = instruments
        self.warnAboutKaraoke = warnAboutKaraoke
        self.defaultDisplay = defaultDisplay
        self.coverage = coverage
        instrument = firstInstrument
        self.viewMode = viewMode ?? PathViewMode(defaultDisplay)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { tasks.values.forEach { $0.cancel() } }

    private var layout: DeviceLayout { context.shell?.layout ?? ukWindowLayout }
    private var shownMode: PathViewMode { SongPathsPolicy.resolve(viewMode, layout: layout, fallback: defaultDisplay) }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        panesHolder.translatesAutoresizingMaskIntoConstraints = false
        selectorHolder.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(panesHolder)
        view.addSubview(selectorHolder)
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            panesHolder.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 16),
            panesHolder.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -16),
            panesHolder.topAnchor.constraint(equalTo: view.topAnchor),
            selectorHolder.topAnchor.constraint(equalTo: panesHolder.bottomAnchor, constant: 10),
            selectorHolder.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 16),
            selectorHolder.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -16),
            selectorHolder.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -12),
        ])
        columns.layoutProvider = { [weak self] in self?.layout ?? .standardPhone }
        columns.spacing = 16
        zoomLabel.font = UKFont.font(.subheadline, monospacedDigit: true)
        zoomLabel.textColor = BrandUIColors.textPrimary
        zoomLabel.adjustsFontForContentSizeCategory = true
        observations.observe(
            track: { [weak self] in
                guard let self else { return }
                self.pendingObservedInputs = ObservedInputs(syncToken: self.context.session.syncToken(for: [.publication, .songs]),
                                                            layout: self.context.shell?.layout)
            },
            apply: { [weak self] in
                guard let self, let input = self.pendingObservedInputs, input != self.lastObservedInputs else { return }
                self.lastObservedInputs = input
                self.refresh()
            }
        )
        NotificationCenter.default.addObserver(self, selector: #selector(contentSizeChanged), name: UIContentSizeCategory.didChangeNotification, object: nil)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        refreshCoveredShellLayout()
        if layout != lastLayout { refresh() } else { publishCurrentGeometry() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        refresh()
    }

    @objc private func contentSizeChanged() {
        updateTitle(for: layout, rebuild: true)
        rebuildSelector()
        rebuildPanes()
    }

    // MARK: Request keys

    private func key(for display: PathDisplayMode) -> String {
        "\(instrument.rawValue)|\(difficulty.rawValue)|\(display.rawValue)|\(retryRevision)|\(shownMode.displays.contains(display))"
    }

    /// Re-lays the panes and selector for the current mode, and (re)starts the loads whose
    /// request key changed (the two `.task(id:)` blocks of the SwiftUI sheet).
    private func refresh() {
        guard isViewLoaded else { return }
        let layout = layout
        let layoutChanged = layout != lastLayout
        let mode = SongPathsPolicy.resolve(viewMode, layout: layout, fallback: defaultDisplay)
        let modeChanged = mode != lastShownMode
        lastLayout = layout
        if modeChanged {
            lastShownMode = mode
            rebuildPanes()
        } else if layoutChanged && mode == .sideBySide {
            columns.setNeedsLayout()
        }
        if modeChanged || layoutChanged {
            rebuildSelector()
        }
        updateTitle(for: layout)
        let currentSync = context.session.syncToken(for: [.publication, .songs])
        let syncChanged: Bool
        if view.window != nil {
            syncChanged = lastSyncToken != nil && lastSyncToken != currentSync
            lastSyncToken = currentSync
        } else {
            syncChanged = false
        }
        for display in PathDisplayMode.allCases {
            let newKey = key(for: display)
            if requestKeys[display] != newKey {
                requestKeys[display] = newKey
                tasks[display]?.cancel()
                tasks[display] = Task { [weak self] in await self?.loadPath(display, background: false) }
            } else if syncChanged, shownMode.displays.contains(display) {
                tasks[display]?.cancel()
                tasks[display] = Task { [weak self] in await self?.loadPath(display, background: true) }
            }
        }
        publishCurrentGeometry()
    }

    private func refreshCoveredShellLayout() {
        guard coverage == .fullScreen, let shell = ukShell, shell.view.window == nil else { return }
        shell.refreshLayout(initial: false)
    }

    private func publishCurrentGeometry() {
        guard isViewLoaded, view.window != nil else { return }
        panesHolder.layoutIfNeeded()
        columns.setNeedsLayout()
        columns.layoutIfNeeded()
        selectorHolder.layoutIfNeeded()
    }

    /// Give the full-window viewer song context without changing the folded sheet's
    /// instrument title. UIKit measures the shared title against its live bar actions.
    private func updateTitle(for layout: DeviceLayout, rebuild: Bool = false) {
        let pose = SongPathsPolicy.titlePose(for: layout)
        let task = SongPathsSheet.title(for: instrument, pose: pose)
        navigationItem.title = task
        if #available(iOS 27.2, *) {
            // Runtime dispatch keeps this property buildable with Xcode 27.1 SDKs.
            navigationItem.setValue(pose == .partiallyFolded ? 1 : 0, forKey: "titleAlignment")
        } else {
            navigationItem.style = pose == .partiallyFolded ? .editor : .navigator
        }
        guard pose == .unfolded || pose == .partiallyFolded else {
            navigationItem.titleView = nil
            return
        }
        guard rebuild || navigationItem.titleView == nil else { return }
        navigationItem.titleView = UKSongBarTitleView(
            song: song, session: context.session, caption: UKSongBarTitleView.detailCaption(for: song),
            captionSuffix: task, identifier: "fst.paths.title"
        )
    }

    private func pane(_ display: PathDisplayMode) -> UKPathPane { display == .image ? imagePane : textPane }

    private func rebuildPanes() {
        let mode = shownMode
        panesHolder.subviews.forEach { $0.removeFromSuperview() }
        columns.leadingContent.subviews.forEach { $0.removeFromSuperview() }
        columns.trailingContent.subviews.forEach { $0.removeFromSuperview() }
        func place(_ pane: UKPathPane, in host: UIView) {
            pane.removeFromSuperview()
            host.addSubview(pane)
            pane.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                pane.leadingAnchor.constraint(equalTo: host.leadingAnchor), pane.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                pane.topAnchor.constraint(equalTo: host.topAnchor), pane.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            ])
        }
        if mode == .sideBySide {
            columns.translatesAutoresizingMaskIntoConstraints = false
            panesHolder.addSubview(columns)
            NSLayoutConstraint.activate([
                columns.leadingAnchor.constraint(equalTo: panesHolder.leadingAnchor), columns.trailingAnchor.constraint(equalTo: panesHolder.trailingAnchor),
                columns.topAnchor.constraint(equalTo: panesHolder.topAnchor), columns.bottomAnchor.constraint(equalTo: panesHolder.bottomAnchor),
            ])
            place(imagePane, in: columns.leadingContent)
            place(textPane, in: columns.trailingContent)
        } else {
            let display = mode.displays[0]
            let single = pane(display)
            single.translatesAutoresizingMaskIntoConstraints = false
            single.removeFromSuperview()
            panesHolder.addSubview(single)
            NSLayoutConstraint.activate([
                single.leadingAnchor.constraint(equalTo: panesHolder.leadingAnchor), single.trailingAnchor.constraint(equalTo: panesHolder.trailingAnchor),
                single.topAnchor.constraint(equalTo: panesHolder.topAnchor), single.bottomAnchor.constraint(equalTo: panesHolder.bottomAnchor),
            ])
        }
        reconcileChrome()
    }

    // MARK: Loading

    private func loadPath(_ display: PathDisplayMode, background: Bool = false) async {
        let instrument = instrument, difficulty = difficulty, song = song, session = context.session
        let requestedKey = key(for: display)
        guard shownMode.displays.contains(display) else {
            shown[display] = nil
            spinnerHidden.remove(display)
            pane(display).setContent(nil, fade: 0)
            pane(display).setSpinner(visible: true, fade: 0)
            if display == .image { resetZoom() }
            reconcileChrome()
            return
        }
        let timing = SongPathsSheet.switchTiming(
            for: display, systemReduceMotion: UIAccessibility.isReduceMotionEnabled, appReduceMotion: UKAccessibility.appReduceMotion
        )
        let hasLoadedContent: Bool = {
            guard let current = shown[display] else { return false }
            if case .failed = current { return false }
            return true
        }()
        if background, hasLoadedContent {
            do {
                let content = try await SongPathsLoadState.fetch(
                    display, instrument: instrument, difficulty: difficulty, song: song, session: session
                )
                guard !Task.isCancelled, key(for: display) == requestedKey else { return }
                if case .failed = content { return }
                apply(.showContent(content), display: display, instrument: instrument, difficulty: difficulty,
                      timing: timing, requestedKey: requestedKey)
            } catch {
                // Cancelled or background failure: retain existing loaded path content.
            }
            return
        }
        do {
            try await PathSwitchTransition.run(
                timing: timing, contentShown: shown[display] != nil, clock: ContinuousClock(),
                load: { try await SongPathsLoadState.fetch(display, instrument: instrument, difficulty: difficulty, song: song, session: session) },
                apply: { step in apply(step, display: display, instrument: instrument, difficulty: difficulty, timing: timing, requestedKey: requestedKey) }
            )
        } catch {
            // Cancelled by a newer selection, which now owns the pane.
        }
    }

    private func announces(_ display: PathDisplayMode) -> Bool {
        SongPathsSheet.announcesSwitch(of: display, in: shownMode, afterSwitch: announcesSwitches)
    }

    private func apply(
        _ step: PathSwitchTransition.Step<SongPathsLoadState>, display: PathDisplayMode, instrument: Instrument,
        difficulty: PathDifficulty, timing: PathSwitchTransition.Timing, requestedKey: String
    ) {
        let fade = timing.fadeSeconds
        let pane = pane(display)
        switch step {
        case .hideContent:
            shown[display] = nil
            pane.setContent(nil, fade: fade)
            reconcileChrome()
        case .showSpinner:
            if display == .image { resetZoom() }
            spinnerHidden.remove(display)
            pane.setSpinner(visible: true, fade: fade)
            if announces(display) {
                UIAccessibility.post(notification: .announcement, argument: SongPathsSheet.loadingAnnouncement(
                    instrument: instrument, difficulty: difficulty, display: display
                ))
            }
        case .hideSpinner:
            spinnerHidden.insert(display)
            pane.setSpinner(visible: false, fade: fade)
        case let .showContent(content):
            guard key(for: display) == requestedKey else { return }
            shown[display] = content
            pane.setContent(
                makeContent(content, display: display),
                isState: {
                    if case .failed = content { return true }
                    return false
                }(),
                fade: fade
            )
            reconcileChrome()
            if announces(display), let spoken = content.loadedAnnouncement(instrument: instrument, difficulty: difficulty) {
                UIAccessibility.post(notification: .announcement, argument: spoken)
            }
            presentWarningIfDue()
        }
    }

    // MARK: Content

    private func makeContent(_ state: SongPathsLoadState, display: PathDisplayMode) -> UIView {
        switch state {
        case let .failed(issue):
            let status = UKServiceStatusView(issue, title: "Path unavailable", retry: { [weak self] in
                self?.retryRevision += 1
                self?.refresh()
            }, navigator: context.navigator)
            status.accessibilityIdentifier = "fst.paths.error"
            return status
        case let .image(payload):
            let scroll = UKPathImageScrollView(image: payload.image, label: "\(instrument.label) \(difficulty.label) CHOpt path")
            scroll.zoom = zoom
            scroll.onPinch = { [weak self] value, ended in self?.setZoom(value, commit: ended) }
            installPullDown(scroll)
            return scroll
        case let .text(payload):
            let scroll = UKControlScrollView()
            scroll.ukScrollsOnlyWhenOverflowing()
            let stack = UIStackView()
            stack.axis = .vertical
            stack.spacing = 8
            // Names the chart and difficulty shown; the scroll view runs under the header
            // (its inset keeps the first card clear), like the SwiftUI ScrollView.
            scroll.accessibilityIdentifier = "fst.paths.text.\(instrument.rawValue).\(difficulty.rawValue)"
            stack.translatesAutoresizingMaskIntoConstraints = false
            scroll.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
                stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 12),
                stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -12),
                stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            ])
            if payload.rows.isEmpty {
                let empty = UKLabel("Path data not available for this chart.", alignment: .center)
                stack.addArrangedSubview(empty)
            }
            for row in payload.rows {
                stack.addArrangedSubview(UKPathActivationCardView(row: row))
            }
            installPullDown(scroll)
            return scroll
        }
    }

    private func installPullDown(_ scroll: UIScrollView) {
        guard coverage == .fullScreen else { return }
        pullDowns.append(UKPullDownToDismiss(scrollView: scroll) { [weak self] in self?.dismiss(animated: true) })
        scroll.ukScrollsOnlyWhenOverflowing(keepsPullGesture: true)
    }

    // MARK: Zoom

    private var showsZoom: Bool {
        guard shownMode.displays.contains(.image) else { return false }
        if case .image? = shown[.image] { return true }
        return false
    }

    private func setZoom(_ proposed: CGFloat, commit: Bool = true) {
        zoom = min(3, max(1, proposed))
        if let scroll = imagePane.content.flatMap(Self.imageScroll(in:)) { scroll.zoom = zoom }
        if commit { updateZoomItems() }
    }

    private func resetZoom() {
        zoom = 1
        if let scroll = imagePane.content.flatMap(Self.imageScroll(in:)) { scroll.zoom = 1 }
        updateZoomItems()
    }

    private static func imageScroll(in view: UIView) -> UKPathImageScrollView? {
        if let scroll = view as? UKPathImageScrollView { return scroll }
        return view.subviews.lazy.compactMap { imageScroll(in: $0) }.first
    }

    private func reconcileChrome() {
        updateZoomItems()
        setContentScrollView(ukModalScrollView, for: .top)
    }

    private func updateZoomItems() {
        guard showsZoom else {
            navigationItem.leftBarButtonItems = nil
            return
        }
        let percent = Int(zoom * 100)
        let out = UIBarButtonItem(title: "Zoom Out", image: UIImage(systemName: "minus.magnifyingglass"), primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            self.setZoom(self.zoom / 1.5)
        })
        out.isEnabled = zoom > 1
        out.accessibilityIdentifier = "fst.paths.zoom-out"
        out.accessibilityLabel = "Zoom Out"
        zoomLabel.text = "\(percent)%"
        zoomLabel.accessibilityLabel = "Zoom \(percent) percent"
        zoomLabel.sizeToFit()
        let label = UIBarButtonItem(customView: zoomLabel)
        let zoomIn = UIBarButtonItem(title: "Zoom In", image: UIImage(systemName: "plus.magnifyingglass"), primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            self.setZoom(self.zoom * 1.5)
        })
        zoomIn.isEnabled = zoom < 3
        zoomIn.accessibilityIdentifier = "fst.paths.zoom-in"
        zoomIn.accessibilityLabel = "Zoom In"
        navigationItem.leftBarButtonItems = [out, label, zoomIn]
    }

    // MARK: Karaoke notice

    private func presentWarningIfDue() {
        let dismissed = UKSettings.bool("fst.settings.pathUnavailableWarningDismissed", default: false)
        guard SongPathsSheet.presentsUnavailableWarning(
            warnAboutKaraoke: warnAboutKaraoke, dismissed: dismissed, alreadyConsidered: warningConsidered,
            resolved: Set(shown.keys), onScreen: shownMode.displays
        ) else { return }
        warningConsidered = true
        let alert = UIAlertController(
            title: "Some Instruments Unavailable", message: "Karaoke is not available for path visualization yet.", preferredStyle: .alert
        )
        alert.overrideUserInterfaceStyle = .dark
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        let never = UIAlertAction(title: "Don't show again", style: .default) { _ in
            UserDefaults.standard.set(true, forKey: "fst.settings.pathUnavailableWarningDismissed")
        }
        never.accessibilityIdentifier = "fst.paths.warning.dismiss"
        alert.addAction(never)
        present(alert, animated: true)
    }

    // MARK: Selector row

    private func rebuildSelector() {
        selectorStack?.removeFromSuperview()
        let host = UKSongPathsSelectorRow.make(
            instrument: instrument, difficulty: difficulty, mode: shownMode,
            instruments: instruments, songUsesKeyboardIcon: song.usesKeyboardIcon,
            traits: traitCollection, layout: { [weak self] in self?.layout ?? .standardPhone }
        ) { [weak self] choice in
            guard let self else { return }
            switch choice {
            case let .instrument(value): self.instrument = value
            case let .difficulty(value): self.difficulty = value
            case let .mode(value): self.viewMode = value
            }
            self.announcesSwitches = true
            self.rebuildSelector()
            self.refresh()
        }
        selectorHolder.ukPin(host)
        selectorStack = host
    }
}

// MARK: - Paths selector controls

/// The Paths viewer's native menu row, also used as a read-only Song Info guide example.
@MainActor
enum UKSongPathsSelectorRow {
    enum Choice {
        case instrument(Instrument), difficulty(PathDifficulty), mode(PathViewMode)
    }

    /// - Parameters:
    ///   - instrument: Current path instrument.
    ///   - difficulty: Current path difficulty.
    ///   - mode: Display mode currently rendered.
    ///   - instruments: Available chart instruments, in order.
    ///   - songUsesKeyboardIcon: Whether the Lead icon is the keys variant.
    ///   - traits: The row's current text-size traits.
    ///   - layout: The window layout, including live hinge positions.
    ///   - includeView: Optional guide override for the production View menu.
    ///   - allowedModes: Optional guide-specific View-menu modes, in display order.
    ///   - identifierPrefix: Identifier family; guides use a slide-scoped prefix.
    ///   - onChange: A selection handler, or nil for an inert illustration with no menus.
    /// - Returns: The horizontal, stacked or hinge-aligned row for the current layout.
    static func make(
        instrument: Instrument, difficulty: PathDifficulty, mode: PathViewMode,
        instruments: [Instrument], songUsesKeyboardIcon: Bool, traits: UITraitCollection,
        layout layoutProvider: @escaping () -> DeviceLayout,
        includeView: Bool? = nil, allowedModes: [PathViewMode]? = nil,
        identifierPrefix: String = "fst.paths",
        onChange: ((Choice) -> Void)? = nil
    ) -> UIView {
        let layout = layoutProvider()
        let accessibilitySize = UKFont.isAccessibilitySize(traits)
        let showsNames = SongPathsPolicy.selectorsShowNames(layout, stacked: accessibilitySize)
        let hugsIcon = !showsNames && !accessibilitySize
        let keyboardIcon: (Instrument) -> Bool = { songUsesKeyboardIcon && ($0 == .lead || $0 == .proLead) }

        let instrumentMenu = menuButton(
            title: "Instrument", value: instrument.label, identifier: "\(identifierPrefix).instrument",
            current: {
                let row = UIStackView()
                row.spacing = 6
                row.alignment = .center
                let side = showsNames ? InstrumentIcon.menuIconSide
                    : UKFont.scaled(InstrumentIcon.menuIconSide, relativeTo: .body, traits: traits)
                row.addArrangedSubview(UKInstrumentIconView(instrument, keyboard: keyboardIcon(instrument), size: side, hidesFromAccessibility: true))
                if showsNames { row.addArrangedSubview(UKLabel(instrument.label, lines: 2)) }
                return row
            }(),
            options: onChange.map { select in
                instruments.map { choice in
                    UIAction(
                        title: choice.label,
                        image: UKInstrumentIconView.image(for: choice, keyboard: keyboardIcon(choice))?
                            .preparingThumbnail(of: CGSize(width: 22, height: 22))?.withRenderingMode(.alwaysOriginal),
                        state: choice == instrument ? .on : .off
                    ) { _ in select(.instrument(choice)) }
                }
            },
            fills: !hugsIcon
        )
        let difficultyMenu = menuButton(
            title: "Difficulty", value: difficulty.label, identifier: "\(identifierPrefix).difficulty",
            current: UKLabel(difficulty.label, lines: 1),
            options: onChange.map { select in
                PathDifficulty.allCases.map { choice in
                    UIAction(title: choice.label, state: choice == difficulty ? .on : .off) { _ in select(.difficulty(choice)) }
                }
            },
            fills: true
        )
        var menus = [instrumentMenu, difficultyMenu]
        let showsView = includeView ?? SongPathsPolicy.showsViewMenu(layout)
        if showsView {
            let configuration = UIImage.SymbolConfiguration(
                font: UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits),
                scale: showsNames ? .medium : .large
            )
            let image = UIImageView(image: UIImage(systemName: mode.systemImage))
            if !showsNames, accessibilitySize,
               let symbol = UIImage(systemName: mode.systemImage, withConfiguration: configuration) {
                // The icon-only capsule needs the symbol's full height, not its text alignment rect.
                let insets = symbol.alignmentRectInsets
                image.image = symbol.withAlignmentRectInsets(
                    UIEdgeInsets(top: 0, left: insets.left, bottom: 0, right: insets.right)
                )
                image.contentMode = .center
                image.heightAnchor.constraint(greaterThanOrEqualToConstant: symbol.size.height).isActive = true
            } else {
                image.preferredSymbolConfiguration = configuration
            }
            image.tintColor = BrandUIColors.textPrimary
            let current: UIView
            if showsNames {
                let row = UIStackView(arrangedSubviews: [image, UKLabel(mode.label, lines: 1)])
                row.spacing = 6
                row.alignment = .center
                current = row
            } else {
                current = image
            }
            menus.append(menuButton(
                title: "View", value: mode.label, identifier: "\(identifierPrefix).display", current: current,
                options: onChange.map { select in
                    (allowedModes ?? SongPathsPolicy.modes(for: layout)).map { choice in
                        UIAction(title: choice.label, image: UIImage(systemName: choice.systemImage),
                                 state: choice == mode ? .on : .off) { _ in select(.mode(choice)) }
                    }
                },
                fills: !hugsIcon
            ))
        }
        let host: UIView
        if showsView || accessibilitySize {
            let stack = UIStackView(arrangedSubviews: menus)
            stack.axis = accessibilitySize ? .vertical : .horizontal
            if showsNames && !accessibilitySize { stack.distribution = .fillEqually }
            stack.spacing = 8
            host = stack
        } else {
            let row = UKHingeColumnsView()
            row.spacing = 8
            row.layoutProvider = layoutProvider
            row.leadingContent.addSubview(menus[0])
            row.trailingContent.addSubview(menus[1])
            for menu in menus {
                menu.translatesAutoresizingMaskIntoConstraints = true
                menu.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            }
            row.heightAnchor.constraint(equalToConstant: 44).isActive = true
            host = row
        }
        host.isUserInteractionEnabled = onChange != nil
        host.accessibilityElementsHidden = onChange == nil
        return host
    }

    private static func menuButton(
        title: String, value: String, identifier: String, current: UIView, options: [UIAction]?, fills: Bool
    ) -> UIButton {
        let button = UIButton(type: .custom)
        if let options {
            button.menu = UIMenu(options: [.singleSelection], children: options)
            button.showsMenuAsPrimaryAction = true
            button.preferredMenuElementOrder = .fixed
        }
        let card = UKCardView(cornerRadius: 22, capsule: true)
        card.isUserInteractionEnabled = false
        card.translatesAutoresizingMaskIntoConstraints = false
        let chevron = UIImageView(image: UIImage(systemName: "chevron.up.chevron.down"))
        chevron.preferredSymbolConfiguration = UIImage.SymbolConfiguration(font: UKFont.font(.footnote, weight: .semibold))
        chevron.tintColor = BrandUIColors.textPrimary
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        chevron.isAccessibilityElement = false
        current.isAccessibilityElement = false
        let row = UIStackView(arrangedSubviews: [current, chevron])
        row.spacing = 6
        row.alignment = .center
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        card.contentView.addSubview(row)
        button.addSubview(card)
        button.translatesAutoresizingMaskIntoConstraints = false
        let label = card.contentView
        var constraints = [
            card.leadingAnchor.constraint(equalTo: button.leadingAnchor), card.trailingAnchor.constraint(equalTo: button.trailingAnchor),
            card.topAnchor.constraint(equalTo: button.topAnchor), card.bottomAnchor.constraint(equalTo: button.bottomAnchor),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44), button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
            row.leadingAnchor.constraint(greaterThanOrEqualTo: label.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(lessThanOrEqualTo: label.trailingAnchor, constant: -12),
            row.topAnchor.constraint(greaterThanOrEqualTo: label.topAnchor),
            row.bottomAnchor.constraint(lessThanOrEqualTo: label.bottomAnchor),
            row.centerXAnchor.constraint(equalTo: label.centerXAnchor), row.centerYAnchor.constraint(equalTo: label.centerYAnchor),
        ]
        if !fills {
            let hugsContent = button.widthAnchor.constraint(equalTo: row.widthAnchor, constant: 24)
            hugsContent.priority = .defaultHigh
            constraints.append(hugsContent)
            current.setContentCompressionResistancePriority(.required, for: .horizontal)
            chevron.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        NSLayoutConstraint.activate(constraints)
        button.accessibilityLabel = title
        button.accessibilityValue = value
        button.accessibilityIdentifier = identifier
        return button
    }
}

#endif
