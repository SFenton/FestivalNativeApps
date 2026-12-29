#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Pulse border

/// The Item Shop pulse on a row's border (``ShopRowPulseBorder``): a 2 pt border whose
/// opacity follows the shared 2 s clock, played by the render server; still under Reduce
/// Motion, an inactive scene or the UI-test still override.
final class UKRowPulseBorderView: UIView {
    private enum Style: Equatable {
        case production
        case guide(origin: CFTimeInterval, peak: Double)
    }

    private let border = CALayer()
    private var color: UIColor?
    private var radius: CGFloat = 12
    private var allowsMotion = true
    private var style = Style.production

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        border.cornerCurve = .continuous
        border.borderWidth = 2
        layer.addSublayer(border)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Sets the tone and whether the owning surface permits motion.
    func configure(tone: ShopStatusTone?, cornerRadius: CGFloat, allowsMotion: Bool = true) {
        configure(
            color: tone.map(Self.color), cornerRadius: cornerRadius,
            guideOrigin: nil, guidePeak: ShopRowPulseBorder.peak, allowsMotion: allowsMotion
        )
    }

    /// Sets a pulse colour while preserving the canonical outset geometry.
    ///
    /// Supplying `guideOrigin` opts into the guide's one-epoch, CSS ease-in-out
    /// keyframes. Production callers omit it and keep the shared Songs/Shop clock.
    ///
    /// - Parameters:
    ///   - color: Border colour, or nil to hide the pulse.
    ///   - cornerRadius: Radius of the owning row.
    ///   - guideOrigin: Shared guide-group Core Animation epoch; nil uses production timing.
    ///   - guidePeak: Peak guide opacity in `0...1`.
    ///   - allowsMotion: Whether the scene and accessibility policy permit animation.
    func configure(
        color: UIColor?, cornerRadius: CGFloat = 12,
        guideOrigin: CFTimeInterval? = nil, guidePeak: Double = ShopRowPulseBorder.peak,
        allowsMotion: Bool = true
    ) {
        let peak = min(1, max(0, guidePeak))
        let nextStyle = guideOrigin.map { Style.guide(origin: $0, peak: peak) } ?? .production
        guard color != self.color || cornerRadius != radius || allowsMotion != self.allowsMotion
            || nextStyle != style else { return }
        self.color = color
        radius = cornerRadius
        self.allowsMotion = allowsMotion
        style = nextStyle
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        border.borderColor = color?.cgColor
        CATransaction.commit()
        setNeedsLayout()
        replan()
    }

    /// The pulse's border colour for a tone.
    static func color(_ tone: ShopStatusTone) -> UIColor {
        switch tone {
        case .inShop: BrandUIColors.diffPillEasy
        case .new: BrandUIColors.gold
        case .leaving: UIColor(red: 239 / 255, green: 68 / 255, blue: 68 / 255, alpha: 1)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let next = bounds.insetBy(dx: -1, dy: -1)
        guard border.frame != next || border.cornerRadius != radius + 1 else { return }
        #if DEBUG
        let measurement = UIKitLayoutCostProbe.begin(.songPulseLayout)
        defer { UIKitLayoutCostProbe.end(measurement) }
        #endif
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        border.frame = next
        border.cornerRadius = radius + 1
        CATransaction.commit()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        replan()
    }

    private func replan() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        border.removeAnimation(forKey: "pulse")
        let running = allowsMotion && window != nil && !UKAccessibility.reduceMotion && !DebugAnimationOverride.stillBackground
            && window?.windowScene?.activationState == .foregroundActive
        guard color != nil, running else {
            border.opacity = Float(currentPeak)
            CATransaction.commit()
            return
        }
        if case let .guide(origin, peak) = style {
            let animation = CAKeyframeAnimation(keyPath: "opacity")
            animation.values = [0, peak, 0].map { NSNumber(value: $0) }
            animation.keyTimes = FirstRunDemoTiming.guidePulseKeyTimes.map(NSNumber.init(value:))
            let ease = CAMediaTimingFunction(controlPoints: 0.42, 0, 0.58, 1)
            animation.timingFunctions = [ease, ease]
            animation.duration = FirstRunDemoTiming.guidePulseSeconds
            animation.repeatCount = .infinity
            animation.isRemovedOnCompletion = false
            animation.fillMode = .both
            animation.beginTime = origin
            animation.preferredFrameRateRange = CAFrameRateRange(
                minimum: 10, maximum: ShopPulseClock.framesPerSecond,
                preferred: ShopPulseClock.framesPerSecond
            )
            border.opacity = 0
            border.add(animation, forKey: "pulse")
            CATransaction.commit()
            return
        }
        let values = ShopPulseClock.keyframes(period: ShopRowPulseBorder.period) { ShopRowPulseBorder.opacity(at: $0, animating: true) }
        border.opacity = Float(values[0])
        let animation = CAKeyframeAnimation(keyPath: "opacity")
        animation.values = values.map { NSNumber(value: $0) }
        animation.calculationMode = .discrete
        animation.duration = ShopRowPulseBorder.period
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        animation.beginTime = DecorationFrameClock.beginTime(
            CACurrentMediaTime() - ShopPulseClock.elapsed(period: ShopRowPulseBorder.period, at: Date())
        )
        let fps = ShopPulseClock.framesPerSecond
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: fps, preferred: fps)
        border.add(animation, forKey: "pulse")
        CATransaction.commit()
    }

    private var currentPeak: Double {
        if case let .guide(_, peak) = style { return peak }
        return ShopRowPulseBorder.peak
    }
}

// MARK: - Cell

/// One Songs row (or Item Shop row): the shared material card with ``UKSongRowView`` in it.
final class UKSongRowCell: UICollectionViewCell, UKBindingKeyed {
    static let reuseIdentifier = "UKSongRowCell"

    struct BindingKey: Equatable {
        struct SessionState: Equatable {
            let session: ObjectIdentifier
            let selectedPlayer: SelectedPlayerIdentity?
            let selectedBand: SelectedBandIdentity?
            let playerScores: [Instrument: PlayerScore]?
            let playerScoresCurrent: Bool
            let playerLoadState: SelectedPlayerLoadState
            let bandScore: BandSongPerformanceEntry?
            let bandScoresCurrent: Bool
            let bandLoadState: SelectedPlayerLoadState
            let allowsSymbolMotion: Bool
        }

        let song: Song
        let instrument: Instrument?
        let highContrast: Bool
        let shopHighlight: ShopHighlight?
        let inShop: Bool
        let profileChart: Instrument?
        let metadata: SongMetadataVisibility
        let fieldOrder: [MetadataField]
        let invalidScoreLeeway: Double?
        let overThresholdCharts: Set<Instrument>
        let showInstrumentIcons: Bool
        let visibleInstruments: Set<Instrument>
        let currentSeason: Int?
        let shopOffer: SongRowShopOffer?
        let allowsProfilePanel: Bool
        let profilePanelFoldBand: HingeBand?
        let allowsArtwork: Bool
        let showsProfile: Bool
        let sessionState: SessionState
        let width: CGFloat
        let traits: UKRenderedTraitInputs

        @MainActor
        init(_ input: UKSongRowInput, width: CGFloat, traits: UITraitCollection) {
            song = input.song
            instrument = input.instrument
            highContrast = input.highContrast
            shopHighlight = input.shopHighlight
            inShop = input.inShop
            profileChart = input.profileChart
            metadata = input.metadata
            fieldOrder = input.fieldOrder
            invalidScoreLeeway = input.invalidScoreLeeway
            overThresholdCharts = input.overThresholdCharts
            showInstrumentIcons = input.showInstrumentIcons
            visibleInstruments = input.visibleInstruments
            currentSeason = input.currentSeason
            shopOffer = input.shopOffer
            allowsProfilePanel = input.allowsProfilePanel
            profilePanelFoldBand = input.profilePanelFoldBand
            allowsArtwork = input.allowsArtwork
            showsProfile = input.showsProfile
            #if DEBUG
            let allowsSymbolMotion = !UKAccessibility.reduceMotion && !DebugAnimationOverride.stillBackground
            #else
            let allowsSymbolMotion = !UKAccessibility.reduceMotion
            #endif
            sessionState = SessionState(
                session: ObjectIdentifier(input.session),
                selectedPlayer: input.session.selectedPlayer,
                selectedBand: input.session.selectedBand,
                playerScores: input.session.selectedPlayerScores[input.song.songId],
                playerScoresCurrent: input.session.hasCurrentPlayerScores(
                    forCatalogue: input.catalogueObservation
                ),
                playerLoadState: input.session.playerLoadState,
                bandScore: input.session.selectedBandScores[input.song.songId],
                bandScoresCurrent: input.session.hasCurrentBandScores(
                    forCatalogue: input.catalogueObservation
                ),
                bandLoadState: input.session.bandLoadState,
                allowsSymbolMotion: allowsSymbolMotion
            )
            self.width = width
            self.traits = UKRenderedTraitInputs(traits)
        }
    }

    let card = UKCardView(cornerRadius: 12)
    let row = UKSongRowView()
    private var pulse: UKRowPulseBorderView?
    private let contrastRim = UIView()
    private var fontRefresh: UKFontRefresh?
    private var songId = ""
    var ukLastBindingKey: BindingKey?
    var ukLastBindingIdentity: AnyHashable?
    private let rowProxy = UKRowAccessibilityView()
    private var childProxies: [UKRowAccessibilityView] = []
    private let invalidButton = UIButton(type: .custom)
    private var invalidWarning: InvalidScoreWarning?
    private lazy var edgeFade = UKPinnedHeaderEdgeFade(maskedView: contentView)
    nonisolated(unsafe) private var voiceOver: NSObjectProtocol?
    /// Opens the song (tap, VoiceOver activate).
    var onOpen: (() -> Void)?
    /// Shows the invalid-score explanation for the warning.
    var onInvalidScore: ((InvalidScoreWarning) -> Void)?

    /// Item Shop list rows: the official bag action over the row's bag slot, or (at accessibility
    /// sizes) a full-width link under the card.
    struct ShopLink {
        var label: String
        var identifier: String
        var action: () -> Void
        /// Under the card instead of over the bag slot.
        var below: Bool
    }

    var shopLink: ShopLink? {
        didSet {
            let placementChanged = oldValue?.identifier != shopLink?.identifier
                || oldValue?.below != shopLink?.below
            if placementChanged { configureShopLink() }
            refreshShopLinkAccessibility()
        }
    }
    /// Overrides the row element's identifier (`fst.shop.song.<id>` for a navigable Shop row).
    var rowIdentifierOverride: String? {
        didSet {
            if rowIdentifierOverride != oldValue { refreshRowAccessibility() }
        }
    }
    /// Whether the row opens something (a Shop offer without a catalogue match does not).
    var rowOpens = true {
        didSet {
            if rowOpens != oldValue { refreshRowAccessibility() }
        }
    }
    private var bagButton: UIButton?
    private var linkButton: UIButton?
    private static let linkHeight: CGFloat = 44
    private static let linkGap: CGFloat = 4
    /// Height reserved outside the card for an AX Shop link.
    static let shopLinkBelowHeight = linkHeight + linkGap

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        card.translatesAutoresizingMaskIntoConstraints = true
        contentView.addSubview(card)
        card.contentView.addSubview(row)
        // The drawn row is decoration: the proxy stops beside the card are what is exposed.
        card.accessibilityElementsHidden = true
        contrastRim.layer.cornerRadius = 12
        contrastRim.layer.cornerCurve = .continuous
        contrastRim.layer.borderWidth = 2
        contrastRim.layer.borderColor = BrandUIColors.textPrimary.cgColor
        contrastRim.isUserInteractionEnabled = false
        contrastRim.isHidden = true
        card.addSubview(contrastRim)
        contentView.addSubview(rowProxy)
        invalidButton.isHidden = true
        invalidButton.addAction(UIAction { [weak self] _ in
            if let warning = self?.invalidWarning { self?.onInvalidScore?(warning) }
        }, for: .touchUpInside)
        contentView.addSubview(invalidButton)
        isAccessibilityElement = false
        accessibilityElementsHidden = false
        fontRefresh = UKFontRefresh(self) { [weak self] in self?.refreshFonts() }
        voiceOver = NotificationCenter.default.addObserver(
            forName: UIAccessibility.voiceOverStatusDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.rebuildAccessibility() } }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { if let voiceOver { NotificationCenter.default.removeObserver(voiceOver) } }

    /// The section spoken with the card when two sections share its line, where reading
    /// order alone (both titles, then both cards) doesn't say which title it belongs to.
    var sectionName: String? {
        didSet { if sectionName != oldValue { refreshRowAccessibility() } }
    }

    // MARK: Configure

    /// Fills the cell.
    ///
    /// - Parameters:
    ///   - input: The row's inputs.
    ///   - width: The cell's width.
    func configure(_ input: UKSongRowInput, width: CGFloat, traits: UITraitCollection? = nil) {
        let key = BindingKey(input, width: width, traits: traits ?? traitCollection)
        songId = input.song.songId
        let priorKey = ukLastBindingKey
        let change = ukBindingChange(key: key, identity: songId)
        if change == .initial || change == .rebind || priorKey != key && change != .update {
            #if DEBUG
            let measurement = UIKitLayoutCostProbe.begin(.songCellConfigure)
            defer { UIKitLayoutCostProbe.end(measurement) }
            #endif
            row.configure(input, width: width, traits: traits)
        } else {
            if change == .update, priorKey != key, UKInPlaceRefresh.isReconcilingInPlace {
                let motion = InPlaceRefreshMotion.resolve(reason: .backgroundSync, hasLoadedContent: true,
                    reduceMotion: UKAccessibility.reduceMotion, stillBackground: DebugAnimationOverride.stillBackground,
                    keepFades: DebugAnimationOverride.keepFades, fadeInEnabled: UKFadeIn.isEnabled)
                if let value = row.mutableValues.first(where: { !$0.isHidden }) {
                    UKInPlaceValueUpdater.crossfade(value, motion: motion) {
                        self.row.configure(input, width: width, traits: traits)
                    }
                } else {
                    row.configure(input, width: width, traits: traits)
                }
            } else {
                if priorKey == key { row.refreshArtwork(input: input) }
                else { row.configure(input, width: width, traits: traits) }
            }
        }
        let tone: ShopStatusTone?
        if let offer = input.shopOffer { tone = offer.pulseTone } else { tone = input.inShop ? ShopStatusTone(highlight: input.shopHighlight) : nil }
        if let tone {
            let pulse = pulse ?? {
                let view = UKRowPulseBorderView()
                card.addSubview(view)
                self.pulse = view
                return view
            }()
            pulse.configure(tone: tone, cornerRadius: 12)
            pulse.isHidden = false
            contrastRim.isHidden = true
        } else {
            pulse?.configure(tone: nil, cornerRadius: 12)
            pulse?.isHidden = true
            contrastRim.isHidden = !input.highContrast
        }
        setNeedsLayout()
        rebuildAccessibility()
    }

    override func prepareForReuse() {
        pulse?.configure(tone: nil, cornerRadius: 12)
        pulse?.isHidden = true
        super.prepareForReuse()
        onOpen = nil
        onInvalidScore = nil
        shopLink = nil
        rowIdentifierOverride = nil
        rowOpens = true
        sectionName = nil
        updateSectionFade(frame: .zero, edge: nil, visibleTop: 0, fadeDepth: 0)
    }

    private func configureShopLink() {
        if let link = shopLink {
            if link.below && linkButton == nil {
                let button = makeShopButton()
                var config = UIButton.Configuration.plain()
                config.title = "Open Official Item Shop"
                config.image = UIImage(systemName: "bag")
                config.imagePadding = 6
                config.baseForegroundColor = BrandUIColors.textPrimary
                config.background.backgroundColor = BrandUIColors.cardBackground
                config.background.cornerRadius = 12
                config.titleTextAttributesTransformer = UKFont.titleTransformer(.body)
                button.configuration = config
                button.contentHorizontalAlignment = .leading
                button.titleLabel?.adjustsFontForContentSizeCategory = true
                linkButton = button
            } else if !link.below && bagButton == nil {
                let button = makeShopButton()
                button.setImage(UIImage(systemName: "bag"), for: .normal)
                button.setPreferredSymbolConfiguration(UIImage.SymbolConfiguration(font: UKFont.font(.body)), forImageIn: .normal)
                button.tintColor = BrandUIColors.textPrimary
                bagButton = button
            }
        }
        bagButton?.isHidden = shopLink == nil || shopLink?.below == true
        linkButton?.isHidden = shopLink?.below != true
        setNeedsLayout()
    }

    private func makeShopButton() -> UIButton {
        let button = UIButton(type: .system)
        button.addAction(UIAction { [weak self] _ in self?.shopLink?.action() }, for: .touchUpInside)
        contentView.addSubview(button)
        return button
    }

    private func refreshFonts() {
        if let bagButton {
            bagButton.setPreferredSymbolConfiguration(
                UIImage.SymbolConfiguration(font: UKFont.font(.body)), forImageIn: .normal
            )
        }
        if let linkButton, var configuration = linkButton.configuration {
            configuration.titleTextAttributesTransformer = UKFont.titleTransformer(.body)
            linkButton.configuration = configuration
            linkButton.titleLabel?.adjustsFontForContentSizeCategory = true
        }
    }

    // MARK: Layout

    override func preferredLayoutAttributesFitting(_ layoutAttributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        #if DEBUG
        let measurement = UIKitLayoutCostProbe.begin(.songCellPreferredHeight)
        defer { UIKitLayoutCostProbe.end(measurement) }
        #endif
        let attributes = layoutAttributes.copy() as! UICollectionViewLayoutAttributes
        let below = shopLink?.below == true ? Self.shopLinkBelowHeight : 0
        attributes.size.height = row.height(forWidth: layoutAttributes.size.width) + below
        #if DEBUG
        if abs(attributes.size.height - layoutAttributes.size.height) < 0.5 {
            UIKitLayoutCostProbe.record(.songPreferredHeightMatch)
        }
        #endif
        return attributes
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        edgeFade.layout()
        let below = shopLink?.below == true ? Self.shopLinkBelowHeight : 0
        card.frame = CGRect(x: 0, y: 0, width: contentView.bounds.width, height: contentView.bounds.height - below)
        row.frame = card.bounds
        row.layoutIfNeeded()
        if let slot = row.bagSlotFrame, shopLink?.below != true {
            let center = row.convert(CGPoint(x: slot.midX, y: slot.midY), to: contentView)
            bagButton?.frame = CGRect(x: center.x - 22, y: center.y - 22, width: 44, height: 44)
        }
        if below > 0 {
            linkButton?.frame = CGRect(x: 0, y: card.frame.maxY + Self.linkGap, width: contentView.bounds.width, height: Self.linkHeight)
        }
        contrastRim.frame = card.bounds
        if pulse?.isHidden == false, pulse?.frame != card.bounds {
            pulse?.frame = card.bounds
        }
        rebuildAccessibility()
    }

    /// Applies the shared pinned-heading fade to this row without masking the native
    /// supplementary header itself.
    func updateSectionFade(frame: CGRect, edge: CGFloat?, visibleTop: CGFloat, fadeDepth: CGFloat) {
        guard let edge else {
            edgeFade.updateRow(top: 0, edge: nil, depth: 0)
            accessibilityElementsHidden = false
            return
        }
        edgeFade.updateRow(top: frame.minY, edge: edge, depth: fadeDepth)
        accessibilityElementsHidden = PinnedHeaderEdgeFade.hiddenInCut(
            rowTop: frame.minY, rowHeight: frame.height, edge: edge, visibleTop: visibleTop
        )
    }

    #if DEBUG
    /// Number of Core Animation writes issued by the row fade.
    var debugSectionFadeLayerWriteCount: Int { edgeFade.debugLayerWriteCount }
    /// Number of complete accessibility-tree rebuilds.
    private(set) var debugAccessibilityRebuildCount = 0
    #endif

    // MARK: Accessibility

    /// Rebuilds the row's stops: the combined button, its children while VoiceOver is off (so
    /// XCUI and assistive tools that are not VoiceOver can address them), then the invalid-score
    /// button and the profile cards.
    private func rebuildAccessibility() {
        guard row.input != nil else { return }
        #if DEBUG
        debugAccessibilityRebuildCount += 1
        #endif
        let voiceOver = UIAccessibility.isVoiceOverRunning
        refreshRowAccessibility()
        var specs: [(String, String, CGRect, UIAccessibilityTraits)] = []
        if !voiceOver {
            for child in row.childElements(songId: songId) {
                specs.append((child.id, child.label, row.convert(child.frame, to: contentView), child.traits))
            }
        }
        for card in row.panelCards {
            specs.append(("fst.songs.profile-panel.\(songId).\(card.id)", card.label, row.convert(card.frame, to: contentView), .staticText))
        }
        while childProxies.count < specs.count {
            let proxy = UKRowAccessibilityView()
            contentView.addSubview(proxy)
            childProxies.append(proxy)
        }
        for (index, proxy) in childProxies.enumerated() {
            if index < specs.count {
                proxy.isHidden = false
                proxy.set(identifier: specs[index].0, label: specs[index].1, traits: specs[index].3, frame: specs[index].2)
            } else {
                proxy.isHidden = true
                proxy.isAccessibilityElement = false
            }
        }
        invalidWarning = row.invalidWarning
        if let glyph = row.invalidGlyphFrame {
            let center = row.convert(CGPoint(x: glyph.midX, y: glyph.midY), to: contentView)
            invalidButton.frame = CGRect(x: center.x - 22, y: center.y - 22, width: 44, height: 44)
            invalidButton.isHidden = false
            invalidButton.isAccessibilityElement = true
            invalidButton.accessibilityIdentifier = "fst.songs.invalid-score.\(songId)"
            invalidButton.accessibilityLabel = InvalidScoreWarning.accessibilityLabel
            invalidButton.accessibilityHint = "Explains the filtered score"
            invalidButton.accessibilityTraits = .button
        } else {
            invalidButton.isHidden = true
            invalidButton.isAccessibilityElement = false
        }
        refreshShopLinkAccessibility()
    }

    private func refreshRowAccessibility() {
        guard row.input != nil else { return }
        rowProxy.set(
            identifier: rowIdentifierOverride ?? (row.input?.shopOffer == nil ? "fst.songs.row.\(songId)" : "fst.shop.row.\(songId)"),
            label: row.spokenParts.joined(separator: ", "), traits: rowOpens ? .button : .staticText, frame: card.frame
        )
        rowProxy.accessibilityValue = sectionName
        rowProxy.onActivate = { [weak self] in self?.onOpen?() }
    }

    private func refreshShopLinkAccessibility() {
        guard row.input != nil else { return }
        if let link = shopLink, let button = link.below ? linkButton : bagButton {
            button.isAccessibilityElement = true
            button.accessibilityIdentifier = link.identifier
            button.accessibilityLabel = link.label
            button.accessibilityTraits = .link
        }
    }

    // MARK: Taps

    /// Tap targets: the card opens the song except over the invalid-score glyph.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        super.point(inside: point, with: event)
    }

}
#endif
