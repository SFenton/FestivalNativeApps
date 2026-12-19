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
        var showsChevron = false
    }

    /// Native inline or stacked placement of the percentile field.
    enum Layout {
        case inline
        case stacked
    }

    private let inset: CGFloat = 10
    private var content: UIStackView?
    private var songInfo: UKSongInfoView?
    private var infoHeight: NSLayoutConstraint?
    private(set) var percentileField: UKSongMetadataFieldView?
    private var model = Model(title: nil, subtitle: nil, albumArt: nil, percentile: nil)
    private var layout: Layout = .inline
    private let chevron = UIImageView(image: UIImage(systemName: "chevron.forward"))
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
        chevron.tintColor = BrandUIColors.textMuted
        chevron.preferredSymbolConfiguration = UIImage.SymbolConfiguration(font: UKFont.font(.footnote, weight: .semibold))
        chevron.setContentHuggingPriority(.required, for: .horizontal)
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
            songInfo = nil
            infoHeight = nil
            let art = UKArtworkTileView(size: 44)
            if let session {
                art.configure(raw: model.albumArt, session: session)
            }
            art.isAccessibilityElement = false
            let identityText: UIView
            if let titleText = model.title {
                let info = UKSongInfoView()
                let wraps = traits.preferredContentSizeCategory.isAccessibilityCategory
                info.configure(
                    title: titleText,
                    subtitle: model.subtitle ?? "",
                    wraps: wraps,
                    displayScale: traits.displayScale
                )
                let height = UKSongInfoView.fittingHeight(
                    width: 160, wraps: wraps, traits: traits
                )
                infoHeight = info.heightAnchor.constraint(equalToConstant: height)
                infoHeight?.isActive = true
                songInfo = info
                identityText = info
            } else {
                identityText = redactionLines()
            }
            let identity = UIStackView(arrangedSubviews: [art, identityText])
            if model.showsChevron { identity.addArrangedSubview(chevron) }
            identity.spacing = 12
            identity.alignment = .center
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
                var rows: [UIView] = [identity]
                if let field {
                    rows.append(UIStackView(arrangedSubviews: [UIView(), field]))
                }
                stack = UIStackView(arrangedSubviews: rows)
                stack.axis = .vertical
                stack.spacing = 6
                stack.alignment = .fill
            } else {
                stack = UIStackView(arrangedSubviews: [identity] + (field.map { [$0] } ?? []))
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

    /// Hides the disclosure in place while retaining its layout footprint.
    func setChevronVisible(_ visible: Bool) {
        chevron.alpha = visible ? 1 : 0
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let songInfo, let infoHeight else { return }
        let wraps = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        let width = songInfo.bounds.width > 0
            ? songInfo.bounds.width
            : max(1, bounds.width - 76)
        let height = UKSongInfoView.fittingHeight(
            width: width, wraps: wraps, traits: traitCollection
        )
        if abs(infoHeight.constant - height) > 0.5 {
            infoHeight.constant = height
            content?.setNeedsLayout()
            invalidateIntrinsicContentSize()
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
        var measured: CGFloat = 20
        traits.performAsCurrent {
            let field = model.percentile.map {
                UKSongMetadataFieldView(
                    field: .percentile(
                        $0, tier: SuggestionSongRowView.tier($0)
                    ),
                    traits: traits
                )
            }
            let fieldSize = field?.intrinsicContentSize ?? .zero
            let textWidth: CGFloat
            if layout == .inline {
                textWidth = max(
                    1, width - 20 - 44 - 12 - 12 - max(0, fieldSize.width)
                )
            } else {
                textWidth = max(1, width - 20 - 44 - 12)
            }
            let wraps = traits.preferredContentSizeCategory.isAccessibilityCategory
            let infoHeight = UKSongInfoView.fittingHeight(
                width: textWidth, wraps: wraps, traits: traits
            )
            let identityHeight = max(44, infoHeight)
            measured += layout == .inline
                ? max(identityHeight, fieldSize.height)
                : identityHeight + 6 + fieldSize.height
        }
        let scale = max(1, traits.displayScale)
        return ceil(measured * scale) / scale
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
