#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Filter sheet

/// The live Songs filter: public catalogue choices, score checks and one-instrument
/// drill-down pages. Changes are coalesced after the control's native feedback.
final class UKSongsFilterSheetController: UKModalListViewController {
    struct Inputs {
        var appliedGeneral: SongGeneralFilter
        var showShop: Bool
        var shopAvailable: Bool
        var availableDecades: [Int]
        var availableDurations: [Int]
        var appliedPlayerFilter: SongPlayerScoreFilter
        var appliedInstrument: Instrument?
        var visibleInstruments: Set<Instrument>
        var selectedPlayer: Bool
        var scoreAvailable: Bool
        var invalidScoreFilteringEnabled: Bool
        var availableSeasons: [Int]
    }

    private let inputs: Inputs
    private var draftGeneral: SongGeneralFilter
    private var draftPlayerFilter: SongPlayerScoreFilter
    private var draftInstrument: Instrument?
    private let onApply: (SongGeneralFilter, SongPlayerScoreFilter, Instrument?) throws -> Void
    private let availableDecades: [Int]
    private let availableDurations: [Int]
    private var committed: ChoiceKey
    private var errorLabel: UILabel?
    private var errorSection: UKModalSection?
    private var instrumentSelector: UKInstrumentSelectorView?
    private var bucketRows: [UIView] = []
    private var applyTask: Task<Void, Never>?

    private struct ChoiceKey: Equatable {
        let general: SongGeneralFilter
        let player: SongPlayerScoreFilter
        let instrument: Instrument?
    }

    private var key: ChoiceKey {
        ChoiceKey(
            general: draftGeneral, player: draftPlayerFilter, instrument: draftInstrument
        )
    }

    private var canEnableScores: Bool { inputs.selectedPlayer && inputs.scoreAvailable }
    private var visibleInstruments: [Instrument] {
        Instrument.allCases.filter(inputs.visibleInstruments.contains)
    }

    /// Creates the root Filter Songs page.
    ///
    /// - Parameters:
    ///   - inputs: Loaded choices and available filter domains.
    ///   - onApply: Persists and recomputes a completed draft change.
    init(
        _ inputs: Inputs,
        onApply: @escaping (SongGeneralFilter, SongPlayerScoreFilter, Instrument?) throws -> Void
    ) {
        var inputs = inputs
        inputs.appliedPlayerFilter = inputs.appliedPlayerFilter.scoped(
            to: inputs.visibleInstruments
        )
        self.inputs = inputs
        availableDecades = Array(
            Set(inputs.availableDecades).union(inputs.appliedGeneral.excludedDecades)
        ).sorted()
        availableDurations = Array(
            Set(inputs.availableDurations).union(inputs.appliedGeneral.excludedDurations)
        ).sorted()
        draftGeneral = inputs.appliedGeneral
        draftPlayerFilter = inputs.appliedPlayerFilter
        draftInstrument = inputs.appliedInstrument
        committed = ChoiceKey(
            general: inputs.appliedGeneral, player: inputs.appliedPlayerFilter,
            instrument: inputs.appliedInstrument
        )
        self.onApply = onApply
        super.init(nibName: nil, bundle: nil)
        listIdentifier = "fst.songs.filter.form"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isBeingDismissed || navigationController?.isBeingDismissed == true {
            flushDraft()
        }
    }

    override func refresh() {
        super.refresh()
        setRows(
            bucketRows, visible: inputs.selectedPlayer && draftInstrument != nil,
            animated: isViewLoaded && view.window != nil
        )
        scheduleApply()
    }

    // MARK: Build

    override func build() {
        let generalRows: [UIView] = [
            navigationRow(
                "Year", identifier: "fst.songs.filter.year",
                value: { [unowned self] in
                    SongsFilterSummary.buckets(
                        excluded: draftGeneral.excludedDecades, available: availableDecades
                    )
                }
            ) { [unowned self] in yearPage() },
            navigationRow(
                "Duration", identifier: "fst.songs.filter.duration",
                value: { [unowned self] in
                    SongsFilterSummary.buckets(
                        excluded: draftGeneral.excludedDurations, available: availableDurations
                    )
                }
            ) { [unowned self] in durationPage() },
        ] + shopAndBassRows()
        addSection(
            "Song Details", identifier: "fst.songs.filter.general", rows: generalRows
        )

        if inputs.selectedPlayer {
            addScoreSection()
            addInstrumentSection()
        }

        addResetSection(
            title: "Reset Filter Settings",
            hint: "Restore all filter options to their defaults.",
            identifier: "fst.songs.filter.reset"
        ) { [unowned self] in
            draftGeneral = SongGeneralFilter()
            draftPlayerFilter = SongPlayerScoreFilter()
            draftInstrument = nil
            instrumentSelector?.selected = nil
        }

        let error = UKLabel(color: BrandUIColors.gold)
        error.accessibilityIdentifier = "fst.songs.filter.save-error"
        errorLabel = error
        errorSection = addSection(rows: [error], hidden: true)
    }

    private func shopAndBassRows() -> [UIView] {
        var rows: [UIView] = []
        if inputs.showShop {
            rows.append(navigationRow(
                "Item Shop", identifier: "fst.songs.filter.shop",
                value: { [unowned self] in SongsFilterSummary.shop(draftGeneral.shop) }
            ) { [unowned self] in shopPage() })
        }
        rows.append(navigationRow(
            "Double Bass", identifier: "fst.songs.filter.double-bass",
            value: { [unowned self] in SongsFilterSummary.doubleBass(draftGeneral) }
        ) { [unowned self] in doubleBassPage() })
        return rows
    }

    private func addScoreSection() {
        let global = navigationRow(
            "All Enabled Charts", identifier: "fst.songs.filter.score.global",
            value: { [unowned self] in
                scoreValue {
                    SongsFilterSummary.global(
                        draftPlayerFilter, visible: visibleInstruments,
                        overThreshold: inputs.invalidScoreFilteringEnabled
                    )
                }
            }
        ) { [unowned self] in globalScoresPage() }
        let individual = navigationRow(
            "Individual Charts", identifier: "fst.songs.filter.score.individual",
            value: { [unowned self] in
                scoreValue {
                    SongsFilterSummary.individual(
                        draftPlayerFilter, visible: visibleInstruments
                    )
                }
            }
        ) { [unowned self] in individualScoresPage() }
        addSection(
            "Scores & Full Combos", identifier: "fst.songs.filter.scores",
            rows: [global, individual],
            footer: inputs.scoreAvailable
                ? nil
                : "Score filters need published player scores from the current Songs catalogue."
        )
    }

    private func addInstrumentSection() {
        let selector = instrumentSelectorRow(
            instruments: visibleInstruments, selected: draftInstrument,
            identifier: "fst.songs.filter.instrument", deferSelection: true
        ) { [unowned self] instrument in
            draftInstrument = instrument
            refresh()
        }
        instrumentSelector = selector
        bucketRows = SongBucketKind.allCases.map(bucketNavigationRow)
        addSection(
            "Instrument", identifier: "fst.songs.filter.instrument-section",
            rows: [selector] + bucketRows,
            footer: "Filtering to a single instrument enables more filters."
        )
        setRows(bucketRows, visible: draftInstrument != nil, animated: false)
    }

    private func scoreValue(_ value: () -> String) -> String {
        canEnableScores ? value() : SongsFilterSummary.unavailable
    }

    // MARK: Public catalogue pages

    private func yearPage() -> UKModalListViewController {
        bucketPage(
            id: "year", title: "Year",
            hint: "Filter songs by their release decade.",
            keys: availableDecades, label: SongGeneralFilter.decadeLabel,
            excluded: \.excludedDecades
        )
    }

    private func durationPage() -> UKModalListViewController {
        bucketPage(
            id: "duration", title: "Duration",
            hint: "Filter songs by their duration.",
            keys: availableDurations, label: SongGeneralFilter.durationLabel,
            excluded: \.excludedDurations
        )
    }

    private func bucketPage(
        id: String, title: String, hint: String, keys: [Int],
        label: @escaping (Int) -> String,
        excluded: WritableKeyPath<SongGeneralFilter, Set<Int>>
    ) -> UKModalListViewController {
        modalSubpage(
            title: title, listIdentifier: "fst.songs.filter.form"
        ) { [unowned self] page in
            let actions = bulkRow(
                in: page, id: id, title: title,
                all: { self.draftGeneral[keyPath: excluded] = [] },
                none: { self.draftGeneral[keyPath: excluded] = Set(keys) }
            )
            let rows = keys.map { key in
                page.toggleRow(
                    label(key), identifier: "fst.songs.filter.\(id).\(key)",
                    isOn: { !self.draftGeneral[keyPath: excluded].contains(key) },
                    set: { included in
                        if included {
                            self.draftGeneral[keyPath: excluded].remove(key)
                        } else {
                            self.draftGeneral[keyPath: excluded].insert(key)
                        }
                    }
                )
            }
            page.addSection(rows: [actions] + rows, footer: hint)
        }
    }

    private func shopPage() -> UKModalListViewController {
        modalSubpage(
            title: "Item Shop", listIdentifier: "fst.songs.filter.form"
        ) { [unowned self] page in
            var rows: [UIView] = [
                page.toggleRow(
                    "Available in Item Shop", identifier: "fst.songs.filter.shop-available",
                    isOn: { self.draftGeneral.shop.available },
                    set: { available in
                        self.draftGeneral.shop = SongShopFilter(
                            available: available,
                            unavailable: self.draftGeneral.shop.unavailable
                        )
                    }
                ),
                page.toggleRow(
                    "Not Available in Item Shop",
                    identifier: "fst.songs.filter.shop-unavailable",
                    isOn: { self.draftGeneral.shop.unavailable },
                    set: { unavailable in
                        self.draftGeneral.shop = SongShopFilter(
                            available: self.draftGeneral.shop.available,
                            unavailable: unavailable
                        )
                    }
                ),
            ]
            if !self.inputs.shopAvailable && self.draftGeneral.shop.needsShopFeed {
                rows.append(page.noteRow(
                    "Item Shop filters need matching public Songs and Shop data."
                ))
            }
            page.addSection(
                rows: rows,
                footer: "Filter songs by whether they are available in the Item Shop."
            )
        }
    }

    private func doubleBassPage() -> UKModalListViewController {
        modalSubpage(
            title: "Double Bass", listIdentifier: "fst.songs.filter.form"
        ) { [unowned self] page in
            page.addSection(
                rows: [
                    page.toggleRow(
                        "Double Bass Support",
                        identifier: "fst.songs.filter.double-bass.supported",
                        isOn: { self.draftGeneral.doubleBassSupported },
                        set: { self.draftGeneral.doubleBassSupported = $0 }
                    ),
                    page.toggleRow(
                        "No Double Bass Support",
                        identifier: "fst.songs.filter.double-bass.unsupported",
                        isOn: { self.draftGeneral.doubleBassUnsupported },
                        set: { self.draftGeneral.doubleBassUnsupported = $0 }
                    ),
                ],
                footer: "Filter songs that have or don't have double bass charts for Pro Drums."
            )
        }
    }

    // MARK: Score pages

    private func globalScoresPage() -> UKModalListViewController {
        modalSubpage(
            title: "All Enabled Charts", listIdentifier: "fst.songs.filter.form"
        ) { [unowned self] page in
            var rows = SongScoreFilterKind.allCases.map { kind in
                page.toggleRow(
                    kind.label, identifier: "fst.songs.filter.score.global.\(kind.rawValue)",
                    isOn: {
                        self.draftPlayerFilter.allVisible(
                            kind, visibleInstruments: Set(self.visibleInstruments)
                        )
                    },
                    enabled: { self.canEnableScores },
                    set: {
                        self.draftPlayerFilter = self.draftPlayerFilter.settingAll(
                            kind, visibleInstruments: Set(self.visibleInstruments), enabled: $0
                        )
                    }
                )
            }
            if self.inputs.invalidScoreFilteringEnabled {
                rows.append(page.toggleRow(
                    "Over CHOpt Threshold",
                    identifier: "fst.songs.filter.score.global.overThreshold",
                    isOn: {
                        self.draftPlayerFilter.allVisibleOverThreshold(
                            visibleInstruments: Set(self.visibleInstruments)
                        )
                    },
                    enabled: { self.canEnableScores },
                    set: {
                        self.draftPlayerFilter = self.draftPlayerFilter.settingAllOverThreshold(
                            visibleInstruments: Set(self.visibleInstruments), enabled: $0
                        )
                    }
                ))
            }
            let note = self.canEnableScores
                ? "Turning these on or off changes every chart shown in Settings. Checks match any enabled chart."
                : "Turning these on or off changes every chart shown in Settings. Checks match any enabled chart. "
                    + "Score filters need published player scores from the current Songs catalogue."
            page.addSection(rows: rows, footer: note)
        }
    }

    private func individualScoresPage() -> UKModalListViewController {
        modalSubpage(
            title: "Individual Charts", listIdentifier: "fst.songs.filter.form"
        ) { [unowned self] page in
            for (index, chart) in self.visibleInstruments.enumerated() {
                var rows = SongScoreFilterKind.allCases.map { kind in
                    page.toggleRow(
                        kind.label(for: chart),
                        identifier: "fst.songs.filter.score.chart.\(chart.rawValue).\(kind.rawValue)",
                        isOn: { self.draftPlayerFilter.contains(kind, for: chart) },
                        enabled: { self.canEnableScores },
                        set: {
                            self.draftPlayerFilter = self.draftPlayerFilter.setting(
                                kind, for: chart, enabled: $0
                            )
                        }
                    )
                }
                if self.inputs.invalidScoreFilteringEnabled {
                    rows.append(page.toggleRow(
                        "\(chart.label) Over CHOpt Threshold",
                        identifier: "fst.songs.filter.score.chart.\(chart.rawValue).overThreshold",
                        isOn: { self.draftPlayerFilter.containsOverThreshold(chart) },
                        enabled: { self.canEnableScores },
                        set: {
                            self.draftPlayerFilter = self.draftPlayerFilter.settingOverThreshold(
                                chart, enabled: $0
                            )
                        }
                    ))
                }
                let last = index == self.visibleInstruments.count - 1
                var footer = last
                    ? "Selected checks on one chart apply together; charts are combined."
                    : nil
                if last, !self.canEnableScores {
                    footer = (footer ?? "") + " "
                        + "Score filters need published player scores from the current Songs catalogue."
                }
                page.addSection(
                    chart.label,
                    identifier: "fst.songs.filter.score.instrument.\(chart.rawValue)",
                    icon: UKInstrumentIconView.image(for: chart), rows: rows, footer: footer
                )
            }
            if self.visibleInstruments.isEmpty {
                page.addSection(
                    rows: [page.noteRow("No charts are enabled in Settings.")],
                    footer: "Score filters need a chart that is visible in Settings."
                )
            }
        }
    }

    // MARK: Instrument bucket pages

    private func bucketNavigationRow(_ kind: SongBucketKind) -> UIView {
        let spec = bucketSpec(kind)
        return navigationRow(
            spec.title, identifier: "fst.songs.filter.\(kind.rawValue)",
            value: { [unowned self] in
                scoreValue {
                    SongsFilterSummary.buckets(
                        excluded: draftPlayerFilter.excluded(kind), available: spec.keys
                    )
                }
            }
        ) { [unowned self] in bucketPage(kind) }
    }

    private func bucketPage(_ kind: SongBucketKind) -> UKModalListViewController {
        let spec = bucketSpec(kind)
        return modalSubpage(
            title: spec.title, listIdentifier: "fst.songs.filter.form"
        ) { [unowned self] page in
            let actions = bulkRow(
                in: page, id: kind.rawValue, title: spec.title,
                enabled: { self.canEnableScores },
                all: {
                    self.draftPlayerFilter =
                        self.draftPlayerFilter.settingExcluded(kind, [])
                },
                none: {
                    self.draftPlayerFilter =
                        self.draftPlayerFilter.settingExcluded(kind, Set(spec.keys))
                }
            )
            let rows = spec.keys.map { key in
                let spoken = Self.spokenLabel(kind, key)
                var visual: UIView?
                if kind == .stars, key != 0 { visual = UKStarRatingView(stars: key) }
                if kind == .intensity, key != 0 {
                    visual = UKDifficultyMeterView(level: Double(key))
                }
                return page.toggleRow(
                    spoken, identifier: "fst.songs.filter.\(kind.rawValue).\(key)",
                    visual: visual,
                    isOn: { self.draftPlayerFilter.includes(kind, key) },
                    enabled: { self.canEnableScores },
                    set: {
                        self.draftPlayerFilter = self.draftPlayerFilter.setting(
                            kind, key, included: $0
                        )
                    }
                )
            }
            let unavailable = self.canEnableScores
                ? ""
                : " Score filters need published player scores from the current Songs catalogue."
            page.addSection(rows: [actions] + rows, footer: spec.hint + unavailable)
        }
    }

    private func bucketSpec(
        _ kind: SongBucketKind
    ) -> (title: String, hint: String, keys: [Int]) {
        switch kind {
        case .season:
            (
                "Season", "Filter songs by the season your high score was achieved.",
                inputs.availableSeasons
            )
        case .percentile:
            (
                "Percentile", "Show or hide songs based on their leaderboard ranking bracket.",
                SongPercentileBucket.keys
            )
        case .stars:
            (
                "Stars", "Filter songs by the number of stars on your high score.",
                SongStarsBucket.keys
            )
        case .intensity:
            (
                "Intensity", "Filter songs by the chart's intensity.",
                SongIntensityBucket.keys
            )
        }
    }

    // MARK: Shared row actions

    private func bulkRow(
        in page: UKModalListViewController, id: String, title: String,
        enabled: @escaping () -> Bool = { true },
        all: @escaping () -> Void, none: @escaping () -> Void
    ) -> UIView {
        nonisolated(unsafe) let all = all
        nonisolated(unsafe) let none = none
        func button(
            _ text: String, color: UIColor, suffix: String, action: @escaping () -> Void
        ) -> UIButton {
            nonisolated(unsafe) let action = action
            var configuration = UIButton.Configuration.plain()
            configuration.title = text
            configuration.baseForegroundColor = color
            configuration.contentInsets = .zero
            configuration.titleTextAttributesTransformer =
                UIConfigurationTextAttributesTransformer { incoming in
                    var outgoing = incoming
                    outgoing.font = UKFont.font(.subheadline, weight: .semibold)
                    return outgoing
                }
            let button = UIButton(configuration: configuration, primaryAction: UIAction { _ in
                action()
                page.refresh()
            })
            button.accessibilityLabel = "\(text), \(title)"
            button.accessibilityIdentifier = "fst.songs.filter.\(id).\(suffix)"
            button.accessibilityUserInputLabels = ["\(text) \(title)", text]
            button.titleLabel?.adjustsFontForContentSizeCategory = true
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            let sync: () -> Void = { [weak button] in
                button?.isEnabled = enabled()
            }
            sync()
            page.onRefresh(sync)
            return button
        }
        let row = UIStackView(arrangedSubviews: [
            UIView(),
            button(
                "Select All", color: BrandUIColors.textPrimary,
                suffix: "select-all", action: all
            ),
            button(
                "Clear All", color: UKModalStyle.destructive,
                suffix: "clear-all", action: none
            ),
        ])
        row.spacing = 16
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return row
    }

    // MARK: Apply coalescing

    private func scheduleApply() {
        guard key != committed else { return }
        applyTask?.cancel()
        applyTask = Task { @MainActor [self] in
            do {
                try await Task.sleep(for: .milliseconds(200))
            } catch is CancellationError {
                return
            } catch {
                return
            }
            guard !Task.isCancelled, key != committed else { return }
            commitDraft()
        }
    }

    private func flushDraft() {
        guard key != committed else { return }
        applyTask?.cancel()
        commitDraft()
    }

    private func commitDraft() {
        let next = key
        committed = next
        do {
            try onApply(draftGeneral, draftPlayerFilter, draftInstrument)
            errorLabel?.text = nil
            if let errorSection { setSection(errorSection, hidden: true, animated: true) }
        } catch {
            errorLabel?.text = "Could not save filters: \(error.localizedDescription)"
            if let errorSection { setSection(errorSection, hidden: false, animated: true) }
        }
    }

    private static func spokenLabel(_ kind: SongBucketKind, _ key: Int) -> String {
        switch kind {
        case .season: SongSeasonBucket.label(key)
        case .percentile: SongPercentileBucket.label(key)
        case .stars: SongStarsBucket.label(key)
        case .intensity: SongIntensityBucket.label(key)
        }
    }
}
#endif
