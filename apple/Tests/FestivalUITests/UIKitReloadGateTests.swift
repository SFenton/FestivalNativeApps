#if os(iOS)
import Testing
import UIKit
@testable import FestivalUI

// MARK: - UIKit reload gate

@MainActor
struct UIKitReloadGateTests {
    /// Two gates shown together keep the same minimum hold, even if one read settles later.
    @Test func readyContentKeepsTheOriginalSpinnerDeadline() async throws {
        let clock = ContinuousClock()
        let early = UKReloadGate(key: 0, isLoading: true)
        let late = UKReloadGate(key: 0, isLoading: true)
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
}
#endif
