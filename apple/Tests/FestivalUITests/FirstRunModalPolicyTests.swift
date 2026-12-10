#if os(iOS)
import FestivalCore
import FestivalDesign
import Foundation
import Testing
import UIKit
@testable import FestivalUI

/// Pure modal policy exercised by the iOS app-hosted unit-test target.
@Suite("FirstRun modal policy")
struct FirstRunModalPolicyTests {
    @Test func targetMatrixChoosesMeasuredLayouts() {
        let targets: [(width: Double, height: Double, leading: Double, trailing: Double, text: Double,
                       footer: Double, arrangement: FirstRunModalLayout.Arrangement, stage: Double)] = [
            (667, 331, 24, 24, 120, 110, .split, 241),
            (834, 375, 24, 24, 120, 110, .split, 285),
            (520, 664, 24, 24, 120, 110, .stacked, 402),
            (396, 588, 24, 0, 144, 106, .stacked, 306),
            (606, 402, 24, 0, 112, 110, .split, 312),
            (520, 584, 24, 24, 120, 110, .stacked, 322),
            (520, 545, 24, 24, 112, 110, .stacked, 291),
        ]
        for target in targets {
            let plan = FirstRunModalLayout.solve(.init(
                width: target.width, height: target.height,
                leadingMargin: target.leading, trailingMargin: target.trailing,
                stackedNarrationHeight: target.text, splitNarrationHeight: target.text,
                minimumNarrationLineHeight: 22, minimumDemoHeight: 180,
                preferredDemoHeight: 300, stackedFooterHeight: target.footer
            ))
            #expect(plan.arrangement == target.arrangement)
            #expect(abs(plan.stage.height - target.stage) < 1)
            #expect(plan.stage.x >= 0 && plan.stage.y >= 0)
            #expect(plan.footer.y + plan.footer.height <= target.height + 0.001)
        }
    }

    @MainActor
    @Suite("Player History first-run demos")
    struct FirstRunPlayerHistoryDemoTests {
        private func descendants(of view: UIView) -> [UIView] {
            view.subviews + view.subviews.flatMap(descendants(of:))
        }

        private func host(_ view: UIView, size: CGSize) -> UIWindow {
            let window = UIWindow(frame: CGRect(origin: .zero, size: size))
            window.backgroundColor = BrandUIColors.appBackground
            view.frame = CGRect(origin: .zero, size: size)
            window.addSubview(view)
            window.makeKeyAndVisible()
            view.layoutIfNeeded()
            return window
        }

        private var samples: [ScoreHistoryEntry] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "America/New_York")!
            let now = calendar.date(from: DateComponents(
                timeZone: calendar.timeZone, year: 2026, month: 10, day: 1, hour: 18
            ))!
            return FirstRunDemoPool.scoreHistoryDemo(now: now, calendar: calendar)
        }

        @Test func scoreHistoryFixtureUsesLocalNoonAndCalendarDayOffsets() throws {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "America/New_York")!
            let now = calendar.date(from: DateComponents(
                year: 2026, month: 11, day: 2, hour: 9
            ))!
            let entries = FirstRunDemoPool.scoreHistoryDemo(now: now, calendar: calendar)
            #expect(entries.count == 5)
            #expect(entries.map(\.newScore) == [486_500, 412_300, 347_100, 289_600, 218_400])
            #expect(entries.map(\.accuracy) == [1_000_000, 990_000, 970_000, 950_000, 880_000])
            #expect(entries.map(\.isFullCombo) == [true, false, false, false, false])
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.dateFormat = "MMM d, yyyy"
            #expect(entries.compactMap(\.displayDate).map { formatter.string(from: $0) }
                == ["Nov 2, 2026", "Oct 26, 2026", "Oct 12, 2026", "Sep 28, 2026", "Sep 7, 2026"])

            let offsets = [0, 7, 21, 35, 56]
            for (entry, offset) in zip(entries, offsets) {
                let date = try #require(entry.displayDate)
                #expect(calendar.component(.hour, from: date) == 12)
                let noon = calendar.date(
                    bySettingHour: 12, minute: 0, second: 0, of: now
                )!
                let expected = calendar.date(byAdding: .day, value: -offset, to: noon)
                #expect(calendar.isDate(date, inSameDayAs: try #require(expected)))
            }
        }

        @Test func debugDateAnchorIsLocalNoonAndTheCatalogCopyCanBeOverridden() {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
            let anchor = FirstRunDemoPool.scoreHistoryDemoAnchor(
                environment: ["FST_DEBUG_FIRST_RUN_DATE": "2026-10-01"],
                now: Date(timeIntervalSince1970: 0), calendar: calendar
            )
            #expect(calendar.component(.year, from: anchor) == 2026)
            #expect(calendar.component(.month, from: anchor) == 10)
            #expect(calendar.component(.day, from: anchor) == 1)
            #expect(calendar.component(.hour, from: anchor) == 12)

            let original = "Tap Sort to change."
            #expect(
                FirstRunCopy.touch(slideID: "playerhistory-sort", catalogue: original)
                    == "Tap Sort to reorder by date, score, accuracy, or season — ascending or descending."
            )
            #expect(FirstRunCopy.touch(slideID: "songs-sort", catalogue: original) == original)
        }

        @Test func scoreListFitAdmitsWholeRowsAndUsesTheOpacityOnlySingleRow() {
            let heights = Array(repeating: CGFloat(48), count: 5)
            let expected: [(CGFloat, FirstRunScoreListFit)] = [
                (48, .rows(count: 1, opacityOnly: true)),
                (59, .rows(count: 1, opacityOnly: true)),
                (60, .rows(count: 1, opacityOnly: false)),
                (111, .rows(count: 1, opacityOnly: false)),
                (112, .rows(count: 2, opacityOnly: false)),
                (163, .rows(count: 2, opacityOnly: false)),
                (164, .rows(count: 3, opacityOnly: false)),
                (215, .rows(count: 3, opacityOnly: false)),
                (216, .rows(count: 4, opacityOnly: false)),
                (267, .rows(count: 4, opacityOnly: false)),
                (268, .rows(count: 5, opacityOnly: false)),
            ]
            for (height, fit) in expected {
                #expect(
                    FirstRunScoreListFit.solve(
                        heights: heights, stageHeight: height, allowsCompact: true
                    ) == fit
                )
            }
            #expect(
                FirstRunScoreListFit.solve(
                    heights: [60, 76, 91], stageHeight: 32, allowsCompact: true
                ) == .compact
            )
        }

        @Test func scoreListDemoDrawsFiveWholeCanonicalRowsAndNoAccessibilityDescendants() {
            let demo = UKFirstRunScoreListDemo(entries: samples)
            let size = CGSize(width: 360, height: 268)
            let window = host(demo, size: size)
            demo.firstRunDemoAvailableSizeDidChange(.init(
                size: size, isSplit: true, reduceMotion: false
            ))
            demo.layoutIfNeeded()
            #expect(demo.entranceItems.count == 5)
            #expect(demo.accessibilityElementsHidden)
            #expect(demo.accessibilityIdentifier == "fst.first-run.demo.playerhistory-score-list.canvas")
            for (index, row) in demo.entranceItems.enumerated() {
                #expect(row.frame.minX >= 0 && row.frame.maxX <= size.width)
                #expect(row.frame.minY >= 0 && row.frame.maxY <= size.height - 12)
                #expect(
                    row.accessibilityIdentifier
                        == "fst.first-run.demo.playerhistory-score-list.row.\(index)"
                )
                #expect(abs(row.frame.height - 48) < 0.5)
                if index > 0 {
                    #expect(abs(row.frame.minY - demo.entranceItems[index - 1].frame.maxY - 4) < 0.5)
                }
            }
            withExtendedLifetime(window) {}
        }

        @Test func scoreListDemoFitsFourRowsInTheSELandscapeSplit() {
            let demo = UKFirstRunScoreListDemo(entries: samples)
            let size = CGSize(width: 313, height: 241)
            let window = host(demo, size: size)
            demo.firstRunDemoAvailableSizeDidChange(.init(
                size: size, isSplit: true, reduceMotion: false
            ))
            #expect(demo.entranceItems.count == 4)
            #expect(demo.entranceItems.last!.frame.maxY <= size.height - 12)
            withExtendedLifetime(window) {}
        }

        @Test func scoreListFCBadgeUsesTheSharedStrokeToken() throws {
            let demo = UKFirstRunScoreListDemo(entries: samples)
            let window = host(demo, size: CGSize(width: 360, height: 268))
            let badge = try #require(
                descendants(of: demo).compactMap { $0 as? UKAccuracyBadgeView }.first
            )
            let outline = try #require(
                Mirror(reflecting: badge).children
                    .first { $0.label == "outline" }?.value as? CAShapeLayer
            )
            #expect(outline.strokeColor == BrandUIColors.goldStroke.cgColor)
            withExtendedLifetime(window) {}
        }

        @Test func sortConfigurationWindowAndPressPolicyMatchTheWeb() {
            let configuration = FirstRunSortDemoConfiguration.playerHistory
            #expect(configuration.modes.map(\.label) == ["Date", "Score", "Accuracy", "Season"])
            #expect(configuration.initialModeID == PlayerScoreHistorySort.defaultMode.rawValue)
            #expect(configuration.initialAscending == PlayerScoreHistorySort.defaultAscending)
            #expect(
                configuration.visibleModes(selectedID: "season", count: 2).map(\.label)
                    == ["Accuracy", "Season"]
            )
            #expect(
                configuration.visibleModes(selectedID: "season", count: 3).map(\.label)
                    == ["Score", "Accuracy", "Season"]
            )
            #expect(
                configuration.rungs.map(\.id) == ["R1", "R2", "R3", "R4", "R5", "R6"]
            )
            #expect(configuration.rungs.map(\.modeCount) == [4, 4, 3, 2, 1, 1])
            #expect(FirstRunDemoPress.commits(horizontal: 12, vertical: 0))
            #expect(FirstRunDemoPress.commits(horizontal: 9, vertical: 7))
            #expect(!FirstRunDemoPress.commits(horizontal: 12, vertical: 1))
            #expect(FirstRunMotion.secondGroupSeconds == 0.3)
        }

        @Test func sortDemoChoosesMeasuredRungsWithoutReversingModeCount() throws {
            let expected: [(CGSize, String)] = [
                (CGSize(width: 472, height: 402), "R1"),
                (CGSize(width: 472, height: 322), "R2"),
                (CGSize(width: 472, height: 291), "R3"),
                (CGSize(width: 294, height: 312), "R3"),
                (CGSize(width: 313, height: 241), "R4"),
                (CGSize(width: 313, height: 186), "R5"),
                (CGSize(width: 313, height: 120), "R6"),
            ]
            for (size, rung) in expected {
                let demo = UKFirstRunSortDemo(configuration: .playerHistory)
                demo.traitOverrides.preferredContentSizeCategory = .large
                let window = host(demo, size: size)
                demo.firstRunDemoAvailableSizeDidChange(.init(
                    size: size, isSplit: size.width < 472, reduceMotion: false
                ))
                let measurements = FirstRunSortDemoConfiguration.playerHistory.rungs.map {
                    "\($0.id)=\(UKFirstRunSortDemo.measuredRungHeight($0, width: size.width, traits: demo.traitCollection))"
                }
                #expect(
                    demo.currentRung == rung,
                    "\(size): \(demo.currentRung); \(measurements.joined(separator: ", "))"
                )
                let compositionWidth = try #require(demo.subviews.first?.frame.width)
                #expect(abs(compositionWidth - size.width) < 0.5)
                withExtendedLifetime(window) {}
            }
        }

        @Test func sortDemoStateIsLocalAndSurvivesASelectedSeasonReflow() async throws {
            let demo = UKFirstRunSortDemo(configuration: .playerHistory)
            let roomy = CGSize(width: 472, height: 402)
            let window = host(demo, size: roomy)
            demo.firstRunDemoAvailableSizeDidChange(.init(
                size: roomy, isSplit: false, reduceMotion: false
            ))
            let rows = descendants(of: demo).compactMap { $0 as? UKRadioRow }
            let season = try #require(rows.first {
                $0.accessibilityIdentifier == "fst.first-run.demo.playerhistory-sort.mode.season"
            })
            season.sendActions(for: .touchUpInside)
            #expect(season.isSelected)

            let ascending = try #require(
                descendants(of: demo).compactMap { $0 as? UIButton }.first {
                    $0.accessibilityIdentifier
                        == "fst.first-run.demo.playerhistory-sort.direction.ascending"
                }
            )
            ascending.sendActions(for: .touchUpInside)
            await flushMainQueue()

            let narrow = CGSize(width: 313, height: 241)
            demo.frame.size = narrow
            window.frame.size = narrow
            demo.firstRunDemoAvailableSizeDidChange(.init(
                size: narrow, isSplit: true, reduceMotion: false
            ))
            demo.layoutIfNeeded()
            let reflowed = descendants(of: demo).compactMap { $0 as? UKRadioRow }
            #expect(
                reflowed.map(\.accessibilityIdentifier).compactMap { $0 }.contains(
                    "fst.first-run.demo.playerhistory-sort.mode.season"
                )
            )
            #expect(reflowed.filter(\.isSelected).count == 1)
            let selected = try #require(reflowed.first { $0.isSelected })
            #expect(selected.accessibilityIdentifier?.hasSuffix(".season") == true)
            let copiedDirection = descendants(of: demo).first {
                $0.accessibilityIdentifier == "fst.first-run.demo.playerhistory-sort.direction.copy"
            }
            #expect(
                copiedDirection?.accessibilityLabel
                    == "Sort Direction, Ascending (oldest first, low–high)"
            )
        }

        @Test func sortDemoExposesNamedSelectedControlsWithFullTargets() throws {
            let demo = UKFirstRunSortDemo(configuration: .playerHistory)
            let size = CGSize(width: 472, height: 402)
            let window = host(demo, size: size)
            demo.firstRunDemoAvailableSizeDidChange(.init(
                size: size, isSplit: false, reduceMotion: false
            ))
            let rows = descendants(of: demo).compactMap { $0 as? UKRadioRow }
            #expect(rows.count == 4)
            #expect(rows.filter(\.isSelected).count == 1)
            let score = try #require(rows.first {
                $0.accessibilityIdentifier?.hasSuffix(".score") == true
            })
            #expect(score.isSelected)
            for row in rows {
                let frame = row.convert(row.bounds, to: window)
                #expect(frame.height >= 44)
                #expect(frame.width >= 44)
                let last = row.accessibilityIdentifier?.split(separator: ".").last.map(String.init)
                #expect(row.accessibilityLabel == last?.capitalized)
            }
            let directions = descendants(of: demo).compactMap { $0 as? UIButton }.filter {
                $0.accessibilityIdentifier?.contains(".direction.") == true
            }
            #expect(directions.count == 2)
            #expect(directions.filter { $0.accessibilityTraits.contains(.selected) }.count == 1)
            for button in directions {
                let frame = button.convert(button.bounds, to: window)
                #expect(frame.width >= 44)
                #expect(frame.height >= 36)
                #expect(
                    button.point(
                        inside: CGPoint(x: button.bounds.midX, y: button.bounds.maxY + 3),
                        with: nil
                    )
                )
            }
            let directionFrames = directions
                .map { $0.convert($0.bounds, to: window) }
                .sorted { $0.minX < $1.minX }
            #expect(directionFrames[0].maxX <= directionFrames[1].minX)
            withExtendedLifetime(window) {}
        }

        @Test func sortDemoAtAX5UsesAStackedDirectionWithoutShrinkingText() throws {
            let demo = UKFirstRunSortDemo(configuration: .playerHistory)
            demo.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            let size = CGSize(width: 313, height: 420)
            let window = host(demo, size: size)
            demo.firstRunDemoAvailableSizeDidChange(.init(
                size: size, isSplit: true, reduceMotion: false
            ))
            let labels = descendants(of: demo).compactMap { $0 as? UILabel }
            #expect(labels.allSatisfy { !$0.adjustsFontSizeToFitWidth })
            let rows = descendants(of: demo).compactMap { $0 as? UKRadioRow }
            #expect(rows.allSatisfy { $0.frame.height >= 44 })
            let directionCopy = try #require(descendants(of: demo).first {
                $0.accessibilityIdentifier == "fst.first-run.demo.playerhistory-sort.direction.copy"
            })
            let arrows = descendants(of: demo).compactMap { $0 as? UIButton }.filter {
                $0.accessibilityIdentifier?.contains(".direction.") == true
            }
            let copyFrame = directionCopy.convert(directionCopy.bounds, to: demo)
            let arrowFrames = arrows.map { $0.convert($0.bounds, to: demo) }
            #expect(copyFrame.maxY < arrowFrames.map(\.minY).min()!)
            for view in [directionCopy] + arrows {
                let frame = view.convert(view.bounds, to: demo)
                #expect(frame.minX >= demo.bounds.minX)
                #expect(frame.maxX <= demo.bounds.maxX)
            }
            withExtendedLifetime(window) {}
        }

        @Test func sortModeSelectionKeepsTheAX3CompositionHeightStable() throws {
            let demo = UKFirstRunSortDemo(configuration: .playerHistory)
            demo.traitOverrides.preferredContentSizeCategory = .accessibilityMedium
            let size = CGSize(width: 472, height: 700)
            let window = host(demo, size: size)
            demo.firstRunDemoAvailableSizeDidChange(.init(
                size: size, isSplit: false, reduceMotion: false
            ))
            let before = try #require(demo.subviews.first?.frame.height)
            let rows = descendants(of: demo).compactMap { $0 as? UKRadioRow }
            for row in rows where !row.isSelected {
                row.sendActions(for: .touchUpInside)
            }
            demo.layoutIfNeeded()
            let after = try #require(demo.subviews.first?.frame.height)
            #expect(abs(after - before) < 0.5)
            #expect(rows.filter(\.isSelected).count == 1)
            withExtendedLifetime(window) {}
        }

        private func flushMainQueue() async {
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
        }
    }

    @Test func measuredFallbackKeepsNarrationReachable() {
        let narration = FirstRunModalLayout.solve(.init(
            width: 348, height: 300, leadingMargin: 16, trailingMargin: 16,
            stackedNarrationHeight: 300, splitNarrationHeight: 300,
            minimumNarrationLineHeight: 24, minimumDemoHeight: 180,
            preferredDemoHeight: 300, stackedFooterHeight: 106
        ))
        #expect(narration.scrollMode == .narration)
        #expect(narration.stage.height == 180)

        let body = FirstRunModalLayout.solve(.init(
            width: 320, height: 180, leadingMargin: 16, trailingMargin: 16,
            stackedNarrationHeight: 300, splitNarrationHeight: 300,
            minimumNarrationLineHeight: 24, minimumDemoHeight: 180,
            preferredDemoHeight: 300, stackedFooterHeight: 106
        ))
        #expect(body.scrollMode == .body)

        let single = FirstRunModalLayout.solve(.init(
            width: 390, height: 300, leadingMargin: 16, trailingMargin: 16,
            stackedNarrationHeight: 300, splitNarrationHeight: 300,
            minimumNarrationLineHeight: 24, minimumDemoHeight: 180,
            preferredDemoHeight: 300, stackedFooterHeight: 108,
            inlineFooterHeight: 104, singleSlide: true
        ))
        #expect(single.footerArrangement == .single)
    }

    @Test func splitExpandsToTheMeasuredDemoMinimumOrStacks() {
        let expanded = FirstRunModalLayout.solve(.init(
            width: 667, height: 331, leadingMargin: 24, trailingMargin: 24,
            stackedNarrationHeight: 120, splitNarrationHeight: 120,
            minimumNarrationLineHeight: 22, minimumDemoHeight: 180,
            minimumDemoWidth: 320, preferredDemoHeight: 268,
            stackedFooterHeight: 110
        ))
        #expect(expanded.arrangement == .split)
        #expect(expanded.stage.width >= 320)
        #expect(expanded.narration.width >= 220)

        let stacked = FirstRunModalLayout.solve(.init(
            width: 590, height: 450, leadingMargin: 24, trailingMargin: 24,
            stackedNarrationHeight: 100, splitNarrationHeight: 100,
            minimumNarrationLineHeight: 22, minimumDemoHeight: 180,
            minimumDemoWidth: 500, preferredDemoHeight: 268,
            stackedFooterHeight: 110
        ))
        #expect(stacked.arrangement == .stacked)
    }

    @Test func sizingAndFitMathMatchTheWebReference() {
        let form = FirstRunModalSizing.regular(
            windowWidth: 834, windowHeight: 1_210, safeWidth: 834, safeHeight: 1_210,
            navigationBarHeight: 56, narrationHeight: 120, preferredDemoHeight: 300
        )
        #expect(form.width == 520 && form.height == 720)
        #expect(FirstRunModalSizing.compactDetent(maximum: 600, needed: 500) == 516)
        #expect(FirstRunModalSizing.compactDetent(maximum: 600, needed: 626) == 600)
        let rect = FirstRunDemoFit.fittedRect(
            availableWidth: 240, availableHeight: 180,
            designWidth: 480, designHeight: 240
        )
        #expect(rect.x == 0 && rect.y == 30 && rect.width == 240 && rect.height == 120)
    }

    @Test func motionAndStateDropBusyInput() {
        #expect(FirstRunMotion.exitSeconds == 0.2)
        #expect(FirstRunMotion.entranceSeconds == 0.4)
        #expect(FirstRunMotion.swipeThreshold == 50)
        #expect(FirstRunMotion.dotSeconds == 0.2)
        #expect(FirstRunMotion.activeDotScale == 1.25)
        #expect(FirstRunMotion.presentationSeconds == 0.3)
        var state = FirstRunCarouselState(count: 3)
        let openingRequest = state.request(1)
        let opened = state.finishOpening()
        let accepted = state.request(1)
        let busyRequest = state.request(2)
        let committed = state.commitFade()
        let reversal = state.request(0)
        let cancelled = state.cancelFade()
        #expect(!openingRequest && opened && accepted && !busyRequest)
        #expect(committed == 1 && reversal && cancelled && state.index == 1)

        var single = FirstRunCarouselState(count: 1)
        let openedSingle = single.finishOpening()
        let lastPageForward = single.request(1)
        #expect(openedSingle && !lastPageForward)

        var closing = FirstRunCarouselState(count: 2)
        let closingOpened = closing.finishOpening()
        let closingRequested = closing.request(1)
        let closeDuringFade = closing.dismiss()
        #expect(closingOpened && closingRequested && closeDuringFade)
        #expect(closing.index == 0 && closing.phase == .dismissing)
    }

    @Test func orientationOverrideNeedsTheExactDebugValue() {
        #expect(OrientationPolicy.debugAll(in: ["FST_DEBUG_ORIENTATIONS": "all"]))
        #expect(!OrientationPolicy.debugAll(in: ["FST_DEBUG_ORIENTATIONS": "ALL"]))
        #expect(OrientationPolicy.supported(
            declared: .portrait, hasHinge: false, debugAll: true
        ) == .all)
        #expect(OrientationPolicy.supported(
            declared: .portrait, hasHinge: false, debugAll: false
        ) == .portrait)
    }
}
#endif
