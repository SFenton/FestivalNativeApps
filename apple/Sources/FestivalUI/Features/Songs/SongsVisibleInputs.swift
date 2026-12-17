import Foundation
import FestivalCore

// MARK: - Visible Songs inputs

/// Every publication-backed datum that can affect a rendered Songs screen.
struct SongsVisibleInputs: Equatable {
    struct VisibleSong: Equatable {
        let songId: String
        let title: String
        let artist: String
        let album: String?
        let year: Int?
        let durationSeconds: Int?
        let albumArt: String?
        let difficulty: SongDifficulty?
        let doubleBassSupported: Bool?
        let usesKeyboardIcon: Bool
        let maxScores: [String: Int]?
        let populationTiers: SongPopulationTierTable?
    }

    struct VisibleShopOffer: Equatable {
        let leavingTomorrow: Bool
        let isNew: Bool
    }

    struct VisiblePlayerState: Equatable {
        let accountId: String
        let loadState: SelectedPlayerLoadState
        let scoresCurrent: Bool
        let scores: [String: [Instrument: PlayerScore]]
    }

    struct VisibleBandState: Equatable {
        let teamKey: String
        let bandType: String
        let loadState: SelectedPlayerLoadState
        let scoresCurrent: Bool
        let scores: [String: BandSongPerformanceEntry]
    }

    let songs: [VisibleSong]
    let currentSeason: Int?
    let isStale: Bool
    let shopOffers: [String: VisibleShopOffer]?
    let shopError: String?
    let playerState: VisiblePlayerState?
    let bandState: VisibleBandState?

    /// Capture the publication-backed inputs from one coherent pipeline evaluation.
    ///
    /// - Parameters:
    ///   - pipeline: Decisions and settings that determine which fields Songs draws.
    ///   - payload: The exact catalogue publication being rendered.
    /// - Returns: A pure value excluding provenance and metadata that Songs does not draw.
    @MainActor
    static func make(
        pipeline: SongsPipeline, payload: CatalogPayload
    ) -> SongsVisibleInputs {
        let includeMaxScores = pipeline.invalidScoreLeeway != nil
            || pipeline.effectiveSortMode.isMaxScoreMode
        let includePopulationTiers = pipeline.invalidScoreLeeway != nil
        let songs = payload.catalog.songs.map { song in
            VisibleSong(
                songId: song.songId,
                title: song.title,
                artist: song.artist,
                album: song.album,
                year: song.year,
                durationSeconds: song.durationSeconds,
                albumArt: song.albumArt,
                difficulty: song.difficulty,
                doubleBassSupported: song.doubleBassSupported,
                usesKeyboardIcon: pipeline.settings.showInstrumentIcons
                    && song.usesKeyboardIcon,
                maxScores: includeMaxScores ? song.maxScores : nil,
                populationTiers: includePopulationTiers
                    ? song.populationTiers : nil
            )
        }
        let shopOffers: [String: VisibleShopOffer]?
        let shopError: String?
        if pipeline.settings.hideShop {
            shopOffers = nil
            shopError = nil
        } else {
            shopOffers = pipeline.shopOffersForCurrentSongs?.mapValues {
                VisibleShopOffer(
                    leavingTomorrow: $0.leavingTomorrow,
                    isNew: $0.isNew
                )
            }
            shopError = pipeline.session.shopError
        }
        let playerState = pipeline.session.selectedPlayer.map { player in
            let current = pipeline.session.hasCurrentPlayerScores(
                forCatalogue: payload.observedPublicationId
            )
            return VisiblePlayerState(
                accountId: player.accountId,
                loadState: pipeline.session.playerLoadState,
                scoresCurrent: current,
                scores: current ? pipeline.session.selectedPlayerScores : [:]
            )
        }
        let bandState = pipeline.session.selectedBand.map { band in
            let current = pipeline.session.hasCurrentBandScores(
                forCatalogue: payload.observedPublicationId
            )
            return VisibleBandState(
                teamKey: band.teamKey,
                bandType: band.bandType.rawValue,
                loadState: pipeline.session.bandLoadState,
                scoresCurrent: current,
                scores: current ? pipeline.session.selectedBandScores : [:]
            )
        }
        return SongsVisibleInputs(
            songs: songs,
            currentSeason: payload.catalog.currentSeason,
            isStale: payload.isStale,
            shopOffers: shopOffers,
            shopError: shopError,
            playerState: playerState,
            bandState: bandState
        )
    }
}
