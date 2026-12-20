#if os(iOS)
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Settings page

/// The Settings topic list and its detail pages. The same topics push in a narrow window and
/// open beside the list where the window splits (iPad, unfolded iPhone Duo).
///
/// Every row writes the same `fst.*` key in the same representation as SwiftUI's `@AppStorage`
/// (``UKSettingsStore``), so the SwiftUI app's pages and the port's pages read the change alike.
/// The page builds once and follows `UserDefaults` and the selected player.
@MainActor
final class UKSettingsViewController: UKSettingsScrollPage {
    private let topic: SettingsTopic?
    private let hasThirdPartyLicenses: Bool
    private var didBuild = false
    private var didFade = false
    private var cardsByID: [String: UIView] = [:]
    private var linkRows: [AppRoute: UKSettingsLinkRow] = [:]
    private var pageTopScrollEdge: UKScrollEdge?
    private var toggles: [() -> Void] = []
    private var refreshers: [() -> Void] = []
    private var artworkCacheSettings: [UKArtworkCacheSettingsRows] = []
    private var unifiedSyncSettings: UKUnifiedSyncSettings?
    private var serviceInfo: UKSettingsServiceInfoSection?
    private var serviceVersion: String?
    private var serviceVersionFailed = false
    private var versionRow: UKSettingsValueRow?
    private var versionTask: Task<Void, Never>?
    private let observations = UKObservationBag()
    nonisolated(unsafe) private var defaultsObserver: NSObjectProtocol?
    private var lastIcons: Bool?
    private var lastHasPlayer: Bool?
    private var feedbackEnabled = false
    private var feedbackTask: Task<Void, Never>?
    private var feedbackSent = FeedbackSentPresentation()
    private var feedbackRows: [FeedbackKind: UIView] = [:]
    private weak var rootTopicGrid: UKProfileColumnGrid?
    private let resetSyncNotice = UKLabel("Sync settings weren't re-enabled while offline.", style: .footnote)

    /// Creates the page.
    ///
    /// - Parameters:
    ///   - context: The page's context.
    ///   - topic: A topic to show alone, or nil for the Settings list.
    ///   - hasThirdPartyLicenses: Whether this build uses any third-party software (defaults to
    ///     ``LicenseManifest/hasThirdPartyLicenses``).
    init(
        context: UKContext,
        topic: SettingsTopic? = nil,
        hasThirdPartyLicenses: Bool = LicenseManifest.hasThirdPartyLicenses
    ) {
        self.topic = topic
        self.hasThirdPartyLicenses = hasThirdPartyLicenses
        super.init(context: context)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
    }

    private var hasPlayer: Bool { context.session.selectedPlayer != nil }

    /// The two-column root can use the shared readable width cap; topics stay single-column.
    override var settingsMaximumColumnWidth: CGFloat {
        rootTopicColumns == 2 ? ReadableWidthContainer.maxWidth(columns: 2) : Self.columnWidth
    }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        ukSetPageTitle(
            topic?.pageTitle ?? "Settings",
            role: topic == nil ? .root : .page
        )
        pageTopScrollEdge = UKScrollEdge(scrollView: scrollView)
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UKSettings.didChange, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.settingsChanged() } }
        observations.observe { [weak self] in
            guard let self else { return }
            let player = context.session.selectedPlayer?.accountId
            _ = player
            playerChanged()
        }
        observations.observe { [weak self] in
            _ = self?.context.shell?.splitSelection
            self?.updateOpenDetail()
        }
        build()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if topic != nil { ukInstallAccountItems() }
        serviceInfo?.startPolling()
        loadServiceVersionIfNeeded()
        loadFeedbackAvailability()
        if !didFade {
            didFade = true
            for (index, card) in column.arrangedSubviews.enumerated() {
                UKFadeIn.fadeIn(card, staggerIndex: index)
            }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        updateOpenDetail()
        unifiedSyncSettings?.focusRequested()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        serviceInfo?.stopPolling()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard let rootTopicGrid else { return }
        let columns = rootTopicColumns
        if rootTopicGrid.columns != .fixed(columns) { rootTopicGrid.columns = .fixed(columns) }
        if rootTopicGrid.bounds.width > 0 { rootTopicGrid.prepare(width: rootTopicGrid.bounds.width) }
    }

    // MARK: Building

    private func build() {
        var cards: [UIView] = []
        func add(_ id: String, _ view: UIView) {
            cardsByID[id] = view
            cards.append(view)
        }
        if let topic {
            for card in topicCards(topic) {
                add(card.id, card.view)
            }
        } else {
            add("app-settings", topicRow(.appSettings))
            add("sync-settings", topicRow(.syncSettings))
            add("score-and-path", topicRow(.scoreAndPath))
            add("leaderboard", topicRow(.leaderboard))
            add("accessibility", topicRow(.accessibility))
            add("item-shop", topicRow(.itemShop))
            add("show-instruments", topicRow(.instruments))
            add("show-metadata", topicRow(.metadata))
            add("version", topicRow(.version))
            add("service-info", topicRow(.serviceInfo))
            if SettingsFixtureTools.isEnabled() { add("fixture", UKSettingsFixtureTools(session: context.session)) }
            add("first-run", topicRow(.firstRun))
            if hasThirdPartyLicenses { add("licenses", licensesRow()) }
            add("privacy-policy", topicRow(.privacyPolicy))
        }
        if topic == nil {
            let grid = UKProfileColumnGrid(
                columns: .fixed(rootTopicColumns), spacing: WideColumns.spacing,
                rowSpacing: Self.cardSpacing
            )
            grid.layoutProvider = { [weak self] in self?.ukLayout ?? .standardPhone }
            grid.setCells(cards)
            grid.accessibilityIdentifier = "fst.settings.root.grid"
            rootTopicGrid = grid
            let reset = resetBlock()
            cardsByID["reset"] = reset
            setCards([grid, reset])
        } else {
            setCards(cards)
        }
        didBuild = true
        lastIcons = UKSettings.bool("fst.settings.showInstrumentIcons", default: true)
        lastHasPlayer = hasPlayer
        syncAll()
        updateOpenDetail()
    }

    /// Settings' root topics pair only as a full-width regular page at non-accessibility text.
    var rootTopicColumns: Int {
        guard topic == nil, !ukIsNarrowedBySplit,
              !traitCollection.preferredContentSizeCategory.isAccessibilityCategory else { return 1 }
        return WideColumns.count(layout: ukLayout, width: scrollView.bounds.width)
    }

    // MARK: Following settings

    private func settingsChanged() {
        guard didBuild else { return }
        let icons = UKSettings.bool("fst.settings.showInstrumentIcons", default: true)
        syncAll()
        if icons != lastIcons {
            lastIcons = icons
            replaceMetadataCard()
        }
    }

    private func playerChanged() {
        guard didBuild else { return }
        let has = hasPlayer
        guard has != lastHasPlayer else { return }
        lastHasPlayer = has
        replaceMetadataCard()
    }

    private func syncAll() {
        toggles.forEach { $0() }
        artworkCacheSettings.forEach { $0.sync() }
        refreshers.forEach { $0() }
    }

    /// Rebuilds the Show Instrument Metadata card in place: its description and each
    /// switch's state follow the selected player and Show Instrument Icons.
    private func replaceMetadataCard() {
        guard topic == .metadata else { return }
        let id = SettingsTopic.metadata.rawValue
        guard let old = cardsByID[id], let index = column.arrangedSubviews.firstIndex(of: old) else { return }
        toggles.removeAll()
        let new = metadataCard(titled: false)
        column.removeArrangedSubview(old)
        old.removeFromSuperview()
        column.insertArrangedSubview(new, at: index)
        cardsByID[id] = new
        syncAll()
    }

    private func updateOpenDetail() {
        let open = ukOpenDetail
        for (route, row) in linkRows { row.isOpen = route == open }
    }

    // MARK: Cards

    private func toggle(
        _ title: String, detail: String? = nil, key: String, default fallback: Bool, inverted: Bool = false,
        label: String? = nil, hint: String? = nil, identifier: String, leading: UIView? = nil,
        onChange: ((Bool) -> Void)? = nil
    ) -> UKSettingsToggleRow {
        let row = UKSettingsToggleRow(
            title: title, detail: detail, key: key, default: fallback, inverted: inverted,
            accessibilityLabel: label, hint: hint, identifier: identifier, leading: leading
        )
        row.onChange = onChange
        toggles.append { [weak row] in row?.sync() }
        return row
    }

    private func appSettings() -> UIView {
        let topic = SettingsTopic.appSettings
        let section = UKSettingsSection(topic.rowTitle, titled: false)
        var rows: [UIView] = []
        rows.append(toggle(
            "Show Instrument Icons",
            detail: "Display instrument icons on each song row showing which parts have leaderboard scores or FCs.",
            key: "fst.settings.showInstrumentIcons", default: true,
            hint: "Shows score and full combo status for each enabled chart on unfiltered Songs cards when a player is selected",
            identifier: "fst.settings.show-instrument-icons"
        ))
        let opacity = UKSettingsCardOpacityBlock()
        rows.append(opacity)
        refreshers.append { [weak opacity] in opacity?.sync() }
        rows.append(toggle(
            "Enable Independent Song Row Visual Order",
            detail: "When enabled, the metadata display order on song rows is controlled separately from sort priority. "
                + "When disabled, metadata follows sort priority order.",
            key: "fst.settings.enableVisualOrder", default: false, identifier: "fst.settings.enable-visual-order"
        ))
        let order = UKSettingsAccordionRow(isOpen: UKSettings.bool("fst.settings.enableVisualOrder", default: false)) { [unowned self] in
            return reorderBlock(SettingsTopic.songRowOrder.rowTitle, detail: SettingsTopic.songRowOrder.subtitle) { songRowOrderList() }
        }
        refreshers.append { [weak order] in order?.follow(UKSettings.bool("fst.settings.enableVisualOrder", default: false)) }
        rows.append(order)
        if feedbackEnabled { rows.append(contentsOf: appSettingsFeedbackRows()) }
        section.setRows(rows)
        return section
    }

    private func syncSettingsCards() -> [(id: String, view: UIView)] {
        let syncSection = UKSettingsSection(
            "Sync", headerIdentifier: "fst.settings.sync.section.sync"
        )
        let networkSection = UKSettingsSection(
            "Network Settings", headerIdentifier: "fst.settings.sync.section.network"
        )
        let storageSection = UKSettingsSection(
            "Manage Storage", headerIdentifier: "fst.settings.sync.section.storage"
        )
        let artworkCache = UKArtworkCacheSettingsRows(session: context.session, presenter: self)
        artworkCacheSettings.append(artworkCache)
        let unified = UKUnifiedSyncSettings(session: context.session, presenter: self, artwork: artworkCache.toggle)
        unifiedSyncSettings = unified
        artworkCache.onClearResult = { [weak unified] cleared, message in
            unified?.recordClearResult(cleared, message: message, announce: false)
        }
        syncSection.setRows([
            unified.overview, unified.accordion, unified.now, unified.clearErrorRow,
        ])
        networkSection.setRows([
            artworkCache.cellularToggle,
            artworkCache.imageArtCellularToggle,
        ])
        storageSection.setRows([unified.storage.first { $0.domain == .songs }!, artworkCache.storageRow]
            + unified.storage.filter { $0.domain != .songs && $0.domain != .albumArt })
        refreshers.append { [weak unified] in unified?.sync() }
        let clearBlock = UKSettingsButtons.destructiveBlock(
            title: "Clear Synced Data",
            subtitle: "Remove everything Festival Score Tracker has synced to this device.",
            buttonTitle: "Clear All Synced Data",
            identifier: "fst.settings.sync.clear-all",
            enabled: SyncStorageModel.canClearAll(isClearing: context.session.isClearingSyncedData)
        ) { [weak artworkCache] source in
            artworkCache?.confirmClear(
                from: source, confirmFocus: source, clearsAll: true
            )
        }
        let refreshClear = { [weak clearButton = clearBlock.button, weak session = context.session] in
            let enabled = SyncStorageModel.canClearAll(isClearing: session?.isClearingSyncedData ?? false)
            if let clearButton {
                clearButton.isEnabled = enabled
            }
        }
        artworkCache.onStorageStateChanged = refreshClear
        refreshers.append(refreshClear)
        refreshClear()
        return [
            ("sync-section", syncSection),
            ("areas-section", unified.areas),
            ("network-section", networkSection),
            ("storage-section", storageSection),
            ("clear-synced-data", clearBlock.view),
        ]
    }

    private func leaderboardSettings() -> UIView {
        let topic = SettingsTopic.leaderboard
        let section = UKSettingsSection(topic.rowTitle, titled: false)
        section.setRows([toggle(
            "Enable Experimental Leaderboard Ranks",
            detail: "Enable this to see more ranking mechanisms in the Leaderboards page.",
            key: ExperimentalRanks.storageKey, default: ExperimentalRanks.defaultValue,
            hint: "Adds Adjusted, Weighted, FC Rate and Max Score to Rank By on Leaderboards, Rivals and Bands",
            identifier: "fst.settings.experimental-ranks"
        )])
        return section
    }

    private func invalidScoreRows() -> [UIView] {
        let filter = toggle(
            "Filter Invalid Scores",
            detail: "When enabled, the app will attempt to filter out invalid leaderboard values based on the maximum "
                + "score derived from the CHOpt path.",
            key: "fst.settings.filterInvalidScores", default: false, identifier: "fst.settings.filter-invalid-scores"
        )
        var leeway: UKSettingsLeewayBlock?
        let accordion = UKSettingsAccordionRow(isOpen: UKSettings.bool("fst.settings.filterInvalidScores", default: false)) {
            let block = UKSettingsLeewayBlock()
            leeway = block
            return block
        }
        refreshers.append { [weak accordion] in
            accordion?.follow(UKSettings.bool("fst.settings.filterInvalidScores", default: false))
            leeway?.sync()
        }
        return [filter, accordion]
    }

    private func pathRows() -> [UIView] {
        let choice = UKSettingsChoiceRow<PathDisplayMode>(
            title: "CHOpt Path Default View",
            detail: "Choose whether CHOpt paths open as an image or text table by default.",
            key: "fst.settings.pathDefaultView", default: .image, label: \.label,
            identifier: "fst.settings.path-default-view"
        )
        refreshers.append { [weak choice] in choice?.sync() }
        let columns = reorderBlock(
            "CHOpt Text Path Column Order", detail: "Choose the order columns appear in the CHOpt text path view."
        ) { pathColumnList() }
        return [choice, columns]
    }

    /// An inline reorder list with its bold title and description.
    private func reorderBlock(_ title: String, detail: String, list: () -> UIView) -> UIView {
        let heading = UKSettingLabel(title, detail: detail, isHeading: true)
        let stack = UIStackView(arrangedSubviews: [heading, list()])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    // MARK: Feedback

    /// Show the feedback rows once the service reports in-app feedback is on (pure
    /// `GET /api/features`); off or unreadable keeps them hidden.
    private func loadFeedbackAvailability() {
        guard topic == .appSettings, !feedbackEnabled, feedbackTask == nil else { return }
        let session = context.session
        feedbackTask = Task { [weak self] in
            let enabled = (try? await session.client().feedbackEnabled()) ?? false
            guard let self else { return }
            feedbackTask = nil
            guard enabled else { return }
            feedbackEnabled = true
            if let section = cardsByID[SettingsTopic.appSettings.rawValue] as? UKSettingsSection {
                section.appendRows(appSettingsFeedbackRows())
            }
        }
    }

    private func appSettingsFeedbackRows() -> [UIView] {
        [
            feedbackRow(.bug, detail: "Tell us about something that isn't working.", action: "Report"),
            feedbackRow(.feature, detail: "Suggest something new for Festival Score Tracker.", action: "Request"),
        ]
    }

    private func feedbackRow(_ kind: FeedbackKind, detail: String, action: String) -> UIView {
        let row = UKSettingsShowRow(
            title: kind.formTitle, detail: detail, action: action, hint: "Opens a form that files it on GitHub",
            identifier: "fst.settings.feedback.\(kind.rawValue)"
        ) { [weak self] in self?.openFeedback(kind) }
        feedbackRows[kind] = row
        return row
    }

    private func openFeedback(_ kind: FeedbackKind) {
        UKFeedbackFormViewController.present(
            kind: kind, session: context.session, from: self,
            onSent: { [weak self] in self?.feedbackSent.formFinished($0) },
            onDismiss: { [weak self] in
                guard let self else { return }
                feedbackSent.formDismissed()
                showFeedbackSent()
            }
        )
    }

    /// The filed form's "Report Sent" alert, shown over Settings only after its sheet has gone.
    private func showFeedbackSent() {
        guard let notice = feedbackSent.shown else { return }
        let alert = UIAlertController(title: notice.title, message: notice.message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Done", style: .cancel) { [weak self] _ in
            guard let self, let kind = feedbackSent.acknowledge(), let row = feedbackRows[kind] else { return }
            UIAccessibility.post(notification: .layoutChanged, argument: row)
            AccessibilityFocusTrace.shared.record("fst.settings.feedback.\(kind.rawValue): \(row.accessibilityLabel ?? "")")
        })
        present(alert, animated: true) {
            UKAlertIdentifiers.apply(["Done": "fst.settings.feedback.done"], in: alert.view)
        }
    }

    // MARK: Reorder lists

    private func songRowOrderList() -> UIView {
        let host = UIView()
        host.translatesAutoresizingMaskIntoConstraints = false
        var signature: String?
        let refresh = { [weak self, weak host] in
            guard let self, let host else { return }
            let visible = visibleVisualOrder()
            let current = visible.map(\.rawValue).joined(separator: ",")
            guard current != signature else { return }
            signature = current
            host.subviews.forEach { $0.removeFromSuperview() }
            let content: UIView
            if visible.isEmpty {
                content = UKLabel("No metadata fields are currently visible.", style: .subheadline)
            } else {
                content = UKSettingsReorderList(
                    items: visible, identifier: "fst.settings.song-row-order", label: { $0.reorderLabel }, key: { $0.rawValue }
                ) { reordered in
                    let full = MetadataField.savedSongRowOrder(UKSettingsStore.string(
                        "fst.settings.songRowVisualOrder", default: SettingsOrder.encode(MetadataField.defaultSongRowOrder)
                    ))
                    UKSettingsStore.set(
                        SettingsOrder.encode(SettingsReorder.merging(visible: reordered, into: full)),
                        forKey: "fst.settings.songRowVisualOrder"
                    )
                }
            }
            ukPin(content, in: host)
        }
        refreshers.append(refresh)
        refresh()
        return host
    }

    private func pathColumnList() -> UIView {
        let host = UIView()
        host.translatesAutoresizingMaskIntoConstraints = false
        var signature: String?
        let refresh = { [weak host] in
            guard let host else { return }
            let raw = UKSettingsStore.string("fst.settings.pathColumnOrder", default: SettingsOrder.encode(PathColumnKey.allCases))
            let order: [PathColumnKey] = SettingsOrder.decode(raw)
            let current = order.map(\.rawValue).joined(separator: ",")
            guard current != signature else { return }
            signature = current
            host.subviews.forEach { $0.removeFromSuperview() }
            let list = UKSettingsReorderList(
                items: order, identifier: "fst.settings.path-column-order", label: { $0.label }, key: { $0.rawValue }
            ) { UKSettingsStore.set(SettingsOrder.encode($0), forKey: "fst.settings.pathColumnOrder") }
            ukPin(list, in: host)
        }
        refreshers.append(refresh)
        refresh()
        return host
    }

    /// The saved Song row order limited to currently visible metadata fields.
    private func visibleVisualOrder() -> [MetadataField] {
        MetadataField.savedSongRowOrder(UKSettingsStore.string(
            "fst.settings.songRowVisualOrder", default: SettingsOrder.encode(MetadataField.defaultSongRowOrder)
        )).filter { UKSettings.bool(Self.metadataKey($0), default: true) }
    }

    // MARK: Accessibility, shop, instruments, metadata

    private func accessibilityCard(titled: Bool) -> UIView {
        let section = UKSettingsSection(
            "Accessibility",
            note: SettingsCopy.accessibilitySubtitle(systemSettingsName: SettingsCopy.deviceSettingsName),
            titled: titled
        )
        section.setRows([
            toggle("Reduce Motion", key: "fst.accessibility.reduceMotion", default: false, identifier: "fst.settings.reduce-motion"),
            toggle("Disable Animated Artwork", key: "fst.accessibility.disableAnimatedArtwork", default: false, identifier: "fst.settings.disable-artwork-animation"),
            toggle("Increase Contrast", key: "fst.accessibility.moreContrast", default: false, identifier: "fst.settings.more-contrast"),
            toggle(
                "Reduce Transparency", detail: "Replaces glass with solid surfaces.", key: "fst.accessibility.lessTransparency",
                default: false, identifier: "fst.settings.less-transparency"
            ),
        ])
        return section
    }

    private func itemShopCard(titled: Bool) -> UIView {
        let section = UKSettingsSection("Item Shop", titled: titled)
        let highlights = toggle(
            "Highlight Shop Items", key: "fst.settings.disableShopHighlighting", default: false, inverted: true,
            identifier: "fst.settings.shop-highlights"
        )
        let hide = toggle(
            "Hide Item Shop", detail: "Also hides its menu entry. Your highlight preference is retained.",
            key: "fst.settings.hideShop", default: false, identifier: "fst.settings.hide-shop"
        )
        refreshers.append { [weak highlights] in
            highlights?.isRowEnabled = !UKSettings.bool("fst.settings.hideShop", default: false)
        }
        section.setRows([hide, highlights])
        return section
    }

    private static let instrumentKeys: [Instrument: String] = [
        .lead: "fst.settings.showLead", .bass: "fst.settings.showBass", .drums: "fst.settings.showDrums",
        .vocals: "fst.settings.showVocals", .proLead: "fst.settings.showProLead", .proBass: "fst.settings.showProBass",
        .karaoke: "fst.settings.showKaraoke", .proCymbals: "fst.settings.showProCymbals", .proDrums: "fst.settings.showProDrums",
    ]

    private func instrumentsCard(titled: Bool) -> UIView {
        let section = UKSettingsSection("Show Instruments", titled: titled)
        var rows: [UKSettingsToggleRow] = []
        for instrument in Instrument.allCases {
            let key = Self.instrumentKeys[instrument] ?? "fst.settings.show\(instrument.rawValue)"
            let icon = UKInstrumentIconView(instrument, size: 28, hidesFromAccessibility: true)
            let row = toggle(
                instrument.label, key: key, default: true, label: instrument.label,
                identifier: "fst.settings.instrument.\(instrument.rawValue)", leading: icon
            )
            rows.append(row)
        }
        refreshers.append { [rows] in
            let count = Instrument.allCases.filter { UKSettings.bool(Self.instrumentKeys[$0] ?? "", default: true) }.count
            for (instrument, row) in zip(Instrument.allCases, rows) {
                let shown = UKSettings.bool(Self.instrumentKeys[instrument] ?? "", default: true)
                row.isRowEnabled = !SettingsCopy.instrumentSwitchDisabled(isShown: shown, visibleCount: count)
            }
        }
        section.setRows(rows)
        return section
    }

    private static func metadataKey(_ field: MetadataField) -> String {
        "fst.settings.metadata" + field.rawValue.prefix(1).uppercased() + field.rawValue.dropFirst()
    }

    private func metadataCard(titled: Bool) -> UIView {
        let player = hasPlayer
        let section = UKSettingsSection(
            "Show Instrument Metadata",
            note: SettingsCopy.metadataSubtitle(
                hasPlayer: player, showInstrumentIcons: UKSettings.bool("fst.settings.showInstrumentIcons", default: true)
            ),
            titled: titled
        )
        var rows: [UIView] = []
        for field in MetadataField.allCases {
            let row = toggle(
                field.label, key: Self.metadataKey(field), default: true,
                hint: SettingsCopy.metadataHint(for: field, hasPlayer: player),
                identifier: "fst.settings.metadata.\(field.rawValue)"
            )
            row.isRowEnabled = !SettingsCopy.metadataSwitchDisabled(field, hasPlayer: player)
            rows.append(row)
        }
        section.setRows(rows)
        return section
    }

    // MARK: Version

    private func versionCard(titled: Bool) -> UIView {
        let section = UKSettingsSection("Festival Score Tracker Version", titled: titled)
        let info = Bundle.main.infoDictionary
        let app = UKSettingsValueRow(
            "App Version", value: AppBuildInfo.versionText(info), spokenValue: AppBuildInfo.spokenVersionText(info),
            identifier: "fst.settings.app-version"
        )
        let build = UKSettingsValueRow(
            "Build Configuration", value: SettingsCopy.buildConfigurationText, identifier: "fst.settings.build"
        )
        let service = UKSettingsValueRow(
            "Service Version", value: SettingsCopy.serviceVersionText(version: serviceVersion, failed: serviceVersionFailed),
            identifier: "fst.settings.service-version"
        )
        versionRow = service
        let whatsNew = UKSettingsShowRow(
            title: "What's New", detail: "Recent changes to Festival Score Tracker.", action: "Show",
            hint: "Shows the latest changelog", identifier: "fst.settings.whats-new"
        ) { [weak self] in
            guard let self else { return }
            UKWhatsNew.present(session: context.session, from: self)
        }
        section.setRows([app, build, service, whatsNew])
        return section
    }

    private func loadServiceVersionIfNeeded() {
        guard versionRow != nil, serviceVersion == nil, versionTask == nil else { return }
        let session = context.session
        versionTask = Task { [weak self] in
            do {
                let value = try await session.client().serviceVersion()
                self?.serviceVersion = value
                self?.serviceVersionFailed = false
            } catch {
                if error is CancellationError { self?.versionTask = nil; return }
                if let urlError = error as? URLError, urlError.code == .cancelled { self?.versionTask = nil; return }
                self?.serviceVersionFailed = true
            }
            self?.versionRow?.setValue(
                SettingsCopy.serviceVersionText(version: self?.serviceVersion, failed: self?.serviceVersionFailed ?? false)
            )
            self?.versionTask = nil
        }
    }

    private func serviceInfoCard(titled: Bool) -> UIView {
        let section = UKSettingsServiceInfoSection(session: context.session, titled: titled)
        serviceInfo = section
        return section
    }

    // MARK: Link rows

    private func licensesRow() -> UIView {
        let row = UKSettingsLinkRow(
            title: "Licenses", subtitle: "Open source package license details.", label: "View Licenses",
            identifier: "fst.settings.licenses"
        ) { [weak self] in self?.open(.licenses) }
        linkRows[.licenses] = row
        return row
    }

    private func topicRow(_ topic: SettingsTopic) -> UIView {
        let route = AppRoute.settingsTopic(topic)
        let row = UKSettingsLinkRow(
            title: topic.rowTitle, subtitle: topic.subtitle, label: topic.rowTitle, identifier: topic.accessibilityIdentifier
        ) { [weak self] in
            guard let self else { return }
            if topic == .privacyPolicy, ukSectionStack?.geometry == nil {
                UKPrivacyPolicyViewController.present(from: self)
            } else {
                open(route)
            }
        }
        linkRows[route] = row
        return row
    }

    private func open(_ route: AppRoute) {
        context.navigator?.selectDetail(route)
        DispatchQueue.main.async { [weak self] in self?.updateOpenDetail() }
    }

    // MARK: Topics

    private func topicCards(
        _ topic: SettingsTopic
    ) -> [(id: String, view: UIView)] {
        if topic == .syncSettings {
            return syncSettingsCards()
        }
        return [(topic.rawValue, topicContent(topic))]
    }

    private func topicContent(_ topic: SettingsTopic) -> UIView {
        switch topic {
        case .appSettings:
            return appSettings()
        case .syncSettings:
            return syncSettingsCards()[0].view
        case .scoreAndPath:
            let section = UKSettingsSection(topic.rowTitle, titled: false)
            section.setRows(pathRows() + invalidScoreRows())
            return section
        case .leaderboard:
            return leaderboardSettings()
        case .songRowOrder:
            let section = UKSettingsSection(topic.rowTitle, titled: false)
            let host = UIView()
            host.translatesAutoresizingMaskIntoConstraints = false
            var built: Bool?
            let refresh = { [weak self, weak host] in
                guard let self, let host else { return }
                let enabled = UKSettings.bool("fst.settings.enableVisualOrder", default: false)
                guard enabled != built else { return }
                built = enabled
                host.subviews.forEach { $0.removeFromSuperview() }
                if enabled {
                    ukPin(songRowOrderList(), in: host)
                } else {
                    let note = UKLabel(
                        "Turn on Enable Independent Song Row Visual Order to choose this order.", style: .subheadline
                    )
                    note.accessibilityIdentifier = "fst.settings.song-row-order.off"
                    ukPin(note, in: host)
                }
            }
            refreshers.append(refresh)
            refresh()
            section.setRows([host])
            return section
        case .paths:
            let section = UKSettingsSection(topic.rowTitle, titled: false)
            section.setRows(pathRows())
            return section
        case .accessibility: return accessibilityCard(titled: false)
        case .itemShop: return itemShopCard(titled: false)
        case .instruments: return instrumentsCard(titled: false)
        case .metadata: return metadataCard(titled: false)
        case .version: return versionCard(titled: false)
        case .serviceInfo: return serviceInfoCard(titled: false)
        case .firstRun: return UKFirstRunSettingsSection(session: context.session, titled: false)
        case .privacyPolicy:
            let content = UKPrivacyPolicyContent.make()
            let holder = UIView()
            content.translatesAutoresizingMaskIntoConstraints = false
            holder.addSubview(content)
            NSLayoutConstraint.activate([
                content.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: 4),
                content.trailingAnchor.constraint(equalTo: holder.trailingAnchor, constant: -4),
                content.topAnchor.constraint(equalTo: holder.topAnchor), content.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
            ])
            return holder
        }
    }

    // MARK: Reset

    private func resetBlock() -> UIView {
        let block = UKSettingsButtons.destructiveBlock(
            title: "Reset Settings",
            subtitle: "Restore all settings to their default values.",
            buttonTitle: "Reset App Settings",
            identifier: "fst.settings.reset"
        ) { [weak self] button in
            self?.confirmReset(from: button)
        }.view
        resetSyncNotice.isHidden = true
        resetSyncNotice.accessibilityIdentifier = "fst.settings.sync.reset-offline"
        let stack = UIStackView(arrangedSubviews: [block, resetSyncNotice])
        stack.axis = .vertical
        stack.spacing = 8
        return stack
    }

    private func confirmReset(from source: UIView) {
        let alert = UIAlertController(
            title: "Reset Settings",
            message: "Are you sure you want to restore all settings to their default values? "
                + "Your profile, song filters and navigation history will remain.",
            preferredStyle: .actionSheet
        )
        alert.addAction(UIAlertAction(title: "Reset App Settings", style: .destructive) { [weak self] _ in self?.resetAppSettings() })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.popoverPresentationController?.sourceView = source
        alert.popoverPresentationController?.sourceRect = source.bounds
        present(alert, animated: true)
    }

    /// Restore app settings only, never a selected profile or Songs navigation.
    func resetAppSettings() {
        UKCardOpacity.cancelPreview()
        let result = SettingsRegistry.resetAll(connectivity: context.session.syncActivity.connectivity)
        resetSyncNotice.isHidden = !result.skippedOfflineSyncDomains
        if result.skippedOfflineSyncDomains {
            UIAccessibility.post(notification: .announcement, argument: "Sync settings weren't re-enabled while offline.")
        }
        syncAll()
    }
}

/// Pins `content` to all four edges of `host`.
@MainActor
private func ukPin(_ content: UIView, in host: UIView) {
    content.translatesAutoresizingMaskIntoConstraints = false
    host.addSubview(content)
    NSLayoutConstraint.activate([
        content.leadingAnchor.constraint(equalTo: host.leadingAnchor), content.trailingAnchor.constraint(equalTo: host.trailingAnchor),
        content.topAnchor.constraint(equalTo: host.topAnchor), content.bottomAnchor.constraint(equalTo: host.bottomAnchor),
    ])
}
#endif
