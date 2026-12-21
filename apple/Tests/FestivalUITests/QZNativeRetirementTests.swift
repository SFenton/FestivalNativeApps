#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Testing
@testable import FestivalUI

// MARK: - Native AppKit equivalents

@MainActor
private func qzContext(_ section: FestivalSection = .songs) -> AKContext {
    let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
    return AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil, section: section)
}

@MainActor
func qzNativeControl(_ id: String, in root: NSView) -> NSView? {
    if root.accessibilityIdentifier() == id { return root }
    return root.subviews.lazy.compactMap { qzNativeControl(id, in: $0) }.first
}

@MainActor
private func qzWindow(_ view: NSView, size: CGSize = CGSize(width: 640, height: 440)) -> (NSViewController, NSWindow) {
    let controller = NSViewController()
    controller.view = view
    return (controller, akJourneyWindow(controller, size: size))
}

@MainActor
@Suite("Q-Z native renderer equivalents", .serialized)
struct QZNativeRetirementTests {
    @Test("Quick Links tracks native Rival sections and ignores unknown jumps")
    func quickLinksTracksNativeSections() {
        let page = AKRivalsController(context: qzContext(.rivals))
        _ = page.view
        page.setGroups([
            AKRivalsGroup("lead", title: "Lead", items: [AKRivalsItem("a", title: "Ada")]),
            AKRivalsGroup("bass", title: "Bass", items: [AKRivalsItem("b", title: "Bea")]),
        ])
        #expect(page.links.sections.map(\.id) == ["lead", "bass"])
        #expect(page.links.sections.map(\.title) == ["Lead", "Bass"])
        page.selectedIndex = 1
        page.jump(to: "bass")
        #expect(page.links.jumpTarget == "bass")
        #expect(page.selectedItem?.id == "b")
        page.jump(to: "missing")
        #expect(page.links.jumpTarget == "bass")
        #expect(page.selectedItem?.id == "b")
    }

    @Test("Native Songs sections select their first row and announce their identity")
    func songsSectionsSelectTheFirstNativeRow() {
        let list = AKSongsList(identifier: "fst.songs.list")
        let entry = AKSongsEntry(id: "pulse", title: "Pulse", subtitle: "Fixture", detail: nil,
                                 artwork: nil, highlight: nil, showsShopMembership: false, action: nil, actionID: nil,
                                 identifier: "fst.songs.row.pulse", accessibility: "Pulse, Fixture")
        list.update([
            AKSongsGroup(id: "a", title: "A", entries: []),
            AKSongsGroup(id: "p", title: "P", entries: [entry]),
        ], session: qzContext().session)
        var sections: [String] = []
        list.onSection = { sections.append($0) }
        list.jump(to: "missing")
        #expect(list.selectedIndex == nil)
        list.jump(to: "p")
        #expect(list.selectedIndex == 0)
        #expect(list.copyText == "Pulse")
        #expect(sections == ["p"])
    }

    @Test("Native Suggestions keeps syncing separate from empty and offers Retry")
    func suggestionsSyncingHasItsOwnNativeRetry() async throws {
        let (session, storage, suite) = try await suggestionsFixtureSession(identity: "fixture-syncing")
        defer { if let suite { storage?.removePersistentDomain(forName: suite) } }
        await session.refreshSelectedPlayer()
        #expect(session.playerLoadState == .syncing)
        let page = AKSuggestionsController(context: AKContext(
            model: MacAppModel(session: session, storage: nil), navigator: nil, section: .suggestions
        ))
        let window = akJourneyWindow(page)
        defer { window.close() }
        page.reload()
        let state = try #require(qzNativeControl("fst.status", in: page.view))
        #expect(state.accessibilityLabel() == "Updates paused")
        let detail = try #require(state.subviews.first?.subviews.compactMap { $0 as? NSTextField }.first {
            $0.stringValue.contains("still being published")
        })
        #expect(detail.stringValue == "This player's scores are still being published. Check back soon.")
        let retry = try #require(state.subviews.first?.subviews.compactMap { $0 as? NSButton }.first)
        #expect(retry.title == "Retry")
        #expect(!retry.isHidden)
        #expect(page.toolbarActions.isEmpty)
    }

    @Test("Native rankings expose selected identity, action and reading order")
    func rankingsExposeOneNamedNativeRow() throws {
        let table = AKRankingTable(identifier: "fst.full-rankings.rows", title: "Lead Rankings")
        var opened = 0
        table.setRows([
            AKRankingRow(id: "p", rank: 2, name: "Ada", songs: "4 of 8 songs", value: "12,000",
                         detail: nil, selected: true) { opened += 1 },
        ])
        table.selectedIndex = 0
        let row = try #require(table.tableView(table, viewFor: nil, row: 0))
        #expect(row.accessibilityIdentifier() == "fst.rankings.row.p")
        #expect(row.accessibilityLabel() == "Your rank, 2nd, Ada, 4 of 8 songs, 12,000")
        #expect(row.accessibilityRole() == .button)
        #expect(row.accessibilityPerformPress())
        #expect(opened == 1)
        table.setRows([])
        #expect(table.selectionCount == 0)
    }

    @Test("The long rankings fixture supplies the selected account as a native row")
    func longRankingsFixtureIsUsableByNativeRows() throws {
        let entry = try LongRankingsTransport.selectedEntry()
        let row = AKRankingRow.account(entry, metric: .totalscore, selected: true) {}
        #expect(row.id == LongRankingsTransport.selectedAccount)
        #expect(row.rank == LongRankingsTransport.selectedRank)
        #expect(row.accessibilityLabel.contains("Reveal Player"))
        #expect(row.accessibilityLabel.contains("45th"))
    }

    @Test("Native service phase retains the unavailable total as a named static value")
    func servicePhaseKeepsItsUnavailableTotalSpoken() throws {
        let phase = try serviceInfoIndeterminateSnapshot()
        let rows = ServiceInfoRows.make(phase)
        #expect(rows.barPercent == .some(nil))
        let title = try #require(rows.phaseTitle)
        let value = try #require(rows.progressText)
        let native = AKSettingsControls.value(title, value: value, identifier: "fst.settings.service-info.phase")
        #expect(native.accessibilityRole() == .staticText)
        #expect(native.accessibilityLabel() == title)
        #expect(native.accessibilityValue() as? String == ServiceInfoText.progressIndeterminate)
    }

    @Test("Native Settings value and reorder expose their labels and bounded actions")
    func settingsValueAndReorderExposeNativeAccessibility() throws {
        let value = AKSettingsControls.value("Build", value: "123", identifier: "fst.settings.build")
        #expect(value.accessibilityIdentifier() == "fst.settings.build")
        #expect(value.accessibilityRole() == .staticText)
        #expect(value.accessibilityValue() as? String == "123")
        var moved: (Int, Int)?
        let reorder = AKSettingsReorder(identifier: "fst.settings.path-column-order",
                                        values: ["note", "beat"], titles: ["Note", "Beat"]) { moved = ($0, $1) }
        let first = try #require(reorder.arrangedSubviews.first)
        let last = try #require(reorder.arrangedSubviews.last)
        #expect(first.accessibilityValue() as? String == "1 of 2")
        #expect(last.accessibilityValue() as? String == "2 of 2")
        #expect(first.accessibilityCustomActions()?.map(\.name) == ["Move Down"])
        #expect(last.accessibilityCustomActions()?.map(\.name) == ["Move Up"])
        #expect(first.accessibilityCustomActions()?.first?.handler?() == true)
        #expect(moved?.0 == 0 && moved?.1 == 1)
    }

    @Test("Native service failure names the issue and exposes an explicit Retry")
    func serviceFailureExposesNativeRetry() throws {
        var retries = 0
        let state = AKStateView(.failed(.unavailable(retryAfter: nil), "Unavailable")) { retries += 1 }
        let (_, window) = qzWindow(state)
        defer { window.close() }
        #expect(state.accessibilityIdentifier() == "fst.status")
        #expect(state.accessibilityLabel() == "Unavailable")
        let retry = try #require(state.subviews.first?.subviews.compactMap { $0 as? NSButton }.first)
        #expect(retry.title == "Retry")
        retry.performClick(nil)
        #expect(retries == 1)
    }

    @Test("Native What's New exposes ordered notes and a full-width Dismiss action")
    func whatsNewHasNativeNotesAndDismiss() throws {
        let sheet = AKWhatsNewSheetController(context: qzContext(.settings))
        let window = akJourneyWindow(sheet, size: CGSize(width: 620, height: 680))
        defer { window.close() }
        let dismiss = try #require(qzNativeControl("fst.whats-new.dismiss", in: sheet.view) as? NSButton)
        let note = try #require(ReleaseNotes.entries.first?.sections.first?.items.first)
        let nodes = akJourneyAX(sheet.view)
        let noteIndex = try #require(nodes.firstIndex { $0.id == "fst.whats-new.item" && $0.name.contains(note) })
        let dismissIndex = try #require(nodes.firstIndex { $0.id == "fst.whats-new.dismiss" })
        #expect(noteIndex < dismissIndex)
        #expect(dismiss.accessibilityLabel() == "Dismiss")
        #expect(dismiss.accessibilityRole() == .button)
        #expect(dismiss.bounds.width >= 400)
        #expect(akJourneyNamedControls(nodes).isEmpty)
    }

    @Test("Native pager keeps named arrows and a stable page value")
    func nativePagerKeepsNamedArrowsAndPageValue() throws {
        let pager = AKRankingsPager()
        var selected = 0
        pager.onChange = { selected = $0 }
        pager.show(RankingsPagerState(page: 2, totalPages: 3), prefix: "fst.full-rankings")
        let (_, window) = qzWindow(pager)
        defer { window.close() }
        let buttons = try ["first", "previous", "next", "last"].map { action in
            try #require(qzNativeControl("fst.full-rankings.page-\(action)", in: pager) as? NSButton)
        }
        #expect(buttons.count == 4 && buttons.allSatisfy { $0.isEnabled && $0.accessibilityLabel()?.isEmpty == false })
        let next = try #require(qzNativeControl("fst.full-rankings.page-next", in: pager) as? NSButton)
        next.performClick(nil)
        #expect(selected == 3)
        let info = try #require(qzNativeControl("fst.full-rankings.page-info", in: pager))
        #expect(info.accessibilityValue() as? String == "2 of 3")
    }

    @Test("Native ranking rows retain selected identity and stable AX order")
    func nativeRankingRowsRetainIdentityAndSpokenOrder() async throws {
        let table = AKRankingTable(identifier: "fst.full-rankings.rows", title: "Rankings")
        let (_, window) = qzWindow(table)
        defer { window.close() }
        let payload = try spotlightFixtureLeaderboard(spotlightRank: 2)
        let rows = payload.leaderboard.entries.prefix(3).map { AKRankingRow.score($0, selected: $0.rank == 2) {} }
        table.setRows(rows)
        #expect(table.rows.map(\.rank) == [1, 2, 3])
        table.layoutSubtreeIfNeeded()
        let first = try #require(table.view(atColumn: 0, row: 0, makeIfNecessary: true))
        let selected = try #require(table.view(atColumn: 0, row: 1, makeIfNecessary: true))
        try await akJourneyAwait { first.isAccessibilityElement() && selected.isAccessibilityElement() }
        #expect(first.accessibilityLabel()?.hasPrefix("1st, Row 1") == true)
        #expect(selected.accessibilityLabel()?.hasPrefix("Your rank, 2nd, Row 2") == true)
        #expect(selected.accessibilityRole() == .button)
        #expect(selected.accessibilityIdentifier() == "fst.song-leaderboard.row.fixture-spotlight-player")
    }

    @Test("The spotlight fixture selects its public identity and score without a privileged header")
    func nativeSpotlightFixturePreservesSelectedScore() async throws {
        let session = try await spotlightSelectedSession()
        #expect(session.selectedPlayer?.accountId == "fixture-spotlight-player")
        #expect(session.playerLoadState == .available)
        #expect(session.selectedPlayerScores["fixture-pulse"]?[.lead]?.rank == 57)
    }

    @Test("Native song rows expose a named whole button and preserve the first row")
    func nativeSongRowsExposeNamesAndStableSelection() throws {
        let session = qzContext().session
        let list = AKSongsList(identifier: "fst.songs.list")
        let (_, window) = qzWindow(list)
        defer { window.close() }
        let entries = ["One", "Two"].map { title in
            AKSongsEntry(id: title, title: title, subtitle: "Fixture Artist", detail: nil, artwork: nil,
                         highlight: nil, showsShopMembership: false, action: nil, actionID: nil,
                         identifier: "fst.songs.row.\(title)", accessibility: "\(title), Fixture Artist")
        }
        list.update([AKSongsGroup(id: "", title: "", entries: entries)], session: session)
        list.selectedIndex = 0
        list.update([AKSongsGroup(id: "", title: "", entries: Array(entries.reversed()))], session: session)
        #expect(list.selectedIndex == 1 && list.copyText == "One")
        let row = try #require(qzNativeControl("fst.songs.row.One", in: list))
        #expect(row.accessibilityRole() == .button)
        #expect(row.accessibilityLabel() == "One, Fixture Artist")
    }
}
#endif
