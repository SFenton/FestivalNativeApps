#if os(iOS)
import FestivalCore
import Foundation
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("UIKit first-run Rivals demos")
struct FirstRunRivalDemosUITests {
    private final class Starts: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var value: Int { lock.withLock { count } }
        func increment() { lock.withLock { count += 1 } }
    }

    private func sessionWithoutReads(_ starts: Starts) -> FestivalSession {
        FestivalSession(factory: { [starts] in
            starts.increment()
            throw FestivalAPIError.invalidResource
        })
    }

    private func descendants(in view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants(in: $0) }
    }

    private func identified(_ identifier: String, in view: UIView) throws -> UIView {
        try #require(descendants(in: view).first { $0.accessibilityIdentifier == identifier })
    }

    @Test("Rivals demos publish reflow metrics, canonical rows and stable IDs")
    func stageContractAndIds() throws {
        let starts = Starts()
        let demos: [any UKFirstRunDemoHosting] = [
            UKFirstRunRivalGroupsPreview(),
            UKFirstRunRivalInstrumentsPreview(),
            UKFirstRunRivalsDetailPreview(session: sessionWithoutReads(starts)),
        ]
        for (index, hosting) in demos.enumerated() {
            let demo = hosting as! UIView
            demo.frame = CGRect(
                x: 0, y: 0, width: index == 1 ? 472 : 360,
                height: index == 1 ? 402 : 300
            )
            hosting.firstRunDemoAvailableSizeDidChange(
                .init(size: demo.bounds.size, isSplit: false, reduceMotion: true)
            )
            hosting.firstRunDemoSetActive(true, animated: false)
            demo.layoutIfNeeded()
            #expect(hosting.firstRunDemoMetrics.fit == .reflow)
            #expect(hosting.firstRunDemoMetrics.minimumWidth == 240)
            #expect(demo.accessibilityElementsHidden)
        }
        #expect(starts.value == 0)
    }

    @Test("Overview uses whole canonical Above and Below groups")
    func overviewFitIsVisible() throws {
        let demo = UKFirstRunRivalGroupsPreview()
        demo.frame = CGRect(x: 0, y: 0, width: 472, height: 402)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: false, reduceMotion: true)
        )
        demo.layoutIfNeeded()
        let above = try identified("fst.first-run.demo.rivals-overview.above.card", in: demo)
        let below = try identified("fst.first-run.demo.rivals-overview.below.card", in: demo)
        _ = try identified("fst.first-run.demo.rivals-overview.above.row.0", in: demo)
        #expect(descendants(in: above).contains { $0 is UKRivalRowView })
        #expect(descendants(in: below).contains { $0 is UKRivalRowView })
        let labels = descendants(in: above).compactMap { ($0 as? UILabel)?.text }
        #expect(labels.contains("66 Ahead"))
        #expect(labels.contains("82 Behind"))
        try assertInsideStage([above, below], demo: demo)
    }

    @Test("Per-instrument rows keep canonical chevrons and whole cards")
    func instrumentsFitIsVisible() throws {
        let demo = UKFirstRunRivalInstrumentsPreview()
        demo.frame = CGRect(x: 0, y: 0, width: 472, height: 402)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: false, reduceMotion: true)
        )
        demo.layoutIfNeeded()
        let lead = try identified(
            "fst.first-run.demo.rivals-instruments.section.0.card", in: demo
        )
        _ = try identified(
            "fst.first-run.demo.rivals-instruments.section.0.heading", in: demo
        )
        _ = try identified(
            "fst.first-run.demo.rivals-instruments.section.0.row.0", in: demo
        )
        _ = try identified(
            "fst.first-run.demo.rivals-instruments.section.0.row.1", in: demo
        )
        #expect(demo.accessibilityValue?.contains(Instrument.lead.rawValue) == true)
        #expect(demo.accessibilityValue?.contains("StageKnight") == true)
        #expect(descendants(in: lead).contains { $0 is UKRivalRowView })
        #expect(descendants(in: lead).compactMap { $0 as? UIImageView }.contains {
            $0.accessibilityIdentifier == nil
                || $0.accessibilityIdentifier == "chevron.forward"
        })
        try assertInsideStage([lead], demo: demo)
    }

    @Test("All instrument category samples include Bass and the Pro and Karaoke charts")
    func instrumentCategoryPoolsCoverSettings() throws {
        #expect(Set(FirstRunDemoPool.instrumentRivals.keys) == Set(Instrument.allCases))
        for instrument in Instrument.allCases {
            let pools = try #require(FirstRunDemoPool.instrumentRivals[instrument])
            #expect(pools.above.count == 3)
            #expect(pools.below.count == 3)
        }
        #expect(FirstRunDemoPool.instrumentRivals[.bass]?.above[0].name == "LowTide")
    }

    @Test("P11 makeDetail matches the padded production category contract")
    func detailFactoryUsesProductionStructure() throws {
        let group = UKFirstRunRivalRowGroup.makeDetail(
            title: "Closest Battles",
            subtitle: "Your tightest races with this rival.",
            count: 1,
            showsAction: true,
            identifierPrefix: "fst.test.rival-detail"
        )
        group.section.frame = CGRect(x: 0, y: 0, width: 360, height: 260)
        let action = try identified("fst.test.rival-detail.view-all", in: group.section)
        #expect(action is UKPurpleActionButton)
        #expect(!action.isUserInteractionEnabled)
        let labels = descendants(in: group.section).compactMap {
            ($0 as? UILabel)?.text
        }
        #expect(labels.contains("Closest Battles"))
        #expect(labels.contains("Your tightest races with this rival."))
        #expect(labels.contains(ViewAllCta.viewAll))
        group.section.layoutIfNeeded()
        let slot = try #require(group.slots.first)
        let holder = try #require(slot.superview)
        #expect(holder !== group.section.cardView)
        #expect(slot.convert(slot.bounds, to: group.section.cardView).minX >= 15.5)
    }

    @Test("Head-to-head redacts unavailable catalogue words without fallback IDs")
    func detailUsesCanonicalRowsAndWordlessRedaction() throws {
        let starts = Starts()
        let demo = UKFirstRunRivalsDetailPreview(session: sessionWithoutReads(starts))
        demo.frame = CGRect(x: 0, y: 0, width: 360, height: 402)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: true, reduceMotion: true)
        )
        demo.firstRunDemoSetActive(true, animated: false)
        demo.layoutIfNeeded()
        let row = try identified("fst.first-run.demo.rivals-detail.row.0", in: demo)
        let card = try identified("fst.first-run.demo.rivals-detail.group", in: demo)
        #expect(descendants(in: row).contains { $0 is UKRivalSongRowView })
        let labels = descendants(in: row).compactMap { $0 as? UILabel }.map(\.text).compactMap { $0 }
        #expect(!labels.contains { $0.contains("fst-first-run-placeholder") })
        #expect(labels.contains {
            $0.contains(FirstRunRivalDemoCopy.headToHeadRival)
        })
        let rows = descendants(in: demo).filter {
            $0.accessibilityIdentifier?.hasPrefix("fst.first-run.demo.rivals-detail.row.") == true
        }
        let allLabels = descendants(in: demo).compactMap { $0 as? UILabel }.map(\.text).compactMap { $0 }
        let action = try identified(
            "fst.first-run.demo.rivals-detail.view-all", in: demo
        )
        #expect(!rows.isEmpty)
        #expect(allLabels.contains("Closest Battles"))
        #expect(allLabels.contains("Your tightest races with this rival."))
        #expect(action is UKPurpleActionButton)
        #expect(!action.isUserInteractionEnabled)
        let spokenRows = rows.compactMap {
            ($0 as? UKFirstRunRivalRowSlot)?.subviews.first?.accessibilityLabel
        }
        #expect(spokenRows.contains { $0.contains(Instrument.lead.label) })
        #expect(spokenRows.contains { $0.contains(Instrument.bass.label) })
        try assertInsideStage([card] + rows, demo: demo)
        #expect(starts.value == 0)
    }

    @Test("Head-to-head drops subtitle and View All cleanly on a tight 180pt stage")
    func detailTightStageFit() throws {
        let demo = UKFirstRunRivalsDetailPreview(
            session: sessionWithoutReads(Starts())
        )
        demo.frame = CGRect(x: 0, y: 0, width: 332, height: 180)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: true, reduceMotion: true)
        )
        demo.firstRunDemoSetActive(true, animated: false)
        demo.layoutIfNeeded()
        let labels = descendants(in: demo).compactMap {
            ($0 as? UILabel)?.text
        }
        #expect(!labels.contains("Your tightest races with this rival."))
        #expect(!labels.contains(ViewAllCta.viewAll))
        let card = try identified(
            "fst.first-run.demo.rivals-detail.group", in: demo
        )
        try assertInsideStage([card], demo: demo)
        #expect(demo.accessibilityValue?.contains("compact") == true)
        #expect(demo.accessibilityElementsHidden)
    }

    @Test("Head-to-head artwork stays loaded across a pager pause and swipe")
    func detailArtworkSurvivesSwipe() {
        let demo = UKFirstRunRivalsDetailPreview(
            session: sessionWithoutReads(Starts())
        )
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 667))
        let controller = UIViewController()
        window.rootViewController = controller
        controller.view.addSubview(demo)
        window.makeKeyAndVisible()
        demo.frame = CGRect(x: 0, y: 0, width: 375, height: 300)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: false, reduceMotion: true)
        )
        demo.firstRunDemoSetActive(true, animated: false)
        controller.view.layoutIfNeeded()
        let before = demo.firstRunDemoAllowsArtwork
        demo.firstRunDemoPausePlayback(true)
        demo.firstRunDemoSetActive(false, animated: false)
        #expect(demo.firstRunDemoAllowsArtwork == before)
        window.isHidden = true
    }

    @Test("Head-to-head rows grow when narrow rank pills stack")
    func detailWrappedPillsStayInsideRows() throws {
        let demo = UKFirstRunRivalsDetailPreview(session: sessionWithoutReads(Starts()))
        demo.frame = CGRect(x: 0, y: 0, width: 280, height: 330)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: true, reduceMotion: true)
        )
        demo.firstRunDemoSetActive(true, animated: false)
        demo.layoutIfNeeded()
        let rows = descendants(in: demo).filter {
            $0.accessibilityIdentifier?.hasPrefix("fst.first-run.demo.rivals-detail.row.") == true
        }
        #expect(!rows.isEmpty)
        let stacks = rows.flatMap { descendants(in: $0) }.compactMap { $0 as? UKFittingStack }
        #expect(stacks.contains { $0.axis == .vertical })
        let pillWidths = rows.flatMap { descendants(in: $0) }
            .compactMap { $0 as? UKRivalStatusPill }
            .map(\.bounds.width)
        let firstWidth = try #require(pillWidths.first)
        for width in pillWidths {
            #expect(abs(width - firstWidth) < 0.5, "FRE pill width \(width) diverged from \(firstWidth)")
        }
        for row in rows {
            for pill in descendants(in: row) where pill is UKRivalStatusPill {
                let frame = pill.convert(pill.bounds, to: row)
                let natural = pill.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).height
                #expect(pill.bounds.height >= natural - 0.5, "pill squashed to \(pill.bounds.height) of \(natural)")
                #expect(frame.maxY <= row.bounds.maxY + 0.5)
            }
        }
        try assertInsideStage(rows, demo: demo)
    }

    private func assertInsideStage(_ views: [UIView], demo: UIView) throws {
        for view in views {
            let frame = view.convert(view.bounds, to: demo)
            #expect(frame.minX >= -0.5 && frame.minY >= -0.5)
            #expect(frame.maxX <= demo.bounds.maxX + 0.5)
            #expect(frame.maxY <= demo.bounds.maxY + 0.5)
        }
    }
}

@MainActor
@Suite("UIKit first-run Compete demos")
struct FirstRunCompeteDemosUITests {
    private func descendants(in view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants(in: $0) }
    }

    private func identified(_ identifier: String, in view: UIView) throws -> UIView {
        try #require(descendants(in: view).first {
            $0.accessibilityIdentifier == identifier
        })
    }

    @Test("Compete leaderboard twin reuses the overview specimen and slide IDs")
    func competeLeaderboardUsesOverviewTwin() throws {
        let demo = try #require(
            UKFirstRunRankingsPreview(slideID: "compete-leaderboards")
        )
        demo.frame = CGRect(x: 0, y: 0, width: 472, height: 402)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: false, reduceMotion: true)
        )
        demo.layoutIfNeeded()
        let header = try identified(
            "fst.first-run.demo.compete-leaderboards.header", in: demo
        )
        let card = try identified(
            "fst.first-run.demo.compete-leaderboards.card", in: demo
        )
        _ = try identified("fst.first-run.demo.compete-leaderboards.row.1", in: demo)
        let action = try identified(
            "fst.first-run.demo.compete-leaderboards.view-all", in: demo
        )
        #expect(abs(header.convert(header.bounds, to: demo).width - demo.bounds.width) <= 0.5)
        #expect(abs(card.convert(card.bounds, to: demo).width - demo.bounds.width) <= 0.5)
        #expect(demo.accessibilityElementsHidden)
        #expect(!demo.isUserInteractionEnabled)
        let actionTitles = descendants(in: action).compactMap {
            ($0 as? UILabel)?.text
        }
        #expect(actionTitles.contains(ViewAllCta.viewFullLeaderboard))
        #expect(descendants(in: demo).allSatisfy {
            $0.accessibilityIdentifier != "fst.first-run.demo.leaderboards-overview.header"
        })
    }

    @Test("Compete leaderboard CTA and rows fit the SE 3 portrait stage")
    func competeLeaderboardFitsSE3() throws {
        let demo = try #require(
            UKFirstRunRankingsPreview(slideID: "compete-leaderboards")
        )
        demo.frame = CGRect(x: 0, y: 0, width: 375, height: 360)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: false, reduceMotion: true)
        )
        demo.layoutIfNeeded()
        let action = try identified(
            "fst.first-run.demo.compete-leaderboards.view-all", in: demo
        )
        let row = try identified(
            "fst.first-run.demo.compete-leaderboards.row.1", in: demo
        )
        for item in [action, row] {
            let frame = item.convert(item.bounds, to: demo)
            #expect(demo.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame))
        }
        #expect(!action.isHidden && !row.isHidden)
    }

    @Test("Rank By uses an external section header over the shared modal card")
    func rankByUsesModalCard() throws {
        let demo = UKFirstRunRankByPreview()
        demo.frame = CGRect(x: 0, y: 0, width: 375, height: 360)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: false, reduceMotion: true)
        )
        demo.layoutIfNeeded()
        let card = try #require(descendants(in: demo).compactMap {
            $0 as? UKFirstRunModalCard
        }.first)
        let header = try identified(
            "fst.first-run.demo.leaderboards-experimental-metrics.heading",
            in: demo
        )
        let rows = descendants(in: card).filter { $0 is UKRadioRow }
        #expect(!rows.isEmpty)
        #expect(!descendants(in: card).contains(where: { $0 === header }))
        for row in rows where !row.isHidden {
            let frame = row.convert(row.bounds, to: card)
            #expect(card.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame))
        }
        demo.firstRunDemoPausePlayback(true)
    }

    @Test("Compete hub fits canonical ranking and rival phases inside the stage")
    func competeHubFitsMeasuredPhases() throws {
        let demo = UKFirstRunCompetitionPreview(frame: .zero)
        demo.frame = CGRect(x: 0, y: 0, width: 472, height: 402)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: false, reduceMotion: true)
        )
        demo.layoutIfNeeded()

        let board = try identified(
            "fst.first-run.demo.compete-hub.leaderboard", in: demo
        )
        let header = try identified(
            "fst.first-run.demo.compete-hub.leaderboard.header", in: demo
        )
        let card = try identified(
            "fst.first-run.demo.compete-hub.leaderboard.card", in: demo
        )
        let above = try identified(
            "fst.first-run.demo.compete-hub.rivals.above.card", in: demo
        )
        let below = try identified(
            "fst.first-run.demo.compete-hub.rivals.below.card", in: demo
        )
        _ = try identified("fst.first-run.demo.compete-hub.leaderboard.you", in: demo)
        _ = try identified("fst.first-run.demo.compete-hub.rivals.above.row.1", in: demo)
        let labels = descendants(in: above).compactMap { ($0 as? UILabel)?.text }
        #expect(labels.contains("66 Ahead"))
        #expect(labels.contains("82 Behind"))
        for view in [board, header, card, above, below] {
            let frame = view.convert(view.bounds, to: demo)
            #expect(frame.minY >= -0.5 && frame.maxY <= demo.bounds.maxY + 0.5)
        }
        #expect(abs(board.convert(board.bounds, to: demo).width - 472) <= 0.5)
        #expect(abs(board.convert(board.bounds, to: demo).midX - demo.bounds.midX) <= 0.5)
        #expect(!header.isHidden)
        #expect(demo.firstRunDemoMetrics.fit == .reflow)
        #expect(demo.accessibilityElementsHidden)
    }

    @Test("Compete ranking samples stay whole at AX5 and retain Lead")
    func competeRankingSamplesFitAtAX5() throws {
        let demos: [() throws -> UIView] = [
            { UKFirstRunCompetitionPreview(frame: .zero) },
            {
                try #require(
                    UKFirstRunRankingsPreview(slideID: "compete-leaderboards")
                )
            },
        ]
        for makeDemo in demos {
            let host = UIViewController()
            host.traitOverrides.preferredContentSizeCategory =
                .accessibilityExtraExtraExtraLarge
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 294, height: 360))
            window.rootViewController = host
            let demo = try makeDemo()
            host.view.addSubview(demo)
            window.makeKeyAndVisible()
            defer { window.isHidden = true }
            demo.frame = CGRect(x: 0, y: 0, width: 294, height: 360)
            host.updateTraitsIfNeeded()
            let hosting = try #require(demo as? any UKFirstRunDemoHosting)
            hosting.firstRunDemoAvailableSizeDidChange(
                .init(size: demo.bounds.size, isSplit: true, reduceMotion: true)
            )
            demo.layoutIfNeeded()

            let prefix = demo is UKFirstRunCompetitionPreview
                ? "fst.first-run.demo.compete-hub.leaderboard"
                : "fst.first-run.demo.compete-leaderboards"
            let header = try identified("\(prefix).header", in: demo)
            let card = try identified("\(prefix).card", in: demo)
            let rowID = demo is UKFirstRunCompetitionPreview
                ? "fst.first-run.demo.compete-hub.leaderboard.you"
                : "\(prefix).row.1"
            let row = try identified(rowID, in: demo)
            #expect(!header.isHidden && !card.isHidden && !row.isHidden)
            for view in [header, card, row] {
                let frame = view.convert(view.bounds, to: demo)
                #expect(demo.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame))
            }
            let ranking = try #require(
                descendants(in: row).compactMap { $0 as? UKRankingRowView }.first
            )
            let value = ranking.debugRatingLabel.convert(
                ranking.debugRatingLabel.bounds, to: demo
            )
            #expect(demo.bounds.insetBy(dx: -0.5, dy: -0.5).contains(value))
        }
    }

    @Test("Compete hub preserves its committed phase through same-count reflow")
    func competeHubKeepsPhaseOnReflow() async throws {
        let demo = UKFirstRunCompetitionPreview(frame: .zero)
        demo.frame = CGRect(x: 0, y: 0, width: 472, height: 402)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: false, reduceMotion: true)
        )
        demo.layoutIfNeeded()
        await demo.firstRunPerformSwap()
        #expect(demo.accessibilityValue == "rivals")

        demo.frame = CGRect(x: 0, y: 0, width: 480, height: 402)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: false, reduceMotion: true)
        )
        demo.layoutIfNeeded()
        #expect(demo.accessibilityValue == "rivals")
    }

    @Test("Compete rivals twin uses the Rivals whole-group specimen")
    func competeRivalsUsesSharedGroupPreview() throws {
        let demo = UKFirstRunRivalGroupsPreview(slideID: "compete-rivals")
        demo.frame = CGRect(x: 0, y: 0, width: 472, height: 402)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: false, reduceMotion: true)
        )
        demo.layoutIfNeeded()

        let above = try identified("fst.first-run.demo.compete-rivals.above", in: demo)
        let below = try identified("fst.first-run.demo.compete-rivals.below", in: demo)
        _ = try identified("fst.first-run.demo.compete-rivals.above.row.0", in: demo)
        #expect(descendants(in: above).contains { $0 is UKRivalRowView })
        #expect(descendants(in: below).contains { $0 is UKRivalRowView })
        #expect(demo.accessibilityElementsHidden)
        #expect(demo.firstRunDemoMetrics.fit == .reflow)
    }
}

/// Hosted UIKit checks of the real five-second clocks, rather than XCUITest reads of hidden demos.
@Suite("UIKit first-run instrument rotation", .serialized)
@MainActor
struct FirstRunDemoRotationUITests {
    private static let instrumentKeys = [
        "fst.settings.showLead", "fst.settings.showBass", "fst.settings.showDrums",
        "fst.settings.showVocals", "fst.settings.showProLead", "fst.settings.showProBass",
        "fst.settings.showKaraoke", "fst.settings.showProCymbals",
        "fst.settings.showProDrums",
    ]

    /// Runs a block with only Lead and Bass visible, restoring the shared Settings store.
    ///
    /// - Parameter body: Asynchronous hosted observation to execute.
    private func withLeadAndBass(_ body: @MainActor () async throws -> Void) async throws {
        let defaults = UserDefaults.standard
        let keys = Self.instrumentKeys + ["fst.accessibility.reduceMotion"]
        let originals = keys.map { ($0, defaults.object(forKey: $0)) }
        for key in Self.instrumentKeys {
            defaults.set(
                key == "fst.settings.showLead" || key == "fst.settings.showBass",
                forKey: key
            )
        }
        defaults.set(false, forKey: "fst.accessibility.reduceMotion")
        NotificationCenter.default.post(name: UKSettings.didChange, object: nil)
        defer {
            for (key, value) in originals {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
            NotificationCenter.default.post(name: UKSettings.didChange, object: nil)
        }
        try await body()
    }

    /// All descendants in preorder for hosted identifier and state assertions.
    ///
    /// - Parameter view: Root view to enumerate.
    /// - Returns: The root followed by every descendant.
    private func descendants(in view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants(in: $0) }
    }

    /// Resolves one exact identifier in a hosted demo tree.
    ///
    /// - Parameters:
    ///   - identifier: Expected accessibility identifier.
    ///   - view: Root view to search.
    /// - Returns: Matching subview.
    private func identified(_ identifier: String, in view: UIView) throws -> UIView {
        try #require(
            descendants(in: view).first { $0.accessibilityIdentifier == identifier }
        )
    }

    @Test(
        "P9 hosted Leaderboards clocks rotate complete rows at five seconds",
        arguments: [
            ("leaderboards-overview", CGSize(width: 375, height: 360)),
            ("compete-leaderboards", CGSize(width: 472, height: 402)),
        ]
    )
    func leaderboardsRotation(slide: (String, CGSize)) async throws {
        try await withLeadAndBass {
            let scene = try #require(
                UIApplication.shared.connectedScenes
                    .compactMap { $0 as? UIWindowScene }
                    .first { $0.activationState == .foregroundActive }
            )
            let window = UIWindow(windowScene: scene)
            let controller = UIViewController()
            let demo = try #require(UKFirstRunRankingsPreview(slideID: slide.0))
            window.rootViewController = controller
            controller.view.addSubview(demo)
            window.makeKeyAndVisible()
            defer { window.isHidden = true }
            demo.frame = CGRect(origin: .zero, size: slide.1)
            demo.firstRunDemoAvailableSizeDidChange(
                .init(size: slide.1, isSplit: false, reduceMotion: false)
            )
            demo.firstRunDemoSetActive(true, animated: false)
            demo.layoutIfNeeded()

            let prefix = "fst.first-run.demo.\(slide.0)"
            let header = try identified("\(prefix).header", in: demo)
            let originalInstrument = header.accessibilityValue
            let action = slide.0 == "compete-leaderboards"
                ? try identified("\(prefix).view-all", in: demo)
                : nil
            let originalNames = descendants(in: demo).compactMap {
                ($0 as? UKRankingRowView)?.debugNameLabel.text
            }
            try await Task.sleep(for: FirstRunDemoTiming.swapInterval + .milliseconds(700))
            demo.layoutIfNeeded()

            let replacement = try identified("\(prefix).header", in: demo)
            #expect(replacement.accessibilityValue != originalInstrument)
            #expect(demo.accessibilityValue == replacement.accessibilityValue)
            #expect((1...8).allSatisfy { rowIndex in
                descendants(in: demo).contains { view in
                    view.accessibilityIdentifier == "\(prefix).row.\(rowIndex)"
                }
            })
            let replacementNames = descendants(in: demo).compactMap {
                ($0 as? UKRankingRowView)?.debugNameLabel.text
            }
            #expect(replacementNames != originalNames)
            if let action {
                let replacementAction = try identified("\(prefix).view-all", in: demo)
                #expect(replacementAction === action)
            }
            #expect(demo.accessibilityElementsHidden)
        }
    }

    @Test("P10 hosted Rivals clock rotates category slots at five seconds")
    func rivalsCategoryRotation() async throws {
        try await withLeadAndBass {
            let scene = try #require(
                UIApplication.shared.connectedScenes
                    .compactMap { $0 as? UIWindowScene }
                    .first { $0.activationState == .foregroundActive }
            )
            let window = UIWindow(windowScene: scene)
            let controller = UIViewController()
            let demo = UKFirstRunRivalInstrumentsPreview()
            window.rootViewController = controller
            controller.view.addSubview(demo)
            window.makeKeyAndVisible()
            defer { window.isHidden = true }
            demo.frame = CGRect(x: 0, y: 0, width: 375, height: 180)
            demo.firstRunDemoAvailableSizeDidChange(
                .init(size: demo.bounds.size, isSplit: true, reduceMotion: false)
            )
            demo.firstRunDemoSetActive(true, animated: false)
            demo.layoutIfNeeded()

            _ = try identified(
                "fst.first-run.demo.rivals-instruments.section.0.heading", in: demo
            )
            _ = try identified(
                "fst.first-run.demo.rivals-instruments.section.0.row.0", in: demo
            )
            let original = demo.accessibilityValue
            try await Task.sleep(for: FirstRunDemoTiming.swapInterval + .milliseconds(700))
            demo.layoutIfNeeded()
            #expect(demo.accessibilityValue != original)
            #expect(demo.accessibilityValue?.contains(Instrument.bass.rawValue) == true)
            _ = try identified(
                "fst.first-run.demo.rivals-instruments.section.0.heading", in: demo
            )
            #expect(demo.accessibilityElementsHidden)
        }
    }
}
#endif
