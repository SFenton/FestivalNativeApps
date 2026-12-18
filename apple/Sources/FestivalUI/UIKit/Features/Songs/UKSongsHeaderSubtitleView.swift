#if os(iOS)
import FestivalCore
import UIKit

// MARK: - Songs header subtitle

/// Stable navigation-bar container for a count or inline work status.
final class UKSongsHeaderSubtitleView: UIView {
    private let subtitleLabel = UILabel()
    private let statusRow = UIStackView()
    private let arc = UKArcView(size: .micro)
    private let statusLabel = UILabel()
    private var arcWidth: NSLayoutConstraint?

    /// Creates a subtitle view with one-line, Dynamic Type nav-bar typography.
    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = true
        accessibilityIdentifier = "fst.songs.header-subtitle"
        accessibilityTraits = .staticText

        for label in [subtitleLabel, statusLabel] {
            label.font = .preferredFont(forTextStyle: .footnote)
            label.textColor = .secondaryLabel
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 1
            label.lineBreakMode = .byTruncatingTail
            label.isAccessibilityElement = false
        }
        arc.isAccessibilityElement = false
        statusRow.axis = .horizontal
        statusRow.alignment = .center
        statusRow.spacing = 6
        statusRow.addArrangedSubview(arc)
        statusRow.addArrangedSubview(statusLabel)
        statusRow.isAccessibilityElement = false
        statusRow.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(subtitleLabel)
        addSubview(statusRow)
        NSLayoutConstraint.activate([
            subtitleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            subtitleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            statusRow.leadingAnchor.constraint(equalTo: leadingAnchor),
            statusRow.trailingAnchor.constraint(equalTo: trailingAnchor),
            statusRow.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        arcWidth = arc.widthAnchor.constraint(equalToConstant: FestivalArcMetrics.inlineSubtitle.diameter)
        arcWidth?.isActive = true
        statusRow.alpha = 0
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The larger of the count label and the status row.
    ///
    /// `UIStackView` reports `UIView.noIntrinsicMetric` (`-1`) for its intrinsic width, so the
    /// status row is measured with Auto Layout; otherwise "Loading Songs…" (no count text yet)
    /// would collapse to zero width in the navigation bar.
    override var intrinsicContentSize: CGSize {
        let subtitleSize = subtitleLabel.intrinsicContentSize
        let statusSize = statusRow.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        return CGSize(
            width: max(0, subtitleSize.width, statusSize.width),
            height: max(0, subtitleSize.height, statusSize.height)
        )
    }

    /// Fits the larger of the count and status within `size`; a non-positive width is unbounded.
    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let subtitleSize = subtitleLabel.sizeThatFits(size)
        let statusSize = statusRow.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        let fitted = max(subtitleSize.width, statusSize.width)
        return CGSize(
            width: size.width > 0 ? min(size.width, fitted) : fitted,
            height: max(subtitleSize.height, statusSize.height)
        )
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        guard previous?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory else { return }
        let diameter = min(18, max(12, subtitleLabel.font.lineHeight))
        let scale = diameter / FestivalArcMetrics.inlineSubtitle.diameter
        arc.transform = CGAffineTransform(scaleX: scale, y: scale)
        invalidateIntrinsicContentSize()
    }

    /// Applies one state-machine snapshot without changing the container's geometry.
    func render(_ transition: SongsHeaderSubtitleTransition, animated: Bool) {
        subtitleLabel.text = transition.displayedSubtitle
        statusLabel.text = transition.status?.text
        accessibilityLabel = transition.phase == .spinner || transition.phase == .spinnerOut
            ? transition.status?.text
            : transition.displayedSubtitle
        accessibilityTraits = transition.phase == .spinner || transition.phase == .spinnerOut
            ? [.staticText, .updatesFrequently]
            : .staticText

        let alpha: (subtitle: CGFloat, status: CGFloat)
        let duration: TimeInterval
        let curve: UIView.AnimationOptions
        switch transition.phase {
        case .hidden:
            alpha = (0, 0); duration = 0; curve = .curveEaseOut
        case .subtitle:
            alpha = (1, 0)
            duration = Double(transition.subtitleFadeMilliseconds) / 1000
            curve = .curveEaseOut
        case .subtitleOut:
            alpha = (0, 0)
            duration = Double(SongsHeaderSubtitleTransition.subtitleOutMilliseconds) / 1000
            curve = .curveEaseOut
        case .spinner:
            alpha = (0, 1)
            duration = Double(SongsHeaderSubtitleTransition.spinnerInMilliseconds) / 1000
            curve = .curveEaseIn
        case .spinnerOut:
            alpha = (0, 0)
            duration = Double(transition.spinnerOutMilliseconds) / 1000
            curve = .curveEaseOut
        }
        let block = {
            self.subtitleLabel.alpha = alpha.subtitle
            self.statusRow.alpha = alpha.status
        }
        if animated && duration > 0 {
            UIView.animate(
                withDuration: duration, delay: 0,
                options: [.beginFromCurrentState, curve],
                animations: block
            )
        } else {
            block()
        }
        // The count and status copy differ in width; let the navigation bar re-measure the slot.
        invalidateIntrinsicContentSize()
        setNeedsLayout()
        sizeToFit()
    }
}

/// Drives the two UIKit subtitle slots; UIKit cannot share one view between them.
@MainActor
final class UKSongsHeaderSubtitleController {
    private var state = SongsHeaderSubtitleTransition()
    private let regular = UKSongsHeaderSubtitleView()
    private let large = UKSongsHeaderSubtitleView()
    private var timer: Task<Void, Never>?
    private weak var navigationItem: UINavigationItem?
    private var pendingFinalAnnouncement = false

    /// Creates a controller for a navigation item.
    init(navigationItem: UINavigationItem) {
        self.navigationItem = navigationItem
    }

    deinit {
        timer?.cancel()
    }

    /// Attaches the stable views to iOS 26 navigation subtitle slots for the current phase.
    ///
    /// The slots stay `nil` while ``SongsHeaderSubtitleTransition/Phase/hidden`` so the bar
    /// reserves no blank subtitle line.
    func attach() {
        render()
    }

    /// Reveals the first loaded subtitle.
    func revealFirst(_ subtitle: String, cold: Bool = true) {
        state.revealFirst(subtitle, now: now, cold: cold)
        render()
    }

    /// Updates an already committed count without advertising a new page load.
    func synchronize(_ subtitle: String) {
        if state.phase == .hidden { state.revealFirst(subtitle, now: now, cold: true) }
        else { state.finishWork(subtitle, revealReady: true, now: now) }
        render()
    }

    /// Starts or updates work and returns the latest-wins revision.
    @discardableResult
    func begin(
        _ status: SongsHeaderSubtitleTransition.Status,
        pendingSubtitle: String? = nil,
        publication: Bool = false
    ) -> Int {
        let revision = state.begin(
            status,
            pendingSubtitle: pendingSubtitle,
            now: now,
            spinnerOutMilliseconds: publication
                ? SongsHeaderSubtitleTransition.publicationSpinnerOutMilliseconds
                : SongsHeaderSubtitleTransition.standaloneSpinnerOutMilliseconds
        )
        render()
        scheduleAdvance()
        return revision
    }

    /// Cancels work that has not reached the spinner, or lets an active spinner finish cleanly.
    func cancel(_ subtitle: String?) {
        state.cancel(subtitle, now: now)
        render()
        scheduleAdvance()
    }

    /// Releases work at a list reveal boundary.
    func finish(
        _ subtitle: String?,
        revision: Int? = nil,
        revealReady: Bool = true
    ) {
        state.finishWork(subtitle, revision: revision, revealReady: revealReady, now: now)
        render()
        scheduleAdvance()
    }

    /// Announces the committed count after a changed Filter dismissal only.
    func announceWhenSettled() {
        pendingFinalAnnouncement = true
    }

    /// Hides stale counts cleanly when the subtitle is not available (without showing a spinner).
    func hide() {
        if state.phase == .hidden {
            render()
            return
        }
        state.hide(now: now)
        if UKAccessibility.reduceMotion || DebugAnimationOverride.stillBackground {
            state.advance(now: now, reduceMotion: true)
        }
        render()
        scheduleAdvance()
    }

    /// Whether the header currently has no text or status.
    var isHidden: Bool { state.phase == .hidden }
    /// State-machine phase for hosted accessibility/state tests.
    var phase: SongsHeaderSubtitleTransition.Phase { state.phase }
    /// Text exposed by the accessible subtitle container.
    var accessibilityLabel: String? {
        if state.phase == .spinner || state.phase == .spinnerOut { return state.status?.text }
        return state.displayedSubtitle
    }

    private var now: Duration { .seconds(ProcessInfo.processInfo.systemUptime) }

    private func render() {
        guard let navigationItem else { return }
        let hidden = state.phase == .hidden
        if #available(iOS 26.0, *) {
            navigationItem.subtitleView = hidden ? nil : regular
            navigationItem.largeSubtitleView = hidden ? nil : large
        }
        let animated = !UKAccessibility.reduceMotion && !DebugAnimationOverride.stillBackground
        regular.render(state, animated: animated)
        large.render(state, animated: animated)
        if state.phase == .subtitle, pendingFinalAnnouncement {
            pendingFinalAnnouncement = false
            if let text = state.displayedSubtitle {
                UIAccessibility.post(notification: .announcement, argument: text)
            }
        }
    }

    private func scheduleAdvance() {
        timer?.cancel()
        let reduceMotion = UKAccessibility.reduceMotion
        guard let delay = state.nextDelayMilliseconds(now: now, reduceMotion: reduceMotion) else {
            return
        }
        timer = Task { @MainActor [weak self] in
            if delay > 0 {
                try? await Task.sleep(for: .milliseconds(delay))
            }
            guard !Task.isCancelled, let self else { return }
            self.state.advance(now: self.now, reduceMotion: UKAccessibility.reduceMotion)
            self.render()
            self.scheduleAdvance()
        }
    }
}
#endif
