#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

/// When Songs may prefetch row thumbnails: the backdrop's visibility and data policy
/// (``ArtworkPlaybackPolicy``), without its transparency rule.
///
/// Prefetch is speculative, so it stops for an inactive scene, a covered page or Low Data
/// Mode. A row's own tile is content and keeps loading its cover when the row appears;
/// a row thumbnail is opaque, so Reduce Transparency does not apply to it.
@MainActor
enum UKThumbnailArtworkPolicy {
    /// Inputs that must re-evaluate pending prefetches.
    static let notifications: [Notification.Name] = [
        UKSettings.didChange,
        UIScene.didActivateNotification,
        UIScene.willDeactivateNotification,
        UIScene.didEnterBackgroundNotification,
        UIScene.willEnterForegroundNotification,
        ArtworkNetworkGate.generationNotification,
    ]

    /// Combine page visibility and system resource state with ``ArtworkPlaybackPolicy``.
    ///
    /// - Parameters:
    ///   - visible: Whether the owning page is visible enough to schedule decoration.
    ///   - artCount: Number of covers represented by this request.
    /// - Returns: The policy whose `mayLoad` gates prefetch.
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
            reduceTransparency: false,
            saveData: ArtworkNetworkStatus.shared.isConstrained,
            lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
            artCount: artCount,
            networkAllowed: ArtworkNetworkGate.shared.allowsBackdrop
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
    #if DEBUG
    static var debugBlockedPlaceholder = false
    static let placeholderNotification = Notification.Name(
        "UKArtworkTilePlaceholderDidChange"
    )
    #endif
    private let imageView = UIImageView()
    private let placeholder = UIImageView()
    private let loadingArc = UKArcView(size: .small, frameSized: true)
    private let size: CGFloat
    private var raw: String?
    private var loadedRaw: String?
    private var task: Task<Void, Never>?
    private weak var session: FestivalSession?
    nonisolated(unsafe) private var generationObserver: NSObjectProtocol?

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
        for view in [imageView, placeholder] {
            view.frame = bounds
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.isHidden = true
            addSubview(view)
        }
        loadingArc.isHidden = true
        loadingArc.center = CGPoint(x: bounds.midX, y: bounds.midY)
        loadingArc.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin, .flexibleTopMargin, .flexibleBottomMargin]
        addSubview(loadingArc)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size), heightAnchor.constraint(equalToConstant: size),
        ])
        generationObserver = NotificationCenter.default.addObserver(
            forName: ArtworkNetworkGate.generationNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let session = self.session else { return }
                guard self.loadedRaw == nil else { return }
                self.configure(raw: self.raw, session: session)
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var intrinsicContentSize: CGSize { CGSize(width: size, height: size) }

    deinit {
        task?.cancel()
        if let generationObserver {
            NotificationCenter.default.removeObserver(generationObserver)
        }
    }

    // MARK: Configuration

    /// Show a song's artwork.
    ///
    /// - Parameters:
    ///   - raw: Service-provided artwork path, if any.
    ///   - session: Shared ephemeral image and API cache.
    func configure(raw: String?, session: FestivalSession) {
        self.session = session
        guard raw != self.raw || loadedRaw == nil else { return }
        task?.cancel()
        self.raw = raw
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
            } catch FestivalAPIError.artworkNetworkBlocked {
                #if DEBUG
                Self.debugBlockedPlaceholder = true
                NotificationCenter.default.post(
                    name: Self.placeholderNotification, object: nil
                )
                #endif
                self?.show(placeholder: "music.note")
            } catch {
                guard !Task.isCancelled else { return }
                self?.show(placeholder: ArtworkTile.failureSymbol)
            }
        }
    }

    private func show(image: CGImage) {
        imageView.image = UIImage(cgImage: image)
        imageView.isHidden = false
        placeholder.isHidden = true
        loadingArc.isHidden = true
    }

    private func show(placeholder symbol: String) {
        imageView.image = nil
        imageView.isHidden = true
        placeholder.image = UIImage(systemName: symbol)
        placeholder.isHidden = false
        loadingArc.isHidden = true
    }

    private func showLoading() {
        imageView.image = nil
        imageView.isHidden = true
        placeholder.isHidden = true
        #if DEBUG
        UIKitLayoutCostProbe.record(.artworkSpinnerStart)
        #endif
        loadingArc.isHidden = false
    }
}
#endif
