#if os(iOS)
import FestivalDesign
import UIKit

// MARK: - Page tool appearance

/// The app-drawn surface that presents a page tool.
enum UKPageToolSurface: Equatable {
    /// The individual page tool floating above a horizontal tab bar.
    case floating
    /// A page tool sharing the bottom row with Search or Filter.
    case bottomRow
}

/// The shared neutral/default and prominent/non-default appearance for page tools.
@MainActor
enum UKPageToolAppearance {
    private static var glyphImages: [String: UIImage] = [:]

    /// Resolves the shared metrics and surface for page tools in this chrome.
    ///
    /// - Parameter chrome: The window's section chrome.
    /// - Returns: One row definition for shell tools and board pagers.
    static func rowStyle(
        for chrome: DeviceLayout.SectionChrome
    ) -> (metrics: PageToolMetrics.Row, surface: UKPageToolSurface) {
        let metrics = PageToolMetrics.row(for: chrome)
        return (metrics, metrics.sharesSearchRow ? .bottomRow : .floating)
    }

    /// Applies a stateful page tool's bar-item presentation.
    ///
    /// - Parameters:
    ///   - active: Whether the applied choice differs from the page's Reset/default.
    ///   - item: The item to style.
    static func apply(active: Bool, to item: UIBarButtonItem) {
        if #available(iOS 26.0, *) {
            item.style = active ? .prominent : .plain
            item.tintColor = active ? UKAccentText.prominentFill : nil
        } else {
            item.style = .plain
            item.tintColor = active ? UKAccentText.blue : nil
        }
        if active {
            item.accessibilityTraits.insert(.selected)
        } else {
            item.accessibilityTraits.subtract(.selected)
        }
    }

    /// Whether an item carries the shared active state.
    ///
    /// - Parameter item: The styled item.
    /// - Returns: True when the item is selected in the accessibility tree.
    static func isActive(_ item: UIBarButtonItem) -> Bool {
        item.accessibilityTraits.contains(.selected)
    }

    /// The field's Body-text symbol metric, shared with its companion actions.
    ///
    /// - Parameter traits: The field's current Dynamic Type traits.
    /// - Returns: A symbol configuration that follows the search text's Body font.
    static func searchGlyphConfiguration(
        for traits: UITraitCollection
    ) -> UIImage.SymbolConfiguration {
        let font = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits)
        return UIImage.SymbolConfiguration(font: font, scale: .medium)
    }

    /// The magnifier's rendered height after native accessibility optical scaling.
    ///
    /// - Parameter traits: The native search field's Dynamic Type traits.
    /// - Returns: The visible symbol height to use for sibling action images.
    static func searchCompanionGlyphHeight(for traits: UITraitCollection) -> CGFloat? {
        guard traits.preferredContentSizeCategory.isAccessibilityCategory else { return nil }
        let font = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits)
        let caption = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits)
        return font.capHeight * caption.pointSize / font.pointSize
    }

    /// Crops one SF Symbol to its real alpha bounds and sizes it to the search font.
    ///
    /// The source symbol uses the field's Body font, regular weight and medium scale.
    /// Cropping removes the symbol-specific canvas and cap-height sizing gives Search,
    /// Sort and Filter one optical height without borrowing the floating tools' cap.
    ///
    /// - Parameters:
    ///   - symbol: The symbol to normalize.
    ///   - traits: The field and action's current Dynamic Type traits.
    /// - Returns: A template image with the shared painted height.
    static func searchGlyphImage(
        for symbol: String,
        traits: UITraitCollection,
        targetHeight: CGFloat? = nil
    ) -> UIImage {
        let category = traits.preferredContentSizeCategory.rawValue
        let height = targetHeight.map { max(1, $0) } ?? UIFont.preferredFont(
            forTextStyle: .body, compatibleWith: traits
        ).capHeight
        let cacheKey = "\(category)|\(symbol)|\(String(format: "%.3f", height))"
        if let cached = glyphImages[cacheKey] { return cached }
        let font = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits)
        let configuration = UIImage.SymbolConfiguration(font: font, scale: .medium)
        guard let source = UIImage(systemName: symbol, withConfiguration: configuration) else {
            preconditionFailure("Missing search-row SF Symbol \(symbol)")
        }
        let rendered = rasterizedGlyph(source)
        guard let cropped = rendered.cropping(to: alphaBounds(of: rendered)) else {
            preconditionFailure("Could not crop search-row SF Symbol \(symbol)")
        }
        let scale: CGFloat = 3
        let targetHeightPixels = max(1, Int(round(height * scale)))
        let targetWidth = max(1, Int(round(
            CGFloat(cropped.width) * CGFloat(targetHeightPixels) / CGFloat(cropped.height)
        )))
        var pixels = [UInt8](repeating: 0, count: targetWidth * targetHeightPixels * 4)
        let result = pixels.withUnsafeMutableBytes { buffer -> CGImage? in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: targetWidth,
                height: targetHeightPixels,
                bitsPerComponent: 8,
                bytesPerRow: targetWidth * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue
                    | CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }
            context.interpolationQuality = .high
            context.draw(cropped, in: CGRect(
                x: 0, y: 0, width: targetWidth, height: targetHeightPixels
            ))
            return context.makeImage()
        }
        guard let image = result else {
            preconditionFailure("Could not normalize search-row SF Symbol \(symbol)")
        }
        let normalized = UIImage(
            cgImage: image,
            scale: scale,
            orientation: .up
        ).withRenderingMode(.alwaysTemplate)
        glyphImages[cacheKey] = normalized
        return normalized
    }

    private static func rasterizedGlyph(_ image: UIImage) -> CGImage {
        let scale: CGFloat = 3
        let width = max(1, Int(ceil(image.size.width * scale)))
        let height = max(1, Int(ceil(image.size.height * scale)))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let result = pixels.withUnsafeMutableBytes { buffer -> CGImage? in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue
                    | CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }
            context.scaleBy(x: scale, y: scale)
            UIGraphicsPushContext(context)
            image.withTintColor(.white, renderingMode: .alwaysOriginal)
                .draw(in: CGRect(origin: .zero, size: image.size))
            UIGraphicsPopContext()
            return context.makeImage()
        }
        guard let rendered = result else {
            preconditionFailure("Could not rasterize search-row SF Symbol")
        }
        return rendered
    }

    private static func alphaBounds(of image: CGImage) -> CGRect {
        guard let data = image.dataProvider?.data,
              let pixels = CFDataGetBytePtr(data) else {
            preconditionFailure("Search-row glyph raster has no pixels")
        }
        var minX = image.width, minY = image.height, maxX = -1, maxY = -1
        for y in 0..<image.height {
            for x in 0..<image.width {
                let alpha = Int(pixels[y * image.bytesPerRow + x * 4 + 3])
                guard alpha >= Int(UInt8.max / 2) else { continue }
                minX = min(minX, x)
                minY = min(minY, y)
                maxX = max(maxX, x)
                maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY else {
            preconditionFailure("Search-row glyph raster is empty")
        }
        return CGRect(
            x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1
        )
    }

    /// Builds the capsule configuration for an app-drawn page tool.
    ///
    /// - Parameters:
    ///   - active: Whether the applied choice differs from Reset/default.
    ///   - surface: The floating or bottom-row placement.
    ///   - title: Visible title, or `nil` for an icon-only tool.
    ///   - image: The tool's glyph.
    ///   - symbolConfiguration: The glyph's preferred symbol metrics.
    ///   - traits: The button's current accessibility and material traits.
    ///   - enabled: Whether the control is currently available.
    /// - Returns: The correctly materialized button configuration.
    static func configuration(
        active: Bool,
        surface: UKPageToolSurface,
        title: String?,
        image: UIImage?,
        symbolConfiguration: UIImage.SymbolConfiguration?,
        traits: UITraitCollection,
        enabled: Bool = true
    ) -> UIButton.Configuration {
        var configuration: UIButton.Configuration
        if #available(iOS 26.0, *), UKAccessibility.glassSurface(traits) == .glass {
            switch (surface, active) {
            case (.bottomRow, false): configuration = .clearGlass()
            case (.floating, false): configuration = .glass()
            case (_, true):
                configuration = .prominentGlass()
                configuration.baseBackgroundColor = UKAccentText.prominentFill
            }
        } else {
            configuration = .filled()
            configuration.baseBackgroundColor = active
                ? UKAccentText.prominentFill : BrandUIColors.cardBackground
            configuration.background.strokeColor = BrandUIColors.borderSubtle
            configuration.background.strokeWidth = 1
        }
        configuration.cornerStyle = .capsule
        configuration.baseForegroundColor = enabled
            ? BrandUIColors.textPrimary
            : BrandUIColors.textDisabled
        configuration.image = image
        configuration.preferredSymbolConfigurationForImage = symbolConfiguration
        configuration.title = title
        configuration.imagePadding = title == nil ? 0 : 6
        let inset: CGFloat = title == nil ? 0 : 8
        configuration.contentInsets = NSDirectionalEdgeInsets(
            top: 0, leading: inset, bottom: 0, trailing: inset
        )
        return configuration
    }

    /// Applies the visible and spoken selected state to an app-drawn button.
    ///
    /// - Parameters:
    ///   - active: Whether the tool differs from Reset/default.
    ///   - button: The button to mark.
    static func applyState(active: Bool, to button: UIButton) {
        button.isSelected = active
        if active {
            button.accessibilityTraits.insert(.selected)
        } else {
            button.accessibilityTraits.subtract(.selected)
        }
    }
}

/// The shared non-interactive background for grouped or textual page-tool chrome.
@MainActor
final class UKPageToolPlate: UIButton {
    /// The resolved floating or bottom-row material.
    var surface: UKPageToolSurface {
        didSet { refresh() }
    }

    private var appearanceObserver: UKAccessibilityObserver?

    /// Creates a plate with the supplied page-tool material.
    ///
    /// - Parameter surface: The floating or bottom-row placement.
    init(surface: UKPageToolSurface) {
        self.surface = surface
        super.init(frame: .zero)
        for axis in [NSLayoutConstraint.Axis.horizontal, .vertical] {
            setContentHuggingPriority(.fittingSizeLevel, for: axis)
            setContentCompressionResistancePriority(.fittingSizeLevel, for: axis)
        }
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        configuration = nil
        refresh()
        registerForTraitChanges([UITraitAccessibilityContrast.self]) {
            (plate: UKPageToolPlate, _) in plate.refresh()
        }
        appearanceObserver = UKAccessibilityObserver { [weak self] in self?.refresh() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func refresh() {
        var updated = UKPageToolAppearance.configuration(
            active: false,
            surface: surface,
            title: nil,
            image: nil,
            symbolConfiguration: nil,
            traits: traitCollection
        )
        updated.contentInsets = .zero
        configuration = updated
    }
}
#endif
