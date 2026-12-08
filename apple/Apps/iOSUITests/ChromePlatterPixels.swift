import CoreGraphics

// MARK: - Chrome platter pixels

/// Measures the painted extent of Liquid Glass bottom chrome in a screenshot.
struct ChromePlatterPixels {
    /// A horizontal run of the brighter glass surface, in screenshot points.
    struct Run: Equatable {
        /// The painted leading edge.
        let minX: CGFloat
        /// The painted trailing edge.
        let maxX: CGFloat
    }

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

    /// Finds the widest continuous glass run through the supplied band.
    ///
    /// - Parameters:
    ///   - frame: The horizontal band to inspect, in screenshot points.
    ///   - minimumLuminance: A glass pixel's minimum Rec. 709 luminance.
    ///   - minimumCoverage: Fraction of each column's sampled rows that must be glass.
    /// - Returns: The widest painted run, or `nil` if there is no continuous platter.
    func widestRun(
        in frame: CGRect,
        minimumLuminance: Int = 18,
        minimumCoverage: Double = 0.7
    ) -> Run? {
        let minimumPixel = max(0, Int((frame.minX * bitmap.scale).rounded(.down)))
        let maximumPixel = min(
            bitmap.width - 1,
            Int((frame.maxX * bitmap.scale).rounded(.up)) - 1
        )
        let minimumRow = max(0, Int((frame.minY * bitmap.scale).rounded(.down)))
        let maximumRow = min(
            bitmap.height - 1,
            Int((frame.maxY * bitmap.scale).rounded(.up)) - 1
        )
        guard minimumPixel < maximumPixel, minimumRow <= maximumRow else { return nil }
        let required = max(1, Int((Double(maximumRow - minimumRow + 1) * minimumCoverage).rounded(.up)))
        var start: Int?
        var best: ClosedRange<Int>?
        for pixel in minimumPixel...maximumPixel {
            var glassRows = 0
            for row in minimumRow...maximumRow {
                let offset = (row * bitmap.width + pixel) * 4
                let luminance = (2126 * Int(bitmap.pixels[offset])
                    + 7152 * Int(bitmap.pixels[offset + 1])
                    + 722 * Int(bitmap.pixels[offset + 2])) / 10_000
                if luminance >= minimumLuminance { glassRows += 1 }
            }
            if glassRows >= required {
                if start == nil { start = pixel }
            } else if let leading = start {
                let range = leading...(pixel - 1)
                if best.map({ range.count > $0.count }) ?? true { best = range }
                start = nil
            }
        }
        if let leading = start {
            let range = leading...maximumPixel
            if best.map({ range.count > $0.count }) ?? true { best = range }
        }
        guard let best else { return nil }
        return Run(
            minX: CGFloat(best.lowerBound) / bitmap.scale,
            maxX: CGFloat(best.upperBound + 1) / bitmap.scale
        )
    }
}
