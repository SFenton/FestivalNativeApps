#if os(iOS)
import FestivalCore
import Testing
import UIKit
@testable import FestivalAppSupport
@testable import FestivalUI

@MainActor
@Suite("UIKit scroll-indicator policy")
struct UKScrollSurfacesTests {
    @Test("License detail clears a sheet's rail without moving its vertical scroll edges")
    func licenseDetailUsesHorizontalSafeArea() throws {
        let entry = SoftwareLicense(
            id: "rail-test", name: "Rail Test", versionOrRole: "1",
            licenseType: "Test", licenseText: "License text", url: nil
        )
        let page = UKLicenseDetailViewController(entry: entry)
        page.additionalSafeAreaInsets.right = 84
        let sheet = UKSheetNavigationController(
            root: page, title: "License", closeIdentifier: "fst.test.close"
        )
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 466, height: 678))
        window.rootViewController = sheet
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        window.layoutIfNeeded()
        page.view.layoutIfNeeded()
        let text = try #require(page.ukModalScrollView)
        let frame = text.convert(text.bounds, to: page.view)
        let safe = page.view.safeAreaLayoutGuide.layoutFrame
        #expect(abs(frame.minX - safe.minX) <= 0.5)
        #expect(abs(frame.maxX - safe.maxX) <= 0.5)
        #expect(abs(frame.minY - page.view.bounds.minY) <= 0.5)
        #expect(abs(frame.maxY - page.view.bounds.maxY) <= 0.5)
    }

    @Test("Every app scroll base hides both indicators")
    func basesApplyPolicy() {
        let surfaces: [UIScrollView] = [
            UKScrollView(),
            UKScrollView(frame: CGRect(x: 0, y: 0, width: 320, height: 480)),
            UKCollectionView(
                frame: .zero, collectionViewLayout: UICollectionViewFlowLayout()
            ),
            UKTextView(),
        ]

        for surface in surfaces {
            assertPolicy(on: surface)
        }
    }

    @Test("Existing scroll subclasses inherit the policy")
    func appSubclassesInheritPolicy() {
        let surfaces: [UIScrollView] = [
            UKControlScrollView(),
            UKCentredFillView(padding: 24),
            UKScrollReflowCollectionView(
                frame: .zero, collectionViewLayout: UICollectionViewFlowLayout()
            ),
            UKPinnedFadeCollectionView(
                frame: .zero, collectionViewLayout: UICollectionViewFlowLayout()
            ),
        ]

        for surface in surfaces {
            assertPolicy(on: surface)
        }
    }

    @Test("Page owners contain only policy-bearing scroll surfaces")
    func pageOwnersUsePolicy() {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let context = UKContext(session: session)
        let entry = SoftwareLicense(
            id: "policy-test", name: "Policy Test", versionOrRole: "1",
            licenseType: "Test", licenseText: "License text", url: nil
        )
        let owners: [(String, UIViewController)] = [
            ("Settings", UKSettingsViewController(context: context)),
            ("Compete", UKCompeteViewController(context: context)),
            ("Profile", UKProfileScrollViewController(context: context)),
            ("Leaderboards", UKLeaderboardsViewController(context: context)),
            ("License detail", UKLicenseDetailViewController(entry: entry)),
        ]

        for (name, owner) in owners {
            owner.loadViewIfNeeded()
            let surfaces = descendants(of: UIScrollView.self, in: owner.view)
            #expect(!surfaces.isEmpty, "\(name) exposed no scroll surface")
            for surface in surfaces {
                assertPolicy(on: surface, owner: name)
            }
        }
    }

    private func assertPolicy(on surface: UIScrollView, owner: String = "base") {
        #expect(!surface.showsVerticalScrollIndicator, "\(owner) shows its vertical indicator")
        #expect(!surface.showsHorizontalScrollIndicator, "\(owner) shows its horizontal indicator")
    }

    private func descendants<T: UIView>(of type: T.Type, in root: UIView) -> [T] {
        var found = (root as? T).map { [$0] } ?? []
        for child in root.subviews {
            found.append(contentsOf: descendants(of: type, in: child))
        }
        return found
    }
}
#endif
