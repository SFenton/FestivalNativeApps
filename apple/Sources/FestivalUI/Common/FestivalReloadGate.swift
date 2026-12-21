import FestivalCore

// MARK: - FestivalReloadReveal

/// What a retained-frame ``FestivalReloadGate`` tells its content (issue #316).
struct FestivalReloadReveal: Equatable {
    /// Whether the result (rows, empty or error state) may show now; false from a new
    /// key or refetch until the spinner has faded out.
    let showsResult: Bool
    /// Bumps for every reveal; identity for a result that must be rebuilt.
    let generation: Int
}
