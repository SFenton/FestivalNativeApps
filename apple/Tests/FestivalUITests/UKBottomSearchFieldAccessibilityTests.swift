#if os(iOS)
@testable import FestivalCore
import FestivalDesign
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("UIKit Duo bottom search field", .serialized)
struct UKBottomSearchFieldAccessibilityTests {
    @Test("The magnifier and placeholder use primary text and remain accessible")
    func primaryForeground() throws {
        let field = UKBottomSearchField(
            prompt: "Search Songs",
            label: "Search Songs",
            identifier: "fst.test.filter-field",
            clearIdentifier: "fst.test.filter-clear"
        )
        field.frame = CGRect(x: 0, y: 0, width: 382, height: 48)
        field.layoutIfNeeded()

        let icon = try #require(descendants(of: field).first {
            $0 is UIImageView
        } as? UIImageView)
        #expect(icon.tintColor == BrandUIColors.textPrimary)
        #expect(!icon.isAccessibilityElement)
        let placeholder = try #require(field.field.attributedPlaceholder)
        let colour = placeholder.attribute(
            .foregroundColor,
            at: 0,
            effectiveRange: nil
        ) as? UIColor
        #expect(colour == BrandUIColors.textPrimary)
        #expect(field.field.accessibilityLabel == "Search Songs")
        #expect(field.field.accessibilityTraits.contains(.searchField))

        field.setPrompt("Search")
        field.traitOverrides.preferredContentSizeCategory = .accessibilityExtraLarge
        field.updateTraitsIfNeeded()
        let updated = try #require(field.field.attributedPlaceholder)
        #expect(updated.string == "Search")
        #expect(
            updated.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor
                == BrandUIColors.textPrimary
        )
        #expect(
            field.field.font?.pointSize ?? 0 >= UIFont.preferredFont(
                forTextStyle: .body,
                compatibleWith: field.traitCollection
            ).pointSize
        )
    }

    @Test("Songs' native search field uses the same primary placeholder and remains accessible")
    func songsNativePrimaryForeground() throws {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let songs = UKSongsViewController(context: UKContext(session: session))
        songs.loadViewIfNeeded()
        let field = songs.searchController.searchBar.searchTextField
        let placeholder = try #require(field.attributedPlaceholder)
        #expect(placeholder.string == "Search Songs")
        #expect(placeholder.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor == BrandUIColors.textPrimary)
        let textColor = try #require(field.textColor?.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)))
        var white: CGFloat = 0
        var alpha: CGFloat = 0
        #expect(textColor.getWhite(&white, alpha: &alpha))
        #expect(abs(white - 1) < 0.001 && alpha == 1)
        #expect(field.leftView?.tintColor == BrandUIColors.textPrimary)
        #expect(field.accessibilityLabel == "Search Songs")
    }

    @Test("The bottom field scroll inset guards pre-layout and hidden geometry")
    func bottomFieldScrollInsetGuardsPreLayoutAndHidden() {
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 466, height: 678))
        let field = UKBottomSearchField(
            prompt: "Search Songs", label: "Search Songs",
            identifier: "fst.test.filter-field", clearIdentifier: "fst.test.filter-clear"
        )
        container.addSubview(field)
        #expect(field.bounds.height == 0)
        #expect(field.scrollBottomInset(in: container) == 0)
        field.frame = CGRect(x: 16, y: 606, width: 224, height: 48)
        field.layoutIfNeeded()
        let frame = container.convert(field.bounds, from: field)
        #expect(field.scrollBottomInset(in: container) == BottomSearchFieldPlacement.scrollBottomInset(
            containerMaxY: container.bounds.maxY, fieldMinY: frame.minY,
            fieldHeight: frame.height, safeAreaBottom: container.safeAreaInsets.bottom
        ))
        #expect(field.scrollBottomInset(in: container) > 0)
        field.isHidden = true
        #expect(field.scrollBottomInset(in: container) == 0)
    }

    @Test("The last Songs row rests clear of the folded Duo bottom filter row at Large and AX5")
    func songsLastRowClearsBottomFilterRowOnFoldedDuo() async throws {
        let oldFades = UKFadeIn.isEnabled
        UKFadeIn.isEnabled = false
        defer { UKFadeIn.isEnabled = oldFades }
        for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
            let (songs, _, _, window) = makeSongsHost()
            defer { window.isHidden = true }
            songs.traitOverrides.preferredContentSizeCategory = category
            songs.updateTraitsIfNeeded()
            songs.state = .loaded(try scrollableSongsPayload())
            songs.recompute()
            try await waitForContent(songs)
            songs.view.setNeedsLayout()
            songs.view.layoutIfNeeded()
            let field = try #require(songs.bottomField)
            let actions = try #require(songs.bottomFilterActions)
            #expect(abs(songs.collectionView.contentInset.bottom - field.scrollBottomInset(
                in: songs.view, existingBottomInset: songs.songSectionBottomInset
            )) <= 0.5)
            let top = -songs.collectionView.adjustedContentInset.top
            for _ in 0..<3 {
                songs.view.setNeedsLayout()
                songs.view.layoutIfNeeded()
                #expect(abs(songs.collectionView.contentOffset.y - top) <= 0.5)
            }
            scrollToSettledEnd(songs)
            try assertLastSongClears(field, actions, in: songs)
            #expect(field.field.accessibilityTraits.contains(.searchField))
            #expect(field.field.accessibilityLabel == "Search Songs")
            #expect(field.bounds.height >= 44)
            let controls = actions.orderedAccessibilityElements
            #expect(Array(controls.compactMap(\.accessibilityIdentifier).prefix(2)) == ["fst.songs.sort", "fst.songs.filter"])
            for control in controls.prefix(2) {
                #expect(control.accessibilityTraits.contains(.button))
                #expect(control.accessibilityLabel?.isEmpty == false)
                #expect(control.bounds.width >= 44 && control.bounds.height >= 44)
                #expect(abs(control.bounds.height - field.bounds.height) <= 0.5)
            }
        }

        let (lifted, _, _, liftWindow) = makeSongsHost()
        defer { liftWindow.isHidden = true }
        lifted.traitOverrides.preferredContentSizeCategory = .large
        lifted.updateTraitsIfNeeded()
        lifted.state = .loaded(try scrollableSongsPayload())
        lifted.recompute()
        try await waitForContent(lifted)
        lifted.view.setNeedsLayout()
        lifted.view.layoutIfNeeded()
        let field = try #require(lifted.bottomField)
        let actions = try #require(lifted.bottomFilterActions)
        scrollToSettledEnd(lifted)
        let priorInset = lifted.collectionView.contentInset.bottom
        field.transform = CGAffineTransform(translationX: 0, y: -120)
        lifted.layoutChrome()
        #expect(lifted.collectionView.contentInset.bottom > priorInset + 100)
        lifted.collectionView.layoutIfNeeded()
        try assertLastSongClears(field, actions, in: lifted)
        field.transform = .identity

        let (growing, _, _, growthWindow) = makeSongsHost()
        defer { growthWindow.isHidden = true }
        growing.traitOverrides.preferredContentSizeCategory = .large
        growing.updateTraitsIfNeeded()
        growing.state = .loaded(try scrollableSongsPayload())
        growing.recompute()
        try await waitForContent(growing)
        growing.view.setNeedsLayout()
        growing.view.layoutIfNeeded()
        scrollToSettledEnd(growing)
        #expect(growing.isRestingAtBottomEnd)
        let growthInset = growing.collectionView.contentInset.bottom
        growing.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        growing.updateTraitsIfNeeded()
        growing.view.setNeedsLayout()
        growing.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        growing.view.layoutIfNeeded()
        #expect(growing.collectionView.contentInset.bottom > growthInset)
        let growingField = try #require(growing.bottomField)
        let growingActions = try #require(growing.bottomFilterActions)
        try assertLastSongClears(growingField, growingActions, in: growing)
    }

    @Test("The Duo Songs spinner centres above the lifted bottom Search Songs row")
    func songsSpinnerCentresAboveLiftedBottomRow() async throws {
        let oldFades = UKFadeIn.isEnabled
        UKFadeIn.isEnabled = false
        defer { UKFadeIn.isEnabled = oldFades }
        let (songs, _, _, window) = makeSongsHost()
        defer { window.isHidden = true }
        songs.state = .loaded(try songsPayload())
        songs.recompute()
        try await waitForContent(songs)

        let field = try #require(songs.bottomField)
        field.transform = CGAffineTransform(translationX: 0, y: -120)
        field.setNeedsLayout()
        field.layoutIfNeeded()
        songs.searchText = "w"
        songs.recompute()
        songs.view.setNeedsLayout()
        songs.view.layoutIfNeeded()
        songs.gate.layoutIfNeeded()

        let indicator = try #require(descendants(of: songs.gate).first {
            $0 is UIActivityIndicatorView
        } as? UIActivityIndicatorView)
        #expect(indicator.accessibilityLabel == "Loading songs")
        #expect(indicator.accessibilityTraits.contains(.updatesFrequently))
        let actual = indicator.convert(indicator.bounds, to: window)
        let safe = songs.gate.convert(songs.gate.safeAreaLayoutGuide.layoutFrame, to: window)
        let fieldTop = field.convert(field.bounds, to: window).minY
        let bottom = fieldTop - BottomSearchFieldPlacement.rowPadding
        #expect(bottom < safe.maxY, "The lifted row must be the lower visible boundary")
        #expect(abs(actual.midY - (safe.minY + bottom) / 2) < 1,
                "Spinner \(actual) is not centred between \(safe.minY) and \(bottom)")
        #expect(actual.maxY <= fieldTop, "The spinner overlaps the lifted Search Songs row")
    }

    @Test("Songs keeps the Duo filter row aligned from loading through the catalogue")
    func songsLoadingColumnIsStable() throws {
        let catalogue = try JSONDecoder().decode(SongsResponse.self, from: Data("""
        {"count":2,"currentSeason":9,"songs":[
          {"songId":"alpha","title":"Alpha","artist":"Aster","year":2000,"difficulty":{"guitar":2}},
          {"songId":"beta","title":"Beta","artist":"Birch","year":2010,"difficulty":{"guitar":2}}
        ]}
        """.utf8))
        let payload = CatalogPayload(
            catalog: catalogue, publicationId: 7, observedPublicationId: 7, isStale: false
        )
        let duo = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 466, height: 678), widthClass: .compact,
            verticalBarEdge: .trailing, hinge: .closed
        ))
        for (category, mode): (UIContentSizeCategory, SongSortMode) in [
            (.large, .title), (.accessibilityExtraExtraLarge, .title), (.large, .year),
        ] {
            let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
            let shell = UKRootViewController()
            shell.layout = duo
            var context = UKContext(session: session)
            let shellState = UKShellState()
            shellState.layout = duo
            context.shell = shellState
            let songs = UKSongsViewController(context: context)
            songs.settings = SongsSettings()
            songs.settings.sortMode = mode
            songs.traitOverrides.preferredContentSizeCategory = category
            let owner = UIViewController()
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 466, height: 678))
            window.rootViewController = owner
            owner.view.frame = window.bounds
            window.addSubview(owner.view)
            owner.addChild(shell)
            shell.view = UIView(frame: owner.view.bounds)
            owner.view.addSubview(shell.view)
            shell.didMove(toParent: owner)
            shell.addChild(songs)
            songs.view.frame = shell.view.bounds
            songs.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            shell.view.addSubview(songs.view)
            songs.didMove(toParent: shell)
            defer {
                songs.willMove(toParent: nil)
                songs.view.removeFromSuperview()
                songs.removeFromParent()
                shell.willMove(toParent: nil)
                shell.view.removeFromSuperview()
                shell.removeFromParent()
                window.isHidden = true
            }
            songs.installFilterPlacement()
            songs.view.layoutIfNeeded()
            let field = try #require(songs.bottomField)
            let actions = try #require(songs.bottomFilterActions)
            let column = songs.ukContentColumn
            if mode == .title {
                #expect(column.trailing > BottomSearchFieldPlacement.margin)
                if category.isAccessibilityCategory {
                    #expect(UKSongSectionIndexView.width(for: category)
                        > UKSongSectionIndexView.width(for: .large))
                }
            } else {
                #expect(column == .standard)
            }
            #expect(field.contentColumn == column)
            let loadingWidth = field.frame.width
            let loadingEdge = actions.frame.maxX
            #expect(loadingWidth > 0)
            #expect(abs(loadingEdge - (songs.view.safeAreaLayoutGuide.layoutFrame.maxX - column.trailing)) <= 0.5)
            assertBottomRow(field, actions, revealed: false)
            #expect(!songs.chromeGate.isRevealed)

            songs.isVisible = true
            songs.state = .loaded(payload)
            songs.recompute()
            #expect(!songs.chromeGate.isRevealed)
            #expect(field.alpha == 0)
            songs.installFilterPlacement()
            songs.view.layoutIfNeeded()
            #expect(songs.showsIndex == (mode == .title))
            #expect(songs.ukContentColumn == column)
            #expect(field.contentColumn == column)
            // Quick Links may become available when catalogue sections are built.
            #expect(field.frame.width >= 44)
            #expect(abs(actions.frame.maxX - loadingEdge) <= 0.5)
            #expect(field.field.accessibilityLabel == "Search Songs")
            #expect(field.field.accessibilityTraits.contains(.searchField))
            #expect(field.bounds.height >= 44)
            let controls = actions.orderedAccessibilityElements
            var expected = ["fst.songs.sort", "fst.songs.filter"]
            if songs.quickLinks?.tool != nil { expected.append("fst.quick-links.open") }
            #expect(controls.compactMap(\.accessibilityIdentifier) == expected)
            for control in controls {
                #expect(control.accessibilityTraits.contains(.button))
                #expect(control.accessibilityLabel?.isEmpty == false)
                #expect(control.bounds.width >= 44 && control.bounds.height >= 44)
            }
            #expect(field.frame.maxX <= actions.frame.minX)
        }
    }

    @Test("Songs reveals the Duo row with its first result and keeps it through reloads")
    func songsBottomRowRevealLifecycle() async throws {
        let oldFades = UKFadeIn.isEnabled
        UKFadeIn.isEnabled = false
        defer { UKFadeIn.isEnabled = oldFades }
        let (songs, shell, shellState, window) = makeSongsHost()
        defer { window.isHidden = true }
        let field = try #require(songs.bottomField)
        let actions = try #require(songs.bottomFilterActions)
        songs.view.layoutIfNeeded()
        let width = field.frame.width
        let edge = actions.frame.maxX
        assertBottomRow(field, actions, revealed: false)
        var menu = PageToolMenuState()

        let unfolded = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 932, height: 678), widthClass: .regular,
            verticalBarEdge: .trailing, hinge: .fullyOpen
        ))
        let book = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 932, height: 678), widthClass: .regular,
            verticalBarEdge: .trailing, hinge: .partiallyOpen,
            divisions: [CGRect(x: 454, y: 0, width: 24, height: 678)]
        ))
        let folded = shell.layout
        for layout in [unfolded, book, .standardPhone, folded] {
            shell.layout = layout
            shellState.layout = layout
            songs.installFilterPlacement()
            assertBottomRow(field, actions, revealed: false)
            #expect(!songs.chromeGate.isRevealed)
        }

        songs.state = .loaded(try songsPayload())
        songs.recompute()
        #expect(!songs.chromeGate.isRevealed)
        try await waitForContent(songs)
        #expect(songs.chromeGate.isRevealed)
        #expect(!songs.chromeGate.hasRunningRevealAnimator)
        assertBottomRow(field, actions, revealed: true)
        songs.view.layoutIfNeeded()
        #expect(abs(field.frame.width - width) <= 0.5)
        #expect(abs(actions.frame.maxX - edge) <= 0.5)
        songs.populatePageMenu(&menu)
        #expect(menu.page?.sort != nil)
        #expect(menu.page?.filter != nil)

        songs.refreshing = true
        songs.recompute()
        assertBottomRow(field, actions, revealed: true)
        for layout in [DeviceLayout.standardPhone, folded, unfolded, book, folded] {
            shell.layout = layout
            shellState.layout = layout
            songs.installFilterPlacement()
            if layout.pose != .standard {
                assertBottomRow(field, actions, revealed: true)
            }
        }
    }

    @Test("A search keeps the Duo row's width, with or without an index or Quick Links")
    func songsSearchKeepsBottomRowWidth() async throws {
        let oldFades = UKFadeIn.isEnabled
        UKFadeIn.isEnabled = false
        defer { UKFadeIn.isEnabled = oldFades }
        for mode in [SongSortMode.title, .year] {
            let (songs, _, _, window) = makeSongsHost()
            defer { window.isHidden = true }
            songs.settings.sortMode = mode
            songs.state = .loaded(try songsPayload())
            songs.recompute()
            try await waitForContent(songs)
            let field = try #require(songs.bottomField)
            let actions = try #require(songs.bottomFilterActions)
            songs.view.layoutIfNeeded()
            let fieldFrame = field.frame, actionsFrame = actions.frame
            let hadLinks = songs.quickLinks?.tool != nil
            #expect(songs.showsIndex == (mode == .title))
            #expect(hadLinks == (mode == .year))

            // One match (no index, one section), no match, then cleared.
            for search in ["Alpha", "zzz", ""] {
                field.text = search
                songs.searchText = search
                songs.recompute()
                songs.view.layoutIfNeeded()
                #expect(field.frame == fieldFrame, "\(mode) filtering \(search)")
                #expect(actions.frame == actionsFrame, "\(mode) filtering \(search)")
                songs.settledSearch = search
                songs.recompute()
                try await waitForContent(songs)
                songs.view.layoutIfNeeded()
                #expect(field.frame == fieldFrame, "\(mode) settled \(search)")
                #expect(actions.frame == actionsFrame, "\(mode) settled \(search)")
                if !search.isEmpty { #expect(!songs.showsIndex) }

                let links = actions.orderedAccessibilityElements.compactMap { $0 as? UIButton }
                    .first { $0.accessibilityIdentifier == "fst.quick-links.open" }
                #expect((links != nil) == hadLinks)
                if let links {
                    #expect(links.accessibilityLabel == "Quick Links")
                    #expect(links.bounds.width >= 44 && links.bounds.height >= 44)
                    #expect(links.accessibilityTraits.contains(.notEnabled) == !search.isEmpty)
                }
            }
        }
    }

    @Test("The A–Z rail fades out and in with the rows around a search")
    func sectionIndexFadesWithRows() async throws {
        let oldFades = UKFadeIn.isEnabled
        UKFadeIn.isEnabled = true
        defer { UKFadeIn.isEnabled = oldFades }
        try #require(!UKAccessibility.reduceMotion)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let (songs, _, _, window) = makeSongsHost()
        window.windowScene = scene
        window.isHidden = false
        defer { window.isHidden = true }
        songs.state = .loaded(try songsPayload())
        songs.recompute()
        try await waitForContent(songs)
        try await Task.sleep(for: .milliseconds(600))
        let rail = songs.indexView

        /// The opacity on screen: the rail's own, times every ancestor's, or 0 while hidden.
        func painted() -> Float {
            var opacity: Float = 1
            var next: UIView? = rail
            while let view = next, view !== songs.view {
                if view.isHidden { return 0 }
                opacity *= view.layer.presentation()?.opacity ?? view.layer.opacity
                next = view.superview
            }
            return opacity
        }
        /// Runs one search and counts the partly faded frames until its results settle.
        func fadeFrames(search: String) async throws -> Int {
            var partial = 0
            songs.setSearch(search)
            let deadline = ContinuousClock.now + .seconds(3)
            var settled: ContinuousClock.Instant?
            while ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(8))
                let opacity = painted()
                if opacity > 0.05, opacity < 0.95 { partial += 1 }
                if !songs.gate.showsContent {
                    #expect(songs.gate.contentView.accessibilityElementsHidden)
                } else if songs.settledSearch == search {
                    if settled == nil { settled = .now }
                    if let settled, ContinuousClock.now - settled > .milliseconds(600) { break }
                }
            }
            return partial
        }

        #expect(painted() > 0.99)
        let frame = rail.convert(rail.bounds, to: songs.view)
        #expect(try await fadeFrames(search: "Alpha") >= 3, "The rail cut out")
        #expect(rail.isHidden && painted() == 0)
        #expect(try await fadeFrames(search: "") >= 5, "The rail cut in")
        #expect(painted() > 0.99)
        #expect(rail.convert(rail.bounds, to: songs.view) == frame)
        let point = CGPoint(x: frame.midX, y: frame.midY)
        #expect(songs.view.hitTest(point, with: nil)?.isDescendant(of: rail) == true)
    }

    @Test("Typing does not change the label room beside the Duo field")
    func clearButtonDoesNotChangeEditableWidth() {
        let (songs, _, _, window) = makeSongsHost()
        defer { window.isHidden = true }
        guard let field = songs.bottomField else { return #expect(Bool(false)) }
        let empty = field.editableWidth(reserving: 104)
        #expect(empty > 0)
        field.text = "wa"
        #expect(field.editableWidth(reserving: 104) == empty)
        songs.view.layoutIfNeeded()
        #expect(field.editableWidth(reserving: 104) == empty)
        // With Clear showing, the projection equals the laid-out editor.
        #expect(abs(field.editableWidth(reserving: field.trailingActionWidth) - field.field.bounds.width) <= 1)
    }

    @Test("An initial error cannot reveal the Duo row before a successful retry")
    func songsBottomRowErrorThenRetry() async throws {
        let oldFades = UKFadeIn.isEnabled
        UKFadeIn.isEnabled = false
        defer { UKFadeIn.isEnabled = oldFades }
        let (songs, _, _, window) = makeSongsHost()
        defer { window.isHidden = true }
        let field = try #require(songs.bottomField)
        let actions = try #require(songs.bottomFilterActions)
        songs.state = .failed(ServiceIssue(FestivalAPIError.invalidResource))
        songs.recompute()
        try await waitForContent(songs)
        #expect(!songs.chromeGate.isRevealed)
        assertBottomRow(field, actions, revealed: false)
        songs.state = .loading
        songs.recompute()
        songs.state = .loaded(try songsPayload())
        songs.recompute()
        try await waitForContent(songs)
        #expect(songs.chromeGate.isRevealed)
        assertBottomRow(field, actions, revealed: true)
    }

    @Test("The first Duo row fade survives a same-placement refresh")
    func songsBottomRowFadeSurvivesPlacementRefresh() async throws {
        let oldFades = UKFadeIn.isEnabled
        UKFadeIn.isEnabled = true
        defer { UKFadeIn.isEnabled = oldFades }
        let (songs, _, _, window) = makeSongsHost()
        defer { window.isHidden = true }
        songs.state = .loaded(try songsPayload())
        songs.recompute()
        try await waitForContent(songs)
        songs.chromeGate.reset()
        songs.chromeGate.revealIfReady(true, animated: true)
        let animator = try #require(songs.chromeGate.animator)
        #expect(animator.isRunning)
        songs.installFilterPlacement()
        #expect(songs.chromeGate.animator === animator)
        let deadline = ContinuousClock.now + .seconds(2)
        while songs.chromeGate.animator != nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(songs.chromeGate.animator == nil)
        let field = try #require(songs.bottomField)
        let actions = try #require(songs.bottomFilterActions)
        assertBottomRow(field, actions, revealed: true)
    }

    @Test("The Duo bottom row returns to 48 pt after a transient horizontal tab bar")
    func songsBottomRowRecoversFromTransientTabBarHeight() throws {
        let owner = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 466, height: 678))
        window.rootViewController = owner
        owner.traitOverrides.preferredContentSizeCategory = .large
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        let folded = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 466, height: 678), widthClass: .compact,
            verticalBarEdge: .trailing, hinge: .closed
        ))
        let portrait = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 669, height: 951), widthClass: .regular,
            verticalBarEdge: nil, hinge: .fullyOpen
        ))
        let landscape = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 951, height: 669), widthClass: .regular,
            verticalBarEdge: .trailing, hinge: .fullyOpen
        ))
        var currentLayout = folded

        let field = UKBottomSearchField(
            prompt: "Search Songs",
            label: "Search Songs",
            identifier: "fst.test.filter-field",
            clearIdentifier: "fst.test.filter-clear"
        )
        let actions = UKSongsFilterActions()
        field.onControlHeightChange = { actions.setControlHeight($0) }
        field.install(in: owner, layout: { currentLayout })
        actions.install(beside: field, in: owner.view, split: false)
        actions.update(
            showLabels: false, canFilter: true,
            sortValue: "Title, ascending", filterValue: "No filters",
            sortActive: false, filterActive: false
        )
        owner.view.layoutIfNeeded()

        #expect(abs(field.bounds.height - BottomSearchFieldPlacement.railSearchButtonSize) <= 0.5)
        #expect(abs(actions.bounds.height - BottomSearchFieldPlacement.railSearchButtonSize) <= 0.5)
        #expect(actions.intrinsicContentSize.height == UIView.noIntrinsicMetric)

        currentLayout = portrait
        window.frame = CGRect(x: 0, y: 0, width: 669, height: 951)
        field.refreshPlacement()
        owner.view.setNeedsLayout()
        owner.view.layoutIfNeeded()
        #expect(abs(field.bounds.height - BottomSearchFieldPlacement.tabBarSearchButtonSize) <= 0.5)
        #expect(abs(actions.bounds.height - BottomSearchFieldPlacement.tabBarSearchButtonSize) <= 0.5)

        currentLayout = landscape
        window.frame = CGRect(x: 0, y: 0, width: 951, height: 669)
        actions.update(
            showLabels: true, canFilter: true,
            sortValue: "Title, ascending", filterValue: "No filters",
            sortActive: false, filterActive: false
        )
        field.refreshPlacement()
        owner.view.setNeedsLayout()
        owner.view.layoutIfNeeded()
        #expect(abs(field.bounds.height - BottomSearchFieldPlacement.railSearchButtonSize) <= 0.5)
        #expect(abs(actions.bounds.height - BottomSearchFieldPlacement.railSearchButtonSize) <= 0.5)

        let standalone = UKSongsFilterActions()
        standalone.setControlHeight(56)
        standalone.update(
            showLabels: false, canFilter: true,
            sortValue: "Title, ascending", filterValue: "No filters",
            sortActive: false, filterActive: false
        )
        #expect(abs(standalone.intrinsicContentSize.height - 56) <= 0.5)
    }

    @Test("Songs keeps the bottom row at 48 pt across unfolded portrait and landscape transitions")
    func songsBottomRowSurvivesSystemPortraitRoundTrip() async throws {
        let oldFades = UKFadeIn.isEnabled
        UKFadeIn.isEnabled = false
        defer { UKFadeIn.isEnabled = oldFades }
        let (songs, shell, shellState, window) = makeSongsHost()
        defer { window.isHidden = true }
        shell.layoutOverride = shell.layout
        songs.traitOverrides.preferredContentSizeCategory = .large
        songs.updateTraitsIfNeeded()
        songs.state = .loaded(try songsPayload())
        songs.recompute()
        try await waitForContent(songs)
        let field = try #require(songs.bottomField)
        let actions = try #require(songs.bottomFilterActions)
        field.traitOverrides.preferredContentSizeCategory = .large
        actions.traitOverrides.preferredContentSizeCategory = .large
        field.field.traitOverrides.preferredContentSizeCategory = .large
        field.updateTraitsIfNeeded()
        actions.updateTraitsIfNeeded()
        field.field.updateTraitsIfNeeded()
        field.refreshPlacement()
        songs.view.layoutIfNeeded()
        #expect(abs(field.bounds.height - BottomSearchFieldPlacement.railSearchButtonSize) <= 0.5,
                "field=\(field.bounds.height), native=\(field.field.font?.pointSize ?? 0), trait=\(field.traitCollection.preferredContentSizeCategory.rawValue), native trait=\(field.field.traitCollection.preferredContentSizeCategory.rawValue), control=\(field.controlHeight), constraints=\(field.constraints.filter { $0.firstAttribute == .height })")
        #expect(abs(actions.bounds.height - BottomSearchFieldPlacement.railSearchButtonSize) <= 0.5,
                "actions=\(actions.bounds.height), field=\(field.bounds.height), control=\(actions.controlHeight)")

        let portrait = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 669, height: 951), widthClass: .regular,
            verticalBarEdge: nil, hinge: .fullyOpen
        ))
        window.frame = CGRect(x: 0, y: 0, width: 669, height: 951)
        shell.layout = portrait
        shell.layoutOverride = portrait
        shellState.layout = portrait
        songs.installFilterPlacement()
        songs.view.setNeedsLayout()
        songs.view.layoutIfNeeded()
        #expect(field.isHidden)

        let landscape = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 951, height: 669), widthClass: .regular,
            verticalBarEdge: .trailing, hinge: .fullyOpen
        ))
        window.frame = CGRect(x: 0, y: 0, width: 951, height: 669)
        shell.layout = landscape
        shell.layoutOverride = landscape
        shellState.layout = landscape
        songs.installFilterPlacement()
        songs.view.setNeedsLayout()
        songs.view.layoutIfNeeded()
        #expect(!field.isHidden)
        #expect(abs(field.bounds.height - BottomSearchFieldPlacement.railSearchButtonSize) <= 0.5)
        #expect(abs(actions.bounds.height - BottomSearchFieldPlacement.railSearchButtonSize) <= 0.5)
        #expect(field.frame.maxX <= actions.frame.minX)
        for control in actions.orderedAccessibilityElements {
            #expect(control.bounds.width >= 44 && control.bounds.height >= 44)
        }
    }

    @Test("The Duo bottom row shrinks back to 48 pt when Dynamic Type decreases from AX5")
    func bottomRowShrinksBackWhenDynamicTypeDecreases() throws {
        let owner = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 951, height: 669))
        window.rootViewController = owner
        owner.traitOverrides.preferredContentSizeCategory = .large
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        let landscape = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 951, height: 669), widthClass: .regular,
            verticalBarEdge: .trailing, hinge: .fullyOpen
        ))
        let field = UKBottomSearchField(
            prompt: "Search Songs",
            label: "Search Songs",
            identifier: "fst.test.filter-field",
            clearIdentifier: "fst.test.filter-clear"
        )
        let actions = UKSongsFilterActions()
        field.onControlHeightChange = { actions.setControlHeight($0) }
        field.install(in: owner, layout: { landscape })
        actions.install(beside: field, in: owner.view, split: false)
        actions.update(
            showLabels: true, canFilter: true,
            sortValue: "Title, ascending", filterValue: "No filters",
            sortActive: false, filterActive: false
        )
        owner.view.layoutIfNeeded()
        let baseHeight = field.bounds.height
        #expect(abs(baseHeight - BottomSearchFieldPlacement.railSearchButtonSize) <= 0.5)

        owner.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        owner.updateTraitsIfNeeded()
        owner.view.setNeedsLayout()
        owner.view.layoutIfNeeded()
        #expect(field.bounds.height > baseHeight + 4)
        #expect(abs(actions.bounds.height - field.bounds.height) <= 0.5)

        owner.traitOverrides.preferredContentSizeCategory = .large
        owner.updateTraitsIfNeeded()
        owner.view.setNeedsLayout()
        owner.view.layoutIfNeeded()
        #expect(abs(field.bounds.height - BottomSearchFieldPlacement.railSearchButtonSize) <= 0.5)
        #expect(abs(actions.bounds.height - BottomSearchFieldPlacement.railSearchButtonSize) <= 0.5)
    }

    private func songsPayload() throws -> CatalogPayload {
        let catalogue = try JSONDecoder().decode(SongsResponse.self, from: Data("""
        {"count":2,"currentSeason":9,"songs":[
          {"songId":"alpha","title":"Alpha","artist":"Aster","year":2000,"difficulty":{"guitar":2}},
          {"songId":"beta","title":"Beta","artist":"Birch","year":2010,"difficulty":{"guitar":2}}
        ]}
        """.utf8))
        return CatalogPayload(catalog: catalogue, publicationId: 7, observedPublicationId: 7, isStale: false)
    }

    private func scrollableSongsPayload() throws -> CatalogPayload {
        let rows = (0..<20).map { index in
            """
            {"songId":"scroll-\(index)","title":"Song \(String(format: "%02d", index))",
             "artist":"Artist","year":2000,"difficulty":{"guitar":2}}
            """
        }.joined(separator: ",")
        let catalogue = try JSONDecoder().decode(SongsResponse.self, from: Data(
            "{\"count\":20,\"currentSeason\":9,\"songs\":[\(rows)]}".utf8
        ))
        return CatalogPayload(catalog: catalogue, publicationId: 7, observedPublicationId: 7, isStale: false)
    }

    private func scrollToSettledEnd(_ songs: UKSongsViewController) {
        var priorHeight: CGFloat = -1
        for _ in 0..<6 {
            songs.collectionView.setContentOffset(
                CGPoint(x: songs.collectionView.contentOffset.x, y: songs.bottomEndOffset), animated: false
            )
            songs.collectionView.layoutIfNeeded()
            let height = songs.collectionView.contentSize.height
            if abs(height - priorHeight) <= 0.5, songs.isRestingAtBottomEnd { break }
            priorHeight = height
        }
    }

    private func lastSongCell(in songs: UKSongsViewController) -> UKSongRowCell? {
        let snapshot = songs.dataSource.snapshot()
        guard let item = snapshot.itemIdentifiers.last(where: {
            if case .song = $0 { true } else { false }
        }), let index = songs.dataSource.indexPath(for: item) else { return nil }
        return songs.collectionView.cellForItem(at: index) as? UKSongRowCell
    }

    private func assertLastSongClears(
        _ field: UKBottomSearchField, _ actions: UKSongsFilterActions, in songs: UKSongsViewController
    ) throws {
        let cell = try #require(lastSongCell(in: songs))
        let last = songs.view.convert(cell.bounds, from: cell)
        let fieldFrame = songs.view.convert(field.bounds, from: field)
        let actionFrame = songs.view.convert(actions.bounds, from: actions)
        #expect(abs(fieldFrame.minY - last.maxY - BottomChromeSpacing.pageEndGap) <= 1)
        #expect(last.intersection(fieldFrame).isEmpty)
        #expect(last.intersection(actionFrame).isEmpty)
        #expect(last.maxY < actionFrame.minY)
        #expect(last.maxY < fieldFrame.minY)
    }

    private func makeSongsHost() -> (UKSongsViewController, UKRootViewController, UKShellState, UIWindow) {
        let layout = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 466, height: 678), widthClass: .compact,
            verticalBarEdge: .trailing, hinge: .closed
        ))
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let shell = UKRootViewController()
        shell.layout = layout
        shell.layoutOverride = layout
        let shellState = UKShellState()
        shellState.layout = layout
        var context = UKContext(session: session)
        context.shell = shellState
        let songs = UKSongsViewController(context: context)
        songs.settings = SongsSettings()
        let owner = UIViewController()
        owner.traitOverrides.preferredContentSizeCategory = .large
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 466, height: 678))
        window.rootViewController = owner
        owner.view.frame = window.bounds
        window.addSubview(owner.view)
        owner.addChild(shell)
        shell.view = UIView(frame: owner.view.bounds)
        owner.view.addSubview(shell.view)
        shell.didMove(toParent: owner)
        shell.addChild(songs)
        songs.view.frame = shell.view.bounds
        shell.view.addSubview(songs.view)
        songs.didMove(toParent: shell)
        songs.isVisible = true
        songs.installFilterPlacement()
        songs.view.layoutIfNeeded()
        return (songs, shell, shellState, window)
    }

    private func waitForContent(_ songs: UKSongsViewController) async throws {
        let deadline = ContinuousClock.now + .seconds(4)
        while !songs.gate.showsContent && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(songs.gate.showsContent)
    }

    private func assertBottomRow(
        _ field: UKBottomSearchField, _ actions: UKSongsFilterActions, revealed: Bool
    ) {
        #expect(field.alpha == (revealed ? 1 : 0))
        #expect(actions.alpha == (revealed ? 1 : 0))
        #expect(field.isUserInteractionEnabled == revealed)
        #expect(actions.isUserInteractionEnabled == revealed)
        #expect(field.accessibilityElementsHidden == !revealed)
        #expect(actions.accessibilityElementsHidden == !revealed)
        #expect(field.field.isEnabled == revealed)
    }

    @Test("Slab and folded-Duo companions match the painted search magnifier without flipping it")
    func searchGlyphPaint() throws {
        for category in [
            UIContentSizeCategory.large,
            UIContentSizeCategory.accessibilityExtraExtraExtraLarge,
        ] {
            let slab = try slabSearchGlyphs(category: category)
            try assertSearchGlyphs(slab, presentation: "slab \(category.rawValue)")

            let duo = try duoSearchGlyphs(category: category)
            try assertSearchGlyphs(duo, presentation: "Duo folded \(category.rawValue)")
        }
    }

    private func descendants(of root: UIView) -> [UIView] {
        [root] + root.subviews.flatMap(descendants(of:))
    }

    private struct SearchGlyphs {
        let magnifier: UIImageView
        let sort: UIImageView
        let filter: UIImageView
    }

    private struct PaintedGlyph {
        let height: CGFloat
        let mask: [Float]
    }

    private func slabSearchGlyphs(
        category: UIContentSizeCategory
    ) throws -> SearchGlyphs {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let songs = UKSongsViewController(context: UKContext(session: session))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = songs
        songs.traitOverrides.preferredContentSizeCategory = category
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        songs.view.addSubview(songs.topSearchBar)
        songs.topSearchBar.frame = CGRect(x: 16, y: 120, width: 300, height: 56)
        songs.view.layoutIfNeeded()

        let magnifier = try #require(
            songs.topSearchBar.searchTextField.leftView as? UIImageView
        )
        let actions = UKSongsFilterActions()
        songs.view.addSubview(actions)
        actions.setControlHeight(56)
        actions.update(
            showLabels: false, canFilter: true,
            sortValue: "Title, ascending", filterValue: "No filters",
            sortActive: false, filterActive: false
        )
        actions.frame = CGRect(origin: .zero, size: actions.intrinsicContentSize)
        actions.layoutIfNeeded()
        assertSquareActions(actions)
        return SearchGlyphs(
            magnifier: magnifier,
            sort: try actionGlyph(
                identifier: "fst.songs.sort", in: actions
            ),
            filter: try actionGlyph(
                identifier: "fst.songs.filter", in: actions
            )
        )
    }

    private func duoSearchGlyphs(
        category: UIContentSizeCategory
    ) throws -> SearchGlyphs {
        let owner = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 466, height: 678))
        window.rootViewController = owner
        owner.traitOverrides.preferredContentSizeCategory = category
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let layout = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 466, height: 678),
            widthClass: .compact,
            verticalBarEdge: .trailing,
            hinge: .closed
        ))
        let field = UKBottomSearchField(
            prompt: "Search Songs",
            label: "Search Songs",
            identifier: "fst.test.filter-field",
            clearIdentifier: "fst.test.filter-clear"
        )
        let actions = UKSongsFilterActions()
        field.onControlHeightChange = { actions.setControlHeight($0) }
        field.install(in: owner, layout: { layout })
        actions.install(beside: field, in: owner.view, split: false)
        actions.update(
            showLabels: false, canFilter: true,
            sortValue: "Title, ascending", filterValue: "No filters",
            sortActive: false, filterActive: false
        )
        owner.view.layoutIfNeeded()
        assertSquareActions(actions)
        #expect(abs(actions.bounds.height - field.bounds.height) <= 0.5)
        let magnifier = try #require(descendants(of: field).first {
            $0 is UIImageView
        } as? UIImageView)
        return SearchGlyphs(
            magnifier: magnifier,
            sort: try actionGlyph(
                identifier: "fst.songs.sort", in: actions
            ),
            filter: try actionGlyph(
                identifier: "fst.songs.filter", in: actions
            )
        )
    }

    private func actionGlyph(
        identifier: String,
        in actions: UKSongsFilterActions
    ) throws -> UIImageView {
        let button = try #require(
            actions.orderedAccessibilityElements.first {
                $0.accessibilityIdentifier == identifier
            } as? UIButton
        )
        return try #require(button.subviews.compactMap { $0 as? UIImageView }.first)
    }

    private func assertSearchGlyphs(
        _ glyphs: SearchGlyphs,
        presentation: String
    ) throws {
        #expect(!glyphs.magnifier.adjustsImageSizeForAccessibilityContentSizeCategory)
        #expect(!glyphs.sort.adjustsImageSizeForAccessibilityContentSizeCategory)
        #expect(!glyphs.filter.adjustsImageSizeForAccessibilityContentSizeCategory)
        let magnifier = try paintedGlyph(glyphs.magnifier)
        let companions = [
            try paintedGlyph(glyphs.sort),
            try paintedGlyph(glyphs.filter),
        ]
        for (index, companion) in companions.enumerated() {
            #expect(
                abs(companion.height - magnifier.height) <= 1,
                "\(presentation), companion \(index): \(companion.height) pt vs \(magnifier.height) pt"
            )
        }
        let configuration = UKPageToolAppearance.searchGlyphConfiguration(
            for: glyphs.magnifier.traitCollection
        )
        let canonicalView = UIImageView(image: UIImage(
            systemName: "magnifyingglass",
            withConfiguration: configuration
        ))
        canonicalView.tintColor = glyphs.magnifier.tintColor
        canonicalView.contentMode = .scaleAspectFit
        canonicalView.preferredSymbolConfiguration = configuration
        canonicalView.traitOverrides.preferredContentSizeCategory =
            glyphs.magnifier.traitCollection.preferredContentSizeCategory
        let canonical = try paintedGlyph(canonicalView)
        let upright = maskDistance(magnifier.mask, canonical.mask)
        let flipped = verticallyFlippedMaskDistance(
            magnifier.mask, canonical.mask
        )
        #expect(
            upright < flipped,
            "\(presentation): magnifier mask \(upright) is farther than flipped \(flipped)"
        )
    }

    private func assertSquareActions(_ actions: UKSongsFilterActions) {
        for control in actions.orderedAccessibilityElements {
            #expect(control.bounds.height >= PageToolMetrics.minimumTarget)
            #expect(abs(control.bounds.width - control.bounds.height) <= 0.5)
        }
    }

    private func paintedGlyph(_ source: UIImageView) throws -> PaintedGlyph {
        let intrinsic = source.intrinsicContentSize
        let side = max(
            64,
            intrinsic.width > 0 ? intrinsic.width : 0,
            intrinsic.height > 0 ? intrinsic.height : 0
        )
        let view = UIImageView(frame: CGRect(x: 0, y: 0, width: side, height: side))
        view.image = source.image
        view.tintColor = source.tintColor
        view.contentMode = .center
        view.preferredSymbolConfiguration = source.preferredSymbolConfiguration
        view.adjustsImageSizeForAccessibilityContentSizeCategory =
            source.adjustsImageSizeForAccessibilityContentSizeCategory
        view.traitOverrides.preferredContentSizeCategory =
            source.traitCollection.preferredContentSizeCategory
        view.layoutIfNeeded()

        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = 4
        let image = UIGraphicsImageRenderer(
            size: view.bounds.size,
            format: format
        ).image { context in
            view.layer.render(in: context.cgContext)
        }
        let bitmap = try #require(image.cgImage)
        let width = bitmap.width
        let height = bitmap.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drew = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue
                    | CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(bitmap, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        #expect(drew)

        var minX = width, maxX = -1, minY = height, maxY = -1
        for y in 0..<height {
            for x in 0..<width {
                let alpha = pixels[(y * width + x) * 4 + 3]
                guard alpha >= 64 else { continue }
                let visualY = height - 1 - y
                minX = min(minX, x)
                maxX = max(maxX, x)
                minY = min(minY, visualY)
                maxY = max(maxY, visualY)
            }
        }
        #expect(maxX >= minX && maxY >= minY)
        let maskSide = 16
        var mask = [Float](repeating: 0, count: maskSide * maskSide)
        let sourceWidth = max(1, maxX - minX + 1)
        let sourceHeight = max(1, maxY - minY + 1)
        for y in 0..<height {
            for x in 0..<width {
                let alpha = pixels[(y * width + x) * 4 + 3]
                guard alpha >= 64 else { continue }
                let visualY = CGFloat(height - 1 - y)
                let maskX = min(
                    maskSide - 1,
                    Int(CGFloat(x - minX) * CGFloat(maskSide) / CGFloat(sourceWidth))
                )
                let maskY = min(
                    maskSide - 1,
                    Int((visualY - CGFloat(minY)) * CGFloat(maskSide) / CGFloat(sourceHeight))
                )
                mask[maskY * maskSide + maskX] =
                    max(mask[maskY * maskSide + maskX], Float(alpha) / 255)
            }
        }
        return PaintedGlyph(
            height: CGFloat(maxY - minY + 1) / format.scale * abs(source.transform.d),
            mask: mask
        )
    }

    private func maskDistance(_ lhs: [Float], _ rhs: [Float]) -> Float {
        zip(lhs, rhs).reduce(0) { distance, pair in
            let delta = pair.0 - pair.1
            return distance + delta * delta
        }
    }

    private func verticallyFlippedMaskDistance(
        _ lhs: [Float],
        _ rhs: [Float]
    ) -> Float {
        let side = 16
        return (0..<side).reduce(Float(0)) { distance, y in
            (0..<side).reduce(distance) { rowDistance, x in
                let delta = lhs[y * side + x] - rhs[(side - 1 - y) * side + x]
                return rowDistance + delta * delta
            }
        }
    }
}
#endif
