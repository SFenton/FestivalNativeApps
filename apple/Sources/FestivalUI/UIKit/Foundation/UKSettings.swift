#if os(iOS)
import FestivalCore
import Foundation

// MARK: - Settings reads

/// `@AppStorage` for UIKit: the app's settings live in `UserDefaults.standard` under the
/// same keys the SwiftUI screens declare (``SettingsRegistry``). Reads go through here;
/// a view that must follow a change observes ``didChange`` (one notification per
/// `UserDefaults` write, coalesced by the caller).
@MainActor
enum UKSettings {
    /// Posted (on the main queue) whenever `UserDefaults.standard` changes.
    static let didChange = UserDefaults.didChangeNotification

    /// A Boolean setting read the way `@AppStorage` does: `UserDefaults.bool(forKey:)` once a
    /// value exists, so a launch argument (`-key YES`, stored as a string) counts, else `fallback`.
    ///
    /// - Parameters:
    ///   - key: The `fst.*` key.
    ///   - fallback: The value when nothing is stored.
    /// - Returns: The stored or default value.
    static func bool(_ key: String, default fallback: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) == nil ? fallback : UserDefaults.standard.bool(forKey: key)
    }

    /// Whether future Album Art Sync writes are enabled.
    static var syncAlbumArt: Bool {
        bool(ArtworkSettingsKey.syncEnabled.rawValue, default: true)
    }

    /// The effective order of a song row's score fields, including its primary field.
    static func songRowMetadataOrder() -> [MetadataField] {
        MetadataField.songRowOrder(
            independent: bool("fst.settings.enableVisualOrder", default: false),
            saved: UserDefaults.standard.string(forKey: "fst.settings.songRowVisualOrder") ?? ""
        )
    }

    /// Chart instruments Settings shows, as `FestivalRootView.visibleInstruments`.
    ///
    /// - Returns: The instruments whose `fst.settings.show*` toggle is on.
    static func visibleInstruments() -> Set<Instrument> {
        let toggles: [(Instrument, String)] = [
            (.lead, "fst.settings.showLead"), (.bass, "fst.settings.showBass"),
            (.drums, "fst.settings.showDrums"), (.vocals, "fst.settings.showVocals"),
            (.proLead, "fst.settings.showProLead"), (.proBass, "fst.settings.showProBass"),
            (.karaoke, "fst.settings.showKaraoke"), (.proCymbals, "fst.settings.showProCymbals"),
            (.proDrums, "fst.settings.showProDrums"),
        ]
        return Set(toggles.filter { bool($0.1, default: true) }.map(\.0))
    }
}
#endif
