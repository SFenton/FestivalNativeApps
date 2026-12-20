#if os(iOS)
import FestivalCore
import UIKit

// MARK: - Compact continuation rows

/// Refit delegated card and song sizes when the usable viewport resizes, not when it scrolls.
final class UKSuggestionCompactLayout: UICollectionViewFlowLayout {
    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        newBounds.width != collectionView?.bounds.width || super.shouldInvalidateLayout(forBoundsChange: newBounds)
    }

    override func invalidationContext(forBoundsChange newBounds: CGRect) -> UICollectionViewLayoutInvalidationContext {
        let context = super.invalidationContext(forBoundsChange: newBounds)
        if newBounds.width != collectionView?.bounds.width, let flow = context as? UICollectionViewFlowLayoutInvalidationContext {
            flow.invalidateFlowLayoutDelegateMetrics = true
            flow.invalidateFlowLayoutAttributes = true
        }
        return context
    }
}

/// One native song action within a segmented category card. The material and touch
/// target stay mounted when another song with the same metadata layout enters.
final class UKSuggestionContinuationCell: UICollectionViewCell {
    private let panel = UKCardView(cornerRadius: UKGroupSectionView.cornerRadius)
    private let separator = UKHairlineView(leadingInset: FestivalGroupRows.padded.separatorInset)
    private(set) var row: UKSuggestionSongRowView?
    private var segment = FestivalGroupSegment(isFirst: true, isLast: true)

    override init(frame: CGRect) {
        super.init(frame: frame)
        panel.translatesAutoresizingMaskIntoConstraints = true
        panel.clipsContent = true
        separator.translatesAutoresizingMaskIntoConstraints = true
        contentView.addSubview(panel)
        panel.contentView.addSubview(separator)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Binds the song's name, metadata, cover and destination as one native control.
    func bind(_ song: SuggestionSongItem, key: String, segment: FestivalGroupSegment,
              context: UKContext, season: Int?, instruments: Set<Instrument>,
              scoresBySong: [String: [Instrument: PlayerScore]]? = nil) {
        self.segment = segment
        if panel.segment != segment { panel.segment = segment }
        separator.isHidden = segment.isFirst
        if let row {
            row.bind(song, key: key, season: season, instruments: instruments, scoresBySong: scoresBySong)
        } else {
            let view = Self.makeRow(
                song, key: key, context: context, season: season,
                instruments: instruments, scoresBySong: scoresBySong
            )
            view.translatesAutoresizingMaskIntoConstraints = true
            panel.contentView.addSubview(view)
            row = view
        }
        row?.onSelect = { [weak navigator = context.navigator] in navigator?.push(.songDetail(song.song)) }
        row?.beginDeferredArtwork()
        setNeedsLayout()
    }

    /// Sizing a row never starts its artwork. The displayed cell starts the normal demand load.
    static func makeRow(_ song: SuggestionSongItem, key: String, context: UKContext, season: Int?,
                        instruments: Set<Instrument>,
                        scoresBySong: [String: [Instrument: PlayerScore]]? = nil) -> UKSuggestionSongRowView {
        UKSuggestionSongRowView(item: song, session: context.session, categoryKey: key,
                                categoryInstrument: SuggestionRowLayout.categoryInstrument(key), currentSeason: season,
                                visibleInstruments: instruments, scoresBySong: scoresBySong,
                                contentInsets: UKSuggestionCardView.rowInsets, defersArtwork: true)
    }

    /// Compact rows have an intrinsic body height; wrapping chip and rival layouts need the actual proposed width.
    static func fittedBody(of row: UKSuggestionSongRowView, width: CGFloat) -> CGFloat {
        let intrinsic = row.intrinsicContentSize.height
        let height = row.hasCompactIntrinsicHeight ? intrinsic : UKSelfSizing.fittingHeight(of: row, width: width)
        return ceil(max(UKGroupSectionView.minimumRowHeight, height))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let lastGap = segment.isLast ? UKSuggestionInitialBatchCell.spacing : 0
        let top = segment.isFirst ? 0 : FestivalLeadingHairline.height
        panel.frame = CGRect(x: 0, y: 0, width: contentView.bounds.width, height: max(0, contentView.bounds.height - lastGap))
        separator.frame = CGRect(x: 0, y: 0, width: panel.bounds.width, height: top)
        row?.frame = CGRect(x: 0, y: top, width: panel.bounds.width, height: max(0, panel.bounds.height - top))
    }
}

/// The real, wrapping heading for a compact category. It is not pinned while scrolling.
final class UKSuggestionHeadingCell: UICollectionViewCell {
    private var heading: UIView?

    func show(_ view: UIView) {
        guard heading !== view || view.superview !== contentView else { return }
        if heading?.superview === contentView { heading?.removeFromSuperview() }
        contentView.ukPin(view, insets: .init(top: 0, left: 4, bottom: 8, right: 4))
        heading = view
    }
}

/// Only height-equivalent, single-line compact layouts share a fit. Chips and rival names
/// may wrap independently and are always fitted per item. Width or trait changes clear both caches.
struct UKSuggestionRowHeightKey: Hashable {
    let layout: SuggestionRowLayout
    let instrument: Bool
    let hasAnnotation: Bool
    let italic: Bool

    @MainActor init?(key: String, item: SuggestionSongItem) {
        layout = SuggestionRowLayout.forCategory(key)
        instrument = (item.instrument ?? SuggestionRowLayout.categoryInstrument(key)) != nil
        italic = layout == .percentile && item.percentileDisplay.map(UKSuggestionSongRowView.tier) == .topOne
        switch layout {
        case .rival, .instrumentChips: return nil
        case .singleInstrument: hasAnnotation = SuggestionRowLayout.showsStars(categoryKey: key) && (item.stars ?? 0) > 0
        case .unfcAccuracy: hasAnnotation = SuggestionRowLayout.unfcAccuracy(percent: item.percent) != nil
        case .percentile: hasAnnotation = item.percentileDisplay != nil
        case .hidden, .season: hasAnnotation = false
        }
    }
}
#endif
