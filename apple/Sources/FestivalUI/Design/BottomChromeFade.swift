import FestivalCore
import Foundation

// MARK: - Bottom chrome fade

/// The shared bottom-chrome fade policy.
enum BottomChromeFade {
    /// The fade height to draw for the system and in-app accessibility settings
    /// (scroll-edge R7): 0, a hard cut at the chrome's top edge, when any is on. The
    /// same resolution as ``ScrollEdgeHardEdge`` with ``ScrollEdgeFade/ramp(_:hardEdge:)``,
    /// spelled out per setting for tests.
    ///
    /// - Parameters:
    ///   - distance: The scroll-driven fade height.
    ///   - systemReduceTransparency: System Reduce Transparency.
    ///   - lessTransparency: The app's Less Transparency.
    ///   - systemContrast: Whether system Increase Contrast is on.
    ///   - moreContrast: The app's Increase Contrast.
    /// - Returns: The fade height, in points.
    static func fadeDistance(
        _ distance: Double, systemReduceTransparency: Bool, lessTransparency: Bool,
        systemContrast: Bool, moreContrast: Bool
    ) -> Double {
        ScrollEdgeFade.ramp(distance, hardEdge: ScrollEdgeHardEdge.resolve(
            reduceTransparency: systemReduceTransparency || lessTransparency,
            increaseContrast: moreContrast || systemContrast
        ))
    }
}
