import CoreGraphics
import SwiftUI
import Testing
@testable import FestivalUI

/// What's New opens as a centered sheet on every iPhone Duo pose (owner, 2026-12-26,
/// matching Privacy Policy on the same window) and as the full-screen cover elsewhere.
struct WhatsNewPresentationStyleTests {
    @Test func duoInnerDisplayUsesASheet() {
        let portrait = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 669, height: 951), widthClass: .regular, hinge: .fullyOpen
        ))
        let landscape = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 951, height: 669), widthClass: .regular,
            safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 20, trailing: 84),
            verticalBarEdge: .trailing, hinge: .fullyOpen
        ))
        #expect(portrait.pose == .unfolded)
        #expect(landscape.pose == .unfolded)
        #expect(WhatsNewPresentationStyle.usesSheet(portrait))
        #expect(WhatsNewPresentationStyle.usesSheet(landscape))
    }

    @Test func duoFoldedAndBookPosesUseASheet() {
        // The folded outer display is compact width; the policy no longer gates on it.
        let folded = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 466, height: 678), widthClass: .compact,
            safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84),
            verticalBarEdge: .trailing, hinge: .closed
        ))
        // Book/tent pose: an active division across the inner display.
        let book = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 669, height: 951), widthClass: .regular,
            safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 20, trailing: 0),
            hinge: .partiallyOpen,
            divisions: [CGRect(x: 0, y: 463, width: 669, height: 24)]
        ))
        #expect(folded.pose == .folded)
        #expect(book.pose == .partiallyFolded)
        #expect(WhatsNewPresentationStyle.usesSheet(folded))
        #expect(WhatsNewPresentationStyle.usesSheet(book))
    }

    @Test func iPhoneAndIPadKeepTheCover() {
        let phone = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 402, height: 874), widthClass: .compact
        ))
        let iPad = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 1210, height: 834), widthClass: .regular
        ))
        #expect(phone.pose == .standard)
        #expect(iPad.pose == .standard)
        #expect(!WhatsNewPresentationStyle.usesSheet(phone))
        #expect(!WhatsNewPresentationStyle.usesSheet(iPad))
    }
}
