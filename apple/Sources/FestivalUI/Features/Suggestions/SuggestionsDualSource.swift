import SwiftUI
import FestivalAppSupport
import FestivalCore
import FestivalDesign

// MARK: - Suggestions carousel region

/// Suggestions as an endless, swipeable carousel for a dual-source bottom region on
/// the iPhone Duo inner display in portrait (`.agents/design/apple/duo.md`,
/// "Dual-source half-fold layouts").
///
/// Uses the same `SuggestionGenerator` pipeline as the Suggestions page (one card per
/// generated category, `SuggestionCategoryCardView`), the player's saved Suggestions
/// filter, and loads the next page as the player swipes near the end.
///
/// - ``Source/all``: every catalogue song (under Songs).
/// - ``Source/itemShop``: only songs in the current Item Shop (under Item Shop and
///   Suggestions). The Shop feed and the catalogue must come from the same observed
///   publication, or the region pauses (Shop invariant, `AGENTS.md`); the generator's
///   candidate set is filtered client-side, with no service change.
struct SuggestionsCarouselPane: View {
    /// Which songs the generator may suggest.
    enum Source: Sendable, Equatable {
        /// The whole catalogue.
        case all
        /// Songs in the current Item Shop.
        case itemShop
    }

    let session: FestivalSession
    let source: Source
    /// Route for the header's "View All", if any.
    var seeAll: AppRoute?

    @State private var viewModel = SuggestionsViewModel(filter: .defaults())
    @State private var shopGate: ShopGate = .notNeeded
    @State private var handledKey: LoadKey?
    @State private var loadGeneration = 0
    @State private var lastSyncToken: SyncRefreshToken?
    @Environment(\.openProfile) private var openProfile
    @AppStorage(PagePreferences.suggestionsFilter.primaryKey) private var filterData = Data()
    @AppStorage("fst.settings.hideShop") private var hideShop = false
    private var visible = VisibleInstrumentsReader()

    /// Item Shop candidates for ``Source/itemShop``.
    private enum ShopGate: Equatable {
        case notNeeded
        case loading
        case ready
        case empty
        case failed(ServiceIssue)
    }

    /// Foreground triggers that force a full load.
    private struct LoadKey: Equatable {
        let selection: Int
        let retry: Int
    }

    @State private var retryRevision = 0

    /// Create a pane.
    ///
    /// - Parameters:
    ///   - session: Shared app session.
    ///   - source: Whole catalogue or Item Shop songs only.
    ///   - seeAll: Route for the header's "View All" link.
    init(session: FestivalSession, source: Source, seeAll: AppRoute? = nil) {
        self.session = session
        self.source = source
        self.seeAll = seeAll
        _viewModel = State(
            initialValue: SuggestionsViewModel(
                filter: PagePreferenceStore().value(PagePreferences.suggestionsFilter)
            )
        )
    }

    private var title: String { source == .itemShop ? "Item Shop Picks" : "Suggestions" }

    private var syncDomains: [SyncRefreshDomain] {
        [.publication, .songs, .selectedPlayerScores, .selectedBandScores, .offlineData]
            + (source == .itemShop ? [.shop] : [])
    }

    private var loadKey: LoadKey {
        LoadKey(selection: session.selectionRevision, retry: retryRevision)
    }

    private var categories: [SuggestionCategory] {
        viewModel.visibleCategories(appVisibleInstruments: Set(visible.instruments))
    }

    var body: some View {
        DualSourcePane(
            title, systemImage: source == .itemShop ? "bag.fill" : "sparkles", seeAll: seeAll,
            identifier: source == .itemShop ? "suggestions.shop" : "suggestions"
        ) {
            content
        }
        .task(id: session.syncToken(for: syncDomains)) {
            let token = session.syncToken(for: syncDomains)
            guard let previous = lastSyncToken else {
                lastSyncToken = token
                return
            }
            guard previous != token else { return }
            lastSyncToken = token
            await InPlaceRefreshTask.run { await load() }
        }
        .task(id: loadKey) {
            guard handledKey != loadKey else { return }
            handledKey = loadKey
            viewModel.filter = PagePreferenceStore().value(PagePreferences.suggestionsFilter)
            await load()
        }
        .onChange(of: filterData) { _, _ in
            viewModel.filter = PagePreferenceStore().value(PagePreferences.suggestionsFilter)
        }
    }

    // MARK: States

    @ViewBuilder private var content: some View {
        if session.selectedPlayer == nil {
            FestivalEmptyState(
                "No Profile Selected", systemImage: "sparkles",
                subtitle: source == .itemShop
                    ? "Select a player to see which Item Shop songs suit them."
                    : "Select a player to see personalized suggestions here."
            ) {
                Button("Choose Profile") { openProfile() }
                    .festivalProminentButton()
                    .accessibilityIdentifier("fst.dual.suggestions.choose-profile")
            }
        } else if source == .itemShop, hideShop {
            FestivalEmptyState(
                "Item Shop Hidden", systemImage: "bag",
                subtitle: "Turn off Hide Item Shop in Settings to see Item Shop picks."
            )
        } else if session.playerLoadState == .syncing {
            // Paused, not empty: Retry rereads the player, then this region (R1, R8).
            ServiceUnavailableView(
                title: "Scores Syncing",
                message: "This player's scores are still being published. Check back soon.",
                systemImage: "arrow.triangle.2.circlepath",
                retry: {
                    Task {
                        await session.refreshSelectedPlayer()
                        retryRevision += 1
                    }
                }
            )
            .accessibilityIdentifier("fst.dual.suggestions.syncing")
        } else if case let .failed(issue) = session.playerLoadState {
            retryable(issue)
        } else if case let .failed(issue) = shopGate {
            retryable(issue)
        } else if shopGate == .empty {
            FestivalEmptyState(
                "Item Shop Empty", systemImage: "bag",
                subtitle: "No Festival songs are in the Item Shop right now."
            )
        } else if viewModel.candidatesPaused {
            // Publication-paused, not empty: Retry rereads the Shop and song list.
            ServiceUnavailableView(
                title: "Picks Paused",
                message: "The Item Shop updated before the song list. Picks resume once Songs update.",
                systemImage: "pause.circle",
                retry: { retryRevision += 1 }
            )
            .accessibilityIdentifier("fst.dual.suggestions.paused")
        } else {
            switch viewModel.loadState {
            case let .failed(issue):
                retryable(issue)
            case .loaded where categories.isEmpty && !viewModel.hasMore:
                FestivalEmptyState(
                    "No Suggestions", systemImage: "sparkles",
                    subtitle: viewModel.filter.isActive()
                        ? "No suggestions match your filters."
                        : "Play some songs to get personalized suggestions."
                )
            case .loaded where !categories.isEmpty:
                carousel
            default:
                FestivalLoadingView(accessibilityLabel: "Loading \(title)", placement: .fill)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func retryable(_ issue: ServiceIssue) -> some View {
        ServiceStatusInline(issue, scope: "dual.\(source == .itemShop ? "shop-" : "")suggestions") {
            retryRevision += 1
        }
        .padding(.horizontal, 16)
    }

    /// One card per category, then an end card once the mix is exhausted.
    private var carousel: some View {
        HorizontalCarousel(
            title, items: categories.map(Card.category) + (viewModel.hasMore ? [] : [.end]),
            minimumCardWidth: 300, hasMore: viewModel.hasMore,
            onNearEnd: { Task { await viewModel.loadMore() } }
        ) { card in
            switch card {
            case let .category(category):
                SuggestionCategoryCardView(
                    category: category, session: session, currentSeason: viewModel.currentSeason,
                    visibleInstruments: Set(visible.instruments), scoresBySong: viewModel.renderedScores
                )
            case .end:
                endCard
            }
        }
    }

    /// A carousel card: a category, or the "seen them all" end card.
    private enum Card: Identifiable {
        case category(SuggestionCategory)
        case end
        var id: String {
            switch self {
            case let .category(category): category.id
            case .end: "fst.dual.suggestions.end"
            }
        }
    }

    private var endCard: some View {
        VStack(spacing: 12) {
            Text("You've seen every current suggestion.")
                .font(.subheadline)
                .foregroundStyle(BrandTokens.textSecondary)
                .multilineTextAlignment(.center)
            Button("Start New Mix") {
                viewModel.startNewMix()
                Task { await viewModel.loadMore() }
            }
            .festivalProminentButton()
            .accessibilityIdentifier("fst.dual.suggestions.start-new-mix")
        }
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 160)
        .festivalCard(cornerRadius: 22)
    }

    // MARK: Loading

    /// Resolve Item Shop candidates when needed, then (re)build the generator.
    @MainActor
    private func load() async {
        guard session.selectedPlayer != nil else { return }
        let isBackground = InPlaceRefreshTask.isBackground
        loadGeneration += 1
        let generation = loadGeneration
        if source == .itemShop {
            guard !hideShop else { return }
            if !isBackground { shopGate = .loading }
            do {
                let feed = try await session.shop()
                try Task.checkCancellation()
                guard loadGeneration == generation, source == .itemShop else { return }
                let ids = Set(feed.sortedSongs.map(\.songId))
                guard !ids.isEmpty else {
                    shopGate = .empty
                    return
                }
                viewModel.restrictCandidates(to: ids, publicationId: feed.observedPublicationId)
                shopGate = .ready
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, loadGeneration == generation, source == .itemShop else { return }
                if shopGate != .ready { shopGate = .failed(ServiceIssue(error)) }
                return
            }
        }
        guard !Task.isCancelled, loadGeneration == generation else { return }
        if isBackground {
            await viewModel.refreshInPlace(session: session)
        } else {
            await viewModel.ensureLoaded(session: session)
        }
    }
}
