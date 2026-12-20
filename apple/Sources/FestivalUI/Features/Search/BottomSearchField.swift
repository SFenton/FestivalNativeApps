import SwiftUI

// MARK: - Placement

/// Where the iPhone Duo bottom search fields and their companion controls sit across
/// the hinge: the Songs Filter field (issue #333) and the Search tab's field and scope
/// bar (issue #349).
///
/// Owner (#349): "search bar when keyboard is closed and unfolded should take full
/// bottom width. Can stay on right side if hinge is unfolded but device is not
/// completely unfolded". So the column spans the full width (16 pt margins) unless an
/// active fold divides the inner display (book pose), when it moves to the trailing
/// page, a margin clear of the fold (HIG Designing for iPhone Duo: "use reserved-region
/// APIs to keep important elements clear of the center"). UIKit Songs can instead split
/// the field and its actions between those panes (page tools R31).
enum BottomSearchFieldPlacement {
    /// Standard gap between the field and the page or hinge edges (the rows' margin).
    nonisolated static let margin: CGFloat = 16
    /// Gap between a native field and independently presented companion actions.
    nonisolated static let actionGap: CGFloat = 8

    /// Narrowest trailing page the field moves to; a narrower one keeps the full width.
    nonisolated static let minimumPageWidth: CGFloat = 200

    /// The hinge the column steps past: the fold while the inner display is partially
    /// folded (book pose), else nil, so a flat display keeps the full width.
    ///
    /// - Parameter layout: The window's layout.
    /// - Returns: ``DeviceLayout/splitHinge``, which is nil unless the pose is
    ///   ``DeviceLayout/Pose/partiallyFolded`` (#361).
    nonisolated static func pageHinge(for layout: DeviceLayout) -> CGRect? {
        layout.splitHinge
    }

    /// Horizontal padding that keeps a bottom field (or a control aligned with it) on
    /// the trailing page.
    ///
    /// Without a vertical hinge crossing the row (flat, folded, inner portrait), both
    /// sides get the standard ``margin``. With one, the leading padding reaches past
    /// the hinge, so the row starts a margin beyond it: the right page in a
    /// left-to-right layout, the left page right-to-left.
    ///
    /// - Parameters:
    ///   - container: The row's frame, in window (global) points.
    ///   - hinge: ``pageHinge(for:)`` in the same space, if any.
    ///   - layoutDirection: The row's layout direction.
    /// - Returns: Leading and trailing padding, in points.
    nonisolated static func horizontalPadding(
        container: CGRect, hinge: CGRect?, layoutDirection: LayoutDirection = .leftToRight
    ) -> (leading: CGFloat, trailing: CGFloat) {
        let standard = (leading: margin, trailing: margin)
        guard let hinge, container.width > 0,
              hinge.height >= hinge.width,
              hinge.midX > container.minX, hinge.midX < container.maxX,
              hinge.minY < container.maxY, hinge.maxY > container.minY
        else { return standard }
        let leading = layoutDirection == .leftToRight
            ? hinge.maxX - container.minX + margin
            : container.maxX - hinge.minX + margin
        guard container.width - leading - margin >= minimumPageWidth else { return standard }
        return (leading: max(margin, leading), trailing: margin)
    }

    /// Adds the measured width of standalone trailing actions to a field's inset.
    ///
    /// - Parameters:
    ///   - container: The row's frame in window points.
    ///   - hinge: The active fold in the same space, if any.
    ///   - actionWidth: Measured width of the action group.
    ///   - layoutDirection: The row's reading direction.
    /// - Returns: Leading and trailing padding with one action gap after the field.
    nonisolated static func actionPadding(
        container: CGRect, hinge: CGRect?, actionWidth: CGFloat,
        layoutDirection: LayoutDirection = .leftToRight
    ) -> (leading: CGFloat, trailing: CGFloat) {
        var padding = horizontalPadding(
            container: container, hinge: hinge, layoutDirection: layoutDirection
        )
        guard actionWidth > 0 else { return padding }
        let reservation = actionWidth + actionGap
        if layoutDirection == .leftToRight {
            padding.trailing += reservation
        } else {
            padding.leading += reservation
        }
        return padding
    }

    /// Fits a leading field and trailing actions across an active book fold.
    ///
    /// - Parameters:
    ///   - container: The safe row frame in window points, excluding the rail.
    ///   - hinge: The active fold in the same space.
    ///   - minimumActionWidth: Width of the trailing actions at their smallest accessible size.
    ///   - layoutDirection: The row's reading direction.
    /// - Returns: The field's trailing inset and the maximum action width if both fit.
    nonisolated static func bookActionSplit(
        container: CGRect, hinge: CGRect?, minimumActionWidth: CGFloat, layoutDirection: LayoutDirection
    ) -> (fieldTrailing: CGFloat, actionWidth: CGFloat)? {
        guard let hinge, container.width > 2 * margin,
              hinge.minY < container.maxY, hinge.maxY > container.minY,
              let band = HingeColumns.band(
                span: HorizontalSpan(container.insetBy(dx: margin, dy: 0)),
                fold: hinge, gutter: hinge.width + 2 * margin,
                minimumSide: min(minimumPageWidth, minimumActionWidth)
              ) else { return nil }
        let (field, actions) = layoutDirection == .leftToRight
            ? (band.leadingWidth, band.trailingWidth) : (band.trailingWidth, band.leadingWidth)
        guard field >= minimumPageWidth, actions >= minimumActionWidth else { return nil }
        return (container.width - margin - field, actions)
    }

    /// Extra lift that keeps the bottom field above the software keyboard.
    ///
    /// The field's safe-area inset already rises with the keyboard, but on the iPhone
    /// Duo outer display the system under-reports the narrower, inset keyboard's height
    /// and leaves the field behind it (issue #333). The lift closes only that measured
    /// gap: it is zero when the keyboard is hidden, hardware or already clear.
    ///
    /// The row's bottom does not depend on the lift (the inset grows upwards from it),
    /// so the result never feeds back into its own input.
    ///
    /// - Parameters:
    ///   - rowBottom: The field row's bottom edge, in window (global) points; the
    ///     field ends `fieldBottomPadding` above it.
    ///   - keyboardTop: The keyboard's top in the same space, or `nil` when hidden.
    ///   - fieldBottomPadding: The row's padding under the field.
    ///   - gap: Clearance between the field and the keyboard.
    /// - Returns: The extra bottom padding, in points (never negative).
    nonisolated static func keyboardLift(
        rowBottom: CGFloat, keyboardTop: CGFloat?, fieldBottomPadding: CGFloat = 8,
        gap: CGFloat = 8
    ) -> CGFloat {
        guard let keyboardTop else { return 0 }
        return max(0, (rowBottom - fieldBottomPadding) - (keyboardTop - gap)).rounded(.up)
    }

    // MARK: Search button alignment (#358)

    /// Diameter of the system Search button in the iPhone Duo vertical bar (measured
    /// folded portrait and inner landscape, iOS 27.1 simulator).
    nonisolated static let railSearchButtonSize: CGFloat = 48

    /// Gap between the vertical bar's Search button and the window's bottom edge.
    nonisolated static let railSearchButtonBottomInset: CGFloat = 24

    /// Diameter of the tab bar's Search button on the iPhone Duo inner display in
    /// portrait, the one pose with a horizontal tab bar.
    nonisolated static let tabBarSearchButtonSize: CGFloat = 62

    /// Padding above and below the field in its safe-area row.
    nonisolated static let rowPadding: CGFloat = 8

    /// Bottom scroll-view content inset that lets the last scrolled item rest clear of
    /// the floating bottom search row while accounting for the page's bottom safe area.
    ///
    /// - Parameters:
    ///   - containerMaxY: The host page view's bottom edge (`view.bounds.maxY`).
    ///   - fieldMinY: The bottom field's top edge in the host page's coordinates.
    ///   - fieldHeight: The bottom field's laid-out height (`0` before first layout).
    ///   - safeAreaBottom: The host page's bottom safe-area inset (`view.safeAreaInsets.bottom`).
    ///   - clearance: Breathing space between the scroll content's end and the field's top
    ///     (defaults to ``rowPadding``).
    /// - Returns: The additional bottom content inset in points, or `0` before the field
    ///   is laid out or when the safe area already clears the row.
    nonisolated static func scrollBottomInset(
        containerMaxY: CGFloat,
        fieldMinY: CGFloat,
        fieldHeight: CGFloat,
        safeAreaBottom: CGFloat,
        clearance: CGFloat = rowPadding
    ) -> CGFloat {
        guard containerMaxY > 0, fieldHeight > 0, fieldMinY < containerMaxY else { return 0 }
        return max(0, containerMaxY - fieldMinY + clearance - safeAreaBottom)
    }

    /// The field's minimum height: the system Search button's in the same pose
    /// (owner, issue #358: "align with Search button vertically (in height too)").
    ///
    /// - Parameter chrome: The window's section chrome.
    /// - Returns: The vertical bar's Search button size beside a vertical bar, else
    ///   the tab bar's.
    nonisolated static func fieldHeight(for chrome: DeviceLayout.SectionChrome) -> CGFloat {
        chrome.isVerticalBar ? railSearchButtonSize : tabBarSearchButtonSize
    }

    /// The vertical center of the system Search button in a Duo vertical bar.
    ///
    /// - Parameter windowBottom: The window's bottom edge in global points.
    /// - Returns: The Search button's center in the same coordinate space.
    nonisolated static func railSearchButtonCenter(windowBottom: CGFloat) -> CGFloat {
        windowBottom - railSearchButtonBottomInset - railSearchButtonSize / 2
    }

    /// Whether the software keyboard covers the bottom of the window.
    ///
    /// - Parameters:
    ///   - keyboardTop: The keyboard's top in window (screen) points, or `nil` while hidden.
    ///   - windowBottom: The window's bottom edge in the same space.
    /// - Returns: False when hidden, or for a hardware keyboard's off-screen frame.
    nonisolated static func keyboardCovers(keyboardTop: CGFloat?, windowBottom: CGFloat) -> Bool {
        guard let keyboardTop else { return false }
        return windowBottom <= 0 || keyboardTop < windowBottom
    }

    /// The keyboard geometry the field should consume while the keyboard is active.
    ///
    /// `UIKeyboardLayoutGuide` can still report its previous frame after the keyboard
    /// finishes dismissing. The native keyboard lifecycle is therefore the source of
    /// truth; after `keyboardDidHide`, the field must use its resting Search-button
    /// anchor instead of retaining keyboard padding.
    ///
    /// - Parameters:
    ///   - keyboardTop: The live keyboard guide's top, or `nil` when it is off-screen.
    ///   - keyboardActive: Whether the native keyboard is currently or is still
    ///     animating into/out of use.
    /// - Returns: `keyboardTop` while active, else `nil`.
    nonisolated static func activeKeyboardTop(
        _ keyboardTop: CGFloat?, keyboardActive: Bool
    ) -> CGFloat? {
        keyboardActive ? keyboardTop : nil
    }

    /// Padding under the field that centres it on the vertical bar's Search button
    /// (issue #358), or `nil` to keep the standard row.
    ///
    /// Beside a vertical bar (folded in every rotation, inner display in landscape) the
    /// system Search button's centre lies ``railSearchButtonBottomInset`` plus half
    /// ``railSearchButtonSize`` above the window's bottom; the row's own bottom is the
    /// page's bottom safe area, 10–34 pt higher, so the padding can be negative
    /// (the field reaches into the home-indicator area, level with the button). Only
    /// while the keyboard is hidden: above the keyboard the standard row and
    /// ``keyboardLift(rowBottom:keyboardTop:fieldBottomPadding:gap:)`` apply. With no
    /// vertical bar (inner portrait) the Search button sits in the tab bar, which the
    /// field must not cover, so the row stays above the bar.
    ///
    /// The row's bottom is the safe-area inset's anchor and does not depend on this
    /// padding, so the result never feeds back into its own input.
    ///
    /// - Parameters:
    ///   - chrome: The window's section chrome.
    ///   - rowBottom: The field row's bottom edge, in window (global) points.
    ///   - windowBottom: The window's bottom edge in the same space (measured past the
    ///     bottom safe area: ``DeviceLayout/size`` stops at it on iPhone Duo).
    ///   - fieldHeight: The field's measured height (taller than the button at large
    ///     Dynamic Type sizes; it stays centred).
    ///   - keyboardTop: The keyboard's top in the same space, or `nil` while hidden.
    /// - Returns: The bottom padding, in points, or `nil` for the standard row.
    nonisolated static func searchButtonAlignedBottomPadding(
        chrome: DeviceLayout.SectionChrome, rowBottom: CGFloat, windowBottom: CGFloat,
        fieldHeight: CGFloat, keyboardTop: CGFloat?
    ) -> CGFloat? {
        guard chrome.isVerticalBar, rowBottom > 0, windowBottom >= rowBottom, fieldHeight > 0,
              !keyboardCovers(keyboardTop: keyboardTop, windowBottom: windowBottom)
        else { return nil }
        let centre = railSearchButtonCenter(windowBottom: windowBottom)
        return (rowBottom - (centre + fieldHeight / 2)).rounded()
    }

    /// How far page-owned bottom chrome must move below its safe-area bottom so its
    /// controls centre on the iPhone Duo rail's Search button.
    ///
    /// - Parameters:
    ///   - chrome: The window's section chrome.
    ///   - safeBottom: The page's safe bottom in window points.
    ///   - windowBottom: The window's bottom in window points.
    ///   - controlHeight: The bottom chrome control's height.
    ///   - slotBottomPadding: Existing padding beneath the control inside its chrome slot.
    /// - Returns: The downward offset, or `nil` outside a vertical-bar layout.
    nonisolated static func railAlignedChromeOffset(
        chrome: DeviceLayout.SectionChrome,
        safeBottom: CGFloat,
        windowBottom: CGFloat,
        controlHeight: CGFloat,
        slotBottomPadding: CGFloat
    ) -> CGFloat? {
        guard let padding = searchButtonAlignedBottomPadding(
            chrome: chrome,
            rowBottom: safeBottom,
            windowBottom: windowBottom,
            fieldHeight: controlHeight,
            keyboardTop: nil
        ) else { return nil }
        return slotBottomPadding - padding
    }

    /// The row's padding under the field: centred on the vertical bar's Search button
    /// while the keyboard is hidden, else the standard ``rowPadding`` plus the larger of
    /// ``floatingRowClearance(rowBottom:floatingRowTop:)`` and
    /// ``keyboardLift(rowBottom:keyboardTop:fieldBottomPadding:gap:)``.
    ///
    /// - Parameters:
    ///   - chrome: The window's section chrome.
    ///   - rowBottom: The field row's bottom edge, in window (global) points.
    ///   - windowBottom: The window's bottom edge in the same space.
    ///   - fieldHeight: The field's measured height.
    ///   - keyboardTop: The keyboard's top in the same space, or `nil` while hidden.
    ///   - floatingRowTop: The floating page tools row's top in the same space, or
    ///     `nil` where no row floats (``PageToolsRegistry/floatingRowTop``).
    /// - Returns: The bottom padding, in points.
    nonisolated static func bottomPadding(
        chrome: DeviceLayout.SectionChrome, rowBottom: CGFloat, windowBottom: CGFloat,
        fieldHeight: CGFloat, keyboardTop: CGFloat?, floatingRowTop: CGFloat? = nil
    ) -> CGFloat {
        if let aligned = searchButtonAlignedBottomPadding(
            chrome: chrome, rowBottom: rowBottom, windowBottom: windowBottom,
            fieldHeight: fieldHeight, keyboardTop: keyboardTop
        ) {
            return aligned
        }
        return rowPadding + max(
            floatingRowClearance(rowBottom: rowBottom, floatingRowTop: floatingRowTop),
            keyboardLift(rowBottom: rowBottom, keyboardTop: keyboardTop, fieldBottomPadding: rowPadding)
        )
    }

    /// Extra padding that lifts the row above the floating page tools (issue #633).
    ///
    /// Where page tools float (iPhone Duo inner display in portrait), the selected
    /// tab's floating row sits in its navigation stack's bottom safe-area inset. Pages
    /// now end their safe area at the row themselves
    /// (``FloatingPageToolsFit/pageBottomReserve(pageBottom:floatingRowTop:)``, #678),
    /// so this is normally zero; it stays as a measured guard so the field never covers
    /// the row while that reserve settles. The row's bottom is the inset's anchor,
    /// independent of this padding, so the result never feeds back into its own input;
    /// with the keyboard up, both rise and the field stays above the row.
    ///
    /// - Parameters:
    ///   - rowBottom: The field row's bottom edge, in window (global) points.
    ///   - floatingRowTop: The floating row's top in the same space, or `nil` where no
    ///     row floats.
    /// - Returns: The overlap to clear, in points (never negative).
    nonisolated static func floatingRowClearance(rowBottom: CGFloat, floatingRowTop: CGFloat?) -> CGFloat {
        guard let floatingRowTop, rowBottom > 0 else { return 0 }
        return max(0, rowBottom - floatingRowTop).rounded(.up)
    }
}

// MARK: - Page tool metrics

/// Shared row heights for page tools that sit beside the system Search button.
enum PageToolMetrics {
    /// Shared height, spacing and rail placement for one page-tool row.
    struct Row: Equatable, Sendable {
        let controlHeight: CGFloat
        let spacing: CGFloat
        let sharesSearchRow: Bool
    }

    /// The HIG minimum target for an interactive control.
    nonisolated static let minimumTarget: CGFloat = 44

    /// Resolves the one metrics set for controls that share a placement row.
    ///
    /// - Parameter chrome: The window's section chrome.
    /// - Returns: Vertical-bar controls share Search; horizontal-bar controls keep the
    ///   floating row's existing metrics.
    nonisolated static func row(for chrome: DeviceLayout.SectionChrome) -> Row {
        chrome.isVerticalBar
            ? Row(
                controlHeight: rowControlHeight(for: chrome),
                spacing: BottomSearchFieldPlacement.actionGap,
                sharesSearchRow: true
            )
            : Row(
                controlHeight: FloatingPageToolsFit.slot,
                spacing: FloatingPageToolsFit.spacing,
                sharesSearchRow: false
            )
    }

    /// The height of a page tool sharing a row with the Search button.
    ///
    /// - Parameter chrome: The row's placement chrome.
    /// - Returns: The system Search button's diameter, never below the minimum target.
    nonisolated static func rowControlHeight(for chrome: DeviceLayout.SectionChrome) -> CGFloat {
        max(minimumTarget, BottomSearchFieldPlacement.fieldHeight(for: chrome))
    }

    /// The row width required by icon-only buttons at the supplied height.
    ///
    /// - Parameters:
    ///   - count: Number of buttons.
    ///   - height: One button's height and minimum diameter.
    /// - Returns: The buttons plus their inter-button gaps.
    nonisolated static func iconRowWidth(count: Int, height: CGFloat) -> CGFloat {
        guard count > 0 else { return 0 }
        return CGFloat(count) * height
            + CGFloat(count - 1) * BottomSearchFieldPlacement.actionGap
    }
}

// MARK: - Column

/// Pads a full-width row into the bottom search field's column
/// (``BottomSearchFieldPlacement/horizontalPadding(container:hinge:layoutDirection:)``),
/// so a control above the content (Search's scope bar, issue #349) shares the field's
/// leading and trailing edges in every pose.
struct BottomSearchFieldColumn: ViewModifier {
    /// ``BottomSearchFieldPlacement/pageHinge(for:)`` (window points).
    let hinge: CGRect?
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var rowFrame = CGRect.zero

    func body(content: Content) -> some View {
        let padding = BottomSearchFieldPlacement.horizontalPadding(
            container: rowFrame, hinge: hinge, layoutDirection: layoutDirection
        )
        content
            .frame(maxWidth: .infinity)
            .padding(.leading, padding.leading)
            .padding(.trailing, padding.trailing)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                rowFrame = frame
            }
    }
}

extension View {
    /// Lays this full-width row out in the iPhone Duo bottom search field's column:
    /// 16 pt margins, or the trailing page across a book-pose fold
    /// (``BottomSearchFieldColumn``).
    ///
    /// - Parameter hinge: ``BottomSearchFieldPlacement/pageHinge(for:)``.
    /// - Returns: The padded row.
    func bottomSearchFieldColumn(hinge: CGRect?) -> some View {
        modifier(BottomSearchFieldColumn(hinge: hinge))
    }
}

// MARK: - Field

/// The iPhone Duo bottom search field: the shared ``GlobalSearchField`` on Liquid
/// Glass (owner, issue #358), in a page's bottom safe area, in the
/// ``BottomSearchFieldColumn`` (full width, or the trailing page across a book fold).
///
/// Used by Songs' Filter field (issue #333) and the Search tab on the inner display
/// (issue #349). It is as tall as the system Search button in the same pose and, beside
/// the vertical bar with the keyboard hidden, centred on it
/// (``BottomSearchFieldPlacement/bottomPadding(chrome:rowBottom:windowBottom:fieldHeight:keyboardTop:floatingRowTop:)``).
/// Where page tools float (inner portrait, issue #633) it stacks 8 pt above their row
/// (``BottomSearchFieldPlacement/floatingRowClearance(rowBottom:floatingRowTop:)``).
/// As a bottom safe-area inset it rises with the keyboard, plus any measured
/// ``BottomSearchFieldPlacement/keyboardLift(rowBottom:keyboardTop:fieldBottomPadding:gap:)``
/// the system leaves it short. It can report its top for a list's
/// ``SwiftUI/View/bottomChromeFade(chromeTop:distance:in:)``.
struct BottomSearchField: View {
    @Binding var text: String
    let prompt: String
    /// Spoken name of the field.
    let accessibilityLabel: String
    /// UI-test identifier of the text field.
    let identifier: String
    /// UI-test identifier of the clear button.
    let clearIdentifier: String
    /// ``BottomSearchFieldPlacement/pageHinge(for:)`` (window points).
    let hinge: CGRect?
    /// Focus the field (keyboard up) when it appears and whenever this turns on.
    var focusesOnAppear = false
    /// Return/Search was pressed.
    var submit: () -> Void = {}
    /// Coordinate space shared with a faded list, if any.
    var space: String?
    /// Receives the field's top in `space`.
    var chromeTopChanged: (CGFloat?) -> Void = { _ in }
    @State private var rowBottom: CGFloat = 0
    /// The software keyboard's top in screen points (an iPhone window fills its
    /// screen, so global points), or `nil` while it is hidden.
    @State private var keyboardTop: CGFloat?
    /// The field's height (the Search button's, or taller at large Dynamic Type sizes).
    @State private var fieldHeight: CGFloat = 0
    /// The window's bottom edge in global points, past the bottom safe area
    /// (``WindowBottomProbe``).
    @State private var windowBottom: CGFloat = 0
    @Environment(\.deviceLayout) private var layout
    /// The floating page tools, where they float (issue #633); the field stacks above them.
    @Environment(\.pageToolsRegistry) private var pageTools

    var body: some View {
        let minHeight = BottomSearchFieldPlacement.fieldHeight(for: layout.sectionChrome)
        let bottom = BottomSearchFieldPlacement.bottomPadding(
            chrome: layout.sectionChrome, rowBottom: rowBottom, windowBottom: windowBottom,
            fieldHeight: max(fieldHeight, minHeight), keyboardTop: keyboardTop,
            floatingRowTop: pageTools?.floatingRowTop
        )
        GlobalSearchField(
            text: $text, prompt: prompt, accessibilityLabel: accessibilityLabel,
            identifier: identifier, clearIdentifier: clearIdentifier,
            focusesOnAppear: focusesOnAppear, surface: .floating, minHeight: minHeight,
            submit: submit
        )
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            fieldHeight = height
        }
        .modifier(BottomChromeTopReport(space: space, changed: chromeTopChanged))
        .bottomSearchFieldColumn(hinge: hinge)
        .padding(.top, BottomSearchFieldPlacement.rowPadding)
        .padding(.bottom, bottom)
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { bottom in
            rowBottom = bottom
        }
        .background { WindowBottomProbe { windowBottom = $0 } }
        #if os(iOS)
        .onReceive(
            NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)
        ) { note in
            let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
            keyboardTop = end.map(\.minY)
        }
        .onReceive(
            NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)
        ) { _ in
            keyboardTop = nil
        }
        #endif
    }
}

/// Reports the window's bottom edge in global points: the edge the system Search button
/// is placed from (issue #358).
///
/// On iPhone Duo the SwiftUI hierarchy ends at the bottom safe area (the root measures
/// 644 pt of a 678 pt folded window), so even a probe that ignores the safe area stops
/// short; iOS reads the hosting `UIWindow`'s bounds instead (window points, which are
/// SwiftUI's global points on iPhone). Elsewhere (the macOS hosted tests) a full-bleed
/// SwiftUI probe suffices.
private struct WindowBottomProbe: View {
    let changed: (CGFloat) -> Void

    var body: some View {
        #if os(iOS)
        WindowBoundsReader(changed: changed)
            .accessibilityHidden(true)
        #else
        Color.clear
            .ignoresSafeArea(.container, edges: .bottom)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { bottom in
                changed(bottom)
            }
            .accessibilityHidden(true)
        #endif
    }
}

#if os(iOS)
/// A zero-content UIKit view that reports its window's bottom whenever it moves to a
/// window or is laid out again (rotation, fold and unfold re-lay the row out).
private struct WindowBoundsReader: UIViewRepresentable {
    let changed: (CGFloat) -> Void

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        view.changed = changed
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) {
        view.changed = changed
        view.report()
    }

    /// Posts the window's bottom after layout, only when it changes.
    final class ProbeView: UIView {
        var changed: ((CGFloat) -> Void)?
        private var reported: CGFloat?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            report()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            report()
        }

        /// Report `window.bounds.maxY` if it differs from the last report.
        func report() {
            guard let window, window.bounds.maxY != reported else { return }
            let bottom = window.bounds.maxY
            reported = bottom
            let changed = changed
            // Never mutate SwiftUI state during its own layout pass.
            DispatchQueue.main.async { changed?(bottom) }
        }
    }
}
#endif

/// Reports the field's top for a faded list when the page shares a coordinate space.
private struct BottomChromeTopReport: ViewModifier {
    let space: String?
    let changed: (CGFloat?) -> Void

    func body(content: Content) -> some View {
        if let space {
            content.reportsBottomChromeTop(in: space, changed)
        } else {
            content
        }
    }
}

// MARK: - Fade

/// A list's fade above the iPhone Duo bottom search field: the shared
/// ``SwiftUI/View/bottomChromeFade(chromeTop:distance:in:)`` (scroll-edge R1), used by
/// Songs (issue #333) and Search's results (issue #349).
///
/// The scroll-driven fade height lives here, not on the page, so the last fade-height
/// of scrolling re-renders only this modifier, never the page's filter/sort pipeline
/// (issues #8, #325).
struct BottomSearchFieldFade: ViewModifier {
    /// The field's top, read in the page's `body` (issue #294).
    let chromeTop: CGFloat?
    /// Whether the page shows the bottom field.
    let enabled: Bool
    /// Coordinate space shared with the field.
    let space: String
    @State private var distance = 0.0

    func body(content: Content) -> some View {
        if enabled {
            content.bottomChromeFade(chromeTop: chromeTop, distance: $distance, in: space)
        } else {
            content
        }
    }
}
