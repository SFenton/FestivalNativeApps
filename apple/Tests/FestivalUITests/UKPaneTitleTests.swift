#if DEBUG && os(iOS)
import FestivalCore
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("UIKit pane title geometry")
struct UKPaneTitleTests {
    @Test("Root roles force leading full-sized titles on every phone and Duo chrome")
    func rootRolesOverridePaneAndNativeModes() {
        let root = UKPageTitleMode(
            mode: .large, role: .root,
            keepsNativeModeOnOpenDuo: true, keepsNavigationBarVisible: false,
            titleIcon: nil, titleIdentifier: nil
        )
        let phone = UKPageTitlePolicy.resolve(
            root, floatsPageTools: true, layout: .standardPhone, splitPane: nil
        )
        #expect(phone.largeTitle == .never)
        #expect(phone.style == .editor)
        #expect(!phone.paneTitle)

        let unfolded = DeviceLayout.resolve(LayoutSignals(
            uikitSize: CGSize(width: 951, height: 669),
            widthClass: .regular, heightClass: .regular,
            safeArea: UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 84),
            verticalBarIsLeading: false, hinge: .fullyOpen,
            occlusions: [], divisions: [], hinges: [], usesSidebarShell: false
        ))
        let panes: [SplitPaneRole?] = [nil, .leading, .trailing]
        for pane in panes {
            let resolved = UKPageTitlePolicy.resolve(
                root, floatsPageTools: false, layout: unfolded, splitPane: pane
            )
            #expect(resolved.largeTitle == .never)
            #expect(resolved.style == .editor)
            #expect(!resolved.paneTitle)
        }
    }

    @Test("Root roles use inline-large on regular iPad while page roles keep pane titles")
    func rootsUseInlineLargeWithoutRegressingPages() {
        let iPad = DeviceLayout.resolve(LayoutSignals(
            uikitSize: CGSize(width: 1180, height: 820),
            widthClass: .regular, heightClass: .regular,
            safeArea: .zero, verticalBarIsLeading: nil, hinge: nil,
            occlusions: [], divisions: [], hinges: [], usesSidebarShell: true
        ))
        let root = UKPageTitlePolicy.resolve(
            UKPageTitleMode(
                mode: .automatic, role: .root,
                keepsNativeModeOnOpenDuo: false, keepsNavigationBarVisible: false,
                titleIcon: nil, titleIdentifier: nil
            ),
            floatsPageTools: false, layout: iPad, splitPane: .leading
        )
        #expect(root == UKPageTitlePolicy.Resolved(
            largeTitle: .inline, style: .navigator, paneTitle: false,
            inlineCustomTitle: false, keepsBarVisible: false
        ))

        let page = UKPageTitlePolicy.resolve(
            UKPageTitleMode(
                mode: .large, role: .page,
                keepsNativeModeOnOpenDuo: true, keepsNavigationBarVisible: false,
                titleIcon: nil, titleIdentifier: nil
            ),
            floatsPageTools: false,
            layout: DeviceLayout.resolve(LayoutSignals(
                uikitSize: CGSize(width: 951, height: 669),
                widthClass: .regular, heightClass: .regular,
                safeArea: UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 84),
                verticalBarIsLeading: false, hinge: .fullyOpen,
                occlusions: [], divisions: [], hinges: [], usesSidebarShell: false
            )),
            splitPane: .trailing
        )
        #expect(page == UKPageTitlePolicy.Resolved(
            largeTitle: .never, style: .navigator, paneTitle: true,
            inlineCustomTitle: false, keepsBarVisible: true
        ))
    }

    @Test("Page titles use inline custom content on horizontal bars and identified trailing panes")
    func customTitlesResolveForHorizontalChrome() {
        let custom = UKPageTitleMode(
            mode: .inline, role: .page,
            keepsNativeModeOnOpenDuo: false, keepsNavigationBarVisible: false,
            titleIcon: .lead, titleSubtitle: "26 entries",
            titleIdentifier: "fst.song-leaderboard.board-title"
        )
        let phone = UKPageTitlePolicy.resolve(
            custom, floatsPageTools: true, layout: .standardPhone, splitPane: nil
        )
        #expect(!phone.paneTitle)
        #expect(phone.inlineCustomTitle)

        let plain = UKPageTitleMode(
            mode: .inline, role: .page,
            keepsNativeModeOnOpenDuo: false, keepsNavigationBarVisible: false,
            titleIcon: nil, titleIdentifier: "fst.song-band-leaderboard.board-title"
        )
        let trailing = UKPageTitlePolicy.resolve(
            plain, floatsPageTools: false, layout: .standardPhone, splitPane: .trailing
        )
        #expect(!trailing.paneTitle)
        #expect(trailing.inlineCustomTitle)
    }

    @Test("Controller-owned song titles never resolve to a second custom title")
    func managedTitlesStayControllerOwned() {
        let managed = UKPageTitleMode(
            mode: .inline, role: .page,
            keepsNativeModeOnOpenDuo: false, keepsNavigationBarVisible: true,
            titleIcon: nil, managesCustomTitleView: true, titleIdentifier: nil
        )
        let resolved = UKPageTitlePolicy.resolve(
            managed, floatsPageTools: false, layout: .standardPhone, splitPane: .trailing
        )

        #expect(!resolved.paneTitle)
        #expect(!resolved.inlineCustomTitle)
        #expect(resolved.keepsBarVisible)
    }

    @Test("Pane title centers on the visible span with one accessible heading")
    func centersOnVisibleSpan() throws {
        let title = UKPaneTitleView(
            instrument: .bass, title: "Bass Rankings", subtitle: "26 entries",
            identifier: "fst.full-rankings.pane-title"
        )
        title.frame = CGRect(x: 0, y: 0, width: 600, height: 44)
        title.visibleSpanProvider = { _ in
            CGRect(x: 0, y: 0, width: 520, height: 44)
        }
        title.layoutIfNeeded()

        #expect(abs(title.debugContentFrame.midX - 260) <= 1)
        #expect(title.isAccessibilityElement)
        #expect(title.accessibilityTraits.contains(.header))
        #expect(title.accessibilityLabel == "Bass Rankings, 26 entries")
        #expect(title.accessibilityIdentifier == "fst.full-rankings.pane-title")
        #expect(title.debugContentFrame.width <= 260)
    }

    @Test("The painted icon and text, not a padded wrapper, center on the span")
    func paintedTitleCentersOnSpan() throws {
        let title = UKPaneTitleView(
            instrument: .bass, title: "Bass Rankings",
            identifier: "fst.full-rankings.pane-title"
        )
        title.frame = CGRect(x: 0, y: 0, width: 360, height: 44)
        title.visibleSpanProvider = { _ in CGRect(x: 16, y: 0, width: 350, height: 44) }
        title.layoutIfNeeded()

        let label = try #require(Self.firstLabel(in: title))
        let labelFrame = label.convert(label.bounds, to: title)
        let content = title.debugContentFrame
        #expect(abs(labelFrame.maxX - content.maxX) <= 1)
        #expect(abs(content.midX - 191) <= 1)
        #expect(content.width < 260)
    }

    private static func firstLabel(in view: UIView) -> UILabel? {
        for subview in view.subviews {
            if let label = subview as? UILabel { return label }
            if let label = firstLabel(in: subview) { return label }
        }
        return nil
    }

    @Test("Pane title offers its name to Large Content Viewer at AX5")
    func offersLargeContentAtAccessibilitySize() {
        let title = UKPaneTitleView(
            instrument: .bass, title: "Bass Rankings", subtitle: "26 entries",
            identifier: "fst.full-rankings.pane-title"
        )
        title.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge

        #expect(title.showsLargeContentViewer)
        #expect(title.largeContentTitle == "Bass Rankings, 26 entries")
        #expect(title.interactions.contains { $0 is UILargeContentViewerInteraction })
        #expect(title.matches(instrument: .bass, title: "Bass Rankings", subtitle: "26 entries",
                              identifier: "fst.full-rankings.pane-title"))
        #expect(!title.matches(instrument: .bass, title: "Bass Rankings", subtitle: nil,
                               identifier: "fst.full-rankings.pane-title"))
    }

    @Test("Compact titles retain matching content, alignment and accessibility identity")
    func compactTitleMatchesItsIdentity() {
        let title = UKInstrumentPageTitleView(
            instrument: .lead, title: "Lead", subtitle: "26 entries",
            style: .pinned, alignment: .leading, identifier: "fst.song-leaderboard.board-title"
        )

        #expect(title.matches(
            instrument: .lead, title: "Lead", subtitle: "26 entries",
            alignment: .leading, identifier: "fst.song-leaderboard.board-title"
        ))
        #expect(!title.matches(
            instrument: .lead, title: "Lead", subtitle: nil,
            alignment: .leading, identifier: "fst.song-leaderboard.board-title"
        ))
        #expect(title.showsLargeContentViewer)
        #expect(title.largeContentTitle == "Lead, 26 entries")
        #expect(title.interactions.contains { $0 is UILargeContentViewerInteraction })
    }

    @Test("Pinned titles keep the instrument leading and cap both lines at AX5")
    func compactTitleFitsAccessibilityBar() throws {
        let traits = UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge)
        var title: UKInstrumentPageTitleView!
        traits.performAsCurrent {
            title = UKInstrumentPageTitleView(
                instrument: .lead, title: "Lead", subtitle: "26 entries",
                style: .pinned, alignment: .leading, identifier: "title"
            )
        }
        title.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        title.frame = CGRect(x: 0, y: 0, width: 260, height: 44)
        title.layoutIfNeeded()
        let views = Self.descendants(of: title)
        let icon = try #require(views.compactMap { $0 as? UKInstrumentIconView }.first)
        let labels = views.compactMap { $0 as? UILabel }
        let heading = try #require(labels.first { $0.text == "Lead" })
        let subtitle = try #require(labels.first { $0.text == "26 entries" })
        #expect(icon.image != nil && !icon.isHidden)
        #expect(icon.convert(icon.bounds, to: title).maxX <= heading.convert(heading.bounds, to: title).minX)
        #expect(heading.font.pointSize <= 20)
        #expect(subtitle.font.pointSize <= 15)
        #expect(title.accessibilityLabel == "Lead, 26 entries")
        #expect(title.accessibilityTraits.contains(.header))
        #expect(title.showsLargeContentViewer)
    }

    private static func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    @Test("Pane title clamps beside a reserved leading item")
    func clampsBesideLeadingBarItems() {
        let title = UKPaneTitleView(
            instrument: nil, title: "Leaderboards",
            identifier: "fst.leaderboards.pane-title"
        )
        title.frame = CGRect(x: 200, y: 0, width: 400, height: 44)
        title.visibleSpanProvider = { _ in
            CGRect(x: -200, y: 0, width: 400, height: 44)
        }
        title.layoutIfNeeded()

        #expect(title.debugContentFrame.minX >= -0.5)
        #expect(abs(title.debugContentFrame.midX - title.debugContentFrame.width / 2) <= 1)
    }
}
#endif
