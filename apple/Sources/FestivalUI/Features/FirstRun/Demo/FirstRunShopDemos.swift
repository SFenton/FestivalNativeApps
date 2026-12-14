import SwiftUI
import FestivalCore
import FestivalDesign

// MARK: - shop-overview

/// Ported from `pages/shop/firstRun/demo/ShopOverviewDemo.tsx`: a grid of Item Shop album-art
/// tiles from current Shop songs (catalogue songs with art as fallback, like the web's
/// `useItemShopDemoSongs`); muted placeholder tiles until the catalogue answers.
struct FirstRunShopOverviewDemo: View {
    private let columns = [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]

    var body: some View {
        FirstRunCatalogueSongs(count: 6, source: .itemShop) { songs, session in
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                    Color.clear
                        .aspectRatio(1, contentMode: .fit)
                        .overlay {
                            GeometryReader { proxy in
                                FirstRunSongArt(song: song, session: session, size: proxy.size.width)
                            }
                        }
                        // Web `ShopOverviewDemo` `delay={i * 60}`.
                        .firstRunStagger(index, interval: FirstRunMotion.tileStaggerSeconds)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Shop rows (highlighting / new items / leaving tomorrow)

/// The Songs/Item Shop list's real rows (``FirstRunSongRow`` over ``SongRowView``) in the
/// web demo's highlight cycle, cascading in 80 ms apart like its `FadeIn delay={i * 80}`.
private struct FirstRunShopRows: View {
    let count: Int
    /// The slide's badge, or nil for the plain highlighting slide.
    let highlight: ShopHighlight?

    var body: some View {
        FirstRunCatalogueSongs(count: count, source: .itemShop) { songs, session in
            VStack(spacing: 8) {
                let result = liveSamples(session: session)
                if let result {
                    ForEach(
                        Array(result.samples.enumerated()), id: \.element.song.id
                    ) { index, sample in
                        FirstRunSongRow(
                            song: sample.song, session: session,
                            highlight: sample.phase.highlight,
                            inShop: session?.shopOffersById[sample.song.songId] != nil
                        )
                        .firstRunStagger(
                            index, interval: FirstRunMotion.rowStaggerSeconds
                        )
                    }
                    if result.isSimulated {
                        simulatedCaption
                    }
                } else {
                    ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                        let phase = session == nil
                            ? FirstRunShopRowPhase.phase(at: index, highlight: highlight)
                            : .plain
                        FirstRunSongRow(
                            song: song, session: session,
                            highlight: phase.highlight, inShop: session == nil && phase != .plain
                        )
                        .firstRunStagger(
                            index, interval: FirstRunMotion.rowStaggerSeconds
                        )
                    }
                }
            }
        }
        .firstRunInert()
    }

    /// Samples truthful rows from a matching, already-loaded Shop publication.
    ///
    /// - Parameter session: The guide's catalogue and Shop owner.
    /// - Returns: Bounded rows and whether a genuine Shop member illustrates a tone.
    private func liveSamples(session: FestivalSession?) -> FirstRunDemoSongs.ShopSampleSet? {
        guard let session,
              let shop = session.currentShop,
              session.shopError == nil,
              !shop.isStale,
              !shop.shop.songs.isEmpty,
              SongShopPublicationPolicy.matches(
                  catalogue: session.firstRunSongPoolObservation ?? -1,
                  shop: shop.observedPublicationId,
                  current: session.publicationId
              ) else { return nil }
        switch highlight {
        case .none:
            return FirstRunDemoSongs.shopHighlightSamples(
                from: session.firstRunSongPool,
                offers: session.shopOffersById,
                capacity: count
            ).map {
                FirstRunDemoSongs.ShopSampleSet(samples: $0, isSimulated: false)
            }
        case .new:
            return FirstRunDemoSongs.newInShopSamples(
                from: session.firstRunSongPool,
                offers: session.shopOffersById,
                capacity: count
            )
        case .leavingTomorrow:
            return FirstRunDemoSongs.leavingTomorrowSamples(
                from: session.firstRunSongPool,
                offers: session.shopOffersById,
                capacity: count,
                usesWebCycle: true
            )
        }
    }

    /// The guide's caption for illustrative status on a truthful Shop member.
    private var simulatedCaption: some View {
        Text("Some demo data may be simulated.")
            .font(.caption2.italic())
            .foregroundStyle(FestivalText.deemphasized)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - shop-highlighting

/// Ported from `pages/shop/firstRun/demo/ShopHighlightingDemo.tsx`: rows alternate a pulsing
/// green highlight and no highlight, to contrast shop vs. non-shop songs.
struct FirstRunShopHighlightingDemo: View {
    var body: some View {
        FirstRunShopRows(count: 4, highlight: nil)
    }
}

// MARK: - shop-new-items

/// Ported from `pages/shop/firstRun/demo/ShopNewItemsDemo.tsx`: rows cycle gold (new), green
/// (regular shop), and no highlight.
struct FirstRunShopNewItemsDemo: View {
    var body: some View {
        FirstRunShopRows(count: 6, highlight: .new)
    }
}

// MARK: - shop-leaving-tomorrow

/// Ported from `pages/shop/firstRun/demo/ShopLeavingTomorrowDemo.tsx`: rows cycle red (leaving),
/// green (regular shop), and no highlight.
struct FirstRunShopLeavingTomorrowDemo: View {
    var body: some View {
        FirstRunShopRows(count: 6, highlight: .leavingTomorrow)
    }
}
