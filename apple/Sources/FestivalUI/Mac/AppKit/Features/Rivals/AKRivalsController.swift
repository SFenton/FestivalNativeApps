#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore

// MARK: - Rivals hub

/// The native Mac Rivals hub: common, combo, per-chart song and leaderboard sections.
@MainActor
final class AKRivalsController: AKRivalsListController {
    private enum HubGroup: Hashable, Sendable { case common, combo, song(Instrument), leaderboard(Instrument) }
    private enum HubRead: Sendable {
        case loaded([AKRivalsRow])
        case songs([AKRivalsRow], RivalsListResponse)
        case failed(ServiceIssue)
        var state: RivalsLoadState<[AKRivalsRow]> {
            switch self {
            case let .loaded(rows), let .songs(rows, _): .loaded(rows)
            case let .failed(issue): .failed(issue)
            }
        }
    }
    private var states: [HubGroup: RivalsLoadState<[AKRivalsRow]>] = [:]
    private var songResponses: [Instrument: RivalsListResponse] = [:]
    private var account: String?
    private var revision = 0
    private var generation = 0
    private var pending: Set<HubGroup> = []
    private var retryTasks: [HubGroup: Task<Void, Never>] = [:]
    private var selectedTab = 0
    private lazy var rank: RivalRankMetric = PagePreferenceStore(defaults: settings).value(PagePreferences.rivalsRankBy)
    private var lastExperimental: Bool?
    private let tab = NSSegmentedControl(labels: ["Song", "Leaderboard"], trackingMode: .selectOne, target: nil, action: nil)
    private let rankButton = NSPopUpButton(title: "Total Score", target: nil, action: nil)

    override var pageIdentity: String { "\(super.pageIdentity)|\(experimentalRanks)|\(rank.rawValue)|\(selectedTab)" }
    override var pageMenus: PageToolMenuState {
        var menu = PageToolMenuState()
        menu.page = PageMenuCommands(findRival: { [weak self] in self?.findRival() })
        if selectedTab == 1, experimentalRanks {
            menu.rankBy = RankByMenuCommands(options: RivalRankMetric.enabled(experimentalRanks: true).map {
                .init(id: $0.rawValue, label: $0.label)
            }, selected: rank.rawValue, select: { [weak self] value in
                guard let metric = RivalRankMetric(rawValue: value) else { return }
                self?.selectRank(metric)
            })
        }
        return menu
    }
    override var toolbarActions: [AKToolbarAction] {
        [AKToolbarAction(.init("fst.rivals.findRival"), title: "Find Rival",
                         symbol: "person.crop.circle.badge.questionmark", action: #selector(findRivalAction),
                         isEnabled: session.selectedPlayer != nil)] + super.toolbarActions
    }
    override var firstRunPage: FirstRunPageKey? { .rivals }

    override func configurePage() {
        title = "Rivals"
        rank = PagePreferenceStore(defaults: settings).value(PagePreferences.rivalsRankBy)
        tab.selectedSegment = 0
        tab.target = self
        tab.action = #selector(tabChanged)
        tab.setAccessibilityValue("Song")
        tab.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tab)
        NSLayoutConstraint.activate([
            tab.topAnchor.constraint(equalTo: view.topAnchor, constant: 8),
            tab.centerXAnchor.constraint(equalTo: view.centerXAnchor),
        ])
        scroll.contentInsets = NSEdgeInsets(top: 42, left: 0, bottom: 0, right: 0)
        AKLayout.label(tab, "fst.rivals.tab", "View", role: .tabGroup)
        rankButton.target = self
        rankButton.action = #selector(rankChanged)
        updateRankControl()
        rankButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(rankButton)
        NSLayoutConstraint.activate([
            rankButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            rankButton.topAnchor.constraint(equalTo: tab.bottomAnchor, constant: 8),
        ])
        AKLayout.label(rankButton, "fst.rivals.rankBy", "Rank By", role: .popUpButton)
    }

    override func settingsDidChange() {
        updateRankControl()
        sessionChanged()
        pageToolsDidChange()
    }

    private func updateRankControl() {
        let experimental = experimentalRanks
        if lastExperimental == false, experimental {
            rank = PagePreferenceStore(defaults: settings).value(PagePreferences.rivalsRankBy)
        }
        lastExperimental = experimental
        rank = rank.coerced(experimentalRanks: experimental)
        rankButton.removeAllItems()
        rankButton.addItems(withTitles: RivalRankMetric.enabled(experimentalRanks: experimental).map(\.label))
        rankButton.selectItem(withTitle: rank.label)
        rankButton.setAccessibilityValue(rank.label)
        rankButton.isHidden = selectedTab == 0 || !experimental
        scroll.contentInsets = NSEdgeInsets(top: rankButton.isHidden ? 42 : 76, left: 0, bottom: 0, right: 0)
    }

    override func cancelPendingLoads() -> Bool {
        // The task group may still be unwinding after its last result painted.
        let interrupted = !pending.isEmpty || !retryTasks.isEmpty
        _ = super.cancelPendingLoads()
        pending.removeAll()
        for retry in retryTasks.values { retry.cancel() }
        retryTasks = [:]
        generation &+= 1
        return interrupted
    }

    override func loadPage() {
        states = [:]
        songResponses = [:]
        account = session.selectedPlayer?.accountId
        revision = session.publicationRevision
        rank = rank.coerced(experimentalRanks: experimentalRanks)
        guard account != nil else { showChooseProfile(); return }
        let instruments = instruments
        guard !instruments.isEmpty else {
            setState(.empty("No Instruments Enabled", "Enable at least one instrument in Settings to see rivals."))
            return
        }
        setState(.loading("Loading Rivals"))
        var reads = instruments.map { selectedTab == 0 ? HubGroup.song($0) : .leaderboard($0) }
        if selectedTab == 0, RivalCombo.deriveScope(visible: instruments) != nil { reads.append(.combo) }
        pending = Set(reads)
        let generation = generation
        startPageLoad { [weak self, session, reads, rank] in
            await withTaskGroup(of: (HubGroup, HubRead).self) { group in
                for key in reads {
                    group.addTask {
                        (key, await Self.read(key, session: session, instruments: instruments, rank: rank))
                    }
                }
                for await (key, value) in group {
                    guard !Task.isCancelled, let self, self.generation == generation, self.session.selectedPlayer?.accountId == self.account,
                          self.session.publicationRevision == self.revision else { continue }
                    self.pending.remove(key)
                    self.states[key] = value.state
                    if case let .songs(_, response) = value, case let .song(instrument) = key {
                        self.songResponses[instrument] = response
                    }
                    self.render(instruments)
                }
            }
        }
    }

    private func render(_ instruments: [Instrument]) {
        var groups: [AKRivalsGroup] = []
        if selectedTab == 0 {
            if instruments.count >= 2 {
                let values = instruments.map { states[.song($0)] }
                if let issue = values.compactMap({ state -> ServiceIssue? in if case let .failed(issue) = state { return issue }; return nil }).first {
                    groups.append(AKRivalsGroup("common", title: "Common Rivals", items: [errorItem(issue, group: .common)], offersQuickLink: false))
                } else {
                    let loaded = instruments.compactMap { songResponses[$0] }
                    if loaded.count == instruments.count {
                        let result = RivalCommonRivals.intersect(loaded)
                        let common = AKRivalsRow.rows(above: result.above, below: result.below, limit: nil)
                        if !common.isEmpty {
                            let scope = RivalScope.song(instruments: instruments.map(\.rawValue))
                            groups.append(group("common", title: "Common Rivals", rows: common, scope: scope))
                        }
                    } else { groups.append(AKRivalsGroup("common", title: "Common Rivals", items: [loadingItem], offersQuickLink: false)) }
                }
            }
            if let combo = RivalCombo.deriveScope(visible: instruments) {
                if let state = states[.combo] {
                    let scope = RivalScope.combo(token: combo.token, instruments: combo.instruments.map(\.rawValue))
                    groups.append(contentsOf: group("combo", title: "\(combo.label) Rivals", state: state, scope: scope, key: .combo))
                } else { groups.append(AKRivalsGroup("combo", title: "\(combo.label) Rivals", items: [loadingItem], offersQuickLink: false)) }
            }
            for instrument in instruments {
                let scope = RivalScope.song(instruments: [instrument.rawValue])
                groups.append(contentsOf: group(instrument.rawValue, title: "\(instrument.label) Rivals", state: states[.song(instrument)], scope: scope, key: .song(instrument)))
            }
        } else {
            for instrument in instruments {
                let scope = RivalScope.leaderboard(instrument: instrument.rawValue, rankBy: rank)
                groups.append(contentsOf: group(instrument.rawValue, title: "\(instrument.label) Rivals", state: states[.leaderboard(instrument)], scope: scope, key: .leaderboard(instrument)))
            }
        }
        if groups.isEmpty { setState(.empty("No Rivals Yet", "No rivals have been found for these instruments yet.")) }
        else { setGroups(groups) }
    }

    private func group(_ id: String, title: String, rows: [AKRivalsRow], scope: RivalScope) -> AKRivalsGroup {
        let preview = Array(rows.filter { $0.direction == .above }.prefix(3)) + Array(rows.filter { $0.direction == .below }.prefix(3))
        return AKRivalsGroup(id, title: title, items: preview.map { $0.item(scope: scope, navigator: context.navigator, split: true) },
                      action: AKRivalsItem("fst.rivals.\(id).view-all", title: ViewAllCta.viewAllRivals,
                                           label: ViewAllCta.name(label: ViewAllCta.viewAllRivals, card: title),
                                           action: { [weak self] in self?.context.navigator?.push(.allRivals(scope: scope)) }))
    }

    private func group(_ id: String, title: String, state: RivalsLoadState<[AKRivalsRow]>?, scope: RivalScope,
                       key: HubGroup) -> [AKRivalsGroup] {
        switch state {
        case nil, .loading: return [AKRivalsGroup(id, title: title, items: [loadingItem], offersQuickLink: false)]
        case let .failed(issue): return [AKRivalsGroup(id, title: title, items: [errorItem(issue, group: key)], offersQuickLink: false)]
        case let .loaded(rows) where rows.isEmpty: return []
        case let .loaded(rows): return [group(id, title: title, rows: rows, scope: scope)]
        }
    }

    private var loadingItem: AKRivalsItem { AKRivalsItem("fst.rivals.loading", title: "Loading") }
    private func errorItem(_ issue: ServiceIssue, group: HubGroup) -> AKRivalsItem {
        AKRivalsItem("fst.rivals.error", title: issue.title ?? "Rivals Unavailable", subtitle: issue.message,
                     detail: "Retry", action: { [weak self] in self?.retry(group) })
    }

    private func retry(_ group: HubGroup) {
        guard !suspended else { return }
        let instruments = instruments
        let keys: [HubGroup]
        if group == .common {
            keys = instruments.filter { if case .failed = states[.song($0)] { return true }; return false }.map(HubGroup.song)
        } else { keys = [group] }
        for key in keys {
            guard !retryTasks.keys.contains(key) else { continue }
            states[key] = .loading
            let generation = generation
            retryTasks[key] = Task { @MainActor [weak self, session, rank] in
                guard !Task.isCancelled else { return }
                let value = await Self.read(key, session: session, instruments: instruments, rank: rank)
                guard !Task.isCancelled, let self, self.generation == generation,
                      self.session.selectedPlayer?.accountId == self.account,
                      self.session.publicationRevision == self.revision else { return }
                self.states[key] = value.state
                if case let .songs(_, response) = value, case let .song(instrument) = key { self.songResponses[instrument] = response }
                self.retryTasks[key] = nil
                self.render(instruments)
            }
        }
        render(instruments)
    }

    private static func read(_ key: HubGroup, session: FestivalSession, instruments: [Instrument],
                             rank: RivalRankMetric) async -> HubRead {
        do {
            try Task.checkCancellation()
            switch key {
            case .common: return .loaded([])
            case let .song(instrument):
                let response = try await session.rivalsList(instrument: instrument)
                return .songs(AKRivalsRow.rows(response), response)
            case .combo:
                guard let combo = RivalCombo.deriveScope(visible: instruments) else { return .loaded([]) }
                return .loaded(AKRivalsRow.rows(try await session.rivalsComboList(token: combo.token)))
            case let .leaderboard(instrument):
                return .loaded(AKRivalsRow.rows(try await session.leaderboardRivals(instrument: instrument, rankBy: rank)))
            }
        } catch { return .failed(ServiceIssue(error)) }
    }

    private func selectRank(_ rank: RivalRankMetric) {
        self.rank = rank
        PagePreferenceStore(defaults: settings).set(PagePreferences.rivalsRankBy, rank)
        rankButton.selectItem(withTitle: rank.label)
        rankButton.setAccessibilityValue(rank.label)
        sessionChanged()
    }
    @objc private func tabChanged() {
        selectedTab = tab.selectedSegment
        tab.setAccessibilityValue(selectedTab == 0 ? "Song" : "Leaderboard")
        updateRankControl()
        sessionChanged()
        pageToolsDidChange()
    }
    @objc private func rankChanged() {
        guard let title = rankButton.titleOfSelectedItem,
              let metric = RivalRankMetric.enabled(experimentalRanks: experimentalRanks).first(where: { $0.label == title }) else { return }
        selectRank(metric)
    }
    @objc private func findRivalAction() { findRival() }
    private func findRival() {
        guard session.selectedPlayer != nil else { return }
        context.navigator?.presentSheet(AKRivalsRoutes.findRival(context: context.with(surface: .sheet)))
    }
}

#endif
