import Foundation
import Testing
#if os(iOS)
import UIKit
#endif
@testable import FestivalCore
@testable import FestivalUI

@Suite("FirstRunSongInfoDemoPolicy")
@MainActor
struct FirstRunSongInfoDemoPolicyTests {
    @Test(arguments: [-12, 14])
    func chartFixturesUseLocalNoonAcrossTimeZones(hours: Int) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: hours * 3_600))
        let now = try #require(
            ISO8601DateFormatter().date(from: "2026-10-01T18:00:00\(hours >= 0 ? "+" : "-")\(String(format: "%02d:00", abs(hours)))")
        )
        let entries = FirstRunDemoPool.chartHistory(now: now, calendar: calendar)
        #expect(entries.map(\.newScore) == [218_400, 347_100, 486_500])
        #expect(entries.map { $0.accuracy } == [620_000, 780_000, 1_000_000])
        for entry in entries {
            let date = try #require(entry.displayDate)
            #expect(calendar.component(.hour, from: date) == 12)
        }
        #expect(entries.map { calendar.component(.day, from: $0.displayDate!) } == [29, 30, 1])
    }

    @Test("Every instrument has a distinct chart fixture and Lead stays byte-identical")
    func allInstrumentChartFixtures() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let lead = FirstRunDemoPool.chartHistory(now: now, calendar: calendar)
        #expect(
            FirstRunDemoPool.chartHistory(
                for: .lead, now: now, calendar: calendar
            ) == lead
        )
        let fixtures = Instrument.allCases.map {
            FirstRunDemoPool.chartHistory(for: $0, now: now, calendar: calendar)
        }
        #expect(fixtures.count == 9)
        #expect(fixtures.allSatisfy { $0.count == 3 })
        #expect(Set(fixtures.map { $0.map(\.newScore) }).count == 9)
        #expect(zip(Instrument.allCases, fixtures).allSatisfy { instrument, entries in
            entries.allSatisfy { $0.instrument == instrument.rawValue }
        })
    }

    @Test("Score-list fixture freezes five production rows in newest-first order")
    func scoreListFixture() {
        let entries = FirstRunDemoPool.scoreHistoryDemo(now: Date())
        #expect(entries.map(\.newScore) == [486_500, 412_300, 347_100, 289_600, 218_400])
        #expect(entries.first?.isFullCombo == true)
        #expect(entries.dropFirst().allSatisfy { $0.isFullCombo == false })
    }

    #if os(iOS)
    @Test("Capsule pulse fills the bounds and keeps a half-height radius")
    func capsuleShape() {
        let wide = ShopPulseShape.capsuleFill.geometry(in: CGSize(width: 255, height: 72))
        #expect(wide.frame == CGRect(x: 0, y: 0, width: 255, height: 72))
        #expect(wide.cornerRadius == 36 && wide.borderWidth == 0)
        let tall = ShopPulseShape.capsuleFill.geometry(in: CGSize(width: 120, height: 150))
        #expect(tall.cornerRadius == 60)
    }

    @Test("The three Shop lessons use the production bar action and stay hidden")
    func specimenHosting() throws {
        for id in [
            "songinfo-shop-button",
            "songinfo-new-in-shop",
            "songinfo-leaving-tomorrow",
        ] {
            let specimen = try #require(
                UKFirstRunBarSpecimen(slideID: id, layout: { .standardPhone })
            )
            specimen.frame = CGRect(x: 0, y: 0, width: 313, height: 241)
            specimen.firstRunDemoAvailableSizeDidChange(.init(
                size: specimen.bounds.size, isSplit: true, reduceMotion: true
            ))
            specimen.layoutIfNeeded()
            #expect(specimen.accessibilityElementsHidden)
            #expect(specimen.accessibilityIdentifier == "fst.first-run.demo.\(id)")
            #expect(specimen.firstRunDemoMetrics.fit == .reflow)
            #expect(specimen.firstRunDemoMetrics.minimumHeight == 56)
            #expect(specimen.firstRunDemoMetrics.preferredHeight == 68)
            #expect(descendants(of: specimen).compactMap { $0 as? UIToolbar }.isEmpty)
            let circle = try #require(descendants(of: specimen).first {
                $0.accessibilityIdentifier == "fst.first-run.demo.\(id).circle"
            })
            #expect(circle is UKShopBreathingGlyphView)
            #expect(circle.accessibilityElementsHidden)
            #expect(abs(circle.bounds.width - 68) <= 0.5)
            specimen.firstRunDemoAvailableSizeDidChange(.init(
                size: CGSize(width: 313, height: 180), isSplit: true, reduceMotion: true
            ))
            specimen.layoutIfNeeded()
            #expect(abs(circle.bounds.width - 56) <= 0.5)
        }
    }

    @Test("Song Info Shop badges stay synchronized on ShopPulseClock across slide transitions")
    func shopBadgesShareSynchronizedPulseClockAcrossSlides() throws {
        let scene = try #require(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let root = UIViewController()
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        let ids = [
            "songinfo-shop-button",
            "songinfo-new-in-shop",
            "songinfo-leaving-tomorrow",
        ]
        let specimens = try ids.map { id -> UKFirstRunBarSpecimen in
            let specimen = try #require(
                UKFirstRunBarSpecimen(slideID: id, layout: { .standardPhone })
            )
            specimen.frame = CGRect(x: 0, y: 0, width: 313, height: 241)
            root.view.addSubview(specimen)
            specimen.layoutIfNeeded()
            return specimen
        }

        // Navigating between slides must not freeze or reset mounted badges.
        specimens[0].firstRunDemoSetActive(true, animated: true)
        specimens[1].firstRunDemoSetActive(false, animated: true)
        specimens[2].firstRunDemoSetActive(false, animated: true)
        specimens[0].firstRunDemoSetActive(false, animated: true)
        specimens[1].firstRunDemoSetActive(true, animated: true)

        func pulseAnimation(in root: UIView) -> CAAnimation? {
            func find(in layer: CALayer) -> CAAnimation? {
                if let animation = layer.animation(forKey: "pulse") { return animation }
                for sub in layer.sublayers ?? [] {
                    if let hit = find(in: sub) { return hit }
                }
                return nil
            }
            return find(in: root.layer)
        }

        let glyphs = try specimens.map { specimen in
            try #require(
                descendants(of: specimen).compactMap { $0 as? UKShopBreathingGlyphView }.first
            )
        }
        #expect(glyphs.allSatisfy { $0.allowsMotion })

        if !UKAccessibility.reduceMotion && !DebugAnimationOverride.stillBackground
            && scene.activationState == .foregroundActive {
            let animations = try specimens.map { try #require(pulseAnimation(in: $0)) }
            for animation in animations {
                #expect(animation.duration == ShopStatusTone.period)
            }
            let reference = animations[0].beginTime
            for animation in animations.dropFirst() {
                let phaseDelta = abs((animation.beginTime - reference)
                    .remainder(dividingBy: ShopStatusTone.period))
                #expect(phaseDelta <= DecorationFrameClock.frameDuration + 0.002)
            }
        }
    }

    @Test("Score and leaderboard cards fill the measured stage without partial rows")
    func scoreCardFit() throws {
        for id in ["songinfo-view-all", "songinfo-top-scores"] {
            let preview = try #require(UKFirstRunSongScoresPreview(slideID: id))
            preview.frame = CGRect(x: 0, y: 0, width: 360, height: 285)
            preview.firstRunDemoAvailableSizeDidChange(.init(
                size: preview.bounds.size, isSplit: true, reduceMotion: true
            ))
            preview.layoutIfNeeded()
            let card = descendants(of: preview).first {
                $0.accessibilityIdentifier == "fst.first-run.demo.\(id).card"
            }
            #expect(card != nil)
            #expect(card?.frame.maxY ?? 1_000 <= preview.bounds.maxY)
            #expect(card?.frame.minY ?? -1 >= preview.bounds.minY)
            #expect(card?.frame.width == preview.bounds.width)
            if let card = card as? UKGroupSectionView {
                #expect(abs(card.frame.height - card.fittedHeight(at: preview.bounds.width)) <= 0.5)
                #expect(card.surfaceTopFade == nil)
            }
        }
    }

    @Test("Grouped rows settle unhidden fitting heights after visibility changes")
    func groupSectionMeasuresRowsWithoutCommittedHidingConstraints() {
        for mounted in [false, true] {
            let card = UKGroupSectionView(rows: .flush(separatorInset: 14))
            card.translatesAutoresizingMaskIntoConstraints = true
            let rows = (0..<3).map { index in
                let row = UKLabel(
                    "Row \(index + 1) keeps its complete AX5 score-history content",
                    style: .title2, lines: 0
                )
                row.traitOverrides.preferredContentSizeCategory =
                    .accessibilityExtraExtraExtraLarge
                row.updateTraitsIfNeeded()
                return row
            }
            card.setRows(rows)
            card.frame = CGRect(x: 0, y: 0, width: 456, height: 1_000)
            let window = mounted
                ? UIWindow(frame: CGRect(x: 0, y: 0, width: 956, height: 1_200))
                : nil
            if let window {
                window.addSubview(card)
                window.makeKeyAndVisible()
            }
            defer {
                card.removeFromSuperview()
                window?.isHidden = true
            }

            func layout() {
                if let window {
                    window.layoutIfNeeded()
                } else {
                    card.layoutIfNeeded()
                }
            }

            card.setVisibleRowCount(2)
            layout()
            let settledTwoRows = card.fittedHeight(at: 456)
            card.setVisibleRowCount(1)
            layout()
            card.setVisibleRowCount(2)
            let immediatelyAfterReveal = card.fittedHeight(at: 456)

            #expect(
                abs(immediatelyAfterReveal - settledTwoRows) <= 0.5,
                "\(mounted ? "mounted" : "detached") card measured \(immediatelyAfterReveal) instead of \(settledTwoRows)"
            )
        }
    }

    @Test("AX5 score demos reject a clipped second row and fit two complete rows")
    func scoreDemosUseFullRowsForAX5StageFit() throws {
        let host = UIViewController()
        host.traitOverrides.preferredContentSizeCategory =
            .accessibilityExtraExtraExtraLarge
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 956, height: 1_200))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        for slideID in ["songinfo-view-all", "songinfo-top-scores"] {
            let preview = try #require(UKFirstRunSongScoresPreview(slideID: slideID))
            host.view.addSubview(preview)
            defer { preview.removeFromSuperview() }
            preview.frame = CGRect(x: 0, y: 0, width: 456, height: 1_000)
            preview.updateTraitsIfNeeded()
            preview.firstRunDemoAvailableSizeDidChange(.init(
                size: preview.bounds.size, isSplit: false, reduceMotion: true
            ))
            window.layoutIfNeeded()

            let card = try #require(descendants(of: preview).compactMap {
                $0 as? UKGroupSectionView
            }.first)
            card.setVisibleRowCount(2)
            card.layoutIfNeeded()
            let twoRows = card.fittedHeight(at: 456)
            let fullRowHeights = descendants(of: card).filter {
                $0.accessibilityIdentifier?.hasPrefix(
                    "fst.first-run.demo.\(slideID).row."
                ) == true && !$0.isHidden
            }.prefix(2).map { row in
                UKSelfSizing.fittingHeight(of: row, width: 456)
            }
            card.setVisibleRowCount(1)
            card.layoutIfNeeded()
            let oneRow = card.fittedHeight(at: 456)
            card.setVisibleRowCount(2)
            let staleTwoRows = card.fittedHeight(at: 456)
            #expect(
                abs(staleTwoRows - twoRows) <= 0.5,
                "\(slideID) stale row height \(staleTwoRows) instead of \(twoRows)"
            )
            card.setVisibleRowCount(1)
            card.layoutIfNeeded()

            let heading = descendants(of: preview).first {
                $0.accessibilityIdentifier
                    == "fst.first-run.demo.songinfo-top-scores.heading"
            }
            let headingHeight = heading.map {
                UKSelfSizing.fittingHeight(of: $0, width: 456)
            } ?? 0
            let headingGap: CGFloat = heading == nil ? 0 : 8
            let oneBodyRow = headingHeight + headingGap + oneRow
            let twoBodyRows = headingHeight + headingGap + twoRows
            let staleBodyRows = headingHeight + headingGap + staleTwoRows
            let clippedCandidate = staleBodyRows < twoBodyRows
                ? staleBodyRows + (twoBodyRows - staleBodyRows) / 2
                : oneBodyRow + (twoBodyRows - oneBodyRow) / 2
            #expect(clippedCandidate > oneBodyRow && clippedCandidate < twoBodyRows)

            preview.frame.size.height = oneBodyRow
            preview.firstRunDemoAvailableSizeDidChange(.init(
                size: preview.bounds.size, isSplit: false, reduceMotion: true
            ))
            window.layoutIfNeeded()
            #expect(
                descendants(of: card).filter {
                    $0.accessibilityIdentifier?.hasPrefix(
                        "fst.first-run.demo.\(slideID).row."
                    ) == true && !$0.isHidden
                }.count == 1
            )

            preview.frame.size.height = clippedCandidate
            preview.firstRunDemoAvailableSizeDidChange(.init(
                size: preview.bounds.size, isSplit: false, reduceMotion: true
            ))
            let visibleAtClippedCandidate = descendants(of: card).filter {
                $0.accessibilityIdentifier?.hasPrefix(
                    "fst.first-run.demo.\(slideID).row."
                ) == true && !$0.isHidden
            }
            #expect(
                visibleAtClippedCandidate.count == 1,
                "\(slideID) admitted \(visibleAtClippedCandidate.count) rows at \(clippedCandidate) pt; one needs \(oneBodyRow) and two need \(twoBodyRows)"
            )
            window.layoutIfNeeded()

            preview.frame.size.height = twoBodyRows + 0.5
            preview.firstRunDemoAvailableSizeDidChange(.init(
                size: preview.bounds.size, isSplit: false, reduceMotion: true
            ))
            let visibleForTwoRows = descendants(of: card).filter {
                $0.accessibilityIdentifier?.hasPrefix(
                    "fst.first-run.demo.\(slideID).row."
                ) == true && !$0.isHidden
            }
            #expect(visibleForTwoRows.count == 2, "\(slideID) fits exactly two complete rows")
            window.layoutIfNeeded()
            for (index, row) in visibleForTwoRows.enumerated() {
                #expect(
                    row.bounds.height + 0.5 >= fullRowHeights[index],
                    "\(slideID) row \(index) height \(row.bounds.height) is below \(fullRowHeights[index])"
                )
                for label in descendants(of: row).compactMap({ $0 as? UILabel })
                    where !label.isHidden && !(label.text ?? "").isEmpty {
                    #expect(
                        label.bounds.height >= ceil(label.font.lineHeight) - 1,
                        "\(slideID) row \(index) clipped \(label.text ?? "") at \(label.bounds.height) pt"
                    )
                }
            }
            preview.removeFromSuperview()
        }
    }

    @Test("AX5 body mode keeps one whole Song Info row and its action")
    func scoreCardsKeepCompactSampleAtAX5BodyWidth() throws {
        for (slideID, rowID, actionID) in [
            (
                "songinfo-view-all",
                "fst.first-run.demo.songinfo-view-all.row.0",
                "fst.first-run.demo.songinfo-view-all.cta"
            ),
            (
                "songinfo-top-scores",
                "fst.first-run.demo.songinfo-top-scores.row.1",
                "fst.first-run.demo.songinfo-top-scores.view-all"
            ),
        ] {
            let mounted = try ax5BodyStage(slideID: slideID)
            for identifier in [rowID, actionID] {
                let item = try #require(descendants(of: mounted.slide).first {
                    $0.accessibilityIdentifier == identifier && !$0.isHidden
                })
                let frame = item.convert(item.bounds, to: mounted.stage)
                #expect(
                    mounted.stage.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame),
                    "\(slideID) keeps \(identifier) whole"
                )
            }
            #expect(descendants(of: mounted.slide).contains {
                $0.accessibilityIdentifier == "fst.first-run.demo.\(slideID)"
                    && $0.accessibilityElementsHidden
            })
            withExtendedLifetime(mounted.host) {}
        }
    }

    @Test("Score and leaderboard rows keep every visible label whole at XXXL in a split")
    func scoreRowsKeepWholeLabelsAtXXXL() throws {
        let host = UIViewController()
        host.traitOverrides.preferredContentSizeCategory = .large
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 667, height: 375))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        for id in ["songinfo-view-all", "songinfo-top-scores"] {
            for width in [CGFloat(330), 260] {
                host.traitOverrides.preferredContentSizeCategory = .large
                host.updateTraitsIfNeeded()
                let preview = try #require(UKFirstRunSongScoresPreview(slideID: id))
                host.view.addSubview(preview)
                defer { preview.removeFromSuperview() }
                preview.frame = CGRect(x: 0, y: 0, width: width, height: 300)
                preview.updateTraitsIfNeeded()
                preview.firstRunDemoAvailableSizeDidChange(.init(
                    size: preview.bounds.size, isSplit: true, reduceMotion: true
                ))
                preview.layoutIfNeeded()
                host.traitOverrides.preferredContentSizeCategory = .extraExtraExtraLarge
                host.updateTraitsIfNeeded()
                preview.updateTraitsIfNeeded()
                preview.layoutIfNeeded()

                let visibleRows = descendants(of: preview).filter {
                    $0.accessibilityIdentifier?.hasPrefix(
                        "fst.first-run.demo.\(id).row."
                    ) == true && !$0.isHidden
                }
                try #require(!visibleRows.isEmpty, "\(id) has a visible whole row at \(width)")
                for row in visibleRows {
                    row.layoutIfNeeded()
                    for label in descendants(of: row).compactMap({ $0 as? UILabel })
                        where !label.isHidden && !(label.text ?? "").isEmpty {
                        #expect(
                            label.bounds.width + 0.5 >= label.intrinsicContentSize.width,
                            "\(id) at \(width): \(label.text ?? "") needs \(label.intrinsicContentSize.width), gets \(label.bounds.width)"
                        )
                    }
                }
                preview.removeFromSuperview()
            }
        }
    }

    @Test("AX5 score demos budget one complete whole-row sample for body overflow")
    func scoreRowsPublishAX5BodyBudget() throws {
        let host = UIViewController()
        host.traitOverrides.preferredContentSizeCategory =
            .accessibilityExtraExtraExtraLarge
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 956, height: 440))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        for id in ["songinfo-view-all", "songinfo-top-scores"] {
            let preview = try #require(UKFirstRunSongScoresPreview(slideID: id))
            host.view.addSubview(preview)
            defer { preview.removeFromSuperview() }
            preview.updateTraitsIfNeeded()
            let metrics = preview.firstRunDemoMetrics
            #expect(
                metrics.minimumHeight > 300,
                "\(id) publishes its AX5 sample beyond the split stage: \(metrics)"
            )
            let size = CGSize(width: metrics.minimumWidth, height: metrics.minimumHeight)
            preview.frame = CGRect(origin: .zero, size: size)
            preview.firstRunDemoAvailableSizeDidChange(.init(
                size: size, isSplit: false, reduceMotion: true
            ))
            preview.layoutIfNeeded()
            let card = try #require(descendants(of: preview).first {
                $0.accessibilityIdentifier == "fst.first-run.demo.\(id).card"
            })
            #expect(preview.bounds.insetBy(dx: -0.5, dy: -0.5).contains(card.frame))
            preview.removeFromSuperview()
        }
    }

    @Test("Bar selection measures its compact legend and complete detail row")
    func barSelectionMeasuredChrome() throws {
        let preview = try #require(UKFirstRunSongChartPreview(slideID: "songinfo-bar-select"))
        preview.frame = CGRect(x: 0, y: 0, width: 360, height: 260)
        preview.firstRunDemoAvailableSizeDidChange(.init(
            size: preview.bounds.size, isSplit: true, reduceMotion: true
        ))
        preview.layoutIfNeeded()

        #expect(preview.firstRunDemoMetrics.minimumWidth == 360)
        let legend = try #require(descendants(of: preview).first {
            $0.accessibilityIdentifier == "fst.first-run.demo.songinfo-bar-select.legend"
        })
        let detail = try #require(descendants(of: preview).first {
            $0.accessibilityIdentifier == "fst.first-run.demo.songinfo-bar-select.detail"
        })
        let chart = try #require(descendants(of: preview).compactMap {
            $0 as? UKScoreHistoryChartView
        }.first)
        let layout = UKScoreHistoryChartView.demoLayout(
            rows: FirstRunDemoPool.chartHistory(now: Date()), size: preview.bounds.size,
            traits: preview.traitCollection, includesDetail: true
        )
        let unselectedLayout = UKScoreHistoryChartView.demoLayout(
            rows: FirstRunDemoPool.chartHistory(now: Date()), size: preview.bounds.size,
            traits: preview.traitCollection
        )
        #expect(
            layout.legendHeight > 0 && layout.legendHeight <= 40,
            "legendHeight=\(layout.legendHeight)"
        )
        #expect(unselectedLayout.legendHeight > layout.legendHeight)
        #expect(layout.detailHeight >= 48)
        #expect(preview.firstRunDemoMetrics.minimumHeight <= preview.bounds.height)
        for view in [legend, detail] {
            let frame = preview.convert(view.bounds, from: view)
            #expect(preview.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame))
        }
        let entry = try #require(FirstRunDemoPool.chartHistory(now: Date()).last)
        let row = UKScoreHistoryRowView(
            entry: entry, isBest: false, seasonColumn: false, currentSeason: nil,
            grouped: false, scoreTemplate: nil, traits: preview.traitCollection
        )
        row.frame = CGRect(x: 0, y: 0, width: 332, height: layout.detailHeight)
        row.layoutIfNeeded()
        if let date = descendants(of: row).compactMap({ $0 as? UILabel }).first(where: {
            $0.text?.contains(",") == true
        }) {
            #expect(
                date.bounds.width + 0.5 >= date.sizeThatFits(
                    CGSize(
                        width: CGFloat.greatestFiniteMagnitude,
                        height: CGFloat.greatestFiniteMagnitude
                    )
                ).width
            )
        }
        #expect(chart.bounds.height <= preview.bounds.height)
    }

    @Test("SE landscape keeps bar selection in the split layout at default and XXXL text")
    func barSelectionFitsSELandscapeSplit() throws {
        for category in [
            UIContentSizeCategory.large, .extraExtraExtraLarge,
        ] {
            let preview = try #require(
                UKFirstRunSongChartPreview(slideID: "songinfo-bar-select")
            )
            preview.traitOverrides.preferredContentSizeCategory = category
            preview.updateTraitsIfNeeded()
            let metrics = preview.firstRunDemoMetrics
            let plan = FirstRunModalLayout.solve(.init(
                width: 667, height: 297, leadingMargin: 24, trailingMargin: 24,
                stackedNarrationHeight: 120, splitNarrationHeight: 120,
                narrowSplitNarrationHeight: 120,
                minimumNarrationLineHeight: 22,
                minimumDemoHeight: Double(metrics.minimumHeight),
                minimumDemoWidth: Double(metrics.minimumWidth),
                preferredDemoHeight: Double(metrics.preferredHeight),
                stackedFooterHeight: 110
            ))

            #expect(metrics.minimumHeight <= 207, "\(category): \(metrics.minimumHeight)")
            #expect(plan.arrangement == .split, "\(category) stays split")
            #expect(plan.scrollMode != .body, "\(category) keeps the complete split demo")
            #expect(plan.stage.height >= Double(metrics.minimumHeight))
            #expect(plan.stage.width == Double(metrics.minimumWidth))

            preview.frame = CGRect(
                x: plan.stage.x, y: 0,
                width: plan.stage.width, height: plan.stage.height
            )
            preview.firstRunDemoAvailableSizeDidChange(.init(
                size: preview.bounds.size, isSplit: true, reduceMotion: false
            ))
            preview.layoutIfNeeded()
            for identifier in [
                "fst.first-run.demo.songinfo-bar-select.legend",
                "fst.first-run.demo.songinfo-bar-select.detail",
                "fst.first-run.demo.songinfo-bar-select.chart",
            ] {
                let view = try #require(descendants(of: preview).first {
                    $0.accessibilityIdentifier == identifier
                })
                let frame = preview.convert(view.bounds, from: view)
                #expect(
                    preview.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame),
                    "\(category) contains \(identifier)"
                )
            }
            let legend = try #require(descendants(of: preview).first {
                $0.accessibilityIdentifier == "fst.first-run.demo.songinfo-bar-select.legend"
            })
            for label in descendants(of: legend).compactMap({ $0 as? UILabel }) {
                let frame = legend.convert(label.bounds, from: label)
                #expect(legend.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame))
                #expect(label.bounds.width > 0 && label.bounds.height > 0)
            }
        }
    }

    @Test("AX5 folded Duo charts fit complete headings, legend and card content")
    func ax5FoldedDuoSongInfoChartsStayReadable() throws {
        for slideID in ["songinfo-chart", "songinfo-bar-select"] {
            for width in [CGFloat(340), 360] {
                let preview = try #require(
                    UKFirstRunSongChartPreview(slideID: slideID)
                )
                preview.traitOverrides.preferredContentSizeCategory =
                    .accessibilityExtraExtraExtraLarge
                preview.updateTraitsIfNeeded()
                let cardFrame = preview.subviews.first?.frame
                let subviews = preview.subviews
                let bodyHeight = try #require(
                    preview.firstRunDemoBodyHeight(width: width)
                )
                let repeatedHeight = preview.firstRunDemoBodyHeight(width: width)
                #expect(bodyHeight.isFinite && bodyHeight > 0)
                #expect(
                    repeatedHeight == bodyHeight,
                    "\(slideID) at \(width) body measurement is repeatable"
                )
                #expect(preview.subviews == subviews)
                #expect(preview.subviews.first?.frame == cardFrame)

                preview.frame = CGRect(
                    x: 0, y: 0, width: width, height: bodyHeight
                )
                preview.firstRunDemoAvailableSizeDidChange(.init(
                    size: preview.bounds.size, isSplit: false, reduceMotion: true
                ))
                preview.layoutIfNeeded()
                preview.setNeedsLayout()
                preview.layoutIfNeeded()

                let layout = UKScoreHistoryChartView.demoLayout(
                    rows: FirstRunDemoPool.chartHistory(now: Date()),
                    size: preview.bounds.size, traits: preview.traitCollection,
                    includesDetail: slideID == "songinfo-bar-select"
                )
                #expect(layout.titles == .heading)
                let plot = try #require(descendants(of: preview).compactMap {
                    $0 as? UKScoreHistoryPlotView
                }.first)
                plot.layoutIfNeeded()
                #expect(abs(plot.axisFont.pointSize - layout.axisFont.pointSize) < 0.01)
                #expect(plot.plotRect.width >= 96)
                #expect(plot.plotRect.width >= plot.bounds.width * 0.45 - 0.5)

                let visible = FirstRunDemoPool.chartHistory(now: Date())
                    .suffix(layout.visibleCount)
                    .map { SongScoreHistoryChartMath.dateLabel($0) }
                let widths = visible.map {
                    UKHistoryChartViewport.labelWidth($0, font: layout.axisFont)
                }
                let centres = visible.indices.map {
                    plot.windowDomain.x($0, in: plot.plotRect)
                }
                let fitted = HistoryChartWindow.dateLabelLefts(
                    centres: centres, widths: widths, in: plot.bounds, gap: 6
                )
                let labels = fitted.enumerated().compactMap { index, left in
                    left.map { ($0, widths[index]) }
                }
                for index in labels.indices where index > 0 {
                    let previousRight = labels[index - 1].0 + labels[index - 1].1 + 6
                    #expect(previousRight <= labels[index].0 + 0.5)
                }

                let card = try #require(descendants(of: preview).first {
                    $0.accessibilityIdentifier
                        == "fst.first-run.demo.\(slideID).card"
                } as? UKGroupSectionView)
                #expect(
                    bodyHeight + 0.5 >= card.fittedHeight(at: width),
                    "\(slideID) at \(width) publishes \(bodyHeight), card needs \(card.fittedHeight(at: width))"
                )

                let heading = try #require(descendants(of: preview).first {
                    $0.accessibilityIdentifier
                        == "fst.first-run.demo.\(slideID).heading"
                })
                let headingLabels = descendants(of: heading).compactMap {
                    $0 as? UILabel
                }
                let headingStack = try #require(heading as? UIStackView)
                #expect(
                    Set(headingLabels.compactMap(\.text))
                        == Set(["Score", "Accuracy"])
                )
                for label in headingLabels {
                    #expect(
                        label.numberOfLines
                            == (headingStack.axis == .horizontal ? 1 : 0)
                    )
                    let frame = heading.convert(label.bounds, from: label)
                    #expect(
                        frame.maxX <= heading.bounds.maxX + 0.5,
                        "\(slideID) at \(width) clips \(label.text ?? "") heading"
                    )
                    #expect(
                        frame.minX >= heading.bounds.minX - 0.5
                            && frame.minY >= heading.bounds.minY - 0.5
                            && frame.maxY <= heading.bounds.maxY + 0.5
                    )
                    #expect(
                        label.bounds.width + 0.5
                            >= label.intrinsicContentSize.width
                    )
                    #expect(
                        label.bounds.height + 0.5
                            >= label.intrinsicContentSize.height
                    )
                }

                let legend = try #require(descendants(of: preview).first {
                    $0.accessibilityIdentifier
                        == "fst.first-run.demo.\(slideID).legend"
                })
                let legendLabels = descendants(of: legend).compactMap {
                    $0 as? UILabel
                }
                #expect(
                    Set(legendLabels.compactMap(\.text))
                        == Set(["Accuracy", "Accuracy (FC)", "Score"])
                )
                for label in legendLabels {
                    let frame = card.convert(label.bounds, from: label)
                    #expect(
                        frame.minX >= card.bounds.minX - 0.5
                            && frame.maxX <= card.bounds.maxX + 0.5,
                        "\(slideID) at \(width) clips \(label.text ?? "") horizontally"
                    )
                    #expect(
                        frame.minY >= card.bounds.minY - 0.5
                            && frame.maxY <= card.bounds.maxY + 0.5,
                        "\(slideID) at \(width) clips \(label.text ?? "") vertically"
                    )
                    #expect(
                        label.bounds.width + 0.5
                            >= label.intrinsicContentSize.width
                    )
                    #expect(
                        label.bounds.height + 0.5
                            >= label.intrinsicContentSize.height
                    )
                }

                for identifier in [
                    "fst.first-run.demo.\(slideID).card",
                    "fst.first-run.demo.\(slideID).legend",
                    "fst.first-run.demo.\(slideID).chart",
                ] {
                    let view = try #require(descendants(of: preview).first {
                        $0.accessibilityIdentifier == identifier
                    })
                    let frame = preview.convert(view.bounds, from: view)
                    #expect(
                        preview.bounds.insetBy(dx: -0.5, dy: -0.5)
                            .contains(frame)
                    )
                }
            }
        }
    }

    @Test("Folded Duo XXXL detail keeps the complete date without truncation")
    func narrowXXXLDetailUsesCompleteMediumDate() throws {
        let preview = try #require(UKFirstRunSongChartPreview(slideID: "songinfo-bar-select"))
        preview.traitOverrides.preferredContentSizeCategory = .extraExtraExtraLarge
        preview.updateTraitsIfNeeded()
        let height = try #require(preview.firstRunDemoBodyHeight(width: 340))
        preview.frame = CGRect(x: 0, y: 0, width: 340, height: height)
        preview.firstRunDemoAvailableSizeDidChange(.init(
            size: preview.bounds.size, isSplit: false, reduceMotion: true
        ))
        preview.layoutIfNeeded()
        preview.setNeedsLayout()
        preview.layoutIfNeeded()

        let row = try #require(descendants(of: preview).compactMap {
            $0 as? UKScoreHistoryRowView
        }.first)
        let entries = FirstRunDemoPool.chartHistory(now: Date())
        let selected = try #require(entries.last)
        let mediumDate = try #require(selected.displayDate).formatted(
            .dateTime.month(.abbreviated).day().year()
        )
        let chartDate = SongScoreHistoryChartMath.dateLabel(selected)
        let date = try #require(descendants(of: row).compactMap { $0 as? UILabel }.first {
            $0.text == mediumDate || $0.text == chartDate
        })
        #expect(!(date.text?.contains("…") ?? false))
        if row.demoUsesReflow { #expect(date.numberOfLines == 0) }
        let needed = date.sizeThatFits(
            CGSize(
                width: CGFloat.greatestFiniteMagnitude,
                height: CGFloat.greatestFiniteMagnitude
            )
        )
        #expect(date.bounds.width + 0.5 >= needed.width)

        let reflow = UKScoreHistoryRowView.demoDatePresentation(
            entries: entries, width: 252, scoreTemplate: nil,
            traits: preview.traitCollection
        )
        #expect(reflow.reflows)
        #expect(reflow.dateStyle == .medium)
        let rowFrame = row.convert(row.bounds, to: preview)
        #expect(preview.bounds.insetBy(dx: -0.5, dy: -0.5).contains(rowFrame))
    }

    @Test("AX5 bar selection keeps every legend label whole in the body scroll")
    func barSelectionAXLegendFits() throws {
        let preview = try #require(UKFirstRunSongChartPreview(slideID: "songinfo-bar-select"))
        preview.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        preview.updateTraitsIfNeeded()
        preview.frame = CGRect(x: 0, y: 0, width: 635, height: 600)
        preview.firstRunDemoAvailableSizeDidChange(.init(
            size: preview.bounds.size, isSplit: false, reduceMotion: true
        ))
        preview.layoutIfNeeded()

        let legend = try #require(descendants(of: preview).first {
            $0.accessibilityIdentifier == "fst.first-run.demo.songinfo-bar-select.legend"
        })
        let labels = descendants(of: legend).compactMap { $0 as? UILabel }
        #expect(labels.count == 3)
        for label in labels {
            let frame = legend.convert(label.bounds, from: label)
            #expect(legend.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame))
        }
        let verticalPositions = Set(labels.map {
            Int(round(legend.convert($0.bounds, from: $0).minY))
        })
        #expect(verticalPositions.count == 3, "positions=\(verticalPositions)")
        #expect(!preview.accessibilityElementsHidden)
    }

    @Test("Bar Select is tap-driven, adjustable, and leaves pager swipes unclaimed")
    func barSelectionIsInteractiveAndSwipeSafe() throws {
        let preview = try #require(
            UKFirstRunSongChartPreview(slideID: "songinfo-bar-select")
        )
        preview.frame = CGRect(x: 0, y: 0, width: 360, height: 300)
        preview.firstRunDemoAvailableSizeDidChange(.init(
            size: preview.bounds.size, isSplit: true, reduceMotion: true
        ))
        preview.layoutIfNeeded()

        #expect(preview.firstRunDemoMetrics.interactive)
        #expect(!preview.firstRunDemoClaimsHorizontalPan(
            at: CGPoint(x: preview.bounds.midX, y: preview.bounds.midY)
        ))
        let adjustable = try #require(descendants(of: preview).first {
            $0.accessibilityIdentifier
                == "fst.first-run.demo.songinfo-bar-select.adjustable"
        })
        #expect(adjustable.accessibilityTraits.contains(.adjustable))
        let plot = try #require(descendants(of: preview).compactMap {
            $0 as? UKScoreHistoryPlotView
        }.first)
        #expect(plot.isUserInteractionEnabled)
        #expect(plot.gestureRecognizers?.compactMap {
            $0 as? UISwipeGestureRecognizer
        }.allSatisfy { !$0.isEnabled } == true)

        plot.onSelect?(1)
        #expect(preview.firstRunDemoPlaybackStoppedByUser)
        #expect(adjustable.accessibilityValue?.contains("score") == true)
        #expect(adjustable.accessibilityValue?.lowercased().contains("season") == true)
        #expect(adjustable.accessibilityValue?.contains("accuracy") == true)
        adjustable.accessibilityIncrement()
        #expect(adjustable.accessibilityValue?.contains("486,500") == true)

        let inert = try #require(
            UKFirstRunSongChartPreview(slideID: "songinfo-chart")
        )
        inert.frame = preview.frame
        inert.firstRunDemoAvailableSizeDidChange(.init(
            size: inert.bounds.size, isSplit: true, reduceMotion: true
        ))
        #expect(inert.isUserInteractionEnabled)
        #expect(inert.firstRunDemoMetrics.interactive)
        #expect(!inert.accessibilityElementsHidden)
        #expect(!inert.firstRunDemoClaimsHorizontalPan(
            at: CGPoint(x: inert.bounds.midX, y: inert.bounds.midY)
        ))
    }

    @Test("Song Info selector exposes all instruments, updates the plot and keeps VoiceOver state")
    func chartSelectorInteractionAndAccessibility() throws {
        let preview = try #require(
            UKFirstRunSongChartPreview(slideID: "songinfo-chart")
        )
        preview.frame = CGRect(x: 0, y: 0, width: 760, height: 300)
        preview.firstRunDemoAvailableSizeDidChange(.init(
            size: preview.bounds.size, isSplit: false, reduceMotion: true
        ))
        preview.layoutIfNeeded()

        let buttons = descendants(of: preview).compactMap {
            $0 as? UKInstrumentCircleButton
        }
        #expect(Set(buttons.map(\.instrument)) == Set(Instrument.allCases))
        for button in buttons {
            #expect(button.accessibilityLabel == button.instrument.label)
            #expect(button.accessibilityTraits.contains(.button))
            #expect(button.bounds.width >= 44 && button.bounds.height >= 44)
            #expect(
                button.accessibilityIdentifier
                    == "fst.first-run.demo.songinfo-chart.\(button.instrument.rawValue)"
            )
        }
        let drums = try #require(buttons.first { $0.instrument == .drums })
        drums.sendActions(for: .touchUpInside)
        #expect(preview.firstRunDemoSelectedInstrument == .drums)
        #expect(drums.accessibilityTraits.contains(.selected))
        #expect(buttons.filter {
            $0 !== drums && $0.accessibilityTraits.contains(.selected)
        }.isEmpty)
        let chart = try #require(descendants(of: preview).compactMap {
            $0 as? UKScoreHistoryChartView
        }.first)
        #expect(chart.accessibilityElementsHidden)
    }

    @Test("Song Info selector follows the compact, full and AX5 fit ladder")
    func chartSelectorFitLadder() throws {
        for (size, expected) in [
            (CGSize(width: 332, height: 180), CGFloat(44)),
            (CGSize(width: 390, height: 300), CGFloat(64)),
        ] {
            let preview = try #require(
                UKFirstRunSongChartPreview(slideID: "songinfo-chart")
            )
            preview.frame = CGRect(origin: .zero, size: size)
            preview.firstRunDemoAvailableSizeDidChange(.init(
                size: size, isSplit: true, reduceMotion: true
            ))
            preview.layoutIfNeeded()
            let button = try #require(descendants(of: preview).compactMap {
                $0 as? UKInstrumentCircleButton
            }.first)
            #expect(abs(button.bounds.width - expected) <= 0.5)
            #expect(button.bounds.height >= 44)
            #expect(preview.bounds.insetBy(dx: -0.5, dy: -0.5).contains(
                preview.convert(button.bounds, from: button)
            ))
        }

        let ax5 = try #require(
            UKFirstRunSongChartPreview(slideID: "songinfo-chart")
        )
        ax5.traitOverrides.preferredContentSizeCategory =
            .accessibilityExtraExtraExtraLarge
        ax5.updateTraitsIfNeeded()
        let bodyHeight = try #require(ax5.firstRunDemoBodyHeight(width: 332))
        let chartHeight = UKScoreHistoryChartView.demoLayout(
            rows: FirstRunDemoPool.chartHistory(for: .lead, now: Date()),
            size: CGSize(width: 332, height: 0),
            traits: ax5.traitCollection
        ).minimumHeight
        #expect(bodyHeight + 0.5 >= chartHeight + 54)
        ax5.frame = CGRect(x: 0, y: 0, width: 332, height: bodyHeight)
        ax5.firstRunDemoAvailableSizeDidChange(.init(
            size: ax5.bounds.size, isSplit: false, reduceMotion: true
        ))
        ax5.layoutIfNeeded()
        let axButton = try #require(descendants(of: ax5).compactMap {
            $0 as? UKInstrumentCircleButton
        }.first)
        #expect(abs(axButton.bounds.width - 44) <= 0.5)
        #expect(ax5.bounds.insetBy(dx: -0.5, dy: -0.5).contains(
            ax5.convert(axButton.bounds, from: axButton)
        ))
    }

    @Test("Paths exposes live Instrument, Difficulty and scoped View menus")
    func pathsHosting() {
        let preview = UKFirstRunPathsPreview(layout: { .standardPhone })
        preview.frame = CGRect(x: 0, y: 0, width: 313, height: 241)
        preview.firstRunDemoAvailableSizeDidChange(.init(
            size: preview.bounds.size, isSplit: true, reduceMotion: false
        ))
        preview.layoutIfNeeded()
        #expect(preview.firstRunDemoMetrics.interactive)
        let all = descendants(of: preview)
        let instrument = all.first {
            $0.accessibilityIdentifier == "fst.first-run.demo.songinfo-paths.instrument"
        }
        let difficulty = all.first {
            $0.accessibilityIdentifier == "fst.first-run.demo.songinfo-paths.difficulty"
        }
        let display = all.first {
            $0.accessibilityIdentifier == "fst.first-run.demo.songinfo-paths.display"
        } as? UIButton
        let chart = all.first {
            $0.accessibilityIdentifier == "fst.first-run.demo.songinfo-paths.chart"
        }
        #expect(instrument?.accessibilityTraits.contains(.button) == true)
        #expect(difficulty?.accessibilityTraits.contains(.button) == true)
        #expect(display?.accessibilityTraits.contains(.button) == true)
        #expect(chart?.accessibilityTraits.contains(.image) == true)
        #expect(instrument?.bounds.width ?? 0 >= 44 && instrument?.bounds.height ?? 0 >= 44)
        #expect(difficulty?.bounds.width ?? 0 >= 44 && difficulty?.bounds.height ?? 0 >= 44)
        #expect(display?.bounds.width ?? 0 >= 44 && display?.bounds.height ?? 0 >= 44)
        #expect(display?.menu?.children.compactMap {
            ($0 as? UIAction)?.title
        } == ["Image", "Text"])
        #expect(all.allSatisfy { !($0.accessibilityIdentifier?.hasPrefix("fst.paths.") == true) })
    }

    @Test("Paths manually switches Image to fitted Text cards at SE 3 width")
    func pathsSwitchesToFittedTextCards() throws {
        let preview = UKFirstRunPathsPreview(layout: { .standardPhone })
        preview.frame = CGRect(x: 0, y: 0, width: 375, height: 360)
        preview.firstRunDemoAvailableSizeDidChange(.init(
            size: preview.bounds.size, isSplit: false, reduceMotion: true
        ))
        preview.layoutIfNeeded()

        func mode(_ title: String) throws -> UIButton {
            let button = try #require(descendants(of: preview).first {
                $0.accessibilityIdentifier
                    == "fst.first-run.demo.songinfo-paths.display"
            } as? UIButton)
            let action = try #require(button.menu?.children.compactMap {
                $0 as? UIAction
            }.first { $0.title == title })
            action.performWithSender(nil, target: nil)
            preview.layoutIfNeeded()
            return button
        }

        _ = try mode("Text")
        let chart = try #require(descendants(of: preview).first {
            $0.accessibilityIdentifier == "fst.first-run.demo.songinfo-paths.chart"
        })
        let cards = descendants(of: preview).compactMap {
            $0 as? UKPathActivationCardView
        }.filter { !$0.isHidden }
        #expect(!cards.isEmpty)
        #expect(!chart.isAccessibilityElement)
        for card in cards {
            #expect(chart.bounds.insetBy(dx: -0.5, dy: -0.5).contains(
                card.convert(card.bounds, to: chart)
            ))
            #expect(card.accessibilityTraits.contains(.staticText))
        }

        _ = try mode("Image")
        let restored = try #require(descendants(of: preview).first {
            $0.accessibilityIdentifier == "fst.first-run.demo.songinfo-paths.chart"
        })
        #expect(restored.isAccessibilityElement)
        let cardsAfterImage = descendants(of: preview).compactMap {
            $0 as? UKPathActivationCardView
        }
        #expect(cardsAfterImage.allSatisfy { $0.isHidden })
    }

    @Test("AX5 body mode keeps all Paths menus and a complete first staff")
    func pathsKeepsCompactStaffAtAX5BodyWidth() throws {
        let mounted = try ax5BodyStage(slideID: "songinfo-paths")
        let instrument = try #require(descendants(of: mounted.slide).first {
            $0.accessibilityIdentifier
                == "fst.first-run.demo.songinfo-paths.instrument"
        })
        let difficulty = try #require(descendants(of: mounted.slide).first {
            $0.accessibilityIdentifier
                == "fst.first-run.demo.songinfo-paths.difficulty"
        })
        let chart = try #require(descendants(of: mounted.slide).first {
            $0.accessibilityIdentifier
                == "fst.first-run.demo.songinfo-paths.chart"
        })
        let display = try #require(descendants(of: mounted.slide).first {
            $0.accessibilityIdentifier
                == "fst.first-run.demo.songinfo-paths.display"
        })
        for item in [instrument, difficulty, display, chart] {
            let frame = item.convert(item.bounds, to: mounted.stage)
            #expect(mounted.stage.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame))
        }
        #expect(instrument.bounds.width >= 44 && instrument.bounds.height >= 44)
        #expect(difficulty.bounds.width >= 44 && difficulty.bounds.height >= 44)
        #expect(display.bounds.width >= 44 && display.bounds.height >= 44)
        #expect(chart.bounds.height >= 104)
        #expect(instrument.accessibilityTraits.contains(.button))
        #expect(difficulty.accessibilityTraits.contains(.button))
        #expect(display.accessibilityTraits.contains(.button))
        #expect(chart.accessibilityTraits.contains(.image))
        withExtendedLifetime(mounted.host) {}
    }

    @Test("Paths keeps the old sample through fade-out and commits the latest choice")
    func pathsCommitAfterFadeOut() async throws {
        let preview = UKFirstRunPathsPreview(layout: { .standardPhone })
        preview.frame = CGRect(x: 0, y: 0, width: 313, height: 241)
        preview.firstRunDemoAvailableSizeDidChange(.init(
            size: preview.bounds.size, isSplit: true, reduceMotion: false
        ))
        preview.firstRunDemoSetActive(true, animated: true)
        preview.layoutIfNeeded()
        let chart = try #require(descendants(of: preview).first {
            $0.accessibilityIdentifier == "fst.first-run.demo.songinfo-paths.chart"
        })
        #expect(chart.accessibilityValue == "Lead, Expert")

        let shouldFade = !UKAccessibility.reduceMotion
            && !UKAccessibility.cardIsOpaque
            && !DebugAnimationOverride.stillBackground
        preview.choose(instrument: .bass, difficulty: .medium)
        if shouldFade {
            #expect(chart.accessibilityValue == "Lead, Expert")
        }
        preview.choose(instrument: .drums, difficulty: .hard)
        if shouldFade {
            #expect(chart.accessibilityValue == "Lead, Expert")
        }
        for _ in 0..<80 where chart.accessibilityValue != "Drums, Hard" {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(chart.accessibilityValue == "Drums, Hard")
    }

    private func descendants(of view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap(descendants)
    }

    private func ax5BodyStage(
        slideID: String
    ) throws -> (host: UIView, slide: UKFirstRunSlideView, stage: UIView) {
        let definition = try #require(
            FirstRunCatalog.slides(for: .songInfo).first { $0.id == slideID }
        )
        let slide = UKFirstRunSlideView(
            page: .songInfo, slide: definition,
            session: FestivalSession(factory: { throw FestivalAPIError.invalidResource }),
            scoreHistoryEntries: [], preview: nil, layout: { .standardPhone }
        )
        slide.traitOverrides.preferredContentSizeCategory =
            .accessibilityExtraExtraExtraLarge
        slide.traitOverrides.horizontalSizeClass = .regular
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 488, height: 760))
        host.addSubview(slide)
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
        host.layoutIfNeeded()
        let stage = try #require(descendants(of: slide).first {
            $0.accessibilityIdentifier == "fst.first-run.stage"
        })
        #expect(abs(stage.bounds.width - 456) <= 0.5)
        return (host, slide, stage)
    }
    #endif
}

