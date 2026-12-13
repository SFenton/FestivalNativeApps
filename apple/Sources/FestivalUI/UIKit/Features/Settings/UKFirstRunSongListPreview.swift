#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Song List preview

/// Read-only guide demos using native rows, artwork and the bounded catalogue.
/// The enclosing slide, not its decorative rows, is a VoiceOver stop.
@MainActor
final class UKFirstRunSongListPreview: UIView, UKFirstRunDemoHosting {
    private static let rowSpacing: CGFloat = 8
    /// The catalogue presentation and sample values for a guide slide.
    enum Kind {
        case songList, instrumentIcons, metadata
        case shop(FirstRunDemoSongs.ShopPreview)
        case itemShopOverview
        case itemShopRows(ShopHighlight?)
        var visibleCount: Int {
            switch self {
            case .songList, .shop: 3
            case .instrumentIcons: 2
            case .metadata: 1
            case .itemShopOverview, .itemShopRows(.some): 6
            case .itemShopRows(nil): 4
            }
        }

        var rotates: Bool {
            switch self {
            case .songList, .instrumentIcons, .metadata: true
            case .shop, .itemShopOverview, .itemShopRows: false
            }
        }

        func entranceDelay(at index: Int) -> TimeInterval? {
            switch self {
            case .itemShopOverview: Double(index) * FirstRunMotion.tileStaggerSeconds
            case .itemShopRows: Double(index) * FirstRunMotion.rowStaggerSeconds
            default: nil
            }
        }

        var prefersShop: Bool {
            switch self {
            case .itemShopOverview, .itemShopRows: true
            default: false
            }
        }

        func shopPhase(at index: Int) -> FirstRunShopRowPhase {
            switch self {
            case let .shop(preview):
                return preview.highlight(at: index).map(FirstRunShopRowPhase.highlighted) ?? .plain
            case let .itemShopRows(highlight):
                return .phase(at: index, highlight: highlight)
            default:
                return .plain
            }
        }

        @MainActor func example(for song: Song) -> UKSongRowView.GuideExample? {
            switch self {
            case .songList, .shop, .itemShopOverview, .itemShopRows:
                return nil
            case .instrumentIcons:
                return .instrumentIcons(
                    SongInstrumentBadge.demoPattern(title: song.title, instruments: FirstRunNativeIconsDemo.instruments)
                )
            case .metadata:
                let meta = FirstRunSongMetadataExample.meta(for: song)
                return .metadata(score: meta.score, fields: meta.pills)
            }
        }
    }

    @MainActor private struct Slot {
        enum Content {
            case song(UKSongRowView, UKFirstRunSongSkeleton)
        }

        let card = UKCardView(cornerRadius: 12)
        let pulse = UKRowPulseBorderView()
        let content: Content
        var height: CGFloat = 64

        init(kind: Kind, index: Int) {
            card.translatesAutoresizingMaskIntoConstraints = true
            let row = UKSongRowView()
            let skeleton = UKFirstRunSongSkeleton()
            row.isHidden = true
            card.contentView.addSubview(row)
            card.contentView.addSubview(skeleton)
            content = .song(row, skeleton)
            card.addSubview(pulse)
            pulse.isHidden = true
        }
    }

    private let session: FestivalSession
    private let kind: Kind
    private let grid: UKFirstRunAlbumGrid?
    private let gate: UKReloadGate
    private let networkObservation = UKObservationBag()
    private let sessionObservation = UKObservationBag()
    private var settingsObserver: UKAccessibilityObserver?
    nonisolated(unsafe) private var sceneObservers: [NSObjectProtocol] = []
    private var slots: [Slot] = []
    private var rotation: FirstRunRowRotation<Song>?
    private var rotationTask: Task<Void, Never>?
    private var isActive = false
    private var playbackPaused = false
    private var mayLoadArtwork = false
    private var configuredWidth: CGFloat = 0
    private var overviewRows: [Song]?
    private var stage = FirstRunStage(size: .zero, isSplit: false, reduceMotion: false)
    private let overviewSeed: UInt64
    private var hasRevealed = false

    /// Tiles or cards that play a staggered guide entrance, in visual order.
    var entrances: [(view: UIView, delay: TimeInterval)] {
        return (grid?.visibleTiles ?? slots.map(\.card)).enumerated().compactMap { index, view in
            kind.entranceDelay(at: index).map { (view, $0) }
        }
    }

    /// - Parameters:
    ///   - session: The shared catalogue and ephemeral image cache.
    ///   - kind: The catalogue preview to render.
    ///   - layout: Window layout used by the Song Detail Shop action.
    init(session: FestivalSession, kind: Kind = .songList, layout: @escaping () -> DeviceLayout = { .standardPhone }) {
        self.session = session
        self.kind = kind
        overviewSeed = UInt64.random(in: UInt64.min...UInt64.max)
        if case .itemShopOverview = kind {
            grid = UKFirstRunAlbumGrid()
        } else {
            grid = nil
        }
        gate = UKReloadGate(
            key: Self.gateKey(kind: kind, session: session),
            isLoading: session.firstRunSongPool.isEmpty && session.isCatalogLoading,
            spinnerLabel: "Loading guide preview",
            spinnerIdentifier: "fst.first-run.demo.shop-overview.spinner"
        )
        super.init(frame: .zero)
        gate.onReveal = { [weak self] in
            self?.revealContent(animated: self?.isActive ?? false)
        }
        gate.translatesAutoresizingMaskIntoConstraints = true
        gate.accessibilityIdentifier = "fst.first-run.demo.shop-overview.gate"
        addSubview(gate)
        clipsToBounds = true
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        if case .itemShopOverview = kind {
            accessibilityIdentifier = "fst.first-run.demo.shop-overview.canvas"
        }
        if let grid { gate.contentView.addSubview(grid) }
        for index in 0..<(grid == nil ? kind.visibleCount : 0) {
            let slot = Slot(kind: kind, index: index)
            gate.contentView.addSubview(slot.card)
            slots.append(slot)
        }
        settingsObserver = UKAccessibilityObserver { [weak self] in
            self?.refreshPlayback()
        }
        networkObservation.observe { [weak self] in
            _ = ArtworkNetworkStatus.shared.isConstrained
            self?.refreshPlayback()
        }
        sessionObservation.observe { [weak self] in
            _ = session.firstRunSongPool
            _ = session.isCatalogLoading
            _ = session.currentShop
            _ = session.publicationRevision
            self?.bindSessionPool()
        }
        let center = NotificationCenter.default
        sceneObservers = [UIScene.didActivateNotification, UIScene.willDeactivateNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let scene = note.object as? UIScene else { return }
                let sceneID = ObjectIdentifier(scene)
                MainActor.assumeIsolated {
                    guard let self, let scene = self.window?.windowScene, ObjectIdentifier(scene) == sceneID else { return }
                    self.refreshPlayback(sceneActive: name == UIScene.didActivateNotification)
                }
            }
        }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: UKFirstRunSongListPreview, _) in
            self.configureContent()
        }
        registerForTraitChanges([UITraitAccessibilityContrast.self]) { (self: UKFirstRunSongListPreview, _) in
            self.refreshPlayback()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        sceneObservers.forEach { NotificationCenter.default.removeObserver($0) }
        rotationTask?.cancel()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        refreshPlayback()
    }

    static func firstRunDemoMetrics(for traits: UITraitCollection) -> FirstRunDemoMetrics {
        FirstRunDemoMetrics(
            fit: .uniform(design: CGSize(width: 520, height: 300), minScale: 0)
        )
    }

    var firstRunDemoMetrics: FirstRunDemoMetrics {
        if case .itemShopOverview = kind {
            return FirstRunDemoMetrics(
                minimumHeight: 96, preferredHeight: 300, fit: .reflow
            )
        }
        return type(of: self).firstRunDemoMetrics(for: traitCollection)
    }

    func firstRunDemoAvailableSizeDidChange(_ stage: FirstRunStage) {
        self.stage = stage
        grid?.frame = bounds
        grid?.apply(stage)
        grid?.layoutIfNeeded()
        configuredWidth = 0
        configureContent()
    }

    func firstRunDemoEntranceRise(for view: UIView) -> CGFloat {
        min(
            CGFloat(FirstRunMotion.entranceRise),
            max(0, bounds.maxY - view.convert(view.bounds, to: self).maxY)
        )
    }

    func firstRunDemoSetActive(_ active: Bool, animated: Bool) {
        setActive(active)
        if active, !isLoading { revealContent(animated: animated) }
    }

    func firstRunDemoPausePlayback(_ paused: Bool) {
        playbackPaused = paused
        refreshPlayback()
    }

    /// - Parameter active: Whether the guide is stopped on this slide.
    func setActive(_ active: Bool) {
        isActive = active
        refreshPlayback()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        gate.frame = bounds
        if let grid { grid.frame = bounds }
        if configuredWidth != bounds.width { configureContent() }
        let visible = slots.filter { !$0.card.isHidden }
        let height = visible.reduce(0) { $0 + $1.height } + Self.rowSpacing * CGFloat(max(0, visible.count - 1))
        let centeredY = (bounds.height - height) / 2
        var y = max(0, centeredY)
        for slot in visible {
            slot.card.bounds = CGRect(x: 0, y: 0, width: bounds.width, height: slot.height)
            slot.card.center = CGPoint(x: bounds.midX, y: y + slot.height / 2)
            switch slot.content {
            case let .song(row, skeleton):
                row.frame = slot.card.bounds
                skeleton.frame = slot.card.bounds
            }
            slot.pulse.frame = slot.card.bounds
            y += slot.height + Self.rowSpacing
        }
    }

    // MARK: - Data and motion

    private func refreshPlayback(sceneActive: Bool? = nil) {
        let sceneIsActive = sceneActive ?? (
            window?.windowScene?.activationState == .foregroundActive
                || (window != nil && window?.windowScene == nil)
        )
        let visible = isActive && !playbackPaused && sceneIsActive
        let constrained = ArtworkNetworkStatus.shared.isConstrained
        let artEnabled = window != nil && sceneIsActive
            && !constrained && !UKAccessibility.cardIsOpaque
        if artEnabled != mayLoadArtwork {
            mayLoadArtwork = artEnabled
            configureContent()
        }
        configurePulses()
        if visible { bindSessionPool() }
        let runs = FirstRunDemoTickerPolicy.runs(
            active: visible, enabled: kind.rotates && rotation?.canRotate == true, constrained: constrained,
            reduceMotion: UKAccessibility.reduceMotion, stillBackground: DebugAnimationOverride.stillBackground
        )
        if runs, rotationTask == nil {
            rotationTask = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: FirstRunDemoTiming.swapInterval) } catch { return }
                    guard let self else { return }
                    await self.swap()
                }
            }
        } else if !runs, let rotationTask {
            rotationTask.cancel()
            self.rotationTask = nil
            for slot in slots {
                slot.card.layer.removeAllAnimations()
                slot.card.alpha = 1
            }
        }
    }

    private func bindSessionPool() {
        gate.update(
        key: Self.gateKey(kind: kind, session: session),
            isLoading: isLoading
        )
        if case .itemShopOverview = kind {
            var shopIDs: [String] = []
            if let shop = session.currentShop,
               session.shopError == nil,
               !shop.isStale,
               SongShopPublicationPolicy.matches(
                   catalogue: session.firstRunSongPoolObservation ?? -1,
                   shop: shop.observedPublicationId,
                   current: session.publicationId
               ) {
                shopIDs = shop.shop.songs.map(\.songId)
            }
            let seed = DebugAnimationOverride.stillBackground ? 0 : overviewSeed
            let rows = FirstRunDemoSongs.pickItemShop(
                from: session.firstRunSongPool, shopIDs: shopIDs,
                count: FirstRunDemoSongs.sessionPoolSize, seed: seed
            )
            overviewRows = rows.isEmpty ? nil : rows
            configureContent()
            return
        }
        let visibleCount = kind.visibleCount
        let count = kind.rotates ? FirstRunDemoSongs.rotationPoolSize : visibleCount
        let songs = session.firstRunDemoSongs(count: count, prefersShop: kind.prefersShop)
        let signature = songs.map(\.songId)
        if songs.isEmpty {
            if rotation != nil {
                rotation = nil
                configureContent()
            }
            return
        }
        if rotation.map({ $0.pool.map(\.songId) }) != signature {
            rotation = FirstRunRowRotation(pool: songs, visible: visibleCount)
            configureContent()
            refreshPlayback()
        }
    }

    private func swap() async {
        guard var next = rotation else { return }
        let indices = next.nextSwap()
        guard !indices.isEmpty else { return }
        let cards = indices.map { slots[$0].card }
        animateOpacity(of: cards, to: 0)
        do { try await Task.sleep(for: FirstRunDemoTiming.fade) } catch { return }
        next.replace(indices)
        rotation = next
        for index in indices { configure(slot: index) }
        setNeedsLayout()
        animateOpacity(of: cards, to: 1)
    }

    private func animateOpacity(of cards: [UIView], to alpha: CGFloat, drop: CGFloat = 0) {
        let timing = UICubicTimingParameters(controlPoint1: CGPoint(x: 0.25, y: 0.1), controlPoint2: CGPoint(x: 0.25, y: 1))
        let animator = UIViewPropertyAnimator(duration: FirstRunDemoTiming.fadeSeconds, timingParameters: timing)
        animator.addAnimations {
            for card in cards {
                card.alpha = alpha
                if drop != 0 { card.transform = CGAffineTransform(translationX: 0, y: drop) }
            }
        }
        animator.startAnimation()
    }

    private func configureContent() {
        guard bounds.width > 0 else { return }
        configuredWidth = bounds.width
        if let grid {
            grid.configure(rows: overviewRows, session: mayLoadArtwork ? session : nil)
            return
        }
        for index in slots.indices { configure(slot: index) }
        configurePulses()
        setNeedsLayout()
    }

    private func configurePulses() {
        for index in slots.indices {
            let pulse = slots[index].pulse
            let phase = kind.shopPhase(at: index)
            guard phase != .plain else { continue }
            pulse.isHidden = false
            pulse.configure(
                tone: ShopStatusTone(highlight: phase.highlight), cornerRadius: 12,
                allowsMotion: mayLoadArtwork && rotation != nil && !UKAccessibility.reduceMotion
            )
        }
    }

    private func configure(slot index: Int) {
        let rows = rotation?.rows
        slots[index].card.isHidden = rows.map { !$0.indices.contains(index) } ?? false
        guard case let .song(row, skeleton) = slots[index].content else { return }
        guard let rows, rows.indices.contains(index) else { return }
        var input = UKSongRowInput(song: rows[index], session: session)
        input.allowsArtwork = mayLoadArtwork
        input.showsProfile = false
        let phase = kind.shopPhase(at: index)
        input.shopHighlight = phase.highlight
        input.inShop = phase != .plain
        row.configure(input, width: configuredWidth, traits: traitCollection, guideExample: kind.example(for: input.song))
        row.isHidden = false
        skeleton.isHidden = true
        slots[index].height = row.height(forWidth: configuredWidth)
    }

    private var isLoading: Bool {
        session.firstRunSongPool.isEmpty && session.isCatalogLoading
    }

    private static func gateKey(
        kind: Kind, session: FestivalSession
    ) -> String {
        "\(kind):\(session.publicationRevision):\(session.firstRunSongPool.count)"
    }

    /// Reveals overview tiles with the initial entrance choreography, or at rest
    /// when a neighbouring pager page mounted while inactive.
    ///
    /// - Parameter animated: Whether the web stagger should run.
    private func revealContent(animated: Bool) {
        guard !hasRevealed else { return }
        hasRevealed = true
        guard case .itemShopOverview = kind else { return }
        layoutIfNeeded()
        let tiles = grid?.visibleTiles ?? []
        let animate = FirstRunMotion.entranceAnimates(
            reduceMotion: stage.reduceMotion || UKAccessibility.reduceMotion,
            stillBackground: DebugAnimationOverride.stillBackground
        ) && !UKAccessibility.cardIsOpaque && animated
        for (index, tile) in tiles.enumerated() {
            UKFirstRunSlideView.enter(
                tile,
                delay: animate ? Double(index) * FirstRunMotion.tileStaggerSeconds : 0,
                visible: !animate,
                animated: animate
            )
        }
    }

    #if DEBUG
    var debugRevealCount: Int { hasRevealed ? 1 : 0 }
    var debugAllowsArtwork: Bool { mayLoadArtwork }
    var debugGate: UKReloadGate { gate }
    #endif
}

// MARK: - Item Shop overview

/// Fitted decorative square album tiles; muted until catalogue artwork is usable.
private final class UKFirstRunAlbumGrid: UIView {
    private static let gap = CGFloat(FirstRunAlbumGridFit.gap)
    private var tiles: [Tile] = []
    private var songs: [Song]?
    private var session: FestivalSession?
    private var stage = CGSize.zero
    private var fit = FirstRunAlbumGridFit(columns: 0, rows: 0, side: 0)

    /// Visible tiles in row-major reading order.
    var visibleTiles: [UIView] {
        tiles.prefix(min(songs?.count ?? fit.capacity, fit.capacity)).map { $0 as UIView }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityIdentifier = "fst.first-run.demo.shop-overview.grid"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Publishes the current stage and re-solves whole tiles.
    func apply(_ stage: FirstRunStage) {
        self.stage = stage.size
        solveFit()
        setNeedsLayout()
    }

    /// Binds the shuffled Shop overview pool; nil is the muted no-data state.
    ///
    /// - Parameters:
    ///   - rows: Publication-matched catalogue songs, or nil before data resolves.
    ///   - session: Active artwork cache owner; nil suppresses art work.
    func configure(rows: [Song]?, session: FestivalSession?) {
        self.songs = rows
        self.session = session
        solveFit()
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard fit.columns > 0, fit.rows > 0, fit.side > 0 else {
            tiles.forEach { $0.isHidden = true }
            return
        }
        ensureTiles(min((songs?.count ?? fit.capacity), fit.capacity))
        let count = min(songs?.count ?? fit.capacity, fit.capacity)
        let columns = fit.columns
        let rowCount = (count + columns - 1) / columns
        let side = CGFloat(fit.side)
        let width = CGFloat(columns) * side + CGFloat(columns - 1) * Self.gap
        let height = CGFloat(rowCount) * side + CGFloat(max(0, rowCount - 1)) * Self.gap
        let left = floor((bounds.width - width) / 2)
        let top = floor((bounds.height - height) / 2)
        for (index, tile) in tiles.enumerated() {
            tile.isHidden = index >= count
            guard index < count else { continue }
            tile.frame = CGRect(
                x: left + CGFloat(index % columns) * (side + Self.gap),
                y: top + CGFloat(index / columns) * (side + Self.gap),
                width: side, height: side
            )
            tile.configure(song: songs.flatMap { $0.indices.contains(index) ? $0[index] : nil }, session: session)
        }
    }

    private func solveFit() {
        let width = Double(stage.width)
        let height = Double(stage.height)
        let scale = Double(UIScreen.main.scale)
        let solved = FirstRunAlbumGridFit.solve(width: width, height: height, scale: scale)
        fit = songs.map {
            solved.fitted(toPool: $0.count, width: width, height: height, scale: scale)
        } ?? solved
    }

    private func ensureTiles(_ count: Int) {
        while tiles.count < count {
            let index = tiles.count
            let tile = Tile(index: index)
            tiles.append(tile)
            addSubview(tile)
        }
        for tile in tiles.dropFirst(count) {
            tile.isHidden = true
            tile.configure(song: nil, session: nil)
        }
    }

    @MainActor
    private final class Tile: UIView {
        private let artwork = UKArtworkTileView(size: 44, cornerRadius: 12)

        init(index: Int) {
            super.init(frame: .zero)
            backgroundColor = BrandUIColors.surfaceMuted
            layer.cornerRadius = 12
            layer.cornerCurve = .continuous
            layer.borderWidth = 1
            layer.borderColor = BrandUIColors.glassBorder.cgColor
            clipsToBounds = true
            isAccessibilityElement = false
            accessibilityElementsHidden = true
            accessibilityIdentifier = "fst.first-run.demo.shop-overview.tile.\(index)"
            artwork.translatesAutoresizingMaskIntoConstraints = true
            artwork.isHidden = true
            addSubview(artwork)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func layoutSubviews() {
            super.layoutSubviews()
            artwork.frame = bounds
            artwork.setSize(bounds.width)
        }

        func configure(song: Song?, session: FestivalSession?) {
            artwork.setSize(bounds.width)
            guard let song, let session else {
                artwork.suspend()
                artwork.isHidden = true
                return
            }
            artwork.isHidden = false
            artwork.configure(raw: song.albumArt, session: session)
        }
    }
}

// MARK: - Redacted row

/// Neutral Song List placeholder geometry; never renders or exposes an invented song.
final class UKFirstRunSongSkeleton: UIView {
    private let tile = UIView()
    private let title = UIView()
    private let subtitle = UIView()
    private var chips: UKSongStatusChipsView?
    private let inset: CGFloat
    private let gap: CGFloat
    private let artSize: CGFloat
    private static let chipGap: CGFloat = 12

    init(inset: CGFloat = UKSongRowView.padH, gap: CGFloat = UKSongRowView.padH, artSize: CGFloat = 44) {
        self.inset = inset
        self.gap = gap
        self.artSize = artSize
        super.init(frame: .zero)
        for (view, radius) in [(tile, CGFloat(8)), (title, 4), (subtitle, 4)] {
            view.backgroundColor = BrandUIColors.surfaceMuted
            view.layer.cornerRadius = radius
            view.layer.cornerCurve = .continuous
            addSubview(view)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Shows real instrument status chips under the skeleton bars, or removes them.
    ///
    /// - Parameters:
    ///   - badges: Illustrative statuses in service order; empty removes the chips.
    ///   - traits: Traits used to size the chips.
    func setChips(_ badges: [SongInstrumentBadge], traits: UITraitCollection) {
        guard !badges.isEmpty else {
            chips?.removeFromSuperview()
            chips = nil
            setNeedsLayout()
            return
        }
        if let chips, chips.configure(badges: badges, keyboard: false, traits: traits) {
            setNeedsLayout()
            return
        }
        chips?.removeFromSuperview()
        let view = UKSongStatusChipsView(badges: badges, keyboard: false, traits: traits)
        view.isAccessibilityElement = false
        view.accessibilityElementsHidden = true
        addSubview(view)
        chips = view
        setNeedsLayout()
    }

    /// Height of the placeholder card content at `width`.
    ///
    /// - Parameter width: Card width.
    /// - Returns: Height including vertical padding, art and any chip lines.
    func height(forWidth width: CGFloat) -> CGFloat {
        guard let chips else { return artSize + 2 * UKSongRowView.padV }
        let content = max(0, width - 2 * inset)
        return ceil(2 * UKSongRowView.padV + artSize + Self.chipGap + chips.height(forWidth: content))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let artY = chips == nil ? (bounds.height - artSize) / 2 : UKSongRowView.padV
        tile.frame = CGRect(x: inset, y: artY, width: artSize, height: artSize)
        let textX = tile.frame.maxX + gap
        let available = max(0, bounds.width - textX - inset)
        let midY = tile.frame.midY
        title.frame = CGRect(x: textX, y: midY - 14, width: min(154, available), height: 12)
        subtitle.frame = CGRect(x: textX, y: midY + 4, width: min(108, available), height: 10)
        guard let chips else { return }
        let content = max(0, bounds.width - 2 * inset)
        if bounds.height + 0.5 >= height(forWidth: bounds.width) {
            chips.frame = CGRect(
                x: inset, y: tile.frame.maxY + Self.chipGap,
                width: content, height: chips.height(forWidth: content)
            )
        } else {
            // Wide real rows put chips under the title column; mirror that at the measured height.
            title.frame.origin.y = artY + 2
            subtitle.frame.origin.y = title.frame.maxY + 6
            chips.frame = CGRect(
                x: textX, y: subtitle.frame.maxY + 6,
                width: available, height: chips.height(forWidth: available)
            )
        }
    }
}
#endif
