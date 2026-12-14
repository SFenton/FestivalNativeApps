#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Row inputs

/// Everything one Songs (or Item Shop) row draws from: the SwiftUI row's initializer, as a value.
struct UKSongRowInput {
    var song: Song
    var instrument: Instrument?
    var session: FestivalSession
    var highContrast = false
    var shopHighlight: ShopHighlight?
    var inShop = false
    var profileChart: Instrument?
    var catalogueObservation: Int?
    var metadata = SongMetadataVisibility()
    var fieldOrder = MetadataField.defaultSongRowOrder
    var sortMode: SongSortMode = .title
    var invalidScoreLeeway: Double?
    var overThresholdCharts: Set<Instrument> = []
    var showInstrumentIcons = true
    var visibleInstruments = Set(Instrument.allCases)
    var currentSeason: Int?
    var shopOffer: SongRowShopOffer?
    var allowsProfilePanel = false
    var profilePanelFoldBand: HingeBand?
    var allowsArtwork = true
    var showsProfile = true

    /// The shared decisions for this row.
    @MainActor var presentation: SongRowPresentation {
        SongRowPresentation(
            song: song, instrument: instrument, session: session, profileChart: profileChart,
            catalogueObservation: catalogueObservation, metadata: metadata, invalidScoreLeeway: invalidScoreLeeway,
            overThresholdCharts: overThresholdCharts, showInstrumentIcons: showInstrumentIcons,
            visibleInstruments: visibleInstruments, currentSeason: currentSeason, isShopRow: shopOffer != nil,
            fieldOrder: fieldOrder, sortMode: sortMode, showsProfile: showsProfile
        )
    }
}

// MARK: - Title and subtitle

/// The row's title and "artist · year · duration" lines: tail-truncating labels that
/// wrap at accessibility sizes without rasterizing row text.
final class UKSongInfoView: UIView {
    private static let fallbackMeasurementWidth: CGFloat = 160

    private let titleLabel = UKRowLabel(font: UKFont.font(.headline))
    private let subtitleLabel = UKRowLabel(font: UKFont.font(.subheadline))
    private var wraps = false
    private var displayScale: CGFloat = 1
    private let lineSpacing: CGFloat = 4
    private var fontRefresh: UKFontRefresh?
    private var lastLayoutWidth: CGFloat?

    override init(frame: CGRect) {
        super.init(frame: frame)
        for label in [titleLabel, subtitleLabel] {
            label.isAccessibilityElement = false
            addSubview(label)
        }
        applyFonts()
        isAccessibilityElement = false
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .vertical)
        fontRefresh = UKFontRefresh(self) { [weak self] in self?.applyFonts() }
    }

    private func applyFonts() {
        titleLabel.font = UKFont.font(.headline)
        subtitleLabel.font = UKFont.font(.subheadline)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Sets the lines and their sizing on the destination display.
    func configure(title: String, subtitle: String, wraps: Bool, displayScale: CGFloat) {
        self.wraps = wraps
        self.displayScale = max(1, displayScale)
        titleLabel.text = title
        subtitleLabel.text = subtitle
        titleLabel.useWrappingForLayout(wraps)
        subtitleLabel.useWrappingForLayout(wraps)
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    /// The measured minimum height for a title and subtitle at the supplied text traits.
    ///
    /// - Parameters:
    ///   - width: Available text width.
    ///   - wraps: Whether the lines participate in wrapping layouts.
    ///   - traits: Dynamic Type and display-scale traits used for measurement.
    /// - Returns: The pixel-rounded two-line height.
    static func fittingHeight(
        width: CGFloat, wraps: Bool, traits: UITraitCollection
    ) -> CGFloat {
        _ = width
        _ = wraps
        var height: CGFloat = 0
        traits.performAsCurrent {
            let scale = max(1, traits.displayScale)
            let title = ceil(UKFont.font(.headline).lineHeight * scale) / scale
            let subtitle = ceil(UKFont.font(.subheadline).lineHeight * scale) / scale
            height = title + 4 + subtitle
        }
        return height
    }

    /// The rendered height at `width`.
    ///
    /// - Parameter width: Available text width.
    /// - Returns: The title and subtitle height, including their vertical spacing.
    func height(forWidth width: CGFloat) -> CGFloat {
        let fittingWidth = width > 0 ? width : Self.fallbackMeasurementWidth
        return lineHeight(of: titleLabel, forWidth: fittingWidth)
            + lineSpacing
            + lineHeight(of: subtitleLabel, forWidth: fittingWidth)
    }

    private func lineHeight(of label: UILabel, forWidth width: CGFloat) -> CGFloat {
        if wraps {
            return ceil(label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        }
        return ceil(label.font.lineHeight * displayScale) / displayScale
    }

    override var intrinsicContentSize: CGSize {
        CGSize(
            width: UIView.noIntrinsicMetric,
            height: height(forWidth: lastLayoutWidth ?? bounds.width)
        )
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        CGSize(width: size.width, height: height(forWidth: size.width))
    }

    override func systemLayoutSizeFitting(
        _ targetSize: CGSize,
        withHorizontalFittingPriority horizontalFittingPriority: UILayoutPriority,
        verticalFittingPriority: UILayoutPriority
    ) -> CGSize {
        CGSize(width: targetSize.width, height: height(forWidth: targetSize.width))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width
        if width > 0,
           lastLayoutWidth == nil || abs((lastLayoutWidth ?? 0) - width) > 0.5 {
            lastLayoutWidth = width
            invalidateIntrinsicContentSize()
        }
        let titleHeight = lineHeight(of: titleLabel, forWidth: width)
        let subtitleHeight = lineHeight(of: subtitleLabel, forWidth: width)
        let titleFrame = CGRect(x: 0, y: 0, width: width, height: titleHeight)
        let subtitleFrame = CGRect(x: 0, y: titleHeight + lineSpacing, width: width, height: subtitleHeight)
        titleLabel.frame = titleFrame
        subtitleLabel.frame = subtitleFrame
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        let traitsChanged =
            previousTraitCollection?.preferredContentSizeCategory
                != traitCollection.preferredContentSizeCategory
            || previousTraitCollection?.legibilityWeight != traitCollection.legibilityWeight
        guard traitsChanged else { return }
        traitCollection.performAsCurrent(applyFonts)
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    #if DEBUG
    var debugLabels: [UKRowLabel] {
        [titleLabel, subtitleLabel]
    }
    #endif
}

// MARK: - Row view

/// The Songs/Shop row's content, laid out by hand inside the card (the port's counterpart of
/// ``SongRowView``): art, title lines, profile content, Shop icons and the wide-row profile
/// panel. Measuring and placing share one plan, so a self-sizing cell costs no Auto Layout.
final class UKSongRowView: UIView {
    /// Illustrative guide content only; no selected-player state or saved visual order.
    enum GuideExample {
        /// A plain catalogue row: art, title and `artist · year` only.
        case plainSong
        case instrumentIcons([SongInstrumentBadge])
        case metadata(score: Int, fields: [SongMetadataField])
        /// A live, publication-matched Shop row; the badge only claims true offer data.
        case shopBadge(inShop: Bool, highlight: ShopHighlight?)
    }

    /// Horizontal padding inside the card.
    static let padH: CGFloat = 12
    /// Vertical padding inside the card.
    static let padV: CGFloat = 10
    private static let artSize: CGFloat = 44
    private static let gap: CGFloat = 12

    private let art = UKArtworkTileView(size: 44)
    private let info = UKSongInfoView()
    private let chartLabel = UILabel()
    private let statusLabel = UILabel()
    private let statusSymbol = UIImageView()
    private var dynamicViews: [UIView] = []
    private var reusableDynamicViews: [UIView] = []
    private var reusableGlyph: UIImageView?
    private var reusableBag: UIImageView?
    private var reusableLeaving: UIImageView?
    private var reusableChevron: UIImageView?
    private var reusableMarker: UIView?
    private var reusableBagSlot: UIView?
    private var rebuiltStructure = false
    private(set) var input: UKSongRowInput?
    private var plan: Plan?
    private var pieces: Pieces = Pieces()
    private var isAX = false
    /// The traits the row lays out for: the collection view's, since a cell is configured before it is attached.
    private var layoutTraits = UITraitCollection.current

    /// What the current configuration put in the row, for layout and accessibility.
    private struct Pieces {
        var kind: Kind = .plain
        var presentation: SongRowPresentation?
        var chips: UKSongStatusChipsView?
        var flow: UKSongMetadataFlowView?
        var primary: UKSongMetadataFieldView?
        var glyph: UIImageView?
        var bag: UIImageView?
        var badge: UIView?
        var leaving: UIImageView?
        var chevron: UIImageView?
        var marker: UIView?
        var bagSlot: UIView?
        var panel: UKSongProfilePanelView?
        var panelTiles: [SongProfilePanelTile] = []
        var invalid: InvalidScoreWarning?
        var parts: [String] = []
        var statusText: String?
        var statusIdentifier: String?
        var chartCaption: String?
        var shopOffer: SongRowShopOffer?
    }

    private enum Kind { case plain, plainAX, structured, panel, shop, shopAX }

    private struct Plan {
        var width: CGFloat
        var height: CGFloat
        var frames: [(UIView, CGRect)]
    }

    /// The warning the invalid-score glyph explains, if the row drew one.
    var invalidWarning: InvalidScoreWarning? { pieces.invalid }
    /// The glyph's frame in the row's coordinates.
    var invalidGlyphFrame: CGRect? { pieces.glyph?.frame }
    /// The profile panel's tile frames in the row's coordinates.
    var panelCards: [(id: String, label: String, frame: CGRect)] {
        guard let panel = pieces.panel else { return [] }
        return zip(pieces.panelTiles, panel.cardFrames).map { ($0.id, $0.announcement, panel.convert($1, to: self)) }
    }
    /// The Item Shop bag action's slot in the row's coordinates.
    var bagSlotFrame: CGRect? { pieces.bagSlot?.frame }
    /// The words the combined row speaks, in reading order.
    var spokenParts: [String] { pieces.parts }
    #if DEBUG
    /// The row's title and subtitle labels.
    var debugInfoLabels: [UKRowLabel] { info.debugLabels }
    /// Whether this guide row is drawing the live Item Shop bag.
    var debugShowsShopBadge: Bool { pieces.bag != nil && pieces.bag?.isHidden == false }
    /// Whether this guide row is drawing the live Leaving Tomorrow clock.
    var debugShowsLeavingClock: Bool {
        pieces.leaving != nil && pieces.leaving?.isHidden == false
    }
    #endif

    override init(frame: CGRect) {
        super.init(frame: frame)
        chartLabel.font = UKFont.font(.caption1)
        statusLabel.font = UKFont.font(.footnote)
        for label in [chartLabel, statusLabel] {
            label.adjustsFontForContentSizeCategory = true
            label.textColor = BrandUIColors.textPrimary
            label.numberOfLines = 0
            label.isAccessibilityElement = false
        }
        statusLabel.adjustsFontForContentSizeCategory = false
        statusLabel.lineBreakMode = .byWordWrapping
        statusSymbol.contentMode = .center
        statusSymbol.isAccessibilityElement = false
        for view in [art, info, chartLabel, statusLabel, statusSymbol] { addSubview(view) }
        art.translatesAutoresizingMaskIntoConstraints = true
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: Configure

    /// Fills the row.
    ///
    /// - Parameters:
    ///   - input: The row's inputs.
    ///   - width: The row card's width (decides the wide split row).
    ///   - traits: The traits the row is rendered with.
    ///   - guideExample: Sample values for an inert guide; does not read player scores.
    func configure(
        _ input: UKSongRowInput, width: CGFloat, traits: UITraitCollection? = nil, guideExample: GuideExample? = nil
    ) {
        #if DEBUG
        let measurement = UIKitLayoutCostProbe.begin(.songRowConfigure)
        defer { UIKitLayoutCostProbe.end(measurement) }
        #endif
        rebuiltStructure = false
        self.input = input
        layoutTraits = traits ?? (window == nil ? layoutTraits : traitCollection)
        plan = nil
        reusableDynamicViews = dynamicViews
        dynamicViews = []
        defer { finishDynamicReuse() }
        for view in [reusableGlyph, reusableBag, reusableLeaving, reusableChevron,         reusableMarker, reusableBagSlot] {
            view?.isHidden = true
        }
        if #available(iOS 17.0, *) {
            reusableGlyph?.removeAllSymbolEffects()
        }
        pieces = Pieces()
        isAX = layoutTraits.preferredContentSizeCategory.isAccessibilityCategory
        let song = input.song
        refreshArtwork(input: input)
        chartLabel.isHidden = true
        statusLabel.isHidden = true
        statusSymbol.isHidden = true
        statusSymbol.image = nil
        if let guideExample {
            configureGuide(guideExample, song: song)
            setNeedsLayout()
            return
        }
        let presentation = input.presentation
        pieces.presentation = presentation
        info.configure(title: song.title, subtitle: presentation.subtitle, wraps: isAX, displayScale: layoutTraits.displayScale)
        pieces.invalid = presentation.invalidScoreWarning
        var parts = [song.title, presentation.subtitle]
        let traits = layoutTraits

        if let offer = input.shopOffer {
            pieces.kind = isAX ? .shopAX : .shop
            pieces.shopOffer = offer
            buildShopOffer(offer, song: song, parts: &parts)
        } else {
            let panel = Self.profilePanel(input: input, presentation: presentation, rowWidth: width - 2 * Self.padH, isAX: isAX)
            if let panel {
                pieces.kind = .panel
                pieces.panelTiles = panel.tiles
                let view = reuseDynamic(
                    {
                        UKSongProfilePanelView(
                            songId: song.songId, tiles: panel.tiles, arrangement: panel.arrangement,
                            keyboard: song.usesKeyboardIcon, highContrast: input.highContrast, traits: traits
                        )
                    },
                    if: {
                        $0.configure(
                            tiles: panel.tiles, arrangement: panel.arrangement,
                            keyboard: song.usesKeyboardIcon, highContrast: input.highContrast, traits: traits
                        )
                    }
                )
                pieces.panel = view
                if presentation.usesInstrumentChips { buildProfileContent(presentation, song: song, parts: &parts) }
                buildTrailing(input: input, presentation: presentation, song: song, parts: &parts)
            } else if let structured = presentation.structuredFields, case let .success(fields) = structured {
                pieces.kind = .structured
                if let chart = presentation.structuredScore?.chart, chart != .lead {
                    chartLabel.text = "\(chart.label) chart"
                    chartLabel.isHidden = false
                    pieces.chartCaption = "\(chart.label) chart"
                    parts.append("\(chart.label) chart")
                }
                if let primary = fields.first {
                    let view = reuseDynamic(
                        { UKSongMetadataFieldView(field: primary, traits: traits) },
                        if: { $0.configure(field: primary, traits: traits) }
                    )
                    pieces.primary = view
                    parts.append(primary.announcement)
                }
                if fields.count > 1 {
                    let rest = Array(fields.dropFirst())
                    let flow = reuseDynamic(
                        { UKSongMetadataFlowView(fields: rest, traits: traits, leading: false) },
                        if: { $0.configure(fields: rest, traits: traits) }
                    )
                    pieces.flow = flow
                    parts.append(contentsOf: rest.map(\.announcement))
                }
                buildGlyphAndShop(input: input, presentation: presentation, song: song, parts: &parts)
            } else {
                buildProfileContent(presentation, song: song, parts: &parts)
                pieces.kind = isAX && (presentation.usesInstrumentChips || !statusSymbol.isHidden) ? .plainAX : .plain
                buildTrailing(input: input, presentation: presentation, song: song, parts: &parts)
            }
        }
        pieces.parts = parts
        setNeedsLayout()
    }

    /// Retries the row's artwork without rebuilding its rendered hierarchy.
    ///
    /// - Parameter input: The row's current artwork and session inputs.
    func refreshArtwork(input: UKSongRowInput) {
        art.configure(raw: input.allowsArtwork ? input.song.albumArt : nil, session: input.session)
    }

    private func configureGuide(_ example: GuideExample, song: Song) {
        let year = song.year.flatMap { $0 > 0 ? String($0) : nil }
        let subtitle = [song.artist, year]
            .compactMap { $0 }.joined(separator: " · ")
        info.configure(title: song.title, subtitle: subtitle, wraps: isAX, displayScale: layoutTraits.displayScale)
        switch example {
        case .plainSong:
            pieces.kind = isAX ? .plainAX : .plain
        case let .instrumentIcons(badges):
            pieces.kind = isAX ? .plainAX : .plain
            let keyboard = song.usesKeyboardIcon
            let chips = reuseDynamic(
                { UKSongStatusChipsView(badges: badges, keyboard: keyboard, traits: layoutTraits) },
                if: { $0.configure(badges: badges, keyboard: keyboard, traits: layoutTraits) }
            )
            pieces.chips = chips
        case let .metadata(score, fields):
            pieces.kind = .structured
            let scoreField = SongMetadataField.score(score)
            let primary = reuseDynamic(
                { UKSongMetadataFieldView(field: scoreField, traits: layoutTraits) },
                if: { $0.configure(field: scoreField, traits: layoutTraits) }
            )
            let flow = reuseDynamic(
                { UKSongMetadataFlowView(fields: fields, traits: layoutTraits, leading: false) },
                if: { $0.configure(fields: fields, traits: layoutTraits) }
            )
            pieces.primary = primary
            pieces.flow = flow
        case let .shopBadge(inShop, highlight):
            pieces.kind = isAX ? .plainAX : .plain
            var parts = [song.title, subtitle]
            buildShopGlyphs(
                inShop: inShop, highlight: highlight, parts: &parts
            )
            pieces.parts = parts
        }
    }

    private func addDynamic(_ view: UIView) {
        rebuiltStructure = true
        #if DEBUG
        UIKitLayoutCostProbe.record(.songRowSubviewAdd)
        #endif
        dynamicViews.append(view)
        addSubview(view)
    }

    private func reuseDynamic<T: UIView>(
        _ make: () -> T, if update: (T) -> Bool
    ) -> T {
        for (index, view) in reusableDynamicViews.enumerated() {
            guard let compatible = view as? T, update(compatible) else { continue }
            reusableDynamicViews.remove(at: index)
            dynamicViews.append(compatible)
            return compatible
        }
        let view = make()
        addDynamic(view)
        return view
    }

    private func finishDynamicReuse() {
        var removed = false
        reusableDynamicViews.forEach {
            #if DEBUG
            UIKitLayoutCostProbe.record(.songRowSubviewRemove)
            #endif
            $0.removeFromSuperview()
            removed = true
        }
        reusableDynamicViews = []
        if rebuiltStructure || removed {
            #if DEBUG
            UIKitLayoutCostProbe.record(.songRowLayoutBuild)
            #endif
        }
    }

    private func installReusable<T: UIView>(_ view: inout T?, make: () -> T) -> T {
        if let view { return view }
        let made = make()
        rebuiltStructure = true
        #if DEBUG
        UIKitLayoutCostProbe.record(.songRowSubviewAdd)
        #endif
        addSubview(made)
        view = made
        return made
    }

    // MARK: Pieces

    private func buildProfileContent(_ presentation: SongRowPresentation, song: Song, parts: inout [String]) {
        switch presentation.profileContent {
        case .none:
            break
        case .pausedPlayer:
            setStatus("Player scores paused until songs update", symbol: "pause.circle", gold: true, id: "fst.songs.profile-paused-row.\(song.songId)", parts: &parts)
        case let .chips(badges):
            let keyboard = song.usesKeyboardIcon
            let chips = reuseDynamic(
                { UKSongStatusChipsView(badges: badges, keyboard: keyboard, traits: layoutTraits) },
                if: { $0.configure(badges: badges, keyboard: keyboard, traits: layoutTraits) }
            )
            pieces.chips = chips
            parts.append(chips.announcement)
        case let .summary(player, chart, chartAvailable, score, state):
            if let line = SongProfileSummaryText.line(
                player: player, chart: chart, chartAvailable: chartAvailable, score: score, state: state,
                visibility: input?.metadata ?? SongMetadataVisibility()
            ) {
                setStatus(line.text, symbol: line.symbol, gold: line.gold, id: "fst.songs.profile-summary.\(song.songId)", parts: &parts)
            }
        case let .bandLoading(name):
            setStatus("Loading \(name)'s scores", symbol: "hourglass", gold: false, id: "fst.songs.band-summary.\(song.songId)", parts: &parts)
        case .bandFailed:
            setStatus("Band scores unavailable", symbol: "exclamationmark.triangle", gold: true, id: "fst.songs.band-summary.\(song.songId)", parts: &parts)
        case .bandPaused:
            setStatus("Band scores paused until songs update", symbol: "pause.circle", gold: true, id: "fst.songs.profile-paused-row.\(song.songId)", parts: &parts)
        case let .bandFields(fields):
            let flow = reuseDynamic(
                { UKSongMetadataFlowView(fields: fields, traits: layoutTraits, leading: false) },
                if: { $0.configure(fields: fields, traits: layoutTraits) }
            )
            pieces.flow = flow
            parts.append(contentsOf: fields.map(\.announcement))
        }
    }

    private func setStatus(_ text: String, symbol: String?, gold: Bool, id: String, parts: inout [String]) {
        let color = gold ? BrandUIColors.gold : BrandUIColors.textPrimary
        layoutTraits.performAsCurrent { statusLabel.font = UKFont.font(.footnote) }
        if let symbol {
            let configuration = UIImage.SymbolConfiguration(font: statusLabel.font, scale: .large)
            statusSymbol.image = UIImage(systemName: symbol, withConfiguration: configuration)
            statusSymbol.tintColor = color
            statusSymbol.isHidden = statusSymbol.image == nil
        }
        statusLabel.textColor = color
        if UKFont.isAccessibilitySize(layoutTraits) {
            statusLabel.text = text
        } else {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = UKFont.swiftUILeading(.footnote, traits: layoutTraits).lineSpacing
            paragraph.lineBreakStrategy = .pushOut
            statusLabel.attributedText = NSAttributedString(
                string: text, attributes: [.font: statusLabel.font, .foregroundColor: color, .paragraphStyle: paragraph]
            )
        }
        statusLabel.isHidden = false
        pieces.statusText = text
        pieces.statusIdentifier = id
        parts.append(text)
    }

    private func buildTrailing(
        input: UKSongRowInput, presentation: SongRowPresentation, song: Song, parts: inout [String]
    ) {
        buildGlyphAndShop(input: input, presentation: presentation, song: song, parts: &parts)
    }

    private func buildGlyphAndShop(input: UKSongRowInput, presentation: SongRowPresentation, song: Song, parts: inout [String]) {
        if let warning = pieces.invalid {
            let side = UKFont.scaled(28, relativeTo: .body, traits: layoutTraits)
            let image = UIImage(systemName: InvalidScoreGlyph.symbol(for: warning))
            let view = installReusable(&reusableGlyph) { UIImageView(image: image) }
            view.image = image
            view.tintColor = warning.isOverThreshold ? BrandUIColors.gold : BrandUIColors.statusRed
            view.contentMode = .scaleAspectFit
            view.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            view.isHidden = false
            pieces.glyph = view
            if !UKAccessibility.reduceMotion, !DebugAnimationOverride.stillBackground, #available(iOS 17.0, *) {
                view.addSymbolEffect(.pulse, options: .repeating)
            }
        }
        buildShopGlyphs(
            inShop: input.inShop, highlight: input.shopHighlight, parts: &parts
        )
    }

    private func buildShopGlyphs(
        inShop: Bool, highlight: ShopHighlight?, parts: inout [String]
    ) {
        guard inShop else { return }
        let bagImage = UIImage(
            systemName: "bag.fill", withConfiguration: UIImage.SymbolConfiguration(font: UKFont.font(.subheadline))
        )
        let bag = installReusable(&reusableBag) { UIImageView(image: bagImage) }
        bag.image = bagImage
        bag.tintColor = BrandUIColors.textPrimary
        bag.contentMode = .scaleAspectFit
        bag.isHidden = false
        pieces.bag = bag
        parts.append("In the Item Shop")
        switch highlight {
        case .new:
            let marker = installReusable(&reusableMarker) { UIView() }
            marker.isHidden = false
            pieces.marker = marker
            parts.append("Item Shop: \(ShopHighlight.new.label)")
        case .leavingTomorrow:
            let clock = installReusable(&reusableLeaving) { Self.leavingClock() }
            clock.image = UIImage(
                systemName: "clock", withConfiguration: UIImage.SymbolConfiguration(font: UKFont.font(.subheadline))
            )
            clock.isHidden = false
            pieces.leaving = clock
            parts.append("Item Shop: \(ShopHighlight.leavingTomorrow.label)")
        case nil:
            break
        }
    }

    private func buildShopOffer(_ offer: SongRowShopOffer, song: Song, parts: inout [String]) {
        if offer.highlight == .leavingTomorrow {
            let clock = installReusable(&reusableLeaving) { Self.leavingClock() }
            clock.image = UIImage(
                systemName: "clock", withConfiguration: UIImage.SymbolConfiguration(font: UKFont.font(.subheadline))
            )
            clock.isHidden = false
            pieces.leaving = clock
            parts.append(ShopHighlight.leavingTomorrow.label)
        }
        if offer.highlight == .new {
            let marker = installReusable(&reusableMarker) { UIView() }
            marker.isHidden = false
            pieces.marker = marker
            parts.append(ShopHighlight.new.label)
        }
        if offer.reservesBag {
            let slot = installReusable(&reusableBagSlot) { UIView() }
            slot.isHidden = false
            pieces.bagSlot = slot
        }
        if offer.navigable {
            let chevron = installReusable(&reusableChevron) {
                UIImageView(image: UIImage(systemName: "chevron.forward"))
            }
            chevron.tintColor = BrandUIColors.textMuted
            chevron.contentMode = .center
            chevron.preferredSymbolConfiguration = UIImage.SymbolConfiguration(font: UKFont.font(.footnote, weight: .semibold))
            chevron.isHidden = false
            pieces.chevron = chevron
        }
    }

    /// The red Leaving Tomorrow clock circle.
    private static func leavingClock() -> UIImageView {
        let circle = UIImageView(image: UIImage(
            systemName: "clock", withConfiguration: UIImage.SymbolConfiguration(font: UKFont.font(.subheadline))
        ))
        circle.tintColor = BrandUIColors.textPrimary
        circle.contentMode = .center
        circle.backgroundColor = BrandUIColors.statusRed
        circle.clipsToBounds = true
        return circle
    }

    /// The clock fills its scaled symbol's bounds, with the shared minimum at smaller sizes.
    private static func leavingSize(_ clock: UIImageView) -> CGSize {
        let symbol = clock.image?.size ?? .zero
        let side = max(ShopLeavingIndicator.minimumSide, symbol.width, symbol.height)
        return CGSize(width: side, height: side)
    }

    /// The wide split row's cards and arrangement, or nil for the plain row.
    private static func profilePanel(
        input: UKSongRowInput, presentation: SongRowPresentation, rowWidth: CGFloat, isAX: Bool
    ) -> (tiles: [SongProfilePanelTile], arrangement: SongProfilePanelPolicy.Arrangement)? {
        let session = input.session
        let band = presentation.selectedBand
        guard SongProfilePanelPolicy.allows(
            allowed: input.allowsProfilePanel, hasSelectedProfile: band != nil || presentation.selectedPlayer != nil,
            scoresCurrent: band != nil ? presentation.bandScoreDataCurrent : presentation.scoreDataCurrent,
            accessibilitySize: isAX, shopRow: input.shopOffer != nil, rowWidth: rowWidth + 24
        ) else { return nil }
        let order = presentation.fieldOrder
        let tiles: [SongProfilePanelTile]?
        if let band {
            tiles = try? SongProfilePanelPolicy.bandTiles(
                band: band, entry: session.selectedBandScores[input.song.songId],
                currentSeason: input.currentSeason, visibility: input.metadata,
                order: order, sortMode: input.sortMode
            )
        } else {
            tiles = try? SongProfilePanelPolicy.tiles(
                song: input.song, scores: presentation.playerScores.scores, instrumentFilter: input.instrument,
                visibleInstruments: input.visibleInstruments, currentSeason: input.currentSeason,
                visibility: input.metadata, order: order, sortMode: input.sortMode
            )
        }
        let scale = UIFontMetrics(forTextStyle: .body).scaledValue(for: 1)
        guard let tiles, !tiles.isEmpty,
              let arrangement = SongProfilePanelPolicy.arrangement(
                  width: SongProfilePanelPolicy.panelWidth(contentWidth: rowWidth, band: input.profilePanelFoldBand),
                  tiles: tiles,
                  overview: band != nil || input.instrument == nil, scale: scale
              ) else { return nil }
        return (tiles, arrangement)
    }

    // MARK: Layout

    /// The row card's height at `width`.
    func height(forWidth width: CGFloat) -> CGFloat { plan(width: width).height }

    private func plan(width: CGFloat) -> Plan {
        if let plan, plan.width == width { return plan }
        let next = computePlan(width: width)
        plan = next
        return next
    }

    private func computePlan(width: CGFloat) -> Plan {
        let content = max(0, width - 2 * Self.padH)
        var frames: [(UIView, CGRect)] = []
        let art = Self.artSize
        var contentHeight: CGFloat = art
        func hide(_ views: UIView?...) { views.compactMap { $0 }.forEach { frames.append(($0, .zero)) } }
        func size(_ view: UIView?, max width: CGFloat) -> CGSize {
            guard let view else { return .zero }
            if let flow = view as? UKSongMetadataFlowView { return CGSize(width: width, height: flow.height(forWidth: width)) }
            if let chips = view as? UKSongStatusChipsView { return CGSize(width: width, height: chips.height(forWidth: width)) }
            if let field = view as? UKSongMetadataFieldView { return field.fittedSize(maxWidth: width) }
            if let glyph = view as? UIImageView, glyph === pieces.glyph {
                let side = glyph.bounds.width
                return CGSize(width: side, height: side)
            }
            return view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        }
        func placeStatus(x: CGFloat, y: CGFloat, width: CGFloat) -> CGFloat {
            let symbol = statusSymbol.image?.size ?? .zero
            // Match the compact native Label column. The AX stack uses only the symbol's width.
            let symbolWidth = symbol.width == 0 ? 0 : (isAX ? symbol.width : max(24, symbol.width))
            let indent = symbolWidth == 0 ? 0 : symbolWidth + (isAX ? 8 : 16)
            let labelWidth = max(0, width - indent)
            let fittedHeight = statusLabel.sizeThatFits(CGSize(width: labelWidth, height: .greatestFiniteMagnitude)).height
            let displayScale = max(1, layoutTraits.displayScale)
            let labelHeight = isAX ? ceil(fittedHeight) : ceil(fittedHeight * displayScale) / displayScale
            let firstLineHeight = isAX ? max(statusLabel.font.lineHeight, symbol.height) : statusLabel.font.lineHeight
            let labelTop = (firstLineHeight - statusLabel.font.lineHeight) / 2
            let height = max(firstLineHeight, labelTop + labelHeight)
            if symbolWidth > 0 {
                frames.append((statusSymbol, CGRect(x: x, y: y, width: symbolWidth, height: isAX ? firstLineHeight : height)))
            }
            frames.append((statusLabel, CGRect(x: x + indent, y: y + labelTop, width: labelWidth, height: labelHeight)))
            return height
        }
        switch pieces.kind {
        case .shop, .shopAX:
            let trailing = shopTrailing()
            let stacked = pieces.kind == .shopAX
            let infoX = stacked ? 0 : art + Self.gap
            // The compact row keeps both stack gaps around its minimum-width spacer.
            let reserve = trailing.items.isEmpty ? Self.gap + 4 : 2 * Self.gap + 4 + trailing.width
            let infoWidth = stacked ? content : max(0, content - infoX - reserve)
            let infoHeight = info.height(forWidth: infoWidth)
            let artworkLineHeight = max(art, trailing.items.map(\.1.height).max() ?? 0)
            let y = stacked ? infoHeight + Self.gap : 0
            let lineHeight = stacked ? artworkLineHeight : max(artworkLineHeight, infoHeight)
            let centerY = y + lineHeight / 2
            frames.append((self.art, CGRect(x: 0, y: centerY - art / 2, width: art, height: art)))
            frames.append((info, CGRect(
                x: infoX, y: stacked ? 0 : centerY - infoHeight / 2, width: infoWidth, height: infoHeight
            )))
            let trailingX = content - trailing.width
            var x = trailingX
            for (view, side) in trailing.items {
                frames.append((view, CGRect(x: x, y: centerY - side.height / 2, width: side.width, height: side.height)))
                x += side.width + ShopRowMetrics.spacing
            }
            if let marker = pieces.marker {
                frames.append((marker, CGRect(x: trailingX, y: centerY - 0.5, width: 1, height: 1)))
            }
            contentHeight = y + lineHeight
            hide(chartLabel, statusLabel)
        case .plainAX:
            let infoHeight = info.height(forWidth: content)
            var y = infoHeight + 12
            frames.append((info, CGRect(x: 0, y: 0, width: content, height: infoHeight)))
            frames.append((self.art, CGRect(x: 0, y: y, width: art, height: art)))
            let items = trailingItems(maxWidth: content)
            var x = content
            var rowHeight = art
            for (view, side, gap) in items.reversed() {
                x -= side.width
                frames.append((view, CGRect(x: x, y: y, width: side.width, height: side.height)))
                x -= gap
                rowHeight = max(rowHeight, side.height)
            }
            y += rowHeight
            if let chips = pieces.chips {
                y += 12
                let h = chips.height(forWidth: content)
                frames.append((chips, CGRect(x: 0, y: y, width: content, height: h)))
                y += h
            }
            if let flow = pieces.flow, pieces.chips == nil {
                y += 12
                let h = flow.height(forWidth: content)
                frames.append((flow, CGRect(x: 0, y: y, width: content, height: h)))
                y += h
            }
            if !statusLabel.isHidden {
                y += 12
                y += placeStatus(x: 0, y: y, width: content)
            }
            contentHeight = y
            hide(chartLabel)
        case .structured:
            var y: CGFloat = 0
            let infoX = art + Self.gap
            let infoWidthFull = content - infoX
            if !isAX {
                let primary = pieces.primary.map { size($0, max: infoWidthFull) } ?? .zero
                let glyph = pieces.glyph.map { size($0, max: infoWidthFull) } ?? .zero
                let reserve = (primary.width > 0 ? primary.width + 8 : 0) + (glyph.width > 0 ? glyph.width + 8 : 0)
                let infoWidth = max(0, infoWidthFull - reserve)
                let infoHeight = info.height(forWidth: infoWidth)
                let chartHeight: CGFloat = chartLabel.isHidden ? 0 : ceil(chartLabel.sizeThatFits(CGSize(width: infoWidth, height: .greatestFiniteMagnitude)).height) + 4
                frames.append((self.art, CGRect(x: 0, y: 0, width: art, height: art)))
                frames.append((info, CGRect(x: infoX, y: 0, width: infoWidth, height: infoHeight)))
                if !chartLabel.isHidden {
                    frames.append((chartLabel, CGRect(x: infoX, y: infoHeight + 4, width: infoWidth, height: chartHeight - 4)))
                }
                var x = infoX + infoWidth + 8
                if let view = pieces.primary {
                    frames.append((view, CGRect(x: x, y: 0, width: primary.width, height: primary.height)))
                    x += primary.width + 8
                }
                if let view = pieces.glyph { frames.append((view, CGRect(x: x, y: 0, width: glyph.width, height: glyph.height))) }
                y = max(art, infoHeight + chartHeight, primary.height, glyph.height)
            } else {
                let infoHeight = info.height(forWidth: infoWidthFull)
                let chartHeight: CGFloat = chartLabel.isHidden ? 0 : ceil(chartLabel.sizeThatFits(CGSize(width: infoWidthFull, height: .greatestFiniteMagnitude)).height) + 4
                frames.append((self.art, CGRect(x: 0, y: 0, width: art, height: art)))
                frames.append((info, CGRect(x: infoX, y: 0, width: infoWidthFull, height: infoHeight)))
                if !chartLabel.isHidden {
                    frames.append((chartLabel, CGRect(x: infoX, y: infoHeight + 4, width: infoWidthFull, height: chartHeight - 4)))
                }
                var blockY = infoHeight + chartHeight
                if let view = pieces.primary {
                    let s = size(view, max: infoWidthFull)
                    let g = pieces.glyph.map { size($0, max: infoWidthFull) } ?? .zero
                    blockY += 6
                    var x = content - g.width - (g.width > 0 ? 0 : 0)
                    if let glyph = pieces.glyph { frames.append((glyph, CGRect(x: x, y: blockY, width: g.width, height: g.height))) }
                    x -= s.width
                    frames.append((view, CGRect(x: x, y: blockY, width: s.width, height: s.height)))
                    blockY += max(s.height, g.height)
                }
                y = max(art, blockY)
            }
            if let flow = pieces.flow {
                y += 10
                let h = flow.height(forWidth: content)
                frames.append((flow, CGRect(x: 0, y: y, width: content, height: h)))
                y += h
            }
            if pieces.bag != nil {
                y += 10
                let items = shopIconItems()
                var x = content
                var rowHeight: CGFloat = 0
                for (view, side) in items.reversed() {
                    x -= side.width
                    frames.append((view, CGRect(x: x, y: y, width: side.width, height: side.height)))
                    x -= SongRowLayoutPolicy.shopIconGap
                    rowHeight = max(rowHeight, side.height)
                }
                y += rowHeight
            }
            contentHeight = y
            hide(statusLabel)
        case .panel:
            let (leftWidth, panelWidth) = SongProfilePanelPolicy.panelColumns(
                contentWidth: content, band: input?.profilePanelFoldBand
            )
            let panelX = content - panelWidth
            let shop = shopIconItems()
            let shopHeight = shop.map(\.1.height).max() ?? 0
            var accessoryHeight = shopHeight
            var x = leftWidth
            for (index, item) in shop.reversed().enumerated() {
                if index > 0 { x -= SongRowLayoutPolicy.shopIconGap }
                let (view, side) = item
                x -= side.width
                frames.append((view, CGRect(x: x, y: (shopHeight - side.height) / 2,
                                           width: side.width, height: side.height)))
            }
            if !shop.isEmpty { x -= Self.gap }
            if let glyph = pieces.glyph {
                let side = size(glyph, max: leftWidth)
                x -= side.width
                frames.append((glyph, CGRect(origin: CGPoint(x: x, y: 0), size: side)))
                accessoryHeight = max(accessoryHeight, side.height)
                x -= Self.gap
            }
            let infoX = art + Self.gap
            let infoWidth = max(0, x - infoX - Self.gap - SongRowLayoutPolicy.profileInfoSpacer)
            let infoHeight = info.height(forWidth: infoWidth)
            let chipWidth = max(0, leftWidth - infoX - SongRowLayoutPolicy.profileInfoSpacer)
            let chipY = max(infoHeight, accessoryHeight) + 4
            var leftHeight = max(infoHeight, accessoryHeight)
            var chipsFrame: (UIView, CGRect)?
            if let chips = pieces.chips {
                let h = chips.height(forWidth: chipWidth)
                chipsFrame = (chips, CGRect(x: infoX, y: chipY, width: chipWidth, height: h))
                leftHeight = chipY + h
            }
            let panelHeight = pieces.panel?.height(forWidth: panelWidth) ?? 0
            contentHeight = max(art, leftHeight, panelHeight)
            frames.append((self.art, CGRect(x: 0, y: 0, width: art, height: art)))
            frames.append((info, CGRect(x: infoX, y: 0, width: infoWidth, height: infoHeight)))
            if let chipsFrame { frames.append(chipsFrame) }
            if let panel = pieces.panel { frames.append((panel, CGRect(x: panelX, y: 0, width: panelWidth, height: panelHeight))) }
            hide(chartLabel, statusLabel)
        case .plain:
            let items = trailingItems(maxWidth: content)
            let trailWidth = items.reduce(CGFloat.zero) { $0 + $1.gap + $1.size.width }
            let infoX = art + Self.gap
            // SwiftUI keeps the spacer's stack gaps on the top line for compact chips and statuses.
            let reservesTrailingGaps = !items.isEmpty || pieces.presentation?.usesInstrumentChips == true
                || !statusLabel.isHidden
            let spacerWidth: CGFloat = reservesTrailingGaps ? 4 + 2 * Self.gap : 4
            let infoWidth = max(0, content - infoX - trailWidth - spacerWidth)
            let infoHeight = info.height(forWidth: infoWidth)
            let trailHeight = items.map(\.size.height).max() ?? 0
            if let chips = pieces.chips {
                let topLineHeight = max(art, infoHeight, trailHeight)
                frames.append((self.art, CGRect(
                    x: 0, y: (topLineHeight - art) / 2, width: art, height: art
                )))
                frames.append((info, CGRect(
                    x: infoX, y: (topLineHeight - infoHeight) / 2,
                    width: infoWidth, height: infoHeight
                )))
                var x = content - trailWidth
                for (view, side, gap) in items {
                    x += gap
                    frames.append((view, CGRect(
                        x: x, y: (topLineHeight - side.height) / 2,
                        width: side.width, height: side.height
                    )))
                    x += side.width
                }
                let chipY = topLineHeight + SongRowLayoutPolicy.chipLinesTopGap
                let chipHeight = chips.height(forWidth: content)
                frames.append((chips, CGRect(
                    x: 0, y: chipY, width: content, height: chipHeight
                )))
                contentHeight = chipY + chipHeight
            } else {
                var y = infoHeight
                frames.append((info, CGRect(x: infoX, y: 0, width: infoWidth, height: infoHeight)))
                if let flow = pieces.flow {
                    y += 4
                    let h = flow.height(forWidth: infoWidth)
                    frames.append((flow, CGRect(x: infoX, y: y, width: infoWidth, height: h)))
                    y += h
                } else if !statusLabel.isHidden {
                    y += 4
                    y += placeStatus(x: infoX, y: y, width: infoWidth)
                }
                contentHeight = max(art, y, trailHeight)
                let infoOffset = (contentHeight - y) / 2
                frames = frames.map { ($0.0, $0.1.offsetBy(dx: 0, dy: infoOffset)) }
                frames.append((self.art, CGRect(
                    x: 0, y: (contentHeight - art) / 2, width: art, height: art
                )))
                var x = content - trailWidth
                for (view, side, gap) in items {
                    x += gap
                    frames.append((view, CGRect(
                        x: x, y: (contentHeight - side.height) / 2,
                        width: side.width, height: side.height
                    )))
                    x += side.width
                }
            }
            hide(chartLabel)
        }
        return Plan(width: width, height: contentHeight + 2 * Self.padV, frames: frames)
    }

    /// The plain row's trailing items, with the smaller gap inside the Shop group.
    private func trailingItems(maxWidth: CGFloat) -> [(view: UIView, size: CGSize, gap: CGFloat)] {
        var items: [(UIView, CGSize)] = []
        if let primary = pieces.primary { items.append((primary, primary.fittedSize(maxWidth: maxWidth))) }
        if let glyph = pieces.glyph { items.append((glyph, CGSize(width: glyph.bounds.width, height: glyph.bounds.width))) }
        let shopStart = items.count
        items.append(contentsOf: shopIconItems())
        return items.enumerated().map { index, item in
            let gap = index == 0 ? 0 : (index > shopStart ? SongRowLayoutPolicy.shopIconGap : 8)
            return (view: item.0, size: item.1, gap: gap)
        }
    }

    /// The bag, then the Leaving Tomorrow clock or the New marker.
    private func shopIconItems() -> [(UIView, CGSize)] {
        var items: [(UIView, CGSize)] = []
        if let bag = pieces.bag, let size = bag.image?.size {
            items.append((bag, size))
        }
        if let clock = pieces.leaving {
            items.append((clock, Self.leavingSize(clock)))
        }
        if let marker = pieces.marker { items.append((marker, CGSize(width: 1, height: 1))) }
        return items
    }

    /// The Item Shop list row's trailing items: clock, the bag slot, chevron.
    private func shopTrailing() -> (items: [(UIView, CGSize)], width: CGFloat) {
        var items: [(UIView, CGSize)] = []
        if let clock = pieces.leaving {
            items.append((clock, Self.leavingSize(clock)))
        }
        if let slot = pieces.bagSlot {
            // The bag action overlays this slot (the Shop screen's button); nothing draws here.
            items.append((slot, CGSize(width: ShopRowMetrics.bagReserve, height: ShopRowMetrics.bagSlot)))
        }
        if let chevron = pieces.chevron { items.append((chevron, CGSize(width: ShopRowMetrics.chevronWidth, height: 20))) }
        let width = items.reduce(CGFloat.zero) { $0 + $1.1.width } + CGFloat(max(0, items.count - 1)) * ShopRowMetrics.spacing
        return (items, width)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let plan = self.plan(width: bounds.width)
        for (view, frame) in plan.frames {
            if frame == .zero, view === chartLabel || view === statusLabel { continue }
            view.frame = CGRect(x: frame.minX + Self.padH, y: frame.minY + Self.padV, width: frame.width, height: frame.height)
            if let clock = view as? UIImageView, clock === pieces.leaving { clock.layer.cornerRadius = frame.width / 2 }
        }
        if let glyph = pieces.glyph { glyph.layer.cornerRadius = 0 }
        pieces.leaving?.layer.cornerRadius = (pieces.leaving?.bounds.width ?? 0) / 2
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        CGSize(width: size.width, height: height(forWidth: size.width))
    }

    // MARK: Accessibility geometry

    /// Frames of the exposed child elements in this view's coordinates, keyed by identifier.
    func childElements(songId: String) -> [(id: String, label: String, frame: CGRect, traits: UIAccessibilityTraits)] {
        var elements: [(String, String, CGRect, UIAccessibilityTraits)] = []
        func add(_ id: String, _ label: String, _ view: UIView?, _ traits: UIAccessibilityTraits = .staticText) {
            guard let view else { return }
            elements.append((id, label, view.frame, traits))
        }
        add("fst.songs.metadata.chart.\(songId)", pieces.chartCaption ?? "", pieces.chartCaption == nil ? nil : chartLabel)
        if let primary = pieces.primary { add("fst.songs.metadata.\(primary.field.id.rawValue).\(songId)", primary.field.announcement, primary) }
        if let flow = pieces.flow {
            for (field, frame) in flow.fieldFrames {
                elements.append((
                    "fst.songs.metadata.\(field.id.rawValue).\(songId)", field.announcement,
                    flow.convert(frame, to: self), .staticText
                ))
            }
        }
        if let chips = pieces.chips { add("fst.songs.instrument-status.\(songId)", chips.announcement, chips) }
        if let id = pieces.statusIdentifier, let text = pieces.statusText, !statusLabel.isHidden { add(id, text, statusLabel) }
        if let bag = pieces.bag { add("fst.songs.shop-bag.\(songId)", "In the Item Shop", bag, .image) }
        if let input {
            if pieces.shopOffer == nil {
                if input.shopHighlight == .new { add("fst.songs.shop-badge.\(songId)", "Item Shop: \(ShopHighlight.new.label)", pieces.marker) }
                if input.shopHighlight == .leavingTomorrow { add("fst.songs.shop-badge.\(songId)", "Item Shop: \(ShopHighlight.leavingTomorrow.label)", pieces.leaving, .image) }
            } else {
                if pieces.shopOffer?.highlight == .new { add("fst.shop.badge.new.\(songId)", ShopHighlight.new.label, pieces.marker) }
                if pieces.shopOffer?.highlight == .leavingTomorrow { add("fst.shop.badge.leaving.\(songId)", ShopHighlight.leavingTomorrow.label, pieces.leaving, .image) }
            }
        }
        return elements.map { (id: $0.0, label: $0.1, frame: $0.2, traits: $0.3) }
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if previous?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory, let input {
            configure(input, width: bounds.width, traits: traitCollection)
        }
    }
}

/// Reusable off-screen measurement for a compositional list's estimated row height.
@MainActor
final class UKSongRowHeightMeasurer {
    private let row = UKSongRowView()

    /// Returns the same deterministic card height that a configured cell will report.
    ///
    /// - Parameters:
    ///   - input: The row's content and policy inputs.
    ///   - width: The card's available width.
    ///   - traits: The list's traits.
    ///   - guideExample: Optional inert guide content.
    ///   - shopLinkBelow: Whether the Item Shop link adds a row under the card.
    /// - Returns: The full cell height, including a below-card Shop link.
    func height(
        input: UKSongRowInput, width: CGFloat, traits: UITraitCollection,
        guideExample: UKSongRowView.GuideExample? = nil, shopLinkBelow: Bool = false
    ) -> CGFloat {
        var measured = input
        measured.allowsArtwork = false
        row.configure(measured, width: width, traits: traits, guideExample: guideExample)
        return row.height(forWidth: width)
            + (shopLinkBelow ? UKSongRowCell.shopLinkBelowHeight : 0)
    }
}
#endif
