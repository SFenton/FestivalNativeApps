#if os(iOS)
import FestivalCore
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("UKSongInfoView sizing", .serialized)
struct UKSongInfoViewSizingTests {
    @Test("A stack receives a positive intrinsic height that grows from Large to AX5")
    func stackIntrinsicHeightScales() {
        let info = UKSongInfoView()
        info.configure(
            title: "A sufficiently long song title that wraps at accessibility sizes",
            subtitle: "Featured artist, 2026, 4 minutes 30 seconds",
            wraps: true,
            displayScale: 3
        )
        let stack = UIStackView(arrangedSubviews: [info])
        stack.axis = .vertical
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.traitOverrides.preferredContentSizeCategory = .large
        stack.updateTraitsIfNeeded()

        let host = UIView(frame: CGRect(x: 0, y: 0, width: 280, height: 600))
        host.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: host.topAnchor),
            stack.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: host.trailingAnchor),
        ])
        host.layoutIfNeeded()

        let largeIntrinsic = info.intrinsicContentSize.height
        let largeStack = stack.bounds.height
        #expect(largeIntrinsic > 0)
        #expect(largeStack > 0)

        stack.traitOverrides.preferredContentSizeCategory =
            .accessibilityExtraExtraExtraLarge
        stack.updateTraitsIfNeeded()
        host.setNeedsLayout()
        host.layoutIfNeeded()

        let axIntrinsic = info.intrinsicContentSize.height
        #expect(axIntrinsic > largeIntrinsic)
        #expect(stack.bounds.height > largeStack)
    }

    @Test("Every navigation variant includes the player-or-band enable copy")
    func navigationNarrationVariants() {
        let catalogue = FirstRunSlide(
            id: "songs-navigation",
            version: 1,
            title: "Navigation",
            description: "Use the bottom tabs to navigate the app."
        )
        let prefixes: [UKFirstRunNavigationDemo.Variant: String] = [
            .bottom: "Use the bottom tabs to navigate the app.",
            .edgeBar: "Use the tabs along the edge of the screen to navigate the app.",
            .flyout: "Use the sidebar to navigate the app.",
        ]

        for variant in UKFirstRunNavigationDemo.Variant.allCases {
            let narration = UKFirstRunNavigationDemo.narration(
                for: variant, catalogue: catalogue
            )
            #expect(narration == "\(prefixes[variant] ?? "") Select a player or band to enable even more options.")
        }
    }
}
#endif
