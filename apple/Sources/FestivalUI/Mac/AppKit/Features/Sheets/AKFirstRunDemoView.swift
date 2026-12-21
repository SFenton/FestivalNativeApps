#if os(macOS)
import AppKit
import FestivalCore
import FestivalDesign
import QuartzCore

// MARK: - Native guide demos

/// Decorative, bounded native samples. The adjacent title and description own the AX content.
@MainActor
final class AKFirstRunDemoView: NSView {
    enum PlaybackBoundary {
        case fadeOut, fadeIn, tick
    }

    private let page: FirstRunPageKey
    private let slide: FirstRunSlide
    private weak var session: FestivalSession?
    private let reduceMotion: () -> Bool
    private let foreground: (() -> Bool)?
    private let hardEdgesOverride: (() -> Bool)?
    private var instruments: FirstRunInstrumentRotation
    private var observation: AKObservation?
    private var timer: Timer?
    private var frameIndex = 0
    private var selectedBar = 0
    private var active = true
    private var mounted = false
    private var scrollOffset = 0.0
    private var lastTick: Date?
    private var lastPool: String?
    private var rows: [AKFirstRunSongRow] = []
    private var pool: [Song] = []
    private var rotation: FirstRunRowRotation<Song>?
    private var illustration: NSImage?
    private var illustrationSize = NSSize.zero
    private var illustrationAppearance: NSAppearance.Name?
    private let pulse = ShopPulseView(frame: .zero)
    private var observers: [NSObjectProtocol] = []
    private var workspaceObserver: NSObjectProtocol?
    private var above = FirstRunWindowRotation(pool: FirstRunDemoPool.rivalsAbove, count: 3)
    private var below = FirstRunWindowRotation(pool: FirstRunDemoPool.rivalsBelow, count: 3)
    private var metric = FirstRunRankByRotation()
    private var shopSamples: [FirstRunDemoSongs.ShopSample] = []
    private var shopSimulated = false
    private var swapTask: Task<Void, Never>?
    private var swapGeneration = 0
    private var swapping = false
    private var lastSwapIndices: [Int] = []
    private var entrancePlayed = false
    private let specimen = AKFirstRunSpecimen()
    private let presentationDate = Date()

    /// - Parameters:
    ///   - page: The page this demo explains.
    ///   - slide: The slide whose registered data and affordance are illustrated.
    ///   - session: The already-published catalogue and matching Shop; never starts a read.
    ///   - instruments: The charts currently enabled in Settings.
    ///   - reduceMotion: The system or explicit preference.
    ///   - foreground: An optional native activity source for hosted playback evidence.
    ///   - hardEdges: An optional system or app contrast/transparency source.
    init(
        page: FirstRunPageKey, slide: FirstRunSlide, session: FestivalSession? = nil,
        instruments: Set<Instrument> = Set(Instrument.allCases),
        reduceMotion: @escaping () -> Bool = { AKLayout.reduceMotion },
        foreground: (() -> Bool)? = nil, hardEdges: (() -> Bool)? = nil
    ) {
        self.page = page
        self.slide = slide
        self.session = session
        self.reduceMotion = reduceMotion
        self.foreground = foreground
        hardEdgesOverride = hardEdges
        self.instruments = FirstRunInstrumentRotation(visibleInstruments: Instrument.allCases.filter(instruments.contains))
        super.init(frame: .zero)
        setAccessibilityIdentifier("fst.first-run.demo.\(slide.id)")
        setAccessibilityElement(false)
        setAccessibilityChildren([])
        specimen.setAccessibilityElement(false)
        specimen.setAccessibilityChildren([])
        if slide.id == "compete-rivals" || slide.id == "compete-hub" {
            above.resize(visible: 2); below.resize(visible: 2)
        }
        addSubview(specimen)
        if showsShopPulse {
            pulse.setAccessibilityElement(false)
            pulse.setAccessibilityRole(.unknown)
            pulse.setAccessibilityChildren([])
            addSubview(pulse)
        }
        let center = NotificationCenter.default
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification,
                     NSWindow.didChangeOcclusionStateNotification, UserDefaults.didChangeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshPlayback() }
            })
        }
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.refreshPlayback() } }
        if let session {
            observation = AKObservation(track: {
                _ = session.firstRunSongPool
                _ = session.firstRunSongPoolObservation
                _ = session.currentShop
                _ = session.shopError
                _ = session.publicationId
            }, apply: { [weak self] in self?.bind() })
        }
        bind()
        configureSpecimen()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    isolated deinit {
        timer?.invalidate()
        swapTask?.cancel()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        if let workspaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver) }
    }

    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        mounted = window != nil
        if !mounted { settleSwap() }
        refreshPlayback()
    }

    /// The committed decorative snapshot; it is not an accessibility element.
    var renderedSample: String {
        if slide.id == "songinfo-bar-select" { return "bar:\(selectedBar)" }
        if slide.id == "rivals-instruments" {
            return [instruments.currentInstrument?.rawValue ?? "", rivalRows.map(\.0).joined(separator: ",")]
                .joined(separator: ":")
        }
        if slide.id == "suggestions-category-card" {
            return "\(demoHeading):\(rows.map(\.sample).joined(separator: "|"))"
        }
        if slide.id == "rivals-detail" {
            return "\(demoHeading):\(rows.map(\.sample).joined(separator: "|"))"
        }
        if slide.id == "leaderboards-experimental-metrics" { return metric.visibleSelection.rawValue }
        if slide.id == "statistics-instrument-breakdown" { return slide.title }
        if isRivalGroups { return groupSample }
        if slide.id == "compete-hub" {
            return frameIndex.isMultiple(of: 2) ? "leaderboard:\(sampleRows.map(\.0).joined(separator: "|"))"
                : "rivals:\(groupSample)"
        }
        if slide.id == "songinfo-paths" || slide.id == "playerhistory-sort"
            || slide.id == "statistics-select-profile" || slide.id == "statistics-switch-profile" {
            return specimen.parts.joined(separator: "|")
        }
        if slide.id == "playerhistory-score-list" {
            return "best:\(FirstRunDemoPool.ownHistory.first?.newScore ?? 0)|\(specimen.parts.joined(separator: "|"))"
        }
        if slide.id == "songinfo-chart" || slide.id == "songinfo-view-all" || slide.id == "songinfo-top-scores"
            || slide.id == "statistics-percentiles" {
            return specimen.parts.joined(separator: "|")
        }
        if slide.id == "statistics-drill-down" {
            return FirstRunStatisticsSamples.drillDown.map { "\($0.label):\($0.value)\($0.link == nil ? "" : ":linked")" }.joined(separator: "|")
        }
        if slide.id == "suggestions-global-filter" {
            return "General|\(SuggestionCategoryType.allCases.map(\.label).joined(separator: "|"))"
        }
        if slide.id == "suggestions-instrument-filter" {
            return "Instruments|Lead|Bass|Drums|Vocals|Instrument-Specific"
        }
        if usesSongs { return rows.map(\.sample).joined(separator: "|") }
        if slide.id == "suggestions-infinite-scroll" { return String(format: "offset:%.2f", scrollOffset) }
        if illustration != nil {
            if slide.id == "songs-navigation" { return "native-sidebar" }
            if slide.id == "songs-sort" { return "native-sort" }
            if slide.id == "songs-filter" { return "native-filter" }
        }
        return sampleRows.map(\.0).joined(separator: "|")
    }

    /// The currently rendered rival names for an instrument and direction, never an AX label.
    var renderedRivals: [String] { rivalRows.map(\.0) }

    /// The scheduled playback deadline, absent when the slide is paused.
    var nextTick: Date? { timer?.fireDate }

    /// The native, decorative specimens mounted by guide-specific lessons.
    var sampleParts: [String] { specimen.parts }

    /// Native control specimens held off-tree so they can never become accessibility stops.
    var sampleControls: [NSControl] { specimen.controls }

    /// The committed data, or a fading swap, without exposing an accessibility element.
    var sampleState: String {
        if isRivalGroups { return "group:\(nextRivalGroup):\(groupSample)" }
        if slide.id == "leaderboards-experimental-metrics" { return metric.visibleSelection.rawValue }
        if slide.id == "statistics-drill-down" { return "linked:\(FirstRunStatisticsSamples.drillDown.filter { $0.link != nil }.map(\.id).joined(separator: ","))" }
        if slide.id == "statistics-instrument-breakdown" { return "\(instruments.currentInstrument?.rawValue ?? ""):\(specimen.parts.joined(separator: ","))" }
        if slide.id == "playerhistory-score-list" { return "best:\(FirstRunDemoPool.ownHistory.first?.newScore ?? 0)" }
        if isShopRows || slide.id == "songs-shop-highlight" || slide.id == "songs-new-in-shop" || slide.id == "songs-leaving-tomorrow" {
            let phases = rows.map { "\($0.sample):\($0.phaseName)" }.joined(separator: "|")
            return "\(phases):\(shopSimulated)"
        }
        return renderedSample
    }

    /// Whether a real timer is currently in its fade-out / commit / fade-in choreography.
    var isSwapping: Bool { swapping }

    /// Observes scheduled playback after each fade or immediate commit.
    var playbackBoundary: (@MainActor (PlaybackBoundary) -> Void)?

    /// The native specimen currently shown for a timed chart selection; it has no AX stops.
    var selectedDetail: NSView? { specimen.selectedDetail }

    /// Whether the native window and slide currently allow automatic decorative playback.
    var plays: Bool {
        let visible = foreground?() ?? (window?.occlusionState.contains(.visible) == true && NSApp.isActive)
        return FirstRunDemoTickerPolicy.runs(
            active: active && mounted && visible, enabled: isAnimated,
            constrained: false, reduceMotion: reduceMotion(),
            stillBackground: DebugAnimationOverride.stillBackground,
            opaque: slide.id == "suggestions-infinite-scroll" && hardEdges
        )
    }

    /// - Parameter active: Whether the carousel currently displays this slide.
    func setActive(_ active: Bool) {
        self.active = active
        if !active { settleSwap() }
        refreshPlayback()
        if active, mounted, !entrancePlayed { playEntrance() }
    }

    /// Rechecks native window and accessibility policy after system settings or focus change.
    func refreshPlayback() {
        if slide.id == "suggestions-infinite-scroll" { needsDisplay = true }
        if reduceMotion() || DebugAnimationOverride.stillBackground {
            scrollOffset = 0
            frameIndex = 0
            selectedBar = 0
            above = FirstRunWindowRotation(pool: FirstRunDemoPool.rivalsAbove, count: slide.id == "compete-rivals" || slide.id == "compete-hub" ? 2 : 3)
            below = FirstRunWindowRotation(pool: FirstRunDemoPool.rivalsBelow, count: slide.id == "compete-rivals" || slide.id == "compete-hub" ? 2 : 3)
            metric.reset(nowMilliseconds: 0)
            settleSwap()
            configureSpecimen()
            needsDisplay = true
        }
        updatePulse()
        guard plays else {
            timer?.invalidate()
            timer = nil
            lastTick = nil
            if swapping { settleSwap() }
            return
        }
        // Unrelated window and defaults notifications must not postpone the next tick.
        guard timer == nil else { return }
        let interval = slide.id == "suggestions-infinite-scroll" ? 1.0 / 30.0
            : slide.id == "songinfo-bar-select" ? 2.5 : 5.0
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduledTick() }
        }
    }

    /// Advances one native playback step; the same path drives the actual mounted timer.
    func tick() {
        guard plays else { return }
        if swapTask != nil { settleSwap(); return }
        commitTick()
        if swaps, !reduceMotion(), !DebugAnimationOverride.stillBackground { animateSwap(fadeOut: false) }
    }

    private func scheduledTick() {
        guard plays else { return }
        if swaps, !reduceMotion(), !DebugAnimationOverride.stillBackground {
            guard swapTask == nil else { return }
            swapGeneration += 1
            let generation = swapGeneration
            swapping = true
            animateSwap(fadeOut: true)
            swapTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .milliseconds(Int(Self.swapSeconds(self?.slide.id) * 1_000))) }
                catch { return }
                guard let self, self.swapGeneration == generation, self.plays else { return }
                self.swapTask = nil
                self.swapping = false
                self.commitTick()
                self.animateSwap(fadeOut: false)
                self.playbackBoundary?(.fadeIn)
            }
            playbackBoundary?(.fadeOut)
        } else {
            commitTick()
            playbackBoundary?(.tick)
        }
    }

    private func commitTick() {
        if slide.id == "suggestions-infinite-scroll" {
            let now = Date()
            let delta = lastTick.map { now.timeIntervalSince($0) } ?? 1.0 / 30.0
            lastTick = now
            scrollOffset = FirstRunAutoScroll.advance(offset: scrollOffset, dt: delta, maxOffset: 120)
            needsDisplay = true
        } else if slide.id == "songinfo-bar-select" {
            selectedBar = (selectedBar + 1) % max(1, chartValues.count)
            configureSpecimen()
            needsDisplay = true
        } else if slide.id == "rivals-instruments" {
            if instruments.advance() { configureSpecimen(); needsDisplay = true }
        } else if isRivalGroups {
            if nextRivalGroup == 0 { above.advance() } else { below.advance() }
            frameIndex += 1
            configureSpecimen()
            needsDisplay = true
        } else if slide.id == "leaderboards-experimental-metrics" {
            metric.advance(nowMilliseconds: (frameIndex + 1) * 5_000)
            frameIndex += 1
            configureSpecimen()
            needsDisplay = true
        } else {
            frameIndex += 1
            if slide.id == "suggestions-category-card" {
                bindRows(FirstRunSuggestionsCategoryCardDemo.window(of: pool, template: frameIndex, songsPerCard: songCount, stride: 2))
            } else if var rotation, rotatesRows, rotation.canRotate {
                let indices = rotation.nextSwap()
                lastSwapIndices = indices
                rotation.replace(indices)
                self.rotation = rotation
                bindRows(rotation.rows, swapping: indices)
            }
            if slide.id == "leaderboards-overview" || slide.id == "compete-leaderboards"
                || slide.id == "statistics-instrument-breakdown" {
                instruments.advance()
            }
            if slide.id == "rivals-detail" || slide.id == "compete-hub" || slide.id == "statistics-instrument-breakdown" { configureSpecimen() }
            needsDisplay = true
        }
    }

    private var isRivalGroups: Bool { slide.id == "rivals-overview" || slide.id == "compete-rivals" }
    private var nextRivalGroup: Int { frameIndex.isMultiple(of: 2) ? 0 : 1 }
    private var isShopRows: Bool { slide.id.hasPrefix("shop-") && slide.id != "shop-overview" }
    private var swaps: Bool {
        isRivalGroups || slide.id == "rivals-instruments" || slide.id == "rivals-detail"
            || slide.id == "compete-hub" || slide.id == "suggestions-category-card"
            || slide.id == "songinfo-bar-select" || slide.id == "statistics-instrument-breakdown"
            || slide.id == "leaderboards-overview" || slide.id == "compete-leaderboards" || rotatesRows
    }
    private var groupSample: String {
        "Above You:\(above.rows.map(\.name).joined(separator: ","))|Below You:\(below.rows.map(\.name).joined(separator: ","))"
    }

    private static func swapSeconds(_ id: String?) -> Double {
        id == "songinfo-bar-select" ? FirstRunDemoTiming.barSelectFadeSeconds : FirstRunDemoTiming.fadeSeconds
    }

    private func settleSwap() {
        swapGeneration += 1
        swapTask?.cancel()
        swapTask = nil
        let commit = swapping && !reduceMotion() && !DebugAnimationOverride.stillBackground
        swapping = false
        specimen.layer?.removeAnimation(forKey: "guideSwap")
        specimen.layer?.opacity = 1
        specimen.layer?.transform = CATransform3DIdentity
        for row in rows { row.layer?.removeAnimation(forKey: "guideSwap"); row.layer?.opacity = 1; row.layer?.transform = CATransform3DIdentity }
        for view in specimen.entranceViews { view.layer?.removeAnimation(forKey: "guideSwap"); view.layer?.opacity = 1 }
        if commit { commitTick() }
    }

    private func animateSwap(fadeOut: Bool) {
        let duration = Self.swapSeconds(slide.id)
        let views: [NSView]
        if isRivalGroups {
            views = specimen.groupViews(fadeOut ? nextRivalGroup : 1 - nextRivalGroup)
        } else if slide.id == "songinfo-bar-select" {
            views = [specimen.selectedDetail].compactMap { $0 }
        } else if rotatesRows && slide.id != "rivals-detail" {
            var preview = rotation
            let indices = fadeOut ? preview?.nextSwap() ?? [] : lastSwapIndices
            views = indices.compactMap { rows.indices.contains($0) ? rows[$0] : nil }
        } else { views = rows.isEmpty ? [specimen] : rows }
        for view in views {
            view.wantsLayer = true
            guard let layer = view.layer else { continue }
            let opacity = CABasicAnimation(keyPath: "opacity")
            opacity.fromValue = fadeOut ? 1 : 0
            opacity.toValue = fadeOut ? 0 : 1
            opacity.duration = duration
            opacity.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1)
            layer.opacity = fadeOut ? 0 : 1
            layer.add(opacity, forKey: "guideSwap")
        }
    }

    private func playEntrance() {
        entrancePlayed = true
        guard FirstRunMotion.entranceAnimates(reduceMotion: reduceMotion(), stillBackground: DebugAnimationOverride.stillBackground) else { return }
        for (index, view) in specimen.entranceViews.enumerated() {
            view.wantsLayer = true
            guard let layer = view.layer else { continue }
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0; fade.toValue = 1
            fade.beginTime = CACurrentMediaTime() + Double(index) * FirstRunMotion.staggerSeconds
            fade.duration = FirstRunMotion.entranceSeconds
            fade.fillMode = .backwards
            layer.add(fade, forKey: "guideEntrance")
        }
    }

    private var showsShopPulse: Bool {
        (slide.id.contains("shop") && slide.id != "shop-overview") || slide.id.hasSuffix("-leaving-tomorrow")
            || slide.id == "statistics-drill-down" || slide.id == "songinfo-view-all" || slide.id == "songinfo-top-scores"
    }

    private var isAnimated: Bool {
        (showsShopPulse && slide.id != "statistics-drill-down")
            || slide.id == "songs-icons" || slide.id == "songs-song-list" || slide.id == "songs-metadata"
            || slide.id == "songinfo-bar-select" || slide.id == "rivals-instruments"
            || isRivalGroups || slide.id == "rivals-detail" || slide.id == "compete-hub"
            || slide.id == "suggestions-infinite-scroll" || slide.id == "suggestions-category-card"
            || slide.id == "statistics-top-songs" || slide.id == "statistics-instrument-breakdown"
            || slide.id == "leaderboards-overview" || slide.id == "compete-leaderboards"
            || slide.id == "leaderboards-experimental-metrics"
    }

    private var rotatesRows: Bool {
        slide.id == "songs-song-list" || slide.id == "songs-icons" || slide.id == "songs-metadata"
            || slide.id == "statistics-top-songs" || slide.id == "rivals-detail"
    }

    private var demoHeading: String {
        if slide.id == "suggestions-category-card" {
            return FirstRunSuggestionsCategoryCardDemo.templates[frameIndex % FirstRunSuggestionsCategoryCardDemo.templates.count].title
        }
        if slide.id == "rivals-detail" {
            return FirstRunDemoPool.rivalDetailCategories[frameIndex % FirstRunDemoPool.rivalDetailCategories.count].title
        }
        return slide.title
    }

    private var hardEdges: Bool {
        hardEdgesOverride?() ?? (AKLayout.increasedContrast || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
            || UserDefaults.standard.bool(forKey: "fst.accessibility.lessTransparency"))
    }

    private func updatePulse() {
        guard pulse.superview != nil else { return }
        let color = slide.id == "songinfo-view-all" || slide.id == "songinfo-top-scores" ? BrandTokens.accentPurple
            : slide.id == "statistics-drill-down" ? BrandTokens.accentBlue
            : slide.id.contains("leaving") ? BrandTokens.statusRed
            : slide.id.contains("new") ? BrandTokens.gold : BrandTokens.statusGreen
        let running = FirstRunPulsePolicy.runs(
            slideActive: active && mounted && (foreground?() ?? (window?.occlusionState.contains(.visible) == true && NSApp.isActive)),
            reduceMotion: reduceMotion(), stillBackground: DebugAnimationOverride.stillBackground
        )
        pulse.apply(.init(
            shape: .roundedStroke(cornerRadius: 6, lineWidth: FirstRunPulse.lineWidth),
            color: color, period: FirstRunDemoTiming.guidePulseSeconds, restingOpacity: 0.6,
            running: running, opacity: { 0.3 + 0.7 * (1 - cos(2 * .pi * $0 / FirstRunDemoTiming.guidePulseSeconds)) / 2 }
        ), color: color.nsColor.cgColor)
        for row in rows { row.setPulse(running: running) }
        specimen.setPulses(running: running)
    }

    private var usesSongs: Bool {
        slide.id == "songs-song-list" || slide.id == "songs-icons" || slide.id == "songs-metadata"
            || slide.id == "songs-shop-highlight" || slide.id == "songs-new-in-shop"
            || slide.id == "songs-leaving-tomorrow" || slide.id == "statistics-top-songs"
            || slide.id == "rivals-detail" || slide.id == "suggestions-category-card"
            || slide.id.hasPrefix("shop-")
    }

    private var songCount: Int {
        switch slide.id {
        case "songs-icons": 2
        case "songs-metadata": 1
        case "shop-overview": 6
        case "shop-highlighting", "shop-new-items", "shop-leaving-tomorrow": 4
        default: 3
        }
    }

    private func bind() {
        guard usesSongs else { return }
        let available = session?.firstRunSongPool ?? []
        let offers: [String: ShopSong]
        if let session, let shop = session.currentShop, session.shopError == nil, !shop.isStale,
           SongShopPublicationPolicy.matches(
               catalogue: session.firstRunSongPoolObservation ?? -1,
               shop: shop.observedPublicationId, current: session.publicationId
           ) {
            offers = Dictionary(shop.shop.songs.map { ($0.songId, $0) }, uniquingKeysWith: { first, _ in first })
        } else { offers = [:] }
        let shop = slide.id == "songs-shop-highlight" || slide.id == "songs-new-in-shop"
            || slide.id == "songs-leaving-tomorrow" || slide.id.hasPrefix("shop-")
        let candidates: [Song]
        var samples: [FirstRunDemoSongs.ShopSample] = []
        var simulated = false
        if shop, !offers.isEmpty {
            switch slide.id {
            case "songs-shop-highlight", "shop-highlighting":
                samples = FirstRunDemoSongs.shopHighlightSamples(from: available, offers: offers) ?? []
            case "songs-new-in-shop", "shop-new-items":
                let result = FirstRunDemoSongs.newInShopSamples(from: available, offers: offers)
                samples = result?.samples ?? []; simulated = result?.isSimulated ?? false
            case "songs-leaving-tomorrow", "shop-leaving-tomorrow":
                if slide.id == "songs-leaving-tomorrow" {
                    let songs = FirstRunDemoSongs.songsLeavingPool(from: available, offers: offers)
                    let phases = FirstRunDemoSongs.songsLeavingPhases(for: songs, offers: offers, fittedCount: songs.count)
                    samples = zip(songs, phases.phases).map { .init(song: $0.0, phase: $0.1) }
                    simulated = phases.isSimulated
                } else {
                    let result = FirstRunDemoSongs.leavingTomorrowSamples(from: available, offers: offers, usesWebCycle: true)
                    samples = result?.samples ?? []; simulated = result?.isSimulated ?? false
                }
            default:
                break
            }
            candidates = samples.isEmpty ? FirstRunDemoSongs.pickItemShop(
                from: available, shopIDs: Array(offers.keys), count: FirstRunDemoSongs.rotationPoolSize, seed: 1
            ) : samples.map(\.song)
        } else {
            candidates = FirstRunDemoSongs.pick(from: available, count: FirstRunDemoSongs.rotationPoolSize)
        }
        if samples.isEmpty, shop && slide.id != "shop-overview" {
            let highlight: ShopHighlight? = slide.id.contains("new") ? .new : slide.id.contains("leaving") ? .leavingTomorrow : nil
            if session == nil || available.isEmpty {
                samples = candidates.enumerated().map { index, song in
                    let phase = FirstRunShopRowPhase.phase(at: index, highlight: highlight)
                    return .init(song: song, phase: phase)
                }
            }
        }
        let signature = candidates.map(\.songId).joined(separator: "|") + ":" + samples.map { $0.phase.highlight?.rawValue ?? ($0.phase == .inShop ? "inShop" : "plain") }.joined(separator: ",") + ":\(simulated)"
        guard signature != lastPool else { return }
        lastPool = signature
        pool = candidates
        shopSamples = samples
        shopSimulated = simulated
        rotation = FirstRunRowRotation(pool: pool, visible: songCount)
        bindRows(rotation?.rows ?? [])
    }

    private func bindRows(_ songs: [Song], swapping: [Int] = []) {
        let content = songs.isEmpty ? FirstRunDemoSongs.placeholders(count: songCount) : songs
        let previous = rows.map(\.sample)
        for row in rows { row.removeFromSuperview() }
        rows = content.enumerated().map { index, song in
            let phase = shopSamples.first { $0.song.songId == song.songId }?.phase
                ?? (song.isFirstRunPlaceholder && slide.id != "shop-overview" && (slide.id.hasPrefix("shop-") || slide.id == "songs-shop-highlight" || slide.id == "songs-new-in-shop" || slide.id == "songs-leaving-tomorrow")
                    ? FirstRunShopRowPhase.phase(at: index, highlight: slide.id.contains("new") ? .new : slide.id.contains("leaving") ? .leavingTomorrow : nil) : nil)
            let row = AKFirstRunSongRow(song: song, index: index, slide: slide.id, session: session, phase: phase)
            if slide.id == "rivals-detail" {
                let category = FirstRunDemoPool.rivalDetailCategories[frameIndex % FirstRunDemoPool.rivalDetailCategories.count]
                let rank = category.ranks[index % category.ranks.count]
                row.setComparison(rank)
            }
            row.translatesAutoresizingMaskIntoConstraints = true
            row.setAccessibilityElement(false)
            row.setAccessibilityChildren([])
            addSubview(row)
            if swapping.contains(index), previous.indices.contains(index), previous[index] != row.sample {
                row.wantsLayer = true
                row.layer?.opacity = 1
            }
            return row
        }
        if pulse.superview != nil, let last = rows.last {
            addSubview(pulse, positioned: .above, relativeTo: last)
        }
        needsLayout = true
        needsDisplay = true
        updatePulse()
    }

    override func layout() {
        super.layout()
        updateIllustration()
        specimen.frame = NSRect(x: 26, y: 56, width: max(0, bounds.width - 52), height: max(0, bounds.height - 78))
        pulse.frame = NSRect(x: 26, y: 58, width: max(0, bounds.width - 52), height: usesSongs ? 60 : 34)
        if slide.id == "statistics-drill-down" { pulse.frame = NSRect(x: 26, y: 58, width: max(0, (bounds.width - 60) / 2), height: 70) }
        if slide.id == "songinfo-view-all" || slide.id == "songinfo-top-scores" {
            if let action = specimen.actionView {
                pulse.frame = action.convert(action.bounds, to: self).insetBy(dx: -2, dy: -2)
            }
        }
        guard !rows.isEmpty else { return }
        let width = max(0, bounds.width - 52)
        let height: CGFloat = 60
        if slide.id == "shop-overview" {
            let columns = 3
            let tile = max(1, (width - 16) / CGFloat(columns))
            for (index, row) in rows.enumerated() {
                row.frame = NSRect(x: 26 + CGFloat(index % columns) * (tile + 8),
                                   y: 58 + CGFloat(index / columns) * (tile + 8), width: tile, height: tile)
                row.layoutSubtreeIfNeeded()
            }
        } else {
            let spacing: CGFloat = 8
            for (index, row) in rows.enumerated() {
                row.frame = NSRect(x: 26, y: 58 + CGFloat(index) * (height + spacing), width: width, height: height)
                row.layoutSubtreeIfNeeded()
            }
        }
    }

    private func updateIllustration() {
        guard slide.id == "songs-sort" || slide.id == "songs-filter" || slide.id == "songs-navigation" else { return }
        let size = NSSize(width: max(1, bounds.width - 52), height: max(1, bounds.height - 78))
        guard size != illustrationSize || effectiveAppearance.name != illustrationAppearance else { return }
        illustrationSize = size
        illustrationAppearance = effectiveAppearance.name
        let controller: NSViewController
        if slide.id == "songs-sort" {
            controller = AKSongsSortController(
                mode: .title, ascending: true, modes: SongSortMode.catalogueModes, instrumentModes: [],
                shopAvailable: false, identifier: "fst.first-run.illustration.sort", apply: { _, _ in }
            )
        } else if slide.id == "songs-filter" {
            controller = AKSongsFilterController(
                general: SongGeneralFilter(), player: SongPlayerScoreFilter(), instrument: nil,
                visible: Set(Instrument.allCases), songs: [], showShop: true, shopAvailable: false,
                selectedPlayer: true, scoreAvailable: false, invalid: false, seasons: [], apply: { _, _, _ in }
            )
        } else {
            let sidebar = AKSidebarViewController()
            _ = sidebar.view
            sidebar.configure(visible: MacSidebarPolicy.destinations(hasPlayer: true, hideShop: false), selected: .songs, player: nil)
            controller = sidebar
        }
        let view = controller.view
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -10_000, y: -10_000), size: size),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = effectiveAppearance
        window.contentView = view
        window.orderOut(nil)
        defer { window.close() }
        view.frame = NSRect(origin: .zero, size: size)
        view.layoutSubtreeIfNeeded()
        if let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let image = NSImage(size: size)
            image.addRepresentation(bitmap)
            illustration = image
        }
    }

    private func configureSpecimen() {
        switch slide.id {
        case "songinfo-chart":
            let instrument = instruments.currentInstrument ?? .lead
            let available = instruments.visibleInstruments.isEmpty ? [.lead, .bass, .drums, .vocals] : instruments.visibleInstruments
            specimen.configure(.chart(instrument, available, selected: nil, date: presentationDate))
        case "songinfo-bar-select":
            specimen.configure(.chart(.lead, [], selected: selectedBar, date: presentationDate))
        case "songinfo-view-all":
            specimen.configure(.scores(top: false))
        case "songinfo-top-scores":
            specimen.configure(.scores(top: true))
        case "leaderboards-experimental-metrics":
            specimen.configure(.rank(metric.visibleSelection))
        case "compete-rivals", "rivals-overview":
            specimen.configure(.rivals(above.rows, below.rows))
        case "compete-hub":
            if frameIndex.isMultiple(of: 2) {
                specimen.configure(.ranking)
            } else { specimen.configure(.rivals(above.rows, below.rows)) }
        case "rivals-instruments":
            let visible = instruments.visibleInstruments
            let current = instruments.currentInstrument.flatMap { visible.firstIndex(of: $0) } ?? 0
            let slice = visible.isEmpty ? [] : (0..<min(3, visible.count)).map { visible[(current + $0) % visible.count] }
            specimen.configure(.instruments(slice))
        case "songinfo-paths":
            specimen.configure(.paths)
        case "songinfo-shop-button", "songinfo-new-in-shop", "songinfo-leaving-tomorrow":
            specimen.configure(.shop(slide.id.contains("leaving") ? .leaving : slide.id.contains("new") ? .new : .inShop))
        case "playerhistory-score-list":
            specimen.configure(.history)
        case "playerhistory-sort":
            specimen.configure(.historySort)
        case "statistics-select-profile":
            specimen.configure(.identity(.select))
        case "statistics-switch-profile":
            specimen.configure(.identity(.switchTo))
        case "statistics-drill-down":
            specimen.configure(.tiles(FirstRunStatisticsSamples.drillDown))
        case "statistics-overview":
            specimen.configure(.tiles(FirstRunStatisticsSamples.overview))
        case "statistics-percentiles":
            specimen.configure(.percentiles)
        case "statistics-instrument-breakdown":
            specimen.configure(.tiles(Array(FirstRunStatisticsSamples.instrument(for: instruments.currentInstrument ?? .lead).filter {
                ["songs-played", "full-combos", "stars-6", "avg-accuracy"].contains($0.id)
            })))
        case "suggestions-global-filter":
            specimen.configure(.suggestions(global: true))
        case "suggestions-instrument-filter":
            specimen.configure(.suggestions(global: false))
        default:
            break
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let bounds = bounds.insetBy(dx: 8, dy: 8)
        NSColor.controlBackgroundColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 14, yRadius: 14).fill()
        let x = bounds.minX + 18
        let y = bounds.minY + 14
        let width = bounds.width - 36
        text(demoHeading, at: NSPoint(x: x, y: y), width: width, font: .preferredFont(forTextStyle: .headline))
        if shopSimulated {
            text("Some demo data may be simulated.", at: NSPoint(x: x, y: y + 18), width: width, font: .preferredFont(forTextStyle: .caption1))
        }
        if let illustration {
            illustration.draw(in: NSRect(x: 26, y: 58, width: illustrationSize.width, height: illustrationSize.height))
        } else if slide.id == "suggestions-infinite-scroll" {
            drawSuggestions(x: x, y: y + 34, width: width)
        } else if slide.id.contains("paths") {
            return
        } else if specimen.hasContent {
            return
        } else if !usesSongs {
            if slide.id == "leaderboards-your-rank" {
                NSColor.controlBackgroundColor.setFill()
                NSBezierPath(roundedRect: NSRect(x: x, y: y + 34, width: width, height: 190), xRadius: 10, yRadius: 10).fill()
            }
            for (index, line) in sampleRows.enumerated() {
                let rect = NSRect(x: x, y: y + 34 + CGFloat(index) * 38, width: width, height: 30)
                let selected = slide.id == "leaderboards-your-rank" && index == 2
                let active = index == (frameIndex % max(1, sampleRows.count)) && isAnimated
                if selected { RankingRowSurface.playerFill.nsColor.setFill() }
                else if active { NSColor.controlAccentColor.withAlphaComponent(0.25).setFill() }
                else if slide.id != "leaderboards-your-rank" { NSColor.labelColor.withAlphaComponent(0.06).setFill() }
                if selected { NSBezierPath(rect: rect).fill() }
                else if slide.id == "leaderboards-your-rank" {
                    if index > 0 {
                        NSColor.separatorColor.setStroke()
                        let separator = NSBezierPath()
                        separator.move(to: NSPoint(x: rect.minX, y: rect.minY - 4))
                        separator.line(to: NSPoint(x: rect.maxX, y: rect.minY - 4))
                        separator.stroke()
                    }
                }
                else { NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill() }
                text(line.0, at: NSPoint(x: rect.minX + 8, y: rect.minY + 6), width: width * 0.67, font: .preferredFont(forTextStyle: .body))
                if let value = line.1 {
                    let trailing = NSRect(x: rect.minX + width * 0.66, y: rect.minY + 6, width: width * 0.31, height: 20)
                    let style = NSMutableParagraphStyle()
                    style.alignment = .right
                    (value as NSString).draw(in: trailing, withAttributes: [.font: NSFont.preferredFont(forTextStyle: .body), .foregroundColor: NSColor.labelColor, .paragraphStyle: style])
                }
            }
        }
    }

    private var rivalRows: [(String, String?)] {
        guard let instrument = instruments.currentInstrument,
              let pools = FirstRunDemoPool.instrumentRivals[instrument] else { return [] }
        return [
            (pools.above.first?.name ?? "", "Above"),
            (pools.below.first?.name ?? "", "Below"),
        ]
    }

    private var sampleRows: [(String, String?)] {
        if slide.id == "rivals-instruments" { return rivalRows }
        if slide.id == "compete-hub", !frameIndex.isMultiple(of: 2) { return [] }
        if slide.id == "compete-hub" {
            return (Array(FirstRunDemoPool.rankings.prefix(4)) + [FirstRunDemoPool.rankingNeighborhood[3]])
                .map { ("\($0.rank)  \($0.name)", $0.rating) }
        }
        if slide.id == "leaderboards-your-rank" {
            return FirstRunDemoPool.rankingNeighborhood.dropFirst().prefix(5).map { ("\($0.rank)  \($0.name)", $0.rating) }
        }
        if slide.id.hasPrefix("songs-") {
            return [("Song List", "Songs"), ("Score History", "Charts"), ("Item Shop", "Available")]
        }
        if slide.id.hasPrefix("songinfo-") {
            switch slide.id {
            case "songinfo-top-scores": return FirstRunDemoPool.topScores.map { ($0.name, $0.score.formatted()) }
            case "songinfo-view-all": return FirstRunDemoPool.ownScores.map { ($0.name, $0.score.formatted()) }
            case "songinfo-shop-button", "songinfo-new-in-shop", "songinfo-leaving-tomorrow":
                return [("Item Shop", slide.id.contains("leaving") ? "Last Day" : slide.id.contains("new") ? "New" : "Available"), ("Song Detail", "Open in Item Shop")]
            default: return [("Lead", "486,500"), ("Bass", "412,300"), ("Drums", "347,100")]
            }
        }
        if slide.id.hasPrefix("playerhistory-") {
            return FirstRunDemoPool.ownScores.map { ($0.name, $0.score.formatted()) }
        }
        if slide.id.hasPrefix("statistics-") {
            switch slide.id {
            case "statistics-select-profile": return [("Choose Profile", "Select"), ("Public scores", "Available")]
            case "statistics-switch-profile": return [("Current Profile", "Switch"), ("Choose another player", "Select")]
            case "statistics-instrument-breakdown":
                return FirstRunStatisticsSamples.instrument(for: instruments.currentInstrument ?? .lead).prefix(4)
                    .map { ($0.label, $0.value) }
            case "statistics-percentiles": return [("Top 1%", "3"), ("Top 5%", "12"), ("Top 10%", "28"), ("Top 25%", "55")]
            default: return [("Total Score", "2,480,000"), ("Songs Played", "512"), ("Full Combos", "124"), ("Gold Stars", "83")]
            }
        }
        if slide.id.hasPrefix("leaderboards-") || slide.id.hasPrefix("compete-") {
            if slide.id == "compete-rivals" { return [("Rivals", "Compare"), ("Head-to-head", "Charts")] }
            if slide.id == "compete-hub" {
                return frameIndex.isMultiple(of: 2) ? [("Leaderboards", "Rankings"), ("Rivals", "Compare")]
                    : FirstRunDemoPool.rivalsAbove.prefix(3).map { ($0.name, "\($0.shared) songs") }
            }
            return FirstRunDemoPool.rankings(for: instruments.currentInstrument ?? .lead).prefix(4)
                .map { ("\($0.rank)  \($0.name)", $0.rating) }
        }
        if slide.id.hasPrefix("rivals-") {
            let pool = frameIndex.isMultiple(of: 2) ? FirstRunDemoPool.rivalsAbove : FirstRunDemoPool.rivalsBelow
            return pool.prefix(4).map { ($0.name, "\($0.shared) songs") }
        }
        if slide.id.hasPrefix("suggestions-") {
            return [("Improve Your Scores", "Songs"), ("Try Something New", "Songs"), ("Instrument", "Lead"), ("Filter", "All")]
        }
        return [(page.label, nil)]
    }

    private var chartValues: [Int] {
        FirstRunDemoPool.scoreHistory.map(\.score)
    }

    private func drawSuggestions(x: CGFloat, y: CGFloat, width: CGFloat) {
        let clip = NSRect(x: x, y: y, width: width, height: 190)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: clip).addClip()
        let names = ["Improve Your Scores", "Try Something New", "Near Full Combos", "Unplayed Songs", "Percentile Push", "More Suggestions"]
        for (index, name) in names.enumerated() {
            let rowY = y + CGFloat(index) * 48 - CGFloat(scrollOffset)
            let alpha: CGFloat
            if hardEdges { alpha = 1 }
            else if rowY < clip.minY { alpha = max(0, min(1, (rowY + 36 - clip.minY) / 36)) }
            else if rowY + 36 > clip.maxY { alpha = max(0, min(1, (clip.maxY - rowY) / 36)) }
            else { alpha = 1 }
            NSColor.labelColor.withAlphaComponent(0.12 * alpha).setFill()
            NSBezierPath(roundedRect: NSRect(x: x, y: rowY, width: width, height: 36), xRadius: 6, yRadius: 6).fill()
            (name as NSString).draw(in: NSRect(x: x + 8, y: rowY + 8, width: width - 16, height: 22), withAttributes: [
                .font: NSFont.preferredFont(forTextStyle: .body), .foregroundColor: NSColor.labelColor.withAlphaComponent(alpha),
            ])
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private func text(_ value: String, at point: NSPoint, width: CGFloat, font: NSFont) {
        (value as NSString).draw(
            in: NSRect(origin: point, size: NSSize(width: max(1, width), height: 25)),
            withAttributes: [.font: font, .foregroundColor: NSColor.labelColor]
        )
    }
}

// MARK: - Guide-specific native specimens

/// Inert native control and grouping samples. The guide's adjacent narration owns accessibility.
@MainActor
private final class AKFirstRunSpecimen: NSView {
    enum Kind {
        case rank(RankingMetric), rivals([FirstRunDemoPool.RivalEntry], [FirstRunDemoPool.RivalEntry]), ranking
        case paths, history, historySort, identity(ProfileIdentityAction), shop(ShopStatusTone), tiles([StatTile]), suggestions(global: Bool)
        case instruments([Instrument]), chart(Instrument, [Instrument], selected: Int?, date: Date), scores(top: Bool), percentiles
    }

    private(set) var parts: [String] = []
    private var entries: [NSView] = []
    private var pulses: [ShopPulseView] = []
    private(set) var controls: [NSControl] = []
    private(set) var selectedDetail: NSView?
    private(set) var actionView: NSView?
    var hasContent: Bool { !parts.isEmpty }
    var entranceViews: [NSView] { entries }

    /// - Parameter group: The Above or Below group whose rows are swapping.
    /// - Returns: Only that group's rows, not its heading or the other group.
    func groupViews(_ group: Int) -> [NSView] {
        guard let boundary = entries.firstIndex(where: { $0.accessibilityIdentifier() == "below" }) else { return [] }
        return group == 0 ? Array(entries[1..<boundary]) : Array(entries.dropFirst(boundary + 1))
    }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    init() {
        super.init(frame: .zero)
        setAccessibilityElement(false)
        setAccessibilityChildren([])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    /// - Parameter kind: The native lesson being illustrated.
    func configure(_ kind: Kind) {
        subviews.forEach { $0.removeFromSuperview() }
        entries = []; parts = []; pulses = []; controls = []; selectedDetail = nil; actionView = nil
        switch kind {
        case let .chart(instrument, instruments, selected, date):
            let points = FirstRunDemoPool.scoreHistory
            let history = FirstRunDemoPool.chartHistory(for: instrument, now: date)
            parts = ["Score", "Accuracy", "Full Combo"] + (selected == nil ? history.map { $0.newScore.formatted() } : [])
            if selected == nil {
                let picker = NSPopUpButton(frame: .zero, pullsDown: false)
                picker.addItems(withTitles: instruments.map(\.label))
                picker.selectItem(at: instruments.firstIndex(of: instrument) ?? 0)
                install(picker, id: "instrument")
                picker.setAccessibilityLabel("Instrument")
            }
            let chart = AKFirstRunChart(history: history, points: points, selected: selected)
            add(chart)
            let legend = AKFirstRunChartLegend(frame: .zero)
            legend.setAccessibilityIdentifier("legend")
            add(legend)
            if let selected, points.indices.contains(selected) {
                let point = points[selected]
                let detail = AKFirstRunChartDetail(point)
                detail.setAccessibilityIdentifier("detail")
                add(detail)
                selectedDetail = detail
                parts += [point.label, point.score.formatted(), "\(Int(point.accuracy))%", point.isFullCombo ? "Full Combo" : ""]
            }
        case let .scores(top):
            let title = top ? ViewAllCta.viewFullLeaderboard : ViewAllCta.viewAllScores
            parts = (top ? FirstRunDemoPool.topScores.map { "\($0.rank) \($0.name) \($0.score.formatted())" }
                : FirstRunDemoPool.ownHistory.map { $0.newScore.formatted() }) + [title]
            if top {
                add(label("Lead", id: "instrument", bold: true))
                for entry in FirstRunDemoPool.topScores {
                    add(label("\(entry.rank)  \(entry.name)    \(entry.score.formatted())", id: "score.\(entry.rank)"))
                }
            } else {
                for (index, entry) in FirstRunDemoPool.ownHistory.enumerated() {
                    let date = entry.displayDate?.formatted(.dateTime.month(.abbreviated).day().year()) ?? "—"
                    let row = label("\(date)    \(entry.newScore.formatted())", id: "score.\(index)", bold: index == 0)
                    if index == 0 { row.textColor = BrandTokens.accentPurple.nsColor }
                    if index == FirstRunDemoPool.ownHistory.count - 1 { row.alphaValue = 0.45 }
                    add(row)
                }
            }
            let action = AKViewAllButton(title, identifier: "view-all", name: title, action: {})
            action.target = nil
            action.action = nil
            install(action, id: "view-all")
            actionView = entries.last
        case let .rank(selected):
            parts = ["Rank By"] + FirstRunRankByRotation.metrics.map(\.rawValue) + ["Choose how players are ranked."]
            add(label("Rank By", id: "heading", bold: true))
            for metric in FirstRunRankByRotation.metrics {
                let row = NSButton(radioButtonWithTitle: metricTitle(metric), target: nil, action: nil)
                row.state = selected == metric ? .on : .off
                install(row, id: metric.rawValue)
            }
            add(label("Choose how players are ranked.", id: "hint"))
        case let .rivals(above, below):
            parts = ["Above You"] + above.map(\.name) + ["Below You"] + below.map(\.name)
            add(label("Above You", id: "above", bold: true))
            for rival in above { add(rivalRow(rival, above: true)) }
            add(label("Below You", id: "below", bold: true))
            for rival in below { add(rivalRow(rival, above: false)) }
        case let .instruments(instruments):
            parts = instruments.map(\.label)
            for instrument in instruments {
                add(label("\(instrument.label) Rivals", id: "instrument.\(instrument.rawValue)", bold: true))
                if let pools = FirstRunDemoPool.instrumentRivals[instrument] {
                    if let rival = pools.above.first { parts.append(rival.name); add(rivalRow(rival, above: true)) }
                    if let rival = pools.below.first { parts.append(rival.name); add(rivalRow(rival, above: false)) }
                }
            }
        case .ranking:
            parts = ["Lead"] + FirstRunDemoPool.rankings.prefix(4).map(\.name) + ["You"]
            add(label("Lead", id: "instrument", bold: true))
            for entry in Array(FirstRunDemoPool.rankings.prefix(4)) + [FirstRunDemoPool.rankingNeighborhood[3]] {
                add(label("\(entry.rank)  \(entry.name)    \(entry.rating)", id: "rank.\(entry.rank)", bold: entry.isPlayer))
            }
        case .paths:
            parts = ["Instrument", "Difficulty", "View", "Path Preview"]
            for (id, title, values) in [
                ("instrument", "Instrument", ["Lead", "Bass", "Drums", "Vocals"]),
                ("difficulty", "Difficulty", PathDifficulty.allCases.map(\.label)),
                ("view", "View", ["Image", "Text"]),
            ] {
                let picker = NSPopUpButton(frame: .zero, pullsDown: false)
                picker.addItems(withTitles: values)
                picker.selectItem(at: id == "difficulty" ? PathDifficulty.allCases.firstIndex(of: .expert) ?? 0 : 0)
                install(picker, id: id)
                picker.setAccessibilityLabel(title)
            }
            add(label("Path Preview", id: "path-preview"))
        case .history:
            parts = FirstRunDemoPool.ownHistory.map { "\($0.newScore.formatted())" }
            for (index, entry) in FirstRunDemoPool.ownHistory.enumerated() {
                let date = entry.displayDate?.formatted(.dateTime.month(.abbreviated).day().year()) ?? "—"
                let text = label("\(date)    \(entry.newScore.formatted())", id: "history.\(index)", bold: index == 0)
                if index == 0 { text.textColor = BrandTokens.accentPurple.nsColor }
                add(text)
            }
        case .historySort:
            parts = ["Sort Player Scores", "Sort By", "Score", "Sort Direction", "Descending"]
            add(label("Sort Player Scores", id: "heading", bold: true))
            add(label("Sort By", id: "sort-by"))
            let picker = NSPopUpButton(frame: .zero, pullsDown: false)
            picker.addItems(withTitles: PlayerScoreSortMode.allCases.map(\.label))
            picker.selectItem(at: PlayerScoreSortMode.allCases.firstIndex(of: .score) ?? 0)
            install(picker, id: "mode")
            add(label("Sort Direction", id: "direction"))
            let direction = NSSegmentedControl(labels: ["Ascending", "Descending"], trackingMode: .selectOne, target: nil, action: nil)
            direction.selectedSegment = 1
            install(direction, id: "descending")
        case let .identity(action):
            parts = [FirstRunDemoPool.rankings[0].name, action.shortTitle]
            add(label(FirstRunDemoPool.rankings[0].name, id: "player", bold: true))
            let button = NSButton(title: action.shortTitle, target: nil, action: nil)
            button.image = NSImage(systemSymbolName: action.systemImage, accessibilityDescription: nil)
            button.imagePosition = .imageLeading
            button.bezelStyle = .rounded
            install(button, id: action == .select ? "select" : "switch")
        case let .shop(tone):
            parts = ["Item Shop", tone.spokenStatus]
            let button = NSButton(title: "Item Shop", target: nil, action: nil)
            button.image = NSImage(systemSymbolName: "bag", accessibilityDescription: nil)
            button.imagePosition = .imageLeading
            button.bezelStyle = .rounded
            install(button, id: "shop")
            let status = label(tone.spokenStatus, id: "status")
            status.textColor = tone.borderColor.nsColor
            add(status)
        case let .tiles(tiles):
            parts = tiles.map(\.id)
            for tile in tiles {
                let row = label("\(tile.label)    \(tile.value)\(tile.link == nil ? "" : "  ›")", id: tile.id, bold: tile.link != nil)
                if let tint = tile.tint { row.textColor = tint.nsColor }
                add(row)
                if tile.link != nil, tiles.contains(where: { $0.id == "played" }) {
                    let pulse = ShopPulseView(frame: .zero)
                    pulse.setAccessibilityElement(false); pulse.setAccessibilityChildren([])
                    pulse.setAccessibilityIdentifier("fst.first-run.demo.statistics-drill-down.\(tile.id).pulse")
                    addSubview(pulse)
                    pulses.append(pulse)
                    setPulses(running: false)
                }
            }
        case .percentiles:
            parts = ["Percentile", "Songs"] + FirstRunDemoPool.percentileBuckets.map {
                "Top \($0.percent)%:\($0.count)"
            }
            add(label("Percentile    Songs", id: "header", bold: true))
            for bucket in FirstRunDemoPool.percentileBuckets {
                let row = AKFirstRunPercentileRow(bucket)
                row.setAccessibilityIdentifier("percentile.\(bucket.percent)")
                add(row)
            }
        case let .suggestions(global):
            if global {
                parts = ["General"] + SuggestionCategoryType.allCases.map(\.rawValue)
                add(label("General", id: "general", bold: true))
                for type in SuggestionCategoryType.allCases {
                    let toggle = NSButton(checkboxWithTitle: type.label, target: nil, action: nil)
                    toggle.state = .on
                    install(toggle, id: type.rawValue)
                }
            } else {
                let instruments = [Instrument.lead, .bass, .drums, .vocals]
                parts = ["Instruments"] + instruments.map(\.rawValue) + ["Instrument-Specific", "Choose Instrument"]
                add(label("Instruments", id: "instruments", bold: true))
                for instrument in instruments {
                    let toggle = NSButton(checkboxWithTitle: instrument.label, target: nil, action: nil)
                    toggle.state = .on
                    install(toggle, id: instrument.rawValue)
                }
                add(label("Instrument-Specific", id: "instrument-specific", bold: true))
                let picker = NSPopUpButton(frame: .zero, pullsDown: false)
                picker.addItem(withTitle: "Choose Instrument")
                picker.addItems(withTitles: instruments.map(\.label))
                install(picker, id: "instrument-picker")
                picker.setAccessibilityLabel("Choose Instrument")
            }
        }
        needsLayout = true
    }

    /// - Parameter running: Whether linked tile motion is allowed.
    func setPulses(running: Bool) {
        for pulse in pulses {
            pulse.apply(.init(shape: .roundedStroke(cornerRadius: 6, lineWidth: FirstRunPulse.lineWidth),
                              color: BrandTokens.accentBlue, period: FirstRunDemoTiming.guidePulseSeconds,
                              restingOpacity: 0.6, running: running,
                              opacity: { 0.3 + 0.7 * (1 - cos(2 * .pi * $0 / FirstRunDemoTiming.guidePulseSeconds)) / 2 }),
                        color: BrandTokens.accentBlue.nsColor.cgColor)
        }
    }

    private func metricTitle(_ metric: RankingMetric) -> String {
        switch metric {
        case .adjusted: "Adjusted Percentile"
        case .weighted: "Popularity-Weighted Percentile"
        case .fcrate: "FC Rate"
        case .maxscore: "Max Score %"
        case .totalscore: "Total Score"
        }
    }

    private func label(_ title: String, id: String, bold: Bool = false) -> AKFirstRunText {
        let label = AKFirstRunText(title: title, bold: bold)
        label.setAccessibilityIdentifier(id)
        return label
    }

    private func rivalRow(_ rival: FirstRunDemoPool.RivalEntry, above: Bool) -> NSView {
        let view = NSView()
        let title = label(rival.name, id: "rival.\(rival.name)")
        let detail = label("\(rival.shared) songs   \(above ? rival.behind : rival.ahead) ahead", id: "rival.\(rival.name).detail")
        detail.textColor = .secondaryLabelColor
        view.addSubview(title); view.addSubview(detail)
        title.frame = NSRect(x: 8, y: 0, width: 160, height: 22)
        detail.frame = NSRect(x: 172, y: 0, width: 130, height: 22)
        view.setAccessibilityIdentifier("rival.\(rival.name)")
        return view
    }

    private func install(_ view: NSView, id: String) {
        if let control = view as? NSControl {
            control.setAccessibilityIdentifier(id)
            control.setAccessibilityElement(false)
            control.cell?.setAccessibilityElement(false)
            controls.append(control)
            let wrapper = AKFirstRunControl(control)
            wrapper.setAccessibilityIdentifier(id)
            add(wrapper)
        } else {
            view.setAccessibilityIdentifier(id)
            add(view)
        }
    }

    private func add(_ view: NSView) {
        func makeInert(_ child: NSView) {
            if let control = child as? NSControl {
                control.isEnabled = false
                control.cell?.setAccessibilityElement(false)
            }
            child.setAccessibilityElement(false)
            child.setAccessibilityChildren([])
            child.setAccessibilityChildrenInNavigationOrder([])
            for nested in child.subviews { makeInert(nested) }
        }
        makeInert(view)
        addSubview(view)
        entries.append(view)
    }

    override func layout() {
        super.layout()
        let paths = parts.contains("Path Preview")
        let tiles = parts.contains("played") && parts.contains("fc")
        if let chart = entries.first(where: { $0 is AKFirstRunChart }) {
            let selector = entries.first(where: { $0.accessibilityIdentifier() == "instrument" })
            let legend = entries.first(where: { $0.accessibilityIdentifier() == "legend" })
            let selectorHeight: CGFloat = selector == nil ? 0 : 28
            if let selector {
                selector.frame = NSRect(x: 0, y: 0, width: min(140, bounds.width), height: 26)
            }
            let detailHeight: CGFloat = selectedDetail == nil ? 0 : 42
            let chartY = selectorHeight + (selector == nil ? 0 : 6)
            let chartHeight = max(50, bounds.height - chartY - 28 - detailHeight)
            chart.frame = NSRect(x: 0, y: chartY, width: bounds.width, height: chartHeight)
            legend?.frame = NSRect(x: 0, y: chart.frame.maxY + 3, width: bounds.width, height: 18)
            if let selectedDetail {
                selectedDetail.frame = NSRect(x: 0, y: (legend?.frame.maxY ?? chart.frame.maxY) + 4,
                                               width: bounds.width, height: 34)
            }
            return
        }
        if let action = actionView {
            let rows = entries.filter { $0 !== action }
            let rowHeight = min(34, max(22, (bounds.height - 58) / CGFloat(max(1, rows.count))))
            for (index, row) in rows.enumerated() {
                row.frame = NSRect(x: 0, y: CGFloat(index) * rowHeight, width: bounds.width, height: rowHeight - 2)
            }
            action.frame = NSRect(x: 10, y: max(0, bounds.height - 48), width: max(0, bounds.width - 20), height: 48)
            return
        }
        if paths {
            for (index, view) in entries.prefix(3).enumerated() {
                view.frame = NSRect(x: CGFloat(index) * (bounds.width / 3), y: 135, width: bounds.width / 3 - 4, height: 28)
            }
            if let path = entries.last { path.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 125) }
            return
        }
        if tiles {
            for (index, view) in entries.enumerated() {
                let width = (bounds.width - 8) / 2
                view.frame = NSRect(x: CGFloat(index % 2) * (width + 8), y: CGFloat(index / 2) * 76, width: width, height: 68)
            }
            for (index, pulse) in pulses.enumerated() {
                let slot = index == 0 ? 0 : 3
                let width = (bounds.width - 8) / 2
                pulse.frame = NSRect(x: CGFloat(slot % 2) * (width + 8), y: CGFloat(slot / 2) * 76, width: width, height: 68)
            }
            return
        }
        if parts.contains("Percentile") && parts.contains("Songs") {
            let height = min(29, max(18, bounds.height / CGFloat(max(1, entries.count))))
            for (index, view) in entries.enumerated() {
                view.frame = NSRect(x: 0, y: CGFloat(index) * height, width: bounds.width, height: height - 2)
            }
            return
        }
        let height = min(30, max(20, (bounds.height - 8) / CGFloat(max(1, entries.count))))
        for (index, view) in entries.enumerated() {
            view.frame = NSRect(x: 0, y: CGFloat(index) * (height + 2), width: bounds.width, height: height)
            if let row = view.subviews.last { row.frame.size.width = max(1, bounds.width - 172) }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard hasContent else { return }
        NSColor.labelColor.withAlphaComponent(0.05).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill()
        if parts.contains("Path Preview") {
            NSColor.separatorColor.setStroke()
            let path = NSBezierPath()
            path.move(to: NSPoint(x: 10, y: 20)); path.line(to: NSPoint(x: bounds.width / 3, y: 70))
            path.line(to: NSPoint(x: bounds.width * 0.6, y: 45)); path.line(to: NSPoint(x: bounds.width - 10, y: 105))
            path.lineWidth = 4; path.stroke()
        }
    }
}

/// The decorative chart: accuracy bars, score annotations and centred native date labels.
@MainActor
private final class AKFirstRunChart: NSView {
    private let history: [ScoreHistoryEntry]
    private let points: [FirstRunDemoPool.ScorePoint]
    private let selected: Int?

    /// - Parameters:
    ///   - history: Instrument-specific sample scores and dates.
    ///   - points: The fixed bar-selection labels and values.
    ///   - selected: The selected bar, or nil for the instrument chart.
    init(history: [ScoreHistoryEntry], points: [FirstRunDemoPool.ScorePoint], selected: Int?) {
        self.history = history
        self.points = points
        self.selected = selected
        super.init(frame: .zero)
        setAccessibilityElement(false)
        setAccessibilityChildren([])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let plot = NSRect(x: 4, y: 18, width: max(0, bounds.width - 8), height: max(0, bounds.height - 38))
        guard plot.width > 0, plot.height > 0 else { return }
        let labels = selected == nil ? history.map(SongScoreHistoryChartMath.dateLabel) : points.map(\.label)
        let values = selected == nil ? history.map(SongScoreHistoryModel.accuracyPercent) : points.map(\.accuracy)
        let scores = selected == nil ? history.map { $0.newScore.formatted() } : []
        let step = plot.width / CGFloat(max(1, labels.count))
        let centers = labels.indices.map { plot.minX + (CGFloat($0) + 0.5) * step }
        let dateFont = NSFont.preferredFont(forTextStyle: .caption2)
        let widths = labels.map { ($0 as NSString).size(withAttributes: [.font: dateFont]).width }
        let lefts = HistoryChartWindow.dateLabelLefts(centres: centers, widths: widths, in: plot, gap: 6)
        for (index, value) in values.enumerated() {
            let height = plot.height * CGFloat(value / 100)
            let width = min(28, step * 0.65)
            let rect = NSRect(x: centers[index] - width / 2, y: plot.maxY - height, width: width, height: height)
            let fullCombo = selected == nil ? SongScoreHistoryModel.isGold(history[index]) : points[index].isFullCombo
            firstRunAccuracyTint(value, isFullCombo: fullCombo).nsColor.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
            if selected == index {
                BrandTokens.accentPurple.nsColor.setStroke()
                let stroke = NSBezierPath(roundedRect: rect.insetBy(dx: -2, dy: -2), xRadius: 5, yRadius: 5)
                stroke.lineWidth = 2
                stroke.stroke()
            }
            if selected == nil, scores.indices.contains(index) {
                let text = scores[index] as NSString
                let font = NSFont.systemFont(ofSize: dateFont.pointSize, weight: .semibold)
                let width = text.size(withAttributes: [.font: font]).width
                text.draw(at: NSPoint(x: centers[index] - width / 2, y: max(0, rect.minY - 16)),
                          withAttributes: [.font: font, .foregroundColor: NSColor.labelColor])
            }
            if let left = lefts[index] {
                (labels[index] as NSString).draw(at: NSPoint(x: left, y: plot.maxY + 3),
                                                  withAttributes: [.font: dateFont, .foregroundColor: NSColor.secondaryLabelColor])
            }
        }
    }
}

/// The chart's score, accuracy and full-combo legend, decorative like its marks.
@MainActor
private final class AKFirstRunChartLegend: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(false)
        setAccessibilityChildren([])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let font = NSFont.preferredFont(forTextStyle: .caption2)
        let items: [(String, NSColor)] = [("Score", .labelColor), ("Accuracy", BrandTokens.accentBlue.nsColor),
                                            ("Full Combo", BrandTokens.gold.nsColor)]
        var x: CGFloat = 4
        for (label, color) in items {
            color.setFill()
            NSBezierPath(roundedRect: NSRect(x: x, y: 3, width: 8, height: 8), xRadius: 2, yRadius: 2).fill()
            let text = label as NSString
            text.draw(at: NSPoint(x: x + 12, y: 1), withAttributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor])
            x += 24 + text.size(withAttributes: [.font: font]).width
        }
    }
}

/// A decorative selected-score detail with date, score, accuracy and full-combo star.
@MainActor
private final class AKFirstRunChartDetail: NSView {
    private let point: FirstRunDemoPool.ScorePoint

    init(_ point: FirstRunDemoPool.ScorePoint) {
        self.point = point
        super.init(frame: .zero)
        setAccessibilityElement(false)
        setAccessibilityChildren([])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        BrandTokens.accentPurple.nsColor.withAlphaComponent(0.18).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill()
        let font = NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .semibold)
        let color = NSColor.labelColor
        (point.label as NSString).draw(at: NSPoint(x: 10, y: 8), withAttributes: [.font: font, .foregroundColor: color])
        let value = point.score.formatted() as NSString
        let width = value.size(withAttributes: [.font: font]).width
        value.draw(at: NSPoint(x: bounds.midX - width / 2, y: 8), withAttributes: [.font: font, .foregroundColor: color])
        let suffix = "\(Int(point.accuracy))%"
        let suffixWidth = (suffix as NSString).size(withAttributes: [.font: font]).width
        (suffix as NSString).draw(at: NSPoint(x: bounds.width - suffixWidth - 30, y: 8),
                                  withAttributes: [.font: font, .foregroundColor: color])
        if point.isFullCombo {
            StarRating.image(gold: true)?.draw(in: NSRect(x: bounds.width - 23, y: 8, width: 16, height: 16))
        }
    }
}

/// A decorative percentile row; the chevron indicates the real table's Songs destination.
@MainActor
private final class AKFirstRunPercentileRow: NSView {
    private let bucket: FirstRunDemoPool.PercentileBucket

    init(_ bucket: FirstRunDemoPool.PercentileBucket) {
        self.bucket = bucket
        super.init(frame: .zero)
        setAccessibilityElement(false)
        setAccessibilityChildren([])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let font = NSFont.preferredFont(forTextStyle: .body)
        let title = "Top \(bucket.percent)%"
        let color = bucket.percent <= 5 ? NSColor.systemYellow : NSColor.labelColor
        (title as NSString).draw(at: NSPoint(x: 8, y: 3), withAttributes: [.font: font, .foregroundColor: color])
        let count = "\(bucket.count)" as NSString
        let countWidth = count.size(withAttributes: [.font: font]).width
        count.draw(at: NSPoint(x: bounds.width - 40 - countWidth, y: 3),
                   withAttributes: [.font: font, .foregroundColor: NSColor.labelColor])
        let chevron = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)
        chevron?.draw(in: NSRect(x: bounds.width - 22, y: 5, width: 14, height: 14))
        NSColor.separatorColor.setStroke()
        let separator = NSBezierPath()
        separator.move(to: NSPoint(x: 8, y: bounds.height - 1))
        separator.line(to: NSPoint(x: bounds.width - 8, y: bounds.height - 1))
        separator.stroke()
    }
}

/// Draws decorative specimen text without exposing an AppKit text-control AX role.
@MainActor
private final class AKFirstRunText: NSView {
    private let title: String
    private let font: NSFont
    var textColor = NSColor.labelColor

    init(title: String, bold: Bool) {
        self.title = title
        font = .systemFont(ofSize: NSFont.preferredFont(forTextStyle: bold ? .headline : .body).pointSize, weight: bold ? .semibold : .regular)
        super.init(frame: .zero)
        setAccessibilityElement(false)
        setAccessibilityChildren([])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        (title as NSString).draw(in: bounds, withAttributes: [.font: font, .foregroundColor: textColor, .paragraphStyle: paragraph])
    }
}

/// Draws a native control's cell without mounting that control as an accessibility stop.
@MainActor
private final class AKFirstRunControl: NSView {
    private let control: NSControl

    init(_ control: NSControl) {
        self.control = control
        super.init(frame: .zero)
        setAccessibilityElement(false)
        setAccessibilityChildren([])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        control.frame = bounds
        if control is AKViewAllButton { control.draw(bounds) }
        else { control.cell?.draw(withFrame: bounds, in: self) }
    }
}

// MARK: - Catalogue illustration

/// An inert AppKit catalogue row, using the same artwork tile and card surfaces as Songs.
@MainActor
private final class AKFirstRunSongRow: AKCardView {
    private let art = AKArtworkTileView(frame: .zero)
    private let song: Song
    private let slide: String
    private let index: Int
    private let phase: FirstRunShopRowPhase?
    private let pulse = ShopPulseView(frame: .zero)
    private var stars: AKFirstRunStarRow?
    private var status = ""
    private var titleFont = NSFont.preferredFont(forTextStyle: .headline)
    private var secondaryFont = NSFont.preferredFont(forTextStyle: .caption1)

    var sample: String { song.isFirstRunPlaceholder ? "placeholder:\(index)" : "\(song.songId):\(song.title)" }
    var phaseName: String { phase?.highlight?.rawValue ?? (phase == .inShop ? "inShop" : "plain") }

    /// - Parameter rank: The category-specific native Head-to-Head sample.
    func setComparison(_ rank: FirstRunDemoPool.RivalComparison) {
        guard !song.isFirstRunPlaceholder else { return }
        status = "You #\(rank.userRank) · \(FirstRunRivalDemoCopy.headToHeadRival) #\(rank.rivalRank)"
    }

    /// - Parameters:
    ///   - song: A real published song or a redacted placeholder.
    ///   - index: Its position in the illustration.
    ///   - slide: The lesson owning this row.
    ///   - session: The already-published artwork cache, if available.
    init(song: Song, index: Int, slide: String, session: FestivalSession?, phase: FirstRunShopRowPhase?) {
        self.song = song
        self.index = index
        self.slide = slide
        self.phase = phase
        super.init(frame: .zero)
        setAccessibilityElement(false)
        setAccessibilityChildren([])
        if let phase, phase != .plain {
            pulse.setAccessibilityElement(false)
            pulse.setAccessibilityRole(.unknown)
            pulse.setAccessibilityChildren([])
            addSubview(pulse)
        }
        if let phase, phase != .plain {
            let tone = ShopStatusTone(highlight: phase.highlight)
            status = phase.highlight?.label ?? "In the Item Shop"
            pulse.setAccessibilityIdentifier("fst.first-run.demo.\(slide).row.\(index).pulse")
            pulse.apply(.init(shape: .roundedStroke(cornerRadius: 6, lineWidth: FirstRunPulse.lineWidth),
                              color: tone.borderColor, period: FirstRunDemoTiming.guidePulseSeconds, restingOpacity: 0.6,
                              running: false, opacity: { _ in 0.6 }), color: tone.borderColor.nsColor.cgColor)
        }
        if slide == "statistics-top-songs", !song.isFirstRunPlaceholder {
            let percent = FirstRunStatisticsSamples.topSongPercentiles[index % FirstRunStatisticsSamples.topSongPercentiles.count]
            status = "Top \(percent)%"
        } else if slide == "songs-metadata", !song.isFirstRunPlaceholder {
            let meta = FirstRunSongMetadataExample.meta(for: song)
            status = meta.score.formatted()
            let stars = AKFirstRunStarRow(count: meta.stars)
            self.stars = stars
            addSubview(stars)
        }
        if let session, !song.isFirstRunPlaceholder {
            art.setAccessibilityRole(.unknown)
            for view in art.subviews { view.setAccessibilityRole(.unknown) }
            addSubview(art)
            art.bind(song.albumArt, session: session, allowNetwork: false)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    /// - Parameter running: Whether the visible slide allows decorative motion.
    func setPulse(running: Bool) {
        guard let phase, phase != .plain else { return }
        let tone = ShopStatusTone(highlight: phase.highlight)
        pulse.apply(.init(shape: .roundedStroke(cornerRadius: 6, lineWidth: FirstRunPulse.lineWidth),
                          color: tone.borderColor, period: FirstRunDemoTiming.guidePulseSeconds, restingOpacity: 0.6,
                          running: running, opacity: { 0.3 + 0.7 * (1 - cos(2 * .pi * $0 / FirstRunDemoTiming.guidePulseSeconds)) / 2 }),
                    color: tone.borderColor.nsColor.cgColor)
    }

    override func layout() {
        super.layout()
        pulse.frame = bounds
        let grid = slide == "shop-overview"
        let artSize = grid ? bounds.height * 0.7 : min(44, bounds.height - 12)
        art.frame = NSRect(x: 8, y: (bounds.height - artSize) / 2, width: artSize, height: artSize)
        if grid {
            art.frame = NSRect(x: (bounds.width - artSize) / 2, y: 20, width: artSize, height: artSize)
        }
        if let stars {
            stars.frame = NSRect(x: bounds.width - stars.width - 9, y: 7, width: stars.width, height: 13)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if song.isFirstRunPlaceholder {
            NSColor.separatorColor.withAlphaComponent(0.65).setFill()
            if slide != "shop-overview" {
            NSBezierPath(roundedRect: NSRect(x: 8, y: 8, width: 44, height: 44), xRadius: 6, yRadius: 6).fill()
            NSBezierPath(roundedRect: NSRect(x: 64, y: 12, width: max(1, bounds.width * 0.42), height: 10), xRadius: 4, yRadius: 4).fill()
            NSBezierPath(roundedRect: NSRect(x: 64, y: 29, width: max(1, bounds.width * 0.3), height: 8), xRadius: 4, yRadius: 4).fill()
            } else {
                NSBezierPath(roundedRect: bounds.insetBy(dx: 8, dy: 8), xRadius: 6, yRadius: 6).fill()
            }
            return
        }
        let x: CGFloat = slide == "shop-overview" ? 6 : 62
        let width = max(1, bounds.width - x - 8)
        let titleY: CGFloat = slide == "shop-overview" ? 2 : 8
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        (song.title as NSString).draw(in: NSRect(x: x, y: titleY, width: width, height: 19), withAttributes: [
            .font: titleFont, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph,
        ])
        if slide != "shop-overview" {
            (song.artist as NSString).draw(in: NSRect(x: x, y: 29, width: width, height: 17), withAttributes: [
                .font: secondaryFont, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: paragraph,
            ])
            (status as NSString).draw(in: NSRect(x: x, y: 43, width: width, height: 15), withAttributes: [
                .font: secondaryFont, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: paragraph,
            ])
            if slide == "songs-icons", !song.isFirstRunPlaceholder {
                let pattern = SongInstrumentBadge.demoPattern(title: song.title, instruments: FirstRunNativeIconsDemo.instruments)
                for (index, badge) in pattern.enumerated() {
                    let rect = NSRect(x: x + CGFloat(index) * 33, y: 40, width: 29, height: 17)
                    let color: NSColor = badge.status == .fullCombo ? .systemYellow
                        : badge.status == .scored ? .systemGreen : .systemRed
                    color.withAlphaComponent(0.25).setFill()
                    NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
                    InstrumentIcon.menuPlatformImage(for: badge.instrument, keyboard: song.usesKeyboardIcon, side: 13)?
                        .draw(in: rect.insetBy(dx: 8, dy: 2))
                }
            }
        }
    }
}

/// The guide's decorative, trailing row of bundled web stars, shared by its catalogue samples.
@MainActor
final class AKFirstRunStarRow: NSView {
    private let count: Int

    /// - Parameter count: Raw stars; six draws five gold, and zero keeps one white star.
    init(count: Int) {
        let display = StarRating.display(stars: count, gold: false)
        self.count = display.count
        super.init(frame: .zero)
        setAccessibilityElement(false)
        setAccessibilityRole(.unknown)
        setAccessibilityChildren([])
        if let artwork = StarRating.image(gold: display.gold) {
            for _ in 0..<display.count {
                let image = NSImageView()
                image.image = artwork
                image.imageScaling = .scaleProportionallyUpOrDown
                image.setAccessibilityElement(false)
                image.setAccessibilityRole(.unknown)
                image.setAccessibilityChildren([])
                addSubview(image)
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    /// Width occupied by the native artwork, including its 3 pt gaps.
    var width: CGFloat { CGFloat(count) * 16 - 3 }

    override func layout() {
        super.layout()
        for (index, image) in subviews.enumerated() {
            image.frame = NSRect(x: CGFloat(index) * 16, y: 0, width: 13, height: 13)
        }
    }
}
#endif
