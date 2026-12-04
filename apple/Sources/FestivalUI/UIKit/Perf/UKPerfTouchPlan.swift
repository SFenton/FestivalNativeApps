#if FST_PERF_TOUCH_DRIVER
import Foundation

/// The scroll workloads understood by the physical-device perf harness.
enum UKPerfTouchWorkload: String, Codable, Sendable {
    case flicks
    case sustainedDrags = "sustained-drags"
    case deepFlicks = "deep-flicks"
    case deepDrags = "deep-drags"

    var isDeep: Bool { self == .deepFlicks || self == .deepDrags }
    var reservesModeledForwardCoast: Bool { self == .deepFlicks }
}

/// Finger travel direction in the native page's vertical coordinate space.
enum UKPerfTouchDirection: String, Codable, Sendable {
    case forward
    case reverse
}

/// Pure policy for waiting on content extension before a deep forward gesture.
struct UKPerfTouchRangeWaitPolicy {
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
    private static let stabilityTolerance = 0.001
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
    /// - Returns: `true` after the in-range resting state survives one additional frame.
    mutating func observe(
        offset: Double,
        minimumOffset: Double,
        maximumOffset: Double,
        isTracking: Bool,
        isDragging: Bool,
        isDecelerating: Bool
    ) -> Bool {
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

    /// Returns whether UIKit is no longer touching or moving a finite, in-range offset.
    ///
    /// - Parameters:
    ///   - offset: Current vertical content offset.
    ///   - minimumOffset: The lower adjusted-content bound.
    ///   - maximumOffset: The upper adjusted-content bound.
    ///   - isTracking: Whether a touch is tracking.
    ///   - isDragging: Whether the user is dragging.
    ///   - isDecelerating: Whether UIKit is decelerating or bouncing.
    /// - Returns: `true` only when all motion flags are clear and the offset is in bounds.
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
            && (minimumOffset...maximumOffset).contains(offset)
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
            return offset >= maximumOffset - Self.stabilityTolerance
        case .reverse:
            return offset <= minimumOffset + Self.stabilityTolerance
        }
    }
}

/// Pure two-second timeout policy for settling the scroll view before driver work.
struct UKPerfTouchScrollSettlePolicy {
    static let timeout: TimeInterval = 2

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
    /// - Returns: Rounded wait duration and whether the two-second deadline was exceeded.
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

// MARK: - Synthetic touch frame schedule

/// One action selected by a synthetic contact's UI update callback.
enum UKPerfTouchFrameAction: Equatable, Sendable {
    case preArm(updateIndex: Int)
    case began
    case moved(elapsed: TimeInterval)
    case ended
}

/// Deterministic pre-arm and touch-phase decisions for each UI update.
struct UKPerfTouchFrameSchedule: Sendable {
    /// UI update callbacks that vote for 120 Hz before the synthetic touch begins.
    static let preArmUpdateCount = 3

    private let pressDuration: TimeInterval
    private let movingDuration: TimeInterval
    private let holdDuration: TimeInterval
    private var observedUpdateCount = 0
    private var beganAt: TimeInterval?
    private var finalMoveAt: TimeInterval?

    /// Creates one contact schedule with the plan's validated durations.
    ///
    /// - Parameters:
    ///   - pressDuration: Stationary contact duration before movement begins.
    ///   - movingDuration: Frame-sampled travel duration.
    ///   - holdDuration: Stationary duration after the final move.
    init(
        pressDuration: TimeInterval,
        movingDuration: TimeInterval,
        holdDuration: TimeInterval
    ) {
        precondition(pressDuration.isFinite && pressDuration >= 0)
        precondition(movingDuration.isFinite && movingDuration > 0)
        precondition(holdDuration.isFinite && holdDuration >= 0)
        self.pressDuration = pressDuration
        self.movingDuration = movingDuration
        self.holdDuration = holdDuration
    }

    /// Resolves the action to dispatch synchronously from the current UI update.
    ///
    /// - Parameter timestamp: Monotonic callback time in seconds.
    /// - Returns: One pre-arm, began, moved, or ended action.
    mutating func action(at timestamp: TimeInterval) -> UKPerfTouchFrameAction {
        precondition(timestamp.isFinite)
        observedUpdateCount += 1
        guard let beganAt else {
            guard observedUpdateCount > Self.preArmUpdateCount else {
                return .preArm(updateIndex: observedUpdateCount)
            }
            self.beganAt = timestamp
            return .began
        }
        let elapsed = max(0, timestamp - beganAt - pressDuration)
        guard timestamp >= beganAt + pressDuration else {
            return .moved(elapsed: 0)
        }
        guard elapsed >= movingDuration else {
            return .moved(elapsed: elapsed)
        }
        guard let finalMoveAt else {
            self.finalMoveAt = timestamp
            return .moved(elapsed: movingDuration)
        }
        guard timestamp - finalMoveAt >= holdDuration else {
            return .moved(elapsed: movingDuration)
        }
        return .ended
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
    let gestures: [UKPerfTouchGesture]

    /// Decodes the harness's JSON plan from a base64 argument or app-container file.
    ///
    /// - Parameter data: UTF-8 JSON plan bytes.
    /// - Returns: A validated plan with deterministic profile defaults.
    /// - Throws: `DecodingError` or a wrapped `CocoaError` for malformed input.
    static func decode(_ data: Data) throws -> Self {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let raw = try decoder.decode(RawPlan.self, from: data)
        guard (1...20).contains(raw.gestures.count) else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: [CodingKeys.gestures], debugDescription: "Expected 1-20 gestures.")
            )
        }
        let gestures = try raw.gestures.map { try $0.validated() }
        return Self(workload: raw.workload, gestures: gestures)
    }

    private enum CodingKeys: String, CodingKey {
        case gestures
    }

    private struct RawPlan: Decodable {
        let workload: UKPerfTouchWorkload
        let gestures: [RawGesture]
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
