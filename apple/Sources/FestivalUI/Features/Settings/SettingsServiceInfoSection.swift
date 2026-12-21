import QuartzCore
import Foundation
import Observation
import FestivalCore
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

// MARK: - Model

/// Polls `GET /api/service-info` while Settings is visible and reduces each read through the
/// web's monotonic progress rules, the native form of `useServiceInfo('settings')` +
/// `SettingsServiceProgressCard`.
@MainActor
@Observable
final class SettingsServiceInfoModel {
    /// Load phase of the latest poll.
    enum Phase: Equatable {
        case loading
        case loaded(ServiceInfoSnapshot, ServiceProgressDisplay)
        case failed
    }

    /// Web cadence (`SERVICE_INFO_SETTINGS_POLL_MS` / `…_UNAVAILABLE_RETRY_MS`): 5 s either way.
    static let pollInterval: Duration = .seconds(5)

    private(set) var phase: Phase
    @ObservationIgnored private var memory: ServiceProgressMemory?

    /// Create a model.
    ///
    /// - Parameter phase: Starting phase; `.loading` in the app, a fixed state in hosted tests.
    init(phase: Phase = .loading) {
        self.phase = phase
    }

    /// Fold one read (or failure) into the displayed state. A failure after a success keeps
    /// the failure visible rather than silently showing old progress.
    ///
    /// - Parameter result: Latest read.
    func apply(_ result: Result<ServiceInfoSnapshot, Error>) {
        switch result {
        case let .success(snapshot):
            let reduced = ServiceProgressReducer.reduce(memory, snapshot.info)
            memory = reduced.memory
            phase = .loaded(snapshot, reduced.display)
        case .failure:
            phase = .failed
        }
    }

    /// Poll until cancelled (the view's `.task(id:)` cancels when Settings hides).
    ///
    /// - Parameter read: One service-info read.
    func poll(_ read: @escaping @Sendable () async throws -> ServiceInfoSnapshot) async {
        while !Task.isCancelled {
            do {
                let snapshot = try await read()
                try Task.checkCancellation()
                apply(.success(snapshot))
            } catch is CancellationError {
                return
            } catch let error as URLError where error.code == .cancelled {
                return
            } catch {
                apply(.failure(error))
            }
            try? await Task.sleep(for: Self.pollInterval)
        }
    }
}

// MARK: - Rows

/// Everything the card shows for one state, derived independently of rendering.
struct ServiceInfoRows: Equatable {
    /// Leading row: "Leaderboard Service State" with description and trailing process state.
    var stateDescription: String
    var processState: ServiceProcessState
    /// Phase row title, or nil when there is no phase to show.
    var phaseTitle: String?
    /// Bar: nil = no bar; `.some(nil)` = indeterminate; `.some(x)` = 0–100.
    var barPercent: Double??
    var progressText: String?
    var unitsText: String?
    /// Registered-band discovery lookup line under the bar, nil for every other phase.
    var attemptText: String?
    /// Last publication row; nil until the first successful read (the web shows only the
    /// state row while loading or after a failed first read).
    var lastPublished: String?
    /// Public-read freeze explanation (native addition), nil when reads are live.
    var freezeNotice: String?

    /// Build rows for a load phase.
    ///
    /// - Parameters:
    ///   - phase: Model phase.
    ///   - timeZone: Display time zone.
    ///   - locale: Display locale.
    /// - Returns: Row content.
    static func make(
        _ phase: SettingsServiceInfoModel.Phase, timeZone: TimeZone = .current, locale: Locale = .current
    ) -> ServiceInfoRows {
        switch phase {
        case .loading:
            return ServiceInfoRows(stateDescription: "Loading", processState: .loading)
        case .failed:
            return ServiceInfoRows(stateDescription: "Failed to load", processState: .stopped)
        case let .loaded(snapshot, display):
            let info = snapshot.info
            let updating = info.currentUpdate.status == "updating"
            let state = ServiceInfoText.processState(info)
            let phaseLabel = ServiceInfoText.phaseLabel(info, display: display)
            let showPhase = updating || display.phaseId != nil || info.currentUpdate.phase != nil
            let bar = display.barProgress
            let showBar = updating && bar?.kind != .notApplicable
            let determinate = bar?.kind == .exact && bar?.percent != nil
            return ServiceInfoRows(
                stateDescription: updating ? phaseLabel : ServiceInfoText.serviceState(info, state: state),
                processState: state,
                phaseTitle: showPhase
                    ? ServiceInfoText.phaseTitle(
                        phase: phaseLabel, subphase: ServiceInfoText.subphaseLabel(info, display: display))
                    : nil,
                barPercent: showBar ? .some(determinate ? bar?.percent : nil) : nil,
                progressText: showBar ? ServiceInfoText.progressText(bar) : nil,
                unitsText: showBar ? ServiceInfoText.unitsText(bar) : nil,
                attemptText: showBar ? ServiceInfoText.discoveryAttemptText(display) : nil,
                lastPublished: ServiceInfoText.lastPublished(info, timeZone: timeZone, locale: locale),
                freezeNotice: ServiceInfoText.freezeNotice(snapshot)
            )
        }
    }
}

// MARK: - Bar

/// Web-style capsule progress bar (purple fill on a muted track, 0.65 rem tall). An unknown
/// total shows the web's sliding 38 % segment (`ServiceProgressSweep`, 1.25 s ease-in-out);
/// it holds a still, empty track under system or in-app Reduce Motion, in an inactive scene
/// or hidden window, and in UI-test runs (`FST_DEBUG_STILL_BACKGROUND`), where a perpetual
/// animation would keep XCUITest from idling.
enum ServiceProgressBar {
    /// Whether an unknown total sweeps the indeterminate segment.
    ///
    /// - Parameters:
    ///   - percent: 0–100, or nil for an unknown total.
    ///   - reduceMotion: System or in-app Reduce Motion.
    ///   - sceneActive: Active scene in a visible window (`AnimationActivity.sceneActive`).
    ///   - still: The UI-test still-animation override.
    /// - Returns: True only for an unknown total with motion allowed in an active scene.
    static func sweeps(percent: Double?, reduceMotion: Bool, sceneActive: Bool, still: Bool) -> Bool {
        percent == nil && !reduceMotion && sceneActive && !still
    }
}

// MARK: - Indeterminate sweep

/// The web's `settings-progress-indeterminate` segment, played by Core Animation. The host
/// re-adds its animation whenever it enters a window or its width changes, phased on the
/// shared wall clock. The segment's model position is off the track, so a dropped animation
/// leaves an empty track, never a frozen segment (issue #556).
enum ServiceProgressSweep {
    /// Segment width as a fraction of the track (web `width: 38%`).
    static let segmentFraction: CGFloat = 0.38

    /// One sweep (web `animation: settings-progress-indeterminate 1.25s`).
    static let period: Double = 1.25

    /// Web keyframes' `translateX` at 0 %, 50 % and 100 %, in segment widths.
    static let keyframes: [CGFloat] = [-1.1, 1.65, 3.0]

    /// Keyframe times (web `0%`, `50%`, `100%`).
    static let keyTimes: [Double] = [0, 0.5, 1]

    /// The sweep animation for a track: the web's keyframes in points, CSS `ease-in-out`
    /// on each half (CSS applies the timing function per keyframe interval; Core
    /// Animation's `easeInEaseOut` is the same `cubic-bezier(0.42, 0, 0.58, 1)`), repeating,
    /// with its cycle aligned to the wall clock so re-adding it resumes mid-sweep.
    ///
    /// - Parameters:
    ///   - trackWidth: Track width in points.
    ///   - mediaTime: `CACurrentMediaTime()` now.
    ///   - date: Wall-clock now.
    /// - Returns: A `transform.translation.x` animation for the segment layer.
    static func animation(trackWidth: CGFloat, mediaTime: CFTimeInterval, date: Date) -> CAKeyframeAnimation {
        let segment = trackWidth * segmentFraction
        let animation = CAKeyframeAnimation(keyPath: "transform.translation.x")
        animation.values = keyframes.map { NSNumber(value: Double($0 * segment)) }
        animation.keyTimes = keyTimes.map { NSNumber(value: $0) }
        animation.timingFunctions = Array(
            repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: keyframes.count - 1
        )
        animation.calculationMode = .linear
        animation.duration = period
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        animation.beginTime = mediaTime - ShopPulseClock.elapsed(period: period, at: date)
        return animation
    }

    /// Resting translation of the segment: the first keyframe, fully left of the track.
    ///
    /// - Parameter trackWidth: Track width in points.
    /// - Returns: The model-layer x translation.
    static func restingOffset(trackWidth: CGFloat) -> CGFloat {
        keyframes[0] * trackWidth * segmentFraction
    }
}

/// Capsule-clipped host of the sweeping segment layer; never a hit-test or accessibility
/// target.
final class ServiceProgressSweepView: PlatformLayerHostView {
    /// Animation key of the running sweep.
    static let animationKey = "sweep"
    /// The sweeping segment (exposed to hosted tests).
    let segmentLayer = CALayer()
    /// Track width the running animation was planned for.
    private var plannedWidth: CGFloat?

    override init(frame: CGRect) {
        super.init(frame: frame)
        #if os(iOS)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        clipsToBounds = true
        layer.cornerCurve = .continuous
        layer.addSublayer(segmentLayer)
        #elseif os(macOS)
        wantsLayer = true
        setAccessibilityElement(false)
        layer?.masksToBounds = true
        layer?.addSublayer(segmentLayer)
        #endif
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    #if os(iOS)
    override func layoutSubviews() {
        super.layoutSubviews()
        refresh()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // Animations are dropped while detached (lazy realization, tab switches).
        plannedWidth = nil
        refresh()
    }
    #elseif os(macOS)
    override func layout() {
        super.layout()
        refresh()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        plannedWidth = nil
        refresh()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    #endif

    /// Apply the resolved segment colour.
    ///
    /// - Parameter color: Segment fill.
    func apply(color: CGColor) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        segmentLayer.backgroundColor = color
        CATransaction.commit()
        refresh()
    }

    /// Lay out the capsule clip and segment, and (re)start the sweep when the view is in a
    /// window and its width changed or the animation was dropped.
    private func refresh() {
        let size = bounds.size
        let width = size.width
        let segment = width * ServiceProgressSweep.segmentFraction
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        #if os(iOS)
        layer.cornerRadius = size.height / 2
        #elseif os(macOS)
        layer?.cornerRadius = size.height / 2
        #endif
        segmentLayer.cornerRadius = size.height / 2
        segmentLayer.bounds = CGRect(x: 0, y: 0, width: segment, height: size.height)
        segmentLayer.anchorPoint = .zero
        segmentLayer.position = .zero
        segmentLayer.setAffineTransform(CGAffineTransform(
            translationX: ServiceProgressSweep.restingOffset(trackWidth: width), y: 0
        ))
        CATransaction.commit()
        let running = window != nil && width > 0
        let dropped = segmentLayer.animation(forKey: Self.animationKey) == nil
        guard running else {
            plannedWidth = nil
            segmentLayer.removeAnimation(forKey: Self.animationKey)
            return
        }
        guard plannedWidth != width || dropped else { return }
        plannedWidth = width
        segmentLayer.removeAnimation(forKey: Self.animationKey)
        segmentLayer.add(
            ServiceProgressSweep.animation(trackWidth: width, mediaTime: CACurrentMediaTime(), date: Date()),
            forKey: Self.animationKey
        )
    }
}
