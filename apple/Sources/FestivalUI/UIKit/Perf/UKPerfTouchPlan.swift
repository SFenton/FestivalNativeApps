#if FST_PERF_TOUCH_DRIVER
import Foundation

/// The scroll workloads understood by the physical-device perf harness.
enum UKPerfTouchWorkload: String, Codable, Sendable {
    case flicks
    case sustainedDrags = "sustained-drags"
    case deepFlicks = "deep-flicks"
    case deepDrags = "deep-drags"
    case sheetCycle = "sheet-cycle"
    case subpageCycle = "subpage-cycle"
    case toggleCycle = "toggle-cycle"

    var isDeep: Bool { self == .deepFlicks || self == .deepDrags }
    var reservesModeledCoast: Bool { self == .deepFlicks }
    var isTransition: Bool {
        switch self {
        case .sheetCycle, .subpageCycle, .toggleCycle: true
        case .flicks, .sustainedDrags, .deepFlicks, .deepDrags: false
        }
    }
    var transitionWindowsPerAction: Int {
        switch self {
        case .sheetCycle, .subpageCycle: 2
        case .toggleCycle: 1
        case .flicks, .sustainedDrags, .deepFlicks, .deepDrags: 0
        }
    }
}

/// Finger travel direction in the native page's vertical coordinate space.
enum UKPerfTouchDirection: String, Codable, Sendable {
    case forward
    case reverse
}

/// Pure range planning for a deep synthetic scroll gesture.
struct UKPerfTouchRangePolicy {
    static let fallbackViewportAllowance = 1.0

    /// Resolves the remaining range in the gesture's movement direction.
    ///
    /// - Parameters:
    ///   - offset: Current vertical content offset.
    ///   - minimumOffset: Lower adjusted-content bound.
    ///   - maximumOffset: Upper adjusted-content bound.
    ///   - direction: Gesture movement direction.
    /// - Returns: The non-negative range available in that direction.
    static func remaining(
        offset: Double,
        minimumOffset: Double,
        maximumOffset: Double,
        direction: UKPerfTouchDirection
    ) -> Double {
        guard offset.isFinite, minimumOffset.isFinite, maximumOffset.isFinite,
              minimumOffset <= maximumOffset else { return 0 }
        switch direction {
        case .forward:
            return max(0, maximumOffset - offset)
        case .reverse:
            return max(0, offset - minimumOffset)
        }

        /// Alternation policy for paired controls such as Ascending / Descending.
        enum UKPerfTouchTogglePolicy {
            /// Selects the unselected member of a paired control.
            ///
            /// - Parameter selected: Ordered accessibility-selected states.
            /// - Returns: The first unselected member, or zero for a generic control.
            static func nextIndex(selected: [Bool]) -> Int {
                selected.firstIndex(of: false) ?? 0
            }
        }
    }

    /// Resolves the point range needed for contact plus the expected release travel.
    ///
    /// - Parameters:
    ///   - contactTravel: Planned synthetic-contact distance.
    ///   - viewportHeight: Height of the native scroll viewport.
    ///   - modeledCoastDistance: Modeled fast-coast travel, when the workload has an estimate.
    /// - Returns: The expected total travel, or one viewport plus contact when no coast estimate exists.
    static func requiredTravel(
        contactTravel: Double,
        viewportHeight: Double,
        modeledCoastDistance: Double?
    ) -> Double {
        precondition(
            contactTravel.isFinite && contactTravel >= 0
                && viewportHeight.isFinite && viewportHeight >= 0
        )
        if let modeledCoastDistance {
            precondition(modeledCoastDistance.isFinite && modeledCoastDistance >= 0)
            return contactTravel + modeledCoastDistance
        }
        return contactTravel + viewportHeight * fallbackViewportAllowance
    }

    /// Resolves the adjusted-content end used to maximize travel for a gesture.
    ///
    /// - Parameters:
    ///   - minimumOffset: Lower adjusted-content bound.
    ///   - maximumOffset: Upper adjusted-content bound.
    ///   - direction: Gesture movement direction.
    /// - Returns: The top for a forward gesture, or the bottom for a reverse gesture.
    static func resetTarget(
        minimumOffset: Double,
        maximumOffset: Double,
        direction: UKPerfTouchDirection
    ) -> Double {
        direction == .forward ? minimumOffset : maximumOffset
    }

    /// Resolves whether one finite range supports contact plus modeled coast travel.
    ///
    /// - Parameters:
    ///   - minimumOffset: Lower adjusted-content bound.
    ///   - maximumOffset: Upper adjusted-content bound.
    ///   - requiredTravel: Total modeled contact and coast travel.
    /// - Returns: Whether the complete bounded range can satisfy the plan.
    static func supportsDeepPlan(
        minimumOffset: Double,
        maximumOffset: Double,
        requiredTravel: Double
    ) -> Bool {
        minimumOffset.isFinite && maximumOffset.isFinite && requiredTravel.isFinite
            && minimumOffset <= maximumOffset
            && maximumOffset - minimumOffset + 0.5 >= requiredTravel
    }
}

/// Pure stability policy for realizing a self-sizing scroll view before a perf plan.
struct UKPerfTouchRangePrimePolicy {
    static let stabilityTolerance = 0.5
    static let requiredStablePasses = 2
    static let maximumPasses = 10

    private var previousMaximumOffset: Double
    private var stablePasses = 0
    private(set) var passCount = 0

    /// Starts the policy from the range observed before the first jump to the bottom.
    ///
    /// - Parameter maximumOffset: The initial adjusted-content maximum.
    init(maximumOffset: Double) {
        previousMaximumOffset = maximumOffset
    }

    /// Records one jump-and-layout pass.
    ///
    /// - Parameter maximumOffset: The adjusted-content maximum after the pass.
    /// - Returns: Whether the range has stabilized or the bounded pass cap is reached.
    mutating func isComplete(after maximumOffset: Double) -> Bool {
        passCount += 1
        if abs(maximumOffset - previousMaximumOffset) <= Self.stabilityTolerance {
            stablePasses += 1
        } else {
            stablePasses = 0
        }
        previousMaximumOffset = maximumOffset
        return stablePasses >= Self.requiredStablePasses || passCount >= Self.maximumPasses
    }
}

/// Pure policy for waiting on content extension before a deep gesture.
struct UKPerfTouchRangeWaitPolicy {
    enum Decision: Equatable, Sendable {
        case none
        case waitForContent
        case resetFinitePage
    }

    /// Resolves deep work after the available scroll range is measured.
    ///
    /// - Parameters:
    ///   - needsRange: Whether the next flick lacks its required remaining range.
    ///   - workload: Active synthetic workload.
    ///   - direction: Gesture movement direction.
    ///   - canExtendContent: Whether the page may append more forward range.
    /// - Returns: A pure wait, finite-page reset, or normal-preparation decision.
    static func decision(
        needsRange: Bool,
        workload: UKPerfTouchWorkload,
        direction: UKPerfTouchDirection,
        canExtendContent: Bool
    ) -> Decision {
        guard needsRange, workload.isDeep else { return .none }
        if direction == .forward, canExtendContent {
            return .waitForContent
        }
        return .resetFinitePage
    }

    /// Resolves whether a forward gesture may gain more range while the owner loads content.
    ///
    /// - Parameters:
    ///   - workload: Active synthetic workload.
    ///   - direction: Gesture movement direction.
    ///   - canExtendContent: Whether the current page owner can still append content.
    /// - Returns: `true` only for a deep forward gesture on an extensible owner.
    static func shouldWait(
        workload: UKPerfTouchWorkload,
        direction: UKPerfTouchDirection,
        canExtendContent: Bool
    ) -> Bool {
        workload.isDeep && direction == .forward && canExtendContent
    }
}

/// Pure scroll-state policy used before the perf driver repositions a list.
struct UKPerfTouchScrollRest {
    private static let stabilityTolerance = 0.5
    private static let boundaryTolerance = 0.001
    private(set) var restingFrameCount = 0
    private var restingOffset: Double?

    /// Observes one display frame and returns only after two consecutive resting frames.
    ///
    /// - Parameters:
    ///   - offset: Current vertical content offset.
    ///   - minimumOffset: The lower adjusted-content bound.
    ///   - maximumOffset: The upper adjusted-content bound.
    ///   - isTracking: Whether a touch is tracking.
    ///   - isDragging: Whether the user is dragging.
    ///   - isDecelerating: Whether UIKit is decelerating or bouncing.
    ///   - settledSignal: An authoritative settle signal from the page's drag observer.
    /// - Returns: `true` after the resting state survives one additional frame.
    mutating func observe(
        offset: Double,
        minimumOffset: Double,
        maximumOffset: Double,
        isTracking: Bool,
        isDragging: Bool,
        isDecelerating: Bool,
        settledSignal: Bool = false
    ) -> Bool {
        if settledSignal, offset.isFinite {
            restingFrameCount = 2
            restingOffset = offset
            return true
        }
        if Self.isSatisfied(
            offset: offset,
            minimumOffset: minimumOffset,
            maximumOffset: maximumOffset,
            isTracking: isTracking,
            isDragging: isDragging,
            isDecelerating: isDecelerating
        ) {
            if let restingOffset,
               abs(offset - restingOffset) <= Self.stabilityTolerance {
                restingFrameCount += 1
            } else {
                restingOffset = offset
                restingFrameCount = 1
            }
        } else {
            restingFrameCount = 0
            restingOffset = nil
        }
        return restingFrameCount >= 2
    }

    /// Returns whether UIKit is no longer touching or moving a finite scroll offset.
    ///
    /// - Parameters:
    ///   - offset: Current vertical content offset.
    ///   - minimumOffset: The lower adjusted-content bound.
    ///   - maximumOffset: The upper adjusted-content bound.
    ///   - isTracking: Whether a touch is tracking.
    ///   - isDragging: Whether the user is dragging.
    ///   - isDecelerating: Whether UIKit is decelerating or bouncing.
    /// - Returns: `true` only when all motion flags are clear and the range is valid.
    static func isSatisfied(
        offset: Double,
        minimumOffset: Double,
        maximumOffset: Double,
        isTracking: Bool,
        isDragging: Bool,
        isDecelerating: Bool
    ) -> Bool {
        offset.isFinite
            && minimumOffset.isFinite
            && maximumOffset.isFinite
            && minimumOffset <= maximumOffset
            && !isTracking
            && !isDragging
            && !isDecelerating
    }

    /// Returns whether deceleration has reached the edge in the requested direction.
    ///
    /// - Parameters:
    ///   - offset: Current vertical content offset.
    ///   - minimumOffset: The lower adjusted-content bound.
    ///   - maximumOffset: The upper adjusted-content bound.
    ///   - direction: Direction of the gesture's content movement.
    ///   - isMoving: Whether UIKit is dragging, decelerating or bouncing.
    /// - Returns: `true` only at the corresponding finite adjusted-content edge.
    static func reachedBoundary(
        offset: Double,
        minimumOffset: Double,
        maximumOffset: Double,
        direction: UKPerfTouchDirection,
        isMoving: Bool
    ) -> Bool {
        guard offset.isFinite, minimumOffset.isFinite, maximumOffset.isFinite,
              minimumOffset <= maximumOffset, isMoving
        else { return false }
        switch direction {
        case .forward:
            return offset >= maximumOffset - Self.boundaryTolerance
        case .reverse:
            return offset <= minimumOffset + Self.boundaryTolerance
        }
    }
}

/// Pure bounded timeout policy for settling the scroll view before driver work.
struct UKPerfTouchScrollSettlePolicy {
    static let timeout: TimeInterval = 3

    struct Outcome: Equatable {
        let waitedMilliseconds: Int
        let timedOut: Bool
    }

    /// Resolves one frame-ticker wait into stable report metadata.
    ///
    /// - Parameters:
    ///   - startedAt: Monotonic time when the wait began.
    ///   - settledAt: Monotonic time of the satisfying display frame, if any.
    ///   - finishedAt: Monotonic time after the frame wait returned.
    /// - Returns: Rounded wait duration and whether the settle deadline was exceeded.
    static func outcome(
        startedAt: TimeInterval,
        settledAt: TimeInterval?,
        finishedAt: TimeInterval
    ) -> Outcome {
        let elapsed = max(0, finishedAt - startedAt)
        let timedOut = settledAt.map { $0 > startedAt + timeout } ?? true
        return Outcome(
            waitedMilliseconds: Int((elapsed * 1_000).rounded()),
            timedOut: timedOut
        )
    }
}

/// The bounded readiness contract for a perf target after presentation or navigation.
struct UKPerfTouchReadinessPolicy {
    static let timeout: TimeInterval = 45
    static let requiredStablePasses = 2
    static let requiredNonScrollableStablePasses = 6

    enum Stage: Int, Sendable {
        case presentation = 1
        case target
        case topmost
        case layout
        case content
        case range
        case stable

        var name: String {
            switch self {
            case .presentation: "presentation"
            case .target: "target"
            case .topmost: "topmost"
            case .layout: "layout"
            case .content: "content"
            case .range: "range"
            case .stable: "stable"
            }
        }
    }

    struct State: Equatable, Sendable {
        let presentationComplete: Bool
        let targetInWindow: Bool
        let targetIsTopmost: Bool
        let targetLaidOut: Bool
        let firstContentPresent: Bool
        let scrollable: Bool
    }

    enum Decision: Equatable, Sendable {
        case waiting(Stage)
        case ready(scrollable: Bool)
    }

    private let allowsNonScrollable: Bool
    private var stablePasses = 0

    init(allowsNonScrollable: Bool) {
        self.allowsNonScrollable = allowsNonScrollable
    }

    /// Advances the readiness contract by one layout/display pass.
    ///
    /// - Parameter state: The latest target observations on the main thread.
    /// - Returns: The named blocking stage or a stable ready result.
    mutating func observe(_ state: State) -> Decision {
        let blockingStage: Stage?
        if !state.presentationComplete {
            blockingStage = .presentation
        } else if !state.targetInWindow {
            blockingStage = .target
        } else if !state.targetIsTopmost {
            blockingStage = .topmost
        } else if !state.targetLaidOut {
            blockingStage = .layout
        } else if !state.firstContentPresent {
            blockingStage = .content
        } else if !state.scrollable && !allowsNonScrollable {
            blockingStage = .range
        } else {
            blockingStage = nil
        }

        if let blockingStage {
            stablePasses = 0
            return .waiting(blockingStage)
        }
        stablePasses += 1
        let requiredPasses = state.scrollable
            ? Self.requiredStablePasses
            : Self.requiredNonScrollableStablePasses
        guard stablePasses >= requiredPasses else {
            return .waiting(.stable)
        }
        return .ready(scrollable: state.scrollable)
    }

    /// Reports whether a readiness wait has exceeded its bounded deadline.
    ///
    /// - Parameters:
    ///   - startedAt: Monotonic start time.
    ///   - now: Current monotonic time.
    /// - Returns: `true` only when the fixed timeout has elapsed.
    static func timedOut(startedAt: TimeInterval, now: TimeInterval) -> Bool {
        now >= startedAt + timeout
    }
}

/// Velocity progression over the moving portion of a synthetic touch.
enum UKPerfTouchVelocityProfile: String, Codable, Sendable {
    case constant
    case acceleratingRelease = "accelerating-release"

    /// Returns normalized travel at normalized elapsed time, with an average derivative of one.
    func progress(at fraction: Double) -> Double {
        let time = min(1, max(0, fraction))
        switch self {
        case .constant:
            return time
        case .acceleratingRelease:
            let exponent = 4.0
            return (exp(exponent * time) - 1) / (exp(exponent) - 1)
        }
    }

    /// The release-speed multiplier relative to the plan's average velocity.
    var terminalVelocityMultiplier: Double {
        switch self {
        case .constant:
            return 1
        case .acceleratingRelease:
            let exponent = 4.0
            return exponent * exp(exponent) / expm1(exponent)
        }
    }
}

/// One-shot emission policy for the first moving frame in a synthetic contact.
struct UKPerfTouchMoveStartPolicy {
    private(set) var emitted = false

    /// Returns whether the driver should emit the gesture's move-start marker.
    ///
    /// - Parameters:
    ///   - now: Current monotonic display-link time.
    ///   - moveStarted: Earliest allowed moving-contact time.
    /// - Returns: `true` only for the first frame at or after movement begins.
    mutating func shouldEmit(now: TimeInterval, moveStarted: TimeInterval) -> Bool {
        guard !emitted, now >= moveStarted else { return false }
        emitted = true
        return true
    }
}

/// One deterministic touch contact from a harness plan.
struct UKPerfTouchGesture: Sendable {
    let direction: UKPerfTouchDirection
    let startY: Double
    let endY: Double
    let horizontalFraction: Double
    let velocityPointsPerSecond: Double
    let pressDuration: TimeInterval
    let holdDuration: TimeInterval
    let gapAfter: TimeInterval?
    let duration: TimeInterval?
    let velocityProfile: UKPerfTouchVelocityProfile

    /// Resolves the moving-contact duration, optionally overriding distance / average speed.
    ///
    /// - Parameter distancePoints: Window-point distance between the first and final touch.
    /// - Returns: The plan's bounded movement duration.
    func movingDuration(distancePoints: Double) -> TimeInterval {
        if let duration { return duration }
        return abs(distancePoints) / velocityPointsPerSecond
    }

    /// Estimates the coast distance from modeled release speed until the scoring threshold.
    ///
    /// - Parameters:
    ///   - distancePoints: Window-point contact travel used to resolve an explicit duration.
    ///   - decelerationRatePerMillisecond: UIKit's multiplicative speed retained each millisecond.
    ///   - thresholdPointsPerSecond: Lowest speed still included in the fast-coast window.
    /// - Returns: The modeled point distance, including a velocity profile's release multiplier.
    func modeledFastCoastDistance(
        distancePoints: Double,
        decelerationRatePerMillisecond: Double,
        thresholdPointsPerSecond: Double = 300
    ) -> Double {
        let movingDuration = movingDuration(distancePoints: distancePoints)
        precondition(
            distancePoints.isFinite && distancePoints >= 0
                && movingDuration.isFinite && movingDuration > 0
        )
        let averageSpeed = abs(distancePoints) / movingDuration
        let releaseSpeed = averageSpeed * velocityProfile.terminalVelocityMultiplier
        precondition(
            releaseSpeed.isFinite && thresholdPointsPerSecond.isFinite
                && thresholdPointsPerSecond > 0
                && decelerationRatePerMillisecond.isFinite
                && 0 < decelerationRatePerMillisecond
                && decelerationRatePerMillisecond < 1,
            "Modeled coast inputs must be finite and bounded."
        )
        guard releaseSpeed > thresholdPointsPerSecond else { return 0 }
        return (releaseSpeed - thresholdPointsPerSecond)
            / (1_000 * -log(decelerationRatePerMillisecond))
    }

    /// Interpolates one display-frame point from the plan's velocity profile.
    ///
    /// - Parameters:
    ///   - start: First screen point in window coordinates.
    ///   - end: Final screen point in window coordinates.
    ///   - elapsed: Moving-contact elapsed seconds, excluding the initial press.
    ///   - duration: Total moving-contact duration.
    /// - Returns: The corresponding point in window coordinates.
    func point(from start: (x: Double, y: Double), to end: (x: Double, y: Double),
               elapsed: TimeInterval, duration: TimeInterval) -> (x: Double, y: Double) {
        let progress = velocityProfile.progress(at: duration > 0 ? elapsed / duration : 1)
        return (
            start.x + (end.x - start.x) * progress,
            start.y + (end.y - start.y) * progress
        )
    }
}

/// Strict, bounded in-process gesture input shared by the harness and offline tests.
struct UKPerfTouchPlan: Sendable {
    let workload: UKPerfTouchWorkload
    let dwellDuration: TimeInterval
    let gestures: [UKPerfTouchGesture]
    let actionCount: Int
    let settleDuration: TimeInterval
    let control: String?

    /// Decodes the harness's JSON plan from a base64 argument or app-container file.
    ///
    /// - Parameter data: UTF-8 JSON plan bytes.
    /// - Returns: A validated plan with deterministic profile defaults.
    /// - Throws: `DecodingError` or a wrapped `CocoaError` for malformed input.
    static func decode(_ data: Data) throws -> Self {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let raw = try decoder.decode(RawPlan.self, from: data)
        guard raw.dwellDuration.map({ (0...0.3).contains($0) && $0.isFinite }) ?? true else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: [CodingKeys.dwellDuration], debugDescription: "Dwell must be 0-300 ms.")
            )
        }
        if raw.workload.isTransition {
            guard (raw.gestures ?? []).isEmpty, (1...100).contains(raw.actionCount ?? 0) else {
                throw DecodingError.dataCorrupted(
                    .init(
                        codingPath: [CodingKeys.gestures],
                        debugDescription: "Expected 1-100 transition actions and no gestures."
                    )
                )
            }
            let settle = raw.settleDuration ?? 0.35
            guard (0...1.5).contains(settle), settle.isFinite else {
                throw DecodingError.dataCorrupted(
                    .init(codingPath: [CodingKeys.settleDuration], debugDescription: "Settle must be 0-1.5 seconds.")
                )
            }
            guard raw.workload != .toggleCycle || raw.control?.isEmpty == false else {
                throw DecodingError.dataCorrupted(
                    .init(codingPath: [CodingKeys.control], debugDescription: "toggle-cycle needs a control identifier.")
                )
            }
            return Self(
                workload: raw.workload,
                dwellDuration: 0,
                gestures: [],
                actionCount: raw.actionCount ?? 0,
                settleDuration: settle,
                control: raw.control
            )
        }
        guard (1...20).contains(raw.gestures?.count ?? 0) else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: [CodingKeys.gestures], debugDescription: "Expected 1-20 gestures.")
            )
        }
        let gestures = try (raw.gestures ?? []).map { try $0.validated() }
        return Self(
            workload: raw.workload,
            dwellDuration: raw.dwellDuration ?? 0,
            gestures: gestures,
            actionCount: 0,
            settleDuration: 0,
            control: nil
        )
    }

    private enum CodingKeys: String, CodingKey {
        case gestures
        case dwellDuration = "dwell_duration"
        case settleDuration = "settle_duration"
        case control
    }

    private struct RawPlan: Decodable {
        let workload: UKPerfTouchWorkload
        let dwellDuration: Double?
        let gestures: [RawGesture]?
        let actionCount: Int?
        let settleDuration: Double?
        let control: String?
    }

    private struct RawGesture: Decodable {
        let direction: UKPerfTouchDirection
        let startY: Double
        let endY: Double
        let velocity: Double
        let pressDuration: Double
        let holdDuration: Double
        let gapAfter: Double?
        let horizontalFraction: Double?
        let duration: Double?
        let velocityProfile: UKPerfTouchVelocityProfile?

        func validated() throws -> UKPerfTouchGesture {
            let values = [
                startY, endY, velocity, pressDuration, holdDuration,
                gapAfter ?? 0, horizontalFraction ?? 0.72, duration ?? 1,
            ]
            guard values.allSatisfy(\.isFinite),
                  (0.05...0.95).contains(startY),
                  (0.05...0.95).contains(endY),
                  abs(startY - endY) >= 0.25,
                  (250...10_000).contains(velocity),
                  (0...1).contains(pressDuration),
                  (0...0.25).contains(holdDuration),
                  (0...0.75).contains(gapAfter ?? 0),
                  (0.05...0.95).contains(horizontalFraction ?? 0.72),
                  duration.map({ (0.1...10).contains($0) }) ?? true
            else {
                throw DecodingError.dataCorrupted(
                    .init(codingPath: [], debugDescription: "Gesture values are out of bounds.")
                )
            }
            let expected = direction == .forward ? startY > endY : startY < endY
            guard expected else {
                throw DecodingError.dataCorrupted(
                    .init(codingPath: [], debugDescription: "Gesture direction disagrees with its endpoints.")
                )
            }
            return UKPerfTouchGesture(
                direction: direction,
                startY: startY,
                endY: endY,
                horizontalFraction: horizontalFraction ?? 0.72,
                velocityPointsPerSecond: velocity,
                pressDuration: pressDuration,
                holdDuration: holdDuration,
                gapAfter: gapAfter,
                duration: duration,
                velocityProfile: velocityProfile ?? .constant
            )
        }
    }
}
#endif
