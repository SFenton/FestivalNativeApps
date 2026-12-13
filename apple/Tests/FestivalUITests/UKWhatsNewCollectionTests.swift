#if DEBUG && os(iOS)
import FestivalCore
import SwiftUI
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("UIKit What's New collection", .serialized)
struct UKWhatsNewCollectionTests {
    @Test("The list virtualizes notes in flat, stack-free cells")
    func listVirtualizesWithoutStacks() throws {
        let page = UKWhatsNewViewController(
            version: "test", entries: manyEntries(count: 40), onDismiss: {}
        )
        let window = host(page, size: CGSize(width: 402, height: 720))
        defer { window.isHidden = true }
        let collection = page.debugCollection

        collection.collectionViewLayout.invalidateLayout()
        collection.layoutIfNeeded()
        #expect(collection.accessibilityIdentifier == "fst.whats-new.list")
        #expect(collection.numberOfItems(inSection: 0) > collection.visibleCells.count)
        #expect(collection.visibleCells.count > 0)
        #expect(collection.visibleCells.allSatisfy {
            descendants(of: UIStackView.self, in: $0.contentView).isEmpty
        })
    }

    @Test("Scrolling real release notes keeps every cell height bounded")
    func scrollingReleaseNotesKeepsCellHeightsBounded() {
        let page = UKWhatsNewViewController(
            version: "0.1.0", entries: Changelog.displayEntries(), onDismiss: {}
        )
        let sheet = UKSheetNavigationController(
            root: page, title: "What's New · 0.1.0", closeIdentifier: "fst.test.whats-new.close"
        )
        let window = host(sheet, size: CGSize(width: 402, height: 874))
        defer { window.isHidden = true }
        sheet.viewDidAppear(false)
        let collection = page.debugCollection
        collection.layoutIfNeeded()
        for offset in stride(from: CGFloat(0), through: 1600, by: 160) {
            collection.setContentOffset(CGPoint(x: 0, y: offset), animated: false)
            collection.layoutIfNeeded()
            for cell in collection.visibleCells {
                let diag: String
                if let bullet = cell as? UKWhatsNewBulletCell {
                    diag = "text.frame=\(bullet.debugText.frame) pmw=\(bullet.debugText.preferredMaxLayoutWidth) dot.frame=\(bullet.debugDot.frame) dot.ics=\(bullet.debugDot.intrinsicContentSize) contentView=\(bullet.contentView.frame)"
                } else {
                    diag = "contentView=\(cell.contentView.frame)"
                }
                #expect(
                    cell.frame.height > 10 && cell.frame.height < 220,
                    "Unexpected cell height \(cell.frame.height) at offset \(offset) for \(type(of: cell)) frame=\(cell.frame) \(diag)"
                )
            }
        }
    }

    @Test("iOS 26 leaves the native top edge active without per-row masks")
    func nativeEdgeReplacesGradientMasks() throws {
        let page = UKWhatsNewViewController(
            version: "test", entries: manyEntries(count: 40), onDismiss: {}
        )
        let sheet = UKSheetNavigationController(
            root: page, title: "What's New", closeIdentifier: "fst.test.whats-new.close"
        )
        let window = host(sheet, size: CGSize(width: 402, height: 720))
        defer { window.isHidden = true }
        sheet.viewDidAppear(false)
        let collection = page.debugCollection
        collection.setContentOffset(CGPoint(x: 0, y: 180), animated: false)
        collection.layoutIfNeeded()

        if #available(iOS 26.0, *) {
            #expect(!collection.topEdgeEffect.isHidden)
            #expect(collection.visibleCells.allSatisfy {
                $0.contentView.layer.mask == nil
            })
        }
    }

    @Test("Cells early-out equal bindings and share one trait typography bundle")
    func cellsReuseBindingsAndTypography() {
        UKWhatsNewTypography.debugResetCache()
        let traits = UITraitCollection(preferredContentSizeCategory: .large)
        let headingItem = UKWhatsNewItem(
            identifier: "heading", kind: .entryHeading, text: "Release", topSpacing: 0
        )
        let bulletItem = UKWhatsNewItem(
            identifier: "bullet", kind: .bullet, text: "A release note.", topSpacing: 10
        )
        let heading = UKWhatsNewHeadingCell(frame: .zero)
        let bullet = UKWhatsNewBulletCell(frame: .zero)

        heading.configure(headingItem, traits: traits)
        heading.configure(headingItem, traits: traits)
        bullet.configure(bulletItem, traits: traits)
        bullet.configure(bulletItem, traits: traits)

        #expect(heading.debugFullConfigureCount == 1)
        #expect(bullet.debugFullConfigureCount == 1)
        #expect(UKWhatsNewTypography.debugCacheCount == 1)
    }

    @Test("Flattening preserves the stack's semantic spacing")
    func flattenPreservesStackSpacing() {
        let entries = [
            ChangelogEntry(heading: "First", sections: [
                ChangelogSection(title: "Songs", items: ["One", "Two"]),
                ChangelogSection(title: "", items: ["Three"]),
            ]),
            ChangelogEntry(heading: "Second", sections: [
                ChangelogSection(title: "General", items: ["Four"])
            ]),
        ]

        let items = UKWhatsNewItem.flatten(entries)
        #expect(items.map(\.topSpacing) == [0, 16, 10, 10, 16, 28, 16, 10])
        #expect(items.map(\.kind) == [
            .entryHeading, .sectionHeading, .bullet, .bullet,
            .bullet, .entryHeading, .sectionHeading, .bullet,
        ])
    }

    @Test("Headings hug their text and bullets hide the glyph at accessibility text sizes")
    func cellsPreserveAccessibilityAtAX5() throws {
        let large = UITraitCollection(preferredContentSizeCategory: .large)
        let heading = UKWhatsNewHeadingCell(frame: .zero)
        let headingItem = UKWhatsNewItem(
            identifier: "heading", kind: .sectionHeading, text: "Songs", topSpacing: 0
        )
        heading.configure(headingItem, traits: large)
        fit(heading, width: 320)
        #expect(heading.debugLabel.frame.minX == heading.contentView.bounds.minX)
        #expect(heading.debugLabel.frame.width < heading.contentView.bounds.width)
        #expect(heading.debugLabel.accessibilityTraits.contains(.header))

        let bullet = UKWhatsNewBulletCell(frame: .zero)
        let bulletItem = UKWhatsNewItem(
            identifier: "bullet", kind: .bullet,
            text: "A long release note that must wrap at the collection column width without clipping.",
            topSpacing: 10
        )
        let standardBullet = UKWhatsNewBulletCell(frame: .zero)
        standardBullet.configure(bulletItem, traits: large)
        let standardFitted = fit(standardBullet, width: 240)
        bullet.traitOverrides.preferredContentSizeCategory =
            .accessibilityExtraExtraExtraLarge
        bullet.updateTraitsIfNeeded()
        bullet.configure(bulletItem, traits: bullet.traitCollection)
        let fitted = fit(bullet, width: 240)
        #expect(fitted.size.height > standardFitted.size.height)
        #expect(bullet.debugText.numberOfLines == 0)
        #expect(bullet.debugText.bounds.width <= bullet.contentView.bounds.width)
        #expect(bullet.debugText.attributedText?.string == bulletItem.text)
        #expect(bullet.debugDot.text == "\u{2022}")
        #expect(!bullet.debugDot.isAccessibilityElement)
        #expect(bullet.debugDot.accessibilityElementsHidden)
        #expect(bullet.accessibilityElements?.count == 1)
        #expect(bullet.accessibilityElements?.first as? UILabel === bullet.debugText)

        // Zero-width layout before self-sizing must never clamp wrap width to 1 pt.
        let prefetched = UKWhatsNewBulletCell(frame: .zero)
        prefetched.configure(bulletItem, traits: large)
        prefetched.layoutIfNeeded()
        let prefetchedFitted = fit(prefetched, width: 240)
        #expect(abs(prefetchedFitted.size.height - standardFitted.size.height) <= 1)

        // Reusing a narrow heading for a longer heading must wrap at the column width, not the old width.
        let longer = UKWhatsNewItem(
            identifier: "heading-2", kind: .sectionHeading, text: "Song Details", topSpacing: 16
        )
        heading.configure(longer, traits: large)
        fit(heading, width: 320)
        #expect(heading.debugLabel.frame.width > 80)
    }

    @Test("The folded Duo rail removes only the bottom Dismiss bar")
    func foldedRailOwnsDismissal() throws {
        let page = UKWhatsNewViewController(version: "test", entries: [], onDismiss: {})
        let window = host(page, size: CGSize(width: 466, height: 678))
        defer { window.isHidden = true }
        let folded = DeviceLayout.resolve(
            LayoutSignals(
                size: CGSize(width: 466, height: 678), widthClass: .compact,
                safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84),
                verticalBarEdge: .trailing, hinge: .closed
            )
        )

        page.debugUpdateDismissBar(for: .standardPhone)
        #expect(page.debugDismissBarIsVisible)
        page.debugUpdateDismissBar(for: folded)
        #expect(!page.debugDismissBarIsVisible)
    }

    @Test("Reflow capture resolves the same semantic note frame")
    func reflowPreservesLeadingItem() throws {
        let page = UKWhatsNewViewController(
            version: "test", entries: manyEntries(count: 40), onDismiss: {}
        )
        let window = host(page, size: CGSize(width: 466, height: 400))
        defer { window.isHidden = true }
        let collection = page.debugCollection
        collection.setContentOffset(CGPoint(x: 0, y: 560), animated: false)
        collection.layoutIfNeeded()

        let position = try #require(page.ukScrollReflowPosition(in: collection))
        let frame = try #require(page.ukScrollReflowFrame(
            for: position.anchor, in: collection
        ))
        let top = collection.contentOffset.y + collection.adjustedContentInset.top
        #expect(abs((frame.minY - top) - position.viewportY) <= 0.5)
    }

    @Test("Pull-down offset observation exists only during an active pan")
    func pullObserverIsDragScoped() {
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.contentSize = CGSize(width: 320, height: 1_200)
        var dismissals = 0
        let pull = UKPullDownToDismiss(scrollView: scroll) { dismissals += 1 }

        scroll.contentOffset = CGPoint(x: 0, y: -70)
        #expect(!pull.debugObservesContentOffset)
        #expect(pull.debugMaxPull == 0)

        pull.debugPanStateDidChange(.began)
        #expect(pull.debugObservesContentOffset)
        #expect(pull.debugMaxPull == 70)
        scroll.contentOffset = CGPoint(x: 0, y: 20)
        #expect(pull.debugMaxPull == 70)
        scroll.contentOffset = CGPoint(x: 0, y: -(PullDownToDismiss.threshold - 1))
        pull.debugPanStateDidChange(.ended)
        #expect(!pull.debugObservesContentOffset)
        #expect(dismissals == 0)

        pull.debugPanStateDidChange(.began)
        scroll.contentOffset = CGPoint(x: 0, y: -PullDownToDismiss.threshold)
        pull.debugPanStateDidChange(.ended)
        #expect(dismissals == 1)
        pull.debugPanStateDidChange(.began)
        scroll.contentOffset = CGPoint(x: 0, y: -120)
        pull.debugPanStateDidChange(.cancelled)
        #expect(dismissals == 1)
    }

    @Test("Re-scrolling the real release notes skips cell rebinds via the identity pool")
    func rescrollingSkipsRebinds() throws {
        let page = UKWhatsNewViewController(
            version: "0.1.0", entries: Changelog.displayEntries(), onDismiss: {}
        )
        let window = host(page, size: CGSize(width: 402, height: 874))
        defer { window.isHidden = true }
        let collection = page.debugCollection
        collection.layoutIfNeeded()
        // Scroll through the entire changelog once so every item populates its identity slot.
        for offset in stride(from: CGFloat(0), through: 1600, by: 200) {
            collection.setContentOffset(CGPoint(x: 0, y: offset), animated: false)
            collection.layoutIfNeeded()
        }
        // Scroll back to top: identity-pooled cells must early-out with zero extra configures.
        collection.setContentOffset(.zero, animated: false)
        collection.layoutIfNeeded()
        for cell in collection.visibleCells {
            if let heading = cell as? UKWhatsNewHeadingCell {
                #expect(heading.debugFullConfigureCount == 1)
            } else if let bullet = cell as? UKWhatsNewBulletCell {
                #expect(bullet.debugFullConfigureCount == 1)
            }
        }
    }

    private func manyEntries(count: Int) -> [ChangelogEntry] {
        (0..<count).map { entry in
            ChangelogEntry(heading: "Release \(entry)", sections: [
                ChangelogSection(title: "Section \(entry)", items: [
                    "A note for release \(entry) that wraps to demonstrate virtualization and Dynamic Type.",
                    "A second note for release \(entry).",
                ])
            ])
        }
    }

    private func host(
        _ controller: UIViewController, size: CGSize
    ) -> UIWindow {
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.rootViewController = controller
        window.isHidden = false
        window.makeKeyAndVisible()
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        return window
    }

    @discardableResult
    private func fit(_ cell: UKSelfSizingCell, width: CGFloat) -> UICollectionViewLayoutAttributes {
        let proposed = UICollectionViewLayoutAttributes()
        proposed.frame = CGRect(x: 0, y: 0, width: width, height: 44)
        let fitted = cell.preferredLayoutAttributesFitting(proposed)
        cell.frame = fitted.frame
        cell.setNeedsLayout()
        cell.layoutIfNeeded()
        return fitted
    }

    private func descendants<T: UIView>(
        of type: T.Type, in root: UIView
    ) -> [T] {
        let direct = (root as? T).map { [$0] } ?? []
        return root.subviews.reduce(into: direct) {
            $0.append(contentsOf: descendants(of: type, in: $1))
        }
    }
}
#endif
