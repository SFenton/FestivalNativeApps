#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

/// Shared song/title/art/percentile content used by Band Detail and the Statistics guide.
final class UKPercentileSongRowContent: UIView {
    /// The row's data-independent render values.
    struct Model: Equatable {
        let title: String?
        let subtitle: String?
        let albumArt: String?
        let percentile: String?
    }

    /// Native inline or stacked placement of the percentile field.
    enum Layout {
        case inline
        case stacked
    }

    private let inset: CGFloat = 10
    private var content: UIStackView?
    private(set) var percentileField: UKSongMetadataFieldView?
    private var model = Model(title: nil, subtitle: nil, albumArt: nil, percentile: nil)
    private var layout: Layout = .inline
    /// Nil titles render wordless redacted bars for the guide's unavailable-catalogue state.
    var isRedacted: Bool { model.title == nil }

    /// Creates production row content.
    ///
    /// - Parameters:
    ///   - model: Title, subtitle, artwork and percentile display.
    ///   - layout: Inline or stacked field placement.
    ///   - traits: Dynamic Type traits used for the field.
    ///   - session: Artwork cache owner; nil keeps a neutral tile.
    init(
        model: Model, layout: Layout, traits: UITraitCollection,
        session: FestivalSession?
    ) {
        self.model = model
        self.layout = layout
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isUserInteractionEnabled = false
        update(model: model, layout: layout, traits: traits, session: session)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Rebuilds the content hierarchy in place; callers preserve this outer view's identity.
    ///
    /// - Parameters:
    ///   - model: New song values.
    ///   - layout: Inline or stacked field placement.
    ///   - traits: Current Dynamic Type traits.
    ///   - session: Artwork cache owner; nil draws a neutral tile.
    func update(
        model: Model, layout: Layout, traits: UITraitCollection,
        session: FestivalSession?
    ) {
        self.model = model
        self.layout = layout
        traits.performAsCurrent {
            content?.removeFromSuperview()
            let art = UKArtworkTileView(size: 44)
            if let session {
                art.configure(raw: model.albumArt, session: session)
            }
            art.isAccessibilityElement = false
            let text: UIView
            if let titleText = model.title {
                let title = UKRowLabel(
                    titleText, font: UKFont.font(.subheadline, weight: .semibold)
                )
                var rows: [UIView] = [title]
                if let subtitleText = model.subtitle {
                    rows.append(UKRowLabel(subtitleText, font: UKFont.font(.caption1)))
                }
                let stack = UIStackView(arrangedSubviews: rows)
                stack.axis = .vertical
                stack.spacing = 2
                text = stack
            } else {
                text = redactionLines()
            }
            let info = UIStackView(arrangedSubviews: [art, text])
            info.spacing = 12
            info.alignment = .center
            let field = model.percentile.map {
                UKSongMetadataFieldView(
                    field: .percentile(
                        $0, tier: SuggestionSongRowView.tier($0)
                    ),
                    traits: traits
                )
            }
            percentileField = field
            field?.setContentHuggingPriority(.required, for: .horizontal)
            let stack: UIStackView
            if layout == .stacked {
                var rows: [UIView] = [info]
                if let field {
                    rows.append(UIStackView(arrangedSubviews: [UIView(), field]))
                }
                stack = UIStackView(arrangedSubviews: rows)
                stack.axis = .vertical
                stack.spacing = 6
                stack.alignment = .fill
            } else {
                stack = UIStackView(arrangedSubviews: [info] + (field.map { [$0] } ?? []))
                stack.axis = .horizontal
                stack.spacing = 12
                stack.alignment = .center
            }
            stack.translatesAutoresizingMaskIntoConstraints = false
            stack.isUserInteractionEnabled = false
            addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
                stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
                stack.topAnchor.constraint(equalTo: topAnchor, constant: inset),
                stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -inset),
            ])
            content = stack
            accessibilityElementsHidden = true
        }
    }

    /// Whether the production inline row has a full text column for the widest pill.
    ///
    /// - Parameters:
    ///   - width: Candidate row width.
    ///   - traits: Current Dynamic Type traits.
    /// - Returns: True when the measured text column is at least the production minimum.
    static func inlineFits(width: CGFloat, traits: UITraitCollection) -> Bool {
        guard !traits.preferredContentSizeCategory.isAccessibilityCategory else { return false }
        var fits = false
        traits.performAsCurrent {
            let widest = UKSongMetadataFieldView(
                field: .percentile(
                    "Top 100%", tier: SuggestionSongRowView.tier("Top 100%")
                ),
                traits: traits
            ).systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width
            let fieldWidth = max(80, widest)
            let textWidth = width - 20 - 44 - 24 - fieldWidth
            fits = textWidth >= UKFont.scaled(
                120, relativeTo: .subheadline, traits: traits
            )
        }
        return fits
    }

    /// Measures a complete content view at a required width.
    ///
    /// - Parameters:
    ///   - width: Row width.
    ///   - model: Render values.
    ///   - layout: Inline or stacked.
    ///   - traits: Live traits.
    /// - Returns: Pixel-ceiled content height including 10 pt padding.
    static func height(
        forWidth width: CGFloat, model: Model, layout: Layout, traits: UITraitCollection
    ) -> CGFloat {
        var measured: CGFloat = 0
        traits.performAsCurrent {
            let view = UKPercentileSongRowContent(
                model: model, layout: layout, traits: traits, session: nil
            )
            let scale = max(1, traits.displayScale)
            let fitted = view.systemLayoutSizeFitting(
                CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            ).height
            measured = ceil(fitted * scale) / scale
        }
        return measured
    }

    private func redactionLines() -> UIView {
        let holder = UIView()
        let title = UIView()
        let subtitle = UIView()
        for bar in [title, subtitle] {
            bar.backgroundColor = BrandUIColors.surfaceMuted
            bar.layer.cornerRadius = 4
            bar.layer.cornerCurve = .continuous
            holder.addSubview(bar)
            bar.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            holder.widthAnchor.constraint(equalToConstant: 100),
            title.leadingAnchor.constraint(equalTo: holder.leadingAnchor),
            title.topAnchor.constraint(equalTo: holder.topAnchor),
            title.heightAnchor.constraint(equalToConstant: 12),
            title.widthAnchor.constraint(equalToConstant: 100),
            subtitle.leadingAnchor.constraint(equalTo: holder.leadingAnchor),
            subtitle.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 6),
            subtitle.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
            subtitle.heightAnchor.constraint(equalToConstant: 10),
            subtitle.widthAnchor.constraint(equalToConstant: 72),
        ])
        holder.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return holder
    }
}

#endif
