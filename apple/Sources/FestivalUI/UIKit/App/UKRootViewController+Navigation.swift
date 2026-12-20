#if os(iOS)
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import UIKit

/// The result of selecting a section, before UIKit has finished showing it.
struct UKSectionSelection {
    /// The stack that was selected before the action.
    let previous: FestivalSection
    /// The stack selected by the action.
    let next: FestivalSection

    /// The departing stack that keeps the existing reset-on-leave policy.
    var resetAfterSelection: FestivalSection? {
        guard previous != next, FestivalTabPolicy.resetsPathOnLeave(previous) else { return nil }
        return previous
    }
}

// MARK: - Tab bar delegate

extension UKRootViewController: UITabBarControllerDelegate {
    @available(iOS 18.0, *)
    func tabBarController(_ tabBarController: UITabBarController, shouldSelectTab tab: UITab) -> Bool {
        // A re-tap on the selected section's tab pops it to its root (web tab semantics), and
        // stops there: letting the selection through re-runs `selectSection`, whose second,
        // unanimated pop lands mid-transition and leaves the old page on screen. Compare by
        // section, not object: `selectedTab` need not be the instance passed here.
        if !applyingTabSelection, !searchActive,
           let section = sections.first(where: { "fst.tab.\($0.rawValue)" == tab.identifier }),
           section == selected, tab.identifier == tabBarController.selectedTab?.identifier {
            stacks[section]?.popToRoot(animated: true)
            return false
        }
        return true
    }

    @available(iOS 18.0, *)
    func tabBarController(_ tabBarController: UITabBarController, didSelectTab selectedTab: UITab, previousTab: UITab?) {
        guard !applyingTabSelection else { return }
        let next: RootTab
        if selectedTab === searchTabRef {
            next = .search
        } else if let section = sections.first(where: { "fst.tab.\($0.rawValue)" == selectedTab.identifier }) {
            next = .section(section)
        } else {
            return
        }
        applyTransition(RootTabTransition.choose(next, selected: selected, searchActive: searchActive), fromTabBar: true)
    }

    func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
        guard #unavailable(iOS 18.0), !applyingTabSelection else { return }
        let next: RootTab
        if viewController === searchNavigation {
            next = .search
        } else if let stack = viewController as? UKSectionStack {
            next = .section(stack.section)
        } else {
            return
        }
        applyTransition(RootTabTransition.choose(next, selected: selected, searchActive: searchActive), fromTabBar: true)
    }
}

// MARK: - Transitions

extension UKRootViewController {
    /// Carries out a tab, search or sidebar transition (the programmatic entry point).
    ///
    /// - Parameter transition: What changed (``RootTabTransition``).
    func perform(_ transition: RootTabTransition) {
        applyTransition(transition, fromTabBar: false)
    }

    private func applyTransition(_ transition: RootTabTransition, fromTabBar: Bool) {
        var selection: UKSectionSelection?
        switch transition {
        case .none:
            break
        case .openSearch:
            searchActive = true
        case .closeSearch:
            searchActive = false
        case let .select(section):
            searchActive = false
            if section == .shop {
                openRoute(.shop)
            } else {
                selection = selectSection(section)
            }
        case let .push(route):
            searchActive = false
            openRoute(route)
        }
        shellState.searchActive = searchActive
        shellState.selectedSection = selected
        syncTabSelection()
        resetDepartingStack(after: selection)
        updateFloatingTools()
        updateEdgeSwipe()
        drawerReload()
        refreshBackground()
    }

    /// Changes the root section with web tab semantics.
    ///
    /// - Parameter next: Section chosen by a tab, flyout row or drawer item.
    /// - Returns: The old and new selection, so the caller can reset the old path
    ///   only after UIKit has moved the new stack on screen.
    @discardableResult
    func selectSection(_ next: FestivalSection) -> UKSectionSelection? {
        guard stackFor(next) != nil else { return nil }
        let selection = UKSectionSelection(previous: selected, next: next)
        if next == selected {
            stacks[next]?.popToRoot(animated: false)
        } else {
            selected = next
            shellState.selectedSection = next
            publishSplitSelection()
        }
        return selection
    }

    /// Applies the existing path policy only after the destination tab is visible.
    ///
    /// - Parameter selection: The selection made by ``selectSection(_:)``.
    private func resetDepartingStack(after selection: UKSectionSelection?) {
        guard let departing = selection?.resetAfterSelection else { return }
        stacks[departing]?.popToRoot(animated: false)
    }

    /// Publishes the active split's exact selection, including in-place replacements.
    func publishSplitSelection() {
        let selection = stacks[selected]?.openDetailRoute
        if shellState.splitSelection != selection { shellState.splitSelection = selection }
    }

    /// The profile button: the selected player's Statistics, or profile search.
    func pressProfileButton() {
        let statisticsVisible = sections.contains(.statistics)
        switch ProfileButtonAction.resolve(
            selectedPlayer: session.selectedPlayer, statisticsVisible: statisticsVisible, selected: selected,
            searchActive: searchActive, topRoute: stacks[selected]?.topRoute
        ) {
        case .chooseProfile: presentProfile()
        case let .navigate(transition): perform(transition)
        }
    }

    /// Go back one page in the selected section (⌘[), including within a trailing pane.
    func goBack() {
        guard !searchActive else { return }
        stacks[selected]?.pop()
    }

    /// Reacts to a changed selected profile or catalogue-independent session state.
    func sessionChanged() {
        let player = session.selectedPlayer
        _ = player?.accountId
        _ = session.selectedBand?.bandType
        _ = session.selectedBand?.teamKey
        guard isViewLoaded else { return }
        rebuildSections()
        if !FestivalLaunch.keepsProfileRoutes {
            for stack in stacks.values {
                let resolved = ProfileRoutePolicy.resolve(stack.path, profile: profileKind)
                if resolved != stack.path { stack.setPath(resolved, animated: false) }
            }
        }
        drawerReload()
    }

    /// Settings changes (Hide Item Shop, instrument toggles) that change the section set.
    @objc func settingsChanged() {
        rebuildSections()
        if UKSettings.bool("fst.settings.hideShop", default: false) {
            for (section, stack) in stacks {
                guard let index = stack.path.firstIndex(of: .shop) else { continue }
                stack.setPath(Array(stack.path.prefix(index)), animated: false)
                if section == .songs, let songs = stack.root as? UKSongsViewController {
                    songs.showNavigationNotice(ShopScreen.hiddenNavigationNotice)
                }
            }
        }
    }

    /// Opens the content an "Open in New Window" request carried (a song needs the catalogue).
    func applyWindowRoute() async {
        guard !windowRouteApplied, case let .song(songId)? = windowRoute else { return }
        windowRouteApplied = true
        guard let payload = try? await session.catalog(),
              let song = payload.catalog.songs.first(where: { $0.songId == songId }) else { return }
        stacks[.songs]?.setPath([.songDetail(song)], animated: false)
        if selected != .songs { perform(.select(.songs)) }
    }
}

// MARK: - UKNavigating

extension UKRootViewController: UKNavigating {
    func push(_ route: AppRoute) {
        openRoute(route)
    }

    func pop() { stacks[selected]?.pop() }

    func replaceTop(with route: AppRoute) { stacks[selected]?.replaceTop(with: route) }

    func select(_ section: FestivalSection) {
        if section == .shop {
            openRoute(.shop)
        } else {
            perform(RootTabTransition.choose(.section(section), selected: selected, searchActive: searchActive))
        }
    }

    func openDrawer() { openDrawer(animated: true) }

    func presentProfile() {
        let sheet = UKProfileSelection.make(session: session, layout: { [weak self] in self?.layout ?? .standardPhone }) {
            [weak self] route in self?.openRoute(route, animated: false)
        }
        presentSheet(sheet, detents: nil)
    }

    func selectDetail(_ route: AppRoute) {
        if FestivalTabPolicy.ownership(
            for: route,
            visible: sections,
            selectedAccountId: session.selectedPlayer?.accountId
        ) != nil {
            openRoute(route)
        } else {
            stacks[selected]?.select(route)
        }
    }

    @discardableResult func closeDetail() -> Bool { stacks[selected]?.closeDetail() ?? false }

    func openSearch() { perform(.openSearch) }

    func presentNotifications() { presentNotifications(revealsRouteWithDismissal: false) }

    /// Opens the shell's Notifications modal.
    ///
    /// - Parameter revealsRouteWithDismissal: True for the standalone bell, which reveals the destination
    ///   as it closes. The horizontal account menu or pill, and menu commands, push after dismissal.
    func presentNotifications(revealsRouteWithDismissal: Bool) {
        let presenter = presentedViewController ?? self
        guard !(presenter is UIAlertController) else { return }
        let page = UKShellSheets.notifications(session) { [weak self] route, sheet in
            guard let self, let presenter = sheet.presentingViewController,
                  !sheet.isBeingDismissed else { return }
            if revealsRouteWithDismissal {
                self.openRoute(route, animated: false)
                presenter.dismiss(animated: true)
            } else {
                presenter.dismiss(animated: true) { [weak self] in
                    self?.openRoute(route)
                }
            }
        }
        // Fit the compact list before the system starts animating the sheet. UIKit still
        // lays it out at its final detent and safe area during presentation.
        if let navigation = page as? UINavigationController, let surface = presenter.viewIfLoaded,
           surface.window != nil, !surface.bounds.isEmpty, presenter.traitCollection.horizontalSizeClass == .compact {
            presenter.traitCollection.performAsCurrent {
                navigation.view.bounds.size = surface.bounds.size
                navigation.topViewController?.loadViewIfNeeded()
                navigation.view.setNeedsLayout()
                navigation.view.layoutIfNeeded()
            }
        }
        presentSheet(page, detents: [.large()])
    }

    /// Presents a sheet over the window.
    ///
    /// - Parameters:
    ///   - controller: The sheet's root.
    ///   - detents: Sheet detents; nil is the large sheet (`festivalSheet()`).
    func presentSheet(_ controller: UIViewController, detents: [UISheetPresentationController.Detent]?) {
        let top = presentedViewController ?? self
        if top is UIAlertController { return }
        let navigation = controller as? UINavigationController ?? UINavigationController(rootViewController: controller)
        navigation.modalPresentationStyle = .pageSheet
        navigation.overrideUserInterfaceStyle = .dark
        if let sheet = navigation.sheetPresentationController {
            sheet.detents = detents ?? [.large()]
            sheet.prefersGrabberVisible = false
        }
        shellState.drawerPresented = shellState.drawerPresented
        top.present(navigation, animated: true)
    }

    /// Opens a route through its owning UIKit stack.
    ///
    /// Phone-only pages with a hidden tab open under their visible host: Leaderboards and
    /// Rivals replace Compete's root directly without loading Compete underneath (re-tapping
    /// Compete restores the Compete hub), cross-tab Song Detail replaces Songs' root directly
    /// with a Back button returning to the originating tab (while Songs-local taps push
    /// normally), and Item Shop resets under Songs so Back reaches Songs; other tabs keep
    /// their paths.
    ///
    /// - Parameters:
    ///   - route: The route to show.
    ///   - animated: Whether an ownership reset animates.
    func openRoute(_ route: AppRoute, animated: Bool = true) {
        guard FestivalLaunch.keepsProfileRoutes || ProfileRoutePolicy.allowed(route, for: profileKind) else {
            return
        }
        let wasSearching = searchActive
        if wasSearching { searchActive = false }
        guard let owner = FestivalTabPolicy.ownership(
            for: route,
            visible: sections,
            selectedAccountId: session.selectedPlayer?.accountId
        ) else {
            if wasSearching { syncTabSelection() }
            if animated {
                stacks[selected]?.push(route)
            } else if let stack = stacks[selected] {
                stack.setPath(stack.path + [route], animated: false)
            }
            return
        }
        let hidden = owner.route == .shop
            && UKSettings.bool("fst.settings.hideShop", default: false)
        var selection: UKSectionSelection?
        let origin = selected
        guard let stack = stackFor(owner.host) else { return }
        if owner.presentation == .crossTabDirectDetail, origin != owner.host {
            selection = selectSection(owner.host)
            stack.replaceRoot(with: owner.route, returningTo: origin)
        } else if !owner.resetsHostTrail, selected == owner.host {
            if stack.topRoute != owner.route { stack.push(owner.route) }
        } else if !owner.resetsHostTrail, stack.topRoute == owner.route {
            selection = selectSection(owner.host)
        } else {
            if selected != owner.host { selection = selectSection(owner.host) }
            stack.setPath(
                hidden ? [] : [owner.route],
                animated: animated && owner.presentation != .replaceRoot
            )
        }
        if hidden, let page = stack.root as? UKSongsViewController {
            page.showNavigationNotice(ShopScreen.hiddenNavigationNotice)
        }
        shellState.searchActive = false
        shellState.selectedSection = selected
        syncTabSelection()
        resetDepartingStack(after: selection)
        updateFloatingTools()
        updateEdgeSwipe()
        drawerReload()
        refreshBackground()
    }
}

// MARK: - Section stack host

extension UKRootViewController: UKSectionStackHost {
    var stackLayout: DeviceLayout { layout }

    func stackMakeScreen(_ route: AppRoute, section: FestivalSection) -> UIViewController {
        let screen = UKRouteDestination.make(route, context: context(for: section))
        return screen
    }

    func stackWillShow(_ controller: UIViewController, in stack: UKSectionStack, navigation: UINavigationController) {
        let isRoot = controller === stack.leading.viewControllers.first && navigation === stack.leading
        if isRoot {
            installRootChrome(on: controller)
        }
        if stack.section == selected {
            refreshBackground(incoming: controller, in: stack, navigation: navigation)
            updateEdgeSwipe()
            guard stacks[stack.section] === stack else { return }
            if stack.isApplyingPath {
                navigation.transitionCoordinator?.animate(alongsideTransition: nil) { [weak self] _ in
                    self?.refreshBackground()
                }
            } else if let coordinator = navigation.transitionCoordinator {
                let section = stack.section
                pageToolsTransitionDepth[section, default: 0] += 1
                updateFloatingTools()
                coordinator.animate(alongsideTransition: nil) { [weak self] _ in
                    guard let self else { return }
                    let remaining = (self.pageToolsTransitionDepth[section] ?? 1) - 1
                    if remaining > 0 {
                        self.pageToolsTransitionDepth[section] = remaining
                    } else {
                        self.pageToolsTransitionDepth.removeValue(forKey: section)
                    }
                    self.updateFloatingTools()
                    if !self.hasAnyFloatingToolsTransition {
                        self.releaseDeferredTopReserves()
                    }
                    self.refreshBackground()
                }
            } else {
                updateFloatingTools()
            }
        }
    }

    func stackDidChangePath(_ stack: UKSectionStack) {
        if stack.section == selected {
            publishSplitSelection()
            updateEdgeSwipe()
            drawerReload()
            refreshBackground()
        }
        refreshChrome(for: stack)
        updateFloatingTools()
    }

    func stackReturn(_ stack: UKSectionStack, to origin: FestivalSection) {
        let target = sections.contains(origin) ? origin : FestivalTabPolicy.resolve(origin, in: sections)
        if target == stack.section {
            stack.popToRoot(animated: false)
            return
        }
        selected = target
        shellState.selectedSection = target
        syncTabSelection()
        // Reset the cross-tab host stack only after the originating tab is visible so
        // its canonical root (e.g. Songs) never flashes during the return.
        stack.popToRoot(animated: false)
        updateFloatingTools()
        updateEdgeSwipe()
        drawerReload()
        refreshBackground()
    }
}

// MARK: - Navigation controller delegate (flyout Search page)

extension UKRootViewController: UINavigationControllerDelegate {}
#endif
