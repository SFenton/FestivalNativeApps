#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

@MainActor
private final class UKFirstRunSuggestionsDisplayTarget: NSObject {
    weak var owner: UKFirstRunSuggestionsPreview?

    @objc func tick(_ link: CADisplayLink) {
        owner?.displayFrame(link)
    }
}

/// The Suggestions guide's native category cards and measured, inert scrolling track.
@MainActor
final class UKFirstRunSuggestionsPreview: UIView, UKFirstRunDemoHosting {
    enum Mode: Equatable {
        case category
        case scrolling

        var slideID: String {
            switch self {
            case .category: "suggestions-category-card"
            case .scrolling: "suggestions-infinite-scroll"
            }
        }

        fileprivate var templates: [FirstRunSuggestionsCategoryCardDemo.Template] {
            switch self {
            case .category: FirstRunSuggestionsCategoryCardDemo.templates
            case .scrolling: FirstRunSuggestionsCategoryCardDemo.scrollTemplates
            }
        }

        var songCount: Int {
            switch self {
            case .category:
                FirstRunSuggestionsCategoryCardDemo.templates.count * 5
            case .scrolling:
                FirstRunSuggestionsCategoryCardDemo.scrollTemplates.count
                    * FirstRunSuggestionsCategoryCardDemo.songsPerCard
            }
        }
    }

    private struct TrackAnchor {
        let index: Int
        let distance: CGFloat
    }

    private let session: FestivalSession
    private let mode: Mode
    private var gate: UKReloadGate?
    private var contentRoot: UIView?
    private let clip = UIView()
    private let track = UIStackView()
    private let displayTarget = UKFirstRunSuggestionsDisplayTarget()
    private var pool: [Song]
    private var cards: [UKSuggestionCardView] = []
    private var stage = FirstRunStage(size: .zero, isSplit: false, reduceMotion: false)
    private var currentTemplate = 0
    private var categoryRowCount = 0
    private var poolSignature = ""
    private var isActive = false
    private var playbackPaused = false
    private var mayLoadArtwork = false
    private var rotationTask: Task<Void, Never>?
    private var swapGeneration = 0
    private var displayLink: CADisplayLink?
    private var lastDisplayTimestamp: CFTimeInterval?
    private var glideStartsAt: CFTimeInterval?
    private var glideHasStarted = false
    private var scrollOffset: Double = 0
    private var edgeMask: UKEdgeFadeMask?
    private var lastEdges: FirstRunAutoScroll.Edges?
    private var hardEdge = false
    private var pendingAnchor: TrackAnchor?
    private var scrollEnabled = false
    private var holdsScrollAtTop = false
    private var heldAtTop = false
    private var measuredBodyHeight: CGFloat?
    private var hasRevealed = false

    /// Creates a measured Suggestions demo over the session-published song pool.
    ///
    /// - Parameters:
    ///   - session: Shared session; the demo only reads its already-published pool.
    ///   - mode: One rotating card or the six-card scrolling track.
    init(session: FestivalSession, mode: Mode, usesOwnReloadGate: Bool = true) {
        self.session = session
        self.mode = mode
        pool = FirstRunDemoSongs.placeholders(count: mode.songCount)
        super.init(frame: .zero)
        let gate = usesOwnReloadGate ? UKReloadGate(
            key: mode.slideID,
            isLoading: true,
            spinnerLabel: "Loading guide preview",
            spinnerIdentifier: "fst.first-run.demo.\(mode.slideID).spinner"
        ) : nil
        self.gate = gate
        gate?.onReveal = { [weak self] in self?.revealContent() }
        if let gate {
            gate.accessibilityIdentifier = "fst.first-run.demo.\(mode.slideID).gate"
            gate.translatesAutoresizingMaskIntoConstraints = true
            addSubview(gate)
            contentRoot = gate.contentView
        } else {
            contentRoot = self
        }
        clipsToBounds = true
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        accessibilityIdentifier = "fst.first-run.demo.\(mode.slideID)"
        clip.translatesAutoresizingMaskIntoConstraints = true
        clip.clipsToBounds = true
        clip.accessibilityIdentifier = mode == .scrolling
            ? "fst.first-run.demo.\(mode.slideID).track-clip" : nil
        track.axis = .vertical
        track.spacing = mode == .scrolling ? 24 : 0
        track.alignment = .fill
        track.translatesAutoresizingMaskIntoConstraints = true
        track.accessibilityIdentifier = mode == .scrolling
            ? "fst.first-run.demo.\(mode.slideID).track" : nil
        clip.addSubview(track)
        contentRoot?.addSubview(clip)
        if mode == .scrolling {
            accessibilityIdentifier = "fst.first-run.demo.\(mode.slideID).viewport"
            edgeMask = UKEdgeFadeMask(view: clip)
        }
        displayTarget.owner = self
        registerForTraitChanges([
            UITraitPreferredContentSizeCategory.self,
            UITraitHorizontalSizeClass.self,
        ]) { (self: UKFirstRunSuggestionsPreview, _) in
            self.captureAnchorForLayout()
            self.cancelSwapWithoutStoppingClock()
            self.rebuildCards()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    isolated deinit {
        rotationTask?.cancel()
        displayLink?.invalidate()
    }

    static func firstRunDemoMetrics(for traits: UITraitCollection) -> FirstRunDemoMetrics {
        FirstRunDemoMetrics(minimumHeight: 180, preferredHeight: 300, fit: .reflow)
    }

    var firstRunDemoMetrics: FirstRunDemoMetrics {
        FirstRunDemoMetrics(
            minimumHeight: minimumSampleHeight,
            preferredHeight: 300,
            fit: .reflow,
            interactive: false
        )
    }

    func firstRunDemoBodyHeight(width: CGFloat) -> CGFloat? {
        guard mode == .category, width > 0 else { return nil }
        let required = measuredCategoryBodyHeight(at: width)
        return required.map { max($0, measuredBodyHeight ?? 0) }
    }

    private func measuredCategoryBodyHeight(at width: CGFloat) -> CGFloat? {
        mode.templates.enumerated().compactMap { index, template in
            let candidates = FirstRunSuggestionsCategoryCardDemo.window(
                of: pool, template: index, songsPerCard: 1, stride: 1
            )
            guard let song = candidates.first else { return nil as CGFloat? }
            return ceil(
                makeCard(
                    template: template,
                    songs: [song],
                    identifierPrefix: "fst.first-run.demo.\(mode.slideID).body-measure",
                    guideRowWidth: width
                ).fittedHeight(at: width, traits: guideTraits)
            )
        }.max()
    }

    func firstRunDemoAvailableSizeDidChange(_ stage: FirstRunStage) {
        if stage.size != self.stage.size {
            captureAnchorForLayout()
            cancelSwapWithoutStoppingClock()
        }
        self.stage = stage
        rebuildCards()
        firstRunDemoSetActive(isActive, animated: false)
        if !isLoading, isActive { revealContent() }
        setNeedsLayout()
    }

    var firstRunDemoEntranceItems: [(view: UIView, delay: TimeInterval)] {
        guard isActive || cards.isEmpty == false else { return [] }
        if mode == .category {
            return cards.prefix(1).map { ($0, 0) }
        }
        return cards.enumerated().map {
            ($0.element, Double($0.offset) * FirstRunMotion.staggerSeconds)
        }
    }

    func firstRunDemoEntranceRise(for view: UIView) -> CGFloat {
        let requested: CGFloat = mode == .category ? 8 : CGFloat(FirstRunMotion.entranceRise)
        let lowerClearance = max(
            0,
            bounds.maxY - view.convert(view.bounds, to: self).maxY
        )
        return min(requested, lowerClearance)
    }

    func firstRunDemoSetActive(_ active: Bool, animated: Bool) {
        isActive = active
        let still = stage.reduceMotion
            || UKAccessibility.reduceMotion
            || DebugAnimationOverride.stillBackground
        setPlayback(
            enabled: active && !playbackPaused
                && !still && !UKAccessibility.cardIsOpaque,
            hardEdge: UKAccessibility.hardEdge(traitCollection),
            settleAtStart: still,
            holdsAtTop: still || UKAccessibility.cardIsOpaque
        )
        if active, !isLoading { revealContent() }
    }

    func firstRunDemoPausePlayback(_ paused: Bool) {
        playbackPaused = paused
        firstRunDemoSetActive(isActive, animated: false)
    }

    func firstRunDemoClaimsHorizontalPan(at point: CGPoint) -> Bool { false }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if let horizontal = window?.windowScene?.traitCollection.horizontalSizeClass {
            traitOverrides.horizontalSizeClass = horizontal
        }
        captureAnchorForLayout()
        cancelSwapWithoutStoppingClock()
        rebuildCards()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        gate?.frame = bounds
        clip.frame = bounds
        let width = max(0, bounds.width)
        guard width > 0 else { return }
        let height = measuredTrackHeight(at: width)
        let y = mode == .category ? max(0, (bounds.height - height) / 2) : 0
        track.frame = CGRect(x: 0, y: y, width: width, height: max(0, height))
        track.layoutIfNeeded()
        edgeMask?.layout()
        restoreAnchorIfNeeded()
        cards.forEach { $0.beginDeferredArtwork() }
        updateScroll(refreshingMask: true)
        refreshScrollLink()
    }

    // MARK: - Data and cards

    func configure(songs: [Song]?, isLoading: Bool = false, allowsArtwork: Bool) {
        let loading = isLoading && (songs?.isEmpty != false)
        let next = songs ?? FirstRunDemoSongs.placeholders(count: mode.songCount)
        let signature = next.map(\.songId).joined(separator: "|")
        gate?.update(key: "\(mode.slideID):\(signature)", isLoading: loading)
        guard signature != poolSignature || pool.count != next.count
                || allowsArtwork != mayLoadArtwork else {
            if !loading, isActive { revealContent() }
            return
        }
        let poolChanged = signature != poolSignature || pool.count != next.count
        captureAnchorForLayout()
        poolSignature = signature
        pool = next
        mayLoadArtwork = allowsArtwork
        if poolChanged {
            stopRotation()
        } else {
            cancelSwapWithoutStoppingClock()
        }
        settleCommittedContent()
        rebuildCards()
        firstRunDemoSetActive(isActive, animated: false)
    }

    private func rebuildCards() {
        guard stage.size.width > 0 else { return }
        if mode == .category {
            measuredBodyHeight = measuredCategoryBodyHeight(at: stage.size.width)
        }
        track.arrangedSubviews.forEach {
            track.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        cards.removeAll()
        switch mode {
        case .category:
            let template = mode.templates[currentTemplate]
            let candidates = FirstRunSuggestionsCategoryCardDemo.window(
                of: pool, template: currentTemplate, songsPerCard: 5, stride: 5
            )
            categoryRowCount = 0
            var selected: UKSuggestionCardView?
            for count in 1...min(5, max(1, candidates.count)) {
                let candidate = makeCard(
                    template: template,
                    songs: Array(candidates.prefix(count)),
                    identifierPrefix: "fst.first-run.demo.\(mode.slideID).card"
                )
                guard candidate.fittedHeight(
                    at: stage.size.width, traits: guideTraits
                ) <= stage.size.height + 0.5 else { break }
                selected = candidate
                categoryRowCount = count
            }
            if let selected {
                track.addArrangedSubview(selected)
                cards = [selected]
            }
        case .scrolling:
            for (index, template) in mode.templates.enumerated() {
                let songs = FirstRunSuggestionsCategoryCardDemo.window(
                    of: pool, template: index,
                    songsPerCard: FirstRunSuggestionsCategoryCardDemo.songsPerCard,
                    stride: FirstRunSuggestionsCategoryCardDemo.songsPerCard,
                    wraps: false
                )
                guard songs.count == FirstRunSuggestionsCategoryCardDemo.songsPerCard else { continue }
                let card = makeCard(
                    template: template, songs: songs,
                    identifierPrefix: "fst.first-run.demo.\(mode.slideID).card.\(template.key)"
                )
                track.addArrangedSubview(card)
                cards.append(card)
            }
        }
        setNeedsLayout()
    }

    private func makeCard(
        template: FirstRunSuggestionsCategoryCardDemo.Template,
        songs: [Song],
        identifierPrefix: String,
        guideRowWidth: CGFloat? = nil
    ) -> UKSuggestionCardView {
        UKSuggestionCardView(
            category: template.category(songs),
            session: session,
            presentation: .guide(allowsArtwork: mayLoadArtwork),
            defersArtwork: true,
            guideRegularWidth: guideTraits.horizontalSizeClass == .regular,
            guideRowWidth: guideRowWidth ?? stage.size.width,
            guideIdentifierPrefix: identifierPrefix
        )
    }

    private var guideTraits: UITraitCollection {
        var traits = traitCollection
        if let horizontal = window?.windowScene?.traitCollection.horizontalSizeClass {
            traits = traits.modifyingTraits { $0.horizontalSizeClass = horizontal }
        }
        return traits
    }

    private func measuredTrackHeight(at width: CGFloat) -> CGFloat {
        guard !cards.isEmpty else { return 0 }
        let heights = cards.map {
            ceil($0.fittedHeight(at: width, traits: guideTraits))
        }
        return heights.reduce(0, +)
            + track.spacing * CGFloat(max(0, cards.count - 1))
    }

    private var minimumSampleHeight: CGFloat {
        let traits = traitCollection
        let line = { (style: UIFont.TextStyle) in
            UIFont.preferredFont(forTextStyle: style, compatibleWith: traits).lineHeight
        }
        let heading = line(.headline) + 2 + 2 * line(.subheadline)
        let accessibility = traits.preferredContentSizeCategory.isAccessibilityCategory
        let text = max(44, line(.subheadline) + 2 + line(.caption1))
        let row: CGFloat = switch mode {
        case .category:
            20 + text + 6 + 44
        case .scrolling:
            accessibility ? 20 + text + 6 + 44 : 64
        }
        let edge: CGFloat = mode == .scrolling ? 36 : 0
        let measured = ceil(heading + 8 + row + 1 + edge)
        return max(CGFloat(180), measured)
    }

    private func captureAnchorForLayout() {
        guard mode == .scrolling, pendingAnchor == nil else { return }
        let top = CGFloat(scrollOffset)
        if let index = cards.indices.first(where: {
            cards[$0].frame.maxY > top
        }) {
            pendingAnchor = TrackAnchor(
                index: index, distance: max(0, top - cards[index].frame.minY)
            )
        }
    }

    private func restoreAnchorIfNeeded() {
        guard let pendingAnchor else { return }
        self.pendingAnchor = nil
        guard cards.indices.contains(pendingAnchor.index) else {
            scrollOffset = 0
            return
        }
        let restored = cards[pendingAnchor.index].frame.minY + pendingAnchor.distance
        scrollOffset = Double(max(0, min(maxScrollOffset, restored)))
    }

    // MARK: - Category rotation

    func setPlayback(
        enabled: Bool, hardEdge: Bool, settleAtStart: Bool, holdsAtTop: Bool
    ) {
        self.hardEdge = hardEdge
        if mode == .scrolling {
            scrollEnabled = enabled
            holdsScrollAtTop = holdsAtTop
            updateScroll(refreshingMask: true)
            refreshScrollLink()
            return
        }
        switch mode {
        case .category:
            refreshCategoryRotation(enabled: enabled, settleAtStart: settleAtStart)
        case .scrolling:
            break
        }
    }

    private func refreshCategoryRotation(enabled: Bool, settleAtStart: Bool) {
        if settleAtStart {
            currentTemplate = 0
            stopRotation()
            settleCommittedContent()
            rebuildCards()
            return
        }
        guard enabled, rotationTask == nil else {
            if !enabled {
                stopRotation()
                settleCommittedContent()
            }
            return
        }
        rotationTask = Task { [weak self] in
            let clock = ContinuousClock()
            var deadline = clock.now + FirstRunDemoTiming.swapInterval
            while !Task.isCancelled {
                do {
                    try await clock.sleep(until: deadline)
                } catch {
                    return
                }
                guard let self else { return }
                await self.swapCategory()
                deadline += FirstRunDemoTiming.swapInterval
            }
        }
    }

    private func swapCategory() async {
        guard let card = cards.first else { return }
        let generation = swapGeneration
        let timing = UICubicTimingParameters(
            controlPoint1: CGPoint(x: 0.25, y: 0.1),
            controlPoint2: CGPoint(x: 0.25, y: 1)
        )
        let outgoing = UIViewPropertyAnimator(
            duration: FirstRunDemoTiming.fadeSeconds, timingParameters: timing
        )
        outgoing.addAnimations {
            card.alpha = 0
            card.transform = CGAffineTransform(
                translationX: 0, y: self.categoryRise(for: card)
            )
        }
        outgoing.startAnimation()
        do {
            try await Task.sleep(for: FirstRunDemoTiming.fade)
        } catch {
            return
        }
        guard !Task.isCancelled, generation == swapGeneration else { return }
        currentTemplate = (currentTemplate + 1) % mode.templates.count
        rebuildCards()
        layoutIfNeeded()
        guard let incoming = cards.first else { return }
        incoming.alpha = 0
        incoming.transform = CGAffineTransform(
            translationX: 0, y: categoryRise(for: incoming)
        )
        let entry = UIViewPropertyAnimator(
            duration: FirstRunDemoTiming.fadeSeconds, timingParameters: timing
        )
        entry.addAnimations {
            incoming.alpha = 1
            incoming.transform = .identity
        }
        entry.startAnimation()
    }

    private func categoryRise(for card: UIView) -> CGFloat {
        let clearance = max(
            0,
            bounds.maxY - card.convert(card.bounds, to: self).maxY
        )
        return min(8, clearance)
    }

    private func stopRotation() {
        rotationTask?.cancel()
        rotationTask = nil
        swapGeneration &+= 1
        cards.forEach { $0.layer.removeAllAnimations() }
    }

    private func cancelSwapWithoutStoppingClock() {
        guard mode == .category else { return }
        swapGeneration &+= 1
        cards.forEach { $0.layer.removeAllAnimations() }
    }

    private func settleCommittedContent() {
        cards.forEach {
            $0.layer.removeAllAnimations()
            $0.alpha = 1
            $0.transform = .identity
        }
    }

    // MARK: - Infinite scroll

    private var maxScrollOffset: CGFloat {
        max(0, track.bounds.height - clip.bounds.height)
    }

    private func refreshScrollLink() {
        if holdsScrollAtTop {
            stopDisplayLink(preserveOffset: false)
            scrollOffset = 0
            glideHasStarted = false
            heldAtTop = true
            updateScroll(refreshingMask: true)
            return
        }
        if scrollEnabled, maxScrollOffset > 0 {
            heldAtTop = false
            guard displayLink == nil else { return }
            lastDisplayTimestamp = nil
            glideStartsAt = CACurrentMediaTime() + (glideHasStarted ? 0 : FirstRunAutoScroll.startDelay)
            let link = CADisplayLink(target: displayTarget, selector: #selector(UKFirstRunSuggestionsDisplayTarget.tick(_:)))
            let maximum = Float(
                window?.screen.maximumFramesPerSecond
                    ?? UIScreen.main.maximumFramesPerSecond
            )
            link.preferredFrameRateRange = CAFrameRateRange(
                minimum: 30, maximum: maximum, preferred: maximum
            )
            link.add(to: .main, forMode: .common)
            displayLink = link
        } else {
            stopDisplayLink(preserveOffset: true)
            updateScroll(refreshingMask: true)
        }
    }

    func displayFrame(_ link: CADisplayLink) {
        let now = link.timestamp
        if let glideStartsAt, now < glideStartsAt {
            return
        }
        guard let previousTimestamp = lastDisplayTimestamp else {
            self.lastDisplayTimestamp = now
            glideHasStarted = true
            return
        }
        self.lastDisplayTimestamp = now
        scrollOffset = FirstRunAutoScroll.advance(
            offset: scrollOffset, dt: now - previousTimestamp,
            maxOffset: Double(maxScrollOffset)
        )
        updateScroll(refreshingMask: false)
    }

    private func stopDisplayLink(preserveOffset: Bool) {
        displayLink?.invalidate()
        displayLink = nil
        lastDisplayTimestamp = nil
        glideStartsAt = nil
        if !preserveOffset {
            scrollOffset = 0
        }
    }

    private func updateScroll(refreshingMask: Bool) {
        guard mode == .scrolling, let edgeMask else { return }
        let maxOffset = Double(maxScrollOffset)
        if heldAtTop { scrollOffset = 0 }
        scrollOffset = min(max(0, scrollOffset), maxOffset)
        let rounded = ceil(scrollOffset * Double(UIScreen.main.scale)) / Double(UIScreen.main.scale)
        track.transform = CGAffineTransform(translationX: 0, y: -CGFloat(rounded))
        let edges = FirstRunAutoScroll.edges(offset: scrollOffset, maxOffset: maxOffset)
        guard refreshingMask || edges != lastEdges else { return }
        lastEdges = edges
        let ramp = min(
            clip.bounds.height / 2,
            CGFloat(ScrollEdgeFade.ramp(FirstRunAutoScroll.edgeFade, hardEdge: hardEdge))
        )
        edgeMask.apply(stops: [
            (0, edges.top && ramp > 0 ? 0 : 1),
            (ramp, 1),
            (clip.bounds.height - ramp, 1),
            (clip.bounds.height, edges.bottom && ramp > 0 ? 0 : 1),
        ])
    }

    private var isLoading: Bool {
        guard gate != nil else { return false }
        return poolSignature.isEmpty
    }

    private func revealContent() {
        guard !hasRevealed else { return }
        hasRevealed = true
        cards.forEach {
            $0.alpha = 1
            $0.transform = .identity
        }
    }

    #if DEBUG
    var debugRevealCount: Int { hasRevealed ? 1 : 0 }
    var debugAllowsArtwork: Bool { mayLoadArtwork }
    var debugGate: UKReloadGate? { gate }
    #endif
}
#endif
