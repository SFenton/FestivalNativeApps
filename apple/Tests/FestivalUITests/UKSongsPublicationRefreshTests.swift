#if DEBUG && os(iOS)
import Foundation
import Testing
import UIKit
@testable import FestivalCore
@testable import FestivalUI

@MainActor
private func publicationTestPayload(
    title: String, publication: Int
) -> CatalogPayload {
    let song = try! JSONDecoder().decode(Song.self, from: Data("""
    {"songId":"fixture-orbit","title":"\(title)","artist":"Fixture",
     "albumArt":"/__fixture__/art/orbit.png"}
    """.utf8))
    return CatalogPayload(
        catalog: SongsResponse(count: 1, currentSeason: 1, songs: [song]),
        publicationId: publication,
        observedPublicationId: publication,
        isStale: false
    )
}

@Suite("UIKit Songs publication refresh")
@MainActor
struct UKSongsPublicationRefreshTests {
    @Test("ReloadKey ignores provenance-only publication revisions")
    func reloadKeyIgnoresPublicationRevision() {
        let session = FestivalSession(factory: {
            throw FestivalAPIError.invalidResource
        })
        let songs = UKSongsViewController(context: UKContext(session: session))
        songs.loadViewIfNeeded()
        let before = songs.reloadKey
        songs.shownRevision += 1
        #expect(songs.reloadKey == before)
    }

    @Test("A failed cold Songs page recovers from a matching live catalogue revision")
    func failedColdPageRecoversFromMatchingCatalogue() async throws {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let songs = UKSongsViewController(context: UKContext(session: session))
        songs.loadViewIfNeeded()
        songs.isVisible = true
        songs.state = .failed(.offline)
        songs.refreshFailure = "old failure"
        session.setPublicationForTesting(publicationId: 8)
        session.committedCatalog = publicationTestPayload(title: "Recovered", publication: 8)
        session.catalogRevision = 1
        songs.catalogRevisionMayHaveChanged()
        for _ in 0..<30 {
            if songs.state.isLoaded { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(songs.state.isLoaded)
        #expect(songs.visibleSongs.first?.title == "Recovered")
        #expect(songs.refreshFailure == nil)
        #expect(songs.lastCatalogRevision == 1)
        songs.cancelTasks()
    }

    @Test("A failed cold Songs page never adopts a stale or pending publication")
    func failedColdPageWaitsForPublication() async throws {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let songs = UKSongsViewController(context: UKContext(session: session))
        songs.loadViewIfNeeded()
        songs.isVisible = true
        songs.state = .failed(.offline)
        session.setPublicationForTesting(publicationId: 8, pendingPublicationId: 9)
        session.committedCatalog = publicationTestPayload(title: "Older", publication: 8)
        session.catalogRevision = 1
        songs.catalogRevisionMayHaveChanged()
        try? await Task.sleep(for: .milliseconds(40))
        #expect(!songs.state.isLoaded)
        #expect(songs.lastCatalogRevision == 0)
        songs.cancelTasks()
    }

    @Test("A rollover after quiet-update waiting never adopts the previously matching rows")
    func quietUpdateRechecksAfterWaiting() async throws {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let songs = UKSongsViewController(context: UKContext(session: session))
        songs.loadViewIfNeeded()
        songs.isVisible = true
        let older = publicationTestPayload(title: "Older", publication: 8)
        songs.state = .loaded(older)
        songs.recompute()
        songs.searchText = "typing"
        songs.settledSearch = ""
        session.setPublicationForTesting(publicationId: 8)
        session.committedCatalog = publicationTestPayload(title: "Previously matching", publication: 8)
        session.catalogRevision = 1
        songs.catalogRevisionMayHaveChanged()
        try? await Task.sleep(for: .milliseconds(20))
        session.setPublicationForTesting(publicationId: 9, pendingPublicationId: 10)
        songs.searchText = ""
        try? await Task.sleep(for: .milliseconds(100))
        #expect(songs.visibleSongs.first?.title == "Older")
        #expect(songs.lastCatalogRevision == 0)
        songs.cancelTasks()
    }

    @Test("Unchanged publication advances state without entering the R9 reload gate")
    func silentAdoptionDoesNotRefresh() {
        let session = FestivalSession(factory: {
            throw FestivalAPIError.invalidResource
        })
        let songs = UKSongsViewController(context: UKContext(session: session))
        songs.loadViewIfNeeded()
        songs.isVisible = true
        let old = publicationTestPayload(
            title: "Fixture Orbit", publication: 7
        )
        songs.state = .loaded(old)
        songs.shownRevision = 0
        songs.renderedVisibleInputs = SongsVisibleInputs.make(
            pipeline: SongsPipeline(
                session: session, payload: old, settings: songs.settings,
                instrument: nil, visibleInstruments: songs.visibleInstruments
            ),
            payload: old
        )
        let committed = publicationTestPayload(
            title: "Fixture Orbit", publication: 8
        )
        session.setPublicationForTesting(publicationId: 8)
        session.publicationRevision = 1
        session.committedCatalog = committed

        let decision = songs.publicationMayHaveChanged()
        #expect(decision == .silent)
        #expect(songs.shownRevision == 1)
        #expect(!songs.refreshing)
        if case let .loaded(payload) = songs.state {
            #expect(payload.observedPublicationId == 8)
        } else {
            Issue.record("Songs did not retain its loaded state")
        }
    }

    @Test("A visible change defers behind a presented sheet")
    func visibleChangeDefers() async throws {
        let session = FestivalSession(factory: {
            throw FestivalAPIError.invalidResource
        })
        let songs = UKSongsViewController(context: UKContext(session: session))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.rootViewController = songs
        window.makeKeyAndVisible()
        songs.cancelTasks()
        defer {
            songs.cancelTasks()
            songs.cancelDeferredPublication()
            window.isHidden = true
            window.rootViewController = nil
        }
        songs.loadViewIfNeeded()
        songs.isVisible = true
        let old = publicationTestPayload(
            title: "Fixture Orbit", publication: 7
        )
        songs.state = .loaded(old)
        songs.shownRevision = 0
        songs.renderedVisibleInputs = SongsVisibleInputs.make(
            pipeline: SongsPipeline(
                session: session, payload: old, settings: songs.settings,
                instrument: nil, visibleInstruments: songs.visibleInstruments
            ),
            payload: old
        )
        session.setPublicationForTesting(publicationId: 8)
        session.publicationRevision = 1
        session.committedCatalog = publicationTestPayload(
            title: "Fixture Orbit (v8)", publication: 8
        )
        let presented = UIViewController()
        await withCheckedContinuation { continuation in
            songs.present(presented, animated: false) {
                continuation.resume()
            }
        }
        songs.cancelTasks()
        #expect(songs.presentedViewController === presented)
        #expect(songs.publicationMayHaveChanged() == .deferred)
        #expect(!songs.refreshing)
        #expect(songs.deferredPublicationRevision == 1)
        // Restarting tasks while visible (e.g., Shop visibility change) must not cancel an active deferral.
        songs.restartTasks()
        songs.cancelTasks()
        #expect(songs.deferredPublicationRevision == 1)
        await withCheckedContinuation { continuation in
            songs.dismiss(animated: false) {
                continuation.resume()
            }
        }
        songs.cancelDeferredPublication()
        #expect(songs.publicationMayHaveChanged() == .silent)
        #expect(songs.visibleSongs.first?.title == "Fixture Orbit (v8)")
        #expect(!songs.refreshing)
    }

    @Test("Song row BindingKey ignores provenance-only catalogue observation changes")
    func rowBindingKeyIgnoresRawCatalogueObservation() {
        let session = FestivalSession(factory: {
            throw FestivalAPIError.invalidResource
        })
        let payload7 = publicationTestPayload(title: "Fixture Orbit", publication: 7)
        let song = payload7.catalog.songs[0]
        var input7 = UKSongRowInput(song: song, instrument: nil, session: session)
        input7.catalogueObservation = 7
        var input8 = UKSongRowInput(song: song, instrument: nil, session: session)
        input8.catalogueObservation = 8
        let traits = UITraitCollection()

        let key7 = UKSongRowCell.BindingKey(input7, width: 320, traits: traits)
        let key8 = UKSongRowCell.BindingKey(input8, width: 320, traits: traits)
        #expect(key7 == key8)
    }

    @Test("Observation-driven silent convergence flushes pending deferred recompute")
    func silentConvergenceFlushesPendingRecompute() async throws {
        let session = FestivalSession(factory: {
            throw FestivalAPIError.invalidResource
        })
        let songs = UKSongsViewController(context: UKContext(session: session))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.rootViewController = songs
        window.makeKeyAndVisible()
        defer {
            songs.cancelTasks()
            songs.cancelDeferredPublication()
            window.isHidden = true
            window.rootViewController = nil
        }
        songs.loadViewIfNeeded()
        songs.cancelTasks()
        songs.isVisible = true
        let old = publicationTestPayload(title: "Fixture Orbit", publication: 7)
        songs.state = .loaded(old)
        songs.shownRevision = 0
        songs.recompute()
        #expect(songs.visibleSongs.count == 1)
        songs.renderedVisibleInputs = SongsVisibleInputs.make(
            pipeline: SongsPipeline(
                session: session, payload: old, settings: songs.settings,
                instrument: nil, visibleInstruments: songs.visibleInstruments
            ),
            payload: old
        )
        // An open sheet holds every list change until it closes.
        let presented = UIViewController()
        await withCheckedContinuation { continuation in
            songs.present(presented, animated: false) {
                continuation.resume()
            }
        }
        session.setPublicationForTesting(publicationId: 8)
        session.publicationRevision = 1
        session.committedCatalog = publicationTestPayload(
            title: "Fixture Orbit (v8)", publication: 8
        )
        #expect(songs.publicationMayHaveChanged() == .deferred)
        // Queue a real search change while deferred: recompute must hold until deferral clears.
        songs.searchText = "no-match-while-deferred"
        songs.settledSearch = songs.searchText
        songs.recompute()
        #expect(songs.pendingRecomputeWhileDeferred)
        #expect(songs.visibleSongs.count == 1)
        // A newer observation with identical visible inputs still waits for the sheet.
        session.committedCatalog = publicationTestPayload(
            title: "Fixture Orbit", publication: 8
        )
        #expect(songs.publicationMayHaveChanged() == .deferred)
        #expect(songs.visibleSongs.count == 1)
        await withCheckedContinuation { continuation in
            songs.dismiss(animated: false) {
                continuation.resume()
            }
        }
        // Once it closes, the publication and the held search land together, without a gate.
        for _ in 0..<100 where songs.deferredPublicationRevision != nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(songs.deferredPublicationRevision == nil)
        #expect(!songs.pendingRecomputeWhileDeferred)
        #expect(!songs.refreshing)
        #expect(songs.shownRevision == 1)
        #expect(songs.visibleSongs.isEmpty)
    }
}
#endif
