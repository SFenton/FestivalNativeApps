// MARK: - Sync refresh domains

/// The independent observable domains a rendered surface can subscribe to.
public enum SyncRefreshDomain: String, CaseIterable, Hashable, Sendable {
    case songs, shop, selectedPlayerScores, selectedBandScores, publication, offlineData
}

/// A revision vector whose order is exactly the order requested by its consumer.
public struct SyncRefreshToken: Equatable, Hashable, Sendable {
    public let values: [Int]

    /// - Parameter values: The requested domain revisions in caller order.
    public init(values: [Int]) { self.values = values }
}
