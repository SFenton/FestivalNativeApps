#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import FestivalDesign

// MARK: - Shared native board page

/// A scrollable native page with a single retained list and page-owned pinned pager.
@MainActor
class AKRankingsPage: AKPageController {
    let scroll = AKBoardScrollView()
    let stack = AKScrollStack()
    let table: AKRankingTable
    let pager = AKRankingsPager()
    let rankingDefaults: UserDefaults
    private let textScale: CGFloat
    private let reduceMotion: () -> Bool
    private let footer = NSStackView()
    private let heading = AKSongHeaderField()
    private var headingHost: NSView?
    private var standaloneHeader: AKSongBoardHeader?
    private var splitHeader: NSStackView?
    private var splitSubtitle: NSTextField?
    private var songHeading: (song: Song, board: String, total: Int?, showsTotals: Bool?, history: Bool)?
    private var displayedSplit: Bool?
    private var footerButton: NSButton?
    private var footerPinned = true
    private var footerWidth: NSLayoutConstraint?
    var footerSurfaceSettings: () -> (systemTransparency: Bool, systemContrast: Bool, lessTransparency: Bool, moreContrast: Bool) = { AKLayout.cardSurface } {
        didSet { (footerButton as? AKPinnedRankingButton)?.surfaceSettings = footerSurfaceSettings }
    }
    private var retargetFooter: ((Int) -> Void)?
    private var footerMessage: NSView?
    private var stateHost: NSView?
    private let viewport = NSLayoutGuide()
    private(set) var pendingPage: Int?
    private var songResolution: Task<Void, Never>?
    private var songResolutionGeneration = 0
    private var songResolutionRequest: (id: String, prefix: String, apply: (Song) -> Void)?
    private var songResolutionInterrupted = false
    private(set) var songReady = true
    private var observation: AKObservation?
    private var account: String?
    private var revision = -1
    private var handledPublication = -1
    private var hiddenAccountChange = false
    private var hiddenPublicationChange = false
    private var hiddenScoreChange = false
    private var accountAtDisappearance: String?
    private(set) var rankingsVisible = true
    private(set) var rankingsFailed = false

    /// - Parameters:
    ///   - context: The feature's context.
    ///   - identifier: The stable native table identifier.
    ///   - title: The table's accessible name.
    ///   - textScale: Applies the same font scale to the table and pinned row.
    ///   - defaults: The board's live ranking settings and shared preference domain.
    ///   - reduceMotion: The shared row transition preference, injectable without global settings.
    init(context: AKContext, identifier: String, title: String, textScale: CGFloat = 1, defaults: UserDefaults = .standard,
         reduceMotion: @escaping () -> Bool = AKLayout.motionReader()) {
        table = AKRankingTable(identifier: identifier, title: title, textScale: textScale, reduceMotion: reduceMotion)
        rankingDefaults = defaults
        self.textScale = textScale
        self.reduceMotion = reduceMotion
        super.init(context: context)
        table.navigator = context.navigator
        self.title = title
    }

    override var activeScrollView: NSScrollView? { scroll }
    override var primaryList: (any AKListNavigable)? { table }
    override var copyText: String? { table.copyText }
    var experimental: Bool { rankingDefaults.bool(forKey: ExperimentalRanks.storageKey) }

    override func loadView() { view = NSView() }

    override func viewDidLayout() {
        super.viewDidLayout()
        let wide = !inTrailingPane
        if table.usesWideColumns != wide { table.usesWideColumns = wide }
        if songHeading != nil, displayedSplit != besideSongDetail { renderSongHeading() }
        placeFooter()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        account = context.session.selectedPlayer?.accountId
        revision = context.session.publicationRevision
        observation = AKObservation(track: { [weak self] in
            guard let self else { return }
            _ = context.session.selectedPlayer?.accountId
            _ = context.session.publicationRevision
            _ = context.session.selectedPlayerScores
            _ = context.session.selectedPlayerScoreObservation
            _ = context.session.playerLoadState
        }, apply: { [weak self] in
            guard let self else { return }
            let current = context.session.selectedPlayer?.accountId
            let publication = context.session.publicationRevision
            let accountChanged = account != current
            let publicationChanged = revision != publication
            account = current
            revision = publication
            guard rankingsVisible else {
                hiddenAccountChange = hiddenAccountChange || accountChanged
                hiddenPublicationChange = hiddenPublicationChange || publicationChanged
                hiddenScoreChange = hiddenScoreChange || (!accountChanged && !publicationChanged)
                return
            }
            if accountChanged || publicationChanged {
                clearFooter()
                inputsChanged(accountChanged: accountChanged, publicationChanged: publicationChanged)
            } else {
                selectionScoresChanged()
            }
        })
        view.setAccessibilityIdentifier("fst.rankings.page")
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.hasPinnedControls = { [weak self] in
            guard let self else { return false }
            return !pager.isHidden || footerButton?.superview === footer || footerMessage != nil
        }
        scroll.contentView.postsBoundsChangedNotifications = true
        scroll.documentView = stack
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 6, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
        stack.addLayoutGuide(viewport)
        NSLayoutConstraint.activate([
            viewport.topAnchor.constraint(equalTo: stack.topAnchor),
            viewport.heightAnchor.constraint(equalTo: scroll.contentView.heightAnchor),
            viewport.leadingAnchor.constraint(equalTo: stack.leadingAnchor),
            viewport.trailingAnchor.constraint(equalTo: stack.trailingAnchor),
        ])
        let root = NSStackView(views: [scroll, footer])
        root.orientation = .vertical
        root.spacing = 0
        root.alignment = .leading
        root.translatesAutoresizingMaskIntoConstraints = false
        footer.orientation = .vertical
        footer.alignment = .leading
        footer.spacing = 6
        footer.edgeInsets = NSEdgeInsets(top: 0, left: 16, bottom: 12, right: 16)
        view.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            root.topAnchor.constraint(equalTo: view.topAnchor),
            root.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.widthAnchor.constraint(equalTo: root.widthAnchor),
            footer.widthAnchor.constraint(equalTo: root.widthAnchor),
        ])
        add(table)
        pager.isHidden = true
        footer.addArrangedSubview(pager)
        pager.widthAnchor.constraint(equalTo: footer.widthAnchor, constant: -32).isActive = true
    }

    /// - Parameters:
    ///   - accountChanged: Whether a different player was selected.
    ///   - publicationChanged: Whether a new publication arrived.
    func inputsChanged(accountChanged: Bool, publicationChanged: Bool) {
        if publicationChanged { publicationDidChange() }
    }

    /// Re-renders a selected score footer after its independent score index arrives.
    func selectionScoresChanged() {}

    /// Runs only for a visible, changed publication; hidden changes wait for return.
    override final func publicationDidChange() {
        guard handledPublication != context.session.publicationRevision else { return }
        guard rankingsVisible else { hiddenPublicationChange = true; return }
        handledPublication = context.session.publicationRevision
        rankingsPublicationDidChange()
    }

    /// Invalidates this board's content and starts its current-publication reads.
    func rankingsPublicationDidChange() {}

    /// Cancels this board's in-flight reads and remembers only interrupted content.
    func rankingsDidDisappear() {}

    /// Resumes only reads interrupted by disappearance, not settled content.
    func rankingsDidReturn() {}

    override func viewDidAppear() {
        super.viewDidAppear()
        guard !rankingsVisible else { return }
        rankingsVisible = true
        let currentAccount = context.session.selectedPlayer?.accountId
        let currentPublication = context.session.publicationRevision
        hiddenAccountChange = accountAtDisappearance != currentAccount
        hiddenPublicationChange = hiddenPublicationChange || revision != currentPublication
        account = currentAccount
        revision = currentPublication
        let accountChanged = hiddenAccountChange
        let publicationChanged = hiddenPublicationChange
        let scoreChanged = hiddenScoreChange
        hiddenAccountChange = false
        hiddenPublicationChange = false
        hiddenScoreChange = false
        if accountChanged || publicationChanged {
            clearFooter()
            inputsChanged(accountChanged: accountChanged, publicationChanged: publicationChanged)
        }
        if publicationChanged { publicationDidChange() }
        if scoreChanged { selectionScoresChanged() }
        if songResolutionInterrupted {
            songResolutionInterrupted = false
            if let request = songResolutionRequest { resolveSong(request.id, prefix: request.prefix, apply: request.apply) }
        } else if !songReady, rankingsFailed {
            retrySongResolution()
        }
        rankingsDidReturn()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        guard rankingsVisible else { return }
        rankingsVisible = false
        table.cancelReveal()
        accountAtDisappearance = context.session.selectedPlayer?.accountId
        songResolutionInterrupted = songResolutionInterrupted || songResolution != nil
        songResolution?.cancel()
        songResolution = nil
        songResolutionGeneration += 1
        (stateHost as? AKReloadGate)?.cancel()
        rankingsDidDisappear()
    }

    isolated deinit { observation?.cancel(); songResolution?.cancel() }

    override func refresh() async {
        guard rankingsVisible else { return }
        guard songReady else { retrySongResolution(); return }
        await super.refresh()
    }

    /// Retry an explicitly unavailable song even if the publication itself did not change.
    private func retrySongResolution() {
        guard rankingsVisible, songResolution == nil else { return }
        rankingsPublicationDidChange()
    }

    /// Gate every song-scoped action until the replacement catalogue confirms the song.
    /// - Parameters:
    ///   - id: Stable song identifier from the active route.
    ///   - prefix: The board's accessibility identifier family.
    ///   - apply: Rebind the current song and start the new board read.
    func resolveSong(_ id: String, prefix: String, apply: @escaping (Song) -> Void) {
        songResolutionRequest = (id, prefix, apply)
        songResolutionInterrupted = false
        songResolution?.cancel()
        songResolutionGeneration += 1
        let requested = songResolutionGeneration
        songReady = false
        standaloneHeader?.isEnabled = false
        show(.loading("Loading song"), identifier: "\(prefix).loading")
        pageToolsDidChange()
        let session = context.session
        let revision = session.publicationRevision
        songResolution = Task { [weak self] in
            do {
                let payload = try await session.catalog()
                guard !Task.isCancelled, let self, rankingsVisible, requested == songResolutionGeneration,
                      revision == session.publicationRevision else { return }
                songResolution = nil
                guard !payload.isStale else { throw FestivalAPIError.invalidPublication }
                switch RouteSongRefresh.resolve(songId: id, in: payload, publicationId: session.publicationId) {
                case let .current(song):
                    songResolutionRequest = nil
                    songReady = true
                    route = route?.replacingSong(song)
                    apply(song)
                    pageToolsDidChange()
                case .missing:
                    songResolutionRequest = nil
                    show(.empty("Song unavailable", "This song is no longer in the catalogue."), identifier: "\(prefix).unavailable")
                case .failed, .route:
                    throw FestivalAPIError.invalidPublication
                }
            } catch is CancellationError { return }
            catch {
                guard !Task.isCancelled, let self, rankingsVisible, requested == songResolutionGeneration,
                      revision == session.publicationRevision else { return }
                songResolution = nil
                songResolutionRequest = nil
                show(.failed(ServiceIssue(error), "Song unavailable"), retry: { [weak self] in
                    self?.retrySongResolution()
                }, identifier: "\(prefix).resolution-error")
            }
        }
    }

    override var toolbarActions: [AKToolbarAction] {
        var actions: [AKToolbarAction] = []
        if let state = pageMenus.rankBy, experimental {
            actions.append(.init(.init("fst.rankings.rank-by-menu"), title: "Rank By", symbol: "arrow.up.arrow.down", action: #selector(rankMenu)))
            _ = state
        }
        if pageMenus.instrument != nil {
            actions.append(.init(.init("fst.full-rankings.instrument-menu"), title: "Instrument", symbol: "music.note", action: #selector(instrumentMenu)))
        }
        if pageMenus.bandSize != nil {
            actions.append(.init(.init("fst.band-rankings.band-type-menu"), title: "Band Size", symbol: "person.3.fill", action: #selector(bandMenu)))
        }
        if pageMenus.page?.sort != nil {
            actions.append(.init(.init("fst.history.sort.open"), title: "Sort", symbol: "arrow.up.arrow.down", action: #selector(sortMenu)))
        }
        return actions
    }

    @objc private func rankMenu() {
        guard let command = pageMenus.rankBy else { return }
        AKRankingSupport.menu(command.options.map { ($0.id, $0.label) }, selected: command.selected, action: command.select, from: view)
    }
    @objc private func instrumentMenu() {
        guard let command = pageMenus.instrument else { return }
        AKRankingSupport.menu(command.options.map { ($0.id, $0.label) }, selected: command.selected, action: command.select, from: view)
    }
    @objc private func bandMenu() {
        guard let command = pageMenus.bandSize else { return }
        AKRankingSupport.menu(BandType.allCases.map { ($0.rawValue, $0.label) }, selected: command.selected.rawValue, action: {
            if let type = BandType(rawValue: $0) { command.select(type) }
        }, from: view)
    }
    @objc private func sortMenu() { pageMenus.page?.sort?() }

    /// - Parameter child: A full-width native page component.
    func add(_ child: NSView) {
        if child === table {
            stack.addArrangedSubview(child)
        } else {
            let index = stack.arrangedSubviews.firstIndex { $0 === table } ?? stack.arrangedSubviews.count
            stack.insertArrangedSubview(child, at: index)
        }
        child.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
    }

    /// - Parameters:
    ///   - title: The in-page title.
    ///   - identifier: Stable AX identifier.
    func header(_ title: String, identifier: String) {
        heading.font = scaledFont(.title1)
        heading.setAccessibilityIdentifier(identifier)
        AKLayout.heading(heading)
        add(heading)
        updateHeader(title)
    }

    /// Installs a song board heading that switches between a standalone song and a split's chart.
    /// - Parameters:
    ///   - song: The route's song, including its artwork.
    ///   - board: The chart or band size.
    ///   - instrument: The chart icon, absent for a band size.
    ///   - identifier: The stable board heading identifier.
    ///   - history: Show Score History in place of the board total.
    func songHeader(_ song: Song, board: String, instrument: Instrument?, identifier: String, history: Bool = false) {
        let host = NSView()
        headingHost = host
        add(host)
        if instrument == nil { stack.setCustomSpacing(SongBoardHeaderLayout.bandBottomGap, after: host) }
        let titleFont = scaledFont(.title1)
        let bodyFont = scaledFont(.body)
        let button = AKSongBoardHeader(titleFont: titleFont, bodyFont: bodyFont, instrument: instrument,
                                       wraps: textScale > 1.25, reduceMotion: reduceMotion)
        button.setAccessibilityIdentifier(identifier)
        button.target = self
        button.action = #selector(openSong)
        standaloneHeader = button

        heading.font = titleFont
        heading.wrapsForLayout = true
        heading.setAccessibilityIdentifier("\(identifier.dropLast("header".count))board-title")
        AKLayout.heading(heading)
        let titleLine = AKSongBoardHeader.line(heading, instrument: instrument)
        let subtitle = NSTextField(wrappingLabelWithString: "")
        subtitle.font = bodyFont
        subtitle.textColor = .secondaryLabelColor
        subtitle.setAccessibilityElement(false)
        subtitle.cell?.setAccessibilityElement(false)
        splitSubtitle = subtitle
        let group = NSStackView(views: [titleLine, subtitle])
        group.orientation = .vertical
        group.alignment = .leading
        group.spacing = 3
        group.setAccessibilityElement(false)
        group.setAccessibilityChildren([heading])
        group.setAccessibilityChildrenInNavigationOrder([heading])
        titleLine.widthAnchor.constraint(equalTo: group.widthAnchor).isActive = true
        splitHeader = group
        songHeading = (song, board, nil, nil, history)
        renderSongHeading()
    }

    @objc private func openSong() {
        guard songReady, !besideSongDetail, let current = songHeading else { return }
        context.navigator?.push(.songDetail(current.song))
    }

    /// Updates only the current board's title and service total, never a prior board's response.
    /// - Parameters:
    ///   - song: The current resolved song.
    ///   - board: The chart or band size.
    ///   - total: The current response's entry total, nil during a new read.
    ///   - showsTotals: Whether the current response requests totals.
    func updateSongHeading(_ song: Song, board: String,
                           total: Int? = nil, showsTotals: Bool? = nil) {
        guard let current = songHeading else { return }
        songHeading = (song, board, total, showsTotals, current.history)
        renderSongHeading()
    }

    private var inTrailingPane: Bool {
        if context.surface == .trailingPane { return true }
        guard let stack = parent as? AKSectionStack else { return false }
        return stack.columnViews.trailing === view
    }

    private var besideSongDetail: Bool {
        guard let stack = parent as? AKSectionStack else { return context.surface == .trailingPane }
        return stack.top === self && !SongLeaderboardBoardLine.showsSongHeader(besideList: stack.detailRootBesideList)
    }

    private func renderSongHeading() {
        guard let current = songHeading, let headingHost, let standaloneHeader, let splitHeader else { return }
        let split = besideSongDetail
        if displayedSplit != split {
            displayedSplit = split
            headingHost.subviews.first?.removeFromSuperview()
            AKLayout.pin(split ? splitHeader : standaloneHeader, in: headingHost)
        }
        standaloneHeader.isEnabled = !split && songReady
        let board = current.history ? "\(current.board) · Score History" : current.board
        if split {
            standaloneHeader.artwork.cancel()
            let subtitle = current.history ? "Score History" :
                SongLeaderboardBoardLine.totalText(totalEntries: current.total, showsTotals: current.showsTotals)
            heading.stringValue = current.board
            heading.setAccessibilityLabel([current.board, subtitle].compactMap { $0 }.joined(separator: ", "))
            splitSubtitle?.stringValue = subtitle ?? ""
            splitSubtitle?.isHidden = subtitle == nil
        } else {
            let line = SongLeaderboardBoardLine.text(name: board, totalEntries: current.total, showsTotals: current.showsTotals)
            standaloneHeader.configure(current.song, board: line, session: context.session)
        }
        let visual = split ? current.board : current.song.title
        table.setAccessibilityLabel(current.history ? board : "\(board) leaderboard")
        if title != visual { title = visual; pageToolsDidChange() }
    }

    /// - Parameter style: The native text style whose point size is scaled for a hosted board.
    /// - Returns: The same native face at the requested scale.
    private func scaledFont(_ style: NSFont.TextStyle) -> NSFont {
        let base = NSFont.preferredFont(forTextStyle: style)
        return NSFontManager.shared.convert(base, toSize: base.pointSize * textScale)
    }

    /// Keep the retained heading and table in sync with the active board.
    /// - Parameter title: Current page and table name.
    func updateHeader(_ title: String) {
        self.title = title
        heading.stringValue = title
        heading.setAccessibilityLabel(title)
        table.setAccessibilityLabel(title)
    }

    /// - Parameters:
    ///   - state: The status to show instead of rows.
    ///   - retry: An explicit retry action, when available.
    ///   - identifier: The page's stable status identifier.
    ///   - pagingTo: Requested page of the same board, retaining its last known page count.
    func show(_ state: AKStateView.State?, retry: (() -> Void)? = nil, identifier: String? = nil, pagingTo: Int? = nil) {
        pendingPage = pagingTo
        if case .failed = state { rankingsFailed = true } else { rankingsFailed = false }
        let replacingResults = !table.rows.isEmpty || stateHost is AKReloadGate
        (stateHost as? AKReloadGate)?.cancel()
        stateHost?.removeFromSuperview()
        stateHost = nil
        if let state {
            switch state {
            case .loading, .failed, .empty:
                table.setRows([], preserveSelection: false)
                if let pagingTo {
                    if !pager.isHidden { pager.request(pagingTo) }
                    if case .failed = state { clearFooter() }
                    else { retargetFooter?(pagingTo) }
                } else {
                    clearFooter()
                    pager.isHidden = true
                    pager.onChange = nil
                }
            case .paused: break
            }
            let host: NSView
            if replacingResults, case let .loading(label) = state {
                host = AKReloadGate(key: label, isLoading: true, spinnerLabel: label,
                                    spinnerIdentifier: identifier, reduceMotion: { [reduceMotion] in reduceMotion() })
            } else {
                host = AKStateView(state, retry: retry, retryHeight: 44)
                if let identifier { host.setAccessibilityIdentifier(identifier) }
            }
            host.heightAnchor.constraint(greaterThanOrEqualToConstant: 150).isActive = true
            add(host)
            if case .loading = state {
                let fit = host.bottomAnchor.constraint(equalTo: viewport.bottomAnchor,
                                                       constant: -stack.edgeInsets.bottom - stack.spacing)
                fit.priority = .defaultHigh
                fit.isActive = true
            }
            stateHost = host
        }
    }

    /// Finish an explicit board swap. First loads and quiet same-scope refreshes have no hold.
    /// - Throws: Cancellation if a newer board has replaced the read.
    func finishBoardReload() async throws {
        try await (stateHost as? AKReloadGate)?.finishLoading()
        try Task.checkCancellation()
    }

    private func clearFooter() {
        retargetFooter = nil
        footerAction = nil
        footerRetryAction = nil
        if footerButton != nil { table.pin(nil, in: nil) }
        footerButton?.action = nil
        footerWidth?.isActive = false
        footerWidth = nil
        if let button = footerButton, let parent = button.superview as? NSStackView { parent.removeArrangedSubview(button) }
        footerButton?.removeFromSuperview()
        footerButton = nil
        footerPinned = true
        footerMessage?.removeFromSuperview()
        footerMessage = nil
    }

    /// - Parameters:
    ///   - row: The selected row, when available.
    ///   - identifier: The footer's stable identifier.
    ///   - label: The destination-spoken button label.
    ///   - action: The selected-row action.
    func setFooter(_ row: AKRankingRow?, identifier: String, label: String? = nil, action: (() -> Void)? = nil) {
        guard let row else { clearFooter(); return }
        let button: NSButton
        if let existing = footerButton {
            button = existing
        } else {
            clearFooter()
            button = AKPinnedRankingButton(title: "", target: self, action: #selector(footerPressed))
            button.bezelStyle = .regularSquare
            button.isBordered = false
            button.focusRingType = .exterior
            button.setAccessibilityRole(.button)
            button.setAccessibilityElement(true)
            if let pinned = button as? AKPinnedRankingButton { pinned.surfaceSettings = footerSurfaceSettings }
            footer.insertArrangedSubview(button, at: 0)
            footerWidth = button.widthAnchor.constraint(equalTo: table.widthAnchor)
            footerWidth?.isActive = true
            footerButton = button
            footerPinned = true
        }
        retargetFooter = nil
        button.setAccessibilityIdentifier(identifier)
        button.setAccessibilityLabel(label ?? row.accessibilityLabel)
        button.setAccessibilityValue(row.accessibilityLabel)
        table.pin(row, in: button)
        footerAction = action
        placeFooter()
    }

    /// Reparents the same action after rows only when an accessibility-sized footer would cover the board.
    /// The board height includes its chrome, so moving the footer never feeds back into the next decision.
    private func placeFooter() {
        guard let button = footerButton, view.bounds.width > 0, view.bounds.height > 0 else { return }
        table.layoutSubtreeIfNeeded()
        let height = button.fittingSize.height
        let pinned = SelectedRowPinning.pins(isAccessibilitySize: textScale > 1, rowHeight: Double(height),
                                             boardHeight: Double(view.bounds.height))
        guard pinned != footerPinned else { return }
        let focused = view.window?.firstResponder === button
        let origin = scroll.contentView.bounds.origin
        footerWidth?.isActive = false
        if let parent = button.superview as? NSStackView { parent.removeArrangedSubview(button) }
        button.removeFromSuperview()
        if pinned { footer.insertArrangedSubview(button, at: 0) }
        else { stack.addArrangedSubview(button) }
        footerWidth = button.widthAnchor.constraint(equalTo: table.widthAnchor)
        footerWidth?.isActive = true
        footerPinned = pinned
        stack.layoutSubtreeIfNeeded()
        if focused {
            view.window?.makeFirstResponder(button)
            if !pinned { button.scrollToVisible(button.bounds) }
        } else if scroll.contentView.bounds.origin != origin {
            scroll.contentView.scroll(to: origin)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        scroll.needsLayout = true
    }

    /// Retain the same native control while paging. Until rows arrive, rank determines the destination.
    /// - Parameters:
    ///   - row: The selected player's or band's current result.
    ///   - identifier: Stable action identifier.
    ///   - subject: Which profile the action opens.
    ///   - visible: Whether the committed entries contain this result.
    ///   - pageSize: Number of leaderboard entries in a page.
    ///   - perform: Executes the current jump or profile action.
    func setSelectedFooter(_ row: AKRankingRow, identifier: String, subject: SelectedRowSubject,
                           visible: Bool, pageSize: Int, perform: @escaping (SelectedRowAction) -> Void) {
        let rank = row.rank ?? 0
        let action = SelectedRowAction.footer(rank: rank, isVisible: visible, pageSize: pageSize)
        setFooter(row, identifier: identifier, label: action.footerLabel(for: subject, rank: rank)) { perform(action) }
        retargetFooter = { [weak self] page in
            let onPage = rank > 0 && LeaderboardPaging.page(forRank: rank, pageSize: pageSize) == page
            let pending = SelectedRowAction.footer(rank: rank, isVisible: onPage, pageSize: pageSize)
            self?.footerButton?.setAccessibilityLabel(pending.footerLabel(for: subject, rank: rank))
            self?.footerAction = { perform(pending) }
        }
    }

    /// - Parameters:
    ///   - text: The selected-row status.
    ///   - identifier: Its stable AX identifier.
    ///   - retry: An explicit retry, when available.
    func setFooterMessage(_ text: String, identifier: String, retry: (() -> Void)? = nil) {
        clearFooter()
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .preferredFont(forTextStyle: .body)
        label.setAccessibilityIdentifier(identifier)
        label.setAccessibilityRole(.staticText)
        let host = NSStackView(views: [label])
        host.orientation = .vertical
        host.alignment = .leading
        if let retry {
            let button = NSButton(title: "Retry", target: nil, action: nil)
            button.target = self
            button.action = #selector(footerRetry)
            footerRetryAction = retry
            host.addArrangedSubview(button)
        }
        footer.insertArrangedSubview(host, at: 0)
        host.heightAnchor.constraint(greaterThanOrEqualToConstant: LeaderboardRowMetrics.minHeight).isActive = true
        host.widthAnchor.constraint(equalTo: table.widthAnchor).isActive = true
        footerMessage = host
    }

    private var footerRetryAction: (() -> Void)?
    @objc private func footerRetry() { footerRetryAction?() }

    private var footerAction: (() -> Void)?
    @objc private func footerPressed() { footerAction?() }

    /// - Parameters:
    ///   - state: The committed page and total.
    ///   - change: The callback for an available page action.
    func setPager(_ state: RankingsPagerState?, change: @escaping (Int) -> Void) {
        pager.isHidden = state == nil || state?.totalPages == 1
        pager.onChange = change
        if let state { pager.show(state) }
    }

    /// - Parameter row: Stable row to reveal after its page commits.
    func focus(_ row: String?) {
        guard let row, let index = table.rows.firstIndex(where: { $0.id == row }) else { return }
        table.selectedIndex = index
    }
}

// MARK: - Song board identity

/// A single focusable heading for the cover, song, artist and current board.
@MainActor
final class AKSongBoardHeader: NSButton {
    let artwork = AKArtworkTileView()
    let songTitle = AKSongHeaderField()
    let artist = AKSongHeaderField()
    let boardLine = AKSongHeaderField()

    /// - Parameters:
    ///   - titleFont: Scaled title face.
    ///   - bodyFont: Scaled artist and board face.
    ///   - instrument: Decorative chart glyph, absent on band boards.
    ///   - wraps: Whether the page requests multiline text.
    ///   - reduceMotion: Shared system and application motion policy.
    init(titleFont: NSFont, bodyFont: NSFont, instrument: Instrument?, wraps: Bool, reduceMotion: @escaping () -> Bool) {
        super.init(frame: .zero)
        title = ""
        isBordered = false
        setButtonType(.momentaryPushIn)
        focusRingType = .exterior
        isHorizontalContentSizeConstraintActive = false
        toolTip = "Open Song Detail"
        AKLayout.heading(self)
        setAccessibilityHelp(toolTip)
        setAccessibilityChildren([])
        setAccessibilityChildrenInNavigationOrder([])
        cell?.setAccessibilityElement(false)
        songTitle.font = titleFont
        for field in [artist, boardLine] {
            field.font = bodyFont
            field.textColor = .secondaryLabelColor
        }
        for field in [songTitle, artist, boardLine] {
            field.wrapsForLayout = wraps
            field.setAccessibilityElement(false)
            field.cell?.setAccessibilityElement(false)
        }
        _ = AKSongHeaderMarquee(title: songTitle, caption: artist, board: boardLine, reduceMotion: reduceMotion)
        let board = Self.line(boardLine, instrument: instrument)
        let column = NSStackView(views: [songTitle, artist, board])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 3
        let row = NSStackView(views: [artwork, column])
        row.orientation = .horizontal
        row.distribution = .fill
        row.alignment = .centerY
        row.spacing = 12
        AKLayout.pin(row, in: self)
        let coverSize = artwork.widthAnchor.constraint(equalToConstant: 80)
        // The 28% cap must shrink the cover before the scroll document grows past its viewport.
        coverSize.priority = NSLayoutConstraint.Priority(249)
        NSLayoutConstraint.activate([
            coverSize, artwork.heightAnchor.constraint(equalTo: artwork.widthAnchor),
            artwork.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.28),
            column.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            songTitle.widthAnchor.constraint(equalTo: column.widthAnchor),
            artist.widthAnchor.constraint(equalTo: column.widthAnchor),
            board.widthAnchor.constraint(equalTo: column.widthAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    /// - Parameters:
    ///   - label: Standalone board line or the split's chart heading.
    ///   - instrument: Optional chart glyph.
    /// - Returns: A full-width line with a decorative, text-scaled chart icon.
    static func line(_ label: NSTextField, instrument: Instrument?) -> NSView {
        guard let instrument else { return label }
        let side = label.font?.pointSize ?? 20
        let icon = NSImageView()
        icon.image = InstrumentIcon.menuPlatformImage(for: instrument, keyboard: false, side: side)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.setAccessibilityElement(false)
        icon.cell?.setAccessibilityElement(false)
        icon.setAccessibilityChildren([])
        let line = NSStackView(views: [icon, label])
        line.orientation = .horizontal
        line.alignment = .centerY
        line.spacing = 6
        icon.widthAnchor.constraint(equalToConstant: side).isActive = true
        icon.heightAnchor.constraint(equalToConstant: side).isActive = true
        return line
    }

    /// - Parameters:
    ///   - song: Current resolved song, not the initial route snapshot.
    ///   - board: Board name and any positive, service-enabled total.
    ///   - session: Local-first artwork owner.
    func configure(_ song: Song, board: String, session: FestivalSession) {
        songTitle.stringValue = song.title
        artist.stringValue = song.artist
        boardLine.stringValue = board
        setAccessibilityLabel(song.title)
        setAccessibilityValue("\(song.artist) · \(board)")
        artwork.bind(song.albumArt, session: session, allowNetwork: true, maxPixels: ArtworkTile.decodedEdge(for: 80))
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func accessibilityPerformPress() -> Bool {
        isEnabled && sendAction(action, to: target)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 { performClick(nil) }
        else { super.keyDown(with: event) }
    }

    override func draw(_ dirtyRect: NSRect) {
        if isHighlighted {
            NSColor.selectedContentBackgroundColor.withAlphaComponent(0.2).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        }
    }
}

// MARK: - Pinned ranking

/// The row supplies its hover treatment; the enclosing button owns keyboard focus and activation.
@MainActor
private final class AKPinnedRankingButton: NSButton {
    var surfaceSettings: () -> (systemTransparency: Bool, systemContrast: Bool, lessTransparency: Bool, moreContrast: Bool) = { AKLayout.cardSurface } {
        didSet { needsDisplay = true }
    }
    override var focusRingMaskBounds: NSRect { bounds }

    override func draw(_ dirtyRect: NSRect) {
        let settings = surfaceSettings()
        if PinnedFooterBacking.isOpaque(reduceTransparency: settings.systemTransparency, systemContrast: settings.systemContrast,
                                         lessTransparency: settings.lessTransparency, moreContrast: settings.moreContrast) {
            BrandTokens.appBackground.nsColor.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 3, dy: 1), xRadius: 6, yRadius: 6).fill()
        }
        super.draw(dirtyRect)
    }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds.insetBy(dx: 3, dy: 1), xRadius: 6, yRadius: 6).fill()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 {
            performClick(nil)
        } else {
            super.keyDown(with: event)
        }
    }
}

/// A native board pager. It remains page content, not a shell toolbar item.
@MainActor
final class AKRankingsPager: NSView {
    private let label = AKPageLabel(labelWithString: "")
    private var buttons: [RankingsPagerAction: NSButton] = [:]
    private var state = RankingsPagerState(page: 1, totalPages: 1)
    private var prefix = "fst.rankings"
    var onChange: ((Int) -> Void)?

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let stack = NSStackView(views: [card(button(.first, "First Page", "backward.end.fill"), minimum: 44),
                                        card(button(.previous, "Previous Page", "chevron.left"), minimum: 44),
                                        card(label, minimum: 52),
                                        card(button(.next, "Next Page", "chevron.right"), minimum: 44),
                                        card(button(.last, "Last Page", "forward.end.fill"), minimum: 44)])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        label.alignment = .center
        label.cell?.setAccessibilityElement(false)
        label.setAccessibilityElement(true)
        label.setAccessibilityChildren([])
        label.setAccessibilityRole(.incrementor)
        label.setAccessibilityLabel("Page")
        label.adjust = { [weak self] action in self?.navigate(action) ?? false }
        addSubview(stack)
        let controls = stack.arrangedSubviews.compactMap { $0.subviews.first { $0 is NSControl } }
        setAccessibilityChildren(controls)
        setAccessibilityChildrenInNavigationOrder(controls)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor), stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor), heightAnchor.constraint(greaterThanOrEqualToConstant: 48),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    /// - Parameter page: Pending page on this board; another action can supersede it.
    func request(_ page: Int) {
        show(RankingsPagerState(page: page, totalPages: state.totalPages), prefix: prefix)
    }

    /// - Parameters:
    ///   - state: The committed page count.
    ///   - prefix: The board's native identifier family.
    func show(_ state: RankingsPagerState, prefix: String = "fst.rankings") {
        self.state = state
        self.prefix = prefix
        label.stringValue = state.label
        label.spokenValue = state.accessibilityValue
        label.setAccessibilityIdentifier("\(prefix).page-info")
        for (action, button) in buttons {
            button.isEnabled = state.destination(for: action) != nil
            button.setAccessibilityIdentifier("\(prefix).page-\(action.rawValue)")
        }
    }

    private func button(_ action: RankingsPagerAction, _ title: String, _ symbol: String) -> NSButton {
        let button = AKPagerButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: title) ?? NSImage(),
                                   target: self, action: #selector(tapped(_:)))
        button.bezelStyle = .regularSquare
        button.isBordered = false
        button.tag = RankingsPagerAction.allCases.firstIndex(of: action) ?? 0
        button.toolTip = title
        button.setAccessibilityLabel(title)
        button.setAccessibilityRole(.button)
        button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        buttons[action] = button
        return button
    }

    /// - Parameters:
    ///   - content: The one native control or page badge on the card.
    ///   - minimum: The minimum native target width.
    /// - Returns: The shared content material without an extra accessibility stop.
    private func card(_ content: NSView, minimum: CGFloat) -> AKCardView {
        let card = AKCardView()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.setAccessibilityElement(false)
        if content === label {
            label.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(label)
            NSLayoutConstraint.activate([
                label.centerYAnchor.constraint(equalTo: card.centerYAnchor),
                label.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 6),
                label.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -6),
            ])
        } else {
            AKLayout.pin(content, in: card)
        }
        card.widthAnchor.constraint(greaterThanOrEqualToConstant: minimum).isActive = true
        return card
    }

    @objc private func tapped(_ sender: NSButton) {
        let index = sender.tag
        guard RankingsPagerAction.allCases.indices.contains(index) else { return }
        _ = navigate(RankingsPagerAction.allCases[index])
    }

    /// - Parameter action: The step requested by a button or the adjustable page value.
    /// - Returns: Whether the board accepted a navigation request.
    private func navigate(_ action: RankingsPagerAction) -> Bool {
        guard let destination = state.destination(for: action), let onChange else { return false }
        onChange(destination)
        return true
    }
}

/// The borderless action shares its card's hit and accessibility frame; no bezel outsets belong to it.
private final class AKPagerButton: NSButton {
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0) }
    override func alignmentRect(forFrame frame: NSRect) -> NSRect { frame }
    override func frame(forAlignmentRect alignmentRect: NSRect) -> NSRect { alignmentRect }

    override func accessibilityFrame() -> NSRect {
        guard let card = superview, let window else { return super.accessibilityFrame() }
        return window.convertToScreen(card.convert(card.bounds, to: nil))
    }
}

/// NSTextField's default AX value mirrors the compact visual string, including the slash.
private final class AKPageLabel: NSTextField {
    var spokenValue = ""
    var adjust: ((RankingsPagerAction) -> Bool)?
    override func accessibilityValue() -> String? { spokenValue }
    override func accessibilityFrame() -> NSRect {
        guard let card = superview, let window else { return super.accessibilityFrame() }
        return window.convertToScreen(card.convert(card.bounds, to: nil))
    }
    override func accessibilityPerformIncrement() -> Bool { adjust?(.next) ?? false }
    override func accessibilityPerformDecrement() -> Bool { adjust?(.previous) ?? false }
}

/// Shared native settings and navigation primitives for rankings surfaces.
@MainActor
enum AKRankingSupport {
    /// - Parameter context: The shell's Settings-visible instruments.
    /// - Returns: The chart order shared by native shell and ranking preferences.
    static func instruments(_ context: AKContext) -> [Instrument] {
        Instrument.allCases.filter(context.visibleInstruments.contains)
    }
    /// - Returns: Whether experimental rankings are enabled.
    static var experimental: Bool { UserDefaults.standard.bool(forKey: ExperimentalRanks.storageKey) }
    /// - Returns: The saved metric, coerced by the experimental switch.
    static var savedMetric: RankingMetric {
        PagePreferenceStore().value(PagePreferences.leaderboardsRankBy).coerced(experimentalRanks: experimental)
    }
    /// - Parameter metric: The metric to share across boards.
    static func save(_ metric: RankingMetric) { PagePreferenceStore().set(PagePreferences.leaderboardsRankBy, metric) }
    /// - Parameter type: The band type raw value.
    /// - Returns: The known band size, defaulting to Duos.
    static func band(_ type: String) -> BandType { BandType(rawValue: type) ?? .duets }
    /// - Parameters:
    ///   - session: The process-wide session.
    ///   - account: An account ID.
    /// - Returns: Whether that account is selected.
    static func selected(_ session: FestivalSession, _ account: String) -> Bool {
        guard let selected = session.selectedPlayer?.accountId else { return false }
        return selected.caseInsensitiveCompare(account) == .orderedSame
    }
    /// - Parameters:
    ///   - context: The active feature context.
    ///   - entry: The account row.
    static func open(_ context: AKContext, _ entry: AccountRankingEntry) {
        guard entry.hasAccount else { return }
        context.navigator?.push(selected(context.session, entry.accountId) ? .statistics : AccountRankingRow.route(entry))
    }
    /// - Parameters:
    ///   - context: The active feature context.
    ///   - entry: The band row.
    ///   - type: The band size.
    static func open(_ context: AKContext, _ entry: BandRankingEntry, _ type: BandType) {
        context.navigator?.push(BandRankingRow.route(entry, bandType: type))
    }
    /// - Parameters:
    ///   - entry: The song band row.
    ///   - type: The band size.
    /// - Returns: The band page, retaining all known routing keys.
    static func route(_ entry: SongBandLeaderboardEntry, _ type: BandType) -> AppRoute {
        .band(bandId: entry.bandId, name: entry.membersLabel.isEmpty ? nil : entry.membersLabel, bandType: type.rawValue, teamKey: entry.teamKey)
    }

    /// Presents the same command behind a native toolbar action and its menu-bar counterpart.
    /// - Parameters:
    ///   - options: Stable id and readable label pairs.
    ///   - selected: The currently applied id.
    ///   - action: The page's validated selection action.
    ///   - view: The toolbar anchor's owning view.
    static func menu(_ options: [(String, String)], selected: String, action: @escaping (String) -> Void, from view: NSView) {
        let menu = NSMenu()
        for (id, title) in options {
            let item = AKRankingMenuItem(title: title, action: action, id: id)
            item.representedObject = id
            item.state = id == selected ? .on : .off
            menu.addItem(item)
        }
        if let event = NSApp.currentEvent {
            NSMenu.popUpContextMenu(menu, with: event, for: view)
        }
    }
}

/// An AppKit menu item that retains its validated action for the life of its menu.
@MainActor
private final class AKRankingMenuItem: NSMenuItem {
    private let handler: (String) -> Void
    private let id: String

    init(title: String, action: @escaping (String) -> Void, id: String) {
        handler = action
        self.id = id
        super.init(title: title, action: #selector(selectOption), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    @objc private func selectOption() { handler(id) }
}
#endif
