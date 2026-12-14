import Foundation
import OSLog

/// A public-response cache scoped to the lifetime of this process.
public actor SessionResponseCache {
    private struct Key: Hashable {
        let endpoint: String
        let resource: String
        let publicationId: Int
    }

    /// A response tagged with the publication against which it was loaded.
    public struct Entry: Sendable, Equatable {
        public let data: Data
        public let publicationId: Int
        public let etag: String?

        /// Creates a publication-tagged in-memory response.
        ///
        /// - Parameters:
        ///   - data: Wire payload, without expanding or persisting it.
        ///   - publicationId: Published generation that produced the payload.
        ///   - etag: Optional server entity tag for safe revalidation.
        public init(data: Data, publicationId: Int, etag: String?) {
            self.data = data
            self.publicationId = publicationId
            self.etag = etag
        }
    }

    private static let log = Logger(
        subsystem: "com.sfenton.festivalscoretracker", category: "response-cache"
    )
    private var entries: [Key: Entry] = [:]
    private var entryRecency: [Key] = []
    private var entryBytes = 0
    private var pathImages: [Key: Entry] = [:]
    private var pathImageRecency: [Key] = []
    private var pathImageBytes = 0
    private let jsonByteLimit: Int
    private let jsonEntryLimit: Int
    private let pathImageByteLimit: Int
    private let pathImageEntryLimit: Int

    /// Creates an empty process-lifetime cache.
    public init() {
        jsonByteLimit = 32_000_000
        jsonEntryLimit = 128
        pathImageByteLimit = 32_000_000
        pathImageEntryLimit = 16
    }

    /// Set small deterministic budgets for eviction and invalid-input tests.
    ///
    /// - Parameters:
    ///   - jsonByteLimit: Positive maximum total verified JSON bytes.
    ///   - jsonEntryLimit: Positive maximum separately keyed verified JSON pages.
    ///   - pathImageByteLimit: Positive maximum response-proven path PNG bytes.
    ///   - pathImageEntryLimit: Positive maximum distinct verified path images.
    /// - Throws: `FestivalAPIError.invalidResource` for nonpositive limits.
    init(
        jsonByteLimit: Int, jsonEntryLimit: Int,
        pathImageByteLimit: Int = 32_000_000, pathImageEntryLimit: Int = 16
    ) throws {
        guard jsonByteLimit > 0, jsonEntryLimit > 0,
              pathImageByteLimit > 0, pathImageEntryLimit > 0 else {
            throw FestivalAPIError.invalidResource
        }
        self.jsonByteLimit = jsonByteLimit
        self.jsonEntryLimit = jsonEntryLimit
        self.pathImageByteLimit = pathImageByteLimit
        self.pathImageEntryLimit = pathImageEntryLimit
    }

    /// Looks up a response only when it belongs to the current publication.
    ///
    /// - Parameters:
    ///   - resource: Stable endpoint identifier.
    ///   - publicationId: Currently published generation.
    /// - Returns: Cached response, or nil if missing/stale.
    public func entry(
        for resource: String, endpoint: String, publicationId: Int
    ) -> Entry? {
        let key = Key(endpoint: endpoint, resource: resource, publicationId: publicationId)
        if let image = pathImages[key] {
            pathImageRecency.removeAll { $0 == key }
            pathImageRecency.append(key)
            return image
        }
        guard let entry = entries[key] else { return nil }
        entryRecency.removeAll { $0 == key }
        entryRecency.append(key)
        return entry
    }

    /// Replaces a cached response for the given public endpoint.
    ///
    /// - Parameters:
    ///   - entry: Newly fetched public response.
    ///   - resource: Stable endpoint identifier.
    public func store(_ entry: Entry, endpoint: String, for resource: String) -> Bool {
        let key = Key(endpoint: endpoint, resource: resource, publicationId: entry.publicationId)
        if let previous = entries.removeValue(forKey: key) {
            entryBytes -= previous.data.count
            entryRecency.removeAll { $0 == key }
        }
        guard entry.data.count <= jsonByteLimit else {
            Self.log.warning("Verified JSON response exceeds in-process cache limit")
            return false
        }
        entries[key] = entry
        entryBytes += entry.data.count
        entryRecency.append(key)
        while entries.count > jsonEntryLimit || entryBytes > jsonByteLimit {
            let oldest = entryRecency.removeFirst()
            if let evicted = entries.removeValue(forKey: oldest) {
                entryBytes -= evicted.data.count
            }
        }
        return true
    }

    /// Refuse an obsolete public response at the actor boundary before mutation.
    ///
    /// - Parameters:
    ///   - entry: Verified response whose request is still active.
    ///   - resource: Canonical resource URL.
    /// - Throws: `CancellationError` if its originating read was canceled.
    func storeIfActive(_ entry: Entry, endpoint: String, for resource: String) throws {
        try Task.checkCancellation()
        _ = store(entry, endpoint: endpoint, for: resource)
    }

    /// Retain publication-proven path images under a separate bounded LRU.
    ///
    /// - Parameters:
    ///   - entry: Path PNG bytes and source-proven publication/ETag.
    ///   - resource: Canonical path image URL including its artifact generation.
    /// - Returns: False if this single image cannot fit the configured byte budget.
    @discardableResult
    func storePathImage(_ entry: Entry, endpoint: String, for resource: String) -> Bool {
        let key = Key(endpoint: endpoint, resource: resource, publicationId: entry.publicationId)
        if let previous = pathImages.removeValue(forKey: key) {
            pathImageBytes -= previous.data.count
            pathImageRecency.removeAll { $0 == key }
        }
        guard entry.data.count <= pathImageByteLimit else {
            Self.log.warning("Path image exceeds in-process cache limit")
            return false
        }
        pathImages[key] = entry
        pathImageBytes += entry.data.count
        pathImageRecency.append(key)
        while pathImages.count > pathImageEntryLimit
            || pathImageBytes > pathImageByteLimit {
            let oldest = pathImageRecency.removeFirst()
            if let evicted = pathImages.removeValue(forKey: oldest) {
                pathImageBytes -= evicted.data.count
            }
        }
        return true
    }

    /// Apply the same cancellation boundary to larger, bounded path images.
    ///
    /// - Parameters:
    ///   - entry: Image response with verified generation and ETag.
    ///   - resource: Exact image URL and artifact revision.
    /// - Throws: `CancellationError` if this image no longer belongs to the active task.
    func storePathImageIfActive(_ entry: Entry, endpoint: String, for resource: String) throws {
        try Task.checkCancellation()
        _ = storePathImage(entry, endpoint: endpoint, for: resource)
    }

    /// Roll back only matching bytes if the caller was canceled after an actor hop.
    ///
    /// - Parameters:
    ///   - entry: Just-stored response to remove, not another newer response.
    ///   - resource: Scoped URL of the interrupted read.
    func removeVerifiedIfMatching(_ entry: Entry, endpoint: String, for resource: String) {
        let key = Key(endpoint: endpoint, resource: resource, publicationId: entry.publicationId)
        if entries[key] == entry {
            entries.removeValue(forKey: key)
            entryRecency.removeAll { $0 == key }
            entryBytes -= entry.data.count
        }
        if pathImages[key] == entry {
            pathImages.removeValue(forKey: key)
            pathImageRecency.removeAll { $0 == key }
            pathImageBytes -= entry.data.count
        }
    }

    /// Purge personal or selected-account responses as soon as that identity is deselected.
    ///
    /// - Parameter fragment: Percent-safe account or band identifier in canonical URLs.
    public func removeResources(containing fragment: String) {
        guard !fragment.isEmpty else { return }
        for key in Array(entries.keys) where key.resource.contains(fragment) {
            if let removed = entries.removeValue(forKey: key) { entryBytes -= removed.data.count }
            entryRecency.removeAll { $0 == key }
        }
        for key in Array(pathImages.keys) where key.resource.contains(fragment) {
            if let removed = pathImages.removeValue(forKey: key) {
                pathImageBytes -= removed.data.count
            }
            pathImageRecency.removeAll { $0 == key }
        }
    }

    /// Discards all payloads when a different publication becomes current.
    public func removeAll() {
        entries.removeAll()
        entryRecency.removeAll()
        entryBytes = 0
        pathImages.removeAll()
        pathImageRecency.removeAll()
        pathImageBytes = 0
    }
}
