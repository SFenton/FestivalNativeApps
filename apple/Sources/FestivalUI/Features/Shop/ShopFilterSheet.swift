import Foundation
import FestivalCore
import FestivalDesign

/// The Item Shop's New / Available / Leaving Tomorrow filter (issues #19, #376), built from the
/// Songs filter sheet's pieces: the shared ``FestivalModal`` with the system Close, a
/// grouped `Form` of switch rows and the red Reset action. Changes apply as they are
/// made, like ``SongsFilterSheet`` (operator, 2026-09-28: no Cancel/Apply). The switches
/// start on and turning one off hides its group (issue #376), like the Songs Item Shop
/// switches.
///
/// HIG Toggles (iOS, iPadOS): "Use the switch style only in a list row"; HIG Sheets
/// (iOS, iPadOS): "Support swiping vertically to dismiss".
enum ShopFilterSheet {

  /// What a group's switch shows, for VoiceOver.
  ///
  /// - Parameter group: One availability group.
  /// - Returns: A short hint.
  static func hint(_ group: ShopAvailability) -> String {
    switch group {
    case .new: "Show offers new to the Item Shop"
    case .available: "Show offers that are neither new nor leaving tomorrow"
    case .leavingTomorrow: "Show offers leaving the Item Shop tomorrow"
    }
  }
}
