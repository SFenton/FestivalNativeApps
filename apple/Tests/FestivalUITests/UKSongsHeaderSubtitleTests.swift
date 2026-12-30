#if os(iOS)
@testable import FestivalCore
import Foundation
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("UIKit Songs header subtitle", .serialized)
struct UKSongsHeaderSubtitleTests {
    private static func makePayload() throws -> CatalogPayload {
        let response = try JSONDecoder().decode(SongsResponse.self, from: Data("""
        {
          "count": 3,
          "currentSeason": 9,
          "songs": [
            {"songId": "s1", "title": "Alpha", "artist": "Artist A", "year": 2020},
            {"songId": "s2", "title": "Beta", "artist": "Artist B", "year": 2021},
            {"songId": "s3", "title": "Gamma", "artist": "Artist C", "year": 2022}
          ]
        }
        """.utf8))
        return CatalogPayload(catalog: response, publicationId: 7, observedPublicationId: 7, isStale: false)
    }

    /// Creates a visible Songs controller whose session never reaches the network.
    private static func makeVisibleSongs() -> (UKSongsViewController, UINavigationController) {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let songs = UKSongsViewController(context: UKContext(session: session))
        let nav = UINavigationController(rootViewController: songs)
        songs.loadViewIfNeeded()
        songs.isVisible = true
        songs.recompute()
        return (songs, nav)
    }

    /// Polls the main actor until `condition` holds or `timeout` elapses.
    private static func waitUntil(
        timeout: Duration = .seconds(3),
        _ condition: @MainActor () -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    /// Asserts both iOS 26 navigation subtitle slots are detached (zero reserved height).
    private static func expectSlotsDetached(_ songs: UKSongsViewController) {
        if #available(iOS 26.0, *) {
            #expect(songs.navigationItem.subtitleView == nil)
            #expect(songs.navigationItem.largeSubtitleView == nil)
        }
    }

    @Test("Initial catalogue load shows a measurable Loading Songs… spinner")
    func initialLoadingShowsSpinner() async throws {
        let (songs, nav) = Self.makeVisibleSongs()
        #expect(songs.headerSubtitle == nil)
        // The first load's grace period shows neither spinner; saved songs usually arrive within it.
        #expect(songs.headerSubtitleController.phase == .hidden)
        #expect(await Self.waitUntil { songs.headerSubtitleController.phase == .spinner })
        #expect(!songs.gate.isInSpinnerGrace)
        #expect(songs.headerSubtitleController.accessibilityLabel == "Loading Songs…")
        if #available(iOS 26.0, *) {
            let regular = try #require(songs.navigationItem.subtitleView)
            let large = try #require(songs.navigationItem.largeSubtitleView)
            #expect(regular.intrinsicContentSize.width > 0)
            #expect(regular.intrinsicContentSize.height > 0)
            #expect(large.intrinsicContentSize.width > 0)
            #expect(regular.sizeThatFits(.zero).width > 0)
            #expect(regular.accessibilityLabel == "Loading Songs…")
            #expect(regular.accessibilityIdentifier == "fst.songs.header-subtitle")
            #expect(regular.accessibilityTraits.contains(.updatesFrequently))
        }

        songs.state = .loaded(try Self.makePayload())
        songs.recompute()
        #expect(await Self.waitUntil { songs.headerSubtitleController.phase == .subtitle })
        #expect(songs.headerSubtitleController.accessibilityLabel == "3 Songs")
        if #available(iOS 26.0, *), let regular = songs.navigationItem.subtitleView {
            #expect(regular.accessibilityLabel == "3 Songs")
            #expect(regular.intrinsicContentSize.width > 0)
            #expect(!regular.accessibilityTraits.contains(.updatesFrequently))
        }
        _ = nav
    }

    @Test("Songs ready within the grace period show their count with no Loading Songs… first")
    func quickFirstLoadSkipsTheSpinner() throws {
        let (songs, nav) = Self.makeVisibleSongs()
        songs.state = .loaded(try Self.makePayload())
        songs.recompute()
        #expect(songs.gate.showsContent)
        #expect(songs.headerSubtitleController.phase == .subtitle)
        #expect(songs.headerSubtitleController.accessibilityLabel == "3 Songs")
        _ = nav
    }

    @Test("Songs stay hidden until the selected player's scores are known")
    func songsWaitForTheSelectedPlayersScores() async throws {
        let player = try SelectedPlayerIdentity(
            searchResult: PlayerSearchResult(accountId: "0123456789abcdef0123456789abcdef", displayName: "Fixture Player")
        )
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource }, debugSelectedPlayer: player)
        let songs = UKSongsViewController(context: UKContext(session: session))
        let nav = UINavigationController(rootViewController: songs)
        songs.loadViewIfNeeded()
        songs.isVisible = true
        songs.state = .loaded(try Self.makePayload())
        songs.recompute()
        #expect(session.isAwaitingSelectedScores)
        #expect(!songs.gate.showsContent)
        #expect(songs.gate.contentView.accessibilityElementsHidden, "VoiceOver must not reach rows without their scores")
        #expect(songs.headerSubtitle == nil)
        #expect(await Self.waitUntil { songs.headerSubtitleController.phase == .spinner })
        #expect(songs.headerSubtitleController.accessibilityLabel == "Loading Songs…")

        // An answer without scores also ends the wait: the rows appear with the failure's notice.
        session.dispatchPublication(.selectedScoresUnanswered(issue: .unavailable(retryAfter: nil), message: "Unavailable"))
        songs.recompute()
        #expect(await Self.waitUntil { songs.gate.showsContent })
        #expect(songs.headerSubtitle == "3 Songs")
        #expect(!songs.gate.contentView.accessibilityElementsHidden)

        // Rows already shown stay through a later read.
        session.dispatchPublication(.beginPlayerRefresh(hasCoherentRetained: false))
        songs.recompute()
        #expect(session.isAwaitingSelectedScores)
        #expect(songs.gate.showsContent)
        _ = nav
    }

    @Test("Header subtitle reflects unfiltered, filtered and empty states")
    func subtitleTracksCatalogueAndFilters() async throws {
        let (songs, nav) = Self.makeVisibleSongs()
        songs.state = .loaded(try Self.makePayload())
        songs.recompute()
        #expect(songs.headerSubtitle == "3 Songs")
        #expect(await Self.waitUntil { songs.headerSubtitleController.phase == .subtitle })
        #expect(songs.headerSubtitleController.accessibilityLabel == "3 Songs")

        songs.settledSearch = "Alpha"
        songs.recompute()
        #expect(songs.headerSubtitle == "1 Filtered Song · 3 Total Songs")
        #expect(["1 Filtered Song · 3 Total Songs", "3 Songs", "Updating Songs…", "Filtering Songs…"]
            .contains(songs.headerSubtitleController.accessibilityLabel ?? ""))

        songs.settledSearch = "NoSuchSong"
        songs.recompute()
        #expect(songs.headerSubtitle == "0 Filtered Songs · 3 Total Songs")

        // Clearing search returns to the total-songs form.
        songs.settledSearch = ""
        songs.recompute()
        #expect(songs.headerSubtitle == "3 Songs")
        _ = nav
    }

    @Test("Publication rollover during the first load cannot lock the subtitle out")
    func publicationRolloverWhileLoadingSettles() async throws {
        let (songs, nav) = Self.makeVisibleSongs()
        #expect(await Self.waitUntil { songs.headerSubtitleController.phase == .spinner })

        // deferOrRefreshPublication's header half while a cached snapshot is still loading.
        songs.refreshing = true
        songs.headerTransitionRevision = songs.headerSubtitleController.begin(.updating, publication: true)
        songs.headerTransitionPending = true
        songs.recompute()
        #expect(songs.headerSubtitleController.phase == .spinner)
        #expect(songs.headerSubtitleController.accessibilityLabel == "Updating Songs…")

        songs.state = .loaded(try Self.makePayload())
        songs.recompute()
        #expect(songs.headerSubtitleController.phase == .spinner)
        songs.refreshing = false
        songs.recompute()
        #expect(await Self.waitUntil { songs.headerSubtitleController.phase == .subtitle })
        #expect(songs.headerSubtitleController.accessibilityLabel == "3 Songs")
        #expect(!songs.headerTransitionPending)
        _ = nav
    }

    @Test("A catalogue that loads while hidden shows its count on appearance")
    func loadWhileInvisibleThenAppear() async throws {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let songs = UKSongsViewController(context: UKContext(session: session))
        let nav = UINavigationController(rootViewController: songs)
        songs.loadViewIfNeeded()
        #expect(!songs.isVisible)
        songs.state = .loaded(try Self.makePayload())
        songs.updateHeaderSubtitle()
        #expect(songs.lastHeaderSubtitle == nil)
        #expect(songs.headerSubtitleController.phase == .hidden)
        Self.expectSlotsDetached(songs)

        songs.viewWillAppear(false)
        defer { songs.viewWillDisappear(false) }
        #expect(await Self.waitUntil { songs.headerSubtitleController.phase == .subtitle })
        #expect(songs.headerSubtitleController.accessibilityLabel == "3 Songs")
        #expect(songs.lastHeaderSubtitle == "3 Songs")
        _ = nav
    }

    @Test("A failed catalogue settles hidden and detaches both subtitle slots")
    func failureCollapsesSlots() async throws {
        let (songs, nav) = Self.makeVisibleSongs()
        #expect(await Self.waitUntil { songs.headerSubtitleController.phase == .spinner })
        songs.state = .failed(.offline)
        songs.recompute()
        #expect(songs.headerSubtitle == nil)
        #expect(await Self.waitUntil { songs.headerSubtitleController.phase == .hidden })
        #expect(!songs.headerTransitionPending)
        Self.expectSlotsDetached(songs)
        _ = nav
    }

    @Test("An invalid saved filter fades the count out and detaches both subtitle slots")
    func invalidSavedFilterCollapsesSlots() async throws {
        let (songs, nav) = Self.makeVisibleSongs()
        songs.state = .loaded(try Self.makePayload())
        songs.recompute()
        #expect(await Self.waitUntil { songs.headerSubtitleController.phase == .subtitle })

        songs.settings.generalFilterData = Data("invalid".utf8)
        songs.recompute()
        #expect(songs.headerSubtitle == nil)
        #expect(await Self.waitUntil { songs.headerSubtitleController.phase == .hidden })
        Self.expectSlotsDetached(songs)
        _ = nav
    }

    @Test("Retry after a failure re-enters the Loading Songs… spinner")
    func retryAfterFailureShowsLoading() async throws {
        let (songs, nav) = Self.makeVisibleSongs()
        songs.state = .failed(.offline)
        songs.recompute()
        #expect(await Self.waitUntil { songs.headerSubtitleController.phase == .hidden })

        songs.state = .loading
        songs.recompute()
        #expect(songs.headerSubtitleController.phase == .spinner)
        #expect(songs.headerSubtitleController.accessibilityLabel == "Loading Songs…")
        if #available(iOS 26.0, *) {
            let regular = try #require(songs.navigationItem.subtitleView)
            #expect(regular.intrinsicContentSize.width > 0)
        }

        songs.state = .loaded(try Self.makePayload())
        songs.recompute()
        #expect(await Self.waitUntil { songs.headerSubtitleController.phase == .subtitle })
        #expect(songs.headerSubtitleController.accessibilityLabel == "3 Songs")
        _ = nav
    }

    @Test("Cancelling while spinner is active still schedules completion back to subtitle")
    func cancelDuringSpinnerSettlesBackToSubtitle() async throws {
        let nav = UINavigationController()
        let controller = UKSongsHeaderSubtitleController(navigationItem: nav.navigationItem)
        controller.revealFirst("110 Songs", cold: false)
        controller.begin(.filtering)
        try await Task.sleep(for: .milliseconds(220))
        #expect(controller.phase == .spinner)
        controller.cancel("110 Songs")
        try await Task.sleep(for: .milliseconds(750))
        #expect(controller.phase == .subtitle)
        #expect(controller.accessibilityLabel == "110 Songs")
    }
}
#endif
