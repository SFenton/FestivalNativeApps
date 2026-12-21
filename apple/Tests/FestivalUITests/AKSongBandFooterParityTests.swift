#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Testing
@testable import FestivalUI

@Suite(.serialized)
@MainActor
struct AKSongBandFooterParityTests {
    @Test func selectedBandFooterUsesAFullWidthSingleLinePlan() async throws {
        let session = try await akJourneySession(player: true)
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil)
        let board = AKSongBandLeaderboardViewController(
            context: context, song: song, type: BandType.duets.rawValue, page: 1, focus: nil
        )
        let window = akJourneyWindow(board, size: CGSize(width: 1100, height: 800))
        defer { window.close() }
        try await akJourneyAwait {
            board.view.layoutSubtreeIfNeeded()
            return board.table.rows.count == 25 && board.table.tableColumns.count == 2
                && qzNativeControl("fst.song-band-leaderboard.spotlight-footer", in: board.view) != nil
        }
        let button = try #require(qzNativeControl("fst.song-band-leaderboard.spotlight-footer", in: board.view) as? NSButton)
        let cell = try #require(button.subviews.first { $0.identifier?.rawValue == "pinned-ranking" })
        let labels = cell.subviews.compactMap { $0 as? NSTextField }.filter { !$0.isHidden }
        #expect(labels.contains { $0.stringValue.contains("Fixture Player 1") && $0.stringValue.contains("Band 29 Member B") },
                "The selected band's members should be presented in one footer line.")
        let trailing = try #require(cell.subviews.filter { !$0.isHidden && !$0.frame.isEmpty }.map(\.frame.maxX).max())
        #expect(trailing >= cell.bounds.width - 15,
                "Footer content ends at \(trailing) in a \(cell.bounds.width)-point cell.")
        #expect(button.accessibilityRole() == .button)
        #expect(button.accessibilityLabel() == "Your band's rank, 29th. Jump to your band's position.")
        let value = try #require(button.accessibilityValue() as? String)
        #expect(value.hasPrefix("Your band, 29th,"))
        #expect(value.contains("80,500"))
        #expect(value.components(separatedBy: "80,500").count == 2)
        #expect(!value.contains("80,000"))
        #expect(value.contains("Fixture Player 1, Lead + Band 29 Member B, Bass"))
        for text in ["Fixture Player 1", "Band 29 Member B", "Lead", "Bass"] {
            #expect(value.components(separatedBy: text).count == 2, "\(text) should be spoken once.")
        }
        let reachable = akJourneyReachableAX(board.view)
        let footerStops = reachable.filter { $0.id == "fst.song-band-leaderboard.spotlight-footer" }
        #expect(footerStops.count == 1)
        #expect(footerStops.first?.value == value)
        #expect(akJourneyReachableAX(button).map(\.id) == ["fst.song-band-leaderboard.spotlight-footer"])
        let nodes = akJourneyAX(button)
        #expect(nodes.filter { $0.isElement && $0.id == "fst.song-band-leaderboard.spotlight-footer" }.count == 1)
        #expect(!nodes.contains { $0.id.hasPrefix("fst.song-band-leaderboard.row.") || $0.id.hasPrefix("fst.song-leaderboard.") })
    }

    @Test func longBandFooterDoesNotChangeRowsAcrossReflow() throws {
        let names = ["AlexandriaLongName", "BeatriceLongName", "ChristopherLongName", "DominiqueLongName"]
        let instruments = ["Solo_Guitar", "Solo_Bass", "Solo_Drums", "Solo_Vocals"]
        func band(_ index: Int) throws -> SongBandLeaderboardEntry {
            let members = names.enumerated().map { offset, name in
                ["accountId": "member-\(index)-\(offset)", "displayName": name,
                 "instruments": [instruments[offset]], "score": 123456 + offset] as [String: Any]
            }
            let object: [String: Any] = [
                "bandId": "band-\(index)", "bandType": "Band_Quad", "teamKey": "team-\(index)",
                "members": members, "score": 900000, "rank": index + 1, "accuracy": 980000,
                "isFullCombo": true, "stars": 5, "season": 8, "difficulty": 3, "percentile": 0.1
            ]
            return try JSONDecoder().decode(SongBandLeaderboardEntry.self, from: JSONSerialization.data(withJSONObject: object))
        }
        let entries = try (0..<3).map(band)
        let rows = entries.map { AKRankingRow.songBand($0, selected: false) {} }
        let footer = AKRankingRow.score(entries[0].footerLeaderboardEntry, selected: true) {}
        func check(width: CGFloat) throws {
            let table = AKRankingTable(identifier: "fst.song-band-leaderboard.rows", title: "Band rankings", reduceMotion: { true })
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: 800))
            scroll.documentView = table
            table.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
            let controller = NSViewController()
            controller.view = scroll
            let window = akJourneyWindow(controller, size: scroll.frame.size)
            defer { window.close() }
            table.setRows(rows)

            func geometry() throws -> [[CGRect]] {
                scroll.layoutSubtreeIfNeeded()
                table.layoutSubtreeIfNeeded()
                let frames = try (0..<rows.count).map { index in
                    let columns = table.tableColumns.count
                    let cell = try #require(table.view(atColumn: index % columns, row: index / columns, makeIfNecessary: true))
                    cell.layoutSubtreeIfNeeded()
                    return [cell.bounds] + cell.subviews.map(\.frame)
                }
                let stops = akJourneyReachableAX(table).filter { $0.id.hasPrefix("fst.song-band-leaderboard.row.") }
                #expect(stops.map(\.id) == rows.map(\.identifier))
                for stop in stops {
                    #expect(stop.name.contains("AlexandriaLongName, Lead, score 123,456 + BeatriceLongName, Bass, score 123,457"))
                }
                return frames
            }
            let expectedColumns = width == 1100 ? 2 : 1
            let withoutFooter = try geometry()
            let rowHeight = table.rowHeight
            #expect(abs(table.bounds.width - width) < 2)
            #expect(table.tableColumns.count == expectedColumns)
            var oneColumnGeometry: [[CGRect]]?
            if expectedColumns == 2 {
                table.usesWideColumns = false
                oneColumnGeometry = try geometry()
                #expect(table.tableColumns.count == 1)
                table.usesWideColumns = true
                #expect(try geometry() == withoutFooter)
            }

            let button = NSButton(frame: NSRect(x: 0, y: 0, width: table.bounds.width, height: 60))
            button.setAccessibilityElement(true)
            button.setAccessibilityIdentifier("fst.song-band-leaderboard.spotlight-footer")
            scroll.addSubview(button)
            table.pin(footer, in: button)
            func checkFooter() throws {
                let stops = akJourneyReachableAX(button)
                #expect(stops.map(\.id) == ["fst.song-band-leaderboard.spotlight-footer"])
                let value = try #require(stops.first?.value)
                for name in names {
                    #expect(value.components(separatedBy: name).count == 2)
                }
                for score in ["123,456", "123,457", "123,458", "123,459"] {
                    #expect(!value.contains(score))
                }
                #expect(!value.contains("Lead") && !value.contains("Bass"))
                #expect(!akJourneyAX(button).contains {
                    $0.id.hasPrefix("fst.song-band-leaderboard.row.") || $0.id.hasPrefix("fst.song-leaderboard.")
                })
            }
            try checkFooter()
            let withFooter = try geometry()
            #expect(table.tableColumns.count == expectedColumns)
            #expect(table.rowHeight == rowHeight)
            #expect(withFooter == withoutFooter, "Footer must not change band row frames at width \(width).")
            let cell = try #require(button.subviews.first { $0.identifier?.rawValue == "pinned-ranking" })
            let name = try #require(cell.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == footer.name })
            #expect(name.maximumNumberOfLines == 1)
            if let oneColumnGeometry {
                table.usesWideColumns = false
                #expect(table.tableColumns.count == 1)
                #expect(try geometry() == oneColumnGeometry, "Reflow with footer must preserve row geometry.")
                try checkFooter()
                table.usesWideColumns = true
                #expect(try geometry() == withoutFooter)
                try checkFooter()
            }
            table.pin(nil, in: nil)
            button.removeFromSuperview()
            #expect(try geometry() == withoutFooter)
        }
        try check(width: 1100)
        try check(width: 402)
    }

    @Test func mountedBandFooterResizesAndRebindsWithoutChangingRows() async throws {
        let session = try await akJourneySession(player: true)
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil)
        let board = AKSongBandLeaderboardViewController(
            context: context, song: song, type: BandType.duets.rawValue, page: 1, focus: nil,
            reduceMotion: { true }
        )
        let window = akJourneyWindow(board, size: CGSize(width: 1100, height: 800))
        defer { window.close() }
        let footerID = "fst.song-band-leaderboard.spotlight-footer"
        try await akJourneyAwait {
            board.view.layoutSubtreeIfNeeded()
            return board.table.rows.count == 25 && board.table.tableColumns.count == 2
                && qzNativeControl(footerID, in: board.view) != nil
        }

        func entry(id: String, names: [String], instruments: [String], score: Int, memberScores: [Int]) throws -> SongBandLeaderboardEntry {
            let members = names.indices.map { index in
                ["accountId": "\(id)-\(index)", "displayName": names[index],
                 "instruments": [instruments[index]], "score": memberScores[index]] as [String: Any]
            }
            let object: [String: Any] = [
                "bandId": id, "bandType": "Band_Duet", "teamKey": "team-\(id)",
                "members": members, "score": score, "rank": 29, "accuracy": 980000,
                "isFullCombo": true, "stars": 5, "season": 8, "difficulty": 3, "percentile": 0.1
            ]
            return try JSONDecoder().decode(SongBandLeaderboardEntry.self, from: JSONSerialization.data(withJSONObject: object))
        }
        let first = try entry(id: "alpha", names: ["Alpha One", "Alpha Two"],
                              instruments: ["Solo_Guitar", "Solo_Bass"], score: 765432,
                              memberScores: [111111, 222222])
        let revised = try entry(id: "alpha", names: ["Alpha One", "Alpha Two"],
                                instruments: ["Solo_Drums", "Solo_Vocals"], score: 765433,
                                memberScores: [333333, 444444])
        let replacement = try entry(id: "beta", names: ["Beta One", "Beta Two"],
                                    instruments: ["Solo_Bass", "Solo_Drums"], score: 765434,
                                    memberScores: [555555, 666666])
        var actions: [String] = []
        func bind(_ entry: SongBandLeaderboardEntry) {
            board.setSelectedFooter(.songBand(entry, selected: true) {}, identifier: footerID,
                                    subject: .band, visible: false, pageSize: 25) { _ in
                actions.append(entry.bandId)
            }
            window.layoutIfNeeded()
            board.view.layoutSubtreeIfNeeded()
        }
        func geometry() throws -> [[CGRect]] {
            board.view.layoutSubtreeIfNeeded()
            board.table.layoutSubtreeIfNeeded()
            let columns = board.table.tableColumns.count
            return try (0..<3).map { index in
                let cell = try #require(board.table.view(atColumn: index % columns, row: index / columns, makeIfNecessary: true))
                cell.layoutSubtreeIfNeeded()
                return [cell.bounds] + cell.subviews.map(\.frame)
            }
        }
        func check(_ entry: SongBandLeaderboardEntry, spoken: [String], absent: [String]) throws -> (NSButton, NSView) {
            window.layoutIfNeeded()
            board.view.layoutSubtreeIfNeeded()
            let button = try #require(qzNativeControl(footerID, in: board.view) as? NSButton)
            let cell = try #require(button.subviews.first { $0.identifier?.rawValue == "pinned-ranking" })
            cell.layoutSubtreeIfNeeded()
            #expect(abs(button.bounds.width - board.table.bounds.width) < 1)
            #expect(abs(cell.bounds.width - button.bounds.width) < 1)
            let labels = cell.subviews.compactMap { $0 as? NSTextField }.filter { !$0.isHidden }
            let name = try #require(labels.first { $0.stringValue == entry.membersLabel })
            #expect(name.maximumNumberOfLines == 1)
            #expect(name.frame.width > 0 && name.frame.minX >= 0 && name.frame.maxX <= cell.bounds.width)
            let trailing = try #require(cell.subviews.filter { !$0.isHidden && !$0.frame.isEmpty }.map(\.frame.maxX).max())
            #expect(trailing >= cell.bounds.width - 15)
            #expect(button.accessibilityRole() == .button)
            let value = try #require(button.accessibilityValue() as? String)
            for text in spoken + [entry.score.formatted()] {
                #expect(value.components(separatedBy: text).count == 2, "\(text) should be spoken exactly once: \(value)")
            }
            for text in absent + [111111, 222222, 333333, 444444, 555555, 666666].map({ $0.formatted() }) {
                #expect(!value.contains(text), "\(text) leaked into \(value)")
            }
            let reachable = akJourneyReachableAX(board.view)
            let footerIndices = reachable.indices.filter { reachable[$0].id == footerID }
            #expect(footerIndices.count == 1)
            let rowIndices = reachable.indices.filter { reachable[$0].id.hasPrefix("fst.song-band-leaderboard.row.") }
            let rowIDs = rowIndices.map { reachable[$0].id }
            #expect(!rowIDs.isEmpty)
            #expect(rowIDs == board.table.rows.map(\.identifier).filter { rowIDs.contains($0) })
            if let lastRow = rowIndices.last, let footer = footerIndices.first {
                #expect(lastRow < footer)
                #expect(reachable[footer].value == value)
            }
            #expect(akJourneyReachableAX(button).map(\.id) == [footerID])
            #expect(!akJourneyAX(button).contains {
                $0.id.hasPrefix("fst.song-band-leaderboard.row.") || $0.id.hasPrefix("fst.song-leaderboard.row.")
            })
            return (button, cell)
        }
        func resize(_ width: CGFloat, columns: Int) throws {
            window.setContentSize(NSSize(width: width, height: 800))
            window.layoutIfNeeded()
            board.view.layoutSubtreeIfNeeded()
            #expect(abs(board.view.bounds.width - width) < 1)
            #expect(board.table.tableColumns.count == columns)
        }

        bind(first)
        let (button, cell) = try check(first, spoken: ["Alpha One", "Lead", "Alpha Two", "Bass"], absent: [])
        let wideGeometry = try geometry()
        bind(revised)
        let (revisedButton, revisedCell) = try check(revised, spoken: ["Alpha One", "Drums", "Alpha Two", "Vocals"],
                                                     absent: ["Lead", "Bass", first.score.formatted()])
        #expect(revisedButton === button && revisedCell === cell)
        #expect(try geometry() == wideGeometry)
        try resize(500, columns: 1)
        let narrowGeometry = try geometry()
        let (_, narrowCell) = try check(revised, spoken: ["Alpha One", "Drums", "Alpha Two", "Vocals"],
                                        absent: ["Lead", "Bass", first.score.formatted()])
        #expect(narrowCell === cell)
        bind(replacement)
        let (replacementButton, replacementCell) = try check(replacement, spoken: ["Beta One", "Bass", "Beta Two", "Drums"],
                                                             absent: ["Alpha One", "Alpha Two", "Vocals", revised.score.formatted()])
        #expect(replacementButton === button && replacementCell === cell)
        #expect(try geometry() == narrowGeometry)
        try akJourneyPress(replacementButton)
        #expect(actions == ["beta"])
        board.setFooter(nil, identifier: footerID)
        window.layoutIfNeeded()
        board.view.layoutSubtreeIfNeeded()
        #expect(qzNativeControl(footerID, in: board.view) == nil)
        #expect(!akJourneyReachableAX(board.view).contains { $0.id == footerID })
        #expect(try geometry() == narrowGeometry)
        bind(first)
        let (newButton, _) = try check(first, spoken: ["Alpha One", "Lead", "Alpha Two", "Bass"],
                                       absent: ["Beta One", "Beta Two", "Drums", replacement.score.formatted()])
        #expect(newButton !== button)
        #expect(try geometry() == narrowGeometry)
        try resize(1100, columns: 2)
        _ = try check(first, spoken: ["Alpha One", "Lead", "Alpha Two", "Bass"],
                      absent: ["Beta One", "Beta Two", "Drums", replacement.score.formatted()])
        #expect(try geometry() == wideGeometry)
    }
}
#endif
