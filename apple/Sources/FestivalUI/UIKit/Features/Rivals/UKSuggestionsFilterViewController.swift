#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Filter sheet

/// The live Suggestions filter (``SuggestionsFilterSheet``): per-instrument visibility,
/// global category switches, and the selected chart's overrides.
final class UKSuggestionsFilterViewController: UKModalListViewController {
    private static let categoryFill = UIColor.white.withAlphaComponent(0.06)
    private var draft: SuggestionFilterSettings
    private var committed: SuggestionFilterSettings
    private let visibleInstruments: [Instrument]
    private let mode: SuggestionMode
    private let onChange: (SuggestionFilterSettings) -> Void
    private var instrumentPanels: [Instrument: [UIView]] = [:]
    private var revealedInstrument: Instrument?
    private var applyTask: Task<Void, Never>?

    /// Creates the sheet's page.
    ///
    /// - Parameters:
    ///   - applied: The currently saved filter.
    ///   - visibleInstruments: Settings-visible charts, in source order.
    ///   - onChange: Saves each change as it happens.
    init(applied: SuggestionFilterSettings, visibleInstruments: [Instrument], mode: SuggestionMode = .solo, onChange: @escaping (SuggestionFilterSettings) -> Void) {
        draft = applied
        committed = applied
        self.visibleInstruments = visibleInstruments
        self.mode = mode
        self.onChange = onChange
        super.init(nibName: nil, bundle: nil)
        listIdentifier = "fst.suggestions.filter.form"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func build() {
        if mode == .solo, !visibleInstruments.isEmpty {
            let instrumentRows = visibleInstruments.map { instrument in
                let icon = UKInstrumentIconView(instrument, size: 28, hidesFromAccessibility: true)
                let label = UIStackView(arrangedSubviews: [icon, UKLabel(instrument.label, usesSwiftUILeading: true)])
                label.alignment = .center
                label.spacing = 12
                return toggleRow(
                    instrument.label, identifier: "fst.suggestions.filter.instrument.\(instrument.rawValue)",
                    visual: paddedLabel(label),
                    isOn: { [unowned self] in draft.isInstrumentEnabled(instrument) }
                ) { [unowned self] enabled in update { $0.setInstrumentEnabled(instrument, enabled: enabled) } }
            }
            addSection(
                "Instruments", rows: instrumentRows,
                footer: "Hide suggestions for specific charts. Only instruments enabled in Settings are listed.",
                fill: Self.categoryFill
            )
        }
        let types = mode == .solo ? SuggestionCategoryType.allCases : SuggestionCategoryType.bandCases
        let generalRows = types.map { type in
            let label = UIStackView(arrangedSubviews: [
                UKLabel(type.label, wrapsToLayoutWidth: true),
                UKLabel(type.filterDescription, style: .caption1, wrapsToLayoutWidth: true),
            ])
            label.axis = .vertical
            label.spacing = 2
            return toggleRow(
                type.label, identifier: "fst.suggestions.filter.type.\(type.rawValue)",
                visual: paddedLabel(label), accessibilityLabel: "\(type.label), \(type.filterDescription)",
                isOn: { [unowned self] in draft.isGlobalEnabled(type) }
            ) { [unowned self] enabled in
                update { $0.setGlobalType(type, enabled: enabled, instruments: visibleInstruments) }
            }
        }
        addSection(
            "General", rows: generalRows,
            footer: "Turn whole suggestion categories on or off.", fill: Self.categoryFill
        )
        if mode == .solo, !visibleInstruments.isEmpty { addInstrumentSelector() }
        addResetSection(
            title: "Reset Suggestion Filters",
            hint: "Restore all suggestion filter options to their defaults.",
            identifier: "fst.suggestions.filter.reset"
        ) { [unowned self] in
            update { $0.reset() }
        }
    }

    private func update(_ change: (inout SuggestionFilterSettings) -> Void) {
        change(&draft)
        scheduleApply()
    }

    private func paddedLabel(_ label: UIView) -> UIView {
        UKGroupSectionView.paddedRow(label, horizontal: 0, vertical: UKGroupSectionView.formTextPadding, minimumHeight: 0)
    }

    private func addInstrumentSelector() {
        let selector = instrumentSelectorRow(
            instruments: visibleInstruments, selected: nil,
            identifier: "fst.suggestions.filter.instrument-picker"
        ) { [unowned self] instrument in
            if let revealedInstrument {
                setRows(
                    instrumentPanels[revealedInstrument] ?? [],
                    visible: false, animated: true
                )
            }
            if let instrument, let panel = instrumentPanels[instrument] {
                setRows(panel, visible: true, animated: true)
            }
            revealedInstrument = instrument
        }
        let panels = visibleInstruments.map(perInstrumentToggles)
        addSection(
            "Instrument-Specific", rows: [selector] + panels.flatMap { $0 },
            footer: "Fine-tune one chart at a time.", fill: Self.categoryFill
        )
        setRows(panels.flatMap { $0 }, visible: false, animated: false)
    }

    private func perInstrumentToggles(_ instrument: Instrument) -> [UIView] {
        if let panel = instrumentPanels[instrument] { return panel }
        let rows = SuggestionCategoryType.allCases.map { type in
            toggleRow(
                type.label, identifier: "fst.suggestions.filter.type.\(instrument.rawValue).\(type.rawValue)",
                isOn: { [unowned self] in draft.isTypeEnabled(type, instrument: instrument) }
            ) { [unowned self] enabled in
                update { $0.setPerInstrumentType(type, instrument: instrument, enabled: enabled, allInstruments: visibleInstruments) }
            }
        }
        instrumentPanels[instrument] = rows
        return rows
    }

    private func scheduleApply() {
        guard committed != draft else { return }
        applyTask?.cancel()
        applyTask = Task { @MainActor [self] in
            do {
                try await Task.sleep(for: .milliseconds(200))
            } catch is CancellationError {
                return
            } catch {
                return
            }
            guard !Task.isCancelled, committed != draft else { return }
            committed = draft
            onChange(draft)
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isBeingDismissed || navigationController?.isBeingDismissed == true {
            applyTask?.cancel()
            guard committed != draft else { return }
            committed = draft
            onChange(draft)
        }
    }
}
#endif
