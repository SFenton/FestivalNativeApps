import Foundation
import FestivalCore

// MARK: - Platform copy

/// First-run copy comes from the web catalogue, written for touch. On the Mac it says
/// "click" and names the sidebar (HIG Writing: "make sure you describe gestures
/// correctly ("tap", not "click", on iPhone or iPad)").
enum FirstRunCopy {
    /// UIKit's touch-specific wording for slides whose web copy names another chrome layout.
    ///
    /// - Parameters:
    ///   - slideID: Catalogue slide identifier.
    ///   - catalogue: Catalogued copy for the slide.
    /// - Returns: The UIKit wording, or the unmodified catalogue string.
    static func touch(slideID: String, catalogue: String) -> String {
        guard slideID == "playerhistory-sort" else { return catalogue }
        return "Tap Sort to reorder by date, score, accuracy, or season — ascending or descending."
    }

    /// The Mac wording of a slide description.
    ///
    /// - Parameter text: Catalogue text.
    /// - Returns: "Tap"/"tap" as "Click"/"click", and the bottom tabs as the sidebar.
    static func mac(_ text: String) -> String {
        text
            .replacingOccurrences(of: "Use the bottom tabs", with: "Use the sidebar")
            .replacingOccurrences(of: "Tap ", with: "Click ")
            .replacingOccurrences(of: " tap ", with: " click ")
    }
}
