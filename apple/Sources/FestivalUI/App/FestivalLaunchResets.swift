import Foundation
import FestivalCore

// MARK: - UI-test launch resets

/// Debug launch resets UI tests ask for (`FST_UI_TEST_RESET_*`), applied before the
/// first window by both the SwiftUI app and the UIKit port, so visual fixture runs are
/// isolated without changing production or other app settings.
public enum FestivalLaunchResets {
    /// Clears the settings each requested reset names. Debug builds only.
    public static func applyIfRequested() {
        #if DEBUG
        if ProcessInfo.processInfo.environment["FST_UI_TEST_RESET_FIRST_RUN"] == "1" {
            FirstRunSeenStore().resetAll()
        }
        if ProcessInfo.processInfo.environment["FST_UI_TEST_RESET_PAGE_PREFERENCES"] == "1" {
            PagePreferenceStore().resetAll()
        }
        if ProcessInfo.processInfo.environment["FST_UI_TEST_RESET_VISUALS"] == "1" {
            resetVisuals(in: .standard)
        }
        if let raw = ProcessInfo.processInfo.environment["FST_DEBUG_CARD_OPACITY"],
           let opacity = Double(raw) {
            UserDefaults.standard.set(
                CardBackgroundOpacity.normalized(opacity),
                forKey: CardBackgroundOpacity.storageKey
            )
        }
        if ProcessInfo.processInfo.environment["FST_UI_TEST_RESET_SONG_CARDS"] == "1" {
            for key in [
                "fst.settings.showInstrumentIcons",
                "fst.settings.filterInvalidScores",
                "fst.settings.leeway",
                "fst.settings.showLead",
                "fst.settings.showBass",
                "fst.settings.showDrums",
                "fst.settings.showVocals",
                "fst.settings.showProLead",
                "fst.settings.showProBass",
                "fst.settings.showKaraoke",
                "fst.settings.showProCymbals",
                "fst.settings.showProDrums",
                "fst.settings.metadataScore",
                "fst.settings.metadataPercentage",
                "fst.settings.metadataPercentile",
                "fst.settings.metadataSeason",
                "fst.settings.metadataIntensity",
                "fst.settings.metadataDifficulty",
                "fst.settings.metadataStars",
                "fst.settings.metadataLastPlayed",
            ] {
                UserDefaults.standard.removeObject(forKey: key)
            }
            if ProcessInfo.processInfo.environment["FST_UI_TEST_CORRUPT_SCORE_FILTER"] == "1",
               SettingsFixtureTools.isEnabled() {
                UserDefaults.standard.register(defaults: [SongPlayerScoreFilter.storageKey: Data([0])])
            }
        }
        if ProcessInfo.processInfo.environment["FST_UI_TEST_RESET_PATH_WARNING"] == "1" {
            UserDefaults.standard.removeObject(
                forKey: "fst.settings.pathUnavailableWarningDismissed"
            )
        }
        #endif
    }

    /// Clears just the visual launch-test preferences in the supplied defaults domain.
    ///
    /// - Parameter store: The defaults domain to clear.
    static func resetVisuals(in store: UserDefaults) {
        for key in [
            "fst.accessibility.reduceMotion",
            "fst.accessibility.disableAnimatedArtwork",
            "fst.accessibility.lessTransparency",
            "fst.accessibility.moreContrast",
            CardBackgroundOpacity.storageKey,
        ] {
            store.removeObject(forKey: key)
        }
    }

    /// Sanitizes page preferences synchronously before either app creates its first window.
    public static func primePagePreferences() {
        PagePreferenceStore().primeAtLaunch(visibleInstruments: visibleInstruments())
    }

    /// The Settings-visible instrument set shared by launch priming and First Run demos.
    ///
    /// - Returns: Instruments whose `fst.settings.show*` toggle is enabled.
    public static func visibleInstruments() -> Set<Instrument> {
        let toggles: [(Instrument, String)] = [
            (.lead, "fst.settings.showLead"), (.bass, "fst.settings.showBass"),
            (.drums, "fst.settings.showDrums"), (.vocals, "fst.settings.showVocals"),
            (.proLead, "fst.settings.showProLead"), (.proBass, "fst.settings.showProBass"),
            (.karaoke, "fst.settings.showKaraoke"),
            (.proCymbals, "fst.settings.showProCymbals"),
            (.proDrums, "fst.settings.showProDrums"),
        ]
        return Set(toggles.compactMap { instrument, key in
            let stored = UserDefaults.standard.object(forKey: key)
            return stored == nil || UserDefaults.standard.bool(forKey: key) ? instrument : nil
        })
    }
}
