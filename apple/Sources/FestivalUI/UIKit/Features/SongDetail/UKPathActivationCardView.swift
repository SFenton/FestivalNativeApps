#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

/// The canonical Path activation card shared by production and first-run text views.
@MainActor
final class UKPathActivationCardView: UIView {
    private let card = UKCardView(cornerRadius: 12)

    /// Creates one fully described path activation.
    ///
    /// - Parameters:
    ///   - row: Activation values to render.
    ///   - identifierPrefix: Identifier family for the card.
    init(row: PathActivationRow, identifierPrefix: String = "fst.paths.activation") {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)
        NSLayoutConstraint.activate([
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            card.topAnchor.constraint(equalTo: topAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        let frets = UIStackView(arrangedSubviews: SongPathsActivation.frets.map { name in
            let square = UIView()
            square.layer.cornerRadius = 4
            if row.frets.contains(name), let rgb = SongPathsActivation.fretRGB(name) {
                square.backgroundColor = UIColor(
                    red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1
                )
            } else {
                square.backgroundColor = BrandUIColors.surfaceMuted
                square.layer.borderWidth = 2
                square.layer.borderColor = BrandUIColors.borderSubtle.cgColor
            }
            NSLayoutConstraint.activate([
                square.widthAnchor.constraint(equalToConstant: 22),
                square.heightAnchor.constraint(equalToConstant: 22),
            ])
            return square
        })
        frets.spacing = 4
        let note = UIStackView(arrangedSubviews: [caption("Note"), frets])
        note.axis = .vertical
        note.spacing = 8
        note.alignment = .leading

        let values = UKPathValuesView(columns: [
            value(
                "Beat",
                row.beat.formatted(.number.precision(.fractionLength(2)))
            ),
            value("Time", SongPathsActivation.time(row.seconds)),
            value("Score", row.scoreBeforeActivation?.formatted()),
        ])
        let overdrive: UIView
        if let amount = row.odPercent {
            overdrive = UKOverdriveBarView(percent: amount)
        } else {
            overdrive = UKLabel("\u{2014}", style: .body, weight: .semibold)
        }
        let od = UIStackView(arrangedSubviews: [caption("Overdrive"), overdrive])
        od.axis = .vertical
        od.spacing = 8
        od.alignment = .fill

        let column = UIStackView(arrangedSubviews: [note, values, od])
        column.axis = .vertical
        column.spacing = 16
        column.isUserInteractionEnabled = false
        column.accessibilityElementsHidden = true
        card.embed(column, insets: UIEdgeInsets(top: 12, left: 16, bottom: 12, right: 16))

        isAccessibilityElement = true
        accessibilityTraits = .staticText
        accessibilityLabel = "Activation \(row.number)"
        accessibilityValue = SongPathsActivation.spokenValue(row)
        accessibilityIdentifier = "\(identifierPrefix).\(row.number)"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func caption(_ text: String) -> UILabel {
        let label = UKLabel(text.uppercased(), style: .caption1, weight: .semibold)
        label.isAccessibilityElement = false
        return label
    }

    private func value(_ label: String, _ text: String?) -> UIView {
        let labelView = UKLabel(
            text ?? "\u{2014}", style: .body, weight: .semibold,
            monospacedDigit: true, lines: 1
        )
        labelView.adjustsFontSizeToFitWidth = true
        labelView.minimumScaleFactor = 0.8
        let column = UIStackView(arrangedSubviews: [caption(label), labelView])
        column.axis = .vertical
        column.spacing = 4
        return column
    }
}

/// Beat, Time and Score side by side when the three equal columns fit.
final class UKPathValuesView: UIView {
    private let stack = UIStackView()
    private let columns: [UIView]

    init(columns: [UIView]) {
        self.columns = columns
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        columns.forEach(stack.addArrangedSubview)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        apply(sideBySide: true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func apply(sideBySide: Bool) {
        let axis: NSLayoutConstraint.Axis = sideBySide ? .horizontal : .vertical
        guard stack.axis != axis else { return }
        stack.axis = axis
        stack.distribution = sideBySide ? .fillEqually : .fill
        stack.spacing = sideBySide
            ? PathActivationValuesLayout.columnSpacing
            : PathActivationValuesLayout.stackSpacing
        stack.alignment = sideBySide ? .top : .fill
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let widths = columns.map {
            $0.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width
        }
        let fits = !UKFont.isAccessibilitySize(traitCollection)
            && PathActivationValuesLayout.fitsSideBySide(
                widths: widths, available: bounds.width
            )
        if (stack.axis == .horizontal) != fits {
            apply(sideBySide: fits)
            setNeedsLayout()
        }
    }
}

/// The activation's amber overdrive bar, spoken by its containing card.
final class UKOverdriveBarView: UIView {
    init(percent: Double) {
        super.init(frame: .zero)
        let clamped = Int(min(max(percent, 0), 100).rounded())
        let bar = UIProgressView(progressViewStyle: .default)
        bar.progress = Float(clamped) / 100
        bar.progressTintColor = BrandUIColors.statusAmber
        bar.trackTintColor = UIColor.white.withAlphaComponent(0.2)
        bar.transform = CGAffineTransform(scaleX: 1, y: 2)
        bar.setContentHuggingPriority(.defaultLow, for: .horizontal)
        bar.widthAnchor.constraint(greaterThanOrEqualToConstant: 80).isActive = true
        let text = UKLabel(
            "\(clamped)%", style: .body, weight: .semibold,
            monospacedDigit: true, lines: 1, alignment: .right
        )
        text.widthAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
        let row = UIStackView(arrangedSubviews: [bar, text])
        row.spacing = 12
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        isAccessibilityElement = false
        accessibilityElementsHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
#endif
