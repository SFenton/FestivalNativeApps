// MARK: - Region environment

/// Which dual-source region a view renders in.
enum DualSourceRegion: Sendable, Equatable {
    /// The top region: the page's own content.
    case primary
    /// The bottom region: the related second source.
    case secondary
}
