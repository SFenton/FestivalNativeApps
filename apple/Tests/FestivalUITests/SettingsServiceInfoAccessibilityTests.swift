#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI
import FestivalDesign

/// A scrape subphase with no progress: the bar has no known total (web
/// `settings-progress-indeterminate`).
func serviceInfoIndeterminateSnapshot() throws -> SettingsServiceInfoModel.Phase {
    let body = try JSONDecoder().decode(ServiceInfo.self, from: Data("""
    {"lastCompletedUpdate":{"publishedAt":"2026-01-01T12:00:00Z"},
     "currentUpdate":{"status":"updating","startedAt":null,"phase":"Scraping",
      "subOperation":null,"phaseId":"scrape.leaderboards","subphaseId":"deep_scraping"},
     "workerStatus":{"status":"online"},"nextScheduledUpdateAt":null}
    """.utf8))
    return .loaded(
        ServiceInfoSnapshot(info: body, freezeReasonHeader: nil),
        ServiceProgressReducer.reduce(nil, body).display
    )
}
#endif
