#if os(iOS)
import FestivalCore
import UIKit

// MARK: - Window registration

/// The root controller's one registration with the shared artwork coordinator.
@MainActor
final class UKBackgroundRegistration {
    private let coordinator: FestivalBackgroundCoordinator
    private let token = UUID()
    private var mode: ArtworkBackgroundMode
    private var appeared = false

    /// Creates the window's background registration.
    ///
    /// - Parameters:
    ///   - session: Owner of the shared coordinator.
    ///   - mode: `.carousel` for the animated album wall, `.song(art)` for a fixed album.
    init(session: FestivalSession, mode: ArtworkBackgroundMode) {
        coordinator = session.backgroundCoordinator
        self.mode = mode
    }

    deinit {
        // A released window must not keep claiming the backdrop.
        let coordinator = coordinator, token = token
        Task { @MainActor in coordinator.disappear(token) }
    }

    /// Forward from `viewWillAppear(_:)`.
    func viewWillAppear() {
        appeared = true
        coordinator.appear(token, mode: mode, visible: true)
    }

    /// Forward from `viewDidDisappear(_:)`.
    func viewDidDisappear() {
        appeared = false
        coordinator.disappear(token)
    }

    /// Change the resolved mode without re-ordering the window.
    ///
    /// - Parameter mode: The new mode.
    func update(mode: ArtworkBackgroundMode) {
        guard mode != self.mode else { return }
        self.mode = mode
        if appeared { coordinator.update(token, mode: mode, visible: true) }
    }

    /// Gives an active window fresh ownership of the process's shared coordinator.
    func reclaim() {
        guard appeared else { return }
        coordinator.appear(token, mode: mode, visible: true)
    }
}

// MARK: - Sheet coverage

/// Pauses the backdrop beneath a presented sheet: the UIKit counterpart of
/// `pausesFestivalBackdrop()`. Hold one per sheet and forward its controller's lifecycle;
/// the pause is balanced even if both calls repeat.
@MainActor
final class UKSheetCoverageToken {
    private var registered = false

    init() {}

    deinit {
        if registered { Task { @MainActor in FestivalSheetCoverage.shared.end() } }
    }

    /// Forward from `viewWillAppear(_:)` (or the presentation).
    func begin() {
        guard !registered else { return }
        registered = true
        FestivalSheetCoverage.shared.begin()
    }

    /// Forward from `viewDidDisappear(_:)` (or the dismissal).
    func end() {
        guard registered else { return }
        registered = false
        FestivalSheetCoverage.shared.end()
    }
}
#endif
