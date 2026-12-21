#if os(iOS)
import CoreFoundation
@testable import FestivalCore
import FestivalDesign
import Testing
import UIKit
@testable import FestivalAppSupport
@testable import FestivalUI

private actor RailBandRankingsTransport: HTTPTransport {
    private(set) var pages: [Int] = []

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, url.host == "127.0.0.1", request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: {
                  $0.lowercased().hasPrefix("x-fst-selected-")
              }) != true else { throw FestivalAPIError.invalidResource }
        if url.path == "/api/publication" {
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":1,"publishedScrapeId":1,
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        }
        guard url.path == "/api/rankings/bands/Band_Duets",
              request.value(forHTTPHeaderField: "X-FST-Publication-Id") == "1",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let pageValue = components.queryItems?.first(where: { $0.name == "page" })?.value,
              let page = Int(pageValue), (1...2).contains(page) else {
            throw FestivalAPIError.invalidResource
        }
        pages.append(page)
        let rank = page == 1 ? 1 : 26
        let data = try JSONSerialization.data(withJSONObject: [
            "bandType": "Band_Duets", "rankBy": "totalscore", "page": page,
            "pageSize": 25, "totalTeams": 50,
            "entries": [[
                "bandId": "fixture-band-\(rank)", "teamKey": "fixture-team-\(rank)",
                "teamMembers": [
                    ["accountId": "member-\(rank)a", "displayName": "Member \(rank)A"],
                    ["accountId": "member-\(rank)b", "displayName": "Member \(rank)B"],
                ],
                "songsPlayed": 30, "totalChartedSongs": 50, "coverage": 0.6,
                "rawSkillRating": 0.02, "adjustedSkillRating": 0.02, "adjustedSkillRank": rank,
                "weightedRating": 0.03, "weightedRank": rank, "fcRate": 0.4, "fcRateRank": rank,
                "totalScore": 50_000_000, "totalScoreRank": rank, "avgAccuracy": 0.95,
                "fullComboCount": 10, "avgStars": 4.5, "bestRank": 1, "avgRank": 3.1,
            ]],
        ] as [String: Any])
        return HTTPResult(status: 200, data: data, headers: ["X-FST-Publication-Id": "1"])
    }
}

// MARK: - Native rail, filters and pager

@MainActor
@Suite("UIKit rail equivalence", .serialized)
struct UKRailEquivalenceTests {
    private enum Pose: CaseIterable {
        case foldedPortrait, foldedLandscape, flatLandscape, book, flatPortrait, bookPortrait, bookReturn,
             foldedReturn, flatReturn, outerLandscape

        static let filterTransitions: [Self] = [
            .foldedPortrait, .flatLandscape, .book, .flatReturn, .flatPortrait, .bookPortrait,
            .bookReturn, .foldedLandscape,
        ]

        var size: CGSize {
            switch self {
            case .foldedPortrait, .foldedReturn: CGSize(width: 466, height: 678)
            case .foldedLandscape, .outerLandscape: CGSize(width: 678, height: 466)
            case .flatPortrait, .bookPortrait: CGSize(width: 669, height: 951)
            default: CGSize(width: 951, height: 669)
            }
        }

        var layout: DeviceLayout {
            let folded = self == .foldedPortrait || self == .foldedLandscape || self == .foldedReturn || self == .outerLandscape
            let portrait = self == .foldedPortrait || self == .foldedReturn || self == .flatPortrait || self == .bookPortrait
            let book = self == .book || self == .bookPortrait || self == .bookReturn
            let edge: FestivalHorizontalEdge? = portrait && !folded ? nil : (self == .foldedLandscape ? .leading : .trailing)
            return DeviceLayout.resolve(LayoutSignals(
                size: size, widthClass: folded ? .compact : .regular,
                heightClass: folded && !portrait ? .compact : .regular,
                safeAreaInsets: FestivalEdgeInsets(top: 0, leading: edge == .leading ? 84 : 0,
                                                   bottom: self == .outerLandscape ? 21 : 0,
                                                   trailing: edge == .trailing ? 84 : 0),
                verticalBarEdge: edge,
                hinge: folded ? .closed : (book ? .partiallyOpen : .fullyOpen),
                divisions: book ? (portrait
                    ? [CGRect(x: 0, y: 455, width: 669, height: 41)]
                    : [CGRect(x: 455, y: 0, width: 41, height: 669)]) : []
            ))
        }
    }

    @Test("T0718: the native filter capsule and editable frame survive eight Duo transitions")
    func filterCapsuleTracksEightNativeTransitions() throws {
        let owner = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 951, height: 951))
        window.rootViewController = owner
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        var layout = Pose.foldedPortrait.layout
        let field = UKBottomSearchField(prompt: "Filter Songs", label: "Filter Songs",
                                        identifier: "fst.songs.filter-field", clearIdentifier: "fst.songs.filter-clear")
        field.install(in: owner, layout: { layout })
        let glass = try #require(descendants(in: field).compactMap { $0 as? UKGlassView }.first)
        let editor = field.field
        let clear = try #require(descendants(in: field).compactMap { $0 as? UIButton }.first)
        let icon = try #require(descendants(in: field).compactMap { $0 as? UIImageView }.first)
        field.text = "Pulse"
        let caret = try #require(editor.position(from: editor.beginningOfDocument, offset: 2))
        editor.selectedTextRange = editor.textRange(from: caret, to: caret)
        for pose in Pose.filterTransitions {
            layout = pose.layout
            window.frame = CGRect(origin: .zero, size: pose.size)
            owner.view.frame = CGRect(origin: .zero, size: pose.size)
            window.layoutIfNeeded()
            field.refreshPlacement()
            owner.view.setNeedsLayout()
            owner.view.layoutIfNeeded()
            field.layoutIfNeeded()
            let capsule = field.convert(glass.bounds, from: glass)
            let text = field.convert(editor.bounds, from: editor)
            let glyph = field.convert(icon.bounds, from: icon)
            let clearFrame = field.convert(clear.bounds, from: clear)
            let page = owner.view.convert(owner.view.safeAreaLayoutGuide.layoutFrame, to: window)
            let fieldFrame = owner.view.convert(field.bounds, from: field)
            let capsuleFrame = owner.view.convert(glass.bounds, from: glass)
            let fold = pose.layout.splitHinge
            let verticalFold = fold.flatMap { $0.height >= $0.width ? $0 : nil }
            let leading = verticalFold.map { $0.maxX + 16 } ?? (page.minX + 16)
            #expect(capsule.width > 0 && text.width > 0, "\(pose)")
            #expect(abs(capsule.width - field.bounds.width) <= 0.5, "\(pose)")
            #expect(abs(capsuleFrame.minX - leading) <= 0.5, "\(pose): capsule \(capsuleFrame), page \(page)")
            #expect(abs(capsuleFrame.maxX - (page.maxX - 16)) <= 0.5, "\(pose): capsule \(capsuleFrame), page \(page)")
            #expect(abs(fieldFrame.minX - leading) <= 0.5 && abs(fieldFrame.maxX - (page.maxX - 16)) <= 0.5,
                    "\(pose): field \(fieldFrame), page \(page)")
            #expect(capsuleFrame.minY >= 0 && capsuleFrame.maxY <= owner.view.bounds.maxY + 0.5, "\(pose)")
            #expect(text.minX > glyph.maxX && clearFrame.minX >= text.maxX - 0.5, "\(pose)")
            #expect(abs(text.minX - glyph.maxX - 8) <= 0.5, "\(pose)")
            #expect(abs(clearFrame.minX - text.maxX - 8) <= 0.5, "\(pose)")
            #expect(text.minX >= capsule.minX + 12 && text.maxX <= capsule.maxX - 12, "\(pose)")
            #expect(abs(text.midY - capsule.midY) <= 1, "\(pose)")
            #expect(clearFrame.width >= 44 && clearFrame.height >= 44, "\(pose)")
            #expect(field.field === editor && field.text == "Pulse", "\(pose)")
            #expect(editor.selectedTextRange.map { editor.offset(from: editor.beginningOfDocument, to: $0.start) } == 2)
            if pose == .book || pose == .bookReturn {
                let hinge = try #require(verticalFold)
                #expect(capsuleFrame.minX >= hinge.maxX + 16 - 0.5 && capsule.width < pose.size.width / 2, "\(pose)")
            } else if pose == .bookPortrait {
                let hinge = try #require(fold)
                #expect(hinge.width > hinge.height && capsuleFrame.minY > hinge.maxY, "\(pose)")
                #expect(capsule.width > 200, "\(pose)")
            } else {
                #expect(capsule.width > 200, "\(pose)")
            }
        }
    }

    @Test("T0719: mounted Duo field backing stays opaque and bordered without backdrop bleed")
    func mountedFilterBackingBlocksBackdropInEveryAccessibilityMode() throws {
        for (less, contrast) in [(false, false), (true, false), (false, true), (true, true)] {
            let owner = UIViewController()
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 466, height: 678))
            window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            window.rootViewController = owner
            window.makeKeyAndVisible()
            defer { window.isHidden = true }
            let field = UKBottomSearchField(prompt: "Filter Songs", label: "Filter Songs",
                                            identifier: "fst.songs.filter-field", clearIdentifier: "fst.songs.filter-clear")
            owner.view.addSubview(field)
            field.frame = CGRect(x: 16, y: 500, width: 350, height: 48)
            field.text = "Pulse"
            field.traitOverrides.accessibilityContrast = contrast ? .high : .normal
            let glass = try #require(descendants(in: field).compactMap { $0 as? UKGlassView }.first)
            let effect = try #require(glass.subviews.compactMap { $0 as? UIVisualEffectView }.first)
            glass.traitOverrides.accessibilityContrast = contrast ? .high : .normal
            glass.updateTraitsIfNeeded()
            field.layoutIfNeeded()
            glass.applySurface(reduceTransparency: less)
            #expect(field.field.accessibilityLabel == "Filter Songs")
            #expect(field.field.accessibilityTraits.contains(.searchField))
            #expect(field.field.textColor == BrandUIColors.textPrimary)
            if less || contrast {
                #expect(effect.effect == nil)
                #expect(effect.backgroundColor == BrandUIColors.cardBackground)
                #expect(effect.backgroundColor?.cgColor.alpha == 1)
                #expect(effect.contentView.backgroundColor == nil)
                #expect(effect.layer.borderWidth == 1)
                #expect(effect.layer.borderColor == BrandUIColors.borderSubtle.cgColor)
                let white = try image(of: field, backdrop: .white)
                let black = try image(of: field, backdrop: .black)
                let red = try image(of: field, backdrop: .red)
                let center = Int(field.bounds.midY)
                let interior = try #require(pixel(white, x: 8, y: center))
                #expect(interior == (try #require(pixel(black, x: 8, y: center))))
                #expect(distance(interior, to: BrandUIColors.cardBackground) <= 6)
                let column = Int(field.bounds.midX + 40)
                var fill = 0
                var border = false
                for y in 0..<Int(field.bounds.height) {
                    let sample = try #require(pixel(red, x: column, y: y))
                    if distance(sample, to: BrandUIColors.cardBackground) <= 6 { fill += 1 }
                    if distance(sample, to: BrandUIColors.borderSubtle) <= 8 { border = true }
                }
                #expect(fill > 20 && border, "opaque fill \(fill), border \(border)")
                for y in 14..<35 {
                    for x in stride(from: 22, to: Int(field.bounds.width) - 22, by: 2) {
                        let a = try #require(pixel(white, x: x, y: y))
                        let b = try #require(pixel(black, x: x, y: y))
                        let c = try #require(pixel(red, x: x, y: y))
                        #expect(a == b && b == c, "backdrop bled at \(x), \(y): \(a), \(b), \(c)")
                    }
                }
                let editor = field.convert(field.field.bounds, from: field.field)
                let inkRegion = CGRect(x: editor.minX + 2, y: editor.minY + 8,
                                       width: min(80, editor.width - 4), height: editor.height - 16)
                // A space keeps the same editing state without painting the longer placeholder.
                field.text = " "
                field.layoutIfNeeded()
                let empty = try image(of: field, backdrop: .red)
                #expect(brightPixels(red, in: inkRegion) - brightPixels(empty, in: inkRegion) > 15,
                        "the field's text must actually paint")
            } else if UKAccessibility.lessTransparency || UKAccessibility.moreContrast {
                #expect(effect.effect == nil && effect.backgroundColor == BrandUIColors.cardBackground)
            } else {
                #expect(effect.effect != nil)
                #expect(effect.backgroundColor == nil)
            }
        }
    }

    @Test("T0813: the native in-content pager stays a 44 pt board control through Duo poses")
    func inContentPagerFitsDuoBoardMatrix() throws {
        let owner = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 951, height: 951))
        window.rootViewController = owner
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let shell = UKShellState()
        for prefix in ["fst.song-leaderboard", "fst.song-band-leaderboard", "fst.full-rankings", "fst.band-rankings"] {
            let board = UKBoardView(gateKey: 0, isLoading: false, spinnerLabel: "Rankings",
                                    spinnerIdentifier: nil, retainsFrame: false, shell: shell)
            owner.view.ukPin(board)
            let pager: UIView
            if prefix == "fst.band-rankings" {
                let bar = UKRankingsFloatingBar(idPrefix: prefix, menuIdentifier: "\(prefix).band-type-menu",
                                                menuIcon: "person.3.fill", shell: shell)
                bar.show(state: RankingsPagerState(page: 2, totalPages: 3), menu: UIMenu(children: []),
                         menuTitle: "Duos", verticalBar: true)
                pager = bar
            } else {
                let text = UKRankingsPagerView(idPrefix: prefix, shell: shell)
                text.show(RankingsPagerState(page: 2, totalPages: 3))
                pager = text
            }
            board.chrome.addArrangedSubview(pager)
            for pose in [Pose.foldedLandscape, .flatLandscape, .book] {
                shell.layout = pose.layout
                owner.view.frame = CGRect(origin: .zero, size: pose.size)
                board.frame = owner.view.bounds
                board.setNeedsLayout()
                owner.view.layoutIfNeeded()
                board.layoutIfNeeded()
                pager.layoutIfNeeded()
                let frame = board.convert(pager.bounds, from: pager)
                #expect(frame.minY >= 0 && frame.maxY <= board.bounds.maxY + 0.5, "\(prefix): \(pose)")
                #expect(board.chrome.arrangedSubviews.first === pager, "\(prefix): \(pose)")
                let arrows = descendants(in: pager).compactMap { $0 as? UKPagerArrowButton }
                #expect(arrows.count == 4, "\(prefix): \(pose)")
                let group = try #require(descendants(in: pager).first {
                    $0.accessibilityIdentifier == "\(prefix).pager"
                })
                let stops = try #require(group.accessibilityElements as? [UIView])
                try #require(stops.count == 5)
                #expect(stops[2].isAccessibilityElement && stops[2].accessibilityTraits.contains(.adjustable))
                #expect(Set(stops.compactMap { $0 as? UKPagerArrowButton }) == Set(arrows))
                #expect(stops.allSatisfy { !$0.isHidden && !$0.accessibilityElementsHidden && $0.alpha > 0 })
                #expect(stops.map(\.accessibilityLabel) == [
                    "First Page", "Previous Page", "Page", "Next Page", "Last Page",
                ])
                for arrow in arrows {
                    let target = pager.convert(arrow.bounds, from: arrow)
                    #expect(target.width >= 44 && target.height >= 44, "\(prefix): \(pose)")
                    #expect(target.minX >= 0 && target.maxX <= pager.bounds.width + 0.5, "\(prefix): \(pose)")
                }
                if pose == .book {
                    let fold = try #require(shell.layout?.splitHinge)
                    let targets = arrows.map { board.convert($0.bounds, from: $0) }
                    #expect(targets.allSatisfy { $0.maxX <= fold.minX || $0.minX >= fold.maxX })
                }
            }
            board.removeFromSuperview()
        }
    }

    @Test("T0811: Band Rankings Next loads page two in place on flat and book Duo")
    func bandRankingsNextLoadsPageTwoInPlace() async throws {
        for pose in [Pose.flatLandscape, .book] {
            let transport = RailBandRankingsTransport()
            let origin = try #require(URL(string: "http://127.0.0.1:9"))
            let api = try FestivalAPI(baseURL: origin, transport: transport)
            let shell = UKRootViewController()
            shell.layout = pose.layout
            shell.layoutOverride = pose.layout
            shell.shellState.layout = pose.layout
            var context = UKContext(session: FestivalSession(factory: { api }))
            context.shell = shell.shellState
            let page = UKBandRankingsViewController(
                context: context, bandType: BandType.duets.rawValue, rankBy: "totalscore", page: 1
            )
            let owner = UIViewController()
            let window = UIWindow(frame: CGRect(origin: .zero, size: pose.size))
            window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            window.rootViewController = owner
            window.makeKeyAndVisible()
            defer { window.isHidden = true }
            shell.view = UIView(frame: CGRect(origin: .zero, size: pose.size))
            owner.addChild(shell)
            owner.view.addSubview(shell.view)
            shell.didMove(toParent: owner)
            shell.addChild(page)
            shell.view.addSubview(page.view)
            page.view.frame = shell.view.bounds
            page.didMove(toParent: shell)
            page.beginAppearanceTransition(true, animated: false)
            page.endAppearanceTransition()

            let prefix = "fst.band-rankings"
            let board = try #require(page.view as? UKBoardView)
            func visibleRow(_ rank: Int) -> Bool {
                board.collectionView.visibleCells.flatMap { self.descendants(in: $0) }
                    .contains { $0.accessibilityIdentifier == "\(prefix).row.fixture-team-\(rank)" }
            }
            try #require(await FrameTicker.wait(timeout: 3) {
                page.view.layoutIfNeeded()
                let views = self.descendants(in: page.view)
                return visibleRow(1)
                    && views.contains { $0.accessibilityIdentifier == "\(prefix).page-info" && $0.accessibilityValue == "1 of 2" }
            } != nil)
            let views = descendants(in: page.view)
            let info = try #require(views.first { $0.accessibilityIdentifier == "\(prefix).page-info" })
            let next = try #require(views.first { $0.accessibilityIdentifier == "\(prefix).page-next" } as? UIButton)
            #expect(next.isEnabled)
            next.sendActions(for: .primaryActionTriggered)
            try #require(await FrameTicker.wait(timeout: 3) {
                page.view.layoutIfNeeded()
                return info.accessibilityValue == "2 of 2"
                    && visibleRow(26)
            } != nil)
            let updated = descendants(in: page.view)
            #expect(updated.contains { $0 === info })
            #expect(updated.contains { $0 === next })
            #expect(!visibleRow(1))
            #expect(!next.isEnabled)
            for action in ["first", "previous", "next", "last"] {
                #expect(updated.filter { $0.accessibilityIdentifier == "\(prefix).page-\(action)" }.count == 1)
            }
            #expect(await transport.pages == [1, 2])
        }
    }

    @Test("T0814: native song-board footer and pager retain a 24 pt maximum gap in standalone and split trailing")
    func songBoardFooterKeepsPagerGap() throws {
        for (pose, split) in [(Pose.foldedPortrait, false), (Pose.outerLandscape, false),
                              (Pose.flatLandscape, false), (Pose.book, false),
                              (Pose.flatLandscape, true), (Pose.book, true)] {
            let owner = UIViewController()
            let window = UIWindow(frame: CGRect(origin: .zero, size: pose.size))
            window.rootViewController = owner
            window.makeKeyAndVisible()
            defer { window.isHidden = true }
            let shell = UKShellState()
            shell.layout = pose.layout
            var context = UKContext(session: FestivalSession(factory: { throw FestivalAPIError.invalidResource }))
            context.shell = shell
            let song = try JSONDecoder().decode(Song.self, from: Data("""
            {"songId":"fixture","title":"Fixture","artist":"Artist","year":2024}
            """.utf8))
            let page = UKSongBoardViewController(context: context, song: song, idPrefix: "fst.song-leaderboard",
                                                 spinnerLabel: "Rankings", spinnerIdentifier: "fst.song-leaderboard.loading", initiallyLoading: false)
            if split {
                let root = UIViewController()
                let leading = UIViewController()
                let detail = AppRoute.songDetail(song)
                let board = AppRoute.songLeaderboard(song, .lead, 1)
                leading.ukRoute = detail
                page.ukRoute = board
                let host = RailStackHost(layout: pose.layout)
                let stack = UKSectionStack(section: .songs, root: root, host: host)
                owner.addChild(stack)
                stack.view.frame = owner.view.bounds
                owner.view.addSubview(stack.view)
                stack.didMove(toParent: owner)
                stack.leading.setViewControllers([root, leading, page], animated: false)
                stack.view.layoutIfNeeded()
                stack.layoutDidChange()
                stack.reshape(path: [detail, board], animated: false)
                owner.view.layoutIfNeeded()
                #expect(stack.trailing?.topViewController === page)
                #expect(page.ukSplitPane == .trailing)
            } else {
                owner.addChild(page)
                owner.view.addSubview(page.view)
                page.view.translatesAutoresizingMaskIntoConstraints = true
                page.view.autoresizingMask = []
                let width = pose == .outerLandscape ? pose.size.width - 84 : owner.view.bounds.width
                page.view.frame = CGRect(origin: .zero, size: CGSize(width: width, height: pose.size.height))
                page.didMove(toParent: owner)
            }
            let row = UIView()
            row.heightAnchor.constraint(equalToConstant: 48).isActive = true
            let footer = UKPinnedFooterView()
            footer.setButton(row: row, containerIdentifier: "fst.song-leaderboard.spotlight-footer",
                             buttonIdentifier: "fst.song-leaderboard.spotlight-jump", label: "Jump to your position")
            page.applyChrome(footer: footer, pinned: true, pagerState: RankingsPagerState(page: 2, totalPages: 3)) { _ in }
            owner.view.layoutIfNeeded()
            page.view.layoutIfNeeded()
            let pager = try #require(descendants(in: page.boardView.chrome).compactMap { $0 as? UKRankingsPagerView }.first)
            let footerFrame = page.view.convert(footer.bounds, from: footer)
            let pagerFrame = page.view.convert(pager.bounds, from: pager)
            #expect(pagerFrame.minY >= footerFrame.maxY)
            #expect(pagerFrame.minY - footerFrame.maxY <= 24, "\(pose), split \(split)")
            #expect(footerFrame.height >= 44 && pagerFrame.height >= 44)
            #expect(pagerFrame.maxY <= page.view.bounds.maxY)
            #expect(page.boardView.chrome.accessibilityElements?.count == 2)
            if pose == .outerLandscape {
                #expect(shell.layout?.sectionChrome == .verticalBar(.trailing))
                #expect(page.view.bounds.width == 594 && pagerFrame.maxX <= 594)
                #expect(pagerFrame.minY > page.view.bounds.height * 0.6)
            }
        }
    }

    @Test("T1176/T1180: mounted native Songs tools and a lone Quick Links expose names, values and hints")
    func nativeToolNamesValuesAndLoneQuickLinksHint() throws {
        for width: CGFloat in [320, 402] {
            for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
                let owner = UIViewController()
                let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 874))
                window.rootViewController = owner
                window.makeKeyAndVisible()
                defer { window.isHidden = true }
                let row = UKFloatingPageToolsView()
                row.frame = CGRect(x: 0, y: 100, width: width, height: 60)
                row.traitOverrides.preferredContentSizeCategory = category
                row.updateTraitsIfNeeded()
                let songs = UKSongsViewController(context: UKContext(session: FestivalSession(
                    factory: { throw FestivalAPIError.invalidResource }
                )))
                songs.settings = SongsSettings()
                songs.settings.sortMode = .title
                songs.settings.sortAscending = true
                let root = UKRootViewController()
                root.layoutOverride = .standardPhone
                root.view = UIView(frame: owner.view.bounds)
                owner.addChild(root)
                owner.view.addSubview(root.view)
                root.didMove(toParent: owner)
                root.addChild(songs)
                songs.view.frame = root.view.bounds
                root.view.addSubview(songs.view)
                songs.didMove(toParent: root)
                root.view.addSubview(row)
                songs.installFilterPlacement()
                songs.updateTools(pipeline: songs.makePipeline())
                let sort = try #require(songs.tools.first { $0.item.accessibilityIdentifier == "fst.songs.sort" })
                let filter = try #require(songs.tools.first { $0.item.accessibilityIdentifier == "fst.songs.filter" })
                let controller = QuickLinksController()
                let links = UKQuickLinks(controller: controller, title: "Sections", sections: [
                    QuickLinkSection(id: "first", title: "First"),
                    QuickLinkSection(id: "second", title: "Second"),
                ])
                links.attach(to: UIScrollView(), rect: { _ in .zero })
                controller.reportViewport(height: 400, frames: [
                    "first": QuickLinkFrame(minY: 0, maxY: 100),
                    "second": QuickLinkFrame(minY: 100, maxY: 200),
                ])
                let quick = try #require(links.tool)
                row.update(tools: [sort, filter, quick], scope: nil, covered: false)
                row.layoutIfNeeded()
                let buttons = descendants(in: row).compactMap { $0 as? UIButton }.filter { $0.accessibilityIdentifier != nil }
                #expect(buttons.map(\.accessibilityIdentifier) == ["fst.songs.sort", "fst.songs.filter", "fst.quick-links.open"])
                #expect(buttons.map(\.accessibilityLabel) == ["Sort", "Filter Songs", "Quick Links"])
                #expect(buttons.map(\.accessibilityValue) == ["Title, ascending", "No filters", "First"])
                #expect(buttons.allSatisfy { $0.accessibilityTraits.contains(.button) && $0.bounds.width >= 44 && $0.bounds.height >= 44 })
                #expect(buttons[2].accessibilityHint == "Jumps to a section of this page")
                #expect(buttons[0].frame.maxX <= buttons[1].frame.minX && buttons[1].frame.maxX <= buttons[2].frame.minX)
                row.update(tools: [quick], scope: nil, covered: false)
                row.layoutIfNeeded()
                let lone = try #require(descendants(in: row).compactMap { $0 as? UIButton }.first { $0.accessibilityIdentifier == "fst.quick-links.open" })
                #expect(lone.accessibilityHint == "Jumps to a section of this page")
                #expect(lone.accessibilityLabel == "Quick Links")
                #expect(abs(lone.bounds.width - 44) <= 0.5 && abs(lone.bounds.height - 44) <= 0.5)
            }
        }
    }

    @Test("T1179: Search covering and uncovering preserves native tool identity and accessibility")
    func searchCoverRestoresSameMountedTool() throws {
        let owner = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.rootViewController = owner
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let row = UKFloatingPageToolsView()
        row.frame = CGRect(x: 0, y: 100, width: 402, height: 60)
        owner.view.addSubview(row)
        let filter = tool("fst.songs.filter", "Filter Songs", "No filters")
        row.update(tools: [filter], scope: owner, covered: false)
        row.layoutIfNeeded()
        let original = try #require(descendants(in: row).compactMap { $0 as? UIButton }.first { $0.accessibilityIdentifier == "fst.songs.filter" })
        for covered in [true, false, true, false] {
            row.update(tools: [filter], scope: owner, covered: covered)
            row.layoutIfNeeded()
            let current = try #require(descendants(in: row).compactMap { $0 as? UIButton }.first { $0.accessibilityIdentifier == "fst.songs.filter" })
            #expect(current === original)
            #expect(row.accessibilityElementsHidden == covered)
            #expect(row.isUserInteractionEnabled == !covered)
            #expect(current.accessibilityIdentifier == "fst.songs.filter")
            #expect(current.accessibilityLabel == "Filter Songs")
        }
    }

    @Test("T1182: native drawer and anonymous/selected Profile hints and decorative monograms")
    func nativeHeaderHintsAndDecorativeMonograms() throws {
        for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
            for selected in [false, true] {
                let actions = RailActions(selected: selected)
                let page = UIViewController()
                let navigation = UINavigationController(rootViewController: page)
                let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
                window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
                window.rootViewController = navigation
                window.makeKeyAndVisible()
                defer { window.isHidden = true }
                page.view.traitOverrides.preferredContentSizeCategory = category
                navigation.navigationBar.traitOverrides.preferredContentSizeCategory = category
                UKRootChrome.install(on: page, actions: actions, drawer: true, showsNotifications: false)
                navigation.view.layoutIfNeeded()
                let drawer = try #require(page.navigationItem.leftBarButtonItem)
                try expectInstalledAction(drawer, in: navigation.navigationBar)
                #expect(drawer.accessibilityIdentifier == "fst.shell.drawer.open")
                #expect(drawer.accessibilityLabel == "Open Navigation")
                drawer.primaryAction?.performWithSender(drawer, target: nil)
                #expect(actions.drawerPresses == 1)
                let profile = try #require(page.navigationItem.rightBarButtonItems?.first {
                    $0.accessibilityIdentifier == "fst.shell.profile"
                })
                try expectInstalledAction(profile, in: navigation.navigationBar)
                #expect(profile.accessibilityIdentifier == "fst.shell.profile")
                #expect(profile.accessibilityLabel == (selected ? "Profile: Fixture Player" : "Choose Profile"))
                #expect(profile.accessibilityHint == (selected ? "Opens your statistics" : "Opens profile selection"))
                #expect(profile.customView == nil)
                if selected {
                    let monogram = try #require(profile.image)
                    #expect(monogram.size.width > 0 && monogram.size.height > 0)
                    #expect(monogram.renderingMode == .alwaysOriginal)
                    #expect(!descendants(in: navigation.navigationBar).contains {
                        ($0 as? UIImageView)?.image === monogram && $0.isAccessibilityElement
                    })
                } else {
                    #expect(profile.image?.isEqual(UIImage(systemName: "person.crop.circle")) == true)
                }
                profile.primaryAction?.performWithSender(profile, target: nil)
                #expect(actions.profilePresses == 1)
            }
        }
    }

    @Test("T1183: inner-portrait Songs owns conditional Quick Links in the top row, ordered and separate")
    func portraitSongsTopRowOwnsThreeNativeActions() throws {
        let owner = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 669, height: 951))
        window.rootViewController = owner
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let actions = UKSongsFilterActions()
        let songs = UKSongsViewController(context: UKContext(session: FestivalSession(factory: { throw FestivalAPIError.invalidResource })))
        songs.loadViewIfNeeded()
        let row = UKSongsTopFilterRow(searchBar: songs.topSearchBar, actions: actions)
        owner.view.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: owner.view.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: owner.view.trailingAnchor),
            row.topAnchor.constraint(equalTo: owner.view.safeAreaLayoutGuide.topAnchor),
        ])
        actions.update(showLabels: false, canFilter: true, sortValue: "Title, ascending", filterValue: "No filters",
                       sortActive: false, filterActive: false, hasQuickLinks: true, quickLinksValue: "First")
        for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
            row.traitOverrides.preferredContentSizeCategory = category
            row.updateTraitsIfNeeded()
            owner.view.layoutIfNeeded()
            let controls = actions.orderedAccessibilityElements
            #expect(controls.map(\.accessibilityIdentifier) == ["fst.songs.sort", "fst.songs.filter", "fst.quick-links.open"])
            #expect(controls.map(\.accessibilityLabel) == ["Sort", "Filter Songs", "Quick Links"])
            #expect(controls.map(\.accessibilityValue) == ["Title, ascending", "No filters", "First"])
            #expect(controls.allSatisfy { $0.bounds.width >= 44 && $0.bounds.height >= 44 })
            #expect(zip(controls, controls.dropFirst()).allSatisfy { $0.frame.maxX <= $1.frame.minX })
            let field = try #require(descendants(in: row).compactMap { $0 as? UISearchTextField }.first)
            let stops = ukMountedAccessibilityStops(from: row)
            let editor = try #require(stops.firstIndex { $0 === field })
            #expect(field.accessibilityLabel == "Filter Songs" && field.accessibilityIdentifier == "fst.songs.filter-field")
            let indices = try controls.map { control in try #require(stops.firstIndex { $0 === control }) }
            #expect(indices == indices.sorted() && indices.allSatisfy { $0 > editor })
            let fieldFrame = row.convert(field.bounds, from: field)
            let actionFrame = row.convert(actions.bounds, from: actions)
            #expect(fieldFrame.maxX <= actionFrame.minX && actionFrame.minX - fieldFrame.maxX >= 0)
            #expect(controls.last?.accessibilityHint == "Jumps to a section of this page")
        }
        actions.update(showLabels: false, canFilter: true, sortValue: "Title, ascending", filterValue: "No filters",
                       sortActive: false, filterActive: false)
        #expect(actions.orderedAccessibilityElements.map(\.accessibilityIdentifier) == ["fst.songs.sort", "fst.songs.filter"])
    }

    @Test("T1459: Select and Switch are native high-priority rail items ahead of ordinary actions")
    func identityRailPriorityIsNativeForSelectAndSwitch() throws {
        let chrome = DeviceLayout.SectionChrome.verticalBar(.trailing)
        let ordinary = UIBarButtonItem(title: "Ordinary")
        UKRootChrome.applyRailPriority(.pageAction, to: ordinary, chrome: chrome)
        for action in [ProfileIdentityAction.select, .switchTo] {
            var performed = 0
            let item = ProfileIdentityItemFactory.make(action: action, enabled: true, chrome: chrome) { performed += 1 }
            #expect(item.accessibilityIdentifier == "fst.player.select.rail")
            #expect(item.accessibilityLabel == action.title)
            #expect(item.image?.isEqual(UIImage(systemName: action.systemImage)) == true)
            #expect(item.accessibilityTraits.contains(.button))
            if #available(iOS 27.0, *) {
                #expect(item.visibilityPriority == .high)
                #expect(ordinary.visibilityPriority == .standard)
            }
            if #available(iOS 27.1, *) { #expect(item.axisBehavior == .verticalPreferred) }
            item.primaryAction?.performWithSender(item, target: nil)
            #expect(performed == 1)
        }
    }

    @Test("T1810/T1819: unfolded landscape and book keep visible Songs rows before the native bottom field")
    func unfoldedSongsRowsReadBeforeBottomFilter() async throws {
        for (pose, category) in [(Pose.flatLandscape, UIContentSizeCategory.large),
                                 (.flatLandscape, .accessibilityExtraExtraExtraLarge),
                                 (.book, .large), (.book, .accessibilityExtraExtraExtraLarge)] {
            let shell = UKRootViewController()
            shell.layout = pose.layout
            shell.layoutOverride = pose.layout
            shell.shellState.layout = pose.layout
            var context = UKContext(session: FestivalSession(factory: { throw FestivalAPIError.invalidResource }))
            context.shell = shell.shellState
            let songs = UKSongsViewController(context: context)
            songs.settings = SongsSettings()
            let owner = UIViewController()
            let window = UIWindow(frame: CGRect(origin: .zero, size: pose.size))
            window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            window.rootViewController = owner
            window.makeKeyAndVisible()
            defer { window.isHidden = true }
            owner.view.traitOverrides.preferredContentSizeCategory = category
            shell.view = UIView(frame: CGRect(origin: .zero, size: pose.size))
            owner.addChild(shell)
            owner.view.addSubview(shell.view)
            shell.didMove(toParent: owner)
            shell.addChild(songs)
            songs.view.frame = shell.view.bounds
            shell.view.addSubview(songs.view)
            songs.didMove(toParent: shell)
            songs.view.traitOverrides.preferredContentSizeCategory = category
            songs.collectionView.traitOverrides.preferredContentSizeCategory = category
            songs.isVisible = true
            songs.installFilterPlacement()
            let payload = try catalogue()
            songs.state = .loaded(payload)
            songs.recompute()
            try #require(await FrameTicker.wait(timeout: 3) {
                songs.view.setNeedsLayout()
                songs.view.layoutIfNeeded()
                songs.collectionView.setNeedsLayout()
                songs.collectionView.layoutIfNeeded()
                return songs.gate.showsContent && songs.dataSource.snapshot().itemIdentifiers.contains {
                    if case .song = $0 { return true }
                    return false
                }
            } != nil)
            songs.chromeGate.revealIfReady(true, animated: false)
            songs.view.setNeedsLayout()
            songs.view.layoutIfNeeded()
            let firstSong = try #require(songs.visibleSongs.first)
            let firstRow = try #require(songs.dataSource.indexPath(for: .song(firstSong.songId)))
            songs.collectionView.scrollToItem(at: firstRow, at: .top, animated: false)
            let field = try #require(songs.bottomField)
            #expect(!field.isHidden)
            #expect(songs.ukWindowLayout == pose.layout, "\(pose), \(category)")
            #expect(songs.visibleSongs.count == payload.catalog.songs.count)
            let rowsAboveField = { () -> [UKSongRowCell] in
                let fieldFrame = songs.view.convert(field.bounds, from: field)
                return songs.collectionView.visibleCells.compactMap { $0 as? UKSongRowCell }.filter {
                    let frame = songs.view.convert($0.bounds, from: $0)
                    return frame.minY >= 0 && frame.maxY <= fieldFrame.minY
                }
            }
            let mountedRows = await FrameTicker.wait(timeout: 3) {
                songs.view.setNeedsLayout()
                songs.view.layoutIfNeeded()
                songs.collectionView.setNeedsLayout()
                songs.collectionView.layoutIfNeeded()
                return field.window != nil && field.bounds.width > 0 && rowsAboveField().count >= 2
                    && !songs.collectionView.indexPathsForVisibleSupplementaryElements(ofKind: UKSongsSectionHeaderView.kind).isEmpty
            }
            #expect(mountedRows != nil, "\(pose), \(category)")
            let rows = songs.collectionView.visibleCells.compactMap { $0 as? UKSongRowCell }
            #expect(rows.count >= 2)
            #expect(field.field.accessibilityIdentifier == "fst.songs.filter-field")
            #expect(field.field.accessibilityLabel == "Filter Songs")
            #expect(field.field.accessibilityTraits.contains(.searchField))
            #expect(field.field.text?.isEmpty != false)
            #expect(songs.collectionView.accessibilityElementsHidden == false)
            #expect(songs.collectionView.traitCollection.preferredContentSizeCategory == category)
            let fieldFrame = songs.view.convert(field.bounds, from: field)
            if pose == .book {
                let fold = try #require(pose.layout.splitHinge)
                let actions = try #require(songs.bottomFilterActions)
                let actionFrame = actions.convert(actions.bounds, to: window)
                let editorFrame = field.convert(field.bounds, to: window)
                #expect(field.bookActionWidth != nil)
                #expect(editorFrame.maxX <= fold.minX - 15.5 && actionFrame.minX >= fold.maxX + 15.5,
                        "\(category) field \(editorFrame), fold \(fold), actions \(actionFrame)")
            }
            let fullyAbove = rowsAboveField()
            #expect(fullyAbove.count >= 2, "\(pose), \(category): rows \(rows.map { songs.view.convert($0.bounds, from: $0) }), field \(fieldFrame)")
            let collectionStops = ukMountedAccessibilityStops(from: songs.collectionView)
            let traversal = ukMountedAccessibilityStops(from: songs.view)
            let fieldIndex = try #require(traversal.firstIndex { $0 === field.field },
                "\(pose): stops \(traversal.map { $0.accessibilityIdentifier ?? String(describing: type(of: $0)) }), field \(field.field.isAccessibilityElement), hidden \(field.accessibilityElementsHidden), alpha \(field.alpha)")
            #expect(traversal.filter { $0 === field.field }.count == 1)
            #expect(!traversal.contains { $0.accessibilityIdentifier == "fst.songs.filter-clear" })
            for row in rows {
                let proxy = try #require(descendants(in: row).first { $0.accessibilityIdentifier?.hasPrefix("fst.songs.row.") == true })
                #expect(proxy.isAccessibilityElement && proxy.accessibilityTraits.contains(.button))
                #expect(proxy.accessibilityLabel?.isEmpty == false)
                if fullyAbove.contains(where: { $0 === row }) {
                    #expect(collectionStops.contains { $0 === proxy }, "\(pose), \(category): \(proxy.accessibilityIdentifier ?? "")")
                    let rowIndex = try #require(traversal.firstIndex { $0 === proxy })
                    #expect(rowIndex < fieldIndex, "\(pose), \(category): \(proxy.accessibilityIdentifier ?? "") at \(rowIndex), field at \(fieldIndex)")
                }
            }
            let clear = try #require(descendants(in: field).compactMap { $0 as? UIButton }.first {
                $0.accessibilityIdentifier == "fst.songs.filter-clear"
            })
            #expect(clear.isHidden)
            field.text = "Pulse"
            #expect(!clear.isHidden)
            field.setNeedsLayout()
            field.layoutIfNeeded()
            #expect(clear.accessibilityLabel == "Clear Search")
            #expect(clear.bounds.width >= 44 && clear.bounds.height >= 44)
            let clearCenter = CGPoint(x: clear.bounds.midX, y: clear.bounds.midY)
            let clearTarget = try #require(clear.hitTest(clearCenter, with: nil))
            #expect(clearTarget === clear || clearTarget.isDescendant(of: clear))
            let order = ukMountedAccessibilityStops(from: songs.view)
            let typedIndex = try #require(order.firstIndex { $0 === field.field })
            let clearIndex = try #require(order.firstIndex { $0 === clear })
            #expect(clearIndex == typedIndex + 1)
            #expect(order.filter { $0 === clear }.count == 1)
            #expect(field.field.text == "Pulse")
        }
    }

    @Test("T1943/T1944/T1945/T1947: native rail edge stays decorative and controls remain outside it")
    func railUsesNativeEdgeInsteadOfPageScrim() throws {
        for (edge, less, contrast) in [(FestivalHorizontalEdge.leading, false, false), (.trailing, true, false),
                                       (.leading, false, true), (.trailing, true, true)] {
            let owner = UIViewController()
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 951, height: 669))
            window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            let navigation = UINavigationController(rootViewController: owner)
            window.rootViewController = navigation
            window.makeKeyAndVisible()
            defer { window.isHidden = true }
            let scroll = UIScrollView(frame: owner.view.bounds)
            owner.view.addSubview(scroll)
            scroll.traitOverrides.accessibilityContrast = contrast ? .high : .normal
            let native = UKScrollEdge(scrollView: scroll)
            let railLayout = edge == .leading ? Pose.foldedLandscape.layout : Pose.flatLandscape.layout
            let actions = RailActions(selected: false, layout: railLayout)
            UKRootChrome.install(on: owner, actions: actions, drawer: true, showsNotifications: false)
            navigation.view.layoutIfNeeded()
            let drawer = try #require(owner.navigationItem.leftBarButtonItem)
            #expect(drawer.accessibilityIdentifier == "fst.shell.drawer.open")
            #expect(drawer.accessibilityLabel == "Open Navigation")
            try expectInstalledAction(drawer, in: navigation.navigationBar)
            drawer.primaryAction?.performWithSender(drawer, target: nil)
            #expect(actions.drawerPresses == 1)
            let profile = try #require(owner.navigationItem.trailingItemGroups.flatMap(\.barButtonItems).first {
                $0.accessibilityIdentifier == "fst.shell.profile"
            })
            try expectInstalledAction(profile, in: navigation.navigationBar)
            #expect(profile.accessibilityLabel == "Choose Profile")
            profile.primaryAction?.performWithSender(profile, target: nil)
            #expect(actions.profilePresses == 1)
            if less {
                #expect(ScrollEdgeHardEdge.resolve(reduceTransparency: true, increaseContrast: contrast))
            }
            #expect(scroll.layer.mask == nil)
            #expect(!scroll.isAccessibilityElement)
            #expect(!scroll.subviews.contains { $0.accessibilityLabel == nil && $0.isAccessibilityElement })
            if #available(iOS 26.0, *) {
                let native = try #require(native)
                #expect(scroll.topEdgeEffect.style == (contrast || UKAccessibility.systemReduceTransparency ? .hard : .soft))
                #expect(!scroll.topEdgeEffect.isHidden)
                native.setHidden(true)
                #expect(scroll.topEdgeEffect.isHidden)
                native.setHidden(false)
                #expect(!scroll.topEdgeEffect.isHidden)
            } else {
                #expect(native == nil)
            }
        }
    }

    // MARK: - Fixtures

    @MainActor
    private final class RailActions: UKChromeActions {
        let chromeSession: FestivalSession
        let chromeLayout: DeviceLayout
        let chromeFloatsPageTools = true
        var drawerPresses = 0
        var profilePresses = 0
        init(selected: Bool, layout: DeviceLayout = .standardPhone) {
            chromeLayout = layout
            let storage = UserDefaults(suiteName: "fst.tests.uk-rail.\(UUID().uuidString)")!
            if selected {
                storage.set(Data("""
                {"accountId":"fixture-player","displayName":"Fixture Player"}
                """.utf8), forKey: SelectedPlayerIdentity.storageKey)
            }
            chromeSession = FestivalSession(factory: { throw FestivalAPIError.invalidResource }, selectionStorage: storage)
        }
        func chromeOpenDrawer() { drawerPresses += 1 }
        func chromeOpenNotifications() {}
        func chromePressProfile() { profilePresses += 1 }
    }

    @MainActor
    private final class RailStackHost: UKSectionStackHost {
        var stackLayout: DeviceLayout
        init(layout: DeviceLayout) { stackLayout = layout }
        func stackMakeScreen(_ route: AppRoute, section: FestivalSection) -> UIViewController {
            let page = UIViewController()
            page.ukRoute = route
            return page
        }
        func stackWillShow(_ controller: UIViewController, in stack: UKSectionStack, navigation: UINavigationController) {}
        func refreshChrome(for stack: UKSectionStack) {}
        func stackDidChangePath(_ stack: UKSectionStack) {}
        func stackReturn(_ stack: UKSectionStack, to origin: FestivalSection) {}
    }

    private func tool(_ id: String, _ label: String, _ value: String) -> UKPageTool {
        let item = UIBarButtonItem(title: label, image: UIImage(systemName: "line.3.horizontal.decrease"))
        item.accessibilityIdentifier = id
        item.accessibilityLabel = label
        item.accessibilityValue = value
        return UKPageTool(order: id == "fst.songs.sort" ? PageToolOrder.primary : PageToolOrder.secondary, item: item)
    }

    private func descendants(in root: UIView) -> [UIView] {
        [root] + root.subviews.flatMap { descendants(in: $0) }
    }

    /// UIKit owns the AX proxy and hit region. Inspect the installed public item here;
    /// platform button roles and hit testing belong to the shell XCUITest journeys.
    private func expectInstalledAction(_ item: UIBarButtonItem, in bar: UINavigationBar) throws {
        let top = try #require(bar.topItem)
        let trailing = top.trailingItemGroups.isEmpty ? (top.rightBarButtonItems ?? []) : top.trailingItemGroups.flatMap(\.barButtonItems)
        let items = (top.leftBarButtonItems ?? []) + trailing
        #expect(bar.window != nil && !bar.isHidden)
        #expect(items.filter { $0.accessibilityIdentifier == item.accessibilityIdentifier } == [item])
        #expect(item.isEnabled && item.primaryAction != nil)
        #expect(item.accessibilityLabel?.isEmpty == false)
        #expect(item.customView == nil)
    }

    private func catalogue() throws -> CatalogPayload {
        let songs = (0..<12).map { i in
            """
            {"songId":"fixture-\(i)","title":"\(i < 6 ? "Song" : "Tune") \(i)","artist":"Artist","year":2024,"difficulty":{"guitar":2}}
            """
        }.joined(separator: ",")
        let response = try JSONDecoder().decode(SongsResponse.self, from: Data(
            "{\"count\":12,\"currentSeason\":9,\"songs\":[\(songs)]}".utf8
        ))
        try response.validate()
        return CatalogPayload(catalog: response, publicationId: 7, observedPublicationId: 7, isStale: false)
    }

    private func image(of view: UIView, backdrop: UIColor) throws -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let rendered = UIGraphicsImageRenderer(size: view.bounds.size, format: format).image { context in
            backdrop.setFill()
            context.fill(CGRect(origin: .zero, size: view.bounds.size))
            view.layer.render(in: context.cgContext)
        }
        let width = Int(view.bounds.width)
        let height = Int(view.bounds.height)
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(try #require(rendered.cgImage), in: CGRect(x: 0, y: 0, width: width, height: height))
        return UIImage(cgImage: try #require(context.makeImage()))
    }

    private func brightPixels(_ image: UIImage, in rect: CGRect) -> Int {
        var result = 0
        for y in max(0, Int(rect.minY))..<min(Int(image.size.height), Int(rect.maxY)) {
            for x in max(0, Int(rect.minX))..<min(Int(image.size.width), Int(rect.maxX)) {
                if let sample = pixel(image, x: x, y: y), sample.prefix(3).allSatisfy({ $0 > 180 }) {
                    result += 1
                }
            }
        }
        return result
    }

    private func distance(_ sample: [UInt8], to color: UIColor) -> CGFloat {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: nil)
        let channels = [red, green, blue]
        return zip(sample, channels).map { abs(CGFloat($0) - $1 * 255) }.max() ?? 255
    }

    private func pixel(_ image: UIImage, x: Int, y: Int) -> [UInt8]? {
        guard let cg = image.cgImage, let data = cg.dataProvider?.data, let bytes = CFDataGetBytePtr(data),
              x >= 0, y >= 0, x < cg.width, y < cg.height else { return nil }
        let index = y * cg.bytesPerRow + x * (cg.bitsPerPixel / 8)
        guard index + 3 < CFDataGetLength(data) else { return nil }
        return [bytes[index], bytes[index + 1], bytes[index + 2], bytes[index + 3]]
    }
}
#endif
