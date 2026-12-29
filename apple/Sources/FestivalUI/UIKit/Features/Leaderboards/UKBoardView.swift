#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Column material decoration
/// One decoration behind the rows section. It owns exactly one material per populated
/// column and re-derives their frames from item attributes during layout invalidations,
/// not during `scrollViewDidScroll`.
@MainActor
final class UKBoardMaterialDecorationView: UICollectionReusableView {
    static let reuseIdentifier = "UKBoardMaterialDecorationView"
    private(set) var materials: [UKCardView] = []
    private var decorationFrame: CGRect?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        clipsToBounds = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func apply(_ layoutAttributes: UICollectionViewLayoutAttributes) {
        super.apply(layoutAttributes)
        decorationFrame = layoutAttributes.frame
        refreshMaterials()
    }

    /// Re-reads the column item attributes after a self-sizing invalidation settles.
    func refreshMaterials() {
        guard let board = owningBoard() else {
            materials.forEach { $0.isHidden = true }
            return
        }
        guard let decorationFrame else { return }
        let columns = board.materialColumns()
        while materials.count < columns.count {
            let card = UKCardView(cornerRadius: UKLeaderboardMetrics.cardRadius)
            card.isUserInteractionEnabled = false
            card.isAccessibilityElement = false
            card.accessibilityElementsHidden = true
            card.translatesAutoresizingMaskIntoConstraints = true
            addSubview(card)
            materials.append(card)
        }
        while materials.count > columns.count {
            materials.removeLast().removeFromSuperview()
        }
        for (index, material) in materials.enumerated() {
            guard index < columns.count else {
                material.isHidden = true
                continue
            }
            let column = columns[index]
            material.isHidden = false
            material.frame = column.frame.offsetBy(
                dx: -decorationFrame.minX, dy: -decorationFrame.minY
            )
        }
        board.materialDecorationDidApply(materialCount: columns.count)
    }

    /// Brings all column cards in together without moving them.
    func fadeInSurfaces() {
        materials.filter { !$0.isHidden }.forEach {
            UKFadeIn.fadeIn($0, staggerIndex: 0, rises: false)
        }
    }

    private func owningBoard() -> UKBoardView? {
        var view: UIView? = superview
        while let candidate = view {
            if let board = candidate as? UKBoardView { return board }
            view = candidate.superview
        }
        return nil
    }
}

// MARK: - Host cell

/// A self-sizing cell that hosts one arbitrary view (a board's title, count, status or
/// song header), pinned to the cell's content with optional insets.
final class UKBoardHostCell: UKSelfSizingCell {
    /// Reuse identifier.
    static let reuseIdentifier = "UKBoardHostCell"
    /// Separate reuse pool for rows that draw their own card, without a cell-owned rim or separator.
    static let bareReuseIdentifier = "UKBoardBareRow"
    private var hosted: UIView?
    private var bareKind: UKLeaderboardRow.Kind?

    /// Rebinds flat content without allocating group-card decorations that would always be hidden.
    ///
    /// - Parameter row: The read-only row owning its complete surface.
    func bindBare(_ row: UKLeaderboardRow) {
        if bareKind != row.kind || hosted == nil {
            host(row.make())
            bareKind = row.kind
        }
        if let hosted { row.apply(hosted) }
    }

    /// Hosts a view, replacing the previous one.
    ///
    /// - Parameter view: The view to show.
    func host(_ view: UIView) {
        guard hosted !== view else { return }
        hosted?.removeFromSuperview()
        view.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: contentView.leadingAnchor), view.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            view.topAnchor.constraint(equalTo: contentView.topAnchor), view.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])
        hosted = view
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        guard bareKind == nil else { return }
        hosted?.removeFromSuperview()
        hosted = nil
    }
}

// MARK: - Compact solo score rows

/// Amortizes collection-cell realization across four compact solo scores. Every score
/// still has its own native action, spoken parts, separator and exact fitted height.
private final class UKScoreBlockCell: UKSelfSizingCell {
    static let reuse = "UKScoreBlockCell"
    static let capacity = 4
    private let stack = UIStackView()
    private var slots: [(part: UIView, control: UKCardRowControl, divider: UKHairlineView)] = []
    private var signatures: [String?] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        stack.axis = .vertical
        contentView.ukPin(stack)
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Rebinds the current chunk, hiding any surplus slots on an incomplete last chunk.
    func bind(_ inputs: [UKLeaderboardRow], startsAt start: Int) {
        for (i, row) in inputs.enumerated() {
            if i == slots.count {
                let part = row.make()
                let control = UKCardRowControl(content: part, selectedBand: row.isSelectedBand, onTap: row.onTap)
                if part is UKSongScoreRowView { part.isUserInteractionEnabled = true }
                let divider = UKHairlineView(leadingInset: UKLeaderboardMetrics.horizontalPadding)
                stack.addArrangedSubview(divider)
                stack.addArrangedSubview(control)
                slots.append((part, control, divider))
                signatures.append(nil)
            }
            let slot = slots[i]
            let prior = signatures[i]
            if prior != nil, prior != row.bindingSignature, UKInPlaceRefresh.isReconcilingInPlace {
                UKInPlaceValueUpdater.crossfade(slot.part, motion: .resolve(reason: .backgroundSync, hasLoadedContent: true,
                    reduceMotion: UKAccessibility.reduceMotion, stillBackground: DebugAnimationOverride.stillBackground,
                    keepFades: DebugAnimationOverride.keepFades, fadeInEnabled: UKFadeIn.isEnabled)) { row.apply(slot.part) }
            } else {
                row.apply(slot.part)
            }
            signatures[i] = row.bindingSignature
            slot.control.onTap = row.onTap
            slot.control.isUserInteractionEnabled = row.onTap != nil
            slot.control.isHidden = false
            slot.divider.isHidden = start + i == 0
        }
        for slot in slots.dropFirst(inputs.count) {
            slot.control.isHidden = true
            slot.control.onTap = nil
            slot.divider.isHidden = true
        }
        for index in inputs.count..<signatures.count { signatures[index] = nil }
    }

    /// The individual score's frame, not the chunk used to realize it.
    func frame(of index: Int, in view: UIView) -> CGRect? {
        guard slots.indices.contains(index), !slots[index].control.isHidden else { return nil }
        let control = slots[index].control
        return control.convert(control.bounds, to: view)
    }
}

// MARK: - Board view

/// The scaffold of a paginated board (Full Rankings, Band Rankings, the song boards, Score
/// History): a list of header views and group-card rows in a collection view under a
/// ``UKReloadGate``, with bottom chrome (the player's footer and the pager) pinned over
/// the bottom edge above the scrolling rows.
///
/// Rows use ``UKLeaderboardRowCell`` or a small chunk of compact solo scores, laid out in `columns` columns
/// (row-major pairs in wide landscape, pattern `wide-columns`). One column keeps its
/// group card; two columns draw every paired row as its own card (leaderboard-row R10).
/// Headers scroll with the rows.
@MainActor
final class UKBoardView: UIView, UICollectionViewDelegate, UKScrollReflowSource {
    private static let headReuseIdentifierCapacity = 12
    /// Padding under a pager inside its board chrome slot.
    static var pagerBottomPadding: CGFloat { BottomChromeSpacing.pagerBottomPadding }
    private enum Section: Hashable { case head, rows, tail }
    private struct Item: Hashable {
        let id: String
        let isRow: Bool
        var isBlock = false
        var blockStart: Int? {
            guard isBlock, id.hasPrefix("block:"), let ordinal = Int(id.dropFirst(6)) else { return nil }
            return ordinal * UKScoreBlockCell.capacity
        }
    }

    /// The reload gate around the list.
    let gate: UKReloadGate
    /// The list.
    let collectionView: UKScrollReflowCollectionView
    /// The bottom chrome: the player's footer, then the pager. Empty hides the fade.
    let chrome = UKChromeContainerStack()
    private let listHost = UIView()
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var bottomEdge: UKScrollEdge?
    private var headReuseIdentifiers = UKIdentityReusePool<String>(
        identifierPrefix: "UKBoardHostCell", capacity: UKBoardView.headReuseIdentifierCapacity
    )
    private var heads: [String: UIView] = [:]
    private var headOrder: [String] = []
    private var tailOrder: [String] = []
    private var rows: [String: UKLeaderboardRow] = [:]
    private var rowOrder: [String] = []
    private var rowIndex: [String: Int] = [:]
    private var rowSignatures: [String: String] = [:]
    private nonisolated(unsafe) var voiceOverObserver: NSObjectProtocol?
    private var focusedRow: String?
    #if DEBUG
    private var voiceOverOverride: Bool?
    private var focusViewOverride: ((String) -> UIView?)?
    #endif
    private var voiceOverRunning: Bool {
        #if DEBUG
        if let voiceOverOverride { return voiceOverOverride }
        #endif
        return UIAccessibility.isVoiceOverRunning
    }
    private var accessibilityPost: (UIView) -> Void = { UIAccessibility.post(notification: .layoutChanged, argument: $0) }
    private var refreshReason: InPlaceRefreshReason = .userIntentChange
    private var blockSize = 1
    private var pendingBlockLanding: (
        id: String, position: UICollectionView.ScrollPosition,
        scrolledBarTopInset: CGFloat, clearingHeader: String?
    )?
    private var pendingSnapshot: (() -> Void)?
    private var reflowSettleToken: NSObjectProtocol?
    private var lastChromeHeight: CGFloat = -1
    private var lastViewportSize: CGSize = .zero
    private var windowLayout: DeviceLayout = .standardPhone
    private var hasVerticalBottomTools = false
    private var hasBottomRowTools = false
    private weak var chromeBottomPaddingConstraint: NSLayoutConstraint?
    private var layoutObservation: UKObservation?
    private var restoringHeadOffset = false
    private var gatePageBottom: NSLayoutConstraint!
    private var gateChromeTop: NSLayoutConstraint!
    private var chromeBottom: NSLayoutConstraint!
    private lazy var rowAnchor = UKBottomRowAnchor(
        bottom: chromeBottom,
        slotBottomPadding: Self.pagerBottomPadding
    )
    /// The current downward rail-alignment offset applied to the board's bottom chrome.
    var rowAnchorOffset: CGFloat { rowAnchor.offset }
    private var loadingAboveChrome = false
    private var debugAppliedMaterialCount = 0
    #if DEBUG
    private let materialProbe = UIView()
    private let probesMaterials = ProcessInfo.processInfo.environment["FST_DEBUG_BOARD_MATERIALS"] == "1"
    #endif

    /// Columns of rows; change through ``setColumns(_:)``.
    private(set) var columns = 1
    /// Inset above the first and below the last row of the rows section.
    var rowsInsets = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16) {
        didSet { collectionView.collectionViewLayout.invalidateLayout() }
    }
    /// Inset around the header section.
    var headInsets = NSDirectionalEdgeInsets(top: 8, leading: 16, bottom: 0, trailing: 16) {
        didSet { collectionView.collectionViewLayout.invalidateLayout() }
    }
    /// Inset around the tail section (the player's row that follows the rows at accessibility sizes).
    var tailInsets = NSDirectionalEdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16) {
        didSet { collectionView.collectionViewLayout.invalidateLayout() }
    }
    /// Every row is its own card (Score History) instead of a segment of one group card.
    var separateCards = false {
        didSet {
            guard separateCards != oldValue else { return }
            debugAppliedMaterialCount = 0
            collectionView.collectionViewLayout.invalidateLayout()
            reconfigureRows()
            updateMaterialProbe()
        }
    }
    private var rowsAreCards: Bool { separateCards || columns > 1 }
    /// Space between groups in the rows section, not between parts of a grouped card.
    var rowSpacing: CGFloat = 0 {
        didSet { collectionView.collectionViewLayout.invalidateLayout() }
    }
    /// Called as the list scrolls.
    var onScroll: ((UIScrollView) -> Void)?
    /// Called after layout so the page can re-measure (width for fitted columns, columns).
    var onLayout: (() -> Void)?
    /// Decides the number of columns for the board's width; nil keeps one.
    var columnsProvider: ((CGFloat) -> Int)?
    /// Whether the current chrome contains a pager that shares the Duo Search row.
    var alignsToSearchRow = false {
        didSet {
            guard alignsToSearchRow != oldValue else { return }
            updateRowAnchor()
        }
    }
    /// Called when the chrome's measured height changed.
    var onChromeChange: (() -> Void)?

    /// Creates the scaffold.
    ///
    /// - Parameters:
    ///   - gateKey: The gate's initial key.
    ///   - isLoading: Whether a load is in flight.
    ///   - spinnerLabel: Spoken spinner label.
    ///   - spinnerIdentifier: Spinner identifier.
    ///   - retainsFrame: Keep the list laid out while a page reloads (song boards).
    ///   - shell: The window layout publisher for changes to the hinge.
    init(
        gateKey: AnyHashable, isLoading: Bool, spinnerLabel: String, spinnerIdentifier: String?, retainsFrame: Bool,
        shell: UKShellState?
    ) {
        gate = UKReloadGate(
            key: gateKey, isLoading: isLoading, spinnerLabel: spinnerLabel, spinnerIdentifier: spinnerIdentifier,
            retainsFrame: retainsFrame
        )
        let layoutBox = LayoutBox()
        let layout = UICollectionViewCompositionalLayout { section, environment in
            layoutBox.board?.makeSection(section, environment: environment)
        }
        layout.register(
            UKBoardMaterialDecorationView.self,
            forDecorationViewOfKind: UKBoardMaterialDecorationView.reuseIdentifier
        )
        collectionView = UKScrollReflowCollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: .zero)
        layoutBox.board = self
        backgroundColor = .clear
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        collectionView.ukScrollsOnlyWhenOverflowing()
        collectionView.contentInsetAdjustmentBehavior = .automatic
        collectionView.register(UKLeaderboardRowCell.self, forCellWithReuseIdentifier: UKLeaderboardRowCell.reuseIdentifier)
        headReuseIdentifiers.allIdentifiers.forEach {
            collectionView.register(UKBoardHostCell.self, forCellWithReuseIdentifier: $0)
        }
        collectionView.register(UKBoardHostCell.self, forCellWithReuseIdentifier: UKBoardHostCell.bareReuseIdentifier)
        collectionView.register(UKScoreBlockCell.self, forCellWithReuseIdentifier: UKScoreBlockCell.reuse)
        reflowSettleToken = collectionView.ukScrollReflowOnSettle { [weak self] in self?.flushPendingSnapshot() }
        voiceOverObserver = NotificationCenter.default.addObserver(
            forName: UIAccessibility.voiceOverStatusDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.reconfigureRows() } }
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        listHost.translatesAutoresizingMaskIntoConstraints = false
        listHost.addSubview(collectionView)
        gate.contentView.addSubview(listHost)
        addSubview(gate)
        chrome.axis = .vertical
        chrome.spacing = 0
        chrome.alignment = .fill
        chrome.translatesAutoresizingMaskIntoConstraints = false
        chrome.scrollTarget = collectionView
        addSubview(chrome)
        #if DEBUG
        if probesMaterials {
            materialProbe.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
            materialProbe.isAccessibilityElement = true
            materialProbe.accessibilityIdentifier = "fst.debug.board-materials"
            materialProbe.accessibilityLabel = "Board material count"
            materialProbe.accessibilityTraits = .staticText
            materialProbe.isUserInteractionEnabled = false
            addSubview(materialProbe)
        }
        #endif
        let bottom = safeAreaLayoutGuide.bottomAnchor
        gatePageBottom = gate.bottomAnchor.constraint(equalTo: bottomAnchor)
        gateChromeTop = gate.bottomAnchor.constraint(equalTo: chrome.topAnchor)
        gatePageBottom.isActive = true
        chromeBottom = chrome.bottomAnchor.constraint(equalTo: bottom)
        NSLayoutConstraint.activate([
            gate.leadingAnchor.constraint(equalTo: leadingAnchor), gate.trailingAnchor.constraint(equalTo: trailingAnchor),
            gate.topAnchor.constraint(equalTo: topAnchor),
            listHost.leadingAnchor.constraint(equalTo: gate.contentView.leadingAnchor), listHost.trailingAnchor.constraint(equalTo: gate.contentView.trailingAnchor),
            listHost.topAnchor.constraint(equalTo: gate.contentView.topAnchor), listHost.bottomAnchor.constraint(equalTo: gate.contentView.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: listHost.leadingAnchor), collectionView.trailingAnchor.constraint(equalTo: listHost.trailingAnchor),
            collectionView.topAnchor.constraint(equalTo: listHost.topAnchor), collectionView.bottomAnchor.constraint(equalTo: listHost.bottomAnchor),
            chrome.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor),
            chrome.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor),
            chromeBottom,
        ])
        bottomEdge = UKScrollEdge(scrollView: collectionView, bottomOverlays: chrome)
        configureDataSource()
        layoutObservation = UKObservation { [weak self] in
            let latest = shell?.layout ?? .standardPhone
            let latestHasVerticalBottomTools = shell?.hasVerticalBottomTools ?? false
            let latestHasBottomRowTools = shell?.hasBottomRowTools ?? false
            _ = shell?.splitSelection
            guard let self else { return }
            let hingeChanged = windowLayout.splitHinge != latest.splitHinge
            windowLayout = latest
            hasVerticalBottomTools = latestHasVerticalBottomTools
            hasBottomRowTools = latestHasBottomRowTools
            updateRowAnchor()
            if columns > 1 && hingeChanged {
                collectionView.refitHorizontalColumns(animated: true)
                setNeedsLayout()
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { if let voiceOverObserver { NotificationCenter.default.removeObserver(voiceOverObserver) } }

    private final class LayoutBox {
        weak var board: UKBoardView?
    }

    // MARK: Data

    private func configureDataSource() {
        dataSource = UICollectionViewDiffableDataSource<Section, Item>(collectionView: collectionView) { [weak self] collectionView, indexPath, item in
            guard let self else { return nil }
            if item.isRow {
                if separateCards, let row = rows[item.id], row.bare, row.kind == .history {
                    let cell = collectionView.dequeueReusableCell(withReuseIdentifier: UKBoardHostCell.bareReuseIdentifier, for: indexPath) as! UKBoardHostCell
                    cell.bindBare(row)
                    return cell
                }
                if item.isBlock, let start = item.blockStart {
                    let cell = collectionView.dequeueReusableCell(withReuseIdentifier: UKScoreBlockCell.reuse, for: indexPath) as! UKScoreBlockCell
                    let inputs = start < rowOrder.count
                        ? rowOrder[start..<min(start + UKScoreBlockCell.capacity, rowOrder.count)].compactMap { rows[$0] }
                        : []
                    cell.bind(inputs, startsAt: start)
                    return cell
                }
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: UKLeaderboardRowCell.reuseIdentifier, for: indexPath
                ) as! UKLeaderboardRowCell
                if let row = rows[item.id] {
                    let index = rowIndex[item.id] ?? 0
                    cell.configure(
                        row,
                        segment: rowsAreCards
                            ? FestivalGroupSegment(isFirst: true, isLast: true)
                            : .position(index: index, count: rowOrder.count, columns: columns),
                        grouped: !rowsAreCards
                    )
                }
                return cell
            }
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: headReuseIdentifiers.identifier(for: item.id), for: indexPath
            ) as! UKBoardHostCell
            if let view = heads[item.id] { cell.host(view) }
            return cell
        }
    }

    /// Replaces the list's content.
    ///
    /// - Parameters:
    ///   - headViews: Header views in order, with stable ids.
    ///   - rowItems: Rows in order, with stable ids.
    ///   - tailViews: Footer views in order, with stable ids.
    ///   - keepingHeadUnderBar: The scrolled-away header to keep above the viewport.
    func setContent(
        headViews: [(id: String, view: UIView)], rowItems: [(id: String, row: UKLeaderboardRow)],
        tailViews: [(id: String, view: UIView)] = [], keepingHeadUnderBar: String? = nil,
        refreshReason: InPlaceRefreshReason = .userIntentChange
    ) {
        if refreshReason != .userIntentChange,
           collectionView.ukScrollReflowIsActive
           || collectionView.isTracking || collectionView.isDragging || collectionView.isDecelerating {
            pendingSnapshot = { [weak self] in
                self?.setContent(
                    headViews: headViews, rowItems: rowItems, tailViews: tailViews,
                    keepingHeadUnderBar: keepingHeadUnderBar, refreshReason: refreshReason
                )
            }
            return
        }
        pendingSnapshot = nil
        self.refreshReason = refreshReason
        pendingBlockLanding = nil
        var seen = Set<String>()
        let rowItems = rowItems.filter { seen.insert($0.id).inserted }
        let priorFocus = voiceOverRunning ? focusedRow ?? focusedLogicalRow() : nil
        let oldOrder = rowOrder
        let oldSignatures = rowSignatures
        let nextHeadOrder = headViews.map(\.id)
        let nextRowOrder = rowItems.map(\.id)
        let nextTailOrder = tailViews.map(\.id)
        let nextSignatures = Dictionary(uniqueKeysWithValues: rowItems.compactMap { item in
            item.row.bindingSignature.map { (item.id, $0) }
        })
        let changed = Set(nextRowOrder.filter { nextSignatures[$0] == nil || oldSignatures[$0] != nextSignatures[$0] })
        let visible = collectionView.indexPathsForVisibleItems.compactMap { path -> String? in
            guard let item = dataSource.itemIdentifier(for: path), item.isRow else { return nil }
            if let start = item.blockStart { return oldOrder.indices.contains(start) ? oldOrder[start] : nil }
            return item.id
        }
        let leading = ukScrollReflowPosition(in: collectionView)?.anchor.identifier
        let anchor = leading?.hasPrefix("row:") == true ? String(leading!.dropFirst(4)) : visible.first
        let plan = InPlaceDiffPlan(old: oldOrder, new: nextRowOrder, visible: visible, anchor: anchor, reconfigured: changed)
        let offset = collectionView.contentOffset.y
        let capturedViewportY = plan.survivingAnchor.flatMap { rowFrame($0) }.map { $0.minY - offset }
        let preMinOffset = -collectionView.adjustedContentInset.top
        let wasAtTop = offset <= preMinOffset + 0.5
        (nextHeadOrder + nextTailOrder).forEach {
            _ = headReuseIdentifiers.identifier(for: $0)
        }
        if refreshReason == .userIntentChange,
           headOrder != nextHeadOrder || rowOrder != nextRowOrder || tailOrder != nextTailOrder {
            collectionView.ukScrollReflowIntentDidChange()
        }
        heads = Dictionary(uniqueKeysWithValues: (headViews + tailViews).map { ($0.id, $0.view) })
        headOrder = nextHeadOrder
        tailOrder = nextTailOrder
        let tailIDs = nextTailOrder
        rows = Dictionary(uniqueKeysWithValues: rowItems.map { ($0.id, $0.row) })
        rowOrder = nextRowOrder
        rowIndex = Dictionary(uniqueKeysWithValues: rowOrder.enumerated().map { ($1, $0) })
        rowSignatures = nextSignatures
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.head, .rows, .tail])
        let headItems = headOrder.map { Item(id: $0, isRow: false) }
        let rowItemsList = snapshotRowItems()
        let tailItems = tailIDs.map { Item(id: $0, isRow: false) }
        snapshot.appendItems(headItems, toSection: .head)
        snapshot.appendItems(rowItemsList, toSection: .rows)
        snapshot.appendItems(tailItems, toSection: .tail)
        let existing = Set(dataSource.snapshot().itemIdentifiers)
        let rowChanges: [Item]
        if blockSize > 1 {
            let ordinals = Set(Self.changedBlocks(old: oldOrder, new: rowOrder, changed: changed, size: blockSize))
            rowChanges = rowItemsList.filter { item in
                guard let start = item.blockStart else { return false }
                return ordinals.contains(start / blockSize) && existing.contains(item)
            }
        } else {
            rowChanges = rowItemsList.filter { existing.contains($0) && (changed.contains($0.id) || !oldOrder.contains($0.id)) }
        }
        snapshot.reconfigureItems((headItems + tailItems).filter { existing.contains($0) } + rowChanges)
        // Diffing against estimated heights can clamp the old offset before the result fits.
        restoringHeadOffset = keepingHeadUnderBar != nil
        let motion = InPlaceRefreshMotion.resolve(
            reason: self.refreshReason, hasLoadedContent: !oldOrder.isEmpty,
            reduceMotion: UKAccessibility.reduceMotion,
            stillBackground: DebugAnimationOverride.stillBackground,
            keepFades: DebugAnimationOverride.keepFades,
            fadeInEnabled: UKFadeIn.isEnabled
        )
        UKInPlaceRefresh.reconcile {
            let animate = self.refreshReason != .userIntentChange && plan.animatesStructure
                && motion.animatesDifferences && !self.voiceOverRunning
            let update = {
                self.dataSource.apply(snapshot, animatingDifferences: animate) { [weak self] in
                    guard let self else { return }
                    self.refreshMaterialDecorations()
                    if !animate, self.refreshReason != .userIntentChange,
                       let capturedViewportY, let id = plan.survivingAnchor, let currentFrameMinY = self.rowFrame(id)?.minY {
                        let postOffset = self.collectionView.contentOffset.y
                        let postMinOffset = -self.collectionView.adjustedContentInset.top
                        let postMaxOffset = max(
                            postMinOffset,
                            self.collectionView.contentSize.height - self.collectionView.bounds.height
                                + self.collectionView.adjustedContentInset.bottom
                        )
                        let currentViewportY = currentFrameMinY - postOffset
                        self.collectionView.contentOffset.y = plan.clampedTargetOffset(
                            capturedViewportY: capturedViewportY, currentViewportY: currentViewportY,
                            currentOffset: postOffset, minOffset: postMinOffset, maxOffset: postMaxOffset, wasAtTop: wasAtTop)
                    }
                }
            }
            if animate { update() } else { UIView.performWithoutAnimation { update(); self.collectionView.layoutIfNeeded() } }
        }
        if let focus = priorFocus,
           !rowOrder.contains(focus) {
            let fallback = UKDiffableRefreshCoordinator<Section, Item, String>.nearestSibling(to: focus, old: oldOrder, new: rowOrder)
            if let fallback, let view = focusView(for: fallback) {
                accessibilityPost(view)
            }
            focusedRow = nil
        }
        debugAppliedMaterialCount = 0
        updateMaterialProbe()
        if let keepingHeadUnderBar {
            collectionView.layoutIfNeeded()
            scrollPastHead(keepingHeadUnderBar, onlyIfVisible: true)
            restoringHeadOffset = false
            onScroll?(collectionView)
        }
    }

    private func flushPendingSnapshot() {
        guard !collectionView.ukScrollReflowIsActive,
              !collectionView.isTracking, !collectionView.isDragging, !collectionView.isDecelerating,
              let pending = pendingSnapshot else { return }
        pendingSnapshot = nil
        pending()
    }

    /// Marks a logical row as the accessibility focus when a board owns that focus explicitly.
    func setFocusedRow(_ id: String?) { focusedRow = id }

    /// Installs a test-only focus notification sink; production always uses VoiceOver.
    func setAccessibilityPost(_ post: @escaping (UIView) -> Void) { accessibilityPost = post }

    #if DEBUG
    /// Supplies VoiceOver and focus resolution to deterministic host tests.
    func setVoiceOverForTest(_ running: Bool, focusView: @escaping (String) -> UIView?) {
        voiceOverOverride = running
        focusViewOverride = focusView
    }
    #endif

    /// The existing chunk ordinals to reconfigure, excluding newly appended tail chunks.
    static func changedBlocks(old: [String], new: [String], changed: Set<String>, size: Int) -> [Int] {
        let size = max(1, size)
        let oldCount = (old.count + size - 1) / size
        let newCount = (new.count + size - 1) / size
        let first = new.indices.first {
            (!old.indices.contains($0) || old[$0] != new[$0]) || changed.contains(new[$0])
        } ?? new.count
        return min(oldCount, newCount) > 0 && first / size < min(oldCount, newCount)
            ? Array((first / size)..<min(oldCount, newCount)) : []
    }

    private func focusedLogicalRow() -> String? {
        let focused = UIAccessibility.focusedElement(using: .notificationVoiceOver) as? UIView
        var current = focused
        while let view = current {
            if let id = view.accessibilityIdentifier, let match = rowOrder.first(where: { id == $0 || id.hasSuffix(".\($0)") }) { return match }
            if let cell = view as? UICollectionViewCell, let path = collectionView.indexPath(for: cell),
               let item = dataSource.itemIdentifier(for: path), item.isRow, !item.isBlock { return item.id }
            current = view.superview
        }
        return nil
    }

    private func focusView(for id: String) -> UIView? {
        #if DEBUG
        if let focusViewOverride { return focusViewOverride(id) }
        #endif
        guard let index = rowIndex[id] else { return nil }
        let item = blockSize > 1 ? Item(id: "block:\(index / blockSize)", isRow: true, isBlock: true) : Item(id: id, isRow: true)
        guard let path = dataSource.indexPath(for: item) else { return nil }
        return collectionView.cellForItem(at: path)
    }

    /// The row ids in display order.
    var rowIDs: [String] { rowOrder }

    private func snapshotRowItems() -> [Item] {
        let chunked = columns == 1 && !separateCards && rowSpacing == 0
            && !traitCollection.preferredContentSizeCategory.isAccessibilityCategory && !voiceOverRunning && !rowOrder.isEmpty
            && rows.values.allSatisfy { $0.kind == .song && !$0.bare && !$0.isSelectedBand }
        blockSize = chunked ? UKScoreBlockCell.capacity : 1
        return stride(from: 0, to: rowOrder.count, by: blockSize).map {
            Item(id: chunked ? "block:\($0 / blockSize)" : rowOrder[$0], isRow: true, isBlock: chunked)
        }
    }

    /// Sets the number of columns and re-segments the rows.
    ///
    /// - Parameter count: Columns of rows.
    func setColumns(_ count: Int) {
        let next = max(1, count)
        guard next != columns else { return }
        columns = next
        reconfigureRows()
        collectionView.collectionViewLayout.invalidateLayout()
    }

    /// Re-binds every visible row, e.g. after a selection or width change.
    func reconfigureRows() {
        var snapshot = dataSource.snapshot()
        let existing = Set(snapshot.itemIdentifiers)
        if snapshot.sectionIdentifiers.contains(.rows) {
            let old = snapshot.itemIdentifiers(inSection: .rows)
            let next = snapshotRowItems()
            if old != next {
                snapshot.deleteItems(old)
                snapshot.appendItems(next, toSection: .rows)
            }
        }
        if snapshot.sectionIdentifiers.contains(.rows) {
            let rows = snapshot.itemIdentifiers(inSection: .rows)
            snapshot.reconfigureItems(rows.filter(existing.contains))
        }
        dataSource.apply(snapshot, animatingDifferences: false) { [weak self] in
            self?.refreshMaterialDecorations()
        }
    }

    /// Rebinds fitted row models without replacing the mounted board's snapshot,
    /// headers or tail. The logical row order must be unchanged.
    ///
    /// - Parameter rowItems: Rows in the same stable order as the current board.
    /// - Returns: Whether the existing row items were retained and rebound.
    @discardableResult
    func rebindFittedRows(_ rowItems: [(id: String, row: UKLeaderboardRow)]) -> Bool {
        let ids = rowItems.map(\.id)
        guard ids == rowOrder else { return false }
        rows = Dictionary(rowItems.map { ($0.id, $0.row) }, uniquingKeysWith: { first, _ in first })
        reconfigureRows()
        return true
    }

    // MARK: Layout

    private var ownsShellBottomRow: Bool {
        guard window != nil else { return false }
        if let controller = ukOwningViewController,
           controller.ukIsNarrowedBySplit, controller.ukSplitPane == .leading { return false }
        return hasBottomRowTools || hasVerticalBottomTools
    }

    /// Installs a pager and optional offline footnote as pass-through chrome slots.
    ///
    /// - Parameters:
    ///   - pagerView: The pager or combined pager/menu control.
    ///   - top: Padding above the pager.
    ///   - footnote: The optional offline-boundary note below the pager.
    /// - Returns: The padded slots in reading order.
    func installPagerChrome(_ pagerView: UIView, top: CGFloat, footnote: UIView? = nil) -> [UIView] {
        let padding = BottomChromeSpacing.boardPagerBottomPadding(hasShellBottomRow: ownsShellBottomRow)
        let pager = ukChromePadded(pagerView, UIEdgeInsets(
            top: top, left: 0,
            bottom: footnote == nil ? padding : BottomChromeSpacing.pagerToOfflineFootnoteGap, right: 0
        ))
        let last: UIView
        if let footnote {
            last = ukChromePadded(footnote, UIEdgeInsets(top: 0, left: 16, bottom: padding, right: 16))
        } else {
            last = pager
        }
        chromeBottomPaddingConstraint = last.constraints.first {
            ($0.firstItem as? UIView) === (footnote ?? pagerView)
                && $0.firstAttribute == .bottom && ($0.secondItem as? UIView) === last
        }
        return footnote == nil ? [pager] : [pager, last]
    }

    /// Keeps the bottom-most slot's padding current without doing scroll-frame work.
    private func updateChromeBottomPadding() {
        let padding = BottomChromeSpacing.boardPagerBottomPadding(hasShellBottomRow: ownsShellBottomRow)
        if let constraint = chromeBottomPaddingConstraint, abs(constraint.constant - (-padding)) > 0.5 {
            constraint.constant = -padding
            setNeedsLayout()
        }
    }

    /// The narrowest usable card width for a section-wide row plan, including book pose.
    var narrowestRowWidth: CGFloat {
        let frame = rowContentFrame(width: safeAreaLayoutGuide.layoutFrame.width)
        if columns == 2, let band = UKHinge.band(
            in: self, layout: windowLayout, gutter: WideColumns.spacing, contentFrame: frame
        ) {
            return min(band.leadingWidth, band.trailingWidth)
        }
        return max(0, frame.width - WideColumns.spacing * CGFloat(columns - 1)) / CGFloat(columns)
    }

    #if DEBUG
    /// Rendered board-grid geometry for the opt-in layout-parity probe.
    var ukLayoutParityGridMetrics: UKLayoutParitySnapshot.PairedGridMetrics {
        let frame = rowContentFrame(width: safeAreaLayoutGuide.layoutFrame.width)
        let widths: [CGFloat]
        let gap: CGFloat
        if columns == 2, let band = UKHinge.band(
            in: self, layout: windowLayout, gutter: WideColumns.spacing, contentFrame: frame
        ) {
            widths = [band.leadingWidth, band.trailingWidth]
            gap = band.gap
        } else {
            let width = max(0, frame.width - WideColumns.spacing * CGFloat(columns - 1)) / CGFloat(max(1, columns))
            widths = Array(repeating: width, count: max(1, columns))
            gap = columns > 1 ? WideColumns.spacing : 0
        }
        return UKLayoutParitySnapshot.PairedGridMetrics(
            columnCount: max(1, columns), columnWidths: widths.map(Double.init),
            gap: Double(gap), containerWidth: Double(frame.width)
        )
    }
    #endif

    private func makeSection(_ index: Int, environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection? {
        let isRows = index == 1
        let count = isRows ? columns : 1
        let group: NSCollectionLayoutGroup
        if count > 1 {
            group = makeRowGroup(columns: count, width: environment.container.effectiveContentSize.width)
        } else {
            let estimate = isRows ? UKLeaderboardMetrics.minHeight * CGFloat(blockSize) : 44
            let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(estimate))
            let single = NSCollectionLayoutItem(layoutSize: size)
            group = .vertical(layoutSize: size, subitems: [single])
        }
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = isRows ? rowsInsets : (index == 2 ? tailInsets : headInsets)
        section.interGroupSpacing = isRows
            ? (rowsAreCards && columns > 1 ? UKLeaderboardMetrics.rowGap : rowSpacing)
            : 0
        if isRows && !rowsAreCards {
            section.decorationItems = [
                .background(elementKind: UKBoardMaterialDecorationView.reuseIdentifier)
            ]
        }
        return section
    }

    /// Builds a row-major pair of self-sizing cards, leaving the gutter over an active fold.
    ///
    /// - Parameters:
    ///   - columns: The number of columns selected by ``WideColumns``.
    ///   - width: The collection's effective width before the row margins.
    private func makeRowGroup(columns: Int, width: CGFloat) -> NSCollectionLayoutGroup {
        UKHinge.rowGroup(
            in: self, layout: windowLayout, columns: columns,
            contentFrame: rowContentFrame(width: width),
            estimatedHeight: UKLeaderboardMetrics.minHeight
        )
    }

    private func rowContentFrame(width: CGFloat) -> CGRect {
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let safe = safeAreaLayoutGuide.layoutFrame
        return CGRect(
            x: safe.minX + (rtl ? rowsInsets.trailing : rowsInsets.leading), y: safe.minY,
            width: max(0, width - rowsInsets.leading - rowsInsets.trailing), height: safe.height
        )
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let viewport = safeAreaLayoutGuide.layoutFrame.size
        let keepsEnd = viewport != lastViewportSize && isRestingAtEnd
        lastViewportSize = viewport
        if let columnsProvider, bounds.width > 0 { setColumns(columnsProvider(bounds.width)) }
        updateChromeInset()
        onLayout?()
        refreshMaterialDecorations()
        updateMaterialProbe()
        // Measure the refitted rows before restoring the end, even if the chrome didn't resize.
        if keepsEnd {
            collectionView.layoutIfNeeded()
            restoreEnd()
        }
    }

    private var endOffset: CGFloat {
        let list = collectionView
        return max(-list.adjustedContentInset.top, list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom)
    }

    private var isRestingAtEnd: Bool {
        let list = collectionView
        return lastChromeHeight > 0 && !list.isTracking && !list.isDecelerating
            && list.contentOffset.y > -list.adjustedContentInset.top + 1 && abs(list.contentOffset.y - endOffset) <= 1
    }

    private func restoreEnd() {
        let list = collectionView
        let end = endOffset
        guard abs(list.contentOffset.y - end) > 0.5 else { return }
        list.setContentOffset(CGPoint(x: list.contentOffset.x, y: end), animated: false)
    }

    private func updateChromeInset() {
        let visibleHeight = chrome.arrangedSubviews.isEmpty ? 0 : chrome.bounds.height
        let height = max(0, visibleHeight - rowAnchor.offset)
        if abs(height - lastChromeHeight) > 0.5 {
            let list = collectionView
            let keepsEnd = height > 0 && isRestingAtEnd
            lastChromeHeight = height
            list.keepsRestingEnd = height > 0
            var inset = list.contentInset
            inset.bottom = height
            list.contentInset = inset
            updateGateBottom()
            // A footer can grow on hinge reflow while the last row is already at rest.
            // Keep that row above the fade without moving a board scrolled elsewhere.
            if keepsEnd { restoreEnd() }
            onChromeChange?()
        }
    }

    private func updateRowAnchor() {
        guard window != nil else { return }
        updateChromeBottomPadding()
        let changed = alignsToSearchRow && !ownsShellBottomRow
            ? rowAnchor.update(
                in: self,
                chrome: windowLayout.sectionChrome,
                controlHeight: PageToolMetrics.row(for: windowLayout.sectionChrome).controlHeight
            )
            : rowAnchor.reset()
        if changed { updateChromeInset() }
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        updateRowAnchor()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateRowAnchor()
    }

    // MARK: Delegate

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if !restoringHeadOffset { onScroll?(scrollView) }
    }

    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        guard blockSize == 1 else { return false }
        guard let item = dataSource.itemIdentifier(for: indexPath), item.isRow else { return false }
        return rows[item.id]?.onTap != nil
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        self.collectionView(collectionView, shouldHighlightItemAt: indexPath)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath), item.isRow else { return }
        rows[item.id]?.onTap?()
    }

    // MARK: Scrolling

    /// Scrolls a row into view once its page is shown.
    ///
    /// - Parameters:
    ///   - id: The row's id.
    ///   - animated: Animate the scroll (not under Reduce Motion).
    ///   - position: The row's alignment in the viewport.
    ///   - scrolledBarTopInset: Extra obstruction line below the revealed navigation title.
    ///   - clearingHeader: A preceding header that must remain above the viewport.
    func scrollToRow(
        _ id: String, animated: Bool,
        position: UICollectionView.ScrollPosition = .centeredVertically,
        scrolledBarTopInset: CGFloat = 0, clearingHeader: String? = nil
    ) {
        collectionView.ukScrollReflowIntentDidChange()
        if scrolledBarTopInset > 0 || clearingHeader != nil {
            guard position.contains(.top), let frame = rowFrame(id) else {
                scrollToTop(animated: false)
                return
            }
            if blockSize > 1 {
                pendingBlockLanding = (id, position, scrolledBarTopInset, clearingHeader)
            }
            align(
                frame, at: position, animated: animated,
                scrolledBarTopInset: scrolledBarTopInset, clearingHeader: clearingHeader
            )
            if blockSize > 1, !animated {
                collectionView.layoutIfNeeded()
                finishBlockLanding()
            }
            return
        }
        if blockSize > 1 {
            guard let frame = rowFrame(id) else { return }
            pendingBlockLanding = (id, position, 0, nil)
            align(frame, at: position, animated: animated)
            if !animated {
                collectionView.layoutIfNeeded()
                finishBlockLanding()
            }
            return
        }
        guard let item = dataSource.snapshot().itemIdentifiers.first(where: { $0.id == id && $0.isRow }),
              let path = dataSource.indexPath(for: item) else { return }
        collectionView.scrollToItem(at: path, at: position, animated: animated)
    }

    private func align(
        _ frame: CGRect, at position: UICollectionView.ScrollPosition, animated: Bool,
        scrolledBarTopInset: CGFloat = 0, clearingHeader: String? = nil
    ) {
        let list = collectionView
        let insets = list.adjustedContentInset
        let usable = list.bounds.height - insets.top - insets.bottom
        let topAnchor = position.contains(.top) && scrolledBarTopInset > 0 ? scrolledBarTopInset : insets.top
        if position.contains(.top), scrolledBarTopInset > 0,
           let clearingHeader,
           let header = headFrame(clearingHeader),
           frame.minY - topAnchor < header.maxY {
            scrollToTop(animated: false)
            return
        }
        let targetY: CGFloat
        if position.contains(.centeredVertically) { targetY = frame.midY - usable / 2 - insets.top }
        else if position.contains(.bottom) { targetY = frame.maxY - usable - insets.top }
        else { targetY = frame.minY - topAnchor }
        let y = max(-insets.top, min(endOffset, targetY))
        if abs(list.contentOffset.y - y) > 0.5 {
            list.setContentOffset(CGPoint(x: list.contentOffset.x, y: y), animated: animated)
        }
    }

    private func finishBlockLanding() {
        guard let landing = pendingBlockLanding else { return }
        pendingBlockLanding = nil
        if let frame = rowFrame(landing.id) {
            align(
                frame, at: landing.position, animated: false,
                scrolledBarTopInset: landing.scrolledBarTopInset,
                clearingHeader: landing.clearingHeader
            )
        }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { finishBlockLanding() }
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { pendingBlockLanding = nil }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { flushPendingSnapshot() }
    }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { flushPendingSnapshot() }

    /// Brings the result immediately below a scrolled-away header to the top.
    ///
    /// - Parameters:
    ///   - id: The id of the header that stays out of view.
    ///   - onlyIfVisible: Restore the offset only if the header has scrolled back into view.
    func scrollPastHead(
        _ id: String, onlyIfVisible: Bool = false, scrolledBarTopInset: CGFloat = 0
    ) {
        guard let frame = headFrame(id) else { return }
        let hiddenOffset = frame.maxY - collectionView.adjustedContentInset.top
        guard !onlyIfVisible || collectionView.contentOffset.y < hiddenOffset else { return }
        if scrolledBarTopInset > 0 {
            guard let firstRow = rowOrder.first, let row = rowFrame(firstRow) else {
                scrollToTop(animated: false)
                return
            }
            if row.minY - scrolledBarTopInset < frame.maxY {
                scrollToTop(animated: false)
                return
            }
            let targetY = max(
                -collectionView.adjustedContentInset.top,
                min(endOffset, row.minY - scrolledBarTopInset)
            )
            collectionView.setContentOffset(CGPoint(x: 0, y: targetY), animated: false)
            return
        }
        collectionView.setContentOffset(
            CGPoint(x: 0, y: hiddenOffset + headInsets.bottom), animated: false
        )
    }

    /// Scrolls to the top of the content.
    ///
    /// - Parameter animated: Animate the scroll.
    func scrollToTop(animated: Bool) {
        collectionView.ukScrollReflowIntentDidChange()
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: animated)
    }

    /// The frame of a header in the board's coordinates, for scroll-away tests.
    ///
    /// - Parameter id: The header id.
    /// - Returns: The frame in the list's content coordinates, or nil when not laid out.
    func headFrame(_ id: String) -> CGRect? {
        guard let path = dataSource.indexPath(for: Item(id: id, isRow: false)),
              let attributes = collectionView.layoutAttributesForItem(at: path) else { return nil }
        return attributes.frame
    }

    /// The frame of a row in the list's content coordinates, nil when not laid out.
    ///
    /// - Parameter id: The row id.
    func rowFrame(_ id: String) -> CGRect? {
        if blockSize > 1, let i = rowIndex[id] {
            let path = IndexPath(item: i / blockSize, section: 1)
            if let cell = collectionView.cellForItem(at: path) as? UKScoreBlockCell, cell.window != nil {
                cell.layoutIfNeeded()
                return cell.frame(of: i % blockSize, in: collectionView)
            }
            // A jump may target a score in a never-mounted block. Measure only that
            // block, without first jumping to the collection item's leading edge.
            guard let attributes = collectionView.layoutAttributesForItem(at: path), attributes.size.width > 0 else { return nil }
            let start = i - i % blockSize
            let inputs = rowOrder[start..<min(start + blockSize, rowOrder.count)].compactMap { rows[$0] }
            let sample = UKScoreBlockCell(frame: CGRect(origin: .zero, size: attributes.size))
            traitCollection.performAsCurrent { sample.bind(inputs, startsAt: start) }
            sample.bounds.size.height = UKSelfSizing.fittingHeight(of: sample.contentView, width: attributes.size.width)
            sample.layoutIfNeeded()
            return sample.frame(of: i % blockSize, in: sample.contentView)?
                .offsetBy(dx: attributes.frame.minX, dy: attributes.frame.minY)
        }
        guard let path = dataSource.indexPath(for: Item(id: id, isRow: true)) else { return nil }
        return collectionView.layoutAttributesForItem(at: path)?.frame
    }

    // MARK: Scroll reflow

    func ukScrollReflowPosition(in scrollView: UIScrollView) -> UKScrollReflowPosition? {
        let top = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        let bottom = top + scrollView.bounds.height
            - scrollView.adjustedContentInset.top - scrollView.adjustedContentInset.bottom
        var leading: (String, CGRect)?
        func consider(_ id: String, _ frame: CGRect) {
            guard frame.maxY > top, frame.minY < bottom else { return }
            if let current = leading {
                if abs(frame.minY - current.1.minY) < 0.5 {
                    guard frame.minX < current.1.minX else { return }
                } else if frame.minY >= current.1.minY { return }
            }
            leading = (id, frame)
        }
        for path in collectionView.indexPathsForVisibleItems {
            guard let item = dataSource.itemIdentifier(for: path), item.isRow else { continue }
            if item.isBlock {
                guard let block = collectionView.cellForItem(at: path) as? UKScoreBlockCell,
                      let start = item.blockStart else { continue }
                block.layoutIfNeeded()
                for index in start..<min(start + UKScoreBlockCell.capacity, rowOrder.count) {
                    if let frame = block.frame(of: index - start, in: scrollView) {
                        consider(rowOrder[index], frame)
                    }
                }
            } else if let frame = collectionView.layoutAttributesForItem(at: path)?.frame {
                consider(item.id, frame)
            }
        }
        guard let leading else { return nil }
        return UKScrollReflowPosition(
            anchor: UKScrollReflowAnchor(identifier: "row:\(leading.0)"),
            viewportY: leading.1.minY - top
        )
    }

    func ukScrollReflowFrame(
        for anchor: UKScrollReflowAnchor, in scrollView: UIScrollView
    ) -> CGRect? {
        guard anchor.identifier.hasPrefix("row:") else { return nil }
        return rowFrame(String(anchor.identifier.dropFirst(4)))
    }

    /// Fades the collection's visible content on every result revealed by the reload gate.
    func fadeContentOnReveal() {
        gate.onReveal = { [weak self] in
            self?.loadingAboveChrome = false
            self?.updateGateBottom()
            self?.layoutIfNeeded()
            self?.fadeInRows()
        }
    }

    /// Reserves retained bottom chrome only while the gate is loading its next result.
    func reserveChromeForLoading() {
        loadingAboveChrome = true
        updateGateBottom()
    }

    /// Fades the visible result in as one card (``View/festivalCardSegmentFadeIn(cardIndex:)``).
    ///
    /// - Parameter retainingHead: Keep the already-visible header still during a reload.
    func fadeInRows(retainingHead: Bool = false) {
        collectionView.layoutIfNeeded()
        for indexPath in collectionView.indexPathsForVisibleItems {
            guard !retainingHead || dataSource.sectionIdentifier(for: indexPath.section) != .head,
                  let cell = collectionView.cellForItem(at: indexPath) else { continue }
            UKFadeIn.fadeIn(cell, staggerIndex: 0)
        }
        if !rowsAreCards { materialDecorations().forEach { $0.fadeInSurfaces() } }
    }

    /// The final card spans of the rows section, empty for separate-card boards.
    func materialColumns() -> [UKBoardMaterialColumn] {
        guard !rowsAreCards, !rowOrder.isEmpty else { return [] }
        return UKBoardMaterialPolicy.columns(
            rowCount: rowOrder.count, columns: columns
        ).compactMap { range in
            guard let first = collectionView.layoutAttributesForItem(
                at: IndexPath(item: range.first, section: 1)
            ), let last = collectionView.layoutAttributesForItem(
                at: IndexPath(item: range.last / blockSize, section: 1)
            ) else { return nil }
            let firstHeight = blockSize == 1 ? first.frame.height : UKLeaderboardMetrics.minHeight
            return UKBoardMaterialColumn(frame: first.frame.union(last.frame), firstRowHeight: firstHeight)
        }
    }

    /// Records the decoration's actual reusable-view material count for Debug tests.
    func materialDecorationDidApply(materialCount: Int) {
        debugAppliedMaterialCount = materialCount
        updateMaterialProbe()
    }

    private func updateGateBottom() {
        let aboveChrome = loadingAboveChrome && !chrome.arrangedSubviews.isEmpty
        if gateChromeTop.isActive != aboveChrome {
            gatePageBottom.isActive = false
            gateChromeTop.isActive = false
            if aboveChrome { gateChromeTop.isActive = true } else { gatePageBottom.isActive = true }
            setNeedsLayout()
        }
    }

    private func materialDecorations() -> [UKBoardMaterialDecorationView] {
        collectionView.subviews.compactMap { $0 as? UKBoardMaterialDecorationView }
    }

    private func refreshMaterialDecorations() {
        materialDecorations().forEach { $0.refreshMaterials() }
    }

    private func updateMaterialProbe() {
        #if DEBUG
        guard probesMaterials else { return }
        let rowMaterials = collectionView.visibleCells.compactMap { $0 as? UKLeaderboardRowCell }
            .filter(\.ownsMaterial).count
        materialProbe.accessibilityValue = [
            "\(columns)", "\(debugAppliedMaterialCount)", "\(rowMaterials)",
            "\(liveBackdropLayerCount())",
        ].joined(separator: "/")
        bringSubviewToFront(materialProbe)
        #endif
    }

    #if DEBUG
    private func liveBackdropLayerCount() -> Int {
        guard let window else { return 0 }
        var pending = [window.layer]
        var count = 0
        while let layer = pending.popLast() {
            guard !layer.isHidden else { continue }
            if NSStringFromClass(type(of: layer)) == "UICABackdropLayer" { count += 1 }
            pending.append(contentsOf: layer.sublayers ?? [])
        }
        return count
    }
    #endif
}
#endif
