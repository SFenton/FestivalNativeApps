#if os(iOS)
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Press wash

/// A 6% white wash on press (the web row's `rowItemPressed`), for custom row controls.
@MainActor
enum UKProfilePress {
    /// Wires press feedback onto a control.
    ///
    /// - Parameter control: The control; its background is washed while pressed.
    static func attach(to control: UIControl) {
        control.addAction(UIAction { [weak control] _ in control?.backgroundColor = UIColor.white.withAlphaComponent(0.06) }, for: .touchDown)
        control.addAction(
            UIAction { [weak control] _ in control?.backgroundColor = nil },
            for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit]
        )
    }
}

// MARK: - Band row

/// One player-band card: member names with their instrument icons and appearance count
/// (``PlayerBandRow``). On its own card with an in-card chevron on the Player Bands list;
/// `grouped` drops the card for rows inside a flush group card (the profile's inline Bands
/// section, owner #596). One button element, spoken as its members and shared song count.
final class UKPlayerBandRowView: UIControl {
    private var entry: PlayerBandEntry
    private let card: UKCardView?
    private let identifierOverride: String?
    private var onOpen: (AppRoute) -> Void
    private let details = UIStackView()
    private var lines: [(row: UIStackView, name: UKRowLabel, icons: UIStackView)] = []
    /// Wraps at large text sizes, where one line of a narrow card loses "together".
    private let countLabel = UKLabel(style: .caption1, wrapsToLayoutWidth: true)
    private var cardEdges: (top: NSLayoutConstraint, left: NSLayoutConstraint, bottom: NSLayoutConstraint, right: NSLayoutConstraint)?

    /// Creates the row.
    ///
    /// - Parameters:
    ///   - entry: The band.
    ///   - grouped: The row sits in a group card and draws none of its own.
    ///   - identifier: Accessibility identifier override (default `fst.player-bands.row.<id>`).
    ///   - cardInsets: Padding outside a standalone card but inside the row's action.
    ///   - onOpen: Opens the band's page.
    init(
        entry: PlayerBandEntry, grouped: Bool, identifier: String? = nil,
        cardInsets: UIEdgeInsets = .zero, onOpen: @escaping (AppRoute) -> Void
    ) {
        self.entry = entry
        self.onOpen = onOpen
        identifierOverride = identifier
        card = grouped ? nil : UKCardView(cornerRadius: UKProfileMetrics.rowCornerRadius)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        build(cardInsets: cardInsets)
        updateValues(previous: [])
        isAccessibilityElement = true
        accessibilityHint = "Opens band"
        accessibilityTraits = .button
        addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.onOpen(self.route)
        }, for: .touchUpInside)
        if grouped { UKProfilePress.attach(to: self) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private var route: AppRoute {
        .band(bandId: entry.bandId, name: entry.membersLabel, bandType: entry.bandType, teamKey: entry.teamKey)
    }

    /// Rebinds the band's stable card and replaces only the member lines or instruments that changed.
    ///
    /// - Parameters:
    ///   - next: The band whose values and destination replace the previous band's.
    ///   - cardInsets: New spacing around the standalone card if its column changes.
    ///   - onOpen: The current navigation action.
    func update(_ next: PlayerBandEntry, cardInsets: UIEdgeInsets? = nil, onOpen: @escaping (AppRoute) -> Void) {
        let previous = entry.members
        entry = next
        self.onOpen = onOpen
        if let cardInsets, let cardEdges {
            cardEdges.top.constant = cardInsets.top
            cardEdges.left.constant = cardInsets.left
            cardEdges.bottom.constant = -cardInsets.bottom
            cardEdges.right.constant = -cardInsets.right
        }
        updateValues(previous: previous)
    }

    private func updateValues(previous: [BandMember]) {
        while lines.count > entry.members.count { lines.removeLast().row.removeFromSuperview() }
        for (index, member) in entry.members.enumerated() {
            if index == lines.count {
                let name = UKRowLabel()
                let icons = UIStackView()
                icons.spacing = 4
                icons.setContentHuggingPriority(.required, for: .horizontal)
                icons.setContentCompressionResistancePriority(.required, for: .horizontal)
                let row = UIStackView(arrangedSubviews: [name, icons])
                row.spacing = 8
                row.alignment = .center
                details.insertArrangedSubview(row, at: index)
                lines.append((row, name, icons))
            }
            let line = lines[index]
            line.name.text = member.resolvedName
            if !previous.indices.contains(index) || previous[index].instruments != member.instruments {
                line.icons.arrangedSubviews.forEach { $0.removeFromSuperview() }
                for instrument in member.chartedInstruments {
                    line.icons.addArrangedSubview(UKInstrumentIconView(instrument, size: 22, hidesFromAccessibility: true))
                }
            }
        }
        countLabel.text = "\(entry.appearanceCount.formatted()) songs together"
        accessibilityLabel = PlayerBandRow.spokenLabel(entry)
        accessibilityIdentifier = identifierOverride ?? "fst.player-bands.row.\(entry.id)"
    }

    private func build(cardInsets: UIEdgeInsets) {
        let surface: UIView
        if let card {
            card.isUserInteractionEnabled = false
            card.translatesAutoresizingMaskIntoConstraints = false
            addSubview(card)
            let top = card.topAnchor.constraint(equalTo: topAnchor, constant: cardInsets.top)
            let left = card.leadingAnchor.constraint(equalTo: leadingAnchor, constant: cardInsets.left)
            let bottom = card.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -cardInsets.bottom)
            let right = card.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -cardInsets.right)
            cardEdges = (top, left, bottom, right)
            NSLayoutConstraint.activate([top, left, bottom, right])
            surface = card
        } else {
            surface = self
        }
        details.axis = .vertical
        details.spacing = 8
        details.isUserInteractionEnabled = false
        details.addArrangedSubview(countLabel)
        let chevron = UIImageView(image: UIImage(systemName: "chevron.forward"))
        chevron.tintColor = BrandUIColors.textMuted
        chevron.preferredSymbolConfiguration = UIImage.SymbolConfiguration(font: UKFont.font(.footnote, weight: .semibold))
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        chevron.isUserInteractionEnabled = false
        let row = UIStackView(arrangedSubviews: [details, chevron])
        row.spacing = 8
        row.alignment = .center
        row.isUserInteractionEnabled = false
        surface.ukPin(row, insets: UIEdgeInsets(top: 10, left: 12, bottom: 10, right: 12))
        surface.heightAnchor.constraint(greaterThanOrEqualToConstant: UKLeaderboardRowMetrics.minHeight).isActive = true
    }

    override var isHighlighted: Bool {
        didSet { if card != nil { alpha = isHighlighted ? 0.7 : 1 } }
    }
}

// MARK: - Bands preview section

/// The player profile's inline "{name}'s Bands" section (``PlayerBandsPreviewSection``): a
/// section title with View All, then Duos, Trios and Quads, each one card of up to six band
/// rows ending with the purple "View All Bands (N)" when the group has more, or a "No Bands
/// Yet" card when empty. It loads on its own through ``FestivalSession/playerBandsPreview(accountId:)``
/// so the rest of the profile never waits for it, and a failure stays inside the section.
final class UKPlayerBandsPreviewSectionView: UIView, UKWidthDependent {
    private let session: FestivalSession
    private let accountId: String
    private let displayName: String
    private let routeDisplayName: String?
    private let navigate: (AppRoute) -> Void
    private let navigator: (any UKNavigating)?
    private let layoutProvider: () -> DeviceLayout
    private var phase: PlayerBandsPreviewSection.Phase = .loading
    private let column = UIStackView()
    private var body: UIView?
    private var width: CGFloat = 0
    private var loadTask: Task<Void, Never>?
    private var syncObserver: UKSyncRefreshObserver?

    /// Creates the section.
    ///
    /// - Parameters:
    ///   - session: Shared app session.
    ///   - accountId: Viewed account.
    ///   - displayName: Name for the section title.
    ///   - routeDisplayName: Name for the pushed Player Bands title.
    ///   - layoutProvider: The window layout.
    ///   - navigate: Pushes a route.
    init(
        session: FestivalSession, accountId: String, displayName: String, routeDisplayName: String?,
        layoutProvider: @escaping () -> DeviceLayout, navigator: (any UKNavigating)? = nil, navigate: @escaping (AppRoute) -> Void
    ) {
        self.session = session
        self.accountId = accountId
        self.displayName = displayName
        self.routeDisplayName = routeDisplayName
        self.layoutProvider = layoutProvider
        self.navigate = navigate
        self.navigator = navigator
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        column.axis = .vertical
        column.spacing = 12
        ukPin(column)
        column.addArrangedSubview(makeHeader())
        ukContain(identifier: "fst.player.bands")
        render()
        load(resetting: true)
        syncObserver = UKSyncRefreshObserver(session: session, domains: [.offlineData], view: self) { [weak self] in
            guard let self, case .failed = self.phase else { return false }
            self.load(resetting: false)
            return true
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { loadTask?.cancel() }

    func prepare(width: CGFloat) {
        self.width = width
        body?.ukPrepare(width: width)
    }

    // MARK: Header

    private func makeHeader() -> UIView {
        let title = UKSectionHeaderView(
            "\(displayName)'s Bands",
            hingeProvider: { [weak self] in self?.layoutProvider().splitHinge }
        )
        let viewAll = UKViewAllButton(identifier: "fst.player.bands-link", listName: "\(displayName)'s Bands") { [weak self] in
            guard let self else { return }
            self.navigate(.playerBands(accountId: self.accountId, displayName: self.routeDisplayName ?? self.displayName, group: .all))
        }
        // At accessibility sizes the title wraps in the room View All leaves it.
        viewAll.setContentHuggingPriority(.required, for: .horizontal)
        viewAll.setContentCompressionResistancePriority(.required, for: .horizontal)
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [title, viewAll])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 8
        return UKProfileInset(row, horizontal: 4)
    }

    // MARK: Render

    private func render() {
        body?.removeFromSuperview()
        let next: UIView
        switch phase {
        case .loading:
            let loading = UKLoadingView(accessibilityLabel: "Loading bands")
            loading.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            loading.accessibilityIdentifier = "fst.player.bands.loading"
            next = loading
        case let .failed(issue):
            let section = UKGroupSectionView()
            let status = UKServiceStatusInlineView(issue, scope: "player.bands", fallbackTitle: "Bands unavailable", retry: { [weak self] in
                self?.retry()
            }, navigator: navigator)
            section.setRows([status])
            section.ukContain(identifier: issue == .offlineUnavailable(.profileDetailRequiresConnection(.playerBands)) ? "fst.player.bands-preview.offline" : "fst.player.bands.error")
            next = section
        case let .loaded(preview):
            next = groups(preview)
        }
        column.addArrangedSubview(next)
        body = next
        next.ukPrepare(width: width)
    }

    private func groups(_ preview: PlayerBandsPreview) -> UIView {
        let grid = UKProfileColumnGrid(
            columns: .readablePair, spacing: 20, stackedRowSpacing: 12
        )
        grid.layoutProvider = layoutProvider
        grid.setCells(preview.groups.map(groupSection))
        return grid
    }

    private func groupSection(_ group: PlayerBandsPreview.Group) -> UIView {
        let heading = UKLabel(group.group.label, style: .title3, weight: .bold).asHeader()
        heading.accessibilityIdentifier = "fst.player.bands.group.\(group.group.rawValue)"
        heading.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        let content: UIView
        if group.entries.isEmpty {
            content = emptyCard(group.group)
        } else {
            let section = UKGroupSectionView(rows: .flush(separatorInset: 12))
            section.setRows(group.entries.map { entry in
                UKPlayerBandRowView(entry: entry, grouped: true) { [weak self] route in self?.navigate(route) }
            })
            if group.hasMore {
                let action = UKProfilePurpleActionButton(
                    title: PlayerBandsPreviewSection.viewAllTitle(group),
                    identifier: "fst.player.bands.view-all.\(group.group.rawValue)", card: group.group.label
                )
                action.onTap = { [weak self] in
                    guard let self else { return }
                    self.navigate(.playerBands(
                        accountId: self.accountId, displayName: self.routeDisplayName ?? self.displayName, group: group.group
                    ))
                }
                section.setAction(action)
            }
            section.ukContain(identifier: "fst.player.bands.card.\(group.group.rawValue)")
            content = section
            UKFadeIn.fadeIn(section)
        }
        let stack = UKProfileSection([heading, content], spacing: 8)
        stack.ukContain(identifier: "fst.player.bands.group-container.\(group.group.rawValue)")
        stack.accessibilityIdentifier = nil
        stack.accessibilityContainerType = .semanticGroup
        return stack
    }

    /// Web `InstrumentEmptyState`: a scoped title and next step on the shared card.
    private func emptyCard(_ group: PlayerBandGroup) -> UIView {
        let card = UKCardView(cornerRadius: 12)
        let title = UKLabel("No Bands Yet", style: .headline)
        let subtitle = UKLabel("Band lineups will appear here once this player posts band scores.", style: .subheadline)
        let stack = UIStackView(arrangedSubviews: [title, subtitle])
        stack.axis = .vertical
        stack.spacing = 4
        card.embed(stack, insets: UIEdgeInsets(top: 14, left: 14, bottom: 14, right: 14))
        card.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        card.isAccessibilityElement = true
        card.accessibilityLabel = "No Bands Yet, Band lineups will appear here once this player posts band scores."
        card.accessibilityIdentifier = "fst.player.bands.empty.\(group.rawValue)"
        UKFadeIn.fadeIn(card)
        return card
    }

    // MARK: Load

    private func retry() {
        phase = .loading
        render()
        load(resetting: false)
    }

    /// Read the three group previews (three keyless player-bands reads).
    private func load(resetting: Bool) {
        loadTask?.cancel()
        loadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let preview = try await self.session.playerBandsPreview(accountId: self.accountId)
                try Task.checkCancellation()
                self.phase = .loaded(preview)
            } catch is CancellationError {
                return
            } catch let error as URLError where error.code == .cancelled {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self.phase = .failed(ServiceIssue(error))
            }
            self.render()
        }
    }
}
#endif
