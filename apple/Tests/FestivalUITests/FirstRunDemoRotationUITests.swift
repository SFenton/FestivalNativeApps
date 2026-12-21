import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI
#if os(macOS)
import AppKit
import FestivalDesign
#endif

// MARK: - Swap sequence

/// The web demos' swap is fade out → replace while hidden → fade in (issue #27); under Reduce
/// Motion the ticker holds demos still, and a requested swap only updates (issue #380).
@Suite("FirstRunDemoSwap")
@MainActor
struct FirstRunDemoSwapTests {
    @Test("A normal swap fades out, updates, then fades in")
    func normalSequence() async {
        var steps: [String] = []
        await FirstRunDemoSwap.run(
            reduceMotion: false, seconds: 0.01,
            fadeOut: { steps.append("out") }, update: { steps.append("update") }, fadeIn: { steps.append("in") }
        )
        #expect(steps == ["out", "update", "in"])
    }

    @Test("Under Reduce Motion a swap only updates, with no fade")
    func reduceMotionSequence() async {
        var steps: [String] = []
        await FirstRunDemoSwap.run(
            reduceMotion: true, seconds: 0.01,
            fadeOut: { steps.append("out") }, update: { steps.append("update") }, fadeIn: { steps.append("in") }
        )
        #expect(steps == ["update"])
    }

    @Test("A swap cancelled mid-fade still completes, so rows are never left hidden")
    func cancelledSwapCompletes() async {
        var steps: [String] = []
        let task = Task { @MainActor in
            await FirstRunDemoSwap.run(
                reduceMotion: false, seconds: 5,
                fadeOut: { steps.append("out") }, update: { steps.append("update") }, fadeIn: { steps.append("in") }
            )
        }
        task.cancel()
        await task.value
        #expect(steps == ["out", "update", "in"])
    }
}

// MARK: - Ticker policy

@Suite("FirstRunDemoTickerPolicy")
struct FirstRunDemoTickerPolicyTests {
    @Test("The swap clock runs only on the visible slide with motion allowed")
    func runsOnlyWhenNothingHoldsStill() {
        #expect(FirstRunDemoTickerPolicy.runs(
            active: true, enabled: true, constrained: false, reduceMotion: false, stillBackground: false
        ))
        #expect(!FirstRunDemoTickerPolicy.runs(
            active: true, enabled: true, constrained: false, reduceMotion: true, stillBackground: false
        ))
        #expect(!FirstRunDemoTickerPolicy.runs(
            active: false, enabled: true, constrained: false, reduceMotion: false, stillBackground: false
        ))
        #expect(!FirstRunDemoTickerPolicy.runs(
            active: true, enabled: false, constrained: false, reduceMotion: false, stillBackground: false
        ))
        #expect(!FirstRunDemoTickerPolicy.runs(
            active: true, enabled: true, constrained: true, reduceMotion: false, stillBackground: false
        ))
        #expect(!FirstRunDemoTickerPolicy.runs(
            active: true, enabled: true, constrained: false, reduceMotion: false, stillBackground: true
        ))
        #expect(!FirstRunDemoTickerPolicy.runs(
            active: true, enabled: true, constrained: false, reduceMotion: false,
            stillBackground: false, opaque: true
        ))
        #expect(FirstRunDemoTickerPolicy.runs(
            active: true, enabled: true, constrained: true, reduceMotion: false,
            stillBackground: false, opaque: false
        ) == false)
    }
}

// MARK: - Demo data

@Suite("First-run rotating demo data")
@MainActor
struct FirstRunRotatingDemoDataTests {
    @Test("The category card cycles the web's four templates in order")
    func categoryTemplates() {
        let templates = FirstRunSuggestionsCategoryCardDemo.templates
        #expect(templates.map(\.title) == [
            "Finish the Lead FCs", "Percentile Push: Bass", "FC These Next!", "New on Drums",
        ])
        #expect(templates.map(\.instrument) == [.lead, .bass, nil, .drums])
    }

    @Test("Each template shows the next window of songs, wrapping the pool")
    func categoryWindows() {
        let pool = FirstRunDemoSongs.placeholders(count: 8)
        #expect(FirstRunSuggestionsCategoryCardDemo.window(of: pool, template: 0).map(\.songId) == pool[0...1].map(\.songId))
        #expect(FirstRunSuggestionsCategoryCardDemo.window(of: pool, template: 3).map(\.songId) == pool[6...7].map(\.songId))
        let small = Array(pool.prefix(3))
        #expect(FirstRunSuggestionsCategoryCardDemo.window(of: small, template: 1).map(\.songId) == [small[2].songId, small[0].songId])
        #expect(FirstRunSuggestionsCategoryCardDemo.window(of: [], template: 2).isEmpty)
    }

    @Test("A renderer can request a stride-five category window")
    func categoryStrideWindow() {
        let pool = FirstRunDemoSongs.placeholders(count: 12)
        let window = FirstRunSuggestionsCategoryCardDemo.window(
            of: pool, template: 2, songsPerCard: 5, stride: 5
        )
        #expect(window.map(\.songId) == [pool[10].songId, pool[11].songId, pool[0].songId, pool[1].songId, pool[2].songId])
    }

    @Test("Template song details follow the web's songMeta")
    func categoryItems() {
        let songs = FirstRunDemoSongs.placeholders(count: 2)
        let templates = FirstRunSuggestionsCategoryCardDemo.templates
        #expect(templates[0].category(songs).songs.map(\.percent) == [100, 98])
        #expect(templates[1].category(songs).songs.map(\.percentileDisplay) == ["Top 3%", "Top 4%"])
        #expect(templates[2].category(songs).songs.map(\.instrument) == [.lead, .bass])
        #expect(templates[3].category(songs).songs.map(\.instrument) == [.drums, .drums])
    }

    @Test("The scrolling window never repeats songs from a short pool")
    func scrollingWindowsDoNotWrap() {
        let pool = FirstRunDemoSongs.placeholders(count: 3)
        #expect(FirstRunSuggestionsCategoryCardDemo.window(
            of: pool, template: 0, songsPerCard: 2, stride: 2, wraps: false
        ).count == 2)
        #expect(FirstRunSuggestionsCategoryCardDemo.window(
            of: pool, template: 1, songsPerCard: 2, stride: 2, wraps: false
        ).count == 1)
        #expect(FirstRunSuggestionsCategoryCardDemo.window(
            of: pool, template: 2, songsPerCard: 2, stride: 2, wraps: false
        ).isEmpty)
    }

    @Test("Instrument rival categories keep canonical above and below pools")
    func instrumentRivalSlots() {
        #expect(FirstRunDemoPool.instrumentRivals[.lead]?.above.first?.name == "StageKnight")
        #expect(FirstRunDemoPool.instrumentRivals[.drums]?.below.first?.name == "RhythmEdge")
        #expect(FirstRunDemoPool.instrumentRivals[.bass]?.above.first?.name == "LowTide")
        #expect(FirstRunDemoPool.instrumentRivals[.proDrums]?.below.first?.name == "PedalPilot")
    }

    @Test("Rival overview pools match the web's six above and six below")
    func rivalPools() {
        #expect(FirstRunDemoPool.rivalsAbove.map(\.name) == [
            "KeyDrifter", "DeepGroove", "SonicRush", "FretPhenom", "NeonPick", "BeatForge",
        ])
        #expect(FirstRunDemoPool.rivalsBelow.map(\.name) == [
            "DrumSurge", "ShredLord", "NoteCrush", "AxelStrike", "LowTide", "OffBeat",
        ])
        #expect(FirstRunDemoPool.rivalsAbove[0].behindCount == 66)
        #expect(FirstRunDemoPool.rivalsAbove[0].aheadCount == 82)
        #expect(FirstRunDemoPool.rivalsBelow[0].behindCount == 84)
        #expect(FirstRunDemoPool.rivalsBelow[0].aheadCount == 58)
        #expect(FirstRunDemoPool.instrumentRivals[.lead]?.above[0].behindCount == 62)
        #expect(FirstRunDemoPool.instrumentRivals[.lead]?.above[0].aheadCount == 78)
        #expect(Set(FirstRunDemoPool.instrumentRivals.keys) == Set(Instrument.allCases))
        #expect(Instrument.allCases.allSatisfy {
            FirstRunDemoPool.instrumentRivals[$0]?.above.count == 3
                && FirstRunDemoPool.instrumentRivals[$0]?.below.count == 3
        })
    }

    @Test("All instruments have eight distinct rankings while Lead stays byte-identical")
    func instrumentRankings() {
        #expect(FirstRunDemoPool.rankings(for: .lead) == FirstRunDemoPool.rankings)
        #expect(Instrument.allCases.allSatisfy {
            FirstRunDemoPool.rankings(for: $0).count == 8
        })
        #expect(Set(Instrument.allCases.map {
            FirstRunDemoPool.rankings(for: $0).map(\.name)
        }).count == Instrument.allCases.count)
    }

    @Test("Rivals detail cycles the web's six categories, four rank rows each")
    func rivalDetailCategories() {
        let categories = FirstRunDemoPool.rivalDetailCategories
        #expect(categories.map(\.title) == [
            "Closest Battles", "Almost Passed", "Slipping Away", "Barely Winning", "Pulling Forward",
            "Dominating Them",
        ])
        #expect(categories.allSatisfy { $0.ranks.count == 4 })
        #expect(categories.map(\.subtitle) == [
            "Your tightest races with this rival.",
            "Rankings where you're closing in fast.",
            "Rankings where the gap keeps growing.",
            "Your closest leads over this rival.",
            "Leads you're extending.",
            "Commanding leads over this rival.",
        ])
        #expect(categories.allSatisfy {
            Set($0.ranks.map(\.instrument)) == [.lead, .bass, .drums, .vocals]
        })
    }

    @Test("Metadata demo picks a web META_DATA record from the song's title")
    func metadataRecord() {
        let songs = FirstRunDemoSongs.placeholders(count: 3)
        for song in songs {
            let expected = Int(Int64(FirstRunDemoScorePattern.hash(song.title)).magnitude % 10)
            #expect(FirstRunSongMetadataExample.meta(for: song).score == FirstRunSongMetadataExample.records[expected].score)
        }
        #expect(FirstRunSongMetadataExample.records.count == 10)
        let gold = FirstRunSongMetadataExample.records[0].pills
        #expect(gold.contains(.stars(count: 5, gold: true)))
        #expect(gold.last == .intensity(4))
        #expect(gold.allSatisfy {
            if case .difficulty = $0 { return false }
            return true
        })
    }
}

// MARK: - Hosted rotation
