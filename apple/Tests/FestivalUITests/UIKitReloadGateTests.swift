#if os(iOS)
import Testing
import UIKit
@testable import FestivalUI

// MARK: - UIKit reload gate

@MainActor
struct UIKitReloadGateTests {
    /// Delay UIKit's layer timeline relative to the data timers so spinner-out completes during content-in.
    @Test func lateSpinnerCompletionCannotHideTheRevealedContent() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let gate = UKReloadGate(key: 7, isLoading: false)
        host.view.addSubview(gate)
        gate.ukPin(to: host.view)
        host.view.layoutIfNeeded()
        gate.layer.speed = 0.6
        gate.update(key: 8, isLoading: true)
        gate.update(key: 8, isLoading: false)
        try #require(await FrameTicker.wait(timeout: 3) { !gate.contentView.accessibilityElementsHidden } != nil)
        let hidden = await FrameTicker.wait(timeout: 1) { gate.contentView.isHidden }
        #expect(hidden == nil, "The old spinner completion hid content that had already become readable and interactive")
        #expect(!gate.contentView.isHidden && gate.contentView.isUserInteractionEnabled)
    }

    /// Two gates shown together keep the same minimum hold, even if one read settles later.
    @Test func readyContentKeepsTheOriginalSpinnerDeadline() async throws {
        let clock = ContinuousClock()
        let early = UKReloadGate(key: 0, isLoading: false)
        let late = UKReloadGate(key: 0, isLoading: false)
        for gate in [early, late] { gate.update(key: 0, isLoading: true) }
        var earlyReveal: ContinuousClock.Instant?
        var lateReveal: ContinuousClock.Instant?
        early.onReveal = { earlyReveal = clock.now }
        late.onReveal = { lateReveal = clock.now }

        early.update(key: 0, isLoading: false)
        try await Task.sleep(for: .milliseconds(260))
        #expect(late.contentView.accessibilityElementsHidden && !late.contentView.isUserInteractionEnabled)
        late.update(key: 0, isLoading: false)
        #expect(late.contentView.accessibilityElementsHidden && !late.contentView.isUserInteractionEnabled)

        let deadline = clock.now.advanced(by: .seconds(3))
        while (earlyReveal == nil || lateReveal == nil) && clock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let first = try #require(earlyReveal)
        let second = try #require(lateReveal)
        #expect(first.duration(to: second) < .milliseconds(150) && second.duration(to: first) < .milliseconds(150))
        #expect(!late.contentView.accessibilityElementsHidden && late.contentView.isUserInteractionEnabled)
    }

    /// Saved data is ready long before a spinner would be useful: no hold, no fades, readable at once.
    @Test func contentReadyInTheGracePeriodAppearsAtOnce() {
        let gate = UKReloadGate(key: 0, isLoading: true)
        #expect(spinnerAlpha(gate) == 0)
        gate.update(key: 0, isLoading: false)
        #expect(gate.showsContent)
        #expect(gate.contentView.alpha == 1 && !gate.contentView.isHidden)
        #expect(!gate.contentView.accessibilityElementsHidden && gate.contentView.isUserInteractionEnabled)
        #expect(gate.contentView.layer.animationKeys()?.isEmpty != false)
    }

    /// A slow first load still says it is loading, to sight and to VoiceOver.
    @Test func slowFirstLoadShowsItsSpinnerAfterTheGracePeriod() async throws {
        let gate = UKReloadGate(key: 0, isLoading: true)
        var appeared = false
        gate.onFirstSpinner = { appeared = true }
        #expect(gate.isInSpinnerGrace)
        try #require(await FrameTicker.wait(timeout: 3) { appeared } != nil)
        #expect(spinnerAlpha(gate) == 1 && !gate.isInSpinnerGrace && !gate.showsContent)
    }

    private func spinnerAlpha(_ gate: UKReloadGate) -> CGFloat? {
        gate.subviews.compactMap { $0 as? UKLoadingView }.first?.alpha
    }

    /// A cover that is still loading holds its arc clear at first, then shows it.
    @Test func coverArcWaitsForItsGracePeriod() throws {
        let session = FestivalSession(factory: { throw URLError(.notConnectedToInternet) })
        let tile = UKArtworkTileView(size: 44)
        tile.configure(raw: "/fixture/cover.png", session: session)
        let arc = try #require(tile.subviews.compactMap { $0 as? UKArcView }.first)
        #expect(!arc.isHidden && arc.layer.opacity == 1)
        let grace = try #require(arc.layer.animation(forKey: UKArtworkTileView.arcGraceKey) as? CABasicAnimation)
        #expect(grace.duration == UKArtworkTileView.arcGrace && grace.toValue as? Double == 0)
    }
}
#endif
