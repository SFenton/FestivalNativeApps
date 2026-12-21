import Foundation
import FestivalCore

enum OfflineDisclosure {
    enum Content: Sendable {
        case songs
        case scores
        case paths
        case shop
    }

    /// Name the source of an offline page without promoting observed IDs to proof.
    ///
    /// - Parameters:
    ///   - content: Catalogue or solo chart being shown from process memory.
    ///   - publicationId: Response-proven generation, nil for headerless bytes.
    /// - Returns: A distinct, accessible freshness and provenance statement.
    static func label(_ content: Content, publicationId: Int?) -> String {
        switch (content, publicationId) {
        case (.songs, nil):
            "Offline - last seen songs (publication unverified)"
        case (.scores, nil):
            "Offline - last seen scores (publication unverified)"
        case (.paths, nil):
            "Offline - last seen paths (publication unverified)"
        case (.shop, nil):
            "Offline - last seen shop (publication unverified)"
        case (.songs, .some):
            "Offline - showing cached songs"
        case (.scores, .some):
            "Offline - showing cached scores"
        case (.paths, .some):
            "Offline - showing cached paths"
        case (.shop, .some):
            "Offline - showing cached shop"
        }
    }
}
