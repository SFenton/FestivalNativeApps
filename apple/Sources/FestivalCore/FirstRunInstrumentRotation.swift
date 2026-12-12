import Foundation

// MARK: - Instrument rotation

/// A five-second instrument rotation for first-run demos, with pausable timing and
/// permanent user-stop semantics for the duration of a slide visit.
public struct FirstRunInstrumentRotation: Equatable, Sendable {
    /// Visible instruments in canonical ``Instrument/allCases`` order.
    public private(set) var visibleInstruments: [Instrument]
    /// Instrument currently drawn by the demo.
    public private(set) var selectedInstrument: Instrument?
    /// Remaining start-to-start deadline, retained while playback is paused.
    public private(set) var deadline = FirstRunDemoPausableDeadline(
        interval: FirstRunDemoTiming.swapInterval
    )
    /// Whether the current slide visit was permanently stopped by user interaction.
    public private(set) var userInteracted = false

    /// Creates a rotation from the instruments currently visible in Settings.
    ///
    /// - Parameter visibleInstruments: Instruments the demo may display.
    public init(visibleInstruments: [Instrument]) {
        self.visibleInstruments = Self.canonical(visibleInstruments)
        selectedInstrument = self.visibleInstruments.first
    }

    /// Creates a rotation with a concise visible-instrument label.
    ///
    /// - Parameter visible: Instruments the demo may display.
    public init(visible: [Instrument]) {
        self.init(visibleInstruments: visible)
    }

    /// The currently visible instrument, suitable for selector binding.
    public var currentInstrument: Instrument? { selectedInstrument }

    /// The selected instrument under the state-machine's original selection name.
    public var selection: Instrument? { selectedInstrument }

    /// Re-clamps the selection against a changed visible-instrument list.
    ///
    /// Existing selections remain stable by identity. A removed selection moves to the
    /// same ordinal position in canonical order, clamped to the new list bounds.
    ///
    /// - Parameter instruments: The latest Settings-visible instruments.
    /// - Returns: Whether the visible list changed.
    @discardableResult
    public mutating func setVisibleInstruments(_ instruments: [Instrument]) -> Bool {
        let next = Self.canonical(instruments)
        guard next != visibleInstruments else { return false }
        let oldIndex = visibleInstruments.firstIndex(of: selectedInstrument ?? .lead) ?? 0
        let retained = selectedInstrument.flatMap {
            next.contains($0) ? $0 : nil
        }
        visibleInstruments = next
        selectedInstrument = retained ?? (
            next.isEmpty ? nil : next[min(oldIndex, next.count - 1)]
        )
        deadline.rearm()
        return true
    }

    /// Re-clamps the rotation after a live Settings change.
    ///
    /// - Parameter visibleInstruments: The latest Settings-visible instruments.
    /// - Returns: Whether the visible list changed.
    @discardableResult
    public mutating func update(visibleInstruments: [Instrument]) -> Bool {
        setVisibleInstruments(visibleInstruments)
    }

    /// Whether automatic rotation is allowed under the slide's current environment.
    ///
    /// - Parameters:
    ///   - isActive: Whether this is the active slide.
    ///   - isPaused: Whether the shell has transiently paused demo playback.
    ///   - reduceMotion: Whether system or app Reduce Motion is active.
    ///   - voiceOver: Whether VoiceOver is running.
    ///   - switchControl: Whether Switch Control is running.
    ///   - stillBackground: Whether the still-background test override is active.
    ///   - opaqueCard: Whether accessibility presentation makes the card opaque.
    ///   - sceneActive: Whether the owning scene is foreground active.
    /// - Returns: True when another automatic advance may be scheduled.
    public func canRotate(
        isActive: Bool,
        isPaused: Bool = false,
        reduceMotion: Bool = false,
        voiceOver: Bool = false,
        switchControl: Bool = false,
        stillBackground: Bool = false,
        opaqueCard: Bool = false,
        sceneActive: Bool = true
    ) -> Bool {
        isActive
            && !isPaused
            && !reduceMotion
            && !voiceOver
            && !switchControl
            && !stillBackground
            && !opaqueCard
            && sceneActive
            && !userInteracted
            && visibleInstruments.count > 1
    }

    /// Retains the unelapsed portion of the current interval while playback pauses.
    ///
    /// - Parameter elapsed: Time spent running since the current start or resume.
    public mutating func pause(after elapsed: Duration) {
        deadline.pause(after: elapsed)
    }

    /// Advances once to the next visible instrument in canonical order.
    ///
    /// - Returns: Whether the selected instrument changed.
    @discardableResult
    public mutating func advance() -> Bool {
        guard !userInteracted, visibleInstruments.count > 1 else { return false }
        let current = visibleInstruments.firstIndex(of: selectedInstrument ?? visibleInstruments[0]) ?? 0
        selectedInstrument = visibleInstruments[(current + 1) % visibleInstruments.count]
        deadline.rearm()
        return true
    }

    /// Permanently stops automatic rotation for the rest of this slide visit.
    public mutating func markUserInteracted() {
        userInteracted = true
    }

    /// Returns the state machine to its first visible instrument for a slide re-entry.
    public mutating func reset() {
        selectedInstrument = visibleInstruments.first
        userInteracted = false
        deadline.rearm()
    }

    private static func canonical(_ instruments: [Instrument]) -> [Instrument] {
        let visible = Set(instruments)
        return Instrument.allCases.filter(visible.contains)
    }
}
