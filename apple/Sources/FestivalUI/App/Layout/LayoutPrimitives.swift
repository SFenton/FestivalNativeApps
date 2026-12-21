import CoreGraphics
#if canImport(UIKit)
import UIKit
#endif
#if canImport(AppKit)
import AppKit
#endif

/// Reading direction, independent of a renderer.
public enum FestivalLayoutDirection: Equatable, Hashable, Sendable {
    case leftToRight, rightToLeft

    #if canImport(UIKit)
    public init(_ direction: UIUserInterfaceLayoutDirection) {
        self = direction == .rightToLeft ? .rightToLeft : .leftToRight
    }

    public var uiDirection: UIUserInterfaceLayoutDirection {
        self == .rightToLeft ? .rightToLeft : .leftToRight
    }
    #endif

    #if canImport(AppKit)
    public init(_ direction: NSUserInterfaceLayoutDirection) {
        self = direction == .rightToLeft ? .rightToLeft : .leftToRight
    }

    public var nsDirection: NSUserInterfaceLayoutDirection {
        self == .rightToLeft ? .rightToLeft : .leftToRight
    }
    #endif
}

/// The two horizontal edges in logical reading order.
public enum FestivalHorizontalEdge: Equatable, Hashable, Sendable {
    case leading, trailing
}

/// One logical edge of a layout.
public enum FestivalEdge: Equatable, Hashable, Sendable {
    case top, bottom, leading, trailing
}

/// A set of logical edges, with horizontal and vertical conveniences.
public struct FestivalEdgeSet: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let top = Self(rawValue: 1 << 0)
    public static let bottom = Self(rawValue: 1 << 1)
    public static let leading = Self(rawValue: 1 << 2)
    public static let trailing = Self(rawValue: 1 << 3)
    public static let all: Self = [.top, .bottom, .leading, .trailing]
    public static let horizontal: Self = [.leading, .trailing]
    public static let vertical: Self = [.top, .bottom]
}

/// The two Cartesian layout axes.
public enum FestivalAxis: Equatable, Hashable, Sendable {
    case horizontal, vertical
}

/// Insets measured in logical layout order, never physical left and right.
public struct FestivalEdgeInsets: Equatable, Hashable, Sendable {
    public var top: CGFloat
    public var leading: CGFloat
    public var bottom: CGFloat
    public var trailing: CGFloat

    public init(top: CGFloat = 0, leading: CGFloat = 0, bottom: CGFloat = 0, trailing: CGFloat = 0) {
        self.top = top
        self.leading = leading
        self.bottom = bottom
        self.trailing = trailing
    }

    public static let zero = Self()

    #if canImport(UIKit)
    public init(_ insets: UIEdgeInsets) {
        self.init(top: insets.top, leading: insets.left, bottom: insets.bottom, trailing: insets.right)
    }

    public init(_ insets: NSDirectionalEdgeInsets) {
        self.init(top: insets.top, leading: insets.leading, bottom: insets.bottom, trailing: insets.trailing)
    }

    public var uiInsets: UIEdgeInsets {
        UIEdgeInsets(top: top, left: leading, bottom: bottom, right: trailing)
    }

    public var directionalInsets: NSDirectionalEdgeInsets {
        NSDirectionalEdgeInsets(top: top, leading: leading, bottom: bottom, trailing: trailing)
    }
    #endif

    #if canImport(AppKit)
    public init(_ insets: NSEdgeInsets) {
        self.init(top: insets.top, leading: insets.left, bottom: insets.bottom, trailing: insets.right)
    }

    public var nsInsets: NSEdgeInsets {
        NSEdgeInsets(top: top, left: leading, bottom: bottom, right: trailing)
    }
    #endif
}

/// The twelve native content size categories, ordered from smallest to largest.
public enum FestivalDynamicTypeSize: Int, Comparable, CaseIterable, Sendable {
    case xSmall, small, medium, large, xLarge, xxLarge, xxxLarge
    case accessibility1, accessibility2, accessibility3, accessibility4, accessibility5

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    public var isAccessibilitySize: Bool { self >= .accessibility1 }

    #if canImport(UIKit)
    public init(_ category: UIContentSizeCategory) {
        switch category {
        case .extraSmall: self = .xSmall
        case .small: self = .small
        case .medium: self = .medium
        case .large: self = .large
        case .extraLarge: self = .xLarge
        case .extraExtraLarge: self = .xxLarge
        case .extraExtraExtraLarge: self = .xxxLarge
        case .accessibilityMedium: self = .accessibility1
        case .accessibilityLarge: self = .accessibility2
        case .accessibilityExtraLarge: self = .accessibility3
        case .accessibilityExtraExtraLarge: self = .accessibility4
        case .accessibilityExtraExtraExtraLarge: self = .accessibility5
        default: self = .large
        }
    }
    #endif
}

/// The normalized scroll target for a Quick Link. `point` preserves measured offsets.
public enum QuickLinkAnchor: Equatable, Hashable, Sendable {
    case top, center, point(x: Double, y: Double)

    public init(x: Double, y: Double) { self = .point(x: x, y: y) }

    public var x: Double {
        switch self {
        case .top: 0.5
        case .center: 0.5
        case let .point(x, _): x
        }
    }

    public var y: Double {
        switch self {
        case .top: 0
        case .center: 0.5
        case let .point(_, y): y
        }
    }
}
