#if DEBUG && os(iOS)
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import FestivalAppSupport
@testable import FestivalCore
@testable import FestivalUI

@MainActor
private final class WSSuggestionsNavigator: UKNavigating {
    var routes: [AppRoute] = []
    var focus: [SyncSettingsFocusRequest?] = []
    var sheets: [UIViewController] = []
    func push(_ route: AppRoute) { routes.append(route) }
    func pop() {}
    func replaceTop(with route: AppRoute) {}
    func select(_ section: FestivalSection) {}
    func openDrawer() {}
    func presentProfile() {}
    func presentSheet(_ controller: UIViewController, detents: [UISheetPresentationController.Detent]?) { sheets.append(controller) }
    func openSyncSettings(focusRequest: SyncSettingsFocusRequest?) { focus.append(focusRequest) }
}

@MainActor
private func wsViews(_ root: UIView) -> [UIView] { [root] + root.subviews.flatMap(wsViews) }

@MainActor
private func wsVisibleViews(_ root: UIView) -> [UIView] {
    guard !root.isHidden else { return [] }
    return [root] + root.subviews.flatMap(wsVisibleViews)
}

@MainActor
private func wsView(_ id: String, _ root: UIView) -> UIView? {
    wsVisibleViews(root).first { $0.accessibilityIdentifier == id }
}

@MainActor
private func wsMount(_ vc: UIViewController) -> UIWindow {
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        .first { $0.activationState == .foregroundActive }
        ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    let window = scene.map(UIWindow.init(windowScene:))
        ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
    window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
    window.rootViewController = UINavigationController(rootViewController: vc)
    window.makeKeyAndVisible()
    window.layoutIfNeeded()
    return window
}

@MainActor
private func wsWait(
    _ condition: @MainActor () -> Bool,
    detail: @MainActor () -> String = { "" },
    sourceLocation: SourceLocation = #_sourceLocation
) async throws {
    let deadline = ContinuousClock.now + .seconds(8)
    while ContinuousClock.now < deadline {
        if condition() { return }
        try await Task.sleep(for: .milliseconds(30))
    }
    let extra = detail()
    Issue.record(
        extra.isEmpty ? "Suggestions UIKit state did not settle" : "Suggestions UIKit state did not settle (\(extra))",
        sourceLocation: sourceLocation
    )
}

@Suite("UIKit Suggestions offline and band", .serialized)
@MainActor
struct UKSuggestionsOfflineAndBandTests {
    @Test func unavailableCTAUsesCrossDomainFocusAndRecoversWithoutLeavingPage() async throws {
        let (session, transport, root) = try await WS8SuggestionsFixture.session(band: true, subjectPublication: 7)
        defer { try? FileManager.default.removeItem(at: root) }
        session.syncSettingsStorage.set(true, forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        session.syncSettingsStorage.set(false, forKey: SyncDomainSettings.offlineSuggestions.rawValue)
        let navigator = WSSuggestionsNavigator()
        let page = UKSuggestionsViewController(context: .init(session: session, navigator: navigator), fixedDisplayCount: 2)
        let window = wsMount(page)
        defer { window.isHidden = true }
        try await wsWait { wsView("fst.suggestions.offline-unavailable", page.view) != nil }
        #expect((wsView(OfflineSyncAccessibility.title, page.view) as? UILabel)?.text == "Suggestions Unavailable Offline")
        let cta = try #require(wsView(OfflineSyncAccessibility.settings, page.view) as? UIButton)
        #expect(cta.accessibilityTraits.contains(.button))
        #expect((cta.accessibilityLabel ?? cta.configuration?.title ?? "") == "Open Sync Settings")
        #expect(cta.constraints.contains { $0.firstAttribute == .height && $0.constant >= 44 })
        cta.sendActions(for: .touchUpInside)
        #expect(navigator.focus == [.init(domain: .offlineSuggestions)])
        session.syncSettingsStorage.set(true, forKey: SyncDomainSettings.offlineSuggestions.rawValue)
        session.bumpSyncRevisions([.offlineData])
        try await wsWait { wsView("fst.suggestions.offline-unavailable", page.view) == nil && wsView("fst.suggestions.list", page.view) != nil }
        #expect(transport.requests == 0)
        session.syncSettingsStorage.set(false, forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        session.bumpSyncRevisions([.offlineData])
        try await wsWait { wsView("fst.suggestions.offline-unavailable", page.view) != nil }
        let scoreCTA = try #require(wsView(OfflineSyncAccessibility.settings, page.view) as? UIButton)
        scoreCTA.sendActions(for: .touchUpInside)
        #expect(navigator.focus.last == .some(.init(domain: .selectedProfileScores)))
        #expect(transport.requests == 0)
    }

    @Test func coldBandListFilterSubjectSwitchAndSongNavigation() async throws {
        let previousFilter = PagePreferenceStore().value(PagePreferences.suggestionsFilter)
        defer { PagePreferenceStore().set(PagePreferences.suggestionsFilter, previousFilter) }
        PagePreferenceStore().set(PagePreferences.suggestionsFilter, .defaults())

        let (session, transport, root) = try await WS8SuggestionsFixture.session(
            band: true,
            subjectPublication: nil,
            bandEntriesJSON: WS8SuggestionsFixture.deterministicBandEntriesJSON(count: 90),
            songCount: 180
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await WS8SuggestionsFixture.seedBoth(
            session.offlineStore,
            publication: 7,
            rivals: true,
            bandEntriesJSON: WS8SuggestionsFixture.deterministicBandEntriesJSON(count: 90)
        )
        let navigator = WSSuggestionsNavigator()
        let page = UKSuggestionsViewController(context: .init(session: session, navigator: navigator), fixedDisplayCount: 2)
        let window = wsMount(page)
        defer { window.isHidden = true }
        try await wsWait {
            wsView("fst.suggestions.list", page.view) != nil
                && !page.pageTools.isEmpty
                && wsViews(page.view).contains { $0 is UKSuggestionSongRowView }
        }

        // Verify real cold offline band pagination in UIKit: page 1 mounts compact batch (section 0),
        // and UIKit continuation populates page 2 band categories into section 1 (.continuations) with 0 HTTP.
        let collection = try #require(wsView("fst.suggestions.list", page.view) as? UICollectionView)
        #expect(collection.numberOfItems(inSection: 0) == 1)
        page.requestContinuation(reason: .scroll)
        try await wsWait {
            collection.numberOfSections > 1 && collection.numberOfItems(inSection: 1) >= 6
        }
        #expect(transport.requests == 0)

        // Real rendered song row tap inside page.view pushes .songDetail.
        let renderedRow = try #require(wsViews(page.view).compactMap { $0 as? UKSuggestionSongRowView }.first)
        #expect(renderedRow.accessibilityTraits.contains(.button))
        #expect(renderedRow.frame.height >= 44)
        #expect(!(renderedRow.accessibilityLabel ?? "").contains(", ,"))
        renderedRow.sendActions(for: .touchUpInside)
        #expect(navigator.routes.count == 1)
        if case .songDetail = navigator.routes.first {} else {
            Issue.record("Expected .songDetail route from real rendered suggestion row tap, got \(String(describing: navigator.routes))")
        }

        // Real Filter button tap presents UKSuggestionsFilterViewController, toggles a band switch, and updates active tool tint.
        let filterTool = try #require(page.pageTools.first?.item)
        #expect(filterTool.accessibilityIdentifier == "fst.suggestions.filter-button")
        #expect(filterTool.tintColor == nil)
        filterTool.primaryAction?.performWithSender(filterTool, target: nil)
        try await wsWait { page.presentedViewController != nil }
        let presented = try #require(page.presentedViewController)
        presented.view.layoutIfNeeded()
        let types = SuggestionCategoryType.bandCases
        #expect(types.count == 6)
        for type in types {
            #expect(wsView("fst.suggestions.filter.type.\(type.rawValue)", presented.view) != nil)
        }
        #expect(wsView("fst.suggestions.filter.reset", presented.view) != nil)
        #expect(wsView("fst.suggestions.filter.instrument.Solo_Guitar", presented.view) == nil)
        #expect(wsView("fst.suggestions.filter.instrument-picker", presented.view) == nil)
        #expect(wsView("fst.suggestions.filter.type.songRivals", presented.view) == nil)

        let nearFCRow = try #require(wsView("fst.suggestions.filter.type.nearFC", presented.view))
        let toggle = try #require((nearFCRow as? UISwitch) ?? wsViews(nearFCRow).compactMap { $0 as? UISwitch }.first)
        #expect(toggle.isOn)
        toggle.setOn(false, animated: false)
        toggle.sendActions(for: .valueChanged)
        try await wsWait { page.pageTools.first?.item.tintColor != nil }

        let resetView = try #require(wsView("fst.suggestions.filter.reset", presented.view))
        let resetControl = try #require(
            (resetView as? UIControl) ?? wsViews(resetView).compactMap { $0 as? UIControl }.first
        )
        resetControl.sendActions(for: .touchUpInside)
        try await wsWait { page.pageTools.first?.item.tintColor == nil && toggle.isOn }
        page.dismiss(animated: false)
        try await wsWait { page.presentedViewController == nil }

        // Real AX5 dynamic-type non-truncation & badge accessibility labels.
        let song = try #require(session.committedCatalogPayload?.catalog.songs.first { $0.songId == "s1" })
        let axRow = UKSuggestionSongRowView(
            item: .init(song: song, instrument: nil, stars: 5, percent: 95, fullCombo: false, percentileDisplay: "Top 5%"),
            session: session, categoryKey: "band_near_fc", categoryInstrument: nil, currentSeason: 2, visibleInstruments: []
        )
        #expect(axRow.accessibilityLabel?.contains("Song 1") == true)
        #expect(axRow.accessibilityLabel?.contains("Accuracy 95 percent") == true)
        #expect(!(axRow.accessibilityLabel ?? "").contains(", ,"))
        let axHost = UIView(frame: CGRect(x: 0, y: 0, width: 361, height: 600))
        window.addSubview(axHost)
        defer { axHost.removeFromSuperview() }
        axRow.translatesAutoresizingMaskIntoConstraints = false
        axHost.addSubview(axRow)
        NSLayoutConstraint.activate([
            axRow.topAnchor.constraint(equalTo: axHost.topAnchor),
            axRow.leadingAnchor.constraint(equalTo: axHost.leadingAnchor),
            axRow.trailingAnchor.constraint(equalTo: axHost.trailingAnchor),
        ])
        axHost.traitOverrides.preferredContentSizeCategory = .large
        axHost.updateTraitsIfNeeded()
        axRow.updateTraitsIfNeeded()
        axHost.layoutIfNeeded()
        let standardSize = axRow.systemLayoutSizeFitting(
            CGSize(width: 361, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
        )
        axHost.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        axHost.updateTraitsIfNeeded()
        axRow.updateTraitsIfNeeded()
        axHost.setNeedsLayout()
        axHost.layoutIfNeeded()
        let ax5Size = axRow.systemLayoutSizeFitting(
            CGSize(width: 361, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
        )
        #expect(axRow.traitCollection.preferredContentSizeCategory == .accessibilityExtraExtraExtraLarge)
        #expect(ax5Size.height > standardSize.height)
        #expect(ax5Size.height >= 44)
        #expect(axRow.bounds.height >= ax5Size.height - 1)
        for label in wsViews(axRow).compactMap({ $0 as? UILabel }) where !label.isHidden && !(label.text ?? "").isEmpty {
            let labelFrameInRow = label.convert(label.bounds, to: axRow)
            #expect(labelFrameInRow.minY >= -1 && labelFrameInRow.maxY <= axRow.bounds.height + 1)
            #expect(labelFrameInRow.minX >= -1 && labelFrameInRow.maxX <= axRow.bounds.width + 1)
            let needed = label.sizeThatFits(CGSize(width: max(label.bounds.width, 1), height: .greatestFiniteMagnitude))
            #expect(needed.height <= label.bounds.height + 2)
            #expect(label.numberOfLines == 0 || needed.width <= label.bounds.width + 2)
        }

        let percentile = UKSuggestionSongRowView(item: .init(song: song, instrument: nil, percentileDisplay: "Top 5%"),
            session: session, categoryKey: "band_pct_push", categoryInstrument: nil, currentSeason: 2, visibleInstruments: [])
        #expect(percentile.accessibilityLabel?.contains("Top 5%") == true)
        let stale = UKSuggestionSongRowView(item: .init(song: song, instrument: nil), session: session,
            categoryKey: "band_stale", categoryInstrument: nil, currentSeason: 2, visibleInstruments: [],
            scoresBySong: ["s1": [.lead: try JSONDecoder().decode(PlayerScore.self, from: Data(#"{"si":"s1","ins":"01","sc":100,"sn":1}"#.utf8))]])
        #expect(stale.accessibilityLabel?.contains("Season 1") == true)

        // Subject transitions: band -> clear -> band -> player (band -> player) -> unsynced band, all 0 HTTP.
        session.dispatchPublication(.clearSelectedBand)
        try await wsWait { wsView("fst.suggestions.empty", page.view) != nil }
        session.dispatchPublication(.selectDebugBand(WS8SuggestionsFixture.band))
        try await wsWait { wsView("fst.suggestions.empty", page.view) == nil && wsView("fst.suggestions.list", page.view) != nil }
        session.dispatchPublication(.clearSelectedBand)
        session.dispatchPublication(.restoreSelectedPlayer(try WS8SuggestionsFixture.player()))
        try await wsWait {
            session.selectedBand == nil && session.selectedPlayer != nil
                && wsView("fst.suggestions.list", page.view) != nil
                && !page.pageTools.isEmpty
        }
        session.dispatchPublication(.deselectPlayer)
        session.dispatchPublication(.selectDebugBand(.init(bandType: .trios, teamKey: "other-team", displayName: "Other Band")))
        try await wsWait { session.selectedBand?.teamKey == "other-team" && wsView("fst.suggestions.offline-unavailable", page.view) != nil }
        #expect(transport.requests == 0)
    }

    @Test func rootShellExposesSuggestionsForBandAndHidesStatisticsRivalsCompete() async throws {
        let root = UKRootViewController()
        root.session.dataRouter.updateConnectivity(.offline)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        root.loadViewIfNeeded()
        window.layoutIfNeeded()

        root.session.dispatchPublication(.deselectPlayer)
        root.session.dispatchPublication(.selectDebugBand(WS8SuggestionsFixture.band))
        try await wsWait { root.sections.contains(.suggestions) && !root.sections.contains(.statistics) }
        #expect(root.sections.contains(.suggestions))
        #expect(!root.sections.contains(.statistics))
        #expect(!root.sections.contains(.rivals))
        #expect(!root.sections.contains(.compete))
        let bandDrawer = DrawerMenu.browse(profile: .band, visibleSections: root.sections, hideShop: false)
        #expect(bandDrawer.contains { $0.intent == .select(.suggestions) })
        #expect(!bandDrawer.contains { $0.id == FestivalSection.statistics.rawValue })
        #expect(!bandDrawer.contains { $0.id == FestivalSection.rivals.rawValue })
        #expect(!bandDrawer.contains { $0.id == FestivalSection.compete.rawValue })

        // Attempting to open player-only Statistics route in band mode is rejected by root navigation.
        let navsBefore = (root.tabs.viewControllers ?? []).compactMap { $0 as? UINavigationController }.map(\.viewControllers.count)
        root.openRoute(.statistics, animated: false)
        let navsAfter = (root.tabs.viewControllers ?? []).compactMap { $0 as? UINavigationController }.map(\.viewControllers.count)
        #expect(navsAfter == navsBefore)
        #expect(!(root.tabs.viewControllers ?? []).compactMap { $0 as? UINavigationController }
            .flatMap(\.viewControllers).contains { $0 is UKStatisticsViewController })

        root.session.dispatchPublication(.clearSelectedBand)
        root.session.dispatchPublication(.restoreSelectedPlayer(try WS8SuggestionsFixture.player()))
        try await wsWait { root.sections.contains(.compete) }
        #expect(root.sections.contains(.suggestions))
        #expect(root.sections.contains(.compete))
        let playerDrawer = DrawerMenu.browse(profile: .player, visibleSections: root.sections, hideShop: false)
        #expect(playerDrawer.contains { $0.id == FestivalSection.rivals.rawValue })
    }

    @Test func coldOfflineUIKitPaginationInitialBatchAndPullToRefresh() async throws {
        let (session, transport, root) = try await WS8SuggestionsFixture.session(
            band: false, rivals: true, subjectPublication: 7, songCount: 240, multiPage: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let page = UKSuggestionsViewController(context: .init(session: session), fixedDisplayCount: 10)
        let window = wsMount(page)
        defer { window.isHidden = true }
        try await wsWait {
            guard let collection = wsView("fst.suggestions.list", page.view) as? UICollectionView else { return false }
            return collection.visibleCells.contains { $0 is UKSuggestionInitialBatchCell }
                && collection.numberOfSections > 1
                && collection.numberOfItems(inSection: 1) == 0
        }
        let collection = try #require(wsView("fst.suggestions.list", page.view) as? UICollectionView)
        let initialItems = (0..<collection.numberOfSections).reduce(0) { $0 + collection.numberOfItems(inSection: $1) }
        #expect(initialItems == 1)

        try await wsWait {
            if collection.numberOfItems(inSection: 1) > 0 { return true }
            page.requestContinuation(reason: .scroll)
            return false
        }
        let afterItems = (0..<collection.numberOfSections).reduce(0) { $0 + collection.numberOfItems(inSection: $1) }
        #expect(afterItems > initialItems)

        let refreshControl = try #require(collection.refreshControl)
        refreshControl.beginRefreshing()
        refreshControl.sendActions(for: .valueChanged)
        try await wsWait { !refreshControl.isRefreshing && wsView("fst.suggestions.list", page.view) != nil }
        #expect(wsViews(page.view).contains { $0 is UKSuggestionCardView })
        #expect(transport.requests == 0)
    }

    @Test func reconnectingOnlineExitsUnavailableWithoutLeavingPage() async throws {
        let (session, transport, root) = try await WS8SuggestionsFixture.session(band: true, subjectPublication: 7)
        defer { try? FileManager.default.removeItem(at: root) }
        session.syncSettingsStorage.set(false, forKey: SyncDomainSettings.offlineSuggestions.rawValue)
        let page = UKSuggestionsViewController(context: .init(session: session), fixedDisplayCount: 2)
        let window = wsMount(page)
        defer { window.isHidden = true }
        try await wsWait { wsView("fst.suggestions.offline-unavailable", page.view) != nil }
        transport.goOnline()
        let fresh = try #require(try await session.songsStore.catalogPayload())
        session.setPublicationForTesting(publicationId: 7)
        session.committedCatalog = fresh
        session.dataRouter.updateConnectivity(.online)
        session.bumpSyncRevisions([.publication, .songs, .offlineData])
        try await Task.sleep(for: .seconds(1))
        #expect(session.dataRouter.connectivity == .online)
        #expect(session.bandLoadState == .available)
        let allowed = ["/api/publication", "/api/songs", "/api/rankings/bands/Band_Duets/\(WS8SuggestionsFixture.team)/song-rows"]
        #expect(transport.requestedPaths.allSatisfy { allowed.contains($0) })
        try await wsWait { wsView("fst.suggestions.offline-unavailable", page.view) == nil && !page.pageTools.isEmpty }
        #expect(wsView("fst.suggestions.list", page.view) != nil)
    }

    @Test func publicationMismatchShowsPausedAndRecoversAfterMatchingSubject() async throws {
        // Case 1: Startup mismatch shows full paused state and recovers once matching publication arrives.
        let (session, _, root) = try await WS8SuggestionsFixture.session(band: true, subjectPublication: 6)
        defer { try? FileManager.default.removeItem(at: root) }
        let page = UKSuggestionsViewController(context: .init(session: session), fixedDisplayCount: 2)
        let window = wsMount(page)
        defer { window.isHidden = true }
        try await wsWait { wsView("fst.suggestions.paused", page.view) != nil }
        #expect(page.pageTools.isEmpty)
        try await WS8SuggestionsFixture.seed(session.offlineStore, publication: 7, band: true)
        session.bumpSyncRevisions([.selectedBandScores, .offlineData])
        try await wsWait {
            wsView("fst.suggestions.paused", page.view) == nil
                && !page.pageTools.isEmpty
                && wsViews(page.view).contains { $0 is UKSuggestionSongRowView }
        }

        // Case 2: Mounted loaded mix rolls catalogue to pub 8 while band scores stay at pub 7 ->
        // paused banner appears ABOVE retained cards, Filter is hidden, and matching pub 8 clears the banner.
        try await WS8SuggestionsFixture.advanceOfflineSongs(session, publication: 8)
        session.bumpSyncRevisions([.songs, .publication])
        try await wsWait {
            wsView("fst.suggestions.paused", page.view) != nil
                && wsView("fst.suggestions.list", page.view) != nil
                && wsViews(page.view).contains { $0 is UKSuggestionSongRowView }
        }
        #expect(page.pageTools.isEmpty)

        try await WS8SuggestionsFixture.seed(session.offlineStore, publication: 8, band: true, includeBandSummary: true)
        await session.refreshSelectedBand()
        session.bumpSyncRevisions([.selectedBandScores, .offlineData])
        try await wsWait {
            wsView("fst.suggestions.paused", page.view) == nil
                && !page.pageTools.isEmpty
                && wsViews(page.view).contains { $0 is UKSuggestionSongRowView }
        }
    }

    @Test func accessibilityFocusNotificationsAcrossUnavailablePausedAndRecoveryTransitions() async throws {
        var focusedElement: Any?
        var focusPosts: [(UIAccessibility.Notification, Any?)] = []
        let installHooks: (UKSuggestionsViewController) -> Void = { controller in
            controller.debugVoiceOverRunning = { true }
            controller.debugFocusedVoiceOverElement = { focusedElement }
            controller.debugPostAccessibilityNotification = { notification, argument in
                if notification == .layoutChanged || notification == .screenChanged {
                    focusPosts.append((notification, argument))
                    if let target = argument as? UIView {
                        focusedElement = target
                    }
                }
            }
        }

        // 1. Loaded collection -> Offline Unavailable -> Loaded Recovery.
        let (session, _, root) = try await WS8SuggestionsFixture.session(
            band: true, subjectPublication: 7,
            bandEntriesJSON: WS8SuggestionsFixture.deterministicBandEntriesJSON(count: 90), songCount: 180
        )
        defer { try? FileManager.default.removeItem(at: root) }
        session.syncSettingsStorage.set(true, forKey: SyncDomainSettings.offlineSuggestions.rawValue)
        session.syncSettingsStorage.set(true, forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        let page = UKSuggestionsViewController(context: .init(session: session), fixedDisplayCount: 2)
        installHooks(page)
        let window = wsMount(page)
        defer { window.isHidden = true }
        try await wsWait {
            wsView("fst.suggestions.list", page.view) != nil
                && wsViews(page.view).contains { $0 is UKSuggestionSongRowView }
        }
        let collection = try #require(wsView("fst.suggestions.list", page.view) as? UICollectionView)
        let initialRow = try #require(wsViews(page.view).compactMap { $0 as? UKSuggestionSongRowView }.first)
        focusedElement = initialRow
        focusPosts.removeAll()

        // Loaded -> Offline Unavailable: moves focus cleanly to the mounted unavailable overlay.
        session.syncSettingsStorage.set(false, forKey: SyncDomainSettings.offlineSuggestions.rawValue)
        session.bumpSyncRevisions([.offlineData])
        try await wsWait { wsView("fst.suggestions.offline-unavailable", page.view) != nil }
        let unavailableOverlay = try #require(wsView("fst.suggestions.offline-unavailable", page.view))
        #expect(focusPosts.last?.0 == .layoutChanged)
        let unavailableTarget = try #require(focusPosts.last?.1 as? UIView)
        #expect(unavailableTarget === unavailableOverlay || unavailableTarget.isDescendant(of: unavailableOverlay))
        #expect(unavailableTarget.window != nil)

        // Offline Unavailable (focus on CTA button) -> Loaded Recovery: moves focus off removed overlay onto mounted list.
        let cta = try #require(wsView(OfflineSyncAccessibility.settings, page.view))
        focusedElement = cta
        focusPosts.removeAll()
        session.syncSettingsStorage.set(true, forKey: SyncDomainSettings.offlineSuggestions.rawValue)
        session.bumpSyncRevisions([.offlineData])
        try await wsWait {
            wsView("fst.suggestions.offline-unavailable", page.view) == nil
                && wsView("fst.suggestions.list", page.view) != nil
                && !collection.isHidden
        }
        #expect(focusPosts.last?.0 == .layoutChanged)
        let recoveredTarget = try #require(focusPosts.last?.1 as? UIView)
        #expect(recoveredTarget === collection || recoveredTarget.isDescendant(of: collection))
        #expect(recoveredTarget.window != nil)

        // 2. Loaded -> Retained Pause Banner -> Banner-focused Recovery.
        let mountedRow = try #require(wsViews(collection).compactMap { $0 as? UKSuggestionSongRowView }.first)
        focusedElement = mountedRow
        focusPosts.removeAll()
        try await WS8SuggestionsFixture.advanceOfflineSongs(session, publication: 8, count: 180)
        session.bumpSyncRevisions([.songs, .publication])
        try await wsWait {
            wsView("fst.suggestions.paused", page.view) != nil
                && !collection.isHidden
        }
        #expect(focusPosts.contains { $0.0 == .layoutChanged })
        #expect(mountedRow.window != nil)

        let pauseBanner = try #require(wsView("fst.suggestions.paused", collection))
        focusedElement = pauseBanner
        focusPosts.removeAll()
        try await WS8SuggestionsFixture.seed(
            session.offlineStore, publication: 8, band: true,
            bandEntriesJSON: WS8SuggestionsFixture.deterministicBandEntriesJSON(count: 90), includeBandSummary: true
        )
        await session.refreshSelectedBand()
        session.bumpSyncRevisions([.selectedBandScores, .offlineData])
        try await wsWait { wsView("fst.suggestions.paused", page.view) == nil }
        #expect(focusPosts.last?.0 == .layoutChanged)
        let postBannerTarget = try #require(focusPosts.last?.1 as? UIView)
        #expect(postBannerTarget === collection || postBannerTarget.isDescendant(of: collection))
        #expect(postBannerTarget.window != nil)

        // 3. Cold Paused Overlay -> Loaded Recovery moves focus cleanly onto mounted list.
        let (pausedSession, _, pausedRoot) = try await WS8SuggestionsFixture.session(band: true, subjectPublication: 6)
        defer { try? FileManager.default.removeItem(at: pausedRoot) }
        let pausedPage = UKSuggestionsViewController(context: .init(session: pausedSession), fixedDisplayCount: 2)
        installHooks(pausedPage)
        let pausedWindow = wsMount(pausedPage)
        defer { pausedWindow.isHidden = true }
        try await wsWait { wsView("fst.suggestions.paused", pausedPage.view) != nil }
        let pausedOverlay = try #require(wsView("fst.suggestions.paused", pausedPage.view))
        focusedElement = pausedOverlay
        focusPosts.removeAll()
        try await WS8SuggestionsFixture.seed(pausedSession.offlineStore, publication: 7, band: true)
        pausedSession.bumpSyncRevisions([.selectedBandScores, .offlineData])
        try await wsWait {
            wsView("fst.suggestions.paused", pausedPage.view) == nil
                && wsView("fst.suggestions.list", pausedPage.view) != nil
        }
        let pausedCollection = try #require(wsView("fst.suggestions.list", pausedPage.view) as? UICollectionView)
        #expect(focusPosts.last?.0 == .layoutChanged)
        let recoveredPausedTarget = try #require(focusPosts.last?.1 as? UIView)
        #expect(recoveredPausedTarget === pausedCollection || recoveredPausedTarget.isDescendant(of: pausedCollection))
        #expect(recoveredPausedTarget.window != nil)
    }

    @Test func voiceOverFocusGuardsPreventExternalFocusStealingAndInactiveTransitions() async throws {
        var voiceOverOn = true
        var focusedElement: Any?
        var focusPosts: [(UIAccessibility.Notification, Any?)] = []

        let (session, _, root) = try await WS8SuggestionsFixture.session(
            band: true, subjectPublication: 7,
            bandEntriesJSON: WS8SuggestionsFixture.deterministicBandEntriesJSON(count: 90), songCount: 180
        )
        defer { try? FileManager.default.removeItem(at: root) }
        session.syncSettingsStorage.set(false, forKey: SyncDomainSettings.offlineSuggestions.rawValue)
        let page = UKSuggestionsViewController(context: .init(session: session), fixedDisplayCount: 2)
        page.debugVoiceOverRunning = { voiceOverOn }
        page.debugFocusedVoiceOverElement = { focusedElement }
        page.debugPostAccessibilityNotification = { notification, argument in
            if notification == .layoutChanged || notification == .screenChanged {
                focusPosts.append((notification, argument))
            }
        }
        let window = wsMount(page)
        defer { window.isHidden = true }
        let externalToolbarButton = UIButton(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        window.addSubview(externalToolbarButton)
        defer { externalToolbarButton.removeFromSuperview() }
        let externalA11yElement = UIAccessibilityElement(accessibilityContainer: externalToolbarButton)

        // A. External UIView focus (e.g. nav/toolbar control) is NOT stolen on delayed recovery.
        try await wsWait { wsView("fst.suggestions.offline-unavailable", page.view) != nil }
        focusedElement = externalToolbarButton
        focusPosts.removeAll()
        session.syncSettingsStorage.set(true, forKey: SyncDomainSettings.offlineSuggestions.rawValue)
        session.bumpSyncRevisions([.offlineData])
        try await wsWait { wsView("fst.suggestions.offline-unavailable", page.view) == nil && wsView("fst.suggestions.list", page.view) != nil }
        #expect(focusPosts.isEmpty)

        // B. External non-UIView UIAccessibilityElement focus is NOT stolen on retained-pause banner insertion.
        focusedElement = externalA11yElement
        focusPosts.removeAll()
        try await WS8SuggestionsFixture.advanceOfflineSongs(session, publication: 8, count: 180)
        session.bumpSyncRevisions([.songs, .publication])
        try await wsWait { wsView("fst.suggestions.paused", page.view) != nil }
        #expect(focusPosts.isEmpty)

        // C. External non-UIView focus is NOT stolen when paused banner clears or when a modal sheet is presented.
        let modal = UIViewController()
        page.present(modal, animated: false)
        try await wsWait { page.presentedViewController === modal }
        focusedElement = wsView("fst.suggestions.paused", page.view)
        focusPosts.removeAll()
        try await WS8SuggestionsFixture.seed(
            session.offlineStore, publication: 8, band: true,
            bandEntriesJSON: WS8SuggestionsFixture.deterministicBandEntriesJSON(count: 90), includeBandSummary: true
        )
        await session.refreshSelectedBand()
        session.bumpSyncRevisions([.selectedBandScores, .offlineData])
        try await wsWait { wsView("fst.suggestions.paused", page.view) == nil }
        #expect(focusPosts.isEmpty)
        page.dismiss(animated: false)
        try await wsWait { page.presentedViewController == nil }

        // D. VoiceOver turned off during recovery posts nothing.
        session.syncSettingsStorage.set(false, forKey: SyncDomainSettings.offlineSuggestions.rawValue)
        session.bumpSyncRevisions([.offlineData])
        try await wsWait { wsView("fst.suggestions.offline-unavailable", page.view) != nil }
        focusedElement = wsView(OfflineSyncAccessibility.settings, page.view)
        voiceOverOn = false
        focusPosts.removeAll()
        session.syncSettingsStorage.set(true, forKey: SyncDomainSettings.offlineSuggestions.rawValue)
        session.bumpSyncRevisions([.offlineData])
        try await wsWait { wsView("fst.suggestions.offline-unavailable", page.view) == nil && wsView("fst.suggestions.list", page.view) != nil }
        #expect(focusPosts.isEmpty)

        // E. Leaving the page (viewWillDisappear) cancels pending focus transfer even if VoiceOver is on.
        voiceOverOn = true
        session.syncSettingsStorage.set(false, forKey: SyncDomainSettings.offlineSuggestions.rawValue)
        session.bumpSyncRevisions([.offlineData])
        try await wsWait { wsView("fst.suggestions.offline-unavailable", page.view) != nil }
        focusedElement = wsView(OfflineSyncAccessibility.settings, page.view)
        focusPosts.removeAll()
        page.viewWillDisappear(false)
        // Push a covering VC on the nav controller so view is no longer active when recovery finishes.
        let pushed = UIViewController()
        page.navigationController?.pushViewController(pushed, animated: false)
        session.syncSettingsStorage.set(true, forKey: SyncDomainSettings.offlineSuggestions.rawValue)
        session.bumpSyncRevisions([.offlineData])
        try await wsWait { wsView("fst.suggestions.offline-unavailable", page.view) == nil }
        #expect(focusPosts.isEmpty)
    }

    @Test func filteredEmptyMixStillDisclosesRetainedPauseInUIKitForExhaustedAndNonExhaustedMixes() async throws {
        let hideAll = SuggestionFilterSettings(globalTypeOff: Set(SuggestionCategoryType.allCases.map(\.rawValue)))

        // 1. Non-exhausted filtered-empty mix (hasMore == true, underlying categories non-empty, visibleList empty).
        do {
            let (session, transport, root) = try await WS8SuggestionsFixture.session(
                publication: 7, band: false, rivals: false, subjectPublication: 7, songCount: 180, multiPage: true
            )
            defer { try? FileManager.default.removeItem(at: root) }
            PagePreferenceStore(defaults: session.syncSettingsStorage).set(PagePreferences.suggestionsFilter, hideAll)
            let page = UKSuggestionsViewController(context: .init(session: session), fixedDisplayCount: 2)
            let window = wsMount(page)
            defer { window.isHidden = true }
            try await wsWait {
                wsView("fst.suggestions.no-results", page.view) != nil
                    && page.debugMixState.categoriesCount > 0
                    && page.debugMixState.visibleCount == 0
            }
            #expect(page.debugMixState.hasMore)

            // Same-subject publication rollover: must replace "No Suggestions" with the canonical paused disclosure.
            try await WS8SuggestionsFixture.advanceOfflineSongs(session, publication: 8, count: 180)
            session.bumpSyncRevisions([.songs, .publication])
            try await wsWait {
                wsView("fst.suggestions.paused", page.view) != nil
                    && wsView("fst.suggestions.no-results", page.view) == nil
                    && page.debugMixState.hasRetainedPause
            }

            // Matching publication 8 scores clear the paused overlay.
            try await WS8SuggestionsFixture.seed(session.offlineStore, publication: 8, band: false, rivals: false)
            await session.refreshSelectedPlayer()
            session.bumpSyncRevisions([.selectedPlayerScores, .offlineData])
            try await wsWait {
                wsView("fst.suggestions.paused", page.view) == nil
                    && wsView("fst.suggestions.no-results", page.view) != nil
                    && !page.debugMixState.hasRetainedPause
            }
            #expect(transport.requests == 0)
        }

        // 2. Exhausted filtered-empty mix (hasMore == false, underlying categories non-empty, visibleList empty).
        do {
            let (session, transport, root) = try await WS8SuggestionsFixture.session(
                publication: 7, band: false, rivals: false, subjectPublication: 7, songCount: 10, multiPage: false
            )
            defer { try? FileManager.default.removeItem(at: root) }
            PagePreferenceStore(defaults: session.syncSettingsStorage).set(PagePreferences.suggestionsFilter, hideAll)
            let page = UKSuggestionsViewController(context: .init(session: session), fixedDisplayCount: 2)
            let window = wsMount(page)
            defer { window.isHidden = true }
            try await wsWait {
                wsView("fst.suggestions.no-results", page.view) != nil
                    && page.debugMixState.categoriesCount > 0
                    && page.debugMixState.visibleCount == 0
                    && !page.debugMixState.hasMore
            }

            // Same-subject publication rollover: must disclose the paused state instead of "No Suggestions".
            try await WS8SuggestionsFixture.advanceOfflineSongs(session, publication: 8, count: 10)
            session.bumpSyncRevisions([.songs, .publication])
            try await wsWait {
                wsView("fst.suggestions.paused", page.view) != nil
                    && wsView("fst.suggestions.no-results", page.view) == nil
                    && page.debugMixState.hasRetainedPause
            }

            // Matching publication 8 scores clear the paused overlay.
            try await WS8SuggestionsFixture.seed(session.offlineStore, publication: 8, band: false, rivals: false)
            await session.refreshSelectedPlayer()
            session.bumpSyncRevisions([.selectedPlayerScores, .offlineData])
            try await wsWait {
                wsView("fst.suggestions.paused", page.view) == nil
                    && wsView("fst.suggestions.no-results", page.view) != nil
                    && !page.debugMixState.hasRetainedPause
            }
            #expect(transport.requests == 0)
        }
    }

    @Test func exhaustedVisibleUIKitMixHidesStartNewMixFooterDuringRetainedPauseAndRestoresOnRecovery() async throws {
        let (session, transport, root) = try await WS8SuggestionsFixture.session(
            publication: 7, band: false, rivals: false, subjectPublication: 7, songCount: 3, multiPage: false
        )
        defer { try? FileManager.default.removeItem(at: root) }

        let page = UKSuggestionsViewController(context: .init(session: session), fixedDisplayCount: 2)
        let window = wsMount(page)
        defer { window.isHidden = true }

        try await wsWait {
            wsView("fst.suggestions.list", page.view) != nil && page.debugMixState.visibleCount > 0
        }

        // Exhaust the finite visible mix via UIKit continuation so the "Start New Mix" footer appears.
        let deadline = ContinuousClock.now + .seconds(8)
        while page.debugMixState.hasMore && ContinuousClock.now < deadline {
            page.requestContinuation(reason: .boundary)
            try await Task.sleep(for: .milliseconds(30))
        }
        try await wsWait {
            !page.debugMixState.hasMore && page.debugHasExhaustedFooter && !page.debugMixState.hasRetainedPause
        }

        let collection = try #require(wsView("fst.suggestions.list", page.view) as? UICollectionView)
        collection.layoutIfNeeded()
        let footerSection = collection.numberOfSections - 1
        collection.scrollToItem(at: IndexPath(item: 0, section: footerSection), at: .bottom, animated: false)
        collection.layoutIfNeeded()
        try await wsWait {
            wsView("fst.suggestions.start-new-mix", page.view) != nil
        }

        // Same-subject publication rollover retains visible cards, discloses the pause banner, and hides Start New Mix.
        try await WS8SuggestionsFixture.advanceOfflineSongs(session, publication: 8, count: 3)
        session.bumpSyncRevisions([.songs, .publication])
        try await wsWait {
            page.debugMixState.hasRetainedPause
                && page.debugMixState.visibleCount > 0
                && !page.debugHasExhaustedFooter
        }
        collection.scrollToItem(at: IndexPath(item: 0, section: 0), at: .top, animated: false)
        collection.layoutIfNeeded()
        try await wsWait {
            wsView("fst.suggestions.paused", page.view) != nil
        }
        let pausedBottomY = max(
            -collection.adjustedContentInset.top,
            collection.contentSize.height - collection.bounds.height + collection.adjustedContentInset.bottom
        )
        collection.setContentOffset(CGPoint(x: 0, y: pausedBottomY), animated: false)
        collection.layoutIfNeeded()
        #expect(wsView("fst.suggestions.start-new-mix", page.view) == nil)

        // Matching publication 8 scores clear the pause banner and restore the exhausted Start New Mix footer.
        try await WS8SuggestionsFixture.seed(session.offlineStore, publication: 8, band: false, rivals: false)
        await session.refreshSelectedPlayer()
        session.bumpSyncRevisions([.selectedPlayerScores, .offlineData])
        try await wsWait {
            !page.debugMixState.hasRetainedPause
                && page.debugMixState.visibleCount > 0
                && !page.debugMixState.hasMore
                && page.debugHasExhaustedFooter
        }
        collection.setContentOffset(CGPoint(x: 0, y: -collection.adjustedContentInset.top), animated: false)
        collection.layoutIfNeeded()
        try await wsWait {
            wsView("fst.suggestions.paused", page.view) == nil
        }
        let recoveredFooterSection = collection.numberOfSections - 1
        collection.scrollToItem(at: IndexPath(item: 0, section: recoveredFooterSection), at: .bottom, animated: false)
        collection.layoutIfNeeded()
        try await wsWait {
            wsView("fst.suggestions.start-new-mix", page.view) != nil
        }
        #expect(transport.requests == 0)
    }

    @Test func duoCarouselPaneDisclosesRetainedPauseIncludingFilteredEmptyAndIsolatesPlayerSwitch() async throws {
        let hideAll = SuggestionFilterSettings(globalTypeOff: Set(SuggestionCategoryType.allCases.map(\.rawValue)))

        // 1. Non-empty Duo carousel: retained pause banner, paging/end-card suppression, recovery, and mismatched player switch isolation.
        do {
            let (session, transport, root) = try await WS8SuggestionsFixture.session(
                publication: 7, band: false, rivals: false, subjectPublication: 7, songCount: 60
            )
            defer { try? FileManager.default.removeItem(at: root) }
            try await WS8SuggestionsFixture.seedPlayer(session.offlineStore, accountId: WS8SuggestionsFixture.playerB_ID, publication: 6)

            let appStorageSuite = "ws8.dual.ios.nonempty.\(UUID().uuidString)"
            let appStorage = UserDefaults(suiteName: appStorageSuite)!
            defer { appStorage.removePersistentDomain(forName: appStorageSuite) }
            appStorage.set(true, forKey: "fst.accessibility.reduceMotion")

            var latestProbe: SuggestionsCarouselPane.DebugProbe?
            let host = UIHostingController(
                rootView: NavigationStack {
                    SuggestionsCarouselPane(session: session, source: .all) { probe in
                        latestProbe = probe
                    }
                }
                .defaultAppStorage(appStorage)
            )
            let window = wsMount(host)
            defer { window.isHidden = true }

            try await wsWait({
                if case let .loadedCarousel(ids, pause, _, _) = latestProbe?.displayState {
                    return !ids.isEmpty && pause == nil
                }
                return false
            }, detail: { "b1-load: \(String(describing: latestProbe))" })

            // Same-subject publication rollover -> retained pause shown inline alongside retained cards; paging & end card blocked.
            try await WS8SuggestionsFixture.advanceOfflineSongs(session, publication: 8, count: 60)
            session.bumpSyncRevisions([.songs, .publication])
            try await wsWait({
                if case let .loadedCarousel(ids, pause, hasMore, showsEndCard) = latestProbe?.displayState {
                    return !ids.isEmpty && pause != nil && !hasMore && !showsEndCard
                }
                return false
            }, detail: { "b1-pause: \(String(describing: latestProbe))" })

            // Matching pub 8 scores clear retained pause.
            try await WS8SuggestionsFixture.seed(session.offlineStore, publication: 8, band: false, rivals: false)
            await session.refreshSelectedPlayer()
            session.bumpSyncRevisions([.selectedPlayerScores, .offlineData])
            try await wsWait({
                if case let .loadedCarousel(ids, pause, _, _) = latestProbe?.displayState {
                    return !ids.isEmpty && pause == nil
                }
                return false
            }, detail: { "b1-recover: \(String(describing: latestProbe))" })

            // Switching offline to Player B (mismatched pub 6) must NOT retain Player A's carousel and must pause.
            try await WS8SuggestionsFixture.seedPlayer(session.offlineStore, accountId: WS8SuggestionsFixture.playerB_ID, publication: 6)
            session.dispatchPublication(.restoreSelectedPlayer(try WS8SuggestionsFixture.playerB()))
            try await wsWait({
                if case .paused = latestProbe?.displayState { return true }
                return false
            }, detail: { "b1-switch: \(String(describing: latestProbe))" })
            #expect(transport.requests == 0)
        }

        // 2. Filtered-empty + non-exhausted (hasMore == true) Duo carousel must disclose retained pause instead of loading spinner.
        do {
            let (session, transport, root) = try await WS8SuggestionsFixture.session(
                publication: 7, band: false, rivals: false, subjectPublication: 7, songCount: 180, multiPage: true
            )
            defer { try? FileManager.default.removeItem(at: root) }
            PagePreferenceStore(defaults: session.syncSettingsStorage).set(PagePreferences.suggestionsFilter, hideAll)

            let appStorageSuite = "ws8.dual.ios.filtered.nonexhausted.\(UUID().uuidString)"
            let appStorage = UserDefaults(suiteName: appStorageSuite)!
            defer { appStorage.removePersistentDomain(forName: appStorageSuite) }

            var latestProbe: SuggestionsCarouselPane.DebugProbe?
            let host = UIHostingController(
                rootView: NavigationStack {
                    SuggestionsCarouselPane(session: session, source: .all) { probe in
                        latestProbe = probe
                    }
                }
                .defaultAppStorage(appStorage)
            )
            let window = wsMount(host)
            defer { window.isHidden = true }

            // Wait deterministically for loaded mix with non-empty underlying categories, empty visible list, and hasMore == true.
            try await wsWait({
                guard let probe = latestProbe else { return false }
                return probe.displayState == .loading && probe.categoriesCount > 0 && probe.hasMore && !probe.hasRetainedPause
            }, detail: { "b2-load: \(String(describing: latestProbe))" })

            try await WS8SuggestionsFixture.advanceOfflineSongs(session, publication: 8, count: 180)
            session.bumpSyncRevisions([.songs, .publication])
            try await wsWait({
                guard let probe = latestProbe, case .paused = probe.displayState else { return false }
                return probe.categoriesCount > 0 && probe.hasRetainedPause
            }, detail: { "b2-pause: \(String(describing: latestProbe))" })
            #expect(transport.requests == 0)
        }

        // 3. Filtered-empty + exhausted (hasMore == false) Duo carousel must disclose retained pause instead of "No Suggestions".
        do {
            let (session, transport, root) = try await WS8SuggestionsFixture.session(
                publication: 7, band: false, rivals: false, subjectPublication: 7, songCount: 3, multiPage: false
            )
            defer { try? FileManager.default.removeItem(at: root) }

            let appStorageSuite = "ws8.dual.ios.filtered.exhausted.\(UUID().uuidString)"
            let appStorage = UserDefaults(suiteName: appStorageSuite)!
            defer { appStorage.removePersistentDomain(forName: appStorageSuite) }

            var latestProbe: SuggestionsCarouselPane.DebugProbe?
            let vm3 = SuggestionsViewModel(filter: PagePreferenceStore(defaults: session.syncSettingsStorage).value(PagePreferences.suggestionsFilter))
            let host = UIHostingController(
                rootView: NavigationStack {
                    SuggestionsCarouselPane(session: session, source: .all, viewModel: vm3) { probe in
                        latestProbe = probe
                    }
                }
                .defaultAppStorage(appStorage)
            )
            let window = wsMount(host)
            defer { window.isHidden = true }

            try await wsWait({
                if case let .loadedCarousel(ids, pause, _, _) = latestProbe?.displayState {
                    return !ids.isEmpty && pause == nil
                }
                return false
            }, detail: { "b3-init: \(String(describing: latestProbe))" })

            // Exhaust the finite mix via loadMore, then apply the filter hiding all categories.
            while vm3.hasMore {
                await vm3.loadMore()
            }
            PagePreferenceStore(defaults: session.syncSettingsStorage).set(PagePreferences.suggestionsFilter, hideAll)
            if let encoded = try? JSONEncoder().encode(hideAll) {
                appStorage.set(encoded, forKey: PagePreferences.suggestionsFilter.primaryKey)
            }

            try await wsWait({
                guard let probe = latestProbe else { return false }
                return probe.displayState == .loadedEmpty && probe.categoriesCount > 0 && !probe.hasMore && !probe.hasRetainedPause
            }, detail: { "b3-load: \(String(describing: latestProbe))" })

            try await WS8SuggestionsFixture.advanceOfflineSongs(session, publication: 8, count: 3)
            session.bumpSyncRevisions([.songs, .publication])
            try await wsWait({
                guard let probe = latestProbe, case .paused = probe.displayState else { return false }
                return probe.categoriesCount > 0 && probe.hasRetainedPause
            }, detail: { "b3-pause: \(String(describing: latestProbe))" })

            // Matching publication 8 scores clear the retained pause back to loadedEmpty.
            try await WS8SuggestionsFixture.seed(session.offlineStore, publication: 8, band: false, rivals: false)
            await session.refreshSelectedPlayer()
            session.bumpSyncRevisions([.selectedPlayerScores, .offlineData])
            try await wsWait({
                guard let probe = latestProbe else { return false }
                return probe.displayState == .loadedEmpty && !probe.hasRetainedPause
            }, detail: { "b3-recover: \(String(describing: latestProbe))" })
            #expect(transport.requests == 0)
        }
    }
}
#endif
