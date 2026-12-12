#if os(iOS)
import FestivalCore
import UIKit

// MARK: - Guide-wide metrics

/// One cached layout solution per guide geometry and rendered-trait signature.
@MainActor
final class FirstRunDemoMetricsTable {
    /// Fixed minimum stage height; tall demos scroll within this invariant floor.
    static let minimumDemoHeight: CGFloat = 180

    struct Result {
        let plan: FirstRunModalLayout
        let minimumDemoWidth: CGFloat
        let stackedNarrationHeight: CGFloat
        let splitNarrationHeight: CGFloat
        let narrowSplitNarrationHeight: CGFloat
    }

    private struct Signature: Hashable {
        let width: Int
        let height: Int
        let safeArea: [Int]
        let contentSizeCategory: String
        let legibilityWeight: Int
        let barAxis: String
        let horizontalSizeClass: Int
    }

    private let page: FirstRunPageKey
    private let slides: [FirstRunSlide]
    private let session: FestivalSession
    private let scoreHistoryEntries: [ScoreHistoryEntry]
    private var cache: [Signature: Result] = [:]

    /// Creates a guide-wide metrics table.
    init(
        page: FirstRunPageKey, slides: [FirstRunSlide], session: FestivalSession,
        scoreHistoryEntries: [ScoreHistoryEntry]
    ) {
        self.page = page
        self.slides = slides
        self.session = session
        self.scoreHistoryEntries = scoreHistoryEntries
    }

    /// Returns the invariant plan for the supplied geometry and traits.
    func resolve(
        containerSize: CGSize, safeAreaInsets: UIEdgeInsets, traits: UITraitCollection,
        layout: DeviceLayout, leadingMargin: Double, trailingMargin: Double,
        minimumNarrationLineHeight: Double
    ) -> Result {
        let signature = Signature(
            width: Int(containerSize.width.rounded()),
            height: Int(containerSize.height.rounded()),
            safeArea: [
                Int(safeAreaInsets.top.rounded()), Int(safeAreaInsets.left.rounded()),
                Int(safeAreaInsets.bottom.rounded()), Int(safeAreaInsets.right.rounded()),
            ],
            contentSizeCategory: traits.preferredContentSizeCategory.rawValue,
            legibilityWeight: traits.legibilityWeight.rawValue,
            barAxis: layout.sectionChrome.isVerticalBar ? "vertical" : "horizontal",
            horizontalSizeClass: traits.horizontalSizeClass.rawValue
        )
        if let cached = cache[signature] { return cached }

        let width = Double(containerSize.width)
        let stackedWidth = max(
            0, min(720, width - leadingMargin - trailingMargin)
        )
        let minimumDemoWidth = slides.map {
            demoMetrics(for: $0, traits: traits, layout: layout).minimumWidth
        }.max() ?? 0
        let maximumDemoWidth = min(
            360, max(0, stackedWidth - 16 - 220)
        )
        let preferredDemoWidth = min(
            360, 0.52 * max(0, stackedWidth - 16), maximumDemoWidth
        )
        let demoWidth = min(
            maximumDemoWidth,
            max(Double(minimumDemoWidth), preferredDemoWidth)
        )
        let splitTextWidth = max(0, max(220, stackedWidth - 16 - demoWidth) - 48)
        let narrowDemoWidth = FirstRunModalLayout.splitNarrowDemoWidth(
            minimumDemoWidth: Double(minimumDemoWidth)
        )
        let narrowSplitTextWidth = max(
            0, max(220, stackedWidth - 16 - narrowDemoWidth) - 48
        )
        let stackedNarrationHeight = maximumNarrationHeight(
            width: max(0, CGFloat(stackedWidth - 48)), traits: traits
        )
        let splitNarrationHeight = maximumNarrationHeight(
            width: splitTextWidth, traits: traits
        )
        let narrowSplitNarrationHeight = maximumNarrationHeight(
            width: narrowSplitTextWidth, traits: traits
        )
        let plan = FirstRunModalLayout.solve(.init(
            width: width, height: Double(containerSize.height),
            leadingMargin: leadingMargin, trailingMargin: trailingMargin,
            stackedNarrationHeight: Double(stackedNarrationHeight),
            splitNarrationHeight: Double(splitNarrationHeight),
            narrowSplitNarrationHeight: narrowSplitTextWidth > splitTextWidth
                ? Double(narrowSplitNarrationHeight) : nil,
            minimumNarrationLineHeight: minimumNarrationLineHeight,
            minimumDemoHeight: Double(Self.minimumDemoHeight),
            minimumDemoWidth: Double(minimumDemoWidth),
            preferredDemoHeight: 300,
            stackedFooterHeight: FirstRunModalLayout.footerHeight,
            inlineFooterHeight: FirstRunModalLayout.footerHeight,
            singleSlide: slides.count == 1,
            preferBodyScrollOnOverflow: traits.preferredContentSizeCategory.isAccessibilityCategory
        ))
        let result = Result(
            plan: plan,
            minimumDemoWidth: minimumDemoWidth,
            stackedNarrationHeight: stackedNarrationHeight,
            splitNarrationHeight: splitNarrationHeight,
            narrowSplitNarrationHeight: narrowSplitNarrationHeight
        )
        cache[signature] = result
        return result
    }

    private func demoMetrics(
        for slide: FirstRunSlide, traits: UITraitCollection, layout: DeviceLayout
    ) -> FirstRunDemoMetrics {
        var result = FirstRunDemoMetrics()
        traits.performAsCurrent {
            let probe = UKFirstRunSlideView(
                page: page, slide: slide, session: session,
                scoreHistoryEntries: scoreHistoryEntries, preview: nil,
                layout: { layout }
            )
            probe.traitOverrides.preferredContentSizeCategory =
                traits.preferredContentSizeCategory
            probe.traitOverrides.horizontalSizeClass = traits.horizontalSizeClass
            probe.updateTraitsIfNeeded()
            result = probe.demoMetrics
        }
        return result
    }

    private func maximumNarrationHeight(
        width: CGFloat, traits: UITraitCollection
    ) -> CGFloat {
        slides.flatMap { slide -> [(title: String, description: String)] in
            guard slide.id == "songs-navigation" else {
                return [(
                    slide.title,
                    FirstRunCopy.touch(
                        slideID: slide.id, catalogue: slide.description
                    )
                )]
            }
            return UKFirstRunNavigationDemo.Variant.allCases.map { variant in
                (
                    slide.title,
                    UKFirstRunNavigationDemo.narration(
                        for: variant, catalogue: slide
                    )
                )
            }
        }.map { narration in
            Self.narrationHeight(
                title: narration.title, description: narration.description,
                width: width, traits: traits
            )
        }.max() ?? 0
    }

    private static func narrationHeight(
        title: String, description: String, width: CGFloat, traits: UITraitCollection
    ) -> CGFloat {
        guard width > 0 else { return 0 }
        var result: CGFloat = 0
        traits.performAsCurrent {
            let titleLabel = UKLabel(
                title, style: .title2, weight: .bold, alignment: .center
            )
            let body = UKLabel(
                description, style: .subheadline, alignment: .center
            )
            titleLabel.adjustsFontForContentSizeCategory = true
            body.adjustsFontForContentSizeCategory = true
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            paragraph.lineSpacing = 2
            body.attributedText = NSAttributedString(
                string: description, attributes: [.paragraphStyle: paragraph]
            )
            let size = CGSize(
                width: width, height: .greatestFiniteMagnitude
            )
            result = ceil(
                titleLabel.sizeThatFits(size).height + 10
                    + body.sizeThatFits(size).height
            )
        }
        return result
    }
}
#endif
