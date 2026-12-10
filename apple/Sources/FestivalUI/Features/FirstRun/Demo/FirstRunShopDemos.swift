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
                ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                    let phase = FirstRunShopRowPhase.phase(at: index, highlight: highlight)
                    FirstRunSongRow(
                        song: song, session: session,
                        highlight: phase.highlight, inShop: phase != .plain
                    )
                    .firstRunStagger(index, interval: FirstRunMotion.rowStaggerSeconds)
                }
            }
        }
        .firstRunInert()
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
