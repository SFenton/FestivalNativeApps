import OSLog

/// Passive event points for diagnosing natural production activity in Instruments.
package enum ProductionEventSignposts {
    private static let log = OSLog(
        subsystem: "com.sfenton.fst.live-scroll",
        category: .dynamicTracing
    )

    /// Record receipt of one coalesced artwork response.
    package static func artworkReceived() {
        os_signpost(.event, log: log, name: "ArtworkReceived")
    }

    /// Record receipt of one actual publication HTTP response.
    package static func publicationReceived() {
        os_signpost(.event, log: log, name: "PublicationReceived")
    }

    /// Record one decoded publication-change socket notice.
    package static func publicationNotice() {
        os_signpost(.event, log: log, name: "PublicationNotice")
    }

    /// Record the start of a populated Suggestions collection drag.
    package static func suggestionsDragBegan() {
        os_signpost(.event, log: log, name: "SuggestionsDragBegan")
    }

    /// Record release of a populated Suggestions collection drag.
    package static func suggestionsDragEnded() {
        os_signpost(.event, log: log, name: "SuggestionsDragEnded")
    }
}
