import SwiftUI
import FestivalCore
import FestivalDesign

/// The shared, general progress and domain controls for Apple Settings.
struct UnifiedSyncSettings: View {
    let session: FestivalSession
    var albumArt: AnyView = AnyView(EmptyView())
    var isVisible = true
    var focusedControl: FocusState<String?>.Binding? = nil
    @State private var confirmation: SyncDomainID?
    @State private var offlineNotice = false
    @State private var instrumentNotice = false
    @State private var offlineInstruments = false
    @State private var focus: AccessibilityFocusRequest?
    @State private var focusToken = 0
    @State private var progressVisible = false
    @State private var statusArcVisible = false
    @State private var progressAccordion = FestivalAccordionState<Bool>(nil)
    @State private var instrumentAccordion = FestivalAccordionState<Bool>(
        SyncDomainSettings.topSongLeaderboards.value() ? true : nil
    )
    @State private var settingsRevision = 0
    @State private var clearError = false
    @State private var clearErrorFocusID: String?
    @FocusState private var localKeyboardFocus: String?
    @AppStorage("fst.accessibility.reduceMotion") private var reduceMotion = false
    @AppStorage("fst.settings.imageArtOnCellular") private var imageArtOnCellular = true

    private var activeKeyboardFocus: FocusState<String?>.Binding {
        focusedControl ?? $localKeyboardFocus
    }

    var body: some View {
        let _ = settingsRevision
        let showsArc = SyncSettingsProgress.showsSyncingArc(
            session.syncActivity.progress, connectivity: session.syncActivity.connectivity
        )
        FestivalGlassSection("Sync", headerIdentifier: "fst.settings.sync.section.sync") {
            // The download arc beside "Syncing…" (owner decision 2026-12-23, R46): the
            // shared predicate gates it, the composite is decorative and the row stays
            // one static-text element with its unchanged spoken value. The composite
            // fades with the shared sync-fade contract (R7); the slot collapses only
            // once the fade-out finishes so the text never jumps.
            SettingsValueRow("Sync Status", detail: statusDetail, spokenValue: statusSpoken,
                identifier: "fst.settings.sync.overview") {
                if statusArcVisible {
                    HStack(spacing: 8) {
                        FestivalSyncDownloadArc()
                        Text(status)
                    }
                    .transition(.opacity)
                } else {
                    Text(status)
                }
            }
            .onChange(of: showsArc) { _, newValue in
                guard newValue != statusArcVisible else { return }
                if reduceMotion {
                    statusArcVisible = newValue
                    return
                }
                withAnimation(.easeInOut(duration: newValue
                    ? SyncActivityIndicatorTransition.fadeInDuration
                    : SyncActivityIndicatorTransition.fadeOutDuration)) {
                    statusArcVisible = newValue
                }
            }
            .onAppear {
                guard showsArc != statusArcVisible else { return }
                if reduceMotion {
                    statusArcVisible = showsArc
                    return
                }
                withAnimation(.easeInOut(duration: SyncActivityIndicatorTransition.fadeInDuration)) {
                    statusArcVisible = showsArc
                }
            }
            FestivalAccordionContent(progressAccordion) {
                let progress = session.syncActivity.progress
                let presentation = SyncSettingsProgress.presentation(
                    progress,
                    artwork: session.artworkSyncEngine.progress,
                    imageArtOnCellular: imageArtOnCellular
                )
                VStack(alignment: .leading, spacing: 4) {
                    if progress.phase == .syncing {
                        ServiceProgressBar(percent: presentation.percent, reduceMotion: reduceMotion)
                            .accessibilityHidden(true)
                    }
                    if let footnote = presentation.footnote { Text(footnote) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(presentation.spokenValue)
                .accessibilityIdentifier("fst.settings.sync.progress")
            }
            Button("Sync Now") { session.syncActivity.syncNow() }
                .disabled(session.syncActivity.connectivity == .offline || session.syncActivity.isManualSyncInFlight || session.isClearingSyncedData)
                #if os(iOS)
                .frame(minHeight: 44)
                #endif
                .accessibilityIdentifier("fst.settings.sync.now")
            if let error = session.syncActivity.instrumentClearError {
                Text("Couldn’t clear excluded instruments: \(error)")
                    .accessibilityIdentifier("fst.settings.sync.instrument-clear-error")
            }
        }
        .festivalAccordion($progressAccordion, follows: showsProgress ? true : nil)
        .onChange(of: session.syncActivity.manualCompletionCount) { _, _ in
            if isVisible {
                AccessibilityNotification.Announcement("Sync complete.").post()
            }
        }
        .task(id: progressRevealKey) {
            let state = session.syncActivity.progress
            if case .paused = state.phase { progressVisible = false; return }
            if state.phase != .syncing { progressVisible = false; return }
            if state.isManualRun || state.isColdOrBulk {
                progressVisible = true
                return
            }
            progressVisible = false
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            if session.syncActivity.progress.phase == .syncing { progressVisible = true }
        }
        FestivalGlassSection("Sync Areas", headerIdentifier: "fst.settings.sync.section.areas") {
            albumArt
                .focused(activeKeyboardFocus, equals: SyncDomainSettings.albumArt.identifier)
            ForEach(SyncDomainSettings.allCases.filter { $0 != .selectedInstrumentsOnly }, id: \.self) { setting in
                if let domain = setting.domain {
                    if domain == .albumArt {
                        EmptyView()
                    } else {
                        domainRow(setting, domain: domain)
                        if domain == .topSongLeaderboards {
                            FestivalAccordionContent(instrumentAccordion) {
                                instrumentRow
                            }
                        }
                    }
                }
            }
        }
        .festivalAccordion(
            $instrumentAccordion,
            follows: SyncDomainSettings.topSongLeaderboards.value() ? true : nil
        )
        .alert(SyncOfflineEnableNotice.title, isPresented: $offlineNotice) {
            Button(SyncOfflineEnableNotice.dismissLabel, role: .cancel) {
                let targetDomain = confirmation
                let wasInstruments = offlineInstruments
                confirmation = nil
                offlineInstruments = false
                if wasInstruments {
                    focusIdentifier(SyncDomainSettings.selectedInstrumentsOnly.identifier)
                } else if let targetDomain {
                    focusDomain(targetDomain)
                }
            }
            .accessibilityIdentifier(SyncOfflineEnableNotice.dismissID)
        } message: {
            Text(SyncOfflineEnableNotice.message(confirmation ?? .selectedProfileScores, instruments: offlineInstruments))
        }
        .alert(confirmation.map(DisableSyncAreaConfirmation.title) ?? "", isPresented: Binding(
            get: { confirmation != nil && !offlineNotice }, set: { if !$0 { confirmation = nil } }
        )) {
            Button(DisableSyncAreaConfirmation.cancelLabel, role: .cancel) {
                if let domain = confirmation { focusDomain(domain) }
            }
            Button(DisableSyncAreaConfirmation.confirmLabel, role: .destructive) {
                if let domain = confirmation { disable(domain) }
            }
            .accessibilityIdentifier(confirmation.map(DisableSyncAreaConfirmation.confirmID) ?? "")
        } message: {
            if let confirmation { Text(DisableSyncAreaConfirmation.message(confirmation)) }
        }
        .alert(SelectedInstrumentsSyncConfirmation.title, isPresented: $instrumentNotice) {
            Button("Cancel", role: .cancel) {
                focusIdentifier(SyncDomainSettings.selectedInstrumentsOnly.identifier)
            }
            Button(SelectedInstrumentsSyncConfirmation.confirmLabel) { set(.selectedInstrumentsOnly, true) }
        } message: { Text(SelectedInstrumentsSyncConfirmation.message) }
        .alert("Couldn’t clear synced data", isPresented: $clearError) {
            Button("OK", role: .cancel) {
                if let target = clearErrorFocusID {
                    clearErrorFocusID = nil
                    focusIdentifier(target)
                }
            }
        } message: { Text("Try again.") }
        .accessibilityFocusMove(focus)
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            settingsRevision += 1
            consumePendingFocus()
        }
        .onAppear { consumePendingFocus() }
    }

    private func consumePendingFocus() {
        guard let raw = UserDefaults.standard.string(forKey: SyncSettingsFocusRequest.storageKey),
              let request = SyncSettingsFocusRequest(storedValue: raw) else { return }
        UserDefaults.standard.removeObject(forKey: SyncSettingsFocusRequest.storageKey)
        focusIdentifier(request.identifier)
    }

    private func focusDomain(_ domain: SyncDomainID) {
        focusIdentifier(SyncSettingsFocusRequest(domain: domain).identifier)
    }

    private func focusIdentifier(_ identifier: String) {
        activeKeyboardFocus.wrappedValue = identifier
        focusToken += 1
        focus = .init(target: .identifier(identifier), screenChanged: false, token: focusToken)
    }

    private var status: String {
        if session.syncActivity.connectivity == .offline { return "Offline" }
        switch session.syncActivity.progress.phase {
        case .syncing: return "Syncing…"
        case .paused(.itemsUnavailable): return "Sync Incomplete"
        case .paused: return "Sync Paused"
        case .failed: return "Sync Failed"
        default: return "Up to Date"
        }
    }

    private var statusDetail: String? {
        if session.syncActivity.connectivity == .offline { return "Waiting for network connection." }
        let progress = session.syncActivity.progress
        switch progress.phase {
        case .syncing: return progress.activeDomains.map(\.areaName).joined(separator: ", ")
        case .paused, .failed, .idle, .complete:
            return SyncSettingsProgress.presentation(
                progress,
                artwork: session.artworkSyncEngine.progress,
                imageArtOnCellular: imageArtOnCellular
            ).footnote
        }
    }

    private var statusSpoken: String { statusDetail.map { "\(status), \($0)" } ?? status }

    private var showsProgress: Bool {
        switch session.syncActivity.progress.phase {
        case .paused, .failed: return true
        case .syncing: return progressVisible
        default: return false
        }
    }

    private var progressRevealKey: String {
        let progress = session.syncActivity.progress
        return "\(progress.phase)-\(progress.isManualRun)-\(progress.isColdOrBulk)"
    }

    private func domainRow(_ setting: SyncDomainSettings, domain: SyncDomainID) -> some View {
        let binding = Binding(get: { setting.value() }, set: { proposed in
            if SyncEnableGuard.decision(action: .init(domain: domain, enabled: proposed),
                                        connectivity: session.syncActivity.connectivity) == .blockOffline {
                confirmation = domain; offlineInstruments = false; offlineNotice = true
            } else if !proposed { confirmation = domain } else { set(setting, proposed) }
        })
        return ConfirmableSettingsToggle(title: domain.areaName, isOn: binding, confirmOff: false, onRequestOff: {},
            interceptsTransition: { proposed in
                !proposed || SyncEnableGuard.decision(action: .init(domain: domain, enabled: proposed),
                    connectivity: session.syncActivity.connectivity) == .blockOffline
            }, onIntercept: { proposed in binding.wrappedValue = proposed })
            .accessibilityIdentifier(setting.identifier)
            .focused(activeKeyboardFocus, equals: setting.identifier)
    }

    private var instrumentRow: some View {
        let setting = SyncDomainSettings.selectedInstrumentsOnly
        let binding = Binding(get: { setting.value() }, set: { proposed in
            if !proposed, SyncEnableGuard.decision(action: .init(domain: .topSongLeaderboards, enabled: true, selectedInstrumentsOnly: false),
                connectivity: session.syncActivity.connectivity) == .blockOffline {
                confirmation = .topSongLeaderboards; offlineInstruments = true; offlineNotice = true
            } else if proposed {
                Task { @MainActor in
                    guard !setting.value() else { return }
                    let needsConfirmation = await session.syncActivity.instrumentPruningRequiresConfirmation()
                    guard !setting.value() else { return }
                    if needsConfirmation {
                        instrumentNotice = true
                    } else {
                        set(setting, true)
                    }
                }
            } else { set(setting, proposed) }
        })
        return Group {
            #if os(macOS)
            ConfirmableSettingsCheckbox(title: "Selected Instruments Only", detail: "Only sync instruments enabled in Show Instruments.",
                isOn: binding, interceptsTransition: { proposed in
                    (!proposed && session.syncActivity.connectivity == .offline)
                    || proposed
                }, onIntercept: { binding.wrappedValue = $0 })
            #else
            ConfirmableSettingsToggle(title: "Selected Instruments Only", detail: "Only sync instruments enabled in Show Instruments.",
                isOn: binding, confirmOff: false, onRequestOff: {},
                interceptsTransition: { proposed in
                    (!proposed && session.syncActivity.connectivity == .offline)
                    || proposed
                }, onIntercept: { binding.wrappedValue = $0 })
            #endif
        }
        .padding(.leading, 20)
        .accessibilityIdentifier(setting.identifier)
        .focused(activeKeyboardFocus, equals: setting.identifier)
    }

    private func set(_ setting: SyncDomainSettings, _ value: Bool) {
        UserDefaults.standard.set(value, forKey: setting.rawValue)
        session.syncActivity.settingsChanged()
        focusIdentifier(setting.identifier)
    }

    private func disable(_ domain: SyncDomainID) {
        guard let setting = SyncDomainSettings.setting(for: domain) else { return }
        set(setting, false)
        Task { @MainActor in
            let cleared = await session.clearOfflineDomain(domain)
            session.recordSyncClearResult(cleared, message: "Couldn’t clear \(domain.areaName). Try again.")
            if !cleared {
                clearErrorFocusID = setting.identifier
                clearError = true
            }
        }
        confirmation = nil
    }
}
