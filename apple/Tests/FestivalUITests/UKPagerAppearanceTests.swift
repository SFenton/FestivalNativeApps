#if os(iOS)
import FestivalCore
import FestivalDesign
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("UIKit pager appearance", .serialized)
struct UKPagerAppearanceTests {
    @Test("A text pager follows the shared row metrics and disabled state")
    func pagerUsesPageToolStyle() throws {
        let shell = UKShellState()
        shell.layout = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 466, height: 678),
            widthClass: .compact,
            verticalBarEdge: .trailing,
            hinge: .closed
        ))
        let pager = UKRankingsPagerView(idPrefix: "fst.test-pager", shell: shell)
        let host = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 466, height: 678))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        host.view.addSubview(pager)
        NSLayoutConstraint.activate([
            pager.leadingAnchor.constraint(equalTo: host.view.leadingAnchor),
            pager.trailingAnchor.constraint(equalTo: host.view.trailingAnchor),
            pager.centerYAnchor.constraint(equalTo: host.view.centerYAnchor),
        ])
        pager.show(RankingsPagerState(page: 1, totalPages: 3))
        host.view.layoutIfNeeded()

        #expect(pager.rowControlHeight == 48)
        let arrows = [
            "fst.test-pager.page-first",
            "fst.test-pager.page-previous",
            "fst.test-pager.page-next",
            "fst.test-pager.page-last",
        ].compactMap { element(UKPagerArrowButton.self, identifier: $0, in: pager) }
        #expect(arrows.count == 4)
        #expect(arrows.allSatisfy { abs($0.bounds.height - 48) <= 0.5 })
        #expect(arrows.allSatisfy { abs($0.bounds.width - 48) <= 0.5 })
        let first = try #require(element(
            UKPagerArrowButton.self,
            identifier: "fst.test-pager.page-first",
            in: pager
        ))
        #expect(!first.isEnabled)
        first.updateConfiguration()
        #expect(first.configuration?.baseForegroundColor == BrandUIColors.textDisabled)

        let badge = try #require(element(
            UKPagerBadge.self,
            identifier: "fst.test-pager.page-info",
            in: pager
        ))
        #expect(badge.accessibilityLabel == "Page")
        #expect(badge.accessibilityTraits.contains(.adjustable))
        #expect(badge.accessibilityValue == "1 of 3")
        var destinations: [Int] = []
        pager.onChange = { destinations.append($0) }
        badge.accessibilityIncrement()
        #expect(destinations == [2])

        let order = try #require(pager.accessibilityElements as? [UIView])
        #expect(order.map(\.accessibilityIdentifier) == [
            "fst.test-pager.page-first",
            "fst.test-pager.page-previous",
            "fst.test-pager.page-info",
            "fst.test-pager.page-next",
            "fst.test-pager.page-last",
        ])
    }

    @Test("The pager uses the opaque fallback when glass is unavailable")
    func pagerMaterialFallback() throws {
        let key = "fst.accessibility.lessTransparency"
        let previous = UserDefaults.standard.object(forKey: key)
        defer {
            if let previous {
                UserDefaults.standard.set(previous, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        UserDefaults.standard.set(true, forKey: key)

        let pager = UKRankingsPagerView(idPrefix: "fst.test-pager", shell: nil)
        let frame = CGRect(x: 0, y: 0, width: 402, height: 100)
        pager.frame = frame
        pager.show(RankingsPagerState(page: 2, totalPages: 3))
        pager.layoutIfNeeded()
        let next = try #require(element(
            UKPagerArrowButton.self,
            identifier: "fst.test-pager.page-next",
            in: pager
        ))
        next.updateConfiguration()
        #expect(next.configuration?.baseBackgroundColor == BrandUIColors.cardBackground)
        #expect(next.configuration?.background.strokeWidth == 1)
        #expect(!descendants(of: pager).contains { $0 is UKCardView })
    }

    @Test("Band Rankings groups arrows and its switcher on page-tool plates")
    func floatingBarUsesPageToolPlates() throws {
        let bar = UKRankingsFloatingBar(
            idPrefix: "fst.test-band",
            menuIdentifier: "fst.test-band.size",
            menuIcon: "person.2",
            shell: nil
        )
        let host = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 600, height: 200))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        host.view.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: host.view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: host.view.trailingAnchor),
            bar.centerYAnchor.constraint(equalTo: host.view.centerYAnchor),
        ])
        bar.show(
            state: RankingsPagerState(page: 1, totalPages: 3),
            menu: UIMenu(children: []),
            menuTitle: "Duos",
            verticalBar: false
        )
        host.view.layoutIfNeeded()

        let views = descendants(of: bar)
        #expect(views.filter { $0 is UKPageToolPlate }.count == 2)
        #expect(!views.contains { $0 is UKCardView })
        let order = try #require(bar.accessibilityElements as? [UIView])
        #expect(order.count == 2)
        #expect(order.first?.accessibilityIdentifier == "fst.test-band.pager")
        #expect(order.last?.accessibilityIdentifier == "fst.test-band.size")
    }

    @Test("The text pager widens to show the full page label", arguments: [393.0, 466.0])
    func pagerBadgeFitsFullLabel(_ width: CGFloat) throws {
        let shell = UKShellState()
        shell.layout = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: width, height: 852), widthClass: .compact
        ))
        let pager = UKRankingsPagerView(idPrefix: "fst.test-pager", shell: shell)
        pager.show(RankingsPagerState(page: 12_345, totalPages: 34_757))
        let (host, window) = host(pager, width: width)
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()

        let badge = try #require(element(
            UKPagerBadge.self, identifier: "fst.test-pager.page-info", in: pager
        ))
        let label = try #require(descendants(of: badge).compactMap { $0 as? UILabel }.first)
        #expect(label.text == "12,345 / 34,757")
        #expect(label.textRect(forBounds: label.bounds, limitedToNumberOfLines: 1).width + 0.5
                >= label.intrinsicContentSize.width)
        #expect(badge.bounds.width + 0.5 >= label.intrinsicContentSize.width + 28)
        #expect(badge.accessibilityValue == "12,345 of 34,757")
    }

    @Test("The floating bar badge widens to show the full page label")
    func floatingBarBadgeFitsFullLabel() throws {
        let bar = UKRankingsFloatingBar(
            idPrefix: "fst.test-band",
            menuIdentifier: "fst.test-band.size",
            menuIcon: "person.2",
            shell: nil
        )
        bar.show(
            state: RankingsPagerState(page: 12_345, totalPages: 34_757),
            menu: UIMenu(children: []), menuTitle: "Duos", verticalBar: false
        )
        let (host, window) = host(bar, width: 600)
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()

        let badge = try #require(element(
            UKPagerBadge.self, identifier: "fst.test-band.page-info", in: bar
        ))
        let label = try #require(descendants(of: badge).compactMap { $0 as? UILabel }.first)
        #expect(label.text == "12,345 / 34,757")
        #expect(label.textRect(forBounds: label.bounds, limitedToNumberOfLines: 1).width + 0.5
                >= label.intrinsicContentSize.width)
        #expect(badge.bounds.width + 0.5 >= label.intrinsicContentSize.width + 12)
    }

    @Test("Page-tool plates never drive layout")
    func platesNeverDriveLayout() {
        let plate = UKPageToolPlate(surface: .floating)
        for axis in [NSLayoutConstraint.Axis.horizontal, .vertical] {
            #expect(plate.contentHuggingPriority(for: axis) == .fittingSizeLevel)
            #expect(plate.contentCompressionResistancePriority(for: axis) == .fittingSizeLevel)
        }
    }

    @Test("Circular pager arrow buttons keep their chevron inside the 44 pt circle at AX5")
    func arrowButtonCapsSymbolSizeAtLargestText() throws {
        let button = UKPagerArrowButton(
            symbol: "chevron.forward", label: "Next",
            identifier: "fst.test-arrow.next", framed: true
        )
        button.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        let host = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 200, height: 200))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        host.view.addSubview(button)
        NSLayoutConstraint.activate([
            button.centerXAnchor.constraint(equalTo: host.view.centerXAnchor),
            button.centerYAnchor.constraint(equalTo: host.view.centerYAnchor),
        ])
        host.view.layoutIfNeeded()
        button.updateConfiguration()

        let imageSize = try #require(button.imageView?.image?.size)
        #expect(abs(button.bounds.width - 44) <= 0.5)
        #expect(abs(button.bounds.height - 44) <= 0.5)
        #expect(imageSize.height <= 26)
        #expect(imageSize.width <= 26)
    }

    private func host(_ content: UIView, width: CGFloat) -> (UIViewController, UIWindow) {
        let host = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 200))
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: host.view.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: host.view.trailingAnchor),
            content.centerYAnchor.constraint(equalTo: host.view.centerYAnchor),
        ])
        return (host, window)
    }

    private func element<T: UIView>(
        _ type: T.Type,
        identifier: String,
        in root: UIView
    ) -> T? {
        descendants(of: root).compactMap { $0 as? T }
            .first { $0.accessibilityIdentifier == identifier }
    }

    private func descendants(of root: UIView) -> [UIView] {
        [root] + root.subviews.flatMap(descendants(of:))
    }
}
#endif
