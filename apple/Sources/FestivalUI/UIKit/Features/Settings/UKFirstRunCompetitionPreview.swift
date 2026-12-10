#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

/// Read-only Rank By, Compete Hub and Rivals illustrations over the shared sample data.
@MainActor
final class UKFirstRunCompetitionPreview: UIView {
    private enum Mode {
        case metrics, hub, groups(Int)
    }

    private let mode: Mode
    private let stack = UIStackView()
    private var metricTop: NSLayoutConstraint?
    private var above: FirstRunWindowRotation<FirstRunDemoPool.RivalEntry>
    private var below: FirstRunWindowRotation<FirstRunDemoPool.RivalEntry>
    private var rivalSlots: [UIView] = []
    private var metricIcons: [UIImageView] = []
    private var tick = 0
    private var active = false
    private var playback: Task<Void, Never>?
    private var animator: UIViewPropertyAnimator?
    private var animatedViews: [UIView] = []
    private var accessibilityObserver: UKAccessibilityObserver?
    private nonisolated(unsafe) var sceneObservers: [NSObjectProtocol] = []

    /// Headers and rows that enter using the guide's 80 ms ranking cascade.
    private(set) var entranceItems: [UIView] = []

    /// - Parameter slideID: The registered lesson ID, or an unrelated lesson to skip.
    init?(slideID: String) {
        switch slideID {
        case "leaderboards-experimental-metrics": mode = .metrics
        case "compete-hub": mode = .hub
        case "compete-rivals": mode = .groups(2)
        default: return nil
        }
        let count = if case let .groups(visible) = mode { visible } else { 2 }
        above = FirstRunWindowRotation(pool: FirstRunDemoPool.rivalsAbove, count: count)
        below = FirstRunWindowRotation(pool: FirstRunDemoPool.rivalsBelow, count: count)
        super.init(frame: .zero)
        clipsToBounds = true
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let center = stack.centerYAnchor.constraint(equalTo: centerYAnchor)
        center.priority = .defaultLow
        let top = stack.topAnchor.constraint(greaterThanOrEqualTo: topAnchor)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor), center,
        ])
        if case .metrics = mode { metricTop = top } else { top.isActive = true }
        switch mode {
        case .metrics: makeMetrics()
        case .hub: renderHub()
        case .groups: makeGroups(stagger: true)
        }
        accessibilityObserver = UKAccessibilityObserver { [weak self] in self?.refreshPlayback() }
        let centerObserver = NotificationCenter.default
        sceneObservers = [UIScene.didActivateNotification, UIScene.willDeactivateNotification].map { name in
            centerObserver.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let scene = note.object as? UIScene else { return }
                let sceneID = ObjectIdentifier(scene)
                MainActor.assumeIsolated {
                    guard let self, let scene = self.window?.windowScene, ObjectIdentifier(scene) == sceneID else { return }
                    self.refreshPlayback(sceneActive: name == UIScene.didActivateNotification)
                }
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        sceneObservers.forEach(NotificationCenter.default.removeObserver)
        playback?.cancel()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        refreshPlayback()
    }

    /// - Parameter active: Whether this illustration is on the current slide.
    func setActive(_ active: Bool) {
        self.active = active
        refreshPlayback()
    }

    /// Keep Rank By's first choice visible in compact and accessibility-size previews.
    ///
    /// - Parameter compact: Whether the slide uses its short, scrolling layout.
    func setCompact(_ compact: Bool) {
        if let metricTop, metricTop.isActive != compact { metricTop.isActive = compact }
    }

    private func makeMetrics() {
        let metrics = FirstRunLeaderboardsExperimentalMetricsDemo.metrics
        let choices = UIStackView(arrangedSubviews: [UKLabel("Rank By", style: .caption1, weight: .semibold)])
        choices.axis = .vertical
        choices.spacing = 10
        for (title, description) in metrics {
            let icon = UIImageView()
            icon.preferredSymbolConfiguration = .init(font: UKFont.font(.body))
            icon.setContentHuggingPriority(.required, for: .horizontal)
            metricIcons.append(icon)
            let column = UIStackView(arrangedSubviews: [
                UKLabel(title, style: .body),
                UKLabel(description, style: .caption2, color: BrandUIColors.textMuted),
            ])
            column.axis = .vertical
            column.spacing = 1
            let row = UIStackView(arrangedSubviews: [icon, column])
            row.alignment = .center
            row.spacing = 8
            choices.addArrangedSubview(row)
        }
        let card = UKCardView(cornerRadius: 16)
        let inset = UIEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        card.contentView.ukPin(choices, insets: inset)
        stack.addArrangedSubview(card)
        updateMetric()
    }

    private func updateMetric() {
        for (index, icon) in metricIcons.enumerated() {
            let selected = index == tick % metricIcons.count
            icon.image = UIImage(systemName: selected ? "largecircle.fill.circle" : "circle")
            icon.tintColor = selected ? BrandUIColors.accentBlue : BrandUIColors.textMuted
        }
    }

    private func renderHub() {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        rivalSlots.removeAll()
        if tick.isMultiple(of: 2) {
            let rows = Array(FirstRunDemoPool.rankings.prefix(4)) + [FirstRunDemoPool.rankingNeighborhood[3]]
            let card = UKGroupSectionView(rows: .flush(separatorInset: UKLeaderboardMetrics.horizontalPadding))
            card.setRows(UKFirstRunRankingsPreview.rankingRows(rows))
            stack.addArrangedSubview(card)
        } else {
            makeGroups(stagger: false)
        }
    }

    private func makeGroups(stagger: Bool) {
        for (title, entries, direction) in [("Above You", above.rows, RivalDirection.above), ("Below You", below.rows, .below)] {
            let heading = UKLabel(title, style: .subheadline, weight: .bold)
            let (group, slots) = Self.makeRivalCard(count: entries.count)
            for (slot, rival) in zip(slots, entries) { Self.setRival(rival, direction: direction, in: slot) }
            stack.addArrangedSubview(heading)
            stack.addArrangedSubview(group)
            rivalSlots += slots
            if stagger { entranceItems += [heading] + slots }
        }
    }

    private static func makeRivalCard(count: Int) -> (UKGroupSectionView, [UIView]) {
        let card = UKGroupSectionView(rows: .flush(separatorInset: 16))
        let slots = (0..<count).map { _ in UIView() }
        card.setRows(slots.map { UKGroupSectionView.paddedRow($0) })
        return (card, slots)
    }

    private static func setRival(_ rival: FirstRunDemoPool.RivalEntry, direction: RivalDirection, in slot: UIView) {
        slot.subviews.forEach { $0.removeFromSuperview() }
        slot.ukPin(UKRivalRowView(
            displayName: rival.displayName, behindCount: rival.behindCount, aheadCount: rival.aheadCount,
            direction: direction, identifier: ""
        ))
    }

    private func refreshPlayback(sceneActive: Bool? = nil) {
        let visible = active && (sceneActive ?? (window?.windowScene?.activationState == .foregroundActive))
        let runs = FirstRunDemoTickerPolicy.runs(
            active: visible, enabled: true, constrained: false,
            reduceMotion: UKAccessibility.reduceMotion, stillBackground: DebugAnimationOverride.stillBackground
        )
        if runs, playback == nil {
            playback = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: FirstRunDemoTiming.swapInterval) } catch { return }
                    guard let self else { return }
                    await self.advance()
                }
            }
        } else if !runs, let playback {
            playback.cancel()
            self.playback = nil
            if animator?.state == .active { animator?.stopAnimation(true) }
            animator = nil
            for view in animatedViews {
                view.alpha = 1
                view.transform = .identity
            }
            animatedViews.removeAll()
        }
    }

    private func advance() async {
        switch mode {
        case .metrics:
            tick += 1
            updateMetric()
        case .hub:
            await swap([stack], drop: 6) {
                tick += 1
                renderHub()
            }
        case let .groups(count):
            let top = tick.isMultiple(of: 2)
            let range = top ? 0..<count : count..<(2 * count)
            let slots = Array(rivalSlots[range])
            await swap(slots, drop: 4) {
                tick += 1
                if top { above.advance() } else { below.advance() }
                for (slot, rival) in zip(slots, top ? above.rows : below.rows) {
                    Self.setRival(rival, direction: top ? .above : .below, in: slot)
                }
            }
        }
    }

    private func swap(_ views: [UIView], drop: CGFloat, update: () -> Void) async {
        animatedViews = views
        fade(views, alpha: 0, y: drop)
        do { try await Task.sleep(for: FirstRunDemoTiming.fade) } catch { return }
        guard !Task.isCancelled else { return }
        update()
        fade(views, alpha: 1, y: 0)
    }

    private func fade(_ views: [UIView], alpha: CGFloat, y: CGFloat) {
        let curve = UICubicTimingParameters(controlPoint1: CGPoint(x: 0.25, y: 0.1), controlPoint2: CGPoint(x: 0.25, y: 1))
        let animator = UIViewPropertyAnimator(duration: FirstRunDemoTiming.fadeSeconds, timingParameters: curve)
        animator.addAnimations {
            for view in views {
                view.alpha = alpha
                view.transform = CGAffineTransform(translationX: 0, y: y)
            }
        }
        self.animator = animator
        animator.startAnimation()
    }
}
#endif
