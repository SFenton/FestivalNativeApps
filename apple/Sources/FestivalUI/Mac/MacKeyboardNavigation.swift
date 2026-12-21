import Foundation
import Observation
import FestivalAppSupport

// MARK: - Keyboard rows

/// One row a Mac list page offers to arrow-key navigation (HIG Focus and selection:
/// "highlight items in lists and collections"; Keyboards: "holding an arrow key moves
/// the selection by the smallest app-defined unit of distance until released").
///
/// Pages declare their rows from their data, not from the rows on screen: a lazy
/// `List`/`LazyVStack` only builds visible rows, and ↓ must reach the next one anyway.
/// Built on every platform so shared pages compile unchanged; only the Mac uses it.
struct MacKeyRow: Equatable {
    /// What Return (or a split's selection) does with the row.
    enum Action: Equatable {
        /// Show a route: the detail column's selection in a split, else a push.
        case route(AppRoute)
        /// Open an outside link (an Item Shop card without an in-app page).
        case url(URL)
    }

    /// Unique within the page; also the row's scroll identity (`.id`).
    let id: String
    /// Return's action.
    let action: Action
    /// A lazily built container holding the row (a Leaderboards card), scrolled to
    /// first when the row has not been built yet.
    var container: String?

    /// The row's route, or nil for an outside link.
    var route: AppRoute? {
        if case let .route(route) = action { return route }
        return nil
    }
}

/// One page-declared run of rows (a whole list, one card or one Rivals section).
struct MacKeyRowGroup: Equatable {
    /// Position among the page's groups (ties keep registration order).
    var order: Int
    /// Columns of a grid group (Item Shop artwork grid); 1 for a list.
    var columns: Int = 1
    /// Rows in display order.
    var rows: [MacKeyRow]
}

/// An arrow-key or Home/End movement.
enum MacKeyMove: Equatable {
    case up, down, left, right, first, last
}

// MARK: - Policy

/// Pure arrow-key rules shared by every Mac list page.
enum MacKeyboardPolicy {
    /// The row a key moves to.
    ///
    /// ↑/↓ step one row (one grid row in a grid group, the nearest last item when the
    /// next grid row is short) and cross into the neighbouring group; ←/→ step one item
    /// and only act inside grids. With nothing highlighted ↓, → and Home go to the first
    /// row, ↑ and End to the last.
    ///
    /// - Parameters:
    ///   - current: The highlighted (or selected) row id, if any.
    ///   - move: The key.
    ///   - groups: The page's groups in display order.
    /// - Returns: The target row, or nil when the key does nothing (the edge of the
    ///   list, ←/→ in a list), so the key can pass on.
    static func target(from current: String?, move: MacKeyMove, in groups: [MacKeyRowGroup]) -> MacKeyRow? {
        var flat: [(row: MacKeyRow, group: Int, start: Int, end: Int, columns: Int)] = []
        for (index, group) in groups.enumerated() where !group.rows.isEmpty {
            let start = flat.count
            let end = start + group.rows.count
            for row in group.rows {
                flat.append((row, index, start, end, max(1, group.columns)))
            }
        }
        guard !flat.isEmpty else { return nil }
        let last = flat.count - 1
        guard let current, let at = flat.firstIndex(where: { $0.row.id == current }) else {
            switch move {
            case .down, .right, .first: return flat[0].row
            case .up, .last: return flat[last].row
            case .left: return nil
            }
        }
        let entry = flat[at]
        let target: Int?
        switch move {
        case .first: target = 0
        case .last: target = last
        case .left: target = entry.columns > 1 && at > 0 ? at - 1 : nil
        case .right: target = entry.columns > 1 && at < last ? at + 1 : nil
        case .down:
            let step = at + entry.columns
            if step < entry.end {
                target = step
            } else {
                // A short last grid row: land on its last item rather than skip it.
                let row = (at - entry.start) / entry.columns
                let lastRow = (entry.end - 1 - entry.start) / entry.columns
                target = row < lastRow ? entry.end - 1 : (entry.end <= last ? entry.end : nil)
            }
        case .up:
            let step = at - entry.columns
            target = step >= entry.start ? step : (entry.start > 0 ? entry.start - 1 : nil)
        }
        guard let target, target != at else { return nil }
        return flat[target].row
    }

    /// Columns of an adaptive grid (`GridItem(.adaptive(minimum:))`) at a width.
    ///
    /// - Parameters:
    ///   - width: Grid width in points.
    ///   - minimum: The adaptive item minimum.
    ///   - spacing: Spacing between items.
    /// - Returns: At least 1.
    static func adaptiveColumns(width: CGFloat, minimum: CGFloat, spacing: CGFloat) -> Int {
        guard width > 0, minimum > 0 else { return 1 }
        return max(1, Int(((width + spacing) / (minimum + spacing)).rounded(.down)))
    }
}

#if os(macOS)

// MARK: - Navigator

/// One Mac column's keyboard-navigable rows, highlight and focus (owned by
/// ``MacKeyboardNavigation``; pages reach it through the environment).
@MainActor @Observable
final class MacKeyboardNavigator {
    /// Registered groups by registration token (observation-ignored: rows never redraw).
    @ObservationIgnored private var groups: [UUID: (serial: Int, group: MacKeyRowGroup)] = [:]
    @ObservationIgnored private var nextSerial = 0
    /// Rows currently built on screen (scroll straight to them).
    @ObservationIgnored private(set) var builtRows: Set<String> = []
    /// Whether any row is registered (the column is focusable only then).
    private(set) var hasRows = false
    /// The keyboard highlight outside a split.
    var highlight: String?
    /// Whether the column has keyboard focus (accent highlight; gray otherwise).
    var hasFocus = false
    /// Incremented to ask the column to take keyboard focus (a row was clicked).
    private(set) var focusRequest = 0
    /// The row to scroll to, and a serial that changes on every request.
    private(set) var scrollTarget: (row: MacKeyRow, serial: Int)?

    /// Groups in display order.
    var orderedGroups: [MacKeyRowGroup] {
        groups.values.sorted { ($0.group.order, $0.serial) < ($1.group.order, $1.serial) }.map(\.group)
    }

    /// Add or replace a group.
    ///
    /// - Parameters:
    ///   - group: The rows.
    ///   - token: The registering view's token.
    func set(_ group: MacKeyRowGroup, token: UUID) {
        let serial = groups[token]?.serial ?? { nextSerial += 1; return nextSerial }()
        groups[token] = (serial, group)
        let any = groups.values.contains { !$0.group.rows.isEmpty }
        if any != hasRows { hasRows = any }
    }

    /// Remove a group whose view left the screen.
    ///
    /// - Parameter token: The registering view's token.
    func remove(token: UUID) {
        groups[token] = nil
        let any = groups.values.contains { !$0.group.rows.isEmpty }
        if any != hasRows { hasRows = any }
    }

    /// The first row showing a route.
    ///
    /// - Parameter route: A detail route.
    /// - Returns: Its row, if registered.
    func row(for route: AppRoute) -> MacKeyRow? {
        for group in orderedGroups {
            if let row = group.rows.first(where: { $0.route == route }) { return row }
        }
        return nil
    }

    /// A row by id.
    ///
    /// - Parameter id: Row id.
    /// - Returns: The row, if registered.
    func row(id: String) -> MacKeyRow? {
        for group in orderedGroups {
            if let row = group.rows.first(where: { $0.id == id }) { return row }
        }
        return nil
    }

    /// Record that a row was built or torn down.
    ///
    /// - Parameters:
    ///   - id: Row id.
    ///   - built: Whether it is on screen.
    func report(_ id: String, built: Bool) {
        if built { builtRows.insert(id) } else { builtRows.remove(id) }
    }

    /// Ask the column to scroll a row into view.
    ///
    /// - Parameter row: The row.
    func scroll(to row: MacKeyRow) {
        scrollTarget = (row, (scrollTarget?.serial ?? 0) + 1)
    }

    /// Ask the column to take keyboard focus.
    func requestFocus() {
        focusRequest += 1
    }
}
#endif
