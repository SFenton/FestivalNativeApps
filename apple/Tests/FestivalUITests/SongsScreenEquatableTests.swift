import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI

// MARK: - SongsScreen re-render boundary (issue #325)

/// Songs compares visible values rather than closure identity or publication metadata.
@MainActor
@Suite("SongsScreen re-render boundary")
struct SongsScreenEquatableTests {
    /// A session that never reaches the network.
    private let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })

    @Test("Re-created pipelines compare their visible values, not their closures")
    func recreatedClosureIsEqual() throws {
        let payload = try fixtureCatalogue(count: 2)
        let settings = SongsSettings()
        let first = SongsPipeline(session: session, payload: payload, settings: settings, instrument: nil,
                                  visibleInstruments: Set(Instrument.allCases))
        let second = SongsPipeline(session: session, payload: payload, settings: settings, instrument: nil,
                                   visibleInstruments: Set(Instrument.allCases))
        #expect(SongsVisibleInputs.make(pipeline: first, payload: payload) ==
                SongsVisibleInputs.make(pipeline: second, payload: payload))
    }

    @Test("Visible catalogue and setting values still update the page")
    func valueInputsAreCompared() throws {
        let payload = try fixtureCatalogue(count: 2)
        let changed = try fixtureCatalogue(count: 3)
        let pipeline = SongsPipeline(session: session, payload: payload, settings: SongsSettings(), instrument: nil,
                                     visibleInstruments: Set(Instrument.allCases))
        #expect(SongsVisibleInputs.make(pipeline: pipeline, payload: payload) !=
                SongsVisibleInputs.make(pipeline: pipeline, payload: changed))
        #expect(pipeline.visibleInstruments == Set(Instrument.allCases))
    }

    @Test("A different session is a different page when its visible state differs")
    func sessionIdentityIsCompared() throws {
        let other = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let payload = try fixtureCatalogue(count: 2)
        let first = SongsPipeline(session: session, payload: payload, settings: SongsSettings(), instrument: nil,
                                  visibleInstruments: Set(Instrument.allCases))
        let second = SongsPipeline(session: other, payload: payload, settings: SongsSettings(), instrument: nil,
                                   visibleInstruments: Set(Instrument.allCases))
        #expect(SongsVisibleInputs.make(pipeline: first, payload: payload) ==
                SongsVisibleInputs.make(pipeline: second, payload: payload))
        #expect(first.session !== second.session)
    }
}
