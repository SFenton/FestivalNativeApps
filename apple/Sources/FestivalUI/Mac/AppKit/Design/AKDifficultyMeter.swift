#if os(macOS)
import AppKit
import FestivalCore
import FestivalDesign

// MARK: - Chart difficulty

/// One accessible chart meter in Song Detail. Songs metadata draws the same bars
/// directly into the pill because its enclosing song row owns the spoken value.
@MainActor
final class AKDifficultyMeter: NSView {
    private let level: Double
    private static let unavailableLabel = "Difficulty unavailable"

    /// - Parameters:
    ///   - instrument: Chart named by the adjacent decorative icon.
    ///   - level: Raw catalogue difficulty, before conversion to the displayed scale.
    init(instrument: Instrument, level: Double) {
        self.level = level
        super.init(frame: .zero)
        let available = Self.isAvailable(level)
        let label = available ? DifficultyMeter.accessibilityLabel(level: level, raw: true) : Self.unavailableLabel
        let name = "\(instrument.label), \(label)"
        toolTip = name
        if available {
            AKLayout.label(self, "fst.songs.difficulty-meter", name, role: .image)
            widthAnchor.constraint(equalToConstant: DifficultyMeter.size.width).isActive = true
            heightAnchor.constraint(equalToConstant: DifficultyMeter.size.height).isActive = true
        } else {
            AKLayout.label(self, "fst.songs.difficulty-unavailable", name, role: .staticText)
            setAccessibilityChildren([])
            setAccessibilityChildrenInNavigationOrder([])
            let field = NSTextField(labelWithString: Self.unavailableLabel)
            field.font = .preferredFont(forTextStyle: .body)
            field.textColor = .labelColor
            field.setAccessibilityElement(false)
            field.cell?.setAccessibilityElement(false)
            for axis in [NSLayoutConstraint.Orientation.horizontal, .vertical] {
                field.setContentHuggingPriority(.required, for: axis)
                field.setContentCompressionResistancePriority(.required, for: axis)
                setContentHuggingPriority(.required, for: axis)
                setContentCompressionResistancePriority(.required, for: axis)
            }
            field.translatesAutoresizingMaskIntoConstraints = false
            addSubview(field)
            // AppKit's anchors use the alignment rect, which insets the field's physical frame.
            let insets = field.alignmentRectInsets
            let fitting = field.fittingSize
            NSLayoutConstraint.activate([
                field.leftAnchor.constraint(equalTo: leftAnchor, constant: insets.left),
                field.rightAnchor.constraint(equalTo: rightAnchor, constant: -insets.right),
                field.topAnchor.constraint(equalTo: topAnchor, constant: insets.top),
                field.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -insets.bottom),
                field.widthAnchor.constraint(greaterThanOrEqualToConstant: ceil(fitting.width)),
                field.heightAnchor.constraint(greaterThanOrEqualToConstant: ceil(fitting.height)),
            ])
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        Self.drawBars(level: level, in: self)
    }

    /// - Parameter level: Raw catalogue difficulty.
    /// - Returns: Whether the input is finite; catalogue exclusion belongs to `SongDifficulty.chartedValue`.
    private static func isAvailable(_ level: Double) -> Bool {
        level.isFinite
    }

    /// - Parameters:
    ///   - level: Raw catalogue value.
    ///   - view: Native drawing owner, including its layout direction and coordinate system.
    static func drawBars(level: Double, in view: NSView) {
        guard isAvailable(level) else { return }
        let bounds = view.bounds
        let filled = DifficultyMeter.filledBars(level: level, raw: true)
        let scale = min(bounds.width / DifficultyMeter.size.width, bounds.height / DifficultyMeter.size.height)
        let x = bounds.midX - DifficultyMeter.size.width * scale / 2
        let y = bounds.midY - DifficultyMeter.size.height * scale / 2
        let rightToLeft = view.userInterfaceLayoutDirection == .rightToLeft
        let vertices: [(CGFloat, CGFloat)] = [(2, 0), (8, 0), (6, 20), (0, 20)]
        let unfilledColor = NSColor(srgbRed: 0.4, green: 0.4, blue: 0.4, alpha: 1)
        for index in 0..<DifficultyMeter.barCount {
            let bar = NSBezierPath()
            let position = rightToLeft ? DifficultyMeter.barCount - 1 - index : index
            let left = x + CGFloat(position) * DifficultyMeter.barPitch * scale
            for (offset, vertex) in vertices.enumerated() {
                let point = NSPoint(x: left + (rightToLeft ? 8 - vertex.0 : vertex.0) * scale,
                                    y: y + (view.isFlipped ? vertex.1 : DifficultyMeter.size.height - vertex.1) * scale)
                if offset == 0 { bar.move(to: point) } else { bar.line(to: point) }
            }
            bar.close()
            let color = index < filled ? BrandTokens.textPrimary.nsColor : unfilledColor
            color.setFill()
            bar.fill()
        }
    }
}
#endif
