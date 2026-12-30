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
    /// Seconds a load runs before its arc shows (load-transition R20).
    static let arcGrace: TimeInterval = 0.3
    static let arcGraceKey = "fst.arc-grace"
    private let imageView = UIImageView()
    private let placeholder = UIImageView()
    private let loadingArc = UKArcView(size: .small, frameSized: true)
    private var widthConstraint: NSLayoutConstraint!
    private var heightConstraint: NSLayoutConstraint!
    private var size: CGFloat
    private weak var session: FestivalSession?
    private var raw: String?
    private var loadedRaw: String?
    private var task: Task<Void, Never>?
    private var taskGeneration = 0
    nonisolated(unsafe) private var generationObserver: NSObjectProtocol?

    /// Creates a tile.
    ///
    /// - Parameters:
    ///   - size: Logical width and height in points.
    ///   - cornerRadius: Continuous clipped radius.
    init(size: CGFloat, cornerRadius: CGFloat = 10) {
        self.size = size
        super.init(frame: CGRect(x: 0, y: 0, width: size, height: size))
        backgroundColor = BrandUIColors.cardBackground
        layer.cornerRadius = cornerRadius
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
        widthConstraint = widthAnchor.constraint(equalToConstant: size)
        heightConstraint = heightAnchor.constraint(equalToConstant: size)
        NSLayoutConstraint.activate([widthConstraint, heightConstraint])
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
        let sessionChanged = session !== self.session
        self.session = session
        guard sessionChanged || raw != self.raw || (loadedRaw == nil && task == nil) else { return }
        load(raw: raw, session: session, keepPainted: false)
    }

    /// Resizes the tile while retaining a painted image during a same-source re-decode.
    ///
    /// - Parameter size: New logical side in points.
    func setSize(_ size: CGFloat) {
        guard size.isFinite, size > 0, abs(size - self.size) > 0.01 else { return }
        self.size = size
        widthConstraint.constant = size
        heightConstraint.constant = size
        invalidateIntrinsicContentSize()
        guard let raw, let session else { return }
        load(raw: raw, session: session, keepPainted: !imageView.isHidden)
    }

    /// Stops pending artwork and returns the tile to a muted state.
    func suspend() {
        taskGeneration &+= 1
        task?.cancel()
        task = nil
        raw = nil
        loadedRaw = nil
        session = nil
        imageView.image = nil
        imageView.isHidden = true
        placeholder.isHidden = true
        loadingArc.isHidden = true
    }

    private func load(raw: String?, session: FestivalSession, keepPainted: Bool) {
        taskGeneration &+= 1
        let generation = taskGeneration
        task?.cancel()
        task = nil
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
        if keepPainted {
            placeholder.isHidden = true
            loadingArc.isHidden = true
        } else {
            showLoading()
        }
        task = Task { [weak self] in
            do {
                let result = try await session.preparedArtwork(raw: raw, maxPixels: edge)
                try Task.checkCancellation()
                guard let self, self.taskGeneration == generation else { return }
                self.task = nil
                self.show(image: result.image)
                LaunchTimeline.mark("cover.shown")
                self.loadedRaw = raw
            } catch is CancellationError {
                guard let self, self.taskGeneration == generation else { return }
                self.task = nil
                return
            } catch let error as URLError where error.code == .cancelled {
                guard let self, self.taskGeneration == generation else { return }
                self.task = nil
                return
            } catch FestivalAPIError.artworkNetworkBlocked {
                guard let self, self.taskGeneration == generation else { return }
                self.task = nil
                #if DEBUG
                Self.debugBlockedPlaceholder = true
                NotificationCenter.default.post(
                    name: Self.placeholderNotification, object: nil
                )
                #endif
                if !keepPainted {
                    self.show(placeholder: "music.note")
                }
            } catch {
                guard !Task.isCancelled else { return }
                guard let self, self.taskGeneration == generation else { return }
                self.task = nil
                if !keepPainted {
                    self.show(placeholder: "music.note")
                }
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
        // Art already on the device decodes within this time: the arc stays clear so a row of saved covers never flickers.
        let grace = CABasicAnimation(keyPath: "opacity")
        grace.fromValue = 0
        grace.toValue = 0
        grace.duration = Self.arcGrace
        loadingArc.layer.add(grace, forKey: Self.arcGraceKey)
    }
}
#endif
