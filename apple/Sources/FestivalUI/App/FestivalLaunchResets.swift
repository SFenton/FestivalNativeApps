import Foundation
import FestivalAppSupport
import FestivalCore

// MARK: - UI-test launch resets

/// Debug launch resets UI tests ask for (`FST_UI_TEST_RESET_*`), applied before the
/// first window by both the AppKit and UIKit apps, so visual fixture runs are
/// isolated without changing production or other app settings.
public enum FestivalLaunchResets {
    /// Clears the settings each requested reset names. Debug builds only.
    public static func applyIfRequested() {
        #if DEBUG
        applyIfRequested(environment: ProcessInfo.processInfo.environment, defaults: .standard)
        #endif
    }

    #if DEBUG
    /// Applies only the requested fixture resets to one preferences domain.
    /// - Parameters:
    ///   - environment: Debug launch flags and fixture origin.
    ///   - defaults: The preferences domain used by this launch.
    static func applyIfRequested(environment: [String: String], defaults: UserDefaults) {
        #if os(macOS) && FST_PERF_MAC_DRIVER
        guard let root = try? FestivalProbeIsolation.root(
            environment: environment, home: NSHomeDirectory()
        ), root.path == NSHomeDirectory() else { return }
        #endif
        if environment["FST_UI_TEST_RESET_FIRST_RUN"] == "1" {
            FirstRunSeenStore(defaults: defaults).resetAll()
        }
        if environment["FST_UI_TEST_RESET_PAGE_PREFERENCES"] == "1" {
            PagePreferenceStore(defaults: defaults).resetAll()
        }
        if environment["FST_UI_TEST_RESET_VISUALS"] == "1" {
            for key in [
                "fst.accessibility.reduceMotion",
                "fst.accessibility.disableAnimatedArtwork",
                "fst.accessibility.lessTransparency",
                "fst.accessibility.moreContrast",
            ] {
                defaults.removeObject(forKey: key)
            }
        }
        if environment["FST_UI_TEST_RESET_SONG_CARDS"] == "1" {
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
                defaults.removeObject(forKey: key)
            }
            if environment["FST_UI_TEST_CORRUPT_SCORE_FILTER"] == "1",
               SettingsFixtureTools.isEnabled(environment: environment) {
                defaults.register(defaults: [SongPlayerScoreFilter.storageKey: Data([0])])
            }
        }
        if environment["FST_UI_TEST_RESET_PATH_WARNING"] == "1" {
            defaults.removeObject(forKey: "fst.settings.pathUnavailableWarningDismissed")
        }
    }
    #endif

    /// Sanitizes page preferences synchronously before either app creates its first window.
    public static func primePagePreferences() {
        PagePreferenceStore().primeAtLaunch(visibleInstruments: visibleInstruments())
    }

    /// The Settings-visible instrument set shared by launch priming and First Run demos.
    ///
    /// - Parameter defaults: The preference domain owning the chart switches.
    /// - Returns: Instruments whose `fst.settings.show*` toggle is enabled.
    public static func visibleInstruments(in defaults: UserDefaults = .standard) -> Set<Instrument> {
        let toggles: [(Instrument, String)] = [
            (.lead, "fst.settings.showLead"), (.bass, "fst.settings.showBass"),
            (.drums, "fst.settings.showDrums"), (.vocals, "fst.settings.showVocals"),
            (.proLead, "fst.settings.showProLead"), (.proBass, "fst.settings.showProBass"),
            (.karaoke, "fst.settings.showKaraoke"),
            (.proCymbals, "fst.settings.showProCymbals"),
            (.proDrums, "fst.settings.showProDrums"),
        ]
        return Set(toggles.compactMap { instrument, key in
            let stored = defaults.object(forKey: key)
            return stored == nil || defaults.bool(forKey: key) ? instrument : nil
        })
    }
}
