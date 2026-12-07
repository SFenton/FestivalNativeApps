#if DEBUG && os(iOS)
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("UIKit Rivals sections")
struct UKRivalsSectionLayoutTests {
    @Test("The hub keeps Song, Instrument and Leaderboard order")
    func sectionOrderAndQuickLinksStayAligned() {
        let sections = UKRivalsHubSection.allCases
        let plan = UKRivalsHubSectionPlan(
            song: [String](),
            instrument: ["Lead"],
            leaderboard: ["Lead"]
        )

        #expect(sections.map(\.title) == [
            "Song Rivals", "Instrument Rivals", "Leaderboard Rivals",
        ])
        #expect(sections.map(\.identifier) == [
            "song-rivals", "instrument-rivals", "leaderboard-rivals",
        ])
        #expect(plan.values(for: .song).isEmpty)
        #expect(plan.values(for: .instrument) == ["Lead"])
        #expect(plan.values(for: .leaderboard) == ["Lead"])
    }

    @Test("A reusable pinned heading is one accessible header")
    func pinnedHeaderOwnsOneHeadingElement() {
        let header = UKPinnedSectionHeaderView()
        header.configure(
            title: "Instrument Rivals",
            identifier: "fst.rivals.section.instrument-rivals",
            hingeProvider: { nil }
        )
        header.frame = CGRect(x: 0, y: 0, width: 360, height: 40)
        header.layoutIfNeeded()

        #expect(header.isAccessibilityElement)
        #expect(header.accessibilityTraits.contains(.header))
        #expect(header.accessibilityLabel == "Instrument Rivals")
        #expect(
            header.accessibilityIdentifier
                == "fst.rivals.section.instrument-rivals"
        )
    }

    @Test("A reused section cannot detach the view now owned by another cell")
    func reusedHostDetachesOnlyItsOwnView() {
        let first = UKRivalsSectionCell()
        let second = UKRivalsSectionCell()
        let view = UIView()

        first.host(view)
        second.host(view)
        first.prepareForReuse()

        #expect(view.superview === second.contentView)
    }

    @Test("Scrolled section grids keep every card in its own stable cell")
    func scrolledSectionsKeepCardsInsideTheirCells() {
        let harness = UKRivalsCollectionHarness()

        for offset in [
            0,
            harness.collection.bounds.height,
            max(0, harness.collection.contentSize.height - harness.collection.bounds.height),
            0,
        ] {
            harness.collection.setContentOffset(
                CGPoint(x: 0, y: offset), animated: false
            )
            harness.collection.layoutIfNeeded()
            harness.assertVisibleCardsDoNotOverlap()
        }
    }

    @Test("Cards fade under their pinned heading without masking a fresh landing")
    func cardsFadeUnderPinnedHeading() {
        let harness = UKRivalsCollectionHarness()
        let section = UKRivalsHubSection.instrument
        let path = IndexPath(item: 0, section: section.rawValue)
        let maximum = Int((
            harness.collection.contentSize.height
                - harness.collection.bounds.height
        ).rounded())
        var sawPinnedHeading = false
        var sawGradient = false
        for value in stride(from: 0, through: maximum, by: 10) {
            harness.collection.setContentOffset(
                CGPoint(x: 0, y: value), animated: false
            )
            harness.collection.layoutIfNeeded()
            let pinLine = harness.collection.bounds.minY
                + harness.collection.adjustedContentInset.top
            if let heading = harness.collection.supplementaryView(
                forElementKind: UKPinnedSectionHeaderView.kind, at: path
            ) {
                let frame = heading.convert(heading.bounds, to: harness.collection)
                sawPinnedHeading = sawPinnedHeading
                    || abs(frame.minY - pinLine) <= 1
            }
            sawGradient = sawGradient || harness.collection.visibleCells.contains {
                $0.contentView.layer.mask is CAGradientLayer
            }
            if sawPinnedHeading && sawGradient { break }
        }
        #expect(sawPinnedHeading)
        #expect(sawGradient)
    }

    @Test("A covered Rivals card leaves the accessibility tree and resets on reuse")
    func coveredCardIsHiddenFromAccessibilityAndReuseClearsIt() {
        let cell = UKRivalsSectionCell(
            frame: CGRect(x: 0, y: 0, width: 360, height: 180)
        )
        let hosted = UIView(frame: cell.contentView.bounds)
        cell.host(hosted)
        cell.layoutIfNeeded()
        cell.updateFade(
            frame: CGRect(x: 0, y: -140, width: 360, height: 180),
            edge: 50, visibleTop: -100, fadeDepth: 40
        )
        #expect(cell.hiddenInCut)
        #expect(cell.accessibilityElementsHidden)
        #expect(!cell.isUserInteractionEnabled)

        cell.prepareForReuse()
        #expect(!cell.hiddenInCut)
        #expect(!cell.accessibilityElementsHidden)
        #expect(cell.isUserInteractionEnabled)
        #expect(cell.contentView.layer.mask == nil)
    }

    @Test("Quick Links reaches an offscreen collection section")
    func quickLinksReachesOffscreenSection() async throws {
        let harness = UKRivalsCollectionHarness()
        let target = UKRivalsHubSection.leaderboard
        let targetPath = IndexPath(item: 0, section: target.rawValue)
        let initial = try #require(
            UKRivalsViewController.navigationHeaderFrame(
                in: harness.collection, for: target
            )
        )
        #expect(harness.collection.cellForItem(at: targetPath) == nil)
        #expect(initial.minY > harness.collection.bounds.maxY)

        let controller = QuickLinksController()
        let binding = UKQuickLinks(
            controller: controller,
            title: "Quick Links",
            sections: UKRivalsHubSection.allCases.map(\.quickLink),
            activationOffset: 0
        )
        binding.attach(to: harness.collection, rect: { id in
            guard let section = UKRivalsHubSection.allCases.first(
                where: { $0.identifier == id }
            ) else { return nil }
            return UKRivalsViewController.navigationHeaderFrame(
                in: harness.collection, for: section
            )
        })

        controller.jump(to: target.identifier)
        let deadline = ContinuousClock.now + .seconds(2)
        while harness.collection.cellForItem(at: targetPath) == nil,
              ContinuousClock.now < deadline {
            harness.collection.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }

        #expect(harness.collection.cellForItem(at: targetPath) != nil)
        let landed = try #require(
            UKRivalsViewController.navigationHeaderFrame(
                in: harness.collection, for: target
            )
        )
        let viewport = CGRect(origin: harness.collection.contentOffset, size: harness.collection.bounds.size)
        #expect(viewport.intersects(landed))
        #expect(controller.activeID == target.identifier)
    }
}

@MainActor
private final class UKRivalsCollectionHarness {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 420))
    let controller = UIViewController()
    let collection: UKPinnedFadeCollectionView
    let dataSource: UICollectionViewDiffableDataSource<
        UKRivalsHubSection, UKRivalsHubItem
    >
    let sections: [UKRivalsHubSection: [UIView]]

    init() {
        let collection = UKPinnedFadeCollectionView(
            frame: window.bounds,
            collectionViewLayout: UKRivalsViewController.makeCollectionLayout()
        )
        collection.didLayOutRows = { [weak collection] in
            guard let collection else { return }
            UKPinnedRowFade.update(
                in: collection,
                headingKind: UKPinnedSectionHeaderView.kind,
                depthAnchor: .pinnedSection(contentGap: 12)
            )
        }
        self.collection = collection
        let retainedSections = Dictionary(
            uniqueKeysWithValues: UKRivalsHubSection.allCases.map { section in
                let counts = [4, 8, 6]
                let cards = (0..<counts[section.rawValue]).map { index in
                    Self.card(for: section, index: index)
                }
                return (section, cards)
            }
        )
        sections = retainedSections
        var reuse = UKIdentityReusePool<UKRivalsHubSection>(
            identifierPrefix: "UKRivalsSectionCellTest",
            capacity: UKRivalsHubSection.allCases.count + 1
        )
        let identifiers = Dictionary(
            uniqueKeysWithValues: UKRivalsHubSection.allCases.map {
                ($0, reuse.identifier(for: $0))
            }
        )
        for identifier in reuse.allIdentifiers {
            collection.register(
                UKRivalsSectionCell.self,
                forCellWithReuseIdentifier: identifier
            )
        }
        collection.register(
            UKPinnedSectionHeaderView.self,
            forSupplementaryViewOfKind: UKPinnedSectionHeaderView.kind,
            withReuseIdentifier: UKPinnedSectionHeaderView.kind
        )
        dataSource = UICollectionViewDiffableDataSource(
            collectionView: collection
        ) { collection, path, item in
            let cell = collection.dequeueReusableCell(
                withReuseIdentifier: identifiers[item.section]!,
                for: path
            ) as! UKRivalsSectionCell
            cell.host(retainedSections[item.section]![item.index])
            return cell
        }
        dataSource.supplementaryViewProvider = { collection, kind, path in
            guard let section = UKRivalsHubSection(rawValue: path.section),
                  kind == UKPinnedSectionHeaderView.kind else { return nil }
            let header = collection.dequeueReusableSupplementaryView(
                ofKind: kind, withReuseIdentifier: kind, for: path
            ) as! UKPinnedSectionHeaderView
            header.configure(
                title: section.title,
                identifier: "fst.rivals.section.\(section.identifier)",
                hingeProvider: { nil }
            )
            return header
        }
        controller.view.frame = window.bounds
        controller.view.addSubview(collection)
        window.rootViewController = controller
        window.isHidden = false

        var snapshot = NSDiffableDataSourceSnapshot<
            UKRivalsHubSection, UKRivalsHubItem
        >()
        snapshot.appendSections(UKRivalsHubSection.allCases)
        for section in UKRivalsHubSection.allCases {
            snapshot.appendItems(
                retainedSections[section]!.indices.map {
                    UKRivalsHubItem(section: section, index: $0)
                },
                toSection: section
            )
        }
        dataSource.apply(snapshot, animatingDifferences: false)
        controller.view.layoutIfNeeded()
        collection.layoutIfNeeded()
    }

    func assertVisibleCardsDoNotOverlap() {
        var frames: [CGRect] = []
        for cell in collection.visibleCells {
            guard let path = collection.indexPath(for: cell),
                  let section = UKRivalsHubSection(rawValue: path.section),
                  let item = dataSource.itemIdentifier(for: path),
                  let hosted = cell.contentView.subviews.first else {
                Issue.record("A visible section must own its retained host")
                continue
            }
            #expect(item.section == section)
            #expect(
                hosted.accessibilityIdentifier
                    == "fst.test.rivals.\(section.identifier).card.\(item.index)"
            )
            let inCell = hosted.convert(hosted.bounds, to: cell.contentView)
            #expect(cell.contentView.bounds.contains(inCell))
            frames.append(cell.convert(cell.contentView.bounds, to: collection))
        }
        for (index, first) in frames.enumerated() {
            for second in frames.dropFirst(index + 1) {
                #expect(!first.intersects(second))
            }
        }
    }

    private static func card(
        for section: UKRivalsHubSection, index: Int
    ) -> UIView {
        let rows = (0..<4).map { row in
            UKLabel(
                "Rival \(section.rawValue + 1).\(index + 1).\(row + 1)",
                style: .body
            )
        }
        let card = UKRivalCards.section(
            title: "Card \(index + 1)",
            rows: rows,
            action: UKProfilePurpleActionButton(
                title: "View All Rivals",
                identifier: "fst.test.rivals.\(section.identifier).action.\(index)",
                card: "Card \(index + 1)"
            )
        )
        card.accessibilityIdentifier =
            "fst.test.rivals.\(section.identifier).card.\(index)"
        return card
    }
}
#endif
