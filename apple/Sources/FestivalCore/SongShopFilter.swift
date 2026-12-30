import Foundation

/// The General section's Item Shop availability choice (web `shopAvailability`), kept
/// independent of a selected player's scores.
///
/// Both categories default on. Turning one off hides that category; turning both off
/// hides every song, even before Shop data loads (web `useFilteredSongs`).
public struct SongShopFilter: Sendable, Equatable, Hashable {
    /// Include songs in the validated public Item Shop.
    public let available: Bool
    /// Include songs not in the validated public Item Shop.
    public let unavailable: Bool

    /// Keep the two source toggles independent; the default includes every song.
    ///
    /// - Parameters:
    ///   - available: Include songs available in the Item Shop.
    ///   - unavailable: Include songs not available in the Item Shop.
    public init(available: Bool = true, unavailable: Bool = true) {
        self.available = available
        self.unavailable = unavailable
    }

    /// Only songs available in the Item Shop: the migration target of the older
    /// In Shop / Leaving Tomorrow choices (web `loadSongSettings`).
    public static let availableOnly = SongShopFilter(available: true, unavailable: false)

    /// Whether this choice hides any song.
    public var isActive: Bool { !(available && unavailable) }

    /// Whether classifying songs needs a validated Shop feed (exactly one category on).
    public var needsShopFeed: Bool { available != unavailable }

    /// Filter after catalogue search/chart selection without changing row order.
    ///
    /// - Parameters:
    ///   - songs: Validated catalogue rows in their current relative order.
    ///   - offersById: Only validated public Shop offers; nil means unavailable, not empty.
    /// - Returns: Matching rows, including an honest empty set for a validated empty Shop.
    /// - Throws: `FestivalAPIError.invalidShop` when one category needs a missing feed.
    public func filtered(
        _ songs: [Song], offersById: [String: ShopSong]?
    ) throws -> [Song] {
        guard isActive else { return songs }
        guard available || unavailable else { return [] }
        guard let offersById else { throw FestivalAPIError.invalidShop }
        return songs.filter { (offersById[$0.songId] != nil) == available }
    }
}

/// One observed publication must own catalogue rows and their related data.
public enum SongRelatedPublicationPolicy {
    /// One read's provenance and its committed catalogue boundary; live and local data never mix.
    public static func matchesRetained(
        catalogue: Int?, related: Int?, current: Int?, committedCatalogue: Int?, sourceIsLocal: Bool
    ) -> Bool {
        guard let catalogue else { return false }
        if let current {
            return matches(catalogue: catalogue, related: related, current: current)
        }
        return sourceIsLocal && committedCatalogue == catalogue
            && matchesLocalCommitted(catalogue: catalogue, related: related)
    }

    /// A selected local snapshot may be adopted on cold launch only when all known publications agree.
    ///
    /// - Parameter savedCatalogue: The publication of the saved songs a cold launch shows before any live publication is
    ///   known. Saved scores of that same publication belong with them, also while a newer publication is being prepared.
    public static func acceptsSelected(
        publication: Int?, observed: Int?, current: Int?, pending: Int?, sourceIsLocal: Bool, savedCatalogue: Int? = nil
    ) -> Bool {
        guard let observed else { return false }
        if sourceIsLocal, current == nil, let savedCatalogue {
            return publication == observed && observed == savedCatalogue
        }
        guard pending == nil else { return false }
        if sourceIsLocal {
            return publication == observed && (current == nil || observed == current)
        }
        return observed == current
    }

    /// Reject data from a different observation, including a retained older catalogue.
    ///
    /// - Parameters:
    ///   - catalogueObservation: Generation observed when Songs bytes were validated.
    ///   - relatedObservation: Generation observed when related data was validated.
    ///   - currentObservation: Latest generation observed by the native session.
    /// - Returns: True only when all three observations are available and equal.
    public static func matches(
        catalogue catalogueObservation: Int,
        related relatedObservation: Int?,
        current currentObservation: Int?
    ) -> Bool {
        guard let relatedObservation, let currentObservation else { return false }
        return catalogueObservation == currentObservation
            && relatedObservation == currentObservation
    }

    /// Cold-offline matching for committed SQLite scores; a missing catalogue ID never matches.
    public static func matchesLocalCommitted(catalogue: Int?, related: Int?) -> Bool {
        guard let catalogue, let related else { return false }
        return catalogue == related
    }
}

/// Shop filtering, sorting and badges share the catalogue's observed generation.
public enum SongShopPublicationPolicy {
    /// Keep validated empty offers eligible without crossing publications.
    ///
    /// - Parameters:
    ///   - catalogueObservation: Generation observed when Songs bytes were validated.
    ///   - shopObservation: Generation observed when Shop offers were validated.
    ///   - currentObservation: Latest generation observed by the native session.
    /// - Returns: True for matching observations, including a validated empty Shop feed.
    public static func matches(
        catalogue catalogueObservation: Int,
        shop shopObservation: Int?,
        current currentObservation: Int?
    ) -> Bool {
        SongRelatedPublicationPolicy.matches(
            catalogue: catalogueObservation, related: shopObservation,
            current: currentObservation
        )
    }

    /// Publication provenance check supporting cold-offline committed Shop + Songs snapshots.
    ///
    /// - Parameters:
    ///   - catalogue: Generation observed with the catalogue rows.
    ///   - shop: Generation observed with the Shop offers.
    ///   - current: Latest live generation observed by the session, or nil on cold offline boot.
    ///   - committedCatalogue: Cold-offline committed catalogue publication ID.
    ///   - sourceIsLocal: Whether both Shop and Songs are local committed disk snapshots.
    /// - Returns: True only when provenance matches without mixing live and stale generations.
    public static func matchesRetained(
        catalogue: Int?, shop: Int?, current: Int?,
        committedCatalogue: Int?, sourceIsLocal: Bool
    ) -> Bool {
        SongRelatedPublicationPolicy.matchesRetained(
            catalogue: catalogue, related: shop, current: current,
            committedCatalogue: committedCatalogue, sourceIsLocal: sourceIsLocal
        )
    }
}
