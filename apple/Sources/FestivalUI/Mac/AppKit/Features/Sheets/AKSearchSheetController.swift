#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore

// MARK: - Search sheet

/// A native search sheet sharing the product's debounce, targets, states and route rules.
@MainActor
final class AKSearchSheetController: AKSheetsController {
    let model: GlobalSearchModel
    private let ids: GlobalSearchIdentifiers
    private var field = NSSearchField()
    private var scopes = NSSegmentedControl()
    private var table = AKSheetsTable()
    private var stateHost = NSView()
    private var footer = NSView()
    private var deselect: NSButton?
    private var footerHeight: NSLayoutConstraint?
    private var request: Task<Void, Never>?
    private var catalogue: Task<Void, Never>?
    private var observation: AKObservation?
    private var modelObservation: AKObservation?
    private var run: GlobalSearchModel.RunKey?
    private var opening = false

    /// - Parameters:
    ///   - targets: Global search or the profile picker's player/band scope.
    ///   - context: The active shell and session.
    init(targets: GlobalSearchTargets, context: AKContext) {
        model = GlobalSearchModel(targets: targets)
        ids = GlobalSearchIdentifiers(targets)
        super.init(
            heading: targets == .global ? "Search" : "Profiles",
            closeID: targets == .global ? "fst.global-search.close" : "fst.profile.close",
            size: targets == .global ? WideColumns.macSheetSize(window: NSApp.mainWindow?.contentLayoutRect.size ?? .zero)
                : NSSize(width: 560, height: 680), context: context
        )
        resizable = targets == .global
    }

    override func buildBody(in container: NSView) {
        field.target = self
        field.action = #selector(submit)
        field.delegate = self
        field.sendsWholeSearchString = false
        field.sendsSearchStringImmediately = true
        field.placeholderString = GlobalSearch.prompt(for: .all, targets: model.targets)
        field.font = .preferredFont(forTextStyle: .body)
        AKLayout.label(field, ids.field, model.targets.fieldLabel, role: .textField)
        field.translatesAutoresizingMaskIntoConstraints = false
        if let clear = (field.cell as? NSSearchFieldCell)?.cancelButtonCell {
            clear.target = self
            clear.action = #selector(clearQuery)
            clear.setAccessibilityIdentifier(ids.clear)
            clear.setAccessibilityLabel("Clear Search")
        }
        scopes = NSSegmentedControl(
            labels: model.targets.scopes.map(\.title), trackingMode: .selectOne, target: self, action: #selector(changeScope)
        )
        scopes.selectedSegment = 0
        scopes.translatesAutoresizingMaskIntoConstraints = false
        AKLayout.label(scopes, ids("scope"), "Search Scope", role: .radioGroup)
        scopes.cell?.setAccessibilityLabel("Search Scope")
        for (index, scope) in model.targets.scopes.enumerated() {
            scopes.setToolTip(scope.title, forSegment: index)
        }
        stateHost.translatesAutoresizingMaskIntoConstraints = false
        table.translatesAutoresizingMaskIntoConstraints = false
        table.allowsColumns = model.targets == .global
        table.activated = { [weak self] row in self?.activate(row) }
        container.addSubview(field)
        container.addSubview(scopes)
        container.addSubview(table)
        container.addSubview(stateHost)
        var order: [NSView] = [field, scopes, stateHost, table]
        if model.targets == .profiles { order.append(footer) }
        container.setAccessibilityChildrenInNavigationOrder(order)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            field.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            field.topAnchor.constraint(equalTo: container.topAnchor),
            field.heightAnchor.constraint(greaterThanOrEqualToConstant: 32),
            scopes.leadingAnchor.constraint(equalTo: field.leadingAnchor),
            scopes.trailingAnchor.constraint(equalTo: field.trailingAnchor),
            scopes.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 10),
            scopes.heightAnchor.constraint(greaterThanOrEqualToConstant: 28),
            table.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            table.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            table.topAnchor.constraint(equalTo: scopes.bottomAnchor, constant: 10),
            stateHost.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stateHost.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            stateHost.topAnchor.constraint(equalTo: table.topAnchor),
        ])
        if model.targets == .profiles {
            let deselect = NSButton(title: "Deselect Profile", target: self, action: #selector(deselectProfile))
            self.deselect = deselect
            AKLayout.label(deselect, "fst.profile.deselect", "Deselect Profile", role: .button)
            deselect.translatesAutoresizingMaskIntoConstraints = false
            footer.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(footer)
            footer.addSubview(deselect)
            footerHeight = footer.heightAnchor.constraint(equalToConstant: 48)
            footerHeight?.isActive = true
            NSLayoutConstraint.activate([
                footer.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                footer.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                footer.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                deselect.trailingAnchor.constraint(equalTo: footer.trailingAnchor, constant: -16),
                deselect.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
                deselect.heightAnchor.constraint(greaterThanOrEqualToConstant: 28),
                table.bottomAnchor.constraint(equalTo: footer.topAnchor),
                stateHost.bottomAnchor.constraint(equalTo: footer.topAnchor),
            ])
        } else {
            NSLayoutConstraint.activate([
                table.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                stateHost.bottomAnchor.constraint(equalTo: table.bottomAnchor),
            ])
        }
        table.session = context.session
        render()
    }

    override func initialFocus() -> NSView? { field }

    override func viewDidLayout() {
        super.viewDidLayout()
        table.updateColumns()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        modelObservation = AKObservation(track: { [weak self] in
            guard let self else { return }
            _ = self.model.songState
            _ = self.model.playerState
            _ = self.model.bandState
            _ = self.model.songs
            _ = self.model.players
            _ = self.model.bands
        }, apply: { [weak self] in self?.render() })
        observation = AKObservation(track: { [weak self] in
            guard let self else { return }
            _ = self.context.session.catalogRevision
            _ = self.context.session.selectedPlayer
        }, apply: { [weak self] in
            guard let self else { return }
            self.updateFooter()
            self.catalogue?.cancel()
            self.catalogue = Task { @MainActor [weak self] in
                guard let self else { return }
                await self.model.refreshSongsAfterCatalogueRevision(session: self.context.session)
                guard !Task.isCancelled else { return }
                self.render()
            }
        })
        updateFooter()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        observation?.cancel()
        modelObservation?.cancel()
        request?.cancel()
        catalogue?.cancel()
        run = nil
        model.reset()
    }

    @objc private func changeScope() {
        let index = scopes.selectedSegment
        guard model.targets.scopes.indices.contains(index) else { return }
        model.scope = model.targets.scopes[index]
        field.placeholderString = GlobalSearch.prompt(for: model.scope, targets: model.targets)
        render()
    }

    @objc private func submit() { model.submit(); startSearch() }

    @objc private func clearQuery() {
        field.stringValue = ""
        model.query = ""
        startSearch()
        view.window?.makeFirstResponder(field)
    }

    @objc private func deselectProfile() {
        AKSheets.confirmDeselect(context: context, from: view.window)
    }

    /// Runs a changed query or retry, cancelling the preceding task before its network reads.
    private func startSearch() {
        let key = model.runKey
        guard key != run else { return }
        run = key
        request?.cancel()
        render()
        request = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.model.search(session: self.context.session)
            guard !Task.isCancelled else { return }
            self.render()
            if let text = self.model.resultAnnouncement {
                try? await Task.sleep(for: .milliseconds(700))
                guard !Task.isCancelled, self.model.resultAnnouncement == text else { return }
                NSAccessibility.post(element: self.view, notification: .announcementRequested, userInfo: [.announcement: text])
            }
        }
    }

    private func render() {
        let prefix = ids.prefix
        if !model.hasQuery {
            show(.empty("", GlobalSearch.enterQueryHint(for: model.scope, targets: model.targets)), id: ids("hint"))
        } else if model.isSearching {
            show(.loading("Searching"), id: ids("loading"))
        } else if model.isEmpty, let empty = GlobalSearch.emptyState(scope: model.scope, query: model.query, targets: model.targets) {
            show(.empty(empty.title, empty.subtitle), id: ids("hint"))
        } else {
            stateHost.isHidden = true
            table.isHidden = false
            table.setRows(rows())
            table.setAccessibilityIdentifier(prefix + ".results")
        }

        updateFooter()
    }

    private func updateFooter() {
        let hidden = context.session.selectedPlayer == nil
        footer.isHidden = hidden
        deselect?.isHidden = hidden
        footerHeight?.constant = hidden ? 0 : 48
    }

    private func show(_ state: AKStateView.State, id: String) {
        stateHost.subviews.forEach { $0.removeFromSuperview() }
        let status = AKStateView(state)
        status.setAccessibilityIdentifier(id)
        if case let .empty(heading, hint) = state {
            status.setAccessibilityLabel(heading.isEmpty ? hint : "\(heading). \(hint)")
            status.setAccessibilityChildren([])
            status.setAccessibilityRole(.staticText)
        }
        AKLayout.pin(status, in: stateHost)
        stateHost.isHidden = false
        table.isHidden = true
    }

    private func rows() -> [AKSheetsRow] {
        var rows: [AKSheetsRow] = []
        for section in model.scope.sections(in: model.targets) {
            let outcomes = model.outcomes
            guard GlobalSearch.rendersSection(section, outcomes: outcomes) else { continue }
            if GlobalSearch.showsSectionTitle(section, scope: model.scope, outcomes: outcomes) {
                rows.append(.header(section.title, ids("section.\(section.rawValue)")))
            }
            switch section {
            case .songs:
                if case let .failed(issue) = model.songState {
                    rows.append(.failure(issue, GlobalSearch.unavailableTitle(for: section), ids("songs-error")))
                } else {
                    rows += model.songs.map { .song($0, ids("result.song")) }
                }
            case .players:
                if case let .failed(issue) = model.playerState {
                    rows.append(.failure(issue, GlobalSearch.unavailableTitle(for: section), ids("players-error")))
                } else {
                    rows += model.players.map { .player($0, ids.player($0.accountId)) }
                }
            case .bands:
                if case let .failed(issue) = model.bandState {
                    rows.append(.failure(issue, GlobalSearch.unavailableTitle(for: section), ids("bands-error")))
                } else {
                    rows += model.bands.map { .band($0, ids("result.band")) }
                }
            case .all: break
            }
        }
        return rows
    }

    private func activate(_ row: AKSheetsRow) {
        guard !opening else { return }
        let route: AppRoute
        switch row {
        case let .song(song, _): route = .songDetail(song)
        case let .player(player, _, _):
            route = context.session.selectedPlayer?.accountId == player.accountId
                ? .statistics : .player(accountId: player.accountId, displayName: player.displayName)
        case let .band(band, _):
            route = .band(bandId: band.bandId, name: band.membersLabel, bandType: band.bandType, teamKey: band.teamKey)
        default: return
        }
        opening = true
        open(route)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 125 || event.keyCode == 126, view.window?.firstResponder === field,
           table.focusFirstResult() { return }
        super.keyDown(with: event)
    }
}

extension AKSearchSheetController: NSSearchFieldDelegate {
    func controlTextDidChange(_ notification: Notification) {
        model.query = field.stringValue
        startSearch()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            submit()
            return true
        }
        if commandSelector == #selector(NSResponder.moveDown(_:)) { return table.focusFirstResult() }
        return false
    }
}
#endif
