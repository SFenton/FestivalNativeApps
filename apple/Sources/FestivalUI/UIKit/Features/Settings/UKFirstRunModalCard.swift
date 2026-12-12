#if os(iOS)
import UIKit

// MARK: - Modal form card

/// An opaque, grouped-form card used by native first-run demonstrations.
@MainActor
final class UKFirstRunModalCard: UIView {
    /// The inset body where demo rows are arranged.
    let contentView = UIView()

    private let card = UIView()
    private var accessibilityObserver: UKAccessibilityObserver?
    private let headerLabel: UKLabel?

    /// Creates an optional headed form card.
    ///
    /// - Parameter header: A section label drawn above the card, aligned with its form inset.
    init(header: String? = nil) {
        headerLabel = header.map { UKLabel($0, style: .headline) }
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = false

        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = UKGroupSectionView.formFill
        card.layer.cornerCurve = .continuous
        card.layer.cornerRadius = UKGroupSectionView.formCornerRadius
        card.clipsToBounds = true
        addSubview(card)
        contentView.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(contentView)

        if let headerLabel {
            headerLabel.translatesAutoresizingMaskIntoConstraints = false
            addSubview(headerLabel)
            NSLayoutConstraint.activate([
                headerLabel.leadingAnchor.constraint(
                    equalTo: leadingAnchor, constant: UKGroupSectionView.formInset
                ),
                headerLabel.trailingAnchor.constraint(
                    equalTo: trailingAnchor, constant: -UKGroupSectionView.formInset
                ),
                headerLabel.topAnchor.constraint(equalTo: topAnchor),
                card.topAnchor.constraint(
                    equalTo: headerLabel.bottomAnchor, constant: 10
                ),
            ])
        } else {
            card.topAnchor.constraint(equalTo: topAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor),
            contentView.leadingAnchor.constraint(
                equalTo: card.leadingAnchor, constant: UKGroupSectionView.formInset
            ),
            contentView.trailingAnchor.constraint(
                equalTo: card.trailingAnchor, constant: -UKGroupSectionView.formInset
            ),
            contentView.topAnchor.constraint(equalTo: card.topAnchor),
            contentView.bottomAnchor.constraint(equalTo: card.bottomAnchor),
        ])

        registerForTraitChanges([
            UITraitAccessibilityContrast.self,
            UITraitDisplayScale.self,
        ]) { (card: UKFirstRunModalCard, _) in
            card.updateBorder()
        }
        accessibilityObserver = UKAccessibilityObserver { [weak self] in
            self?.updateBorder()
        }
        updateBorder()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        card.layoutIfNeeded()
    }

    private func updateBorder() {
        let increasedContrast = UIAccessibility.isDarkerSystemColorsEnabled
            || UKAccessibility.systemIncreasedContrast(traitCollection)
            || UKAccessibility.moreContrast
        if increasedContrast {
            card.layer.borderWidth = 1
            card.layer.borderColor = UIColor.label.withAlphaComponent(0.35).cgColor
        } else {
            let scale = window?.screen.scale ?? UIScreen.main.scale
            card.layer.borderWidth = 1 / max(1, scale)
            card.layer.borderColor = UIColor.separator.cgColor
        }
    }
}
#endif
