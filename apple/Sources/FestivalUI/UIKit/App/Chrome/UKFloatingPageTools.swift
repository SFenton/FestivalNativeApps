#if os(iOS)
import FestivalDesign
import UIKit

// MARK: - Floating page tools

/// The front page's reusable page-tools row: trailing-aligned beneath standard-pose
/// navigation chrome or above the active pane's bottom controls. It is the UIKit counterpart
/// of ``FloatingPageToolsBar`` for slab iPhone, iPad and every iPhone Duo pose.
///
/// List-local tools that opt into ``UKPageToolRailPlacement/bottomRail`` reuse this row
/// at its resolved edge; tools that stay in the bar remain system navigation items.
/// The row hides while Search or an unhosted shell overlay covers the page, and fades its
/// tools with ``FloatingPageToolsMotion``. UIKit modal sheets and the drawer instead cover
/// an in-tab row natively, blocking interaction and VoiceOver without a redundant fade.
///
/// A tool with a ``UKPageToolSheet`` (Quick Links) opens that compact sheet, as the SwiftUI
/// floating tool does; any other tool's menu opens inline from its circle.
@MainActor
final class UKFloatingPageToolsView: UIView {
    private final class ToolButton: UIButton {
        var item: UIBarButtonItem?
        var sheet: UKPageToolSheet?
        var owner: ObjectIdentifier?
        override var accessibilityValue: String? {
            get { if let item { return item.accessibilityValue }; return super.accessibilityValue }
            set { super.accessibilityValue = newValue }
        }
        var glyph: UIView? {
            didSet {
                guard oldValue !== glyph else { return }
                oldValue?.removeFromSuperview()
                guard let glyph else { return }
                glyph.translatesAutoresizingMaskIntoConstraints = false
                glyph.isUserInteractionEnabled = false
                glyph.accessibilityElementsHidden = true
                addSubview(glyph)
                NSLayoutConstraint.activate([
                    glyph.leadingAnchor.constraint(equalTo: leadingAnchor),
                    glyph.trailingAnchor.constraint(equalTo: trailingAnchor),
                    glyph.topAnchor.constraint(equalTo: topAnchor),
                    glyph.bottomAnchor.constraint(equalTo: bottomAnchor),
                ])
            }
        }

        private var exactWidth: NSLayoutConstraint?
        private var minimumWidth: NSLayoutConstraint?
        private var sideHeight: NSLayoutConstraint?

        /// Match the SwiftUI floating row's capped body symbols, not the button's default scaling.
        func updateSymbolSize() {
            guard var configuration else { return }
            configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(
                pointSize: UKFloatingPageToolsView.symbolPointSize(for: traitCollection)
            )
            self.configuration = configuration
        }

        /// Updates the circle diameter while preserving this button's identity.
        func setControlHeight(_ height: CGFloat) {
            exactWidth?.constant = height
            minimumWidth?.constant = height
            sideHeight?.constant = height
        }

        func installSize(_ height: CGFloat, titled: Bool) {
            let exactWidth = widthAnchor.constraint(equalToConstant: height)
            let minimumWidth = widthAnchor.constraint(greaterThanOrEqualToConstant: height)
            let sideHeight = heightAnchor.constraint(equalToConstant: height)
            sideHeight.isActive = true
            self.exactWidth = exactWidth
            self.minimumWidth = minimumWidth
            self.sideHeight = sideHeight
            setTitleRendering(titled)
        }

        /// Switches between an exact glyph circle and a title-sized capsule in place.
        func setTitleRendering(_ titled: Bool) {
            exactWidth?.isActive = !titled
            minimumWidth?.isActive = titled
            setContentCompressionResistancePriority(
                titled ? .required : .fittingSizeLevel, for: .horizontal
            )
            titleLabel?.numberOfLines = 1
        }
    }

    private let stack = UIStackView()
    /// Invisible full-width anchor so UIKit's native `UIScrollEdgeElementContainerInteraction`
    /// extends the soft top scroll-edge blur across the whole row, not just behind the
    /// trailing-aligned buttons (scroll-edge R1/R6/R11).
    private let scrollEdgeAnchor: UIImageView = {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1))
        let clear = renderer.image { _ in }
        let view = UIImageView(image: clear)
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        view.accessibilityElementsHidden = true
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()
    private var shownIDs: [String] = []
    private var shownTools: [UKPageTool] = []
    private var revealedScopes = Set<ObjectIdentifier>()
    private var appearanceObserver: UKAccessibilityObserver?
    private var controlHeight = FloatingPageToolsFit.slot
    private var appearanceSurface = UKPageToolSurface.floating
    private var allowsTitles = false
    private var titlesRendered = false
    private var titleWidths: [String: CGFloat] = [:]

    /// The row width selected by the shell's active pane, or nil for the safe-area fallback.
    var availableRowWidth: CGFloat? {
        didSet {
            let changed = switch (oldValue, availableRowWidth) {
            case let (old?, new?): abs(new - old) > 0.5
            case (.none, .none): false
            default: true
            }
            guard changed else { return }
            reapplyTitleRenderingIfNeeded()
        }
    }

    /// Creates the row.
    init() {
        super.init(frame: .zero)
        isAccessibilityElement = false
        accessibilityIdentifier = "fst.page-tools"
        accessibilityLabel = "Page Tools"
        shouldGroupAccessibilityChildren = true
        stack.axis = .horizontal
        stack.spacing = FloatingPageToolsFit.spacing
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollEdgeAnchor)
        addSubview(stack)
        NSLayoutConstraint.activate([
            scrollEdgeAnchor.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollEdgeAnchor.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollEdgeAnchor.topAnchor.constraint(equalTo: topAnchor),
            scrollEdgeAnchor.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: FloatingPageToolsFit.verticalPadding),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -FloatingPageToolsFit.verticalPadding),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
        ])
        registerForTraitChanges([
            UITraitAccessibilityContrast.self,
            UITraitPreferredContentSizeCategory.self,
        ]) {
            (tools: UKFloatingPageToolsView, _) in tools.refreshAppearance()
        }
        appearanceObserver = UKAccessibilityObserver { [weak self] in
            self?.refreshAppearance()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        // Button frames are in the stack's coordinates, which sit inset in this view.
        stack.arrangedSubviews.contains { stack.convert($0.frame, to: self).insetBy(dx: -4, dy: -4).contains(point) }
            && !isHidden && alpha > 0
    }

    /// Whether a window floats page tools (agent decision, issue #633).
    ///
    /// - Parameters:
    ///   - layout: The window layout.
    ///   - flyout: The iPad flyout shell (its pages keep navigation-bar items).
    /// - Returns: True for a horizontal tab bar.
    static func floats(in layout: DeviceLayout, flyout: Bool) -> Bool {
        !flyout && FloatingPageToolsHost.floatsPageTools(in: layout)
    }

    /// Returns the body symbol size for a fixed floating circle, capped at standard XXXL.
    ///
    /// - Parameter traits: The tool's current traits.
    static func symbolPointSize(for traits: UITraitCollection) -> CGFloat {
        let sizingTraits = traits.preferredContentSizeCategory.isAccessibilityCategory
            ? UITraitCollection(preferredContentSizeCategory: .extraExtraExtraLarge) : traits
        return UIFont.preferredFont(forTextStyle: .body, compatibleWith: sizingTraits).pointSize
    }

    /// Applies the row metric and surface for the active window chrome.
    ///
    /// - Parameters:
    ///   - controlHeight: The circle/capsule height.
    ///   - surface: The placement's inactive glass.
    func configure(
        controlHeight: CGFloat,
        surface: UKPageToolSurface,
        spacing: CGFloat = FloatingPageToolsFit.spacing,
        allowsTitles: Bool = false
    ) {
        let height = max(PageToolMetrics.minimumTarget, controlHeight)
        if self.controlHeight != height {
            self.controlHeight = height
            for case let button as ToolButton in stack.arrangedSubviews {
                button.setControlHeight(height)
            }
            setNeedsLayout()
        }
        if appearanceSurface != surface {
            appearanceSurface = surface
            refreshAppearance()
        }
        if stack.spacing != spacing {
            stack.spacing = spacing
            setNeedsLayout()
        }
        if self.allowsTitles != allowsTitles {
            self.allowsTitles = allowsTitles
            setNeedsLayout()
        }
        reapplyTitleRenderingIfNeeded()
    }

    /// Shows the front page's tools.
    ///
    /// - Parameters:
    ///   - tools: The tools in row order.
    ///   - scope: The front page (a revisited page cross-fades instead of staggering).
    ///   - covered: Search or an unhosted shell overlay covers the row.
    func update(tools: [UKPageTool], scope: AnyObject?, covered: Bool) {
        shownTools = tools
        let reduce = UIAccessibility.isReduceMotionEnabled || UKSettings.bool("fst.accessibility.reduceMotion", default: false)
        let revealed = scope.map { revealedScopes.contains(ObjectIdentifier($0)) } ?? true
        let motion = FloatingPageToolsMotion.resolve(reduceMotion: reduce, revealed: revealed)
        titlesRendered = shouldRenderTitles(for: tools)
        // Pages build fresh bar items each time they are asked, so a tool is matched by its
        // identifier and kind, not its object: an equal row updates in place, which keeps an open
        // menu open (rebuilding the buttons closed it, the Full Rankings instrument switch).
        let ids = tools.map(Self.key(for:))
        if ids != shownIDs {
            shownIDs = ids
            let old = stack.arrangedSubviews
            old.forEach { $0.removeFromSuperview() }
            for (index, tool) in tools.enumerated() {
                let button = Self.button(
                    for: tool, controlHeight: controlHeight, surface: appearanceSurface,
                    titled: titled(tool),
                    presenter: { [weak self] in self?.presenter() }
                )
                stack.addArrangedSubview(button)
                switch motion {
                case .none: break
                case .quick:
                    button.alpha = 0
                    UIView.animate(withDuration: FloatingPageToolsMotion.quickFade, delay: 0, options: .curveEaseOut) { button.alpha = 1 }
                case .staggered:
                    button.alpha = 0
                    button.transform = CGAffineTransform(translationX: 0, y: FloatingPageToolsMotion.rise)
                    UIView.animate(
                        withDuration: FloatingPageToolsMotion.fadeDuration,
                        delay: FloatingPageToolsMotion.staggerDelay(index: index, count: tools.count), options: .curveEaseOut
                    ) {
                        button.alpha = 1
                        button.transform = .identity
                    }
                }
            }
            if let scope, !tools.isEmpty { revealedScopes.insert(ObjectIdentifier(scope)) }
        } else {
            // The same items: carry their current spoken value and menu to the buttons (Quick
            // Links' active section, a menu's checked choice).
            for (view, tool) in zip(stack.arrangedSubviews, tools) {
                guard let button = view as? ToolButton else { continue }
                Self.refresh(
                    button,
                    from: tool,
                    surface: appearanceSurface,
                    titled: titled(tool)
                )
            }
        }
        isHidden = tools.isEmpty
        let target: CGFloat = covered ? 0 : 1
        if alpha != target {
            if motion == .none {
                alpha = target
            } else {
                UIView.animate(
                    withDuration: FloatingPageToolsMotion.quickFade,
                    delay: 0,
                    options: [.beginFromCurrentState, .curveEaseOut]
                ) {
                    self.alpha = target
                }
            }
        }
        isUserInteractionEnabled = !covered
        accessibilityElementsHidden = covered || tools.isEmpty
    }

    /// A tool's identity across rebuilt bar items: its identifier and whether it opens a
    /// sheet or a menu. (A sheet reads its choices when it opens, so a kept button stays current.)
    private static func key(for tool: UKPageTool) -> String {
        let id = tool.item.accessibilityIdentifier ?? "\(ObjectIdentifier(tool.item).hashValue)"
        return "\(id)#\(tool.sheet != nil)#\(tool.item.menu != nil)"
    }

    /// Carry a rebuilt item's look, spoken name and value, and menu onto its existing button.
    /// The menu is replaced only when its page or rows changed: swapping an equal menu while it opens
    /// crashed the context menu's row list (Full Rankings' instrument menu).
    private static func refresh(
        _ button: ToolButton,
        from tool: UKPageTool,
        surface: UKPageToolSurface,
        titled: Bool
    ) {
        let item = tool.item
        let changedPage = button.owner != tool.owner
        button.owner = tool.owner
        let active = UKPageToolAppearance.isActive(item)
        button.configuration = UKPageToolAppearance.configuration(
            active: active, surface: surface, title: titled ? tool.item.title : nil,
            image: titled || tool.floatingGlyph == nil ? item.image : nil,
            symbolConfiguration: Self.symbolConfiguration(for: button.traitCollection),
            traits: button.traitCollection,
            prominent: UKPageToolAppearance.isProminent(item),
            enabled: item.isEnabled
        )
        button.item = item
        button.sheet = tool.sheet
        button.isEnabled = item.isEnabled
        button.glyph = titled ? nil : tool.floatingGlyph
        button.setTitleRendering(titled)
        button.accessibilityLabel = item.accessibilityLabel ?? item.title
        button.accessibilityHint = item.accessibilityHint
        var traits = item.accessibilityTraits
        if !traits.contains(.link) { traits.insert(.button) }
        button.accessibilityTraits = traits
        UKPageToolAppearance.applyState(active: active, to: button)
        button.largeContentTitle = item.accessibilityLabel ?? item.title
        button.largeContentImage = item.image
        button.invalidateIntrinsicContentSize()
        button.superview?.setNeedsLayout()
        guard let menu = item.menu, let current = button.menu else { return }
        if changedPage || signature(of: current) != signature(of: menu) { button.menu = menu }
        button.preferredMenuElementOrder = item.preferredMenuElementOrder
    }

    /// A menu's rows as text (titles, checked state, identifiers, nesting), to tell an
    /// equal rebuilt menu from a changed one.
    private static func signature(of element: UIMenuElement) -> String {
        if let menu = element as? UIMenu {
            return "[\(menu.title)|\(menu.children.map(signature(of:)).joined(separator: ","))]"
        }
        if let action = element as? UIAction {
            return "\(action.title)/\(action.state.rawValue)/\(action.accessibilityIdentifier ?? "")"
        }
        return element.title
    }

    /// The controller that presents a tool's sheet: the shell, found through the responder chain.
    private func presenter() -> UIViewController? {
        var responder: UIResponder? = self
        while let current = responder {
            if let controller = current as? UIViewController { return controller.ukShell ?? controller }
            responder = current.next
        }
        return nil
    }

    /// One glass circle for a page tool's bar item.
    private static func button(
        for tool: UKPageTool, controlHeight: CGFloat, surface: UKPageToolSurface,
        titled: Bool,
        presenter: @escaping () -> UIViewController?
    ) -> UIButton {
        let item = tool.item
        var configuration = UKPageToolAppearance.configuration(
            active: UKPageToolAppearance.isActive(item),
            surface: surface,
            title: titled ? item.title : nil,
            image: titled || tool.floatingGlyph == nil ? item.image : nil,
            symbolConfiguration: Self.symbolConfiguration(for: UITraitCollection()),
            traits: UITraitCollection(),
            prominent: UKPageToolAppearance.isProminent(item),
            enabled: item.isEnabled
        )
        configuration.titleLineBreakMode = .byTruncatingTail
        let button = ToolButton(configuration: configuration)
        button.accessibilityIdentifier = item.accessibilityIdentifier
        button.showsLargeContentViewer = true
        button.updateSymbolSize()
        button.registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (tool: ToolButton, _) in
            tool.updateSymbolSize()
        }
        if tool.sheet != nil {
            button.addAction(UIAction { [weak button] _ in
                if let sheet = button?.sheet, let host = presenter() { UKPageToolMenuViewController.present(sheet, from: host) }
            }, for: .touchUpInside)
        } else if let menu = item.menu {
            button.menu = menu
            button.showsMenuAsPrimaryAction = true
            // Preserve the item's native or fixed ordering at either row edge.
            button.preferredMenuElementOrder = item.preferredMenuElementOrder
        } else {
            button.addAction(UIAction { [weak button] _ in
                guard let item = button?.item else { return }
                if let action = item.primaryAction {
                    action.performWithSender(item, target: nil)
                } else if let selector = item.action {
                    UIApplication.shared.sendAction(selector, to: item.target, from: item, for: nil)
                }
            }, for: .touchUpInside)
        }
        refresh(button, from: tool, surface: surface, titled: titled)
        button.installSize(controlHeight, titled: titled)
        return button
    }

    private func refreshAppearance() {
        reapplyTitleRenderingIfNeeded()
        for (view, tool) in zip(stack.arrangedSubviews, shownTools) {
            guard let button = view as? ToolButton else { continue }
            Self.refresh(
                button,
                from: tool,
                surface: appearanceSurface,
                titled: titled(tool)
            )
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        reapplyTitleRenderingIfNeeded()
    }

    private func titled(_ tool: UKPageTool) -> Bool {
        titlesRendered && tool.showsTitleInBottomRow
    }

    private func shouldRenderTitles(for tools: [UKPageTool]) -> Bool {
        BottomRowTitleFit.shouldRenderTitles(
            allowsTitles: allowsTitles,
            isAccessibilityCategory: traitCollection.preferredContentSizeCategory.isAccessibilityCategory,
            availableWidth: availableTitleWidth,
            controlHeight: controlHeight,
            spacing: stack.spacing,
            items: tools.map {
                (
                    wantsTitle: $0.showsTitleInBottomRow,
                    titledWidth: $0.showsTitleInBottomRow ? titledWidth(for: $0) : controlHeight
                )
            }
        )
    }

    private var availableTitleWidth: CGFloat {
        if let availableRowWidth { return max(0, availableRowWidth) }
        guard let superview else { return max(0, bounds.width) }
        return max(
            0,
            superview.safeAreaLayoutGuide.layoutFrame.width
                - 2 * FloatingPageToolsFit.margin
        )
    }

    private func titledWidth(for tool: UKPageTool) -> CGFloat {
        let category = traitCollection.preferredContentSizeCategory.rawValue
        let surface = appearanceSurface == .floating ? "floating" : "bottomRow"
        let hasImage = tool.item.image != nil
        let key = "\(tool.item.title ?? "")|\(controlHeight)|\(category)|\(surface)|\(hasImage)"
        if let cached = titleWidths[key] { return cached }
        let prominent = UKPageToolAppearance.isProminent(tool.item)
        let button = UIButton(
            configuration: UKPageToolAppearance.configuration(
                active: UKPageToolAppearance.isActive(tool.item),
                surface: appearanceSurface,
                title: tool.item.title,
                image: tool.item.image,
                symbolConfiguration: Self.symbolConfiguration(for: traitCollection),
                traits: traitCollection,
                prominent: prominent,
                enabled: tool.item.isEnabled
            )
        )
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.titleLabel?.numberOfLines = 1
        let width = max(
            controlHeight,
            button.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width
        )
        titleWidths[key] = width
        return width
    }

    private static func symbolConfiguration(
        for traits: UITraitCollection
    ) -> UIImage.SymbolConfiguration {
        UIImage.SymbolConfiguration(pointSize: symbolPointSize(for: traits))
    }

    private func reapplyTitleRenderingIfNeeded() {
        let desired = shouldRenderTitles(for: shownTools)
        guard desired != titlesRendered, !shownTools.isEmpty else { return }
        titlesRendered = desired
        for (view, tool) in zip(stack.arrangedSubviews, shownTools) {
            guard let button = view as? ToolButton else { continue }
            Self.refresh(
                button,
                from: tool,
                surface: appearanceSurface,
                titled: titled(tool)
            )
        }
        stack.setNeedsLayout()
        setNeedsLayout()
    }
}
#endif
