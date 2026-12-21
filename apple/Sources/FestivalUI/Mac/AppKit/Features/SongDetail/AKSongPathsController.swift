#if os(macOS)
import AppKit
import FestivalCore
import QuartzCore

// MARK: - Paths

/// A native Mac Paths sheet: independent image/text requests, native selectors and zoom.
@MainActor
final class AKSongPathsController: AKPageController {
    private let song: Song
    private let instruments: [Instrument]
    private let defaultDisplay: PathDisplayMode
    private let warnAboutKaraoke: Bool
    private let reduceMotion: @MainActor () -> Bool
    private var instrument: Instrument
    private var difficulty = PathDifficulty.expert
    private var mode: PathViewMode
    private var states: [PathDisplayMode: SongPathsLoadState] = [:]
    private var tasks: [PathDisplayMode: Task<Void, Never>] = [:]
    private var keys: [PathDisplayMode: String] = [:]
    private var retries: [PathDisplayMode: Int] = [:]
    private var warningConsidered = false
    private var afterSwitch = false
    private var zoom: CGFloat = 1
    private let panes = NSStackView()
    private let header = NSStackView()
    private let selectors = NSStackView()
    private let controls = NSStackView()
    private let zoomLabel = NSTextField(labelWithString: "100%")
    private let instrumentMenu = NSPopUpButton()
    private let difficultyMenu = NSPopUpButton()
    private let modeMenu = NSPopUpButton()
    private let columnsButton = NSButton(title: "Columns", target: nil, action: nil)
    private var paneViews: [PathDisplayMode: NSView] = [:]
    private var paneHeights: [PathDisplayMode: NSLayoutConstraint] = [:]
    private var splitWidth: NSLayoutConstraint?
    private var imageScroll: AKSongPathImageScroll?
    private var narrowHeader = false
    private var stackedSelectors = false

    override var preferredContentSize: NSSize {
        get { super.preferredContentSize }
        set { super.preferredContentSize = NSSize(width: max(560, newValue.width), height: max(480, newValue.height)) }
    }

    /// - Parameters:
    ///   - song: Catalogue song opened from Song Detail.
    ///   - context: The owning shared feature context.
    ///   - instruments: Path-capable visible instruments.
    ///   - first: The opening instrument.
    ///   - defaultDisplay: Settings' saved image/text preference.
    ///   - warnAboutKaraoke: Whether visible Karaoke has no CHOpt path.
    ///   - reduceMotion: The system or explicit app motion preference.
    init(song: Song, context: AKContext, instruments: [Instrument], first: Instrument,
         defaultDisplay: PathDisplayMode, warnAboutKaraoke: Bool, reduceMotion: @escaping @MainActor () -> Bool = { AKLayout.reduceMotion }) {
        self.song = song
        self.instruments = instruments
        self.defaultDisplay = defaultDisplay
        self.warnAboutKaraoke = warnAboutKaraoke
        self.reduceMotion = reduceMotion
        instrument = first
        mode = PathViewMode(defaultDisplay)
        super.init(context: context)
        identifier = NSUserInterfaceItemIdentifier("fst.paths")
        preferredContentSize = NSSize(width: 560, height: 480)
    }

    isolated deinit { tasks.values.forEach { $0.cancel() } }

    override var title: String? { get { "Paths" } set {} }

    override func loadView() {
        view = NSView()
        panes.orientation = .horizontal
        panes.alignment = .top
        panes.spacing = 16
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 12
        selectors.orientation = .horizontal
        selectors.spacing = 10
        controls.orientation = .horizontal
        controls.spacing = 8
        for stack in [panes, header, selectors, controls] {
            stack.translatesAutoresizingMaskIntoConstraints = false
        }
        view.addSubview(header)
        view.addSubview(controls)
        view.addSubview(panes)
        let close = AKSongViews.button("Close", id: "fst.paths.close") { [weak self] in self?.context.navigator?.dismissSheet() }
        let zoomOut = AKSongViews.button("Zoom Out", id: "fst.paths.zoom-out") { [weak self] in self?.setZoom((self?.zoom ?? 1) / 1.5) }
        let zoomIn = AKSongViews.button("Zoom In", id: "fst.paths.zoom-in") { [weak self] in self?.setZoom((self?.zoom ?? 1) * 1.5) }
        zoomLabel.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        AKLayout.label(zoomLabel, "fst.paths.zoom", "Zoom 100 percent", role: .staticText)
        controls.addArrangedSubview(zoomOut)
        controls.addArrangedSubview(zoomLabel)
        controls.addArrangedSubview(zoomIn)
        columnsButton.target = self
        columnsButton.action = #selector(showColumns)
        AKLayout.label(columnsButton, "fst.paths.columns", "Columns", role: .button)
        controls.addArrangedSubview(columnsButton)
        header.addArrangedSubview(close)
        header.addArrangedSubview(selectors)
        instrumentMenu.addItems(withTitles: instruments.map(\.label))
        instrumentMenu.selectItem(at: instruments.firstIndex(of: instrument) ?? 0)
        instrumentMenu.target = self
        instrumentMenu.action = #selector(instrumentChanged)
        AKLayout.label(instrumentMenu, "fst.paths.instrument", "Instrument", role: .popUpButton)
        difficultyMenu.addItems(withTitles: PathDifficulty.allCases.map(\.label))
        difficultyMenu.selectItem(at: PathDifficulty.allCases.firstIndex(of: .expert) ?? 0)
        difficultyMenu.target = self
        difficultyMenu.action = #selector(difficultyChanged)
        AKLayout.label(difficultyMenu, "fst.paths.difficulty", "Difficulty", role: .popUpButton)
        modeMenu.addItems(withTitles: PathViewMode.allCases.map(\.label))
        modeMenu.selectItem(at: PathViewMode.allCases.firstIndex(of: mode) ?? 0)
        modeMenu.target = self
        modeMenu.action = #selector(modeChanged)
        AKLayout.label(modeMenu, "fst.paths.view", "View", role: .popUpButton)
        for menu in [instrumentMenu, difficultyMenu, modeMenu] {
            menu.heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
            selectors.addArrangedSubview(menu)
        }
        view.setAccessibilityChildren([close, instrumentMenu, difficultyMenu, modeMenu, zoomOut, zoomLabel, zoomIn, columnsButton, panes])
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            header.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            header.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -16),
            controls.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            controls.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 8),
            controls.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -16),
            panes.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            panes.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            panes.topAnchor.constraint(equalTo: controls.bottomAnchor, constant: 12),
            panes.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -16),
        ])
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        rebuildPanes()
        refresh()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let available = view.bounds.width - 32
        let menus = [instrumentMenu, difficultyMenu, modeMenu]
        let menuWidth = menus.reduce(0) { $0 + $1.fittingSize.width } + selectors.spacing * CGFloat(menus.count - 1)
        let closeWidth = header.arrangedSubviews.first?.fittingSize.width ?? 0
        let narrow = closeWidth + header.spacing + menuWidth > available
        if narrow != narrowHeader {
            narrowHeader = narrow
            header.orientation = narrow ? .vertical : .horizontal
            header.alignment = narrow ? .leading : .centerY
        }
        let stacked = menuWidth > available
        if stacked != stackedSelectors {
            stackedSelectors = stacked
            selectors.orientation = stacked ? .vertical : .horizontal
            selectors.alignment = stacked ? .leading : .centerY
        }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        refresh()
        presentWarning()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        for (display, task) in tasks {
            task.cancel()
            if states[display] == nil { keys[display] = nil }
        }
        tasks.removeAll()
    }

    override func publicationDidChange() { afterSwitch = true; refresh() }

    @objc private func instrumentChanged() {
        guard instruments.indices.contains(instrumentMenu.indexOfSelectedItem) else { return }
        let selected = instruments[instrumentMenu.indexOfSelectedItem]
        guard selected != instrument else { return }
        instrument = selected
        afterSwitch = true
        refresh()
    }

    @objc private func difficultyChanged() {
        guard PathDifficulty.allCases.indices.contains(difficultyMenu.indexOfSelectedItem) else { return }
        let selected = PathDifficulty.allCases[difficultyMenu.indexOfSelectedItem]
        guard selected != difficulty else { return }
        difficulty = selected
        afterSwitch = true
        refresh()
    }

    @objc private func modeChanged() {
        guard PathViewMode.allCases.indices.contains(modeMenu.indexOfSelectedItem) else { return }
        let selected = PathViewMode.allCases[modeMenu.indexOfSelectedItem]
        guard selected != mode else { return }
        mode = selected
        afterSwitch = true
        rebuildPanes()
        refresh()
    }

    private func key(_ display: PathDisplayMode) -> String {
        "\(instrument.rawValue)|\(difficulty.rawValue)|\(display.rawValue)|\(context.session.publicationRevision)|\(retries[display, default: 0])"
    }

    private func refresh() {
        instrumentMenu.setAccessibilityLabel("Instrument: \(instrument.label)")
        difficultyMenu.setAccessibilityLabel("Difficulty: \(difficulty.label)")
        modeMenu.setAccessibilityLabel("View: \(mode.label)")
        for display in PathDisplayMode.allCases {
            let key = key(display)
            guard mode.displays.contains(display) else {
                if states[display] == nil {
                    keys[display] = nil
                    tasks[display]?.cancel()
                }
                continue
            }
            guard keys[display] != key else { continue }
            keys[display] = key
            tasks[display]?.cancel()
            states[display] = nil
            if display == .image { setZoom(1) }
            showLoading(display)
            if SongPathsSheet.announcesSwitch(of: display, in: mode, afterSwitch: afterSwitch) {
                NSAccessibility.post(element: view, notification: .announcementRequested, userInfo: [
                    .announcement: SongPathsSheet.loadingAnnouncement(instrument: instrument, difficulty: difficulty, display: display),
                ])
            }
            tasks[display] = Task { [weak self] in await self?.load(display, key: key) }
        }
        updateZoom()
    }

    private func load(_ display: PathDisplayMode, key: String) async {
        let instrument = instrument, difficulty = difficulty
        let timing = SongPathsSheet.switchTiming(for: display, systemReduceMotion: reduceMotion(), appReduceMotion: false)
        do {
            try await PathSwitchTransition.run(timing: timing, contentShown: false, clock: ContinuousClock(), load: { [self] in
                try await SongPathsLoadState.fetch(display, instrument: instrument, difficulty: difficulty, song: song, session: context.session)
            }, apply: { [self] step in
                guard !Task.isCancelled, self.key(display) == key else { return }
                switch step {
                case .hideContent: break
                case .showSpinner:
                    if afterSwitch, let spinner = pane(display)?.subviews.first {
                        fade(spinner, from: 0, to: 1, duration: timing.fadeSeconds)
                    }
                case .hideSpinner:
                    if let spinner = pane(display)?.subviews.first {
                        fade(spinner, from: 1, to: 0, duration: timing.fadeSeconds)
                    }
                case let .showContent(state):
                    states[display] = state
                    render(state, display: display)
                    if let content = pane(display)?.subviews.last {
                        fade(content, from: 0, to: 1, duration: timing.fadeSeconds)
                    }
                    if SongPathsSheet.announcesSwitch(of: display, in: mode, afterSwitch: afterSwitch),
                       let spoken = state.loadedAnnouncement(instrument: instrument, difficulty: difficulty) {
                        NSAccessibility.post(element: view, notification: .announcementRequested, userInfo: [.announcement: spoken])
                    }
                    presentWarning()
                }
            })
        } catch {
            guard !Task.isCancelled else { return }
        }
    }

    private func fade(_ view: NSView, from: CGFloat, to: CGFloat, duration: Double) {
        view.wantsLayer = true
        view.layer?.removeAnimation(forKey: "fst.paths.fade")
        view.alphaValue = to
        guard duration > 0, let layer = view.layer else { return }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1)
        layer.add(animation, forKey: "fst.paths.fade")
    }

    private func showLoading(_ display: PathDisplayMode) {
        guard let pane = pane(display) else { return }
        pane.subviews.forEach { $0.removeFromSuperview() }
        let loading = AKStateView(.loading("Loading \(display.label.lowercased()) path"))
        AKLayout.pin(loading, in: pane)
        if afterSwitch && !reduceMotion() { loading.wantsLayer = true; loading.alphaValue = 0 }
    }

    private func pane(_ display: PathDisplayMode) -> NSView? { paneViews[display] }

    private func rebuildPanes() {
        panes.arrangedSubviews.forEach { panes.removeArrangedSubview($0); $0.removeFromSuperview() }
        paneHeights.values.forEach { $0.isActive = false }
        splitWidth?.isActive = false
        splitWidth = nil
        panes.distribution = .fillEqually
        for display in mode.displays {
            let pane = paneViews[display] ?? NSView()
            if paneViews[display] == nil {
                pane.translatesAutoresizingMaskIntoConstraints = false
                pane.widthAnchor.constraint(greaterThanOrEqualToConstant: 200).isActive = true
                paneHeights[display] = pane.heightAnchor.constraint(equalTo: panes.heightAnchor)
                paneViews[display] = pane
            }
            panes.addArrangedSubview(pane)
            paneHeights[display]?.isActive = true
            if mode == .sideBySide, let first = panes.arrangedSubviews.first, first !== pane {
                splitWidth = pane.widthAnchor.constraint(equalTo: first.widthAnchor)
                splitWidth?.isActive = true
            }
        }
        for display in PathDisplayMode.allCases where !mode.displays.contains(display) {
            if states[display] == nil {
                keys[display] = nil
                tasks[display]?.cancel()
                paneViews[display]?.subviews.forEach { $0.removeFromSuperview() }
            }
        }
        if !mode.displays.contains(.image), states[.image] == nil { imageScroll = nil; setZoom(1) }
    }

    private func render(_ state: SongPathsLoadState, display: PathDisplayMode) {
        guard let pane = pane(display) else { return }
        pane.subviews.forEach { $0.removeFromSuperview() }
        switch state {
        case let .failed(issue):
            let status = AKStateView(.failed(issue, "Path unavailable")) { [weak self] in
                guard let self else { return }
                self.retries[display, default: 0] += 1
                self.afterSwitch = true
                self.refresh()
            }
            status.setAccessibilityIdentifier("fst.paths.error")
            AKLayout.pin(status, in: pane)
        case let .image(payload):
            let scroll = AKSongPathImageScroll(image: payload.image, label: "\(instrument.label) \(difficulty.label) CHOpt path")
            scroll.zoom = zoom
            scroll.onZoom = { [weak self] in self?.setZoom($0) }
            imageScroll = scroll
            AKLayout.pin(scroll, in: pane)
        case let .text(payload):
            let scroll = AKSongScroll("fst.paths.text.\(instrument.rawValue).\(difficulty.rawValue)")
            for row in payload.rows {
                let values = columnOrder.map { column in AKSongViews.label("\(column.label): \(columnValue(column, row))") }
                let card = AKSongViews.card([AKSongViews.label("Activation \(row.number)")] + values)
                card.setAccessibilityElement(true)
                card.setAccessibilityRole(.group)
                card.setAccessibilityIdentifier("fst.paths.activation.\(row.number)")
                card.setAccessibilityLabel("Activation \(row.number)")
                card.setAccessibilityValue(SongPathsActivation.spokenValue(row))
                scroll.document.add(card)
            }
            if payload.rows.isEmpty { scroll.document.add(AKSongViews.label("Path data not available for this chart.")) }
            AKLayout.pin(scroll, in: pane)
        }
        updateZoom()
    }

    private var columnOrder: [PathColumnKey] {
        SettingsOrder.decode(context.model.preferences.string(forKey: "fst.settings.pathColumnOrder") ?? SettingsOrder.encode(PathColumnKey.allCases))
    }

    private func columnValue(_ column: PathColumnKey, _ row: PathActivationRow) -> String {
        switch column {
        case .note: row.frets.isEmpty ? "No anchor note" : row.frets.joined(separator: ", ")
        case .beat: row.beat.formatted(.number.precision(.fractionLength(2)))
        case .time: SongPathsActivation.time(row.seconds)
        case .od: row.odPercent.map { "\(Int($0.rounded()))%" } ?? "—"
        case .score: row.scoreBeforeActivation?.formatted() ?? "—"
        }
    }

    @objc private func showColumns() {
        let menu = NSMenu(title: "Columns")
        let order = columnOrder
        for (index, column) in order.enumerated() {
            let item = NSMenuItem(title: column.label, action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: column.label)
            let earlier = NSMenuItem(title: "Move Earlier", action: #selector(moveColumn(_:)), keyEquivalent: "")
            earlier.target = self
            earlier.identifier = .init("\(column.rawValue):earlier")
            earlier.isEnabled = index > 0
            submenu.addItem(earlier)
            let later = NSMenuItem(title: "Move Later", action: #selector(moveColumn(_:)), keyEquivalent: "")
            later.target = self
            later.identifier = .init("\(column.rawValue):later")
            later.isEnabled = index < order.count - 1
            submenu.addItem(later)
            item.submenu = submenu
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: columnsButton.bounds.height), in: columnsButton)
    }

    @objc private func moveColumn(_ sender: NSMenuItem) {
        guard let parts = sender.identifier?.rawValue.split(separator: ":"), parts.count == 2,
              let column = PathColumnKey(rawValue: String(parts[0])),
              let from = columnOrder.firstIndex(of: column) else { return }
        let to = from + (parts[1] == "earlier" ? -1 : 1)
        let order = SettingsReorder.moved(columnOrder, from: from, to: to)
        context.model.preferences.set(SettingsOrder.encode(order), forKey: "fst.settings.pathColumnOrder")
        if let state = states[.text] { render(state, display: .text) }
    }

    private func setZoom(_ value: CGFloat) {
        zoom = min(3, max(1, value))
        if imageScroll?.zoom != zoom { imageScroll?.zoom = zoom }
        updateZoom()
    }

    private func updateZoom() {
        let shown = mode.displays.contains(.image) && {
            if case .image? = states[.image] { return true }
            return false
        }()
        for (index, child) in controls.arrangedSubviews.enumerated() where index < 3 { child.isHidden = !shown }
        columnsButton.isHidden = !mode.displays.contains(.text)
        if let out = controls.arrangedSubviews.first as? NSButton { out.isEnabled = zoom > 1 }
        if let into = controls.arrangedSubviews.dropFirst(2).first as? NSButton { into.isEnabled = zoom < 3 }
        zoomLabel.stringValue = "\(Int(zoom * 100))%"
        zoomLabel.setAccessibilityLabel("Zoom \(Int(zoom * 100)) percent")
    }

    private func presentWarning() {
        let dismissed = context.model.preferences.bool(forKey: "fst.settings.pathUnavailableWarningDismissed")
        guard SongPathsSheet.presentsUnavailableWarning(warnAboutKaraoke: warnAboutKaraoke, dismissed: dismissed,
              alreadyConsidered: warningConsidered, resolved: Set(states.keys), onScreen: mode.displays) else { return }
        guard let window = view.window else { return }
        warningConsidered = true
        let alert = NSAlert()
        alert.messageText = "Some Instruments Unavailable"
        alert.informativeText = "Karaoke is not available for path visualization yet."
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Don't show again")
        alert.buttons.last?.setAccessibilityIdentifier("fst.paths.warning.dismiss")
        alert.beginSheetModal(for: window) { [preferences = self.context.model.preferences] response in
            if response == .alertSecondButtonReturn {
                preferences.set(true, forKey: "fst.settings.pathUnavailableWarningDismissed")
            }
        }
    }
}

/// A bounded decoded image fits the viewport at 100% without enlarging narrow images; zoom pans natively.
@MainActor
private final class AKSongPathImageScroll: NSScrollView {
    private let picture: AKSongPathImage
    var onZoom: ((CGFloat) -> Void)?
    var zoom: CGFloat = 1 { didSet { picture.zoom = zoom; resize() } }

    /// - Parameters:
    ///   - image: The bounded decoded image.
    ///   - label: The chart and difficulty name.
    init(image: CGImage, label: String) {
        picture = AKSongPathImage(image: image, label: label)
        super.init(frame: .zero)
        hasVerticalScroller = true
        hasHorizontalScroller = true
        autohidesScrollers = true
        drawsBackground = false
        documentView = picture
        setAccessibilityIdentifier("fst.paths.image-viewport")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func layout() { super.layout(); resize() }

    override func magnify(with event: NSEvent) {
        zoom = min(3, max(1, zoom * (1 + event.magnification)))
        onZoom?(zoom)
    }

    private func resize() {
        let base = min(max(1, contentSize.width), CGFloat(picture.image.width))
        let width = base * zoom
        let height = width * CGFloat(picture.image.height) / CGFloat(picture.image.width)
        picture.frame = NSRect(x: 0, y: 0, width: max(contentSize.width, width), height: max(contentSize.height, height))
    }
}

/// Native image drawing; it never decodes on the main thread.
@MainActor
private final class AKSongPathImage: NSView {
    let image: CGImage
    var zoom: CGFloat = 1 { didSet { needsDisplay = true } }

    /// - Parameters:
    ///   - image: The immutable image decoded by the shared path loader.
    ///   - label: The accessibility name.
    init(image: CGImage, label: String) {
        self.image = image
        super.init(frame: .zero)
        AKLayout.label(self, "fst.paths.image", label, role: .image)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let width = min(bounds.width, CGFloat(image.width) * zoom)
        let height = width * CGFloat(image.height) / CGFloat(image.width)
        context.interpolationQuality = .high
        context.saveGState()
        // CGImage is bottom-up; flip only its draw in this top-down view.
        context.translateBy(x: 0, y: height)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(x: (bounds.width - width) / 2, y: 0, width: width, height: height))
        context.restoreGState()
    }
}
#endif
