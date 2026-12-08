#if os(iOS)
import FestivalCore
import FestivalDesign
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("UIKit Duo bottom search field", .serialized)
struct UKBottomSearchFieldAccessibilityTests {
    @Test("The magnifier and placeholder use primary text and remain accessible")
    func primaryForeground() throws {
        let field = UKBottomSearchField(
            prompt: "Filter Songs",
            label: "Filter Songs",
            identifier: "fst.test.filter-field",
            clearIdentifier: "fst.test.filter-clear"
        )
        field.frame = CGRect(x: 0, y: 0, width: 382, height: 48)
        field.layoutIfNeeded()

        let icon = try #require(descendants(of: field).first {
            $0 is UIImageView
        } as? UIImageView)
        #expect(icon.tintColor == BrandUIColors.textPrimary)
        #expect(!icon.isAccessibilityElement)
        let placeholder = try #require(field.field.attributedPlaceholder)
        let colour = placeholder.attribute(
            .foregroundColor,
            at: 0,
            effectiveRange: nil
        ) as? UIColor
        #expect(colour == BrandUIColors.textPrimary)
        #expect(field.field.accessibilityLabel == "Filter Songs")
        #expect(field.field.accessibilityTraits.contains(.searchField))

        field.setPrompt("Search")
        field.traitOverrides.preferredContentSizeCategory = .accessibilityExtraLarge
        field.updateTraitsIfNeeded()
        let updated = try #require(field.field.attributedPlaceholder)
        #expect(updated.string == "Search")
        #expect(
            updated.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor
                == BrandUIColors.textPrimary
        )
        #expect(
            field.field.font?.pointSize ?? 0 >= UIFont.preferredFont(
                forTextStyle: .body,
                compatibleWith: field.traitCollection
            ).pointSize
        )
    }

    @Test("Songs' native search field uses the same primary placeholder and remains accessible")
    func songsNativePrimaryForeground() throws {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let songs = UKSongsViewController(context: UKContext(session: session))
        songs.loadViewIfNeeded()
        let field = songs.searchController.searchBar.searchTextField
        let placeholder = try #require(field.attributedPlaceholder)
        #expect(placeholder.string == "Filter Songs")
        #expect(placeholder.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor == BrandUIColors.textPrimary)
        let textColor = try #require(field.textColor?.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)))
        var white: CGFloat = 0
        var alpha: CGFloat = 0
        #expect(textColor.getWhite(&white, alpha: &alpha))
        #expect(white == 1 && alpha == 1)
        #expect(field.leftView?.tintColor == BrandUIColors.textPrimary)
        #expect(field.accessibilityLabel == "Filter Songs")
    }

    @Test("Slab and folded-Duo companions match the painted search magnifier without flipping it")
    func searchGlyphPaint() throws {
        for category in [
            UIContentSizeCategory.large,
            UIContentSizeCategory.accessibilityExtraExtraExtraLarge,
        ] {
            let slab = try slabSearchGlyphs(category: category)
            try assertSearchGlyphs(slab, presentation: "slab \(category.rawValue)")

            let duo = try duoSearchGlyphs(category: category)
            try assertSearchGlyphs(duo, presentation: "Duo folded \(category.rawValue)")
        }
    }

    private func descendants(of root: UIView) -> [UIView] {
        [root] + root.subviews.flatMap(descendants(of:))
    }

    private struct SearchGlyphs {
        let magnifier: UIImageView
        let sort: UIImageView
        let filter: UIImageView
    }

    private struct PaintedGlyph {
        let height: CGFloat
        let mask: [Float]
    }

    private func slabSearchGlyphs(
        category: UIContentSizeCategory
    ) throws -> SearchGlyphs {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let songs = UKSongsViewController(context: UKContext(session: session))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = songs
        songs.traitOverrides.preferredContentSizeCategory = category
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        songs.view.addSubview(songs.topSearchBar)
        songs.topSearchBar.frame = CGRect(x: 16, y: 120, width: 300, height: 56)
        songs.view.layoutIfNeeded()

        let magnifier = try #require(
            songs.topSearchBar.searchTextField.leftView as? UIImageView
        )
        let actions = UKSongsFilterActions()
        songs.view.addSubview(actions)
        actions.setControlHeight(56)
        actions.update(
            showLabels: false, canFilter: true,
            sortValue: "Title, ascending", filterValue: "No filters",
            sortActive: false, filterActive: false
        )
        actions.frame = CGRect(origin: .zero, size: actions.intrinsicContentSize)
        actions.layoutIfNeeded()
        assertSquareActions(actions)
        return SearchGlyphs(
            magnifier: magnifier,
            sort: try actionGlyph(
                identifier: "fst.songs.sort", in: actions
            ),
            filter: try actionGlyph(
                identifier: "fst.songs.filter", in: actions
            )
        )
    }

    private func duoSearchGlyphs(
        category: UIContentSizeCategory
    ) throws -> SearchGlyphs {
        let owner = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 466, height: 678))
        window.rootViewController = owner
        owner.traitOverrides.preferredContentSizeCategory = category
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let layout = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 466, height: 678),
            widthClass: .compact,
            verticalBarEdge: .trailing,
            hinge: .closed
        ))
        let field = UKBottomSearchField(
            prompt: "Filter Songs",
            label: "Filter Songs",
            identifier: "fst.test.filter-field",
            clearIdentifier: "fst.test.filter-clear"
        )
        let actions = UKSongsFilterActions()
        field.onControlHeightChange = { actions.setControlHeight($0) }
        field.install(in: owner, layout: { layout })
        actions.install(beside: field, in: owner.view, split: false)
        actions.update(
            showLabels: false, canFilter: true,
            sortValue: "Title, ascending", filterValue: "No filters",
            sortActive: false, filterActive: false
        )
        owner.view.layoutIfNeeded()
        assertSquareActions(actions)
        #expect(abs(actions.bounds.height - field.bounds.height) <= 0.5)
        let magnifier = try #require(descendants(of: field).first {
            $0 is UIImageView
        } as? UIImageView)
        return SearchGlyphs(
            magnifier: magnifier,
            sort: try actionGlyph(
                identifier: "fst.songs.sort", in: actions
            ),
            filter: try actionGlyph(
                identifier: "fst.songs.filter", in: actions
            )
        )
    }

    private func actionGlyph(
        identifier: String,
        in actions: UKSongsFilterActions
    ) throws -> UIImageView {
        let button = try #require(
            actions.orderedAccessibilityElements.first {
                $0.accessibilityIdentifier == identifier
            } as? UIButton
        )
        return try #require(button.subviews.compactMap { $0 as? UIImageView }.first)
    }

    private func assertSearchGlyphs(
        _ glyphs: SearchGlyphs,
        presentation: String
    ) throws {
        #expect(!glyphs.magnifier.adjustsImageSizeForAccessibilityContentSizeCategory)
        #expect(!glyphs.sort.adjustsImageSizeForAccessibilityContentSizeCategory)
        #expect(!glyphs.filter.adjustsImageSizeForAccessibilityContentSizeCategory)
        let magnifier = try paintedGlyph(glyphs.magnifier)
        let companions = [
            try paintedGlyph(glyphs.sort),
            try paintedGlyph(glyphs.filter),
        ]
        for (index, companion) in companions.enumerated() {
            #expect(
                abs(companion.height - magnifier.height) <= 1,
                "\(presentation), companion \(index): \(companion.height) pt vs \(magnifier.height) pt"
            )
        }
        let configuration = UKPageToolAppearance.searchGlyphConfiguration(
            for: glyphs.magnifier.traitCollection
        )
        let canonicalView = UIImageView(image: UIImage(
            systemName: "magnifyingglass",
            withConfiguration: configuration
        ))
        canonicalView.tintColor = glyphs.magnifier.tintColor
        canonicalView.contentMode = .scaleAspectFit
        canonicalView.preferredSymbolConfiguration = configuration
        canonicalView.traitOverrides.preferredContentSizeCategory =
            glyphs.magnifier.traitCollection.preferredContentSizeCategory
        let canonical = try paintedGlyph(canonicalView)
        let upright = maskDistance(magnifier.mask, canonical.mask)
        let flipped = verticallyFlippedMaskDistance(
            magnifier.mask, canonical.mask
        )
        #expect(
            upright < flipped,
            "\(presentation): magnifier mask \(upright) is farther than flipped \(flipped)"
        )
    }

    private func assertSquareActions(_ actions: UKSongsFilterActions) {
        for control in actions.orderedAccessibilityElements {
            #expect(control.bounds.height >= PageToolMetrics.minimumTarget)
            #expect(abs(control.bounds.width - control.bounds.height) <= 0.5)
        }
    }

    private func paintedGlyph(_ source: UIImageView) throws -> PaintedGlyph {
        let intrinsic = source.intrinsicContentSize
        let side = max(
            64,
            intrinsic.width > 0 ? intrinsic.width : 0,
            intrinsic.height > 0 ? intrinsic.height : 0
        )
        let view = UIImageView(frame: CGRect(x: 0, y: 0, width: side, height: side))
        view.image = source.image
        view.tintColor = source.tintColor
        view.contentMode = .center
        view.preferredSymbolConfiguration = source.preferredSymbolConfiguration
        view.adjustsImageSizeForAccessibilityContentSizeCategory =
            source.adjustsImageSizeForAccessibilityContentSizeCategory
        view.traitOverrides.preferredContentSizeCategory =
            source.traitCollection.preferredContentSizeCategory
        view.layoutIfNeeded()

        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = 4
        let image = UIGraphicsImageRenderer(
            size: view.bounds.size,
            format: format
        ).image { context in
            view.layer.render(in: context.cgContext)
        }
        let bitmap = try #require(image.cgImage)
        let width = bitmap.width
        let height = bitmap.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drew = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue
                    | CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(bitmap, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        #expect(drew)

        var minX = width, maxX = -1, minY = height, maxY = -1
        for y in 0..<height {
            for x in 0..<width {
                let alpha = pixels[(y * width + x) * 4 + 3]
                guard alpha >= 64 else { continue }
                let visualY = height - 1 - y
                minX = min(minX, x)
                maxX = max(maxX, x)
                minY = min(minY, visualY)
                maxY = max(maxY, visualY)
            }
        }
        #expect(maxX >= minX && maxY >= minY)
        let maskSide = 16
        var mask = [Float](repeating: 0, count: maskSide * maskSide)
        let sourceWidth = max(1, maxX - minX + 1)
        let sourceHeight = max(1, maxY - minY + 1)
        for y in 0..<height {
            for x in 0..<width {
                let alpha = pixels[(y * width + x) * 4 + 3]
                guard alpha >= 64 else { continue }
                let visualY = CGFloat(height - 1 - y)
                let maskX = min(
                    maskSide - 1,
                    Int(CGFloat(x - minX) * CGFloat(maskSide) / CGFloat(sourceWidth))
                )
                let maskY = min(
                    maskSide - 1,
                    Int((visualY - CGFloat(minY)) * CGFloat(maskSide) / CGFloat(sourceHeight))
                )
                mask[maskY * maskSide + maskX] =
                    max(mask[maskY * maskSide + maskX], Float(alpha) / 255)
            }
        }
        return PaintedGlyph(
            height: CGFloat(maxY - minY + 1) / format.scale * abs(source.transform.d),
            mask: mask
        )
    }

    private func maskDistance(_ lhs: [Float], _ rhs: [Float]) -> Float {
        zip(lhs, rhs).reduce(0) { distance, pair in
            let delta = pair.0 - pair.1
            return distance + delta * delta
        }
    }

    private func verticallyFlippedMaskDistance(
        _ lhs: [Float],
        _ rhs: [Float]
    ) -> Float {
        let side = 16
        return (0..<side).reduce(Float(0)) { distance, y in
            (0..<side).reduce(distance) { rowDistance, x in
                let delta = lhs[y * side + x] - rhs[(side - 1 - y) * side + x]
                return rowDistance + delta * delta
            }
        }
    }
}
#endif
