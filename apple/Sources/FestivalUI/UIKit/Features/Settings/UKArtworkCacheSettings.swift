#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

/// UIKit owner for the cache toggle and its progress accordion.
@MainActor
final class UKArtworkCacheSettingsRows {
    let toggle: UKSettingsToggleRow
    let accordion: UKSettingsAccordionRow
    let cellularToggle: UKSettingsToggleRow
    let imageArtCellularToggle: UKSettingsToggleRow
    let storageRow: UKSettingsStorageRow
    var onStorageStateChanged: (() -> Void)?
    var onClearResult: ((Bool, String) -> Void)?
    var announce: (String) -> Void = {
        UIAccessibility.post(notification: .announcement, argument: $0)
    }

    private let session: FestivalSession
    private weak var presenter: UIViewController?
    private let progressView = UKArtworkCacheProgressView()
    private let observation = UKObservationBag()
    private var showTask: Task<Void, Never>?
    private(set) var showsProgress = false
    private var revealedThisRun = false
    private var lastPhase: ArtworkSyncPhase?

    /// Create rows in the same order and visual card as the other App Settings controls.
    ///
    /// - Parameters:
    ///   - session: Shared cache and sync state.
    ///   - presenter: View controller presenting the destructive clear confirmation.
    init(session: FestivalSession, presenter: UIViewController? = nil) {
        self.session = session
        self.presenter = presenter
        toggle = UKSettingsToggleRow(
            title: "Album Art Sync",
            detail: "Keep album art on this device so any card or background that uses art loads faster.",
            key: "fst.settings.syncEnabled",
            default: true,
            identifier: "fst.settings.sync"
        )
        let progressView = self.progressView
        accordion = UKSettingsAccordionRow(isOpen: false) { progressView }
        cellularToggle = UKSettingsToggleRow(
            title: "Sync on Cellular",
            detail: "Download full synced data over cellular networks. "
                + "When off, the full sync waits for Wi-Fi.",
            key: "fst.settings.syncOnCellular",
            default: false,
            identifier: "fst.settings.sync-on-cellular"
        )
        imageArtCellularToggle = UKSettingsToggleRow(
            title: "Album Art on Cellular",
            detail: "Load album art for songs and backgrounds as you browse on cellular networks. "
                + "When off, only saved art is shown on cellular.",
            key: "fst.settings.imageArtOnCellular",
            default: true,
            identifier: "fst.settings.image-art-on-cellular"
        )
        storageRow = UKSettingsStorageRow()
        storageRow.onClear = { [weak self] in
            guard let self else { return }
            let storageRow = self.storageRow
            self.confirmClear(
                from: storageRow.clearButton,
                confirmFocus: storageRow.valueRow
            )
        }
        toggle.confirmsChange = { !$0 && UKSettings.syncAlbumArt }
        toggle.onConfirmationRequested = { [weak self] _ in
            self?.confirmDisableAlbumArtSync()
        }
        toggle.onChange = { [weak self] _ in
            self?.collapseImmediatelyIfNeeded()
            self?.refresh()
            self?.session.artworkSyncEngine.refresh()
        }
        observation.observe { [weak self] in self?.refresh() }
        refresh()
    }

    deinit {
        showTask?.cancel()
    }

    /// Re-read the setting after Reset App Settings or another renderer writes it.
    func sync() {
        refresh()
    }

    private func refresh() {
        refresh(progress: session.artworkSyncEngine.settingsProgress)
    }

    /// Render one injected or engine-owned progress snapshot.
    func refresh(progress: ArtworkSyncProgress) {
        toggle.sync()
        cellularToggle.sync()
        imageArtCellularToggle.sync()
        storageRow.setValue(
            session.syncStorage.formatted, detail: session.syncStorage.coverCountText
        )
        storageRow.setEnabled(
            SyncStorageModel.canClear(bytes: session.syncStorage.bytes, itemCount: session.syncStorage.count)
                && !session.isClearingSyncedArtwork
        )
        onStorageStateChanged?()
        guard UKSettings.bool("fst.settings.syncEnabled", default: true),
              let presentation = ArtworkSyncPresentation.content(
                for: progress,
                imageArtOnCellular: UKSettings.bool(
                    "fst.settings.imageArtOnCellular", default: true
                )
              ) else {
            showTask?.cancel()
            showTask = nil
            if !UKSettings.bool("fst.settings.syncEnabled", default: true) {
                clearProgressReveal()
            } else {
                switch progress.phase {
                case .disabled, .idle, .complete:
                    clearProgressReveal()
                case .syncing, .paused:
                    break
                }
            }
            return
        }
        progressView.apply(presentation)
        switch progress.phase {
        case .syncing where !showsProgress:
            let delay = ArtworkSyncPresentation.revealDelay(
                for: progress,
                syncStartedAt: session.artworkSyncEngine.syncStartedAt,
                cachedStorageCount: session.syncStorage.count,
                isDebugOverride: isDebugArtworkProgress
            ) ?? .zero
            if delay == .zero {
                showTask?.cancel()
                showTask = nil
                revealProgress(progress.phase)
                return
            }
            guard showTask == nil else { return }
            showTask = Task { [weak self, delay] in
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, let self else { return }
                guard UKSettings.bool("fst.settings.syncEnabled", default: true),
                      ArtworkSyncPresentation.content(
                        for: self.session.artworkSyncEngine.settingsProgress,
                        imageArtOnCellular: UKSettings.bool(
                            "fst.settings.imageArtOnCellular", default: true
                        )
                      ) != nil else {
                    self.showTask = nil
                    return
                }
                self.showTask = nil
                self.revealProgress(
                    self.session.artworkSyncEngine.settingsProgress.phase
                )
            }
        case .syncing:
            revealProgress(progress.phase)
        case .paused:
            showTask?.cancel()
            showTask = nil
            revealProgress(progress.phase)
        default:
            accordion.follow(false)
        }
    }

    /// Present a centred confirmation alert before disabling Album Art Sync.
    private func confirmDisableAlbumArtSync() {
        let host = presenter ?? owningViewController(of: toggle)
        guard let host, host.presentedViewController == nil else { return }
        let alert = UIAlertController(
            title: DisableAlbumArtSyncConfirmation.title,
            message: DisableAlbumArtSyncConfirmation.message,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(
            title: DisableAlbumArtSyncConfirmation.cancelLabel, style: .cancel
        ) { [weak self] _ in
            self?.finishDisableAlbumArtSyncConfirmation(confirmed: false)
        })
        alert.addAction(UIAlertAction(
            title: DisableAlbumArtSyncConfirmation.confirmLabel, style: .destructive
        ) { [weak self] _ in
            self?.finishDisableAlbumArtSyncConfirmation(confirmed: true)
        })
        host.present(alert, animated: true) {
            UKAlertIdentifiers.apply([
                DisableAlbumArtSyncConfirmation.cancelLabel:
                    DisableAlbumArtSyncConfirmation.cancelID,
                DisableAlbumArtSyncConfirmation.confirmLabel:
                    DisableAlbumArtSyncConfirmation.confirmID,
            ], in: alert.view)
        }
    }

    func finishDisableAlbumArtSyncConfirmation(confirmed: Bool) {
        if confirmed {
            turnOffAlbumArtSyncNow()
        }
        UIAccessibility.post(notification: .layoutChanged, argument: toggle)
    }

    private func turnOffAlbumArtSyncNow() {
        UKSettingsStore.set(false, forKey: "fst.settings.syncEnabled")
        session.stopArtworkSync()
        collapseImmediatelyIfNeeded()
        refresh()
        session.artworkSyncEngine.refresh()
    }

    /// Present the centred destructive clear alert from either storage action.
    func confirmClear(
        from source: UIView, confirmFocus: UIView, clearsAll: Bool = false
    ) {
        let host = presenter ?? owningViewController(of: source)
        guard let host, host.presentedViewController == nil,
              !session.isClearingSyncedArtwork else { return }
        let syncEnabled = UKSettings.bool("fst.settings.syncEnabled", default: true)
        let title = clearsAll
            ? ClearAllSyncedDataConfirmation.title
            : ClearSyncedDataConfirmation.title
        let message = clearsAll
            ? ClearAllSyncedDataConfirmation.message(syncEnabled: syncEnabled)
            : ClearSyncedDataConfirmation.message(syncEnabled: syncEnabled)
        let cancelLabel = clearsAll
            ? ClearAllSyncedDataConfirmation.cancelLabel
            : ClearSyncedDataConfirmation.cancelLabel
        let confirmLabel = clearsAll
            ? ClearAllSyncedDataConfirmation.confirmLabel
            : ClearSyncedDataConfirmation.confirmLabel
        let cancelID = clearsAll
            ? ClearAllSyncedDataConfirmation.cancelID
            : ClearSyncedDataConfirmation.cancelID
        let confirmID = clearsAll
            ? ClearAllSyncedDataConfirmation.confirmID
            : ClearSyncedDataConfirmation.confirmID
        let alert = UIAlertController(
            title: title,
            message: message,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(
            title: cancelLabel, style: .cancel
        ) { _ in
            UIAccessibility.post(notification: .layoutChanged, argument: source)
        })
        alert.addAction(UIAlertAction(
            title: confirmLabel, style: .destructive
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let cleared: Bool
                if clearsAll {
                    cleared = await self.session.clearAllSyncedData()
                } else {
                    cleared = await self.session.clearSyncedArtwork()
                }
                self.refresh()
                UIAccessibility.post(
                    notification: .layoutChanged, argument: cleared ? confirmFocus : source
                )
                let announcement = clearsAll
                    ? ClearAllSyncedDataConfirmation.announcement(
                        cleared: cleared, syncEnabled: syncEnabled,
                        connectivity: self.session.syncActivity.connectivity
                    )
                    : ClearSyncedDataConfirmation.announcement(
                        cleared: cleared, syncEnabled: syncEnabled,
                        connectivity: self.session.syncActivity.connectivity
                    )
                self.onClearResult?(cleared, announcement)
                self.announce(announcement)
            }
        })
        host.present(alert, animated: true) {
            UKAlertIdentifiers.apply([
                cancelLabel: cancelID,
                confirmLabel: confirmID,
            ], in: alert.view)
        }
    }

    private func owningViewController(of view: UIView) -> UIViewController? {
        var responder: UIResponder? = view.next
        while let current = responder {
            if let vc = current as? UIViewController { return vc }
            responder = current.next
        }
        return nil
    }

    private func collapseImmediatelyIfNeeded() {
        guard !UKSettings.bool("fst.settings.syncEnabled", default: true) else { return }
        showTask?.cancel()
        showTask = nil
        showsProgress = false
        revealedThisRun = false
        accordion.follow(false)
    }

    private func announceCompletionIfNeeded(_ phase: ArtworkSyncPhase) {
        let old = lastPhase ?? .idle
        defer {
            lastPhase = phase
            switch phase {
            case .complete, .disabled, .idle:
                revealedThisRun = false
            case .syncing, .paused:
                break
            }
        }
        guard toggle.window != nil,
              ArtworkSyncPresentation.shouldAnnounceCompletion(
                old: old, new: phase, revealed: revealedThisRun
              ) else { return }
        announce("Sync complete.")
    }

    private func revealProgress(_ phase: ArtworkSyncPhase) {
        showsProgress = true
        switch phase {
        case .syncing, .paused:
            revealedThisRun = true
        case .complete, .disabled, .idle:
            return
        }
        accordion.follow(true)
    }

    private func clearProgressReveal() {
        showTask?.cancel()
        showTask = nil
        showsProgress = false
        revealedThisRun = false
        accordion.follow(false)
    }

    private var isDebugArtworkProgress: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["FST_DEBUG_SYNC_PROGRESS"] != nil
            || ProcessInfo.processInfo.environment["FST_DEBUG_ARTWORK_SYNC_PROGRESS"] != nil
        #else
        false
        #endif
    }
}

/// A canonical value row with one sibling, explicitly destructive clear action.
@MainActor
final class UKSettingsStorageRow: UIView {
    let domain: SyncDomainID?
    let valueRow: UKSettingsValueRow
    let clearButton = UIButton(type: .system)
    var onClear: (() -> Void)?

    init(domain: SyncDomainID? = nil) {
        self.domain = domain
        let title = domain == .songs ? "Songs Catalogue" : domain == nil || domain == .albumArt ? "Album Art Storage" : "\(domain!.areaName) Storage"
        let identifier = domain == nil || domain == .albumArt ? "fst.settings.sync-storage" : "fst.settings.sync-storage.\(domain!.rawValue)"
        valueRow = UKSettingsValueRow(title, value: "0 B", identifier: identifier)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let trashIcon = UIImage(systemName: "trash")
        clearButton.setImage(trashIcon, for: .normal)
        clearButton.tintColor = UKModalStyle.destructive
        clearButton.accessibilityLabel = "Clear Album Art"
        clearButton.accessibilityHint = domain == nil || domain == .albumArt
            ? "Removes album art saved on this device." : "Removes saved data on this device."
        clearButton.accessibilityIdentifier = "\(identifier).clear"
        clearButton.accessibilityLabel = "Clear \(domain?.areaName ?? "Album Art")"
        clearButton.isHidden = domain == .songs
        clearButton.showsLargeContentViewer = true
        clearButton.largeContentTitle = "Clear \(domain?.areaName ?? "Album Art")"
        clearButton.largeContentImage = trashIcon
        clearButton.translatesAutoresizingMaskIntoConstraints = false
        clearButton.setContentHuggingPriority(.required, for: .horizontal)
        clearButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        valueRow.setContentHuggingPriority(.defaultLow, for: .horizontal)
        clearButton.addAction(UIAction { [weak self] _ in self?.onClear?() }, for: .touchUpInside)
        clearButton.widthAnchor.constraint(equalToConstant: 44).isActive = true
        clearButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        let stack = UIStackView(arrangedSubviews: [valueRow, clearButton])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        isAccessibilityElement = false
        accessibilityElements = domain == .songs ? [valueRow] : [valueRow, clearButton]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func setValue(_ value: String, detail: String? = nil) {
        valueRow.setValue(value)
        valueRow.setDetail(detail)
    }

    func setEnabled(_ enabled: Bool) {
        clearButton.isEnabled = enabled
        clearButton.alpha = enabled ? 1 : 0.4
        clearButton.accessibilityTraits = enabled ? [.button] : [.button, .notEnabled]
    }
}

/// One combined accessible progress row using the canonical service bar.
@MainActor
final class UKArtworkCacheProgressView: UIView {
    private let header = UKSettingsValueRow(
        "", spokenValue: "", identifier: "fst.settings.sync.progress.header",
        value: UKLabel(style: .subheadline, lines: 0)
    )
    private let bar = UKServiceProgressBar()
    private let footnote = UKLabel(style: .subheadline, lines: 0)

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        header.isAccessibilityElement = false
        header.accessibilityElementsHidden = true
        let stack = UIStackView(arrangedSubviews: [header, bar, footnote])
        stack.axis = .vertical
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = [.staticText, .updatesFrequently]
        accessibilityIdentifier = "fst.settings.sync.progress"
        footnote.isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Update copy, value and the canonical determinate bar.
    ///
    /// - Parameter presentation: Current display and spoken values.
    func apply(_ presentation: ArtworkSyncPresentation) {
        header.setTitle(presentation.title)
        header.setValue(presentation.count, spoken: presentation.count)
        bar.setPercent(presentation.percent)
        footnote.text = presentation.footnote
        footnote.isHidden = presentation.footnote == nil
        accessibilityLabel = presentation.title
        accessibilityValue = presentation.spokenValue
    }

    func setBarVisible(_ visible: Bool) { bar.isHidden = !visible }
}
#endif
