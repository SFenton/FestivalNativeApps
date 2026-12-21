#if os(macOS)
import AppKit
import FestivalCore

// MARK: - Native form primitives

/// A native form with stable order and a system close action.
@MainActor
class AKSongsForm: NSViewController {
    private let scroll = NSScrollView()
    private let document = AKScrollDocument()
    private let heading = NSTextField(labelWithString: "")
    private let close = NSButton(title: "Done", target: nil, action: nil)
    private let error = NSTextField(wrappingLabelWithString: "")
    let formID: String
    private let popover: Bool
    let stack = NSStackView()

    /// - Parameters:
    ///   - title: The form heading.
    ///   - identifier: The stable family used by the form's controls.
    ///   - popover: Whether to omit the sheet's Done button and scroll.
    init(title: String, identifier: String, popover: Bool = false) {
        formID = identifier
        self.popover = popover
        super.init(nibName: nil, bundle: nil)
        self.title = title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func loadView() {
        view = NSView()
        scroll.setAccessibilityIdentifier("\(formID).form")
        heading.stringValue = title ?? ""
        heading.font = .preferredFont(forTextStyle: .title2)
        heading.setAccessibilityIdentifier("\(formID).title")
        heading.setAccessibilityLabel(title ?? "")
        AKLayout.heading(heading)
        close.target = self
        close.action = #selector(dismissForm)
        close.keyEquivalent = "\u{1b}"
        close.setAccessibilityIdentifier("\(formID).done")
        error.textColor = .systemRed
        error.setAccessibilityIdentifier("\(formID).save-error")
        error.isHidden = true
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -18),
            stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -12),
        ])
        scroll.documentView = document
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
        for item in [heading, scroll, close, error] { item.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(item) }
        NSLayoutConstraint.activate([
            heading.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18),
            heading.topAnchor.constraint(equalTo: view.topAnchor, constant: 18),
            heading.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -18),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 8),
            scroll.bottomAnchor.constraint(equalTo: error.topAnchor, constant: -8),
            error.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18),
            error.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -18),
        ])
        if popover {
            close.removeFromSuperview()
            error.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12).isActive = true
        } else {
            NSLayoutConstraint.activate([
                error.bottomAnchor.constraint(equalTo: close.topAnchor, constant: -8),
                close.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -18),
                close.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12),
                close.heightAnchor.constraint(greaterThanOrEqualToConstant: 28),
            ])
        }
    }

    @objc private func dismissForm() {
        guard let sheet = view.window, let parent = sheet.sheetParent else { return }
        parent.endSheet(sheet)
    }

    override func cancelOperation(_ sender: Any?) {
        if popover { super.cancelOperation(sender) } else { dismissForm() }
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        configureKeyLoop()
    }

    /// Keep the native key loop in form order, including controls outside the clip view.
    fileprivate func configureKeyLoop() {
        guard !popover else { return }
        func buttons(_ view: NSView) -> [NSButton] {
            if let button = view as? NSButton { return button.isEnabled ? [button] : [] }
            if let body = view as? AKAccordionView { return body.keyViews.flatMap(buttons) }
            return (view as? NSStackView)?.arrangedSubviews.flatMap(buttons) ?? []
        }
        let stops = buttons(stack) + [close]
        view.window?.autorecalculatesKeyViewLoop = false
        view.window?.initialFirstResponder = stops.first
        for (index, control) in stops.enumerated() {
            control.nextKeyView = stops[(index + 1) % stops.count]
        }
    }

    /// - Parameter message: An explicit save error, or nil when the write succeeded.
    func setError(_ message: String?) {
        error.stringValue = message.map { "Could not save: \($0)" } ?? ""
        error.isHidden = message == nil
    }

    /// - Parameter views: New controls in native reading order.
    func replace(_ views: [NSView]) {
        let origin = scroll.contentView.bounds.origin
        let focused = (view.window?.firstResponder as? NSView)?.accessibilityIdentifier()
        stack.arrangedSubviews.forEach { stack.removeArrangedSubview($0); $0.removeFromSuperview() }
        for child in views {
            stack.addArrangedSubview(child)
            child.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        document.setAccessibilityChildren(views)
        document.setAccessibilityChildrenInNavigationOrder(views)
        scroll.contentView.scroll(to: origin)
        if popover { view.window?.recalculateKeyViewLoop() }
        else { configureKeyLoop() }
        if let focused, !focused.isEmpty {
            func restoreFocus(in parent: NSView) -> Bool {
                if parent.accessibilityIdentifier() == focused {
                    return parent.window?.makeFirstResponder(parent) == true
                }
                return parent.subviews.contains { restoreFocus(in: $0) }
            }
            _ = restoreFocus(in: stack)
        }
    }

    /// - Parameters:
    ///   - title: The native button title.
    ///   - id: Its stable identifier.
    ///   - action: The action to perform.
    /// - Returns: A native 28 pt button.
    func button(_ title: String, _ id: String, action: @escaping () -> Void) -> NSButton {
        let button = AKSongsChoiceButton(title: title, action: action)
        button.setAccessibilityIdentifier(id)
        button.setAccessibilityLabel(title)
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
        return button
    }

    /// - Parameters:
    ///   - title: The native switch label.
    ///   - id: Its stable identifier.
    ///   - value: The current value.
    ///   - enabled: Whether the switch can change.
    ///   - action: The action receiving the new value.
    /// - Returns: A single native accessible switch.
    func toggle(_ title: String, _ id: String, value: Bool, enabled: Bool = true,
                action: @escaping (Bool) -> Void) -> NSButton {
        let button = AKSongsChoiceButton(title: title) { }
        button.setButtonType(.switch)
        button.state = value ? .on : .off
        button.isEnabled = enabled
        button.onAction = { [weak button] in action(button?.state == .on) }
        button.setAccessibilityIdentifier(id)
        button.setAccessibilityLabel(title)
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
        return button
    }

    /// - Parameters:
    ///   - title: Group title.
    ///   - id: Stable group identifier.
    ///   - disclosure: Optional native triangle beside the visible group title.
    ///   - children: Controls in reading order.
    /// - Returns: A native group, not a feature-specific material.
    func group(_ title: String, _ id: String, disclosure: NSButton? = nil, children: [NSView]) -> NSView {
        let heading = NSTextField(wrappingLabelWithString: title)
        heading.font = .preferredFont(forTextStyle: .headline)
        heading.setAccessibilityIdentifier(id)
        let header: NSView
        if let disclosure {
            heading.setAccessibilityElement(false)
            heading.cell?.setAccessibilityElement(false)
            let row = NSStackView(views: [disclosure, heading])
            row.alignment = .centerY
            row.spacing = 4
            row.setAccessibilityChildren([disclosure])
            row.setAccessibilityChildrenInNavigationOrder([disclosure])
            header = row
        } else {
            heading.setAccessibilityLabel(title)
            AKLayout.heading(heading)
            header = heading
        }
        let box = NSStackView(views: [header] + children)
        box.orientation = .vertical
        box.alignment = .leading
        box.spacing = 6
        box.setAccessibilityChildren(box.arrangedSubviews)
        box.setAccessibilityChildrenInNavigationOrder(box.arrangedSubviews)
        for child in box.arrangedSubviews {
            child.widthAnchor.constraint(equalTo: box.widthAnchor).isActive = true
        }
        return box
    }
}

private final class AKSongsChoiceButton: NSButton {
    var onAction: () -> Void
    init(title: String, action: @escaping () -> Void) {
        onAction = action
        super.init(frame: .zero)
        self.title = title
        target = self
        self.action = #selector(invokeAction)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
    @objc private func invokeAction() { onAction() }
}

// MARK: - Sort

/// The shared Songs/Shop catalogue sort popover; a selection applies immediately.
@MainActor
final class AKSongsSortController: AKSongsForm {
    private var mode: SongSortMode
    private var ascending: Bool
    private let modes: [SongSortMode]
    private let instrumentModes: [SongSortMode]
    private let shopAvailable: Bool
    private let apply: (SongSortMode, Bool) -> Void

    /// - Parameters:
    ///   - mode: The applied mode.
    ///   - ascending: The applied direction.
    ///   - modes: The catalogue options in source order.
    ///   - instrumentModes: The selected chart's options.
    ///   - shopAvailable: Whether matching public Shop data exists.
    ///   - identifier: The stable control family.
    ///   - apply: Commits immediately.
    init(mode: SongSortMode, ascending: Bool, modes: [SongSortMode], instrumentModes: [SongSortMode],
         shopAvailable: Bool, identifier: String, apply: @escaping (SongSortMode, Bool) -> Void) {
        self.mode = mode; self.ascending = ascending; self.modes = modes; self.instrumentModes = instrumentModes
        self.shopAvailable = shopAvailable; self.apply = apply
        super.init(title: "Sort By", identifier: identifier, popover: true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func viewDidLoad() {
        super.viewDidLoad()
        preferredContentSize = NSSize(width: 340, height: 470)
        build()
    }

    private func build() {
        var views: [NSView] = [group("Sort Mode", "\(formID).mode", children: modes.map { choice in
            let button = toggle(choice.label, "\(formID).mode.\(choice.rawValue)", value: choice == mode,
                                enabled: choice != .shop || shopAvailable) { [weak self] _ in
                self?.mode = choice; self?.commit()
            }
            button.setButtonType(.radio)
            return button
        })]
        if !instrumentModes.isEmpty {
            views.append(group("Filtered Instrument Sort Mode", "\(formID).player-mode", children: instrumentModes.map { choice in
                let button = toggle(choice.label, "\(formID).player-mode.\(choice.rawValue)", value: choice == mode) { [weak self] _ in
                    self?.mode = choice; self?.commit()
                }
                button.setButtonType(.radio)
                return button
            }))
        }
        views.append(group("Direction", "\(formID).direction", children: [
            direction("Ascending", true), direction("Descending", false),
        ]))
        views.append(button("Reset Sort", "\(formID).reset") { [weak self] in
            self?.mode = .title; self?.ascending = true; self?.commit()
        })
        replace(views)
    }

    private func direction(_ title: String, _ value: Bool) -> NSButton {
        let button = toggle(title, "\(formID).direction.\(value ? "ascending" : "descending")", value: ascending == value) { [weak self] _ in
            self?.ascending = value; self?.commit()
        }
        button.setButtonType(.radio)
        button.setAccessibilitySelected(ascending == value)
        return button
    }

    private func commit() { apply(mode, ascending); build() }
}

// MARK: - Songs Filter

/// Public and selected-player Songs filters; invalid saved filters stay blocked until explicit Reset.
@MainActor
final class AKSongsFilterController: AKSongsForm {
    private var general: SongGeneralFilter
    private var player: SongPlayerScoreFilter
    private var instrument: Instrument?
    private let visible: Set<Instrument>
    private let songs: [Song]
    private let showShop: Bool
    private let shopAvailable: Bool
    private let selectedPlayer: Bool
    private let scoreAvailable: Bool
    private let invalid: Bool
    private let seasons: [Int]
    private let apply: (SongGeneralFilter, SongPlayerScoreFilter, Instrument?) throws -> Void
    private var open: Set<String> = []

    /// - Parameters:
    ///   - general: Applied public filters.
    ///   - player: Applied typed score filters.
    ///   - instrument: The explicit chart filter.
    ///   - visible: Settings-visible charts.
    ///   - songs: The catalogue's available decades and durations.
    ///   - showShop: Whether Settings shows Shop.
    ///   - shopAvailable: Whether a publication-matched feed exists.
    ///   - selectedPlayer: Whether an identity is selected.
    ///   - scoreAvailable: Whether a matching published score index exists.
    ///   - invalid: Whether Filter Invalid Scores is enabled.
    ///   - seasons: Available season keys.
    ///   - apply: The immediate, throwable persistence action.
    init(general: SongGeneralFilter, player: SongPlayerScoreFilter, instrument: Instrument?, visible: Set<Instrument>,
         songs: [Song], showShop: Bool, shopAvailable: Bool, selectedPlayer: Bool, scoreAvailable: Bool,
         invalid: Bool, seasons: [Int], apply: @escaping (SongGeneralFilter, SongPlayerScoreFilter, Instrument?) throws -> Void) {
        self.general = general; self.player = player; self.instrument = instrument; self.visible = visible
        self.songs = songs; self.showShop = showShop; self.shopAvailable = shopAvailable
        self.selectedPlayer = selectedPlayer; self.scoreAvailable = scoreAvailable; self.invalid = invalid
        self.seasons = seasons; self.apply = apply
        super.init(title: "Filter Songs", identifier: "fst.songs.filter")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func viewDidLoad() {
        super.viewDidLoad()
        preferredContentSize = NSSize(width: 560, height: 640)
        open = ["year", "duration", "shop", "double-bass"].filter { key in
            switch key {
            case "year": general.restrictsYear
            case "duration": general.restrictsDuration
            case "shop": general.shop.isActive
            default: general.restrictsDoubleBass
            }
        }.reduce(into: []) { $0.insert($1) }
        if player.isActive { open.insert("score-sections") }
        if instrument != nil {
            for kind in SongBucketKind.allCases where !player.excluded(kind).isEmpty {
                open.insert(kind.rawValue)
            }
        }
        build()
    }

    private func build() {
        var views: [NSView] = []
        views.append(group("General", "fst.songs.filter.general", children: [
            hint("General filters that apply to all songs."),
        ]))
        views.append(disclosure("Year", "year", hint: "Filter songs by their release decade.") { [weak self] in
            guard let self else { return [] }
            let keys = Array(Set(SongGeneralFilter.decades(in: songs)).union(general.excludedDecades)).sorted()
            let choices = keys.map { key in toggle(SongGeneralFilter.decadeLabel(key), "fst.songs.filter.year.\(key)",
                                             value: !general.excludedDecades.contains(key)) { [weak self] included in
                guard let self else { return }
                if included { self.general.excludedDecades.remove(key) } else { self.general.excludedDecades.insert(key) }
                self.commit()
            } }
            return bulk("year") { [weak self] included in
                guard let self else { return }; self.general.excludedDecades = included ? [] : Set(keys); self.commit(); self.build()
            } + choices
        })
        views.append(disclosure("Duration", "duration", hint: "Filter songs by their duration.") { [weak self] in
            guard let self else { return [] }
            let keys = Array(Set(SongGeneralFilter.durationBuckets(in: songs)).union(general.excludedDurations)).sorted()
            let choices = keys.map { key in toggle(SongGeneralFilter.durationLabel(key), "fst.songs.filter.duration.\(key)",
                                             value: !general.excludedDurations.contains(key)) { [weak self] included in
                guard let self else { return }
                if included { self.general.excludedDurations.remove(key) } else { self.general.excludedDurations.insert(key) }
                self.commit()
            } }
            return bulk("duration") { [weak self] included in
                guard let self else { return }; self.general.excludedDurations = included ? [] : Set(keys); self.commit(); self.build()
            } + choices
        })
        if showShop {
            views.append(disclosure("Item Shop", "shop", hint: "Filter songs by whether they are available in the Item Shop.") { [weak self] in
                guard let self else { return [] }
                return [
                    toggle("Available in Item Shop", "fst.songs.filter.shop-available", value: general.shop.available) { [weak self] value in
                        guard let self else { return }
                        self.general.shop = SongShopFilter(available: value, unavailable: self.general.shop.unavailable)
                        self.commit()
                    },
                    toggle("Not Available in Item Shop", "fst.songs.filter.shop-unavailable", value: general.shop.unavailable) { [weak self] value in
                        guard let self else { return }
                        self.general.shop = SongShopFilter(available: self.general.shop.available, unavailable: value)
                        self.commit()
                    },
                ]
            })
            if !shopAvailable && general.shop.needsShopFeed { views.append(hint("Item Shop filters need matching public Songs and Shop data.")) }
        }
        views.append(disclosure("Double Bass", "double-bass", hint: "Filter songs that have or don't have double bass charts for Pro Drums.") { [weak self] in
            guard let self else { return [] }
            return [
                toggle("Double Bass Support", "fst.songs.filter.double-bass.supported", value: general.doubleBassSupported) { [weak self] in
                    self?.general.doubleBassSupported = $0; self?.commit()
                },
                toggle("No Double Bass Support", "fst.songs.filter.double-bass.unsupported", value: general.doubleBassUnsupported) { [weak self] in
                    self?.general.doubleBassUnsupported = $0; self?.commit()
                },
            ]
        })
        if selectedPlayer {
            var score: [NSView] = [hint("Score and full combo checks match any enabled chart; selected checks on one chart apply together.")]
            if !scoreAvailable { score.append(hint("Score filters need published player scores from the current Songs catalogue.")) }
            score += SongScoreFilterKind.allCases.map { kind in
                toggle(kind.label, "fst.songs.filter.score.global.\(kind.rawValue)",
                       value: player.allVisible(kind, visibleInstruments: visible), enabled: scoreAvailable) { [weak self] value in
                    guard let self else { return }
                    self.applyScoreChecks(self.player.settingAll(kind, visibleInstruments: self.visible, enabled: value))
                }
            }
            if invalid {
                score.append(toggle("Over CHOpt Threshold", "fst.songs.filter.score.global.overThreshold",
                                    value: player.allVisibleOverThreshold(visibleInstruments: visible), enabled: scoreAvailable) { [weak self] value in
                    guard let self else { return }
                    self.applyScoreChecks(self.player.settingAllOverThreshold(visibleInstruments: self.visible, enabled: value))
                })
            }
            for chart in Instrument.allCases.filter(visible.contains) {
                var controls = SongScoreFilterKind.allCases.map { kind in
                    toggle(kind.label(for: chart), "fst.songs.filter.score.chart.\(chart.rawValue).\(kind.rawValue)",
                           value: player.contains(kind, for: chart), enabled: scoreAvailable) { [weak self] value in
                        guard let self else { return }
                        self.applyScoreChecks(self.player.setting(kind, for: chart, enabled: value))
                    }
                }
                if invalid {
                    controls.append(toggle("\(chart.label) Over CHOpt Threshold", "fst.songs.filter.score.chart.\(chart.rawValue).overThreshold",
                                           value: player.containsOverThreshold(chart), enabled: scoreAvailable) { [weak self] value in
                        guard let self else { return }
                        self.applyScoreChecks(self.player.settingOverThreshold(chart, enabled: value))
                    })
                }
                score.append(disclosure(chart.label, "score.instrument.\(chart.rawValue)", hint: "") { [controls] in controls })
            }
            views.append(disclosure("Player Score and FC Filters", "score-sections", hint: "") { [score] in score })
            var instruments: [NSView] = [toggle("All Instruments", "fst.songs.filter.instrument.all", value: instrument == nil) { [weak self] _ in
                self?.instrument = nil; self?.commit(); self?.build()
            }]
            instruments += Instrument.allCases.filter(visible.contains).map { chart in
                toggle(chart.label, "fst.songs.filter.instrument.\(chart.rawValue)", value: instrument == chart) { [weak self] _ in
                    self?.instrument = chart; self?.commit(); self?.build()
                }
            }
            views.append(group("Instrument", "fst.songs.filter.instrument", children: instruments))
            if instrument != nil {
                views.append(disclosure("Season", "season", hint: "Filter songs by the season your high score was achieved.") { [weak self] in
                    guard let self else { return [] }
                    return bucket(.season, keys: seasons, label: SongSeasonBucket.label)
                })
                views.append(disclosure("Percentile", "percentile", hint: "Show or hide songs based on their leaderboard ranking bracket.") { [weak self] in
                    self?.bucket(.percentile, keys: SongPercentileBucket.keys, label: SongPercentileBucket.label) ?? []
                })
                views.append(disclosure("Stars", "stars", hint: "Filter songs by the number of stars on your high score.") { [weak self] in
                    self?.bucket(.stars, keys: SongStarsBucket.keys, label: SongStarsBucket.label) ?? []
                })
                views.append(disclosure("Intensity", "intensity", hint: "Filter songs by their intensity.") { [weak self] in
                    self?.bucket(.intensity, keys: SongIntensityBucket.keys, label: SongIntensityBucket.label) ?? []
                })
            }
        }
        views.append(button("Reset Filters", "fst.songs.filter.reset") { [weak self] in
            guard let self else { return }; self.general = SongGeneralFilter(); self.player = SongPlayerScoreFilter()
            self.instrument = nil; self.commit(); self.build()
        })
        replace(views)
    }

    /// Refresh both the aggregate and expanded chart controls from the same selection.
    /// - Parameter updated: The score checks after the global or per-chart action.
    private func applyScoreChecks(_ updated: SongPlayerScoreFilter) {
        player = updated
        commit()
        build()
    }

    private func bucket(_ kind: SongBucketKind, keys: [Int], label: (Int) -> String) -> [NSView] {
        let choices = keys.map { key in
            toggle(label(key), "fst.songs.filter.\(kind.rawValue).\(key)", value: player.includes(kind, key), enabled: scoreAvailable) { [weak self] included in
                guard let self else { return }; self.player = self.player.setting(kind, key, included: included); self.commit()
            }
        }
        return bulk(kind.rawValue, enabled: scoreAvailable) { [weak self] included in
            guard let self else { return }; self.player = self.player.settingExcluded(kind, included ? [] : Set(keys)); self.commit(); self.build()
        } + choices
    }

    private func bulk(_ key: String, enabled: Bool = true, action: @escaping (Bool) -> Void) -> [NSView] {
        [true, false].map { include in
            let title = include ? "Select All" : "Clear All"
            let id = "fst.songs.filter.\(key).\(include ? "all" : "none")"
            let control = button(title, id) { action(include) }
            control.setAccessibilityLabel("\(title), \(key.capitalized)")
            control.isEnabled = enabled
            return control
        }
    }

    private func hint(_ message: String) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: message)
        field.font = .preferredFont(forTextStyle: .footnote)
        field.textColor = .secondaryLabelColor
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.required, for: .vertical)
        return field
    }

    private func disclosure(_ title: String, _ key: String, hint: String, children: @escaping () -> [NSView]) -> NSView {
        let body = AKAccordionView(expanded: open.contains(key), makeRows: children)
        body.onInteractionChanged = { [weak self] in self?.configureKeyLoop() }
        let button = AKSongsChoiceButton(title: "") {}
        button.setButtonType(.onOff)
        button.bezelStyle = .disclosure
        button.imagePosition = .imageOnly
        button.widthAnchor.constraint(equalToConstant: 28).isActive = true
        button.setAccessibilityIdentifier("fst.songs.filter.\(key)")
        button.setAccessibilityLabel(title)
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
        button.onAction = { [weak self, weak button, weak body] in
            guard let self, let button, let body else { return }
            let expanded = !open.contains(key)
            if expanded { open.insert(key) } else { open.remove(key) }
            button.state = expanded ? .on : .off
            button.setAccessibilityValue(FestivalAccordionAccessibility.value(isExpanded: expanded))
            body.follow(expanded)
        }
        button.state = open.contains(key) ? .on : .off
        button.setAccessibilityValue(FestivalAccordionAccessibility.value(isExpanded: open.contains(key)))
        button.setAccessibilityHelp(hint.isEmpty ? nil : hint)
        var contents: [NSView] = []
        if !hint.isEmpty {
            let explanation = self.hint(hint)
            explanation.setAccessibilityIdentifier("fst.songs.filter.\(key).hint")
            contents.append(explanation)
        }
        contents.append(body)
        return group(title, "fst.songs.filter.\(key).group", disclosure: button, children: contents)
    }

    private func commit() {
        do { try apply(general, player, instrument); setError(nil) }
        catch { setError(error.localizedDescription) }
    }
}
#endif
