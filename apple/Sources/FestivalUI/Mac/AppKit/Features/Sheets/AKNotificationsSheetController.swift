#if os(macOS)
import AppKit
import FestivalCore

// MARK: - Notifications

/// The shared, player-scoped feed in a native sheet; rows remain grouped until it closes.
@MainActor
final class AKNotificationsSheetController: AKSheetsController {
    private let table = AKSheetsTable()
    private let state = NSView()
    private let center: NotificationsCenter
    private var observation: AKObservation?
    private var request: Task<Void, Never>?
    private var opening = false
    private var account: String?
    private var unread: Set<String> = []
    private var loaded = false

    /// - Parameters:
    ///   - context: The one session and active navigator.
    ///   - center: The shared feed, or an isolated hosted-test store.
    init(context: AKContext, center: NotificationsCenter? = nil) {
        self.center = center ?? context.session.notificationsCenter
        super.init(
            heading: "Notifications", closeID: "fst.notifications.close",
            size: NSSize(width: 620, height: 680), context: context
        )
    }

    override func buildBody(in container: NSView) {
        table.translatesAutoresizingMaskIntoConstraints = false
        state.translatesAutoresizingMaskIntoConstraints = false
        table.pinsNotificationSections = true
        table.activated = { [weak self] row in
            guard case let .notification(notification, _, _) = row else { return }
            self?.openNotification(notification)
        }
        table.seen = { [weak self] ids in self?.center.markSeen(ids) }
        table.session = context.session
        AKLayout.pin(table, in: container)
        AKLayout.pin(state, in: container)
        onSheetClose = { [weak self] in
            guard let self else { return }
            self.center.markSeen(self.center.notifications.map(\.id))
        }
        render()
    }

    override func initialFocus() -> NSView? { table.isHidden ? closeButton : table.table }

    override func viewDidAppear() {
        super.viewDidAppear()
        observation = AKObservation(track: { [weak self] in
            guard let self else { return }
            let center = self.center
            _ = self.context.session.selectedPlayer
            _ = center.state
            _ = center.notifications
            _ = center.unreadIds
            _ = center.isGenerated
        }, apply: { [weak self] in self?.changed() })
        changed()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        observation?.cancel()
        request?.cancel()
    }

    private func changed() {
        let selection = context.session.selectedPlayer?.accountId
        if account != selection {
            account = selection
            loaded = false
            unread = []
            refresh()
        } else if center.state == .idle, selection != nil, !loaded {
            refresh()
        }
        if !loaded, center.state == .loaded {
            unread = center.unreadIds
            loaded = true
        }
        center.setExperimentalRanks(UserDefaults.standard.object(forKey: ExperimentalRanks.storageKey) as? Bool
            ?? ExperimentalRanks.defaultValue)
        render()
    }

    /// The phase observation updates the sheet, including when a retry completes.
    private func refresh() {
        request?.cancel()
        request = Task { @MainActor [session = context.session, center] in
            await center.refresh(session: session)
        }
    }

    private func render() {
        let status: AKStateView.State?
        if context.session.selectedPlayer == nil {
            status = .empty("Choose a Profile", "Select a profile to see your notifications.")
        } else {
            switch center.state {
            case .idle, .loading: status = .loading("Loading Notifications")
            case let .failed(issue): status = .failed(issue, "Notifications unavailable")
            case .loaded where center.notifications.isEmpty:
                status = .empty(
                    "No notifications available",
                    center.isGenerated
                        ? "Notifications will appear here when new high scores are set or global ranks improve. Set new high scores and compete with friends to see them!"
                        : "Notifications may appear here after the next leaderboard update. Set new high scores and compete with friends to see them!"
                )
            case .loaded: status = nil
            }
        }
        if let status {
            state.subviews.forEach { $0.removeFromSuperview() }
            let view = AKStateView(status, retry: {
                if case .failed = status { return { [weak self] in self?.refresh() } }
                return nil
            }())
            let id: String
            if context.session.selectedPlayer == nil { id = "fst.notifications.no-player" }
            else if case .failed = status { id = "fst.notifications.error" }
            else if case .loading = status { id = "fst.notifications.loading" }
            else { id = "fst.notifications.empty" }
            view.setAccessibilityIdentifier(id)
            if case .failed = status, let retry = view.subviews.compactMap({ $0 as? NSStackView }).first?
                .arrangedSubviews.compactMap({ $0 as? NSButton }).first {
                retry.setAccessibilityIdentifier("fst.notifications.retry")
            }
            AKLayout.pin(view, in: state)
            state.isHidden = false
            table.isHidden = true
            return
        }
        state.isHidden = true
        table.isHidden = false
        let new = center.notifications.filter { unread.contains($0.id) }
        let older = center.notifications.filter { !unread.contains($0.id) }
        var rows: [AKSheetsRow] = []
        if !new.isEmpty {
            rows.append(.header("New", "fst.notifications.new"))
            rows += new.map { .notification($0, unread.contains($0.id), "fst.notifications.row.\($0.id)") }
        }
        if !older.isEmpty {
            if !new.isEmpty { rows.append(.header("Older", "fst.notifications.older")) }
            rows += older.map { .notification($0, false, "fst.notifications.row.\($0.id)") }
        }
        table.setRows(rows)
    }

    private func openNotification(_ notification: AppNotification) {
        center.markSeen([notification.id])
        guard !opening, notification.destination != nil else { return }
        opening = true
        request?.cancel()
        request = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.opening = false }
            let route = await NotificationRoute.resolve(
                notification.destination, song: { [session = self.context.session] in try await session.song(songId: $0) }
            )
            guard !Task.isCancelled, let route else { return }
            self.open(route)
        }
    }
}
#endif
