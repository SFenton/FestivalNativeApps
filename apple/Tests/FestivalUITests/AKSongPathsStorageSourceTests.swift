import Foundation
import Testing

// MARK: - Paths preference domain guard

/// Checks the Paths sources without reading or writing any preference domain.
@Test("Paths reads and writes only the model's preference domain")
func pathsStorageUsesModelPreferences() throws {
    let sources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/FestivalUI/Mac/AppKit/Features/SongDetail")
    let forbidden = ["UserDefaults.standard", "UserDefaults("]
    let filenames = ["AKSongPathsController.swift", "AKSongDetailRoutes.swift"]
    var offenders: [String] = []

    for filename in filenames {
        let text = try String(contentsOf: sources.appendingPathComponent(filename), encoding: .utf8)
        for (index, line) in text.components(separatedBy: "\n").enumerated() {
            if forbidden.contains(where: { line.contains($0) }) {
                offenders.append("\(filename):\(index + 1)")
            }
        }
        #expect(text.contains("context.model.preferences"), "\(filename) must use model preferences")
    }
    #expect(offenders.isEmpty, "Paths must not use a global or independent defaults domain: \(offenders)")
}
