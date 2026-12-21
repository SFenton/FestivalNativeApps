#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore

// MARK: - Find Rival

/// The native player-only Find Rival sheet, with debounce and cancellation.
@MainActor
final class AKFindRivalController: AKSheetsController, NSSearchFieldDelegate {
    private let field = NSSearchField()
    private let table = AKSheetsTable()
    private let state = NSView()
    private var task: Task<Void, Never>?

    /// - Parameter context: The active section and shared session.
    init(context: AKContext) {
        super.init(heading: "Find Rival", closeID: "fst.rivals.findRival.close", size: NSSize(width: 560, height: 620), context: context)
        preferredContentSize = sheetSize
    }

    override func buildBody(in container: NSView) {
        field.target = self
        field.action = #selector(search)
        field.delegate = self
        field.placeholderString = "Find Rival"
        field.sendsWholeSearchString = false
        field.sendsSearchStringImmediately = true
        field.font = .preferredFont(forTextStyle: .body)
        AKLayout.label(field, "fst.rivals.findRival.search", "Find Rival", role: .textField)
        field.translatesAutoresizingMaskIntoConstraints = false
        table.translatesAutoresizingMaskIntoConstraints = false
        state.translatesAutoresizingMaskIntoConstraints = false
        table.activated = { [weak self] row in
            guard let self, case let .player(player, _, _) = row else { return }
            self.context.navigator?.open(.rivalDetail(rivalId: player.accountId, name: player.displayName, scope: nil),
                                         returningTo: self)
        }
        container.addSubview(field)
        container.addSubview(table)
        container.addSubview(state)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            field.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            field.topAnchor.constraint(equalTo: container.topAnchor),
            field.heightAnchor.constraint(greaterThanOrEqualToConstant: 32),
            table.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            table.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            table.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 12),
            table.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            state.leadingAnchor.constraint(equalTo: table.leadingAnchor), state.trailingAnchor.constraint(equalTo: table.trailingAnchor),
            state.topAnchor.constraint(equalTo: table.topAnchor), state.bottomAnchor.constraint(equalTo: table.bottomAnchor),
        ])
        show(.empty("", "Enter at least two characters to search for a rival."), id: "fst.rivals.findRival.hint")
    }

    override func initialFocus() -> NSView? { field }
    override func viewDidDisappear() { super.viewDidDisappear(); task?.cancel() }

    @objc private func search() {
        task?.cancel()
        let term = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard term.count >= 2 else {
            show(.empty("", "Enter at least two characters to search for a rival."), id: "fst.rivals.findRival.hint")
            return
        }
        show(.loading("Searching Players"), id: "fst.rivals.findRival.loading")
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await Task.sleep(for: .milliseconds(250))
                let response = try await self.context.session.client().searchPlayers(query: term)
                try Task.checkCancellation()
                if response.results.isEmpty {
                    self.show(.empty("No player results found", "Check the spelling or try another player name."),
                              id: "fst.rivals.findRival.empty", retryTitle: "Retry Search",
                              retry: { [weak self] in self?.search() })
                } else {
                    self.state.isHidden = true
                    self.table.isHidden = false
                    self.table.setRows(response.results.map {
                        .player($0, "fst.rivals.findRival.result.\($0.accountId)", label: "View rivalry with \($0.displayName)")
                    })
                    self.table.setAccessibilityIdentifier("fst.rivals.findRival.results")
                }
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                self.show(.failed(ServiceIssue(error), "Player search unavailable"), id: "fst.rivals.findRival.error",
                          retry: { [weak self] in self?.search() })
            }
        }
    }

    private func show(_ value: AKStateView.State, id: String, retryTitle: String = "Retry", retry: (() -> Void)? = nil) {
        state.subviews.forEach { $0.removeFromSuperview() }
        let status = AKStateView(value, retry: retry, retryTitle: retryTitle)
        status.setAccessibilityIdentifier(id)
        AKLayout.pin(status, in: state)
        state.isHidden = false
        table.isHidden = true
    }

    func controlTextDidChange(_ notification: Notification) { search() }
}

// MARK: - Suggestions filter

/// The live native Suggestions filter. Every switch applies immediately; Reset clears overrides, not the selected chart.
@MainActor
final class AKSuggestionsFilterController: AKSheetsController {
    private var draft: SuggestionFilterSettings
    private let instruments: [Instrument]
    private let change: (SuggestionFilterSettings) -> Void
    private var selected: Instrument?
    private let filterStack = NSStackView()
    private let scroll = NSScrollView()
    private let picker = NSPopUpButton(title: "Choose Instrument", target: nil, action: nil)

    /// - Parameters:
    ///   - applied: The saved filter.
    ///   - instruments: Settings-visible charts in source order.
    ///   - context: The active shell and shared session.
    ///   - change: Saves each immediate change.
    init(applied: SuggestionFilterSettings, instruments: [Instrument], context: AKContext,
         change: @escaping (SuggestionFilterSettings) -> Void) {
        draft = applied
        self.instruments = instruments
        self.change = change
        super.init(heading: "Filter Suggestions", closeID: "fst.suggestions.filter.done",
                   size: NSSize(width: 560, height: 640), context: context)
        preferredContentSize = sheetSize
    }

    override func buildBody(in container: NSView) {
        let document = AKScrollDocument()
        scroll.documentView = document
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        AKLayout.pin(scroll, in: container)
        document.translatesAutoresizingMaskIntoConstraints = false
        document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
        filterStack.orientation = .vertical
        filterStack.alignment = .leading
        filterStack.spacing = 16
        filterStack.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 20, right: 20)
        AKLayout.pin(filterStack, in: document)
        scroll.setAccessibilityIdentifier("fst.suggestions.filter.form")
        picker.target = self
        picker.action = #selector(instrumentChanged)
        picker.addItem(withTitle: "Choose Instrument")
        picker.addItems(withTitles: instruments.map(\.label))
        AKLayout.label(picker, "fst.suggestions.filter.instrument-picker", "Choose Instrument", role: .popUpButton)
        render()
    }

    private func render() {
        filterStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if !instruments.isEmpty {
            let rows = instruments.map { instrument in
                AKSettingsControls.toggle(instrument.label, identifier: "fst.suggestions.filter.instrument.\(instrument.rawValue)",
                                          value: draft.isInstrumentEnabled(instrument), on: { [weak self] value in
                    self?.draft.setInstrumentEnabled(instrument, enabled: value); self?.save()
                })
            }
            add(AKSettingsControls.section("Instruments", subtitle: "Hide suggestions for specific charts. Only instruments enabled in Settings are listed.", rows: rows))
        }
        let general = SuggestionCategoryType.allCases.map { type in
            AKSettingsControls.toggle(type.label, detail: type.filterDescription, identifier: "fst.suggestions.filter.type.\(type.rawValue)",
                                      value: draft.isGlobalEnabled(type), on: { [weak self] value in
                guard let self else { return }
                self.draft.setGlobalType(type, enabled: value, instruments: self.instruments)
                self.save()
                self.render()
            })
        }
        add(AKSettingsControls.section("General", subtitle: "Turn whole suggestion categories on or off.", rows: general))
        if !instruments.isEmpty {
            var rows: [NSView] = [picker]
            if picker.superview != nil { picker.removeFromSuperview() }
            picker.selectItem(at: selected.flatMap { instruments.firstIndex(of: $0) }.map { $0 + 1 } ?? 0)
            if let selected {
                rows += SuggestionCategoryType.allCases.map { type in
                    AKSettingsControls.toggle(type.label, identifier: "fst.suggestions.filter.type.\(selected.rawValue).\(type.rawValue)",
                                              value: draft.isTypeEnabled(type, instrument: selected), on: { [weak self] value in
                        guard let self else { return }
                        self.draft.setPerInstrumentType(type, instrument: selected, enabled: value, allInstruments: self.instruments)
                        self.save(); self.render()
                    })
                }
            }
            add(AKSettingsControls.section("Instrument-Specific", subtitle: "Fine-tune one chart at a time.", rows: rows))
        }
        let reset = NSButton(title: "Reset Filters", target: self, action: #selector(reset))
        AKLayout.label(reset, "fst.suggestions.filter.reset", "Reset Filters", role: .button)
        add(reset)
    }

    private func add(_ view: NSView) {
        filterStack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: filterStack.widthAnchor, constant: -40).isActive = true
    }

    @objc private func instrumentChanged(_ sender: NSPopUpButton) {
        let index = sender.indexOfSelectedItem - 1
        selected = instruments.indices.contains(index) ? instruments[index] : nil
        render()
    }

    @objc private func reset() { draft.reset(); save(); render() }
    private func save() { change(draft) }
}
#endif
