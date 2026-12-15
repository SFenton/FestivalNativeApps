#if DEBUG && os(iOS)
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("UIKit modal list shell", .serialized)
struct ModalListShellTests {
    private final class ListFixture: UKModalListViewController {
        let rows: [UIView]
        let titled: Bool
        let footer: String?
        var navRow: UIView?
        var destination: UKModalSubpage?
        var refreshCount = 0

        init(
            rows: Int = 12, titled: Bool = true, navigates: Bool = false,
            footer: String? = nil
        ) {
            self.rows = (0..<rows).map { index in
                let label = UKLabel("Row \(index)")
                label.heightAnchor.constraint(equalToConstant: 52).isActive = true
                label.accessibilityIdentifier = "fst.modal.row.\(index)"
                return label
            }
            self.titled = titled
            self.footer = footer
            super.init(nibName: nil, bundle: nil)
            if navigates {
                destination = UKModalSubpage { page in
                    page.addSection(rows: [page.noteRow("Sub-page")])
                }
            }
            listIdentifier = "fst.modal.test.form"
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func build() {
            var content = rows
            if let destination {
                let navigation = navigationRow(
                    "Details", identifier: "fst.modal.details", value: { "All" }
                ) { destination }
                navRow = navigation
                content.append(navigation)
            }
            addSection(
                titled ? "Section" : nil,
                identifier: titled ? "fst.modal.section" : nil,
                rows: content, footer: footer
            )
        }

        override func refresh() {
            refreshCount += 1
            super.refresh()
        }
    }

    private final class ResetFixture: UKModalListViewController {
        var reset = false

        override func build() {
            addResetSection(
                title: "Reset Filter Settings",
                hint: "Restore all filter options to their defaults.",
                identifier: "fst.modal.reset"
            ) { [unowned self] in reset = true }
        }
    }

    private final class RowRevealFixture: UKModalListViewController {
        let revealed = UKLabel("Revealed")

        override func build() {
            addSection(rows: [UKLabel("Always"), revealed])
            setRows([revealed], visible: false, animated: false)
        }

        func show(_ visible: Bool) {
            setRows([revealed], visible: visible, animated: false)
        }
    }

    private final class SelectorRevealFixture: UKModalListViewController {
        let first = UKLabel("First")
        let second = UKLabel("Second")

        override func build() {
            addSection(rows: [first, second])
            setRows([second], visible: false, animated: false)
        }

        func reveal(_ visible: Bool) {
            setRows([second], visible: visible, animated: false)
        }
    }

    @Test("A modal header has native pinning and a single heading element")
    func headerPinsAsOneHeading() {
        let size = NSCollectionLayoutSize(
            widthDimension: .fractionalWidth(1), heightDimension: .estimated(44)
        )
        let item = NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: size, elementKind: UICollectionView.elementKindSectionHeader,
            alignment: .top
        )
        UKModalSectionHeader.pin(item)
        #expect(item.pinToVisibleBounds)
        #expect(item.zIndex == 100)

        let header = UKModalSectionHeader()
        header.configure(
            title: "Details", identifier: "fst.modal.header", isFirst: true
        )
        #expect(header.isAccessibilityElement)
        #expect(header.accessibilityTraits.contains(.header))
        #expect(header.accessibilityTraits.contains(.staticText))
        #expect(header.accessibilityLabel == "Details")
        #expect(header.accessibilityIdentifier == "fst.modal.header")
    }

    @Test("Modal headings and footers align with the row content")
    func headingAndFooterAlignWithRowContent() throws {
        let fixture = ListFixture(rows: 1, footer: "Supporting footer text")
        let window = host(fixture, width: 402, height: 280)
        defer { window.isHidden = true }
        fixture.collection.layoutIfNeeded()

        let row = try #require(fixture.rows.first)
        let rowFrame = row.convert(row.bounds, to: fixture.collection)
        let header = try #require(fixture.collection.visibleSupplementaryViews(
            ofKind: UICollectionView.elementKindSectionHeader
        ).first)
        let heading = try #require(descendants(of: UKLabel.self, in: header)
            .first { $0.text == "Section" })
        let footer = try #require(fixture.collection.visibleSupplementaryViews(
            ofKind: UICollectionView.elementKindSectionFooter
        ).first)
        let footerLabel = try #require(descendants(of: UKLabel.self, in: footer)
            .first { $0.text == "Supporting footer text" })

        let headingFrame = heading.convert(heading.bounds, to: fixture.collection)
        let footerFrame = footerLabel.convert(footerLabel.bounds, to: fixture.collection)
        #expect(abs(headingFrame.minX - rowFrame.minX) <= 0.5)
        #expect(abs(footerFrame.minX - rowFrame.minX) <= 0.5)
        #expect(abs(rowFrame.minX - 36) <= 0.5)
    }

    @Test("A modal header's icon scales with its heading text")
    func headerIconScalesWithText() throws {
        let header = UKModalSectionHeader(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        header.configure(
            title: "Lead", icon: UIImage(systemName: "guitars"),
            identifier: "fst.modal.header", isFirst: true
        )
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        window.addSubview(header)
        defer { header.removeFromSuperview() }
        let icon = try #require(header.subviews.first?.subviews.first as? UIImageView)
        func fit(_ size: UIContentSizeCategory) {
            header.traitOverrides.preferredContentSizeCategory = size
            header.updateTraitsIfNeeded()
            header.frame.size = header.systemLayoutSizeFitting(
                CGSize(width: 320, height: 0), withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            )
            header.layoutIfNeeded()
        }

        fit(.large)
        #expect(abs(icon.bounds.width - 20) < 0.5)

        fit(.accessibilityExtraExtraExtraLarge)
        #expect(icon.bounds.width > 30)
        #expect(abs(icon.bounds.height - icon.bounds.width) <= 1)
    }

    @Test("A wholly covered row owns the fade and leaves the accessibility tree")
    func rowFadeRemovesOnlyTheCoveredStop() {
        let cell = UKModalRowCell(frame: CGRect(x: 0, y: 0, width: 320, height: 52))
        let row = UIView()
        row.heightAnchor.constraint(equalToConstant: 44).isActive = true
        cell.host(row, fill: nil, showsSeparator: false)
        cell.layoutIfNeeded()
        cell.updateFade(
            frame: CGRect(x: 0, y: 0, width: 320, height: 52),
            edge: 52, visibleTop: 0, fadeDepth: 40
        )
        #expect(cell.layer.mask != nil)
        #expect(cell.accessibilityElementsHidden)
        #expect(!cell.isUserInteractionEnabled)

        cell.updateFade(
            frame: CGRect(x: 0, y: 160, width: 320, height: 52),
            edge: 50, visibleTop: 0, fadeDepth: 40
        )
        #expect(cell.layer.mask == nil)
        #expect(!cell.accessibilityElementsHidden)
        #expect(cell.isUserInteractionEnabled)
    }

    @Test("A row keeps its hosted cell across settled small scrolls")
    func stableRowHostingSurvivesScroll() throws {
        let fixture = ListFixture(rows: 30)
        let window = host(fixture, height: 220)
        defer { window.isHidden = true }
        fixture.collection.layoutIfNeeded()
        let row = try #require(fixture.rows.first)
        let cell = try #require(row.superview?.superview as? UKModalRowCell)
        for offset in [10, 30, 0] {
            fixture.collection.setContentOffset(
                CGPoint(x: 0, y: CGFloat(offset)), animated: false
            )
            fixture.collection.layoutIfNeeded()
            #expect(row.superview?.superview === cell)
        }
    }

    @Test("Modal row reveals insert and remove one permanently hosted row")
    func rowRevealUpdatesTheSnapshotWithoutRebuildingContent() throws {
        let fixture = RowRevealFixture()
        let window = host(fixture)
        defer { window.isHidden = true }
        fixture.collection.layoutIfNeeded()
        #expect(fixture.collection.numberOfItems(inSection: 0) == 1)
        #expect(fixture.revealed.superview == nil)

        fixture.show(true)
        fixture.collection.layoutIfNeeded()
        #expect(fixture.collection.numberOfItems(inSection: 0) == 2)
        let hosted = try #require(fixture.revealed.superview?.superview as? UKModalRowCell)

        fixture.show(false)
        fixture.collection.layoutIfNeeded()
        #expect(fixture.collection.numberOfItems(inSection: 0) == 1)
        #expect(!fixture.collection.visibleCells.contains { $0 === hosted })

        fixture.show(true)
        fixture.collection.layoutIfNeeded()
        #expect(fixture.collection.numberOfItems(inSection: 0) == 2)
        #expect(fixture.revealed.superview?.superview === hosted)
    }

    @Test("Sections set native edge ownership from their first pinned heading")
    func topEdgeFollowsFirstVisibleHeading() throws {
        guard #available(iOS 26.0, *) else { return }
        let titled = ListFixture(titled: true)
        let titledWindow = host(titled)
        defer { titledWindow.isHidden = true }
        #expect(titled.collection.topEdgeEffect.isHidden)

        let untitled = ListFixture(titled: false)
        let untitledWindow = host(untitled)
        defer { untitledWindow.isHidden = true }
        #expect(!untitled.collection.topEdgeEffect.isHidden)
    }

    @Test("Reset uses the shared destructive colour, label and identifier")
    func resetSectionUsesSharedContract() throws {
        let fixture = ResetFixture()
        let window = host(fixture)
        defer { window.isHidden = true }
        let button = try #require(descendants(of: UIButton.self, in: fixture.view)
            .first { $0.accessibilityIdentifier == "fst.modal.reset" })
        #expect(
            button.configuration?.baseForegroundColor?.isEqual(UKModalStyle.destructive) == true
        )
        #expect(button.accessibilityLabel == "Reset Filter Settings")
        #expect(button.accessibilityIdentifier == "fst.modal.reset")
        button.sendActions(for: .touchUpInside)
        #expect(fixture.reset)
    }

    @Test("Selector-driven rows enter and leave without replacing retained cells")
    func selectorRevealInsertsAndRemovesRows() {
        let fixture = SelectorRevealFixture()
        let window = host(fixture)
        defer { window.isHidden = true }
        let first = fixture.first.superview?.superview
        #expect(fixture.collection.numberOfItems(inSection: 0) == 1)
        fixture.reveal(true)
        fixture.collection.layoutIfNeeded()
        #expect(fixture.collection.numberOfItems(inSection: 0) == 2)
        #expect(fixture.first.superview?.superview === first)
        fixture.reveal(false)
        fixture.collection.layoutIfNeeded()
        #expect(fixture.collection.numberOfItems(inSection: 0) == 1)
        #expect(fixture.first.superview?.superview === first)
    }

    @Test("A navigation row is inert without a sheet and pushes an owned scroll provider")
    func navigationRowPushesOwnedProvider() throws {
        let inert = ListFixture(navigates: true)
        let inertWindow = host(inert)
        defer { inertWindow.isHidden = true }
        try #require(inert.navRow as? UIControl).sendActions(for: .touchUpInside)
        #expect(inert.navigationController == nil)

        let root = ListFixture(navigates: true)
        let sheet = UKSheetNavigationController(
            root: root, title: "Fixture", closeIdentifier: "fst.modal.close"
        )
        let window = host(sheet)
        defer { window.isHidden = true }
        try #require(root.navRow as? UIControl).sendActions(for: .touchUpInside)
        let page = try #require(sheet.topViewController as? UKModalListViewController)
        #expect(page !== root)
        #expect(page.owner === root)
        #expect(page.ukModalScrollView?.accessibilityIdentifier == nil)
        #expect(page.listIdentifier == nil)
    }

    @Test("Modal sub-pages use a chevron-only system back button with no title text")
    func navigationRowUsesMinimalSystemBackButton() throws {
        let root = ListFixture(navigates: true)
        let sheet = UKSheetNavigationController(
            root: root, title: "Filter Songs", closeIdentifier: "fst.modal.close"
        )
        let window = host(sheet)
        defer { window.isHidden = true }
        #expect(root.navigationItem.title == "Filter Songs")
        #expect(root.navigationItem.backButtonDisplayMode == .minimal)
        #expect(root.navigationItem.backButtonTitle == nil)
        #expect(root.navigationItem.backBarButtonItem == nil)

        try #require(root.navRow as? UIControl).sendActions(for: .touchUpInside)
        let page = try #require(sheet.topViewController as? UKModalListViewController)
        #expect(root.navigationItem.backButtonDisplayMode == .minimal)
        #expect(root.navigationItem.backButtonTitle == nil)
        #expect(root.navigationItem.backBarButtonItem == nil)
        #expect(page.navigationItem.backButtonDisplayMode == .minimal)
        #expect(!page.navigationItem.hidesBackButton)
        #expect(page.navigationItem.leftBarButtonItem == nil)
        #expect(page.navigationItem.rightBarButtonItem == nil)
    }

    @Test("A sub-page refresh propagates once to its owner")
    func subpageRefreshPropagates() throws {
        let root = ListFixture()
        let page = UKModalSubpage { page in
            let row = page.toggleRow(
                "Choice", identifier: "fst.modal.toggle",
                isOn: { false }, set: { _ in }
            )
            page.addSection(rows: [row])
        }
        page.owner = root
        let window = host(page)
        defer { window.isHidden = true }
        let toggle = try #require(descendants(of: UKRowSwitch.self, in: page.view).first)
        toggle.sendActions(for: .valueChanged)
        #expect(root.refreshCount == 1)
    }

    private final class ToggleFixture: UKModalListViewController {
        let titles: [String]
        private(set) var toggles: [UKToggleRow] = []

        init(titles: [String]) {
            self.titles = titles
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func build() {
            let rows = titles.enumerated().map { index, title in
                toggleRow(title, identifier: "fst.modal.toggle.\(index)", isOn: { false }) { _ in }
            }
            toggles = rows.compactMap { $0 as? UKToggleRow }
            addSection("Lead", rows: rows)
        }
    }

    @Test("At AX5 a toggle title wraps instead of pushing its switch past the card")
    func toggleRowKeepsSwitchInsideCardAtAX5() {
        let controller = ToggleFixture(titles: [
            "Missing Lead Scores", "Has Lead Scores", "Missing Lead FCs", "Has Lead FCs",
        ])
        controller.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        let window = host(controller, height: 2400)
        defer { window.isHidden = true }
        window.layoutIfNeeded()
        #expect(controller.toggles.count == 4)
        for row in controller.toggles {
            let toggle = row.toggle
            var card: UIView = row
            while let parent = card.superview, !card.clipsToBounds { card = parent }
            let painted = toggle.alignmentRect(forFrame: toggle.convert(toggle.bounds, to: card))
            let natural = toggle.alignmentRect(forFrame: CGRect(origin: .zero, size: toggle.sizeThatFits(.zero)))
            #expect(painted.maxX <= card.bounds.width + 0.5, "switch maxX \(painted.maxX) exceeds card width \(card.bounds.width)")
            #expect(painted.width >= natural.width - 0.5, "switch compressed to \(painted.width) of \(natural.width)")
        }
    }

    private func host(
        _ controller: UIViewController, width: CGFloat = 390, height: CGFloat = 500
    ) -> UIWindow {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: height))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        return window
    }

    private func descendants<T: UIView>(of type: T.Type, in root: UIView) -> [T] {
        var found = (root as? T).map { [$0] } ?? []
        var pending = root.subviews
        while let view = pending.popLast() {
            if let match = view as? T { found.append(match) }
            pending.append(contentsOf: view.subviews)
        }
        return found
    }
}
#endif
