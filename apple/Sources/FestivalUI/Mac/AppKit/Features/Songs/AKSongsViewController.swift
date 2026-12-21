#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore

// MARK: - Songs page

/// The native catalogue: stable reusable cards, native search and the shared publication-safe pipeline.
@MainActor
final class AKSongsViewController: AKPageController, NSSearchFieldDelegate {
    private enum State {
        case loading, loaded(CatalogPayload), failed(ServiceIssue)
        var payload: CatalogPayload? { if case let .loaded(payload) = self { return payload }; return nil }
    }

    private var state = State.loading
    private let preferences: PagePreferenceStore
    private var settings: SongsSettings
    private var fieldOrder: [MetadataField]
    private var renderedInstruments: Set<Instrument> = []
    private var instrument: Instrument?
    private var search = ""
    private var settledSearch = ""
    private var searchTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?
    private var shopTask: Task<Void, Never>?
    private var profileTask: Task<Void, Never>?
    private var shopGeneration = 0
    private var profileGeneration = 0
    private var shopInterrupted = false
    private var profileInterrupted = false
    private var refreshFailure: String?
    private var shopFailure: String?
    private let textScale: CGFloat
    private var shownRevision = -1
    private var catalogRevision = -1
    private var selectionRevision = -1
    private var resetRevision = -1
    private var generation = 0
    private var visible = false
    private var displayed: [Song] = []
    private let list = AKSongsList(identifier: "fst.songs.list")
    private let field = NSSearchField()
    private let shopReturn = NSStackView()
    private let subtitle = NSTextField(labelWithString: "")
    private let status = NSTextField(labelWithString: "")
    private let retry = NSButton(title: "Retry", target: nil, action: nil)
    private let shop = NSButton(title: "Item Shop", target: nil, action: nil)
    private var links: QuickLinksController { list.quickLinks }
    private var observation: AKObservation?
    private var presetObserver: NSObjectProtocol?
    private let noticeScroll = NSScrollView()
    private let noticeStack = AKScrollStack()
    private var noticeViews: [String: NSView] = [:]
    private var noticeHeight: NSLayoutConstraint?
    private let stateHost = NSView()
    private var stateKey: String?
    private var updating = false
    private var settingsObserver: NSObjectProtocol?
    private var linkObservation: AKObservation?

    /// - Parameters:
    ///   - context: The owning window and session.
    ///   - preferences: Songs preferences in the selected profile's defaults domain.
    ///   - textScale: Explicit native font scale for hosted accessibility-size checks.
    init(context: AKContext, preferences: PagePreferenceStore = PagePreferenceStore(), textScale: CGFloat = 1) {
        self.preferences = preferences
        self.textScale = textScale
        settings = SongsSettings.load(from: preferences.defaults)
        fieldOrder = Self.metadataOrder(from: preferences.defaults)
        instrument = preferences.value(PagePreferences.songsInstrument)
        super.init(context: context)
        list.textScale = textScale
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override var firstRunPage: FirstRunPageKey? { .songs }
    override var primaryList: (any AKListNavigable)? { list }
    override var initialResponder: NSView? { field }
    override var activeScrollView: NSScrollView? { list.scrollView }
    override var quickLinks: QuickLinksController? { list.isHidden ? nil : links }
    override var copyText: String? { list.copyText }
    override var pageMenus: PageToolMenuState {
        var commands = PageMenuCommands()
        commands.sort = { [weak self] in self?.presentSort() }
        if pipeline.canPresentFilter {
            commands.filter = { [weak self] in self?.presentFilter() }
        }
        return PageToolMenuState(page: commands)
    }
    override var toolbarActions: [AKToolbarAction] {
        [
            AKToolbarAction(.init("fst.songs.sort"), title: "Sort", symbol: "arrow.up.arrow.down",
                            action: #selector(presentSort),
                            accessibilityValue: "\(settings.sortMode.label), \(settings.sortAscending ? "ascending" : "descending")"),
            AKToolbarAction(.init("fst.songs.filter"), title: "Filter", symbol: "line.3.horizontal.decrease.circle",
                            action: #selector(presentFilter), isEnabled: pipeline.canPresentFilter,
                            accessibilityValue: pipeline.filterAccessibilityValue),
        ]
    }

    override func loadView() {
        view = NSView()
        view.setAccessibilityIdentifier("fst.songs.page")
        title = "Songs"
        field.placeholderString = "Filter Songs"
        field.setAccessibilityIdentifier("fst.songs.search")
        field.setAccessibilityElement(true)
        field.setAccessibilityLabel("Filter Songs")
        field.cell?.setAccessibilityLabel("Filter Songs")
        field.delegate = self
        field.target = self
        field.action = #selector(searchChanged)
        subtitle.font = .preferredFont(forTextStyle: .subheadline)
        subtitle.setAccessibilityIdentifier("fst.songs.subtitle")
        status.font = .preferredFont(forTextStyle: .body)
        status.maximumNumberOfLines = 0
        status.lineBreakMode = .byWordWrapping
        status.alignment = .center
        status.setAccessibilityIdentifier("fst.songs.status")
        retry.target = self
        retry.action = #selector(retryLoad)
        retry.setAccessibilityIdentifier("fst.songs.retry")
        shop.target = self
        shop.action = #selector(openShop)
        shop.setAccessibilityIdentifier("fst.songs.shop")
        noticeScroll.drawsBackground = false
        noticeScroll.hasVerticalScroller = true
        noticeScroll.hasHorizontalScroller = false
        noticeScroll.autohidesScrollers = true
        noticeScroll.documentView = noticeStack
        noticeScroll.setAccessibilityIdentifier("fst.songs.notices")
        noticeStack.orientation = .vertical
        noticeStack.alignment = .leading
        noticeStack.spacing = 6
        noticeStack.translatesAutoresizingMaskIntoConstraints = false
        let noticeWidth = noticeStack.widthAnchor.constraint(equalTo: noticeScroll.contentView.widthAnchor)
        noticeWidth.priority = .dragThatCannotResizeWindow
        noticeWidth.isActive = true
        let message = NSTextField(wrappingLabelWithString: ShopScreen.hiddenNavigationNotice)
        message.font = .preferredFont(forTextStyle: .body)
        message.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let dismiss = NSButton(title: "Dismiss", target: self, action: #selector(dismissShopReturn))
        dismiss.setAccessibilityIdentifier("fst.songs.navigation-notice.dismiss")
        dismiss.setContentCompressionResistancePriority(.required, for: .horizontal)
        shopReturn.setAccessibilityIdentifier("fst.songs.navigation-notice")
        shopReturn.addArrangedSubview(message)
        shopReturn.addArrangedSubview(dismiss)
        shopReturn.setAccessibilityChildrenInNavigationOrder([message, dismiss])
        shopReturn.isHidden = !context.model.navigation.showsShopReturnNotice
        let search = NSStackView(views: [shopReturn, field])
        search.orientation = .vertical
        search.alignment = .leading
        search.spacing = 8
        for item in [stateHost, search, subtitle, status, retry, shop, noticeScroll, list] { item.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(item) }
        let noticeHeight = noticeScroll.heightAnchor.constraint(equalToConstant: 0)
        self.noticeHeight = noticeHeight
        NSLayoutConstraint.activate([
            search.topAnchor.constraint(equalTo: view.topAnchor, constant: 14),
            search.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18),
            search.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -18),
            shopReturn.widthAnchor.constraint(equalTo: search.widthAnchor),
            field.widthAnchor.constraint(equalTo: search.widthAnchor),
            field.heightAnchor.constraint(equalToConstant: 30),
            subtitle.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 8),
            subtitle.leadingAnchor.constraint(equalTo: field.leadingAnchor),
            subtitle.trailingAnchor.constraint(lessThanOrEqualTo: shop.leadingAnchor, constant: -12),
            shop.centerYAnchor.constraint(equalTo: subtitle.centerYAnchor),
            shop.trailingAnchor.constraint(equalTo: field.trailingAnchor),
            noticeScroll.topAnchor.constraint(equalTo: subtitle.bottomAnchor),
            noticeScroll.leadingAnchor.constraint(equalTo: field.leadingAnchor),
            noticeScroll.trailingAnchor.constraint(equalTo: field.trailingAnchor),
            noticeHeight,
            list.topAnchor.constraint(equalTo: noticeScroll.bottomAnchor, constant: 10),
            list.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: view.trailingAnchor),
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
            stateHost.topAnchor.constraint(equalTo: noticeScroll.bottomAnchor, constant: 10),
            stateHost.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        list.onActivate = { [weak self] id in self?.open(id) }
        list.onAction = { [weak self] id in self?.explain(id) }
        list.navigator = context.navigator
        refreshAction = { [weak self] in await self?.startReload(user: true)?.value }
        presetObserver = NotificationCenter.default.addObserver(
            forName: .akSongsPresetApplied, object: context.session, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?["instrument"] as? String
            MainActor.assumeIsolated { self?.applyPreset(raw.flatMap(Instrument.init(rawValue:))) }
        }
        settingsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: preferences.defaults, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.settingsChanged() } }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        visible = true
        observe()
        synchronize()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if !visible {
            settings = SongsSettings.load(from: preferences.defaults)
            fieldOrder = Self.metadataOrder(from: preferences.defaults)
            if state.payload == nil { shownRevision = -1 }
            if search != settledSearch { settledSearch = search }
        }
        visible = true
        observe()
        synchronize()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        visible = false
        observation?.cancel()
        observation = nil
        linkObservation?.cancel()
        linkObservation = nil
        if loadTask != nil { shownRevision = -1 }
        if shopTask != nil { shopInterrupted = true }
        if profileTask != nil { profileInterrupted = true }
        cancelLoads()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        sizeNotices()
    }

    isolated deinit {
        if let presetObserver { NotificationCenter.default.removeObserver(presetObserver) }
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
    }

    private var pipeline: SongsPipeline {
        SongsPipeline(session: context.session, payload: state.payload, settings: settings, instrument: instrument,
                      visibleInstruments: context.visibleInstruments)
    }

    private func observe() {
        observation?.cancel()
        observation = AKObservation(track: { [weak self] in
            guard let self else { return }
            _ = self.context.session.publicationRevision
            _ = self.context.session.catalogRevision
            _ = self.context.session.selectionRevision
            _ = self.context.session.songSettingsResetRevision
            _ = self.context.session.playerLoadState
            _ = self.context.session.bandLoadState
            _ = self.context.session.currentShop
            _ = self.context.session.shopError
            _ = self.context.model.navigation.showsShopReturnNotice
        }, apply: { [weak self] in self?.synchronize() })
        linkObservation?.cancel()
        linkObservation = AKObservation(track: { [weak self] in _ = self?.links.jumpSerial }, apply: { [weak self] in
            guard let self, let target = self.links.jumpTarget else { return }
            self.list.jump(to: target)
            self.links.jumpDidSettle()
        })
    }

    private func settingsChanged() {
        guard visible else { return }
        let new = SongsSettings.load(from: preferences.defaults)
        let order = Self.metadataOrder(from: preferences.defaults)
        guard new != settings || order != fieldOrder || renderedInstruments != context.visibleInstruments else { return }
        fieldOrder = order
        let hidden = !settings.hideShop && new.hideShop
        let revealed = settings.hideShop && !new.hideShop
        settings = new
        if let instrument, !context.visibleInstruments.contains(instrument) { self.instrument = nil }
        if hidden { shopTask?.cancel(); shopTask = nil }
        if revealed { startShopReload() }
        render()
    }

    private func synchronize() {
        guard visible else { return }
        shopReturn.isHidden = !context.model.navigation.showsShopReturnNotice
        let session = context.session
        let resumeShop = shopInterrupted, resumeProfile = profileInterrupted
        shopInterrupted = false; profileInterrupted = false
        if resetRevision != session.songSettingsResetRevision {
            if resetRevision >= 0 {
                instrument = nil
                preferences.reset(PagePreferences.songsInstrument)
                settings = SongsSettings.load(from: preferences.defaults)
            }
            resetRevision = session.songSettingsResetRevision
        }
        if selectionRevision != session.selectionRevision {
            selectionRevision = session.selectionRevision
            startProfileLoad()
            render()
        }
        if shownRevision != session.publicationRevision {
            shownRevision = session.publicationRevision
            startReload()
            shopTask?.cancel()
            if !settings.hideShop { startShopReload() }
        } else if catalogRevision != session.catalogRevision {
            catalogRevision = session.catalogRevision
            if let committed = session.committedCatalogPayload, !committed.isStale,
               committed.observedPublicationId == session.publicationId, state.payload != nil {
                state = .loaded(committed)
                render()
            }
        } else {
            render()
        }
        if resumeShop, shopTask == nil, !settings.hideShop { startShopReload() }
        if resumeProfile, profileTask == nil { startProfileLoad() }
    }

    override func publicationDidChange() { synchronize() }

    private func cancelLoads() {
        loadTask?.cancel(); shopTask?.cancel(); profileTask?.cancel(); searchTask?.cancel()
        loadTask = nil; shopTask = nil; profileTask = nil; searchTask = nil
        generation += 1
        shopGeneration += 1
        profileGeneration += 1
    }

    @objc private func retryLoad() {
        if pipeline.savedFilterError != nil {
            preferences.reset(PagePreferences.songsGeneralFilter)
            preferences.reset(PagePreferences.songsPlayerScoreFilter)
            settings = SongsSettings.load(from: preferences.defaults)
            render()
            return
        }
        startReload(user: true)
    }

    @objc private func dismissShopReturn() {
        context.model.navigation.showsShopReturnNotice = false
        view.window?.makeFirstResponder(field)
    }

    @objc private func noticeTapped(_ sender: NSButton) {
        switch sender.accessibilityIdentifier() {
        case "fst.songs.retry-player":
            startProfileLoad(retry: true)
        case "fst.songs.retry-shop":
            startShopReload()
        case "fst.songs.choose-profile":
            context.navigator?.presentProfile()
        default: break
        }
    }

    /// Starts one latest-wins catalogue read; Refresh can await the same task.
    @discardableResult
    private func startReload(user: Bool = false) -> Task<Void, Never>? {
        guard visible else { return nil }
        loadTask?.cancel()
        generation += 1
        let token = generation
        let task = Task<Void, Never> { [weak self] in await self?.reload(token: token, user: user) }
        loadTask = task
        return task
    }

    /// - Parameters:
    ///   - token: The latest read generation; an older completion must not clear a newer task.
    ///   - user: Whether this is an explicit live refresh.
    private func reload(token: Int, user: Bool) async {
        defer { if token == generation { loadTask = nil } }
        let prior = state.payload
        if prior == nil { state = .loading } else { updating = true }
        render()
        do {
            let payload: CatalogPayload
            if user || prior != nil {
                if user, ProcessInfo.processInfo.environment["FST_FIXTURE_SCENARIO"] == nil { context.session.songsSyncEngine.sync(.pull) }
                payload = try await context.session.catalog(preferCommitted: false, forceLive: user)
            } else {
                payload = try await context.session.currentCatalog()
            }
            try Task.checkCancellation()
            guard token == generation, visible else { return }
            if prior == nil {
                let raws = SongsPipeline.firstArtworkRaws(for: payload, instrument: instrument, settings: settings)
                SongsPipeline.warmFirstArtwork(raws: raws, session: context.session)
                await SongsPipeline.primeFirstArtwork(for: payload, session: context.session, instrument: instrument, settings: settings)
            }
            guard !Task.isCancelled, token == generation, visible else { return }
            state = .loaded(payload)
            refreshFailure = nil
            updating = false
        } catch is CancellationError { return
        } catch let error as URLError where error.code == .cancelled { return
        } catch {
            guard token == generation, visible else { return }
            if prior == nil { state = .failed(ServiceIssue(error)) } else { refreshFailure = error.localizedDescription }
            updating = false
        }
        render()
    }

    private func startShopReload() {
        guard visible else { return }
        shopTask?.cancel()
        shopGeneration += 1
        let token = shopGeneration
        shopTask = Task { [weak self] in
            await self?.reloadShop(token: token)
        }
    }

    /// - Parameter token: The public Shop read that may clear its own in-flight task.
    private func reloadShop(token: Int) async {
        defer { if token == shopGeneration { shopTask = nil } }
        do {
            _ = try await context.session.shop()
            try Task.checkCancellation()
            guard token == shopGeneration, visible else { return }
            shopFailure = nil
        } catch is CancellationError { return
        } catch let error as URLError where error.code == .cancelled { return
        } catch {
            guard token == shopGeneration, visible, !Task.isCancelled else { return }
            shopFailure = error.localizedDescription
        }
        if visible { render() }
    }

    private func startProfileLoad(retry: Bool = false) {
        guard visible else { return }
        profileTask?.cancel()
        profileGeneration += 1
        let token = profileGeneration
        profileTask = Task { [weak self] in
            await self?.loadProfile(token: token, retry: retry)
        }
    }

    /// - Parameters:
    ///   - token: The selected-profile read that may clear its own in-flight task.
    ///   - retry: Whether a native recovery action explicitly requested a new read.
    private func loadProfile(token: Int, retry: Bool) async {
        defer { if token == profileGeneration { profileTask = nil } }
        if context.session.selectedBand != nil {
            switch context.session.bandLoadState {
            case .loading, .failed: await context.session.refreshSelectedBand()
            default: break
            }
        } else if context.session.selectedPlayer != nil {
            switch context.session.playerLoadState {
            case .loading, .failed, .syncing:
                if retry || context.session.playerLoadState != .syncing { await context.session.refreshSelectedPlayer() }
            case .available where retry: await context.session.refreshSelectedPlayer()
            default: break
            }
        }
    }

    @objc private func searchChanged() {
        let value = field.stringValue
        guard search != value else { return }
        search = value
        searchTask?.cancel()
        if value == settledSearch { render(); return }
        searchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self else { return }
            self.settledSearch = value
            self.render(reset: true)
        }
        subtitle.stringValue = "Filtering Songs…"
    }

    func controlTextDidChange(_ obj: Notification) { searchChanged() }

    private func applyPreset(_ preset: Instrument?) {
        instrument = preset
        field.stringValue = ""
        search = ""; settledSearch = ""
        settings = SongsSettings.load(from: preferences.defaults)
        render(reset: true)
    }

    private func render(reset: Bool = false) {
        guard isViewLoaded else { return }
        renderedInstruments = context.visibleInstruments
        let pipeline = pipeline
        if state.payload == nil { updateNotices([]) }
        shop.isHidden = settings.hideShop
        switch state {
        case .loading:
            displayed = []
            subtitle.stringValue = "Loading Songs…"
            setState(.loading("Loading Songs…"), key: "loading")
            status.isHidden = true
            retry.isHidden = true; list.isHidden = true
        case let .failed(issue):
            displayed = []
            subtitle.stringValue = ""
            setState(.failed(issue, "Songs unavailable"), key: "failed")
            status.isHidden = true
            retry.isHidden = true; list.isHidden = true
        case let .loaded(payload):
            if let error = pipeline.savedFilterError {
                displayed = []
                list.selectedIndex = nil
                setState(.paused("Saved Songs filters unavailable: \(error.localizedDescription)"), key: "invalid")
                updateNotices([])
                status.isHidden = true; retry.isHidden = false; retry.title = "Reset Filters"; list.isHidden = true
                subtitle.stringValue = ""
                return
            }
            retry.title = "Retry"
            let disclosures = pipeline.disclosures(refreshFailure: refreshFailure, shopRefreshFailure: shopFailure)
            updateNotices(disclosures)
            switch pipeline.visibleSongs(in: payload, search: settledSearch) {
            case let .failure(error):
                displayed = []
                list.selectedIndex = nil
                setState(.paused(error.localizedDescription), key: "sort-failed")
                status.isHidden = true
                retry.isHidden = true; list.isHidden = true; subtitle.stringValue = ""
            case let .success(songs):
                displayed = songs
                subtitle.stringValue = updating ? "Updating Songs…" : search != settledSearch ? "Filtering Songs…" : SongsHeaderSubtitle.format(
                    filteredCount: songs.count, totalCount: payload.catalog.songs.count
                )
                let grouped = pipeline.groups(visible: songs, payload: payload).groups
                let row = RowContext(
                    offers: pipeline.shopOffersForCurrentSongs, leeway: pipeline.invalidScoreLeeway,
                    overThreshold: pipeline.overThresholdCharts, sortMode: pipeline.effectiveSortMode,
                    chart: instrument ?? Instrument.allCases.first(where: context.visibleInstruments.contains)
                )
                let groups = grouped?.map { group in
                    AKSongsGroup(id: group.quickLink?.id ?? String(describing: group.id), title: group.label,
                                 entries: group.songs.map { entry($0, row: row, payload: payload) },
                                 spokenTitle: group.spokenLabel)
                } ?? [AKSongsGroup(id: "", title: "", entries: songs.map { entry($0, row: row, payload: payload) })]
                list.profileSelected = context.session.selectedPlayer != nil || context.session.selectedBand != nil
                list.update(groups, session: context.session, reset: reset)
                if songs.isEmpty {
                    let general = pipeline.appliedGeneralFilter ?? SongGeneralFilter()
                    let filters = pipeline.filtersApplied(general: general)
                    let title = settledSearch.isEmpty ? "No Results" : "No Results for \"\(settledSearch)\""
                    let message = settledSearch.isEmpty
                        ? (filters ? "No songs match your filters." : "No songs are available yet.")
                        : (filters ? "Try a different search or filter." : "Try a different search.")
                    setState(.empty(title, message), key: "empty")
                } else { setState(nil, key: nil) }
                status.isHidden = true
                retry.isHidden = true; list.isHidden = songs.isEmpty
            }
        }
        pageToolsDidChange()
    }

    /// Mounts every disclosure in order without replacing a still-mounted action or its focus.
    private func updateNotices(_ disclosures: [SongsDisclosure]) {
        var views: [NSView] = []
        var keys = Set<String>()
        for item in disclosures {
            let key: String
            let message: String
            let button: Bool
            switch item {
            case let .refreshError(value):
                key = "fst.songs.refresh-error"; message = "Songs updates paused: \(value)"; button = false
            case let .freshness(value, _, identifier):
                key = identifier ?? "fst.songs.freshness"; message = value; button = false
            case .retryPlayer:
                key = "fst.songs.retry-player"; message = "Retry Player Scores"; button = true
            case .chooseProfile:
                key = "fst.songs.choose-profile"; message = "Choose Profile"; button = true
            case .retryShop:
                key = "fst.songs.retry-shop"; message = "Retry Item Shop status"; button = true
            }
            keys.insert(key)
            let view: NSView
            if let existing = noticeViews[key] { view = existing }
            else if button {
                let control = NSButton(title: message, target: self, action: #selector(noticeTapped(_:)))
                control.font = .systemFont(ofSize: NSFont.preferredFont(forTextStyle: .body).pointSize * textScale)
                control.heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
                view = control
            } else {
                let label = NSTextField(wrappingLabelWithString: message)
                label.font = .systemFont(ofSize: NSFont.preferredFont(forTextStyle: .body).pointSize * textScale)
                label.maximumNumberOfLines = 0
                label.lineBreakMode = .byWordWrapping
                label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                view = label
            }
            if let label = view as? NSTextField { label.stringValue = message }
            if let control = view as? NSButton { control.title = message }
            AKLayout.label(view, key, message, role: button ? .button : .staticText)
            noticeViews[key] = view
            views.append(view)
        }
        for (key, view) in noticeViews where !keys.contains(key) {
            noticeStack.removeArrangedSubview(view)
            view.removeFromSuperview()
            noticeViews.removeValue(forKey: key)
        }
        if noticeStack.arrangedSubviews != views {
            for view in noticeStack.arrangedSubviews { view.removeFromSuperview() }
            for view in views {
                noticeStack.addArrangedSubview(view)
                if view is NSTextField {
                    view.widthAnchor.constraint(equalTo: noticeStack.widthAnchor).isActive = true
                }
            }
        }
        noticeStack.setAccessibilityChildrenInNavigationOrder(views)
        noticeScroll.isHidden = views.isEmpty
        sizeNotices()
    }

    /// The native scroll area keeps all notices and actions reachable without covering the rows.
    private func sizeNotices() {
        guard let noticeHeight else { return }
        let width = noticeScroll.contentView.bounds.width > 0
            ? noticeScroll.contentView.bounds.width : view.bounds.width - 36
        guard width > 0, !noticeStack.arrangedSubviews.isEmpty else {
            noticeHeight.constant = 0
            return
        }
        for label in noticeStack.arrangedSubviews.compactMap({ $0 as? NSTextField }) {
            label.preferredMaxLayoutWidth = max(1, width)
        }
        noticeStack.layoutSubtreeIfNeeded()
        let views = noticeStack.arrangedSubviews
        let intrinsic = views.reduce(0) { $0 + $1.fittingSize.height }
            + CGFloat(max(0, views.count - 1)) * noticeStack.spacing
        let height = max(noticeStack.fittingSize.height, intrinsic)
        let limit = min(180 * max(1, textScale), view.bounds.height * 0.4)
        noticeHeight.constant = min(max(0, height), max(0, limit))
    }

    private func setState(_ state: AKStateView.State?, key: String?) {
        guard stateKey != key else { return }
        stateKey = key
        stateHost.subviews.forEach { $0.removeFromSuperview() }
        stateHost.setAccessibilityIdentifier(key.map { "fst.songs.\($0)" })
        guard let state else { return }
        let child = AKStateView(state, retry: key == "failed" ? { [weak self] in self?.retryLoad() } : nil)
        AKLayout.pin(child, in: stateHost)
    }

    /// Compute the publication-safe offer index and decoded score predicates once per projection.
    private struct RowContext {
        let offers: [String: ShopSong]?
        let leeway: Double?
        let overThreshold: Set<Instrument>
        let sortMode: SongSortMode
        let chart: Instrument?
    }

    private static func metadataOrder(from defaults: UserDefaults) -> [MetadataField] {
        MetadataField.songRowOrder(
            independent: defaults.bool(forKey: "fst.settings.enableVisualOrder"),
            saved: defaults.string(forKey: "fst.settings.songRowVisualOrder") ?? ""
        )
    }

    private func entry(_ song: Song, row: RowContext, payload: CatalogPayload) -> AKSongsEntry {
        let presentation = SongRowPresentation(
            song: song, instrument: instrument, session: context.session,
            profileChart: row.chart,
            catalogueObservation: payload.observedPublicationId, metadata: settings.metadata,
            invalidScoreLeeway: row.leeway, overThresholdCharts: row.overThreshold,
            showInstrumentIcons: settings.showInstrumentIcons, visibleInstruments: context.visibleInstruments,
            currentSeason: payload.catalog.currentSeason, isShopRow: false,
            fieldOrder: fieldOrder, sortMode: row.sortMode
        )
        var details: [String] = []
        var detailGold = false
        var badges: [SongInstrumentBadge] = []
        var fields: [SongMetadataField] = []
        switch presentation.profileContent {
        case .none: break
        case let .chips(values): badges = values; details = values.map(\.announcement)
        case let .summary(player, chart, available, score, state):
            if let line = SongProfileSummaryText.line(player: player, chart: chart, chartAvailable: available,
                                                       score: score, state: state, visibility: settings.metadata) {
                details = [line.text]
                detailGold = line.gold
            }
        case let .bandLoading(name): details = ["Loading \(name)'s scores"]
        case .bandFailed:
            details = ["Band scores unavailable"]
            detailGold = true
        case let .bandFields(values): fields = values; details = values.map(\.announcement)
        }
        if case let .success(values)? = presentation.structuredFields, !values.isEmpty {
            fields = values; details = values.map(\.announcement)
            if let chart = presentation.structuredScore?.chart,
               instrument != nil || chart != .lead || context.visibleInstruments.count == 1 {
                details.insert(chart.label, at: 0)
            }
        }
        var tiles: [SongProfilePanelTile] = []
        if presentation.selectedPlayer != nil, presentation.scoreDataCurrent {
            tiles = (try? SongProfilePanelPolicy.tiles(song: song, scores: presentation.playerScores.scores, instrumentFilter: instrument,
                visibleInstruments: context.visibleInstruments, currentSeason: payload.catalog.currentSeason,
                visibility: settings.metadata, order: fieldOrder, sortMode: row.sortMode)) ?? []
        } else if let band = presentation.selectedBand, presentation.bandScoreDataCurrent {
            tiles = (try? SongProfilePanelPolicy.bandTiles(band: band, entry: context.session.selectedBandScores[song.songId],
                currentSeason: payload.catalog.currentSeason, visibility: settings.metadata, order: fieldOrder,
                sortMode: row.sortMode)) ?? []
        }
        let offer = row.offers?[song.songId]
        let highlight = ShopPresentationPolicy.highlight(for: offer, hidden: settings.hideShop, highlightingDisabled: settings.disableShopHighlighting)
        let warning = presentation.invalidScoreWarning
        let inShop = offer != nil && !settings.hideShop && !settings.disableShopHighlighting
        let shopStatus = inShop ? "Item Shop: \(highlight?.label ?? "Available")" : nil
        let accessible = [song.title, presentation.subtitle, details.joined(separator: ", "), shopStatus, warning.map { _ in InvalidScoreWarning.title }]
            .compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: ", ")
        return AKSongsEntry(id: song.songId, title: song.title, subtitle: presentation.subtitle,
                            detail: details.isEmpty ? nil : details.joined(separator: " · "), detailGold: detailGold, artwork: song.albumArt,
                            highlight: highlight, showsShopMembership: inShop,
                            action: warning == nil ? nil : InvalidScoreWarning.title,
                            actionID: warning == nil ? nil : "fst.songs.invalid-score.\(song.songId)",
                            identifier: "fst.songs.row.\(song.songId)", accessibility: accessible,
                            contextMenu: .song(song, chart: row.chart, hasPlayer: context.session.selectedPlayer != nil),
                            badges: badges, fields: fields, tiles: tiles, keyboard: song.usesKeyboardIcon,
                            filteredChart: instrument != nil)
    }

    private func open(_ id: String) {
        if let song = displayed.first(where: { $0.songId == id }) { context.navigator?.push(.songDetail(song)) }
    }

    private func explain(_ id: String) {
        guard let song = displayed.first(where: { $0.songId == id }), let payload = state.payload else { return }
        let pipeline = pipeline
        let presentation = SongRowPresentation(
            song: song, instrument: instrument, session: context.session,
            profileChart: instrument ?? Instrument.allCases.first(where: context.visibleInstruments.contains),
            catalogueObservation: payload.observedPublicationId, metadata: settings.metadata,
            invalidScoreLeeway: pipeline.invalidScoreLeeway, overThresholdCharts: pipeline.overThresholdCharts,
            showInstrumentIcons: settings.showInstrumentIcons, visibleInstruments: context.visibleInstruments,
            currentSeason: payload.catalog.currentSeason, isShopRow: false, fieldOrder: [], sortMode: pipeline.effectiveSortMode
        )
        guard let warning = presentation.invalidScoreWarning else { return }
        let alert = NSAlert()
        alert.messageText = InvalidScoreWarning.title
        alert.informativeText = warning.message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: InvalidScoreWarning.settingsAction)
        if let window = view.window {
            alert.beginSheetModal(for: window) { [weak self] response in
                if response == .alertSecondButtonReturn { self?.context.navigator?.openSettings(.paths) }
            }
        }
    }

    @objc private func openShop() { context.navigator?.push(.shop) }

    @objc private func presentSort() {
        let modes = pipeline.catalogueSortModesOffered.filter { $0 != .shop || !settings.hideShop }
        let controller = AKSongsSortController(mode: settings.sortMode, ascending: settings.sortAscending,
            modes: modes, instrumentModes: pipeline.instrumentSortModesOffered,
            shopAvailable: pipeline.shopOffersForCurrentSongs != nil, identifier: "fst.songs.sort") { [weak self] mode, ascending in
            guard let self else { return }
            self.preferences.set(PagePreferences.songsSort, SongsSortPreference(mode: mode, ascending: ascending))
            self.settings = SongsSettings.load(from: self.preferences.defaults)
            self.render(reset: true)
        }
        context.navigator?.presentPopover(controller, from: .toolbarItem(.init("fst.songs.sort")))
    }

    @objc private func presentFilter() {
        guard let general = pipeline.appliedGeneralFilter, let player = pipeline.appliedPlayerScoreFilter else { return }
        let controller = AKSongsFilterController(general: general, player: player, instrument: instrument,
            visible: context.visibleInstruments, songs: pipeline.catalogueSongs, showShop: !settings.hideShop,
            shopAvailable: pipeline.shopOffersForCurrentSongs != nil, selectedPlayer: context.session.selectedPlayer != nil,
            scoreAvailable: pipeline.scoreFilterAvailable, invalid: pipeline.invalidScoreLeeway != nil,
            seasons: SongSeasonBucket.keys(in: pipeline.playerScoreIndex(songs: pipeline.catalogueSongs))) { [weak self] general, player, instrument in
            guard let self else { return }
            let generalData = try general.encoded()
            let playerData = try player.encoded()
            let preferences = self.preferences
            preferences.set(PagePreferences.songsGeneralFilter, generalData)
            preferences.set(PagePreferences.songsPlayerScoreFilter, playerData)
            preferences.set(PagePreferences.songsInstrument, instrument)
            self.instrument = instrument
            self.settings = SongsSettings.load(from: preferences.defaults)
            if instrument == nil, self.settings.sortMode.needsChart {
                preferences.reset(PagePreferences.songsSort)
                self.settings = SongsSettings.load(from: preferences.defaults)
            }
            self.render(reset: true)
        }
        context.navigator?.presentSheet(controller)
    }
}

extension Notification.Name {
    /// Feature-owned hand-off for stat tiles that apply a saved Songs preset.
    static let akSongsPresetApplied = Notification.Name("fst.mac.songs.preset-applied")
}
#endif
