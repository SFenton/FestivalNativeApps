#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Sheet page

/// The native "What's New" changelog (``WhatsNewSheet``): a virtualized list of headings and
/// bullet items with a full-width Dismiss button in an opaque bottom bar. Pulling the list down
/// past its top and letting go dismisses it too.
@MainActor
final class UKWhatsNewViewController:
    UIViewController, UICollectionViewDelegateFlowLayout, UKModalScrollProviding, UKScrollReflowSource
{
    private enum Section: Hashable { case notes }
    private static let horizontalInset: CGFloat = 20
    private static let verticalInset: CGFloat = 12

    private let version: String
    private let items: [UKWhatsNewItem]
    private let onDismiss: () -> Void
    private var collection: UKPinnedFadeCollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, UKWhatsNewItem>!
    private var headingReusePool = UKIdentityReusePool<String>(
        identifierPrefix: UKWhatsNewHeadingCell.reuseIdentifier, capacity: 18
    )
    private var bulletReusePool = UKIdentityReusePool<String>(
        identifierPrefix: UKWhatsNewBulletCell.reuseIdentifier, capacity: 42
    )
    private var layoutCache = UKWhatsNewLayoutCache()
    private var lastLayoutWidth: CGFloat = 0
    private var fadeObserver: UKAccessibilityObserver?
    private let bar = UIView()
    private var barHeightHidden: NSLayoutConstraint!
    private var dismissBottom: NSLayoutConstraint!
    private var pull: UKPullDownToDismiss?

    var ukModalScrollView: UIScrollView? { collection }

    /// Creates the page.
    ///
    /// - Parameters:
    ///   - version: App version shown after the title.
    ///   - entries: Release notes to render, filtered for native display by default.
    ///   - onDismiss: Called when the user closes the sheet.
    init(
        version: String,
        entries: [ChangelogEntry] = Changelog.displayEntries(),
        onDismiss: @escaping () -> Void
    ) {
        self.version = version
        items = UKWhatsNewItem.flatten(entries)
        self.onDismiss = onDismiss
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = BrandUIColors.cardBackground
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .vertical
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        layout.estimatedItemSize = .zero
        layout.sectionInsetReference = .fromContentInset
        layout.sectionInset = UIEdgeInsets(
            top: Self.verticalInset, left: Self.horizontalInset,
            bottom: Self.verticalInset, right: Self.horizontalInset
        )
        collection = UKPinnedFadeCollectionView(
            frame: .zero,
            collectionViewLayout: layout
        )
        collection.didLayOutRows = { [weak self] in
            guard let self else { return }
            collection.ukScrollReflowLayoutDidFinish()
            self.updateSheetRowFade()
        }
        collection.accessibilityIdentifier = "fst.whats-new.list"
        collection.backgroundColor = .clear
        collection.alwaysBounceHorizontal = false
        collection.ukScrollsOnlyWhenOverflowing(keepsPullGesture: true)
        collection.delegate = self
        collection.translatesAutoresizingMaskIntoConstraints = false
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.backgroundColor = BrandUIColors.cardBackground
        let line = UKHairlineView()
        let button = UKSettingsButtons.prominent(
            "Dismiss", font: UKFont.font(.headline), identifier: "fst.whats-new.dismiss",
            verticalPadding: 13
        ) { [weak self] in self?.onDismiss() }
        button.translatesAutoresizingMaskIntoConstraints = false
        line.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(line)
        bar.addSubview(button)
        view.addSubview(collection)
        view.addSubview(bar)
        let guide = view.safeAreaLayoutGuide
        let barTop = collection.bottomAnchor.constraint(equalTo: bar.topAnchor)
        barHeightHidden = bar.heightAnchor.constraint(equalToConstant: 0)
        dismissBottom = button.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -12)
        NSLayoutConstraint.activate([
            collection.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            collection.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            collection.topAnchor.constraint(equalTo: view.topAnchor), barTop,
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            line.topAnchor.constraint(equalTo: bar.topAnchor),
            line.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            button.topAnchor.constraint(equalTo: bar.topAnchor, constant: 12),
            button.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 20),
            button.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -20),
            dismissBottom,
        ])
        headingReusePool.allIdentifiers.forEach {
            collection.register(UKWhatsNewHeadingCell.self, forCellWithReuseIdentifier: $0)
        }
        bulletReusePool.allIdentifiers.forEach {
            collection.register(UKWhatsNewBulletCell.self, forCellWithReuseIdentifier: $0)
        }
        dataSource = UICollectionViewDiffableDataSource(
            collectionView: collection
        ) { [unowned self] collection, indexPath, item in
            let prepared = preparedLayout(for: collection)
            let entry = prepared.entry(at: indexPath.item)
            switch item.kind {
            case .entryHeading, .sectionHeading:
                let identifier = headingReusePool.identifier(for: item.identifier)
                let cell =
                    collection.dequeueReusableCell(
                        withReuseIdentifier: identifier,
                        for: indexPath
                    ) as! UKWhatsNewHeadingCell
                cell.configure(
                    item, traits: collection.traitCollection,
                    precomputedTraits: prepared.traits,
                    precomputedTypography: prepared.typography,
                    precomputedLabelSize: entry?.contentSize,
                    precomputedContentWidth: prepared.contentWidth
                )
                return cell
            case .bullet:
                let identifier = bulletReusePool.identifier(for: item.identifier)
                let cell =
                    collection.dequeueReusableCell(
                        withReuseIdentifier: identifier,
                        for: indexPath
                    ) as! UKWhatsNewBulletCell
                cell.configure(
                    item, traits: collection.traitCollection,
                    precomputedTraits: prepared.traits,
                    precomputedTypography: prepared.typography,
                    precomputedAttributedText: entry?.attributedText,
                    precomputedTextSize: entry?.contentSize
                )
                return cell
            }
        }
        for item in items {
            switch item.kind {
            case .entryHeading, .sectionHeading:
                _ = headingReusePool.identifier(for: item.identifier)
            case .bullet:
                _ = bulletReusePool.identifier(for: item.identifier)
            }
        }
        var snapshot = NSDiffableDataSourceSnapshot<Section, UKWhatsNewItem>()
        snapshot.appendSections([.notes])
        snapshot.appendItems(items)
        dataSource.apply(snapshot, animatingDifferences: false)
        ukRegisterScrollReflow(collection, source: self)
        pull = UKPullDownToDismiss(scrollView: collection) { [weak self] in self?.onDismiss() }
        // Set up unconditionally (as the stack-sheet consumers do); `updateSheetRowFade`
        // owns the iOS 26 gate, so this is a no-op refresh on 26+.
        fadeObserver = UKAccessibilityObserver { [weak self] in
            self?.updateSheetRowFade()
        }
        collection.registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
            [weak self] (_: UKPinnedFadeCollectionView, _: UITraitCollection) in
            self?.refreshTypography()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        updateDismissBar()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateDismissBar()
        let width = collection.bounds.width
        if width > 0, abs(width - lastLayoutWidth) > 0.5 {
            lastLayoutWidth = width
            collection.collectionViewLayout.invalidateLayout()
        }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        preparedLayout(for: collectionView).entry(at: indexPath.item)?.cellSize
            ?? CGSize(width: max(collectionView.bounds.width - Self.horizontalInset * 2, 1), height: 44)
    }

    private func preparedLayout(for collectionView: UICollectionView) -> UKWhatsNewLayoutCache.Prepared {
        let contentWidth = max(collectionView.bounds.width - Self.horizontalInset * 2, 1)
        return layoutCache.prepare(
            items: items, contentWidth: contentWidth, traits: collectionView.traitCollection
        )
    }

    /// Captures the leading materialized note before a Duo reflow.
    ///
    /// - Parameter scrollView: The registered notes collection.
    /// - Returns: The stable note anchor and viewport offset.
    func ukScrollReflowPosition(in scrollView: UIScrollView) -> UKScrollReflowPosition? {
        guard let collection = scrollView as? UICollectionView else { return nil }
        let top = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        let bottom =
            top + scrollView.bounds.height
            - scrollView.adjustedContentInset.top - scrollView.adjustedContentInset.bottom
        let visible = collection.indexPathsForVisibleItems.compactMap {
            indexPath -> (String, CGRect)? in
            guard let item = dataSource.itemIdentifier(for: indexPath),
                let frame = collection.layoutAttributesForItem(at: indexPath)?.frame,
                frame.maxY > top, frame.minY < bottom
            else { return nil }
            return ("whats-new:\(item.identifier)", frame)
        }.sorted {
            if abs($0.1.minY - $1.1.minY) < 0.5 { return $0.1.minX < $1.1.minX }
            return $0.1.minY < $1.1.minY
        }
        guard let leading = visible.first else { return nil }
        return UKScrollReflowPosition(
            anchor: UKScrollReflowAnchor(identifier: leading.0),
            viewportY: leading.1.minY - top
        )
    }

    /// Resolves a captured note after a Duo reflow.
    ///
    /// - Parameters:
    ///   - anchor: The captured note.
    ///   - scrollView: The registered notes collection.
    /// - Returns: The note's new content frame.
    func ukScrollReflowFrame(
        for anchor: UKScrollReflowAnchor, in scrollView: UIScrollView
    ) -> CGRect? {
        guard let collection = scrollView as? UICollectionView,
            anchor.identifier.hasPrefix("whats-new:")
        else { return nil }
        let identifier = String(anchor.identifier.dropFirst("whats-new:".count))
        guard let item = dataSource.snapshot().itemIdentifiers.first(where: {
                $0.identifier == identifier
            }),
            let indexPath = dataSource.indexPath(for: item)
        else { return nil }
        return collection.layoutAttributesForItem(at: indexPath)?.frame
    }

    private func updateDismissBar(layout: DeviceLayout? = nil) {
        // `/duo` M1: with the iPhone Duo vertical bar the sheet's Close sits in its own side
        // bar, so the custom Dismiss bar would be a second close control; iPhone keeps it.
        let hidden = !WhatsNewSheet.showsDismissBar(layout ?? ukWindowLayout)
        guard bar.isHidden != hidden else { return }
        bar.isHidden = hidden
        if hidden {
            dismissBottom.isActive = false
            barHeightHidden.isActive = true
        } else {
            barHeightHidden.isActive = false
            dismissBottom.isActive = true
        }
    }

    private func refreshTypography() {
        guard dataSource != nil else { return }
        layoutCache.invalidate()
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        dataSource.apply(snapshot, animatingDifferences: false)
        collection.collectionViewLayout.invalidateLayout()
    }

    /// The single pre-iOS 26 gate for this sheet's heading-less row fade. On iOS 26+ the
    /// registered `UKScrollEdge` owns the header fade; legacy row masks would cut content
    /// hard instead of letting it blur under the bar. Every legacy trigger (layout passes,
    /// accessibility changes) routes through here, so the gate lives in exactly one place
    /// and the cells themselves carry no version check.
    private func updateSheetRowFade() {
        if #unavailable(iOS 26.0) {
            UKPinnedRowFade.update(in: collection)
        }
    }

    #if DEBUG
    /// The authoritative virtualized notes list.
    var debugCollection: UKPinnedFadeCollectionView { collection }
    /// Flattened semantic items in reading order.
    var debugItems: [UKWhatsNewItem] { items }
    /// Version retained for test and diagnostic symmetry with the SwiftUI sheet.
    var debugVersion: String { version }

    /// Applies the Duo visibility policy without needing a full shell host.
    ///
    /// - Parameter layout: The simulated window layout.
    func debugUpdateDismissBar(for layout: DeviceLayout) {
        updateDismissBar(layout: layout)
    }

    /// Whether the opaque Dismiss bar is currently visible.
    var debugDismissBarIsVisible: Bool { !bar.isHidden }
    #endif
}

// MARK: - Collection model

/// One native collection item in the What's New reading order.
struct UKWhatsNewItem: Hashable {
    enum Kind: Hashable {
        case entryHeading, sectionHeading, bullet
    }

    let identifier: String
    let kind: Kind
    let text: String
    let topSpacing: CGFloat

    /// Flattens release-note entries while retaining their stack-equivalent vertical rhythm.
    ///
    /// - Parameter entries: Display-ready release notes.
    /// - Returns: Heading and bullet items with stable identities and leading spacing.
    static func flatten(_ entries: [ChangelogEntry]) -> [UKWhatsNewItem] {
        var result: [UKWhatsNewItem] = []
        for (entryIndex, entry) in entries.enumerated() {
            let entrySpacing: CGFloat = result.isEmpty ? 0 : 28
            var hasEntryContent = false
            if let heading = entry.displayHeading {
                result.append(
                    UKWhatsNewItem(
                        identifier: "entry-\(entryIndex)-heading",
                        kind: .entryHeading,
                        text: heading,
                        topSpacing: entrySpacing
                    ))
                hasEntryContent = true
            }
            for (sectionIndex, section) in entry.sections.enumerated() {
                let sectionSpacing: CGFloat =
                    sectionIndex == 0
                    ? (hasEntryContent ? 16 : entrySpacing)
                    : 16
                var hasSectionContent = false
                if !section.title.isEmpty {
                    result.append(
                        UKWhatsNewItem(
                            identifier: "entry-\(entryIndex)-section-\(sectionIndex)-heading",
                            kind: .sectionHeading,
                            text: section.displayTitle,
                            topSpacing: sectionSpacing
                        ))
                    hasSectionContent = true
                }
                for (itemIndex, text) in section.items.enumerated() {
                    result.append(
                        UKWhatsNewItem(
                            identifier: "entry-\(entryIndex)-section-\(sectionIndex)-item-\(itemIndex)",
                            kind: .bullet,
                            text: text,
                            topSpacing: (itemIndex == 0
                                ? (hasSectionContent ? 10 : sectionSpacing)
                                : 10)
                        ))
                }
            }
        }
        return result
    }
}

// MARK: - Typography

/// Fonts and paragraph rules shared by every pooled What's New cell for one rendered trait set.
@MainActor
enum UKWhatsNewTypography {
    struct Values {
        let entryHeading: UIFont
        let sectionHeading: UIFont
        let bulletFont: UIFont
        let bulletWidth: CGFloat
        let bulletHeight: CGFloat
        let bulletBaselineOffset: CGFloat
        let bulletTextFont: UIFont
        let bulletParagraph: NSParagraphStyle
    }

    private static var cache: [UKRenderedTraitInputs: Values] = [:]

    /// Resolves the complete typography bundle once per trait set.
    ///
    /// - Parameter traits: The collection's rendered traits.
    /// - Returns: Cached fonts and paragraph spacing.
    static func values(for traits: UITraitCollection) -> Values {
        let key = UKRenderedTraitInputs(traits)
        if let value = cache[key] { return value }
        var value: Values!
        traits.performAsCurrent {
            let paragraph = NSMutableParagraphStyle()
            paragraph.setParagraphStyle(UKFont.swiftUILeading(.subheadline, traits: traits))
            paragraph.lineBreakStrategy = UKWhatsNewBulletCell.lineBreakStrategy
            let bulletFont = UKFont.font(.body)
            let bulletTextFont = UKFont.font(.subheadline)
            let bulletSize = ("\u{2022}" as NSString).size(withAttributes: [.font: bulletFont])
            value = Values(
                entryHeading: UKFont.font(.title3, weight: .semibold),
                sectionHeading: UKFont.font(.headline),
                bulletFont: bulletFont,
                bulletWidth: ceil(bulletSize.width),
                bulletHeight: ceil(bulletFont.lineHeight),
                bulletBaselineOffset: (bulletTextFont.ascender - bulletFont.ascender).rounded(),
                bulletTextFont: bulletTextFont,
                bulletParagraph: paragraph
            )
        }
        if cache.count >= 16 { cache.removeAll(keepingCapacity: true) }
        cache[key] = value
        return value
    }

    #if DEBUG
    /// Number of stored trait bundles.
    static var debugCacheCount: Int { cache.count }
    /// Clears trait bundles for deterministic cache tests.
    static func debugResetCache() { cache.removeAll(keepingCapacity: true) }
    #endif
}

// MARK: - Layout cache

/// Pre-computes exact item heights and bullet attributed strings once per `(width, traits)` so
/// scrolling runs with zero self-sizing, zero Auto Layout and zero string allocation.
@MainActor
final class UKWhatsNewLayoutCache {
    struct Entry {
        let cellSize: CGSize
        let contentSize: CGSize
        let attributedText: NSAttributedString?
    }

    struct Prepared {
        let contentWidth: CGFloat
        let traits: UKRenderedTraitInputs
        let typography: UKWhatsNewTypography.Values
        let entries: [Entry]

        func entry(at index: Int) -> Entry? {
            entries.indices.contains(index) ? entries[index] : nil
        }
    }

    private var prepared: Prepared?
    private lazy var measureLabel: UKLabel = {
        let label = UKLabel(style: .subheadline)
        label.lineBreakStrategy = UKWhatsNewBulletCell.lineBreakStrategy
        return label
    }()

    /// Returns the cached layout for `(contentWidth, traits)`, recomputing only on width or trait change.
    func prepare(
        items: [UKWhatsNewItem], contentWidth: CGFloat, traits: UITraitCollection
    ) -> Prepared {
        let traitInputs = UKRenderedTraitInputs(traits)
        if let prepared,
           abs(prepared.contentWidth - contentWidth) <= 0.5,
           prepared.traits == traitInputs,
           prepared.entries.count == items.count {
            return prepared
        }
        let typography = UKWhatsNewTypography.values(for: traits)
        let bulletTextWidth = max(contentWidth - typography.bulletWidth - UKWhatsNewBulletCell.dotSpacing, 1)
        let bulletAttrs: [NSAttributedString.Key: Any] = [
            .font: typography.bulletTextFont,
            .foregroundColor: BrandUIColors.textPrimary,
            .paragraphStyle: typography.bulletParagraph,
        ]
        let entries: [Entry] = items.map { item in
            switch item.kind {
            case .entryHeading, .sectionHeading:
                measureLabel.attributedText = nil
                measureLabel.font =
                    item.kind == .entryHeading
                    ? typography.entryHeading : typography.sectionHeading
                measureLabel.text = item.text
                let raw = measureLabel.sizeThatFits(
                    CGSize(width: contentWidth, height: .greatestFiniteMagnitude)
                )
                let labelSize = CGSize(
                    width: min(ceil(raw.width), contentWidth), height: ceil(raw.height)
                )
                return Entry(
                    cellSize: CGSize(width: contentWidth, height: ceil(item.topSpacing + labelSize.height)),
                    contentSize: labelSize,
                    attributedText: nil
                )
            case .bullet:
                let attributed = NSAttributedString(string: item.text, attributes: bulletAttrs)
                measureLabel.font = typography.bulletTextFont
                measureLabel.attributedText = attributed
                let raw = measureLabel.sizeThatFits(
                    CGSize(width: bulletTextWidth, height: .greatestFiniteMagnitude)
                )
                let textSize = CGSize(width: bulletTextWidth, height: ceil(raw.height))
                return Entry(
                    cellSize: CGSize(width: contentWidth, height: ceil(item.topSpacing + textSize.height)),
                    contentSize: textSize,
                    attributedText: attributed
                )
            }
        }
        let next = Prepared(
            contentWidth: contentWidth, traits: traitInputs,
            typography: typography, entries: entries
        )
        prepared = next
        return next
    }

    func invalidate() {
        prepared = nil
    }
}

// MARK: - Cells

/// One What's New cell's pre-iOS 26 sheet-bar edge fade and covered-row policy.
///
/// The heading-less sheet-bar driver (``UKWhatsNewViewController/updateSheetRowFade()``)
/// is the only iOS 26 gate: on 26+ the registered `UKScrollEdge` owns the header fade and
/// this holder is never asked to update, so its mask stays `nil`. The cell applies the
/// returned covered-row decision to its own `accessibilityElementsHidden`; the holder never
/// touches interaction. Shared by the heading and bullet cells so the legacy fade exists in
/// exactly one place.
@MainActor
final class UKWhatsNewCellEdgeFade {
    private let maskedView: UIView
    private var edgeFade: UKPinnedHeaderEdgeFade?

    /// Binds the fade to the cell's content view.
    ///
    /// - Parameter maskedView: The view the gradient mask is applied to (the cell's
    ///   `contentView`).
    init(maskedView: UIView) {
        self.maskedView = maskedView
    }

    /// Updates the row mask and reports whether the row is wholly covered by the cut.
    ///
    /// - Parameters:
    ///   - frame: Row frame in the scroll view's coordinates.
    ///   - edge: Live sheet-bar edge in the scroll view's coordinates.
    ///   - visibleTop: Scroll view's visible top.
    ///   - fadeDepth: Current fade depth.
    /// - Returns: `true` when the row sits entirely under the covered cut and must be
    ///   hidden from accessibility; the caller assigns it to `accessibilityElementsHidden`.
    func updateFade(
        frame: CGRect, edge: CGFloat, visibleTop: CGFloat, fadeDepth: CGFloat
    ) -> Bool {
        if edgeFade == nil { edgeFade = UKPinnedHeaderEdgeFade(maskedView: maskedView) }
        edgeFade?.updateRow(top: frame.minY, edge: edge, depth: fadeDepth)
        return PinnedHeaderEdgeFade.hiddenInCut(
            rowTop: frame.minY, rowHeight: frame.height, edge: edge, visibleTop: visibleTop
        )
    }

    /// Clears the mask when the cell is reused, so a recycled row starts readable.
    func resetForReuse() {
        edgeFade?.updateRow(top: 0, edge: nil, depth: 0)
    }

    /// Re-lays-out the mask after the cell's bounds change.
    func layout() {
        edgeFade?.layout()
    }

    #if DEBUG
    /// Core Animation writes issued by this cell's legacy fade.
    var debugLayerWriteCount: Int { edgeFade?.debugLayerWriteCount ?? 0 }
    #endif
}

/// A leading-aligned entry or section heading cell with direct frame layout and one accessibility element.
@MainActor
final class UKWhatsNewHeadingCell: UKSelfSizingCell, UKBindingKeyed, UKPinnedFadeRow {
    static let reuseIdentifier = "UKWhatsNewHeadingCell"

    struct BindingKey: Equatable {
        let item: UKWhatsNewItem
        let traits: UKRenderedTraitInputs
    }

    private let label = UILabel()
    private var topSpacing: CGFloat = 0
    private var cachedFit: (key: BindingKey, width: CGFloat, labelSize: CGSize)?
    private var cellEdgeFade: UKWhatsNewCellEdgeFade?
    private var fontRefresh: UKFontRefresh?
    private var boundItem: UKWhatsNewItem?
    var ukLastBindingKey: BindingKey?
    #if DEBUG
    private(set) var debugFullConfigureCount = 0
    var debugLabel: UILabel { label }
    #endif

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = nil
        contentView.backgroundColor = nil
        label.textColor = BrandUIColors.textPrimary
        label.numberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.adjustsFontForContentSizeCategory = true
        label.accessibilityTraits.insert(.header)
        contentView.addSubview(label)
        isAccessibilityElement = false
        accessibilityElements = [label]
        fontRefresh = UKFontRefresh(self) { [weak self] in
            self?.refreshTypography(using: UITraitCollection.current)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Binds one entry or section heading.
    ///
    /// - Parameters:
    ///   - item: Heading item in the flattened notes.
    ///   - traits: The owning collection's traits.
    ///   - precomputedLabelSize: Optional cached label size from `UKWhatsNewLayoutCache`.
    func configure(
        _ item: UKWhatsNewItem, traits: UITraitCollection,
        precomputedTraits: UKRenderedTraitInputs? = nil,
        precomputedTypography: UKWhatsNewTypography.Values? = nil,
        precomputedLabelSize: CGSize? = nil,
        precomputedContentWidth: CGFloat? = nil
    ) {
        boundItem = item
        let key = BindingKey(item: item, traits: precomputedTraits ?? UKRenderedTraitInputs(traits))
        guard ukBindingDidChange(key) else { return }
        #if DEBUG
        debugFullConfigureCount += 1
        #endif
        let typography = precomputedTypography ?? UKWhatsNewTypography.values(for: traits)
        label.text = item.text
        label.font =
            item.kind == .entryHeading
            ? typography.entryHeading : typography.sectionHeading
        topSpacing = item.topSpacing
        if let precomputedLabelSize, let precomputedContentWidth {
            cachedFit = (key, precomputedContentWidth, precomputedLabelSize)
        } else {
            cachedFit = nil
        }
        setNeedsLayout()
    }

    private func measuredLabelSize(for cellWidth: CGFloat) -> CGSize {
        let width = max(cellWidth, 1)
        if let fit = cachedFit, fit.key == ukLastBindingKey, abs(fit.width - width) <= 0.5 {
            return fit.labelSize
        }
        let raw = label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let size = CGSize(width: min(ceil(raw.width), width), height: ceil(raw.height))
        if let key = ukLastBindingKey {
            cachedFit = (key, width, size)
        }
        return size
    }

    override func preferredLayoutAttributesFitting(
        _ layoutAttributes: UICollectionViewLayoutAttributes
    ) -> UICollectionViewLayoutAttributes {
        let attributes = layoutAttributes.copy() as! UICollectionViewLayoutAttributes
        let width = layoutAttributes.size.width
        guard width > 0 else { return attributes }
        let labelSize = measuredLabelSize(for: width)
        attributes.size = CGSize(width: width, height: ceil(topSpacing + labelSize.height))
        return attributes
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = contentView.bounds.width
        if width > 0 {
            let labelSize = measuredLabelSize(for: width)
            let isRTL = effectiveUserInterfaceLayoutDirection == .rightToLeft
            let x = isRTL ? max(width - labelSize.width, 0) : 0
            let nextFrame = CGRect(x: x, y: topSpacing, width: labelSize.width, height: labelSize.height)
            if label.frame != nextFrame { label.frame = nextFrame }
        }
        cellEdgeFade?.layout()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        cellEdgeFade?.resetForReuse()
        if accessibilityElementsHidden { accessibilityElementsHidden = false }
    }

    /// Fades only this row when it crosses the pre-iOS 26 sheet edge. The sheet-bar driver
    /// (``UKWhatsNewViewController/updateSheetRowFade()``) is the only iOS 26 gate, so this
    /// is never invoked on 26+.
    func updateFade(frame: CGRect, edge: CGFloat, visibleTop: CGFloat, fadeDepth: CGFloat) {
        let fade = cellEdgeFade ?? UKWhatsNewCellEdgeFade(maskedView: contentView)
        cellEdgeFade = fade
        accessibilityElementsHidden = fade.updateFade(
            frame: frame, edge: edge, visibleTop: visibleTop, fadeDepth: fadeDepth
        )
    }

    private func refreshTypography(using traits: UITraitCollection) {
        guard let item = boundItem else { return }
        configure(item, traits: traits)
    }

    #if DEBUG
    /// Number of Core Animation writes issued by this cell's legacy fade.
    var debugFadeLayerWriteCount: Int { cellEdgeFade?.debugLayerWriteCount ?? 0 }
    #endif
}

/// A direct frame-laid-out bullet row; the decorative bullet is excluded from accessibility.
@MainActor
final class UKWhatsNewBulletCell: UKSelfSizingCell, UKBindingKeyed, UKPinnedFadeRow {
    static let reuseIdentifier = "UKWhatsNewBulletCell"
    static let lineBreakStrategy = NSParagraphStyle.LineBreakStrategy.standard
    static let dotSpacing: CGFloat = 8

    struct BindingKey: Equatable {
        let item: UKWhatsNewItem
        let traits: UKRenderedTraitInputs
    }

    private let dot = UILabel()
    private let text = UILabel()
    private var topSpacing: CGFloat = 0
    private var dotWidth: CGFloat = 8
    private var dotHeight: CGFloat = 21
    private var dotBaselineOffset: CGFloat = -2
    private var cachedFit: (key: BindingKey, width: CGFloat, textSize: CGSize)?
    private var cellEdgeFade: UKWhatsNewCellEdgeFade?
    private var fontRefresh: UKFontRefresh?
    private var boundItem: UKWhatsNewItem?
    var ukLastBindingKey: BindingKey?
    #if DEBUG
    private(set) var debugFullConfigureCount = 0
    var debugDot: UILabel { dot }
    var debugText: UILabel { text }
    #endif

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = nil
        contentView.backgroundColor = nil
        dot.text = "\u{2022}"
        dot.textColor = BrandUIColors.textPrimary
        dot.numberOfLines = 1
        dot.adjustsFontForContentSizeCategory = true
        dot.isAccessibilityElement = false
        dot.accessibilityElementsHidden = true
        text.textColor = BrandUIColors.textPrimary
        text.numberOfLines = 0
        text.lineBreakMode = .byWordWrapping
        text.lineBreakStrategy = Self.lineBreakStrategy
        text.adjustsFontForContentSizeCategory = true
        contentView.addSubview(dot)
        contentView.addSubview(text)
        isAccessibilityElement = false
        accessibilityElements = [text]
        fontRefresh = UKFontRefresh(self) { [weak self] in
            self?.refreshTypography(using: UITraitCollection.current)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Binds one bullet with a shared Dynamic Type typography bundle.
    ///
    /// - Parameters:
    ///   - item: Bullet item in the flattened notes.
    ///   - traits: The owning collection's traits.
    ///   - precomputedAttributedText: Optional pre-built attributed string from `UKWhatsNewLayoutCache`.
    ///   - precomputedTextSize: Optional pre-measured text size from `UKWhatsNewLayoutCache`.
    func configure(
        _ item: UKWhatsNewItem, traits: UITraitCollection,
        precomputedTraits: UKRenderedTraitInputs? = nil,
        precomputedTypography: UKWhatsNewTypography.Values? = nil,
        precomputedAttributedText: NSAttributedString? = nil,
        precomputedTextSize: CGSize? = nil
    ) {
        boundItem = item
        let key = BindingKey(item: item, traits: precomputedTraits ?? UKRenderedTraitInputs(traits))
        guard ukBindingDidChange(key) else { return }
        #if DEBUG
        debugFullConfigureCount += 1
        #endif
        let typography = precomputedTypography ?? UKWhatsNewTypography.values(for: traits)
        if dot.font != typography.bulletFont { dot.font = typography.bulletFont }
        dotWidth = typography.bulletWidth
        dotHeight = typography.bulletHeight
        dotBaselineOffset = typography.bulletBaselineOffset
        if text.font != typography.bulletTextFont { text.font = typography.bulletTextFont }
        text.attributedText = precomputedAttributedText ?? NSAttributedString(
            string: item.text,
            attributes: [
                .font: typography.bulletTextFont,
                .foregroundColor: BrandUIColors.textPrimary,
                .paragraphStyle: typography.bulletParagraph,
            ]
        )
        topSpacing = item.topSpacing
        if let precomputedTextSize {
            cachedFit = (key, precomputedTextSize.width + dotWidth + Self.dotSpacing, precomputedTextSize)
        } else {
            cachedFit = nil
        }
        setNeedsLayout()
    }

    private func measuredTextSize(for cellWidth: CGFloat) -> CGSize {
        let width = max(cellWidth, 1)
        if let fit = cachedFit, fit.key == ukLastBindingKey, abs(fit.width - width) <= 0.5 {
            return fit.textSize
        }
        let textWidth = max(width - dotWidth - Self.dotSpacing, 1)
        let raw = text.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude))
        let size = CGSize(width: textWidth, height: ceil(raw.height))
        if let key = ukLastBindingKey {
            cachedFit = (key, width, size)
        }
        return size
    }

    override func preferredLayoutAttributesFitting(
        _ layoutAttributes: UICollectionViewLayoutAttributes
    ) -> UICollectionViewLayoutAttributes {
        let attributes = layoutAttributes.copy() as! UICollectionViewLayoutAttributes
        let width = layoutAttributes.size.width
        guard width > 0 else { return attributes }
        let textSize = measuredTextSize(for: width)
        attributes.size = CGSize(width: width, height: ceil(topSpacing + textSize.height))
        return attributes
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = contentView.bounds.width
        if width > 0 {
            let textSize = measuredTextSize(for: width)
            let isRTL = effectiveUserInterfaceLayoutDirection == .rightToLeft
            let dotX = isRTL ? max(width - dotWidth, 0) : 0
            let textX = isRTL ? 0 : dotWidth + Self.dotSpacing
            let dotFrame = CGRect(
                x: dotX, y: topSpacing + dotBaselineOffset, width: dotWidth, height: dotHeight
            )
            let textFrame = CGRect(
                x: textX, y: topSpacing, width: textSize.width, height: textSize.height
            )
            if dot.frame != dotFrame { dot.frame = dotFrame }
            if text.frame != textFrame { text.frame = textFrame }
        }
        cellEdgeFade?.layout()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        cellEdgeFade?.resetForReuse()
        if accessibilityElementsHidden { accessibilityElementsHidden = false }
    }

    /// Fades only this row when it crosses the pre-iOS 26 sheet edge. The sheet-bar driver
    /// (``UKWhatsNewViewController/updateSheetRowFade()``) is the only iOS 26 gate, so this
    /// is never invoked on 26+.
    func updateFade(frame: CGRect, edge: CGFloat, visibleTop: CGFloat, fadeDepth: CGFloat) {
        let fade = cellEdgeFade ?? UKWhatsNewCellEdgeFade(maskedView: contentView)
        cellEdgeFade = fade
        accessibilityElementsHidden = fade.updateFade(
            frame: frame, edge: edge, visibleTop: visibleTop, fadeDepth: fadeDepth
        )
    }

    private func refreshTypography(using traits: UITraitCollection) {
        guard let item = boundItem else { return }
        configure(item, traits: traits)
    }

    #if DEBUG
    /// Number of Core Animation writes issued by this cell's legacy fade.
    var debugFadeLayerWriteCount: Int { cellEdgeFade?.debugLayerWriteCount ?? 0 }
    #endif
}

// MARK: - Presentation

/// Builds and presents What's New: the launch presentation once per changelog, Settings' replay
/// and the Help menu's command.
@MainActor
enum UKWhatsNew {
    /// The sheet's navigation controller, configured as ``View/whatsNewPresentation``: a full
    /// cover on iPhone and iPad, a sheet on every iPhone Duo pose (``WhatsNewPresentationStyle``).
    /// The sheet's form/page style comes from the layout's window width class — the same
    /// published layout ``UKSheet/present(_:from:title:closeIdentifier:size:sizing:coverage:onClose:completion:)``
    /// reads — so What's New and Privacy Policy size identically on the same window.
    ///
    /// - Parameters:
    ///   - layout: The window's layout.
    ///   - onDismiss: Called when the user closes the sheet; the caller dismisses and records.
    /// - Returns: The controller to present.
    static func make(layout: DeviceLayout, onDismiss: @escaping () -> Void)
        -> UKSheetNavigationController
    {
        let version = WhatsNewGate.appVersion()
        let page = UKWhatsNewViewController(version: version, onDismiss: onDismiss)
        let usesSheet = WhatsNewPresentationStyle.usesSheet(layout)
        let sheet = UKSheet.make(
            page, title: WhatsNewSheet.title(version: version), closeIdentifier: "fst.whats-new.close",
            size: .large,
            regularWidth: layout.windowWidthClass == .regular,
            coverage: usesSheet ? .sheet : .fullScreen,
            onClose: onDismiss
        )
        sheet.view.backgroundColor = BrandUIColors.cardBackground
        return sheet
    }

    /// Presents What's New from a Settings replay: Dismiss or Close records the changelog seen.
    ///
    /// - Parameters:
    ///   - session: The shared session (unused beyond symmetry with the shell factory).
    ///   - presenter: The controller to present from.
    static func present(session: FestivalSession, from presenter: UIViewController) {
        weak var weakSheet: UKSheetNavigationController?
        let sheet = make(layout: presenter.ukWindowLayout) {
            ChangelogSeenStore().markSeen(version: WhatsNewGate.appVersion())
            weakSheet?.dismiss(animated: true)
        }
        weakSheet = sheet
        presenter.present(sheet, animated: true)
    }

    /// The Help menu's What's New sheet content (the shell presents it).
    ///
    /// - Parameter session: The shared session.
    /// - Returns: The sheet to present; Dismiss and Close dismiss it.
    static func shellSheet(_ session: FestivalSession) -> UIViewController {
        weak var weakSheet: UKSheetNavigationController?
        let layout = UIApplication.shared.ukKeyShell?.layout ?? .standardPhone
        let sheet = make(layout: layout) {
            ChangelogSeenStore().markSeen(version: WhatsNewGate.appVersion())
            weakSheet?.dismiss(animated: true)
        }
        weakSheet = sheet
        return sheet
    }
}

// MARK: - Launch presentation

/// Presents "What's New" once per changelog after the launch page's first-run carousel, and
/// persists dismissal (``WhatsNewLaunchModifier``), through the shared ``WhatsNewLauncher``.
@MainActor
final class UKWhatsNewLaunch {
    private let session: FestivalSession
    private weak var shell: UKRootViewController?
    private var presented = false
    private let observations = UKObservationBag()

    /// Starts the launch flow for a window.
    ///
    /// - Parameters:
    ///   - session: Shared session (its first-run coordinator arbitrates the one onboarding sheet).
    ///   - shell: The window root that presents the sheet.
    init(session: FestivalSession, shell: UKRootViewController) {
        self.session = session
        self.shell = shell
        Task { await presentWhenSettled() }
        var first = true
        observations.observe { [weak self] in
            guard let self else { return }
            let key = session.firstRunCenter.activeKey
            if first {
                first = false
                return
            }
            guard key == nil else { return }
            Task { await self.presentWhenSettled() }
        }
    }

    /// Wait for the launch carousel to claim the slot, then present if nothing else holds it.
    private func presentWhenSettled() async {
        let launcher = WhatsNewLauncher.shared
        guard launcher.resolveIfNeeded(), !presented else { return }
        try? await Task.sleep(for: WhatsNewGate.settleDelay)
        guard !presented, let shell, shell.view.window != nil,
            launcher.claim(in: session.firstRunCenter)
        else { return }
        presented = true
        weak var weakSheet: UKSheetNavigationController?
        let finish = { [weak self] in
            guard let self else { return }
            weakSheet?.dismiss(animated: true) { [weak self] in
                guard let self else { return }
                launcher.finish(in: session.firstRunCenter)
                presented = false
            }
        }
        let sheet = UKWhatsNew.make(layout: shell.layout, onDismiss: finish)
        weakSheet = sheet
        (shell.presentedViewController ?? shell).present(sheet, animated: true)
    }
}

extension UIApplication {
    /// The shell of the key window, if the app is showing one.
    var ukKeyShell: UKRootViewController? {
        connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            .first { $0.isKeyWindow }?.rootViewController as? UKRootViewController
    }
}
#endif
