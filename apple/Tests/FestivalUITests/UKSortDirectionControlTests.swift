#if os(iOS)
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("UKSortDirectionControl")
struct UKSortDirectionControlTests {
    private func button(
        in root: UIView, identifier: String
    ) throws -> UIButton {
        func descendants(of view: UIView) -> [UIView] {
            view.subviews + view.subviews.flatMap(descendants(of:))
        }
        return try #require(
            descendants(of: root).compactMap { $0 as? UIButton }
                .first { $0.accessibilityIdentifier == identifier }
        )
    }

    private func host(_ control: UKSortDirectionControl) -> UIWindow {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 300))
        window.addSubview(control)
        control.frame = CGRect(x: 16, y: 80, width: 358, height: 72)
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        return window
    }

    @Test func userChangeDefersCallbackAndProgrammaticChangesDoNotCommit() async throws {
        let control = UKSortDirectionControl(
            ascending: true, identifier: "fst.test.sort.direction"
        )
        let window = host(control)
        var changes: [Bool] = []
        control.onChange = { changes.append($0) }
        let ascending = try button(
            in: control, identifier: "fst.test.sort.direction.ascending"
        )
        let descending = try button(
            in: control, identifier: "fst.test.sort.direction.descending"
        )
        ascending.sendActions(for: .touchUpInside)
        #expect(changes.isEmpty)
        descending.sendActions(for: .touchUpInside)
        #expect(!control.ascending)
        #expect(changes.isEmpty, "The consumer runs on the next main-loop turn.")
        await flushMainQueue()
        #expect(changes == [false])
        #expect(descending.accessibilityTraits.contains(.selected))
        #expect(!ascending.accessibilityTraits.contains(.selected))
        control.ascending = true
        #expect(changes == [false])
        withExtendedLifetime(window) {}
    }

    @Test func segmentsKeepA44PointTargetAroundTheirCapsule() throws {
        let control = UKSortDirectionControl(
            ascending: true, identifier: "fst.test.sort.direction"
        )
        let window = host(control)
        for id in ["ascending", "descending"] {
            let segment = try button(in: control, identifier: "fst.test.sort.direction.\(id)")
            #expect(segment.bounds.height < UKSortDirectionControl.minimumTarget)
            #expect(segment.accessibilityFrame.height >= UKSortDirectionControl.minimumTarget)
            #expect(segment.accessibilityFrame.width >= UKSortDirectionControl.minimumTarget)
            let edge = segment.convert(
                CGPoint(x: segment.bounds.midX, y: segment.bounds.maxY + 3), to: window
            )
            #expect(window.hitTest(edge, with: nil) === segment, "A tap just below the capsule hits it.")
        }
        withExtendedLifetime(window) {}
    }

    @Test func reopenedDescendingKeepsTheThumbUnderDescending() throws {
        let control = UKSortDirectionControl(
            ascending: false, identifier: "fst.test.sort.direction"
        )
        let window = host(control)
        let descending = try button(in: control, identifier: "fst.test.sort.direction.descending")
        let thumb = try #require(
            Mirror(reflecting: control).children.first { $0.label == "thumb" }?.value as? UIView
        )
        for pass in 0..<3 {
            control.setNeedsLayout()
            control.layoutIfNeeded()
            let painted = thumb.convert(thumb.bounds, to: control)
            let target = descending.convert(descending.bounds, to: control)
            #expect(abs(painted.midX - target.midX) < 0.5, "pass \(pass): thumb \(painted) vs descending \(target)")
        }
        control.frame.size.width += 40
        window.layoutIfNeeded()
        let painted = thumb.convert(thumb.bounds, to: control)
        let target = descending.convert(descending.bounds, to: control)
        #expect(abs(painted.midX - target.midX) < 0.5, "after resize: thumb \(painted) vs descending \(target)")
    }

    @Test func selectedTapDoesNothingAndReduceMotionHasNoSpring() async throws {
        let key = "fst.accessibility.reduceMotion"
        let previous = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set(true, forKey: key)
        defer {
            if let previous {
                UserDefaults.standard.set(previous, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        let control = UKSortDirectionControl(
            ascending: true, identifier: "fst.test.sort.direction"
        )
        let window = host(control)
        var changeCount = 0
        control.onChange = { _ in changeCount += 1 }
        let ascending = try button(
            in: control, identifier: "fst.test.sort.direction.ascending"
        )
        let descending = try button(
            in: control, identifier: "fst.test.sort.direction.descending"
        )
        ascending.sendActions(for: .touchUpInside)
        await flushMainQueue()
        #expect(changeCount == 0)
        descending.sendActions(for: .touchUpInside)
        let thumb = try #require(
            Mirror(reflecting: control).children.first { $0.label == "thumb" }?.value as? UIView
        )
        #expect(!hasSpringAnimation(in: thumb.layer))
        let animationKeys = thumb.layer.animationKeys() ?? []
        #expect(!animationKeys.contains("transform"), "Reduce Motion crossfades without thumb travel.")
        #expect(!animationKeys.contains("position"))
        #expect(thumb.transform.tx > 0)
        withExtendedLifetime(window) {}
    }

    private func flushMainQueue() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                continuation.resume()
            }
        }
    }

    private func hasSpringAnimation(in layer: CALayer) -> Bool {
        func isSpring(_ animation: CAAnimation?) -> Bool {
            if animation is CASpringAnimation { return true }
            return (animation as? CAAnimationGroup)?.animations?
                .contains { isSpring($0) } == true
        }
        return (layer.animationKeys() ?? []).contains {
            isSpring(layer.animation(forKey: $0))
        }
    }
}
#endif
