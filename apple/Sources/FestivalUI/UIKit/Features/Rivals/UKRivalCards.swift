#if os(iOS)
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Card builders

/// Builds the rivals cards the hub, Compete and the Duo panes share: one material card of
/// preview rows ending in its purple "View All Rivals" button, with its header above it.
@MainActor
enum UKRivalCards {
    /// Rows previewed from each direction.
    static let previewCount = 3

    /// The spinner row every loading card shows.
    static func spinnerRow() -> UIView {
        let loading = UKLoadingView(accessibilityLabel: "Loading")
        let holder = UIView()
        loading.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(loading)
        NSLayoutConstraint.activate([
            loading.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
            loading.topAnchor.constraint(equalTo: holder.topAnchor, constant: 12),
            loading.bottomAnchor.constraint(equalTo: holder.bottomAnchor, constant: -12),
        ])
        return holder
    }

    /// The inline failure row.
    static func failureRow(_ issue: ServiceIssue, scope: String, retry: @escaping () -> Void, navigator: (any UKNavigating)? = nil) -> UIView {
        UKServiceStatusInlineView(issue, scope: scope, retry: retry, navigator: navigator)
    }

    /// A page-width section: an optional titled material card of rows and an optional
    /// in-card action, padded 16 pt on each side.
    ///
    /// - Parameters:
    ///   - title: Title Case header inside the section (Common and Combo), or nil.
    ///   - header: A custom header above the card (the instrument header), or nil.
    ///   - rows: The card's rows.
    ///   - action: The in-card "View All" button.
    /// - Returns: The padded section.
    static func section(title: String? = nil, header: UIView? = nil, rows: [UIView], action: UIView? = nil) -> UIView {
        let group = UKGroupSectionView(title)
        group.setRows(rows)
        group.setAction(action)
        guard let header else { return group.ukPadded() }
        let stack = UIStackView(arrangedSubviews: [header, group])
        stack.axis = .vertical
        stack.spacing = 8
        return stack.ukPadded()
    }

    /// The first rows of a rivals result, above rivals first (`previewRows`).
    ///
    /// - Parameters:
    ///   - above: Rivals above the player.
    ///   - below: Rivals below the player.
    /// - Returns: Up to ``previewCount`` of each, tagged with their direction.
    static func preview<Rival: RivalRowDisplayable>(above: [Rival], below: [Rival]) -> [(rival: Rival, direction: RivalDirection)] {
        above.prefix(previewCount).map { ($0, RivalDirection.above) } + below.prefix(previewCount).map { ($0, RivalDirection.below) }
    }

    /// One rival's row, opening their detail beside the list (or pushed).
    ///
    /// - Parameters:
    ///   - rival: The rival.
    ///   - direction: Above or below the player.
    ///   - scope: Scope the detail opens with.
    ///   - identifier: Row identifier.
    ///   - context: The page's context.
    /// - Returns: The row.
    static func rivalRow<Rival: RivalRowDisplayable>(
        _ rival: Rival, direction: RivalDirection, scope: RivalScope?, identifier: String, context: UKContext
    ) -> UIView {
        let row = UKRivalRowView(
            displayName: rival.displayName, behindCount: rival.behindCount, aheadCount: rival.aheadCount,
            direction: direction, identifier: identifier
        )
        let route = AppRoute.rivalDetail(rivalId: rival.accountId, name: rival.displayName, scope: scope)
        row.bindSelection(to: route, in: context)
        row.refreshProfileAccess(rival.accountId, session: context.session)
        row.onSelect = { [weak navigator = context.navigator] in navigator?.selectDetail(route) }
        return row
    }

    /// "View All Rivals" for a preview card.
    ///
    /// - Parameters:
    ///   - route: The all-rivals route the action opens.
    ///   - identifier: Accessibility identifier.
    ///   - card: Spoken card name.
    ///   - context: The page context.
    ///   - selectsDetail: Whether a list page should ask the canonical split stack to select
    ///     the route; false preserves an ordinary full-page push for existing consumers.
    static func viewAll(
        route: AppRoute, identifier: String, card: String, context: UKContext, selectsDetail: Bool = false
    ) -> UIView {
        UKPurpleActionButton(
            title: ViewAllCta.viewAllRivals, card: card, identifier: identifier
        ) { [weak navigator = context.navigator] in
            if selectsDetail { navigator?.selectDetail(route) } else { navigator?.push(route) }
        }
    }

    /// One instrument's or combo's "shared songs" rivals card (``RivalInstrumentSongCard``).
    ///
    /// - Parameters:
    ///   - scope: The card's board.
    ///   - state: The rivals read.
    ///   - detailScope: Scope a tapped rival opens with; nil opens the card's own.
    ///   - emptyMessage: Copy for an empty result; nil hides the card.
    ///   - context: The page's context.
    ///   - viewAllSelectsDetail: Whether View All opts into the page's canonical detail selection.
    ///   - retry: Reads the rivals again.
    /// - Returns: The card, or nil when it hides.
    static func songCard(
        scope: RankingScope, state: RivalsLoadState<RivalsListResponse>, detailScope: RivalScope? = nil,
        emptyMessage: String? = nil, context: UKContext, viewAllSelectsDetail: Bool = false,
        retry: @escaping () -> Void
    ) -> UIView? {
        let title = "\(scope.label) Rivals"
        let header = UKInstrumentSectionHeaderView(scope: scope, title: title)
        switch state {
        case .loading:
            return section(header: header, rows: [spinnerRow()])
        case let .failed(issue):
            return section(header: header, rows: [failureRow(issue, scope: "rivals.song.\(scope.id)", retry: retry, navigator: context.navigator)])
        case let .loaded(response) where response.isEmpty:
            guard let emptyMessage else { return nil }
            return section(header: header, rows: [UKGroupSectionView.contentNote(emptyMessage)])
        case let .loaded(response):
            let ownScope: RivalScope
            let stem: String
            switch scope {
            case let .instrument(instrument):
                ownScope = .song(instruments: [instrument.rawValue])
                stem = "fst.rivals.song.\(instrument.rawValue)"
            case let .combo(combo):
                ownScope = .combo(token: combo.comboId, instruments: combo.instruments.map(\.rawValue))
                stem = "fst.rivals.combo.\(combo.comboId)"
            }
            let rows = preview(above: response.above, below: response.below).map {
                rivalRow($0.rival, direction: $0.direction, scope: detailScope ?? ownScope, identifier: "fst.rivals.row.\($0.rival.accountId)", context: context)
            }
            return section(
                header: header, rows: rows,
                action: viewAll(
                    route: .allRivals(scope: ownScope), identifier: "\(stem).view-all", card: title,
                    context: context, selectsDetail: viewAllSelectsDetail
                )
            )
        }
    }
}
#endif
