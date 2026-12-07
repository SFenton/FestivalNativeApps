#if os(iOS)
import CoreGraphics
import FestivalDesign
import Testing
import UIKit
@testable import FestivalUI

/// Rendering coverage for the native UIKit Close variants.
@MainActor
@Suite("UKSystemClose rendering")
struct UKSystemCloseRenderTests {
    @Test("Flyout Close is achromatic while sheet Close stays prominent")
    func flyoutAndSheetHaveDistinctRenderedStyles() throws {
        let flyout = try render(.navigationFlyout)
        let sheet = try render(.sheet)

        #expect(flyout.button.bounds.width >= 44)
        #expect(flyout.button.bounds.height >= 44)
        #expect(sheet.button.bounds.width >= 44)
        #expect(sheet.button.bounds.height >= 44)
        #expect(flyout.achromaticForegroundPixels > 0)
        #expect(sheet.bluePixels > 0)
        if #available(iOS 26.0, *) {
            #expect(flyout.button.configuration?.baseForegroundColor == BrandUIColors.textPrimary)
        }
    }

    /// One rendered system button and its visible-color samples.
    struct Rendered {
        let button: UIButton
        let achromaticForegroundPixels: Int
        let bluePixels: Int
    }

    /// Renders one Close control over a dark host so its system glass and glyph are visible.
    ///
    /// - Parameter surface: The surface whose Close style is under test.
    /// - Returns: The button plus counts of achromatic-bright and blue-dominant pixels.
    private func render(_ surface: UKSystemClose.Surface) throws -> Rendered {
        let button = UKSystemClose.button(
            label: "Close", identifier: "fst.test.close", surface: surface
        ) {}
        let host = UIViewController()
        host.view.backgroundColor = .black
        button.translatesAutoresizingMaskIntoConstraints = false
        host.view.addSubview(button)
        NSLayoutConstraint.activate([
            button.centerXAnchor.constraint(equalTo: host.view.centerXAnchor),
            button.centerYAnchor.constraint(equalTo: host.view.centerYAnchor)
        ])
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 80, height: 80))
        window.tintColor = BrandUIColors.accentBlue
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        defer { window.isHidden = true }

        let image = UIGraphicsImageRenderer(bounds: button.bounds).image { _ in
            button.drawHierarchy(in: button.bounds, afterScreenUpdates: true)
        }
        let source = try #require(image.cgImage)
        let width = source.width
        let height = source.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try #require(CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))

        var achromatic = 0
        var blue = 0
        for offset in stride(from: 0, to: pixels.count, by: 4) {
            let red = Double(pixels[offset]) / 255
            let green = Double(pixels[offset + 1]) / 255
            let blueChannel = Double(pixels[offset + 2]) / 255
            let alpha = Double(pixels[offset + 3]) / 255
            guard alpha > 0.5 else { continue }
            let maximum = max(red, green, blueChannel)
            let minimum = min(red, green, blueChannel)
            if minimum > 0.7, maximum - minimum < 0.08 {
                achromatic += 1
            }
            if blueChannel > red + 0.15, blueChannel > green + 0.05 {
                blue += 1
            }
        }
        return Rendered(
            button: button,
            achromaticForegroundPixels: achromatic,
            bluePixels: blue
        )
    }
}
#endif
