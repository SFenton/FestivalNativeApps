#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Songs row-family demo

/// Shared song-backed First Run host for Songs and Suggestions: measured whole
/// content, truthful session-published data, one pulse epoch and no guide reads.
@MainActor
final class UKFirstRunSongsPreview: UIView, UKFirstRunDemoHosting {
    /// Songs slide families that use the canonical `UKSongRowView`.
    enum Kind: Equatable {
        case songList
        case instrumentIcons
        case metadata
        case suggestions(UKFirstRunSuggestionsPreview.Mode)
        case shop(FirstRunDemoSongs.ShopPreview)
        case itemShopRows(ShopHighlight?)

        var slideID: String {
            switch self {
            case .songList: "songs-song-list"
            case .instrumentIcons: "songs-icons"
            case .metadata: "songs-metadata"
            case let .suggestions(mode): mode.slideID
            case .shop(.highlights): "songs-shop-highlight"
            case .shop(.new): "songs-new-in-shop"
            case .shop(.leaving): "songs-leaving-tomorrow"
            case .itemShopRows(nil): "shop-highlighting"
            case .itemShopRows(.new): "shop-new-items"
            case .itemShopRows(.leavingTomorrow): "shop-leaving-tomorrow"
            case .itemShopRows(let highlight): "shop-\(highlight?.rawValue ?? "rows")"
            }
        }

        var visibleCount: Int {
            guard case let .suggestions(mode) = self else { return 0 }
            return mode.songCount
        }

        var rotates: Bool {
            switch self {
            case .songList, .instrumentIcons, .metadata: true
            case .suggestions, .shop, .itemShopRows: false
            }
        }

        var isSongShopLesson: Bool {
            switch self {
            case .songList, .instrumentIcons, .metadata, .suggestions: false
            case .shop, .itemShopRows: true
            }
        }

        var reservesCaption: Bool {
            switch self {
            case .shop(.new), .shop(.leaving),
                .itemShopRows(.new), .itemShopRows(.leavingTomorrow): true
            default: false
            }
        }

        var entranceStagger: Double {
            switch self {
            case .itemShopRows(.new), .itemShopRows(.leavingTomorrow):
                FirstRunMotion.rowStaggerSeconds
            default:
                FirstRunMotion.staggerSeconds
            }
        }

        var highlight: ShopHighlight? {
            switch self {
            case .shop(.new), .itemShopRows(.new): .new
            case .shop(.leaving), .itemShopRows(.leavingTomorrow): .leavingTomorrow
            default: nil
            }
        }

        var isHighlightLesson: Bool {
            switch self {
            case .shop(.highlights), .itemShopRows(nil): true
            default: false
            }
        }
    }

    private enum DataState {
        case redacted
        case live
        case preference
    }

    @MainActor
    private final class Slot {
        let card = UKCardView(cornerRadius: 12)
        let row = UKSongRowView()
        let skeleton = UKFirstRunSongSkeleton()
        let pulse = UKRowPulseBorderView()
        var height: CGFloat = 64

        init(index: Int, slideID: String) {
            card.translatesAutoresizingMaskIntoConstraints = true
            card.accessibilityIdentifier = "fst.first-run.demo.\(slideID).row.\(index)"
            skeleton.accessibilityIdentifier = "fst.first-run.demo.\(slideID).skeleton.\(index)"
            pulse.accessibilityIdentifier = "fst.first-run.demo.\(slideID).ring.\(index)"
            card.contentView.addSubview(row)
            card.contentView.addSubview(skeleton)
            card.addSubview(pulse)
            row.isHidden = true
            pulse.isHidden = true
        }
    }

    private static let captionGap: CGFloat = 6
    private static let rowGap: CGFloat = 4
    private static let ringClearance: CGFloat = 1
    private let session: FestivalSession
    private let kind: Kind
    private let sessionObservation = UKObservationBag()
    private let networkObservation = UKObservationBag()
    private let suggestions: UKFirstRunSuggestionsPreview?
    private var gate: UKReloadGate!
    private let caption = UILabel()
    private let statusCard = UKCardView(cornerRadius: 12)
    private let statusLabel = UKLabel("", style: .headline, weight: .semibold, lines: 0)
    private var settingsObserver: UKAccessibilityObserver?
    nonisolated(unsafe) private var sceneObservers: [NSObjectProtocol] = []
    private var slots: [Slot] = []
    private var stage = FirstRunStage(size: .zero, isSplit: false, reduceMotion: false)
    private var fittedCount = 0
    private var rotation: FirstRunRowRotation<Song>?
    private var rotationTask: Task<Void, Never>?
    private var shopSamples: [FirstRunDemoSongs.ShopSample] = []
    private var songsLeavingPhases: [FirstRunShopRowPhase] = []
    private var isSimulated = false
    private var dataState = DataState.redacted
    private var pulseEpoch: CFTimeInterval?
    private var metadataRecordIndex = 0
    private var isActive = false
    private var playbackPaused = false
    private var mayLoadArtwork = false
    private var sourceSignature = ""
    private var suggestionSongs: [Song]?
    private var activationSeed: UInt64
    private var measuredBodyHeight: CGFloat?
    private var hasRevealed = false

    /// Creates a stage-aware Songs guide demo.
    init(session: FestivalSession, kind: Kind) {
        self.session = session
        self.kind = kind
        Self.activationCounter &+= 1
        activationSeed = Self.activationCounter &* 0x9E37_79B9_7F4A_7C15
        if case let .suggestions(mode) = kind {
            suggestions = UKFirstRunSuggestionsPreview(
                session: session, mode: mode, usesOwnReloadGate: false
            )
        } else {
            suggestions = nil
        }
        super.init(frame: .zero)
        gate = UKReloadGate(
            key: Self.gateKey(kind: kind, session: session),
            isLoading: session.firstRunSongPool.isEmpty && session.isCatalogLoading,
            spinnerLabel: "Loading guide preview",
            spinnerIdentifier: "fst.first-run.demo.\(kind.slideID).spinner"
        )
        gate.onReveal = { [weak self] in self?.revealContent() }
        gate.translatesAutoresizingMaskIntoConstraints = true
        gate.accessibilityIdentifier = "fst.first-run.demo.\(kind.slideID).gate"
        addSubview(gate)
        clipsToBounds = true
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        accessibilityIdentifier = "fst.first-run.demo.\(kind.slideID).canvas"
        if let suggestions {
            gate.contentView.ukPin(suggestions)
        }
        caption.text = "Some demo data may be simulated."
        caption.font = UKFont.font(.caption2, italic: true)
        caption.textColor = BrandUIColors.textMuted
        caption.adjustsFontForContentSizeCategory = true
        caption.numberOfLines = 0
        caption.accessibilityIdentifier = "fst.first-run.demo.\(kind.slideID).caption"
        caption.isAccessibilityElement = false
        caption.isHidden = true
        gate.contentView.addSubview(caption)
        statusCard.contentView.addSubview(statusLabel)
        statusCard.isHidden = true
        statusCard.accessibilityIdentifier = "fst.first-run.demo.\(kind.slideID).status"
        gate.contentView.addSubview(statusCard)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            statusLabel.leadingAnchor.constraint(equalTo: statusCard.contentView.leadingAnchor, constant: UKSongRowView.padH),
            statusLabel.trailingAnchor.constraint(equalTo: statusCard.contentView.trailingAnchor, constant: -UKSongRowView.padH),
            statusLabel.topAnchor.constraint(equalTo: statusCard.contentView.topAnchor, constant: UKSongRowView.padV),
            statusLabel.bottomAnchor.constraint(equalTo: statusCard.contentView.bottomAnchor, constant: -UKSongRowView.padV),
        ])
        sessionObservation.observe { [weak self] in
            _ = session.firstRunSongPool
            _ = session.firstRunSongPoolObservation
            _ = session.isCatalogLoading
            _ = session.currentShop
            _ = session.shopError
            _ = session.publicationRevision
            self?.rebindData()
        }
        networkObservation.observe { [weak self] in
            _ = ArtworkNetworkStatus.shared.isConstrained
            self?.refreshPlayback()
        }
        settingsObserver = UKAccessibilityObserver { [weak self] in
            self?.refreshPlayback()
        }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: UKFirstRunSongsPreview, _) in
            self.rebindData()
            self.refit()
        }
        let center = NotificationCenter.default
        sceneObservers = [UIScene.didActivateNotification, UIScene.willDeactivateNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let scene = note.object as? UIScene else { return }
                MainActor.assumeIsolated {
                    guard self?.window?.windowScene === scene else { return }
                    self?.refreshPlayback(
                        sceneActive: name == UIScene.didActivateNotification
                    )
                }
            }
        }
        rebindData()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        rotationTask?.cancel()
        sceneObservers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    private static var activationCounter: UInt64 = 0

    static func firstRunDemoMetrics(for traits: UITraitCollection) -> FirstRunDemoMetrics {
        FirstRunDemoMetrics(minimumHeight: traits.preferredContentSizeCategory.isAccessibilityCategory ? 64 : 180)
    }

    var firstRunDemoMetrics: FirstRunDemoMetrics {
        if let suggestions { return suggestions.firstRunDemoMetrics }
        let minimum: CGFloat
        switch kind {
        case .songList: minimum = 64
        case .instrumentIcons: minimum = 54
        case .metadata: minimum = 180
        case .suggestions: minimum = 180
        case .shop, .itemShopRows:
            minimum = kind.reservesCaption ? 84 : 66
        }
        return FirstRunDemoMetrics(minimumHeight: minimum, preferredHeight: 300, fit: .reflow)
    }

    func firstRunDemoBodyHeight(width: CGFloat) -> CGFloat? {
        if let suggestions { return suggestions.firstRunDemoBodyHeight(width: width) }
        guard width > 0 else { return nil }
        let contentWidth = max(0, width - 2 * Self.ringClearance)
        guard let song = fittingSongs().first else { return nil }
        let row = measuredHeight(for: song, width: contentWidth)
        let captionHeight = kind.reservesCaption
            ? measuredCaptionHeight(width: contentWidth) : 0
        let chrome = captionHeight > 0 ? Self.captionGap + captionHeight : 0
        return max(ceil(row + chrome), measuredBodyHeight ?? 0)
    }

    func firstRunDemoAvailableSizeDidChange(_ stage: FirstRunStage) {
        self.stage = stage
        refit()
        refreshPlayback()
    }

    func firstRunDemoSetActive(_ active: Bool, animated: Bool) {
        isActive = active
        if !active {
            rotationTask?.cancel()
            rotationTask = nil
            settleSlots()
        }
        suggestions?.firstRunDemoSetActive(active, animated: animated)
        refreshPlayback()
        if active, !isLoading { revealContent() }
    }

    func firstRunDemoPausePlayback(_ paused: Bool) {
        playbackPaused = paused
        suggestions?.firstRunDemoPausePlayback(paused)
        refreshPlayback()
    }

    var firstRunDemoEntranceItems: [(view: UIView, delay: TimeInterval)] {
        if let suggestions { return suggestions.firstRunDemoEntranceItems }
        if dataState == .preference, kind.isHighlightLesson {
            return [(view: statusCard, delay: 0)]
        }
        var items: [(view: UIView, delay: TimeInterval)] = slots.prefix(fittedCount).enumerated().map { index, slot in
            (view: slot.card, delay: Double(index) * kind.entranceStagger)
        }
        if kind.reservesCaption, !caption.isHidden {
            items.append((view: caption, delay: Double(fittedCount) * kind.entranceStagger))
        }
        return items
    }

    var firstRunDemoNarrationValue: String? {
        if dataState == .preference, kind.isHighlightLesson {
            return statusLabel.text
        }
        return dataState == .live && isSimulated && kind.reservesCaption
            ? caption.text : nil
    }

    func firstRunDemoEntranceRise(for view: UIView) -> CGFloat {
        if let suggestions { return suggestions.firstRunDemoEntranceRise(for: view) }
        let clearance = view === caption || view === statusCard ? 0 : Self.ringClearance
        return min(
            CGFloat(FirstRunMotion.entranceRise),
            max(0, bounds.maxY - view.convert(view.bounds, to: self).maxY - clearance)
        )
    }

    /// Whether a touch is already inside a slot's native row; the rows are inert.
    func firstRunDemoClaimsHorizontalPan(at point: CGPoint) -> Bool { false }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        refreshPlayback()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        gate.frame = bounds
        layoutRows()
    }

    // MARK: Data

    private func rebindData() {
        defer { updateGate() }
        if case .suggestions = kind {
            let picked = session.firstRunDemoSongs(
                count: kind.visibleCount, prefersShop: false
            )
            let signature = picked.map(\.songId).joined(separator: "|")
            if signature != sourceSignature || (picked.isEmpty && suggestionSongs != nil) {
                sourceSignature = signature
                suggestionSongs = picked.isEmpty ? nil : picked
                suggestions?.configure(
                    songs: suggestionSongs,
                    isLoading: isLoading,
                    allowsArtwork: mayLoadArtwork
                )
            } else {
                suggestions?.configure(
                    songs: suggestionSongs,
                    isLoading: isLoading,
                    allowsArtwork: mayLoadArtwork
                )
            }
            return
        }
        let preferences = (
            hidden: UKSettings.bool("fst.settings.hideShop", default: false),
            disabled: UKSettings.bool("fst.settings.disableShopHighlighting", default: false)
        )
        if kind.isSongShopLesson, preferences.hidden || preferences.disabled {
            shopSamples = []
            dataState = .preference
            sourceSignature = "preference-\(preferences.hidden)-\(preferences.disabled)"
            configurePreferenceState()
            refit()
            return
        }

        if kind.isSongShopLesson {
            if let set = liveShopSamples() {
                let wasLive = dataState == .live
                shopSamples = set.samples
                isSimulated = set.isSimulated
                dataState = .live
                let signature = set.samples.map {
                    "\($0.song.songId):\($0.phase)"
                }.joined(separator: "|") + ":\(set.isSimulated)"
                if signature != sourceSignature {
                    pulseEpoch = CACurrentMediaTime()
                    sourceSignature = signature
                }
                refit()
                if !wasLive, isActive, isSimulated, kind.reservesCaption,
                   !UKAccessibility.reduceMotion, !DebugAnimationOverride.stillBackground {
                    caption.alpha = 0
                    UIViewPropertyAnimator(
                        duration: FirstRunMotion.entranceSeconds,
                        controlPoint1: CGPoint(x: 0, y: 0),
                        controlPoint2: CGPoint(x: 0.58, y: 1)
                    ) {
                        self.caption.alpha = 1
                    }.startAnimation()
                }
                return
            } else {
                shopSamples = []
                isSimulated = false
                dataState = .redacted
                sourceSignature = "redacted-\(session.publicationRevision)"
                pulseEpoch = nil
            }
            refit()
            return
        }

        var picked = kind == .instrumentIcons
            ? FirstRunDemoSongs.pickEpicOnly(
                from: session.firstRunSongPool, count: FirstRunDemoSongs.rotationPoolSize
            )
            : FirstRunDemoSongs.pick(
                from: session.firstRunSongPool, count: FirstRunDemoSongs.rotationPoolSize
            )
        if kind == .instrumentIcons {
            picked = FirstRunDemoSongs.shuffled(picked, seed: activationSeed)
        }
        let signature = picked.map(\.songId).joined(separator: "|")
        dataState = picked.isEmpty ? .redacted : .live
        if signature != sourceSignature || rotation == nil {
            sourceSignature = signature
            rotation = picked.isEmpty ? nil : FirstRunRowRotation(pool: picked, visible: fittedCount)
            armRotation()
        }
        refit()
    }

    private func liveShopSamples() -> FirstRunDemoSongs.ShopSampleSet? {
        guard let shop = session.currentShop,
              session.shopError == nil,
              !shop.isStale,
              !shop.shop.songs.isEmpty,
              SongShopPublicationPolicy.matches(
                  catalogue: session.firstRunSongPoolObservation ?? -1,
                  shop: shop.observedPublicationId,
                  current: session.publicationId
              ) else { return nil }
        let catalog = session.firstRunSongPool
        switch kind {
        case .shop(.highlights), .itemShopRows(nil):
            return FirstRunDemoSongs.shopHighlightSamples(
                from: catalog, offers: session.shopOffersById
            ).map {
                FirstRunDemoSongs.ShopSampleSet(samples: $0, isSimulated: false)
            }
        case .shop(.new), .itemShopRows(.new):
            return FirstRunDemoSongs.newInShopSamples(
                from: catalog, offers: session.shopOffersById
            )
        case .shop(.leaving):
            let songs = FirstRunDemoSongs.songsLeavingPool(
                from: catalog, offers: session.shopOffersById
            )
            guard !songs.isEmpty else { return nil }
            return FirstRunDemoSongs.ShopSampleSet(
                samples: songs.map {
                    FirstRunDemoSongs.ShopSample(song: $0, phase: .plain)
                },
                isSimulated: false
            )
        case .itemShopRows(.leavingTomorrow):
            return FirstRunDemoSongs.leavingTomorrowSamples(
                from: catalog, offers: session.shopOffersById,
                usesWebCycle: true
            )
        default:
            return nil
        }
    }

    private func configurePreferenceState() {
        if kind.isHighlightLesson {
            statusLabel.text = UKSettings.bool("fst.settings.hideShop", default: false)
                ? "Item Shop is hidden" : "Item Shop highlights are off"
        }
        statusCard.isHidden = !kind.isHighlightLesson
        caption.isHidden = true
        isSimulated = false
    }

    // MARK: Fit

    private func refit() {
        guard stage.size.width > 0, stage.size.height > 0 else { return }
        if let suggestions {
            suggestions.firstRunDemoAvailableSizeDidChange(stage)
            return
        }
        if dataState == .preference, kind.isHighlightLesson {
            slots.forEach { $0.card.isHidden = true }
            fittedCount = 0
            setNeedsLayout()
            return
        }
        let width = max(0, stage.size.width - 2 * Self.ringClearance)
        let fittedSongs = fittingSongs()
        let candidates = fittedSongs.isEmpty
            ? FirstRunDemoSongs.placeholders(count: 24) : fittedSongs
        let heights = candidates.map { measuredHeight(for: $0, width: width) }
        let captionHeight = kind.reservesCaption ? measuredCaptionHeight(width: width) : 0
        let ringChrome = kind.isSongShopLesson ? 2 * Self.ringClearance : 0
        let localChrome = (captionHeight > 0 ? Self.captionGap + captionHeight : 0) + ringChrome
        var count = FirstRunDemoRowsFit.count(
            availableHeight: Double(stage.size.height),
            rowHeights: heights.map(Double.init),
            spacing: Double(Self.rowGap),
            localChromeHeight: Double(localChrome)
        )
        let compactHeight = firstRunDemoBodyHeight(width: stage.size.width)
        measuredBodyHeight = heights.first.map { ceil($0 + localChrome) }
        if count == 0,
           let compactHeight,
           compactHeight <= stage.size.height + 0.5 {
            count = 1
        }
        fittedCount = candidates.isEmpty ? 0 : max(1, min(count, candidates.count, 24))
        if dataState == .live, kind == .shop(.leaving) {
            let resolved = FirstRunDemoSongs.songsLeavingPhases(
                for: shopSamples.map(\.song),
                offers: session.shopOffersById,
                fittedCount: fittedCount
            )
            songsLeavingPhases = resolved.phases
            isSimulated = resolved.isSimulated
        } else {
            songsLeavingPhases = []
        }
        if var rotation {
            let oldCount = rotation.rows.count
            rotation.resize(visible: fittedCount)
            self.rotation = rotation
            if oldCount != fittedCount { armRotation() }
        }
        ensureSlots(fittedCount)
        caption.isHidden = dataState != .live
            || !isSimulated
            || !kind.reservesCaption
        if dataState == .live, pulseEpoch == nil { pulseEpoch = CACurrentMediaTime() }
        setNeedsLayout()
        configureVisibleSlots()
    }

    private func fittingSongs() -> [Song] {
        if dataState == .live, kind.isSongShopLesson {
            return shopSamples.map(\.song)
        }
        if let rotation { return rotation.pool }
        return FirstRunDemoSongs.placeholders(count: 24)
    }

    private func measuredHeight(for song: Song, width: CGFloat) -> CGFloat {
        let row = UKSongRowView()
        var input = UKSongRowInput(song: song, session: session)
        input.allowsArtwork = false
        input.showsProfile = false
        let guideExample: UKSongRowView.GuideExample
        if dataState == .live, kind == .shop(.leaving) {
            let member = session.shopOffersById[song.songId] != nil
            guideExample = .shopBadge(
                inShop: member,
                highlight: member ? .leavingTomorrow : nil
            )
        } else {
            guideExample = example(for: song)
        }
        row.configure(
            input, width: width, traits: traitCollection,
            guideExample: guideExample
        )
        return ceil(row.height(forWidth: width))
    }

    private func measuredCaptionHeight(width: CGFloat) -> CGFloat {
        ceil(caption.sizeThatFits(
            CGSize(width: width, height: .greatestFiniteMagnitude)
        ).height)
    }

    private func ensureSlots(_ count: Int) {
        while slots.count < count {
            let slot = Slot(index: slots.count, slideID: kind.slideID)
            gate.contentView.addSubview(slot.card)
            slots.append(slot)
        }
        slots.enumerated().forEach { index, slot in
            slot.card.isHidden = index >= count
        }
    }

    private func layoutRows() {
        guard stage.size.width > 0 else { return }
        let width = max(0, bounds.width - 2 * Self.ringClearance)
        if dataState == .preference, kind.isHighlightLesson {
            let size = statusLabel.sizeThatFits(CGSize(width: width - 24, height: .greatestFiniteMagnitude))
            let height = ceil(size.height) + 20
            statusCard.frame = CGRect(
                x: Self.ringClearance,
                y: max(0, (bounds.height - height) / 2),
                width: width,
                height: height
            )
            return
        }
        let visible = slots.prefix(fittedCount)
        let captionHeight = kind.reservesCaption
            ? measuredCaptionHeight(width: width) : 0
        let localChrome = captionHeight == 0 ? 0 : Self.captionGap + captionHeight
        let rowsHeight = visible.reduce(0) { $0 + $1.height }
            + Self.rowGap * CGFloat(max(0, fittedCount - 1))
        let groupHeight = rowsHeight + localChrome
        var y = max(0, (bounds.height - groupHeight) / 2)
        for slot in visible {
            slot.card.frame = CGRect(
                x: Self.ringClearance, y: y, width: width, height: slot.height
            )
            slot.card.bounds.origin = .zero
            slot.row.frame = slot.card.bounds
            slot.skeleton.frame = slot.card.bounds
            slot.pulse.frame = slot.card.bounds
            y += slot.height + Self.rowGap
        }
        if !caption.isHidden {
            caption.frame = CGRect(
                x: Self.ringClearance,
                y: y - Self.rowGap + Self.captionGap,
                width: width,
                height: captionHeight
            )
        }
    }

    // MARK: Slot binding

    private func configureVisibleSlots() {
        if let suggestions {
            suggestions.configure(
                songs: suggestionSongs, allowsArtwork: mayLoadArtwork
            )
            return
        }
        for index in 0..<fittedCount {
            guard slots.indices.contains(index) else { continue }
            let slot = slots[index]
            let sample: Song?
            if dataState == .live, kind.isSongShopLesson {
                sample = shopSamples.indices.contains(index) ? shopSamples[index].song : nil
            } else if let rotation, rotation.rows.indices.contains(index) {
                sample = rotation.rows[index]
            } else {
                sample = nil
            }
            if let sample {
                var input = UKSongRowInput(song: sample, session: session)
                input.allowsArtwork = mayLoadArtwork
                input.showsProfile = false
                slot.row.configure(
                    input, width: max(0, stage.size.width - 2 * Self.ringClearance),
                    traits: traitCollection, guideExample: example(for: sample)
                )
                slot.row.isHidden = false
                slot.skeleton.isHidden = true
                slot.height = slot.row.height(
                    forWidth: max(0, stage.size.width - 2 * Self.ringClearance)
                )
            } else {
                slot.row.isHidden = true
                slot.skeleton.isHidden = false
                let placeholder = FirstRunDemoSongs.placeholders(count: 1).first
                let width = max(0, stage.size.width - 2 * Self.ringClearance)
                if kind == .instrumentIcons, let placeholder,
                   case let .instrumentIcons(badges) = example(for: placeholder) {
                    slot.skeleton.setChips(badges, traits: traitCollection)
                    slot.height = measuredHeight(for: placeholder, width: width)
                } else if let placeholder {
                    slot.skeleton.setChips([], traits: traitCollection)
                    slot.height = measuredHeight(
                        for: placeholder,
                        width: max(0, stage.size.width - 2 * Self.ringClearance)
                    )
                } else {
                    slot.height = 64
                }
            }
            configurePulse(slot: slot, index: index)
        }
        setNeedsLayout()
    }

    private func example(for song: Song) -> UKSongRowView.GuideExample {
        switch kind {
        case .instrumentIcons:
            let instruments = Instrument.allCases.filter { UKSettings.visibleInstruments().contains($0) }
            return .instrumentIcons(
                SongInstrumentBadge.demoPattern(title: song.title, instruments: instruments)
            )
        case .metadata:
            let meta = dataState == .live
                ? FirstRunSongMetadataExample.records[metadataRecordIndex % FirstRunSongMetadataExample.records.count]
                : FirstRunSongMetadataExample.meta(for: song)
            return .metadata(
                score: meta.score,
                fields: meta.fields(currentSeason: session.catalogCurrentSeason)
            )
        case .songList, .suggestions, .shop, .itemShopRows:
            guard dataState == .live, kind.isSongShopLesson,
                  let index = shopSamples.firstIndex(where: {
                      $0.song.songId == song.songId
                  }),
                  session.shopOffersById[song.songId] != nil else {
                if dataState == .live, kind.isSongShopLesson,
                   shopSamples.contains(where: { $0.song.songId == song.songId }) {
                    return .shopBadge(inShop: false, highlight: nil)
                }
                return .plainSong
            }
            let phase = phase(at: index)
            switch phase {
            case .plain, .inShop:
                return .shopBadge(inShop: true, highlight: nil)
            case let .highlighted(highlight):
                return .shopBadge(inShop: true, highlight: highlight)
            }
        }
    }

    private func phase(at index: Int) -> FirstRunShopRowPhase {
        if dataState == .live, kind.isSongShopLesson,
           kind == .shop(.leaving),
           songsLeavingPhases.indices.contains(index) {
            return songsLeavingPhases[index]
        }
        if dataState == .live, kind.isSongShopLesson,
           shopSamples.indices.contains(index) {
            return shopSamples[index].phase
        }
        if dataState == .preference { return .plain }
        // CROSS_RULINGS 11: redacted slots hold static rings in the slide's own tone.
        if kind.isSongShopLesson {
            return kind.highlight.map(FirstRunShopRowPhase.highlighted) ?? .inShop
        }
        return .plain
    }

    private func configurePulse(slot: Slot, index: Int) {
        let phase = phase(at: index)
        let tone: ShopStatusTone? = switch phase {
        case .plain: nil
        case .inShop: .inShop
        case let .highlighted(highlight): ShopStatusTone(highlight: highlight)
        }
        guard let tone else {
            slot.pulse.isHidden = true
            slot.pulse.configure(color: nil)
            return
        }
        slot.pulse.isHidden = false
        let isVisible = isActive
            && window?.windowScene?.activationState == .foregroundActive
        let live = dataState == .live
        let running = live && isVisible
            && !UKAccessibility.reduceMotion
            && !DebugAnimationOverride.stillBackground
            && !UKAccessibility.cardIsOpaque
        let peak = switch tone {
        case .inShop: 0.70
        case .new: 0.75
        case .leaving: 0.70
        }
        if running, pulseEpoch == nil { pulseEpoch = CACurrentMediaTime() }
        slot.pulse.configure(
            color: UKRowPulseBorderView.color(tone), cornerRadius: 12,
            guideOrigin: running ? pulseEpoch : nil,
            guidePeak: peak, allowsMotion: running
        )
        slot.pulse.accessibilityValue = switch tone {
        case .inShop: "In Shop"
        case .new: "New"
        case .leaving: "Leaving Tomorrow"
        }
    }

    // MARK: Playback

    private func refreshPlayback(sceneActive: Bool? = nil) {
        caption.textColor = UKAccessibility.cardIsOpaque
            ? BrandUIColors.textSecondary : BrandUIColors.textMuted
        let sceneIsActive = sceneActive ?? (
            window?.windowScene?.activationState == .foregroundActive
                || (window != nil && window?.windowScene == nil)
        )
        let visible = isActive && !playbackPaused && sceneIsActive
        let constrained = ArtworkNetworkStatus.shared.isConstrained
        let nextArtwork = window != nil && sceneIsActive
            && !constrained && !UKAccessibility.cardIsOpaque
        if mayLoadArtwork != nextArtwork {
            mayLoadArtwork = nextArtwork
            configureVisibleSlots()
        }
        configureVisibleSlots()
        suggestions?.setPlayback(
            enabled: visible
                && !UKAccessibility.cardIsOpaque
                && !UKAccessibility.reduceMotion
                && !DebugAnimationOverride.stillBackground,
            hardEdge: UKAccessibility.hardEdge(traitCollection),
            settleAtStart: UKAccessibility.reduceMotion
                || DebugAnimationOverride.stillBackground,
            holdsAtTop: UKAccessibility.reduceMotion
                || DebugAnimationOverride.stillBackground
                || UKAccessibility.cardIsOpaque
        )
        let runs = FirstRunDemoTickerPolicy.runs(
            active: visible,
            enabled: kind.rotates && rotation?.canRotate == true,
            constrained: constrained,
            reduceMotion: UKAccessibility.reduceMotion,
            stillBackground: DebugAnimationOverride.stillBackground
        )
        if runs, rotationTask == nil {
            armRotation()
        } else if !runs {
            rotationTask?.cancel()
            rotationTask = nil
            settleSlots()
        }
    }

    private func armRotation() {
        rotationTask?.cancel()
        rotationTask = nil
        guard kind.rotates, rotation?.canRotate == true, mayLoadArtwork,
              isActive, !playbackPaused,
              window?.windowScene?.activationState == .foregroundActive,
              !UKAccessibility.reduceMotion, !DebugAnimationOverride.stillBackground
        else { return }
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
                await self.swap()
                deadline += FirstRunDemoTiming.swapInterval
            }
        }
    }

    private func swap() async {
        guard var rotation else { return }
        let indices = rotation.nextSwap()
        guard !indices.isEmpty else { return }
        let before = rotation.rows.map(\.id)
        rotation.replace(indices) { [weak self] index, song in
            guard let self, self.slots.indices.contains(index) else { return false }
            let width = max(0, self.stage.size.width - 2 * Self.ringClearance)
            return self.measuredHeight(for: song, width: width)
                <= self.slots[index].height + 0.5
        }
        if rotation.rows.map(\.id) == before {
            rotation.replace(indices)
        }
        guard rotation.rows.map(\.id) != before else { return }
        let cards = indices.compactMap { slots.indices.contains($0) ? slots[$0].card : nil }
        animate(cards, alpha: 0)
        do {
            try await Task.sleep(for: FirstRunDemoTiming.fade)
        } catch {
            return
        }
        self.rotation = rotation
        metadataRecordIndex += 1
        configureVisibleSlots()
        setNeedsLayout()
        animate(cards, alpha: 1)
    }

    private func animate(_ cards: [UIView], alpha: CGFloat) {
        let animator = UIViewPropertyAnimator(
            duration: FirstRunDemoTiming.fadeSeconds,
            controlPoint1: CGPoint(x: 0.25, y: 0.1),
            controlPoint2: CGPoint(x: 0.25, y: 1)
        ) {
            cards.forEach { $0.alpha = alpha }
        }
        animator.startAnimation()
    }

    private func settleSlots() {
        for slot in slots {
            UKFirstRunSlideView.removeDemoAnimations(from: slot.card)
            if isActive { slot.card.alpha = 1 }
            slot.card.transform = .identity
        }
    }

    private var isLoading: Bool {
        session.firstRunSongPool.isEmpty && session.isCatalogLoading
    }

    private func updateGate() {
        let key = Self.gateKey(kind: kind, session: session)
        gate.update(key: key, isLoading: isLoading)
    }

    private static func gateKey(
        kind: Kind, session: FestivalSession
    ) -> String {
        let shop = session.currentShop
        return "\(kind.slideID):\(session.publicationRevision):"
            + "\(session.firstRunSongPool.count):\(shop?.shop.songs.count ?? -1):"
            + "\(session.shopError == nil)"
    }

    private func revealContent() {
        guard !hasRevealed else { return }
        hasRevealed = true
        settleSlots()
    }

    #if DEBUG
    var debugRevealCount: Int { hasRevealed ? 1 : 0 }
    var debugAllowsArtwork: Bool { mayLoadArtwork }
    var debugGate: UKReloadGate { gate }
    #endif
}
#endif
