#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

/// Shared live instrument-filter lesson for Songs and Suggestions first-run demos.
@MainActor
final class UKFirstRunInstrumentFilterDemo:
    UIView, UKFirstRunDemoHosting, UIGestureRecognizerDelegate {
    enum Lesson {
        case songs
        case suggestions
    }

    enum Heading {
        case perInstrument
        case fixed(String)

        func text(for instrument: Instrument?) -> String {
            switch self {
            case .perInstrument: "Filters"
            case let .fixed(text): text
            }
        }
    }

    private struct Toggle {
        let key: String
        let title: String
        let hint: String
        let defaultValue: Bool
    }

    private static let songToggles = [
        Toggle(
            key: "season", title: "Season",
            hint: "Filter by the season in which the score was achieved.",
            defaultValue: false
        ),
        Toggle(
            key: "percentile", title: "Percentile",
            hint: "Show or hide songs based on their leaderboard ranking bracket.",
            defaultValue: false
        ),
        Toggle(
            key: "stars", title: "Stars",
            hint: "Filter songs by the number of stars on your high score.",
            defaultValue: true
        ),
        Toggle(
            key: "intensity", title: "Song Intensity",
            hint: "Filter by the song's difficulty rating for the selected instrument.",
            defaultValue: false
        ),
    ]

    private let lesson: Lesson
    private let toggles: [Toggle]
    private let instruments: [Instrument]
    private let selector: UKInstrumentSelectorView
    private let formSection: UKFirstRunFormSectionView
    private let contentGroup = UIView()
    private var rows: [String: UKToggleRow] = [:]
    private var values: [Instrument: [String: Bool]] = [:]
    private var selected: Instrument?
    private var stage = FirstRunStage(size: .zero, isSplit: false, reduceMotion: false)
    private var fit = FirstRunFilterDemoFit.Result(showsHeading: false, rowCount: 0)
    private var rotation: FirstRunInstrumentRotation
    private var rotationTask: Task<Void, Never>?
    private var rotationRunStarted: ContinuousClock.Instant?
    private var isActive = false
    private var playbackPaused = false
    private var accessibilityObserver: UKAccessibilityObserver?
    nonisolated(unsafe) private var sceneObservers: [NSObjectProtocol] = []

    /// Creates the shared Songs/Suggestions lesson.
    convenience init(
        instruments: [Instrument] = Instrument.allCases.filter(UKSettings.visibleInstruments().contains)
    ) {
        self.init(lesson: .songs, instruments: instruments)
    }

    /// Creates a lesson with the shared selector and row family.
    ///
    /// - Parameters:
    ///   - lesson: The Songs or Suggestions copy and local value defaults.
    ///   - instruments: Ordered, Settings-visible charts used by the lesson.
    init(
        lesson: Lesson,
        instruments: [Instrument] = Instrument.allCases.filter(UKSettings.visibleInstruments().contains)
    ) {
        self.lesson = lesson
        toggles = switch lesson {
        case .songs: Self.songToggles
        case .suggestions: SuggestionCategoryType.allCases.map {
            Toggle(
                key: $0.rawValue, title: $0.label, hint: $0.filterDescription,
                defaultValue: true
            )
        }
        }
        self.instruments = instruments
        selected = instruments.first
        rotation = FirstRunInstrumentRotation(visibleInstruments: instruments)
        let identifierPrefix = Self.identifierPrefix(for: lesson)
        selector = UKInstrumentSelectorView(
            instruments: instruments, selected: instruments.first,
            required: false, compact: nil, deferSelection: false, look: .graph,
            keyboardIcon: false, selectionAnimationSeconds: 0.15, selectionUsesCSSEase: true,
            identifier: "\(identifierPrefix).instrument"
        )
        let sectionTitle = switch lesson {
        case .songs: "Filters"
        case .suggestions: FirstRunCatalog.suggestionsInstrumentTypesHeading
        }
        let sectionFooter = switch lesson {
        case .songs: "Filtering to a single instrument enables more filters."
        case .suggestions: "Fine-tune one chart at a time."
        }
        formSection = UKFirstRunFormSectionView(
            title: sectionTitle,
            footer: sectionFooter,
            headerIdentifier: "\(identifierPrefix).heading",
            cardIdentifier: "\(identifierPrefix).card",
            footerIdentifier: "\(identifierPrefix).footer"
        )
        super.init(frame: .zero)
        accessibilityIdentifier = identifierPrefix
        selector.accessibilityIdentifier = "\(identifierPrefix).instrument"
        selector.translatesAutoresizingMaskIntoConstraints = true
        contentGroup.translatesAutoresizingMaskIntoConstraints = true
        formSection.translatesAutoresizingMaskIntoConstraints = true
        addSubview(selector)
        addSubview(formSection)
        formSection.card.contentView.addSubview(contentGroup)
        for definition in toggles {
            let row = UKToggleRow(
                title: definition.title, hint: definition.hint,
                identifier: "\(identifierPrefix).toggle.\(definition.key)",
                accessibilityHint: definition.hint, visual: nil,
                accessibilityLabel: definition.title, metrics: .lesson
            )
            row.toggle.addAction(UIAction { [weak self, weak row] _ in
                guard let self, let row, let selected = self.selected else { return }
                self.stopRotationAfterUserInteraction()
                var chart = self.values[selected] ?? self.defaults
                chart[definition.key] = row.toggle.isOn
                self.values[selected] = chart
            }, for: .valueChanged)
            row.toggle.accessibilityHint = definition.hint
            row.toggle.onTintColor = UKAccessibility.formControlTint(traitCollection)
            rows[definition.key] = row
            contentGroup.addSubview(row)
            row.translatesAutoresizingMaskIntoConstraints = true
        }
        selector.onSelect = { [weak self] instrument in
            guard let self else { return }
            self.stopRotationAfterUserInteraction()
            self.select(instrument)
        }
        let selectorTap = UITapGestureRecognizer(
            target: self, action: #selector(selectorWasTapped)
        )
        selectorTap.cancelsTouchesInView = false
        selectorTap.delegate = self
        selector.addGestureRecognizer(selectorTap)
        accessibilityObserver = UKAccessibilityObserver { [weak self] in
            self?.refreshRotation()
        }
        let center = NotificationCenter.default
        sceneObservers = [UIScene.didActivateNotification, UIScene.willDeactivateNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                guard let scene = notification.object as? UIScene else { return }
                MainActor.assumeIsolated {
                    guard self?.window?.windowScene === scene else { return }
                    self?.refreshRotation(
                        sceneActive: name == UIScene.didActivateNotification
                    )
                }
            }
        }
        applySelection(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        rotationTask?.cancel()
        sceneObservers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    static func firstRunDemoMetrics(for traits: UITraitCollection) -> FirstRunDemoMetrics {
        FirstRunDemoMetrics(
            minimumHeight: traits.preferredContentSizeCategory.isAccessibilityCategory ? 64 : 160,
            minimumWidth: 176,
            preferredHeight: 300, fit: .reflow, interactive: true
        )
    }

    var firstRunDemoMetrics: FirstRunDemoMetrics {
        type(of: self).firstRunDemoMetrics(for: traitCollection)
    }

    func firstRunDemoAvailableSizeDidChange(_ stage: FirstRunStage) {
        self.stage = stage
        solveFit()
        setNeedsLayout()
    }

    var firstRunDemoEntranceItems: [(view: UIView, delay: TimeInterval)] {
        [(selector, 0), (formSection, FirstRunMotion.demoGroupDelaySeconds)]
    }

    func firstRunDemoSetActive(_ active: Bool, animated: Bool) {
        isActive = active
        refreshRotation()
        if !active {
            for view in [selector, formSection] {
                view.layer.removeAllAnimations()
                view.alpha = 1
                view.transform = .identity
            }
        }
    }

    func firstRunDemoPausePlayback(_ paused: Bool) {
        playbackPaused = paused
        refreshRotation()
    }

    func firstRunDemoClaimsHorizontalPan(at point: CGPoint) -> Bool {
        rows.values.contains {
            guard !$0.isHidden else { return false }
            let frame = $0.toggle.convert($0.toggle.bounds, to: self)
            return frame.contains(point)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        solveFit()
        layoutFit()
    }

    private func select(_ instrument: Instrument?) {
        selected = instrument
        selector.selected = instrument
        let hadContent = !contentGroup.isHidden
        applySelection(animated: true)
        solveFit()
        setNeedsLayout()
        if instrument != nil, !hadContent,
           FirstRunMotion.entranceAnimates(
               reduceMotion: UKAccessibility.reduceMotion,
               stillBackground: DebugAnimationOverride.stillBackground
           ) {
            contentGroup.alpha = 0
            contentGroup.transform = CGAffineTransform(translationX: 0, y: 12)
            let animator = UIViewPropertyAnimator(
                duration: FirstRunMotion.entranceSeconds,
                controlPoint1: CGPoint(x: 0, y: 0),
                controlPoint2: CGPoint(x: 0.58, y: 1)
            ) {
                self.contentGroup.alpha = 1
                self.contentGroup.transform = .identity
            }
            animator.startAnimation(afterDelay: FirstRunMotion.demoGroupDelaySeconds)
        }
        if UIAccessibility.isVoiceOverRunning, let instrument {
            UIAccessibility.post(
                notification: .announcement,
                argument: announcement(for: instrument)
            )
        }
    }

    private func applySelection(animated: Bool) {
        formSection.setTitle(heading.text(for: selected))
        let chartValues = selected.flatMap { values[$0] } ?? defaults
        for definition in toggles {
            rows[definition.key]?.toggle.setOn(
                chartValues[definition.key] ?? false,
                animated: animated && !UKAccessibility.reduceMotion
                    && !DebugAnimationOverride.stillBackground
            )
        }
        contentGroup.isHidden = selected == nil
    }

    private func solveFit() {
        let width = max(
            0, stage.size.width - 2 * UKGroupSectionView.formInset
        )
        guard width > 0 else { return }
        let heights = toggles.map {
            ceil(max(44, rows[$0.key]?.systemLayoutSizeFitting(
                CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            ).height ?? 44))
        }
        var compact = stage.size.height < 220
        var chromeHeight = formSection.fittingHeight(
            width: stage.size.width,
            contentHeight: 0,
            showHeader: true,
            showFooter: !compact,
            compact: compact
        )
        var fitted = selected == nil ? 0 : FirstRunDemoRowsFit.count(
            availableHeight: Double(
                max(0, stage.size.height - 64 - 8 - chromeHeight)
            ),
            rowHeights: heights.map(Double.init),
            spacing: 0
        )
        if selected != nil, !compact, fitted == 0 {
            compact = true
            chromeHeight = formSection.fittingHeight(
                width: stage.size.width,
                contentHeight: 0,
                showHeader: true,
                showFooter: false,
                compact: true
            )
            fitted = FirstRunDemoRowsFit.count(
                availableHeight: Double(
                    max(0, stage.size.height - 64 - 8 - chromeHeight)
                ),
                rowHeights: heights.map(Double.init),
                spacing: 0
            )
        }
        formSection.setCompactSpacing(compact)
        formSection.setFooterVisible(!compact)
        let rowCount = selected == nil ? 0 : max(1, fitted)
        fit = FirstRunFilterDemoFit.Result(
            showsHeading: selected != nil,
            rowCount: min(toggles.count, rowCount)
        )
    }

    private func layoutFit() {
        let width = bounds.width
        let contentWidth = max(0, width - 2 * UKGroupSectionView.formInset)
        let focusedRow = rows.first { $0.value.toggle.isFocused }
        let selectorHeight: CGFloat = 64
        var rowsHeight: CGFloat = 0
        let rowHeights = toggles.map {
            ceil(max(44, rows[$0.key]?.systemLayoutSizeFitting(
                CGSize(width: contentWidth, height: UIView.layoutFittingCompressedSize.height),
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            ).height ?? 44))
        }
        for (index, definition) in toggles.enumerated() {
            let visible = index < fit.rowCount
            rows[definition.key]?.isHidden = !visible
            if visible { rowsHeight += rowHeights[index] }
        }
        if let focusedRow, toggles.firstIndex(where: { $0.key == focusedRow.key }) ?? 0 >= fit.rowCount,
           let fallback = selector.focusFallbackElement {
            UIAccessibility.post(notification: .layoutChanged, argument: fallback)
        }
        let compact = formSection.footerLabel.isHidden
        let sectionHeight = formSection.fittingHeight(
            width: width,
            contentHeight: rowsHeight,
            showHeader: fit.showsHeading,
            showFooter: fit.showsHeading && !compact,
            compact: compact
        )
        let totalHeight = selectorHeight + (selected == nil ? 0 : 8 + sectionHeight)
        let top = max(0, (bounds.height - totalHeight) / 2)
        selector.frame = CGRect(x: 0, y: top, width: width, height: selectorHeight)
        selector.setNeedsLayout()
        selector.layoutIfNeeded()
        formSection.isHidden = selected == nil
        formSection.frame = CGRect(
            x: 0, y: top + selectorHeight + (selected == nil ? 0 : 8),
            width: width, height: sectionHeight
        )
        formSection.setNeedsLayout()
        formSection.layoutIfNeeded()
        contentGroup.frame = CGRect(x: 0, y: 0, width: contentWidth, height: rowsHeight)
        var y: CGFloat = 0
        for (index, definition) in toggles.enumerated() where index < fit.rowCount {
            let height = rowHeights[index]
            rows[definition.key]?.frame = CGRect(
                x: 0, y: y, width: contentWidth, height: height
            )
            y += height
        }
        contentGroup.isHidden = selected == nil
        let visibleRows = toggles.prefix(fit.rowCount).compactMap { rows[$0.key] }
        var sectionElements: [Any] = visibleRows
        if fit.showsHeading {
            sectionElements.insert(formSection.headerLabel, at: 0)
            if !compact {
                sectionElements.append(formSection.footerLabel)
            }
        }
        formSection.accessibilityElements = sectionElements
        accessibilityElements = [selector] + sectionElements
    }

    /// Measures the complete instrument-filter form for accessibility-size scrolling.
    ///
    /// At standard text sizes, returns `nil` so the demo drops rows cleanly to fit the
    /// stage height instead of inflating a clipped scrolling viewport.
    ///
    /// - Parameter width: Offered demo width.
    /// - Returns: The full section height at accessibility text sizes, or `nil`.
    func firstRunDemoBodyHeight(width: CGFloat) -> CGFloat? {
        guard width > 0, selected != nil,
              traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        else { return nil }
        let contentWidth = max(0, width - 2 * UKGroupSectionView.formInset)
        let rowsHeight = toggles.reduce(CGFloat.zero) {
            let height = rows[$1.key]?.systemLayoutSizeFitting(
                CGSize(
                    width: contentWidth,
                    height: UIView.layoutFittingCompressedSize.height
                ),
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            ).height ?? 44
            return $0 + ceil(max(44, height))
        }
        return ceil(64 + 8 + formSection.fittingHeight(
            width: width,
            contentHeight: rowsHeight,
            showHeader: true,
            showFooter: true,
            compact: false
        ))
    }

    private var heading: Heading {
        switch lesson {
        case .songs: .perInstrument
        case .suggestions: .fixed(FirstRunCatalog.suggestionsInstrumentTypesHeading)
        }
    }

    private var defaults: [String: Bool] {
        Dictionary(uniqueKeysWithValues: toggles.map { ($0.key, $0.defaultValue) })
    }

    private func announcement(for instrument: Instrument) -> String {
        switch lesson {
        case .songs: heading.text(for: instrument)
        case .suggestions: instrument.label
        }
    }

    private static func identifierPrefix(for lesson: Lesson) -> String {
        switch lesson {
        case .songs: "fst.first-run.demo.songs-filter"
        case .suggestions: "fst.first-run.demo.suggestions-instrument-filter"
        }
    }

    // MARK: - Rotation

    private func refreshRotation(sceneActive: Bool? = nil) {
        let foreground = sceneActive ?? sceneIsForegroundActive
        let canRotate = rotation.canRotate(
            isActive: isActive,
            isPaused: playbackPaused,
            reduceMotion: stage.reduceMotion || UKAccessibility.reduceMotion,
            voiceOver: UIAccessibility.isVoiceOverRunning,
            switchControl: UIAccessibility.isSwitchControlRunning,
            stillBackground: DebugAnimationOverride.stillBackground,
            opaqueCard: UKAccessibility.cardIsOpaque,
            sceneActive: foreground
        )
        if canRotate {
            startRotationIfNeeded()
        } else {
            pauseRotation()
        }
    }

    private func startRotationIfNeeded() {
        guard rotationTask == nil else { return }
        let started = ContinuousClock.now
        rotationRunStarted = started
        let remaining = rotation.deadline.remaining
        rotationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var target = started.advanced(by: remaining)
            while !Task.isCancelled {
                do {
                    try await Task.sleep(
                        until: target, tolerance: .milliseconds(8), clock: .continuous
                    )
                } catch {
                    return
                }
                guard !Task.isCancelled,
                      self.rotation.canRotate(
                          isActive: self.isActive,
                          isPaused: self.playbackPaused,
                          reduceMotion: self.stage.reduceMotion
                              || UKAccessibility.reduceMotion,
                          voiceOver: UIAccessibility.isVoiceOverRunning,
                          switchControl: UIAccessibility.isSwitchControlRunning,
                          stillBackground: DebugAnimationOverride.stillBackground,
                          opaqueCard: UKAccessibility.cardIsOpaque,
                          sceneActive: self.sceneIsForegroundActive
                      ) else { return }
                self.rotationRunStarted = target
                target = target.advanced(by: FirstRunDemoTiming.swapInterval)
                if self.rotation.advance() {
                    self.select(self.rotation.currentInstrument)
                }
            }
        }
    }

    private func pauseRotation() {
        if let started = rotationRunStarted {
            rotation.pause(after: ContinuousClock.now - started)
        }
        rotationTask?.cancel()
        rotationTask = nil
        rotationRunStarted = nil
    }

    private func stopRotationAfterUserInteraction() {
        rotation.markUserInteracted()
        pauseRotation()
    }

    @objc private func selectorWasTapped() {
        stopRotationAfterUserInteraction()
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }

    private var sceneIsForegroundActive: Bool {
        window?.windowScene?.activationState == .foregroundActive
            || (window != nil && window?.windowScene == nil)
    }

    #if DEBUG
    var debugCurrentInstrument: Instrument? { rotation.currentInstrument }
    var debugRotationStoppedByUser: Bool { rotation.userInteracted }
    #endif
}
#endif
