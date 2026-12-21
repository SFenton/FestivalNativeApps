#if os(macOS)
import FentonAppleCore

// MARK: - Model binding

/// Shared Fenton observation scheduling; all native view updates happen outside tracking.
@MainActor
final class AKObservation {
    private let binding: FentonObservation

    /// - Parameters:
    ///   - track: Reads only observable inputs.
    ///   - apply: Updates the native view.
    init(track: @escaping @MainActor () -> Void, apply: @escaping @MainActor () -> Void) {
        binding = FentonObservation(track: track, apply: apply)
    }

    /// Cancels this observation before a controller disappears.
    func cancel() { binding.cancel() }
}
#endif
