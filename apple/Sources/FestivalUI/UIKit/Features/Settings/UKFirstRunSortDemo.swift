#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

/// One measured rung of an interactive first-run sort form.
@MainActor
private final class UKFirstRunSortComposition: UIView {
    let entranceBlock: UIView
    let directionBlock: UKSortDirectionControl?
    private let stack = UIStackView()
    private let heading: UKSectionHeaderView
    private var rows: [UKRadioRow] = []

    var modeRows: [UKRadioRow] { rows }

    init(
        configuration: FirstRunSortDemoConfiguration,
        rung: FirstRunSortDemoRung,
        selectedModeID: String,
        ascending: Bool,
        onMode: @escaping (String) -> Void,
        onDirection: @escaping (Bool) -> Void
    ) {
        heading = UKSectionHeaderView(
            configuration.modeHeading,
            subtitle: configuration.modeHint,
            identifier: "\(configuration.idPrefix).mode.heading",
            subtitleIdentifier: "\(configuration.idPrefix).mode.hint"
        )
        let modes = UIStackView()
        modes.axis = .vertical
        modes.spacing = 2
        modes.translatesAutoresizingMaskIntoConstraints = false
        let block = UIStackView()
        block.axis = .vertical
        block.translatesAutoresizingMaskIntoConstraints = false
        block.accessibilityIdentifier = "\(configuration.idPrefix).mode"
        entranceBlock = block
        directionBlock = rung.showsDirection ? UKSortDirectionControl(
            ascending: ascending,
            identifier: "\(configuration.idPrefix).direction",
            heading: configuration.directionHeading,
            ascendingDetail: configuration.ascendingDetail,
            descendingDetail: configuration.descendingDetail,
            stacksWhenNarrow: true,
            commitSlop: CGFloat(FirstRunDemoPress.commitSlop)
        ) : nil
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heading.setSubtitleVisible(rung.showsHint)
        block.addArrangedSubview(heading)
        block.setCustomSpacing(8, after: heading)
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
            modes.addArrangedSubview(row)
            rows.append(row)
        }
        block.addArrangedSubview(modes)
        modes.accessibilityElements = rows
        stack.addArrangedSubview(block)
        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        if let directionBlock {
            directionBlock.onChange = onDirection
            stack.addArrangedSubview(directionBlock)
        }
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
        ])
        isAccessibilityElement = false
        block.accessibilityElements = [heading] + rows
        accessibilityElements = [heading] + rows
            + (directionBlock?.firstRunAccessibilityElements ?? [])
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
        let host = UIView(frame: CGRect(x: 0, y: 0, width: width, height: 1_000))
        host.traitOverrides.preferredContentSizeCategory =
            traits.preferredContentSizeCategory
        translatesAutoresizingMaskIntoConstraints = true
        frame = host.bounds
        host.addSubview(self)
        setNeedsLayout()
        host.layoutIfNeeded()
        let target = CGSize(
            width: width,
            height: UIView.layoutFittingCompressedSize.height
        )
        let first = stack.systemLayoutSizeFitting(
            target,
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        setNeedsLayout()
        host.layoutIfNeeded()
        let second = stack.systemLayoutSizeFitting(
            target,
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        removeFromSuperview()
        translatesAutoresizingMaskIntoConstraints = false
        return ceil(max(first, second))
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
    private let card = UKFirstRunModalCard()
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
        card.translatesAutoresizingMaskIntoConstraints = true
        card.layoutMargins = UIEdgeInsets(
            top: 0, left: UKGroupSectionView.formInset,
            bottom: 0, right: UKGroupSectionView.formInset
        )
        addSubview(card)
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
        if !active { settle() }
    }

    /// The live fit rung for hosted assertions.
    static func measuredRungHeight(
        _ rung: FirstRunSortDemoRung,
        width: CGFloat,
        traits: UITraitCollection
    ) -> CGFloat {
        measuredHeight(
            configuration: .playerHistory,
            traits: traits,
            rung: rung,
            width: width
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
        let cardWidth = min(
            472 + card.layoutMargins.left + card.layoutMargins.right,
            max(0, stage.size.width)
        )
        let width = max(
            0, cardWidth - card.layoutMargins.left - card.layoutMargins.right
        )
        let chosen = configuration.rungs.first { rung in
            let candidate = makeComposition(rung: rung)
            let height = candidate.measuredHeight(width: width, traits: traitCollection)
            return height + 24 <= stage.size.height
        } ?? configuration.rungs.last
        guard let chosen else { return }
        let next = makeComposition(rung: chosen)
        let height = min(
            stage.size.height,
            next.measuredHeight(width: width, traits: traitCollection)
        )
        composition?.removeFromSuperview()
        composition = next
        card.contentView.addSubview(next)
        next.translatesAutoresizingMaskIntoConstraints = true
        card.frame = CGRect(
            x: (bounds.width - cardWidth) / 2,
            y: max(0, (stage.size.height - height) / 2),
            width: cardWidth,
            height: height
        )
        card.layoutIfNeeded()
        next.frame = card.contentView.bounds
        currentRung = chosen.id
        accessibilityValue = chosen.id
        accessibilityElements = next.accessibilityElements
        restoreFocus(focused)
    }

    private func restoreFocus(_ identifier: String?) {
        guard active, let identifier else { return }
        let visibleRows = composition?.modeRows ?? []
        let directionItems = composition?.directionBlock?.firstRunAccessibilityElements ?? []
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
        rung: FirstRunSortDemoRung
    ) -> UKFirstRunSortComposition {
        UKFirstRunSortComposition(
            configuration: configuration,
            rung: rung,
            selectedModeID: selectedModeID,
            ascending: ascending,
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
        width: CGFloat
    ) -> CGFloat {
        var result: CGFloat = 0
        traits.performAsCurrent {
            let composition = UKFirstRunSortComposition(
                configuration: configuration,
                rung: rung,
                selectedModeID: configuration.initialModeID,
                ascending: configuration.initialAscending,
                onMode: { _ in },
                onDirection: { _ in }
            )
            result = composition.measuredHeight(width: width, traits: traits)
        }
        return result
    }
}
#endif
