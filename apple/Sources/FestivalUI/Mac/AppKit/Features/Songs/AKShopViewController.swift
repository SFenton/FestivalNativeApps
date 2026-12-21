#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore

// MARK: - Item Shop

/// The native Mac Item Shop, using public offers even when catalogue details fail.
@MainActor
final class AKShopViewController: AKPageController {
    private enum State {
        case loading, loaded(ShopPayload, [String: Song], Int?, String?), failed(ServiceIssue)
    }
    private var state = State.loading
    private var task: Task<Void, Never>?
    private var observed = -1
    private var visible = false
    private var generation = 0
    private let list = AKSongsList(identifier: "fst.shop.list")
    private let status = NSTextField(wrappingLabelWithString: "")
    private let retry = NSButton(title: "Retry", target: nil, action: nil)
    private var observation: AKObservation?
    private var offers: [ShopSong] = []
    private let stateHost = NSView()
    private var stateKey: String?
    private var settingsObserver: NSObjectProtocol?
    private let preferences: PagePreferenceStore
    var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }
    private let reduceMotion: @MainActor () -> Bool
    private var gate: AKReloadGate?
    private var sort: ShopSortChoice
    private var filter: ShopOfferFilter
    private var mode: String
    private var grid: Bool { mode == "grid" && view.bounds.width >= 480 }
    private var showsContent: Bool { gate?.showsContent ?? true }
    private var renderedGrid: Bool?

    /// - Parameters:
    ///   - context: Owning desktop session and navigation.
    ///   - preferences: Shop controls and presentation settings for this window.
    ///   - textScale: Explicit native font scale for hosted accessibility-size checks.
    ///   - reduceMotion: The native or explicit accessibility motion preference.
    init(context: AKContext, preferences: PagePreferenceStore = PagePreferenceStore(), textScale: CGFloat = 1,
         reduceMotion: @escaping @MainActor () -> Bool = { AKLayout.reduceMotion }) {
        self.preferences = preferences
        self.reduceMotion = reduceMotion
        sort = preferences.value(PagePreferences.shopSort)
        filter = preferences.value(PagePreferences.shopOfferFilter)
        mode = preferences.value(PagePreferences.shopViewMode)
        super.init(context: context)
        list.textScale = textScale
    }

    override var firstRunPage: FirstRunPageKey? { .shop }
    override var primaryList: (any AKListNavigable)? { !visible || !showsContent || list.isHidden ? nil : list }
    override var activeScrollView: NSScrollView? { visible && showsContent ? list.scrollView : nil }
    override var copyText: String? { !visible || !showsContent || list.isHidden ? nil : list.copyText }
    override var toolbarActions: [AKToolbarAction] {
        [
            AKToolbarAction(.init("fst.mac.shop.sort"), title: "Sort", symbol: "arrow.up.arrow.down", action: #selector(presentSort)),
            AKToolbarAction(.init("fst.mac.shop.filter"), title: "Filter", symbol: "line.3.horizontal.decrease.circle", action: #selector(presentFilter)),
            AKToolbarAction(.init("fst.mac.shop.layout"), title: grid ? "as List" : "as Grid", symbol: grid ? "list.bullet" : "square.grid.2x2",
                            action: #selector(toggleLayout), isEnabled: view.bounds.width >= 480),
        ]
    }
    override var pageMenus: PageToolMenuState {
        PageToolMenuState(page: PageMenuCommands(
            sort: { [weak self] in self?.presentSort() }, filter: { [weak self] in self?.presentFilter() },
            layout: view.bounds.width >= 480 ? PageMenuLayoutChoice(isGrid: grid) { [weak self] in self?.setGrid($0) } : nil
        ))
    }

    override func loadView() {
        view = NSView()
        title = "Item Shop"
        view.setAccessibilityIdentifier("fst.shop.page")
        status.font = .preferredFont(forTextStyle: .body)
        status.alignment = .center
        status.setAccessibilityIdentifier("fst.shop.status")
        retry.target = self; retry.action = #selector(retryLoad)
        retry.setAccessibilityIdentifier("fst.shop.retry")
        for child in [stateHost, list, status, retry] { child.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(child) }
        NSLayoutConstraint.activate([
            list.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            list.topAnchor.constraint(equalTo: view.topAnchor),
            list.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            status.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            status.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            status.widthAnchor.constraint(lessThanOrEqualToConstant: 520),
            status.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            status.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
            retry.topAnchor.constraint(equalTo: status.bottomAnchor, constant: 12),
            retry.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stateHost.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stateHost.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stateHost.topAnchor.constraint(equalTo: view.topAnchor),
            stateHost.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        // Keep the list directly owned for native routing; the overlay gates its exposure.
        let gate = AKReloadGate(key: mode, isLoading: false, spinnerLabel: "Loading Item Shop",
                                spinnerIdentifier: "fst.shop.loading", retainsFrame: true, reduceMotion: reduceMotion)
        gate.onRevealChange = { [weak self] reveal in
            guard let self else { return }
            self.applyGateVisibility()
            if reveal.showsResult, !self.list.isHidden { self.gate?.revealContent(self.list) }
        }
        self.gate = gate
        AKLayout.pin(gate, in: view)
        list.onActivate = { [weak self] id in self?.activate(id) }
        list.onAction = { [weak self] id in
            guard let self, self.visible, self.showsContent else { return }
            if self.grid, case let .loaded(_, songs, _, _) = self.state, let song = songs[id] {
                self.context.navigator?.push(.songDetail(song))
            } else {
                self.openOfficial(id)
            }
        }
        list.navigator = context.navigator
        refreshAction = { [weak self] in await self?.startReload()?.value }
        settingsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: preferences.defaults, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.preferencesChanged() } }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        visible = true
        observe()
        synchronize()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        visible = true
        observe()
        synchronize()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        guard let renderedGrid, renderedGrid != grid else { return }
        render()
    }

    private func observe() {
        observation?.cancel()
        observation = AKObservation(track: { [weak self] in
            _ = self?.context.session.publicationRevision
        }, apply: { [weak self] in self?.synchronize() })
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        visible = false
        observation?.cancel(); observation = nil
        task?.cancel(); generation += 1
        gate?.cancel()
        if case .loading = state { observed = -1 }
    }

    isolated deinit { if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) } }

    override func publicationDidChange() { synchronize() }

    private func synchronize() {
        guard visible, observed != context.session.publicationRevision else { return }
        observed = context.session.publicationRevision
        startReload()
    }

    @objc private func retryLoad() {
        startReload()
    }

    /// - Returns: The current read for Refresh to await, or nil if the page has disappeared.
    @discardableResult
    private func startReload() -> Task<Void, Never>? {
        guard visible else { return nil }
        gate?.cancel()
        task?.cancel()
        generation += 1
        let token = generation
        state = .loading; render()
        task = Task { [weak self] in await self?.reload(token) }
        return task
    }

    private func reload(_ token: Int) async {
        guard !Task.isCancelled, token == generation, visible else { return }
        do {
            let feed = try await context.session.shop()
            try Task.checkCancellation()
            var songs: [String: Song] = [:]
            var observation: Int?
            var catalogError: String?
            if !feed.sortedSongs.isEmpty {
                do {
                    let catalogue = try await context.session.currentCatalog()
                    observation = catalogue.observedPublicationId
                    songs = Dictionary(catalogue.catalog.songs.map { ($0.songId, $0) }, uniquingKeysWith: { first, _ in first })
                } catch is CancellationError { return
                } catch let failure as URLError where failure.code == .cancelled { return
                } catch { catalogError = "Song details unavailable" }
            }
            try Task.checkCancellation()
            guard token == generation, visible else { return }
            state = .loaded(feed, songs, observation, catalogError)
            let raws = feed.sortedSongs.prefix(12).compactMap(\.albumArt)
            SongsPipeline.warmFirstArtwork(raws: raws, session: context.session)
        } catch is CancellationError { return
        } catch let error as URLError where error.code == .cancelled { return
        } catch {
            guard token == generation, visible else { return }
            state = .failed(ServiceIssue(error))
        }
        render()
    }

    private func render(reset: Bool = false) {
        guard isViewLoaded else { return }
        renderedGrid = grid
        switch state {
        case .loading:
            setState(.loading("Loading Item Shop"), key: "loading"); status.isHidden = true
            list.isHidden = true; retry.isHidden = true
        case let .failed(issue):
            setState(.failed(issue, "Item Shop unavailable"), key: "failed"); status.isHidden = true
            list.isHidden = true; retry.isHidden = true
        case let .loaded(payload, songs, observation, error):
            let durations = ShopOfferSort.durations(catalogue: songs, catalogueObservation: observation,
                shopObservation: payload.observedPublicationId, currentObservation: context.session.publicationId)
            let sorted = ShopOfferSort.sorted(filter.filtered(payload.sortedSongs), by: sort, durations: durations)
            offers = sorted.offers
            let entries = offers.map { offer in entry(offer, song: songs[offer.songId]) }
            list.update([AKSongsGroup(id: "", title: "", entries: entries)], session: context.session, grid: grid, reset: reset)
            let empty = offers.isEmpty
            status.stringValue = ""
            status.isHidden = true
            if empty {
                setState(.empty(payload.sortedSongs.isEmpty ? ShopEmptyCopy.emptyTitle : ShopEmptyCopy.filteredTitle,
                                payload.sortedSongs.isEmpty ? ShopEmptyCopy.emptySubtitle : ShopEmptyCopy.filteredSubtitle),
                         key: payload.sortedSongs.isEmpty ? "empty" : "filter-empty")
            } else { setState(nil, key: nil) }
            if let error, !empty {
                status.stringValue = error; status.isHidden = false
                status.setAccessibilityIdentifier("fst.shop.song-details-error")
            }
            retry.isHidden = true; list.isHidden = empty
            if sorted.paused {
                status.stringValue = "Duration sort paused; showing Title order."; status.isHidden = false
                status.setAccessibilityIdentifier("fst.shop.sort-paused")
            }
        }
        applyGateVisibility()
        pageToolsDidChange()
    }

    private func applyGateVisibility() {
        let loaded: Bool
        if case .loaded = state { loaded = true } else { loaded = false }
        list.isHidden = !showsContent || !loaded || offers.isEmpty
        stateHost.isHidden = !showsContent
        status.isHidden = !showsContent || !loaded || status.stringValue.isEmpty
        retry.isHidden = true
    }

    private func setState(_ state: AKStateView.State?, key: String?) {
        guard stateKey != key else { return }
        stateKey = key
        stateHost.subviews.forEach { $0.removeFromSuperview() }
        stateHost.setAccessibilityIdentifier(key.map { "fst.shop.\($0)" })
        guard let state else { return }
        let child = AKStateView(state, retry: key == "failed" ? { [weak self] in self?.retryLoad() } : nil)
        AKLayout.pin(child, in: stateHost)
    }

    private func entry(_ offer: ShopSong, song: Song?) -> AKSongsEntry {
        let highlight = ShopPresentationPolicy.highlight(for: offer, hidden: false,
            highlightingDisabled: preferences.defaults.bool(forKey: "fst.settings.disableShopHighlighting"))
        let subtitle = [offer.artist, offer.year.map(String.init)].compactMap { $0 }.joined(separator: " · ")
        let accessible = [offer.title, subtitle, highlight?.label, grid && song != nil ? "Open Official Item Shop" : nil]
            .compactMap { $0 }.joined(separator: ", ")
        let action = grid && song != nil ? "Song Details" : "Open Official Item Shop"
        let actionID = grid && song != nil ? "fst.shop.detail.\(offer.songId)" : "fst.shop.external.\(offer.songId)"
        let identifier = !grid || song == nil ? "fst.shop.song.\(offer.songId)" : "fst.shop.external.\(offer.songId)"
        return AKSongsEntry(id: offer.songId, title: offer.title, subtitle: subtitle, detail: nil, artwork: offer.albumArt,
                            highlight: highlight, showsShopMembership: false, action: action, actionID: actionID,
                            identifier: identifier, accessibility: accessible,
                            contextMenu: grid ? .shop(song: song, url: offer.shopUrl) : nil,
                            actionAccessibility: "\(offer.title), \(action)", rowIsButton: song != nil)
    }

    private func activate(_ id: String) {
        guard visible, showsContent else { return }
        if !grid, case let .loaded(_, songs, _, _) = state, let song = songs[id] {
            context.navigator?.push(.songDetail(song)); return
        }
        openOfficial(id)
    }

    private func openOfficial(_ id: String) {
        guard case .loaded = state, visible else { return }
        if let offer = offers.first(where: { $0.songId == id }) { openURL(offer.shopUrl) }
    }

    @objc private func presentSort() {
        let controller = AKSongsSortController(mode: sort.mode, ascending: sort.ascending, modes: ShopSortChoice.modes,
            instrumentModes: [], shopAvailable: false, identifier: "fst.shop.sort") { [weak self] mode, ascending in
            let choice = ShopSortChoice(mode: mode, ascending: ascending)
            guard let self else { return }
            self.sort = choice
            preferences.set(PagePreferences.shopSort, choice)
            render(reset: true)
        }
        context.navigator?.presentPopover(controller, from: .toolbarItem(.init("fst.mac.shop.sort")))
    }

    @objc private func presentFilter() {
        let controller = AKShopFilterController(filter: filter) { [weak self] filter in
            guard let self else { return }
            self.filter = filter
            preferences.set(PagePreferences.shopOfferFilter, filter)
            render(reset: true)
        }
        context.navigator?.presentSheet(controller)
    }

    @objc private func toggleLayout() { setGrid(!grid) }

    private func setGrid(_ value: Bool) {
        guard view.bounds.width >= 480, value != grid else { return }
        mode = value ? "grid" : "list"
        preferences.set(PagePreferences.shopViewMode, mode)
        if case .loaded = state { gate?.update(key: mode, isLoading: false) }
        render(reset: true)
    }

    private func preferencesChanged() {
        let saved = preferences.value(PagePreferences.shopViewMode)
        if saved != mode, view.bounds.width >= 480 {
            setGrid(saved == "grid")
        } else {
            if saved != mode { mode = saved }
            render()
        }
    }
}

/// The native short Item Shop filter; all three include switches start on.
@MainActor
final class AKShopFilterController: AKSongsForm {
    private var filter: ShopOfferFilter
    private let apply: (ShopOfferFilter) -> Void

    /// - Parameters:
    ///   - filter: The applied include switches.
    ///   - apply: Commits the switches immediately.
    init(filter: ShopOfferFilter, apply: @escaping (ShopOfferFilter) -> Void) {
        self.filter = filter; self.apply = apply
        super.init(title: "Filter Item Shop", identifier: "fst.shop.filter")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func viewDidLoad() {
        super.viewDidLoad()
        preferredContentSize = NSSize(width: 420, height: 360)
        build()
    }

    private func build() {
        var controls = ShopAvailability.allCases.map { group in
            toggle(group.label, "fst.shop.filter.\(group.rawValue)", value: filter.includes(group)) { [weak self] included in
                guard let self else { return }; self.filter = self.filter.setting(group, included: included); self.apply(self.filter)
            }
        }
        controls.append(button("Reset Filters", "fst.shop.filter.reset") { [weak self] in
            guard let self else { return }; self.filter = ShopOfferFilter(); self.apply(self.filter); self.build()
        })
        replace(controls)
    }
}
#endif
