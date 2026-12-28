#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Search field

extension UKSongsViewController: UISearchResultsUpdating, UISearchBarDelegate {
    func configureSearch() {
        searchController.searchResultsUpdater = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.hidesNavigationBarDuringPresentation = false
        configureFilterSearchBar(searchController.searchBar)
        configureFilterSearchBar(topSearchBar)
        topSearchBar.backgroundColor = .clear
        topSearchBar.setBackgroundImage(UIImage(), for: .any, barMetrics: .default)
        topSearchBar.delegate = self
        navigationItem.hidesSearchBarWhenScrolling = false
        navigationItem.preferredSearchBarPlacement = .stacked
        definesPresentationContext = true
        searchDrawerTransition.isContentUnderBar = { [weak self] in
            SearchDrawerTransitionFill.isContentUnderBar(self?.collectionView)
        }
        addChild(searchDrawerTransition)
        view.addSubview(searchDrawerTransition.view)
        searchDrawerTransition.didMove(toParent: self)
        searchDrawerAccessibility = UKAccessibilityObserver { [weak self] in
            self?.updateSearchDrawerBacking()
            self?.updateScrollChrome()
        }
        registerForTraitChanges([UITraitAccessibilityContrast.self]) { (self: UKSongsViewController, _) in
            self.updateSearchDrawerBacking()
            self.updateScrollChrome()
        }
        updateSearchDrawerBacking()
    }

    private func configureFilterSearchBar(_ searchBar: UISearchBar) {
        searchBar.placeholder = "Search Songs"
        searchBar.autocapitalizationType = .none
        searchBar.overrideUserInterfaceStyle = .dark
        let field = searchBar.searchTextField
        UKSearchFieldAppearance.setPrompt("Search Songs", on: field)
        field.textColor = BrandUIColors.textPrimary
        field.leftView?.tintColor = BrandUIColors.textPrimary
        field.accessibilityIdentifier = "fst.songs.filter-field"
        field.accessibilityLabel = "Search Songs"
        field.addAction(UIAction { [weak self, weak field] _ in
            field?.resignFirstResponder()
            self?.topSearchBar.setShowsCancelButton(false, animated: true)
        }, for: .editingDidEndOnExit)
    }

    /// Keep the system drawer in sync with both app and system accessibility settings.
    private func updateSearchDrawerBacking() {
        let backing = SearchFieldBacking.resolve(
            UKAccessibility.glassSurface(traitCollection), glassAvailable: FestivalGlassSurface.glassAvailable
        )
        searchDrawerTransition.updateBacking(backing)
        if #available(iOS 26.0, *), topFilterRow?.isHidden == false {
            SearchFieldBackingView.apply(backing, to: topSearchBar.searchTextField)
        }
    }

    func updateSearchResults(for searchController: UISearchController) {
        setSearch(searchController.searchBar.text ?? "")
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        searchBar.searchTextField.resignFirstResponder()
        searchBar.setShowsCancelButton(false, animated: true)
    }

    func searchBarTextDidBeginEditing(_ searchBar: UISearchBar) {
        guard searchBar === topSearchBar else { return }
        searchBar.setShowsCancelButton(true, animated: true)
    }

    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        guard searchBar === topSearchBar else { return }
        setSearch(searchText)
    }

    func searchBarCancelButtonClicked(_ searchBar: UISearchBar) {
        guard searchBar === topSearchBar else { return }
        searchBar.text = ""
        setSearch("")
        searchBar.searchTextField.resignFirstResponder()
        searchBar.setShowsCancelButton(false, animated: true)
    }

    /// Keeps Search Songs in the top row (slab iPhone, compact iPad, Duo unfolded portrait),
    /// the iPad horizontal search chrome, or the iPhone Duo vertical-bar bottom row
    /// (issues #333, #349).
    func installFilterPlacement() {
        let layout = context.shell?.layout ?? ukWindowLayout
        updateStatusHinge(layout.splitHinge)
        layoutNavigationNotice(in: layout)
        let placement = SongsFilterFieldPlacement.resolve(
            pose: layout.pose, chrome: layout.sectionChrome
        )
        let usesTopFilterRow = placement == .system && context.shell?.pageToolsRowEdge == .top
        let topRowMatches = (topFilterRow?.isHidden == false) == usesTopFilterRow
        if placement == lastPlacement, topRowMatches {
            topFilterRow?.isHidden = !usesTopFilterRow
            if placement == .system, !usesTopFilterRow {
                navigationItem.searchController = chromeGate.isRevealed ? searchController : nil
            }
            let column = ukContentColumn
            bottomField?.contentColumn = column
            bottomField?.refreshPlacement()
            if let bottomField, let bottomFilterActions {
                bottomFilterActions.install(
                    beside: bottomField,
                    in: view,
                    split: bottomField.bookActionWidth != nil,
                    column: column
                )
            }
            updateGateContentTop()
            chromeGate.applyOverlayVisibility()
            gate.setNeedsLayout()
            return
        }
        lastPlacement = placement
        if placement == .bottom {
            navigationItem.searchController = nil
            if topSearchBar.searchTextField.isFirstResponder {
                topSearchBar.searchTextField.resignFirstResponder()
                topSearchBar.setShowsCancelButton(false, animated: false)
            }
            topFilterRow?.isHidden = true
            if bottomField == nil {
                let field = UKBottomSearchField(
                    prompt: "Search Songs", label: "Search Songs", identifier: "fst.songs.filter-field",
                    clearIdentifier: "fst.songs.filter-clear"
                )
                field.onChange = { [weak self] text in self?.setSearch(text) }
                field.onTopChange = { [weak self] _ in
                    guard let self else { return }
                    self.gate.setNeedsLayout()
                    self.layoutChrome()
                }
                let actions = UKSongsFilterActions()
                actions.onSort = { [weak self] in self?.presentSort() }
                actions.onFilter = { [weak self] in self?.presentFilter() }
                actions.onQuickLinks = { [weak self] in self?.presentBottomQuickLinks() }
                let column = ukContentColumn
                let pipeline = makePipeline()
                let hasQuickLinks = showsQuickLinksSlot
                let buttonCount = (pipeline.canPresentFilter ? 2 : 1)
                    + (hasQuickLinks ? 1 : 0)
                let minimumActionWidth = UKSongsFilterActions.minimumBookWidth(
                    controlHeight: field.controlHeight, buttonCount: buttonCount
                )
                field.contentColumn = column
                field.bookActionMinimumWidth = minimumActionWidth
                field.trailingActionWidth = minimumActionWidth
                bottomFilterActions = actions
                bottomField = field
                field.install(
                    in: self,
                    layout: { [weak self] in self?.ukWindowLayout ?? .standardPhone }
                )
                actions.setControlHeight(field.controlHeight)
                actions.install(
                    beside: field,
                    in: view,
                    split: field.bookActionWidth != nil,
                    column: column
                )
                chromeGate.manage(field, textField: field.field)
                chromeGate.manage(actions)
                let updateActions: (CGFloat?) -> Void = { [weak self] _ in
                    guard let self else { return }
                    self.updateTools(pipeline: self.makePipeline())
                }
                field.onFieldWidthChange = updateActions
                field.onBookActionWidthChange = updateActions
                field.onControlHeightChange = { [weak self, weak field] height in
                    guard let self, let field else { return }
                    let pipeline = self.makePipeline()
                    let buttonCount = (pipeline.canPresentFilter ? 2 : 1)
                        + (self.showsQuickLinksSlot ? 1 : 0)
                    self.bottomFilterActions?.setControlHeight(height)
                    field.bookActionMinimumWidth = UKSongsFilterActions.minimumBookWidth(
                        controlHeight: height, buttonCount: buttonCount
                    )
                    self.updateTools(pipeline: pipeline)
                }
            }
            if bottomEdge == nil, let bottomField, let bottomFilterActions {
                bottomEdge = UKScrollEdge(scrollView: collectionView, bottomOverlays: bottomField, bottomFilterActions)
            }
            bottomField?.text = searchText
            bottomField?.isHidden = false
            bottomFilterActions?.isHidden = false
            bottomField?.refreshPlacement()
            chromeGate.applyOverlayVisibility()
            updateTools(pipeline: makePipeline())
        } else {
            if bottomField?.field.isFirstResponder == true {
                bottomField?.field.resignFirstResponder()
            }
            bottomField?.isHidden = true
            bottomFilterActions?.isHidden = true
            bottomEdge = nil
            if usesTopFilterRow {
                navigationItem.searchController = nil
                if topFilterRow == nil {
                    let actions = UKSongsFilterActions()
                    actions.onSort = { [weak self] in self?.presentSort() }
                    actions.onFilter = { [weak self] in self?.presentFilter() }
                    actions.onQuickLinks = { [weak self] in self?.presentBottomQuickLinks() }
                    let row = UKSongsTopFilterRow(
                        searchBar: topSearchBar, actions: actions
                    )
                    view.addSubview(row)
                    NSLayoutConstraint.activate([
                        row.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                        row.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                    ])
                    topFilterRow = row
                    chromeGate.manage(row, textField: topSearchBar.searchTextField)
                }
                topSearchBar.text = searchText
                topFilterRow?.attachSearchBar()
                topFilterRow?.isHidden = false
                chromeGate.applyOverlayVisibility()
                updateTools(pipeline: makePipeline())
            } else {
                topFilterRow?.isHidden = true
                searchController.searchBar.text = searchText
                navigationItem.searchController = chromeGate.isRevealed ? searchController : nil
            }
        }
        toolsToken = []
        ukPageToolsDidChange()
        searchDrawerTransition.installBacking()
        updateSearchDrawerBacking()
        updateGateContentTop()
        constrainStatusAboveFilterField()
        layoutChrome()
        gate.setNeedsLayout()
    }
}

// MARK: - Status views

extension SongsDisclosure {
    /// Profile actions use the plain List row rather than a separate plate.
    var isPlainProfileAction: Bool {
        switch self {
        case .retryPlayer, .chooseProfile: true
        default: false
        }
    }
}

extension UKSongsViewController {
    func installStatusView() {
        statusView?.removeFromSuperview()
        statusView = nil
        let content: UIView
        switch presented {
        case .list, .loading:
            return
        case let .failed(issue):
            if issue == .offline, let availability = OfflineSyncAvailability.resolve(surface: .songs,
                connectivity: session.syncActivity.connectivity, isDomainEnabled: true,
                hasCommittedSnapshot: session.committedCatalogPayload != nil,
                excludedInstrument: nil, hasPublicationProvenancePause: session.unresolvedPublicationId != nil) {
                content = UKOfflineSyncUnavailableView(availability, navigator: context.navigator)
            } else {
                content = UKServiceStatusView(issue, title: "Songs unavailable") { [weak self] in
                    Task { @MainActor in await self?.reloadCatalogue() }
                }
            }
        case let .savedFiltersInvalid(message):
            content = invalidFiltersView(message)
        case let .sortFailed(message):
            let retry = UKSongsButtons.plated("Retry", identifier: "fst.songs.sort-retry") { [weak self] in
                self?.restartTasks()
            }
            content = UKEmptyStateView("Song sort unavailable", systemImage: "exclamationmark.triangle", subtitle: message, actions: [retry])
        case let .empty(search, filtersApplied, restricting, notices):
            let stack = UIStackView()
            stack.axis = .vertical
            stack.spacing = 8
            for notice in notices {
                let view = noticeView(notice)
                let wrapper = UIView()
                view.translatesAutoresizingMaskIntoConstraints = false
                wrapper.addSubview(view)
                NSLayoutConstraint.activate([
                    view.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: 16),
                    view.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor, constant: -16),
                    view.topAnchor.constraint(equalTo: wrapper.topAnchor), view.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor),
                ])
                stack.addArrangedSubview(wrapper)
            }
            let subtitle = search.isEmpty
                ? (filtersApplied ? "No songs match your filters." : "No songs are available yet.")
                : (restricting ? "Try a different search or filter." : "Try a different search.")
            let empty = UKEmptyStateView(
                search.isEmpty ? "No Results" : "No Results for \"\(search)\"", systemImage: "magnifyingglass",
                subtitle: subtitle, identifier: "fst.songs.empty"
            )
            if notices.isEmpty {
                content = empty
            } else {
                stack.addArrangedSubview(empty)
                let scroll = UKScrollView()
                stack.translatesAutoresizingMaskIntoConstraints = false
                scroll.addSubview(stack)
                NSLayoutConstraint.activate([
                    stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
                    stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
                    stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 8),
                    stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
                    stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
                ])
                content = scroll
            }
        }
        content.translatesAutoresizingMaskIntoConstraints = false
        gate.contentView.addSubview(content)
        let body = gate.contentView.safeAreaLayoutGuide
        let bottom = content.bottomAnchor.constraint(equalTo: body.bottomAnchor)
        bottom.priority = .defaultHigh
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: body.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: body.trailingAnchor),
            content.topAnchor.constraint(equalTo: body.topAnchor),
            bottom,
        ])
        statusView = content
        constrainStatusAboveFilterField()
        updateStatusHinge((context.shell?.layout ?? ukWindowLayout).splitHinge)
    }

    /// Reflows a full-region empty status even when the hinge moves without resizing the window.
    ///
    /// - Parameter hinge: The active fold in window coordinates, or nil for a flat display.
    private func updateStatusHinge(_ hinge: CGRect?) {
        (statusView as? UKEmptyStateView)?.hingeProvider = { hinge }
        (statusView as? UKOfflineSyncUnavailableView)?.hingeProvider = { hinge }
    }

    /// Reserve the whole bottom row, even when a status replaces the list without a layout pass.
    private func constrainStatusAboveFilterField() {
        statusFieldLimit?.isActive = false
        guard let statusView, let field = bottomField, !field.isHidden else { return }
        let limit = statusView.bottomAnchor.constraint(
            lessThanOrEqualTo: field.topAnchor, constant: -BottomChromeSpacing.pageEndGap
        )
        limit.isActive = true
        statusFieldLimit = limit
    }

    /// A corrupt saved filter blocks the list until an explicit Reset.
    private func invalidFiltersView(_ message: String) -> UIView {
        let title = UKLabel(
            "Saved song filters unavailable", style: .title2, weight: .bold, wrapsToLayoutWidth: true
        ).asHeader()
        let body = UKLabel(message, usesSwiftUILeading: true, wrapsToLayoutWidth: true)
        let reset = UKSongsButtons.plated("Reset saved filters", identifier: "fst.songs.filter-reset-invalid") { [weak self] in
            self?.resetSavedFilters()
        }
        reset.configuration?.titleLineBreakMode = .byWordWrapping
        reset.titleLabel?.numberOfLines = 0
        let stack = UIStackView(arrangedSubviews: [title, body, reset])
        stack.axis = .vertical
        stack.spacing = 16
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        let scroll = UKScrollView()
        scroll.accessibilityIdentifier = "fst.songs.filter-invalid"
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -48),
        ])
        return scroll
    }

    /// Resets only the corrupt saved filters.
    private func resetSavedFilters() {
        let pipeline = makePipeline()
        let preferences = PagePreferenceStore()
        if pipeline.generalFilterError != nil, let data = try? SongGeneralFilter().encoded() {
            preferences.set(PagePreferences.songsGeneralFilter, data)
        }
        if pipeline.playerScoreFilterError != nil {
            preferences.reset(PagePreferences.songsPlayerScoreFilter)
        }
        settings = SongsSettings.load()
        recompute()
    }

    // MARK: Notices

    /// Builds a disclosure for the populated list or the compact empty-results stack.
    ///
    /// - Parameters:
    ///   - item: Notice or recovery action to show.
    ///   - inList: Whether a plain action occupies a list row.
    func noticeView(_ item: SongsDisclosure, inList: Bool = false) -> UIView {
        switch item {
        case let .refreshError(message):
            let banner = UKRefreshErrorBanner(message: message)
            return banner
        case let .freshness(message, symbol, identifier):
            let view = UKFreshnessDisclosureView(message: message, symbol: symbol)
            view.accessibilityIdentifier = identifier
            return view
        case .retryPlayer:
            return UKSongsButtons.plain("Retry Player Scores", identifier: "fst.songs.profile-retry", inList: inList) { [weak self] in
                guard let self else { return }
                Task { @MainActor in await self.session.refreshSelectedPlayer() }
            }
        case .chooseProfile:
            return UKSongsButtons.plain("Choose Profile", identifier: "fst.songs.profile-retry", inList: inList) { [weak self] in
                self?.context.navigator?.presentProfile()
            }
        }
    }

    private func leading(_ button: UIButton) -> UIView {
        let wrapper = UIView()
        button.translatesAutoresizingMaskIntoConstraints = false
        wrapper.addSubview(button)
        NSLayoutConstraint.activate([
            button.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor),
            button.trailingAnchor.constraint(lessThanOrEqualTo: wrapper.trailingAnchor),
            button.topAnchor.constraint(equalTo: wrapper.topAnchor), button.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor),
        ])
        return wrapper
    }

    /// Shows feedback on Songs after the shell removes a route from its stack.
    ///
    /// - Parameter message: The reason for returning to Songs.
    func showNavigationNotice(_ message: String) {
        navigationNotice = message
    }

    private static let navigationNoticeInset: CGFloat = 16

    /// Keeps navigation feedback above the reload region, even if no catalogue rows are visible.
    func updateNavigationNotice() {
        navigationBanner?.removeFromSuperview()
        navigationBannerTrailing = nil
        if let message = navigationNotice {
            let banner = noticeBanner(message)
            banner.translatesAutoresizingMaskIntoConstraints = false
            view.insertSubview(banner, belowSubview: gate)
            let safeArea = view.safeAreaLayoutGuide
            let inset = Self.navigationNoticeInset
            let trailing = banner.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor, constant: -inset)
            NSLayoutConstraint.activate([
                banner.topAnchor.constraint(equalTo: safeArea.topAnchor),
                banner.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor, constant: inset),
                trailing,
            ])
            navigationBanner = banner
            navigationBannerTrailing = trailing
            layoutNavigationNotice(in: ukWindowLayout)
        } else {
            navigationBanner = nil
        }
        updateGateContentTop()
    }

    /// Pins the slab top row above the catalogue while preserving the original
    /// navigation/search drawer placement on iPad and Duo.
    private func updateGateContentTop() {
        gateTop.isActive = false
        topFilterRowTop?.isActive = false
        if let row = topFilterRow, !row.isHidden {
            let anchor: NSLayoutYAxisAnchor
            let topConstant: CGFloat
            if let banner = navigationBanner {
                anchor = banner.bottomAnchor
                topConstant = 0
            } else {
                anchor = view.safeAreaLayoutGuide.topAnchor
                topConstant = -UKSongsTopFilterRow.navigationBarPaddingCorrection
            }
            let top = row.topAnchor.constraint(
                equalTo: anchor,
                constant: topConstant
            )
            top.isActive = true
            topFilterRowTop = top
            gateTop = gate.topAnchor.constraint(
                equalTo: row.bottomAnchor,
                constant: -UKSongsTopFilterRow.contentVerticalCorrection
            )
        } else if let banner = navigationBanner {
            gateTop = gate.topAnchor.constraint(equalTo: banner.bottomAnchor)
        } else {
            gateTop = gate.topAnchor.constraint(equalTo: view.topAnchor)
        }
        gateTop.isActive = true
    }

    /// Keeps the notice and its action together on the starting side of an active fold.
    ///
    /// - Parameter layout: The window's current pose and reserved regions.
    func layoutNavigationNotice(in layout: DeviceLayout) {
        guard let trailing = navigationBannerTrailing else { return }
        let inset = Self.navigationNoticeInset
        let frame = view.safeAreaLayoutGuide.layoutFrame.insetBy(dx: inset, dy: 0)
        let constant = -inset - UKHinge.trailingReserve(in: view, layout: layout, contentFrame: frame)
        if trailing.constant != constant { trailing.constant = constant }
    }

    /// Builds the Songs route-change explanation with a separately reachable Dismiss action.
    ///
    /// - Parameter message: The reason for returning to Songs.
    private func noticeBanner(_ message: String) -> UIView {
        let label = UKLabel(
            message, style: .footnote, color: BrandUIColors.gold,
            usesSwiftUILeading: true, wrapsToLayoutWidth: true
        )
        let dismiss = UKSongsButtons.plain(
            "Dismiss", identifier: "fst.songs.navigation-notice.dismiss", inList: false,
            style: .footnote, color: BrandUIColors.gold
        ) { [weak self] in
            self?.navigationNotice = nil
        }
        dismiss.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        dismiss.setContentHuggingPriority(.required, for: .horizontal)
        dismiss.setContentCompressionResistancePriority(.required, for: .horizontal)
        let stack = UIStackView(arrangedSubviews: [label, dismiss])
        stack.spacing = 8
        stack.isLayoutMarginsRelativeArrangement = true
        func updateLayout(_ stack: UIStackView, traits: UITraitCollection) {
            let accessibilitySize = UKFont.isAccessibilitySize(traits)
            stack.axis = accessibilitySize ? .vertical : .horizontal
            stack.alignment = accessibilitySize ? .fill : .center
            let vertical: CGFloat = accessibilitySize ? 12 : 0
            stack.directionalLayoutMargins = NSDirectionalEdgeInsets(
                top: vertical, leading: 12, bottom: vertical, trailing: 12
            )
        }
        updateLayout(stack, traits: traitCollection)
        stack.registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (stack: UIStackView, _) in
            updateLayout(stack, traits: stack.traitCollection)
        }
        stack.backgroundColor = BrandUIColors.cardBackground
        stack.layer.cornerRadius = 12
        stack.layer.cornerCurve = .continuous
        stack.accessibilityIdentifier = "fst.songs.navigation-notice"
        stack.accessibilityElements = [label, dismiss]
        return stack
    }
}

// MARK: - Scroll chrome

extension UKSongsViewController {
    /// Gives a Songs boundary supplementary the registered section-bar pin policy.
    func pinSongsSectionHeader(_ header: NSCollectionLayoutBoundarySupplementaryItem) {
        UKSongsSectionBar.pin(header)
    }

    /// The collection viewport's origin in page coordinates, independent of its scroll offset.
    private var collectionViewportTop: CGFloat {
        guard let superview = collectionView.superview else { return gate.frame.minY }
        return view.convert(collectionView.frame.origin, from: superview).y
    }

    /// The drawn navigation edge in collection viewport coordinates.
    private var drawnNavigationBottom: CGFloat? {
        guard let bar = navigationController?.navigationBar,
              bar.window != nil, !bar.isHidden else { return nil }
        let bottom = bar.convert(CGPoint(x: bar.bounds.midX, y: bar.bounds.maxY), to: view).y
        return bottom - collectionViewportTop
    }

    /// The live unobscured top used by section landing, pin tracking and row fades.
    private var sectionPinInset: CGFloat {
        // On Duo's vertical rail UIKit slides the bar's content without moving its frame.
        // The adjusted inset follows that motion and is also the collection's native pin line.
        if ukWindowLayout.sectionChrome.isVerticalBar {
            return max(0, collectionView.adjustedContentInset.top)
        }
        return SongsScrollChrome.pinInset(
            adjustedContentInset: collectionView.adjustedContentInset.top,
            drawnNavigationBottom: drawnNavigationBottom
        )
    }

    /// The top of the collection view's unobscured region, in page coordinates.
    private var barTop: CGFloat { collectionViewportTop + sectionPinInset }

    /// The collection view's maximum resting vertical content offset.
    var bottomEndOffset: CGFloat {
        max(
            -collectionView.adjustedContentInset.top,
            collectionView.contentSize.height - collectionView.bounds.height + collectionView.adjustedContentInset.bottom
        )
    }

    /// Whether the list is settled at its bottom end (and actually scrolled past the top).
    var isRestingAtBottomEnd: Bool {
        !collectionView.isTracking
            && !collectionView.isDecelerating
            && !collectionView.ukScrollReflowIsActive
            && collectionView.contentOffset.y > -collectionView.adjustedContentInset.top + 1
            && abs(collectionView.contentOffset.y - bottomEndOffset) <= 1
    }

    /// Advances an idle list back to its resting bottom end after chrome or text-size growth.
    func restoreBottomEndIfIdle() {
        guard lastPlacement == .bottom,
              !collectionView.isTracking,
              !collectionView.isDecelerating,
              !collectionView.ukScrollReflowIsActive else { return }
        for _ in 0..<3 {
            let end = bottomEndOffset
            guard abs(collectionView.contentOffset.y - end) > 0.5 else { break }
            collectionView.setContentOffset(
                CGPoint(x: collectionView.contentOffset.x, y: end),
                animated: false
            )
            collectionView.layoutIfNeeded()
        }
    }

    func layoutChrome() {
        let inset: CGFloat
        if let field = bottomField, !field.isHidden {
            inset = field.scrollBottomInset(in: view, existingBottomInset: songSectionBottomInset)
        } else {
            inset = BottomChromeSpacing.trailingScrollInset(existingBottomInset: songSectionBottomInset)
        }
        if abs(collectionView.contentInset.bottom - inset) > 0.5 {
            let keepsEnd = inset > 0 && isRestingAtBottomEnd
            collectionView.contentInset.bottom = inset
            if keepsEnd {
                restoreBottomEndIfIdle()
            }
        }
        layoutIndex()
    }

    func sectionBarNeedsUpdate() { updateScrollChrome() }

    /// Applies the latest pinned-heading mask state to a newly visible or reused row.
    func applyRowSectionFade(to cell: UICollectionViewCell) {
        guard let row = cell as? UKSongRowCell else { return }
        row.updateSectionFade(
            frame: cell.frame, edge: sectionFadeEdge, visibleTop: sectionFadeVisibleTop,
            fadeDepth: sectionFadeDepth
        )
    }

    /// Updates visible Songs rows through their one pinned-heading mask owner.
    ///
    /// - Parameters:
    ///   - cells: Cells currently visible in the collection view.
    ///   - edge: The pinned heading's bottom in content coordinates, or nil to clear the mask.
    ///   - visibleTop: The collection view's visible top in content coordinates.
    ///   - scrollOffset: Distance scrolled from the resting top.
    static func updateRowSectionFades(
        in cells: [UICollectionViewCell], edge: CGFloat?, visibleTop: CGFloat, fadeDepth: CGFloat
    ) {
        for cell in cells {
            #if DEBUG
            UIKitLayoutCostProbe.record(.songsVisibleRowCheck)
            #endif
            guard let row = cell as? UKSongRowCell else { continue }
            row.updateSectionFade(
                frame: cell.frame, edge: edge, visibleTop: visibleTop, fadeDepth: fadeDepth
            )
        }
    }

    /// Updates the native pinned heading, row fades, Quick Links and the rail position.
    func updateScrollChrome() {
        #if DEBUG
        let measurement = UIKitLayoutCostProbe.begin(.songsChromeUpdate)
        defer { UIKitLayoutCostProbe.end(measurement) }
        #endif
        quickLinks?.scrollViewDidScroll()
        titleRest.record(
            offsetY: collectionView.contentOffset.y, topInset: collectionView.adjustedContentInset.top,
            width: collectionView.bounds.width
        )
        guard presented.isList, groups != nil else {
            sectionLandingAnchor = nil
            updatePinnedHeading(section: nil)
            updateRowSectionFades(edge: nil, visibleTop: 0, fadeDepth: 0)
            return
        }
        preserveSectionLandingDuringCollapse()
        let adjustedInset = collectionView.adjustedContentInset.top
        let scrolled = collectionView.contentOffset.y + adjustedInset > 1
        guard scrolled else {
            updatePinnedHeading(section: nil)
            updateRowSectionFades(edge: nil, visibleTop: 0, fadeDepth: 0)
            return
        }
        let visibleTop = collectionView.contentOffset.y + sectionPinInset
        // A passed title over the trailing column would show through the centred page title.
        let clipTop = ukWindowLayout.sectionChrome.isVerticalBar || songColumns == 2 ? visibleTop : nil
        // The compositional layout pins boundary headers at the adjusted inset, which can
        // differ from a navigation bar whose bounds stay tall after a Dynamic Type change.
        let pinTop = collectionView.contentOffset.y + max(0, adjustedInset)
        let kind = UKSongsSectionHeaderView.kind
        let supplementaries = collectionView.indexPathsForVisibleSupplementaryElements(ofKind: kind)
        var pinned: UICollectionViewLayoutAttributes?
        for indexPath in supplementaries {
            #if DEBUG
            UIKitLayoutCostProbe.record(.songsSupplementaryCheck)
            #endif
            guard let candidate = collectionView.layoutAttributesForSupplementaryElement(
                ofKind: kind, at: indexPath
            ),
                candidate.frame.minY <= pinTop + 0.5,
                candidate.frame.maxY > pinTop else { continue }
            if pinned.map({ candidate.indexPath.section > $0.indexPath.section }) ?? true {
                pinned = candidate
            }
        }
        guard let pinned else {
            updatePinnedHeading(section: nil, visibleTop: clipTop, supplementaries: supplementaries)
            updateRowSectionFades(edge: nil, visibleTop: 0, fadeDepth: 0)
            return
        }
        updatePinnedHeading(
            section: pinned.indexPath.section, visibleTop: clipTop, supplementaries: supplementaries
        )
        // A shared line's titles pin together; clear the rows below the taller one.
        let beside = collectionView.layoutAttributesForSupplementaryElement(
            ofKind: UKSongsSectionHeaderView.trailingKind, at: pinned.indexPath
        )
        let edge = max(pinned.frame.maxY, beside?.frame.maxY ?? 0)
        let fade = PinnedHeaderEdgeFade.height(hardEdge: scrollChromeUsesHardEdge)
        updateRowSectionFades(
            edge: edge, visibleTop: visibleTop,
            fadeDepth: PinnedHeaderEdgeFade.depth(scrollOffset: visibleTop, fade: fade)
        )
    }

    private func updateRowSectionFades(edge: CGFloat?, visibleTop: CGFloat, fadeDepth: CGFloat) {
        sectionFadeEdge = edge
        sectionFadeVisibleTop = visibleTop
        sectionFadeDepth = fadeDepth
        Self.updateRowSectionFades(
            in: collectionView.visibleCells, edge: edge, visibleTop: visibleTop, fadeDepth: fadeDepth
        )
    }

    /// Marks only the boundary supplementary currently at the pin line as the
    /// established pinned heading while the compositional layout moves both titles.
    private func updatePinnedHeading(
        section: Int?, visibleTop: CGFloat? = nil, supplementaries: [IndexPath]? = nil
    ) {
        for kind in UKSongsSectionHeaderView.kinds {
            updatePinnedHeading(
                kind: kind, section: section, visibleTop: visibleTop,
                paths: (kind == UKSongsSectionHeaderView.kind ? supplementaries : nil)
                    ?? collectionView.indexPathsForVisibleSupplementaryElements(ofKind: kind)
            )
        }
    }

    private func updatePinnedHeading(kind: String, section: Int?, visibleTop: CGFloat?, paths: [IndexPath]) {
        for indexPath in paths {
            #if DEBUG
            UIKitLayoutCostProbe.record(.songsSupplementaryCheck)
            #endif
            guard let header = collectionView.supplementaryView(
                forElementKind: kind, at: indexPath
            ) as? UKSongsSectionHeaderView else { continue }
            let pinned = indexPath.section == section
            let obscured = visibleTop.map { header.frame.maxY <= $0 + 0.5 } ?? false
            header.setPinned(pinned, obscured: !pinned && obscured)
        }
    }

    func refreshScrollChromePolicy() {
        let next = UKAccessibility.hardEdge(collectionView.traitCollection)
        guard next != scrollChromeUsesHardEdge else { return }
        scrollChromeUsesHardEdge = next
        updateScrollChrome()
    }

    /// A forward drag can contract Duo chrome faster than the list advances. Do not reveal
    /// the previous section solely because that newly exposed viewport grew upwards.
    private func preserveSectionLandingDuringCollapse() {
        guard let anchor = sectionLandingAnchor else { return }
        let inset = sectionPinInset
        let offset = collectionView.contentOffset.y
        let visibleTop = offset + inset
        let reversing = collectionView.isDragging
            && collectionView.panGestureRecognizer.velocity(in: collectionView).y > 0
        guard ukWindowLayout.sectionChrome.isVerticalBar, !reversing,
              inset <= anchor.inset + 0.5, offset + anchor.inset >= anchor.headerTop - 0.5,
              visibleTop < anchor.headerTop + anchor.inset else {
            sectionLandingAnchor = nil
            return
        }
        guard inset < anchor.inset else { return }
        sectionLandingAnchor?.inset = inset
        if visibleTop < anchor.headerTop - 0.5 {
            collectionView.contentOffset.y = anchor.headerTop - inset
        }
    }

    // MARK: Rail and Quick Links

    func configureQuickLinksAndIndex(pipeline: SongsPipeline) {
        let beside = Set(dataSource.snapshot().sectionIdentifiers.compactMap { $0.groupKeys.dropFirst().first })
        let sections = showsIndex ? [] : (groups ?? []).compactMap { group -> QuickLinkSection? in
            var link = group.quickLink
            link?.sharesPreviousLine = beside.contains("\(group.id)")
            return link
        }
        let title = "\(effectiveMode.label) Quick Links"
        let key = sections.map { $0.sharesPreviousLine ? "\($0.id)+" : $0.id } + [title]
        if key != quickLinksKey {
            quickLinksKey = key
            quickLinks?.willDisappear()
            let binding = UKQuickLinks(controller: quickLinksController, title: title, sections: sections, activationOffset: 0)
            binding.onToolChange = { [weak self] in self?.quickLinksToolDidChange() }
            binding.onActiveSectionChange = { [weak self] in
                guard let self else { return }
                let value = self.quickLinksController.activeSection?.title ?? ""
                self.topFilterRow?.actions.setQuickLinksValue(value)
                self.bottomFilterActions?.setQuickLinksValue(value)
            }
            binding.attach(
                to: collectionView,
                rect: { [weak self] id in self?.navigationHeaderFrame(forQuickLink: id) },
                viewportTopInset: { [weak self] in self?.sectionPinInset ?? 0 }
            )
            quickLinks = binding
            if isVisible { binding.didAppear() }
            quickLinksToolDidChange()
        } else if lastPlacement == .bottom || topFilterRow?.isHidden == false {
            updateTools(pipeline: pipeline)
        }
        // A rail the new results do not need fades out with the old rows first.
        if showsIndex || gate.showsContent { updateIndexVisibility() }
        layoutIndex()
    }

    /// Shows the A–Z rail only for a list that has sections to jump between.
    func updateIndexVisibility() {
        indexView.isHidden = !(showsIndex && presented.isList)
    }

    private func navigationHeaderFrame(forQuickLink id: String) -> CGRect? {
        guard let groups, let index = groups.firstIndex(where: { $0.quickLink?.id == id }) else { return nil }
        return navigationHeaderFrame(forGroup: index)
    }

    /// A group's unpinned header frame in content coordinates for section navigation.
    /// Pinning changes the supplementary's viewport-relative frame, never its first row's position.
    func navigationHeaderFrame(forGroup index: Int) -> CGRect? {
        guard let section = sectionIndex(forGroup: index) else { return nil }
        let headerPath = IndexPath(item: 0, section: section)
        guard let header = collectionView.layoutAttributesForSupplementaryElement(
            ofKind: UKSongsSectionHeaderView.kind, at: headerPath
        ), let firstRow = collectionView.layoutAttributesForItem(at: headerPath) else { return nil }
        let liveHeader = collectionView.supplementaryView(
            forElementKind: UKSongsSectionHeaderView.kind, at: headerPath
        )
        let measuredHeight = liveHeader?.bounds.height ?? 0
        let height = measuredHeight > 0 ? measuredHeight : header.size.height
        return SongsScrollChrome.unpinnedHeaderFrame(
            headerFrame: header.frame,
            firstRowFrame: firstRow.frame,
            rowTopInset: songSectionTopInset,
            headerHeight: height
        )
    }

    private func sectionIndex(forGroup index: Int) -> Int? {
        guard let group = (groups.flatMap { $0.indices.contains(index) ? $0[index] : nil }) else { return nil }
        return dataSource.snapshot().sectionIdentifiers.firstIndex { $0.groupKeys.contains("\(group.id)") }
    }

    /// Centres the index in the same usable region as the SwiftUI Songs overlay.
    func layoutIndex() {
        guard showsIndex, !indexView.isHidden else { return }
        if navigationBanner == nil {
            indexScrollChrome.noteExpandedTopInset(barTop, offsetY: collectionView.contentOffset.y)
        }
        let reserve = ScrubberTopReserve.top(
            collapsed: ukLayout.overlayInsets.top + 52, expandedInset: indexScrollChrome.expandedTopInset,
            accessibility: traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        )
        let top = navigationBanner == nil ? reserve : max(reserve, barTop)
        var bottom = view.safeAreaLayoutGuide.layoutFrame.maxY
        if let field = bottomField, !field.isHidden, field.bounds.height > 0 {
            let fieldTop = view.convert(field.bounds, from: field).minY
            bottom = min(bottom, fieldTop - BottomSearchFieldPlacement.rowPadding)
        }
        bottom -= SongSectionIndexScrubber.outerPadding
        let available = max(0, bottom - top)
        let size = indexView.configure(sections: indexSections, availableHeight: available)
        let x = view.bounds.width - view.safeAreaInsets.right - max(2, ukLayout.cutoutInsets.trailing) - size.width
        let frame = CGRect(x: x, y: top + max(0, (available - size.height) / 2), width: size.width, height: size.height)
        indexView.frame = gate.contentView.convert(frame, from: view)
    }

    /// Jumps to a section's title from the A–Z rail and names it in the section bar at once.
    func jumpToSection(id: AnyHashable) {
        guard let groups, let index = groups.firstIndex(where: { $0.id == id }) else { return }
        collectionView.ukScrollReflowIntentDidChange()
        sectionLandingAnchor = nil
        jumpGeneration &+= 1
        let generation = jumpGeneration
        let viewport = collectionView.bounds.height
        let rowsBefore = groups.prefix(index).reduce(0) { $0 + $1.songs.count }
        let visibleFirst = collectionView.indexPathsForVisibleItems.compactMap { dataSource.itemIdentifier(for: $0) }
            .compactMap { item -> Int? in
                if case let .song(songId) = item { return visibleSongs.firstIndex(where: { $0.songId == songId }) }
                return nil
            }.min() ?? 0
        if UKListJump.isFar(rowDistance: abs(rowsBefore - visibleFirst), viewportHeight: viewport), !teleporting {
            teleporting = true
            Task { @MainActor [weak self] in
                guard let self else { return }
                await UKListJump.teleport(self.collectionView) { [weak self] in
                    _ = self?.moveToSection(index: index, generation: generation)
                }
                self.teleporting = false
                await self.settleSectionLanding(index: index, generation: generation)
            }
        } else {
            UIView.performWithoutAnimation { _ = moveToSection(index: index, generation: generation) }
            Task { @MainActor [weak self] in
                await self?.settleSectionLanding(index: index, generation: generation)
            }
        }
    }

    /// Moves one section's natural title to the live pin line.
    ///
    /// - Parameters:
    ///   - index: The target group index.
    ///   - generation: The newest jump allowed to move the list.
    /// - Returns: Whether the target and live geometry were available.
    @discardableResult
    private func moveToSection(index: Int, generation: Int) -> Bool {
        guard jumpGeneration == generation,
              let frame = navigationHeaderFrame(forGroup: index) else { return false }
        let minimum = -collectionView.adjustedContentInset.top
        let maximum = max(
            minimum,
            collectionView.contentSize.height - collectionView.bounds.height
                + collectionView.adjustedContentInset.bottom
        )
        let inset = sectionPinInset
        guard let y = SongsScrollChrome.landingContentOffset(
            headerMinY: frame.minY,
            pinInset: inset,
            landingOffset: SongsScrollChrome.landingOffset,
            minimumOffset: minimum,
            maximumOffset: maximum
        ) else { return false }
        if ukWindowLayout.sectionChrome.isVerticalBar, y > minimum,
           abs(y + inset - frame.minY) <= 0.5 {
            sectionLandingAnchor = (frame.minY, inset)
        }
        collectionView.setContentOffset(CGPoint(x: 0, y: y), animated: false)
        updateScrollChrome()
        return true
    }

    /// Re-measures a lazy target and the live chrome until their pin line is stable.
    ///
    /// - Parameters:
    ///   - index: The target group index.
    ///   - generation: The jump generation that owns correction.
    private func settleSectionLanding(index: Int, generation: Int) async {
        var stable = 0
        for _ in 0..<10 {
            try? await Task.sleep(for: .milliseconds(40))
            guard jumpGeneration == generation else { return }
            let beforeOffset = collectionView.contentOffset.y
            let beforeInset = sectionPinInset
            guard moveToSection(index: index, generation: generation) else {
                stable = 0
                continue
            }
            let offsetMoved = abs(collectionView.contentOffset.y - beforeOffset) >= 0.5
            let insetMoved = abs(sectionPinInset - beforeInset) >= 0.5
            stable = offsetMoved || insetMoved ? 0 : stable + 1
            if stable >= 2 { return }
        }
    }
}

// MARK: - Page tools

extension UKSongsViewController {
    private var sortCustomized: Bool { !(settings.sortMode == .title && settings.sortAscending) }

    private var foldsInBar: Bool {
        guard ukWindowLayout.sectionChrome == .tabBar else { return false }
        if traitCollection.preferredContentSizeCategory.isAccessibilityCategory { return true }
        let width = view.bounds.width
        return width > 0 && width < SongsToolbarFold.minimumUnfoldedWidth
    }

    private var canLabelFilterActions: Bool {
        !traitCollection.preferredContentSizeCategory.isAccessibilityCategory
    }

    func pageTools() -> [UKPageTool] {
        guard lastPlacement != .bottom, topFilterRow?.isHidden != false else { return [] }
        return tools + [quickLinks?.tool].compactMap { $0 }
    }

    /// Whether the search row shows Quick Links, including its unavailable place during a search.
    var showsQuickLinksSlot: Bool {
        quickLinks?.tool != nil || quickLinksSlotMode == effectiveMode
    }

    func updateTools(pipeline: SongsPipeline) {
        let filterActive = pipeline.generalFilterActive || pipeline.appliedPlayerScoreFilter?.isActive == true
        let canFilter = pipeline.canPresentFilter
        let sortValue = "\(settings.sortMode.label), \(settings.sortAscending ? "ascending" : "descending")"
            + (pipeline.sortPausedMessage == nil ? "" : ", paused; showing Title order")
        let labels = canLabelFilterActions
        if lastPlacement == .bottom {
            if let bottomFilterActions, let bottomField {
                let quickLinksTool = quickLinks?.tool
                let hasQuickLinks = showsQuickLinksSlot
                let buttonCount = (canFilter ? 2 : 1) + (hasQuickLinks ? 1 : 0)
                bottomField.bookActionMinimumWidth = UKSongsFilterActions.minimumBookWidth(
                    controlHeight: bottomField.controlHeight, buttonCount: buttonCount
                )
                let column = ukContentColumn
                bottomField.contentColumn = column
                bottomFilterActions.install(
                    beside: bottomField,
                    in: view,
                    split: bottomField.bookActionWidth != nil,
                    column: column
                )
                updateFilterActions(
                    bottomFilterActions, preferLabels: labels,
                    canFilter: canFilter, sortValue: sortValue, filterValue: pipeline.filterAccessibilityValue,
                    sortActive: sortCustomized, filterActive: filterActive,
                    hasQuickLinks: hasQuickLinks, quickLinksTool: quickLinksTool,
                    bookWidth: bottomField.bookActionWidth, companionField: bottomField
                )
            }
            if !tools.isEmpty {
                tools = []
                toolsToken = []
                ukPageToolsDidChange()
            }
            return
        }
        if let topFilterRow, !topFilterRow.isHidden {
            topFilterRow.actions.update(
                showLabels: false,
                canFilter: canFilter,
                sortValue: sortValue,
                filterValue: pipeline.filterAccessibilityValue,
                sortActive: sortCustomized,
                filterActive: filterActive,
                hasQuickLinks: showsQuickLinksSlot,
                quickLinksEnabled: quickLinks?.tool != nil,
                quickLinksValue: quickLinks?.controller.activeSection?.title ?? "",
                quickLinksMenu: quickLinks?.tool?.sheet == nil ? quickLinks?.tool?.item.menu : nil
            )
            if !tools.isEmpty {
                tools = []
                toolsToken = []
                ukPageToolsDidChange()
            }
            return
        }

        let floating = ukPageToolsFloat
        let folds: Bool
        if floating {
            folds = FloatingPageToolsFit.folds(
                windowWidth: view.window?.bounds.width ?? 0, pageTools: (canFilter ? 2 : 1) + (quickLinks?.tool != nil ? 1 : 0)
            )
        } else {
            folds = foldsInBar
        }
        let token = [
            settings.sortMode.label, String(settings.sortAscending), pipeline.sortPausedMessage ?? "",
            pipeline.filterAccessibilityValue, String(filterActive), String(canFilter), String(folds), String(floating),
            String(describing: lastPlacement),
        ]
        guard token != toolsToken else { return }
        toolsToken = token
        let highlighted = sortCustomized || filterActive
        var built: [UKPageTool] = []
        if folds {
            let sort = UIAction(title: "Sort…", image: UIImage(systemName: PageToolSymbols.sort)) { [weak self] _ in self?.presentSort() }
            sort.accessibilityIdentifier = "fst.songs.tools.sort"
            var children: [UIMenuElement] = [sort]
            if canFilter {
                let filter = UIAction(title: "Filter…", image: UIImage(systemName: PageToolSymbols.filter)) { [weak self] _ in self?.presentFilter() }
                filter.accessibilityIdentifier = "fst.songs.tools.filter"
                children.append(filter)
            }
            if MenuFlattening.flattens(childCount: children.count), let sort = children.first as? UIAction {
                let item = UIBarButtonItem(title: "Sort", image: sort.image, primaryAction: sort)
                item.accessibilityLabel = "Sort"
                item.accessibilityValue = sortValue
                item.accessibilityIdentifier = "fst.songs.sort"
                UKPageToolAppearance.apply(active: sortCustomized, to: item)
                built.append(UKPageTool(
                    order: PageToolOrder.primary,
                    item: item,
                    verticalBarPlacement: .bottomRail,
                    showsTitleInBottomRow: true
                ))
            } else {
                let item = UIBarButtonItem(
                    title: "Sort and Filter", image: UIImage(systemName: PageToolSymbols.sortAndFilter),
                    menu: UIMenu(children: children)
                )
                item.preferredMenuElementOrder = .fixed
                UKPageToolAppearance.apply(active: highlighted, to: item)
                item.accessibilityLabel = "Sort and Filter"
                item.accessibilityIdentifier = "fst.songs.tools"
                built.append(UKPageTool(
                    order: PageToolOrder.primary,
                    item: item,
                    verticalBarPlacement: .bottomRail,
                    showsTitleInBottomRow: true
                ))
            }
        } else {
            let sort = UIBarButtonItem(
                title: "Sort", image: UIImage(systemName: PageToolSymbols.sort), primaryAction: UIAction { [weak self] _ in self?.presentSort() }
            )
            sort.accessibilityLabel = "Sort"
            sort.accessibilityValue = "\(settings.sortMode.label), \(settings.sortAscending ? "ascending" : "descending")"
                + (pipeline.sortPausedMessage == nil ? "" : ", paused; showing Title order")
            sort.accessibilityIdentifier = "fst.songs.sort"
            UKPageToolAppearance.apply(active: sortCustomized, to: sort)
            built.append(UKPageTool(
                order: PageToolOrder.primary,
                item: sort,
                verticalBarPlacement: .bottomRail,
                showsTitleInBottomRow: true
            ))
            if canFilter {
                let filter = UIBarButtonItem(
                    title: "Filter", image: UIImage(systemName: PageToolSymbols.filter),
                    primaryAction: UIAction { [weak self] _ in self?.presentFilter() }
                )
                filter.accessibilityLabel = "Filter Songs"
                filter.accessibilityValue = pipeline.filterAccessibilityValue
                filter.accessibilityIdentifier = "fst.songs.filter"
                UKPageToolAppearance.apply(active: filterActive, to: filter)
                built.append(UKPageTool(
                    order: PageToolOrder.secondary,
                    item: filter,
                    verticalBarPlacement: .bottomRail,
                    showsTitleInBottomRow: true
                ))
            }
        }
        tools = built
        ukPageToolsDidChange()
    }

    private func updateFilterActions(
        _ actions: UKSongsFilterActions, preferLabels: Bool,
        canFilter: Bool, sortValue: String, filterValue: String,
        sortActive: Bool, filterActive: Bool,
        hasQuickLinks: Bool = false, quickLinksTool: UKPageTool? = nil, bookWidth: CGFloat? = nil,
        companionField: UKBottomSearchField
    ) {
        var showLabels = false
        if preferLabels {
            let width = actions.labelledWidth(
                canFilter: canFilter, hasQuickLinks: hasQuickLinks
            )
            if let bookWidth {
                showLabels = width <= bookWidth
            } else {
                let editable = companionField.editableWidth(reserving: width)
                showLabels = editable >= UKSongsFilterActions.minimumFieldWidth
            }
        }
        actions.update(showLabels: showLabels, canFilter: canFilter, sortValue: sortValue,
                       filterValue: filterValue, sortActive: sortActive, filterActive: filterActive,
                       hasQuickLinks: hasQuickLinks, quickLinksEnabled: quickLinksTool != nil,
                       quickLinksValue: quickLinks?.controller.activeSection?.title ?? "",
                       quickLinksMenu: quickLinksTool?.sheet == nil ? quickLinksTool?.item.menu : nil)
        companionField.trailingActionWidth = actions.intrinsicContentSize.width
        actions.refreshPresentation()
    }

    private func quickLinksToolDidChange() {
        if lastPlacement == .bottom || topFilterRow?.isHidden == false {
            updateTools(pipeline: makePipeline())
        }
        ukPageToolsDidChange()
    }

    private func presentBottomQuickLinks() {
        guard let sheet = quickLinks?.tool?.sheet else { return }
        UKPageToolMenuViewController.present(sheet, from: ukShell ?? self)
    }

    // MARK: Debug

    #if DEBUG
    /// `FST_DEBUG_SONG=<title or songId>` pushes that song's page once the catalogue loads.
    /// `FST_DEBUG_SONGS_PARK_TOP=<points>[@<seconds>|@<trigger path>]`: once the list
    /// shows, parks it part-way through the large title's collapse (issue #560).
    func startDebugPark() {
        guard !debugParked, let park = SongsScrollStress.parkRequest else { return }
        debugParked = true
        Task { @MainActor [weak self] in
            await SongsScrollStress.waitForPark(park)
            for _ in 0..<200 {
                guard let self else { return }
                if self.presented.isList, self.collectionView.window != nil {
                    self.indexScrollChrome.listNudger.moveContent(by: -park.points)
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    func startDebugPush() {
        guard debugPushed == false, let target = FestivalDebugLaunch.songTitleOrId else { return }
        Task { @MainActor [weak self] in
            for _ in 0..<1200 {
                guard let self else { return }
                if case let .loaded(payload) = self.state,
                   let match = payload.catalog.songs.first(where: {
                       $0.songId == target || $0.title.localizedCaseInsensitiveCompare(target) == .orderedSame
                   }) {
                    self.debugPushed = true
                    if let bandType = FestivalDebugLaunch.songBandType {
                        self.context.navigator?.push(.songBandLeaderboard(match, bandType: bandType))
                    } else if let instrument = FestivalDebugLaunch.songInstrument {
                        self.context.navigator?.push(.songLeaderboard(match, instrument, 1))
                    } else {
                        self.context.navigator?.push(.songDetail(match))
                    }
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }
    #endif
}

extension UKSongsViewController: UKPageMenuProviding {
    func populatePageMenu(_ state: inout PageToolMenuState) {
        var commands = PageMenuCommands(sort: { [weak self] in self?.presentSort() })
        if makePipeline().canPresentFilter {
            commands.filter = { [weak self] in self?.presentFilter() }
        }
        state.page = commands
    }
}
#endif
