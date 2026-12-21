import CoreGraphics
import Foundation
import FestivalAppSupport
import FestivalCore
import FestivalDesign

// MARK: - Route resolution

/// Maps a notification's destination to the app route the main navigation shows
/// (web `notificationDestination.ts` → `App.tsx` `handleNotificationOpen`).
enum NotificationRoute {
    /// Resolve the route for a tapped row.
    ///
    /// - Parameters:
    ///   - destination: The row's destination; nil for rows that do not navigate.
    ///   - song: Looks a song up in the current catalogue by ID.
    /// - Returns: Song Detail for a song row, Full Rankings for a rank row with an
    ///   instrument, the Leaderboards hub for one without, or nil when the row does not
    ///   navigate or its song cannot be found.
    @MainActor static func resolve(
        _ destination: AppNotificationDestination?,
        song: (String) async throws -> Song?
    ) async -> AppRoute? {
        switch destination {
        case nil:
            return nil
        case let .song(songId, _):
            guard let found = try? await song(songId) else { return nil }
            return .songDetail(found)
        case let .rankings(instrument?, metric):
            return .fullRankings(instrument: instrument, rankBy: metric.rawValue)
        case .rankings(nil, _):
            return .leaderboards
        }
    }
}

// MARK: - Row

/// One notification row, ported from the web's `NotificationRow`
/// (`MobileNotificationsModal.tsx`): a leading media rail, the title, the message with
/// bold runs, colour-coded flag chips (or per-instrument flag lines when the row touched
/// several charts), and the trailing unread dot / chevron column.
///
/// Artwork and icons are decorative (hidden from VoiceOver); the row reads as one element,
/// "title. message", followed by the flag labels so flag meaning never depends on colour.
enum NotificationRow {
    /// Web `UNREAD_DOT_COLOR` (#FACC15).
    static let unreadDot = BrandColor(red: 250 / 255, green: 204 / 255, blue: 21 / 255)

    /// Message runs as one attributed string; emphasized runs are strongly emphasized.
    static func message(_ parts: [NotificationMessagePart]) -> AttributedString {
        parts.reduce(into: AttributedString()) { result, part in
            var run = AttributedString(part.text)
            if part.emphasis { run.inlinePresentationIntent = .stronglyEmphasized }
            result += run
        }
    }

    /// Spoken row: the web's "title. message", then each flag by name.
    ///
    /// - Parameter notification: Row content.
    /// - Returns: VoiceOver label for the combined row.
    static func accessibilityLabel(_ notification: AppNotification) -> String {
        let flags = notification.flagGroups.isEmpty
            ? notification.flags.map(\.label).joined(separator: ", ")
            : notification.flagGroups.map(\.accessibilityLabel).joined(separator: ". ")
        return flags.isEmpty ? notification.accessibilityLabel : "\(notification.accessibilityLabel) \(flags)."
    }
}

/// One flag pill: the web label in white semibold on its `FLAG_COLORS` fill with a
/// translucent white border. Every fill keeps white text above 4.5:1 contrast.
enum NotificationFlagChip {
    /// The inside outline shared by native notification chips.
    static let outlineWidth: CGFloat = 2

    /// Web `FLAG_COLORS` as a renderer-neutral color.
    static func color(_ kind: NotificationFlagKind) -> BrandColor {
        let hex = Self.hex(kind)
        return BrandColor(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }

    /// Web `FLAG_COLORS` as 0xRRGGBB, shared with the UIKit port.
    ///
    /// - Parameter kind: Flag kind.
    /// - Returns: The chip fill.
    nonisolated static func hex(_ kind: NotificationFlagKind) -> UInt32 {
        switch kind {
        case .improvement: 0x4B5563
        case .firstPlay: 0x6D28D9
        case .newHighScore: 0x0F766E
        case .fullCombo: 0x7C2D12
        case .rankUp: 0x1D4ED8
        case .goldStars: 0x92400E
        case .starsUp: 0xBE123C
        case .difficultyUp: 0x047857
        case .progress: 0x4338CA
        }
    }
}

/// Wraps chips onto as many lines as the width needs (web `flex-wrap: wrap`), so larger
/// Dynamic Type sizes stack chips instead of truncating them.
enum NotificationChipFlow {
    /// Greedy line breaking over measured sizes (unit-testable).
    ///
    /// - Parameters:
    ///   - sizes: Ideal chip sizes, in order.
    ///   - width: Available line width.
    ///   - spacing: Gap between chips and between lines.
    /// - Returns: One frame per size; a chip wider than the line gets a line to itself.
    static func arrange(_ sizes: [CGSize], width: CGFloat, spacing: CGFloat) -> [CGRect] {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0
        for size in sizes {
            if x > 0, x + size.width > width {
                x = 0
                y += lineHeight + spacing
                lineHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return frames
    }
}
