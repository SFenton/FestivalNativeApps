#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore

// MARK: - Settings panes

/// The native Settings window's panes, sharing only the process-wide session and preference
/// policies. A pane is built once; observations update rows without resetting scroll or focus.
@MainActor
final class AKSettingsViewController: AKPageController {
    let pane: SettingsPane
    private let topic: SettingsTopic?
    private let hasLicenses: Bool
    private let preferences: UserDefaults
    private let buildInfo: [String: Any]?
    private let clear: ClearOperation?
    private let scroll = NSScrollView()
    private let column = NSStackView()
    private var sections: [NSView] = []
    private let reflow = AKReflow()
    private var top: NSLayoutConstraint?
    private var width: NSLayoutConstraint?
    private var rows: [String: AKSettingsToggle] = [:]
    private var valueRows: [String: NSView] = [:]
    private var actions: [String: AKSettingsAction] = [:]
    private var clearFailures: [ClearScope: NSStackView] = [:]
    private var songOrder: AKSettingsReorder?
    private var pathOrder: AKSettingsReorder?
    private var feedbackSection: NSView?
    private var syncProgress: NSView?
    private var syncStorageClear: NSButton?
    private lazy var serviceProgress = AKServiceProgressBar()
    private var serviceRows: NSStackView?
    private var observations: [AKObservation] = []
    private var feedbackTask: Task<Void, Never>?
    private var serviceTask: Task<Void, Never>?
    private var versionTask: Task<Void, Never>?
    private var defaultsObserver: NSObjectProtocol?
    private var feedbackEnabled = false
    private var serviceVersion: String?
    private var serviceVersionFailed = false
    private var lastSyncPhase: ArtworkSyncPhase?
    private var revealedSync = false
    private var syncProgressTask: Task<Void, Never>?
    private var syncProgressVisible = false
    private var lastPlayer: String?
    private var lastIcons: Bool?
    private var lastVisualOrder: Bool?
    private var sent = FeedbackSentPresentation()
    private var feedback: AKSettingsFeedbackController?
    private var pendingFeedback: FeedbackKind?
    private var clearBusy = false
    private var currentTopic: SettingsTopic?
    private var usingColumns = false
    private var publicationStatus: NSTextField?
    var announce: @MainActor (NSView, String) -> Void = { view, message in
        if NSWorkspace.shared.isVoiceOverEnabled {
            NSAccessibility.post(element: view, notification: .announcementRequested, userInfo: [.announcement: message])
        }
    }

    typealias ClearOperation = @MainActor (ClearScope) async -> Bool

    /// The explicit clear operations have separate recovery locations and retry actions.
    enum ClearScope: Hashable, CaseIterable {
        case artwork, all

        var source: String {
            self == .artwork ? "fst.settings.sync-storage.clear" : "fst.settings.sync.clear-all"
        }

        var failure: String {
            self == .artwork ? "fst.settings.sync-storage.error" : "fst.settings.sync.clear-all.error"
        }

        var retry: String {
            self == .artwork ? "fst.settings.sync-storage.retry" : "fst.settings.sync.clear-all.retry"
        }

        var message: String {
            self == .artwork ? "Couldn’t clear album art. Try again." : "Couldn’t clear all synced data. Try again."
        }
    }

    override var activeScrollView: NSScrollView? { scroll }

    /// - Parameters:
    ///   - context: The owning section's shared context.
    ///   - pane: The native pane to render.
    ///   - topic: An optional deep link, rendered as a subset.
    ///   - hasLicenses: The actual bundled manifest, injectable for hosted tests.
    ///   - preferences: The app preference domain, isolated when hosted.
    ///   - buildInfo: The bundle metadata, or nil to use the running bundle.
    ///   - clear: An optional clear operation for isolated failure tests; nil uses the session.
    init(context: AKContext, pane: SettingsPane, topic: SettingsTopic? = nil,
         hasLicenses: Bool = LicenseManifest.hasThirdPartyLicenses,
         preferences: UserDefaults = .standard, buildInfo: [String: Any]? = nil,
         clear: ClearOperation? = nil) {
        self.pane = pane
        self.topic = topic
        self.hasLicenses = hasLicenses
        self.preferences = preferences
        self.buildInfo = buildInfo
        self.clear = clear
        super.init(context: context)
        title = topic?.pageTitle ?? pane.title
    }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 860, height: 620))
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.setAccessibilityIdentifier("fst.settings.page.scroll")
        AKLayout.pin(scroll, in: view)
        let document = AKScrollDocument()
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 28
        column.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(column)
        top = column.topAnchor.constraint(equalTo: document.topAnchor, constant: 20)
        width = column.widthAnchor.constraint(lessThanOrEqualToConstant: 680)
        let preferredWidth = column.widthAnchor.constraint(equalTo: document.widthAnchor, constant: -40)
        // Let the window grow beyond the single-column cap to reach the two-column breakpoint.
        preferredWidth.priority = .init(NSLayoutConstraint.Priority.windowSizeStayPut.rawValue - 1)
        NSLayoutConstraint.activate([
            column.centerXAnchor.constraint(equalTo: document.centerXAnchor),
            column.leadingAnchor.constraint(greaterThanOrEqualTo: document.leadingAnchor, constant: 20),
            column.trailingAnchor.constraint(lessThanOrEqualTo: document.trailingAnchor, constant: -20),
            column.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -32),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            document.heightAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.heightAnchor),
            top!, width!, preferredWidth,
        ])
        build()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        guard wantsColumns != usingColumns else { return }
        let focused = view.window?.firstResponder as? NSView
        let restore = focused?.isDescendant(of: column) == true
        let items = sections.map { AKReflow.Item($0) }
        reflow.capture(items, in: column)
        arrangeSections()
        scroll.layoutSubtreeIfNeeded()
        if restore, let focused {
            view.window?.makeFirstResponder(focused)
            focused.scrollToVisible(focused.bounds)
        }
        reflow.play(items, in: column)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let source = (notification.object as? UserDefaults).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                guard let self, source == nil || source == ObjectIdentifier(self.preferences) else { return }
                self.settingsChanged()
            }
        }
        observations = [
            AKObservation(track: { [weak self] in
                _ = self?.context.session.selectedPlayer?.accountId
                _ = self?.context.session.artworkSyncEngine.settingsProgress
                _ = self?.context.session.syncStorage.bytes
                _ = self?.context.session.isClearingSyncedArtwork
            }, apply: { [weak self] in self?.sessionChanged() }),
        ]
        lastPlayer = context.session.selectedPlayer?.accountId
        lastIcons = setting("fst.settings.showInstrumentIcons")
        lastVisualOrder = setting("fst.settings.enableVisualOrder")
        settingsChanged()
        loadFeedback()
        if pane == .about || topic == .version { loadVersion() }
        if pane == .service || topic == .serviceInfo { loadService() }
        if let topic { revealTopic(topic) }
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
        defaultsObserver = nil
        observations.forEach { $0.cancel() }
        observations = []
        feedbackTask?.cancel()
        feedbackTask = nil
        serviceTask?.cancel()
        serviceTask = nil
        versionTask?.cancel()
        versionTask = nil
        syncProgressTask?.cancel()
        syncProgressTask = nil
    }

    override func publicationDidChange() {
        if pane == .service || topic == .serviceInfo { loadService() }
    }

    // MARK: - Content

    private var wantsColumns: Bool {
        topic == nil && (pane == .general || pane == .songs || pane == .paths)
            && view.bounds.width >= 760 && WideColumns.count(size: view.bounds.size) == 2
    }

    private func build() {
        rows = [:]
        valueRows = [:]
        actions = [:]
        clearFailures = [:]
        reflow.settle()
        if let topic, context.surface != .settingsWindow {
            sections = [topicSection(topic)]
        } else {
            switch pane {
            case .general:
                sections = [accessibilitySection(), shopSection(), leaderboardSection(), feedbackSectionView(), resetSection()]
            case .sync:
                sections = [syncSection(), networkSection(), storageSection(), clearSection()]
            case .songs:
                sections = [songRowsSection(), instrumentsSection(), metadataSection()]
            case .paths:
                sections = [pathsSection(), invalidSection()]
            case .guides:
                sections = [guidesSection()]
            case .service:
                sections = [serviceSection()]
            case .about:
                sections = [versionSection(), linksSection()]
            }
        }
        arrangeSections()
    }

    /// Reparent the same controls at a width breakpoint without resetting their state or actions.
    private func arrangeSections() {
        sections.forEach { $0.removeFromSuperview() }
        column.arrangedSubviews.forEach { column.removeArrangedSubview($0); $0.removeFromSuperview() }
        let wide = wantsColumns
        usingColumns = wide
        if wide && sections.count > 1 {
            let split = Int(ceil(Double(sections.count) / 2))
            let left = AKSettingsControls.stack(Array(sections.prefix(split)), spacing: 28)
            let right = AKSettingsControls.stack(Array(sections.dropFirst(split)), spacing: 28)
            let pair = AKSettingsControls.stack([left, right], spacing: 28, horizontal: true)
            pair.alignment = .top
            pair.distribution = .fillEqually
            pair.setHuggingPriority(.defaultLow, for: .horizontal)
            column.addArrangedSubview(pair)
            pair.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
            width?.constant = 1388
            for view in sections { view.widthAnchor.constraint(equalTo: left.widthAnchor).isActive = true }
        } else {
            sections.forEach { section in
                column.addArrangedSubview(section)
                section.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
            }
            width?.constant = 680
        }
        // The stack has one child per section, so it does not add an artificial AX group.
        column.setAccessibilityIdentifier("fst.settings.pane.\(pane.rawValue).content")
        column.setAccessibilityChildren(sections)
        column.setAccessibilityChildrenInNavigationOrder(sections)
        scroll.documentView?.setAccessibilityChildren(sections)
        scroll.documentView?.setAccessibilityChildrenInNavigationOrder(sections)
        scroll.setAccessibilityChildrenInNavigationOrder([column])
    }

    private func topicSection(_ topic: SettingsTopic) -> NSView {
        switch topic {
        case .appSettings:
            return AKSettingsControls.stack([songRowsSection(), feedbackSectionView()], spacing: 28)
        case .syncSettings: return syncTopicSection()
        case .scoreAndPath: return pathsSection(includeInvalid: true)
        case .leaderboard: return leaderboardSection()
        case .songRowOrder: return songOrderSection()
        case .paths: return pathsSection()
        case .accessibility: return accessibilitySection()
        case .itemShop: return shopSection()
        case .instruments: return instrumentsSection()
        case .metadata: return metadataSection()
        case .version: return versionSection()
        case .serviceInfo: return serviceSection()
        case .firstRun: return guidesSection()
        case .privacyPolicy: return linksSection()
        }
    }

    private func accessibilitySection() -> NSView {
        AKSettingsControls.section("Accessibility", subtitle: SettingsCopy.accessibilitySubtitle(systemSettingsName: "System Settings"), rows: [
            toggle("Reduce Motion", key: "fst.accessibility.reduceMotion", id: "fst.settings.reduce-motion"),
            toggle("Disable Animated Artwork", key: "fst.accessibility.disableAnimatedArtwork", id: "fst.settings.disable-artwork-animation"),
            toggle("Increase Contrast", key: "fst.accessibility.moreContrast", id: "fst.settings.more-contrast"),
            toggle("Reduce Transparency", detail: "Replaces glass with solid surfaces.", key: "fst.accessibility.lessTransparency",
                   id: "fst.settings.less-transparency"),
        ])
    }

    private func shopSection() -> NSView {
        AKSettingsControls.section("Item Shop", subtitle: "Control how Item Shop availability is displayed.", rows: [
            toggle("Hide Item Shop", detail: "Also hides its menu entry. Your highlight preference is retained.",
                   key: "fst.settings.hideShop", id: "fst.settings.hide-shop"),
            toggle("Highlight Shop Items", key: "fst.settings.disableShopHighlighting", inverted: true, id: "fst.settings.shop-highlights"),
        ])
    }

    private func leaderboardSection() -> NSView {
        AKSettingsControls.section("Leaderboards", subtitle: "Ranking options for the Leaderboards pages.", rows: [
            toggle("Enable Experimental Leaderboard Ranks", detail: "Enable this to see more ranking mechanisms in the Leaderboards page.",
                   key: ExperimentalRanks.storageKey, id: "fst.settings.experimental-ranks",
                   hint: "Adds Adjusted, Weighted, FC Rate and Max Score to Rank By on Leaderboards, Rivals and Bands"),
        ])
    }

    private func feedbackSectionView() -> NSView {
        let rows = [
            AKSettingsControls.action("Report an Issue", detail: "Tell us about something that isn't working.", trailing: "Report",
                                      identifier: "fst.settings.feedback.bug", hint: "Opens a form that files it on GitHub") { [weak self] in self?.openFeedback(.bug) },
            AKSettingsControls.action("Request a Feature", detail: "Suggest something new for Festival Score Tracker.", trailing: "Request",
                                      identifier: "fst.settings.feedback.feature", hint: "Opens a form that files it on GitHub") { [weak self] in self?.openFeedback(.feature) },
        ]
        rows.forEach { actions[$0.accessibilityIdentifier()] = $0 }
        let section = AKSettingsControls.section("Feedback", subtitle: "Report an issue or request a feature on GitHub.", rows: rows)
        section.isHidden = !feedbackEnabled
        feedbackSection = section
        return section
    }

    private func resetSection() -> NSView {
        let action = AKSettingsControls.action("Reset App Settings", detail: "Restore all settings to their default values.",
                                              identifier: "fst.settings.reset", destructive: true) { [weak self] in self?.reset() }
        return AKSettingsControls.section("Reset Settings", rows: [action])
    }

    private func syncSection() -> NSView {
        let sync = toggle("Album Art Sync", detail: "Keep album art on this device so any card or background that uses art loads faster.",
                          key: "fst.settings.syncEnabled", id: "fst.settings.sync")
        sync.confirmOff()
        let progress = AKSettingsControls.label("Syncing", detail: "Checking for updates…")
        progress.isHidden = true
        AKLayout.label(progress, "fst.settings.sync.progress", "Syncing", role: .staticText)
        progress.setAccessibilityChildren([])
        let bar = NSProgressIndicator()
        bar.isIndeterminate = false
        bar.minValue = 0
        bar.maxValue = 100
        bar.setAccessibilityElement(false)
        progress.addArrangedSubview(bar)
        bar.widthAnchor.constraint(equalTo: progress.widthAnchor).isActive = true
        syncProgress = progress
        return AKSettingsControls.section("Sync", identifier: "fst.settings.sync.section.sync", rows: [sync, progress])
    }

    private func syncTopicSection() -> NSView {
        let sync = syncSection(), network = networkSection(), storage = storageSection(), clear = clearSection()
        return AKSettingsControls.stack([sync, network, storage, clear], spacing: 28)
    }

    private func networkSection() -> NSView {
        AKSettingsControls.section("Network Settings", identifier: "fst.settings.sync.section.network", rows: [
            toggle("Sync on Cellular", detail: "Download your full album art library over cellular networks and Personal Hotspots. When off, the full sync waits for Wi-Fi.",
                   key: "fst.settings.syncOnCellular", id: "fst.settings.sync-on-cellular"),
            toggle("Album Art on Cellular", detail: "Load album art for songs and backgrounds as you browse on cellular networks and Personal Hotspots. When off, only saved art is shown on cellular.",
                   key: "fst.settings.imageArtOnCellular", id: "fst.settings.image-art-on-cellular"),
        ])
    }

    private func storageSection() -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        let value = AKSettingsControls.value("Album Art Storage", value: context.session.syncStorage.formatted,
                                             detail: context.session.syncStorage.coverCountText, identifier: "fst.settings.sync-storage")
        valueRows["fst.settings.sync-storage"] = value
        let clear = NSButton(image: NSImage(systemSymbolName: "trash", accessibilityDescription: "Clear Album Art") ?? NSImage(),
                             target: self, action: #selector(clearArtwork))
        clear.bezelStyle = .accessoryBarAction
        clear.isBordered = false
        clear.toolTip = "Clear Album Art"
        clear.widthAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
        clear.heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
        AKLayout.label(clear, "fst.settings.sync-storage.clear", "Clear Album Art", role: .button)
        clear.setAccessibilityHelp("Removes album art saved on this device.")
        clear.isEnabled = context.session.syncStorage.bytes > 0 && !context.session.isClearingSyncedArtwork
        syncStorageClear = clear
        let stack = AKSettingsControls.stack([value, clear], horizontal: true)
        AKLayout.pin(stack, in: row)
        let recovery = clearRecovery(.artwork)
        return AKSettingsControls.section("Manage Storage", identifier: "fst.settings.sync.section.storage", rows: [row, recovery])
    }

    private func clearSection() -> NSView {
        let button = AKSettingsControls.action("Clear All Synced Data", detail: "Remove everything Festival Score Tracker has synced to this device.",
                                               identifier: "fst.settings.sync.clear-all", destructive: true) { [weak self] in self?.requestClear(.all) }
        actions["fst.settings.sync.clear-all"] = button
        return AKSettingsControls.section("Clear Synced Data", rows: [button, clearRecovery(.all)])
    }

    /// Keep a failed operation's visible, named recovery beside its original action.
    private func clearRecovery(_ scope: ClearScope) -> NSStackView {
        let message = NSTextField(wrappingLabelWithString: scope.message)
        message.font = .preferredFont(forTextStyle: .body)
        message.textColor = .labelColor
        message.maximumNumberOfLines = 0
        message.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        AKLayout.label(message, scope.failure, scope.message, role: .staticText)
        message.setAccessibilityChildren([])
        let retry = AKSettingsControls.action("Retry", identifier: scope.retry) { [weak self] in self?.requestClear(scope, retrying: true) }
        actions[scope.retry] = retry
        let recovery = AKSettingsControls.stack([message, retry], spacing: 4)
        message.widthAnchor.constraint(equalTo: recovery.widthAnchor).isActive = true
        retry.widthAnchor.constraint(equalTo: recovery.widthAnchor).isActive = true
        recovery.isHidden = true
        clearFailures[scope] = recovery
        return recovery
    }

    private func songRowsSection() -> NSView {
        var items: [NSView] = [
            toggle("Show Instrument Icons", detail: "Display instrument icons on each song row showing which parts have leaderboard scores or FCs.",
                   key: "fst.settings.showInstrumentIcons", id: "fst.settings.show-instrument-icons",
                   hint: "Shows score and full combo status for each enabled chart on unfiltered Songs cards when a player is selected"),
            toggle("Enable Independent Song Row Visual Order", detail: "When enabled, the metadata display order on song rows is controlled separately from sort priority. When disabled, metadata follows sort priority order.",
                   key: "fst.settings.enableVisualOrder", id: "fst.settings.enable-visual-order"),
        ]
        if topic != .appSettings { items.append(songOrderSection()) }
        return AKSettingsControls.section("Song Rows", subtitle: "How each song appears in the Songs list.", rows: items)
    }

    private func songOrderSection() -> NSView {
        let fields = visibleSongOrder()
        let enabled = setting("fst.settings.enableVisualOrder")
        let empty = AKSettingsControls.label("No metadata fields are currently visible.")
        empty.isHidden = !enabled || !fields.isEmpty
        let disabled = AKSettingsControls.label("Enable Independent Song Row Visual Order to reorder these fields.")
        disabled.isHidden = enabled || topic != .songRowOrder
        AKLayout.label(disabled, "fst.settings.song-row-order.disabled",
                       "Enable Independent Song Row Visual Order to reorder these fields.", role: .staticText)
        disabled.setAccessibilityChildren([])
        let list = AKSettingsReorder(identifier: "fst.settings.song-row-order", values: fields.map(\.rawValue),
                                     titles: fields.map(\.reorderLabel)) { [weak self] from, to in self?.moveSong(from, to) }
        songOrder = list
        list.isHidden = !enabled && topic == .songRowOrder
        let children: [NSView] = [AKSettingsControls.label("Song Row Visual Order", detail: SettingsTopic.songRowOrder.subtitle),
                                  empty, disabled, list]
        let block = AKSettingsControls.stack(children, spacing: 8)
        for child in children { child.widthAnchor.constraint(equalTo: block.widthAnchor).isActive = true }
        AKLayout.label(block, "fst.settings.song-row-order.section", "Song Row Visual Order", role: .group)
        block.isHidden = !enabled && topic == nil
        return block
    }

    private func instrumentsSection() -> NSView {
        AKSettingsControls.section("Show Instruments", subtitle: "Choose which instruments to display throughout the app.",
                                   rows: Instrument.allCases.map { instrument in
            toggle(instrument.label, key: "fst.settings.show\(instrument.settingsSuffix)", id: "fst.settings.instrument.\(instrument.rawValue)")
        })
    }

    private func metadataSection() -> NSView {
        AKSettingsControls.section("Show Instrument Metadata", subtitle: SettingsCopy.metadataSubtitle(
            hasPlayer: context.session.selectedPlayer != nil, showInstrumentIcons: setting("fst.settings.showInstrumentIcons")
        ), rows: MetadataField.allCases.map { field in
            toggle(field.label, key: "fst.settings.metadata\(field.settingsSuffix)", id: "fst.settings.metadata.\(field.rawValue)",
                   hint: SettingsCopy.metadataHint(for: field, hasPlayer: context.session.selectedPlayer != nil))
        })
    }

    private func pathsSection(includeInvalid: Bool = false) -> NSView {
        let selected = PathDisplayMode(rawValue: string("fst.settings.pathDefaultView")) ?? .image
        let choice = AKSettingsControls.choice("CHOpt Path Default View", detail: "Choose whether CHOpt paths open as an image or text table by default.",
                                               identifier: "fst.settings.path-default-view", options: PathDisplayMode.allCases.map(\.label),
                                               selected: PathDisplayMode.allCases.firstIndex(of: selected) ?? 0) { [weak self] index in
            guard PathDisplayMode.allCases.indices.contains(index) else { return }
            self?.store("fst.settings.pathDefaultView", value: PathDisplayMode.allCases[index].rawValue)
        }
        let order: [PathColumnKey] = SettingsOrder.decode(string("fst.settings.pathColumnOrder"))
        let list = AKSettingsReorder(identifier: "fst.settings.path-column-order", values: order.map(\.rawValue),
                                     titles: order.map(\.label)) { [weak self] from, to in self?.movePath(from, to) }
        pathOrder = list
        var rows: [NSView] = [choice, AKSettingsControls.label("CHOpt Text Path Column Order", detail: "Choose the order columns appear in the CHOpt text path view."), list]
        if includeInvalid { rows.append(invalidSection()) }
        return AKSettingsControls.section("CHOpt Paths", subtitle: "How optimal Overdrive paths open on a song's Paths page.", rows: rows)
    }

    private func invalidSection() -> NSView {
        let slider = NSSlider(value: number("fst.settings.leeway"), minValue: InvalidScoreFilter.range.lowerBound,
                              maxValue: InvalidScoreFilter.range.upperBound, target: self, action: #selector(leewayChanged(_:)))
        slider.numberOfTickMarks = 0
        slider.allowsTickMarkValuesOnly = false
        AKLayout.label(slider, "fst.settings.leeway", "Max Score Leeway", role: .slider)
        slider.setAccessibilityValue(ScoreFormatting.leeway(number("fst.settings.leeway")))
        slider.isHidden = !setting("fst.settings.filterInvalidScores")
        let explanation = AKSettingsControls.label("Maximum Score Leeway: \(ScoreFormatting.leeway(number("fst.settings.leeway")))",
                                                   detail: "A CHOpt path with a max score of 100k and \(ScoreFormatting.leeway(number("fst.settings.leeway"))) leeway accepts scores up to \(InvalidScoreFilter.ceiling(maxScore: InvalidScoreFilter.exampleMaxScore, leeway: number("fst.settings.leeway")).formatted()) as valid.")
        explanation.isHidden = slider.isHidden
        explanation.setAccessibilityIdentifier("fst.settings.leeway.explanation")
        var rows: [NSView] = [
            toggle("Filter Invalid Scores", detail: "When enabled, the app will attempt to filter out invalid leaderboard values based on the maximum score derived from the CHOpt path.",
                   key: "fst.settings.filterInvalidScores", id: "fst.settings.filter-invalid-scores"), explanation, slider,
        ]
        if pane == .paths, topic == nil {
            rows.append(AKSettingsControls.action("Leaderboard Ranks", detail: "Open the General pane to enable experimental ranking mechanisms.",
                                                  trailing: "Open", identifier: "fst.settings.experimental-ranks.from-paths") { [weak self] in
                self?.context.navigator?.openSettings(.general, topic: .leaderboard)
            })
        }
        return AKSettingsControls.section("Invalid Scores", subtitle: "Uses the maximum score derived from each CHOpt path.", rows: rows)
    }

    private func guidesSection() -> NSView {
        AKSettingsControls.section("First Run Guides", subtitle: "Re-visit the first run experience for each page.",
                                   rows: FirstRunSettingsSection.settingsOrder.map { page in
            AKSettingsControls.action(page.guideTitle, trailing: "Show", identifier: "fst.settings.first-run.\(page.rawValue)",
                                      hint: "Shows every first-run guide slide for \(page.guideTitle)") { [weak self] in
                guard let self else { return }
                guard let sheet = AKSheets.replayFirstRun(page: page, context: self.context.with(surface: .sheet)) else { return }
                self.context.navigator?.presentSheet(sheet)
            }
        })
    }

    private func serviceSection() -> NSView {
        let state = AKSettingsControls.value(ServiceInfoText.serviceStateTitle, value: "Loading", identifier: "fst.settings.service-info.state")
        let list = AKSettingsControls.stack([state], spacing: 8)
        state.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        serviceRows = list
        var rows: [NSView] = [list]
        if SettingsFixtureTools.isEnabled() {
            let status = NSTextField(wrappingLabelWithString: "")
            status.isHidden = true
            AKLayout.label(status, "fst.settings.publication-status", "Publication status", role: .staticText)
            publicationStatus = status
            let check = AKSettingsControls.action("Check Publication", identifier: "fst.settings.check-publication") { [weak self] in
                guard let self else { return }
                Task { @MainActor [weak self] in
                    guard let self, let result = await SettingsPublicationCheck.run(session: self.context.session) else { return }
                    self.publicationStatus?.stringValue = result
                    self.publicationStatus?.isHidden = false
                }
            }
            rows.append(AKSettingsControls.section("Fixture Tools", subtitle: "Debug fixture runs only.", rows: [check, status]))
        }
        return AKSettingsControls.section(ServiceInfoText.title, subtitle: ServiceInfoText.hint, rows: rows)
    }

    private func versionSection() -> NSView {
        let service = AKSettingsControls.value("Service Version", value: SettingsCopy.serviceVersionText(version: serviceVersion, failed: serviceVersionFailed),
                                               identifier: "fst.settings.service-version")
        valueRows["fst.settings.service-version"] = service
        let info = buildInfo ?? Bundle.main.infoDictionary
        return AKSettingsControls.section("Festival Score Tracker Version", subtitle: "Festival Score Tracker information to help with debugging.", rows: [
            AKSettingsControls.value("App Version", value: AppBuildInfo.versionText(info),
                                     identifier: "fst.settings.app-version", spoken: AppBuildInfo.spokenVersionText(info)),
            AKSettingsControls.value("Build Configuration", value: SettingsCopy.buildConfigurationText, identifier: "fst.settings.build"),
            service,
            AKSettingsControls.action("What's New", detail: "Recent changes to Festival Score Tracker.", trailing: "Show",
                                      identifier: "fst.settings.whats-new", hint: "Shows the latest changelog") { [weak self] in
                guard let self else { return }
                self.context.navigator?.presentSheet(AKSheets.whatsNew(context: self.context.with(surface: .sheet)))
            },
        ])
    }

    private func linksSection() -> NSView {
        var links: [NSView] = []
        if hasLicenses {
            links.append(AKSettingsControls.action("Licenses", detail: "Open source package license details.", trailing: "View Licenses",
                                                  identifier: "fst.settings.licenses") { [weak self] in self?.context.navigator?.showLicenses() })
        }
        links.append(AKSettingsControls.action("Privacy Policy", detail: "How Festival Score Tracker handles your information.",
                                               trailing: "›", identifier: "fst.settings.privacy-policy") { [weak self] in
            guard let self else { return }
            self.context.navigator?.presentSheet(AKPrivacyController(context: self.context.with(surface: .sheet)))
        })
        return AKSettingsControls.section("Information", rows: links)
    }

    // MARK: - Preferences

    private func toggle(_ title: String, detail: String? = nil, key: String, inverted: Bool = false,
                        id: String, hint: String? = nil) -> AKSettingsToggle {
        let row = AKSettingsControls.toggle(title, detail: detail, identifier: id, hint: hint, value: setting(key) != inverted) { [weak self] value in
            self?.toggleChanged(key, inverted: inverted, value: value, id: id)
        }
        rows[id] = row
        return row
    }

    private func toggleChanged(_ key: String, inverted: Bool, value: Bool, id: String) {
        if id == "fst.settings.sync" && !value && setting(key) {
            AKSettingsControls.confirm(DisableAlbumArtSyncConfirmation.title, message: DisableAlbumArtSyncConfirmation.message,
                                       cancel: DisableAlbumArtSyncConfirmation.cancelLabel, confirm: DisableAlbumArtSyncConfirmation.confirmLabel,
                                       cancelID: DisableAlbumArtSyncConfirmation.cancelID, confirmID: DisableAlbumArtSyncConfirmation.confirmID,
                                       from: view.window) { [weak self] confirmed in
                guard let self else { return }
                if confirmed { self.store(key, value: false); self.context.session.artworkSyncEngine.refresh() }
                self.settingsChanged()
                AKSettingsControls.focus(id, in: self.view)
            }
            return
        }
        if id.hasPrefix("fst.settings.instrument."), !value, visibleInstrumentCount() <= 1 { settingsChanged(); return }
        store(key, value: inverted ? !value : value)
        if id == "fst.settings.sync" { context.session.artworkSyncEngine.refresh() }
        settingsChanged()
    }

    private func setting(_ key: String) -> Bool {
        if case let .bool(value)? = SettingsRegistry.value(for: key, in: preferences) { return value }
        return preferences.bool(forKey: key)
    }

    private func string(_ key: String) -> String {
        if case let .string(value)? = SettingsRegistry.value(for: key, in: preferences) { return value }
        return preferences.string(forKey: key) ?? ""
    }

    private func number(_ key: String) -> Double {
        if case let .double(value)? = SettingsRegistry.value(for: key, in: preferences) { return value }
        return preferences.double(forKey: key)
    }

    private func store(_ key: String, value: Any) { preferences.set(value, forKey: key) }

    private func visibleInstrumentCount() -> Int {
        Instrument.allCases.filter { setting("fst.settings.show\($0.settingsSuffix)") }.count
    }

    private func visibleSongOrder() -> [MetadataField] {
        let raw = string("fst.settings.songRowVisualOrder")
        return MetadataField.savedSongRowOrder(raw).filter { setting("fst.settings.metadata\($0.settingsSuffix)") }
    }

    private func moveSong(_ from: Int, _ to: Int) {
        let visible = visibleSongOrder()
        guard visible.indices.contains(from), visible.indices.contains(to) else { return }
        let moved = SettingsReorder.moved(visible, from: from, to: to)
        let full = MetadataField.savedSongRowOrder(string("fst.settings.songRowVisualOrder"))
        store("fst.settings.songRowVisualOrder", value: SettingsOrder.encode(SettingsReorder.merging(visible: moved, into: full)))
        settingsChanged()
        AKSettingsControls.focus("fst.settings.song-row-order.\(visible[from].rawValue)", in: view)
    }

    private func movePath(_ from: Int, _ to: Int) {
        let items: [PathColumnKey] = SettingsOrder.decode(string("fst.settings.pathColumnOrder"))
        guard items.indices.contains(from), items.indices.contains(to) else { return }
        store("fst.settings.pathColumnOrder", value: SettingsOrder.encode(SettingsReorder.moved(items, from: from, to: to)))
        settingsChanged()
        AKSettingsControls.focus("fst.settings.path-column-order.\(items[from].rawValue)", in: view)
    }

    @objc private func leewayChanged(_ slider: NSSlider) {
        let value = InvalidScoreFilter.normalized(slider.doubleValue)
        store("fst.settings.leeway", value: value)
        slider.doubleValue = value
        slider.setAccessibilityValue(ScoreFormatting.leeway(value))
        if let explanation = AKSettingsControls.find("fst.settings.leeway.explanation", in: view) as? NSStackView,
           let title = explanation.arrangedSubviews.first as? NSTextField,
           let detail = explanation.arrangedSubviews.last as? NSTextField {
            title.stringValue = "Maximum Score Leeway: \(ScoreFormatting.leeway(value))"
            detail.stringValue = "A CHOpt path with a max score of 100k and \(ScoreFormatting.leeway(value)) leeway accepts scores up to \(InvalidScoreFilter.ceiling(maxScore: InvalidScoreFilter.exampleMaxScore, leeway: value).formatted()) as valid."
        }
    }

    private func settingsChanged() {
        for (id, row) in rows {
            if id.hasPrefix("fst.settings.instrument.") {
                let chart = Instrument.allCases.first { "fst.settings.instrument.\($0.rawValue)" == id }
                if let chart {
                    let shown = setting("fst.settings.show\(chart.settingsSuffix)")
                    row.set(shown, enabled: SettingsCopy.instrumentSwitchDisabled(isShown: shown, visibleCount: visibleInstrumentCount()) == false,
                            disabledReason: "At least one instrument must remain visible.")
                }
            } else if id.hasPrefix("fst.settings.metadata.") {
                let field = MetadataField.allCases.first { "fst.settings.metadata.\($0.rawValue)" == id }
                if let field {
                    row.set(setting("fst.settings.metadata\(field.settingsSuffix)"),
                            enabled: !SettingsCopy.metadataSwitchDisabled(field, hasPlayer: context.session.selectedPlayer != nil))
                }
            } else if let key = settingsKey(for: id) {
                let value = setting(key)
                row.set(id == "fst.settings.shop-highlights" ? !value : value,
                        enabled: id == "fst.settings.shop-highlights" ? !setting("fst.settings.hideShop") : true,
                        disabledReason: id == "fst.settings.shop-highlights" ? "Show Item Shop to enable highlighting." : nil)
            }
        }
        let order = visibleSongOrder()
        songOrder?.update(values: order.map(\.rawValue), titles: order.map(\.reorderLabel))
        let path: [PathColumnKey] = SettingsOrder.decode(string("fst.settings.pathColumnOrder"))
        pathOrder?.update(values: path.map(\.rawValue), titles: path.map(\.label))
        if let block = AKSettingsControls.find("fst.settings.song-row-order.section", in: view) {
            let enabled = setting("fst.settings.enableVisualOrder")
            block.isHidden = !enabled && topic == nil
            if let stack = block as? NSStackView, let empty = stack.arrangedSubviews.dropFirst().first {
                empty.isHidden = !enabled || !order.isEmpty
            }
            AKSettingsControls.find("fst.settings.song-row-order.disabled", in: block)?.isHidden = enabled || topic != .songRowOrder
            songOrder?.isHidden = !enabled && topic == .songRowOrder
        }
        if let slider = AKSettingsControls.find("fst.settings.leeway", in: view) as? NSSlider {
            slider.isHidden = !setting("fst.settings.filterInvalidScores")
            slider.doubleValue = number("fst.settings.leeway")
            slider.setAccessibilityValue(ScoreFormatting.leeway(slider.doubleValue))
            AKSettingsControls.find("fst.settings.leeway.explanation", in: view)?.isHidden = slider.isHidden
        }
        if lastPlayer != context.session.selectedPlayer?.accountId || lastIcons != setting("fst.settings.showInstrumentIcons") {
            lastPlayer = context.session.selectedPlayer?.accountId
            lastIcons = setting("fst.settings.showInstrumentIcons")
            if let card = rows["fst.settings.metadata.score"]?.superview?.superview?.superview as? NSStackView,
               let header = card.arrangedSubviews.first as? NSStackView,
               let subtitle = header.arrangedSubviews.dropFirst().first as? NSTextField {
                subtitle.stringValue = SettingsCopy.metadataSubtitle(
                    hasPlayer: context.session.selectedPlayer != nil, showInstrumentIcons: setting("fst.settings.showInstrumentIcons"))
            }
        }
        if lastVisualOrder != setting("fst.settings.enableVisualOrder") {
            lastVisualOrder = setting("fst.settings.enableVisualOrder")
            if topic == .songRowOrder, context.surface != .settingsWindow, !setting("fst.settings.enableVisualOrder") {
                context.navigator?.pop()
            }
        }
    }

    private func settingsKey(for id: String) -> String? {
        switch id {
        case "fst.settings.reduce-motion": "fst.accessibility.reduceMotion"
        case "fst.settings.disable-artwork-animation": "fst.accessibility.disableAnimatedArtwork"
        case "fst.settings.more-contrast": "fst.accessibility.moreContrast"
        case "fst.settings.less-transparency": "fst.accessibility.lessTransparency"
        case "fst.settings.hide-shop": "fst.settings.hideShop"
        case "fst.settings.shop-highlights": "fst.settings.disableShopHighlighting"
        case "fst.settings.experimental-ranks": ExperimentalRanks.storageKey
        case "fst.settings.sync": "fst.settings.syncEnabled"
        case "fst.settings.sync-on-cellular": "fst.settings.syncOnCellular"
        case "fst.settings.image-art-on-cellular": "fst.settings.imageArtOnCellular"
        case "fst.settings.show-instrument-icons": "fst.settings.showInstrumentIcons"
        case "fst.settings.enable-visual-order": "fst.settings.enableVisualOrder"
        case "fst.settings.filter-invalid-scores": "fst.settings.filterInvalidScores"
        default: nil
        }
    }

    private func reset() {
        AKSettingsControls.confirm("Reset Settings", message: "Are you sure you want to restore all settings to their default values? Your profile, song filters and navigation history will remain.",
                                   confirm: "Reset App Settings", from: view.window) { [weak self] confirmed in
            guard confirmed, let self else { return }
            SettingsRegistry.resetAll(in: self.preferences)
            self.settingsChanged()
            AKSettingsControls.focus("fst.settings.reset", in: self.view)
        }
    }

    // MARK: - Sync and clear

    @objc private func clearArtwork() { requestClear(.artwork) }

    private func requestClear(_ scope: ClearScope, retrying: Bool = false) {
        guard !clearBusy, !context.session.isClearingSyncedArtwork else { return }
        let enabled = setting("fst.settings.syncEnabled")
        let all = scope == .all
        let source = scope.source
        let completion: (Bool) -> Void = { [weak self] confirmed in
            guard let self else { return }
            guard confirmed else {
                AKSettingsControls.focus(retrying ? scope.retry : source, in: self.view)
                return
            }
            self.clearBusy = true
            self.sessionChanged()
            Task { @MainActor [weak self] in
                guard let self else { return }
                let success: Bool
                if let clear = self.clear { success = await clear(scope) }
                else if all { success = await self.context.session.clearAllSyncedData() }
                else { success = await self.context.session.clearSyncedArtwork() }
                self.clearBusy = false
                if success {
                    self.clearFailures[scope]?.isHidden = true
                    if all { self.clearFailures[.artwork]?.isHidden = true }
                } else { self.clearFailures[scope]?.isHidden = false }
                self.sessionChanged()
                if !success && retrying { AKSettingsControls.focus(scope.retry, in: self.view) }
                else { AKSettingsControls.focus(all ? source : "fst.settings.sync-storage", in: self.view) }
                let message: String
                if !success { message = scope.message }
                else if all { message = enabled ? "Synced data cleared. Re-syncing song list and album art." : "Synced data cleared. Re-syncing song list." }
                else { message = enabled ? "Album art cleared. Re-syncing album art." : "Album art cleared." }
                self.announce(self.view, message)
            }
        }
        if all {
            AKSettingsControls.confirm(ClearAllSyncedDataConfirmation.title,
                                       message: ClearAllSyncedDataConfirmation.message(syncEnabled: enabled),
                                       cancel: ClearAllSyncedDataConfirmation.cancelLabel,
                                       confirm: ClearAllSyncedDataConfirmation.confirmLabel,
                                       cancelID: ClearAllSyncedDataConfirmation.cancelID,
                                       confirmID: ClearAllSyncedDataConfirmation.confirmID,
                                       from: view.window, action: completion)
        } else {
            AKSettingsControls.confirm(ClearSyncedDataConfirmation.title,
                                       message: ClearSyncedDataConfirmation.message(syncEnabled: enabled),
                                       cancel: ClearSyncedDataConfirmation.cancelLabel,
                                       confirm: ClearSyncedDataConfirmation.confirmLabel,
                                       cancelID: ClearSyncedDataConfirmation.cancelID,
                                       confirmID: ClearSyncedDataConfirmation.confirmID,
                                       from: view.window, action: completion)
        }
    }

    private func sessionChanged() {
        settingsChanged()
        let session = context.session
        syncStorageClear?.isEnabled = session.syncStorage.bytes > 0 && !session.isClearingSyncedArtwork && !clearBusy
        actions["fst.settings.sync.clear-all"]?.setEnabled(!session.isClearingSyncedArtwork && !clearBusy)
        for scope in ClearScope.allCases {
            actions[scope.retry]?.setEnabled(!session.isClearingSyncedArtwork && !clearBusy)
        }
        if let row = valueRows["fst.settings.sync-storage"] as? AKSettingsValueRow {
            row.setValue(session.syncStorage.formatted, detail: session.syncStorage.coverCountText)
        }
        guard pane == .sync || topic == .syncSettings else { return }
        let progress = session.artworkSyncEngine.settingsProgress
        let enabled = setting("fst.settings.syncEnabled")
        if !enabled { revealedSync = false }
        if !enabled || ArtworkSyncPresentation.content(for: progress, imageArtOnCellular: setting("fst.settings.imageArtOnCellular")) == nil {
            syncProgressTask?.cancel()
            syncProgressTask = nil
            syncProgressVisible = false
            syncProgress?.isHidden = true
        } else if let presentation = ArtworkSyncPresentation.content(for: progress, imageArtOnCellular: setting("fst.settings.imageArtOnCellular")) {
            updateSyncProgress(presentation)
        }
        if let old = lastSyncPhase, ArtworkSyncPresentation.shouldAnnounceCompletion(old: old, new: progress.phase, revealed: revealedSync),
           NSWorkspace.shared.isVoiceOverEnabled {
            NSAccessibility.post(element: view, notification: .announcementRequested, userInfo: [.announcement: "Sync complete."])
        }
        lastSyncPhase = progress.phase
        if progress.phase == .complete || progress.phase == .idle || progress.phase == .disabled { revealedSync = false }
    }

    private func updateSyncProgress(_ presentation: ArtworkSyncPresentation) {
        guard let progress = syncProgress as? NSStackView else { return }
        if let title = progress.arrangedSubviews.first as? NSTextField {
            title.stringValue = presentation.title
            progress.setAccessibilityLabel(presentation.title)
            progress.setAccessibilityValue(presentation.spokenValue)
        }
        if let detail = progress.arrangedSubviews.dropFirst().first as? NSTextField {
            detail.stringValue = [presentation.count, presentation.footnote].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " — ")
        }
        if let bar = progress.arrangedSubviews.compactMap({ $0 as? NSProgressIndicator }).first {
            bar.doubleValue = presentation.percent
        }
        let state = context.session.artworkSyncEngine.settingsProgress
        if syncProgressVisible { return }
        let delay = ArtworkSyncPresentation.revealDelay(for: state, syncStartedAt: context.session.artworkSyncEngine.syncStartedAt,
                                                        cachedStorageCount: context.session.syncStorage.count) ?? .zero
        if delay == .zero { syncProgressVisible = true; progress.isHidden = false; revealedSync = true; return }
        guard syncProgressTask == nil else { return }
        syncProgressTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.syncProgressTask = nil
            guard self.setting("fst.settings.syncEnabled"),
                  ArtworkSyncPresentation.content(for: self.context.session.artworkSyncEngine.settingsProgress,
                                                  imageArtOnCellular: self.setting("fst.settings.imageArtOnCellular")) != nil else { return }
            self.syncProgressVisible = true
            self.revealedSync = true
            self.syncProgress?.isHidden = false
        }
    }

    // MARK: - Service and feedback

    private func loadFeedback() {
        guard pane == .general, topic == nil || topic == .appSettings, feedbackTask == nil, !feedbackEnabled else { return }
        feedbackTask = Task { [weak self] in
            do {
                let enabled = try await self?.context.session.client().feedbackEnabled() ?? false
                guard !Task.isCancelled, let self else { return }
                self.feedbackEnabled = enabled
                self.feedbackSection?.isHidden = !enabled
            } catch {
                guard !Task.isCancelled else { return }
                self?.feedbackEnabled = false
                self?.feedbackSection?.isHidden = true
            }
            self?.feedbackTask = nil
        }
    }

    private func loadVersion() {
        guard versionTask == nil else { return }
        versionTask = Task { [weak self] in
            defer { self?.versionTask = nil }
            do {
                let version = try await self?.context.session.client().serviceVersion()
                guard !Task.isCancelled, let self else { return }
                self.serviceVersion = version
                self.serviceVersionFailed = false
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.serviceVersionFailed = true
            }
            if let row = self?.valueRows["fst.settings.service-version"] as? AKSettingsValueRow {
                let value = SettingsCopy.serviceVersionText(version: self?.serviceVersion, failed: self?.serviceVersionFailed ?? false)
                row.setValue(value)
            }
        }
    }

    private func loadService() {
        serviceTask?.cancel()
        let model = SettingsServiceInfoModel()
        serviceTask = Task { [weak self] in
            guard let self else { return }
            let session = self.context.session
            let changes = AKObservation(track: { _ = model.phase }, apply: { [weak self] in self?.renderService(model.phase) })
            defer { changes.cancel() }
            await model.poll { try await session.client().serviceInfo() }
        }
    }

    /// Render the latest service poll, preserving the bar's native layer across phase updates.
    func renderService(_ phase: SettingsServiceInfoModel.Phase) {
        guard let list = serviceRows else { return }
        let rows = ServiceInfoRows.make(phase)
        for child in list.arrangedSubviews where child !== serviceProgress { child.removeFromSuperview() }
        let state = AKSettingsControls.value(ServiceInfoText.serviceStateTitle, value: rows.processState.label,
                                             detail: rows.stateDescription, identifier: "fst.settings.service-info.state")
        list.insertArrangedSubview(state, at: 0)
        if let title = rows.phaseTitle {
            let row = AKSettingsControls.value(title, value: [rows.progressText, rows.unitsText, rows.attemptText].compactMap { $0 }.joined(separator: ". "),
                                               identifier: "fst.settings.service-info.phase")
            list.insertArrangedSubview(row, at: 1)
        }
        if let percent = rows.barPercent {
            if serviceProgress.superview !== list {
                list.addArrangedSubview(serviceProgress)
                serviceProgress.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
            }
            serviceProgress.setPercent(percent)
        } else {
            serviceProgress.removeFromSuperview()
        }
        if let published = rows.lastPublished {
            list.addArrangedSubview(AKSettingsControls.value(ServiceInfoText.lastPublishedTitle, value: published,
                                                             identifier: "fst.settings.service-info.last-published"))
        }
        if let notice = rows.freezeNotice {
            list.addArrangedSubview(AKSettingsControls.label(notice))
        }
        for child in list.arrangedSubviews where child !== serviceProgress {
            child.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        }
    }

    private func openFeedback(_ kind: FeedbackKind) {
        guard feedback == nil, let window = view.window, window.attachedSheet == nil else { return }
        let controller = AKSettingsFeedbackController(context: context.with(surface: .sheet), kind: kind) { [weak self] outcome in
            guard let self else { return }
            if let outcome { self.sent.formFinished(outcome) }
            self.feedback = nil
            self.pendingFeedback = kind
            self.sent.formDismissed()
            if let shown = self.sent.shown {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    AKSettingsControls.confirm(shown.title, message: shown.message, cancel: nil, confirm: "Done",
                                               confirmID: "fst.settings.feedback.done", destructive: false,
                                               from: self.view.window) { [weak self] _ in
                        guard let self else { return }
                        _ = self.sent.acknowledge()
                        AKSettingsControls.focus("fst.settings.feedback.\(kind.rawValue)", in: self.view)
                    }
                }
            }
        }
        feedback = controller
        controller.present(from: window)
    }

    private func revealTopic(_ topic: SettingsTopic) {
        guard currentTopic != topic else { return }
        currentTopic = topic
        let identifier: String?
        switch topic {
        case .accessibility: identifier = "fst.settings.reduce-motion"
        case .itemShop: identifier = "fst.settings.hide-shop"
        case .instruments: identifier = "fst.settings.instrument.Solo_Guitar"
        case .metadata: identifier = "fst.settings.metadata.score"
        case .paths: identifier = "fst.settings.path-default-view"
        case .songRowOrder:
            identifier = setting("fst.settings.enableVisualOrder") ? "fst.settings.song-row-order"
                : context.surface == .settingsWindow ? "fst.settings.enable-visual-order" : "fst.settings.song-row-order.disabled"
        case .syncSettings: identifier = "fst.settings.sync"
        case .leaderboard: identifier = "fst.settings.experimental-ranks"
        case .version: identifier = "fst.settings.app-version"
        case .serviceInfo: identifier = "fst.settings.service-info.state"
        case .firstRun: identifier = "fst.settings.first-run.songs"
        case .appSettings, .scoreAndPath, .privacyPolicy: identifier = nil
        }
        if let identifier, let target = AKSettingsControls.find(identifier, in: view) {
            target.scrollToVisible(target.bounds)
            AKSettingsControls.focus(identifier, in: view)
        }
    }
}

private extension Instrument {
    var settingsSuffix: String {
        switch self {
        case .lead: "Lead"
        case .bass: "Bass"
        case .drums: "Drums"
        case .vocals: "Vocals"
        case .proLead: "ProLead"
        case .proBass: "ProBass"
        case .karaoke: "Karaoke"
        case .proCymbals: "ProCymbals"
        case .proDrums: "ProDrums"
        }
    }
}

private extension MetadataField {
    var settingsSuffix: String {
        switch self {
        case .score: "Score"
        case .percentage: "Percentage"
        case .percentile: "Percentile"
        case .season: "Season"
        case .intensity: "Intensity"
        case .difficulty: "Difficulty"
        case .stars: "Stars"
        case .lastPlayed: "LastPlayed"
        }
    }
}
#endif
