#if os(iOS)
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import UIKit

/// Interactive Navigation lesson following the UIKit shell's current tabs, rail or flyout.
@MainActor
final class UKFirstRunNavigationDemo: UIView, UKFirstRunDemoHosting {
    enum Variant: String, CaseIterable {
        case bottom, rail, flyout
    }

    struct Item: Identifiable, Equatable {
        let id: String
        let title: String
        let symbol: String
    }

    private final class ItemButton: UIButton {
        let item: Item
        private let icon = UIImageView()
        private let label = UKLabel("", style: .caption2, lines: 0)
        private let labelledRow: Bool

        init(item: Item, labelledRow: Bool) {
            self.item = item
            self.labelledRow = labelledRow
            super.init(frame: .zero)
            isAccessibilityElement = true
            accessibilityLabel = item.title
            accessibilityHint = "Selects this example destination."
            accessibilityIdentifier = "fst.first-run.demo.songs-navigation.\(item.id)"
            imageView?.accessibilityIdentifier = "fst.first-run.demo.songs-navigation.\(item.id).button-icon"
            imageView?.isAccessibilityElement = false
            imageView?.accessibilityElementsHidden = true
            titleLabel?.accessibilityIdentifier = "fst.first-run.demo.songs-navigation.\(item.id).button-label"
            titleLabel?.isAccessibilityElement = false
            titleLabel?.accessibilityElementsHidden = true
            icon.image = UIImage(systemName: item.symbol)
            icon.isAccessibilityElement = false
            icon.accessibilityElementsHidden = true
            icon.accessibilityIdentifier = "fst.first-run.demo.songs-navigation.\(item.id).icon"
            icon.contentMode = .scaleAspectFit
            label.text = item.title
            label.isAccessibilityElement = false
            label.accessibilityElementsHidden = true
            label.accessibilityIdentifier = "fst.first-run.demo.songs-navigation.\(item.id).label"
            label.textAlignment = labelledRow ? .left : .center
            if !labelledRow {
                // Like a compact system tab bar: one line that shrinks to its slot, with the
                // full label in the Large Content Viewer.
                label.numberOfLines = 1
                label.adjustsFontSizeToFitWidth = true
                label.minimumScaleFactor = 0.6
                showsLargeContentViewer = true
                largeContentTitle = item.title
                largeContentImage = UIImage(systemName: item.symbol)
                addInteraction(UILargeContentViewerInteraction())
            }
            for view in [icon, label] {
                view.isUserInteractionEnabled = false
                view.translatesAutoresizingMaskIntoConstraints = false
                addSubview(view)
            }
            if labelledRow {
                NSLayoutConstraint.activate([
                    icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
                    icon.centerYAnchor.constraint(equalTo: centerYAnchor),
                    icon.widthAnchor.constraint(equalToConstant: 26),
                    icon.heightAnchor.constraint(equalToConstant: 26),
                    label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 14),
                    label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
                    label.centerYAnchor.constraint(equalTo: centerYAnchor),
                ])
            } else {
                NSLayoutConstraint.activate([
                    icon.topAnchor.constraint(equalTo: topAnchor, constant: 4),
                    icon.centerXAnchor.constraint(equalTo: centerXAnchor),
                    icon.widthAnchor.constraint(equalToConstant: 24),
                    icon.heightAnchor.constraint(equalToConstant: 24),
                    label.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 2),
                    label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
                    label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
                    label.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -4),
                ])
            }
            layer.cornerCurve = .continuous
            layer.cornerRadius = 8
            updateSelected(false, animated: false)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override var isHighlighted: Bool {
            didSet { alpha = isHighlighted ? 0.72 : 1 }
        }

        /// The labelled row's height so a wrapped accessibility-size title never overflows it.
        ///
        /// - Parameters:
        ///   - width: The row width.
        ///   - minimum: The row's resting height.
        /// - Returns: The taller of `minimum` and the wrapped title plus its vertical padding.
        func labelledRowHeight(width: CGFloat, minimum: CGFloat) -> CGFloat {
            let labelWidth = max(1, width - 12 - 26 - 14 - 12)
            let height = label.sizeThatFits(
                CGSize(width: labelWidth, height: .greatestFiniteMagnitude)
            ).height
            return max(minimum, ceil(height) + 16)
        }

        func updateSelected(_ selected: Bool, animated: Bool) {
            label.font = UKFont.font(.caption2, weight: selected ? .bold : .regular)
            let apply = {
                self.backgroundColor = selected ? BrandUIColors.surfaceMuted : .clear
                self.layer.borderWidth = selected ? 1 : 0
                self.layer.borderColor = selected ? BrandUIColors.accentBlue.cgColor : nil
                self.icon.tintColor = selected ? BrandUIColors.accentBlue : BrandUIColors.textTertiary
                self.label.textColor = selected ? BrandUIColors.accentBlue : BrandUIColors.textTertiary
            }
            accessibilityTraits = selected ? [.button, .selected] : .button
            if animated, !UKAccessibility.reduceMotion, !DebugAnimationOverride.stillBackground {
                UIView.transition(
                    with: self, duration: 0.15,
                    options: [.transitionCrossDissolve, .allowUserInteraction, .beginFromCurrentState],
                    animations: apply
                )
            } else {
                apply()
            }
        }
    }

    private let session: FestivalSession
    private let layout: () -> DeviceLayout
    private let sessionObservation = UKObservationBag()
    private let card = UKCardView(cornerRadius: 12)
    private let figure = UIView()
    private let scroll = UKScrollView()
    private var variant = Variant.bottom
    private var items: [Item] = []
    private var selectedID = "songs"
    private var buttons: [String: UIControl] = [:]
    private var stage = FirstRunStage(size: .zero, isSplit: false, reduceMotion: false)

    /// Creates a local-only shell navigation specimen.
    init(session: FestivalSession, layout: @escaping () -> DeviceLayout) {
        self.session = session
        self.layout = layout
        super.init(frame: .zero)
        accessibilityIdentifier = "fst.first-run.demo.songs-navigation"
        scroll.alwaysBounceVertical = false
        figure.accessibilityContainerType = .semanticGroup
        card.contentView.addSubview(figure)
        addSubview(card)
        addSubview(scroll)
        scroll.addSubview(figure)
        refreshItems()
        sessionObservation.observe { [weak self] in
            _ = session.selectedPlayer
            _ = session.selectedBand
            self?.refreshItems()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    static func firstRunDemoMetrics(for traits: UITraitCollection) -> FirstRunDemoMetrics {
        FirstRunDemoMetrics(
            minimumHeight: 120, minimumWidth: 80,
            preferredHeight: 260, fit: .reflow, interactive: true
        )
    }

    var firstRunDemoMetrics: FirstRunDemoMetrics {
        type(of: self).firstRunDemoMetrics(for: traitCollection)
    }

    func firstRunDemoAvailableSizeDidChange(_ stage: FirstRunStage) {
        self.stage = stage
        variant = variant(for: layout())
        accessibilityValue = variant.rawValue
        rebuild()
        setNeedsLayout()
    }

    var firstRunDemoEntranceItems: [(view: UIView, delay: TimeInterval)] {
        [(card.isHidden ? figure : card, 0.3)]
    }

    /// Resolves the chrome-specific Navigation narration while retaining the catalogue seam.
    ///
    /// - Parameters:
    ///   - variant: The native navigation chrome represented by the demo.
    ///   - catalogue: The platform-shared catalogue description.
    /// - Returns: Narration for the selected navigation variant.
    static func narration(for variant: Variant, catalogue: String) -> String {
        switch variant {
        case .bottom:
            "Use the bottom tabs to navigate the app. Select a player or band to enable even more options."
        case .rail:
            "Use the rail on the edge of the screen to navigate the app. Select a player or band to enable even more options."
        case .flyout:
            "Use the sidebar to navigate the app. Select a player or band to enable even more options."
        }
    }

    /// Resolves narration from a catalogue slide definition.
    ///
    /// - Parameters:
    ///   - variant: The native navigation chrome represented by the demo.
    ///   - catalogue: The catalogue slide supplying the shared description.
    /// - Returns: Narration for the selected navigation variant.
    static func narration(for variant: Variant, catalogue: FirstRunSlide) -> String {
        narration(for: variant, catalogue: catalogue.description)
    }

    var firstRunDemoNarrationDescription: String? {
        Self.narration(for: variant, catalogue: "")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        variant = variant(for: layout())
        rebuildIfNeeded()
        layoutFigure()
    }

    private var profileKind: FestivalProfileKind {
        if session.selectedBand != nil { return .band }
        if session.selectedPlayer != nil { return .player }
        return .none
    }

    private func variant(for layout: DeviceLayout) -> Variant {
        switch layout.sectionChrome {
        case .sidebar: .flyout
        case .verticalBar: .rail
        case .tabBar: .bottom
        }
    }

    private func refreshItems() {
        let next = resolvedItems()
        guard next != items else { return }
        items = next
        if !items.contains(where: { $0.id == selectedID }) { selectedID = "songs" }
        rebuild()
    }

    private func resolvedItems() -> [Item] {
        switch variant(for: layout()) {
        case .bottom, .rail:
            let sections = FestivalTabPolicy.fittingSearchTab(
                FestivalTabPolicy.sections(profile: profileKind, regularWidth: false)
            )
            return sections.map { Item(id: $0.rawValue, title: $0.title, symbol: $0.symbol) }
                + [Item(id: "search", title: "Search", symbol: "magnifyingglass")]
        case .flyout:
            let regular = FestivalTabPolicy.sections(profile: profileKind, regularWidth: true)
            let visible = regular.filter { $0 != .shop }
            let hideShop = UKSettings.bool("fst.settings.hideShop", default: false)
            let rows = [DrawerMenu.search]
                + DrawerMenu.browse(
                    profile: profileKind, visibleSections: visible, hideShop: hideShop
                )
                + DrawerMenu.more
            return rows.map { Item(id: $0.id, title: $0.title, symbol: $0.symbol) }
        }
    }

    private func rebuildIfNeeded() {
        if items != resolvedItems() { refreshItems() }
        if let host = figure.superview {
            host.setNeedsLayout()
        }
    }

    private func rebuild() {
        figure.subviews.forEach { $0.removeFromSuperview() }
        buttons = [:]
        let ax = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        for item in items {
            let control: UIControl
            if variant == .flyout {
                let row = UKDrawerRow(
                    title: item.title, symbol: item.symbol,
                    isCurrent: item.id == selectedID
                )
                row.accessibilityIdentifier = "fst.first-run.demo.songs-navigation.\(item.id)"
                row.accessibilityHint = "Selects this example destination."
                row.setFirstRunDecorativeIdentifier(
                    "fst.first-run.demo.songs-navigation.\(item.id)"
                )
                control = row
            } else {
                control = ItemButton(item: item, labelledRow: ax)
            }
            control.addAction(UIAction { [weak self, weak control] _ in
                guard let self, let control, self.selectedID != item.id else { return }
                self.selectedID = item.id
                self.updateSelection(animatedControl: control)
            }, for: .touchUpInside)
            figure.addSubview(control)
            buttons[item.id] = control
        }
        isAccessibilityElement = false
        accessibilityElements = items.compactMap { buttons[$0.id] }
        updateSelection(animatedControl: nil)
    }

    private func updateSelection(animatedControl: UIControl?) {
        for (id, control) in buttons {
            let selected = id == selectedID
            control.isSelected = selected
            control.accessibilityValue = selected ? "selected" : "unselected"
            if let button = control as? ItemButton {
                button.updateSelected(selected, animated: control === animatedControl)
            } else if let row = control as? UKDrawerRow {
                row.setCurrent(selected)
            }
            control.accessibilityTraits = selected ? [.button, .selected] : .button
        }
    }

    private func layoutFigure() {
        guard stage.size.width > 0, !items.isEmpty else { return }
        let ax = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        let labelled = ax || variant == .flyout
        let width: CGFloat
        let rowHeight: CGFloat
        let stackHeight: CGFloat
        let gap: CGFloat
        switch variant {
        case .bottom where !labelled:
            width = min(stage.size.width, 472)
            rowHeight = 56
            stackHeight = rowHeight
            gap = 0
        case .rail where !labelled:
            let widest = items.map {
                (($0.title as NSString).size(
                    withAttributes: [.font: UKFont.font(.caption2, weight: .bold)]
                ).width)
            }.max() ?? 64
            width = max(80, ceil(widest) + 16)
            rowHeight = 48
            stackHeight = 8 + rowHeight * CGFloat(items.count)
            gap = 0
        case .flyout:
            width = min(stage.size.width, 260)
            rowHeight = stage.size.height < 300 ? 44 : 48
            stackHeight = rowHeight * CGFloat(items.count) + 2 * CGFloat(max(0, items.count - 1))
            gap = 2
        case .bottom, .rail:
            width = min(stage.size.width, 260)
            rowHeight = 48
            stackHeight = rowHeight * CGFloat(items.count) + 2 * CGFloat(max(0, items.count - 1))
            gap = 2
        }
        let horizontal = variant == .bottom && !labelled
        let figureWidth = horizontal ? width : min(width, stage.size.width)
        let rowHeights = items.map { item -> CGFloat in
            guard labelled, let control = buttons[item.id] else { return rowHeight }
            if let button = control as? ItemButton {
                return button.labelledRowHeight(width: figureWidth, minimum: rowHeight)
            }
            return max(rowHeight, UKSelfSizing.fittingHeight(of: control, width: figureWidth))
        }
        let figureHeight = labelled
            ? rowHeights.reduce(0, +) + gap * CGFloat(max(0, items.count - 1))
            : stackHeight
        let y = max(0, (bounds.height - min(figureHeight, bounds.height)) / 2)
        card.isHidden = variant == .flyout
        scroll.isHidden = figureHeight <= bounds.height
        let x = (bounds.width - figureWidth) / 2
        figure.removeFromSuperview()
        if figureHeight > bounds.height {
            scroll.addSubview(figure)
            scroll.frame = CGRect(x: x, y: 0, width: figureWidth, height: bounds.height)
            scroll.contentSize = CGSize(width: figureWidth, height: figureHeight)
        } else {
            addSubview(figure)
            scroll.frame = bounds
        }
        figure.frame = CGRect(
            x: figureHeight > bounds.height ? 0 : (card.isHidden ? x : 0),
            y: figureHeight > bounds.height ? 0 : y,
            width: figureWidth,
            height: figureHeight
        )
        if !card.isHidden {
            card.frame = CGRect(x: x, y: figure.frame.minY, width: figureWidth, height: figureHeight)
            card.contentView.addSubview(figure)
            figure.frame = card.contentView.bounds
        }
        if horizontal {
            let itemWidth = figureWidth / CGFloat(items.count)
            items.enumerated().forEach { index, item in
                buttons[item.id]?.frame = CGRect(
                    x: CGFloat(index) * itemWidth, y: 0,
                    width: itemWidth, height: rowHeight
                )
            }
        } else {
            var y: CGFloat = variant == .rail && !labelled ? 4 : 0
            for (item, height) in zip(items, rowHeights) {
                buttons[item.id]?.frame = CGRect(x: 0, y: y, width: figureWidth, height: height)
                y += height + gap
            }
        }
    }
}
#endif
