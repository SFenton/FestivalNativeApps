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

    @Test("Header subtitle reflects loading, unfiltered, filtered, empty and error states")
    func subtitleTracksCatalogueAndFilters() throws {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let songs = UKSongsViewController(context: UKContext(session: session))
        let nav = UINavigationController(rootViewController: songs)
        songs.loadViewIfNeeded()
        songs.isVisible = true
        songs.recompute()

        #expect(songs.headerSubtitle == nil)
        #expect(songs.headerSubtitleController.isHidden)

        songs.state = .loaded(try Self.makePayload())
        songs.recompute()
        #expect(songs.headerSubtitle == "3 Songs")
        #expect(songs.headerSubtitleController.phase == .subtitle)
        #expect(songs.headerSubtitleController.accessibilityLabel == "3 Songs")
        if #available(iOS 26.0, *),
           let subtitleView = songs.navigationItem.subtitleView {
            #expect(subtitleView.isAccessibilityElement)
            #expect(subtitleView.accessibilityIdentifier == "fst.songs.header-subtitle")
            #expect(subtitleView.accessibilityLabel == "3 Songs")
        }

        songs.settledSearch = "Alpha"
        songs.recompute()
        #expect(songs.headerSubtitle == "1 Filtered Song · 3 Total Songs")
        #expect(["1 Filtered Song · 3 Total Songs", "3 Songs", "Updating Songs…"]
            .contains(songs.headerSubtitleController.accessibilityLabel ?? ""))

        songs.settledSearch = "NoSuchSong"
        songs.recompute()
        #expect(songs.headerSubtitle == "0 Filtered Songs · 3 Total Songs")
        #expect(["0 Filtered Songs · 3 Total Songs", "3 Songs", "Updating Songs…"]
            .contains(songs.headerSubtitleController.accessibilityLabel ?? ""))

        // Clearing search returns to the total-songs form.
        songs.settledSearch = ""
        songs.recompute()
        #expect(songs.headerSubtitle == "3 Songs")

        // A failed catalogue clears the subtitle without flashing a spinner.
        songs.state = .failed(.offline)
        songs.recompute()
        #expect(songs.headerSubtitle == nil)
        #expect(songs.headerSubtitleController.isHidden ||
                songs.headerSubtitleController.phase == .subtitleOut ||
                songs.headerSubtitleController.phase == .spinnerOut)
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
