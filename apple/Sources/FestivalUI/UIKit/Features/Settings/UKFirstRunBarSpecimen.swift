#if os(iOS)
import FestivalCore
import UIKit

// MARK: - Production bar specimen

/// A read-only native toolbar specimen built from the real page-action factories.
@MainActor
final class UKFirstRunBarSpecimen: UIView, UKFirstRunDemoHosting {
    private enum Action {
        case shop(ShopStatusTone)
        case identity(ProfileIdentityAction)
    }

    private let slideID: String
    private let action: Action
    private let toolbar = UIToolbar()
    private let layout: () -> DeviceLayout
    private var lastChrome: DeviceLayout.SectionChrome?

    /// Resolves one production item for the represented slide.
    static func firstRunDemoMetrics(for traits: UITraitCollection) -> FirstRunDemoMetrics {
        FirstRunDemoMetrics(minimumHeight: 56, preferredHeight: 56, fit: .reflow)
    }

    var firstRunDemoMetrics: FirstRunDemoMetrics {
        Self.firstRunDemoMetrics(for: traitCollection)
    }

    /// Creates a production bar-item specimen.
    ///
    /// - Parameters:
    ///   - slideID: Catalogue slide that owns the item.
    ///   - layout: Current native shell layout and bar axis.
    init?(slideID: String, layout: @escaping () -> DeviceLayout) {
        guard let action = Self.action(for: slideID) else { return nil }
        self.slideID = slideID
        self.action = action
        self.layout = layout
        super.init(frame: .zero)
        accessibilityIdentifier = "fst.first-run.demo.\(slideID)"
        accessibilityElementsHidden = true
        toolbar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(toolbar)
        NSLayoutConstraint.activate([
            toolbar.centerXAnchor.constraint(equalTo: centerXAnchor),
            toolbar.centerYAnchor.constraint(equalTo: centerYAnchor),
            toolbar.leadingAnchor.constraint(equalTo: leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: trailingAnchor),
            toolbar.heightAnchor.constraint(equalToConstant: 56),
        ])
        let appearance = UIToolbarAppearance()
        appearance.configureWithTransparentBackground()
        appearance.shadowColor = .clear
        toolbar.standardAppearance = appearance
        toolbar.compactAppearance = appearance
        toolbar.scrollEdgeAppearance = appearance
        configureToolbar()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func firstRunDemoAvailableSizeDidChange(_ stage: FirstRunStage) {
        configureToolbar()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        configureToolbar()
    }

    private static func action(for slideID: String) -> Action? {
        switch slideID {
        case "songinfo-shop-button": .shop(.inShop)
        case "songinfo-new-in-shop": .shop(.new)
        case "songinfo-leaving-tomorrow": .shop(.leaving)
        case "statistics-select-profile": .identity(.select)
        case "statistics-switch-profile": .identity(.switchTo)
        default: nil
        }
    }

    private func configureToolbar() {
        let chrome = layout().sectionChrome
        guard lastChrome != chrome else { return }
        lastChrome = chrome
        let item = switch action {
        case let .shop(tone):
            UKSongDetailShopItemFactory.make(tone: tone, chrome: chrome) {}
        case let .identity(identity):
            ProfileIdentityItemFactory.make(
                action: identity, enabled: true, chrome: chrome
            ) {}
        }
        let leading = UIBarButtonItem.flexibleSpace()
        let trailing = UIBarButtonItem.flexibleSpace()
        toolbar.setItems([leading, item, trailing], animated: false)
    }
}
#endif
