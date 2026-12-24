#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

/// UIKit owner for general sync progress and the structured domain rows.
@MainActor
final class UKUnifiedSyncSettings {
    /// The decorative download arc beside "Syncing…" (owner decision 2026-12-23, R46):
    /// strictly hidden from accessibility, so the row remains one static-text element
    /// with its unchanged spoken value.
    private let overviewArc = UKSyncDownloadArcView()
    private let overviewStatus = UKLabel("Up to Date", style: .body, lines: 0, alignment: .right)
    let overview: UKSettingsValueRow
    let progress: UKArtworkCacheProgressView
    let accordion: UKSettingsAccordionRow
    let now = UKSettingsButtons.prominent("Sync Now", font: UKFont.font(.body), identifier: "fst.settings.sync.now") {}
    let areas = UKSettingsSection("Sync Areas", headerIdentifier: "fst.settings.sync.section.areas")
    let storage: [UKSettingsStorageRow]
    let clearError: UKLabel
    let clearErrorRow: UKSettingsAccordionRow
    private let session: FestivalSession
    private weak var presenter: UIViewController?
    private let observations = UKObservationBag()
    private var rows: [SyncDomainSettings: UKSettingsToggleRow] = [:]
    private var instrumentAccordionRow: UKSettingsAccordionRow?
    private var revealTask: Task<Void, Never>?
    private var revealed = false
    private var overviewArcShown = false
    private var overviewArcToken = UUID()
    private var lastAnnouncedManualCompletion: Int

    init(session: FestivalSession, presenter: UIViewController, artwork: UKSettingsToggleRow) {
        self.session = session
        self.presenter = presenter
        self.lastAnnouncedManualCompletion = session.syncActivity.manualCompletionCount
        let progress = UKArtworkCacheProgressView()
        self.progress = progress
        accordion = UKSettingsAccordionRow(isOpen: false) { progress }
        let clearError = UKLabel(style: .subheadline, color: BrandUIColors.gold)
        self.clearError = clearError
        clearError.accessibilityIdentifier = "fst.settings.sync.clear-error"
        clearError.accessibilityTraits = .staticText
        clearError.isHidden = true
        clearErrorRow = UKSettingsAccordionRow(isOpen: false) { clearError }
        storage = SyncDomainID.allCases.filter(\.ownsStorage).map { UKSettingsStorageRow(domain: $0) }
        // The Sync Status value is the download arc beside the status text (8 pt gap,
        // centred), mirroring the Service Info state row. The arc is decorative and
        // hidden from accessibility; the row stays one static-text element. It is built
        // before the row callbacks below because those closures capture `self`.
        let statusValue = UIStackView(arrangedSubviews: [overviewArc, overviewStatus])
        statusValue.spacing = 8
        statusValue.alignment = .center
        overview = UKSettingsValueRow(
            "Sync Status", spokenValue: "Up to Date",
            identifier: "fst.settings.sync.overview", value: statusValue
        )
        overviewArc.isHidden = true
        overviewArc.accessibilityElementsHidden = true
        rows[.albumArt] = artwork
        var areaRows: [UIView] = [artwork]
        for setting in SyncDomainSettings.allCases where setting != .selectedInstrumentsOnly {
            guard let domain = setting.domain, domain != .albumArt else { continue }
            let row = UKSettingsToggleRow(title: domain.areaName, key: setting.rawValue,
                default: setting.defaultValue, identifier: setting.identifier)
            row.confirmsChange = { [weak session] proposed in
                !proposed || SyncEnableGuard.decision(action: .init(domain: domain, enabled: proposed),
                    connectivity: session?.syncActivity.connectivity ?? .unknown) == .blockOffline
            }
            row.onConfirmationRequested = { [weak self, weak row] proposed in
                guard let row else { return }
                self?.request(domain, proposed: proposed, row: row)
            }
            row.onChange = { [weak self] enabled in
                self?.session.syncActivity.settingsChanged()
                if enabled { self?.session.bumpSyncRevisions([.offlineData]) }
                self?.refresh()
            }
            rows[setting] = row
            areaRows.append(row)
            if domain == .topSongLeaderboards {
                let instruments = UKSettingsToggleRow(title: "Selected Instruments Only",
                    detail: "Only sync instruments enabled in Show Instruments.",
                    key: SyncDomainSettings.selectedInstrumentsOnly.rawValue, default: false,
                    identifier: SyncDomainSettings.selectedInstrumentsOnly.identifier, leadingIndent: 20)
                instruments.confirmsChange = { [weak session] proposed in
                    (!proposed && SyncEnableGuard.decision(action: .init(domain: domain, enabled: true, selectedInstrumentsOnly: false),
                        connectivity: session?.syncActivity.connectivity ?? .unknown) == .blockOffline)
                    || proposed
                }
                instruments.onConfirmationRequested = { [weak self, weak instruments] proposed in
                    guard let instruments else { return }
                    if !proposed { self?.offline(domain, instruments: true, row: instruments) }
                    else { self?.requestInstruments(row: instruments) }
                }
                instruments.onChange = { [weak session] _ in session?.syncActivity.settingsChanged() }
                let instrumentsRow = UKSettingsAccordionRow(
                    isOpen: SyncDomainSettings.topSongLeaderboards.value()
                ) { instruments }
                instrumentAccordionRow = instrumentsRow
                rows[.selectedInstrumentsOnly] = instruments
                areaRows.append(instrumentsRow)
            }
        }
        areas.setRows(areaRows)
        for row in storage {
            if let domain = row.domain {
                row.onClear = { [weak self, weak row] in
                    guard let row else { return }
                    self?.confirmClear(domain, row: row)
                }
            }
        }
        now.addAction(UIAction { [weak session] _ in session?.syncActivity.syncNow() }, for: .touchUpInside)
        observations.observe { [weak self] in self?.refresh() }
        refresh()
    }

    deinit { revealTask?.cancel() }

    func sync() { rows.values.forEach { $0.sync() }; refresh() }

    /// Keep a failed clear visible until a later clear action succeeds.
    func recordClearResult(_ cleared: Bool, message: String, announce: Bool = true) {
        session.recordSyncClearResult(cleared, message: message)
        clearError.text = cleared ? nil : message
        clearError.isHidden = cleared
        clearErrorRow.follow(!cleared)
        if !cleared, announce { UIAccessibility.post(notification: .announcement, argument: message) }
    }

    func focusRequested() {
        guard let raw = UserDefaults.standard.string(forKey: SyncSettingsFocusRequest.storageKey),
              let request = SyncSettingsFocusRequest(storedValue: raw) else { return }
        UserDefaults.standard.removeObject(forKey: SyncSettingsFocusRequest.storageKey)
        if let row = rows[request.setting] {
            UIAccessibility.post(notification: .layoutChanged, argument: row)
        }
    }

    /// Fade the status row's download arc with the shared sync-fade contract (R46/R7):
    /// 150 ms in, 300 ms out, and the row collapses the arc's layout slot only once the
    /// fade-out finishes so the text never jumps. Reduce Motion skips the animation and
    /// applies the state directly.
    ///
    /// - Parameter visible: Whether the composite should be displayed.
    private func transitionOverviewArc(toVisible visible: Bool) {
        overviewArcToken = UUID()
        let token = overviewArcToken
        if UKAccessibility.reduceMotion {
            overviewArc.isHidden = !visible
            overviewArc.alpha = visible ? 1 : 0
            if visible { overviewArc.refreshAnimation() }
            return
        }
        if visible {
            overviewArc.isHidden = false
            overviewArc.alpha = 0
            overviewArc.refreshAnimation()
            UIView.animate(
                withDuration: SyncActivityIndicatorTransition.fadeInDuration,
                delay: 0,
                options: [.beginFromCurrentState],
                animations: { [weak self] in self?.overviewArc.alpha = 1 }
            ) { [weak self] finished in
                guard let self, finished, self.overviewArcToken == token else { return }
                self.overviewArc.alpha = 1
            }
        } else {
            UIView.animate(
                withDuration: SyncActivityIndicatorTransition.fadeOutDuration,
                delay: 0,
                options: [.beginFromCurrentState],
                animations: { [weak self] in self?.overviewArc.alpha = 0 }
            ) { [weak self] finished in
                guard let self, finished, self.overviewArcToken == token else { return }
                self.overviewArc.isHidden = true
                self.overviewArc.alpha = 0
            }
        }
    }

    private func refresh() {
        let activity = session.syncActivity
        if clearError.text != session.syncClearError {
            recordClearResult(session.syncClearError == nil, message: session.syncClearError ?? "", announce: false)
        }
        let state = activity.progress
        let status: String
        if activity.connectivity == .offline { status = "Offline" } else {
            switch state.phase {
            case .syncing: status = "Syncing…"
            case .paused(.itemsUnavailable): status = "Sync Incomplete"
            case .paused: status = "Sync Paused"
            case .failed: status = "Sync Failed"
            default: status = "Up to Date"
            }
        }
        // Show the download arc only while syncing and online (shared predicate); the
        // status text and the row's spoken value/identifier are unchanged.
        let showsArc = SyncSettingsProgress.showsSyncingArc(state, connectivity: activity.connectivity)
        if showsArc != overviewArcShown {
            overviewArcShown = showsArc
            transitionOverviewArc(toVisible: showsArc)
        }
        overviewStatus.text = status
        overview.accessibilityValue = status
        overview.setNeedsLayout()
        now.isEnabled = activity.connectivity != .offline && !activity.isManualSyncInFlight && !session.isClearingSyncedData
        instrumentAccordionRow?.follow(SyncDomainSettings.topSongLeaderboards.value())
        for row in storage {
            guard let domain = row.domain else { continue }
            let snapshot = session.syncStorage.snapshot(domain)
            row.setValue(SyncStorageModel.formatted(snapshot.bytes), detail: snapshot.itemCount.flatMap {
                SyncStorageModel.itemCountText(domain, $0)
            })
            row.setEnabled(SyncStorageModel.canClear(bytes: snapshot.bytes, itemCount: snapshot.itemCount)
                && !session.isClearingSyncedData)
        }
        if activity.manualCompletionCount != lastAnnouncedManualCompletion {
            lastAnnouncedManualCompletion = activity.manualCompletionCount
            if overview.window != nil {
                UIAccessibility.post(notification: .announcement, argument: "Sync complete.")
            }
        }
        let artworkProgress = session.artworkSyncEngine.progress
        let imageArtOnCellular = ArtworkSettingsKey.bool(.imageArtOnCellular, default: true)
        let presentation = SyncSettingsProgress.presentation(
            state, artwork: artworkProgress, imageArtOnCellular: imageArtOnCellular
        )
        if state.phase == .syncing {
            progress.apply(presentation)
            if state.isManualRun || state.isColdOrBulk || revealed {
                accordion.follow(true)
                revealed = true
            } else {
                accordion.follow(false)
                if revealTask == nil {
                    revealTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .seconds(1))
                        guard !Task.isCancelled, let self, self.session.syncActivity.progress.phase == .syncing else { return }
                        self.revealed = true; self.accordion.follow(true); self.revealTask = nil
                    }
                }
            }
        } else if case .paused = state.phase {
            revealTask?.cancel(); revealTask = nil
            revealed = false
            progress.apply(presentation)
            accordion.follow(true)
        } else {
            revealTask?.cancel(); revealTask = nil
            revealed = false
            if state.phase == .idle || state.phase == .complete { accordion.follow(false) }
            if state.phase == .failed {
                progress.apply(presentation)
                accordion.follow(true)
            }
        }
        progress.setBarVisible(state.phase == .syncing)
        if let error = activity.instrumentClearError {
            overview.setDetail("Couldn’t clear excluded instruments: \(error)")
        } else if activity.connectivity == .offline {
            overview.setDetail("Waiting for network connection.")
        } else {
            overview.setDetail(presentation.footnote)
        }
    }

    private func request(_ domain: SyncDomainID, proposed: Bool, row: UKSettingsToggleRow) {
        if proposed { offline(domain, row: row); return }
        alert(title: DisableSyncAreaConfirmation.title(domain), message: DisableSyncAreaConfirmation.message(domain),
              confirm: DisableSyncAreaConfirmation.confirmLabel, identifier: DisableSyncAreaConfirmation.confirmID(domain), row: row) { [weak self] in
            row.commitDisplayedValue(false)
            Task { @MainActor [weak self] in
                guard let self else { return }
                let cleared = await self.session.clearOfflineDomain(domain)
                self.recordClearResult(cleared, message: "Couldn’t clear \(domain.areaName). Try again.")
            }
        }
    }

    private func offline(_ domain: SyncDomainID, instruments: Bool = false, row: UKSettingsToggleRow) {
        guard let presenter, presenter.presentedViewController == nil else { return }
        let alert = UIAlertController(title: SyncOfflineEnableNotice.title,
            message: SyncOfflineEnableNotice.message(domain, instruments: instruments), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: SyncOfflineEnableNotice.dismissLabel, style: .cancel) { _ in
            UIAccessibility.post(notification: .layoutChanged, argument: row)
        })
        presenter.present(alert, animated: true) { UKAlertIdentifiers.apply([SyncOfflineEnableNotice.dismissLabel: SyncOfflineEnableNotice.dismissID], in: alert.view) }
    }

    private func requestInstruments(row: UKSettingsToggleRow) {
        Task { @MainActor [weak self, weak row] in
            guard let self, let row else { return }
            if await self.session.syncActivity.instrumentPruningRequiresConfirmation() {
                guard !row.isOn else { return }
                self.confirmInstruments(row: row)
            } else {
                guard !row.isOn else { return }
                row.commitDisplayedValue(true)
            }
        }
    }

    private func confirmInstruments(row: UKSettingsToggleRow) {
        alert(title: SelectedInstrumentsSyncConfirmation.title, message: SelectedInstrumentsSyncConfirmation.message,
              confirm: SelectedInstrumentsSyncConfirmation.confirmLabel, identifier: "fst.settings.sync.song-leaderboards.selected-instruments-only.confirm", row: row) {
            row.commitDisplayedValue(true)
        }
    }

    private func confirmClear(_ domain: SyncDomainID, row: UKSettingsStorageRow) {
        guard let presenter, presenter.presentedViewController == nil else { return }
        let title = ClearStructuredSyncConfirmation.title(domain)
        let alert = UIAlertController(
            title: title,
            message: ClearStructuredSyncConfirmation.message(
                connectivity: session.syncActivity.connectivity,
                enabled: SyncDomainSettings.setting(for: domain)?.value() == true
            ),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: ClearStructuredSyncConfirmation.cancelLabel, style: .cancel))
        alert.addAction(UIAlertAction(title: ClearStructuredSyncConfirmation.confirmLabel, style: .destructive) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let cleared = await self.session.clearOfflineDomain(domain)
                self.recordClearResult(cleared, message: "Couldn’t clear \(domain.areaName). Try again.")
            }
        })
        presenter.present(alert, animated: true) {
            UKAlertIdentifiers.apply([ClearStructuredSyncConfirmation.confirmLabel: ClearStructuredSyncConfirmation.confirmID(domain)], in: alert.view)
        }
    }

    private func alert(title: String, message: String, confirm: String, identifier: String, row: UKSettingsToggleRow, action: @escaping @MainActor @Sendable () -> Void) {
        guard let presenter, presenter.presentedViewController == nil else { return }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in UIAccessibility.post(notification: .layoutChanged, argument: row) })
        alert.addAction(UIAlertAction(title: confirm, style: .destructive) { _ in action(); UIAccessibility.post(notification: .layoutChanged, argument: row) })
        presenter.present(alert, animated: true) { UKAlertIdentifiers.apply([confirm: identifier], in: alert.view) }
    }
}
#endif
