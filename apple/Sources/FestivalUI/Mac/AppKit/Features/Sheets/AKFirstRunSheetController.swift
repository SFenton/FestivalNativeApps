#if os(macOS)
import AppKit
import FestivalCore
import QuartzCore

// MARK: - First Run

/// A native carousel for automatic guides and ungated Settings replay.
@MainActor
final class AKFirstRunSheetController: AKSheetsController {
    let page: FirstRunPageKey
    private(set) var slides: [FirstRunSlide]
    private(set) var index = 0
    private var viewing: FirstRunViewing
    private let scroll = NSScrollView()
    private let slideBody = NSStackView()
    private let back = NSButton(title: "Back", target: nil, action: nil)
    private let primary = NSButton(title: "Next", target: nil, action: nil)
    private let dots = AKFirstRunDots()
    private var active = false
    private let textScale: CGFloat
    private let reduceMotion: () -> Bool
    private let foreground: (() -> Bool)?
    private(set) var demo: AKFirstRunDemoView?

    var hasSlides: Bool { !slides.isEmpty }

    /// - Parameters:
    ///   - page: The page whose guide is being shown.
    ///   - slides: An explicit replay catalog, or nil for the automatic gate.
    ///   - context: The active shell and shared session.
    ///   - textScale: The native text scale, injectable for hosted accessibility sizes.
    ///   - reduceMotion: The system or explicit motion preference.
    ///   - foreground: An optional native window-activity source for hosted playback.
    init(
        page: FirstRunPageKey, slides: [FirstRunSlide]? = nil, context: AKContext,
        textScale: CGFloat = 1, reduceMotion: @escaping () -> Bool = { AKLayout.reduceMotion },
        foreground: (() -> Bool)? = nil
    ) {
        self.page = page
        self.textScale = textScale
        self.reduceMotion = reduceMotion
        self.foreground = foreground
        let center = context.session.firstRunCenter
        let defaults = UserDefaults.standard
        let gate = FirstRunPresentationPolicy.gateContext(
            for: page, hasPlayer: context.session.selectedPlayer != nil,
            hideShop: defaults.bool(forKey: "fst.settings.hideShop"),
            disableShopHighlighting: defaults.bool(forKey: "fst.settings.disableShopHighlighting"),
            experimentalRanks: defaults.object(forKey: ExperimentalRanks.storageKey) as? Bool ?? ExperimentalRanks.defaultValue,
            alwaysShow: center.debugMode == .force
        )
        let offered = slides ?? center.pendingSlides(for: page, context: gate)
        self.slides = offered
        viewing = FirstRunViewing(slides: [])
        super.init(
            heading: page.guideTitle, closeID: "fst.first-run.close",
            size: NSSize(width: 520, height: 680), context: context
        )
    }

    override func buildBody(in container: NSView) {
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        let document = AKScrollDocument()
        document.translatesAutoresizingMaskIntoConstraints = false
        slideBody.orientation = .vertical
        slideBody.alignment = .centerX
        slideBody.spacing = 18
        slideBody.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(slideBody)
        scroll.documentView = document
        container.addSubview(scroll)
        for button in [back, primary] {
            button.translatesAutoresizingMaskIntoConstraints = false
            button.bezelStyle = .rounded
            button.target = self
            button.font = .systemFont(ofSize: NSFont.preferredFont(forTextStyle: .body).pointSize * textScale)
            container.addSubview(button)
        }
        back.action = #selector(previous)
        primary.action = #selector(next)
        primary.keyEquivalent = "\r"
        AKLayout.label(back, "fst.first-run.back", "Back", role: .button)
        AKLayout.label(primary, "fst.first-run.next", "Next", role: .button)
        dots.translatesAutoresizingMaskIntoConstraints = false
        dots.changed = { [weak self] index in self?.show(index) }
        container.addSubview(dots)
        container.setAccessibilityChildren([scroll, dots, back, primary])
        container.setAccessibilityChildrenInNavigationOrder([scroll, dots, back, primary])
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: container.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: dots.topAnchor, constant: -8),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            slideBody.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 24),
            slideBody.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -24),
            slideBody.topAnchor.constraint(equalTo: document.topAnchor, constant: 18),
            slideBody.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -18),
            dots.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            dots.bottomAnchor.constraint(equalTo: primary.topAnchor, constant: -8),
            dots.heightAnchor.constraint(equalToConstant: 28),
            back.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            back.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -16),
            back.widthAnchor.constraint(greaterThanOrEqualToConstant: 72),
            back.heightAnchor.constraint(greaterThanOrEqualToConstant: max(32, 28 * textScale)),
            primary.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
            primary.bottomAnchor.constraint(equalTo: back.bottomAnchor),
            primary.leadingAnchor.constraint(greaterThanOrEqualTo: back.trailingAnchor, constant: 16),
            primary.heightAnchor.constraint(equalTo: back.heightAnchor),
            primary.widthAnchor.constraint(greaterThanOrEqualToConstant: 120),
        ])
        onSheetClose = { [weak self] in self?.finish() }
        render()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        guard hasSlides else { return }
        active = context.session.firstRunCenter.claim(page.rawValue)
        viewing.view(index, of: slides)
        demo?.setActive(true)
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        demo?.setActive(false)
        if active { context.session.firstRunCenter.release(page.rawValue) }
    }

    override func initialFocus() -> NSView? { primary }

    /// - Parameter position: The slide to display; out-of-bounds requests are ignored.
    func show(_ position: Int) {
        guard slides.indices.contains(position), position != index else { return }
        index = position
        viewing.view(index, of: slides)
        render()
        if let slide = slides[safe: index] {
            NSAccessibility.post(element: view, notification: .announcementRequested, userInfo: [.announcement: "\(slide.title). \(FirstRunCopy.mac(slide.description))"])
        }
    }

    /// Re-evaluates decorative playback when the native application or window becomes active.
    func refreshPlayback() { demo?.refreshPlayback() }

    @objc private func previous() { show(index - 1) }

    @objc private func next() {
        if FirstRunControls.forPage(index, of: slides.count).primaryFinishes { closeSheet() }
        else { show(index + 1) }
    }

    private func finish() {
        context.session.firstRunCenter.close(page: page, offered: slides, viewed: viewing.seenSlides(slides))
        active = false
    }

    private func render() {
        demo?.setActive(false)
        slideBody.arrangedSubviews.forEach { slideBody.removeArrangedSubview($0); $0.removeFromSuperview() }
        guard let slide = slides[safe: index] else { return }
        let demo = AKFirstRunDemoView(
            page: page, slide: slide, session: context.session,
            instruments: context.visibleInstruments, reduceMotion: reduceMotion, foreground: foreground
        )
        self.demo = demo
        demo.translatesAutoresizingMaskIntoConstraints = false
        let title = NSTextField(wrappingLabelWithString: slide.title)
        title.font = .systemFont(ofSize: NSFont.preferredFont(forTextStyle: .title1).pointSize * textScale, weight: .semibold)
        title.alignment = .center
        title.maximumNumberOfLines = 0
        AKLayout.label(title, "fst.first-run.slide.title", slide.title, role: .staticText)
        let detail = NSTextField(wrappingLabelWithString: FirstRunCopy.mac(slide.description))
        detail.font = .systemFont(ofSize: NSFont.preferredFont(forTextStyle: .body).pointSize * textScale)
        detail.alignment = .center
        detail.maximumNumberOfLines = 0
        AKLayout.label(detail, "fst.first-run.slide.description", FirstRunCopy.mac(slide.description), role: .staticText)
        for child in [demo, title, detail] { slideBody.addArrangedSubview(child) }
        NSLayoutConstraint.activate([
            demo.widthAnchor.constraint(equalTo: slideBody.widthAnchor),
            demo.heightAnchor.constraint(equalToConstant: max(280, 280 * min(textScale, 1.25))),
            title.widthAnchor.constraint(equalTo: slideBody.widthAnchor),
            detail.widthAnchor.constraint(equalTo: slideBody.widthAnchor),
        ])
        if slide.id == "leaderboards-your-rank", FirstRunMotion.entranceAnimates(
            reduceMotion: reduceMotion(), stillBackground: DebugAnimationOverride.stillBackground
        ) {
            for view in [title, detail] { entrance(view) }
        }
        let state = FirstRunControls.forPage(index, of: slides.count)
        back.isHidden = !state.showsBack
        primary.title = state.primaryTitle
        primary.setAccessibilityLabel(state.primaryTitle)
        primary.setAccessibilityIdentifier(state.primaryFinishes ? "fst.first-run.done" : "fst.first-run.next")
        dots.configure(count: slides.count, index: index)
        dots.isHidden = slides.count < 2
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        demo.setActive(active)
    }

    private func entrance(_ view: NSView) {
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.opacity = 1
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = FirstRunMotion.entranceSeconds
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(fade, forKey: "guideEntrance")
        CATransaction.commit()
    }
}

// MARK: - Dots

/// One adjustable native AX element; dot buttons remain explicit pointer targets.
@MainActor
private final class AKFirstRunDots: NSView {
    var changed: ((Int) -> Void)?
    private var index = 0
    private var count = 0
    private var buttons: [NSButton] = []

    override var isFlipped: Bool { true }

    func configure(count: Int, index: Int) {
        self.count = count
        self.index = index
        buttons.forEach { $0.removeFromSuperview() }
        buttons = []
        for position in 0..<count {
            let button = NSButton(title: "", target: self, action: #selector(select))
            button.tag = position
            button.isBordered = false
            let dot = NSImage(systemSymbolName: position == index ? "circle.fill" : "circle", accessibilityDescription: nil)
            button.image = dot
            button.contentTintColor = position == index ? .labelColor : .secondaryLabelColor
            button.translatesAutoresizingMaskIntoConstraints = false
            button.setAccessibilityElement(false)
            button.cell?.setAccessibilityElement(false)
            button.setAccessibilityChildren([])
            addSubview(button)
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: 28),
                button.heightAnchor.constraint(equalToConstant: 28),
                button.centerYAnchor.constraint(equalTo: centerYAnchor),
                button.leadingAnchor.constraint(equalTo: leadingAnchor, constant: CGFloat(position * 28)),
            ])
            buttons.append(button)
        }
        setAccessibilityChildren([])
        setAccessibilityChildrenInNavigationOrder([])
        if let last = buttons.last { last.trailingAnchor.constraint(equalTo: trailingAnchor).isActive = true }
        AKLayout.label(self, "fst.first-run.dots", "Page", role: .incrementor)
        setAccessibilityValue("\(index + 1) of \(count)")
    }

    @objc private func select(_ sender: NSButton) { changed?(sender.tag) }

    override func accessibilityPerformIncrement() -> Bool {
        guard index < count - 1 else { return false }
        changed?(index + 1)
        return true
    }

    override func accessibilityPerformDecrement() -> Bool {
        guard index > 0 else { return false }
        changed?(index - 1)
        return true
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
#endif
