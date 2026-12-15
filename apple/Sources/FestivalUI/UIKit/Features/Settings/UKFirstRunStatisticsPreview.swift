#if os(iOS)
import FestivalCore
import FestivalDesign
import Foundation
import UIKit

/// Measured Statistics demos made from production stat tiles and percentile rows.
final class UKFirstRunStatisticsPreview: UIView, UKFirstRunDemoHosting {
    private enum Mode: Equatable {
        case drillDown
        case overview
        case instrument
        case percentiles
    }

    private let slideID: String
    private let mode: Mode
    private let grid: UKStatGridView?
    private let header: UKProfileInstrumentHeader?
    private let table: UKPlayerPercentileTableCardView?
    private let pulseGroup: UKFirstRunPulseGroup?
    private var stage = FirstRunStage(size: .zero, isSplit: false, reduceMotion: false)
    private var entranceRise: CGFloat = CGFloat(FirstRunMotion.entranceRise)
    private var lastFitSignature: String?
    private var measuredBodyHeight: CGFloat?
    private var active = false
    private var playbackPaused = false
    private var rotation = FirstRunInstrumentRotation(
        visibleInstruments: Instrument.allCases.filter(UKSettings.visibleInstruments().contains)
    )
    private var rotationTask: Task<Void, Never>?
    private var rotationRunStarted: ContinuousClock.Instant?
    private var swapAnimator: UIViewPropertyAnimator?
    private var accessibilityObserver: UKAccessibilityObserver?
    nonisolated(unsafe) private var settingsObserver: NSObjectProtocol?
    nonisolated(unsafe) private var sceneObservers: [NSObjectProtocol] = []

    /// Creates one measured Statistics guide preview.
    ///
    /// - Parameters:
    ///   - slideID: Registered Statistics slide identifier.
    ///   - layout: Window layout used by the production stat grid.
    init?(slideID: String, layout: @escaping () -> DeviceLayout) {
        self.slideID = slideID
        switch slideID {
        case "statistics-drill-down":
            mode = .drillDown
            let grid = UKStatGridView(
                tiles: FirstRunStatisticsSamples.drillDown,
                scope: "tile", identifierPrefix: "fst.first-run.demo.\(slideID)",
                layoutProvider: layout
            )
            self.grid = grid
            header = nil
            table = nil
            let linked = grid.tileViews.filter { $0.tile.link != nil }
            pulseGroup = UKFirstRunPulseGroup(
                targets: linked,
                shape: .roundedRect(cornerRadius: UKStatTileView.cornerRadius),
                identifiers: linked.map { "fst.first-run.demo.\(slideID).ring.\($0.tile.id)" }
            )
        case "statistics-overview":
            mode = .overview
            grid = UKStatGridView(
                tiles: FirstRunStatisticsSamples.overview,
                scope: "tile", identifierPrefix: "fst.first-run.demo.\(slideID)",
                layoutProvider: layout
            )
            header = nil
            table = nil
            pulseGroup = nil
        case "statistics-instrument-breakdown":
            mode = .instrument
            let visible = UKSettings.visibleInstruments()
            let initialInstrument = Instrument.allCases.first(where: visible.contains) ?? .lead
            grid = UKStatGridView(
                tiles: FirstRunStatisticsSamples.instrument(for: initialInstrument),
                scope: "tile", identifierPrefix: "fst.first-run.demo.\(slideID)",
                layoutProvider: layout
            )
            let instrumentHeader = UKProfileInstrumentHeader(initialInstrument)
            instrumentHeader.translatesAutoresizingMaskIntoConstraints = true
            instrumentHeader.accessibilityIdentifier =
                "fst.first-run.demo.\(slideID).header"
            instrumentHeader.accessibilityValue = initialInstrument.label
            header = instrumentHeader
            table = nil
            pulseGroup = nil
        case "statistics-percentiles":
            mode = .percentiles
            grid = nil
            header = nil
            let table = UKPlayerPercentileTableCardView(
                buckets: FirstRunDemoPool.percentileBuckets.map {
                    PlayerPercentileBucket(topPercent: $0.percent, count: $0.count)
                },
                instrument: .lead,
                linkFilter: { _ in nil },
                onSelect: { _ in }
            )
            table.identifierPrefix = "fst.first-run.demo.\(slideID)"
            self.table = table
            pulseGroup = nil
        default:
            return nil
        }
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = true
        clipsToBounds = false
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        accessibilityIdentifier = "fst.first-run.demo.\(slideID)"
        accessibilityValue = mode == .instrument ? (rotation.currentInstrument ?? .lead).label : nil
        if let header { addSubview(header) }
        if let grid {
            grid.translatesAutoresizingMaskIntoConstraints = true
            grid.accessibilityIdentifier = "fst.first-run.demo.\(slideID).canvas"
            addSubview(grid)
        }
        if let table {
            table.translatesAutoresizingMaskIntoConstraints = true
            table.accessibilityIdentifier = "fst.first-run.demo.\(slideID).card"
            addSubview(table)
        }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
            (self: UKFirstRunStatisticsPreview, _) in
            self.lastFitSignature = nil
            self.fitContent()
        }
        accessibilityObserver = UKAccessibilityObserver { [weak self] in
            self?.refreshRotation()
        }
        let center = NotificationCenter.default
        sceneObservers = [UIScene.didActivateNotification, UIScene.willDeactivateNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let scene = note.object as? UIScene else { return }
                let sceneID = ObjectIdentifier(scene)
                MainActor.assumeIsolated {
                    guard let self, let ownScene = self.window?.windowScene,
                          sceneID == ObjectIdentifier(ownScene) else { return }
                    self.refreshRotation(
                        sceneActive: name == UIScene.didActivateNotification
                    )
                }
            }
        }
        settingsObserver = center.addObserver(
            forName: UKSettings.didChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshVisibleInstruments() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        rotationTask?.cancel()
        swapAnimator?.stopAnimation(true)
        sceneObservers.forEach(NotificationCenter.default.removeObserver)
        if let settingsObserver {
            NotificationCenter.default.removeObserver(settingsObserver)
        }
    }

    static func firstRunDemoMetrics(for traits: UITraitCollection) -> FirstRunDemoMetrics {
        FirstRunDemoMetrics(minimumHeight: 180, minimumWidth: 238, preferredHeight: 300, fit: .reflow)
    }

    var firstRunDemoMetrics: FirstRunDemoMetrics {
        FirstRunDemoMetrics(
            minimumHeight: minimumHeight(at: 240),
            minimumWidth: 238,
            preferredHeight: 300,
            fit: .reflow
        )
    }

    func firstRunDemoBodyHeight(width: CGFloat) -> CGFloat? {
        guard width > 0 else { return nil }
        return max(ceil(minimumHeight(at: width)), measuredBodyHeight ?? 0)
    }

    var firstRunDemoEntranceItems: [(view: UIView, delay: TimeInterval)] {
        if let table {
            return [(table, 0)]
        }
        let tiles = grid?.visibleTileViews ?? []
        let targets = (header.map { [$0] } ?? []) + tiles
        return targets.enumerated().map { index, target in
            (target, Double(index) * FirstRunMotion.rowStaggerSeconds)
        }
    }

    func firstRunDemoEntranceRise(for view: UIView) -> CGFloat { entranceRise }

    var firstRunDemoNarrationDelays: (title: TimeInterval, description: TimeInterval)? {
        guard mode == .instrument else { return nil }
        let last = Double(grid?.visibleTileViews.count ?? 0) * FirstRunMotion.rowStaggerSeconds
        return (last + 0.375, last + 0.5)
    }

    /// Reflows the measured preview and updates the rotation's motion policy.
    ///
    /// - Parameter stage: Current guide stage geometry and Reduce Motion policy.
    func firstRunDemoAvailableSizeDidChange(_ stage: FirstRunStage) {
        self.stage = stage
        lastFitSignature = nil
        fitContent()
    }

    /// Starts or stops guide animation for the visible slide.
    ///
    /// - Parameters:
    ///   - active: Whether this slide owns the visible carousel page.
    ///   - animated: Whether the shell is transitioning this slide.
    func firstRunDemoSetActive(_ active: Bool, animated: Bool) {
        self.active = active
        pulseGroup?.setActive(active && !playbackPaused)
        refreshRotation()
        if !active { settleSwap() }
    }

    /// Temporarily suspends the pulse and instrument deadline.
    ///
    /// - Parameter paused: Whether shell playback is paused.
    func firstRunDemoPausePlayback(_ paused: Bool) {
        playbackPaused = paused
        pulseGroup?.setActive(active && !paused)
        refreshRotation()
        if paused { settleSwap() }
    }

    /// Re-evaluates scene gating after the preview enters or leaves a window.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        refreshRotation()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        fitContent()
    }

    private func fitContent() {
        guard stage.size.width > 0, stage.size.height > 0 else { return }
        measuredBodyHeight = ceil(minimumHeight(at: stage.size.width))
        let signature = "\(stage.size.width)|\(stage.size.height)|" +
            "\(traitCollection.preferredContentSizeCategory.rawValue)"
        guard signature != lastFitSignature else { return }
        lastFitSignature = signature
        if let table {
            fitTable(table)
        } else if let grid {
            fitGrid(grid)
        }
    }

    private func fitGrid(_ grid: UKStatGridView) {
        let inset: CGFloat = mode == .drillDown ? 1 : 0
        let width = max(0, stage.size.width - 2 * inset)
        let available = max(0, stage.size.height - 2 * inset)
        let headerHeight = header.map { UKSelfSizing.fittingHeight(of: $0, width: width) } ?? 0
        let headerGap: CGFloat = header == nil ? 0 : 12
        let columns = grid.columnCount(forWidth: width)
        let tileWidth = max(1, (width - CGFloat(columns - 1) * CGFloat(StatGridColumns.spacing)) / CGFloat(columns))
        let heights = rowHeights(for: grid.tileViews, columns: columns, width: tileWidth)
        let budget = available - headerHeight - headerGap
        let fitted = StatGridColumns.fittedRows(
            rowHeights: heights.map(Double.init),
            spacing: StatGridColumns.spacing,
            available: Double(budget)
        )
        let rows = min(heights.count, max(0, fitted))
        grid.maxRows = rows
        grid.prepare(width: width)
        grid.layoutIfNeeded()
        let gridHeight = Self.rowsHeight(
            rowHeights: Array(heights.prefix(rows)),
            spacing: CGFloat(StatGridColumns.spacing)
        )
        let total = headerHeight + headerGap + gridHeight
        let top = snap(max(0, (stage.size.height - total) / 2))
        if let header {
            header.frame = CGRect(x: 0, y: top, width: stage.size.width, height: headerHeight)
        }
        grid.frame = CGRect(
            x: inset, y: top + headerHeight + headerGap,
            width: width, height: gridHeight
        )
        let bottomSlack = stage.size.height - grid.frame.maxY
        entranceRise = min(CGFloat(FirstRunMotion.entranceRise), max(0, floor(snap(bottomSlack)) - (mode == .drillDown ? 1 : 0)))
        pulseGroup?.updatePulse()
    }

    private func fitTable(_ table: UKPlayerPercentileTableCardView) {
        let heights = table.fittingHeights(width: stage.size.width)
        let items = heights.rows.map {
            Double(heights.separator + $0)
        }
        let fixed = Double(heights.chrome + heights.header)
        let count = min(
            heights.rows.count,
            FirstRunDemoFit.prefixCount(
                available: Double(stage.size.height), fixed: fixed, items: items
            ) ?? 0
        )
        table.setVisibleRowCount(count)
        let height = heights.chrome + heights.header
            + heights.rows.prefix(count).reduce(0) { $0 + heights.separator + $1 }
        let top = snap(max(0, (stage.size.height - height) / 2))
        table.frame = CGRect(x: 0, y: top, width: stage.size.width, height: height)
        table.layoutIfNeeded()
        entranceRise = min(
            CGFloat(FirstRunMotion.entranceRise),
            max(0, floor(snap(stage.size.height - table.frame.maxY)))
        )
    }

    private func rowHeights(
        for views: [UKStatTileView], columns: Int, width: CGFloat
    ) -> [CGFloat] {
        stride(from: 0, to: views.count, by: max(1, columns)).map { start in
            views[start..<min(start + columns, views.count)]
                .map { $0.height(forWidth: width) }
                .max() ?? 0
        }
    }

    private func minimumHeight(at width: CGFloat) -> CGFloat {
        if let table {
            let heights = table.fittingHeights(width: width)
            return ceil(heights.chrome + heights.header + heights.separator + (heights.rows.first ?? 0))
        }
        guard let grid else { return 180 }
        let columns = grid.columnCount(forWidth: width)
        let tileWidth = max(
            1,
            (width - CGFloat(columns - 1) * CGFloat(StatGridColumns.spacing)) / CGFloat(columns)
        )
        let firstRow = rowHeights(for: Array(grid.tileViews), columns: columns, width: tileWidth).first ?? 0
        let headerHeight = header.map { UKSelfSizing.fittingHeight(of: $0, width: width) } ?? 0
        let gap: CGFloat = header == nil ? 0 : 12
        return ceil(headerHeight + gap + firstRow + (mode == .drillDown ? 2 : 0))
    }

    private static func rowsHeight(rowHeights: [CGFloat], spacing: CGFloat) -> CGFloat {
        rowHeights.reduce(0, +) + spacing * CGFloat(max(0, rowHeights.count - 1))
    }

    private func snap(_ value: CGFloat) -> CGFloat {
        let scale = max(1, traitCollection.displayScale)
        return round(value * scale) / scale
    }

    /// Reseeds the Statistics rotation from the current shared Settings-visible instruments.
    private func refreshVisibleInstruments() {
        guard mode == .instrument else { return }
        let visible = Instrument.allCases.filter(UKSettings.visibleInstruments().contains)
        guard rotation.setVisibleInstruments(visible) else { return }
        pauseRotation()
        applyCurrentInstrument()
        refreshRotation()
    }

    /// Starts or pauses rotation under the full guide accessibility and scene policy.
    ///
    /// - Parameter sceneActive: A scene notification's explicit activation state, if known.
    private func refreshRotation(sceneActive: Bool? = nil) {
        guard mode == .instrument else { return }
        let foreground = sceneActive ?? (
            window?.windowScene?.activationState == .foregroundActive
        )
        if rotation.canRotate(
            isActive: active,
            isPaused: playbackPaused,
            reduceMotion: stage.reduceMotion || UKAccessibility.reduceMotion,
            voiceOver: UIAccessibility.isVoiceOverRunning,
            switchControl: UIAccessibility.isSwitchControlRunning,
            stillBackground: DebugAnimationOverride.stillBackground,
            opaqueCard: UKAccessibility.cardIsOpaque,
            sceneActive: foreground
        ) {
            startRotationIfNeeded()
        } else {
            pauseRotation()
            settleSwap()
        }
    }

    /// Starts the pausable 5 s deadline loop when no task already owns it.
    private func startRotationIfNeeded() {
        guard rotationTask == nil else { return }
        let started = ContinuousClock.now
        rotationRunStarted = started
        let remaining = rotation.deadline.remaining
        rotationTask = Task { @MainActor [weak self] in
            var deadline = started.advanced(by: remaining)
            while !Task.isCancelled {
                do {
                    try await Task.sleep(
                        until: deadline, tolerance: .milliseconds(8), clock: .continuous
                    )
                } catch {
                    return
                }
                guard let self, !Task.isCancelled else { return }
                self.rotationRunStarted = deadline
                if self.rotation.advance() {
                    await self.applyRotatedInstrument()
                }
                deadline = deadline.advanced(by: FirstRunDemoTiming.swapInterval)
            }
        }
    }

    /// Pauses the deadline at the elapsed instant and cancels the current task.
    private func pauseRotation() {
        if let started = rotationRunStarted {
            rotation.pause(after: ContinuousClock.now - started)
        }
        rotationTask?.cancel()
        rotationTask = nil
        rotationRunStarted = nil
    }

    /// Cross-fades the stable header and grid to the rotation's selected instrument.
    private func applyRotatedInstrument() async {
        guard let header, let grid else { return }
        let targets = [header, grid]
        let timing = UICubicTimingParameters(
            controlPoint1: CGPoint(x: 0.25, y: 0.1),
            controlPoint2: CGPoint(x: 0.25, y: 1)
        )
        let outgoing = UIViewPropertyAnimator(
            duration: FirstRunDemoTiming.fadeSeconds, timingParameters: timing
        )
        outgoing.addAnimations { targets.forEach { $0.alpha = 0 } }
        swapAnimator = outgoing
        outgoing.startAnimation()
        do {
            try await Task.sleep(
                for: .milliseconds(Int(FirstRunDemoTiming.fadeSeconds * 1_000))
            )
        } catch {
            applyCurrentInstrument()
            settleSwap()
            return
        }
        guard !Task.isCancelled else {
            applyCurrentInstrument()
            settleSwap()
            return
        }
        applyCurrentInstrument()
        let incoming = UIViewPropertyAnimator(
            duration: FirstRunDemoTiming.fadeSeconds, timingParameters: timing
        )
        incoming.addAnimations { targets.forEach { $0.alpha = 1 } }
        swapAnimator = incoming
        incoming.startAnimation()
    }

    /// Updates the stable header and tile views in place for the selected instrument.
    private func applyCurrentInstrument() {
        guard let header, let grid, let instrument = rotation.currentInstrument else { return }
        header.setInstrument(instrument)
        header.accessibilityValue = instrument.label
        accessibilityValue = instrument.label
        grid.setTiles(FirstRunStatisticsSamples.instrument(for: instrument))
        lastFitSignature = nil
        fitContent()
    }

    /// Cancels any in-flight fade and leaves the demo visible at its current data.
    private func settleSwap() {
        swapAnimator?.stopAnimation(true)
        swapAnimator = nil
        header?.alpha = 1
        grid?.alpha = 1
    }
}

/// The Statistics Top Songs lesson, using the Band Detail percentile row at every size.
@MainActor
final class UKFirstRunTopSongsPreview: UIView, UKFirstRunDemoHosting {
    @MainActor
    private final class Slot {
        let card = UKCardView(cornerRadius: 12)
        let content: UKPercentileSongRowContent
        var height: CGFloat = 64

        init(percentile: Double, index: Int, traits: UITraitCollection) {
            let display = ScoreFormatting.percentileBucket(percentile: percentile) ?? "Top 100%"
            content = UKPercentileSongRowContent(
                model: .init(
                    title: nil, subtitle: nil, albumArt: nil, percentile: display
                ),
                layout: .inline, traits: traits, session: nil
            )
            card.translatesAutoresizingMaskIntoConstraints = true
            card.accessibilityIdentifier =
                "fst.first-run.demo.statistics-top-songs.row.\(index)"
            card.contentView.addSubview(content)
            content.isUserInteractionEnabled = false
            content.translatesAutoresizingMaskIntoConstraints = true
            content.accessibilityIdentifier =
                "fst.first-run.demo.statistics-top-songs.skeleton.\(index)"
        }
    }

    private let session: FestivalSession
    private let sessionObservation = UKObservationBag()
    private let networkObservation = UKObservationBag()
    private let gate = UKReloadGate(
        key: "statistics-top-songs",
        isLoading: true,
        spinnerLabel: "Loading Top Songs"
    )
    private let slots: [Slot]
    private var stage = FirstRunStage(size: .zero, isSplit: false, reduceMotion: false)
    private var rotation: FirstRunRowRotation<Song>?
    private var visibleCount = 0
    private var currentLayout: UKPercentileSongRowContent.Layout = .inline
    private var active = false
    private var playbackPaused = false
    private var hasRevealed = false
    private var artworkEnabled = false
    private var usesCompactSample = false
    private var tickerTask: Task<Void, Never>?
    private var nextDeadline: CFTimeInterval?
    private var lastFitSignature: String?
    private var entranceRise: CGFloat = 0
    private var accessibilityObserver: UKAccessibilityObserver?
    var firstRunDemoAllowsArtwork: Bool { artworkEnabled }
    nonisolated(unsafe) private var sceneObservers: [NSObjectProtocol] = []

    /// Creates the local-only catalogue rotation preview.
    ///
    /// - Parameter session: Session-published catalogue songs and artwork cache.
    init(session: FestivalSession) {
        self.session = session
        slots = FirstRunStatisticsSamples.topSongPercentiles.enumerated().map {
            Slot(percentile: $0.element, index: $0.offset, traits: .current)
        }
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = true
        clipsToBounds = false
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        accessibilityIdentifier = "fst.first-run.demo.statistics-top-songs.canvas"
        gate.translatesAutoresizingMaskIntoConstraints = true
        gate.onReveal = { [weak self] in self?.revealContent() }
        addSubview(gate)
        for slot in slots { gate.contentView.addSubview(slot.card) }
        sessionObservation.observe { [weak self] in
            _ = session.firstRunSongPool
            _ = session.isCatalogLoading
            _ = session.publicationRevision
            self?.bindPool()
        }
        networkObservation.observe { [weak self] in
            _ = ArtworkNetworkStatus.shared.isConstrained
            self?.refreshPlayback()
        }
        accessibilityObserver = UKAccessibilityObserver { [weak self] in
            self?.refreshPlayback()
        }
        let center = NotificationCenter.default
        sceneObservers = [UIScene.didActivateNotification, UIScene.willDeactivateNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let scene = note.object as? UIScene else { return }
                MainActor.assumeIsolated {
                    guard let self, let own = self.window?.windowScene,
                          ObjectIdentifier(scene) == ObjectIdentifier(own) else { return }
                    self.refreshPlayback(
                        sceneActive: name == UIScene.didActivateNotification
                    )
                }
            }
        }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
            (self: UKFirstRunTopSongsPreview, _) in
            self.lastFitSignature = nil
            self.fitContent()
        }
        bindPool()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        sceneObservers.forEach(NotificationCenter.default.removeObserver)
        tickerTask?.cancel()
    }

    static func firstRunDemoMetrics(for traits: UITraitCollection) -> FirstRunDemoMetrics {
        let display = ScoreFormatting.percentileBucket(
            percentile: FirstRunStatisticsSamples.topSongPercentiles[0]
        ) ?? "Top 100%"
        let minimum = UKPercentileSongRowContent.height(
            forWidth: 280,
            model: .init(title: nil, subtitle: nil, albumArt: nil, percentile: display),
            layout: .stacked,
            traits: traits
        )
        return FirstRunDemoMetrics(
            minimumHeight: minimum, minimumWidth: 280,
            preferredHeight: 300, fit: .reflow
        )
    }

    var firstRunDemoMetrics: FirstRunDemoMetrics {
        Self.firstRunDemoMetrics(for: traitCollection)
    }

    func firstRunDemoBodyHeight(width: CGFloat) -> CGFloat? {
        guard width > 0 else { return nil }
        let layout: UKPercentileSongRowContent.Layout =
            UKPercentileSongRowContent.inlineFits(width: width, traits: traitCollection)
            ? .inline : .stacked
        let display = ScoreFormatting.percentileBucket(
            percentile: FirstRunStatisticsSamples.topSongPercentiles[0]
        ) ?? "Top 100%"
        let model = model(for: 0, percentile: display, rows: rotation?.rows)
        return ceil(UKPercentileSongRowContent.height(
            forWidth: width, model: model, layout: layout, traits: traitCollection
        ))
    }

    var firstRunDemoEntranceItems: [(view: UIView, delay: TimeInterval)] {
        slots.prefix(visibleCount).enumerated().map {
            ($0.element.card, Double($0.offset + 1) * FirstRunMotion.staggerSeconds)
        }
    }

    func firstRunDemoEntranceRise(for view: UIView) -> CGFloat { entranceRise }

    func firstRunDemoAvailableSizeDidChange(_ stage: FirstRunStage) {
        self.stage = stage
        lastFitSignature = nil
        fitContent()
    }

    func firstRunDemoSetActive(_ active: Bool, animated: Bool) {
        let becameActive = active && !self.active
        self.active = active
        if becameActive, gate.showsContent {
            revealContent()
        }
        refreshPlayback()
    }

    func firstRunDemoPausePlayback(_ paused: Bool) {
        playbackPaused = paused
        refreshPlayback()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        refreshPlayback()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        gate.frame = bounds
        fitContent()
        for slot in slots.prefix(visibleCount) {
            slot.card.layoutIfNeeded()
            slot.content.frame = slot.card.contentView.bounds
            slot.content.setNeedsLayout()
            slot.content.layoutIfNeeded()
        }
    }

    private func fitContent() {
        guard stage.size.width > 0, stage.size.height > 0 else { return }
        let signature = "\(stage.size.width)|\(stage.size.height)|" +
            "\(traitCollection.preferredContentSizeCategory.rawValue)|" +
            "\(rotation?.rows.map(\.songId) ?? [])"
        guard signature != lastFitSignature else { return }
        lastFitSignature = signature
        currentLayout = UKPercentileSongRowContent.inlineFits(
            width: stage.size.width, traits: traitCollection
        ) ? .inline : .stacked
        var mutable = rotation
        let previousRows = mutable?.rows.count ?? 0
        let allHeights = (0..<slots.count).map { index in
            let display = ScoreFormatting.percentileBucket(
                percentile: FirstRunStatisticsSamples.topSongPercentiles[index]
            ) ?? "Top 100%"
            let model = model(for: index, percentile: display, rows: mutable?.rows)
            return UKPercentileSongRowContent.height(
                forWidth: stage.size.width, model: model,
                layout: currentLayout, traits: traitCollection
            )
        }
        var count = FirstRunDemoRowsFit.count(
            availableHeight: Double(stage.size.height),
            rowHeights: allHeights.map(Double.init),
            spacing: 8
        )
        usesCompactSample = count == 0 && compactSampleFits()
        if usesCompactSample { count = 1 }
        count = slots.isEmpty ? 0 : max(1, min(count, slots.count))
        if var resized = mutable {
            resized.resize(visible: count)
            mutable = resized
            rotation = resized
        }
        if previousRows != count {
            nextDeadline = active ? CACurrentMediaTime() + 5 : nil
        }
        visibleCount = count
        configureSlots()
        let visibleHeights = slots.prefix(count).map(\.height)
        let height = visibleHeights.reduce(0, +) + 8 * CGFloat(max(0, count - 1))
        let top = snap(max(0, (stage.size.height - height) / 2))
        var y = top
        for (index, slot) in slots.enumerated() {
            slot.card.isHidden = index >= count
            guard index < count else { continue }
            slot.card.frame = CGRect(
                x: 0, y: y, width: stage.size.width, height: slot.height
            )
            slot.card.layoutIfNeeded()
            slot.content.frame = slot.card.contentView.bounds
            slot.content.layoutIfNeeded()
            y += slot.height + 8
        }
        entranceRise = min(
            CGFloat(FirstRunMotion.entranceRise),
            max(0, floor(snap(stage.size.height - y + 8)))
        )
        refreshPlayback()
    }

    private func model(
        for index: Int, percentile: String, rows: [Song]?
    ) -> UKPercentileSongRowContent.Model {
        let song = rows.flatMap { $0.indices.contains(index) ? $0[index] : nil }
        return .init(
            title: song?.title,
            subtitle: song.map(FirstRunStatisticsSamples.topSongSubtitle),
            albumArt: song?.albumArt,
            percentile: percentile
        )
    }

    private func configureSlots() {
        for (index, slot) in slots.enumerated() {
            let display = ScoreFormatting.percentileBucket(
                percentile: FirstRunStatisticsSamples.topSongPercentiles[index]
            ) ?? "Top 100%"
            let compact = usesCompactSample && index == 0
            let rows = compact ? nil : rotation?.rows
            let song = rows?.indices.contains(index) == true
                ? rotation?.rows[index] : nil
            let render = model(for: index, percentile: display, rows: rows)
            let layout = compact ? UKPercentileSongRowContent.Layout.stacked : currentLayout
            slot.content.update(
                model: render,
                layout: layout,
                traits: traitCollection,
                session: artworkEnabled ? session : nil
            )
            slot.content.accessibilityIdentifier = song == nil
                ? "fst.first-run.demo.statistics-top-songs.skeleton.\(index)" : nil
            slot.content.percentileField?.accessibilityIdentifier =
                "fst.first-run.demo.statistics-top-songs.pill.\(index)"
            slot.height = UKPercentileSongRowContent.height(
                forWidth: stage.size.width,
                model: render, layout: layout, traits: traitCollection
            )
        }
    }

    private func compactSampleFits() -> Bool {
        let display = ScoreFormatting.percentileBucket(
            percentile: FirstRunStatisticsSamples.topSongPercentiles[0]
        ) ?? "Top 100%"
        let height = UKPercentileSongRowContent.height(
            forWidth: stage.size.width,
            model: .init(title: nil, subtitle: nil, albumArt: nil, percentile: display),
            layout: .stacked, traits: traitCollection
        )
        return height <= stage.size.height + 0.5
    }

    private func bindPool() {
        let picked = session.firstRunDemoSongs(
            count: FirstRunDemoSongs.rotationPoolSize, prefersShop: false
        )
        let epics = picked.filter {
            $0.artist.contains(FirstRunDemoSongs.preferredArtistMarker)
        }
        let fallback = picked.filter {
            !$0.artist.contains(FirstRunDemoSongs.preferredArtistMarker)
        }
        let pool = FirstRunDemoSongs.shuffled(epics, seed: 0x5354_4154)
            + FirstRunDemoSongs.shuffled(fallback, seed: 0x5354_4154)
        let signature = pool.map(\.songId)
        gate.update(
            key: "\(session.firstRunSongPoolObservation ?? -1):\(signature.joined(separator: "|"))",
            isLoading: signature.isEmpty && session.isCatalogLoading
        )
        guard !signature.isEmpty else {
            if rotation != nil {
                rotation = nil
                nextDeadline = nil
                lastFitSignature = nil
                fitContent()
            }
            return
        }
        if rotation?.pool.map(\.songId) != signature {
            rotation = FirstRunRowRotation(pool: pool, visible: visibleCount)
            nextDeadline = active ? CACurrentMediaTime() + 5 : nil
            lastFitSignature = nil
            fitContent()
        }
        refreshPlayback()
    }

    private func refreshPlayback(sceneActive: Bool? = nil) {
        let foreground = sceneActive ?? (window?.windowScene?.activationState == .foregroundActive)
        let artwork = foreground && !ArtworkNetworkStatus.shared.isConstrained
            && !UKAccessibility.cardIsOpaque
        if artwork != artworkEnabled {
            artworkEnabled = artwork
            lastFitSignature = nil
            configureSlots()
        }
        let runs = active && foreground && !playbackPaused
            && !UKAccessibility.reduceMotion
            && !DebugAnimationOverride.stillBackground
            && !UKAccessibility.cardIsOpaque
            && !usesCompactSample
            && rotation?.canRotate == true
        if runs {
            if tickerTask == nil {
                if nextDeadline == nil {
                    nextDeadline = CACurrentMediaTime() + 5
                }
                startTicker()
            }
        } else {
            tickerTask?.cancel()
            tickerTask = nil
            nextDeadline = nil
            for slot in slots {
                UKFirstRunSlideView.removeDemoAnimations(from: slot.card)
                if active { slot.card.alpha = 1 }
                slot.card.transform = .identity
            }
        }

    }

    private func revealContent() {
        guard !hasRevealed else { return }
        hasRevealed = true
        for slot in slots.prefix(max(1, visibleCount)) {
            slot.card.alpha = 1
        }
    }

    private func startTicker() {
        tickerTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let deadline = self.nextDeadline else { return }
                let remaining = max(0, deadline - CACurrentMediaTime())
                do {
                    try await Task.sleep(for: .seconds(remaining))
                } catch {
                    return
                }
                guard !Task.isCancelled, self.tickerTask != nil else { return }
                self.nextDeadline = deadline + 5
                await self.swap()
            }
        }
    }

    private func swap() async {
        guard var next = rotation else { return }
        let indices = next.nextSwap()
        guard !indices.isEmpty, indices.allSatisfy({ $0 < visibleCount }) else { return }
        let cards = indices.map { slots[$0].card }
        animate(cards, alpha: 0)
        do { try await Task.sleep(for: FirstRunDemoTiming.fade) } catch { return }
        next.replace(indices)
        rotation = next
        configureSlots()
        animate(cards, alpha: 1)
        do { try await Task.sleep(for: FirstRunDemoTiming.fade) } catch { return }
    }

    private func animate(_ cards: [UIView], alpha: CGFloat) {
        let timing = UICubicTimingParameters(
            controlPoint1: CGPoint(x: 0.25, y: 0.1),
            controlPoint2: CGPoint(x: 0.25, y: 1)
        )
        let animator = UIViewPropertyAnimator(
            duration: FirstRunDemoTiming.fadeSeconds,
            timingParameters: timing
        )
        animator.addAnimations {
            cards.forEach { $0.alpha = alpha }
        }
        animator.startAnimation()
    }

    private func snap(_ value: CGFloat) -> CGFloat {
        let scale = max(1, traitCollection.displayScale)
        return round(value * scale) / scale
    }
}

#endif
