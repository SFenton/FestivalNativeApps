import SwiftUI
import FestivalAppSupport
import FestivalCore
import FestivalDesign

// MARK: - Rivals dual-source region

/// The Rivals hub's and All Rivals' bottom region on the iPhone Duo inner display in
/// portrait: the rivalry detail for the rival selected in the list above
/// (`.agents/design/apple/duo.md`, "Dual-source half-fold layouts").
///
/// Rows in the top region select instead of pushing (`dualSourceSelection`), so the
/// list stays put while this pane swaps rivals. Each themed category of shared songs
/// (Closest Battles, Almost Passed, …) is one swipeable card ending in its "View All"
/// button, as on `RivalDetailScreen`; the pane header's "View All" opens the full Rival
/// Detail page.
struct RivalDualDetailPane: View {
    let session: FestivalSession
    /// The selected `.rivalDetail` route, or nil before the first selection.
    let selection: AppRoute?

    private struct Selected: Equatable {
        let rivalId: String
        let name: String?
        let scope: RivalScope?
    }

    private var selected: Selected? {
        guard case let .rivalDetail(rivalId, name, scope) = selection else { return nil }
        return Selected(rivalId: rivalId, name: name, scope: scope)
    }

    var body: some View {
        if let selected, let selection {
            RivalDualDetailContent(
                session: session, rivalId: selected.rivalId, name: selected.name,
                scope: selected.scope, route: selection
            )
            .id(selection)
        } else {
            DualSourcePane("Rivalry", systemImage: "person.2.fill", identifier: "rivals.detail") {
                FestivalEmptyState(
                    "Select a Rival", systemImage: "hand.tap",
                    subtitle: "Choose a rival above to see where you're winning and losing."
                )
            }
            .accessibilityIdentifier("fst.dual.rivals.placeholder")
        }
    }
}

/// Loaded rivalry categories for one selected rival.
private struct RivalDualDetailContent: View {
    let session: FestivalSession
    let rivalId: String
    let name: String?
    let scope: RivalScope?
    let route: AppRoute

    @State private var state: RivalsLoadState<RivalDetailResponse> = .loading
    @State private var songsById: [String: Song] = [:]
    @State private var loadGeneration = 0
    @State private var lastSyncToken: SyncRefreshToken?
    private var visible = VisibleInstrumentsReader()

    init(session: FestivalSession, rivalId: String, name: String?, scope: RivalScope?, route: AppRoute) {
        self.session = session
        self.rivalId = rivalId
        self.name = name
        self.scope = scope
        self.route = route
    }

    private var displayName: String {
        if case let .loaded(detail) = state, let loaded = detail.rival.displayName { return loaded }
        return name ?? "Rival"
    }

    var body: some View {
        DualSourcePane(displayName, systemImage: "person.2.fill", seeAll: route, identifier: "rivals.detail") {
            switch state {
            case .loading:
                FestivalLoadingView(accessibilityLabel: "Loading rival detail", placement: .fill)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case let .failed(issue):
                ServiceStatusInline(issue, scope: "dual.rival.\(rivalId)") { Task { await load() } }
                    .padding(.horizontal, 16)
            case let .loaded(detail):
                let categories = RivalCategorization.categorize(detail.songs)
                if categories.isEmpty {
                    FestivalEmptyState(
                        "No Shared Songs", systemImage: "music.note.list",
                        subtitle: "You and this rival don't share any scored songs yet."
                    )
                } else {
                    let rivalName = detail.rival.displayName ?? name ?? "Rival"
                    let playerName = session.selectedPlayer?.displayName ?? "You"
                    let pillBenchmark = RivalPillWidthBenchmark(
                        playerName: playerName,
                        rivalName: rivalName,
                        songs: categories.flatMap { Array($0.songs.prefix(5)) }
                    )
                    HorizontalCarousel("\(displayName) Rivalry", items: categories, minimumCardWidth: 300) { category in
                        RivalDualCategoryCard(
                            session: session, category: category, rivalId: rivalId, scope: scope,
                            rivalName: rivalName,
                            playerName: playerName,
                            pillBenchmark: pillBenchmark,
                            songsById: songsById
                        )
                    }
                }
            }
        }
        .task { await load() }
        .task(id: session.syncToken(for: [.publication, .selectedPlayerScores, .selectedBandScores, .offlineData])) {
            let token = session.syncToken(for: [.publication, .selectedPlayerScores, .selectedBandScores, .offlineData])
            guard let previous = lastSyncToken else {
                lastSyncToken = token
                return
            }
            guard previous != token else { return }
            lastSyncToken = token
            await InPlaceRefreshTask.run { await load(); await loadSongLookup() }
        }
        .task { await loadSongLookup() }
    }

    @MainActor
    private func load() async {
        let isBackground = InPlaceRefreshTask.isBackground
        loadGeneration += 1
        let generation = loadGeneration
        if !isBackground { state = .loading }
        do {
            let response = try await session.rivalDetail(
                forScope: scope, rivalId: rivalId, visibleInstruments: visible.instruments
            )
            guard !Task.isCancelled, loadGeneration == generation else { return }
            state = .loaded(response)
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled, loadGeneration == generation else { return }
            if isBackground, case .loaded = state { return }
            state = .failed(ServiceIssue(error))
        }
    }

    private func loadSongLookup() async {
        guard let payload = try? await session.catalog() else { return }
        songsById = Dictionary(
            payload.catalog.songs.map { ($0.songId.lowercased(), $0) }, uniquingKeysWith: { first, _ in first }
        )
    }
}

// MARK: - Category card

/// One themed rivalry category in the Duo pane: up to five song rows ending in the
/// shared purple "View All" CTA inside the card (`view-all-cta` R1–R4, #382), as on
/// `RivalDetailScreen`.
struct RivalDualCategoryCard: View {
    /// Shared session whose artwork caches draw each row's album art.
    let session: FestivalSession
    let category: RivalCategory
    let rivalId: String
    let scope: RivalScope?
    let rivalName: String
    let playerName: String
    let pillBenchmark: RivalPillWidthBenchmark
    let songsById: [String: Song]

    var body: some View {
        FestivalGlassSection(category.title, subtitle: category.subtitle) {
            ForEach(category.songs.prefix(5)) { song in
                let match = songsById[song.songId] ?? songsById[song.songId.lowercased()]
                let row = RivalSongRowContent(
                    song: song.hydrated(with: match), albumArt: match?.albumArt, session: session,
                    playerName: playerName, rivalName: rivalName, pillBenchmark: pillBenchmark
                )
                if let match {
                    NavigationLink(value: AppRoute.songDetail(match)) { row }
                } else {
                    row
                }
            }
        } action: {
            PurpleActionLink(
                title: ViewAllCta.viewAll,
                route: .rivalry(rivalId: rivalId, mode: category.key, name: rivalName, scope: scope),
                identifier: "fst.dual.rivals.category.\(category.key).view-all",
                card: category.title
            )
        }
        // `.contain` keeps the rows' and the View All CTA's identifiers reachable.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("fst.dual.rivals.category.\(category.key)")
    }
}
