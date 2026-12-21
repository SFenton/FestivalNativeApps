import Foundation
import FestivalCore
import FestivalDesign

#if os(iOS)
  import UIKit
#endif

extension SongScoreFilterKind {
  /// The action label for all enabled charts.
  var label: String {
    switch self {
    case .missingScores: "Missing Scores"
    case .hasScores: "Has Scores"
    case .missingFCs: "Missing FCs"
    case .hasFCs: "Has FCs"
    }
  }

  /// Speak the same chart-specific score/FC predicate as the source Filter.
  ///
  /// - Parameter chart: Visible solo instrument represented by the native toggle.
  /// - Returns: A concise, unique action label with its chart name.
  func label(for chart: Instrument) -> String {
    switch self {
    case .missingScores: "Missing \(chart.label) Scores"
    case .hasScores: "Has \(chart.label) Scores"
    case .missingFCs: "Missing \(chart.label) FCs"
    case .hasFCs: "Has \(chart.label) FCs"
    }
  }
}
