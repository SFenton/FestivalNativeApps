#if os(macOS)
import Foundation
import SwiftUI
import Testing
@testable import FestivalCore
@testable import FestivalUI

@MainActor
private final class BoundaryAdoptionProbe {
    var started: [Int] = []
    var finished: [Int] = []
    var cancelled: [Int] = []
}

@Suite("Publication boundary in-place adoption")
@MainActor
struct PublicationRefreshBoundaryAdoptTests {
    @Test func synchronousAndPreparedAdoptionStayInContentWithoutRemounting() async {
        var transition = PublicationRefreshTransition(revision: 1)
        let sync = PublicationRefreshBoundary<Text>(session: FestivalSession(factory: { throw FestivalAPIError.invalidResource }),
            adopt: { _ in true }) { Text("Mounted") }
        #expect(sync.adopt?(2) == true)
        let adoptedSync = transition.adoptSilently(2)
        #expect(adoptedSync)
        #expect(transition.phase == .content && transition.generation == 0)
        let boundary = PublicationRefreshBoundary<Text>(session: FestivalSession(factory: { throw FestivalAPIError.invalidResource }),
            prepareAndAdopt: { _ in true }) { Text("Mounted") }
        #expect(await boundary.prepareAndAdopt?(3) == true)
        let adoptedPrepared = transition.adoptSilently(3)
        #expect(adoptedPrepared)
        #expect(transition.phase == .content && transition.generation == 0)
    }

    @Test func transientSongErrorRetainsCoherentRouteAndSupersededTasksAreDropped() async throws {
        let song = try JSONDecoder().decode(Song.self, from: Data(#"{"songId":"a","title":"A","artist":"Fixture"}"#.utf8))
        let payload = CatalogPayload(catalog: SongsResponse(count: 1, currentSeason: 1, songs: [song]),
                                     publicationId: 1, observedPublicationId: 1, isStale: false)
        let route = RouteSongRefresh.current(song)
        #expect(RouteSongRefresh.resolve(songId: "a", in: payload, publicationId: 1) == route)
        #expect(RouteSongRefresh.resolve(songId: "a", in: payload, publicationId: 2) != route)
        #expect(route.afterError(.offline).adopt)
        #expect(route.afterError(.offline).state == route)
        #expect(RouteSongRefresh.route.afterError(.offline).adopt)
        #expect(!RouteSongRefresh.missing.afterError(.offline).adopt)
        var transition = PublicationRefreshTransition(revision: 1)
        let first = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            return !Task.isCancelled
        }
        let newer = Task { @MainActor in transition.adoptSilently(3) }
        #expect(await newer.value)
        first.cancel()
        #expect(await first.value == false)
        #expect(transition.phase == .content && transition.generation == 0)
    }

    @Test func mountedBoundaryCancelsSupersededPreparationAndAdoptsNewest() async throws {
        let probe = BoundaryAdoptionProbe()
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let host = nativeHostedView(PublicationRefreshBoundary(session: session, prepareAndAdopt: { revision in
            probe.started.append(revision)
            do {
                try await Task.sleep(for: revision == 1 ? .seconds(600) : .milliseconds(20))
                guard !Task.isCancelled else { probe.cancelled.append(revision); return false }
                probe.finished.append(revision)
                return true
            } catch is CancellationError {
                probe.cancelled.append(revision)
                return false
            } catch {
                return false
            }
        }) { Text("Mounted") }, size: CGSize(width: 390, height: 500))
        let window = nativeHostedWindow(host, size: CGSize(width: 390, height: 500))
        defer { window.orderOut(nil) }
        session.publicationRevision = 1
        for _ in 0..<1_000 {
            if probe.started.contains(1) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(probe.started.contains(1))
        session.publicationRevision = 2
        for _ in 0..<1_000 {
            if probe.finished.contains(2) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(probe.finished == [2])
        #expect(probe.cancelled.contains(1))
    }
}
#endif
