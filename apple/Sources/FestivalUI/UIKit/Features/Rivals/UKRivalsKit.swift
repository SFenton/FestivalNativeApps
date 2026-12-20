#if os(iOS)
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import Observation
import UIKit

// MARK: - Visible instruments

/// The Settings-visible charts in the source's stable nine-instrument order, as
/// ``VisibleInstrumentsReader`` lists them for the SwiftUI Rivals and Compete pages.
@MainActor
enum UKRivalsInstruments {
    /// Saved-visible charts in the source order.
    ///
    /// - Returns: The instruments whose `fst.settings.show*` switch is on.
    static func visible() -> [Instrument] {
        let order: [Instrument] = [
            .lead, .bass, .drums, .vocals, .proLead, .proBass, .karaoke, .proCymbals, .proDrums,
        ]
        let visible = UKSettings.visibleInstruments()
        return order.filter(visible.contains)
    }
}

// MARK: - Hub load

/// Every input that changes the Rivals hub's initial page.
struct UKRivalsHubLoadKey: Hashable, Sendable {
    let instruments: [Instrument]
    let accountId: String?

    let rankBy: RivalRankMetric

    /// Creates a key from the selected account, publication and current controls.
    ///
    /// - Parameters:
    ///   - instruments: The Settings-visible charts in page order.
    ///   - rankBy: The Leaderboard Rivals metric in effect.
    ///   - session: The shared session that supplies the account and publication.
    @MainActor
    init(instruments: [Instrument], rankBy: RivalRankMetric, session: FestivalSession) {
        self.instruments = instruments
        self.rankBy = rankBy
        accountId = session.selectedPlayer?.accountId

    }
}

/// Loads the Rivals hub behind one page gate while retaining independent card failures.
///
/// Song requests are shared by Common Rivals and each instrument card; the model never
/// refetches an instrument solely to build Common Rivals. A scoped Retry restarts only the
/// failed read(s) behind that card.
@MainActor
@Observable
final class UKRivalsHubModel {
    private enum ReadID: Hashable {
        case song(Instrument)
        case combo(String)
        case leaderboard(Instrument)
    }

    private enum Read: Sendable {
        case song(Instrument, Result<RivalsListResponse, any Error>)
        case combo(String, Result<RivalsListResponse, any Error>)
        case leaderboard(Instrument, Result<LeaderboardRivalsListResponse, any Error>)
    }

    /// The key the state belongs to.
    private(set) var key: UKRivalsHubLoadKey?
    /// Shared-song rivals for each visible instrument.
    private(set) var songs: [Instrument: RivalsLoadState<RivalsListResponse>] = [:]
    /// The optional cross-instrument rivals list.
    private(set) var combo: RivalsLoadState<RivalsListResponse>?
    /// Global-leaderboard neighbors for each visible instrument.
    private(set) var leaderboards: [Instrument: RivalsLoadState<LeaderboardRivalsListResponse>] = [:]
    @ObservationIgnored private var reappearance = ReappearanceLoadGate<UKRivalsHubLoadKey>()
    @ObservationIgnored private var inFlight: [ReadID: Int] = [:]
    @ObservationIgnored private var refreshGeneration = 0

    /// Whether the page gate still waits for eligible reads to settle.
    ///
    /// - Parameter key: The requested page inputs.
    /// - Returns: `true` until every eligible song, combo and leaderboard read answers.
    func isLoading(for key: UKRivalsHubLoadKey) -> Bool {
        guard self.key == key else { return !key.instruments.isEmpty }
        for instrument in key.instruments {
            if !settled(songs[instrument]) || !settled(leaderboards[instrument]) { return true }
        }
        if RivalCombo.deriveScope(visible: key.instruments) != nil, !settled(combo) { return true }
        return false
    }

    /// Common Rivals derived from the same instrument reads the instrument cards use.
    ///
    /// - Parameter key: The current page inputs.
    /// - Returns: A shared common-list state, or `nil` with fewer than two visible charts.
    func commonState(
        for key: UKRivalsHubLoadKey
    ) -> RivalsLoadState<(above: [RivalSummary], below: [RivalSummary])>? {
        guard key.instruments.count >= 2 else { return nil }
        var responses: [RivalsListResponse] = []
        for instrument in key.instruments {
            switch songs[instrument] {
            case let .failed(issue):
                return .failed(issue)
            case let .loaded(response):
                responses.append(response)
            case .loading, nil:
                return .loading
            }
        }
        return .loaded(RivalCommonRivals.intersect(responses))
    }

    /// Reads everything the key still needs.
    ///
    /// - Parameters:
    ///   - key: The requested page inputs.
    ///   - session: The session used for the existing Rivals endpoints.
    func load(_ key: UKRivalsHubLoadKey, session: FestivalSession) async {
        guard reappearance.needsLoad(for: key) else { return }
        if self.key != key {
            self.key = key
            refreshGeneration += 1
            songs = [:]
            combo = nil
            leaderboards = [:]
            inFlight = [:]
        }
        let generation = refreshGeneration
        let reads = eligibleReads(for: key).filter { inFlight[$0] == nil && !isLoaded($0) }
        await read(reads, key: key, session: session)
        if self.key == key, self.refreshGeneration == generation, isComplete(for: key) { reappearance.markLoaded(key) }
    }

    /// Retries only Common Rivals' failed underlying instrument reads.
    func retryCommon(_ key: UKRivalsHubLoadKey, session: FestivalSession) async {
        let reads = key.instruments.compactMap { instrument -> ReadID? in
            isLoaded(.song(instrument)) ? nil : .song(instrument)
        }
        await read(reads, key: key, session: session)
    }

    /// Retries one shared-song instrument card.
    func retrySong(_ instrument: Instrument, key: UKRivalsHubLoadKey, session: FestivalSession) async {
        await read([.song(instrument)], key: key, session: session)
    }

    /// Retries the optional cross-instrument card.
    func retryCombo(_ key: UKRivalsHubLoadKey, session: FestivalSession) async {
        guard let scope = RivalCombo.deriveScope(visible: key.instruments) else { return }
        await read([.combo(scope.token)], key: key, session: session)
    }

    /// Retries one global-leaderboard card.
    func retryLeaderboard(_ instrument: Instrument, key: UKRivalsHubLoadKey, session: FestivalSession) async {
        await read([.leaderboard(instrument)], key: key, session: session)
    }

    /// Refreshes eligible mounted cards without hiding their last coherent values.
    func refreshInPlace(_ key: UKRivalsHubLoadKey, session: FestivalSession) async {
        guard self.key == key else { return }
        refreshGeneration += 1
        let generation = refreshGeneration
        inFlight = [:]
        let reads = eligibleReads(for: key)
        guard !reads.isEmpty else { return }
        for read in reads { inFlight[read] = generation }
        await withTaskGroup(of: Read.self) { group in
            for read in reads {
                switch read {
                case let .song(instrument):
                    group.addTask {
                        do { return .song(instrument, .success(try await session.rivalsList(instrument: instrument))) }
                        catch { return .song(instrument, .failure(error)) }
                    }
                case let .combo(token):
                    group.addTask {
                        do { return .combo(token, .success(try await session.rivalsComboList(token: token))) }
                        catch { return .combo(token, .failure(error)) }
                    }
                case let .leaderboard(instrument):
                    group.addTask {
                        do {
                            return .leaderboard(
                                instrument,
                                .success(try await session.leaderboardRivals(instrument: instrument, rankBy: key.rankBy))
                            )
                        } catch {
                            return .leaderboard(instrument, .failure(error))
                        }
                    }
                }
            }
            for await result in group {
                clearInFlight(result, generation: generation)
                guard self.key == key && self.refreshGeneration == generation else { continue }
                switch result {
                case let .song(instrument, .success(response)): songs[instrument] = .loaded(response)
                case let .combo(_, .success(response)): combo = .loaded(response)
                case let .leaderboard(instrument, .success(response)): leaderboards[instrument] = .loaded(response)
                case let .song(instrument, .failure(error)):
                    if !isLoaded(.song(instrument)) {
                        songs[instrument] = Self.isCancellation(error) ? nil : .failed(ServiceIssue(error))
                    }
                case let .combo(_, .failure(error)):
                    if case .loaded = combo { break }
                    combo = Self.isCancellation(error) ? nil : .failed(ServiceIssue(error))
                case let .leaderboard(instrument, .failure(error)):
                    if !isLoaded(.leaderboard(instrument)) {
                        leaderboards[instrument] = Self.isCancellation(error) ? nil : .failed(ServiceIssue(error))
                    }
                }
            }
        }
        if self.key == key, self.refreshGeneration == generation, isComplete(for: key) {
            reappearance.markLoaded(key)
        }
    }

    private func eligibleReads(for key: UKRivalsHubLoadKey) -> [ReadID] {
        var reads: [ReadID] = []
        for instrument in key.instruments {
            reads.append(.song(instrument))
            reads.append(.leaderboard(instrument))
        }
        if let scope = RivalCombo.deriveScope(visible: key.instruments) {
            reads.append(.combo(scope.token))
        }
        return reads
    }

    private func read(_ requested: [ReadID], key: UKRivalsHubLoadKey, session: FestivalSession) async {
        guard self.key == key else { return }
        let generation = refreshGeneration
        var reads: [ReadID] = []
        for read in requested where !reads.contains(read) && inFlight[read] == nil && isEligible(read, for: key) {
            reads.append(read)
        }
        guard !reads.isEmpty else { return }
        for read in reads {
            inFlight[read] = generation
            switch read {
            case let .song(instrument): songs[instrument] = .loading
            case .combo: combo = .loading
            case let .leaderboard(instrument): leaderboards[instrument] = .loading
            }
        }
        await withTaskGroup(of: Read.self) { group in
            for read in reads {
                switch read {
                case let .song(instrument):
                    group.addTask {
                        do { return .song(instrument, .success(try await session.rivalsList(instrument: instrument))) }
                        catch { return .song(instrument, .failure(error)) }
                    }
                case let .combo(token):
                    group.addTask {
                        do { return .combo(token, .success(try await session.rivalsComboList(token: token))) }
                        catch { return .combo(token, .failure(error)) }
                    }
                case let .leaderboard(instrument):
                    group.addTask {
                        do {
                            return .leaderboard(
                                instrument,
                                .success(try await session.leaderboardRivals(instrument: instrument, rankBy: key.rankBy))
                            )
                        } catch {
                            return .leaderboard(instrument, .failure(error))
                        }
                    }
                }
            }
            for await result in group {
                if self.key == key && self.refreshGeneration == generation {
                    apply(result, generation: generation)
                } else {
                    clearInFlight(result, generation: generation)
                }
            }
        }
        if self.key == key, self.refreshGeneration == generation, isComplete(for: key) {
            reappearance.markLoaded(key)
        }
    }

    private func clearInFlight(_ read: Read, generation: Int) {
        let id: ReadID = switch read {
        case let .song(instrument, _): .song(instrument)
        case let .combo(token, _): .combo(token)
        case let .leaderboard(instrument, _): .leaderboard(instrument)
        }
        if inFlight[id] == generation { inFlight.removeValue(forKey: id) }
    }

    private func apply(_ read: Read, generation: Int) {
        clearInFlight(read, generation: generation)
        switch read {
        case let .song(instrument, result):
            switch result {
            case let .success(response): songs[instrument] = .loaded(response)
            case let .failure(error) where Self.isCancellation(error): songs[instrument] = nil
            case let .failure(error): songs[instrument] = .failed(ServiceIssue(error))
            }
        case let .combo(_, result):
            switch result {
            case let .success(response): combo = .loaded(response)
            case let .failure(error) where Self.isCancellation(error): combo = nil
            case let .failure(error): combo = .failed(ServiceIssue(error))
            }
        case let .leaderboard(instrument, result):
            switch result {
            case let .success(response): leaderboards[instrument] = .loaded(response)
            case let .failure(error) where Self.isCancellation(error): leaderboards[instrument] = nil
            case let .failure(error): leaderboards[instrument] = .failed(ServiceIssue(error))
            }
        }
    }

    private func settled<Value>(_ state: RivalsLoadState<Value>?) -> Bool {
        switch state {
        case .loaded, .failed: true
        case .loading, nil: false
        }
    }

    private func isComplete(for key: UKRivalsHubLoadKey) -> Bool {
        for instrument in key.instruments {
            guard isLoaded(.song(instrument)), isLoaded(.leaderboard(instrument)) else { return false }
        }
        if let scope = RivalCombo.deriveScope(visible: key.instruments) {
            guard isLoaded(.combo(scope.token)) else { return false }
        }
        return true
    }

    private func isLoaded(_ read: ReadID) -> Bool {
        switch read {
        case let .song(instrument):
            if case .loaded = songs[instrument] { true } else { false }
        case .combo:
            if case .loaded = combo { true } else { false }
        case let .leaderboard(instrument):
            if case .loaded = leaderboards[instrument] { true } else { false }
        }
    }

    private func isEligible(_ read: ReadID, for key: UKRivalsHubLoadKey) -> Bool {
        switch read {
        case let .song(instrument), let .leaderboard(instrument):
            key.instruments.contains(instrument)
        case let .combo(token):
            RivalCombo.deriveScope(visible: key.instruments)?.token == token
        }
    }

    private static func isCancellation(_ error: any Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        return false
    }
}

// MARK: - Prominent button

/// The filled capsule button of the empty states (`festivalProminentButton`): white on the
/// readable accent blue, or the dark page colour on white under Increase Contrast, 44 pt
/// tall at least.
final class UKProminentButton: UIButton {
    private let title: String
    private var observer: UKAccessibilityObserver?

    /// Creates the button.
    ///
    /// - Parameters:
    ///   - title: Title Case label.
    ///   - identifier: Accessibility identifier.
    ///   - onTap: Called when pressed.
    init(title: String, identifier: String? = nil, onTap: @escaping () -> Void) {
        self.title = title
        super.init(frame: .zero)
        accessibilityIdentifier = identifier
        translatesAutoresizingMaskIntoConstraints = false
        addAction(UIAction { _ in onTap() }, for: .primaryActionTriggered)
        heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        apply()
        observer = UKAccessibilityObserver { [weak self] in self?.apply() }
        registerForTraitChanges([UITraitAccessibilityContrast.self]) { (self: UKProminentButton, _) in self.apply() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func apply() {
        let colors = UKAccentText.prominentColors(
            increasedContrast: UKAccessibility.moreContrast || UKAccessibility.systemIncreasedContrast(traitCollection)
        )
        var configuration = UIButton.Configuration.filled()
        configuration.cornerStyle = .capsule
        configuration.baseBackgroundColor = colors.fill
        configuration.baseForegroundColor = colors.label
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 20, bottom: 10, trailing: 20)
        var text = AttributedString(title)
        text.font = UKFont.font(.body, weight: .semibold)
        configuration.attributedTitle = text
        self.configuration = configuration
        titleLabel?.adjustsFontForContentSizeCategory = true
    }
}

// MARK: - Status pill

/// The red or green capsule every Rivals card draws its standing in (``RivalStatusPill``):
/// the text always carries the meaning, red text uses the lighter readable red.
final class UKRivalStatusPill: UIView {
    private(set) var label = UKRowLabel()

    /// Creates a pill.
    ///
    /// - Parameters:
    ///   - text: Visible label.
    ///   - tint: Status tint for the fill, stroke and (readable) text.
    ///   - singleLine: Keep the label on one line with tail ellipsis at every text size.
    init(_ text: String, tint: UIColor, singleLine: Bool = false) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        label.wrapsAtAccessibilitySizes = !singleLine
        label.tracksLayoutWidth = false
        label.text = text
        label.font = UKFont.font(
            .caption2, weight: .semibold, monospacedDigit: true
        )
        label.textColor = Self.readable(tint)
        label.translatesAutoresizingMaskIntoConstraints = false
        if singleLine {
            label.keepsVerticalSize = true
            label.setContentHuggingPriority(.defaultLow, for: .horizontal)
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.setContentHuggingPriority(.required, for: .vertical)
            setContentHuggingPriority(.required, for: .vertical)
            setContentCompressionResistancePriority(.required, for: .vertical)
        }
        addSubview(label)
        backgroundColor = tint.withAlphaComponent(0.16)
        layer.borderColor = tint.withAlphaComponent(0.4).cgColor
        layer.borderWidth = 1
        layer.cornerCurve = .continuous
        isAccessibilityElement = false
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
        ])
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Updates the pill's text and status colors in place.
    func update(text: String, tint: UIColor) {
        label.text = text
        label.textColor = Self.readable(tint)
        backgroundColor = tint.withAlphaComponent(0.16)
        layer.borderColor = tint.withAlphaComponent(0.4).cgColor
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
    }

    /// Unconstrained single-line width needed to show this pill's label without truncation.
    ///
    /// - Parameter traits: Current Dynamic Type traits.
    /// - Returns: Pill width in points including horizontal padding.
    func naturalSingleLineWidth(traits: UITraitCollection) -> CGFloat {
        Self.naturalSingleLineWidth(for: label.text ?? "", traits: traits)
    }

    /// Unconstrained single-line width needed for a pill displaying `text` under `traits`.
    ///
    /// - Parameters:
    ///   - text: Complete pill string.
    ///   - traits: Current Dynamic Type traits.
    /// - Returns: Pill width in points including horizontal padding and rounding headroom.
    static func naturalSingleLineWidth(for text: String, traits: UITraitCollection) -> CGFloat {
        var textWidth: CGFloat = 0
        traits.performAsCurrent {
            let font = UKFont.font(.caption2, weight: .semibold, monospacedDigit: true)
            textWidth = ceil((text as NSString).size(withAttributes: [.font: font]).width)
        }
        // 8 pt leading + 8 pt trailing padding + 1 pt subpixel rounding margin so UILabel
        // never truncates a string that fits at its natural width.
        return textWidth + 17
    }

    /// The readable text colour for a status tint: the lighter red for `statusRed`
    /// (``RivalStatusText/red``), else the tint.
    ///
    /// - Parameter tint: A status tint.
    /// - Returns: The text colour.
    static func readable(_ tint: UIColor) -> UIColor {
        tint == BrandUIColors.statusRed ? UIColor(red: 1.0, green: 0.45, blue: 0.45, alpha: 1) : tint
    }
}

/// Lays its arranged subviews out in one row when they fit the available width and stacked
/// one per line otherwise, re-deciding whenever the width or Dynamic Type size changes.
final class UKFittingStack: UIStackView {
    /// How the stack sizes its arranged pills.
    enum WidthMode {
        /// Keep each view at its natural width.
        case natural
        /// Give every pill the same needed width (capped at available width when stacked).
        case equal
    }

    private static let horizontalSpacing: CGFloat = 6
    private static let verticalSpacing: CGFloat = 4
    private let widthMode: WidthMode
    private var pillBenchmark: RivalPillWidthBenchmark?
    private let contentViews: [UIView]
    private let trailingSpacer = UIView()
    private var pillWidthConstraints: [NSLayoutConstraint] = []
    private var settledWidth: CGFloat = 0

    /// Updates the shared equal-width pill benchmark in place.
    func updateBenchmark(_ benchmark: RivalPillWidthBenchmark?) {
        pillBenchmark = benchmark
        settledWidth = 0
        setNeedsLayout()
    }

    /// Creates a width-fitting stack.
    ///
    /// - Parameters:
    ///   - views: Views to fit into one row or stack.
    ///   - widthMode: Natural widths or equal fitted pill widths.
    ///   - pillBenchmark: Optional cross-row/cross-card sample benchmark for `.equal` mode.
    init(
        arrangedSubviews views: [UIView],
        widthMode: WidthMode = .natural,
        pillBenchmark: RivalPillWidthBenchmark? = nil
    ) {
        self.widthMode = widthMode
        self.pillBenchmark = pillBenchmark
        self.contentViews = views
        super.init(frame: .zero)
        for view in views { addArrangedSubview(view) }
        if widthMode == .equal {
            trailingSpacer.isUserInteractionEnabled = false
            trailingSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
            trailingSpacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            addArrangedSubview(trailingSpacer)
            if let last = views.last {
                setCustomSpacing(0, after: last)
            }
            pillWidthConstraints = views.map { view in
                let constraint = view.widthAnchor.constraint(equalToConstant: 0)
                constraint.priority = UILayoutPriority(999)
                return constraint
            }
        }
        registerForTraitChanges(
            [UITraitPreferredContentSizeCategory.self]
        ) { (stack: UKFittingStack, _) in
            stack.settledWidth = 0
            stack.setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        let width = bounds.width
        if width > 0, abs(width - settledWidth) > 0.25 {
            settledWidth = width
            switch widthMode {
            case .equal:
                applyEqualLayout(for: width)
            case .natural:
                applyNaturalLayout(for: width)
            }
        }
        super.layoutSubviews()
    }

    private func applyEqualLayout(for width: CGFloat) {
        guard !contentViews.isEmpty else { return }
        let ownMax = contentViews.map { view -> CGFloat in
            if let pill = view as? UKRivalStatusPill {
                return pill.naturalSingleLineWidth(traits: traitCollection)
            }
            return ceil(view.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width)
        }.max() ?? 0
        let benchmarkMax: CGFloat
        if let pillBenchmark {
            benchmarkMax = max(
                UKRivalStatusPill.naturalSingleLineWidth(for: pillBenchmark.playerSample, traits: traitCollection),
                UKRivalStatusPill.naturalSingleLineWidth(for: pillBenchmark.rivalSample, traits: traitCollection)
            )
        } else {
            benchmarkMax = 0
        }
        let needed = max(ownMax, benchmarkMax)
        let gaps = Self.horizontalSpacing * CGFloat(max(0, contentViews.count - 1))
        let fitsOneRow = (CGFloat(contentViews.count) * needed + gaps) <= width + 0.5
        let wantedAxis: NSLayoutConstraint.Axis = fitsOneRow ? .horizontal : .vertical
        let wantedPillWidth = fitsOneRow ? needed : min(needed, width)
        let wantedAlignment: UIStackView.Alignment = fitsOneRow ? .center : .leading
        let wantedSpacing = fitsOneRow ? Self.horizontalSpacing : Self.verticalSpacing
        let axisChanged = axis != wantedAxis
        let widthChanged = pillWidthConstraints.contains {
            !$0.isActive || abs($0.constant - wantedPillWidth) > 0.25
        }
        if axisChanged || distribution != .fill || alignment != wantedAlignment
            || self.spacing != wantedSpacing || trailingSpacer.isHidden != !fitsOneRow
            || widthChanged
        {
            axis = wantedAxis
            distribution = .fill
            alignment = wantedAlignment
            self.spacing = wantedSpacing
            trailingSpacer.isHidden = !fitsOneRow
            if let last = contentViews.last {
                setCustomSpacing(0, after: last)
            }
            for constraint in pillWidthConstraints {
                constraint.constant = wantedPillWidth
                constraint.isActive = true
            }
            if axisChanged {
                invalidateIntrinsicContentSize()
                notifyAncestorsForAxisChange()
            }
        }
    }

    private func applyNaturalLayout(for width: CGFloat) {
        let natural = contentViews.map {
            $0.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width
        }
        let spacing = Self.horizontalSpacing * CGFloat(max(0, natural.count - 1))
        let needed = natural.reduce(0, +) + spacing
        let wanted: NSLayoutConstraint.Axis = needed <= width ? .horizontal : .vertical
        let wantedAlignment: UIStackView.Alignment = wanted == .horizontal ? .leading : .fill
        if wanted != axis || distribution != .fill || alignment != wantedAlignment {
            axis = wanted
            distribution = .fill
            alignment = wantedAlignment
            self.spacing = wanted == .horizontal ? Self.horizontalSpacing : Self.verticalSpacing
            notifyAncestorsForAxisChange()
        }
    }

    private func notifyAncestorsForAxisChange() {
        // Ancestors that size from fitting heights (frame-laid group cards) measured
        // the old axis; ask them to measure again.
        var ancestor = superview
        while let view = ancestor {
            view.setNeedsLayout()
            ancestor = view.superview
        }
    }
}

// MARK: - Rival row (hub, All Rivals)

/// One rival in a hub or All Rivals card (``RivalRowContent``): a direction dot, the
/// name, the "N ahead" and "N behind" pills (stacked at accessibility sizes) and a
/// chevron. One button element with the combined label.
final class UKRivalRowView: UIControl {
    private let dot = UIView()
    private let nameLabel: UKRowLabel
    private let aheadPill: UKRivalStatusPill
    private let behindPill: UKRivalStatusPill
    private let pills = UIStackView()
    private let pillSpacer = UIView()
    private var splitObservation: UKObservation?
    private var accessTask: Task<Void, Never>?
    private var chevron: UIImageView?

    /// Called when the row is pressed.
    var onSelect: (() -> Void)?

    /// Creates a row.
    ///
    /// - Parameters:
    ///   - displayName: The rival's name, nil for "Unknown Player".
    ///   - behindCount: The wire `behindCount` (shown as the "ahead" pill).
    ///   - aheadCount: The wire `aheadCount` (shown as the "behind" pill).
    ///   - direction: Whether the rival is above or below the player.
    ///   - identifier: Accessibility identifier.
    init(displayName: String?, behindCount: Int, aheadCount: Int, direction: RivalDirection, identifier: String) {
        let copy = RivalRowCopy(name: displayName, behindCount: behindCount, aheadCount: aheadCount)
        nameLabel = UKRowLabel(copy.name, font: UKFont.font(.body, weight: .semibold))
        aheadPill = UKRivalStatusPill(copy.aheadPill, tint: BrandUIColors.statusGreen)
        behindPill = UKRivalStatusPill(copy.behindPill, tint: BrandUIColors.statusRed)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        dot.backgroundColor = direction == .below ? BrandUIColors.statusGreen : BrandUIColors.statusRed
        dot.layer.cornerRadius = 4
        dot.isUserInteractionEnabled = false
        dot.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.isUserInteractionEnabled = false
        pills.addArrangedSubview(aheadPill)
        pills.addArrangedSubview(behindPill)
        pills.addArrangedSubview(pillSpacer)
        pills.spacing = 6
        pills.alignment = .leading
        pills.isUserInteractionEnabled = false
        let column = UIStackView(arrangedSubviews: [nameLabel, pills])
        column.axis = .vertical
        column.spacing = 6
        column.alignment = .fill
        column.isUserInteractionEnabled = false
        let chevron = UIImageView(image: UIImage(systemName: "chevron.forward"))
        self.chevron = chevron
        chevron.preferredSymbolConfiguration = UIImage.SymbolConfiguration(font: UKFont.font(.caption1, weight: .semibold))
        chevron.tintColor = BrandUIColors.textMuted
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        chevron.isUserInteractionEnabled = false
        let row = UIStackView(arrangedSubviews: [dot, column, chevron])
        row.axis = .horizontal
        row.spacing = 12
        row.alignment = .center
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 8), dot.heightAnchor.constraint(equalToConstant: 8),
            row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        isAccessibilityElement = true
        accessibilityLabel = copy.accessibilityLabel
        accessibilityTraits = .button
        accessibilityIdentifier = identifier
        addAction(UIAction { [weak self] _ in self?.onSelect?() }, for: .touchUpInside)
        applyPillAxis()
        ukFlattenAccessibility()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: UKRivalRowView, _) in self.applyPillAxis() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Updates displayed rival fields in place without recreating the row view.
    func update(displayName: String?, behindCount: Int, aheadCount: Int, direction: RivalDirection) {
        let copy = RivalRowCopy(name: displayName, behindCount: behindCount, aheadCount: aheadCount)
        dot.backgroundColor = direction == .below ? BrandUIColors.statusGreen : BrandUIColors.statusRed
        nameLabel.text = copy.name
        aheadPill.label.text = copy.aheadPill
        behindPill.label.text = copy.behindPill
        accessibilityLabel = copy.accessibilityLabel
    }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.6 : 1 } }

    /// Shows the detail selection without adding another accessibility stop.
    ///
    /// - Parameters:
    ///   - route: The rival detail this row opens.
    ///   - context: The originating page's shell and section.
    func bindSelection(to route: AppRoute, in context: UKContext) {
        splitObservation = UKSplitSelection.bind(self, to: route, in: context)
    }

    /// Gates absent offline profiles without removing the mounted control.
    func refreshProfileAccess(_ accountId: String, session: FestivalSession) {
        accessTask?.cancel()
        accessTask = Task { @MainActor [weak self] in
            let allowed = await session.dataRouter.allowsProfile(accountId)
            guard let self, !Task.isCancelled else { return }
            self.isUserInteractionEnabled = allowed
            self.chevron?.alpha = allowed ? 1 : 0
            self.accessibilityTraits = allowed ? .button : [.button, .notEnabled]
            self.accessibilityHint = allowed ? nil : "Player profile is available when online."
        }
    }

    private func applyPillAxis() {
        let vertical = UKFont.isAccessibilitySize(traitCollection)
        pills.axis = vertical ? .vertical : .horizontal
        pillSpacer.isHidden = vertical
    }
}

// MARK: - Rival song row (Rival Detail, Rivalry)

/// One shared song compared between the player and a rival (``RivalSongRowContent``):
/// art above the instrument icon, the title and artist, both "#rank Name"
/// pills and the rank-delta badge. One element with the combined label; a button when the
/// song is in the catalogue.
final class UKRivalSongRowView: UIControl {
    /// Album art edge, the native song rows' 44 pt.
    static let artSize: CGFloat = 44
    /// The equal-width standing pills, exposed for hosted layout tests.
    private(set) var playerPill: UKRivalStatusPill?
    /// The rival's equal-width standing pill.
    private(set) var rivalPill: UKRivalStatusPill?
    /// The fitting container that chooses horizontal or stacked pill placement.
    private(set) var pillsStack: UKFittingStack?
    /// The fixed-width trailing rank-delta column.
    private(set) var deltaColumn: UIView?
    private let artView: UKArtworkTileView
    private var currentAlbumArt: String?
    private let leadingStack: UIStackView
    private var instrumentIconView: UKInstrumentIconView?
    private var currentInstrument: Instrument?
    private let titleLabel: UKRowLabel?
    private var artistLabel: UKRowLabel?
    private let textColumn: UIStackView
    private let deltaSymbol: UIImageView
    private let deltaMagnitude: UILabel
    private let isRedacted: Bool

    /// Called when the row is pressed (only when the song is in the catalogue).
    var onSelect: (() -> Void)?

    /// Creates a row.
    ///
    /// - Parameters:
    ///   - song: The comparison.
    ///   - albumArt: Catalogue artwork path, nil for the placeholder.
    ///   - session: Session whose caches draw the art.
    ///   - playerName: The player's display name.
    ///   - rivalName: The rival's display name.
    ///   - opensSong: Whether the row opens the song.
    ///   - redactsSongText: Replace unavailable catalogue words with real-row-size placeholders.
    ///   - pillBenchmark: Shared chip-width benchmark across sibling rows/cards, or nil for this row only.
    init(
        song: RivalSongComparison, albumArt: String?, session: FestivalSession,
        playerName: String, rivalName: String, opensSong: Bool,
        redactsSongText: Bool = false,
        pillBenchmark: RivalPillWidthBenchmark? = nil
    ) {
        let art = UKArtworkTileView(size: Self.artSize)
        artView = art
        currentAlbumArt = albumArt
        isRedacted = redactsSongText
        let leading = UIStackView(arrangedSubviews: [art])
        leadingStack = leading
        let titleView: UIView
        if redactsSongText {
            titleView = UKRivalSongTextRedaction(width: 154, height: 12)
            titleLabel = nil
        } else {
            let label = UKRowLabel(
                song.title ?? song.songId, font: UKFont.font(.body, weight: .semibold)
            )
            titleView = label
            titleLabel = label
        }
        let column = UIStackView(arrangedSubviews: [titleView])
        textColumn = column
        let symbol = UIImageView()
        let magnitude = UKLabel("", style: .caption2, weight: .semibold, color: BrandUIColors.textPrimary, lines: 1, alignment: .center)
        deltaSymbol = symbol
        deltaMagnitude = magnitude
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let standing = RivalSongStanding(rankDelta: song.rankDelta)
        art.configure(raw: albumArt, session: session)
        leading.axis = .vertical
        leading.spacing = 6
        leading.alignment = .center
        if let instrument = Instrument(rawValue: song.instrument) {
            let icon = UKInstrumentIconView(instrument, size: 22, hidesFromAccessibility: true)
            leading.addArrangedSubview(icon)
            instrumentIconView = icon
            currentInstrument = instrument
        }
        leading.widthAnchor.constraint(equalToConstant: Self.artSize).isActive = true
        column.axis = .vertical
        column.spacing = 4
        column.alignment = .fill
        if redactsSongText {
            column.addArrangedSubview(UKRivalSongTextRedaction(width: 108, height: 10))
        } else if let artist = song.artist {
            let label = UKRowLabel(artist, font: UKFont.font(.caption1))
            column.addArrangedSubview(label)
            artistLabel = label
        }
        let player = UKRivalStatusPill(
            "#\(song.userRank) \(playerName)",
            tint: Self.tint(standing, player: true),
            singleLine: true
        )
        let rival = UKRivalStatusPill(
            "#\(song.rivalRank) \(rivalName)",
            tint: Self.tint(standing, player: false),
            singleLine: true
        )
        let effectiveBenchmark = pillBenchmark ?? RivalPillWidthBenchmark(
            playerName: playerName,
            rivalName: rivalName,
            maxUserRank: song.userRank,
            maxRivalRank: song.rivalRank
        )
        let pills = UKFittingStack(
            arrangedSubviews: [player, rival],
            widthMode: .equal,
            pillBenchmark: effectiveBenchmark
        )
        pills.axis = .horizontal
        pills.distribution = .fill
        pills.spacing = 6
        pills.alignment = .center
        column.addArrangedSubview(pills)
        playerPill = player
        rivalPill = rival
        pillsStack = pills
        column.setContentHuggingPriority(.defaultLow, for: .horizontal)
        column.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let delta = Self.makeDeltaBadge(
            symbol: symbol, magnitude: magnitude, delta: song.rankDelta, traits: traitCollection
        )
        deltaColumn = delta
        let row = UIStackView(arrangedSubviews: [leading, column, delta])
        row.axis = .horizontal
        row.spacing = 12
        row.alignment = .center
        row.isUserInteractionEnabled = false
        leading.isUserInteractionEnabled = false
        column.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        // The text column claims the free width (above UKRowLabel's 250 hugging) so its labels wrap at the row's width.
        let fill = column.widthAnchor.constraint(equalTo: row.widthAnchor)
        fill.priority = .defaultLow + 1
        fill.isActive = true
        isAccessibilityElement = true
        accessibilityLabel = RivalSongRowContent.accessibilityLabel(for: song, rivalName: rivalName)
        accessibilityTraits = opensSong ? .button : .staticText
        isEnabled = opensSong
        addAction(UIAction { [weak self] _ in self?.onSelect?() }, for: .touchUpInside)
        ukFlattenAccessibility()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Updates displayed comparison fields in place without recreating the row view.
    func update(
        song: RivalSongComparison, albumArt: String?, session: FestivalSession,
        playerName: String, rivalName: String, opensSong: Bool,
        pillBenchmark: RivalPillWidthBenchmark? = nil
    ) {
        if currentAlbumArt != albumArt {
            currentAlbumArt = albumArt
            artView.configure(raw: albumArt, session: session)
        }
        let nextInstrument = Instrument(rawValue: song.instrument)
        if currentInstrument != nextInstrument {
            instrumentIconView?.removeFromSuperview()
            instrumentIconView = nil
            currentInstrument = nextInstrument
            if let nextInstrument {
                let icon = UKInstrumentIconView(nextInstrument, size: 22, hidesFromAccessibility: true)
                leadingStack.addArrangedSubview(icon)
                instrumentIconView = icon
            }
        }
        if !isRedacted {
            titleLabel?.text = song.title ?? song.songId
            if let artist = song.artist {
                if let artistLabel {
                    artistLabel.text = artist
                } else {
                    let label = UKRowLabel(artist, font: UKFont.font(.caption1))
                    let insertIndex = min(1, textColumn.arrangedSubviews.count)
                    textColumn.insertArrangedSubview(label, at: insertIndex)
                    artistLabel = label
                }
            } else if let artistLabel {
                artistLabel.removeFromSuperview()
                self.artistLabel = nil
            }
        }
        let standing = RivalSongStanding(rankDelta: song.rankDelta)
        playerPill?.update(text: "#\(song.userRank) \(playerName)", tint: Self.tint(standing, player: true))
        rivalPill?.update(text: "#\(song.rivalRank) \(rivalName)", tint: Self.tint(standing, player: false))
        let effectiveBenchmark = pillBenchmark ?? RivalPillWidthBenchmark(
            playerName: playerName,
            rivalName: rivalName,
            maxUserRank: song.userRank,
            maxRivalRank: song.rivalRank
        )
        pillsStack?.updateBenchmark(effectiveBenchmark)
        Self.applyDelta(song.rankDelta, symbol: deltaSymbol, magnitude: deltaMagnitude)
        accessibilityLabel = RivalSongRowContent.accessibilityLabel(for: song, rivalName: rivalName)
        accessibilityTraits = opensSong ? .button : .staticText
        isEnabled = opensSong
    }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.6 : 1 } }

    private static func tint(_ standing: RivalSongStanding, player: Bool) -> UIColor {
        switch (standing, player) {
        case (.playerAhead, true), (.rivalAhead, false): BrandUIColors.statusGreen
        case (.rivalAhead, true), (.playerAhead, false): BrandUIColors.statusRed
        case (.tied, _): BrandUIColors.textPrimary
        }
    }

    private static func applyDelta(_ delta: Int, symbol: UIImageView, magnitude: UILabel) {
        let color: UIColor = delta == 0 ? BrandUIColors.textPrimary : (delta > 0 ? BrandUIColors.statusGreen : BrandUIColors.statusRed)
        let readable = UKRivalStatusPill.readable(color)
        symbol.image = UIImage(systemName: delta == 0 ? "equal" : (delta > 0 ? "arrow.up" : "arrow.down"))
        symbol.tintColor = readable
        magnitude.text = "\(abs(delta))"
        magnitude.textColor = readable
    }

    private static func makeDeltaBadge(
        symbol: UIImageView, magnitude: UILabel, delta: Int, traits: UITraitCollection
    ) -> UIView {
        symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(font: UKFont.font(.caption1, weight: .bold))
        symbol.contentMode = .scaleAspectFit
        magnitude.font = Self.deltaFont(traits: traits)
        applyDelta(delta, symbol: symbol, magnitude: magnitude)
        let stack = UIStackView(arrangedSubviews: [symbol, magnitude])
        stack.axis = .vertical
        stack.alignment = .center
        stack.isUserInteractionEnabled = false
        let width = stack.widthAnchor.constraint(
            equalToConstant: Self.deltaColumnWidth(traits: traits)
        )
        width.isActive = true
        stack.registerForTraitChanges(
            [UITraitPreferredContentSizeCategory.self]
        ) { (stack: UIStackView, _) in
            width.constant = Self.deltaColumnWidth(traits: stack.traitCollection)
            magnitude.font = Self.deltaFont(traits: stack.traitCollection)
        }
        stack.setContentHuggingPriority(.required, for: .horizontal)
        stack.setContentCompressionResistancePriority(.required, for: .horizontal)
        return stack
    }

    /// Fixed benchmark width for the row's trailing delta column.
    ///
    /// - Parameter traits: Current Dynamic Type traits.
    /// - Returns: Width of the longest supported rank-delta string.
    static func deltaColumnWidth(traits: UITraitCollection) -> CGFloat {
        var width: CGFloat = 0
        traits.performAsCurrent {
            width = ("▲ 9999" as NSString).size(withAttributes: [
                .font: deltaFont(traits: traits),
            ]).width
        }
        return ceil(width)
    }

    private static func deltaFont(traits: UITraitCollection) -> UIFont {
        let base = UIFont.preferredFont(
            forTextStyle: .caption1, compatibleWith: traits
        )
        return UIFont.monospacedDigitSystemFont(
            ofSize: base.pointSize, weight: .bold
        )
    }
}

private final class UKRivalSongTextRedaction: UIView {
    init(width: CGFloat, height: CGFloat) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let bar = UIView()
        bar.backgroundColor = BrandUIColors.surfaceMuted
        bar.layer.cornerRadius = 4
        bar.layer.cornerCurve = .continuous
        bar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bar)
        let preferredWidth = bar.widthAnchor.constraint(equalToConstant: width)
        preferredWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: leadingAnchor),
            bar.topAnchor.constraint(equalTo: topAnchor),
            bar.bottomAnchor.constraint(equalTo: bottomAnchor),
            preferredWidth,
            bar.widthAnchor.constraint(lessThanOrEqualToConstant: width),
            heightAnchor.constraint(equalToConstant: max(1, height)),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

// MARK: - Instrument section header

/// The instrument icon and name drawn above the card it titles (``InstrumentSectionHeader``,
/// small size): a 36 pt icon beside a bold subheadline, or for a combo its icons in a row
/// above the label.
final class UKInstrumentSectionHeaderView: UIView {
    /// Production density for the page/card chrome above a leaderboard.
    enum Variant {
        /// Compete and Rivals' compact card header.
        case compact
        /// Leaderboards' full card header, also used by its first-run lesson.
        case leaderboard
    }

    /// Space from a leaderboard header to its grouped card.
    static let spacingToCard: CGFloat = 6

    /// Creates a header.
    ///
    /// - Parameters:
    ///   - scope: The board: one instrument or a combo.
    ///   - title: Label override, defaulting to the scope's name.
    init(scope: RankingScope, title: String? = nil, variant: Variant = .compact) {
        super.init(frame: .zero)
        configure(title: title ?? scope.label, instrument: {
            if case let .instrument(instrument) = scope { return instrument }
            return nil
        }(), combo: {
            if case let .combo(combo) = scope { return combo }
            return nil
        }(), variant: variant)
    }

    /// Creates a leaderboard card header without requiring a Compete ranking scope.
    ///
    /// - Parameters:
    ///   - title: Visible card title.
    ///   - instrument: Optional icon before the title.
    ///   - variant: Header density.
    init(title: String, instrument: Instrument?, variant: Variant = .leaderboard) {
        super.init(frame: .zero)
        configure(title: title, instrument: instrument, combo: nil, variant: variant)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func configure(
        title: String, instrument: Instrument?, combo: RankingCombo?, variant: Variant
    ) {
        translatesAutoresizingMaskIntoConstraints = false
        let leaderboard = variant == .leaderboard
        let label = UKLabel(
            title, style: leaderboard ? .title3 : .subheadline, weight: .bold
        ).asHeader()
        let content: UIView
        if let instrument {
            let row = UIStackView(arrangedSubviews: [
                UKInstrumentIconView(
                    instrument,
                    size: leaderboard ? UKFont.scaled(36, relativeTo: .title3) : 36,
                    hidesFromAccessibility: true
                ),
                label,
            ] + (leaderboard ? [UIView()] : []))
            row.axis = .horizontal
            row.spacing = leaderboard ? 10 : 8
            row.alignment = .center
            content = row
        } else if let combo {
            let column = UIStackView(arrangedSubviews: [UKInstrumentIconRow(instruments: combo.instruments, side: 36), label])
            column.axis = .vertical
            column.spacing = 2
            column.alignment = .leading
            content = column
        } else {
            let row = UIStackView(arrangedSubviews: [label, UIView()])
            row.axis = .horizontal
            row.alignment = .center
            content = row
        }
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        let inset: CGFloat = leaderboard ? 0 : 4
        let bottomInset: CGFloat = leaderboard ? 2 : 0
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            leaderboard
                ? content.trailingAnchor.constraint(equalTo: trailingAnchor)
                : content.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -inset),
            content.topAnchor.constraint(equalTo: topAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -bottomInset),
            heightAnchor.constraint(greaterThanOrEqualToConstant: leaderboard ? 36 : 0),
        ])
    }
}

// MARK: - Layout helpers

extension UIView {
    /// Makes every descendant a non-element, so a row that speaks one combined label leaves
    /// its inner labels and marquees out of the accessibility tree (and out of the audit).
    func ukFlattenAccessibility() {
        for child in subviews {
            child.isAccessibilityElement = false
            child.ukFlattenAccessibility()
        }
    }

    /// This view inside a holder with side padding, for stacking cards in a page column.
    ///
    /// - Parameter horizontal: Leading and trailing padding.
    /// - Returns: The holder.
    func ukPadded(horizontal: CGFloat = 16) -> UIView {
        UKRivalsPaddedView(self, horizontal: horizontal)
    }

    /// Pins this view to all four edges of `other`.
    ///
    /// - Parameter other: The container (or its layout guide's owner).
    func ukPin(to other: UIView) {
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: other.leadingAnchor), trailingAnchor.constraint(equalTo: other.trailingAnchor),
            topAnchor.constraint(equalTo: other.topAnchor), bottomAnchor.constraint(equalTo: other.bottomAnchor),
        ])
    }
}

/// Side-padded Rivals content whose retained card measurement includes nested rows.
private final class UKRivalsPaddedView: UIView {
    private let content: UIView
    private let horizontal: CGFloat

    init(_ content: UIView, horizontal: CGFloat) {
        self.content = content
        self.horizontal = horizontal
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: horizontal),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -horizontal),
            content.topAnchor.constraint(equalTo: topAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Fits the child at the width left inside the native Rivals row margin.
    func fittedHeight(at width: CGFloat) -> CGFloat {
        UKRivalsCardFitting.height(
            of: content, width: max(0, width - horizontal * 2)
        )
    }
}

/// Exact fitting for Rivals' retained cards and their collection-owned slot containers.
@MainActor
enum UKRivalsCardFitting {
    /// Returns the natural card height without compressing its grouped rows.
    static func height(of view: UIView, width: CGFloat) -> CGFloat {
        if let padded = view as? UKRivalsPaddedView {
            return padded.fittedHeight(at: width)
        }
        if let group = view as? UKGroupSectionView {
            return group.fittedHeight(at: width)
        }
        if let stack = view as? UIStackView, !stack.arrangedSubviews.isEmpty {
            let visible = stack.arrangedSubviews.filter { !$0.isHidden }
            let childWidths: [CGFloat]
            if stack.axis == .horizontal, visible.count > 1 {
                let available = max(
                    0, width - stack.spacing * CGFloat(visible.count - 1)
                )
                childWidths = Array(repeating: available / CGFloat(visible.count), count: visible.count)
            } else {
                childWidths = Array(repeating: width, count: visible.count)
            }
            let heights = zip(visible, childWidths).map {
                height(of: $0.0, width: $0.1)
            }
            if stack.axis == .horizontal {
                return ceil(heights.max() ?? 0)
            }
            return ceil(
                heights.reduce(0, +)
                + stack.spacing * CGFloat(max(0, visible.count - 1))
            )
        }
        if view.subviews.count == 1 {
            return height(of: view.subviews[0], width: width)
        }
        return UKSelfSizing.fittingHeight(of: view, width: width)
    }
}
#endif
