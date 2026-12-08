import CoreGraphics

// MARK: - Chrome platter pixels

/// Measures the painted extent of Liquid Glass bottom chrome in a screenshot.
struct ChromePlatterPixels {
    private let bitmap: ButtonFillPixels

    /// Wraps the screenshot's RGBA bitmap.
    ///
    /// - Parameters:
    ///   - image: The screenshot image.
    ///   - pointWidth: The app window's width in points.
    /// - Returns: A measurement helper, or `nil` for an unusable bitmap.
    init?(image: CGImage, pointWidth: CGFloat) {
        guard let bitmap = ButtonFillPixels(image: image, pointWidth: pointWidth) else {
            return nil
        }
        self.bitmap = bitmap
    }

    /// Finds the strongest painted horizontal boundary near an accessibility edge.
    ///
    /// - Parameters:
    ///   - expected: The view-reported edge in screenshot points.
    ///   - band: Vertical screenshot points across the capsule's straight middle.
    ///   - searchRadius: Points to either side of the reported edge.
    ///   - minimumCoverage: Fraction of sampled rows that must share the transition.
    /// - Returns: The painted edge, or the reported edge when a screen-edge surface
    ///   has no outside pixels to create a transition.
    func paintedBoundary(
        near expected: CGFloat,
        in band: CGRect,
        searchRadius: CGFloat = 8,
        minimumCoverage: Double = 0.2
    ) -> CGFloat? {
        let expectedPixel = Int((expected * bitmap.scale).rounded())
        let first = max(1, expectedPixel - Int((searchRadius * bitmap.scale).rounded(.up)))
        let last = min(
            bitmap.width - 1,
            expectedPixel + Int((searchRadius * bitmap.scale).rounded(.up))
        )
        let minimumRow = max(0, Int((band.minY * bitmap.scale).rounded(.up)))
        let maximumRow = min(
            bitmap.height - 1,
            Int((band.maxY * bitmap.scale).rounded(.down))
        )
        guard first <= last, minimumRow <= maximumRow else { return nil }
        var best = (coverage: minimumCoverage, boundary: expectedPixel)
        for boundary in first...last {
            var changed = 0
            for row in minimumRow...maximumRow {
                let before = (row * bitmap.width + boundary - 1) * 4
                let after = (row * bitmap.width + boundary) * 4
                let red = Int(bitmap.pixels[before]) - Int(bitmap.pixels[after])
                let green = Int(bitmap.pixels[before + 1]) - Int(bitmap.pixels[after + 1])
                let blue = Int(bitmap.pixels[before + 2]) - Int(bitmap.pixels[after + 2])
                if red * red + green * green + blue * blue >= 25 * 25 { changed += 1 }
            }
            let coverage = Double(changed) / Double(maximumRow - minimumRow + 1)
            if coverage > best.coverage { best = (coverage, boundary) }
        }
        return CGFloat(best.boundary) / bitmap.scale
    }
}
