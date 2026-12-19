#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Instrument header

/// The web's `InstrumentHeader` at medium size (``InstrumentSectionHeader``): a 48 pt icon
/// and a bold title3 name drawn above the card it titles, never inside it. The icon is
/// decorative; the name is a heading.
final class UKProfileInstrumentHeader: UIView {
    private let icon: UKInstrumentIconView
    private let label: UKLabel

    /// Creates the header.
    ///
    /// - Parameter instrument: Chart whose icon and name to draw.
    init(_ instrument: Instrument) {
        icon = UKInstrumentIconView(instrument, size: 48, hidesFromAccessibility: true)
        label = UKLabel(instrument.label, style: .title3, weight: .bold).asHeader()
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let row = UIStackView(arrangedSubviews: [icon, label])
        row.axis = .horizontal
        row.spacing = 12
        row.alignment = .center
        ukPin(row, insets: UIEdgeInsets(top: 0, left: 4, bottom: 0, right: 4))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Updates the existing header's chart art and title without changing its constraints or identity.
    ///
    /// - Parameter instrument: Chart whose icon and name should be drawn.
    func setInstrument(_ instrument: Instrument) {
        icon.setInstrument(instrument)
        label.text = instrument.label
        setNeedsLayout()
    }
}

// MARK: - Percentile pill

/// The web's `PercentilePill` (``PercentilePill``): "Top N%" in a small rounded pill, a gold
/// outline for the top 5%, a sheared gold outline for the top 1%, else a subtle fill.
final class UKPercentilePillView: UIView {
    private let topPercent: Int
    private let fill = CAShapeLayer()
    private let outline = CAShapeLayer()
    private let label: UKLabel
    private var labelLeading: NSLayoutConstraint!
    private var labelTrailing: NSLayoutConstraint!

    /// Creates the pill.
    ///
    /// - Parameter topPercent: The band's upper bound.
    init(topPercent: Int) {
        self.topPercent = topPercent
        let isTopOne = topPercent <= 1
        let isGold = topPercent <= 5
        let font = UKFont.font(.subheadline, weight: isGold ? .bold : .semibold, monospacedDigit: true, italic: isTopOne)
        label = UKLabel("Top \(topPercent)%", style: .subheadline, color: isGold ? BrandUIColors.gold : BrandUIColors.textPrimary, lines: 1, alignment: .center)
        label.font = font
        // The web pill never wraps; a wrapping label first laid out narrow keeps that width
        // and breaks "Top 10%" inside the 76 pt minimum.
        label.setContentCompressionResistancePriority(.defaultHigh + 10, for: .horizontal)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        layer.addSublayer(fill)
        layer.addSublayer(outline)
        fill.fillColor = isGold ? UIColor.clear.cgColor : UIColor.white.withAlphaComponent(0.1).cgColor
        outline.fillColor = UIColor.clear.cgColor
        outline.strokeColor = isGold ? BrandUIColors.goldStroke.cgColor : nil
        outline.lineWidth = isGold ? 2 : 0
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        labelLeading = label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8)
        labelTrailing = label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8)
        NSLayoutConstraint.activate([
            labelLeading, labelTrailing,
            label.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
        ])
        widthAnchor.constraint(greaterThanOrEqualToConstant: 76).isActive = true
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let horizontalInset = Self.horizontalInset(
            height: bounds.height, skewed: topPercent <= 1
        )
        labelLeading.constant = horizontalInset
        labelTrailing.constant = -horizontalInset
        let path = Self.path(in: bounds, skewed: topPercent <= 1)
        fill.frame = bounds
        fill.path = path.cgPath
        outline.frame = bounds
        outline.path = GoldSkewBadgeShape(skewed: topPercent <= 1)
            .inset(by: outline.lineWidth / 2)
            .path(in: bounds)
            .cgPath
    }

    /// The badge outline (``GoldSkewBadgeShape``): 8 pt corners, optionally sheared -8 degrees,
    /// inset horizontally before shearing so it still fits the rect.
    ///
    /// - Parameters:
    ///   - rect: The pill's bounds.
    ///   - skewed: Apply the shear.
    /// - Returns: The outline.
    static func path(in rect: CGRect, skewed: Bool) -> UIBezierPath {
        UIBezierPath(
            cgPath: GoldSkewBadgeShape(skewed: skewed).path(in: rect).cgPath
        )
    }

    /// Horizontal room reserved beside the one-line label.
    ///
    /// - Parameters:
    ///   - height: Rendered or intrinsic pill height.
    ///   - skewed: Whether the top-1% shear is active.
    /// - Returns: Symmetric inset that clears the slanted outline.
    static func horizontalInset(height: CGFloat, skewed: Bool) -> CGFloat {
        let extra = skewed
            ? ceil(tan(8 * CGFloat.pi / 180) * max(0, height))
            : 0
        return 8 + extra
    }

    override var intrinsicContentSize: CGSize {
        let labelSize = label.intrinsicContentSize
        let height = bounds.height > 0 ? bounds.height : labelSize.height + 6
        return CGSize(
            width: max(
                76,
                labelSize.width + 2 * Self.horizontalInset(
                    height: height, skewed: topPercent <= 1
                )
            ),
            height: labelSize.height + 6
        )
    }
}

// MARK: - Percentile table card

/// Measured parts of one production percentile table, used to fit a whole-row prefix.
struct PercentileTableHeights: Equatable {
    let header: CGFloat
    let separator: CGFloat
    let rows: [CGFloat]
    let chrome: CGFloat
}

/// One instrument's percentile table on its own card (``PlayerPercentileTableCard``): a
/// "Percentile | Songs" header, then one row per non-empty "Top N%" band. A row opens Songs
/// filtered to that band when the page allows the link; otherwise it is plain.
final class UKPlayerPercentileTableCardView: UIView {
    private let instrument: Instrument
    private let linkFilter: (PlayerStatLink?) -> PlayerStatLink?
    private var linkState: ((PlayerStatLink?) -> TileLinkState)?
    private let onSelect: (PlayerStatLink) -> Void
    private let card = UKCardView(cornerRadius: 16)
    private let stack = UIStackView()
    private var buckets: [PlayerPercentileBucket]
    private var renderedRows: [PlayerPercentileRowState]?
    private var headerView: UIView?
    private var separators: [UIView] = []
    private var rowViews: [UIView] = []
    private var visibleRowCount: Int?
    /// Optional guide-only identifier root; nil leaves production IDs unchanged.
    var identifierPrefix: String? {
        didSet { applyIdentifiers() }
    }

    /// Creates the card.
    ///
    /// - Parameters:
    ///   - buckets: The non-empty bands, best first.
    ///   - instrument: Chart.
    ///   - linkFilter: The page's rule for which links may be drawn.
    ///   - onSelect: Follows a tapped row's link.
    init(
        buckets: [PlayerPercentileBucket], instrument: Instrument,
        linkFilter: @escaping (PlayerStatLink?) -> PlayerStatLink?, onSelect: @escaping (PlayerStatLink) -> Void,
        linkState: ((PlayerStatLink?) -> TileLinkState)? = nil
    ) {
        self.buckets = buckets
        self.instrument = instrument
        self.linkFilter = linkFilter
        self.linkState = linkState
        self.onSelect = onSelect
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        card.embed(stack)
        ukPin(card)
        ukContain(identifier: "fst.player.percentiles.\(instrument.rawValue)", label: "\(instrument.label) Percentiles")
        isHidden = buckets.isEmpty
        rebuild()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Re-evaluates which rows link (the page's selection or identity changed).
    func refreshLinks() {
        guard let renderedRows else { rebuild(); return }
        for (index, row) in renderedRows.enumerated() where index < rowViews.count {
            let gate = linkState?(row.link).hint
            let control = rowViews[index] as? UIControl
            control?.isEnabled = gate == nil
            control?.isUserInteractionEnabled = row.link != nil && gate == nil
            control?.accessibilityTraits = row.link == nil ? [] : gate == nil ? .button : [.button, .notEnabled]
            control?.accessibilityHint = gate ?? (row.link == nil ? nil : "Shows these songs in Songs")
            if let chevron = control?.subviews.compactMap({ $0 as? UIStackView }).first?.arrangedSubviews.last as? UIImageView {
                let motion = UKInPlaceRefresh.motion(for: nil, isUserInteracting: false, reason: .backgroundSync, hasLoadedContent: true)
                if case let .animated(value) = motion {
                    UIView.animate(withDuration: value.crossfadeDuration) { chevron.alpha = gate == nil ? 1 : 0 }
                } else {
                    chevron.alpha = gate == nil ? 1 : 0
                }
            }
        }
    }

    /// Updates the mounted table while retaining its card.
    func update(_ buckets: [PlayerPercentileBucket]) {
        guard self.buckets != buckets else { return }
        self.buckets = buckets
        isHidden = buckets.isEmpty
        rebuild()
    }

    /// Limits the card to a measured best-first row prefix without rebuilding row views.
    ///
    /// - Parameter count: Visible rows, or nil to restore the production table.
    func setVisibleRowCount(_ count: Int?) {
        visibleRowCount = count.map { min(max(0, $0), rowViews.count) }
        applyVisibility()
    }

    /// Measures every table part at the required width.
    ///
    /// - Parameter width: Card width in points.
    /// - Returns: Header, one separator, each row and measured card chrome.
    func fittingHeights(width: CGFloat) -> PercentileTableHeights {
        let size = CGSize(width: max(1, width), height: UIView.layoutFittingCompressedSize.height)
        func height(of view: UIView) -> CGFloat {
            let scale = max(1, view.traitCollection.displayScale)
            return ceil(view.systemLayoutSizeFitting(
                size, withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            ).height * scale) / scale
        }
        return PercentileTableHeights(
            header: headerView.map(height) ?? 0,
            separator: separators.first.map(height) ?? 1,
            rows: rowViews.map(height),
            chrome: 0
        )
    }

    private func rebuild() {
        let rows = PlayerPercentileTableRows.resolve(
            buckets: buckets, instrument: instrument, linkFilter: linkFilter
        )
        guard rows != renderedRows else {
            applyVisibility()
            applyIdentifiers()
            return
        }
        renderedRows = rows
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        headerView = nil
        separators.removeAll()
        rowViews.removeAll()
        guard !rows.isEmpty else { return }
        let header = header()
        headerView = header
        stack.addArrangedSubview(header)
        for state in rows {
            let separator = UKHairlineView()
            let band = row(state.bucket, link: state.link)
            separators.append(separator)
            rowViews.append(band)
            stack.addArrangedSubview(separator)
            stack.addArrangedSubview(band)
        }
        applyVisibility()
        applyIdentifiers()
        refreshLinks()
    }

    private func header() -> UIView {
        let title = UKLabel("Percentile".uppercased(), style: .caption1, weight: .semibold)
        let songs = UKLabel("Songs".uppercased(), style: .caption1, weight: .semibold)
        let row = UIStackView(arrangedSubviews: [title, UIView(), songs])
        row.axis = .horizontal
        row.spacing = 8
        let holder = UIView()
        holder.ukPin(row, insets: UIEdgeInsets(top: 10, left: 16, bottom: 10, right: 16))
        holder.isAccessibilityElement = false
        holder.accessibilityElementsHidden = true
        return holder
    }

    private func row(_ bucket: PlayerPercentileBucket, link: PlayerStatLink?) -> UIView {
        let control = UIControl()
        control.translatesAutoresizingMaskIntoConstraints = false
        let pill = UKPercentilePillView(topPercent: bucket.topPercent)
        let count = UKLabel(bucket.count.formatted(), style: .body, weight: .semibold, monospacedDigit: true, lines: 0)
        var arranged: [UIView] = [pill, UIView(), count]
        if link != nil {
            let chevron = UIImageView(image: UIImage(systemName: "chevron.forward"))
            chevron.tintColor = BrandUIColors.textMuted
            chevron.preferredSymbolConfiguration = UIImage.SymbolConfiguration(font: UKFont.font(.footnote, weight: .semibold))
            chevron.setContentHuggingPriority(.required, for: .horizontal)
            arranged.append(chevron)
        }
        let content = UIStackView(arrangedSubviews: arranged)
        content.axis = .horizontal
        content.spacing = 10
        content.alignment = .center
        content.isUserInteractionEnabled = false
        control.ukPin(content, insets: UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16))
        control.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        control.isAccessibilityElement = true
        control.accessibilityLabel = Self.label(bucket)
        control.accessibilityValue = "\(bucket.count.formatted()) \(bucket.count == 1 ? "song" : "songs")"
        control.accessibilityIdentifier = "fst.player.percentile-row.\(instrument.rawValue).\(bucket.topPercent)"
        if let link {
            control.accessibilityHint = "Shows these songs in Songs"
            control.accessibilityTraits = .button
            control.addAction(UIAction { [onSelect] _ in onSelect(link) }, for: .touchUpInside)
            control.addAction(UIAction { [weak control] _ in control?.backgroundColor = UIColor.white.withAlphaComponent(0.06) }, for: .touchDown)
            control.addAction(UIAction { [weak control] _ in control?.backgroundColor = nil }, for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        } else {
            control.isUserInteractionEnabled = false
        }
        return control
    }

    /// "Top N%", the web's `PercentilePill` text.
    ///
    /// - Parameter bucket: One non-empty band.
    /// - Returns: Row and VoiceOver label.
    static func label(_ bucket: PlayerPercentileBucket) -> String { PlayerPercentileTableCard.label(bucket) }

    private func applyVisibility() {
        let count = visibleRowCount ?? rowViews.count
        for index in rowViews.indices {
            let hidden = index >= count
            rowViews[index].isHidden = hidden
            separators[index].isHidden = hidden
        }
    }

    private func applyIdentifiers() {
        guard !rowViews.isEmpty else { return }
        if let identifierPrefix {
            accessibilityIdentifier = "\(identifierPrefix).card"
            headerView?.accessibilityIdentifier = "\(identifierPrefix).header"
            for (index, row) in rowViews.enumerated() {
                row.accessibilityIdentifier = "\(identifierPrefix).row.\(index)"
            }
        } else {
            accessibilityIdentifier = "fst.player.percentiles.\(instrument.rawValue)"
            headerView?.accessibilityIdentifier = nil
            for (index, row) in rowViews.enumerated() {
                row.accessibilityIdentifier =
                    "fst.player.percentile-row.\(instrument.rawValue).\(buckets[index].topPercent)"
            }
        }
    }
}

// MARK: - Instrument stats card

/// One played instrument's stat tiles plus three global-rank tiles (``InstrumentStatsCard``).
///
/// The page normally reads the ranking before it shows anything, so the tiles open final;
/// on Retry the rank tiles become placeholders while the read is in flight. A failed read
/// keeps the grid's shape (em dashes) and adds an inline retry line.
final class UKInstrumentStatsCardView: UIView, UKWidthDependent {
    private let session: FestivalSession
    private let accountId: String
    private let instrument: Instrument
    private var baseTiles: [StatTile]
    private var expectedPublicationId: Int?
    private var linkFilter: (PlayerStatLink?) -> PlayerStatLink?
    private var linkState: ((PlayerStatLink?) -> TileLinkState)?
    private let grid: UKStatGridView
    private let failure = UIStackView()
    private let failureLabel = UKLabel(style: .caption1, lines: 0)
    private let staleHolder = UIStackView()
    private var staleDisclosureView: UKFreshnessDisclosureView?
    private var renderedStaleDisclosure: (message: String, symbol: String)?
    private let stack = UIStackView()
    private var phase: InstrumentStatsCard.Phase
    private var loadTask: Task<Void, Never>?

    /// Creates the card.
    ///
    /// - Parameters:
    ///   - session: Shared app session.
    ///   - accountId: Viewed account.
    ///   - instrument: Played, Settings-visible chart.
    ///   - tiles: Profile tiles before the rank tiles.
    ///   - preloaded: The page's finished ranking read.
    ///   - expectedPublicationId: Profile publication to check ranking provenance against, if known.
    ///   - linkFilter: The page's rule for drawable links.
    ///   - layoutProvider: The window layout.
    ///   - onSelect: Follows a tapped tile's link.
    init(
        session: FestivalSession, accountId: String, instrument: Instrument, tiles: [StatTile],
        preloaded: InstrumentStatsCard.Phase?, expectedPublicationId: Int? = nil,
        linkFilter: @escaping (PlayerStatLink?) -> PlayerStatLink?,
        layoutProvider: @escaping () -> DeviceLayout, onSelect: @escaping (PlayerStatLink) -> Void,
        linkState: ((PlayerStatLink?) -> TileLinkState)? = nil
    ) {
        self.session = session
        self.accountId = accountId
        self.instrument = instrument
        self.baseTiles = tiles
        self.expectedPublicationId = expectedPublicationId
        self.linkFilter = linkFilter
        self.linkState = linkState
        phase = preloaded ?? .loading
        let initial = Self.gated(tiles + PlayerProfileTiles.rank(preloaded ?? .loading, instrument: instrument, link: linkFilter), using: linkState)
        grid = UKStatGridView(tiles: initial, scope: instrument.rawValue, layoutProvider: layoutProvider)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        grid.onSelect = onSelect
        staleHolder.axis = .vertical
        staleHolder.isHidden = true
        failure.axis = .horizontal
        failure.spacing = 8
        failure.alignment = .center
        failure.addArrangedSubview(failureLabel)
        failure.addArrangedSubview(UKProfileRetryButton { [weak self] in self?.reload() })
        failure.isHidden = true
        stack.axis = .vertical
        stack.spacing = 8
        stack.addArrangedSubview(grid)
        stack.addArrangedSubview(staleHolder)
        stack.addArrangedSubview(UKProfileInset(failure, horizontal: 4))
        ukPin(stack)
        refresh()
        if case .loading = phase { reload() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { loadTask?.cancel() }

    func prepare(width: CGFloat) { grid.prepare(width: width) }

    /// Re-evaluates the tiles' links and values (selection or identity changed).
    ///
    /// - Parameters:
    ///   - tiles: New profile tiles, when they changed.
    ///   - linkFilter: New link rule, when it changed.
    func update(tiles: [StatTile]? = nil, rank: InstrumentStatsCard.Phase? = nil,
                expectedPublicationId: Int?? = nil,
                linkFilter: ((PlayerStatLink?) -> PlayerStatLink?)? = nil,
                linkState: ((PlayerStatLink?) -> TileLinkState)? = nil) {
        if let tiles { baseTiles = tiles }
        if let rank { phase = rank }
        if let expectedPublicationId { self.expectedPublicationId = expectedPublicationId }
        if let linkFilter { self.linkFilter = linkFilter }
        if let linkState { self.linkState = linkState }
        refresh()
    }

    private static func gated(_ tiles: [StatTile], using state: ((PlayerStatLink?) -> TileLinkState)?) -> [StatTile] {
        guard let state else { return tiles }
        return PlayerProfileTiles.gate(tiles, using: state)
    }

    private func refresh() {
        grid.setTiles(Self.gated(baseTiles + PlayerProfileTiles.rank(phase, instrument: instrument, link: linkFilter), using: linkState))
        let id = PlayerProfileTiles.rankPhaseIdentifier(phase)
        grid.ukContain(identifier: "fst.player.global-rank.\(instrument.rawValue).\(id)")
        if let disclosure = phase.provenance?.disclosure {
            let changed = renderedStaleDisclosure?.message != disclosure.message
                || renderedStaleDisclosure?.symbol != disclosure.symbol
            if changed || staleDisclosureView == nil {
                staleDisclosureView?.removeFromSuperview()
                let view = UKFreshnessDisclosureView(message: disclosure.message, symbol: disclosure.symbol)
                view.accessibilityIdentifier = "fst.player.global-rank.\(instrument.rawValue).stale"
                staleDisclosureView = view
                renderedStaleDisclosure = disclosure
                staleHolder.addArrangedSubview(view)
            }
            staleHolder.isHidden = false
        } else {
            staleDisclosureView?.removeFromSuperview()
            staleDisclosureView = nil
            renderedStaleDisclosure = nil
            staleHolder.isHidden = true
        }
        if case let .failed(message) = phase {
            failureLabel.text = "Global rank unavailable: \(message)"
            failure.isHidden = false
            failure.superview?.ukContain(identifier: "fst.player.global-rank.\(instrument.rawValue).error")
        } else {
            failure.isHidden = true
            failure.superview?.accessibilityIdentifier = nil
            failure.superview?.accessibilityContainerType = .none
        }
    }

    /// Read the pure per-instrument rankings-board row, never player-stats.
    private func reload() {
        loadTask?.cancel()
        phase = .loading
        refresh()
        loadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let payload = try await self.session.playerInstrumentRanking(instrument: self.instrument, accountId: self.accountId)
                try Task.checkCancellation()
                self.phase = ProfileExtrasLoader.rankPhase(
                    .success(payload), expectedPublicationId: self.expectedPublicationId
                ) ?? .unranked()
            } catch is CancellationError {
                return
            } catch let error as URLError where error.code == .cancelled {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self.phase = .failed(error.localizedDescription)
            }
            self.refresh()
        }
    }
}
#endif
