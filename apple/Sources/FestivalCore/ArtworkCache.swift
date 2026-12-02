import Foundation

/// Artwork bytes with an explicit memory-origin indicator for presentation.
public struct ArtworkPayload: Sendable {
    public let data: Data
    public let fromMemory: Bool
}

/// Process-lifetime image cache that never persists album art across cold starts.
public actor ArtworkCache {
    private struct Download {
        let token: UUID
        let task: Task<Data, Error>

        /// Create one byte request shared by every concurrent decoded size.
        ///
        /// - Parameters:
        ///   - token: Identity of this in-flight request.
        ///   - task: Ephemeral request that caches its completed bytes.
        init(token: UUID, task: Task<Data, Error>) {
            self.token = token
            self.task = task
        }
    }

    private let transport: any HTTPTransport
    private let images = NSCache<NSURL, NSData>()
    private var retained: [URL: Data] = [:]
    private var retainedRecency: [URL] = []
    private var retainedBytes = 0
    private let retainedByteLimit: Int
    private let retainedEntryLimit = 64
    private var inFlight: [URL: Download] = [:]
    private var generation = 0

    /// Use the same ephemeral transport contract as the JSON client.
    ///
    /// - Parameters:
    ///   - transport: Injectable, disk-cache-free HTTP transport.
    ///   - memoryLimit: Maximum raw-artwork bytes retained within this process.
    public init(
        transport: any HTTPTransport = URLSessionHTTPTransport(),
        memoryLimit: Int = 32_000_000
    ) {
        self.transport = transport
        images.totalCostLimit = max(1, memoryLimit)
        retainedByteLimit = max(1, min(memoryLimit, 16_000_000))
    }

    /// Discard old art when the observed service publication advances.
    public func clearForPublicationChange() {
        generation += 1
        images.removeAllObjects()
        retained.removeAll()
        retainedRecency.removeAll()
        retainedBytes = 0
        for download in inFlight.values {
            download.task.cancel()
        }
        inFlight.removeAll()
    }

    /// Reuse memory first, coalescing concurrent image requests to one download.
    ///
    /// - Parameter url: HTTPS CDN or loopback fixture image URL.
    /// - Returns: Validated image bytes and whether they came from memory.
    /// - Throws: Network, HTTP or artwork validation failures.
    public func load(_ url: URL) async throws -> ArtworkPayload {
        try Task.checkCancellation()
        if let bytes = retained[url] {
            retainedRecency.removeAll { $0 == url }
            retainedRecency.append(url)
            return ArtworkPayload(data: bytes, fromMemory: true)
        }
        if let cached = images.object(forKey: url as NSURL) {
            let bytes = cached as Data
            remember(bytes, for: url)
            return ArtworkPayload(data: bytes, fromMemory: true)
        }
        let observedGeneration = generation
        let download: Download
        if let existing = inFlight[url] {
            download = existing
        } else {
            let transport = self.transport
            let token = UUID()
            let task = Task { [weak self] in
                do {
                    var request = URLRequest(
                        url: url, cachePolicy: .reloadIgnoringLocalCacheData
                    )
                    request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
                    let response = try await transport.send(request)
                    ProductionEventSignposts.artworkReceived()
                    guard response.status == 200 else {
                        throw FestivalAPIError.httpStatus(response.status)
                    }
                    guard response.header("Content-Type")?.lowercased().hasPrefix("image/") == true,
                          !response.data.isEmpty,
                          response.data.count <= 8_000_000 else {
                        throw FestivalAPIError.invalidArtwork
                    }
                    guard let self else { throw CancellationError() }
                    try await self.finishDownload(
                        response.data, url: url, token: token,
                        observedGeneration: observedGeneration
                    )
                    return response.data
                } catch {
                    await self?.discardDownload(url: url, token: token)
                    throw error
                }
            }
            download = Download(token: token, task: task)
            inFlight[url] = download
        }
        let data = try await download.task.value
        guard generation == observedGeneration else { throw CancellationError() }
        try Task.checkCancellation()
        return ArtworkPayload(data: data, fromMemory: false)
    }

    /// Store one completed request only inside its publication generation.
    ///
    /// - Parameters:
    ///   - data: Validated artwork bytes.
    ///   - url: Exact artwork URL.
    ///   - token: Identity of this shared in-flight request.
    ///   - observedGeneration: Publication generation when the request started.
    /// - Throws: Cancellation for a cleared generation or task.
    private func finishDownload(
        _ data: Data, url: URL, token: UUID, observedGeneration: Int
    ) throws {
        guard generation == observedGeneration else { throw CancellationError() }
        try Task.checkCancellation()
        images.setObject(data as NSData, forKey: url as NSURL, cost: data.count)
        remember(data, for: url)
        if inFlight[url]?.token == token {
            inFlight[url] = nil
        }
    }

    /// Forget a failed or cleared request if a newer request did not replace it.
    ///
    /// - Parameters:
    ///   - url: Exact artwork URL.
    ///   - token: Identity of the failed request.
    private func discardDownload(url: URL, token: UUID) {
        if inFlight[url]?.token == token {
            inFlight[url] = nil
        }
    }

    /// Keep recent validated art strongly across backgrounding; NSCache alone may evict it.
    ///
    /// - Parameters:
    ///   - data: Already-validated bytes no larger than one allowed image response.
    ///   - url: Exact CDN or loopback artwork URL.
    private func remember(_ data: Data, for url: URL) {
        if let old = retained.removeValue(forKey: url) {
            retainedBytes -= old.count
            retainedRecency.removeAll { $0 == url }
        }
        guard data.count <= retainedByteLimit else { return }
        retained[url] = data
        retainedBytes += data.count
        retainedRecency.append(url)
        while retained.count > retainedEntryLimit || retainedBytes > retainedByteLimit {
            let oldest = retainedRecency.removeFirst()
            if let evicted = retained.removeValue(forKey: oldest) {
                retainedBytes -= evicted.count
            }
        }
    }
}

extension FestivalAPI {
    /// Resolve service artwork while isolating original fixture images from CDN paths.
    ///
    /// - Parameter raw: Absolute image URL, CDN-relative asset, or local fixture route.
    /// - Returns: Validated image URL; nil only when the song has no artwork.
    /// - Throws: `FestivalAPIError.invalidResource` for unsupported URL schemes.
    public func artworkURL(_ raw: String?) throws -> URL? {
        guard let raw, !raw.isEmpty else { return nil }
        let cdn = URL(string: "https://cdn2.unrealengine.com/")!
        let url: URL?
        if raw.hasPrefix("/__fixture__/") {
            guard ["localhost", "127.0.0.1", "::1"].contains(baseURL.host ?? "") else {
                throw FestivalAPIError.invalidResource
            }
            url = URL(string: raw, relativeTo: baseURL)?.absoluteURL
        } else if raw.contains("://") {
            url = URL(string: raw)
        } else {
            guard !raw.hasPrefix("/"), !raw.contains("..") else {
                throw FestivalAPIError.invalidResource
            }
            url = cdn.appendingPathComponent(raw)
        }
        guard let url,
              url.scheme == "https"
              || (url.scheme == "http" && ["localhost", "127.0.0.1", "::1"].contains(url.host ?? ""))
        else {
            throw FestivalAPIError.invalidResource
        }
        return url
    }
}
