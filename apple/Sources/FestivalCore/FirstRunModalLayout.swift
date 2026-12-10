import Foundation

// MARK: - Modal geometry

/// Pure geometry for the first-run modal's adaptive demo, narration and footer.
///
/// Inputs use the presented controller's safe-area frame, in points. The Duo
/// scene rail is already excluded from that frame and must not be removed again.
public struct FirstRunModalLayout: Equatable, Sendable {
    /// How the demo and narration share the safe body.
    public enum Arrangement: String, Equatable, Sendable {
        case stacked
        case split
    }

    /// What needs to scroll when the live text does not fit the default budget.
    public enum ScrollMode: Equatable, Sendable {
        case none
        case narration
        case body
    }

    /// How the position indicator and primary action share the pinned footer.
    public enum FooterArrangement: String, Equatable, Sendable {
        case stacked
        case inline
        case single
    }

    /// An axis-aligned rectangle in points, relative to the body safe-area.
    public struct Rect: Equatable, Sendable {
        public let x: Double
        public let y: Double
        public let width: Double
        public let height: Double

        /// Creates a body-relative rectangle.
        public init(x: Double, y: Double, width: Double, height: Double) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }
    }

    /// Measured inputs from the live window, text and offered demos.
    public struct Input: Equatable, Sendable {
        public let width: Double
        public let height: Double
        public let leadingMargin: Double
        public let trailingMargin: Double
        public let stackedNarrationHeight: Double
        public let splitNarrationHeight: Double
        /// Narration height in the split when the demo narrows to its minimum width, or nil
        /// when the demo cannot narrow.
        public let narrowSplitNarrationHeight: Double?
        public let minimumNarrationLineHeight: Double
        public let minimumDemoHeight: Double
        public let minimumDemoWidth: Double
        public let preferredDemoHeight: Double
        public let stackedFooterHeight: Double
        public let inlineFooterHeight: Double
        public let singleSlide: Bool

        /// Creates a layout input.
        public init(
            width: Double, height: Double, leadingMargin: Double = 24, trailingMargin: Double = 24,
            stackedNarrationHeight: Double, splitNarrationHeight: Double,
            narrowSplitNarrationHeight: Double? = nil,
            minimumNarrationLineHeight: Double, minimumDemoHeight: Double = 180,
            minimumDemoWidth: Double = 0,
            preferredDemoHeight: Double = 300, stackedFooterHeight: Double,
            inlineFooterHeight: Double = 66, singleSlide: Bool = false
        ) {
            self.width = max(0, width)
            self.height = max(0, height)
            self.leadingMargin = max(0, leadingMargin)
            self.trailingMargin = max(0, trailingMargin)
            self.stackedNarrationHeight = max(0, stackedNarrationHeight)
            self.splitNarrationHeight = max(0, splitNarrationHeight)
            self.narrowSplitNarrationHeight = narrowSplitNarrationHeight.map { max(0, $0) }
            self.minimumNarrationLineHeight = max(0, minimumNarrationLineHeight)
            self.minimumDemoHeight = max(0, minimumDemoHeight)
            self.minimumDemoWidth = max(0, minimumDemoWidth)
            self.preferredDemoHeight = max(0, preferredDemoHeight)
            self.stackedFooterHeight = max(0, stackedFooterHeight)
            self.inlineFooterHeight = max(0, inlineFooterHeight)
            self.singleSlide = singleSlide
        }
    }

    public let arrangement: Arrangement
    public let footerArrangement: FooterArrangement
    public let scrollMode: ScrollMode
    public let stage: Rect
    public let narration: Rect
    public let footer: Rect
    public let leadingMargin: Double
    public let trailingMargin: Double

    /// Solves the width-first, then measured-fit layout ladder from the modal specification.
    ///
    /// - Parameter input: Live safe-body geometry, margins, text and demo requirements.
    /// - Returns: A plan whose frames remain inside the supplied body.
    public static func solve(_ input: Input) -> FirstRunModalLayout {
        let standardStacked = stacked(input, margins: (input.leadingMargin, input.trailingMargin), gap: (8, 12, 12))
        if standardStacked.stage.height >= input.minimumDemoHeight, input.height >= 430 {
            return standardStacked
        }

        if let split = split(input, margins: (input.leadingMargin, input.trailingMargin), gap: (12, 12)) {
            return split
        }

        let inlineStacked = stacked(
            input, margins: (input.leadingMargin, input.trailingMargin), gap: (8, 12, 12),
            footerHeight: input.inlineFooterHeight
        )
        if inlineStacked.stage.height >= input.minimumDemoHeight {
            return inlineStacked
        }

        let tightStacked = stacked(
            input, margins: (16, 16), gap: (8, 8, 8), footerHeight: input.inlineFooterHeight
        )
        if tightStacked.stage.height >= input.minimumDemoHeight {
            return tightStacked
        }

        // Step 5 keeps the wide body side by side: only the narration column scrolls beside Dmin.
        if let scrollingSplit = split(
            input, margins: (input.leadingMargin, input.trailingMargin), gap: (12, 12),
            narrationScrolls: true
        ) {
            return scrollingSplit
        }

        return fallback(input)
    }

    private static func content(
        _ input: Input, margins: (leading: Double, trailing: Double)
    ) -> (x: Double, width: Double) {
        let available = max(0, input.width - margins.leading - margins.trailing)
        let width = min(720, available)
        return (margins.leading + (available - width) / 2, width)
    }

    private static func stacked(
        _ input: Input, margins: (leading: Double, trailing: Double),
        gap: (top: Double, between: Double, bottom: Double),
        footerHeight overrideFooterHeight: Double? = nil
    ) -> FirstRunModalLayout {
        let body = content(input, margins: margins)
        let footerHeight = overrideFooterHeight ?? input.stackedFooterHeight
        let gapTotal = gap.top + gap.between + gap.bottom
        let available = max(
            0,
            input.height - footerHeight - gapTotal - input.stackedNarrationHeight
        )
        let demoHeight = min(440, available)
        let leftover = max(0, available - demoHeight)
        let stageY = leftover / 2 + gap.top
        let narrationY = stageY + demoHeight + gap.between
        return FirstRunModalLayout(
            arrangement: .stacked,
            footerArrangement: input.singleSlide
                ? .single : (overrideFooterHeight == nil ? .stacked : .inline),
            scrollMode: .none,
            stage: .init(x: body.x, y: stageY, width: body.width, height: demoHeight),
            narration: .init(
                x: body.x, y: narrationY, width: body.width, height: input.stackedNarrationHeight
            ),
            footer: .init(
                x: body.x, y: max(0, input.height - footerHeight), width: body.width, height: footerHeight
            ),
            leadingMargin: margins.leading, trailingMargin: margins.trailing
        )
    }

    private static func split(
        _ input: Input, margins: (leading: Double, trailing: Double),
        gap: (top: Double, bottom: Double), narrationScrolls: Bool = false
    ) -> FirstRunModalLayout? {
        let body = content(input, margins: margins)
        guard body.width >= 480 else { return nil }
        let columnGap: Double = 16
        guard input.minimumDemoWidth <= 360 else { return nil }
        let minimumWidth = max(0, input.minimumDemoWidth)
        let maximumWidth = min(360, body.width - columnGap - 220)
        let preferredWidth = min(
            360,
            0.52 * (body.width - columnGap),
            maximumWidth
        )
        var demoWidth = min(maximumWidth, max(minimumWidth, preferredWidth))
        let slotHeight = input.height - input.inlineFooterHeight - gap.top - gap.bottom
        var narrationHeight = input.splitNarrationHeight
        // Narrow the demo to its own minimum before the narration has to scroll.
        let narrowWidth = splitNarrowDemoWidth(minimumDemoWidth: input.minimumDemoWidth)
        if !narrationScrolls, narrationHeight > slotHeight,
           let narrow = input.narrowSplitNarrationHeight, narrow <= slotHeight,
           narrowWidth < demoWidth {
            demoWidth = narrowWidth
            narrationHeight = narrow
        }
        let textWidth = body.width - columnGap - demoWidth
        guard demoWidth >= max(240, input.minimumDemoWidth), textWidth >= 220,
              narrationScrolls || narrationHeight <= slotHeight,
              slotHeight >= input.minimumDemoHeight,
              slotHeight >= input.minimumNarrationLineHeight
        else { return nil }
        return FirstRunModalLayout(
            arrangement: .split,
            footerArrangement: input.singleSlide ? .single : .inline,
            scrollMode: narrationScrolls ? .narration : .none,
            stage: .init(x: body.x, y: gap.top, width: demoWidth, height: slotHeight),
            narration: .init(
                x: body.x + demoWidth + columnGap, y: gap.top,
                width: textWidth, height: slotHeight
            ),
            footer: .init(
                x: body.x, y: max(0, input.height - input.inlineFooterHeight),
                width: body.width, height: input.inlineFooterHeight
            ),
            leadingMargin: margins.leading, trailingMargin: margins.trailing
        )
    }

    /// The narrowest split demo column: the demo's own minimum, never under 240 pt.
    ///
    /// - Parameter minimumDemoWidth: The active demo's declared minimum width.
    /// - Returns: The narrow demo width.
    public static func splitNarrowDemoWidth(minimumDemoWidth: Double) -> Double {
        max(240, minimumDemoWidth)
    }

    private static func fallback(_ input: Input) -> FirstRunModalLayout {
        let margins = (leading: 16.0, trailing: 16.0)
        let body = content(input, margins: margins)
        let footerHeight = input.inlineFooterHeight
        let contentTop: Double = 8
        let between: Double = 8
        let available = max(0, input.height - footerHeight - contentTop - between)
        let hasOneNarrationLine = available >= input.minimumDemoHeight + input.minimumNarrationLineHeight
        let stageHeight = max(0, min(
            input.minimumDemoHeight,
            hasOneNarrationLine ? available - input.minimumNarrationLineHeight : available
        ))
        let narrationHeight = max(0, available - stageHeight)
        let combined = !hasOneNarrationLine
        return FirstRunModalLayout(
            arrangement: .stacked,
            footerArrangement: input.singleSlide ? .single : .inline,
            scrollMode: combined ? .body : .narration,
            stage: .init(x: body.x, y: contentTop, width: body.width, height: stageHeight),
            narration: .init(
                x: body.x, y: contentTop + stageHeight + between,
                width: body.width, height: narrationHeight
            ),
            footer: .init(
                x: body.x, y: max(0, input.height - footerHeight),
                width: body.width, height: footerHeight
            ),
            leadingMargin: margins.leading, trailingMargin: margins.trailing
        )
    }
}

// MARK: - Sheet sizing

/// Pure first-run sheet sizing for form sheets and compact page-sheet detents.
public enum FirstRunModalSizing {
    /// The preferred regular-width form-sheet size.
    public static func regular(
        windowWidth: Double, windowHeight: Double, safeWidth: Double, safeHeight: Double,
        navigationBarHeight: Double, narrationHeight: Double, preferredDemoHeight: Double,
        footerHeight: Double = 110
    ) -> (width: Double, height: Double) {
        let webHeight = windowWidth > 768
            ? min(720, 0.80 * windowHeight)
            : min(640, 0.85 * windowHeight)
        let needed = navigationBarHeight + max(0, footerHeight) + 32 + narrationHeight + preferredDemoHeight
        let cap = max(0, safeHeight - 48)
        return (
            width: max(0, min(520, safeWidth - 48)),
            height: min(cap, max(webHeight, needed))
        )
    }

    /// The content-needed height for a compact-width page sheet.
    public static func compactNeeded(
        navigationBarHeight: Double, narrationHeight: Double, preferredDemoHeight: Double,
        footerHeight: Double = 106
    ) -> Double {
        navigationBarHeight + max(0, footerHeight) + 32 + narrationHeight + preferredDemoHeight
    }

    /// Resolves the compact page detent while retaining the 0.86 portrait look.
    public static func compactDetent(maximum: Double, needed: Double) -> Double {
        min(max(0, maximum), max(0.86 * max(0, maximum), needed))
    }
}

// MARK: - Demo fit

/// Uniform scale-to-fit math for a decorative, non-interactive first-run demo.
public enum FirstRunDemoFit {
    /// Largest whole-item prefix whose fixed chrome and item heights fit.
    ///
    /// - Parameters:
    ///   - available: Total stage height.
    ///   - fixed: Header or card chrome outside the items.
    ///   - items: Measured item heights, including any separator that precedes each item.
    /// - Returns: The count, or `nil` when even the first whole item cannot fit.
    public static func prefixCount(
        available: Double, fixed: Double, items: [Double]
    ) -> Int? {
        guard available.isFinite, available > 0, !items.isEmpty else { return nil }
        var used = max(0, fixed)
        guard items[0].isFinite, items[0] > 0 else { return nil }
        var count = 0
        for height in items {
            guard height.isFinite, height > 0,
                  used + height <= available + 0.000_1 else { break }
            used += height
            count += 1
        }
        return count == 0 ? nil : count
    }

    /// Returns a centered, uncropped uniform scale for a fixed design size.
    public static func scale(
        availableWidth: Double, availableHeight: Double,
        designWidth: Double, designHeight: Double
    ) -> Double {
        guard availableWidth > 0, availableHeight > 0, designWidth > 0, designHeight > 0 else {
            return 0
        }
        return min(1, availableWidth / designWidth, availableHeight / designHeight)
    }

    /// Returns the centered frame for a uniformly scaled fixed design.
    public static func fittedRect(
        availableWidth: Double, availableHeight: Double,
        designWidth: Double, designHeight: Double
    ) -> (x: Double, y: Double, width: Double, height: Double) {
        let scale = scale(
            availableWidth: availableWidth, availableHeight: availableHeight,
            designWidth: designWidth, designHeight: designHeight
        )
        let width = designWidth * scale
        let height = designHeight * scale
        return (
            x: (availableWidth - width) / 2,
            y: (availableHeight - height) / 2,
            width: width,
            height: height
        )
    }
}

// MARK: - Carousel state

/// Pure presentation/page state for the UIKit first-run carousel.
public struct FirstRunCarouselState: Equatable, Sendable {
    /// Current presentation or transition phase.
    public enum Phase: Equatable, Sendable {
        case opening
        case idle
        case fading(target: Int)
        case dismissing
    }

    public let count: Int
    public private(set) var index: Int
    public private(set) var phase: Phase

    /// Creates a carousel in its opening phase.
    public init(count: Int) {
        self.count = max(0, count)
        index = 0
        phase = .opening
    }

    /// Finishes the system presentation transition and accepts navigation.
    @discardableResult
    public mutating func finishOpening() -> Bool {
        guard phase == .opening else { return false }
        phase = .idle
        return true
    }

    /// Requests an absolute page. Busy, same-page and out-of-range requests are dropped.
    @discardableResult
    public mutating func request(_ target: Int) -> Bool {
        guard phase == .idle, target >= 0, target < count, target != index else { return false }
        phase = .fading(target: target)
        return true
    }

    /// Commits the requested page.
    @discardableResult
    public mutating func commitFade() -> Int? {
        guard case let .fading(target) = phase else { return nil }
        index = target
        phase = .idle
        return target
    }

    /// Cancels an uncommitted fade, keeping the committed index.
    @discardableResult
    public mutating func cancelFade() -> Bool {
        guard case .fading = phase else { return false }
        phase = .idle
        return true
    }

    /// Enters the terminal dismissal phase exactly once.
    @discardableResult
    public mutating func dismiss() -> Bool {
        guard phase != .dismissing else { return false }
        phase = .dismissing
        return true
    }
}
