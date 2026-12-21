import FestivalCore
import CoreGraphics
import Foundation
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// MARK: - Instrument icon

/// Bundled instrument artwork matching the web app's `/instruments/*.png` assets.
public enum InstrumentIcon {

    /// Resolve the bundled resource name for an instrument.
    ///
    /// - Parameters:
    ///   - instrument: Chart whose icon to resolve.
    ///   - keyboard: Whether to prefer the keys variant for Lead/Pro Lead.
    /// - Returns: Resource name inside `Resources/Instruments`.
    static func assetName(for instrument: Instrument, keyboard: Bool) -> String {
        let file: String = switch instrument {
        case .lead: keyboard ? "keys" : "guitar"
        case .bass: "bass"
        case .drums: "drums"
        case .vocals: "vocals"
        case .proLead: keyboard ? "pro_keys" : "pro_guitar"
        case .proBass: "pro_bass"
        case .karaoke: "peripheral_vocals"
        case .proCymbals: "peripheral_cymbals"
        case .proDrums: "peripheral_drums"
        }
        return "instrument_\(file)"
    }

    // MARK: - Menu image

    /// Side of an instrument icon inside a native menu or pop-up button, in points.
    static let menuIconSide: CGFloat = 24

    /// A menu icon side snapped to whole points (at least 1), so a Dynamic Type–scaled
    /// side keeps the redrawn-image cache to one entry per text size.
    ///
    /// - Parameter side: Requested side in points.
    /// - Returns: The side the image is drawn at.
    static func menuSide(_ side: CGFloat) -> CGFloat {
        max(1, side.rounded())
    }

    #if canImport(UIKit)
    /// The bundled artwork redrawn at `side` points in original colours.
    ///
    /// - Parameters:
    ///   - instrument: Chart whose icon to draw.
    ///   - keyboard: Use the keys variant for Lead/Pro Lead.
    ///   - side: Point width and height, snapped by ``menuSide(_:)``; defaults to ``menuIconSide``.
    /// - Returns: The resized image, or nil if the asset is missing.
    static func menuPlatformImage(for instrument: Instrument, keyboard: Bool, side: CGFloat = menuIconSide) -> UIImage? {
        guard let source = UIImage(
            named: assetName(for: instrument, keyboard: keyboard), in: .module, compatibleWith: nil
        ) else { return nil }
        let side = menuSide(side)
        let size = CGSize(width: side, height: side)
        return UIGraphicsImageRenderer(size: size).image { _ in
            source.draw(in: CGRect(origin: .zero, size: size))
        }
        .withRenderingMode(.alwaysOriginal)
    }
    #elseif canImport(AppKit)
    /// The bundled artwork sized to `side` points (a copy; the asset is shared).
    ///
    /// - Parameters:
    ///   - instrument: Chart whose icon to draw.
    ///   - keyboard: Use the keys variant for Lead/Pro Lead.
    ///   - side: Point width and height, snapped by ``menuSide(_:)``; defaults to ``menuIconSide``.
    /// - Returns: The resized image, or nil if the asset is missing.
    static func menuPlatformImage(for instrument: Instrument, keyboard: Bool, side: CGFloat = menuIconSide) -> NSImage? {
        guard let source = Bundle.module.image(
            forResource: assetName(for: instrument, keyboard: keyboard)
        )?.copy() as? NSImage else { return nil }
        let side = menuSide(side)
        source.size = NSSize(width: side, height: side)
        return source
    }
    #endif
}
