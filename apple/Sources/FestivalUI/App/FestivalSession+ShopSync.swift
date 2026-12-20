import Foundation
import FestivalCore

extension FestivalSession {
    /// Restore a cold durable Shop snapshot without observing a live publication.
    func loadShopFromDisk() async {
        guard currentShop == nil,
              let payload = try? await shopStore.loadFromDisk() else {
            return
        }
        if applyShop(payload) {
            bumpSyncRevisions([.shop])
        }
        await retainCachedArtworkReferences()
    }

    /// Start always-on Item Shop synchronization alongside Songs sync.
    func startShopSync() {
        shopSyncEngine.start()
    }

    /// Accept one validated live or synced Shop snapshot without regressing publications.
    ///
    /// - Parameter payload: Validated Shop payload from `/api/sync?domains=shop` or `/api/shop`.
    func acceptSyncedShop(_ payload: ShopPayload) async {
        if let current = publicationId,
           payload.observedPublicationId > 0,
           payload.observedPublicationId < current {
            return
        }
        if payload.observedPublicationId > 0,
           !payload.isStale {
            try? await observe(publicationId: payload.observedPublicationId)
        }
        let changed = applyShop(payload)
        if changed {
            bumpSyncRevisions([.shop])
        }
        await retainCachedArtworkReferences()
    }

    /// Publication-safe Item Shop offers for the given catalogue observation, supporting
    /// both live matching publications and cold-offline committed snapshots.
    ///
    /// - Parameter catalogueObservation: Publication observed with the catalogue rows.
    /// - Returns: Validated Shop offers keyed by song ID, or nil when unavailable or mismatched.
    func shopOffers(forCatalogue catalogueObservation: Int) -> [String: ShopSong]? {
        guard let currentShop else { return nil }
        let isLocal = currentShop.isStale && committedCatalog?.isStale == true
        guard SongShopPublicationPolicy.matchesRetained(
            catalogue: catalogueObservation,
            shop: currentShop.observedPublicationId,
            current: publicationId,
            committedCatalogue: committedCatalog?.observedPublicationId,
            sourceIsLocal: isLocal
        ) else { return nil }
        return shopOffersById
    }
}
