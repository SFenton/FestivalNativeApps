import CoreGraphics
import SwiftUI
import Testing
@testable import FestivalUI

struct ContentColumnInsetsTests {
    private let frame = CGRect(x: 0, y: 0, width: 382, height: 600)

    @Test func standardLeavesTheSafeFrameUnchanged() {
        #expect(ContentColumnInsets.standard.container(frame, layoutDirection: .leftToRight) == frame)
        #expect(ContentColumnInsets.standard.container(frame, layoutDirection: .rightToLeft) == frame)
    }

    @Test func trailingExcessTrimsTheReadingEdges() {
        let column = ContentColumnInsets(leading: 16, trailing: 30.7)

        let leftToRight = column.container(frame, layoutDirection: .leftToRight)
        #expect(leftToRight.minX == 0)
        #expect(abs(leftToRight.maxX - 367.3) < 0.001)

        let rightToLeft = column.container(frame, layoutDirection: .rightToLeft)
        #expect(abs(rightToLeft.minX - 14.7) < 0.001)
        #expect(rightToLeft.maxX == 382)
    }

    @Test func placementMarginsLandOnTheColumnEdges() {
        let column = ContentColumnInsets(leading: 20, trailing: 30.7)
        let container = column.container(frame, layoutDirection: .leftToRight)
        let padding = BottomSearchFieldPlacement.actionPadding(
            container: container,
            hinge: nil,
            actionWidth: 0,
            layoutDirection: .leftToRight
        )

        #expect(container.minX + padding.leading == column.leading)
        #expect(abs(frame.maxX - (container.maxX - padding.trailing) - column.trailing) < 0.001)
        let safePadding = column.safeAreaPadding(from: padding)
        #expect(frame.minX + safePadding.leading == column.leading)
        #expect(abs(frame.maxX - safePadding.trailing - (frame.maxX - column.trailing)) < 0.001)
    }

    @Test func narrowerInsetsNeverExpandTheFrame() {
        let column = ContentColumnInsets(leading: -10, trailing: 8)
        #expect(column.container(frame, layoutDirection: .leftToRight) == frame)
    }

    @Test func railGutterPlacesTheFieldAtTheSafeEdge() {
        // A sheet beside the folded Duo rail: the safe area already supplies the gutter.
        let column = ContentColumnInsets(leading: 16, trailing: 0)
        let padding = column.safeAreaPadding(from: BottomSearchFieldPlacement.horizontalPadding(
            container: column.container(frame, layoutDirection: .leftToRight), hinge: nil
        ))
        #expect(padding.leading == 16)
        #expect(padding.trailing == 0)
    }

    @Test func bookSplitConsumesTheColumnFrame() {
        let column = ContentColumnInsets(leading: 16, trailing: 30.7)
        let container = column.container(frame, layoutDirection: .leftToRight)
        let hinge = CGRect(x: 180, y: 0, width: 22, height: frame.height)
        let split = BottomSearchFieldPlacement.bookActionSplit(
            container: container,
            hinge: hinge,
            minimumActionWidth: 96,
            layoutDirection: .leftToRight
        )

        #expect(split == nil, "A narrow column cannot admit a 200-point field and 96-point actions")
    }
}
