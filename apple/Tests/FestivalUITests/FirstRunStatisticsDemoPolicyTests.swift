#if os(iOS)
import Foundation
import Testing
import UIKit
@testable import FestivalCore
@testable import FestivalUI

@Suite("FirstRunStatisticsDemoPolicy")
@MainActor
struct FirstRunStatisticsDemoPolicyTests {
    @Test("Samples use the production Statistics builders")
    func productionSamples() {
        let overview = FirstRunStatisticsSamples.overview
        #expect(overview.map(\.id) == [
            "songs-played", "full-combos", "gold-stars", "avg-accuracy", "best-rank",
        ])
        #expect(overview.map(\.value) == ["142", "38 (26.8%)", "12", "96.2%", "#4"])
        #expect(overview.map { $0.link != nil } == [true, true, false, false, false])

        let profile = FirstRunStatisticsSamples.instrumentProfile
        #expect(profile.scores.count == 98)
        let stats = profile.instrumentStats(.lead)
        #expect(stats.songsPlayed == 98)
        #expect(stats.fullComboCount == 24)
        #expect(stats.fullComboPercent == 24.4)
        #expect(stats.bestRank == 1)
        #expect(FirstRunStatisticsSamples.instrument.map(\.id) == [
            "songs-played", "full-combos", "stars-6", "stars-5", "stars-4",
            "stars-3", "stars-2", "avg-accuracy", "avg-stars", "best-rank",
        ])
        #expect(FirstRunStatisticsSamples.instrument.map(\.value) == [
            "98", "24 (24.4%)", "8", "15", "20", "12", "43", "94.9%", "3.32", "#1",
        ])
    }

    @Test("maxRows exposes the same production tile instances")
    func gridPrefixReusesTiles() {
        let grid = UKStatGridView(
            tiles: FirstRunStatisticsSamples.overview,
            scope: "tile", identifierPrefix: "test.statistics",
            layoutProvider: { .standardPhone }
        )
        let originals = grid.tileViews
        grid.prepare(width: 470)
        grid.maxRows = 1
        #expect(grid.visibleTileViews.count == 3)
        #expect(zip(grid.visibleTileViews, originals).allSatisfy { $0 === $1 })
        grid.maxRows = 2
        #expect(grid.visibleTileViews.count == 5)
        grid.prepare(width: 300)
        grid.maxRows = 2
        #expect(grid.visibleTileViews.count == 4)
        grid.maxRows = nil
        #expect(grid.visibleTileViews.count == originals.count)
        #expect(grid.tileViews.allSatisfy { view in originals.contains { $0 === view } })
    }

    @Test("Statistics grids and table contain only whole fitted content")
    func measuredStatisticsHosts() throws {
        let poses = [CGSize(width: 313, height: 241), CGSize(width: 472, height: 400)]
        for id in [
            "statistics-drill-down",
            "statistics-overview",
            "statistics-instrument-breakdown",
            "statistics-percentiles",
        ] {
            for stage in poses {
                let preview = try #require(UKFirstRunStatisticsPreview(
                    slideID: id, layout: { .standardPhone }
                ))
                host(preview, size: stage)
                #expect(!preview.isUserInteractionEnabled)
                #expect(preview.accessibilityElementsHidden)
                #expect(preview.firstRunDemoMetrics.fit == .reflow)
                let frames = descendants(of: preview).filter {
                    $0.accessibilityIdentifier?.hasPrefix("fst.first-run.demo.\(id).tile.") == true
                        || $0.accessibilityIdentifier == "fst.first-run.demo.\(id).card"
                }
                for view in frames where !view.isHidden {
                    let painted = view.convert(view.bounds, to: preview)
                    #expect(painted.minX >= -0.5 && painted.minY >= -0.5)
                    #expect(painted.maxX <= stage.width + 0.5)
                    #expect(painted.maxY <= stage.height + 0.5)
                }
            }
        }
    }

    @Test("Drill-down pulses exactly the linked native tiles")
    func drillDownPulseTargets() throws {
        let preview = try #require(UKFirstRunStatisticsPreview(
            slideID: "statistics-drill-down", layout: { .standardPhone }
        ))
        host(preview, size: CGSize(width: 360, height: 285))
        let rings = descendants(of: preview).compactMap(\.accessibilityIdentifier).filter {
            $0.hasPrefix("fst.first-run.demo.statistics-drill-down.ring.")
        }
        #expect(rings.sorted() == [
            "fst.first-run.demo.statistics-drill-down.ring.fc",
            "fst.first-run.demo.statistics-drill-down.ring.played",
        ])
    }

    @Test("The percentile guide keeps the header and the production prefix")
    func percentilePrefix() throws {
        let preview = try #require(UKFirstRunStatisticsPreview(
            slideID: "statistics-percentiles", layout: { .standardPhone }
        ))
        host(preview, size: CGSize(width: 313, height: 241))
        let rows = descendants(of: preview).filter {
            $0.accessibilityIdentifier?.hasPrefix(
                "fst.first-run.demo.statistics-percentiles.row."
            ) == true && !$0.isHidden
        }
        #expect((1...6).contains(rows.count))
        #expect(rows.first?.accessibilityIdentifier
            == "fst.first-run.demo.statistics-percentiles.row.0")
        #expect(descendants(of: preview).allSatisfy {
            !($0 is UIImageView)
                || $0.accessibilityIdentifier?.contains("chevron") != true
        })
    }

    @Test("Percentile pills keep \"Top N%\" on one line like the web pill")
    func percentilePillsDoNotWrap() throws {
        let preview = try #require(UKFirstRunStatisticsPreview(
            slideID: "statistics-percentiles", layout: { .standardPhone }
        ))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 500))
        let controller = UIViewController()
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        controller.view.addSubview(preview)
        // A reflow from a narrow stage (fold or rotation) must not leave a pill wrapped.
        host(preview, size: CGSize(width: 90, height: 400))
        host(preview, size: CGSize(width: 313, height: 400))
        window.layoutIfNeeded()
        let labels = descendants(of: preview)
            .compactMap { $0 as? UILabel }
            .filter { $0.text?.hasPrefix("Top ") == true && isShown($0, in: preview) }
        #expect(labels.contains { $0.text == "Top 10%" })
        for label in labels {
            let single = label.font.lineHeight
            #expect(label.bounds.height < single * 1.5, "\(label.text ?? "") wrapped")
            #expect(label.bounds.width + 0.5 >= label.intrinsicContentSize.width)
        }
    }

    @Test("Select Profile uses the shared purple specimen, hidden from AX")
    func selectProfileSpecimen() {
        let specimen = UKFirstRunPillSpecimen(
            tone: .selectProfile, slideID: "statistics-select-profile"
        )
        host(specimen, size: CGSize(width: 313, height: 241))
        #expect(specimen.accessibilityElementsHidden)
        let pill = descendants(of: specimen).first {
            $0.accessibilityIdentifier
                == "fst.first-run.demo.statistics-select-profile.pill"
        }
        let label = descendants(of: specimen).compactMap { $0 as? UILabel }.first {
            $0.accessibilityIdentifier
                == "fst.first-run.demo.statistics-select-profile.pill.label"
        }
        #expect(pill != nil && pill!.bounds.height >= 48)
        #expect(label?.text == "Select")
        for frame in 0...90 {
            #expect(PillSpecimenForeground.contrast(
                .selectProfile,
                overlayAlpha: PillSpecimenCurve.alpha(at: Double(frame) / 30)
            ) >= 4.5)
        }
    }

    @Test("Top Songs is redacted, fitted and makes no client read")
    func topSongsLocalOnly() async throws {
        let reads = ReadCounter()
        let session = FestivalSession(factory: {
            reads.increment()
            throw FestivalAPIError.invalidResource
        })
        let preview = UKFirstRunTopSongsPreview(session: session)
        host(preview, size: CGSize(width: 313, height: 241))
        preview.firstRunDemoSetActive(true, animated: true)
        try await Task.sleep(for: .milliseconds(50))
        #expect(reads.value == 0)
        #expect(preview.accessibilityElementsHidden)
        let skeletons = descendants(of: preview).filter {
            $0.accessibilityIdentifier?.hasPrefix(
                "fst.first-run.demo.statistics-top-songs.skeleton."
            ) == true
        }
        #expect(!skeletons.isEmpty)
        for pill in descendants(of: preview) where
            pill.accessibilityIdentifier?.hasPrefix(
                "fst.first-run.demo.statistics-top-songs.pill."
            ) == true && isShown(pill, in: preview) {
            let frame = pill.convert(pill.bounds, to: preview)
            #expect(pill.bounds.width > 40 && pill.bounds.height >= 20)
            #expect(preview.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame))
        }
        for row in descendants(of: preview) where
            row.accessibilityIdentifier?.hasPrefix(
                "fst.first-run.demo.statistics-top-songs.row."
            ) == true && !row.isHidden {
            let frame = row.convert(row.bounds, to: preview)
            #expect(preview.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame))
        }
    }

    @Test("Band and guide share the production percentile-row height")
    func bandRowExtractionHeight() throws {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let entry = try JSONDecoder().decode(
            BandSongPerformanceEntry.self,
            from: Data("""
            {"songId":"unknown","rank":2,"totalEntries":40,"percentile":0.05,"score":90000}
            """.utf8)
        )
        let row = UKBandSongRowView(
            entry: entry, song: nil, session: session,
            layoutProvider: { .standardPhone }, onOpen: { _ in }
        )
        let holder = UIView(frame: CGRect(x: 0, y: 0, width: 360, height: 140))
        row.frame = holder.bounds
        row.translatesAutoresizingMaskIntoConstraints = true
        holder.addSubview(row)
        holder.layoutIfNeeded()
        let model = UKPercentileSongRowContent.Model(
            title: BandSongRow.title(nil), subtitle: nil,
            albumArt: nil, percentile: BandSongRow.percentileDisplay(entry)
        )
        let shared = UKPercentileSongRowContent.height(
            forWidth: 360, model: model, layout: .stacked,
            traits: row.traitCollection
        )
        let production = row.systemLayoutSizeFitting(
            CGSize(width: 360, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        #expect(abs(production - shared) <= 0.5)
    }

    private func host(_ view: UIView, size: CGSize) {
        view.frame = CGRect(origin: .zero, size: size)
        if let view = view as? any UKFirstRunDemoHosting {
            view.firstRunDemoAvailableSizeDidChange(.init(
                size: size, isSplit: false, reduceMotion: true
            ))
        }
        view.layoutIfNeeded()
        view.setNeedsLayout()
        view.layoutIfNeeded()
    }

    private func isShown(_ view: UIView, in root: UIView) -> Bool {
        var current: UIView? = view
        while let candidate = current, candidate !== root {
            if candidate.isHidden { return false }
            current = candidate.superview
        }
        return true
    }

    private func descendants(of view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap(descendants)
    }
}

/// A thread-safe count of session reads made by a guide demo.
private final class ReadCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int { lock.withLock { count } }

    func increment() { lock.withLock { count += 1 } }
}
#endif
