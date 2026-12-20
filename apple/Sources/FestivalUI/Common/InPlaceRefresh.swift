import SwiftUI
import FestivalCore

// MARK: - In-place refresh animation

extension InPlaceRefreshMotion {
    /// Uses the shared 280 ms smooth layout motion unless the reader suppresses animation.
    static func swiftUIAnimation(
        reduceMotion: Bool, stillBackground: Bool, keepFades: Bool, fadeInEnabled: Bool
    ) -> Animation? {
        let motion = resolve(reason: .backgroundSync, hasLoadedContent: true, reduceMotion: reduceMotion,
                             stillBackground: stillBackground, keepFades: keepFades, fadeInEnabled: fadeInEnabled)
        return motion.animatesDifferences ? .smooth(duration: motion.layoutDuration) : nil
    }

}

/// Marks a task as a background refresh so existing load methods retain mounted content.
enum InPlaceRefreshTask {
    @TaskLocal static var isBackground = false

    /// Runs an existing load method without replacing coherent rendered content.
    nonisolated(nonsending) static func run(_ work: nonisolated(nonsending) () async -> Void) async {
        await $isBackground.withValue(true, operation: work)
    }
}
