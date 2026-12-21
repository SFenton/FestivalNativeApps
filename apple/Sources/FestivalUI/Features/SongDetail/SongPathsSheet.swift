import CoreGraphics
import FestivalCore
import FestivalDesign

/// Native public CHOpt image/text viewer with generation-safe request switching.
///
/// Image and Text load independently, so Side by Side (owner, issue #368: the iPhone
/// Duo inner display, iPad and Mac, presented over the whole window by
/// ``SongPathsPolicy``) shows both at once and switching modes reloads only the form
/// that appears.
enum SongPathsSheet {
    private typealias LoadState = SongPathsLoadState

    private struct RequestKey: Equatable {
        let instrument: Instrument
        let difficulty: PathDifficulty
        let display: PathDisplayMode
        let publicationRevision: Int
        let retryRevision: Int
        /// The form is on screen; an inactive key clears it instead of loading.
        let active: Bool
    }

    /// Whether the Karaoke notice shows now: once per opening, only after every form on
    /// screen has replaced its spinner with its image, table or error (load-transition
    /// R1, issue #649), and never after "Don't show again".
    ///
    /// - Parameters:
    ///   - warnAboutKaraoke: An enabled chart (Karaoke) has no CHOpt path.
    ///   - dismissed: The persistent "Don't show again" choice.
    ///   - alreadyConsidered: The notice already showed this opening.
    ///   - resolved: Forms showing their image, table or error.
    ///   - onScreen: Forms the shown view mode displays.
    /// - Returns: True when the notice should appear now.
    nonisolated static func presentsUnavailableWarning(
        warnAboutKaraoke: Bool, dismissed: Bool, alreadyConsidered: Bool,
        resolved: Set<PathDisplayMode>, onScreen: [PathDisplayMode]
    ) -> Bool {
        warnAboutKaraoke && !dismissed && !alreadyConsidered
            && !onScreen.isEmpty && onScreen.allSatisfy(resolved.contains)
    }

    // MARK: - Folded iPhone Duo variant

    /// Whether the instrument selector shows the instrument's name beside its icon.
    ///
    /// Folded iPhone Duo shows the icon alone (owner, issue #360; HIG Designing for iPhone
    /// Duo: "prefer a symbol wherever one works"); every other pose keeps icon + name.
    ///
    /// - Parameter pose: The window's ``DeviceLayout/Pose``.
    /// - Returns: False only for ``DeviceLayout/Pose/folded``.
    nonisolated static func showsInstrumentName(pose: DeviceLayout.Pose) -> Bool {
        pose != .folded
    }

    /// The sheet's title: "Paths", or "Paths · <instrument>" on folded iPhone Duo, where
    /// the selector shows only the instrument's icon (issue #360).
    ///
    /// - Parameters:
    ///   - instrument: The selected path instrument.
    ///   - pose: The window's ``DeviceLayout/Pose``.
    /// - Returns: The inline navigation title.
    nonisolated static func title(for instrument: Instrument, pose: DeviceLayout.Pose) -> String {
        showsInstrumentName(pose: pose) ? "Paths" : "Paths · \(instrument.label)"
    }

    /// The longest whitespace-separated word of a label (its narrowest unbroken width).
    ///
    /// - Parameter label: Instrument name, e.g. "Pro Drums + Cymbals".
    /// - Returns: The word with the most characters ("Cymbals"), or the label itself.
    nonisolated static func longestWord(in label: String) -> String {
        let words = label.split(separator: " ").map(String.init)
        return words.max { $0.count < $1.count } ?? label
    }

    /// Fade and spinner times for a switch: system **or** in-app Reduce Motion swaps
    /// without fades and keeps only the minimum spinner hold (load-transition R6, #430).
    ///
    /// - Parameters:
    ///   - display: The form loading.
    ///   - systemReduceMotion: The system Reduce Motion setting.
    ///   - appReduceMotion: Settings' in-app Reduce Motion.
    /// - Returns: The switch timing.
    nonisolated static func switchTiming(
        for display: PathDisplayMode, systemReduceMotion: Bool, appReduceMotion: Bool
    ) -> PathSwitchTransition.Timing {
        PathSwitchTransition.timing(for: display, reduceMotion: systemReduceMotion || appReduceMotion)
    }

    /// Fetch the requested image or text; a service failure becomes the error state.
    ///
    /// - Parameters:
    ///   - requested: The selection to load.
    ///   - song: Catalogue item with optional artifact generation ID.
    ///   - session: Process-scoped, publication-aware public client.
    /// - Returns: The image, table or failure to show.
    /// - Throws: `CancellationError` when a newer selection cancels the request.
    @MainActor
    private static func fetch(
        _ requested: RequestKey, song: Song, session: FestivalSession
    ) async throws -> LoadState {
        try await SongPathsLoadState.fetch(
            requested.display, instrument: requested.instrument, difficulty: requested.difficulty, song: song, session: session
        )
    }

    /// What VoiceOver hears once the new content fades in; failures announce themselves.
    ///
    /// - Parameters:
    ///   - content: The content now shown.
    ///   - requested: The selection it belongs to.
    /// - Returns: The announcement, or nil for an error state.
    private static func loadedAnnouncement(_ content: LoadState, for requested: RequestKey) -> String? {
        switch content {
        case .image:
            loadedAnnouncement(instrument: requested.instrument, difficulty: requested.difficulty, activations: nil)
        case let .text(payload):
            loadedAnnouncement(
                instrument: requested.instrument, difficulty: requested.difficulty, activations: payload.rows.count
            )
        case .failed:
            nil
        }
    }

    // MARK: - VoiceOver announcements

    /// Whether a form's switch is announced: only after the user (or a new publication)
    /// switched something, never on the first load, and in Side by Side only by the
    /// table, so one switch is announced once (issue #70).
    ///
    /// - Parameters:
    ///   - display: The form loading.
    ///   - mode: The view mode on screen.
    ///   - afterSwitch: Something has switched since the sheet opened.
    /// - Returns: True when the form announces its loading and loaded states.
    nonisolated static func announcesSwitch(
        of display: PathDisplayMode, in mode: PathViewMode, afterSwitch: Bool
    ) -> Bool {
        afterSwitch && (mode != .sideBySide || display == .text)
    }

    /// What VoiceOver hears when a switch shows the spinner, e.g. "Loading Lead Hard image path".
    ///
    /// - Parameters:
    ///   - instrument: The chart's instrument.
    ///   - difficulty: The chart's difficulty.
    ///   - display: The form loading.
    /// - Returns: The announcement.
    nonisolated static func loadingAnnouncement(
        instrument: Instrument, difficulty: PathDifficulty, display: PathDisplayMode
    ) -> String {
        "Loading \(instrument.label) \(difficulty.label) \(display.label.lowercased()) path"
    }

    /// What VoiceOver hears when the new chart fades in: "Lead Hard path image", or
    /// "Lead Hard path, 2 activations" for the table.
    ///
    /// - Parameters:
    ///   - instrument: The chart's instrument.
    ///   - difficulty: The chart's difficulty.
    ///   - activations: The table's activation count, or nil for the image.
    /// - Returns: The announcement.
    nonisolated static func loadedAnnouncement(
        instrument: Instrument, difficulty: PathDifficulty, activations: Int?
    ) -> String {
        let chart = "\(instrument.label) \(difficulty.label)"
        guard let activations else { return "\(chart) path image" }
        return "\(chart) path, \(activations) \(activations == 1 ? "activation" : "activations")"
    }
}

// MARK: - Activation values layout

/// An activation card's Beat, Time and Score columns: equal-width columns side by side
/// while the widest column's natural width fits its share of the row, else one above the
/// next, so a value never shrinks to keep the columns (#626; inline-or-stacked as
/// `SettingsValueRowLayout`). Subviews keep their order in both arrangements.
enum PathActivationValuesLayout {
    /// Gap between side-by-side columns.
    static let columnSpacing: CGFloat = 12
    /// Gap between stacked values.
    static let stackSpacing: CGFloat = 10

    /// Whether equal columns hold every value at its natural width.
    ///
    /// - Parameters:
    ///   - widths: Each column's natural (unwrapped) width.
    ///   - available: The row's width, or nil when unconstrained.
    /// - Returns: True when the widest column, times the count, plus the gaps, fits.
    static func fitsSideBySide(widths: [CGFloat], available: CGFloat?) -> Bool {
        guard let available, available.isFinite else { return true }
        guard let widest = widths.max() else { return true }
        let count = CGFloat(widths.count)
        return widest * count + columnSpacing * (count - 1) <= available
    }
}
