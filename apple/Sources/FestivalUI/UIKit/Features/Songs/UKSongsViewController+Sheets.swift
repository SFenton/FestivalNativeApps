#if os(iOS)
import FestivalCore
import UIKit

// MARK: - Sort and Filter sheets

extension UKSongsViewController {
    /// Opens the Sort sheet (compact: medium and large detents with a grabber).
    func presentSort() {
        let pipeline = makePipeline()
        let sheet = UKSongsSortSheetController(
            mode: settings.sortMode, ascending: settings.sortAscending, showShop: !settings.hideShop,
            shopAvailable: pipeline.shopOffersForCurrentSongs != nil,
            playerModes: pipeline.instrumentSortModesOffered, modes: pipeline.catalogueSortModesOffered
        ) { mode, ascending in
            PagePreferenceStore().set(
                PagePreferences.songsSort,
                SongsSortPreference(mode: mode, ascending: ascending)
            )
        }
        ukPresentSongsSheet(sheet, title: "Sort Songs", closeIdentifier: "fst.songs.sort.done", size: .compact)
    }

    /// Opens the Filter sheet (large detent).
    func presentFilter() {
        let pipeline = makePipeline()
        guard let general = pipeline.appliedGeneralFilter, let player = pipeline.appliedPlayerScoreFilter else { return }
        let inputs = UKSongsFilterSheetController.Inputs(
            appliedGeneral: general, showShop: !settings.hideShop, shopAvailable: pipeline.shopOffersForCurrentSongs != nil,
            availableDecades: SongGeneralFilter.decades(in: pipeline.catalogueSongs),
            availableDurations: SongGeneralFilter.durationBuckets(in: pipeline.catalogueSongs),
            appliedPlayerFilter: player, appliedInstrument: instrument, visibleInstruments: visibleInstruments,
            selectedPlayer: session.selectedPlayer != nil, scoreAvailable: pipeline.scoreFilterAvailable,
            invalidScoreFilteringEnabled: pipeline.invalidScoreLeeway != nil,
            availableSeasons: SongSeasonBucket.keys(in: pipeline.playerScoreIndex(songs: pipeline.catalogueSongs))
        )
        let sheet = UKSongsFilterSheetController(inputs) { [weak self] general, player, instrument in
            let playerData = try player.encoded()
            let generalData = try general.encoded()
            let preferences = PagePreferenceStore()
            preferences.set(PagePreferences.songsGeneralFilter, generalData)
            preferences.set(PagePreferences.songsPlayerScoreFilter, playerData)
            self?.instrument = instrument
            self?.settings = SongsSettings.load()
            self?.normalizePlayerSort()
            self?.recompute()
        }
        ukPresentSongsSheet(sheet, title: "Filter Songs", closeIdentifier: "fst.songs.filter.done", size: .large)
    }

    /// Player sorts need one instrument: without one the web resets to Title A–Z.
    func normalizePlayerSort() {
        guard instrument == nil, settings.sortMode.needsChart else { return }
        PagePreferenceStore().reset(PagePreferences.songsSort)
        settings = SongsSettings.load()
    }
}
#endif
