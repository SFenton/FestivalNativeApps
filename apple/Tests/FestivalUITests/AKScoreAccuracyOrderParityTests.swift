#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Testing
@testable import FestivalUI

@Suite(.serialized)
@MainActor
struct AKScoreAccuracyOrderParityTests {
    /// The board's real visible row must expose score before its accuracy both on screen and in AX.
    @Test func soloBoardScorePrecedesAccuracy() async throws {
        let session = try await akJourneySession(player: true)
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil)
        let board = AKSongLeaderboardViewController(context: context, song: song, instrument: .lead, page: 1, focus: false)
        let window = akJourneyWindow(board, size: CGSize(width: 951, height: 669))
        defer { window.close() }
        try await akJourneyAwait {
            board.view.layoutSubtreeIfNeeded()
            return board.table.rows.count >= 4
                && akJourneyReachableAX(board.view).contains { $0.id == "fst.song-leaderboard.row.fixture-player-2" }
        }

        #expect(board.table.rows[1].accuracy == 979_998 && board.table.rows[1].fullCombo == true)
        let cell = try #require(board.table.view(atColumn: 0, row: 1, makeIfNecessary: false))
        let id = "fst.song-leaderboard.row.fixture-player-2"
        let node = try #require(akJourneyReachableAX(board.view).first { $0.id == id })
        #expect(node.role == "AXButton")
        #expect(node.name.contains("99,800") && node.name.contains("Full combo, accuracy 98%"))
        if let score = node.name.range(of: "99,800"), let accuracy = node.name.range(of: "Full combo, accuracy 98%") {
            #expect(score.lowerBound < accuracy.lowerBound, "The reachable row must read the score before accuracy: \(node.name)")
        }
        let labels = cell.subviews.compactMap { $0 as? NSTextField }
        let score = try #require(labels.first { $0.stringValue == "99,800" && !$0.isHidden })
        let accuracy = try #require(labels.first { $0.stringValue == "98%" && !$0.isHidden })
        let badge = try #require(qzNativeControl(id + ".accuracy", in: cell))
        let clip = try #require(cell.enclosingScrollView?.contentView)
        #expect(!badge.isHiddenOrHasHiddenAncestor && clip.bounds.contains(cell.convert(score.frame, to: clip)))
        #expect(clip.bounds.contains(cell.convert(badge.frame, to: clip)))
        #expect(cell.bounds.contains(score.frame) && cell.bounds.contains(accuracy.frame))
        #expect(score.frame.maxX <= badge.frame.minX, "The visible score must precede the accuracy badge.")
        _ = try akJourneyBitmap(window, name: "score-accuracy-order-board", reachableOnly: true)
    }

    /// An FC-only preview must expose the absence of accuracy, not just its FC flag.
    @Test func previewSpeaksMissingAccuracy() async throws {
        let session = try await akJourneySession(player: true)
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil,
                                visibleInstruments: [.lead])
        let page = AKSongDetailPage(song: song, context: context)
        let window = akJourneyWindow(page, size: CGSize(width: 951, height: 669))
        defer { window.close() }
        let id = "fst.song-detail.preview-row.Solo_Guitar.fixture-player-4"
        try await akJourneyAwait {
            page.view.layoutSubtreeIfNeeded()
            return qzNativeControl(id, in: page.view) != nil
        }
        let row = try #require(qzNativeControl(id, in: page.view))
        row.scrollToVisible(row.bounds)
        page.view.layoutSubtreeIfNeeded()
        let clip = try #require(row.enclosingScrollView?.contentView)
        let visible = row.convert(row.bounds, to: clip).intersection(clip.bounds)
        #expect(visible.height >= row.bounds.height - 1 && visible.width >= row.bounds.width - 1)
        let node = try #require(akJourneyReachableAX(page.view).first { $0.id == id })
        #expect(node.role == "AXButton")
        #expect(node.name.contains("99,600"))
        #expect(node.name.localizedCaseInsensitiveContains("full combo"))
        #expect(node.name.localizedCaseInsensitiveContains("accuracy unavailable"),
                "The reachable FC-only preview must not imply a known accuracy: \(node.name)")
        #expect(!node.name.contains("0%"))
        _ = try akJourneyBitmap(window, name: "score-accuracy-order-preview", reachableOnly: true)
    }

    /// Rebinding the same realized cell must replace FC speech and retain the same order.
    @Test func reusedBoardCellRebindsScoreAndAccuracy() throws {
        let table = AKRankingTable(identifier: "fst.song-leaderboard.rows", title: "Scores", reduceMotion: { true })
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 700, height: 300))
        scroll.documentView = table
        table.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
        let controller = NSViewController()
        controller.view = scroll
        let window = akJourneyWindow(controller, size: scroll.frame.size)
        defer { window.close() }
        func row(score: Int, accuracy: Double?, combo: Bool) -> AKRankingRow {
            .score(LeaderboardEntry(accountId: "reused", displayName: "Reused", score: score, rank: 1,
                                    localRank: nil, accuracy: accuracy, isFullCombo: combo, stars: nil,
                                    season: nil, difficulty: nil), selected: false) {}
        }
        table.setRows([row(score: 123_456, accuracy: nil, combo: true)])
        scroll.layoutSubtreeIfNeeded()
        let first = try #require(table.view(atColumn: 0, row: 0, makeIfNecessary: true))
        let id = "fst.song-leaderboard.row.reused"
        #expect(akJourneyReachableAX(controller.view).contains { $0.id == id && $0.name.contains("Full combo; accuracy unavailable") })
        table.setRows([row(score: 234_567, accuracy: 500_000, combo: false)])
        scroll.layoutSubtreeIfNeeded()
        let second = try #require(table.view(atColumn: 0, row: 0, makeIfNecessary: false))
        #expect(first === second, "The assertion must exercise the same realized cell.")
        let node = try #require(akJourneyReachableAX(controller.view).first { $0.id == id })
        #expect(node.name.contains("234,567") && node.name.contains("50%"))
        #expect(!node.name.localizedCaseInsensitiveContains("full combo") && !node.name.contains("123,456"))
        if let score = node.name.range(of: "234,567"), let accuracy = node.name.range(of: "50%") {
            #expect(score.lowerBound < accuracy.lowerBound, "Rebinding must preserve score-before-accuracy reading order: \(node.name)")
        }
        let labels = second.subviews.compactMap { $0 as? NSTextField }
        let score = try #require(labels.first { $0.stringValue == "234,567" && !$0.isHidden })
        _ = try #require(labels.first { $0.stringValue == "50%" && !$0.isHidden })
        let badge = try #require(qzNativeControl(id + ".accuracy", in: second))
        #expect(!badge.isHiddenOrHasHiddenAncestor)
        #expect(score.frame.maxX <= badge.frame.minX, "Rebinding must preserve visible score-before-accuracy order.")
    }
}
#endif
