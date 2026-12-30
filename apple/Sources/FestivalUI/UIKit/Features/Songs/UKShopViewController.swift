#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Leaving pill breathe fill

/// The Item Shop grid card's Leaving Tomorrow pill. The web uses an independent
/// three-second `shopBreatheRed`; the owner asked for the grid card's pill and outline
/// to beat together on the physical Duo, so this fill uses the outline's two-second
/// raised-cosine intensity on the shared ``ShopPulseClock``. The base and animated
/// fill are both ``ShopPulseView`` capsules over identical bounds, with no separate
/// badge background. Reduce Motion, an inactive scene and `FST_DEBUG_STILL_BACKGROUND`
/// hold the static full colour (`.agents/patterns/shop-offer-status.md` R7).
final class UKShopBreatheFillView: UIView {
    private let base = ShopPulseView()
    private let status = ShopPulseView()
    private let tone: ShopStatusTone
    private var observer: UKAccessibilityObserver?
    nonisolated(unsafe) private var sceneObservers: [NSObjectProtocol] = []

    /// Creates the fill for a card's status tone.
    ///
    /// - Parameter tone: Leaving Tomorrow; the only tone a grid card pill breathes.
    init(tone: ShopStatusTone) {
        self.tone = tone
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        backgroundColor = .clear
        let resting = ShopPulseLayer(
            shape: .capsuleFill, color: ShopStatusTone.base, period: ShopRowPulseBorder.period,
            restingOpacity: 1, running: false
        ) { _ in 1 }
        base.apply(resting, color: ShopStatusTone.ukBase.cgColor)
        ukPin(base)
        ukPin(status)
        observer = UKAccessibilityObserver { [weak self] in self?.refresh() }
        let center = NotificationCenter.default
        sceneObservers = [UIScene.didActivateNotification, UIScene.willDeactivateNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                guard let scene = notification.object as? UIScene else { return }
                let sceneID = ObjectIdentifier(scene)
                MainActor.assumeIsolated {
                    guard let self, let scene = self.window?.windowScene,
                          ObjectIdentifier(scene) == sceneID else { return }
                    self.refresh(sceneActive: name == UIScene.didActivateNotification)
                }
            }
        }
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { sceneObservers.forEach(NotificationCenter.default.removeObserver) }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        refresh()
    }

    private func refresh(sceneActive: Bool? = nil) {
        let foreground = sceneActive ?? (window?.windowScene?.activationState == .foregroundActive)
        let running = ShopStatusBreathe.animates(
            reduceMotion: UKAccessibility.reduceMotion, sceneActive: foreground,
            still: DebugAnimationOverride.stillBackground
        )
        let pulse = ShopPulseLayer(
            shape: .capsuleFill, color: tone.target, period: ShopRowPulseBorder.period,
            restingOpacity: 1, running: running
        ) { ShopRowPulseBorder.intensity(at: $0, animating: true) }
        status.apply(pulse, color: tone.ukTarget.cgColor)
    }
}

// MARK: - Shop grid card

/// One Item Shop grid card (`gridOffer`): square cover art under a bottom scrim with the
/// title and artist, a status border and the Leaving Tomorrow badge; opens the official Shop.
final class UKShopGridCell: UICollectionViewCell, UKBindingKeyed {
    struct BindingKey: Equatable {
        let songID: String
        let title: String
        let artist: String
        let year: Int?
        let albumArt: String?
        let shopURL: URL
        let leavingTomorrow: Bool
        let isNew: Bool
        let highlight: ShopHighlight?
        let session: ObjectIdentifier

        let traits: UKRenderedTraitInputs

        @MainActor
        init(offer: ShopSong, highlight: ShopHighlight?, session: FestivalSession, traits: UITraitCollection) {
            songID = offer.songId
            title = offer.title
            artist = offer.artist
            year = offer.year
            albumArt = offer.albumArt
            shopURL = offer.shopUrl
            leavingTomorrow = offer.leavingTomorrow
            isNew = offer.isNew
            self.highlight = highlight
            self.session = ObjectIdentifier(session)

            self.traits = UKRenderedTraitInputs(traits)
        }
    }

    private let image = UIImageView()
    private let scrim = CAGradientLayer()
    private let titleLabel = UILabel()
    private let artistLabel = UILabel()
    /// The plain offer's neutral rim; highlights pulse over it instead (R7).
    private let border = CALayer()
    /// The canonical Songs/Shop row pulse (``UKRowPulseBorderView``) over the card.
    private let pulse = UKRowPulseBorderView()
    private let badge = UIView()
    private var raw: String?
    private var loadedRaw: String?
    private var task: Task<Void, Never>?
    private weak var session: FestivalSession?
    nonisolated(unsafe) private var generationObserver: NSObjectProtocol?
    private var offer: ShopSong?
    private var highlight: ShopHighlight?
    var ukLastBindingKey: BindingKey?
#if DEBUG
    private(set) var debugFullConfigureCount = 0
#endif
    private let mainProxy = UKRowAccessibilityView()
    private let badgeProxy = UKRowAccessibilityView()
    /// Opens the official Shop page.
    var onOpen: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.clipsToBounds = true
        contentView.layer.cornerRadius = 12
        contentView.layer.cornerCurve = .continuous
        contentView.backgroundColor = BrandUIColors.cardBackground
        image.contentMode = .scaleAspectFill
        image.clipsToBounds = true
        contentView.addSubview(image)
        scrim.colors = [UIColor.clear.cgColor, UIColor.black.withAlphaComponent(0.85).cgColor]
        scrim.startPoint = CGPoint(x: 0.5, y: 0.5)
        scrim.endPoint = CGPoint(x: 0.5, y: 1)
        contentView.layer.addSublayer(scrim)
        titleLabel.font = UKFont.font(.headline)
        artistLabel.font = UKFont.font(.subheadline)
        for label in [titleLabel, artistLabel] {
            label.textColor = BrandUIColors.textPrimary
            label.adjustsFontForContentSizeCategory = true
            contentView.addSubview(label)
        }
        border.borderWidth = 2
        border.cornerRadius = 12
        border.cornerCurve = .continuous
        contentView.layer.addSublayer(border)
        contentView.addSubview(badge)
        contentView.addSubview(mainProxy)
        contentView.addSubview(badgeProxy)
        // Over the clipped card content, like the row's pulse over its card, so the
        // 2 pt outset stroke is not halved by the content clip.
        addSubview(pulse)
        isAccessibilityElement = false
        generationObserver = NotificationCenter.default.addObserver(
            forName: ArtworkNetworkGate.generationNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let session = self.session else { return }
                guard self.loadedRaw == nil else { return }
                self.loadImage(raw: self.raw, session: session, force: true)
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        task?.cancel()
        if let generationObserver {
            NotificationCenter.default.removeObserver(generationObserver)
        }
    }

    /// Fills the card.
    func configure(offer: ShopSong, highlight: ShopHighlight?, session: FestivalSession) {
        self.session = session
        let key = BindingKey(
            offer: offer, highlight: highlight, session: session, traits: traitCollection
        )
        self.offer = offer
        self.highlight = highlight
        if ukBindingDidChange(key) {
            #if DEBUG
            debugFullConfigureCount += 1
            #endif
            titleLabel.text = offer.title
            artistLabel.text = offer.artist
            // A highlighted card pulses its outline on the shared clock like the rows;
            // a plain offer keeps the neutral rim (shop-offer-status R7).
            if let highlight {
                border.isHidden = true
                pulse.isHidden = false
                pulse.configure(tone: ShopStatusTone(highlight: highlight), cornerRadius: 12)
            } else {
                border.isHidden = false
                border.borderColor = BrandUIColors.glassBorder.cgColor
                pulse.isHidden = true
                pulse.configure(tone: nil, cornerRadius: 12)
            }
            badge.subviews.forEach { $0.removeFromSuperview() }
            badge.backgroundColor = .clear
            if highlight == .leavingTomorrow {
                let content = UIStackView()
                content.spacing = 4
                content.alignment = .center
                let icon = UIImageView(image: UIImage(systemName: "clock"))
                icon.tintColor = BrandUIColors.textPrimary
                let text = UKLabel(ShopHighlight.leavingTomorrow.label, style: .caption1, weight: .bold, lines: 1)
                content.addArrangedSubview(icon)
                content.addArrangedSubview(text)
                content.isLayoutMarginsRelativeArrangement = true
                content.layoutMargins = UIEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)
                // The fill sits behind the clock and label; its base and animated
                // capsule share the same bounds and geometry (shop-offer-status R7).
                let fill = UKShopBreatheFillView(tone: .leaving)
                fill.translatesAutoresizingMaskIntoConstraints = false
                content.insertSubview(fill, at: 0)
                NSLayoutConstraint.activate([
                    fill.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                    fill.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                    fill.topAnchor.constraint(equalTo: content.topAnchor),
                    fill.bottomAnchor.constraint(equalTo: content.bottomAnchor),
                ])
                content.frame = CGRect(origin: .zero, size: content.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize))
                badge.addSubview(content)
                badge.bounds.size = content.frame.size
            } else {
                badge.bounds.size = CGSize(width: 1, height: 1)
            }
        }
        loadImage(raw: offer.albumArt, session: session)
        setNeedsLayout()
        rebuildAccessibility()
    }

    private func loadImage(
        raw: String?, session: FestivalSession, force: Bool = false
    ) {
        guard force || raw != self.raw || loadedRaw != raw else { return }
        task?.cancel()
        self.raw = raw
        loadedRaw = nil
        image.image = nil
        guard let raw, !raw.isEmpty else { return }
        let edge = ArtworkTile.decodedEdge(for: max(bounds.width, 160))
        if let cached = session.cachedArtwork(raw: raw, maxPixels: edge) {
            image.contentMode = .scaleAspectFill
            image.image = UIImage(cgImage: cached)
            loadedRaw = raw
            return
        }
        task = Task { [weak self] in
            do {
                let result = try await session.preparedArtwork(
                    raw: raw, maxPixels: edge
                )
                guard !Task.isCancelled else { return }
                self?.image.contentMode = .scaleAspectFill
                self?.image.image = UIImage(cgImage: result.image)
                self?.loadedRaw = raw
            } catch is CancellationError {
                return
            } catch let error as URLError where error.code == .cancelled {
                return
            } catch FestivalAPIError.artworkNetworkBlocked {
                guard !Task.isCancelled else { return }
                self?.image.contentMode = .center
                self?.image.tintColor = BrandUIColors.textPrimary
                self?.image.image = UIImage(systemName: "music.note")
            } catch {
                guard !Task.isCancelled else { return }
                self?.image.contentMode = .center
                self?.image.tintColor = BrandUIColors.textPrimary
                self?.image.image = UIImage(systemName: "music.note")
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let bounds = contentView.bounds
        image.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        scrim.frame = bounds
        border.frame = bounds
        CATransaction.commit()
        pulse.frame = bounds
        let width = max(0, bounds.width - 32)
        let artist = ceil(artistLabel.font.lineHeight)
        let title = ceil(titleLabel.font.lineHeight)
        artistLabel.frame = CGRect(x: 16, y: bounds.height - 16 - artist, width: width, height: artist)
        titleLabel.frame = CGRect(x: 16, y: artistLabel.frame.minY - 4 - title, width: width, height: title)
        badge.frame = CGRect(x: bounds.width - 12 - badge.bounds.width, y: 12, width: badge.bounds.width, height: badge.bounds.height)
        rebuildAccessibility()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        task?.cancel()
        pulse.configure(tone: nil, cornerRadius: 12)
        pulse.isHidden = true
        onOpen = nil
    }

    private func rebuildAccessibility() {
        guard let offer else { return }
        let state = highlight.map { "\($0.label), " } ?? ""
        mainProxy.set(
            identifier: "fst.shop.external.\(offer.songId)",
            label: "\(offer.title), \(offer.artist), \(state)Open Official Item Shop", traits: .link, frame: contentView.bounds
        )
        mainProxy.onActivate = { [weak self] in self?.onOpen?() }
        if let highlight, !UIAccessibility.isVoiceOverRunning {
            badgeProxy.isHidden = false
            badgeProxy.set(
                identifier: highlight == .new ? "fst.shop.badge.new.\(offer.songId)" : "fst.shop.badge.leaving.\(offer.songId)",
                label: highlight.label, traits: .staticText, frame: badge.frame
            )
        } else {
            badgeProxy.isHidden = true
            badgeProxy.isAccessibilityElement = false
        }
    }
}

// MARK: - Shop filter sheet

/// The Filter Shop sheet (``ShopFilterSheet``): one switch per availability group and Reset.
final class UKShopFilterSheetController: UKModalListViewController {
    private var draft: ShopOfferFilter
    private let onApply: (ShopOfferFilter) -> Void

    init(applied: ShopOfferFilter, onApply: @escaping (ShopOfferFilter) -> Void) {
        draft = applied
        self.onApply = onApply
        super.init(nibName: nil, bundle: nil)
        listIdentifier = "fst.shop.filter.form"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func refresh() {
        super.refresh()
        onApply(draft)
    }

    override func build() {
        let rows = ShopAvailability.allCases.map { group in
            toggleRow(
                group.label, identifier: "fst.shop.filter.\(group.rawValue)", accessibilityHint: ShopFilterSheet.hint(group),
                isOn: { [unowned self] in draft.includes(group) },
                set: { [unowned self] in draft = draft.setting(group, included: $0) }
            )
        }
        addSection(
            "Availability", rows: rows,
            footer: "Turn a switch off to hide those offers. With every switch on, every offer shows."
        )
        addResetSection(
            title: "Reset Filter Settings",
            hint: "Restore all filter options to their defaults.",
            identifier: "fst.shop.filter.reset"
        ) { [unowned self] in
            draft = ShopOfferFilter()
        }
    }
}

// MARK: - Item Shop

/// The Item Shop page (``ShopScreen``): public Shop offers as song rows or a cover grid, with
/// Sort, Filter and the List/Grid switch, the loading, failed, empty and paused states, and the
/// official bag link on every offer.
final class UKShopViewController:
    UIViewController, UICollectionViewDelegate, UKPageToolsProviding, UKPageMenuProviding, UKScrollReflowSource {
    private let context: UKContext
    private let pushed: Bool
    private var session: FestivalSession { context.session }

    private struct Snapshot {
        let payload: ShopPayload
        let songsById: [String: Song]
        let songDetailsError: String?
        var catalogueObservation: Int?
    }

    private enum LoadState {
        case loading
        case loaded(Snapshot)
        case failed(ServiceIssue)
        var isLoading: Bool { if case .loading = self { true } else { false } }
    }

    private enum ShopSection: Hashable { case notices, offers }
    private enum ShopNoticeKind: Hashable, Sendable { case sortPaused, detailsError }
    private enum ShopItem: Hashable, Sendable {
        case notice(ShopNoticeKind), offer(String)

        var reflowIdentifier: String {
            switch self {
            case let .notice(kind): "notice:\(kind)"
            case let .offer(id): "offer:\(id)"
            }
        }
    }

    private struct OfferLayout: Equatable {
        let mode: ShopViewMode
        let width: CGFloat
        let columns: Int
        let accessibilitySize: Bool
        let fold: HingeColumnSpec?
    }

    private static let offerInset: CGFloat = 16
    private var state = LoadState.loading
    private var retryRevision = 0
    private var loadedKey: [Int]?
    private var syncObserver: UKSyncRefreshObserver?
    private var isVisible = false
    private var loadTask: Task<Void, Never>?
    private var loadGeneration = 0
    private var pendingRefreshReason: InPlaceRefreshReason = .userIntentChange
    private var offers: [ShopSong] = []
    private var disclosureItems: [(String, String, String?)] = []
    private var lastDisclosureKeys: [String] = []
    private var lastSyncToken: SyncRefreshToken?
    private var lastSortChoice: ShopSortChoice?
    private var lastOfferFilter: ShopOfferFilter?
    private var deferredBackgroundRecompute = false
    private var deferredRecomputeTask: Task<Void, Never>?
    private var reflowSettleObserver: NSObjectProtocol?
    private var statusView: UIView?
    private var tools: [UKPageTool] = []
    private var toolsToken: [String] = []
    private var lastOfferLayout: OfferLayout?
    private var lastItems: [String] = []
    private let entranceScope = FestivalFadeInScope()
    private var entranceSettleTask: Task<Void, Never>?
    private var offerEntrances: [UICollectionViewCell: Task<Void, Never>] = [:]
    private var enteredOffers: Set<String> = []
    private var accessibilityObserver: UKAccessibilityObserver?
    private var pageTopScrollEdge: UKScrollEdge?
    private weak var registeredContentScrollView: UIScrollView?
    private let observations = UKObservationBag()
    nonisolated(unsafe) private var defaultsObserver: NSObjectProtocol?
    private lazy var collectionView = UKScrollReflowCollectionView(
        frame: .zero, collectionViewLayout: makeLayout()
    )
    private let rowHeightMeasurer = UKSongRowHeightMeasurer()
    private var dataSource: UICollectionViewDiffableDataSource<ShopSection, ShopItem>!
    private var gate: UKReloadGate!
    private lazy var chromeGate = UKChromeRevealGate(owner: self)

    init(context: UKContext, pushed: Bool) {
        self.context = context
        self.pushed = pushed
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) } }

    // MARK: Settings

    private var defaults: UserDefaults { .standard }
    private var preferences: PagePreferenceStore { PagePreferenceStore(defaults: defaults) }
    /// A saved Boolean read like `@AppStorage` (a launch argument `-key YES` is a string).
    private func boolSetting(_ key: String) -> Bool { defaults.object(forKey: key) == nil ? false : defaults.bool(forKey: key) }
    private var preferredMode: ShopViewMode {
        ShopViewMode(rawValue: preferences.value(PagePreferences.shopViewMode)) ?? .grid
    }
    private var hideShop: Bool { boolSetting("fst.settings.hideShop") }
    private var disableHighlights: Bool { boolSetting("fst.settings.disableShopHighlighting") }
    private var isAX: Bool { traitCollection.preferredContentSizeCategory.isAccessibilityCategory }
    private var viewMode: ShopViewMode { traitCollection.horizontalSizeClass == .compact || isAX ? .list : preferredMode }
    private var showsViewToggle: Bool { traitCollection.horizontalSizeClass != .compact && !isAX }
    private var appliedFilter: ShopOfferFilter {
        preferences.value(PagePreferences.shopOfferFilter)
    }
    private var appliedSort: ShopSortChoice {
        preferences.value(PagePreferences.shopSort)
    }
    private var listColumns: Int { isAX ? 1 : WideColumns.count(layout: ukLayout) }

    /// Validated catalogue rows that match both the loaded Shop feed and the session's
    /// current publication; empty on mismatch so Shop badges never combine with stale rows.
    private func coherentSongs(for snapshot: Snapshot) -> [String: Song] {
        let isLocal = snapshot.payload.isStale && session.committedCatalog?.isStale == true
        guard snapshot.songDetailsError == nil,
              let catalogueObservation = snapshot.catalogueObservation,
              SongShopPublicationPolicy.matchesRetained(
                  catalogue: catalogueObservation,
                  shop: snapshot.payload.observedPublicationId,
                  current: session.publicationId,
                  committedCatalogue: session.committedCatalog?.observedPublicationId,
                  sourceIsLocal: isLocal
              ) else { return [:] }
        return snapshot.songsById
    }

    private var isUserInteractingWithShop: Bool {
        collectionView.isTracking
            || collectionView.isDragging
            || collectionView.isDecelerating
            || collectionView.ukScrollReflowIsActive
            || presentedViewController != nil
    }

    private func displayedOffers(_ snapshot: Snapshot) -> ShopOfferSort.Result {
        let isLocal = snapshot.payload.isStale && session.committedCatalog?.isStale == true
        return ShopOfferSort.sorted(
            appliedFilter.filtered(snapshot.payload.sortedSongs), by: appliedSort,
            durations: ShopOfferSort.durations(
                catalogue: snapshot.songDetailsError == nil ? snapshot.songsById : nil,
                catalogueObservation: snapshot.catalogueObservation,
                shopObservation: snapshot.payload.observedPublicationId,
                currentObservation: session.publicationId,
                committedCatalogue: session.committedCatalog?.observedPublicationId,
                sourceIsLocal: isLocal
            )
        )
    }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = .clear
        view.accessibilityIdentifier = "fst.shop.page"
        ukSetPageTitle("Item Shop", role: .root)
        if pushed { ukInstallAccountItems() }
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        collectionView.ukScrollsOnlyWhenOverflowing()
        collectionView.accessibilityIdentifier = "fst.shop.list"
        bindContentScrollView(collectionView)
        configureDataSource()
        gate = UKReloadGate(key: "offers", isLoading: true, spinnerLabel: "Loading Item Shop")
        gate.onReveal = { [weak self] in self?.revealOffers() }
        gate.spinnerHingeProvider = { [weak self] in self?.ukLayout.splitHinge }
        gate.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(gate)
        NSLayoutConstraint.activate([
            gate.leadingAnchor.constraint(equalTo: view.leadingAnchor), gate.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            gate.topAnchor.constraint(equalTo: view.topAnchor), gate.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        gate.contentView.addSubview(collectionView)
        collectionView.frame = gate.contentView.bounds
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        entranceScope.close()
        accessibilityObserver = UKAccessibilityObserver { [weak self] in
            if UKAccessibility.reduceMotion { self?.stopOfferEntrances() }
        }
        observations.observe { [weak self] in
            guard let self else { return }
            _ = context.shell?.layout
            recompute()
        }
        syncObserver = UKSyncRefreshObserver(session: session, domains: [.shop, .songs, .publication, .offlineData], view: view) { [weak self] in
            guard let self else { return }
            self.startLoad(force: false, background: true)
        }
        reflowSettleObserver = collectionView.ukScrollReflowOnSettle { [weak self] in
            self?.flushDeferredBackgroundRecomputeIfSettled()
        }
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UKSettings.didChange, object: nil, queue: .main
        ) { [weak self] _ in
            // Text layout can register system defaults during a diffable snapshot apply.
            Task { @MainActor [weak self] in self?.recompute() }
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        isVisible = true
        syncObserver?.viewWillAppear()
        UKRefreshCommands.shared.register(self) { [weak self] in self?.retryRevision += 1; self?.startLoad(force: true) }
        startLoad(force: false)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        syncObserver?.viewDidAppear()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isVisible = false
        deferredRecomputeTask?.cancel()
        deferredRecomputeTask = nil
        deferredBackgroundRecompute = false
        UKRefreshCommands.shared.unregister(self)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if lastOfferLayout != offerLayout { recompute() }
        updateScrollRoomProbe()
    }

    func ukScrollReflowPosition(in scrollView: UIScrollView) -> UKScrollReflowPosition? {
        guard let collection = scrollView as? UICollectionView else { return nil }
        let top = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        let bottom = top + scrollView.bounds.height
            - scrollView.adjustedContentInset.top - scrollView.adjustedContentInset.bottom
        let visible = collection.indexPathsForVisibleItems.compactMap {
            indexPath -> (String, CGRect)? in
            guard let item = dataSource?.itemIdentifier(for: indexPath),
                  let frame = collection.layoutAttributesForItem(at: indexPath)?.frame,
                  frame.maxY > top, frame.minY < bottom else { return nil }
            let identifier = switch item {
            case let .notice(kind): "notice:\(kind)"
            case let .offer(id): "offer:\(id)"
            }
            return (identifier, frame)
        }.sorted {
            if abs($0.1.minY - $1.1.minY) < 0.5 { return $0.1.minX < $1.1.minX }
            return $0.1.minY < $1.1.minY
        }
        guard let leading = visible.first else { return nil }
        return UKScrollReflowPosition(
            anchor: UKScrollReflowAnchor(identifier: leading.0),
            viewportY: leading.1.minY - top
        )
    }

    func ukScrollReflowFrame(
        for anchor: UKScrollReflowAnchor, in scrollView: UIScrollView
    ) -> CGRect? {
        guard let collection = scrollView as? UICollectionView,
              let dataSource,
              let item = dataSource.snapshot().itemIdentifiers.first(where: {
                  switch $0 {
                  case let .notice(kind): anchor.identifier == "notice:\(kind)"
                  case let .offer(id): anchor.identifier == "offer:\(id)"
                  }
              }),
              let indexPath = dataSource.indexPath(for: item) else { return nil }
        return collection.layoutAttributesForItem(at: indexPath)?.frame
    }

    // MARK: Load

    private func startLoad(force: Bool, background: Bool = false) {
        guard isVisible else { return }
        let key = [retryRevision]
        let token = session.syncToken(for: [.shop, .songs, .publication, .offlineData])
        if !force, case .loaded = state, loadedKey == key,
           !background || lastSyncToken == token { return }
        loadTask?.cancel()
        loadGeneration += 1
        let generation = loadGeneration
        if background { lastSyncToken = token }
        loadTask = Task { @MainActor [weak self] in
            await self?.load(key: key, background: background, generation: generation)
        }
    }

    private func load(key: [Int], background: Bool, generation: Int) async {
        if !background {
            stopOfferEntrances()
            state = .loading
            pendingRefreshReason = .userIntentChange
            recompute()
        }
        do {
            try session.requireOnline(.shop)
            let feed = try await session.shop()
            try Task.checkCancellation()
            guard loadGeneration == generation else { return }
            if feed.sortedSongs.isEmpty {
                state = .loaded(Snapshot(payload: feed, songsById: [:], songDetailsError: nil))
                loadedKey = key
                pendingRefreshReason = background ? .backgroundSync : .userIntentChange
                recompute()
                return
            }
            let first = ShopOfferSort.sorted(appliedFilter.filtered(feed.sortedSongs), by: appliedSort, durations: nil).offers
            let paths = viewMode == .list
                ? ShopArtworkPrimePolicy.paths(for: first, limit: ShopArtworkPrimePolicy.limit(columns: listColumns)) : []
            async let primed: Void = primeArtwork(paths)
            var songsById: [String: Song] = [:]
            var detailsError: String?
            var observed: Int?
            do {
                // A sync notice can restart the first load as a background one: what counts is that nothing is shown yet.
                let catalog = state.isLoading ? try await session.settledCatalog() : try await session.catalog()
                try Task.checkCancellation()
                observed = catalog.observedPublicationId
                if SongShopPublicationPolicy.matches(
                    catalogue: catalog.observedPublicationId,
                    shop: feed.observedPublicationId,
                    current: session.publicationId
                ) {
                    songsById = Dictionary(catalog.catalog.songs.map { ($0.songId, $0) }, uniquingKeysWith: { first, _ in first })
                } else {
                    detailsError = "Waiting for the catalogue to match the current Item Shop publication."
                }
            } catch is CancellationError {
                return
            } catch let error as URLError where error.code == .cancelled {
                return
            } catch {
                detailsError = error.localizedDescription
            }
            await primed
            guard !Task.isCancelled, loadGeneration == generation else { return }
            state = .loaded(Snapshot(payload: feed, songsById: songsById, songDetailsError: detailsError, catalogueObservation: observed))
            loadedKey = key
            pendingRefreshReason = background ? .backgroundSync : .userIntentChange
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch {
            guard !Task.isCancelled, loadGeneration == generation else { return }
            if background, case .loaded = state { return }
            state = .failed(ServiceIssue(error))
            pendingRefreshReason = background ? .backgroundSync : .userIntentChange
        }
        recompute()
    }

    private func primeArtwork(_ paths: [String]) async {
        guard !paths.isEmpty else { return }
        let session = session
        let maxPixels = Int(ShopRowMetrics.art * 3)
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                await withTaskGroup(of: Void.self) { downloads in
                    for raw in paths {
                        downloads.addTask {
                            _ = try? await session.preparedArtwork(
                                raw: raw, maxPixels: maxPixels, scope: .backdrop
                            )
                        }
                    }
                    await downloads.waitForAll()
                }
            }
            group.addTask { try? await Task.sleep(for: ShopArtworkPrimePolicy.timeout) }
            await group.next()
            group.cancelAll()
        }
    }

    // MARK: Layout

    /// Use the same visible span as the scroll layout, with the rail and offer margins removed.
    private var offerLayout: OfferLayout {
        let frame = collectionView.safeAreaLayoutGuide.layoutFrame.insetBy(dx: Self.offerInset, dy: 0)
        let mode = viewMode
        let grid = mode == .grid
        let columns = grid ? ShopGridPolicy.columnCount(width: frame.width, layout: ukLayout) : listColumns
        let spacing = grid ? ShopGridPolicy.spacing : WideColumns.spacing
        let fold = columns > 1 ? UKHinge.band(in: collectionView, layout: ukLayout, gutter: spacing, contentFrame: frame).map {
            HingeColumns.spec(
                band: $0, spacing: spacing, perSide: grid ? .fit(minimum: ShopGridPolicy.minimumFoldCardWidth) : .columns(1)
            )
        } : nil
        return OfferLayout(mode: mode, width: frame.width, columns: columns, accessibilitySize: isAX, fold: fold)
    }

    private func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { [weak self] index, _ in
            guard let self else { return nil }
            let ids = self.dataSource?.snapshot().sectionIdentifiers ?? []
            let id = ids.indices.contains(index) ? ids[index] : .offers
            let full = NSCollectionLayoutDimension.fractionalWidth(1)
            if id == .notices {
                let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: full, heightDimension: .estimated(60)))
                let group = NSCollectionLayoutGroup.vertical(layoutSize: .init(widthDimension: full, heightDimension: .estimated(60)), subitems: [item])
                let section = NSCollectionLayoutSection(group: group)
                section.interGroupSpacing = 8
                section.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 16, bottom: 4, trailing: 16)
                return section
            }
            let layout = self.offerLayout
            let grid = layout.mode == .grid
            let height: NSCollectionLayoutDimension = grid
                ? .fractionalWidth(1 / CGFloat(layout.columns))
                : .estimated(self.estimatedOfferHeight(layout))
            let gutter = grid ? ShopGridPolicy.spacing : WideColumns.spacing
            let group: NSCollectionLayoutGroup
            if let fold = layout.fold, grid {
                let widths = fold.widths
                let offsets = fold.offsets
                let rowHeight = max(fold.leadingColumnWidth, fold.trailingColumnWidth)
                group = .custom(layoutSize: .init(widthDimension: full, heightDimension: .absolute(rowHeight))) { _ in
                    zip(offsets, widths).map { x, width in
                        NSCollectionLayoutGroupCustomItem(frame: CGRect(x: x, y: 0, width: width, height: width))
                    }
                }
            } else if let fold = layout.fold {
                let items = fold.widths.map {
                    NSCollectionLayoutItem(layoutSize: .init(widthDimension: .absolute($0), heightDimension: height))
                }
                group = .horizontal(layoutSize: .init(widthDimension: full, heightDimension: height), subitems: items)
                group.interItemSpacing = .fixed(fold.gap)
            } else {
                let width = NSCollectionLayoutDimension.fractionalWidth(1 / CGFloat(layout.columns))
                let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: width, heightDimension: height))
                group = .horizontal(
                    layoutSize: .init(widthDimension: full, heightDimension: height), repeatingSubitem: item, count: layout.columns
                )
                group.interItemSpacing = .fixed(gutter)
            }
            let section = NSCollectionLayoutSection(group: group)
            section.interGroupSpacing = grid ? ShopGridPolicy.spacing : 6
            section.contentInsets = NSDirectionalEdgeInsets(
                top: grid ? 12 : 8, leading: Self.offerInset, bottom: BottomChromeSpacing.pageEndGap, trailing: Self.offerInset
            )
            return section
        }
    }

    private func configureDataSource() {
        let rowRegistration = UICollectionView.CellRegistration<UKSongRowCell, String> { [weak self] cell, indexPath, id in
            self?.configureRow(cell, songId: id, index: indexPath.item)
        }
        let gridRegistration = UICollectionView.CellRegistration<UKShopGridCell, String> { [weak self] cell, _, id in self?.configureGrid(cell, songId: id) }
        let noticeRegistration = UICollectionView.CellRegistration<UKSongsNoticeCell, ShopNoticeKind> { [weak self] cell, _, kind in
            let index = kind == .sortPaused ? 0 : (self?.disclosureItems.count == 2 ? 1 : 0)
            guard let self, self.disclosureItems.indices.contains(index) else { return }
            let item = self.disclosureItems[index]
            let view = UKFreshnessDisclosureView(message: item.0, symbol: item.1)
            view.accessibilityIdentifier = item.2
            cell.host(view)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { [weak self] collection, indexPath, item in
            switch item {
            case let .notice(kind): return collection.dequeueConfiguredReusableCell(using: noticeRegistration, for: indexPath, item: kind)
            case let .offer(id):
                if self?.viewMode == .grid { return collection.dequeueConfiguredReusableCell(using: gridRegistration, for: indexPath, item: id) }
                return collection.dequeueConfiguredReusableCell(using: rowRegistration, for: indexPath, item: id)
            }
        }
    }

    // MARK: Cells

    private var snapshotValue: Snapshot? { if case let .loaded(snapshot) = state { snapshot } else { nil } }

    private func estimatedOfferHeight(_ layout: OfferLayout) -> CGFloat {
        guard let snapshot = snapshotValue, let offer = offers.first else { return 72 }
        let row = ShopRowPolicy.row(
            for: offer, catalogue: coherentSongs(for: snapshot),
            hidden: hideShop, highlightingDisabled: disableHighlights, reservesBag: !isAX
        )
        var input = UKSongRowInput(song: row.song, instrument: nil, session: session)
        input.highContrast = UKAccessibility.moreContrast || traitCollection.accessibilityContrast == .high
        input.shopOffer = row.decoration
        input.fieldOrder = UKSettings.songRowMetadataOrder()
        let columns = CGFloat(layout.columns)
        let widths = layout.fold?.widths
            ?? [(layout.width - (columns - 1) * WideColumns.spacing) / columns]
        let heights = widths.filter { $0 > 0 }.map {
            rowHeightMeasurer.height(
                input: input, width: $0, traits: traitCollection, shopLinkBelow: isAX
            )
        }
        return heights.max() ?? 72
    }

    private func configureRow(_ cell: UKSongRowCell, songId: String, index: Int) {
        guard let snapshot = snapshotValue, let offer = offers.first(where: { $0.songId == songId }) else { return }
        let large = isAX
        let row = ShopRowPolicy.row(
            for: offer, catalogue: coherentSongs(for: snapshot), hidden: hideShop, highlightingDisabled: disableHighlights, reservesBag: !large
        )
        var input = UKSongRowInput(song: row.song, instrument: nil, session: session)
        input.highContrast = UKAccessibility.moreContrast || traitCollection.accessibilityContrast == .high
        input.shopOffer = row.decoration
        input.fieldOrder = UKSettings.songRowMetadataOrder()
        let layout = offerLayout
        let widths = layout.fold?.widths
        let columns = CGFloat(layout.columns)
        let width = widths.map { $0[index % $0.count] } ?? (layout.width - (columns - 1) * WideColumns.spacing) / columns
        cell.configure(input, width: width, traits: collectionView.traitCollection)
        cell.rowOpens = row.detailSong != nil
        cell.rowIdentifierOverride = row.detailSong != nil ? "fst.shop.song.\(offer.songId)" : "fst.shop.row.\(offer.songId)"
        let songId = offer.songId
        cell.onOpen = { [weak self] in
            guard let self, let snapshot = self.snapshotValue,
                  let detail = self.coherentSongs(for: snapshot)[songId] else { return }
            self.context.navigator?.push(.songDetail(detail))
        }
        let url = offer.shopUrl
        cell.shopLink = UKSongRowCell.ShopLink(
            label: "\(offer.title), Open Official Item Shop", identifier: "fst.shop.external.\(offer.songId)",
            action: { [weak self] in self?.presentShop(url) }, below: large
        )
    }

    private func configureGrid(_ cell: UKShopGridCell, songId: String) {
        guard let offer = offers.first(where: { $0.songId == songId }) else { return }
        let highlight = ShopPresentationPolicy.highlight(for: offer, hidden: hideShop, highlightingDisabled: disableHighlights)
        cell.configure(offer: offer, highlight: highlight, session: session)
        let url = offer.shopUrl
        cell.onOpen = { [weak self] in self?.presentShop(url) }
    }

    private func presentShop(_ url: URL) {
        UKOfficialShopBrowser.present(url, from: self)
    }

    // MARK: Offer entrances

    /// Start the shared stagger only when the gate reveals a ready list or grid.
    private func revealOffers() {
        chromeGate.revealIfReady(snapshotValue != nil)
        stopOfferEntrances()
        guard !offers.isEmpty, UKFadeIn.isEnabled, !UKAccessibility.reduceMotion else { return }
        enteredOffers.removeAll()
        entranceScope.noteContentOffset(collectionView.contentOffset.y)
        entranceScope.reset()
        // Every offer on screen gets its own step, in any window, orientation or column count.
        collectionView.layoutIfNeeded()
        let lastVisible = collectionView.indexPathsForVisibleItems
            .filter { if case .offer? = dataSource.itemIdentifier(for: $0) { true } else { false } }
            .map(\.item).max()
        entranceScope.stagger = FestivalStagger(visibleCount: (lastVisible ?? -1) + 1)
        for cell in collectionView.visibleCells {
            guard let indexPath = collectionView.indexPath(for: cell) else { continue }
            enterOffer(cell, at: indexPath)
        }
        let count = offers.count
        let stagger = entranceScope.stagger
        entranceSettleTask = Task { [weak self] in
            await FadeStagger.settle(afterRevealing: count, stagger: stagger) { self?.entranceScope.close() }
        }
    }

    /// Play an offer's entrance once per reveal, in displayed order.
    private func enterOffer(_ cell: UICollectionViewCell, at indexPath: IndexPath) {
        guard entranceScope.isOpen, case let .offer(id)? = dataSource.itemIdentifier(for: indexPath),
              enteredOffers.insert(id).inserted,
              let task = UKFadeIn.scopedEntrance(cell.contentView, index: indexPath.item, scope: entranceScope)
        else { return }
        offerEntrances[cell] = task
    }

    private func stopOfferEntrances() {
        entranceSettleTask?.cancel()
        entranceScope.close()
        for cell in Array(offerEntrances.keys) { finishOfferEntrance(cell) }
    }

    private func finishOfferEntrance(_ cell: UICollectionViewCell) {
        guard let task = offerEntrances.removeValue(forKey: cell) else { return }
        task.cancel()
        cell.contentView.layer.removeAllAnimations()
        cell.contentView.alpha = 1
        cell.contentView.transform = .identity
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        enterOffer(cell, at: indexPath)
    }

    func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        finishOfferEntrance(cell)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        updateScrollRoomProbe()
        guard scrollView.isDragging || scrollView.isDecelerating else { return }
        entranceScope.noteContentOffset(scrollView.contentOffset.y)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { flushDeferredBackgroundRecomputeIfSettled() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        flushDeferredBackgroundRecomputeIfSettled()
    }

    private func beginDeferredBackgroundRecomputeWait() {
        deferredRecomputeTask?.cancel()
        deferredRecomputeTask = Task { @MainActor [weak self] in
            var settledPolls = 0
            while !Task.isCancelled, let self {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled else { return }
                if self.isUserInteractingWithShop {
                    settledPolls = 0
                } else {
                    settledPolls += 1
                }
                if settledPolls >= 2 { break }
            }
            guard !Task.isCancelled, let self, self.isVisible, self.deferredBackgroundRecompute else { return }
            self.deferredRecomputeTask = nil
            self.deferredBackgroundRecompute = false
            self.pendingRefreshReason = .backgroundSync
            self.recompute()
        }
    }

    private func flushDeferredBackgroundRecomputeIfSettled() {
        guard deferredBackgroundRecompute, isVisible, !isUserInteractingWithShop else { return }
        beginDeferredBackgroundRecomputeWait()
    }

    /// Gives the short Shop fixture a measured scroll range for mode-reset journeys.
    private func updateScrollRoomProbe() {
        #if DEBUG
        guard ProcessInfo.processInfo.environment["FST_UI_TEST_SHOP_SCROLL_ROOM"] == "1" else { return }
        let minimumRange: CGFloat = 320
        let bottom = max(640, collectionView.bounds.height + minimumRange)
        if abs(collectionView.contentInset.bottom - bottom) > 0.5 {
            collectionView.contentInset.bottom = bottom
        }
        let inset = collectionView.adjustedContentInset.top
        let minimum = -inset
        let maximum = max(
            minimum,
            collectionView.contentSize.height - collectionView.bounds.height
                + collectionView.adjustedContentInset.bottom
        )
        let rawOffset = collectionView.contentOffset.y
        let offset = rawOffset - minimum
        let range = maximum - minimum
        collectionView.accessibilityValue = String(
            format: "inset=%.1f;rawOffset=%.1f;offset=%.1f;max=%.1f;range=%.1f;mode=%@",
            inset, rawOffset, offset, range, range, viewMode.rawValue
        )
        #endif
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard case let .offer(id)? = dataSource.itemIdentifier(for: indexPath), let offer = offers.first(where: { $0.songId == id }),
              let snapshot = snapshotValue else { return }
        if viewMode == .grid {
            presentShop(offer.shopUrl)
        } else if let song = coherentSongs(for: snapshot)[offer.songId] {
            context.navigator?.push(.songDetail(song))
        }
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        guard viewMode == .grid, case let .offer(id)? = dataSource.itemIdentifier(for: indexPath),
              let offer = offers.first(where: { $0.songId == id }) else { return nil }
        let songId = offer.songId
        let hasCoherentSong = snapshotValue.flatMap { coherentSongs(for: $0)[songId] } != nil
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            var actions: [UIMenuElement] = []
            if hasCoherentSong {
                actions.append(UIAction(title: "View Song Details", image: UIImage(systemName: "music.note")) { [weak self] _ in
                    guard let self, let snapshot = self.snapshotValue,
                          let current = self.coherentSongs(for: snapshot)[songId] else { return }
                    self.context.navigator?.push(.songDetail(current))
                })
            }
            actions.append(UIAction(title: "Open Official Item Shop", image: UIImage(systemName: "bag")) { [weak self] _ in
                self?.presentShop(offer.shopUrl)
            })
            return UIMenu(children: actions)
        }
    }

    // MARK: Recompute

    private func recompute() {
        guard isViewLoaded, dataSource != nil else { return }
        if pendingRefreshReason == .backgroundSync, isUserInteractingWithShop {
            deferredBackgroundRecompute = true
            beginDeferredBackgroundRecomputeWait()
            return
        }
        deferredBackgroundRecompute = false
        deferredRecomputeTask?.cancel()
        deferredRecomputeTask = nil
        bindContentScrollView(collectionView)
        let layout = offerLayout
        let modeChanged = layout.mode != lastOfferLayout?.mode
        if modeChanged { stopOfferEntrances() }
        let preHideFocusedItem: ShopItem? = !collectionView.isHidden
            ? UKInPlaceRefresh.focusedIndexPath(in: collectionView).flatMap { dataSource.itemIdentifier(for: $0) }
            : nil
        statusView?.removeFromSuperview()
        statusView = nil
        disclosureItems = []
        offers = []
        var snapshot = NSDiffableDataSourceSnapshot<ShopSection, ShopItem>()
        switch state {
        case .loading:
            collectionView.isHidden = true
        case let .failed(issue):
            collectionView.isHidden = true
            install(UKServiceStatusView(issue, title: "Item Shop unavailable", retry: { [weak self] in
                self?.retryRevision += 1
                self?.startLoad(force: true)
            }, navigator: context.navigator))
        case let .loaded(loaded):
            let result = displayedOffers(loaded)
            offers = result.offers
            if result.paused { disclosureItems.append((ShopScreen.sortPausedMessage, "arrow.up.arrow.down", "fst.shop.sort-paused")) }
            if let error = loaded.songDetailsError {
                disclosureItems.append(("Song details unavailable: \(error)", "exclamationmark.triangle", "fst.shop.song-details-error"))
            } else if loaded.catalogueObservation != nil, coherentSongs(for: loaded).isEmpty,
                      !loaded.songsById.isEmpty {
                disclosureItems.append((
                    "Song details unavailable: Waiting for the catalogue to match the current Item Shop publication.",
                    "exclamationmark.triangle",
                    "fst.shop.song-details-error"
                ))
            }
            if loaded.payload.sortedSongs.isEmpty {
                collectionView.isHidden = true
                install(UKEmptyStateView(ShopEmptyCopy.emptyTitle, systemImage: "bag", subtitle: ShopEmptyCopy.emptySubtitle, identifier: "fst.shop.empty"))
            } else if offers.isEmpty {
                collectionView.isHidden = true
                let empty = UKEmptyStateView(
                    ShopEmptyCopy.filteredTitle, systemImage: "line.3.horizontal.decrease", subtitle: ShopEmptyCopy.filteredSubtitle,
                    identifier: "fst.shop.filter-empty"
                )
                if disclosureItems.isEmpty {
                    install(empty)
                } else {
                    let notices = UIStackView(arrangedSubviews: disclosureItems.map { item in
                        let view = UKFreshnessDisclosureView(message: item.0, symbol: item.1)
                        view.accessibilityIdentifier = item.2
                        return view
                    })
                    notices.axis = .vertical
                    notices.spacing = 8
                    notices.isLayoutMarginsRelativeArrangement = true
                    notices.insetsLayoutMarginsFromSafeArea = false
                    notices.directionalLayoutMargins = .init(top: 0, leading: 16, bottom: 0, trailing: 16)
                    let stack = UIStackView(arrangedSubviews: [notices, empty])
                    stack.axis = .vertical
                    install(stack)
                }
            } else {
                collectionView.isHidden = false
                if !disclosureItems.isEmpty {
                    snapshot.appendSections([.notices])
                    snapshot.appendItems(disclosureItems.map { item in
                        .notice(item.2 == "fst.shop.sort-paused" ? .sortPaused : .detailsError)
                    }, toSection: .notices)
                }
                snapshot.appendSections([.offers])
                snapshot.appendItems(offers.map { .offer($0.songId) }, toSection: .offers)
            }
        }
        let items = snapshot.itemIdentifiers.map { "\($0)" } + disclosureItems.map(\.0)
        let disclosureKeys = disclosureItems.map { "\($0.0)|\($0.1)|\($0.2 ?? "")" }
        let disclosuresChanged = disclosureKeys != lastDisclosureKeys
        let sortOrFilterChanged = (lastSortChoice != nil && lastSortChoice != appliedSort)
            || (lastOfferFilter != nil && lastOfferFilter != appliedFilter)
        let scrollToTopIntent = modeChanged || sortOrFilterChanged
        let reason = pendingRefreshReason
        pendingRefreshReason = .userIntentChange
        if scrollToTopIntent { collectionView.ukScrollReflowIntentDidChange() }
        if layout != lastOfferLayout || items != lastItems {
            let reordered = items != lastItems
            let oldSnapshot = dataSource.snapshot()
            let oldItems = oldSnapshot.itemIdentifiers
            let newItems = snapshot.itemIdentifiers
            let retained = Set(oldItems)
            let visibleItems: [ShopItem] = collectionView.indexPathsForVisibleItems
                .sorted()
                .compactMap { dataSource.itemIdentifier(for: $0) }
            let focusedItem = preHideFocusedItem ?? UKInPlaceRefresh.focusedIndexPath(in: collectionView)
                .flatMap { dataSource.itemIdentifier(for: $0) }
            let leading = ukScrollReflowPosition(in: collectionView)?.anchor.identifier
            let anchor = oldItems.first(where: { $0.reflowIdentifier == leading }) ?? visibleItems.first
            let reconfiguredItems = newItems.filter { item in
                guard retained.contains(item) else { return false }
                if modeChanged, case .offer = item { return false }
                if case .notice = item { return disclosuresChanged || layout != lastOfferLayout }
                return true
            }
            let plan = InPlaceDiffPlan(
                old: oldItems, new: newItems, visible: visibleItems,
                anchor: anchor, reconfigured: Set(reconfiguredItems)
            )
            let preOffset = collectionView.contentOffset.y
            let preMinOffset = -collectionView.adjustedContentInset.top
            let wasAtTop = preOffset <= preMinOffset + 0.5
            let capturedViewportY: CGFloat? = plan.survivingAnchor.flatMap { item in
                guard let path = dataSource.indexPath(for: item),
                      let attrs = collectionView.layoutAttributesForItem(at: path) else { return nil }
                return attrs.frame.minY - preOffset
            }
            if modeChanged {
                // The same offer uses a different cell and action when List becomes Grid.
                snapshot.reloadItems(snapshot.itemIdentifiers.filter {
                    if case .offer = $0 { return retained.contains($0) }
                    return false
                })
            }
            if !reconfiguredItems.isEmpty {
                snapshot.reconfigureItems(reconfiguredItems)
            }
            let refitsHinge = !reordered && !modeChanged && lastOfferLayout?.columns == layout.columns
                && lastOfferLayout?.fold != layout.fold
            lastOfferLayout = layout
            lastItems = items
            if refitsHinge {
                collectionView.refitHorizontalColumns(animated: true)
            } else {
                let motion = InPlaceRefreshMotion.resolve(
                    reason: reason, hasLoadedContent: !oldItems.isEmpty,
                    reduceMotion: UKAccessibility.reduceMotion,
                    stillBackground: DebugAnimationOverride.stillBackground,
                    keepFades: DebugAnimationOverride.keepFades,
                    fadeInEnabled: UKFadeIn.isEnabled
                )
                let animatedDiff = reason == .backgroundSync && !scrollToTopIntent && !modeChanged
                    && !oldItems.isEmpty && plan.animatesStructure
                    && motion.animatesDifferences && !UIAccessibility.isVoiceOverRunning
                if animatedDiff {
                    UKInPlaceRefresh.reconcile {
                        dataSource.apply(snapshot, animatingDifferences: true)
                    }
                } else {
                    collectionView.collectionViewLayout.invalidateLayout()
                    UKInPlaceRefresh.reconcile {
                        UIView.performWithoutAnimation {
                            dataSource.apply(snapshot, animatingDifferences: false)
                            collectionView.layoutIfNeeded()
                            if reason == .backgroundSync, !scrollToTopIntent, !oldItems.isEmpty,
                               let capturedViewportY, let anchorItem = plan.survivingAnchor,
                               let path = dataSource.indexPath(for: anchorItem),
                               let currentFrameMinY = collectionView.layoutAttributesForItem(at: path)?.frame.minY {
                                let postOffset = collectionView.contentOffset.y
                                let postMinOffset = -collectionView.adjustedContentInset.top
                                let postMaxOffset = max(
                                    postMinOffset,
                                    collectionView.contentSize.height - collectionView.bounds.height
                                        + collectionView.adjustedContentInset.bottom
                                )
                                let currentViewportY = currentFrameMinY - postOffset
                                collectionView.contentOffset.y = plan.clampedTargetOffset(
                                    capturedViewportY: capturedViewportY, currentViewportY: currentViewportY,
                                    currentOffset: postOffset, minOffset: postMinOffset,
                                    maxOffset: postMaxOffset, wasAtTop: wasAtTop
                                )
                            }
                        }
                    }
                }
                UKInPlaceRefresh.postFocusFallbackIfDeleted(
                    focus: focusedItem, old: oldItems, new: newItems,
                    viewForItem: { [weak self] item in
                        guard let self, let path = self.dataSource.indexPath(for: item) else { return nil }
                        return self.collectionView.cellForItem(at: path)
                    },
                    emptyFallbackView: { [weak self] in
                        guard let self else { return nil }
                        return self.collectionView.isHidden ? (self.statusView ?? self.view) : self.collectionView
                    }
                )
            }
        } else if !snapshot.itemIdentifiers.isEmpty {
            var current = dataSource.snapshot()
            current.reconfigureItems(current.itemIdentifiers)
            UKInPlaceRefresh.reconcile { dataSource.apply(current, animatingDifferences: false) }
        }
        if scrollToTopIntent, !collectionView.isHidden,
           collectionView.contentOffset.y > -collectionView.adjustedContentInset.top {
            UIView.performWithoutAnimation {
                collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: false)
            }
            entranceScope.noteContentOffset(collectionView.contentOffset.y)
        }
        lastDisclosureKeys = disclosureKeys
        lastSortChoice = appliedSort
        lastOfferFilter = appliedFilter
        gate.update(key: "offers", isLoading: state.isLoading)
        if gate.showsContent {
            chromeGate.revealIfReady(snapshotValue != nil)
        }
        updateTools()
    }

    private func install(_ content: UIView) {
        content.translatesAutoresizingMaskIntoConstraints = false
        gate.contentView.addSubview(content)
        let body = gate.contentView.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: body.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: body.trailingAnchor),
            content.topAnchor.constraint(equalTo: body.topAnchor),
            content.bottomAnchor.constraint(equalTo: body.bottomAnchor),
        ])
        statusView = content
        gate.contentView.layoutIfNeeded()
        bindContentScrollView(UKPageScrollViewport.scrollingDescendant(in: content))
    }

    /// Keeps the native bar and soft edge attached to the page's active scroller.
    ///
    /// - Parameter scrollView: The loaded collection or a scrolling state replacement.
    private func bindContentScrollView(_ scrollView: UIScrollView?) {
        guard scrollView !== registeredContentScrollView
            || (scrollView == nil && pageTopScrollEdge != nil) else { return }
        registeredContentScrollView = scrollView
        pageTopScrollEdge = nil
        setContentScrollView(scrollView, for: .top)
        ukRegisterScrollReflow(scrollView, source: self)
        if let scrollView {
            pageTopScrollEdge = UKScrollEdge(scrollView: scrollView)
        }
        ukPageScrollViewDidChange()
    }

    // MARK: Tools

    var ukChromeRevealGate: UKChromeRevealGate? { chromeGate }
    var ukPageTools: [UKPageTool] { tools }

    func populatePageMenu(_ state: inout PageToolMenuState) {
        var commands = PageMenuCommands(
            sort: { [weak self] in self?.presentSort() },
            filter: { [weak self] in self?.presentFilter() }
        )
        if showsViewToggle {
            commands.layout = PageMenuLayoutChoice(isGrid: viewMode == .grid) { [weak self] grid in
                self?.selectViewMode(grid ? .grid : .list)
            }
        }
        state.page = commands
    }

    private func selectViewMode(_ mode: ShopViewMode) {
        guard viewMode != mode else { return }
        preferences.set(PagePreferences.shopViewMode, mode.rawValue)
        recompute()
    }

    private var sortPaused: Bool { snapshotValue.map { displayedOffers($0).paused } ?? false }

    private func updateTools() {
        let sort = appliedSort
        let filter = appliedFilter
        let token = [sort.accessibilityValue(paused: sortPaused), String(sort.isDefault), ShopScreen.filterAccessibilityValue(filter), String(filter.isActive), viewMode.rawValue, String(showsViewToggle)]
        guard token != toolsToken else { return }
        toolsToken = token
        let sortItem = UIBarButtonItem(title: "Sort", image: UIImage(systemName: PageToolSymbols.sort), primaryAction: UIAction { [weak self] _ in self?.presentSort() })
        sortItem.accessibilityLabel = "Sort Item Shop"
        sortItem.accessibilityValue = sort.accessibilityValue(paused: sortPaused)
        sortItem.accessibilityIdentifier = "fst.shop.sort"
        UKPageToolAppearance.apply(active: !sort.isDefault, to: sortItem)
        let filterItem = UIBarButtonItem(title: "Filter", image: UIImage(systemName: PageToolSymbols.filter), primaryAction: UIAction { [weak self] _ in self?.presentFilter() })
        filterItem.accessibilityLabel = "Filter Item Shop"
        filterItem.accessibilityValue = ShopScreen.filterAccessibilityValue(filter)
        filterItem.accessibilityIdentifier = "fst.shop.filter"
        UKPageToolAppearance.apply(active: filter.isActive, to: filterItem)
        var built = [
            UKPageTool(
                order: PageToolOrder.primary, item: sortItem,
                verticalBarPlacement: .bottomRail,
                showsTitleInBottomRow: true
            ),
            UKPageTool(
                order: PageToolOrder.secondary, item: filterItem,
                verticalBarPlacement: .bottomRail,
                showsTitleInBottomRow: true
            ),
        ]
        if showsViewToggle {
            let grid = viewMode == .grid
            let toggle = UIBarButtonItem(
                title: grid ? "List View" : "Grid View", image: UIImage(systemName: grid ? "list.bullet" : "square.grid.2x2"),
                primaryAction: UIAction { [weak self] _ in
                    guard let self else { return }
                    self.selectViewMode(self.viewMode == .grid ? .list : .grid)
                }
            )
            toggle.accessibilityLabel = grid ? "List View" : "Grid View"
            toggle.accessibilityIdentifier = "fst.shop.view-toggle"
            built.append(UKPageTool(
                order: PageToolOrder.tertiary, item: toggle,
                verticalBarPlacement: .bottomRail,
                showsTitleInBottomRow: true
            ))
        }
        tools = built
        ukPageToolsDidChange()
    }

    private func presentSort() {
        let sheet = UKSongsSortSheetController(
            mode: appliedSort.mode, ascending: appliedSort.ascending, modes: ShopSortChoice.modes, identifier: "fst.shop.sort"
        ) { [weak self] mode, ascending in
            guard let self else { return }
            preferences.set(PagePreferences.shopSort, ShopSortChoice(mode: mode, ascending: ascending))
            recompute()
        }
        ukPresentSongsSheet(sheet, title: "Sort By", closeIdentifier: "fst.shop.sort.done", size: .compact)
    }

    private func presentFilter() {
        let sheet = UKShopFilterSheetController(applied: appliedFilter) { [weak self] filter in
            guard let self else { return }
            preferences.set(PagePreferences.shopOfferFilter, filter)
            recompute()
        }
        ukPresentSongsSheet(sheet, title: "Filter Shop", closeIdentifier: "fst.shop.filter.done", size: .compact)
    }
}
#endif
