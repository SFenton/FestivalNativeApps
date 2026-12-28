#if os(iOS)
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import FestivalCore
@testable import FestivalUI

@Suite("FirstRunStatisticsDemoPolicy", .serialized)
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

        let expectedIDs = [
            "songs-played", "full-combos", "stars-6", "stars-5", "stars-4",
            "stars-3", "stars-2", "avg-accuracy", "avg-stars", "best-rank",
        ]
        var valuesByInstrument: Set<String> = []
        for instrument in Instrument.allCases {
            let tiles = FirstRunStatisticsSamples.instrument(for: instrument)
            let comment = Comment(rawValue: instrument.label)
            #expect(tiles.map(\.id) == expectedIDs, comment)
            #expect(
                tiles.map(\.label) == FirstRunStatisticsSamples.instrument.map(\.label),
                comment
            )
            let perInstrument = FirstRunStatisticsSamples.instrumentProfile(for: instrument)
                .instrumentStats(instrument)
            #expect(perInstrument.fullComboCount > 0, comment)
            #expect(
                Int(tiles.first { $0.id == "stars-6" }?.value ?? "0") ?? 0 > 0,
                comment
            )
            valuesByInstrument.insert(tiles.map(\.value).joined(separator: "|"))
        }
        #expect(valuesByInstrument.count == Instrument.allCases.count)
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

    @Test("Partially folding a Duo keeps a pane's tiles in two columns and reading order")
    func bookPosePaneKeepsTwoColumns() throws {
        var layout = DeviceLayout(
            pose: .unfolded, orientation: .landscape, widthClass: .regular,
            sectionChrome: .verticalBar(.trailing), contentArrangement: .stack,
            overlayInsets: EdgeInsets(), foldFrame: nil, size: CGSize(width: 951, height: 669)
        )
        let grid = UKStatGridView(
            tiles: FirstRunStatisticsSamples.overview,
            scope: "tile", identifierPrefix: "test.statistics", layoutProvider: { layout }
        )
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 951, height: 669))
        let owner = UIViewController()
        window.rootViewController = owner
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        owner.view.addSubview(grid)
        let width = grid.widthAnchor.constraint(equalToConstant: 407)
        NSLayoutConstraint.activate([
            width, grid.leadingAnchor.constraint(equalTo: owner.view.leadingAnchor, constant: 16),
            grid.topAnchor.constraint(equalTo: owner.view.topAnchor),
        ])
        func expectTwoColumns(_ gridWidth: CGFloat) {
            width.constant = gridWidth
            grid.prepare(width: gridWidth)
            owner.view.layoutIfNeeded()
            #expect(grid.columnCount(forWidth: gridWidth) == 2)
            let frames = grid.tileViews.map { $0.convert($0.bounds, to: grid) }
            #expect(Set(frames.map { $0.minX.rounded() }).count == 2)
            // Source order is reading order: left, right, then the next row.
            for (index, frame) in frames.enumerated() where index > 0 {
                let previous = frames[index - 1]
                #expect(index % 2 == 1 ? frame.minX > previous.maxX : frame.minY > previous.maxY)
            }
            for (tile, frame) in zip(grid.tileViews, frames) {
                #expect(frame.width >= 44 && frame.height >= 44)
                #expect(tile.isAccessibilityElement && tile.accessibilityLabel?.isEmpty == false)
            }
        }
        expectTwoColumns(407)
        layout = DeviceLayout(
            pose: .partiallyFolded, orientation: .landscape, widthClass: .regular,
            sectionChrome: .verticalBar(.trailing), contentArrangement: .stack,
            overlayInsets: EdgeInsets(), foldFrame: CGRect(x: 465, y: 0, width: 20, height: 669),
            size: CGSize(width: 951, height: 669)
        )
        expectTwoColumns(449)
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

    @Test("Statistics stat values retain their intrinsic height at XXXL")
    func statValuesDoNotCompressAtXXXL() throws {
        let preview = try #require(UKFirstRunStatisticsPreview(
            slideID: "statistics-drill-down", layout: { .standardPhone }
        ))
        preview.traitOverrides.preferredContentSizeCategory = .extraExtraExtraLarge
        host(preview, size: CGSize(width: 313, height: 241))
        let values = descendants(of: preview).compactMap { $0 as? UILabel }.filter {
            ["142", "12", "96.2%", "38 (26.8%)"].contains($0.text) && isShown($0, in: preview)
        }
        #expect(values.count >= 3)
        for value in values {
            #expect(value.bounds.height + 0.5 >= value.font.lineHeight)
        }
    }

    @Test("Statistics previews omit rows that cannot fit whole")
    func undersizedStatisticsHostsHaveNoPartialRows() throws {
        let gridPreview = try #require(UKFirstRunStatisticsPreview(
            slideID: "statistics-instrument-breakdown", layout: { .standardPhone }
        ))
        gridPreview.traitOverrides.preferredContentSizeCategory = .accessibilityExtraLarge
        host(gridPreview, size: CGSize(width: 313, height: 20))
        #expect(!descendants(of: gridPreview).contains {
            $0.accessibilityIdentifier?.hasPrefix(
                "fst.first-run.demo.statistics-instrument-breakdown.tile."
            ) == true && isShown($0, in: gridPreview)
        })

        let tablePreview = try #require(UKFirstRunStatisticsPreview(
            slideID: "statistics-percentiles", layout: { .standardPhone }
        ))
        tablePreview.traitOverrides.preferredContentSizeCategory = .accessibilityExtraLarge
        host(tablePreview, size: CGSize(width: 313, height: 20))
        #expect(!descendants(of: tablePreview).contains {
            $0.accessibilityIdentifier?.hasPrefix(
                "fst.first-run.demo.statistics-percentiles.row."
            ) == true && isShown($0, in: tablePreview)
        })

        let topSongs = UKFirstRunTopSongsPreview(
            session: FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        )
        topSongs.traitOverrides.preferredContentSizeCategory = .accessibilityExtraLarge
        host(topSongs, size: CGSize(width: 313, height: 20))
        #expect(!descendants(of: topSongs).contains {
            $0.accessibilityIdentifier?.hasPrefix(
                "fst.first-run.demo.statistics-top-songs.row."
            ) == true && isShown($0, in: topSongs)
        })
    }

    @Test("Accessible body overflow reserves each demo's measured minimum")
    func bodyOverflowUsesMeasuredStatisticsMinimum() throws {
        let catalogSlide = try #require(
            FirstRunCatalog.slides(for: .statistics).first {
                $0.id == "statistics-instrument-breakdown"
            }
        )
        let slide = UKFirstRunSlideView(
            page: .statistics,
            slide: catalogSlide,
            session: FestivalSession(factory: { throw FestivalAPIError.invalidResource }),
            scoreHistoryEntries: [],
            preview: nil,
            layout: { .standardPhone }
        )
        slide.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 667, height: 500))
        host.addSubview(slide)
        slide.apply(.init(
            arrangement: .stacked,
            footerArrangement: .inline,
            scrollMode: .body,
            stage: .init(x: 16, y: 8, width: 635, height: 100),
            narration: .init(x: 16, y: 116, width: 635, height: 300),
            footer: .init(x: 16, y: 400, width: 635, height: 66),
            leadingMargin: 16,
            trailingMargin: 16
        ))
        host.layoutIfNeeded()
        let stage = try #require(descendants(of: slide).first {
            $0.accessibilityIdentifier == "fst.first-run.stage"
        })
        let required = slide.demoMetrics.minimumHeight
        #expect(
            abs(stage.bounds.height - required) <= 0.5,
            Comment(rawValue: "stage \(stage.bounds.height), minimum \(slide.demoMetrics.minimumHeight), preferred \(slide.demoMetrics.preferredHeight)")
        )
    }

    @Test("AX5 body mode keeps the Statistics overview's first complete row")
    func overviewKeepsWholeRowAtAX5BodyWidth() throws {
        let catalogSlide = try #require(
            FirstRunCatalog.slides(for: .statistics).first {
                $0.id == "statistics-overview"
            }
        )
        let slide = UKFirstRunSlideView(
            page: .statistics, slide: catalogSlide,
            session: FestivalSession(factory: { throw FestivalAPIError.invalidResource }),
            scoreHistoryEntries: [], preview: nil, layout: { .standardPhone }
        )
        slide.traitOverrides.preferredContentSizeCategory =
            .accessibilityExtraExtraExtraLarge
        slide.traitOverrides.horizontalSizeClass = .regular
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 488, height: 760))
        container.addSubview(slide)
        slide.apply(.init(
            arrangement: .stacked,
            footerArrangement: .inline,
            scrollMode: .body,
            stage: .init(x: 16, y: 8, width: 456, height: 300),
            narration: .init(x: 16, y: 316, width: 456, height: 300),
            footer: .init(x: 16, y: 694, width: 456, height: 66),
            leadingMargin: 16,
            trailingMargin: 16
        ))
        container.layoutIfNeeded()
        let stage = try #require(descendants(of: slide).first {
            $0.accessibilityIdentifier == "fst.first-run.stage"
        })
        let tile = try #require(descendants(of: slide).first {
            $0.accessibilityIdentifier
                == "fst.first-run.demo.statistics-overview.tile.songs-played"
                && isShown($0, in: slide)
        })
        let frame = tile.convert(tile.bounds, to: stage)
        #expect(stage.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame))
        #expect(descendants(of: slide).contains {
            $0.accessibilityIdentifier == "fst.first-run.demo.statistics-overview"
                && $0.accessibilityElementsHidden
        })
        withExtendedLifetime(container) {}
    }

    @Test("Accessibility minima cover the first complete Statistics sample")
    func accessibilityMetricsCoverFirstSample() throws {
        for slideID in [
            "statistics-drill-down",
            "statistics-instrument-breakdown",
            "statistics-percentiles",
        ] {
            let preview = try #require(UKFirstRunStatisticsPreview(
                slideID: slideID, layout: { .standardPhone }
            ))
            preview.traitOverrides.preferredContentSizeCategory = .accessibilityExtraLarge
            host(preview, size: CGSize(width: 313, height: 1000))
            let prefix = "fst.first-run.demo.\(slideID)"
            let required: CGFloat
            if slideID == "statistics-percentiles" {
                let header = try #require(descendants(of: preview).first {
                    $0.accessibilityIdentifier == "\(prefix).header"
                })
                let first = try #require(descendants(of: preview).first {
                    $0.accessibilityIdentifier == "\(prefix).row.0"
                })
                let paintedHeader = header.convert(header.bounds, to: preview)
                let paintedRow = first.convert(first.bounds, to: preview)
                required = paintedRow.maxY - paintedHeader.minY
            } else {
                let firstTileID = slideID == "statistics-drill-down"
                    ? "played" : "songs-played"
                let first = try #require(descendants(of: preview).first {
                    $0.accessibilityIdentifier == "\(prefix).tile.\(firstTileID)"
                })
                let tile = first.convert(first.bounds, to: preview)
                var headerHeight: CGFloat = 0
                if slideID == "statistics-instrument-breakdown" {
                    let header = try #require(descendants(of: preview).first {
                        $0.accessibilityIdentifier == "\(prefix).header"
                    })
                    headerHeight = header.convert(header.bounds, to: preview).height + 12
                }
                required = headerHeight + tile.height
            }
            #expect(
                preview.firstRunDemoMetrics.minimumHeight + 0.5 >= required,
                "\(slideID) minimum covers its first complete sample"
            )
        }

        let topSongs = UKFirstRunTopSongsPreview(
            session: FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        )
        topSongs.traitOverrides.preferredContentSizeCategory = .accessibilityExtraLarge
        host(topSongs, size: CGSize(width: 313, height: 1000))
        let firstRow = try #require(descendants(of: topSongs).first {
            $0.accessibilityIdentifier
                == "fst.first-run.demo.statistics-top-songs.row.0"
        })
        #expect(
            topSongs.firstRunDemoMetrics.minimumHeight + 0.5
                >= firstRow.convert(firstRow.bounds, to: topSongs).height
        )
    }

    @Test("Accessibility XL keeps one whole Statistics sample at SE split size")
    func accessibilityXLKeepsFirstSampleAtSE() throws {
        for stage in [CGSize(width: 313, height: 241), CGSize(width: 635, height: 180)] {
            for (slideID, itemID) in [
                ("statistics-instrument-breakdown", "tile.songs-played"),
                ("statistics-percentiles", "row.0"),
            ] {
                let preview = try #require(UKFirstRunStatisticsPreview(
                    slideID: slideID, layout: { .standardPhone }
                ))
                preview.traitOverrides.preferredContentSizeCategory = .accessibilityExtraLarge
                host(preview, size: stage)
                #expect(descendants(of: preview).contains {
                    $0.accessibilityIdentifier
                        == "fst.first-run.demo.\(slideID).\(itemID)"
                        && isShown($0, in: preview)
                }, "\(slideID) keeps one complete sample at \(stage)")
            }
        }

        for stage in [CGSize(width: 313, height: 241), CGSize(width: 635, height: 180)] {
            let topSongs = UKFirstRunTopSongsPreview(
                session: FestivalSession(factory: { throw FestivalAPIError.invalidResource })
            )
            topSongs.traitOverrides.preferredContentSizeCategory = .accessibilityExtraLarge
            host(topSongs, size: stage)
            let row = try #require(descendants(of: topSongs).first {
                $0.accessibilityIdentifier
                    == "fst.first-run.demo.statistics-top-songs.row.0"
            })
            #expect(
                row.convert(row.bounds, to: topSongs).height <= stage.height + 0.5,
                "Top Songs fits one complete sample at \(stage)"
            )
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

    @Test(
        "Profile identity lessons use the production bar actions and stay hidden",
        arguments: [
            ("statistics-select-profile", "Select"),
            ("statistics-switch-profile", "Switch"),
        ]
    )
    func profileIdentitySpecimen(_ pair: (String, String)) throws {
        let specimen = try #require(
            UKFirstRunBarSpecimen(slideID: pair.0, layout: { .standardPhone })
        )
        host(specimen, size: CGSize(width: 313, height: 241))
        #expect(specimen.accessibilityElementsHidden)
        let circle = try #require(descendants(of: specimen).first {
            $0.accessibilityIdentifier == "fst.first-run.demo.\(pair.0).circle"
        })
        #expect(circle.bounds.width == circle.bounds.height)
        #expect(circle.accessibilityElementsHidden)
        if pair.1 == "Switch" {
            #expect(descendants(of: specimen).contains {
                $0.accessibilityIdentifier == "arrow.left.arrow.right"
            })
        }
    }

    @Test("Hosted instrument breakdown rotates on the 5 s clock with stable geometry and identity")
    func hostedInstrumentRotation() async throws {
        #expect(UKSettings.visibleInstruments().count > 1)
        let preview = try #require(UKFirstRunStatisticsPreview(
            slideID: "statistics-instrument-breakdown", layout: { .standardPhone }
        ))
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first
        let window = if let scene {
            UIWindow(windowScene: scene)
        } else {
            UIWindow(frame: CGRect(origin: .zero, size: CGSize(width: 472, height: 400)))
        }
        let defaults = UserDefaults.standard
        let reduceMotionKey = "fst.accessibility.reduceMotion"
        let savedReduceMotion = defaults.object(forKey: reduceMotionKey)
        defaults.set(false, forKey: reduceMotionKey)
        window.frame = CGRect(origin: .zero, size: CGSize(width: 472, height: 400))
        let controller = UIViewController()
        window.rootViewController = controller
        window.isHidden = false
        defer {
            preview.firstRunDemoSetActive(false, animated: false)
            window.isHidden = true
            if let savedReduceMotion {
                defaults.set(savedReduceMotion, forKey: reduceMotionKey)
            } else {
                defaults.removeObject(forKey: reduceMotionKey)
            }
        }
        controller.view.addSubview(preview)
        preview.frame = controller.view.bounds
        preview.firstRunDemoAvailableSizeDidChange(.init(
            size: CGSize(width: 472, height: 400), isSplit: false, reduceMotion: false
        ))
        controller.view.layoutIfNeeded()
        preview.firstRunDemoSetActive(true, animated: true)

        let prefix = "fst.first-run.demo.statistics-instrument-breakdown"
        let header = try #require(descendants(of: preview).first {
            $0.accessibilityIdentifier == "\(prefix).header"
        })
        let grid = try #require(descendants(of: preview).first {
            $0.accessibilityIdentifier == "\(prefix).canvas"
        })
        let initialValue = try #require(header.accessibilityValue)
        let initialHeight = grid.bounds.height
        let deadline = ContinuousClock.now + .seconds(7)
        while header.accessibilityValue == initialValue, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(header.accessibilityIdentifier == "\(prefix).header")
        #expect(header.accessibilityValue != initialValue)
        #expect(abs(grid.bounds.height - initialHeight) < 0.5)
        #expect(preview.accessibilityElementsHidden)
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
        holder.traitOverrides.horizontalSizeClass = .compact
        row.traitOverrides.horizontalSizeClass = .compact
        row.frame = holder.bounds
        row.translatesAutoresizingMaskIntoConstraints = true
        holder.addSubview(row)
        holder.updateTraitsIfNeeded()
        row.updateTraitsIfNeeded()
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

    @Test("Top Songs uses the shared production row height at the displayed width")
    func topSongsRowHeightParity() throws {
        let preview = UKFirstRunTopSongsPreview(
            session: FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        )
        preview.frame = CGRect(x: 0, y: 0, width: 375, height: 360)
        host(preview, size: preview.bounds.size)
        let card = try #require(descendants(of: preview).first {
            $0.accessibilityIdentifier
                == "fst.first-run.demo.statistics-top-songs.row.0"
        })
        let display = ScoreFormatting.percentileBucket(
            percentile: FirstRunStatisticsSamples.topSongPercentiles[0]
        ) ?? "Top 100%"
        let model = UKPercentileSongRowContent.Model(
            title: nil, subtitle: nil, albumArt: nil, percentile: display
        )
        let layout: UKPercentileSongRowContent.Layout =
            UKPercentileSongRowContent.inlineFits(
                width: preview.bounds.width, traits: preview.traitCollection
            ) ? .inline : .stacked
        let expected = UKPercentileSongRowContent.height(
            forWidth: preview.bounds.width, model: model,
            layout: layout, traits: preview.traitCollection
        )
        #expect(abs(card.bounds.height - expected) <= 0.5)
    }

    @Test("Top Songs artwork policy survives a horizontal pager swipe")
    func topSongsArtworkSurvivesSwipe() {
        let preview = UKFirstRunTopSongsPreview(
            session: FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        )
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 667))
        let controller = UIViewController()
        window.rootViewController = controller
        controller.view.addSubview(preview)
        window.makeKeyAndVisible()
        preview.frame = controller.view.bounds
        preview.firstRunDemoAvailableSizeDidChange(.init(
            size: CGSize(width: 375, height: 360),
            isSplit: false, reduceMotion: true
        ))
        preview.firstRunDemoSetActive(true, animated: false)
        controller.view.layoutIfNeeded()
        let before = preview.firstRunDemoAllowsArtwork
        preview.firstRunDemoPausePlayback(true)
        preview.firstRunDemoSetActive(false, animated: false)
        #expect(preview.firstRunDemoAllowsArtwork == before)
        window.isHidden = true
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
