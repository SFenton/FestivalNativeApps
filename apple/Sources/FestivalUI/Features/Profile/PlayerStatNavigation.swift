import SwiftUI
import FestivalAppSupport
import FestivalCore

// MARK: - Navigator environment

/// Root-owned navigation a player-page stat tile needs: push a route on the current
/// tab, or show the Songs tab with a filter preset (web `navigate('/songs')` after
/// `saveSongSettings`).
///
/// `FestivalRootView` installs it; without it (hosted previews and tests) stat tiles
/// that need it render as plain, non-interactive tiles rather than dead buttons.
///
/// Always equal, like `OpenProfileAction`: the root re-creates the closures on every
/// body pass, and the handlers only mutate root-owned state.
struct PlayerStatNavigator: Equatable {
    let push: @MainActor (AppRoute) -> Void
    let showSongs: @MainActor (SongsFilterPreset) -> Void

    static func == (lhs: Self, rhs: Self) -> Bool { true }

    /// Push Song Detail for a song id. `AppRoute.songDetail` carries a full `Song`, so
    /// resolve it from the (cached) catalogue first; a catalogue failure leaves the page
    /// where it is rather than opening an empty detail.
    ///
    /// - Parameters:
    ///   - songId: The song to open.
    ///   - session: Session whose catalogue resolves the id.
    @MainActor
    func pushSongDetail(_ songId: String, session: FestivalSession) {
        Task { @MainActor in
            guard let payload = try? await session.catalog(),
                  let song = payload.catalog.songs.first(where: { $0.songId == songId })
            else { return }
            push(.songDetail(song))
        }
    }
}

extension PlayerStatNavigator {
    /// Carry out a tapped stat tile's link: push its route, show Songs with its preset, or
    /// open Song Detail (shared by the Player profile, Band Detail and the UIKit port).
    ///
    /// - Parameters:
    ///   - link: The tapped tile's link.
    ///   - session: Session whose catalogue resolves a song id.
    @MainActor
    func follow(_ link: PlayerStatLink, session: FestivalSession) {
        switch link {
        case let .songs(preset):
            showSongs(preset)
        case let .fullRankings(instrument, rankBy):
            push(.fullRankings(instrument: instrument, rankBy: rankBy))
        case let .songDetail(songId, _), let .bandSongDetail(songId):
            pushSongDetail(songId, session: session)
        case let .bandRankings(bandType, rankBy, page):
            push(.bandRankings(bandType: bandType.rawValue, rankBy: rankBy.rawValue, page: page))
        }
    }
}

extension EnvironmentValues {
    /// Stat-tile navigation installed by the root shell; nil outside it.
    @Entry var playerStatNavigator: PlayerStatNavigator?
}

// MARK: - Songs preset store

/// Reads and writes the Songs tab's saved state (its `@AppStorage` keys) so a preset
/// shows up as that tab's normal saved filters. The instrument filter is root `@State`,
/// so the root applies ``SongsSavedState/instrument`` itself.
enum SongsPresetStore {
    static var sortModeKey: String { PagePreferences.songsSortModeKey }
    static var sortAscendingKey: String { PagePreferences.songsSortAscendingKey }

    /// Read the saved Songs state; a corrupt saved player or General filter reads as empty.
    ///
    /// - Parameters:
    ///   - defaults: Store the Songs tab's `@AppStorage` uses.
    ///   - instrument: Current root instrument filter.
    /// - Returns: The saved state.
    static func load(from defaults: UserDefaults, instrument: Instrument?) -> SongsSavedState {
        let preferences = PagePreferenceStore(defaults: defaults)
        let sort = preferences.value(PagePreferences.songsSort)
        let generalData = preferences.value(PagePreferences.songsGeneralFilter)
        let filterData = preferences.value(PagePreferences.songsPlayerScoreFilter)
        return SongsSavedState(
            instrument: instrument,
            sortMode: sort.mode,
            sortAscending: sort.ascending,
            generalFilter: (try? SongGeneralFilter.decodeSaved(
                generalData
            )) ?? SongGeneralFilter(),
            playerFilter: (try? SongPlayerScoreFilter.decodeSaved(filterData)) ?? SongPlayerScoreFilter()
        )
    }

    /// Write a saved Songs state.
    ///
    /// - Parameters:
    ///   - state: State to save.
    ///   - defaults: Store the Songs tab's `@AppStorage` uses.
    static func save(_ state: SongsSavedState, to defaults: UserDefaults) {
        let preferences = PagePreferenceStore(defaults: defaults)
        preferences.set(
            PagePreferences.songsSort,
            SongsSortPreference(mode: state.sortMode, ascending: state.sortAscending)
        )
        preferences.set(
            PagePreferences.songsGeneralFilter, (try? state.generalFilter.encoded()) ?? Data()
        )
        preferences.set(
            PagePreferences.songsPlayerScoreFilter, (try? state.playerFilter.encoded()) ?? Data()
        )
        preferences.set(PagePreferences.songsInstrument, state.instrument)
    }

    /// Reset the saved Songs state after a deselect or a player/band switch (web
    /// `resetSongSettingsForDeselect`, ``SongsSavedState/resetForProfileChange()``).
    /// The instrument filter is root `@State`: roots clear it on
    /// `FestivalSession.songSettingsResetRevision`.
    ///
    /// - Parameter defaults: Store the Songs tab's `@AppStorage` uses.
    static func resetForProfileChange(in defaults: UserDefaults) {
        PagePreferenceStore(defaults: defaults).resetForProfileChange()
    }

    /// Apply a preset to the saved Songs state.
    ///
    /// - Parameters:
    ///   - preset: The tile's preset.
    ///   - visibleInstruments: Settings-visible charts.
    ///   - instrument: Current root instrument filter.
    ///   - defaults: Store the Songs tab's `@AppStorage` uses.
    /// - Returns: The saved state, whose `instrument` the root applies.
    @discardableResult
    static func apply(
        _ preset: SongsFilterPreset, visibleInstruments: Set<Instrument>,
        instrument: Instrument?, defaults: UserDefaults = .standard
    ) -> SongsSavedState {
        let next = preset.applied(
            to: load(from: defaults, instrument: instrument), visibleInstruments: visibleInstruments
        )
        save(next, to: defaults)
        return next
    }
}
