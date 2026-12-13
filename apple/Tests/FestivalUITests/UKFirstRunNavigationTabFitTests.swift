#if os(iOS)
@testable import FestivalCore
import FestivalDesign
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("UIKit first-run navigation tab fit", .serialized)
struct UKFirstRunNavigationTabFitTests {
    private enum Profile: String, CaseIterable {
        case none, player, band

        var tabCount: Int {
            self == .none ? 4 : 5
        }

        func minimumWidth(for layout: DeviceLayout) -> CGFloat {
            self == .none ? 320 : 356
        }

        var itemIDs: [String] {
            switch self {
            case .none:
                ["songs", "leaderboards", "settings", "search"]
            case .player:
                ["songs", "suggestions", "compete", "settings", "search"]
            case .band:
                ["songs", "suggestions", "leaderboards", "settings", "search"]
            }
        }

        var titles: [String] {
            switch self {
            case .none:
                ["Songs", "Leaderboards", "Settings", "Search"]
            case .player:
                ["Songs", "Suggestions", "Compete", "Settings", "Search"]
            case .band:
                ["Songs", "Suggestions", "Leaderboards", "Settings", "Search"]
            }
        }

        /// Creates a session for one of the three public tab policies without network reads.
        @MainActor
        func session() throws -> FestivalSession {
            switch self {
            case .none:
                return FestivalSession(factory: { throw FestivalAPIError.invalidResource })
            case .player:
                let result = try JSONDecoder().decode(PlayerSearchResult.self, from: Data("""
                {"accountId":"fixture-player-1","displayName":"Fixture Player 1"}
                """.utf8))
                return FestivalSession(
                    factory: { throw FestivalAPIError.invalidResource },
                    debugSelectedPlayer: try SelectedPlayerIdentity(searchResult: result)
                )
            case .band:
                return FestivalSession(
                    factory: { throw FestivalAPIError.invalidResource },
                    debugSelectedBand: SelectedBandIdentity(
                        bandType: .duets,
                        teamKey: "aaa111:bbb222",
                        displayName: "Fixture Duo"
                    )
                )
            }
        }
    }

    private enum Container: String, CaseIterable {
        case seLandscape = "SE-landscape"
        case proMaxLandscape = "ProMax-landscape"
        case duoFoldedPortrait = "Duo-folded-portrait"
        case duoFoldedLandscape = "Duo-folded-landscape"
        case duoUnfoldedLandscape = "Duo-unfolded-landscape"

        var bodySize: CGSize {
            switch self {
            case .seLandscape: CGSize(width: 667, height: 375)
            case .proMaxLandscape: CGSize(width: 852, height: 393)
            case .duoFoldedPortrait: CGSize(width: 396, height: 678)
            case .duoFoldedLandscape: CGSize(width: 608, height: 466)
            case .duoUnfoldedLandscape: CGSize(width: 881, height: 669)
            }
        }

        var verticalSizeClass: UIUserInterfaceSizeClass {
            switch self {
            case .seLandscape, .proMaxLandscape: .compact
            case .duoFoldedPortrait, .duoFoldedLandscape, .duoUnfoldedLandscape: .regular
            }
        }

        /// Resolves the native shell layout for this representative safe-body geometry.
        var layout: DeviceLayout {
            switch self {
            case .seLandscape:
                return DeviceLayout(
                    pose: .standard, orientation: .landscape,
                    widthClass: .compact, sectionChrome: .tabBar,
                    contentArrangement: .stack, overlayInsets: .init(), foldFrame: nil,
                    hingeFrame: nil, safeAreaInsets: .init(), size: bodySize
                )
            case .proMaxLandscape:
                return DeviceLayout(
                    pose: .standard, orientation: .landscape,
                    widthClass: .regular, sectionChrome: .tabBar,
                    contentArrangement: .stack, overlayInsets: .init(), foldFrame: nil,
                    hingeFrame: nil, safeAreaInsets: .init(), size: bodySize
                )
            case .duoFoldedPortrait:
                return DeviceLayout(
                    pose: .folded, orientation: .portrait,
                    widthClass: .compact, sectionChrome: .verticalBar(.trailing),
                    contentArrangement: .stack, overlayInsets: .init(), foldFrame: nil,
                    hingeFrame: nil, safeAreaInsets: .init(), size: bodySize
                )
            case .duoFoldedLandscape:
                return DeviceLayout(
                    pose: .folded, orientation: .landscape,
                    widthClass: .compact, sectionChrome: .verticalBar(.trailing),
                    contentArrangement: .stack, overlayInsets: .init(), foldFrame: nil,
                    hingeFrame: nil, safeAreaInsets: .init(), size: bodySize
                )
            case .duoUnfoldedLandscape:
                return DeviceLayout(
                    pose: .unfolded, orientation: .landscape,
                    widthClass: .regular, sectionChrome: .verticalBar(.trailing),
                    contentArrangement: .stack, overlayInsets: .init(), foldFrame: nil,
                    hingeFrame: nil, safeAreaInsets: .init(), size: bodySize
                )
            }
        }

        /// Returns the carousel's asymmetric margins beside a system rail or tab bar.
        var margins: (leading: Double, trailing: Double) {
            switch layout.sectionChrome {
            case .verticalBar(.leading): (0, 24)
            case .verticalBar(.trailing): (24, 0)
            default: (24, 24)
            }
        }
    }

    /// Runs every responsive view lookup while retaining the actual hosted hierarchy.
    private static func descendants(of view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants(of: $0) }
    }

    /// Resolves the traits used by a real UIKit view at one requested text size.
    private static func traits(for category: UIContentSizeCategory) -> UITraitCollection {
        let probe = UIView()
        probe.traitOverrides.preferredContentSizeCategory = category
        probe.updateTraitsIfNeeded()
        return probe.traitCollection
    }

    /// Finds the nearest tab-control ancestor for a rendered tab title.
    private static func tabControl(containing label: UILabel, below tabBar: UITabBar) -> UIControl? {
        var ancestor = label.superview
        while let view = ancestor, view !== tabBar {
            if let control = view as? UIControl { return control }
            ancestor = view.superview
        }
        return nil
    }

    /// Hosts the production demo, applies the resolved stage and verifies names, state, order and fit.
    private static func expectTabFit(
        profile: Profile,
        container: Container,
        category: UIContentSizeCategory,
        width: CGFloat,
        height: CGFloat,
        session: FestivalSession
    ) throws -> (barWidth: CGFloat, overflow: CGFloat) {
        let horizontalClass: UIUserInterfaceSizeClass =
            container.layout.widthClass == .regular ? .regular : .compact
        let verticalClass = container.verticalSizeClass
        let controller = UIViewController()
        controller.traitOverrides.preferredContentSizeCategory = category
        controller.traitOverrides.horizontalSizeClass = horizontalClass
        controller.traitOverrides.verticalSizeClass = verticalClass
        let window = UIWindow(frame: CGRect(
            x: 0, y: 0, width: max(width, 320), height: max(height, 120)
        ))
        window.traitOverrides.horizontalSizeClass = horizontalClass
        window.traitOverrides.verticalSizeClass = verticalClass
        window.rootViewController = controller
        let demo = UKFirstRunNavigationDemo(
            session: session, layout: { container.layout }
        )
        demo.traitOverrides.preferredContentSizeCategory = category
        demo.traitOverrides.horizontalSizeClass = horizontalClass
        demo.traitOverrides.verticalSizeClass = verticalClass
        controller.view.addSubview(demo)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        demo.frame = CGRect(x: 0, y: 0, width: width, height: max(height, 120))
        demo.updateTraitsIfNeeded()
        demo.firstRunDemoAvailableSizeDidChange(.init(
            size: demo.bounds.size, isSplit: width <= 360, reduceMotion: true
        ))
        demo.layoutIfNeeded()
        window.layoutIfNeeded()

        let tabBar = demo.debugTabBar
        let items = try #require(tabBar.items)
        #expect(tabBar.isHidden == false)
        #expect(demo.debugGlass.isHidden)
        #expect(demo.accessibilityElements as? [UIView] == [tabBar])
        #expect(items.count == profile.tabCount)
        #expect(items.map { $0.tag } == Array(0..<profile.tabCount))
        #expect(items.compactMap(\.accessibilityIdentifier) == profile.itemIDs.map {
            "fst.first-run.demo.songs-navigation.\($0)"
        })
        #expect(items.compactMap(\.title) == profile.titles)
        #expect(items.compactMap(\.accessibilityLabel) == profile.titles)
        #expect(items.allSatisfy { $0.accessibilityHint == "Selects this example destination." })
        #expect(items.allSatisfy { $0.accessibilityTraits.contains(.button) })
        #expect(tabBar.selectedItem === items.first)
        #expect(items.first?.accessibilityTraits.contains(.selected) == true)
        #expect(items.first?.accessibilityValue == "selected")
        #expect(items.dropFirst().allSatisfy { $0.accessibilityValue == "unselected" })

        let renderedLabels = descendants(of: tabBar).compactMap { $0 as? UILabel }
        var controls: [UIControl] = []
        var overflow: CGFloat = 0
        for title in profile.titles {
            let label = try #require(renderedLabels.first {
                !$0.isHidden && $0.alpha > 0 && $0.text == title
            }, "\(profile.rawValue) \(container.rawValue) \(category): missing \(title)")
            overflow = max(overflow, label.intrinsicContentSize.width - label.bounds.width)
            #expect(
                label.intrinsicContentSize.width <= label.bounds.width + 0.5,
                "\(profile.rawValue) \(container.rawValue) \(category): \(title) truncates at \(tabBar.bounds.width) pt"
            )
            if let control = tabControl(containing: label, below: tabBar) {
                controls.append(control)
            }
        }
        #expect(controls.count == profile.tabCount)
        #expect(controls.allSatisfy {
            $0.convert($0.bounds, to: tabBar).width >= 44
                && $0.convert($0.bounds, to: tabBar).height >= 44
        })
        let controlXs = controls.map { $0.convert($0.bounds, to: tabBar).minX }
        #expect(
            zip(controlXs, controlXs.dropFirst()).allSatisfy { $0 < $1 },
            "\(profile.rawValue) tab controls retain left-to-right visual order"
        )
        let controlLabels = controls.compactMap(\.accessibilityLabel)
        if !controlLabels.isEmpty {
            #expect(
                controlLabels == profile.titles,
                "\(profile.rawValue) tab controls retain visual/accessibility order"
            )
        }
        return (tabBar.bounds.width, max(0, overflow))
    }

    /// The 4-tab and 5-tab real bars fit at their declared minima in every supplied pose.
    @Test("Navigation tab labels and accessibility fit at 320 pt and 356 pt")
    func navigationTabsNeverTruncate() throws {
        let slide = try #require(
            FirstRunCatalog.slides(for: .songs).first { $0.id == "songs-navigation" }
        )
        let categories: [UIContentSizeCategory] = [
            .large, .accessibilityExtraExtraExtraLarge,
        ]
        var measurements: [String] = []
        for container in Container.allCases {
            for profile in Profile.allCases {
                let session = try profile.session()
                let expectedMinimum = profile.minimumWidth(for: container.layout)
                for category in categories {
                    let table = FirstRunDemoMetricsTable(
                        page: .songs, slides: [slide], session: session,
                        scoreHistoryEntries: []
                    )
                    let currentTraits = Self.traits(for: category)
                    let result = table.resolve(
                        containerSize: container.bodySize,
                        safeAreaInsets: .zero,
                        traits: currentTraits,
                        layout: container.layout,
                        leadingMargin: container.margins.leading,
                        trailingMargin: container.margins.trailing,
                        minimumNarrationLineHeight: 22
                    )
                    #expect(result.minimumDemoWidth == expectedMinimum)
                    #expect(result.plan.stage.width >= expectedMinimum)
                    if result.plan.arrangement == .split {
                        #expect(expectedMinimum <= 360, "S4 must stay below the split ceiling")
                        #expect(result.plan.stage.width <= 360)
                    }
                    measurements.append(
                        "S3 \(container.rawValue) \(profile.rawValue) \(category): "
                        + "\(result.plan.arrangement) stage="
                        + "\(Int(result.plan.stage.width.rounded()))x\(Int(result.plan.stage.height.rounded())) "
                        + "minimum=\(Int(result.minimumDemoWidth.rounded()))"
                    )

                    _ = try Self.expectTabFit(
                        profile: profile, container: container, category: category,
                        width: result.plan.stage.width, height: result.plan.stage.height,
                        session: session
                    )
                    let minimumFit = try Self.expectTabFit(
                        profile: profile, container: container, category: category,
                        width: expectedMinimum, height: 180,
                        session: session
                    )
                    if profile == .band {
                        measurements.append(
                            "S4 \(container.rawValue) \(category): "
                            + "minimum=\(Int(expectedMinimum.rounded())) "
                            + "bar=\(Int(minimumFit.barWidth.rounded())) "
                            + "overflow=\(String(format: "%.2f", minimumFit.overflow))"
                        )
                    }
                }
            }
        }
        Attachment<String>.record(
            measurements.joined(separator: "\n"), named: "S3-S4.txt"
        )
    }

    /// The narration getter resolves the current chrome before the demo receives a stage.
    @Test("Navigation narration is pure over the current Duo layout")
    func narrationUsesCurrentLayoutBeforeMeasurement() throws {
        var layout = Container.duoFoldedPortrait.layout
        let session = try Profile.band.session()
        let demo = UKFirstRunNavigationDemo(session: session, layout: { layout })

        #expect(demo.firstRunDemoNarrationDescription ==
            "Use the tabs along the edge of the screen to navigate the app. Select a player or band to enable even more options.")
        #expect(demo.firstRunDemoMetrics.minimumWidth == 356)
        layout = DeviceLayout(
            pose: .standard, orientation: .portrait,
            widthClass: .compact, sectionChrome: .tabBar,
            contentArrangement: .stack, overlayInsets: .init(), foldFrame: nil,
            hingeFrame: nil, safeAreaInsets: .init(), size: CGSize(width: 390, height: 700)
        )
        #expect(demo.firstRunDemoNarrationDescription ==
            "Use the bottom tabs to navigate the app. Select a player or band to enable even more options.")
        #expect(demo.firstRunDemoMetrics.minimumWidth == 356)
    }
}
#endif
