#if os(macOS)
import AppKit
import Foundation
import Testing
import FestivalAppSupport
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Accessibility tree walker

/// One node of a hosted AppKit accessibility tree, in walk order.
struct MacAXNode: CustomStringConvertible {
    let depth: Int
    let role: String
    let subrole: String
    let label: String
    let title: String
    let value: String
    let identifier: String
    let selected: Bool
    let help: String
    /// `isAccessibilityElement`: false for containers and for elements assistive
    /// technologies skip (SwiftUI's `accessibilityHidden`).
    let isElement: Bool
    /// `isAccessibilityEnabled`: false for a disabled control VoiceOver reads as dimmed.
    var isEnabled = true
    /// `accessibilityFrame` in screen coordinates (origin bottom-left, y up): what
    /// VoiceOver outlines and where its cursor lands.
    var frame: CGRect = .zero

    /// The name VoiceOver speaks first: label, else title, else value.
    var spokenName: String { [label, title, value].first { !$0.isEmpty } ?? "" }

    var description: String {
        "\(String(repeating: " ", count: depth))\(role)\(subrole.isEmpty ? "" : "/\(subrole)")"
            + " '\(spokenName)'" + (!value.isEmpty && value != spokenName ? " = '\(value)'" : "")
            + (identifier.isEmpty ? "" : " #\(identifier)") + (selected ? " [selected]" : "")
            + (isEnabled ? "" : " [disabled]") + (isElement ? "" : " (not element)")
    }
}

/// Walk the accessibility tree of a hosted view (accessibility children and AppKit
/// subviews), recording role, names, identifier and selection for each element.
///
/// - Parameters:
///   - root: The hosted view to walk.
///   - navigationOrder: Visit children in `accessibilityChildrenInNavigationOrder`, the
///     order VoiceOver reads (SwiftUI applies `accessibilitySortPriority` there), rather
///     than `accessibilityChildren` order. Raw children keep view order inside a `.contain`
///     container, so an overlay (the Songs section bar) lists after the List it is read
///     before (#388).
/// - Returns: The visited nodes, depth first.
@MainActor
func macAccessibilityTree(_ root: NSView, navigationOrder: Bool = false) -> [MacAXNode] {
    var nodes: [MacAXNode] = []
    var seen = Set<ObjectIdentifier>()
    func read(_ object: NSObject, _ key: String) -> Any? {
        object.responds(to: NSSelectorFromString(key)) ? object.value(forKey: key) : nil
    }
    func string(_ object: NSObject, _ key: String) -> String {
        switch read(object, key) {
        case let text as String: text
        case let attributed as NSAttributedString: attributed.string
        case let number as NSNumber: number.stringValue
        default: ""
        }
    }
    func walk(_ node: Any, depth: Int) {
        guard depth < 90, let object = node as? NSObject,
              seen.insert(ObjectIdentifier(object)).inserted else { return }
        let isElement = (read(object, "isAccessibilityElement") as? Bool) ?? false
        let role = string(object, "accessibilityRole")
        if isElement || !role.isEmpty {
            nodes.append(MacAXNode(
                depth: depth, role: role, subrole: string(object, "accessibilitySubrole"),
                label: string(object, "accessibilityLabel"), title: string(object, "accessibilityTitle"),
                value: string(object, "accessibilityValue"), identifier: string(object, "accessibilityIdentifier"),
                selected: (read(object, "isAccessibilitySelected") as? Bool) ?? false,
                help: string(object, "accessibilityHelp"), isElement: isElement,
                isEnabled: (read(object, "isAccessibilityEnabled") as? Bool) ?? true,
                frame: (read(object, "accessibilityFrame") as? NSValue)?.rectValue ?? .zero
            ))
        }
        let ordered = navigationOrder ? read(object, "accessibilityChildrenInNavigationOrder") as? [Any] : nil
        for child in ordered ?? (read(object, "accessibilityChildren") as? [Any]) ?? [] {
            walk(child, depth: depth + 1)
        }
        if let view = object as? NSView {
            for subview in view.subviews { walk(subview, depth: depth + 1) }
        }
    }
    walk(root, depth: 0)
    return nodes
}

/// A hosted page's elements in VoiceOver's reading order around one AppKit-backed List.
struct MacListReadingOrder {
    /// Elements read before the List (an overlay such as the Songs section bar), in
    /// navigation order.
    let before: [MacAXNode]
    /// The List's on-screen rows' elements, by row index.
    let rows: [MacAXNode]
    /// Elements read after the List, in navigation order.
    let after: [MacAXNode]

    /// Everything VoiceOver reads, in order.
    var all: [MacAXNode] { before + rows + after }
}

/// Read a hosted page in VoiceOver's reading order: the navigation-order tree outside the
/// List, with the List's on-screen rows in row-index order in its place. AppKit reorders
/// recycled row views, so their subview order is not the reading order; an outline reads
/// its rows in index order. Only accessibility elements are kept.
///
/// - Parameters:
///   - host: The hosted page.
///   - table: The List's table (or outline) view.
/// - Returns: The elements before, inside and after the List.
@MainActor
func macListReadingOrder(_ host: NSView, table: NSTableView) -> MacListReadingOrder {
    func exposed(_ nodes: some Sequence<MacAXNode>) -> [MacAXNode] {
        nodes.filter { $0.isElement }
    }
    let tree = macAccessibilityTree(host, navigationOrder: true)
    // The List's scroll area is the one whose first child is the table or outline.
    let start = tree.indices.first { index in
        tree[index].role == "AXScrollArea" && tree.indices.contains(index + 1)
            && ["AXOutline", "AXTable"].contains(tree[index + 1].role)
            && tree[index + 1].depth == tree[index].depth + 1
    } ?? tree.endIndex
    var end = start
    if start < tree.endIndex {
        end = tree[(start + 1)...].firstIndex { $0.depth <= tree[start].depth } ?? tree.endIndex
    }
    let visible = table.rows(in: table.visibleRect)
    let rows = (visible.lowerBound..<visible.upperBound).flatMap { index in
        table.rowView(atRow: index, makeIfNecessary: false).map {
            exposed(macAccessibilityTree($0, navigationOrder: true))
        } ?? []
    }
    return MacListReadingOrder(before: exposed(tree[..<start]), rows: rows, after: exposed(tree[end...]))
}

/// Write a tree dump next to other private captures when `FST_MAC_AX_OUT` names a directory.
func macAccessibilityDump(_ nodes: [MacAXNode], name: String) {
    guard let dir = ProcessInfo.processInfo.environment["FST_MAC_AX_OUT"] else { return }
    let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).txt")
    try? nodes.map(\.description).joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
}

// MARK: - Findings

/// Elements an assistive technology can act on or that convey content: each needs a name.
private let macNamedRoles: Set<String> = [
    "AXButton", "AXImage", "AXCheckBox", "AXPopUpButton", "AXRadioButton", "AXSlider",
    "AXTextField", "AXSearchField", "AXLink", "AXMenuButton", "AXDisclosureTriangle", "AXIncrementor",
]

/// Accessibility-tree problems VoiceOver would hit: an unnamed control or image, and a
/// decorative image that repeats the name of the element right after it (read twice).
func macAccessibilityFindings(_ nodes: [MacAXNode]) -> [String] {
    var findings: [String] = []
    // System scroller parts are named by their role description.
    let scrollerParts: Set<String> = ["AXIncrementArrow", "AXDecrementArrow", "AXIncrementPage", "AXDecrementPage"]
    let elements = nodes.filter { $0.isElement && !scrollerParts.contains($0.subrole) }
    for (index, node) in elements.enumerated() {
        if macNamedRoles.contains(node.role), node.spokenName.trimmingCharacters(in: .whitespaces).isEmpty {
            findings.append("unnamed \(node.role) #\(node.identifier)")
        }
        // Swift Charts names an unlabelled mark by its plotted range ("0 to 1").
        if node.spokenName.range(of: #"^\d+(\.\d+)? to \d+(\.\d+)?$"#, options: .regularExpression) != nil {
            findings.append("chart mark named by its plotted range '\(node.spokenName)' #\(node.identifier)")
        }
        if node.role == "AXImage", index + 1 < elements.count,
           !node.spokenName.isEmpty, elements[index + 1].spokenName == node.spokenName {
            findings.append("image repeats '\(node.spokenName)' (\(elements[index + 1].role))")
        }
    }
    return findings
}
#endif
