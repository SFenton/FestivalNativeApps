import SwiftUI
import FestivalCore
import FestivalDesign

/// Visible and spoken copy derived from one album-art sync progress snapshot.
struct ArtworkSyncPresentation: Equatable {
    let title: String
    let count: String
    let percent: Double
    let spokenValue: String
    let footnote: String?

    /// Build the Settings row, or nil when completion/idle/disabled should collapse it.
    ///
    /// - Parameter progress: Current app-owned sync state.
    /// - Returns: One canonical progress row presentation.
    static func content(
        for progress: ArtworkSyncProgress, imageArtOnCellular: Bool
    ) -> Self? {
        let paused: ArtworkSyncPauseReason?
        switch progress.phase {
        case .syncing:
            paused = nil
        case let .paused(reason):
            if reason == .backgrounded, progress.total == 0 { return nil }
            paused = reason
        default:
            return nil
        }
        guard progress.total == 0 || progress.cached < progress.total else { return nil }
        let percentValue = progress.cached < progress.total
            ? min(99, Int((progress.fraction * 100).rounded())) : 0
        let footnote: String?
        if progress.total == 0, paused == nil {
            footnote = "Checking for updates…"
        } else if let paused {
            footnote = paused.settingsFootnote(
                imageArtOnCellular: imageArtOnCellular,
                unavailableCount: max(0, progress.total - progress.cached)
            )
        } else {
            footnote = nil
        }
        let title = paused == .itemsUnavailable
            ? "Sync Incomplete" : paused == nil ? "Syncing" : "Sync Paused"
        let count = progress.total == 0 ? "" : "\(progress.cached) of \(progress.total)"
        let spoken: String
        if progress.total == 0 {
            spoken = footnote ?? title
        } else {
            spoken = "\(percentValue)%, \(progress.cached) of \(progress.total) covers"
                + (footnote.map { ", \($0)" } ?? "")
        }
        return Self(
            title: title, count: count, percent: Double(percentValue),
            spokenValue: spoken, footnote: footnote
        )
    }

    /// Delay exposing a newly active sync row without hiding first-sync or bulk work.
    static func revealDelay(
        for progress: ArtworkSyncProgress,
        syncStartedAt: ContinuousClock.Instant?,
        now: ContinuousClock.Instant = .now,
        cachedStorageCount: Int,
        isDebugOverride: Bool = false
    ) -> Duration? {
        switch progress.phase {
        case .disabled, .idle, .complete:
            return nil
        case .paused:
            return .zero
        case .syncing:
            break
        }
        let remaining = progress.total - progress.cached
        if isDebugOverride || cachedStorageCount == 0 || remaining >= 10 {
            return .zero
        }
        if let syncStartedAt, now - syncStartedAt >= .seconds(1) {
            return .zero
        }
        guard let syncStartedAt else { return .seconds(1) }
        return max(.zero, syncStartedAt.advanced(by: .seconds(1)) - now)
    }

    /// Whether a completion transition follows progress that this row revealed.
    static func shouldAnnounceCompletion(
        old: ArtworkSyncPhase, new: ArtworkSyncPhase, revealed: Bool
    ) -> Bool {
        guard revealed, new == .complete else { return false }
        switch old {
        case .syncing, .paused:
            return true
        case .disabled, .idle, .complete:
            return false
        }
    }

    /// Build the renderer task identity without allowing nil completion tails to reopen.
    static func appearanceKey(
        for progress: ArtworkSyncProgress,
        syncEnabled: Bool,
        imageArtOnCellular: Bool,
        immediate: Bool
    ) -> String {
        guard syncEnabled else { return "disabled" }
        guard content(
            for: progress, imageArtOnCellular: imageArtOnCellular
        ) != nil else { return "hidden" }
        switch progress.phase {
        case .syncing:
            return immediate ? "syncing-immediate" : "syncing-delayed"
        case let .paused(reason):
            return "paused-\(reason.rawValue)"
        case .disabled, .idle, .complete:
            return "hidden"
        }
    }
}

extension ArtworkSyncPauseReason {
    func settingsFootnote(
        imageArtOnCellular: Bool, unavailableCount: Int
    ) -> String {
        switch self {
        case .waitingForWiFi:
            imageArtOnCellular
                ? "Sync resumes on Wi-Fi. Art you view on cellular is still saved."
                : "Sync resumes on Wi-Fi, or turn on Sync on Cellular."
        case .lowDataMode:
            "Paused — Low Data Mode is on."
        case .lowPowerMode:
            "Paused — Low Power Mode is on."
        case .offline:
            "Waiting for network connection."
        case .backgrounded:
            "Sync resumes when Festival Score Tracker is active."
        case .backoff:
            "Some downloads didn’t finish. Sync retries automatically."
        case .signInRequired:
            "This Wi-Fi network may need you to sign in. Sync resumes once you’re online."
        case .unreachable:
            "Can’t reach Festival Score Tracker right now. Sync retries automatically."
        case .timedOut:
            "Sync timed out. Sync retries automatically."
        case .serviceBusy:
            "Festival Score Tracker is busy. Sync resumes shortly."
        case .itemsUnavailable:
            unavailableCount == 1
                ? "1 cover couldn’t be downloaded. Sync will try again later."
                : "\(unavailableCount) covers couldn’t be downloaded. Sync will try again later."
        }
    }
}

/// Shared copy and identifiers for the destructive album-art clear confirmation.
enum ClearSyncedDataConfirmation {
    static let title = "Clear Album Art?"
    static let cancelLabel = "Cancel"
    static let confirmLabel = "Clear"
    static let cancelID = "fst.settings.sync.clear.cancel"
    static let confirmID = "fst.settings.sync.clear.confirm"

    static func message(syncEnabled: Bool) -> String {
        syncEnabled
            ? "This will clear your album art from your local device and trigger a re-sync. "
                + "Are you sure you want to continue?"
            : "This will clear your album art from your local device. "
                + "Are you sure you want to continue?"
    }
}

/// Shared copy and identifiers for clearing both always-on Songs and artwork data.
enum ClearAllSyncedDataConfirmation {
    static let title = "Clear All Synced Data?"
    static let cancelLabel = "Cancel"
    static let confirmLabel = "Clear"
    static let cancelID = "fst.settings.sync.clear-all.cancel"
    static let confirmID = "fst.settings.sync.clear-all.confirm"

    static func message(syncEnabled: Bool) -> String {
        syncEnabled
            ? "This will clear your song list and album art from your local device and trigger a re-sync. "
                + "Are you sure you want to continue?"
            : "This will clear your song list and album art from your local device and re-sync your song list. "
                + "Are you sure you want to continue?"
    }
}

/// Shared copy and identifiers when disabling Album Art Sync.
enum DisableAlbumArtSyncConfirmation {
    static let title = "Disable Album Art Sync?"
    static let message =
        "Local album art already saved on this device will stay here until you clear it manually. "
        + "Are you sure you want to continue?"
    static let cancelLabel = "Cancel"
    static let confirmLabel = "Turn Off"
    static let cancelID = "fst.settings.sync.turn-off.cancel"
    static let confirmID = "fst.settings.sync.turn-off.confirm"
}

/// Canonical App Settings rows for persistent album-art caching and sync progress.
struct ArtworkCacheSettingsRows: View {
    let session: FestivalSession
    let isVisible: Bool
    @AppStorage("fst.settings.syncEnabled") private var syncEnabled = true
    @AppStorage("fst.settings.syncOnCellular") private var syncOnCellular = false
    @AppStorage("fst.settings.imageArtOnCellular") private var imageArtOnCellular = true
    @State private var showsProgress = false
    @State private var revealedThisRun = false
    @State private var showingDisableConfirmation = false
    @State private var showingClearConfirmation = false
    @State private var clearSource: ClearSource = .storage
    @State private var focusReturn: AccessibilityFocusRequest?
    @State private var focusToken = 0
    @State private var accordion = FestivalAccordionState<Bool>(nil)

    private var syncBinding: Binding<Bool> {
        Binding(
            get: { syncEnabled },
            set: { next in
                if next {
                    syncEnabled = true
                } else if syncEnabled {
                    showingDisableConfirmation = true
                }
            }
        )
    }

    private enum ClearSource: Equatable {
        case storage
        case all

        var openerID: String {
            switch self {
            case .storage: "fst.settings.sync-storage.clear"
            case .all: "fst.settings.sync.clear-all"
            }
        }

        var confirmedFocusID: String {
            switch self {
            case .storage: "fst.settings.sync-storage"
            case .all: "fst.settings.sync.clear-all"
            }
        }

        var title: String {
            self == .storage
                ? ClearSyncedDataConfirmation.title
                : ClearAllSyncedDataConfirmation.title
        }

        var cancelLabel: String {
            self == .storage
                ? ClearSyncedDataConfirmation.cancelLabel
                : ClearAllSyncedDataConfirmation.cancelLabel
        }

        var confirmLabel: String {
            self == .storage
                ? ClearSyncedDataConfirmation.confirmLabel
                : ClearAllSyncedDataConfirmation.confirmLabel
        }

        var cancelID: String {
            self == .storage
                ? ClearSyncedDataConfirmation.cancelID
                : ClearAllSyncedDataConfirmation.cancelID
        }

        var confirmID: String {
            self == .storage
                ? ClearSyncedDataConfirmation.confirmID
                : ClearAllSyncedDataConfirmation.confirmID
        }

        func message(syncEnabled: Bool) -> String {
            self == .storage
                ? ClearSyncedDataConfirmation.message(syncEnabled: syncEnabled)
                : ClearAllSyncedDataConfirmation.message(syncEnabled: syncEnabled)
        }
    }

    var body: some View {
        VStack(spacing: 28) {
            FestivalGlassSection(
                "Sync", headerIdentifier: "fst.settings.sync.section.sync"
            ) {
                Toggle(isOn: syncBinding) {
                    SettingLabel(
                        "Album Art Sync",
                        detail: "Keep album art on this device so any card or background that "
                            + "uses art loads faster."
                    )
                }
                .accessibilityIdentifier("fst.settings.sync")
                .festivalAccordion(
                    $accordion,
                    follows: syncEnabled && showsProgress ? true : nil
                )
                FestivalAccordionContent(accordion) {
                    if let presentation {
                        syncProgress(presentation)
                    }
                }
            }
            FestivalGlassSection(
                "Network Settings",
                headerIdentifier: "fst.settings.sync.section.network"
            ) {
                Toggle(isOn: $syncOnCellular) {
                    SettingLabel("Sync on Cellular", detail: syncCellularDetail)
                }
                .accessibilityIdentifier("fst.settings.sync-on-cellular")
                Toggle(isOn: $imageArtOnCellular) {
                    SettingLabel("Album Art on Cellular", detail: imageArtCellularDetail)
                }
                .accessibilityIdentifier("fst.settings.image-art-on-cellular")
            }
            FestivalGlassSection(
                "Manage Storage",
                headerIdentifier: "fst.settings.sync.section.storage"
            ) {
                SettingsStorageRow(
                    session: session,
                    enabled: session.syncStorage.bytes > 0 && !session.isClearingSyncedArtwork
                ) {
                    requestClear(from: .storage)
                }
            }
            SettingsDestructiveBlock(
                title: "Clear Synced Data",
                subtitle: "Remove everything Festival Score Tracker has synced to this device.",
                buttonTitle: "Clear All Synced Data",
                identifier: "fst.settings.sync.clear-all",
                enabled: !session.isClearingSyncedArtwork
            ) {
                requestClear(from: .all)
            }
        }
        .task(id: appearanceKey) {
            guard syncEnabled else {
                showsProgress = false
                return
            }
            guard presentation != nil else {
                switch progress.phase {
                case .disabled, .idle, .complete:
                    showsProgress = false
                case .syncing, .paused:
                    break
                }
                return
            }
            if !showsProgress,
               let delay = ArtworkSyncPresentation.revealDelay(
                    for: progress,
                    syncStartedAt: session.artworkSyncEngine.syncStartedAt,
                    cachedStorageCount: session.syncStorage.count,
                    isDebugOverride: isDebugArtworkProgress
               ) {
                if delay > .zero {
                    try? await Task.sleep(for: delay)
                }
                guard !Task.isCancelled, syncEnabled,
                      ArtworkSyncPresentation.content(
                        for: progress, imageArtOnCellular: imageArtOnCellular
                      ) != nil else { return }
            }
            showsProgress = true
            switch progress.phase {
            case .syncing, .paused:
                revealedThisRun = true
            case .disabled, .idle, .complete:
                break
            }
        }
        .onChange(of: progress.phase) { old, new in
            if isVisible, ArtworkSyncPresentation.shouldAnnounceCompletion(
                old: old, new: new, revealed: revealedThisRun
            ) {
                AccessibilityNotification.Announcement(
                    "Sync complete."
                ).post()
            }
            switch new {
            case .complete, .disabled, .idle:
                revealedThisRun = false
            case .syncing, .paused:
                break
            }
        }
        .onChange(of: syncEnabled) { _, enabled in
            guard !enabled else { return }
            revealedThisRun = false
            showsProgress = false
        }
        .alert(
            DisableAlbumArtSyncConfirmation.title,
            isPresented: $showingDisableConfirmation
        ) {
            Button(DisableAlbumArtSyncConfirmation.cancelLabel, role: .cancel) {
                returnFocus(to: "fst.settings.sync")
            }
            .accessibilityIdentifier(DisableAlbumArtSyncConfirmation.cancelID)
            Button(DisableAlbumArtSyncConfirmation.confirmLabel, role: .destructive) {
                syncEnabled = false
                returnFocus(to: "fst.settings.sync")
            }
            .accessibilityIdentifier(DisableAlbumArtSyncConfirmation.confirmID)
        } message: {
            Text(DisableAlbumArtSyncConfirmation.message)
        }
        .alert(
            clearSource.title,
            isPresented: $showingClearConfirmation
        ) {
            Button(clearSource.cancelLabel, role: .cancel) {
                returnFocus(to: clearSource.openerID)
            }
            .accessibilityIdentifier(clearSource.cancelID)
            Button(clearSource.confirmLabel, role: .destructive) {
                clearSyncedData()
            }
            .accessibilityIdentifier(clearSource.confirmID)
        } message: {
            Text(clearSource.message(syncEnabled: syncEnabled))
        }
        .accessibilityFocusMove(focusReturn)
    }

    @ViewBuilder
    private func syncProgress(_ presentation: ArtworkSyncPresentation) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(presentation.title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(FestivalText.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Text(presentation.count)
                    .font(.subheadline)
                    .foregroundStyle(FestivalText.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ServiceProgressBar(percent: presentation.percent, reduceMotion: reduceMotion)
                .accessibilityHidden(true)
            if let footnote = presentation.footnote {
                Text(footnote)
                    .font(.subheadline)
                    .foregroundStyle(FestivalText.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(presentation.title)
        .accessibilityValue(presentation.spokenValue)
        .accessibilityAddTraits([.isStaticText, .updatesFrequently])
        .accessibilityIdentifier("fst.settings.sync.progress")
    }

    private func requestClear(from source: ClearSource) {
        guard !session.isClearingSyncedArtwork else { return }
        clearSource = source
        showingClearConfirmation = true
    }

    private func clearSyncedData() {
        let source = clearSource
        let wasSyncEnabled = syncEnabled
        Task { @MainActor in
            let cleared: Bool
            if source == .storage {
                cleared = await session.clearSyncedArtwork()
            } else {
                cleared = await session.clearAllSyncedData()
            }
            returnFocus(to: source.confirmedFocusID)
            let announcement: String
            if source == .storage {
                announcement = cleared
                    ? (wasSyncEnabled
                        ? "Album art cleared. Re-syncing album art."
                        : "Album art cleared.")
                    : "Couldn’t clear album art. Try again."
            } else if cleared {
                announcement = wasSyncEnabled
                    ? "Synced data cleared. Re-syncing song list and album art."
                    : "Synced data cleared. Re-syncing song list."
            } else {
                announcement = "Couldn’t clear all synced data. Try again."
            }
            AccessibilityNotification.Announcement(announcement).post()
        }
    }

    private func returnFocus(to identifier: String) {
        focusToken += 1
        focusReturn = AccessibilityFocusRequest(
            target: .identifier(identifier), screenChanged: false, token: focusToken
        )
    }

    @AppStorage("fst.accessibility.reduceMotion") private var reduceMotion = false

    private var progress: ArtworkSyncProgress {
        session.artworkSyncEngine.settingsProgress
    }

    private var isDebugArtworkProgress: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["FST_DEBUG_SYNC_PROGRESS"] != nil
            || ProcessInfo.processInfo.environment["FST_DEBUG_ARTWORK_SYNC_PROGRESS"] != nil
        #else
        false
        #endif
    }

    private var presentation: ArtworkSyncPresentation? {
        syncEnabled ? ArtworkSyncPresentation.content(
            for: progress, imageArtOnCellular: imageArtOnCellular
        ) : nil
    }

    private var appearanceKey: String {
        ArtworkSyncPresentation.appearanceKey(
            for: progress,
            syncEnabled: syncEnabled,
            imageArtOnCellular: imageArtOnCellular,
            immediate: ArtworkSyncPresentation.revealDelay(
                for: progress,
                syncStartedAt: session.artworkSyncEngine.syncStartedAt,
                cachedStorageCount: session.syncStorage.count,
                isDebugOverride: isDebugArtworkProgress
            ) == .zero
        )
    }

    private var syncCellularDetail: String {
        #if os(macOS)
        return "Download your full album art library over cellular networks and Personal Hotspots. "
            + "When off, the full sync waits for Wi-Fi."
        #else
        return "Download your full album art library over cellular networks. "
            + "When off, the full sync waits for Wi-Fi."
        #endif
    }

    private var imageArtCellularDetail: String {
        #if os(macOS)
        return "Load album art for songs and backgrounds as you browse on cellular networks "
            + "and Personal Hotspots. When off, only saved art is shown on cellular."
        #else
        return "Load album art for songs and backgrounds as you browse on cellular networks. "
            + "When off, only saved art is shown on cellular."
        #endif
    }
}

/// A read-only storage value with a sibling destructive clear action.
struct SettingsStorageRow: View {
    let session: FestivalSession
    let enabled: Bool
    let clear: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            SettingsValueRow(
                "Album Art Storage",
                detail: session.syncStorage.coverCountText,
                spokenValue: session.syncStorage.formatted,
                identifier: "fst.settings.sync-storage"
            ) {
                Text(session.syncStorage.formatted)
                    .font(.body)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: clear) {
                Image(systemName: "trash")
                    .font(.body.weight(.semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(FestivalSheetActionColor.destructive)
            .frame(minWidth: targetSize, minHeight: targetSize)
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.4)
            .disabled(!enabled)
            .accessibilityLabel("Clear Album Art")
            .accessibilityHint("Removes album art saved on this device.")
            .accessibilityIdentifier("fst.settings.sync-storage.clear")
            #if os(macOS)
            .help("Clear Album Art")
            #endif
        }
    }

    private var targetSize: CGFloat {
        #if os(macOS)
        28
        #else
        44
        #endif
    }
}

/// Shared full-width Settings destructive block used by Reset and album-art clear.
struct SettingsDestructiveBlock: View {
    let title: String
    let subtitle: String
    let buttonTitle: String
    let identifier: String
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            FestivalSectionHeader(title, subtitle: subtitle)
                .padding(.horizontal, 4)
            Button(role: .destructive, action: action) {
                Text(buttonTitle)
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
            }
            .buttonStyle(.borderedProminent)
            .tint(BrandTokens.statusRed)
            .foregroundStyle(.white)
            .disabled(!enabled)
            .accessibilityIdentifier(identifier)
        }
    }
}
