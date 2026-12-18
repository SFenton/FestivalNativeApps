#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Metadata pills (lane-local)

/// Suggestions' accuracy and season pills, each named for its ``SongMetadataField/announcement``
/// with the `fst.songs.metadata.<kind>.<songId>` identifier. Percentiles use the shared Songs field.
final class UKSuggestionMetadataPill: UIView {
    /// Creates a pill.
    ///
    /// - Parameters:
    ///   - field: The field (accuracy without full combo or season).
    ///   - songId: The song, for the identifier.
    init(field: SongMetadataField, songId: String) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let accessibilitySize = UKFont.isAccessibilitySize(traitCollection)
        let height: CGFloat = accessibilitySize ? 44 : 28
        let label = UKLabel(style: .callout, weight: .bold, alignment: .center)
        var minWidth: CGFloat = 0
        var fixedWidth: CGFloat?
        layer.cornerRadius = 6
        layer.cornerCurve = .continuous
        switch field {
        case let .accuracy(value, fullCombo, percentageVisible, tint):
            if !fullCombo && value != nil && tint == nil {
                label.text = "Accuracy display unavailable"
            } else if percentageVisible, let value {
                label.text = "\(ScoreFormatting.accuracy(value))%"
            } else {
                label.text = fullCombo ? "FC" : "Accuracy unavailable"
            }
            label.numberOfLines = 1
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.8
            fixedWidth = UKFont.scaled(66, relativeTo: .callout, traits: traitCollection)
            if let tint {
                backgroundColor = UIColor(red: CGFloat(tint.red) / 255, green: CGFloat(tint.green) / 255, blue: CGFloat(tint.blue) / 255, alpha: 0.25)
            } else {
                backgroundColor = BrandUIColors.statusRed
            }
        case let .season(number, current):
            label.text = "S\(number)"
            label.textColor = current ? BrandUIColors.surfaceSubtle : BrandUIColors.textPrimary
            minWidth = 42
            backgroundColor = current ? BrandUIColors.textSecondary : BrandUIColors.surfaceSubtle
        default:
            break
        }
        label.isUserInteractionEnabled = false
        addSubview(label)
        var constraints = [
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4), label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            label.topAnchor.constraint(equalTo: topAnchor), label.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: height),
        ]
        if let fixedWidth { constraints.append(widthAnchor.constraint(equalToConstant: fixedWidth)) }
        if minWidth > 0 { constraints.append(widthAnchor.constraint(greaterThanOrEqualToConstant: minWidth)) }
        NSLayoutConstraint.activate(constraints)
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        isAccessibilityElement = true
        accessibilityLabel = field.announcement
        accessibilityIdentifier = "fst.songs.metadata.\(field.id.rawValue).\(songId)"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

/// The per-chart status circles of an instrument-status row (``SongInstrumentStatusChips``):
/// each chart's icon in a circle filled and stroked by its score status, wrapped into
/// balanced rows, spoken as one element listing every chart's status.
final class UKSuggestionStatusChips: UIView {
    /// Creates the chips.
    ///
    /// - Parameters:
    ///   - songId: The song, for the identifier.
    ///   - badges: One badge per enabled chart.
    ///   - keyboard: The song's keys variant of Lead and Pro Lead.
    ///   - traits: The row's traits, for sizing and the row width.
    init(songId: String, badges: [SongInstrumentBadge], keyboard: Bool, traits: UITraitCollection) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let accessibilitySize = UKFont.isAccessibilitySize(traits)
        let side = min(max(UKFont.scaled(34, relativeTo: .body, traits: traits), accessibilitySize ? 48 : 34), 64)
        let perRow = max(1, min(badges.count, traits.horizontalSizeClass == .regular ? 9 : 5))
        let rowCount = max(1, (badges.count + perRow - 1) / perRow)
        let base = badges.count / rowCount
        let extra = badges.count % rowCount
        var start = 0
        let rows = UIStackView()
        rows.axis = .vertical
        rows.spacing = 4
        rows.alignment = .trailing
        for row in 0..<rowCount {
            let end = start + base + (row < extra ? 1 : 0)
            let line = UIStackView(arrangedSubviews: badges[start..<end].map { Self.chip($0, keyboard: keyboard, side: side) })
            line.spacing = 4
            rows.addArrangedSubview(line)
            start = end
        }
        rows.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rows)
        rows.ukPin(to: self)
        isAccessibilityElement = true
        accessibilityLabel = badges.map(\.announcement).joined(separator: "; ")
        accessibilityIdentifier = "fst.songs.instrument-status.\(songId)"
        setContentHuggingPriority(.required, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private static func chip(_ badge: SongInstrumentBadge, keyboard: Bool, side: CGFloat) -> UIView {
        let usesKeys = keyboard && (badge.instrument == .lead || badge.instrument == .proLead)
        let circle = UIView()
        circle.translatesAutoresizingMaskIntoConstraints = false
        circle.layer.cornerRadius = side / 2
        circle.layer.borderWidth = 2
        let (fill, stroke) = colors(badge.status)
        circle.backgroundColor = fill
        circle.layer.borderColor = stroke.cgColor
        let icon = UKInstrumentIconView(badge.instrument, keyboard: usesKeys, size: side * 0.7, hidesFromAccessibility: true)
        circle.addSubview(icon)
        NSLayoutConstraint.activate([
            circle.widthAnchor.constraint(equalToConstant: side), circle.heightAnchor.constraint(equalToConstant: side),
            icon.centerXAnchor.constraint(equalTo: circle.centerXAnchor), icon.centerYAnchor.constraint(equalTo: circle.centerYAnchor),
        ])
        return circle
    }

    private static func colors(_ status: SongInstrumentStatus) -> (UIColor, UIColor) {
        switch status {
        case .fullCombo: (BrandUIColors.gold, BrandUIColors.goldStroke)
        case .scored: (BrandUIColors.statusGreen, BrandUIColors.statusGreenStroke)
        case .noScore: (BrandUIColors.statusRed, BrandUIColors.statusRedStroke)
        case .inconsistentFullCombo: (BrandUIColors.statusAmber, BrandUIColors.statusAmberStroke)
        case .unavailable: (BrandUIColors.surfaceMuted, BrandUIColors.textDisabled)
        }
    }
}

// MARK: - Song row

/// One flat row inside a category's material card (``SuggestionSongRowView``): album art,
/// title and "artist · year", then the category's metadata. On a compact width the metadata
/// wraps to a right-aligned second line (web `twoRow`). One button element opening the song;
/// a `UIButton`, so XCUITest lists its title and subtitle as the row's static texts (#710),
/// as it does for ``UKSongLeaderboardEntryRowView``.
final class UKSuggestionSongRowView: UIButton {
    enum Presentation {
        case live
        case guide(allowsArtwork: Bool)

        var isGuide: Bool {
            if case .guide = self { return true }
            return false
        }

        var allowsArtwork: Bool {
            if case let .guide(allowsArtwork) = self { return allowsArtwork }
            return true
        }
    }

    private var item: SuggestionSongItem
    private let session: FestivalSession
    private var categoryKey: String
    private var categoryInstrument: Instrument?
    private var currentSeason: Int?
    private var visibleInstruments: Set<Instrument>
    private var scoresBySong: [String: [Instrument: PlayerScore]]?
    private let presentation: Presentation
    private var defersArtwork: Bool
    private let guideRegularWidth: Bool?
    private let guideRowWidth: CGFloat?
    private let guideIdentifierPrefix: String?
    private weak var artwork: UKArtworkTileView?
    private let contentInsets: NSDirectionalEdgeInsets
    private var content: UIView?
    private typealias Info = (art: UKArtworkTileView, title: UKRowLabel, artist: UKRowLabel)
    private var compactInfo: Info?
    private var compactMetadata: UIView?
    private var metaSize: CGSize = .zero
    private var stacksMetadata = false
    private var spokenMetadata: [String] = []
    /// Whether this row owns the compact hand-laid hierarchy with a width-independent height.
    var hasCompactIntrinsicHeight: Bool { compactInfo != nil }
    static let artworkSide: CGFloat = 44
    private static let labelSpacing: CGFloat = 2
    private static let inlineSpacing: CGFloat = 12
    private static let stackedSpacing: CGFloat = 6
    /// Called when pressed.
    var onSelect: (() -> Void)?

    /// Creates the row.
    ///
    /// - Parameters:
    ///   - item: The suggestion.
    ///   - session: The session (artwork caches, the player's scores).
    ///   - categoryKey: The category's key, choosing the metadata layout.
    ///   - categoryInstrument: The category's own instrument.
    ///   - currentSeason: Effective current season, highlighted on season pills.
    ///   - visibleInstruments: Settings-visible charts for the status chips.
    ///   - presentation: A live row, or an inert guide illustration with gated art.
    ///   - contentInsets: Card seam padding around the row's content.
    ///   - defersArtwork: Wait for the containing batch to expose the card before loading its cover.
    init(
        item: SuggestionSongItem, session: FestivalSession, categoryKey: String, categoryInstrument: Instrument?,
        currentSeason: Int?, visibleInstruments: Set<Instrument>,
        scoresBySong: [String: [Instrument: PlayerScore]]? = nil,
        presentation: Presentation = .live,
        contentInsets: NSDirectionalEdgeInsets = .zero, defersArtwork: Bool = false,
        guideRegularWidth: Bool? = nil, guideRowWidth: CGFloat? = nil,
        guideIdentifierPrefix: String? = nil
    ) {
        self.item = item
        self.session = session
        self.categoryKey = categoryKey
        self.categoryInstrument = categoryInstrument
        self.currentSeason = currentSeason
        self.visibleInstruments = visibleInstruments
        self.scoresBySong = scoresBySong
        self.presentation = presentation
        self.defersArtwork = defersArtwork
        self.guideRegularWidth = guideRegularWidth
        self.guideRowWidth = guideRowWidth
        self.guideIdentifierPrefix = guideIdentifierPrefix
        self.contentInsets = contentInsets
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        if presentation.isGuide {
            accessibilityIdentifier = guideIdentifierPrefix
            accessibilityElementsHidden = true
            isUserInteractionEnabled = false
        } else {
            accessibilityIdentifier = "fst.suggestions.row.\(item.id)"
            accessibilityTraits = .button
            isAccessibilityElement = true
            addAction(UIAction { [weak self] _ in self?.onSelect?() }, for: .touchUpInside)
        }
        rebuild()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitHorizontalSizeClass.self]) { (self: UKSuggestionSongRowView, _) in
            self.rebuild()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.6 : 1 } }

    private var layout: SuggestionRowLayout { SuggestionRowLayout.forCategory(categoryKey) }
    private var rowInstrument: Instrument? { item.instrument ?? categoryInstrument }
    private var showsStars: Bool { SuggestionRowLayout.showsStars(categoryKey: categoryKey) && (item.stars ?? 0) > 0 }

    private var subtitle: String {
        [item.song.artist, item.song.year.map(String.init)].compactMap { $0 }.joined(separator: " \u{00B7} ")
    }

    private func rebuild() {
        content?.removeFromSuperview()
        content = nil
        if let compactInfo {
            [compactInfo.art, compactInfo.title, compactInfo.artist].forEach { $0.removeFromSuperview() }
            compactMetadata?.removeFromSuperview()
            self.compactInfo = nil
            compactMetadata = nil
        }
        invalidateIntrinsicContentSize()
        let accessibilitySize = UKFont.isAccessibilitySize(traitCollection)
        let (metadata, spoken) = makeMetadata()
        if let guideIdentifierPrefix {
            metadata?.accessibilityIdentifier = "\(guideIdentifierPrefix).badge"
        }
        spokenMetadata = spoken
        let regularWidth = guideRegularWidth ?? (traitCollection.horizontalSizeClass == .regular)
        let guideWidth = max(0, guideRowWidth ?? bounds.width)
        let stacked = presentation.isGuide
            ? guideWidth > 0 && layout.stacksGuideMetadata(
                rowWidth: Double(guideWidth),
                badgeWidth: Double(metadata?.systemLayoutSizeFitting(
                    UIView.layoutFittingCompressedSize
                ).width ?? 0),
                accessibilitySize: accessibilitySize, showsStars: showsStars
            )
            : layout.stacksMetadata(
                regularWidth: regularWidth,
                accessibilitySize: accessibilitySize,
                showsStars: showsStars
            )
        defer {
            ukFlattenAccessibility()
            if !presentation.isGuide {
                accessibilityLabel = ([item.song.title, subtitle] + spoken).filter { !$0.isEmpty }.joined(separator: ", ")
            }
        }
        if !presentation.isGuide, !accessibilitySize, layout != .rival, layout != .instrumentChips {
            let info = makeInfo()
            compactInfo = info
            compactMetadata = metadata
            metaSize = metadata?.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize) ?? .zero
            stacksMetadata = metadata != nil && stacked
            for view in ([info.art, info.title, info.artist] as [UIView]) + [metadata].compactMap({ $0 }) {
                view.translatesAutoresizingMaskIntoConstraints = true
                view.isUserInteractionEnabled = false
                addSubview(view)
            }
            setNeedsLayout()
            return
        }
        let info = songInfo()
        let root: UIStackView
        if stacked, let metadata {
            root = UIStackView(arrangedSubviews: [info, metadata])
            root.axis = .vertical
            root.spacing = Self.stackedSpacing
            root.alignment = .trailing
            info.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        } else {
            root = UIStackView(arrangedSubviews: [info] + (metadata.map { [$0] } ?? []))
            root.axis = .horizontal
            root.spacing = Self.inlineSpacing
            root.alignment = .center
        }
        root.isUserInteractionEnabled = false
        root.translatesAutoresizingMaskIntoConstraints = false
        addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: leadingAnchor, constant: contentInsets.leading),
            root.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -contentInsets.trailing),
            root.topAnchor.constraint(equalTo: topAnchor, constant: contentInsets.top),
            root.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -contentInsets.bottom),
        ])
        content = root
    }

    private enum CompactMetadata: Equatable {
        case hidden, accuracy(Double?), season(Int?, current: Bool), percentile(String?, Instrument?), single(Int?, Instrument?)
    }

    private var compactMetadataValue: CompactMetadata? {
        switch layout {
        case .hidden: .hidden
        case .unfcAccuracy: .accuracy(SuggestionRowLayout.unfcAccuracy(percent: item.percent))
        case .season: .season(seasonAchieved, current: seasonAchieved == currentSeason)
        case .percentile: .percentile(item.percentileDisplay, rowInstrument)
        case .singleInstrument: .single(showsStars ? item.stars : nil, rowInstrument)
        case .rival, .instrumentChips: nil
        }
    }

    /// Rebinds one collection slot in place. The owning cell assigns the new navigation action.
    func bind(_ next: SuggestionSongItem, key: String, season: Int?, instruments: Set<Instrument>,
              scoresBySong: [String: [Instrument: PlayerScore]]? = nil) {
        let previous = compactMetadataValue
        item = next
        categoryKey = key
        categoryInstrument = SuggestionRowLayout.categoryInstrument(key)
        currentSeason = season
        visibleInstruments = instruments
        self.scoresBySong = scoresBySong
        accessibilityIdentifier = "fst.suggestions.row.\(next.id)"
        guard let info = compactInfo, let value = compactMetadataValue,
              !UKFont.isAccessibilitySize(traitCollection) else { rebuild(); return }
        info.title.text = next.song.title
        info.artist.text = subtitle
        info.art.configure(raw: next.song.albumArt, session: session)
        if previous != value {
            compactMetadata?.removeFromSuperview()
            let (metadata, spoken) = makeMetadata()
            compactMetadata = metadata
            spokenMetadata = spoken
            metaSize = metadata?.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize) ?? .zero
            if let metadata {
                metadata.translatesAutoresizingMaskIntoConstraints = true
                metadata.isUserInteractionEnabled = false
                addSubview(metadata)
                metadata.isAccessibilityElement = false
                metadata.ukFlattenAccessibility()
            }
        }
        if let pill = compactMetadata as? UKSuggestionMetadataPill {
            let kind: SongMetadataKind = layout == .season ? .season : .accuracy
            pill.accessibilityIdentifier = "fst.songs.metadata.\(kind.rawValue).\(next.song.songId)"
        }
        stacksMetadata = compactMetadata != nil && layout.stacksMetadata(
            regularWidth: traitCollection.horizontalSizeClass == .regular, accessibilitySize: false, showsStars: showsStars
        )
        accessibilityLabel = ([next.song.title, subtitle] + spokenMetadata).filter { !$0.isEmpty }.joined(separator: ", ")
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    private func songInfo() -> UIView {
        if presentation.isGuide, item.song.isFirstRunPlaceholder {
            let tile = UIView()
            tile.translatesAutoresizingMaskIntoConstraints = false
            tile.backgroundColor = BrandUIColors.surfaceMuted
            tile.layer.cornerRadius = 8
            tile.layer.cornerCurve = .continuous
            NSLayoutConstraint.activate([
                tile.widthAnchor.constraint(equalToConstant: Self.artworkSide),
                tile.heightAnchor.constraint(equalToConstant: Self.artworkSide),
            ])
            let bars = UIStackView(arrangedSubviews: [Self.redaction(width: 120, height: 11), Self.redaction(width: 78, height: 9)])
            bars.axis = .vertical
            bars.spacing = 5
            bars.alignment = .leading
            let row = UIStackView(arrangedSubviews: [tile, bars, UIView()])
            row.spacing = 12
            row.alignment = .center
            return row
        }
        let (art, title, artist) = makeInfo()
        let column = UIStackView(arrangedSubviews: [title, artist])
        column.axis = .vertical
        column.spacing = Self.labelSpacing
        let row = UIStackView(arrangedSubviews: [art, column])
        row.spacing = Self.inlineSpacing
        row.alignment = .center
        return row
    }

    private func makeInfo() -> Info {
        let art = UKArtworkTileView(size: Self.artworkSide)
        artwork = art
        if !defersArtwork { art.configure(raw: presentation.allowsArtwork ? item.song.albumArt : nil, session: session) }
        return (art, UKRowLabel(item.song.title, font: UKFont.font(.subheadline, weight: .semibold)),
                UKRowLabel(subtitle, font: UKFont.font(.caption1)))
    }

    /// Performs the row's normal cached-or-async cover lookup on the first visible frame.
    func beginDeferredArtwork() {
        guard defersArtwork else { return }
        defersArtwork = false
        artwork?.configure(raw: presentation.allowsArtwork ? item.song.albumArt : nil, session: session)
    }

    override var intrinsicContentSize: CGSize {
        guard let info = compactInfo else { return super.intrinsicContentSize }
        let textHeight = info.title.intrinsicContentSize.height + Self.labelSpacing + info.artist.intrinsicContentSize.height
        let line = max(Self.artworkSide, textHeight)
        let body = stacksMetadata ? line + Self.stackedSpacing + metaSize.height : max(line, metaSize.height)
        return CGSize(width: UIView.noIntrinsicMetric, height: contentInsets.top + body + contentInsets.bottom)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let info = compactInfo else { return }
        let leading = contentInsets.leading
        let trailing = bounds.width - contentInsets.trailing
        let stackSpace = stacksMetadata ? metaSize.height + Self.stackedSpacing : 0
        let center = (bounds.height + contentInsets.top - contentInsets.bottom - stackSpace) / 2
        let titleHeight = info.title.intrinsicContentSize.height
        let artistHeight = info.artist.intrinsicContentSize.height
        let y = center - (titleHeight + Self.labelSpacing + artistHeight) / 2
        let start = leading + Self.artworkSide + Self.inlineSpacing
        let width = max(0, trailing - start - (compactMetadata == nil || stacksMetadata ? 0 : Self.inlineSpacing + metaSize.width))
        func frame(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
            CGRect(x: effectiveUserInterfaceLayoutDirection == .rightToLeft ? bounds.width - x - w : x, y: y, width: w, height: h)
        }
        info.art.frame = frame(leading, center - Self.artworkSide / 2, Self.artworkSide, Self.artworkSide)
        info.title.frame = frame(start, y, width, titleHeight)
        info.artist.frame = frame(start, y + titleHeight + Self.labelSpacing, width, artistHeight)
        let metaY = stacksMetadata ? bounds.height - contentInsets.bottom - metaSize.height : center - metaSize.height / 2
        compactMetadata?.frame = frame(trailing - metaSize.width, metaY, metaSize.width, metaSize.height)
    }

    private static func redaction(width: CGFloat, height: CGFloat) -> UIView {
        let bar = UIView()
        bar.backgroundColor = BrandUIColors.surfaceMuted
        bar.layer.cornerRadius = height / 2
        bar.translatesAutoresizingMaskIntoConstraints = false
        let preferredWidth = bar.widthAnchor.constraint(equalToConstant: width)
        preferredWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([preferredWidth, bar.heightAnchor.constraint(equalToConstant: height)])
        return bar
    }

    /// The category's metadata view and the words it adds to the row's spoken label.
    private func makeMetadata() -> (UIView?, [String]) {
        let songId = item.song.songId
        switch layout {
        case .hidden:
            return (nil, [])
        case .rival:
            var views: [UIView] = []
            var spoken: [String] = []
            let showsRivalName = SuggestionRowLayout.showsRivalName(categoryKey: categoryKey)
            if showsRivalName, let rivalName = item.rivalName {
                views.append(rivalBadge(rivalName))
                spoken.append(rivalName)
            }
            if let delta = item.rivalRankDelta, delta != 0 {
                let label = UKLabel(delta > 0 ? "+\(delta)" : "\(delta)", style: .footnote, weight: .bold, monospacedDigit: true, color: UKRivalStatusPill.readable(delta > 0 ? BrandUIColors.statusGreen : BrandUIColors.statusRed), lines: 1)
                label.setContentHuggingPriority(.required, for: .horizontal)
                views.append(label)
                spoken.append(SuggestionRowLayout.rivalDeltaAccessibilityLabel(delta: delta, rivalName: showsRivalName ? nil : item.rivalName))
            }
            if let icon = instrumentIcon() { views.append(icon); spoken.append(rowInstrument?.label ?? "") }
            return (row(views), spoken)
        case .unfcAccuracy:
            guard let accuracy = SuggestionRowLayout.unfcAccuracy(percent: item.percent) else { return (nil, []) }
            let field = SongMetadataField.accuracy(accuracy, fullCombo: false, percentageVisible: true, tint: try? ScoreFormatting.accuracyTint(accuracy))
            return (UKSuggestionMetadataPill(field: field, songId: songId), [field.announcement])
        case .season:
            guard let season = seasonAchieved, season > 0 else { return (nil, []) }
            let field = SongMetadataField.season(season, current: season == currentSeason)
            return (UKSuggestionMetadataPill(field: field, songId: songId), [field.announcement])
        case .percentile:
            var views: [UIView] = []
            var spoken: [String] = []
            if let display = item.percentileDisplay {
                let field = SongMetadataField.percentile(display, tier: Self.tier(display))
                let pill = UKSongMetadataFieldView(field: field, traits: traitCollection)
                pill.setContentHuggingPriority(.required, for: .horizontal)
                pill.setContentCompressionResistancePriority(.required, for: .horizontal)
                views.append(pill)
                spoken.append(field.announcement)
            }
            if let icon = instrumentIcon() { views.append(icon); spoken.append(rowInstrument?.label ?? "") }
            return (row(views), spoken)
        case .singleInstrument:
            var views: [UIView] = []
            var spoken: [String] = []
            if showsStars, let stars = item.stars {
                let rating = UKStarRatingView(stars: stars, size: 18)
                rating.accessibilityLabel = stars >= 6 ? "5 gold stars" : "\(stars) stars"
                views.append(rating)
                spoken.append(rating.accessibilityLabel ?? "")
            }
            if let icon = instrumentIcon() { views.append(icon); spoken.append(rowInstrument?.label ?? "") }
            return (row(views), spoken)
        case .instrumentChips:
            let badges = SongInstrumentStatusPolicy.badges(
                for: item.song, visibleInstruments: visibleInstruments,
                scores: presentation.isGuide ? [:] : songScores
            )
            let chips = UKSuggestionStatusChips(songId: songId, badges: badges, keyboard: item.song.usesKeyboardIcon, traits: traitCollection)
            return (chips, [badges.map(\.announcement).joined(separator: "; ")])
        }
    }

    private func row(_ views: [UIView]) -> UIView? {
        guard !views.isEmpty else { return nil }
        let stack = UIStackView(arrangedSubviews: views)
        stack.spacing = 8
        stack.alignment = .center
        stack.setContentHuggingPriority(.required, for: .horizontal)
        stack.setContentCompressionResistancePriority(.required, for: .horizontal)
        return stack
    }

    private func instrumentIcon() -> UIView? {
        guard let rowInstrument else { return nil }
        return UKInstrumentIconView(rowInstrument, size: 28)
    }

    private var songScores: [Instrument: PlayerScore] {
        if let scoresBySong { return scoresBySong[item.song.songId] ?? [:] }
        guard session.hasCurrentPlayerScores(
            forCatalogue: session.committedCatalogPayload?.observedPublicationId ?? session.publicationId
        ) else { return [:] }
        return session.selectedPlayerScores[item.song.songId] ?? [:]
    }

    private var seasonAchieved: Int? {
        guard !presentation.isGuide else { return nil }
        let scores = songScores
        if let rowInstrument { return scores[rowInstrument]?.season }
        return scores.values.compactMap(\.season).max()
    }

    /// Web `PercentilePill` auto tier: gold italic for Top 1%, gold for Top 5%.
    static func tier(_ display: String) -> SongPercentileTier {
        SuggestionSongRowView.tier(display)
    }

    /// A rival category's badge: the full name in a tail-truncating blue capsule.
    private func rivalBadge(_ name: String) -> UIView {
        let blue = UIColor(red: 66 / 255, green: 133 / 255, blue: 244 / 255, alpha: 1)
        let label = UKRowLabel(name, font: UKFont.font(.caption2, weight: .semibold), color: blue)
        let holder = UIView()
        holder.backgroundColor = blue.withAlphaComponent(0.2)
        holder.layer.cornerRadius = 8
        holder.layer.cornerCurve = .continuous
        holder.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: 8), label.trailingAnchor.constraint(equalTo: holder.trailingAnchor, constant: -8),
            label.topAnchor.constraint(equalTo: holder.topAnchor, constant: 4), label.bottomAnchor.constraint(equalTo: holder.bottomAnchor, constant: -4),
        ])
        holder.setContentHuggingPriority(.defaultLow, for: .horizontal)
        holder.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return holder
    }
}

// MARK: - Category card

/// One ``SuggestionCategory`` as a titled material card (``SuggestionCategoryCardView``):
/// the title, description and (for a single-instrument category) its instrument icon above
/// the card, the song rows flat inside it.
final class UKSuggestionCardView: UIView {
    private var deferredRows: [UKSuggestionSongRowView] = []

    /// A compact batch may mount a real card before its cover images are needed.
    func beginDeferredArtwork() {
        for row in deferredRows { row.beginDeferredArtwork() }
        deferredRows.removeAll()
    }

    /// One actual cell measurement belongs to this immutable category; stale widths
    /// and traits never share a fit, and accessibility text always measures afresh.
    var measuredCell: (width: CGFloat, traits: UITraitCollection, height: CGFloat)?

    /// The flow layout and the first mounted batch use the same actual fit, not two layout solves.
    func fittedHeight(at width: CGFloat, traits: UITraitCollection) -> CGFloat {
        let standard = !traits.preferredContentSizeCategory.isAccessibilityCategory
        if standard, let fit = measuredCell, fit.width == width, fit.traits == traits { return fit.height }
        let height = UKSelfSizing.fittingHeight(of: self, width: width)
        if standard { measuredCell = (width, traits, height) }
        return height
    }
    /// Vertical breathing room between a Suggestions row and its material card edge.
    static let rowVerticalInset: CGFloat = 10
    private static let rowHorizontalInset: CGFloat = 16
    static var rowInsets: NSDirectionalEdgeInsets {
        .init(top: rowVerticalInset, leading: rowHorizontalInset, bottom: rowVerticalInset, trailing: rowHorizontalInset)
    }

    /// Creates the card.
    ///
    /// - Parameters:
    ///   - category: The category.
    ///   - context: The page's context (session, navigation).
    ///   - currentSeason: Effective current season.
    ///   - visibleInstruments: Settings-visible charts.
    ///   - defersArtwork: Keep the real rows without starting offscreen demand loads.
    convenience init(
        category: SuggestionCategory, context: UKContext, currentSeason: Int?,
        visibleInstruments: Set<Instrument>,
        scoresBySong: [String: [Instrument: PlayerScore]]? = nil,
        defersArtwork: Bool = false
    ) {
        self.init(
            category: category, session: context.session, currentSeason: currentSeason,
            visibleInstruments: visibleInstruments, scoresBySong: scoresBySong,
            defersArtwork: defersArtwork
        ) { [weak navigator = context.navigator] song in
            navigator?.push(.songDetail(song))
        }
    }

    /// Creates the card's shared layout without attaching application routes in a guide.
    ///
    /// - Parameters:
    ///   - category: The category.
    ///   - session: The shared artwork caches.
    ///   - currentSeason: Effective current season; omitted for sample data.
    ///   - visibleInstruments: Charts used to lay out the status chips.
    ///   - presentation: Live rows or decorative guide illustrations.
    ///   - defersArtwork: Whether the containing batch starts cover loading on visibility.
    ///   - onSelect: Live navigation action.
    init(
        category: SuggestionCategory, session: FestivalSession, currentSeason: Int? = nil,
        visibleInstruments: Set<Instrument> = Set(Instrument.allCases),
        scoresBySong: [String: [Instrument: PlayerScore]]? = nil,
        presentation: UKSuggestionSongRowView.Presentation = .live, defersArtwork: Bool = false,
        guideRegularWidth: Bool? = nil, guideRowWidth: CGFloat? = nil,
        guideIdentifierPrefix: String? = nil, onSelect: ((Song) -> Void)? = nil
    ) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        accessibilityIdentifier = guideIdentifierPrefix
        if let guideRegularWidth {
            traitOverrides.horizontalSizeClass = guideRegularWidth ? .regular : .compact
        }
        let categoryInstrument = SuggestionRowLayout.categoryInstrument(category.key)
        let top = Self.makeHeading(for: category, identifierPrefix: guideIdentifierPrefix)
        let topHolder = UIView()
        topHolder.accessibilityIdentifier = guideIdentifierPrefix.map { "\($0).heading" }
        top.translatesAutoresizingMaskIntoConstraints = false
        topHolder.addSubview(top)
        NSLayoutConstraint.activate([
            top.leadingAnchor.constraint(equalTo: topHolder.leadingAnchor, constant: 4), top.trailingAnchor.constraint(equalTo: topHolder.trailingAnchor, constant: -4),
            top.topAnchor.constraint(equalTo: topHolder.topAnchor), top.bottomAnchor.constraint(equalTo: topHolder.bottomAnchor),
        ])
        let group = UKGroupSectionView(rows: .flush(separatorInset: FestivalGroupRows.padded.separatorInset))
        group.setRows(category.songs.enumerated().map { index, item in
            let row = UKSuggestionSongRowView(
                item: item, session: session, categoryKey: category.key, categoryInstrument: categoryInstrument,
                currentSeason: currentSeason, visibleInstruments: visibleInstruments,
                scoresBySong: scoresBySong, presentation: presentation,
                contentInsets: Self.rowInsets, defersArtwork: defersArtwork,
                guideRegularWidth: guideRegularWidth, guideRowWidth: guideRowWidth,
                guideIdentifierPrefix: guideIdentifierPrefix.map { "\($0).row.\(index)" }
            )
            if defersArtwork { deferredRows.append(row) }
            if let onSelect { row.onSelect = { onSelect(item.song) } }
            return row
        })
        let stack = UIStackView(arrangedSubviews: [topHolder, group])
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        stack.ukPin(to: self)
        if presentation.isGuide {
            accessibilityElementsHidden = true
            isUserInteractionEnabled = false
        } else {
            accessibilityIdentifier = "fst.suggestions.category.\(category.key)"
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The same heading and icon appear on a full category card and above its independently recycled rows.
    static func makeHeading(
        for category: SuggestionCategory, identifierPrefix: String? = nil
    ) -> UIStackView {
        let header = UKSectionHeaderView(category.title, subtitle: category.description)
        let stack = UIStackView(arrangedSubviews: [header])
        stack.spacing = 12
        stack.alignment = .top
        if let instrument = SuggestionRowLayout.categoryInstrument(category.key) {
            let icon = UKInstrumentIconView(instrument, size: 36, hidesFromAccessibility: true)
            icon.accessibilityIdentifier = identifierPrefix.map { "\($0).icon" }
            stack.addArrangedSubview(icon)
        }
        return stack
    }
}
#endif
