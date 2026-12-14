import SwiftUI
import FestivalCore
import FestivalDesign

// MARK: - Page application

/// Shows a page's first-run carousel automatically, the single seam every page needs so its
/// onboarding "just works" without any per-screen FRE code — ported from the web calling
/// `useRegisterFirstRun` + `useFirstRun` inside each page component.
///
/// Apply once per page, at the tab-root or pushed-route level (`AppRouteDestination` and
/// `FestivalRootView` wrap their screens with this; see `.agents/controls/first-run/ios.md`).
struct FirstRunPageModifier: ViewModifier {
    let page: FirstRunPageKey
    let session: FestivalSession

    @AppStorage("fst.settings.hideShop") private var hideShop = false
    @AppStorage("fst.settings.disableShopHighlighting") private var disableShopHighlighting = false
    @AppStorage(ExperimentalRanks.storageKey) private var experimentalRanks = ExperimentalRanks.defaultValue
    /// The presented carousel, carried as one value so the sheet never renders with a stale,
    /// empty slide list. `.sheet(isPresented:)` plus a separate `@State` array raced when a
    /// non-default tab was the launch tab (the sheet showed "page 1 of 0").
    @State private var presentation: FirstRunPresentation?
    /// Slides offered by the current/last presentation.
    @State private var shownSlides: [FirstRunSlide] = []
    /// Which of `shownSlides` were actually on screen; only these are marked seen.
    @State private var viewing = FirstRunViewing(slides: [])

    func body(content: Content) -> some View {
        content
            .onAppear(perform: evaluate)
            .onChange(of: session.selectedPlayer) { _, _ in evaluate() }
            .onChange(of: hideShop) { _, _ in evaluate() }
            .onChange(of: disableShopHighlighting) { _, _ in evaluate() }
            .onChange(of: experimentalRanks) { _, _ in evaluate() }
            .onDisappear {
                if presentation == nil {
                    center.release(page.rawValue)
                }
            }
            .sheet(item: $presentation, onDismiss: finish) { shown in
                FirstRunCarouselView(page: page, slides: shown.slides, viewing: $viewing) {
                    presentation = nil
                }
                .environment(\.firstRunSession, session)
                .macSheetFrame(width: 520, height: 680)
            }
    }

    private var center: FirstRunCenter { session.firstRunCenter }

    /// Current gate facts. `ready` is always true: this app resolves the selected-player
    /// identity synchronously from storage at session start (`FestivalSession.init`), so there
    /// is no async gap during which gates could be evaluated against stale data.
    private var context: FirstRunGateContext {
        FirstRunPresentationPolicy.gateContext(
            for: page, hasPlayer: session.selectedPlayer != nil, hideShop: hideShop,
            disableShopHighlighting: disableShopHighlighting, experimentalRanks: experimentalRanks,
            alwaysShow: center.debugMode == .force
        )
    }

    /// Recompute which slides (if any) should show, and claim the shared "one carousel at a
    /// time" slot if so.
    private func evaluate() {
        guard center.debugMode != .off, presentation == nil else { return }
        let slides = center.pendingSlides(for: page, context: context)
        guard !slides.isEmpty, center.claim(page.rawValue) else { return }
        shownSlides = slides
        viewing = FirstRunViewing(slides: slides)
        presentation = FirstRunPresentation(slides: slides)
    }

    /// The slides actually viewed are marked seen and the shared slot released exactly once,
    /// whether the sheet closed via Done/Close, a swipe down or a tap outside. All offered slides
    /// are suppressed for this session, while unviewed slides stay unseen for the next launch
    /// (operator batch 6, item 6.7).
    private func finish() {
        guard !shownSlides.isEmpty else { return }
        center.close(
            page: page,
            offered: shownSlides,
            viewed: viewing.seenSlides(shownSlides)
        )
        shownSlides = []
    }
}

/// One carousel presentation; a fresh identity per presentation.
struct FirstRunPresentation: Identifiable {
    let id = UUID()
    let slides: [FirstRunSlide]
}

extension View {
    /// Show `page`'s first-run carousel automatically when it has unseen, gate-passing slides.
    ///
    /// - Parameters:
    ///   - page: The page whose slide catalog to evaluate.
    ///   - session: Shared app session (selected player + first-run coordinator).
    /// - Returns: The content, with automatic first-run presentation attached.
    func firstRun(_ page: FirstRunPageKey, session: FestivalSession) -> some View {
        modifier(FirstRunPageModifier(page: page, session: session))
    }
}
