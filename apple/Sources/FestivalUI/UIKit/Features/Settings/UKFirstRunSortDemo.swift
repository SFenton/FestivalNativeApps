#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

/// One measured rung of an interactive first-run sort form.
@MainActor
private final class UKFirstRunSortComposition: UIView {
    let entranceBlock: UIView
    let directionBlock: UIView?
    private let modeSection: UKFirstRunFormSectionView
    private let directionSection: UKFirstRunFormSectionView?
    private let directionControl: UKSortDirectionControl?
    private let modeView = UIView()
    private let compactSpacing: Bool
    private let showFooter: Bool
    private var rows: [UKRadioRow] = []
    private let sectionGap: CGFloat = 10

    var modeRows: [UKRadioRow] { rows }
    /// Explicit VoiceOver elements for the separate direction section.
    var directionAccessibilityElements: [Any] {
        directionControl?.firstRunAccessibilityElements ?? []
    }

    init(
        configuration: FirstRunSortDemoConfiguration,
        rung: FirstRunSortDemoRung,
        selectedModeID: String,
        ascending: Bool,
        compactSpacing: Bool,
        onMode: @escaping (String) -> Void,
        onDirection: @escaping (Bool) -> Void
    ) {
        self.compactSpacing = compactSpacing
        showFooter = rung.showsHint && !compactSpacing
        modeSection = UKFirstRunFormSectionView(
            title: configuration.modeHeading,
            footer: configuration.modeHint,
            headerIdentifier: "\(configuration.idPrefix).mode.heading",
            cardIdentifier: "\(configuration.idPrefix).mode.card",
            footerIdentifier: "\(configuration.idPrefix).mode.hint"
        )
        directionControl = rung.showsDirection ? UKSortDirectionControl(
            ascending: ascending,
            identifier: "\(configuration.idPrefix).direction",
            heading: nil,
            ascendingDetail: configuration.ascendingDetail,
            descendingDetail: configuration.descendingDetail,
            stacksWhenNarrow: true,
            commitSlop: CGFloat(FirstRunDemoPress.commitSlop)
        ) : nil
        directionSection = rung.showsDirection ? UKFirstRunFormSectionView(
            title: configuration.directionHeading,
            headerIdentifier: "\(configuration.idPrefix).direction.heading",
            cardIdentifier: "\(configuration.idPrefix).direction.card"
        ) : nil
        entranceBlock = modeSection
        directionBlock = directionSection
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        modeSection.accessibilityIdentifier = "\(configuration.idPrefix).mode"
        modeSection.setFooterVisible(showFooter)
        modeSection.setCompactSpacing(compactSpacing)
        modeView.translatesAutoresizingMaskIntoConstraints = true
        modeSection.card.contentView.addSubview(modeView)
        for mode in configuration.visibleModes(
            selectedID: selectedModeID, count: rung.modeCount
        ) {
            let row = UKRadioRow(
                title: mode.label,
                subtitle: nil,
                identifier: "\(configuration.idPrefix).mode.\(mode.id)",
                density: .compact,
                horizontalInset: 12,
                reservesCheckWidth: true,
                commitSlop: CGFloat(FirstRunDemoPress.commitSlop)
            )
            row.isSelected = mode.id == selectedModeID
            row.addAction(UIAction { _ in onMode(mode.id) }, for: .touchUpInside)
            row.translatesAutoresizingMaskIntoConstraints = true
            modeView.addSubview(row)
            rows.append(row)
        }
        addSubview(modeSection)
        if let directionSection, let directionControl {
            directionSection.accessibilityIdentifier =
                "\(configuration.idPrefix).direction.section"
            directionSection.setCompactSpacing(compactSpacing)
            directionControl.onChange = onDirection
            directionControl.translatesAutoresizingMaskIntoConstraints = true
            directionSection.card.contentView.addSubview(directionControl)
            addSubview(directionSection)
        }
        isAccessibilityElement = false
        refreshAccessibilityElements()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Measures this composition at one candidate width and the live text traits.
    ///
    /// - Parameters:
    ///   - width: Offered composition width.
    ///   - traits: Current trait collection.
    /// - Returns: The ceil-rounded fitting height.
    func measuredHeight(width: CGFloat, traits: UITraitCollection) -> CGFloat {
        traitOverrides.preferredContentSizeCategory =
            traits.preferredContentSizeCategory
        updateTraitsIfNeeded()
        return ceil(
            measuredModeHeight(width: width)
                + (measuredDirectionHeight(width: width).map { $0 + sectionGap } ?? 0)
        )
    }

    /// Positions the mode and direction cards at their measured heights.
    override func layoutSubviews() {
        super.layoutSubviews()
        let width = max(0, bounds.width)
        let modeHeight = measuredModeHeight(width: width)
        modeSection.frame = CGRect(x: 0, y: 0, width: width, height: modeHeight)
        modeSection.layoutIfNeeded()
        modeView.frame = modeSection.card.contentView.bounds
        var rowY: CGFloat = 0
        for row in rows {
            let height = measuredRowHeight(
                row, width: modeSection.card.contentView.bounds.width
            )
            row.frame = CGRect(
                x: 0, y: rowY,
                width: modeSection.card.contentView.bounds.width,
                height: height
            )
            row.layoutIfNeeded()
            rowY += height
        }
        if let directionSection, let directionControl,
           let directionHeight = measuredDirectionHeight(width: width) {
            directionSection.frame = CGRect(
                x: 0, y: modeHeight + sectionGap,
                width: width, height: directionHeight
            )
            directionSection.layoutIfNeeded()
            directionControl.frame = directionSection.card.contentView.bounds
            directionControl.layoutIfNeeded()
        }
        refreshAccessibilityElements()
    }

    /// Measures one mode row at the card content width.
    ///
    /// - Parameters:
    ///   - row: Radio row to measure.
    ///   - width: Offered row width.
    /// - Returns: The ceil-rounded fitting height.
    private func measuredRowHeight(_ row: UKRadioRow, width: CGFloat) -> CGFloat {
        ceil(row.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height)
    }

    /// Measures the external Mode section and its visible rows.
    ///
    /// - Parameter width: Offered section width.
    /// - Returns: The complete Mode section height.
    private func measuredModeHeight(width: CGFloat) -> CGFloat {
        let contentWidth = max(0, width - 2 * UKGroupSectionView.formInset)
        let contentHeight = rows.reduce(CGFloat.zero) {
            $0 + measuredRowHeight($1, width: contentWidth)
        }
        return modeSection.fittingHeight(
            width: width,
            contentHeight: contentHeight,
            showHeader: true,
            showFooter: showFooter,
            compact: compactSpacing
        )
    }

    /// Measures the separate Sort Direction card when present.
    ///
    /// - Parameter width: Offered section width.
    /// - Returns: The complete direction section height, or `nil` when omitted.
    private func measuredDirectionHeight(width: CGFloat) -> CGFloat? {
        guard let directionSection, let directionControl else { return nil }
        let contentWidth = max(0, width - 2 * UKGroupSectionView.formInset)
        directionControl.frame = CGRect(
            x: 0, y: 0, width: contentWidth, height: 1_000
        )
        directionControl.layoutIfNeeded()
        let contentHeight = ceil(directionControl.systemLayoutSizeFitting(
            CGSize(
                width: contentWidth,
                height: UIView.layoutFittingCompressedSize.height
            ),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height)
        return directionSection.fittingHeight(
            width: width,
            contentHeight: contentHeight,
            showHeader: true,
            showFooter: false,
            compact: compactSpacing
        )
    }

    /// Publishes the visual order of section chrome and controls.
    private func refreshAccessibilityElements() {
        modeSection.accessibilityElements = [modeSection.headerLabel]
            + rows
            + (showFooter ? [modeSection.footerLabel] : [])
        var elements: [Any] = modeSection.accessibilityElements ?? []
        if let directionSection {
            directionSection.accessibilityElements = [directionSection.headerLabel]
                + directionAccessibilityElements
            elements += directionSection.accessibilityElements ?? []
        }
        accessibilityElements = elements
    }
}

/// Interactive, local-only Sort lesson shared by Songs and Player History.
@MainActor
final class UKFirstRunSortDemo: UIView, UKFirstRunDemoHosting {
    private let session: FestivalSession?
    private let sessionObservation = UKObservationBag()
    private var configuration: FirstRunSortDemoConfiguration
    private var selectedModeID: String
    private var ascending: Bool
    private var composition: UKFirstRunSortComposition?
    private var stage = FirstRunStage(size: .zero, isSplit: false, reduceMotion: false)
    private var active = false
    private(set) var currentRung = "R1"

    /// Creates the Songs configuration and observes only local session state.
    ///
    /// - Parameter session: Session that may expose the selected player's mode gate.
    init(session: FestivalSession) {
        self.session = session
        configuration = Self.songsConfiguration(session: session)
        selectedModeID = configuration.initialModeID
        ascending = configuration.initialAscending
        super.init(frame: .zero)
        configure()
        sessionObservation.observe { [weak self, session] in
            _ = session.selectedPlayer
            _ = session.playerLoadState
            self?.refreshSongsConfiguration()
        }
    }

    /// Creates a measured generic configuration such as Player History.
    ///
    /// - Parameter configuration: Render-independent mode and fit inputs.
    init(configuration: FirstRunSortDemoConfiguration) {
        session = nil
        self.configuration = configuration
        selectedModeID = configuration.initialModeID
        ascending = configuration.initialAscending
        super.init(frame: .zero)
        configure()
    }

    private func configure() {
        isAccessibilityElement = false
        accessibilityIdentifier = "\(configuration.idPrefix).root"
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
            (self: UKFirstRunSortDemo, _) in
            self.rebuildComposition()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    static func firstRunDemoMetrics(for traits: UITraitCollection) -> FirstRunDemoMetrics {
        FirstRunDemoMetrics(
            minimumHeight: traits.preferredContentSizeCategory.isAccessibilityCategory ? 64 : 176,
            minimumWidth: 220,
            preferredHeight: 330,
            fit: .reflow,
            interactive: true
        )
    }

    var firstRunDemoMetrics: FirstRunDemoMetrics {
        if session != nil {
            return type(of: self).firstRunDemoMetrics(for: traitCollection)
        }
        return Self.measuredMetrics(
            configuration: configuration,
            traits: traitCollection
        )
    }

    func firstRunDemoAvailableSizeDidChange(_ stage: FirstRunStage) {
        self.stage = stage
        rebuildComposition()
    }

    var firstRunDemoEntranceItems: [(view: UIView, delay: TimeInterval)] {
        guard let composition else { return [] }
        var items: [(view: UIView, delay: TimeInterval)] = [
            (composition.entranceBlock, 0)
        ]
        if let direction = composition.directionBlock {
            items.append((direction, FirstRunMotion.secondGroupSeconds))
        }
        return items
    }

    func firstRunDemoSetActive(_ active: Bool, animated: Bool) {
        self.active = active
        if !active {
            settle()
            if selectedModeID != configuration.initialModeID
                || ascending != configuration.initialAscending {
                selectedModeID = configuration.initialModeID
                ascending = configuration.initialAscending
                rebuildComposition()
            }
        }
    }

    /// Measures one live fit rung for hosted assertions.
    ///
    /// - Parameters:
    ///   - rung: Candidate row and direction composition.
    ///   - width: Offered composition width.
    ///   - traits: Live text traits.
    ///   - compactSpacing: Whether short-stage header spacing is used.
    /// - Returns: The fitted composition height.
    static func measuredRungHeight(
        _ rung: FirstRunSortDemoRung,
        width: CGFloat,
        traits: UITraitCollection,
        compactSpacing: Bool = false
    ) -> CGFloat {
        measuredHeight(
            configuration: .playerHistory,
            traits: traits,
            rung: rung,
            width: width,
            compactSpacing: compactSpacing
        )
    }

    private static func songsConfiguration(
        session: FestivalSession
    ) -> FirstRunSortDemoConfiguration {
        let available = session.selectedPlayer != nil
            && session.playerLoadState == .available
        var modes: [SongSortMode] = [.title, .artist, .year]
        if available, !modes.contains(.hasFC) { modes.append(.hasFC) }
        return FirstRunSortDemoConfiguration(
            idPrefix: "fst.first-run.demo.songs-sort",
            modes: modes.map {
                FirstRunSortDemoMode(id: $0.rawValue, label: $0.label)
            },
            initialModeID: SongSortMode.title.rawValue,
            initialAscending: false,
            modeHeading: "Mode",
            modeHint: "Choose which property to sort the song list by.",
            directionHeading: "Sort Direction",
            ascendingDetail: "Ascending (A–Z, low–high)",
            descendingDetail: "Descending (Z–A, high–low)"
        )
    }

    private func refreshSongsConfiguration() {
        guard let session else { return }
        let next = Self.songsConfiguration(session: session)
        guard next != configuration else { return }
        configuration = next
        if !next.modes.contains(where: { $0.id == selectedModeID }) {
            selectedModeID = next.initialModeID
        }
        rebuildComposition()
    }

    private func rebuildComposition() {
        guard stage.size.width > 0, stage.size.height > 0 else { return }
        settle()
        let focused = (UIAccessibility.focusedElement(using: .notificationVoiceOver) as? UIView)?
            .accessibilityIdentifier
        let cardWidth = min(512, max(0, stage.size.width))
        var chosen: (rung: FirstRunSortDemoRung, compactSpacing: Bool)?
        for rung in configuration.rungs {
            // Compact spacing never shows the hint, so a hint rung has no compact form.
            for compact in rung.showsHint ? [false] : [false, true] {
                let candidate = makeComposition(
                    rung: rung, compactSpacing: compact
                )
                let height = candidate.measuredHeight(
                    width: cardWidth, traits: traitCollection
                )
                if height <= stage.size.height {
                    chosen = (rung, compact)
                    break
                }
            }
            if chosen != nil { break }
        }
        let fallback = (
            rung: configuration.rungs.last,
            compactSpacing: stage.size.height < 220
        )
        guard let chosen = chosen ?? fallback.rung.map({
            (rung: $0, compactSpacing: fallback.compactSpacing)
        }) else { return }
        let next = makeComposition(
            rung: chosen.rung, compactSpacing: chosen.compactSpacing
        )
        let height = min(
            stage.size.height,
            next.measuredHeight(width: cardWidth, traits: traitCollection)
        )
        composition?.removeFromSuperview()
        composition = next
        addSubview(next)
        next.translatesAutoresizingMaskIntoConstraints = true
        next.frame = CGRect(
            x: (bounds.width - cardWidth) / 2,
            y: max(0, (stage.size.height - height) / 2),
            width: cardWidth,
            height: height
        )
        next.layoutIfNeeded()
        currentRung = chosen.rung.id
        accessibilityValue = chosen.rung.id
        accessibilityElements = next.accessibilityElements
        restoreFocus(focused)
    }

    private func restoreFocus(_ identifier: String?) {
        guard active, let identifier else { return }
        let visibleRows = composition?.modeRows ?? []
        let directionItems = composition?.directionAccessibilityElements ?? []
        let visible = visibleRows.contains {
            $0.accessibilityIdentifier == identifier
        } || directionItems.contains {
            ($0 as? UIView)?.accessibilityIdentifier == identifier
        }
        guard !visible, let selected = visibleRows.first(where: {
            $0.accessibilityIdentifier == "\(configuration.idPrefix).mode.\(selectedModeID)"
        }) else { return }
        UIAccessibility.post(notification: .layoutChanged, argument: selected)
    }

    private func makeComposition(
        rung: FirstRunSortDemoRung,
        compactSpacing: Bool = false
    ) -> UKFirstRunSortComposition {
        UKFirstRunSortComposition(
            configuration: configuration,
            rung: rung,
            selectedModeID: selectedModeID,
            ascending: ascending,
            compactSpacing: compactSpacing,
            onMode: { [weak self] id in
                guard let self, selectedModeID != id else { return }
                self.selectedModeID = id
                self.composition?.modeRows.forEach {
                    $0.isSelected =
                        $0.accessibilityIdentifier?.hasSuffix(".\(id)") == true
                }
            },
            onDirection: { [weak self] value in
                self?.ascending = value
            }
        )
    }

    private func settle() {
        for entrance in firstRunDemoEntranceItems {
            entrance.view.layer.removeAllAnimations()
            entrance.view.alpha = 1
            entrance.view.transform = .identity
        }
    }

    private static func measuredMetrics(
        configuration: FirstRunSortDemoConfiguration,
        traits: UITraitCollection
    ) -> FirstRunDemoMetrics {
        let rungs = configuration.rungs
        guard let preferredRung = rungs.first,
              let minimumRung = rungs.dropLast().last else {
            return FirstRunDemoMetrics(interactive: true)
        }
        let preferred = measuredHeight(
            configuration: configuration,
            traits: traits,
            rung: preferredRung,
            width: 472
        )
        let minimum = measuredHeight(
            configuration: configuration,
            traits: traits,
            rung: minimumRung,
            width: 313
        )
        return FirstRunDemoMetrics(
            minimumHeight: max(180, minimum + 24),
            preferredHeight: preferred + 24,
            fit: .reflow,
            interactive: true
        )
    }

    private static func measuredHeight(
        configuration: FirstRunSortDemoConfiguration,
        traits: UITraitCollection,
        rung: FirstRunSortDemoRung,
        width: CGFloat,
        compactSpacing: Bool = false
    ) -> CGFloat {
        var result: CGFloat = 0
        traits.performAsCurrent {
            let composition = UKFirstRunSortComposition(
                configuration: configuration,
                rung: rung,
                selectedModeID: configuration.initialModeID,
                ascending: configuration.initialAscending,
                compactSpacing: compactSpacing,
                onMode: { _ in },
                onDirection: { _ in }
            )
            result = composition.measuredHeight(width: width, traits: traits)
        }
        return result
    }
}
#endif
