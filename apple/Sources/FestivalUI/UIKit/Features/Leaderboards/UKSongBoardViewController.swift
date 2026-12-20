#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Song board base

/// What the Solo and band song leaderboards share (ports the common structure of
/// ``SoloLeaderboardScreen`` and ``SongBandLeaderboardContent``): the song's cover as the
/// backdrop, a scrolling song header (or the board's own title beside Song Detail in a
/// split), rows in the one group-card cell, the player's pinned footer and the pager over
/// the bottom edge, and the pinned bar title once the header scrolls away.
@MainActor
class UKSongBoardViewController: UIViewController, UKPageToolsProviding, UKBackgroundProviding {
    /// The screen's context.
    let context: UKContext
    /// The board's song.
    let song: Song
    /// Identifier prefix (`fst.song-leaderboard`).
    let idPrefix: String
    /// The list scaffold; the gate retains its frame while a page reloads.
    let boardView: UKBoardView
    private var titleSlot: UKPinnedTitleSlot?
    private var pinnedKey: String?
    /// The header has scrolled under the bar.
    private(set) var headerHidden = false
    /// Whether the gate shows its result (rows) rather than the spinner.
    var showsResult = true
    private var pager: UKRankingsPagerView?
    /// The pinned footer's measured height at the last render.
    private(set) var selectedRowHeight: CGFloat = 0
    var ukBackgroundMode: ArtworkBackgroundMode { .song(song.albumArt) }
    /// Space between two rows and above the pinned chrome.
    var rowGap: CGFloat { 8 }
    /// Inset above the first and below the last row of the group card.
    var rowInset: CGFloat { 4 }
    /// Bottom inset of the section holding the song header or split-pane title.
    var headerBottomInset: CGFloat { 8 }
    /// Space between the bar and the song header.
    let headerTopInset: CGFloat = 20
    /// The session.
    var session: FestivalSession { context.session }
    private let observations = UKObservationBag()
    private var pageTopScrollEdge: UKScrollEdge?
    nonisolated(unsafe) private var settingsObserver: NSObjectProtocol?

    init(
        context: UKContext, song: Song, idPrefix: String, spinnerLabel: String, spinnerIdentifier: String,
        initiallyLoading: Bool = true
    ) {
        self.context = context
        self.song = song
        self.idPrefix = idPrefix
        boardView = UKBoardView(
            gateKey: 0, isLoading: initiallyLoading, spinnerLabel: spinnerLabel, spinnerIdentifier: spinnerIdentifier,
            retainsFrame: true, shell: context.shell
        )
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
    }

    // MARK: Subclass hooks

    /// The caption under the pinned title (instrument label or band size).
    var captionText: String? { nil }
    /// The instrument whose artwork leads the caption.
    var captionInstrument: Instrument? { nil }
    /// The supporting line in a split-pane board's navigation title.
    var boardSubtitle: String? { nil }
    /// The split-pane board title's accessibility identifier.
    var boardTitleIdentifier: String { "\(idPrefix).board-title" }
    /// Called when the gate's reveal state changes.
    func revealChanged() {}
    /// Called when a setting the page follows changes.
    func settingsChanged() {}
    /// Called when the view first loads.
    func boardDidLoad() {}
    /// Called after layout when width or columns changed.
    func layoutKeyChanged() {}
    /// Tools of the page.
    var ukPageTools: [UKPageTool] { [] }
    /// First-content gate, overridden by song boards that own page tools.
    var ukChromeRevealGate: UKChromeRevealGate? { nil }

    // MARK: Lifecycle

    override func loadView() { view = boardView }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        boardView.collectionView.accessibilityIdentifier = "\(idPrefix).rows"
        ukRegisterScrollReflow(boardView.collectionView, source: boardView)
        boardView.chrome.accessibilityIdentifier = "\(idPrefix).bottom-chrome"
        setContentScrollView(boardView.collectionView, for: .top)
        pageTopScrollEdge = UKScrollEdge(scrollView: boardView.collectionView)
        ukInstallAccountItems()
        updatePinnedTitle()
        boardView.columnsProvider = { [weak self] width in
            guard let self else { return 1 }
            return WideColumns.count(layout: ukLayout, size: CGSize(width: width, height: boardView.bounds.height), subPage: ukIsSplitSubPage)
        }
        boardView.rowsInsets = NSDirectionalEdgeInsets(top: rowInset, leading: 16, bottom: rowInset, trailing: 16)
        boardView.headInsets = NSDirectionalEdgeInsets(top: headerTopInset, leading: 16, bottom: headerBottomInset, trailing: 16)
        boardView.tailInsets = NSDirectionalEdgeInsets(top: rowInset, leading: 16, bottom: rowInset, trailing: 16)
        boardView.onScroll = { [weak self] scroll in self?.scrolled(scroll) }
        boardView.onLayout = { [weak self] in self?.layoutChanged() }
        boardView.gate.onRevealChange = { [weak self] reveal in
            guard let self else { return }
            showsResult = reveal.showsResult
            revealChanged()
        }
        settingsObserver = NotificationCenter.default.addObserver(forName: UKSettings.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settingsChanged() }
        }
        observations.observe { [weak self] in
            guard let self else { return }
            _ = self.session.offlineDataSyncRevision
            _ = self.session.dataRouter.connectivity
            self.syncFullBoardOfflineState()
        }
        boardDidLoad()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        applyReclaimedTopInset()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyReclaimedTopInset()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyReclaimedTopInset()
    }

    /// Proves the visible board has bound song rows without scanning nested block-cell trees.
    ///
    /// - Parameter scroll: The proposed native scroll owner.
    /// - Returns: Whether this controller owns the scroll view and has visible bound rows.
    func ukDisplaysBoardRows(in scroll: UIScrollView) -> Bool {
        offlineOverlay == nil && scroll === boardView.collectionView && !boardView.rowIDs.isEmpty
            && !boardView.collectionView.visibleCells.isEmpty
    }

    // MARK: Header

    /// Whether the song header leads the board: not in a split beside Song Detail.
    var showsSongHeader: Bool {
        guard ukSplitPane == .trailing, let stack = ukSectionStack,
              let leading = stack.leading.topViewController?.ukRoute,
              case .songDetail = leading else { return true }
        return false
    }

    /// The in-page header view for the board's line.
    ///
    /// - Parameters:
    ///   - instrument: The board line's instrument, nil for a band size.
    ///   - text: The board line.
    ///   - identifier: Header identifier.
    func makeHeader(instrument: Instrument?, text: String, identifier: String) -> UIView? {
        guard showsSongHeader else { return nil }
        return UKSongBoardSeam.makeHeader(song, session, instrument, text, identifier)
    }

    /// The board's own title beside Song Detail (instrument label or band size).
    var captionTitle: String { captionText ?? "" }

    // MARK: Scrolling

    private func scrolled(_ scroll: UIScrollView) {
        guard showsSongHeader, let titleSlot,
              let frame = boardView.headFrame("header") else { return }
        let offset = scroll.contentOffset.y + scroll.adjustedContentInset.top
        let hidden = SongHeaderScrollAway.isHidden(offset: offset, headerBottom: frame.maxY)
        if hidden != headerHidden {
            headerHidden = hidden
            titleSlot.setShown(hidden, animated: true)
        }
        updateTopScrollEdge()
    }

    /// Move to the reload's scroll anchor before the list replaces its old rows.
    ///
    /// - Parameter boardChanged: A different chart or player context starts at the header.
    func prepareScrollForReload(boardChanged: Bool = false) {
        switch LeaderboardPaging.reloadScroll(headerUnderBar: headerHidden, boardChanged: boardChanged) {
        case .top:
            boardView.scrollToTop(animated: false)
        case .firstRow:
            boardView.scrollPastHead(
                "header",
                scrolledBarTopInset: reclaimedTopInset > 0 ? scrolledBarTopInset : 0
            )
        }
    }

    /// Land a normal page change at its first row instead of centering it under the header.
    ///
    /// - Parameter firstRowID: The first row of the resolved page, if it has any.
    func landOnPage(firstRowID: String?) {
        if headerHidden, let firstRowID {
            if reclaimedTopInset > 0 {
                boardView.scrollToRow(
                    firstRowID, animated: false, position: .top,
                    scrolledBarTopInset: scrolledBarTopInset, clearingHeader: "header"
                )
            } else {
                boardView.scrollToRow(firstRowID, animated: false, position: .top)
            }
        } else if !headerHidden {
            boardView.scrollToTop(animated: false)
        }
    }

    /// Refreshes the bar title for the current header-hidden state.
    func updatePinnedTitle() {
        let showsSongHeader = self.showsSongHeader
        if !showsSongHeader {
            headerHidden = false
            titleSlot = nil
            pinnedKey = nil
            ukSetPageTitle(
                captionTitle,
                mode: .inline,
                titleIcon: captionInstrument,
                titleSubtitle: boardSubtitle,
                titleIdentifier: boardTitleIdentifier
            )
            applyReclaimedTopInset()
            return
        }
        ukSetPageTitle(
            song.title,
            mode: .inline,
            keepsNavigationBarVisible: true,
            managesCustomTitleView: true
        )
        let slot: UKPinnedTitleSlot
        if let titleSlot {
            slot = titleSlot
        } else {
            slot = UKPinnedTitleSlot(item: navigationItem)
            titleSlot = slot
        }
        let key = "\(song.songId)|\(captionText ?? "")"
        if key != pinnedKey {
            pinnedKey = key
            slot.setTitle(UKSongBoardSeam.makePinnedTitle(
                song, session, captionText, captionInstrument, "\(idPrefix).pinned-title"
            ))
        }
        slot.setShown(headerHidden, animated: true)
        applyReclaimedTopInset()
    }

    private var lastLayoutKey = ""

    private func layoutChanged() {
        let key = "\(boardView.bounds.width)|\(splitRowWidth)|\(ukIsSplitSubPage)|\(boardView.columns)|\(boardView.narrowestRowWidth)|\(traitCollection.preferredContentSizeCategory.rawValue)"
        guard key != lastLayoutKey else { return }
        lastLayoutKey = key
        if boardView.bounds.width > 0 { layoutKeyChanged() }
    }

    // MARK: Chrome

    private var reclaimedTopInset: CGFloat {
        UKScrollRevealHeaderTopInset.reclaimedInset(
            sectionChrome: ukWindowLayout.sectionChrome,
            hidesBarTitleAtRest: showsSongHeader,
            splitPane: ukSplitPane,
            pageSafeAreaTop: view.safeAreaInsets.top,
            containerSafeAreaTop: navigationController?.view.safeAreaInsets.top
                ?? view.window?.safeAreaInsets.top
                ?? 0
        )
    }

    private var scrolledBarTopInset: CGFloat {
        UKScrollRevealHeaderTopInset.scrolledBarTopInset(
            reclaimed: reclaimedTopInset,
            pageSafeAreaTop: view.safeAreaInsets.top,
            adjustedContentInsetTop: boardView.collectionView.adjustedContentInset.top
        )
    }

    private func applyReclaimedTopInset() {
        UKPageScrollViewport.applyReclaimedTopInset(
            reclaimedTopInset, to: boardView.collectionView
        )
        updateTopScrollEdge()
    }

    private func updateTopScrollEdge() {
        pageTopScrollEdge?.setHidden(reclaimedTopInset > 0 && !headerHidden)
    }

    private var splitRowWidth: CGFloat {
        boardView.safeAreaLayoutGuide.layoutFrame.width - WideColumns.rowMargins
    }

    /// Apply the shared trailing-pane name fit with the UIKit row measurements.
    ///
    /// - Parameters:
    ///   - columns: The board's rank and score columns.
    ///   - names: The names in the score rows and pinned footer.
    ///   - template: A score row for measuring the fixed metadata.
    ///   - bandRows: The band cards and their instruments, if any.
    ///   - starsAfterScore: Whether the score row includes the wide band footer's stars.
    func fittingSplitNames(
        _ columns: LeaderboardRowColumns, names: [RankingRowName], template: LeaderboardEntry?,
        bandRows: [SongBandNameRow] = [], starsAfterScore: Bool = false
    ) -> LeaderboardRowColumns {
        let traits = boardView.traitCollection
        let rowWidth = splitRowWidth
        guard ukIsSplitSubPage, !UKFont.isAccessibilitySize(traits), rowWidth > 0 else { return columns }
        var requiredScoreWidth: CGFloat?
        var requiredBandWidth: CGFloat?
        traits.performAsCurrent {
            requiredScoreWidth = template.map {
                UKSongScoreRowView.oneLineWidth(
                    columns: columns, names: names, template: $0,
                    currentSeason: session.catalogCurrentSeason, starsAfterScore: starsAfterScore
                )
            }
            requiredBandWidth = UKSongBandCardView.oneLineWidth(bandRows)
        }
        return SongLeaderboardNameFit.fittedColumns(
            columns, rowWidth: rowWidth, scoreWidth: requiredScoreWidth, bandWidth: requiredBandWidth
        )
    }

    /// Installs the pinned footer and pager.
    ///
    /// - Parameters:
    ///   - footer: The player's footer view, nil without one.
    ///   - pinned: Whether the footer is pinned above the pager (else it follows the rows).
    ///   - pagerState: The pager state, nil while the first page loads.
    ///   - onPage: Receives the destination page.
    func applyChrome(footer: UIView?, pinned: Bool, pagerState: RankingsPagerState?, onPage: @escaping (Int) -> Void) {
        let chrome = boardView.chrome
        boardView.alignsToSearchRow = pagerState != nil
        chrome.arrangedSubviews.forEach { chrome.removeArrangedSubview($0); $0.removeFromSuperview() }
        let spacing = PinnedChromeSpacing.resolve(
            rowGap: Double(rowGap), rowBottomInset: Double(rowInset), edgePadding: 8,
            hasFooter: pinned && footer != nil, hasPager: pagerState != nil
        )
        if let footer, pinned {
            chrome.addArrangedSubview(ukChromePadded(footer, UIEdgeInsets(top: spacing.footerTop, left: 16, bottom: spacing.footerBottom, right: 16)))
        }
        if let pagerState {
            let pager = self.pager ?? UKRankingsPagerView(idPrefix: idPrefix, shell: context.shell)
            self.pager = pager
            pager.onChange = onPage
            pager.show(pagerState)
            chrome.addArrangedSubview(ukChromePadded(
                pager,
                UIEdgeInsets(
                    top: spacing.pagerTop,
                    left: 0,
                    bottom: UKBoardView.pagerBottomPadding,
                    right: 0
                )
            ))
        }
        chrome.accessibilityElements = chrome.arrangedSubviews
        syncFullBoardOfflineState()
    }

    /// Whether a footer pins above the pager at this text size (leaderboard-row R12).
    ///
    /// - Parameter footer: The built footer view.
    func pins(_ footer: UIView) -> Bool {
        let height = UKSelfSizing.fittingHeight(of: footer, width: max(1, boardView.bounds.width - 32))
        selectedRowHeight = height
        return SelectedRowPinning.pins(
            isAccessibilitySize: UKFont.isAccessibilitySize(traitCollection),
            rowHeight: Double(height), boardHeight: Double(boardView.bounds.height)
        )
    }

    /// A status view filling the list area (a failed first page).
    ///
    /// - Parameter status: The status view, or nil to clear it.
    func showStatus(_ status: UIView?) {
        statusHost?.removeFromSuperview()
        statusHost = status
        guard let status else { return }
        enableFullBoardOfflineRetry(in: status)
        offlineOverlay?.removeFromSuperview()
        offlineOverlay = nil
        status.translatesAutoresizingMaskIntoConstraints = false
        boardView.gate.contentView.addSubview(status)
        NSLayoutConstraint.activate([
            status.leadingAnchor.constraint(equalTo: boardView.gate.contentView.leadingAnchor),
            status.trailingAnchor.constraint(equalTo: boardView.gate.contentView.trailingAnchor),
            status.topAnchor.constraint(equalTo: boardView.gate.contentView.safeAreaLayoutGuide.topAnchor),
            status.bottomAnchor.constraint(equalTo: boardView.gate.contentView.bottomAnchor),
        ])
    }

    private var statusHost: UIView?
    private var offlineOverlay: UIView?

    private var fullBoardOfflineUnavailability: OfflineUnavailability {
        .profileDetailRequiresConnection(
            idPrefix == "fst.song-band-leaderboard" ? .bandSongLeaderboard : .soloSongLeaderboard
        )
    }

    private var fullBoardOfflineIssue: ServiceIssue {
        .offlineUnavailable(fullBoardOfflineUnavailability)
    }

    private static func hasVisibleOfflineStatus(_ view: UIView?, id: String?) -> Bool {
        guard let view, let id, !view.isHidden, view.alpha > 0 else { return false }
        if view.accessibilityIdentifier == id { return true }
        return view.subviews.contains { hasVisibleOfflineStatus($0, id: id) }
    }

    private static let fullBoardRetryActionID = UIAction.Identifier("fst.full-board-offline-retry")

    private func wireFullBoardOfflineRetry(in view: UIView) {
        if let button = view as? UIButton, button.accessibilityIdentifier == "fst.service-status.retry" {
            button.isHidden = false
            var alreadyWired = false
            var existing: [UIAction] = []
            button.enumerateEventHandlers { action, _, events, _ in
                guard let action, events.contains(.primaryActionTriggered) else { return }
                if action.identifier == Self.fullBoardRetryActionID {
                    alreadyWired = true
                } else {
                    existing.append(action)
                }
            }
            guard !alreadyWired else { return }
            for action in existing {
                button.removeAction(action, for: .primaryActionTriggered)
            }
            button.addAction(UIAction(identifier: Self.fullBoardRetryActionID) { [weak self] _ in
                self?.session.dataRouter.retry()
            }, for: .primaryActionTriggered)
            for action in existing {
                button.addAction(action, for: .primaryActionTriggered)
            }
            return
        }
        for subview in view.subviews { wireFullBoardOfflineRetry(in: subview) }
    }

    private func enableFullBoardOfflineRetry(in status: UIView) {
        guard Self.hasVisibleOfflineStatus(status, id: fullBoardOfflineUnavailability.identifier) else { return }
        wireFullBoardOfflineRetry(in: status)
    }

    private func retryOfflineFullBoard() {
        session.dataRouter.retry()
        syncFullBoardOfflineState()
    }

    /// Full song boards are online-only: replace any previously-loaded live rows and bottom
    /// chrome with the unavailable status whenever connectivity transitions offline.
    private func syncFullBoardOfflineState() {
        guard isViewLoaded else { return }
        if session.dataRouter.connectivity == .offline {
            if boardView.rowIDs.isEmpty,
               Self.hasVisibleOfflineStatus(statusHost, id: fullBoardOfflineUnavailability.identifier)
                || Self.hasVisibleOfflineStatus(boardView.collectionView, id: fullBoardOfflineUnavailability.identifier) {
                if let statusHost { enableFullBoardOfflineRetry(in: statusHost) }
                enableFullBoardOfflineRetry(in: boardView.collectionView)
                offlineOverlay?.removeFromSuperview()
                offlineOverlay = nil
                return
            }
            if statusHost != nil {
                statusHost?.removeFromSuperview()
                statusHost = nil
            }
            if !boardView.rowIDs.isEmpty || !boardView.chrome.arrangedSubviews.isEmpty {
                boardView.setContent(headViews: [], rowItems: [])
                boardView.alignsToSearchRow = false
                boardView.chrome.arrangedSubviews.forEach { boardView.chrome.removeArrangedSubview($0); $0.removeFromSuperview() }
                boardView.chrome.accessibilityElements = []
            }
            guard offlineOverlay == nil else { return }
            let title = idPrefix == "fst.song-band-leaderboard" ? "Band scores unavailable" : "Leaderboard unavailable"
            let status = UKServiceStatusView(
                fullBoardOfflineIssue, title: title,
                retry: { [weak self] in self?.retryOfflineFullBoard() },
                action: .retry { [weak self] in self?.retryOfflineFullBoard() },
                navigator: context.navigator
            )
            status.translatesAutoresizingMaskIntoConstraints = false
            boardView.gate.contentView.addSubview(status)
            NSLayoutConstraint.activate([
                status.leadingAnchor.constraint(equalTo: boardView.gate.contentView.leadingAnchor),
                status.trailingAnchor.constraint(equalTo: boardView.gate.contentView.trailingAnchor),
                status.topAnchor.constraint(equalTo: boardView.gate.contentView.safeAreaLayoutGuide.topAnchor),
                status.bottomAnchor.constraint(equalTo: boardView.gate.contentView.bottomAnchor),
            ])
            offlineOverlay = status
        } else if let overlay = offlineOverlay {
            overlay.removeFromSuperview()
            offlineOverlay = nil
            revealChanged()
        }
    }

    /// Scrolls the selected row into view once its entrance has finished (web `navToPlayer`).
    ///
    /// - Parameter id: The row's id.
    func reveal(rowID id: String, done: @escaping @MainActor () -> Void) {
        Task { [weak self] in
            let animates = SelectedRowReveal.loadFadesPlay && !UKAccessibility.reduceMotion
            try? await Task.sleep(for: SelectedRowReveal.wait(staggerIndex: BoardCardEntrance.index, animates: animates))
            guard let self, !Task.isCancelled else { return }
            boardView.scrollToRow(id, animated: !UKAccessibility.reduceMotion)
            done()
        }
    }

    /// A tall clear/status row standing in for the rows while a page loads or after it failed.
    ///
    /// - Parameter status: The failure to show, nil while loading.
    func resultArea(_ status: UIView?) -> UIView {
        let holder = UIView()
        holder.translatesAutoresizingMaskIntoConstraints = false
        // The replacement must still scroll past the header when it is already under the bar.
        let height = headerHidden ? boardView.collectionView.bounds.height : boardView.bounds.height - 160
        holder.heightAnchor.constraint(equalToConstant: max(1, height)).isActive = true
        if let status {
            enableFullBoardOfflineRetry(in: status)
            status.translatesAutoresizingMaskIntoConstraints = false
            holder.addSubview(status)
            NSLayoutConstraint.activate([
                status.leadingAnchor.constraint(equalTo: holder.leadingAnchor), status.trailingAnchor.constraint(equalTo: holder.trailingAnchor),
                status.topAnchor.constraint(equalTo: holder.topAnchor), status.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
            ])
        } else {
            holder.isAccessibilityElement = false
            holder.accessibilityElementsHidden = true
        }
        return holder
    }
}

#if DEBUG
extension UKSongBoardViewController: UKLayoutParityReporting {
    /// Reports song leaderboards, band leaderboards and player history from actual mounted geometry.
    var ukLayoutParityReport: UKLayoutParityReport {
        UKLayoutParityPageReport.make(for: self, activeColumns: boardView.columns)
    }
}
#endif
#endif
