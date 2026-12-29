import SwiftUI
import FestivalCore
import FestivalDesign

// MARK: - Visible loading region

/// Resolves a page or result spinner's usable viewport without subtracting chrome twice.
/// `usable`, `fold`, `keyboardTop` and `bottomChromeTop` use window coordinates; the
/// result uses the viewport's local coordinate space.
enum LoadingRegionPolicy {
    /// - Parameters:
    ///   - viewport: The actual viewport supplied by the parent.
    ///   - usable: A safe-area or chrome-clipped rectangle in window coordinates. Nil
    ///     means the parent already supplied the usable viewport.
    ///   - fold: The active separating fold in window coordinates, if one crosses the
    ///     viewport.
    ///   - keyboardTop: The software keyboard's top edge in window coordinates, or nil
    ///     while the keyboard is hidden. The keyboard is not a safe-area inset, so the
    ///     visible region must end there explicitly: without the clip a `fill` spinner
    ///     centres mid-window behind the keyboard and the bottom chrome it covers, and
    ///     the Search tab already clips its own region to `keyboardLayoutGuide`.
    ///   - bottomChromeTop: The top of visible bottom chrome in window coordinates, or
    ///     nil when no lower chrome floats over the viewport. Any desired gap is already
    ///     included by the provider, so the policy does not subtract it again.
    /// - Returns: The fold-safe region, in viewport coordinates. The safe area and both
    ///   lower edges are intersected once; a boundary at or above the visible top is
    ///   treated as degenerate and leaves that edge out.
    static func region(
        viewport: CGRect, usable: CGRect? = nil, fold: CGRect?, keyboardTop: CGFloat? = nil,
        bottomChromeTop: CGFloat? = nil
    ) -> CGRect {
        let candidate = viewport.intersection(usable ?? viewport)
        var visible = candidate.isNull || candidate.isEmpty ? viewport : candidate
        var bottom = visible.maxY
        for edge in [keyboardTop, bottomChromeTop] {
            if let edge, edge > visible.minY {
                bottom = min(bottom, edge)
            }
        }
        if bottom < visible.maxY {
            visible = CGRect(
                x: visible.minX, y: visible.minY, width: visible.width,
                height: bottom - visible.minY
            )
        }
        let foldSafe = FoldAvoidingPlacement.region(container: visible, fold: fold)
        return foldSafe.offsetBy(
            dx: visible.minX - viewport.minX,
            dy: visible.minY - viewport.minY
        )
    }
}

// MARK: - FestivalLoadingView

/// The app's one loading spinner (operator, 2026-09-28: "Any loading spinner should be
/// white, with no subtitle"). An indeterminate `ProgressView` drawn by
/// ``FestivalArcProgressStyle`` as a white arc spinning on a faint track (#635: the web
/// `ArcSpinner`, Android `FestivalLoading` and the Windows `ProgressRing` style), with no
/// visible title or subtitle text — only an accessibility label so VoiceOver still
/// announces what is loading.
///
/// Use this in place of every `ProgressView("…")`/`ProgressView()` across `Features/**`
/// (see `.agents/design/apple/liquid-glass.md` — spinners are content, not glass, so they
/// need no container of their own). Page/result regions opt into ``Placement/fill``
/// (web `SpinnerSize.LG`); rows, cards and footers keep the default intrinsic
/// ``Placement/inline`` sizing, chosen with `controlSize` (``FestivalArcMetrics``). A
/// status row whose text says what is in progress passes `status`, the one case with
/// visible text (Android's feedback status row).
///
/// The label goes on the progress view itself, so assistive technology meets one
/// element with the busy-indicator role and this name (#431). Wrapping it with
/// `accessibilityElement(children: .ignore)` left a role-less named element (`AXUnknown`
/// on the Mac) with no busy indicator reachable beneath it.
struct FestivalLoadingView: View {
    /// Whether the indicator occupies a bounded result region or stays intrinsic.
    enum Placement: Sendable {
        /// Keep the arc's intrinsic size for a row, card or footer.
        case inline
        /// Fill the parent's visible region and centre outside an active fold.
        case fill
    }

    /// Spoken-only context for VoiceOver; never rendered as visible text.
    var accessibilityLabel: String = "Loading"
    /// The parent supplies the region below page controls and above lower chrome.
    var placement: Placement = .inline
    /// Visible status text beside a small arc (a form's "Adding media…" row); it is
    /// also the spoken name. Nil for every other spinner, which shows no text.
    var status: String?
    var size: FestivalArcMetrics.Size?
    var identifier: String?

    @Environment(\.deviceLayout) private var layout

    @ViewBuilder
    var body: some View {
        switch placement {
        case .inline:
            indicator
        case .fill:
            GeometryReader { proxy in
                let viewport = proxy.frame(in: .global)
                let region = LoadingRegionPolicy.region(
                    viewport: viewport, fold: layout.splitHinge
                )
                indicator
                    .controlSize(.large)
                    .position(x: region.midX, y: region.midY)
            }
        }
    }

    /// One busy indicator; its placement wrapper adds no accessibility element.
    @ViewBuilder
    private var indicator: some View {
        if let status {
            ProgressView { Text(status) }
                .progressViewStyle(FestivalArcProgressStyle(size: size))
                .controlSize(.small)
        } else {
            let progress = ProgressView()
                .progressViewStyle(FestivalArcProgressStyle(size: size))
                .accessibilityLabel(accessibilityLabel)
            if let identifier { progress.accessibilityIdentifier(identifier) } else { progress }
        }
    }
}

// MARK: - Arc metrics

/// Web `@festival/theme` `Spinner` tokens: the arc's diameter and stroke per size, its
/// track opacity and one rotation's duration.
enum FestivalArcMetrics {
    /// Diameter and stroke width, in points.
    struct Size: Equatable, Sendable {
        let diameter: CGFloat
        let lineWidth: CGFloat
    }

    /// Web `SpinnerSize.SM`: status rows, artwork tiles and other small rows.
    static let small = Size(diameter: 24, lineWidth: 3)
    /// Navigation subtitle status: one line-height-scaled inline arc.
    static let inlineSubtitle = Size(diameter: 13, lineWidth: 1.75)
    static let navHeader = Size(diameter: 16, lineWidth: 2)
    /// Web `SpinnerSize.MD`: cards, rows and footers (Android's default).
    static let medium = Size(diameter: 36, lineWidth: 3)
    /// Web `SpinnerSize.LG`: page and result gates (web `LoadGate`, `Page`).
    static let large = Size(diameter: 48, lineWidth: 4)
    /// Web `Spinner.duration`: one full turn, in seconds.
    static let period: TimeInterval = 0.8
    /// The arc's sweep, a quarter turn like the web's coloured top border.
    static let sweep: Double = 0.25

    /// The web size for a SwiftUI control size.
    ///
    /// - Parameter controlSize: The environment's control size.
    /// - Returns: Small for mini/small, medium for regular and large for large/extra large.
    static func size(for controlSize: ControlSize) -> Size {
        switch controlSize {
        case .mini, .small: small
        case .large, .extraLarge: large
        default: medium
        }
    }

    /// Web `Spinner.trackColor` (10% white); 25% under Increase Contrast so the ring
    /// stays visible while the white arc keeps its contrast against it.
    ///
    /// - Parameter contrast: The environment's color-scheme contrast.
    /// - Returns: The track's white opacity.
    static func trackOpacity(_ contrast: ColorSchemeContrast) -> Double {
        trackOpacity(increasedContrast: contrast == .increased)
    }

    /// The track opacity from a plain flag (the UIKit port has no `ColorSchemeContrast`).
    ///
    /// - Parameter increasedContrast: System Increase Contrast is on.
    /// - Returns: The track ring's white opacity.
    static func trackOpacity(increasedContrast: Bool) -> Double {
        increasedContrast ? 0.25 : 0.10
    }

    /// The arc's rotation at `time`, synced to the wall clock so every spinner on screen
    /// turns in phase (the web's negative `animationDelay`).
    ///
    /// - Parameter time: Seconds since the reference date.
    /// - Returns: Degrees in `0..<360`, clockwise.
    static func angle(at time: TimeInterval) -> Double {
        let phase = time.truncatingRemainder(dividingBy: period) / period
        return (phase < 0 ? phase + 1 : phase) * 360
    }

    /// Whether the arc turns. It keeps turning under Reduce Motion, like the system
    /// indicator (#635), and holds still only under the Debug UI-test still override:
    /// a per-frame timeline keeps the app from idling, and an XCUITest query that starts
    /// during a slow load on a cold simulator then stalls ("Timed out while evaluating UI
    /// query", #690).
    ///
    /// - Parameter still: `DebugAnimationOverride.stillBackground`.
    /// - Returns: False only when the still override is on.
    static func turns(still: Bool) -> Bool {
        !still
    }
}

// MARK: - Inline subtitle spinner

/// A decorative arc spinner sized for a navigation subtitle status row.
///
/// The containing text supplies the accessibility label; this view is intentionally
/// hidden from the accessibility tree. Its arc keeps turning under Reduce Motion.
struct FestivalInlineArcSpinner: View {
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        FestivalFixedArc(
            size: FestivalArcMetrics.inlineSubtitle,
            trackOpacity: FestivalArcMetrics.trackOpacity(contrast)
        )
        .accessibilityHidden(true)
    }

}

// MARK: - Sync glyph

/// The static download glyph inside a sync indicator (owner decision 2026-12-23, R46 of
/// `page-tools-and-nav-chrome`): strictly decorative, never moves, and the owner-chosen
/// differentiator between sync activity and generic loading, which stays a bare arc. An
/// owner override is a one-line change to these constants (mirrors UIKit's
/// ``UKSyncDownloadArcView``).
enum FestivalSyncGlyph {
    /// The glyph's SF Symbol name.
    static let symbolName = "arrow.down"
    /// The glyph's font weight.
    static let weight: Font.Weight = .semibold
    /// Point size inside the 16 pt `navHeader` arc's 12 pt hole (header slot).
    static let headerPointSize: CGFloat = 9
    /// Point size inside the 24 pt small arc's 18 pt hole (status rows).
    static let rowPointSize: CGFloat = 11
}

/// Persistent 24 pt toolbar slot; hosts either the 16 pt sync arc or the offline cloud icon.
struct FestivalNavSyncIndicator: View {
    let mode: SyncHeaderIndicatorMode
    var hidesImmediately = false
    @Environment(\.accessibilityReduceMotion) private var systemMotion
    @AppStorage("fst.accessibility.reduceMotion") private var appMotion = false
    @State private var syncingOpacity: Double = 0
    @State private var offlineOpacity: Double = 0
    @State private var interruptionGeneration = 0

    init(mode: SyncHeaderIndicatorMode, hidesImmediately: Bool = false) {
        self.mode = mode
        self.hidesImmediately = hidesImmediately
    }

    init(visible: Bool, hidesImmediately: Bool = false) {
        self.mode = visible ? .syncing : .hidden
        self.hidesImmediately = hidesImmediately
    }

    struct AnimationState: Equatable {
        let mode: SyncHeaderIndicatorMode
        let hidesImmediately: Bool
        let reduceMotion: Bool

        init(mode: SyncHeaderIndicatorMode, hidesImmediately: Bool, reduceMotion: Bool) {
            self.mode = mode
            self.hidesImmediately = hidesImmediately
            self.reduceMotion = reduceMotion
        }

        init(visible: Bool, hidesImmediately: Bool, reduceMotion: Bool) {
            self.mode = visible ? .syncing : .hidden
            self.hidesImmediately = hidesImmediately
            self.reduceMotion = reduceMotion
        }
    }

    var body: some View {
        let state = AnimationState(mode: mode, hidesImmediately: hidesImmediately,
            reduceMotion: appMotion || systemMotion)
        ZStack {
            FestivalLoadingView(accessibilityLabel: "Syncing", size: FestivalArcMetrics.navHeader,
                identifier: mode == .syncing ? "fst.shell.sync-activity" : nil)
                .opacity(syncingOpacity)
                .id(interruptionGeneration)
                .accessibilityHidden(while: mode != .syncing)
            // The decorative download glyph in the arc's hole (owner decision
            // 2026-12-23, R46): fades with the arc, never an accessibility element.
            // It shares the arc's interruption generation so a forced hide recreates it
            // and drops any in-flight fade, exactly like the arc view above.
            Image(systemName: FestivalSyncGlyph.symbolName)
                .font(.system(size: FestivalSyncGlyph.headerPointSize, weight: FestivalSyncGlyph.weight))
                .foregroundStyle(Color.white)
                .opacity(syncingOpacity)
                .id(interruptionGeneration)
                .accessibilityHidden(true)
            Image(systemName: "icloud.slash")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.white)
                .opacity(offlineOpacity)
                .accessibilityLabel("Offline")
                .accessibilityIdentifier(mode == .offline ? "fst.shell.sync-activity" : "")
                .accessibilityHidden(while: mode != .offline)
        }
        .frame(width: 24, height: 24)
        .accessibilityHidden(while: mode == .hidden)
        .onAppear {
            syncingOpacity = mode == .syncing ? 1 : 0
            offlineOpacity = mode == .offline ? 1 : 0
        }
        .onChange(of: state) { _, next in
            applyTransition(next)
        }
    }

    /// Commit opacity immediately on forced hides or Reduce Motion, interrupting any running fade.
    private func applyTransition(_ state: AnimationState) {
        let nextSyncing: Double = state.mode == .syncing ? 1 : 0
        let nextOffline: Double = state.mode == .offline ? 1 : 0
        if let duration = Self.animationDuration(visible: state.mode != .hidden,
            hidesImmediately: state.hidesImmediately, reduceMotion: state.reduceMotion) {
            withAnimation(.easeInOut(duration: duration)) {
                syncingOpacity = nextSyncing
                offlineOpacity = nextOffline
            }
        } else {
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                if state.mode != .syncing {
                    interruptionGeneration &+= 1
                }
                syncingOpacity = nextSyncing
                offlineOpacity = nextOffline
            }
        }
    }

    /// Normal transitions fade; forced hides and Reduce Motion commit opacity immediately.
    static func animationDuration(visible: Bool, hidesImmediately: Bool, reduceMotion: Bool) -> TimeInterval? {
        if reduceMotion || (!visible && hidesImmediately) { return nil }
        return visible ? SyncActivityIndicatorTransition.fadeInDuration : SyncActivityIndicatorTransition.fadeOutDuration
    }
}

/// Draws an arc at an explicit size instead of the environment control size.
struct FestivalFixedArc: View {
    let size: FestivalArcMetrics.Size
    let trackOpacity: Double

    var body: some View {
        TimelineView(.animation(
            minimumInterval: nil,
            paused: !FestivalArcMetrics.turns(still: DebugAnimationOverride.stillBackground)
        )) { context in
            let inset = size.lineWidth / 2
            ZStack {
                Circle()
                    .inset(by: inset)
                    .stroke(Color.white.opacity(trackOpacity), lineWidth: size.lineWidth)
                Circle()
                    .inset(by: inset)
                    .trim(from: 0, to: FestivalArcMetrics.sweep)
                    .stroke(Color.white, lineWidth: size.lineWidth)
                    .rotationEffect(.degrees(-135 + FestivalArcMetrics.angle(
                        at: context.date.timeIntervalSinceReferenceDate
                    )))
            }
        }
        .frame(width: size.diameter, height: size.diameter)
    }
}

// MARK: - Sync download arc (status rows)

/// The Sync Settings status row's download-arc composite: the app's standard small arc
/// with the decorative ``FestivalSyncGlyph`` centred in its hole (owner decision
/// 2026-12-23, R46 of `page-tools-and-nav-chrome`; mirrors UIKit's
/// `UKSyncDownloadArcView`). Strictly decorative — the row's status text supplies
/// accessibility and this composite is hidden from the accessibility tree (the
/// progress-bar pattern keeps one spoken unit per row).
struct FestivalSyncDownloadArc: View {
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack {
            FestivalFixedArc(
                size: FestivalArcMetrics.small,
                trackOpacity: FestivalArcMetrics.trackOpacity(contrast)
            )
            Image(systemName: FestivalSyncGlyph.symbolName)
                .font(.system(size: FestivalSyncGlyph.rowPointSize, weight: FestivalSyncGlyph.weight))
                .foregroundStyle(Color.white)
        }
        .frame(width: FestivalArcMetrics.small.diameter, height: FestivalArcMetrics.small.diameter)
        .accessibilityHidden(true)
    }
}

// MARK: - FestivalArcProgressStyle

/// Draws an indeterminate `ProgressView` as the cross-platform arc spinner: a white
/// quarter arc turning once every 0.8 s on a faint full-circle track. Only
/// ``FestivalLoadingView`` applies it; the progress view keeps its busy-indicator role
/// and label. A configuration label (status text) sits beside the arc.
struct FestivalArcProgressStyle: ProgressViewStyle {
    var size: FestivalArcMetrics.Size? = nil
    func makeBody(configuration: Configuration) -> some View {
        Group {
            if let label = configuration.label {
                HStack(spacing: 12) {
                    FestivalArc(size: size)
                    label.foregroundStyle(FestivalText.primary)
                }
            } else {
                FestivalArc(size: size)
            }
        }
        // A custom style's drawing exposes no busy indicator, so assistive technology
        // meets the system circular indicator for the same configuration instead (#431).
        .accessibilityRepresentation {
            ProgressView(configuration).progressViewStyle(.circular)
        }
    }
}

/// The arc and its track at the environment's control size.
private struct FestivalArc: View {
    @Environment(\.controlSize) private var controlSize
    @Environment(\.colorSchemeContrast) private var contrast
    var size: FestivalArcMetrics.Size?

    var body: some View {
        if let size { FestivalFixedArc(size: size, trackOpacity: FestivalArcMetrics.trackOpacity(contrast)) }
        else { arc(size: FestivalArcMetrics.size(for: controlSize)) }
    }

    private func arc(size: FestivalArcMetrics.Size) -> some View {
        TimelineView(.animation(
            minimumInterval: nil,
            paused: !FestivalArcMetrics.turns(still: DebugAnimationOverride.stillBackground)
        )) { context in
            let inset = size.lineWidth / 2
            ZStack {
                Circle()
                    .inset(by: inset)
                    .stroke(Color.white.opacity(FestivalArcMetrics.trackOpacity(contrast)), lineWidth: size.lineWidth)
                Circle()
                    .inset(by: inset)
                    .trim(from: 0, to: FestivalArcMetrics.sweep)
                    .stroke(Color.white, lineWidth: size.lineWidth)
                    // Centre the quarter arc on 12 o'clock at phase 0, like a top border.
                    .rotationEffect(.degrees(-135 + FestivalArcMetrics.angle(
                        at: context.date.timeIntervalSinceReferenceDate
                    )))
            }
        }
        .frame(width: size.diameter, height: size.diameter)
    }
}
