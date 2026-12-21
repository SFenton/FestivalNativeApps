// MARK: - Chart axis elements

/// What each axis of a chart reads, as plain static text over its tick labels.
///
/// Swift Charts draws tick labels without accessibility elements, so the iPad audit
/// reported one "Potentially inaccessible text" per axis (Rank History on Player and
/// Statistics, Score History on Song Detail; Lane A11Y2's open item, confirmed by the
/// count matching the axes in Lane A11Y3). Each element covers its axis's labels and
/// reads the range they show (HIG VoiceOver: "Make charts and other infographics fully
/// accessible").
struct ChartAxisLabels: Equatable {
    /// The axis left of the plot (value scale).
    var leading: String?
    /// The axis right of the plot (second scale).
    var trailing: String?
    /// The axis below the plot (categories, dates).
    var bottom: String?

    /// "first to last", or the one value when they match.
    static func span(_ first: String?, _ last: String?) -> String {
        let first = first ?? "", last = last ?? ""
        return first == last ? first : "\(first) to \(last)"
    }
}
