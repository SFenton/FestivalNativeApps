#if os(iOS)
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Sheet page

/// The Notifications sheet (``NotificationsSheet``), the native port of the web's
/// `MobileNotificationsModal`: a New / Older list of rows. Tapping a row marks it seen and,
/// when it has a destination, places its page on the presenting tab's stack (through `openRoute`)
/// and dismisses the sheet. Rows are decorated like the SwiftUI rows: media rail, marquee
/// title, bold-run message, colour-coded flag chips and the unread dot / chevron column.
@MainActor
final class UKNotificationsViewController:
    UIViewController, UICollectionViewDelegate, UKModalScrollProviding, UKScrollReflowSource {
    private enum Section: Hashable { case new, older, allRead }
    private struct AppliedRows: Equatable {
        let notifications: [AppNotification]
        let unreadIDs: Set<String>
        let hasNew: Bool
    }

    private let session: FestivalSession
    private let openRoute: (AppRoute, UIViewController) -> Void
    private var center: NotificationsCenter { session.notificationsCenter }
    private var collection: UKPinnedFadeCollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, String>!
    private var stateView: UIView?
    private let observations = UKObservationBag()
    private var edgeSettings: UKAccessibilityObserver?
    private var opening = false
    private var shownKey: String?
    private var sessionUnread: Set<String>?
    nonisolated(unsafe) private var settingsObserver: NSObjectProtocol?
    private var notificationsByID: [String: AppNotification] = [:]
    private var unread: Set<String> = []
    private var reuseIdentifiers = UKIdentityReusePool<String>(
        identifierPrefix: "UKNotificationCell", capacity: 60
    )
    private var startsAtCoverPinLine = false
    private var needsVisibleEntrance = false
    private var tracksVisibility = false
    private var reportedThisOpen: Set<String> = []
    private var pendingSeen: Set<String> = []
    private var flushTask: Task<Void, Never>?
    private var appliedRows: AppliedRows?

    var ukModalScrollView: UIScrollView? { collection }

    /// Creates the page.
    ///
    /// - Parameters:
    ///   - session: The shared session.
    ///   - openRoute: Dismisses the presented sheet and opens a route on its presenting tab.
    init(session: FestivalSession, openRoute: @escaping (AppRoute, UIViewController) -> Void) {
        self.session = session
        self.openRoute = openRoute
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        flushTask?.cancel()
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
    }

    /// The sheet for the shell's bell.
    ///
    /// - Parameters:
    ///   - session: The shared session.
    ///   - openRoute: Dismisses the presented sheet and opens a tapped row's page.
    /// - Returns: The sheet's navigation controller.
    static func makeSheet(
        session: FestivalSession, openRoute: @escaping (AppRoute, UIViewController) -> Void
    ) -> UKSheetNavigationController {
        UKSheet.make(
            UKNotificationsViewController(session: session, openRoute: openRoute), title: "Notifications",
            closeIdentifier: "fst.notifications.close", size: .large
        )
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        let layout = UICollectionViewCompositionalLayout { [weak self] index, environment in
            var list = UICollectionLayoutListConfiguration(appearance: .plain)
            list.backgroundColor = .clear
            list.showsSeparators = false
            let section = self?.dataSource?.sectionIdentifier(for: index)
            list.headerMode = section == .allRead ? .none : .supplementary
            if section == .new, self?.startsAtCoverPinLine == true {
                list.headerTopPadding = 0
            }
            let layoutSection = NSCollectionLayoutSection.list(
                using: list, layoutEnvironment: environment
            )
            layoutSection.boundarySupplementaryItems
                .filter { $0.elementKind == UICollectionView.elementKindSectionHeader }
                .forEach(UKModalSectionHeader.pin)
            return layoutSection
        }
        collection = UKPinnedFadeCollectionView(frame: .zero, collectionViewLayout: layout)
        collection.didLayOutRows = { [weak self] in
            self?.collection.ukScrollReflowLayoutDidFinish()
            self?.updatePinnedRows()
            self?.collectObservedRows()
        }
        if #available(iOS 26.0, *) { collection.topEdgeEffect.isHidden = true }
        collection.backgroundColor = .clear
        collection.alwaysBounceHorizontal = false
        collection.delegate = self
        collection.translatesAutoresizingMaskIntoConstraints = false
        collection.accessibilityIdentifier = "fst.notifications.list"
        view.addSubview(collection)
        ukRegisterScrollReflow(collection, source: self)
        NSLayoutConstraint.activate([
            collection.leadingAnchor.constraint(equalTo: view.leadingAnchor), collection.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collection.topAnchor.constraint(equalTo: view.topAnchor), collection.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        reuseIdentifiers.allIdentifiers.forEach {
            collection.register(UKNotificationCell.self, forCellWithReuseIdentifier: $0)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collection) { [unowned self] collection, indexPath, id in
            let identifier = reuseIdentifiers.identifier(for: id)
            let cell = collection.dequeueReusableCell(
                withReuseIdentifier: identifier, for: indexPath
            ) as! UKNotificationCell
            guard let notification = notificationsByID[id] else { return cell }
            cell.configure(
                notification: notification,
                isUnread: unread.contains(id),
                session: session,
                traits: collection.traitCollection
            ) { [weak self] in
                Task { await self?.open(notification) }
            }
            return cell
        }
        let header = UICollectionView.SupplementaryRegistration<UKModalSectionHeader>(elementKind: UICollectionView.elementKindSectionHeader) {
            [unowned self] view, _, indexPath in
            let section = dataSource.snapshot().sectionIdentifiers[indexPath.section]
            view.configure(
                title: section == .new ? "New" : "Older",
                identifier: nil, isFirst: section == .new, lines: 1
            )
        }
        dataSource.supplementaryViewProvider = { collection, _, indexPath in
            collection.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
        settingsObserver = NotificationCenter.default.addObserver(forName: UKSettings.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.center.setExperimentalRanks(UserDefaults.standard.object(forKey: ExperimentalRanks.storageKey) as? Bool ?? ExperimentalRanks.defaultValue)
            }
        }
        edgeSettings = UKAccessibilityObserver { [weak self] in self?.updatePinnedRows() }
        center.setExperimentalRanks(UserDefaults.standard.object(forKey: ExperimentalRanks.storageKey) as? Bool ?? ExperimentalRanks.defaultValue)
        observations.observe { [weak self] in self?.render() }
        Task { await center.refresh(session: session) }
    }

    /// Captures the leading visible notification for a fold reflow.
    ///
    /// - Parameter scrollView: The registered Notifications collection.
    /// - Returns: A stable notification anchor and its viewport offset.
    func ukScrollReflowPosition(in scrollView: UIScrollView) -> UKScrollReflowPosition? {
        guard let collection = scrollView as? UICollectionView else { return nil }
        let top = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        let bottom = top + scrollView.bounds.height
            - scrollView.adjustedContentInset.top - scrollView.adjustedContentInset.bottom
        let visible = collection.indexPathsForVisibleItems.compactMap {
            indexPath -> (String, CGRect)? in
            guard let id = dataSource.itemIdentifier(for: indexPath),
                  let frame = collection.layoutAttributesForItem(at: indexPath)?.frame,
                  frame.maxY > top, frame.minY < bottom else { return nil }
            return ("notification:\(id)", frame)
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

    /// Resolves a previously captured notification after reflow.
    ///
    /// - Parameters:
    ///   - anchor: The captured notification.
    ///   - scrollView: The registered Notifications collection.
    /// - Returns: The current content frame, or `nil` after the row was removed.
    func ukScrollReflowFrame(
        for anchor: UKScrollReflowAnchor, in scrollView: UIScrollView
    ) -> CGRect? {
        guard let collection = scrollView as? UICollectionView,
              let id = dataSource.snapshot().itemIdentifiers.first(where: {
                  anchor.identifier == "notification:\($0)"
              }),
              let indexPath = dataSource.indexPath(for: id) else { return nil }
        return collection.layoutAttributesForItem(at: indexPath)?.frame
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        let layout = ukWindowLayout
        let startsAtPinLine = layout.pose == .folded && layout.sectionChrome.isVerticalBar
        if startsAtCoverPinLine != startsAtPinLine {
            startsAtCoverPinLine = startsAtPinLine
            collection.collectionViewLayout.invalidateLayout()
        }
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        if needsVisibleEntrance {
            needsVisibleEntrance = false
            if !collection.isHidden { fadeInRows() }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        tracksVisibility = true
        reportedThisOpen = []
        collectObservedRows()
        scheduleSeenFlush()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        tracksVisibility = false
        flushTask?.cancel()
        if isBeingDismissed || navigationController?.isBeingDismissed == true {
            markVisibleNotificationsSeen()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        tracksVisibility = false
        flushTask?.cancel()
        if isBeingDismissed || navigationController?.isBeingDismissed == true {
            markVisibleNotificationsSeen()
        }
    }

    // MARK: Rendering

    private func render() {
        let hasPlayer = session.selectedPlayer != nil
        let state = center.state
        let notifications = center.notifications
        let isGenerated = center.isGenerated
        let issue: ServiceIssue? = { if case let .failed(issue) = state { issue } else { nil } }()
        let key: String
        if !hasPlayer { key = "no-player" } else {
            switch state {
            case .idle, .loading: key = "loading"
            case .failed: key = "failed-\(issue.map { "\($0)" } ?? "")"
            case .loaded: key = notifications.isEmpty ? "empty-\(isGenerated)" : "list"
            }
        }
        if key != shownKey {
            shownKey = key
            appliedRows = nil
            stateView?.removeFromSuperview()
            stateView = nil
            collection.isHidden = false
            if !hasPlayer {
                show(UKEmptyStateView(
                    "Choose a Profile", systemImage: "person.crop.circle", subtitle: "Select a profile to see your notifications.",
                    identifier: "fst.notifications.no-player"
                ))
            } else {
                switch state {
                case .idle, .loading:
                    let loading = UKLoadingView(accessibilityLabel: "Loading Notifications", placement: .fill)
                    loading.hingeProvider = nil
                    show(loading)
                case let .failed(failure):
                    show(UKServiceStatusView(failure, title: "Notifications unavailable") { [weak self] in
                        guard let self else { return }
                        Task { await self.center.refresh(session: self.session) }
                    })
                case .loaded:
                    if notifications.isEmpty {
                        show(UKEmptyStateView(
                            "No notifications available", systemImage: "bell.slash",
                            subtitle: isGenerated
                                ? "Notifications will appear here when new high scores are set or global ranks improve. "
                                    + "Set new high scores and compete with friends to see them!"
                                : "Notifications may appear here after the next leaderboard update. Set new high scores "
                                    + "and compete with friends to see them!",
                            identifier: "fst.notifications.empty"
                        ))
                    }
                }
            }
        }
        guard hasPlayer, case .loaded = state, !notifications.isEmpty else { return }
        if sessionUnread == nil { sessionUnread = center.unreadIds }
        sessionUnread?.formUnion(center.unreadIds)
        let unreadIDs = sessionUnread ?? center.unreadIds
        let new = notifications.filter { unreadIDs.contains($0.id) }.map(\.id)
        let older = notifications.filter { !unreadIDs.contains($0.id) }.map(\.id)
        let nextRows = AppliedRows(
            notifications: notifications, unreadIDs: unreadIDs, hasNew: !new.isEmpty
        )
        guard appliedRows != nextRows else { return }
        appliedRows = nextRows
        notificationsByID = Dictionary(
            notifications.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
        )
        unread = unreadIDs
        var snapshot = NSDiffableDataSourceSnapshot<Section, String>()
        if !new.isEmpty {
            snapshot.appendSections([.new])
            snapshot.appendItems(new, toSection: .new)
        }
        if !older.isEmpty {
            let section: Section = new.isEmpty ? .allRead : .older
            snapshot.appendSections([section])
            snapshot.appendItems(older, toSection: section)
        }
        snapshot.itemIdentifiers.forEach { _ = reuseIdentifiers.identifier(for: $0) }
        let existing = Set(dataSource.snapshot().itemIdentifiers)
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter(existing.contains))
        dataSource.apply(snapshot, animatingDifferences: false)
        if existing.isEmpty {
            if view.window == nil { needsVisibleEntrance = true }
            else { fadeInRows() }
        }
    }

    private func updatePinnedRows() {
        guard !collection.isHidden else { return }
        UKPinnedRowFade.update(in: collection)
    }

    private func show(_ state: UIView) {
        collection.isHidden = true
        state.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(state)
        let body = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            state.leadingAnchor.constraint(equalTo: body.leadingAnchor), state.trailingAnchor.constraint(equalTo: body.trailingAnchor),
            state.topAnchor.constraint(equalTo: body.topAnchor), state.bottomAnchor.constraint(equalTo: body.bottomAnchor),
        ])
        stateView = state
    }

    /// The first reveal's stagger (operator batch 7): rows fade in once, not when rebuilt.
    private func fadeInRows() {
        collection.layoutIfNeeded()
        let cells = collection.visibleCells.sorted { $0.frame.minY < $1.frame.minY }
        let stagger = FestivalStagger(visibleCount: cells.count)
        for (index, cell) in cells.enumerated() {
            UKFadeIn.fadeIn(cell, staggerIndex: index, stagger: stagger)
        }
    }

    /// Collects the unread rows meeting the visibility threshold without mutating state.
    private func collectObservedRows() {
        guard tracksVisibility, !collection.isHidden, view.window != nil else { return }
        let candidates = center.unreadIds
            .subtracting(reportedThisOpen)
            .subtracting(pendingSeen)
        guard !candidates.isEmpty else { return }
        var viewport = collection.bounds
        viewport.origin.y += collection.adjustedContentInset.top
        viewport.size.height -= collection.adjustedContentInset.top
            + collection.adjustedContentInset.bottom
        guard viewport.height > 0 else { return }
        let rows = collection.indexPathsForVisibleItems.compactMap {
            indexPath -> (id: String, frame: CGRect)? in
            guard let id = dataSource.itemIdentifier(for: indexPath),
                  let frame = collection.layoutAttributesForItem(at: indexPath)?.frame else {
                return nil
            }
            return (id, frame)
        }
        let observed = NotificationSeenVisibility.observed(
            rows: rows, viewport: viewport, candidates: candidates
        )
        guard !observed.isEmpty else { return }
        pendingSeen.formUnion(observed)
        reportedThisOpen.formUnion(observed)
        if !collection.isTracking, !collection.isDecelerating {
            scheduleSeenFlush()
        }
    }

    /// Debounces one persistence write after scrolling settles.
    private func scheduleSeenFlush() {
        flushTask?.cancel()
        flushTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            self?.flushSeen()
        }
    }

    /// Persists the rows collected since the previous scroll-idle boundary.
    private func flushSeen() {
        guard !pendingSeen.isEmpty else { return }
        center.markSeen(pendingSeen)
        pendingSeen.removeAll()
    }

    /// Marks the loaded rows seen while the badge can still update during dismissal.
    private func markVisibleNotificationsSeen() {
        center.markSeen(center.notifications.map(\.id))
    }

    // MARK: Opening

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let id = dataSource.itemIdentifier(for: indexPath), let notification = notificationsByID[id] else { return }
        Task { await open(notification) }
    }

    /// Mark the tapped row seen; when it has a destination, place that page in the app and
    /// dismiss the sheet. A row without a destination, or whose song is gone, keeps it open.
    private func open(_ notification: AppNotification) async {
        center.markSeen([notification.id])
        reportedThisOpen.insert(notification.id)
        guard !opening else { return }
        opening = true
        defer { opening = false }
        let session = session
        guard let route = await NotificationRoute.resolve(
            notification.destination, song: { try await session.song(songId: $0) }
        ) else { return }
        openRoute(route, navigationController ?? self)
    }

    func scrollViewDidEndDragging(
        _ scrollView: UIScrollView, willDecelerate decelerate: Bool
    ) {
        if !decelerate { scheduleSeenFlush() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        scheduleSeenFlush()
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        scheduleSeenFlush()
    }

    func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
        scheduleSeenFlush()
    }

    #if DEBUG
    /// Flushes collected row IDs immediately for a hosted test.
    func flushPendingSeenForTesting() {
        flushTask?.cancel()
        flushSeen()
    }

    /// Unpersisted row IDs collected by the visibility tracker.
    var pendingSeenForTesting: Set<String> { pendingSeen }

    /// Collects the current visible rows immediately for a hosted test.
    func collectObservedRowsForTesting() {
        collection.setNeedsLayout()
        collection.layoutIfNeeded()
        collectObservedRows()
    }

    /// Stable item IDs in the currently applied rendered snapshot.
    var renderedItemIDsForTesting: [String] {
        dataSource.snapshot().itemIdentifiers
    }
    #endif
}

// MARK: - Row

/// One notification row (``NotificationRow``): a leading media rail, the title, the message
/// with bold runs, flag chips, and the trailing unread dot / chevron column. The row reads as
/// one element, "title. message", followed by the flag labels.
@MainActor
final class UKNotificationCell: UKSelfSizingCell, UKBindingKeyed, UKPinnedFadeRow {
    private enum Layout {
        static let horizontalInset: CGFloat = 16
        static let verticalInset: CGFloat = 21 // SwiftUI row padding (6) plus the plain List's inset (15).
        static let spacing: CGFloat = 10
        static let railWidth: CGFloat = 64
        static let actionWidth: CGFloat = 20
        static let unreadDiameter: CGFloat = 9 + 2 // Include the outward half of the 2 pt stroke.
    }

    struct BindingKey: Equatable {
        let notification: AppNotification
        let isUnread: Bool
        let session: ObjectIdentifier
        let traits: UKRenderedTraitInputs
    }

    /// Web `UNREAD_DOT_COLOR` (#FACC15).
    static let unreadDot = UIColor(red: 250 / 255, green: 204 / 255, blue: 21 / 255, alpha: 1)
    private let rail = UIView()
    private let title = UKRowLabel("", font: UKFont.font(.headline, weight: nil))
    private let message = UKLabel(style: .subheadline)
    private let flags = UKNotificationFlagsView()
    private let texts = UIStackView()
    private let chevron = UIImageView(image: UIImage(systemName: "chevron.forward"))
    private let dot = UIView()
    private let trailing = UIView()
    private var railContent: UIView?
    private lazy var edgeFade = UKPinnedHeaderEdgeFade(maskedView: contentView)
    private var hiddenInCut = false
    private let proxy = UKRowAccessibilityView()
    private var proxyLabel = ""
    private var proxyID = ""
    private var railMedia: NotificationMedia?
    private var railSession: ObjectIdentifier?
    var ukLastBindingKey: BindingKey?
    private var boundSession: FestivalSession?
    #if DEBUG
    private var debugHasFitted = false
    private var debugFittedSize: CGSize?
    private var debugOverflowCheckScheduled = false
    #endif

    #if DEBUG
    private(set) var debugFullConfigureCount = 0
    private(set) var debugRailReplacementCount = 0
    var debugRailContent: UIView? { railContent }
    var debugUnreadDotIsHidden: Bool { dot.isHidden }
    #endif

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        [title, message, flags].forEach(texts.addArrangedSubview)
        texts.axis = .vertical
        texts.spacing = 4
        title.keepsVerticalSize = true
        message.lineBreakStrategy = []
        let spacer = UIView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        let row = UIStackView(arrangedSubviews: [rail, texts, spacer, trailing])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Layout.spacing
        row.translatesAutoresizingMaskIntoConstraints = false
        row.accessibilityElementsHidden = true
        contentView.addSubview(row)
        Self.fitHorizontally(row, in: contentView)
        rail.translatesAutoresizingMaskIntoConstraints = false
        trailing.translatesAutoresizingMaskIntoConstraints = false
        chevron.tintColor = BrandUIColors.textPrimary.withAlphaComponent(0.72)
        chevron.preferredSymbolConfiguration = UIImage.SymbolConfiguration(font: UKFont.font(.body, weight: .semibold))
        chevron.translatesAutoresizingMaskIntoConstraints = false
        dot.backgroundColor = Self.unreadDot
        dot.layer.cornerRadius = Layout.unreadDiameter / 2
        dot.layer.borderWidth = 2
        dot.layer.borderColor = BrandUIColors.surfaceSubtle.cgColor
        dot.translatesAutoresizingMaskIntoConstraints = false
        trailing.addSubview(chevron)
        trailing.addSubview(dot)
        NSLayoutConstraint.activate([
            rail.widthAnchor.constraint(equalToConstant: Layout.railWidth),
            rail.heightAnchor.constraint(greaterThanOrEqualToConstant: 64),
            spacer.widthAnchor.constraint(equalToConstant: 0),
            trailing.widthAnchor.constraint(equalToConstant: Layout.actionWidth),
            chevron.centerXAnchor.constraint(equalTo: trailing.centerXAnchor), chevron.centerYAnchor.constraint(equalTo: trailing.centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: Layout.unreadDiameter),
            dot.heightAnchor.constraint(equalToConstant: Layout.unreadDiameter),
            dot.centerXAnchor.constraint(equalTo: trailing.centerXAnchor), dot.centerYAnchor.constraint(equalTo: trailing.centerYAnchor, constant: -24),
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Layout.verticalInset),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Layout.verticalInset),
        ])
        UKPinnedHeaderEdgeFade.addSeparator(to: contentView, leading: texts.leadingAnchor, trailing: row.trailingAnchor)
        isAccessibilityElement = false
        contentView.addSubview(proxy)
        // The row reads as the one proxy button; its title, message and chips are not separate stops.
        accessibilityElements = [proxy]
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
            (cell: UKNotificationCell, _) in
            cell.rebindForTraitChange()
        }
    }

    override func layoutSubviews() {
        flags.availableWidth = Self.textColumnWidth(
            cellWidth: bounds.width,
            safeAreaInsets: resolvedSafeAreaInsets,
            trailingVisible: !trailing.isHidden
        )
        super.layoutSubviews()
        #if DEBUG
        if UIKitLayoutCostProbe.isEnabled,
           !debugOverflowCheckScheduled,
           let debugFittedSize,
           abs(bounds.width - debugFittedSize.width) <= 0.5,
           abs(bounds.height - debugFittedSize.height) <= 0.5,
           title.bounds.height + 0.5 < title.font.lineHeight {
            debugOverflowCheckScheduled = true
            Task { @MainActor [weak self] in
                await Task.yield()
                guard let self else { return }
                self.debugOverflowCheckScheduled = false
                guard UIKitLayoutCostProbe.isEnabled,
                      self.window != nil,
                      self.debugFittedSize == debugFittedSize,
                      abs(self.bounds.width - debugFittedSize.width) <= 0.5,
                      abs(self.bounds.height - debugFittedSize.height) <= 0.5,
                      self.title.bounds.height + 0.5 < self.title.font.lineHeight else { return }
                UIKitLayoutCostProbe.record(.notificationContentOverflow)
            }
        }
        #endif
        edgeFade.layout()
        layoutProxy()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Fits sheet content inside either the normal List padding or the wider
    /// safe-area inset, without adding both on the Duo Close rail.
    ///
    /// - Parameters:
    ///   - content: The header label or row body.
    ///   - host: Its full-width supplementary view or cell content view.
    static func fitHorizontally(_ content: UIView, in host: UIView) {
        let safe = host.safeAreaLayoutGuide
        let leading = content.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: Layout.horizontalInset)
        let trailing = content.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -Layout.horizontalInset)
        [leading, trailing].forEach { $0.priority = .defaultHigh }
        NSLayoutConstraint.activate([
            leading, trailing,
            content.leadingAnchor.constraint(greaterThanOrEqualTo: host.leadingAnchor, constant: Layout.horizontalInset),
            content.trailingAnchor.constraint(lessThanOrEqualTo: host.trailingAnchor, constant: -Layout.horizontalInset),
            content.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor),
            content.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor),
        ])
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        edgeFade.updateRow(top: 0, edge: nil, depth: 0)
        hiddenInCut = false
        proxy.onActivate = nil
        #if DEBUG
        debugFittedSize = nil
        #endif
        layoutProxy()
    }

    /// Binds a notification.
    ///
    /// - Parameters:
    ///   - notification: Rendered notification.
    ///   - isUnread: Whether the row is in the session unread set.
    ///   - session: Shared account and artwork session.
    ///   - traits: The owning collection's traits, or the cell's traits for direct tests.
    ///   - open: Row accessibility action.
    func configure(
        notification: AppNotification,
        isUnread: Bool,
        session: FestivalSession,
        traits: UITraitCollection? = nil,
        open: @escaping () -> Void
    ) {
        let renderedTraits = traits ?? traitCollection
        let key = BindingKey(
            notification: notification,
            isUnread: isUnread,
            session: ObjectIdentifier(session),
            traits: UKRenderedTraitInputs(renderedTraits)
        )
        proxy.onActivate = open
        boundSession = session
        guard ukBindingDidChange(key) else { return }
        #if DEBUG
        debugFittedSize = nil
        debugFullConfigureCount += 1
        #endif
        renderedTraits.performAsCurrent {
            title.text = notification.title
            title.useWrappingForLayout(UKFont.isAccessibilitySize(renderedTraits))
            message.attributedText = Self.message(
                notification.messageParts, traits: renderedTraits
            )
            flags.configure(notification: notification, traits: renderedTraits)
        }
        trailing.isHidden = !isUnread && notification.destination == nil
        chevron.isHidden = notification.destination == nil
        dot.isHidden = !isUnread
        setRail(notification.media, session: session)
        proxyLabel = NotificationRow.accessibilityLabel(notification)
        proxyID = "fst.notifications.row.\(notification.id)"
        setNeedsLayout()
    }

    private func rebindForTraitChange() {
        guard let bindingKey = ukLastBindingKey, let boundSession, let open = proxy.onActivate else { return }
        #if DEBUG
        let configureCount = debugFullConfigureCount
        #endif
        configure(
            notification: bindingKey.notification,
            isUnread: bindingKey.isUnread,
            session: boundSession,
            traits: traitCollection,
            open: open
        )
        #if DEBUG
        if debugHasFitted, debugFullConfigureCount != configureCount {
            UIKitLayoutCostProbe.record(.notificationPostFitRebind)
        }
        #endif
    }

    /// Fades the row beneath the heading and skips wholly covered stops.
    func updateFade(frame: CGRect, edge: CGFloat, visibleTop: CGFloat, fadeDepth: CGFloat) {
        edgeFade.updateRow(top: frame.minY, edge: edge, depth: fadeDepth)
        let hidden = PinnedHeaderEdgeFade.hiddenInCut(
            rowTop: frame.minY, rowHeight: frame.height, edge: edge, visibleTop: visibleTop
        )
        if hiddenInCut != hidden {
            hiddenInCut = hidden
            layoutProxy()
        }
    }

    #if DEBUG
    /// Number of Core Animation writes issued by the row fade.
    var debugSectionFadeLayerWriteCount: Int { edgeFade.debugLayerWriteCount }
    /// The title column used to verify measured and laid-out widths.
    var debugTextColumn: UIStackView { texts }
    #endif

    private func layoutProxy() {
        proxy.set(identifier: proxyID, label: proxyLabel, traits: .button,
                  frame: contentView.bounds, exposed: !hiddenInCut)
    }

    private func setRail(_ media: NotificationMedia, session: FestivalSession) {
        let sessionID = ObjectIdentifier(session)
        guard railMedia != media || railSession != sessionID else { return }
        railContent?.removeFromSuperview()
        let content: UIView
        switch media {
        case let .song(albumArt):
            let art = UKArtworkTileView(size: 54)
            art.configure(raw: albumArt, session: session)
            content = art
        case let .songInstrumentGrid(albumArt, instruments):
            let art = UKArtworkTileView(size: 44)
            art.configure(raw: albumArt, session: session)
            let stack = UIStackView(arrangedSubviews: [art, Self.iconGrid(instruments)])
            stack.axis = .vertical
            stack.alignment = .center
            stack.spacing = 4
            content = stack
        case let .soloInstrument(instrument):
            content = UKInstrumentIconView(instrument, size: 36)
        }
        content.isAccessibilityElement = false
        content.translatesAutoresizingMaskIntoConstraints = false
        rail.addSubview(content)
        NSLayoutConstraint.activate([
            content.centerXAnchor.constraint(equalTo: rail.centerXAnchor),
            content.centerYAnchor.constraint(equalTo: rail.centerYAnchor),
            rail.heightAnchor.constraint(greaterThanOrEqualTo: content.heightAnchor),
        ])
        railContent = content
        railMedia = media
        railSession = sessionID
        #if DEBUG
        debugRailReplacementCount += 1
        #endif
    }

    private static func iconGrid(_ instruments: [Instrument]) -> UIView {
        let rows = stride(from: 0, to: instruments.count, by: 2).map { Array(instruments[$0..<min($0 + 2, instruments.count)]) }
        let grid = UIStackView()
        grid.axis = .vertical
        grid.alignment = .leading
        grid.spacing = 3
        for pair in rows {
            let line = UIStackView(arrangedSubviews: pair.map { UKInstrumentIconView($0, size: 18, hidesFromAccessibility: true) })
            line.axis = .horizontal
            line.spacing = 3
            if pair.count == 1 {
                let spacer = UIView()
                spacer.widthAnchor.constraint(equalToConstant: 18).isActive = true
                line.addArrangedSubview(spacer)
            }
            grid.addArrangedSubview(line)
        }
        return grid
    }

    /// Builds the message with Dynamic Type fonts and the SwiftUI text's interline spacing.
    ///
    /// - Parameters:
    ///   - parts: Plain and emphasized runs from `NotificationText`.
    ///   - traits: The message label's content-size traits.
    /// - Returns: The styled message.
    static func message(_ parts: [NotificationMessagePart], traits: UITraitCollection) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let body = UKFont.preferredFont(.subheadline)
        let bold = UKFont.preferredFont(.subheadline, bold: true)
        let paragraph = UKFont.isAccessibilitySize(traits)
            ? NSParagraphStyle.default
            : UKFont.swiftUILeading(.subheadline, traits: traits)
        for part in parts {
            result.append(NSAttributedString(string: part.text, attributes: [
                .font: part.emphasis ? bold : body, .foregroundColor: BrandUIColors.textPrimary, .paragraphStyle: paragraph,
            ]))
        }
        return result
    }

    override var fittingHeightScale: CGFloat { max(1, traitCollection.displayScale) }

    /// Computes the width available to the row's title, message and chip flows.
    ///
    /// - Parameters:
    ///   - cellWidth: Proposed row width.
    ///   - safeAreaInsets: The row content view's resolved safe-area insets.
    ///   - trailingVisible: Whether the unread/chevron column is visible.
    /// - Returns: The width Auto Layout gives the text stack.
    static func textColumnWidth(
        cellWidth: CGFloat, safeAreaInsets: UIEdgeInsets, trailingVisible: Bool
    ) -> CGFloat {
        let padding = max(Layout.horizontalInset, safeAreaInsets.left)
            + max(Layout.horizontalInset, safeAreaInsets.right)
        let action = trailingVisible ? Layout.actionWidth + Layout.spacing : 0
        return max(
            0,
            cellWidth - padding - Layout.railWidth - Layout.spacing * 2 - action
        )
    }

    private var resolvedSafeAreaInsets: UIEdgeInsets {
        let owned = safeAreaInsets
        let content = contentView.safeAreaInsets
        return UIEdgeInsets(
            top: max(owned.top, content.top),
            left: max(owned.left, content.left),
            bottom: max(owned.bottom, content.bottom),
            right: max(owned.right, content.right)
        )
    }

    override func preferredLayoutAttributesFitting(_ layoutAttributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        #if DEBUG
        debugFittedSize = nil
        #endif
        flags.availableWidth = Self.textColumnWidth(
            cellWidth: layoutAttributes.size.width,
            safeAreaInsets: resolvedSafeAreaInsets,
            trailingVisible: !trailing.isHidden
        )
        let fitted = super.preferredLayoutAttributesFitting(layoutAttributes)
        #if DEBUG
        debugHasFitted = true
        debugFittedSize = fitted.size
        #endif
        return fitted
    }
}

// MARK: - Flags

/// Web `NotificationFlags`: per-instrument flag lines for multi-chart rows, else one wrapping
/// line of chips.
@MainActor
final class UKNotificationFlagsView: UIStackView {
    /// The width the chips wrap to; set before measuring a row.
    var availableWidth: CGFloat = 0 {
        didSet { if availableWidth != oldValue { flows.forEach { $0.availableWidth = flowWidth($0) } } }
    }
    private var flows: [UKChipFlowView] = []
    private var iconWidth: [ObjectIdentifier: CGFloat] = [:]
    private var groups: [NotificationFlagGroup] = []
    private var kinds: [NotificationFlagKind] = []
    private var measuredSize: UIContentSizeCategory?

    #if DEBUG
    /// Flows used by hosted chip-geometry assertions.
    var debugFlows: [UKChipFlowView] { flows }
    #endif

    init() {
        super.init(frame: .zero)
        axis = .vertical
        spacing = 4
        translatesAutoresizingMaskIntoConstraints = false
        setContentCompressionResistancePriority(.required, for: .vertical)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func flowWidth(_ flow: UKChipFlowView) -> CGFloat {
        max(0, availableWidth - (iconWidth[ObjectIdentifier(flow)] ?? 0))
    }

    /// Binds a notification's flags.
    ///
    /// - Parameters:
    ///   - notification: Rendered notification.
    ///   - traits: Resolved traits from the owning collection.
    func configure(notification: AppNotification, traits: UITraitCollection) {
        let nextKinds = notification.flagGroups.isEmpty ? notification.flags : []
        guard measuredSize != traits.preferredContentSizeCategory
                || groups != notification.flagGroups || kinds != nextKinds else { return }
        groups = notification.flagGroups
        kinds = nextKinds
        rebuildFlags(traits: traits)
    }

    private func rebuildFlags(traits: UITraitCollection) {
        measuredSize = traits.preferredContentSizeCategory
        arrangedSubviews.forEach { $0.removeFromSuperview() }
        flows = []
        iconWidth = [:]
        traits.performAsCurrent {
            if !groups.isEmpty {
                for group in groups {
                    let icon = UKInstrumentIconView(
                        group.instrument, size: 20, hidesFromAccessibility: true
                    )
                    icon.setContentHuggingPriority(.required, for: .horizontal)
                    let flow = UKChipFlowView(kinds: group.flags, traits: traits)
                    iconWidth[ObjectIdentifier(flow)] = 24
                    let line = UIStackView(arrangedSubviews: [icon, flow])
                    line.axis = .horizontal
                    line.alignment = .center
                    line.spacing = 4
                    line.setContentCompressionResistancePriority(.required, for: .vertical)
                    addArrangedSubview(line)
                    flows.append(flow)
                }
            } else if !kinds.isEmpty {
                let flow = UKChipFlowView(kinds: kinds, traits: traits)
                addArrangedSubview(flow)
                flows.append(flow)
            }
            isHidden = arrangedSubviews.isEmpty
            flows.forEach { $0.availableWidth = flowWidth($0) }
        }
    }
}

/// Wraps chips onto as many lines as the width needs (``NotificationChipFlow``).
@MainActor
final class UKChipFlowView: UIView {
    private let chips: [UIView]
    private var sizes: [CGSize]
    private var arrangedWidth: CGFloat = 0
    private var measuredSize: UIContentSizeCategory
    private var heightConstraint: NSLayoutConstraint?
    /// A pre-layout width hint; layout replaces it with the laid-out width.
    var availableWidth: CGFloat = 0 {
        didSet {
            guard abs(availableWidth - oldValue) > 0.5 else { return }
            arrangedWidth = availableWidth
            updateMeasuredHeight()
        }
    }

    /// Creates the flow.
    ///
    /// - Parameters:
    ///   - kinds: The chips, in order.
    ///   - traits: Traits used to measure the chip labels.
    init(kinds: [NotificationFlagKind], traits: UITraitCollection) {
        var measuredChips: [UIView] = []
        traits.performAsCurrent { measuredChips = kinds.map(Self.chip) }
        chips = measuredChips
        sizes = []
        measuredSize = traits.preferredContentSizeCategory
        super.init(frame: .zero)
        setContentCompressionResistancePriority(.required, for: .vertical)
        setContentHuggingPriority(.required, for: .vertical)
        let measuredHeight = heightAnchor.constraint(equalToConstant: 0)
        measuredHeight.isActive = true
        heightConstraint = measuredHeight
        traits.performAsCurrent {
            sizes = chips.map { $0.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize) }
        }
        translatesAutoresizingMaskIntoConstraints = false
        chips.forEach(addSubview)
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (flow: UKChipFlowView, _) in
            flow.remeasureForTraits()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private static func chip(_ kind: NotificationFlagKind) -> UIView {
        let label = UKLabel(kind.label, style: .caption1, weight: .semibold, lines: 1)
        let view = UIView()
        let hex = NotificationFlagChip.hex(kind)
        view.backgroundColor = UIColor(
            red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1
        )
        view.layer.cornerRadius = 8
        view.layer.cornerCurve = .continuous
        view.layer.borderWidth = NotificationFlagChip.outlineWidth
        view.layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 6), label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -6),
            label.topAnchor.constraint(equalTo: view.topAnchor, constant: 4), label.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -4),
        ])
        return view
    }

    private func frames(width: CGFloat) -> [CGRect] {
        NotificationChipFlow.arrange(sizes, width: width, spacing: 4)
    }

    private func updateMeasuredHeight() {
        let width = arrangedWidth > 0 ? arrangedWidth : .infinity
        let height = frames(width: width).map(\.maxY).max() ?? 0
        if abs((heightConstraint?.constant ?? 0) - height) > 0.5 {
            heightConstraint?.constant = height
            invalidateIntrinsicContentSize()
        }
    }

    override var intrinsicContentSize: CGSize {
        let width = arrangedWidth > 0 ? arrangedWidth : .infinity
        let height = frames(width: width).map(\.maxY).max() ?? 0
        return CGSize(width: UIView.noIntrinsicMetric, height: height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width > 0 ? bounds.width : arrangedWidth
        if bounds.width > 0, abs(arrangedWidth - bounds.width) > 0.5 {
            #if DEBUG
            if availableWidth > 0, UIKitLayoutCostProbe.isEnabled {
                UIKitLayoutCostProbe.record(.notificationChipWidthMismatch)
            }
            #endif
            arrangedWidth = bounds.width
            updateMeasuredHeight()
        }
        let layoutWidth = arrangedWidth > 0 ? arrangedWidth : .infinity
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        for (chip, frame) in zip(chips, frames(width: width > 0 ? width : layoutWidth)) {
            chip.frame = rtl ? frame.offsetBy(dx: bounds.width - frame.minX * 2 - frame.width, dy: 0) : frame
        }
    }

    private func remeasureForTraits() {
        let category = traitCollection.preferredContentSizeCategory
        guard measuredSize != category else { return }
        measuredSize = category
        sizes = chips.map { $0.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize) }
        updateMeasuredHeight()
        setNeedsLayout()
    }

    #if DEBUG
    /// Laid-out chip frames, excluding labels inside the chip surfaces.
    var debugChipFrames: [CGRect] { chips.map(\.frame) }
    #endif
}
#endif
