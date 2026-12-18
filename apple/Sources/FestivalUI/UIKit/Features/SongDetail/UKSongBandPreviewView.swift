#if os(iOS)
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Band section

/// One band size's leaderboard preview on Song Detail (``SongBandPreviewSection``): a title
/// with the ranked-band total, then up to ten band cards in one group card (the selected
/// player's band highlighted, or appended when outside the top ten), ending with "View Full
/// Leaderboard". All three sections share the page's one band read.
final class UKSongBandPreviewView: UIView, UKSongPreviewCard {
    private let song: Song
    private let bandType: BandType
    private let context: UKContext
    private let onRetry: () -> Void
    private let titleLabel: UKLabel
    private let subtitleLabel = UKLabel(style: .subheadline)
    private let header = UIView()
    private let body = UIView()
    private(set) var currentBody: UIView?
    private var loadedSection: UKGroupSectionView?
    private var rowsByID: [String: UKSongBandRowView] = [:]
    private var rowIDs: [String] = []
    private var renderedLoaded = false

    /// The shared band read's state; setting it redraws the section.
    var state: SongBandPreviewState {
        didSet { render() }
    }

    /// Creates the section.
    ///
    /// - Parameters:
    ///   - song: The song.
    ///   - bandType: The band size.
    ///   - state: The shared read's state.
    ///   - context: The page's context.
    ///   - onRetry: Re-reads the band previews after a failure.
    init(song: Song, bandType: BandType, state: SongBandPreviewState, context: UKContext, onRetry: @escaping () -> Void) {
        self.song = song
        self.bandType = bandType
        self.state = state
        self.context = context
        self.onRetry = onRetry
        titleLabel = UKLabel(bandType.label, style: .title3, weight: .bold)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let texts = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        texts.axis = .vertical
        texts.spacing = 2
        texts.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(texts)
        NSLayoutConstraint.activate([
            texts.leadingAnchor.constraint(equalTo: header.leadingAnchor), texts.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            texts.topAnchor.constraint(equalTo: header.topAnchor), texts.bottomAnchor.constraint(equalTo: header.bottomAnchor),
            header.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
        header.isAccessibilityElement = true
        header.accessibilityTraits = .header
        header.accessibilityIdentifier = "fst.song-detail.band-header.\(bandType.rawValue)"
        let stack = UIStackView(arrangedSubviews: [header, body])
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        accessibilityContainerType = .semanticGroup
        accessibilityIdentifier = "fst.song-detail.band.\(bandType.rawValue)"
        render()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The header, for Quick Links' rotor.
    var headerElement: UIView { header }

    private func render() {
        var subtitle: String?
        if case let .loaded(response) = state { subtitle = SongDetailPlan.bandSubtitle(response, bandType: bandType) }
        if renderedLoaded, case .loading = state { return }
        if renderedLoaded, case .failed = state { return }
        subtitleLabel.text = subtitle
        subtitleLabel.isHidden = subtitle == nil
        header.accessibilityLabel = [bandType.label, subtitle].compactMap { $0 }.joined(separator: ", ")
        let next: UIView
        switch state {
        case .loading:
            let loading = UKLoadingView(accessibilityLabel: "Loading \(bandType.label) scores")
            loading.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            let holder = UIView()
            loading.translatesAutoresizingMaskIntoConstraints = false
            holder.addSubview(loading)
            NSLayoutConstraint.activate([
                loading.leadingAnchor.constraint(equalTo: holder.leadingAnchor), loading.topAnchor.constraint(equalTo: holder.topAnchor),
                loading.bottomAnchor.constraint(equalTo: holder.bottomAnchor), loading.trailingAnchor.constraint(lessThanOrEqualTo: holder.trailingAnchor),
            ])
            next = holder
        case let .failed(issue):
            let status = UKServiceStatusInlineView(
                issue,
                scope: "song-detail.band.\(bandType.rawValue)"
            ) { [weak self] in
                self?.onRetry()
            }
            status.accessibilityIdentifier = "fst.song-detail.band-error.\(bandType.rawValue)"
            next = status
        case let .loaded(response):
            renderedLoaded = true
            next = rows(response.preview(for: bandType))
        }
        if currentBody === next { return }
        currentBody?.removeFromSuperview()
        next.translatesAutoresizingMaskIntoConstraints = false
        body.addSubview(next)
        NSLayoutConstraint.activate([
            next.leadingAnchor.constraint(equalTo: body.leadingAnchor), next.trailingAnchor.constraint(equalTo: body.trailingAnchor),
            next.topAnchor.constraint(equalTo: body.topAnchor), next.bottomAnchor.constraint(equalTo: body.bottomAnchor),
        ])
        currentBody = next
    }

    private func rows(_ preview: SongBandLeaderboardPreview) -> UIView {
        let displayed = Array(preview.entries.prefix(10))
        let footer = preview.footerEntry
        if displayed.isEmpty && footer == nil {
            if let section = loadedSection {
                section.removeFromSuperview()
                loadedSection = nil
                rowIDs = []
                rowsByID.removeAll()
            }
            let card = UKCardView(cornerRadius: 12)
            let text = UKLabel("When \(bandType.label) scores are submitted for this song, they will show up here on the next leaderboard update.")
            text.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            card.embed(text, insets: UIEdgeInsets(top: 14, left: 14, bottom: 14, right: 14))
            card.accessibilityIdentifier = "fst.song-detail.band-empty.\(bandType.rawValue)"
            return card
        }
        let section = loadedSection ?? UKGroupSectionView(rows: .flush(separatorInset: 12))
        let isNew = loadedSection == nil
        loadedSection = section
        var views: [UKSongBandRowView] = displayed.enumerated().map { index, entry in
            let id = entry.bandId.isEmpty ? entry.teamKey : entry.bandId
            let row = rowsByID[id] ?? makeRow(entry, highlighted: preview.isSelected(entry), route: nil)
            row.update(entry: entry, highlighted: preview.isSelected(entry), route: nil)
            return row.identified("fst.song-detail.band-row.\(bandType.rawValue).\(index)")
        }
        if let footer {
            let id = footer.bandId.isEmpty ? footer.teamKey : footer.bandId
            let route = SongBandRowNavigation.previewRoute(for: footer, song: song, bandType: bandType, isAppended: true)
            let row = rowsByID[id] ?? makeRow(
                footer, highlighted: true,
                route: route
            )
            row.update(entry: footer, highlighted: true, route: route)
            views.append(row.identified("fst.song-detail.band-selected.\(bandType.rawValue)"))
        }
        let ids = displayed.map { $0.bandId.isEmpty ? $0.teamKey : $0.bandId }
            + (footer.map { [$0.bandId.isEmpty ? $0.teamKey : $0.bandId] } ?? [])
        if ids != rowIDs || isNew {
            section.setRows(views)
            rowIDs = ids
        }
        let wanted = Set(ids)
        rowsByID = rowsByID.filter { wanted.contains($0.key) }
        for (id, view) in zip(ids, views) { rowsByID[id] = view }
        let entries = displayed.map { (entry: $0, highlighted: preview.isSelected($0)) }
            + (footer.map { [(entry: $0, highlighted: true)] } ?? [])
        section.observeWidth { [weak self] width, traits in
            guard let self else { return }
            let layout = UKSongBandScoreFooterView.layout(for: entries, cardWidth: width, traits: traits)
            self.rowIDs.compactMap { self.rowsByID[$0] }.forEach { $0.applyFooterLayout(layout, traits: traits) }
        }
        if isNew {
            section.setAction(UKPurpleActionButton(
                title: ViewAllCta.viewFullLeaderboard, card: bandType.label,
                identifier: "fst.song-detail.band-leaderboard.\(bandType.rawValue)",
                detail: .songBandLeaderboard(song, bandType: bandType.rawValue), context: context
            ))
        }
        return section
    }

    private func makeRow(_ entry: SongBandLeaderboardEntry, highlighted: Bool, route: AppRoute?) -> UKSongBandRowView {
        let row = UKSongBandRowView(entry: entry, highlighted: highlighted, route: route)
        row.onTap = { [weak self, weak row] in
            guard let navigator = self?.context.navigator, let route = row?.route else { return }
            if case .songBandLeaderboard = route { navigator.selectDetail(route) } else { navigator.push(route) }
        }
        return row
    }
}

// MARK: - Band row

/// One band score card (``SongBandPreviewRow``): each member's name and instruments, then
/// rank, team score, stars and accuracy, with a disclosure chevron centred on the card. The
/// whole card is one button (to Band Detail, or for the selected band's appended row, to its
/// place in the full board).
final class UKSongBandRowView: UIControl {
    /// Where a tap goes.
    private(set) var route: AppRoute
    /// Called on a tap.
    var onTap: (() -> Void)?
    private var isHighlightedBand: Bool
    private var entry: SongBandLeaderboardEntry
    private var bandHighlighted: Bool
    private let contents = UKSongBandCardContentsView()
    private var footerLayout: UKSongBandScoreFooterView.Layout

    /// Creates the card.
    ///
    /// - Parameters:
    ///   - entry: The band score row.
    ///   - highlighted: The selected player's band.
    ///   - route: Tap destination; nil opens the band's page.
    init(entry: SongBandLeaderboardEntry, highlighted: Bool, route: AppRoute? = nil) {
        self.route = route ?? SongBandRowNavigation.bandRoute(entry)
        isHighlightedBand = highlighted
        self.entry = entry
        bandHighlighted = highlighted
        let accessibilitySize = UKFont.isAccessibilitySize(UITraitCollection.current)
        footerLayout = accessibilitySize ? .accessibility : .inline
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = highlighted ? UIColor(red: 75 / 255, green: 15 / 255, blue: 99 / 255, alpha: 0.75) : .clear
        contents.apply(
            entry: entry, highlighted: highlighted, wrapsMembers: accessibilitySize,
            footerLayout: footerLayout, traits: UITraitCollection.current
        )
        addSubview(contents)
        NSLayoutConstraint.activate([
            contents.leadingAnchor.constraint(equalTo: leadingAnchor),
            contents.trailingAnchor.constraint(equalTo: trailingAnchor),
            contents.topAnchor.constraint(equalTo: topAnchor),
            contents.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = SongBandPreviewText.spokenLabel(entry, selected: highlighted)
        accessibilityHint = SongBandRowNavigation.hint(for: self.route)
        addAction(UIAction { [weak self] _ in self?.onTap?() }, for: .touchUpInside)
        registerForTraitChanges([
            UITraitPreferredContentSizeCategory.self,
            UITraitUserInterfaceStyle.self,
            UITraitAccessibilityContrast.self,
        ]) { (self: UKSongBandRowView, _) in
            self.applyFooterLayout(self.footerLayout, traits: self.traitCollection)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Updates a surviving row, including its route and accessibility label.
    func update(entry: SongBandLeaderboardEntry, highlighted: Bool, route: AppRoute?) {
        self.entry = entry
        self.route = route ?? SongBandRowNavigation.bandRoute(entry)
        isHighlightedBand = highlighted
        bandHighlighted = highlighted
        backgroundColor = highlighted ? UIColor(red: 75 / 255, green: 15 / 255, blue: 99 / 255, alpha: 0.75) : .clear
        accessibilityLabel = SongBandPreviewText.spokenLabel(entry, selected: highlighted)
        accessibilityHint = SongBandRowNavigation.hint(for: self.route)
        contents.apply(entry: entry, highlighted: highlighted, wrapsMembers: UKFont.isAccessibilitySize(traitCollection),
                       footerLayout: footerLayout, traits: traitCollection)
    }

    /// Apply the section's shared footer fit without replacing the row or its action.
    ///
    /// - Parameters:
    ///   - layout: The section's shared footer layout.
    ///   - traits: Traits that determine card text and appearance.
    func applyFooterLayout(_ layout: UKSongBandScoreFooterView.Layout, traits: UITraitCollection) {
        footerLayout = layout
        contents.apply(
            entry: entry, highlighted: bandHighlighted,
            wrapsMembers: UKFont.isAccessibilitySize(traits),
            footerLayout: layout, traits: traits
        )
    }

    override var isHighlighted: Bool {
        didSet {
            if isHighlightedBand { alpha = isHighlighted ? 0.8 : 1 } else {
                backgroundColor = isHighlighted ? UIColor.white.withAlphaComponent(0.1) : .clear
            }
        }
    }
}
#endif
