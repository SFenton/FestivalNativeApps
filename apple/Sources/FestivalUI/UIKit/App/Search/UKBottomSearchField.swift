#if os(iOS)
import FestivalDesign
import SwiftUI
import UIKit

// MARK: - Search field appearance

/// The shared primary-colour placeholder for native and bottom search fields.
@MainActor
enum UKSearchFieldAppearance {
    /// Applies a primary-colour placeholder without changing the editable field's role.
    ///
    /// - Parameters:
    ///   - prompt: Placeholder text.
    ///   - field: The native editable field.
    static func setPrompt(_ prompt: String, on field: UITextField) {
        field.attributedPlaceholder = NSAttributedString(
            string: prompt,
            attributes: [.foregroundColor: BrandUIColors.textPrimary]
        )
    }
}

// MARK: - Bottom search field

/// The iPhone Duo bottom search field: a hinge-aware Liquid Glass capsule
/// above the keyboard, shared by Songs' Filter and the Search tab (issues #333, #349). The
/// UIKit counterpart of ``BottomSearchField``; placement comes from
/// ``BottomSearchFieldPlacement``.
///
/// Install it with ``install(in:layout:)``: it pins itself to the host's bottom safe area
/// and `keyboardLayoutGuide`, keeps its edges clear of the hinge and reports its top so a
/// list can fade rows above it.
@MainActor
final class UKBottomSearchField: UIView, UITextFieldDelegate, UIGestureRecognizerDelegate {
    /// The text field.
    var field: UITextField { textField }
    /// Called as the text changes.
    var onChange: ((String) -> Void)?
    /// Called when the keyboard's Search key is pressed.
    var onSubmit: (() -> Void)?
    /// Called when the field's top edge moves (host window coordinates).
    var onTopChange: ((CGFloat) -> Void)?
    /// Called after the native editable field lays out a new nonzero width.
    var onFieldWidthChange: ((CGFloat) -> Void)?
    /// Called when the row's laid-out control height changes.
    var onControlHeightChange: ((CGFloat) -> Void)?
    /// The row's current control height, never below its placement minimum.
    var controlHeight: CGFloat {
        max(
            PageToolMetrics.minimumTarget,
            height?.constant ?? BottomSearchFieldPlacement.railSearchButtonSize,
            bounds.height
        )
    }
    /// Smallest width of a companion action group, when it can occupy the other book pane.
    var bookActionMinimumWidth: CGFloat?
    /// Measured width reserved after the field for standalone companion actions.
    var trailingActionWidth: CGFloat = 0 {
        didSet {
            guard abs(oldValue - trailingActionWidth) > 0.5 else { return }
            refreshPlacement()
        }
    }
    /// The page card column the whole bottom row aligns to.
    var contentColumn: ContentColumnInsets = .standard {
        didSet {
            guard contentColumn != oldValue else { return }
            refreshPlacement()
        }
    }
    /// Called with the measured trailing pane budget, or nil when the row is not split.
    var onBookActionWidthChange: ((CGFloat?) -> Void)?
    private(set) var bookActionWidth: CGFloat?

    /// `festivalGlassCapsule(.control, interactive: true)`, as the SwiftUI field.
    private let glass = UKGlassView(.control, capsule: true, interactive: true)
    private let textField = CapsuleTextField()
    private let clearButton = UIButton(type: .system)
    private let icon = UIImageView(image: UIImage(systemName: "magnifyingglass"))
    private var leading: NSLayoutConstraint?
    private var trailing: NSLayoutConstraint?
    private var height: NSLayoutConstraint?
    private var bottom: NSLayoutConstraint?
    private var contentTrailing: NSLayoutConstraint?
    private var clearWidth: NSLayoutConstraint?
    private weak var host: UIViewController?
    private var prompt: String
    private var layoutProvider: (() -> DeviceLayout)?
    private var reportedTop: CGFloat?
    private var reportedControlHeight: CGFloat?
    private var keyboardActive = false
    private static let horizontalReflowKey = "festival.bottom-search-horizontal-reflow"
    private let movingContents = NSHashTable<UIView>.weakObjects()
    private struct PaintedSpans {
        let capsule: CGRect
        let editor: CGRect?
        let clear: CGRect?
    }
    private var lastLayout: DeviceLayout?
    private var accessibilityObserver: UKAccessibilityObserver?

    /// Creates a field.
    ///
    /// - Parameters:
    ///   - prompt: Placeholder text.
    ///   - label: Spoken name.
    ///   - identifier: Accessibility identifier of the text field.
    ///   - clearIdentifier: Accessibility identifier of the clear button.
    init(prompt: String, label: String, identifier: String, clearIdentifier: String) {
        self.prompt = prompt
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        glass.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glass)
        icon.tintColor = BrandUIColors.textPrimary
        refreshIconSymbol()
        icon.adjustsImageSizeForAccessibilityContentSizeCategory = true
        icon.contentMode = .center
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.isAccessibilityElement = false
        applyPrompt(prompt)
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.textColor = BrandUIColors.textPrimary
        field.returnKeyType = .search
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.delegate = self
        field.accessibilityLabel = label
        field.accessibilityIdentifier = identifier
        field.accessibilityTraits.insert(.searchField)
        textField.capsule = self
        textField.onWidthChange = { [weak self] width in self?.onFieldWidthChange?(width) }
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.required, for: .vertical)
        field.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.refreshClearButton()
            self.onChange?(self.field.text ?? "")
        }, for: .editingChanged)
        clearButton.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        clearButton.tintColor = BrandUIColors.textMuted
        clearButton.accessibilityLabel = "Clear Search"
        clearButton.accessibilityIdentifier = clearIdentifier
        refreshClearSymbol()
        clearButton.isHidden = true
        clearButton.addAction(UIAction { [weak self] _ in
            self?.text = ""
            self?.onChange?("")
        }, for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [icon, field, clearButton])
        stack.axis = .horizontal
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        glass.contentView.addSubview(stack)
        let contentTrailing = stack.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor, constant: -12)
        self.contentTrailing = contentTrailing
        clearWidth = clearButton.widthAnchor.constraint(equalToConstant: GlobalSearchField.clearTarget)
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: glass.contentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor, constant: 12),
            contentTrailing,
            clearButton.heightAnchor.constraint(greaterThanOrEqualToConstant: GlobalSearchField.clearTarget),
        ])
        let tap = UITapGestureRecognizer(target: self, action: #selector(focusField))
        tap.delegate = self
        tap.cancelsTouchesInView = false
        addGestureRecognizer(tap)
        let center = NotificationCenter.default
        center.addObserver(
            self, selector: #selector(keyboardWillHide),
            name: UIResponder.keyboardWillHideNotification, object: nil
        )
        center.addObserver(
            self, selector: #selector(keyboardDidHide),
            name: UIResponder.keyboardDidHideNotification, object: nil
        )
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
            (field: UKBottomSearchField, _) in
            field.refreshIconSymbol()
            field.refreshClearSymbol()
            field.applyPrompt(field.prompt)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// The current text.
    var text: String {
        get { field.text ?? "" }
        set {
            guard field.text != newValue else { return }
            field.text = newValue
            refreshClearButton()
        }
    }

    private func refreshClearButton() {
        let empty = text.isEmpty
        if empty { clearWidth?.isActive = false }
        clearButton.isHidden = empty
        if !empty { clearWidth?.isActive = true }
        contentTrailing?.constant = empty ? -12 : -4
    }

    private func refreshIconSymbol() {
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(
            pointSize: UKFloatingPageToolsView.symbolPointSize(for: traitCollection)
        )
        icon.invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    /// Keep the Clear glyph inside its target without borrowing native editing width.
    private func refreshClearSymbol() {
        clearButton.setPreferredSymbolConfiguration(
            UIImage.SymbolConfiguration(pointSize: UKFloatingPageToolsView.symbolPointSize(for: traitCollection)),
            forImageIn: .normal
        )
    }

    /// Updates the placeholder when the scope changes.
    ///
    /// - Parameter prompt: Placeholder text.
    func setPrompt(_ prompt: String) {
        self.prompt = prompt
        applyPrompt(prompt)
    }

    private func applyPrompt(_ prompt: String) {
        UKSearchFieldAppearance.setPrompt(prompt, on: field)
    }

    /// Adds the field to a controller's view, pinned above the bottom safe area and the
    /// keyboard.
    ///
    /// - Parameters:
    ///   - controller: The host.
    ///   - layout: The current window layout.
    func install(in controller: UIViewController, layout: @escaping () -> DeviceLayout) {
        host = controller
        layoutProvider = layout
        let view = controller.view!
        view.addSubview(self)
        let safeArea = view.safeAreaLayoutGuide
        let leading = leadingAnchor.constraint(
            equalTo: safeArea.leadingAnchor,
            constant: contentColumn.leading
        )
        let trailing = trailingAnchor.constraint(
            equalTo: safeArea.trailingAnchor,
            constant: -contentColumn.trailing
        )
        let height = heightAnchor.constraint(greaterThanOrEqualToConstant: 48)
        self.leading = leading
        self.trailing = trailing
        self.height = height
        let bottom = bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -BottomSearchFieldPlacement.rowPadding)
        self.bottom = bottom
        NSLayoutConstraint.activate([leading, trailing, height, bottom])
        refreshPlacement()
    }

    /// Re-reads the hinge and section chrome and moves the field's edges and height.
    func refreshPlacement() {
        refreshPlacement(keyboardActive: keyboardActive)
    }

    /// Projects the editable width for a companion action group without laying out the page.
    func editableWidth(reserving actions: CGFloat) -> CGFloat {
        guard let view = host?.viewIfLoaded, let window = view.window, let layout = layoutProvider?(),
              bounds.width > 0, field.bounds.width > 0 else { return 0 }
        let safeFrame = view.convert(view.safeAreaLayoutGuide.layoutFrame, to: window)
        let direction: LayoutDirection = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
            ? .rightToLeft : .leftToRight
        let container = contentColumn.container(safeFrame, layoutDirection: direction)
        let padding = contentColumn.safeAreaPadding(from: BottomSearchFieldPlacement.actionPadding(
            container: container,
            hinge: BottomSearchFieldPlacement.pageHinge(for: layout),
            actionWidth: actions,
            layoutDirection: direction
        ))
        return max(
            0,
            safeFrame.width - padding.leading - padding.trailing
                - (bounds.width - field.bounds.width)
        )
    }

    /// The chrome the row sits against. A horizontal tab bar still on screen (the phone's
    /// own bar while a Debug Duo window simulates the vertical bar) owns the bottom edge, so
    /// the row stays above it instead of centring on a rail Search button that is not there.
    /// Only a bar wider than tall counts, as for the floating tools (#710).
    ///
    /// - Parameters:
    ///   - chrome: The layout's section chrome.
    ///   - tabBar: The host's tab bar, if any.
    /// - Returns: `.tabBar` under a visible horizontal tab bar, else `chrome`.
    static func placementChrome(_ chrome: DeviceLayout.SectionChrome, tabBar: UITabBar?) -> DeviceLayout.SectionChrome {
        guard chrome.isVerticalBar, let tabBar, tabBar.window != nil, !tabBar.isHidden, tabBar.alpha > 0.01,
              tabBar.bounds.width > tabBar.bounds.height else { return chrome }
        return .tabBar
    }

    /// Measures a horizontal tab bar's section controls and separate Search control.
    ///
    /// Standard-pose phone fields use this system geometry instead of the page's card
    /// column, whose trailing inset can reserve unrelated space such as Songs' index.
    ///
    /// - Parameters:
    ///   - safeFrame: The page's safe-area frame in window points.
    ///   - tabBar: The host's visible horizontal tab bar.
    ///   - layout: The current window layout.
    ///   - layoutDirection: The row's reading direction.
    /// - Returns: Logical leading and trailing safe-area padding for the full row.
    private static func tabBarRowPadding(
        safeFrame: CGRect,
        tabBar: UITabBar?,
        layout: DeviceLayout,
        layoutDirection: LayoutDirection
    ) -> (leading: CGFloat, trailing: CGFloat)? {
        guard layout.pose == .standard, !layout.sectionChrome.isVerticalBar,
              let tabBar, let window = tabBar.window, !tabBar.isHidden, tabBar.alpha > 0.01,
              tabBar.bounds.width > tabBar.bounds.height else { return nil }
        tabBar.layoutIfNeeded()
        let itemTitles = tabBar.items?.compactMap(\.title) ?? []
        let searchTitle = itemTitles.last ?? "Search"
        let frames = tabControlFrames(in: tabBar, titles: itemTitles)
        let searchFrames = frames.filter { tabLabel($0.label, matches: searchTitle) }.map(\.frame)
        let regularTitles = Array(itemTitles.dropLast())
        let regular = frames.filter { control in
            !tabLabel(control.label, matches: searchTitle)
                && (regularTitles.isEmpty || regularTitles.contains {
                    tabLabel(control.label, matches: $0)
                })
        }.map(\.frame)
        let row: CGRect
        if let search = searchFrames.first, !regular.isEmpty {
            let sectionEdge = regular.reduce(regular[0]) { $0.union($1) }
            row = tabBar.convert(sectionEdge.union(search), to: window)
        } else {
            row = tabBar.convert(tabBar.layoutMarginsGuide.layoutFrame, to: window)
        }
        let alignedMinX = max(row.minX, safeFrame.minX)
        let alignedMaxX = min(row.maxX, safeFrame.maxX)
        guard alignedMaxX > alignedMinX else { return nil }
        return layoutDirection == .leftToRight
            ? (
                leading: max(0, alignedMinX - safeFrame.minX),
                trailing: max(0, safeFrame.maxX - alignedMaxX)
            )
            : (
                leading: max(0, safeFrame.maxX - alignedMaxX),
                trailing: max(0, alignedMinX - safeFrame.minX)
            )
    }

    /// The visible, labelled tab controls expressed in the tab bar's coordinate space.
    private static func tabControlFrames(
        in tabBar: UITabBar, titles: [String]
    ) -> [(label: String, frame: CGRect)] {
        var result: [(label: String, frame: CGRect)] = []
        let matches = titles + ["Search"]
        func visit(_ view: UIView) {
            if let label = view.accessibilityLabel, !label.isEmpty {
                let title = matches.first(where: { tabLabel(label, matches: $0) })
                guard title != nil || titles.isEmpty else {
                    view.subviews.forEach(visit)
                    return
                }
                let frame = tabPlatterFrame(containing: view, in: tabBar)
                if frame.width >= PageToolMetrics.minimumTarget,
                   frame.height >= PageToolMetrics.minimumTarget {
                    result.append((title ?? label, frame))
                }
            }
            view.subviews.forEach(visit)
        }
        tabBar.subviews.forEach(visit)
        return result
    }

    /// Returns the Liquid Glass platter that paints a system tab control.
    ///
    /// The labelled tab's hit region is inset from the visible regular-tab capsule. UIKit
    /// exposes the platter as the nearest `_UITabBarItemPlatterView` ancestor; older
    /// runtimes and non-glass bars retain the control's own frame.
    ///
    /// - Parameters:
    ///   - view: The labelled system tab control.
    ///   - tabBar: The owning tab bar.
    /// - Returns: The visible platter frame, or the control frame as a fallback.
    private static func tabPlatterFrame(containing view: UIView, in tabBar: UITabBar) -> CGRect {
        var ancestor = view.superview
        while let candidate = ancestor, candidate !== tabBar {
            if String(describing: type(of: candidate)) == "_UITabBarItemPlatterView" {
                return candidate.convert(candidate.bounds, to: tabBar)
            }
            ancestor = candidate.superview
        }
        return view.convert(view.bounds, to: tabBar)
    }

    /// Matches an accessibility label that the system may append with tab position state.
    private static func tabLabel(_ label: String, matches title: String) -> Bool {
        label == title || label.hasPrefix(title + ",")
    }

    /// Finds the public system tab bar even while the containing controller is detached
    /// during a tab-set or window transition.
    private static func systemTabBar(in window: UIWindow) -> UITabBar? {
        func find(in view: UIView) -> UITabBar? {
            if let tabBar = view as? UITabBar,
               !tabBar.isHidden, tabBar.alpha > 0.01,
               tabBar.bounds.width > tabBar.bounds.height {
                return tabBar
            }
            return view.subviews.lazy.compactMap(find).first
        }
        return find(in: window)
    }

    private func refreshPlacement(keyboardActive: Bool) {
        guard let host, let layout = layoutProvider?() else { return }
        let view = host.view!
        guard let window = view.window else { return }
        let existingTabBar = host.tabBarController?.tabBar
        let tabBar = layout.pose == .standard
            ? host.ukShell?.tabs.tabBar ?? existingTabBar ?? Self.systemTabBar(in: window)
            : existingTabBar
        let chrome = Self.placementChrome(layout.sectionChrome, tabBar: tabBar)
        let minimumHeight = BottomSearchFieldPlacement.fieldHeight(for: chrome)
        if height?.constant != minimumHeight { height?.constant = minimumHeight }
        reportControlHeight(max(minimumHeight, bounds.height))
        let safeFrame = view.convert(view.safeAreaLayoutGuide.layoutFrame, to: window)
        let hinge = BottomSearchFieldPlacement.pageHinge(for: layout)
        let rightToLeft = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
        let direction: LayoutDirection = rightToLeft ? .rightToLeft : .leftToRight
        let container = contentColumn.container(safeFrame, layoutDirection: direction)
        let split = bookActionMinimumWidth.flatMap {
            BottomSearchFieldPlacement.bookActionSplit(
                container: container, hinge: hinge, minimumActionWidth: $0,
                layoutDirection: direction
            )
        }
        let relativePadding = split.map {
            (leading: BottomSearchFieldPlacement.margin, trailing: $0.fieldTrailing)
        } ?? BottomSearchFieldPlacement.actionPadding(
            container: container, hinge: hinge, actionWidth: trailingActionWidth,
            layoutDirection: direction
        )
        let padding: (leading: CGFloat, trailing: CGFloat)
        if split == nil,
           let tabPadding = Self.tabBarRowPadding(
               safeFrame: safeFrame, tabBar: tabBar,
               layout: layout, layoutDirection: direction
           ) {
            let reservation = trailingActionWidth > 0
                ? trailingActionWidth + BottomSearchFieldPlacement.actionGap : 0
            padding = direction == .leftToRight
                ? (tabPadding.leading, tabPadding.trailing + reservation)
                : (tabPadding.leading + reservation, tabPadding.trailing)
        } else {
            padding = contentColumn.safeAreaPadding(from: relativePadding)
        }
        let before: PaintedSpans?
        if bookActionMinimumWidth != nil, let previous = lastLayout, previous.size == layout.size,
           previous.splitHinge != layout.splitHinge, DuoScrollReflowPolicy.tracks(from: previous, to: layout),
           let capsule = layer.presentation()?.frame, !capsule.isEmpty {
            before = PaintedSpans(capsule: capsule, editor: field.layer.presentation()?.frame,
                                  clear: clearButton.isHidden ? nil : clearButton.layer.presentation()?.frame)
        } else { before = nil }
        lastLayout = layout
        if leading?.constant != padding.leading { leading?.constant = padding.leading }
        if trailing?.constant != -padding.trailing { trailing?.constant = -padding.trailing }
        let keyboard = view.convert(view.keyboardLayoutGuide.layoutFrame, to: window)
        let keyboardTop = BottomSearchFieldPlacement.activeKeyboardTop(
            keyboard.minY < safeFrame.maxY - 1 ? keyboard.minY : nil,
            keyboardActive: keyboardActive
        )
        let bottomPadding = BottomSearchFieldPlacement.bottomPadding(
            chrome: chrome, rowBottom: keyboardTop ?? container.maxY,
            windowBottom: window.bounds.maxY, fieldHeight: max(bounds.height, minimumHeight), keyboardTop: keyboardTop
        )
        if bottom?.constant != -bottomPadding { bottom?.constant = -bottomPadding }
        if bookActionWidth != split?.actionWidth {
            bookActionWidth = split?.actionWidth
            onBookActionWidthChange?(bookActionWidth)
        }
        if let before, let leading, let trailing {
            let safe = view.safeAreaLayoutGuide.layoutFrame
            let width = safe.width - leading.constant + trailing.constant
            guard width > 0 else { return }
            // Fit only our horizontal slice. Laying out the host without animation would
            // also suppress the list reflow; inheriting its transaction can move this field twice.
            UIView.performWithoutAnimation {
                frame.origin.x = safe.minX + (rightToLeft ? -trailing.constant : leading.constant)
                frame.size.width = width
                setNeedsLayout()
                layoutIfNeeded()
            }
            playHorizontalReflow(from: before)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        refreshPlacement()
        guard window != nil else { return }
        reportControlHeight(controlHeight)
        let top = convert(bounds, to: nil).minY
        if reportedTop.map({ abs($0 - top) > 0.01 }) ?? true {
            reportedTop = top
            onTopChange?(top)
        }
    }

    private func reportControlHeight(_ value: CGFloat) {
        guard value > 0, reportedControlHeight.map({ abs($0 - value) > 0.5 }) ?? true else {
            return
        }
        reportedControlHeight = value
        onControlHeightChange?(value)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil, accessibilityObserver == nil {
            accessibilityObserver = UKAccessibilityObserver { [weak self] in
                if UKAccessibility.reduceMotion { self?.cancelHorizontalReflow() }
            }
        } else if window == nil {
            lastLayout = nil
            cancelHorizontalReflow()
            accessibilityObserver = nil
        }
    }

    /// Glides the retained capsule and fitted native controls to their modelled endpoint.
    private func playHorizontalReflow(from spans: PaintedSpans) {
        guard !UKAccessibility.reduceMotion else {
            cancelHorizontalReflow()
            return
        }
        let to = frame
        guard UKHorizontalReflow.animate(
            self, from: spans.capsule, to: to, key: Self.horizontalReflowKey
        ) else { return }
        if abs(spans.capsule.width - to.width) > 0.5 {
            glass.layoutIfNeeded()
            glass.contentView.layoutIfNeeded()
            field.superview?.layoutIfNeeded()
            UKHorizontalReflow.animateFittedContents(
                of: self, key: Self.horizontalReflowKey, tracking: movingContents
            )
            for (control, start) in [(field as UIView, spans.editor), (clearButton, spans.clear)] {
                if let start, !control.isHidden, UKHorizontalReflow.animate(
                    control, from: start, to: control.frame, key: Self.horizontalReflowKey
                ) { movingContents.add(control) }
            }
        }
    }

    /// Lands immediately when motion becomes unavailable or the field leaves the window.
    private func cancelHorizontalReflow() {
        layer.removeAnimation(forKey: Self.horizontalReflowKey)
        movingContents.allObjects.forEach {
            $0.layer.removeAnimation(forKey: Self.horizontalReflowKey)
        }
        movingContents.removeAllObjects()
    }

    @objc private func focusField() {
        field.becomeFirstResponder()
    }

    @objc private func keyboardWillHide(_ notification: Notification) {
        keyboardActive = false
        refreshPlacement(keyboardActive: false)
    }

    @objc private func keyboardDidHide(_ notification: Notification) {
        keyboardActive = textField.isFirstResponder
        refreshPlacement(keyboardActive: keyboardActive)
    }

    /// The empty field exposes the full capsule; entered text keeps its native editing bounds.
    private final class CapsuleTextField: UITextField {
        weak var capsule: UKBottomSearchField?
        var onWidthChange: ((CGFloat) -> Void)?
        private var reportedWidth: CGFloat?

        override var accessibilityFrame: CGRect {
            get {
                guard text?.isEmpty != false, let capsule, capsule.window != nil else {
                    return super.accessibilityFrame
                }
                return UIAccessibility.convertToScreenCoordinates(capsule.bounds, in: capsule)
            }
            set { super.accessibilityFrame = newValue }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.width > 0, reportedWidth != bounds.width else { return }
            reportedWidth = bounds.width
            onWidthChange?(bounds.width)
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var target = touch.view
        while let view = target, view !== self {
            if view is UIControl { return false }
            target = view.superview
        }
        return true
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        onSubmit?()
        textField.resignFirstResponder()
        return true
    }

    func textFieldDidBeginEditing(_ textField: UITextField) {
        keyboardActive = true
        refreshPlacement(keyboardActive: true)
    }
}
#endif
