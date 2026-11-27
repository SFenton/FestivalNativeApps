#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

/// Resolve thumbnail loading through the backdrop's one accessibility and visibility policy.
@MainActor
enum UKThumbnailArtworkPolicy {
    /// Inputs that must re-evaluate pending row artwork.
    static let notifications: [Notification.Name] = [
        UKSettings.didChange,
        UIAccessibility.reduceTransparencyStatusDidChangeNotification,
        UIScene.didActivateNotification,
        UIScene.willDeactivateNotification,
        UIScene.didEnterBackgroundNotification,
        UIScene.willEnterForegroundNotification,
    ]

    /// Combine thumbnail visibility and system resource state with ``ArtworkPlaybackPolicy``.
    ///
    /// - Parameters:
    ///   - visible: Whether the owning page is visible enough to schedule decoration.
    ///   - artCount: Number of covers represented by this request.
    /// - Returns: One effective policy for both prefetch and visible tile loads.
    static func current(visible: Bool, artCount: Int = 1) -> ArtworkPlaybackPolicy {
        ArtworkPlaybackPolicy.resolve(
            sceneActive: UIApplication.shared.connectedScenes.contains {
                $0.activationState == .foregroundActive
            },
            visible: visible && !FestivalSheetCoverage.shared.isCovered,
            pathKnown: ArtworkNetworkStatus.shared.pathKnown,
            pathSatisfied: ArtworkNetworkStatus.shared.pathSatisfied,
            reduceMotion: UKSettings.bool("fst.accessibility.reduceMotion", default: false)
                || UIAccessibility.isReduceMotionEnabled,
            disableAnimation: UKSettings.bool(
                "fst.accessibility.disableAnimatedArtwork", default: false
            ),
            reduceTransparency: UKSettings.bool(
                "fst.accessibility.lessTransparency", default: false
            ) || UIAccessibility.isReduceTransparencyEnabled,
            saveData: ArtworkNetworkStatus.shared.isConstrained,
            lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
            artCount: artCount
        )
    }
}

// MARK: - Artwork tile

/// One album-art thumbnail backed by the shared bounded caches: the UIKit counterpart of
/// ``ArtworkTile``.
///
/// Decorative in every state (issue #403): hidden from accessibility, so it never reaches
/// VoiceOver even inside a row that combines its children. A reused cell calls
/// ``configure(raw:session:)`` again; the tile draws art the session already decoded in the
/// first frame, with no spinner, and otherwise loads it through
/// `FestivalSession.preparedArtwork` (cached, bounded, never persisted).
final class UKArtworkTileView: UIView {
    private let imageView = UIImageView()
    private let placeholder = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let size: CGFloat
    private var raw: String?
    private var loadedRaw: String?
    private weak var session: FestivalSession?
    private var policyOverride: ArtworkPlaybackPolicy?
    private var task: Task<Void, Never>?
    private let observations = UKObservationBag()
    nonisolated(unsafe) private var policyObservers: [NSObjectProtocol] = []

    /// Creates a tile.
    ///
    /// - Parameter size: Logical width and height in points.
    init(size: CGFloat) {
        self.size = size
        super.init(frame: CGRect(x: 0, y: 0, width: size, height: size))
        backgroundColor = BrandUIColors.cardBackground
        layer.cornerRadius = 10
        layer.cornerCurve = .continuous
        clipsToBounds = true
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        placeholder.tintColor = BrandUIColors.textPrimary
        placeholder.contentMode = .center
        spinner.transform = CGAffineTransform(scaleX: 0.8, y: 0.8)
        for view in [imageView, placeholder, spinner] {
            view.frame = bounds
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.isHidden = true
            addSubview(view)
        }
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size), heightAnchor.constraint(equalToConstant: size),
        ])
        observations.observe { [weak self] in
            _ = ArtworkNetworkStatus.shared.pathKnown
            _ = ArtworkNetworkStatus.shared.pathSatisfied
            _ = ArtworkNetworkStatus.shared.isConstrained
            _ = FestivalSheetCoverage.shared.count
            self?.policyMayHaveChanged()
        }
        let center = NotificationCenter.default
        policyObservers = UKThumbnailArtworkPolicy.notifications.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.policyMayHaveChanged() }
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var intrinsicContentSize: CGSize { CGSize(width: size, height: size) }

    deinit {
        task?.cancel()
        policyObservers.forEach(NotificationCenter.default.removeObserver)
    }

    // MARK: Configuration

    /// Show a song's artwork.
    ///
    /// - Parameters:
    ///   - raw: Service-provided artwork path, if any.
    ///   - session: Shared ephemeral image and API cache.
    ///   - policyOverride: Deterministic hosted-test policy; production uses the shared resolver.
    func configure(
        raw: String?, session: FestivalSession,
        policyOverride: ArtworkPlaybackPolicy? = nil
    ) {
        guard raw != self.raw || loadedRaw == nil || self.session !== session else { return }
        task?.cancel()
        task = nil
        self.raw = raw
        self.session = session
        self.policyOverride = policyOverride
        loadedRaw = nil
        guard let raw, !raw.isEmpty else {
            show(placeholder: "music.note")
            return
        }
        let edge = ArtworkTile.decodedEdge(for: size)
        if let cached = session.cachedArtwork(raw: raw, maxPixels: edge) {
            show(image: cached)
            loadedRaw = raw
            return
        }
        guard effectivePolicy().mayLoad else {
            show(placeholder: "music.note")
            return
        }
        showLoading()
        task = Task { [weak self] in
            do {
                let result = try await session.preparedArtwork(raw: raw, maxPixels: edge)
                try Task.checkCancellation()
                self?.show(image: result.image)
                self?.loadedRaw = raw
            } catch is CancellationError {
                return
            } catch let error as URLError where error.code == .cancelled {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self?.show(placeholder: "photo.bad")
            }
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        policyMayHaveChanged()
    }

    private func effectivePolicy() -> ArtworkPlaybackPolicy {
        policyOverride ?? UKThumbnailArtworkPolicy.current(visible: true)
    }

    private func policyMayHaveChanged() {
        guard let raw, !raw.isEmpty, loadedRaw == nil, let session else { return }
        if !effectivePolicy().mayLoad {
            task?.cancel()
            task = nil
            if imageView.image == nil { show(placeholder: "music.note") }
            return
        }
        guard task == nil else { return }
        configure(raw: raw, session: session, policyOverride: policyOverride)
    }

    private func show(image: CGImage) {
        imageView.image = UIImage(cgImage: image)
        imageView.isHidden = false
        placeholder.isHidden = true
        spinner.stopAnimating()
        spinner.isHidden = true
    }

    private func show(placeholder symbol: String) {
        imageView.image = nil
        imageView.isHidden = true
        placeholder.image = UIImage(systemName: symbol)
        placeholder.isHidden = false
        spinner.stopAnimating()
        spinner.isHidden = true
    }

    private func showLoading() {
        imageView.image = nil
        imageView.isHidden = true
        placeholder.isHidden = true
        #if DEBUG
        UIKitLayoutCostProbe.record(.artworkSpinnerStart)
        #endif
        spinner.isHidden = false
        spinner.startAnimating()
    }
}
#endif
