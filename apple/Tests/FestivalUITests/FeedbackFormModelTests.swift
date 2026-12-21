import CoreGraphics
import Darwin
import Foundation
import ImageIO
import os
import Testing
import UniformTypeIdentifiers
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Fakes

/// Answers every request with one canned result.
private struct CannedTransport: HTTPTransport {
    let result: Result<HTTPResult, URLError>

    func send(_ request: URLRequest) async throws -> HTTPResult {
        try result.get()
    }
}

/// Answers the POST with `submit`, then each status GET with the next scripted reply
/// (repeating the last one).
private actor ScriptedTransport: HTTPTransport {
    private let submit: HTTPResult
    private var statuses: [Result<HTTPResult, URLError>]
    private(set) var statusReads = 0

    init(submit: HTTPResult, statuses: [Result<HTTPResult, URLError>]) {
        self.submit = submit
        self.statuses = statuses
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        if request.httpMethod == "POST" { return submit }
        statusReads += 1
        let next = statuses.count > 1 ? statuses.removeFirst() : statuses[0]
        return try next.get()
    }
}

private let jobID = "0123456789abcdef0123456789abcdef"

private func accepted(_ id: String = jobID) -> HTTPResult {
    HTTPResult(status: 202, data: Data(#"{"id":"\#(id)","status":"queued"}"#.utf8))
}

private func job(_ status: String, issue: Int? = nil, skipped: Int = 0) -> Result<HTTPResult, URLError> {
    let number = issue.map { #","issueNumber":\#($0)"# } ?? ""
    let media = Array(repeating: #"{"name":"a","kind":"image","outcome":"skipped"}"#, count: skipped)
        .joined(separator: ",")
    return .success(HTTPResult(
        status: 200,
        data: Data(#"{"id":"\#(jobID)","status":"\#(status)"\#(number),"attachments":[\#(media)]}"#.utf8)
    ))
}

/// Never answers until cancelled, so the submitting phase can be observed.
private struct HangingTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> HTTPResult {
        try await Task.sleep(for: .seconds(60))
        throw URLError(.timedOut)
    }
}

/// Holds the upload and never resumes on cancel (noncooperative) until `release()`.
private actor HeldUploadTransport: HTTPUploadTransport {
    private var held: CheckedContinuation<HTTPResult, Error>?
    private var heldProgress: (@Sendable (Double) -> Void)?
    private var released = false
    private(set) var started = false
    private(set) var cancelled = false
    private(set) var uploads = 0
    private(set) var unexpected = 0
    private(set) var bodyURL: URL?
    var isHeld: Bool { held != nil }

    func upload(_ request: URLRequest, fromFile fileURL: URL,
                progress: @escaping @Sendable (Double) -> Void) async throws -> HTTPResult {
        let parts = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        guard request.httpMethod == "POST", parts?.scheme == "http", parts?.host == "127.0.0.1",
              parts?.port == 1, parts?.path == "/api/feedback" else {
            unexpected += 1
            throw URLError(.unsupportedURL)
        }
        uploads += 1
        bodyURL = fileURL
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !released else { continuation.resume(throwing: CancellationError()); return }
                held = continuation
                heldProgress = progress
                started = true
                progress(0.5)
            }
        } onCancel: { Task { await self.noteCancelled() } }
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        unexpected += 1
        throw URLError(.unsupportedURL)
    }

    func fireHeld(_ fraction: Double) { heldProgress?(fraction) }

    func release() {
        released = true
        let continuation = held
        held = nil
        heldProgress = nil
        continuation?.resume(throwing: CancellationError())
    }

    private func noteCancelled() { cancelled = true }
}

@MainActor
private func session(_ transport: any HTTPTransport) -> FestivalSession {
    FestivalSession(factory: {
        try FestivalAPI(baseURL: URL(string: "https://festivalscoretracker.com")!, transport: transport)
    })
}

private func sourceFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-feedback-model-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

/// Raw bytes under `name` (not a readable image or movie).
private func sourceFile(_ name: String, bytes: Int = 16) throws -> URL {
    let url = try sourceFolder().appendingPathComponent(name)
    try Data(repeating: 7, count: bytes).write(to: url)
    return url
}

/// A real 4×4 image, optionally GPS-tagged.
private func sourceImage(_ name: String, type: UTType = .png, gps: Bool = false) throws -> URL {
    let url = try sourceFolder().appendingPathComponent(name)
    let context = try #require(CGContext(
        data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    let image = try #require(context.makeImage())
    let destination = try #require(
        CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)
    )
    let properties: [CFString: Any] = gps
        ? [kCGImagePropertyGPSDictionary: [
            kCGImagePropertyGPSLatitude: 51.5, kCGImagePropertyGPSLatitudeRef: "N",
            kCGImagePropertyGPSLongitude: 0.12, kCGImagePropertyGPSLongitudeRef: "W",
        ]]
        : [:]
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    #expect(CGImageDestinationFinalize(destination))
    return url
}

private func hasGPS(_ url: URL) -> Bool {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
    else { return false }
    return properties[kCGImagePropertyGPSDictionary] != nil
}

@MainActor
/// Generous default wait: `swift test --parallel` can starve the main actor for seconds.
private func validBug(timeout: Duration = .seconds(60)) -> FeedbackFormModel {
    let model = FeedbackFormModel(kind: .bug, pollInterval: .milliseconds(5), pollTimeout: timeout)
    model.title = "[Bug] Crash"
    model.descriptionText = "Boom"
    return model
}

@MainActor
/// Polls `condition` every 10 ms until it holds or 60 s pass (a deadline, not an iteration
/// count, so a busy parallel run cannot end the wait early).
private func waitUntil(_ condition: () -> Bool) async {
    let deadline = ContinuousClock.now.advanced(by: .seconds(60))
    while !condition(), ContinuousClock.now < deadline {
        try? await Task.sleep(for: .milliseconds(10))
    }
}

/// A session that reaches only `transport` and a never-written suite.
@MainActor
private func isolatedSession(_ transport: HeldUploadTransport,
                             factoryCalls: OSAllocatedUnfairLock<Int>) throws -> FestivalSession {
    let suite = try #require(UserDefaults(suiteName: "fst-feedback-life-\(UUID().uuidString)"))
    let client = try FestivalAPI(baseURL: try #require(URL(string: "http://127.0.0.1:1")), transport: transport)
    return FestivalSession(
        factory: { factoryCalls.withLock { $0 += 1 }; return client },
        artwork: ArtworkCache(transport: transport, bulkTransport: transport,
                              networkGate: .open(preferences: suite, notificationCenter: NotificationCenter())),
        artworkSettingsStorage: suite
    )
}

private struct OwnedFeedbackBody {
    let path: String
    let device: dev_t
    let inode: ino_t
}

private func isRegularSingleLink(_ info: stat) -> Bool {
    (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) && info.st_nlink == 1
}

/// Verifies the fake's body and its marker before treating the file as owned.
private func verifiedFeedbackBody(_ url: URL?, marker: String) -> OwnedFeedbackBody? {
    guard let url, url.isFileURL, !url.hasDirectoryPath,
          url.host == nil || url.host == "",
          !url.pathComponents.contains("..") else { return nil }
    let parent = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
    let temporary = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL
    let name = url.lastPathComponent
    let prefix = "fst-feedback-"
    let suffix = ".multipart"
    guard parent.path == temporary.path, name.hasPrefix(prefix), name.hasSuffix(suffix) else { return nil }
    let start = name.index(name.startIndex, offsetBy: prefix.count)
    let end = name.index(name.endIndex, offsetBy: -suffix.count)
    guard start <= end else { return nil }
    let stem = String(name[start..<end])
    guard let uuid = UUID(uuidString: stem), uuid.uuidString == stem else { return nil }

    let path = temporary.appendingPathComponent(name).path
    var before = stat()
    guard path.withCString({ Darwin.lstat($0, &before) }) == 0,
          isRegularSingleLink(before) else { return nil }
    let fd = path.withCString { Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK) }
    guard fd >= 0 else { return nil }
    defer { _ = Darwin.close(fd) }
    var opened = stat()
    guard Darwin.fstat(fd, &opened) == 0, isRegularSingleLink(opened),
          opened.st_dev == before.st_dev, opened.st_ino == before.st_ino,
          opened.st_size > 0, opened.st_size <= 65_536 else { return nil }
    var bytes = [UInt8](repeating: 0, count: Int(opened.st_size))
    var offset = 0
    var interruptions = 0
    while offset < bytes.count {
        let count = bytes.withUnsafeMutableBytes { buffer in
            Darwin.read(fd, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
        }
        if count < 0 && errno == EINTR && interruptions < 16 {
            interruptions += 1
            continue
        }
        guard count > 0 else { return nil }
        offset += count
    }
    guard Data(bytes).range(of: Data(marker.utf8)) != nil else { return nil }
    return OwnedFeedbackBody(path: path, device: opened.st_dev, inode: opened.st_ino)
}

/// Checks absence without interpreting other lookup failures as absence.
private func feedbackBodyAbsent(_ body: OwnedFeedbackBody?) -> Bool {
    guard let body else { return false }
    var info = stat()
    let result = body.path.withCString { Darwin.lstat($0, &info) }
    return result == -1 && errno == ENOENT
}

private enum FeedbackBodyCleanup {
    case ok, statError, changedIdentity, unlinkError
}

/// Removes only the confirmed file if production did not already remove it.
private func cleanOwnedFeedbackBody(_ body: OwnedFeedbackBody?) -> FeedbackBodyCleanup {
    guard let body else { return .ok }
    var info = stat()
    let result = body.path.withCString { Darwin.lstat($0, &info) }
    if result == -1 { return errno == ENOENT ? .ok : .statError }
    guard result == 0, isRegularSingleLink(info),
          info.st_dev == body.device, info.st_ino == body.inode else { return .changedIdentity }
    return body.path.withCString { Darwin.unlink($0) } == 0 ? .ok : .unlinkError
}

/// Polls `condition` until it holds, `limit` passes or the task is cancelled.
@MainActor
private func within(_ limit: Duration = .seconds(5), _ condition: @MainActor () async -> Bool) async -> Bool {
    let deadline = ContinuousClock.now.advanced(by: limit)
    while !Task.isCancelled, ContinuousClock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return await condition()
}

// MARK: - Tests

@Suite("Feedback form model", .serialized)
@MainActor
struct FeedbackFormModelTests {
    @Test("Typing keeps the prefix and marks the form unsaved")
    func draft() {
        let model = FeedbackFormModel(kind: .feature)
        #expect(model.title == "[Feature] ")
        #expect(!model.hasUnsavedInput)
        #expect(!model.canSubmit)
        model.title = "Dark mode"
        #expect(model.title == "[Feature] Dark mode")
        #expect(model.hasUnsavedInput)
        model.descriptionText = "Please"
        model.reproSteps = "ignored"
        model.expectedBehavior = "ignored"
        #expect(model.reproSteps == "ignored")
        #expect(model.expectedBehavior == "ignored")
        #expect(model.canSubmit)
    }

    @Test("A picked file is copied, typed and removable; the original is untouched")
    func importAndRemove() async throws {
        let source = try sourceImage("shot.png")
        defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }
        let model = FeedbackFormModel(kind: .bug)
        await model.importFiles(.success([source]))
        let attachment = try #require(model.attachments.first)
        #expect(attachment.mimeType == "image/png")
        #expect(attachment.byteCount == Int64(try Data(contentsOf: source).count))
        #expect(attachment.fileURL != source)
        #expect(FileManager.default.fileExists(atPath: attachment.fileURL.path))
        #expect(model.hasUnsavedInput)
        #expect(model.importing == 0)

        model.remove(attachment)
        #expect(model.attachments.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: attachment.fileURL.path))
        #expect(FileManager.default.fileExists(atPath: source.path))
    }

    @Test("Documents, a fifth file and importer failures are refused with a reason")
    func refusals() async throws {
        let model = FeedbackFormModel(kind: .bug)
        let text = try sourceFile("notes.txt")
        await model.importFiles(.success([text]))
        #expect(model.attachments.isEmpty)
        #expect(model.attachmentMessage?.contains("notes.txt") == true)

        let broken = try sourceFile("broken.mov")
        await model.importFiles(.success([broken]))
        #expect(model.attachments.isEmpty)
        #expect(model.attachmentMessage == FeedbackAttachmentRejection.unreadable.errorDescription)

        let clips = try (1...(FeedbackLimits.attachments + 1)).map { try sourceImage("shot\($0).png") }
        await model.importFiles(.success(clips))
        #expect(model.attachments.count == FeedbackLimits.attachments)
        #expect(model.attachmentMessage == FeedbackAttachmentRejection.tooMany.errorDescription)

        await model.importFiles(.failure(URLError(.cancelled)))
        #expect(model.attachmentMessage == FeedbackAttachmentRejection.unreadable.errorDescription)

        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("absent-\(UUID()).png")
        await model.importFiles(.success([missing]))
        #expect(model.attachmentMessage == FeedbackAttachmentRejection.unreadable.errorDescription)

        let copies = model.attachments.map(\.fileURL)
        model.discardMedia()
        #expect(model.attachments.isEmpty)
        #expect(copies.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
        for url in [text, broken] + clips {
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
    }

    @Test("Dropped media attaches with the picker's limits and can be removed by ID")
    func dropImport() async throws {
        let model = FeedbackFormModel(kind: .bug)
        let shots = try (1...(FeedbackLimits.attachments + 1)).map { try sourceImage("drop\($0).png") }
        let text = try sourceFile("notes.txt")
        defer {
            for url in shots + [text] {
                try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
            }
        }
        // A drop stages its own copies (FeedbackPickedMedia's file representation).
        let staged = try (shots + [text]).map(FeedbackPickedMedia.stage)

        await model.importDropped([staged[shots.count]])
        #expect(model.attachments.isEmpty)
        #expect(model.attachmentMessage?.contains("notes.txt") == true)
        #expect(!FileManager.default.fileExists(atPath: staged[shots.count].url.path))

        await model.importDropped(Array(staged[..<shots.count]))
        #expect(model.attachments.count == FeedbackLimits.attachments)
        #expect(model.attachmentMessage == FeedbackAttachmentRejection.tooMany.errorDescription)
        #expect(!FileManager.default.fileExists(atPath: staged[shots.count - 1].url.path))
        #expect(model.importing == 0)

        let first = try #require(model.attachments.first)
        model.remove(id: first.id)
        #expect(model.attachments.count == FeedbackLimits.attachments - 1)
        #expect(!FileManager.default.fileExists(atPath: first.fileURL.path))
        #expect(model.attachmentMessage == nil)
        model.remove(id: UUID())
        #expect(model.attachments.count == FeedbackLimits.attachments - 1)
        model.discardMedia()
    }

    @Test("Dropped item providers load from files and data, movies first, skipping text")
    func dropProviders() async throws {
        let shot = try sourceImage("drop-file.png")
        defer { try? FileManager.default.removeItem(at: shot.deletingLastPathComponent()) }
        let fromFile = try #require(NSItemProvider(contentsOf: shot))
        // Photos offers image data rather than a file.
        let fromData = NSItemProvider(
            item: try Data(contentsOf: shot) as NSData, typeIdentifier: UTType.png.identifier
        )
        let text = NSItemProvider(object: "notes" as NSString)
        let both = NSItemProvider()
        both.registerDataRepresentation(for: .png) { $0(Data(), nil); return nil }
        both.registerDataRepresentation(for: .quickTimeMovie) { $0(Data(), nil); return nil }

        #expect(FeedbackPickedMedia.droppableType(of: fromFile)?.conforms(to: .image) == true)
        #expect(FeedbackPickedMedia.droppableType(of: both) == .quickTimeMovie)
        #expect(FeedbackPickedMedia.droppableType(of: text) == nil)

        let staged = await FeedbackPickedMedia.load(from: [text, fromFile, fromData])
        defer { for item in staged { try? FileManager.default.removeItem(at: item.url.deletingLastPathComponent()) } }
        #expect(staged.count == 2)
        for item in staged {
            #expect(item.url.path.hasPrefix(FeedbackPickedMedia.stagingFolder.path))
            #expect(try Data(contentsOf: item.url) == Data(contentsOf: shot))
        }

        let model = FeedbackFormModel(kind: .bug)
        await model.importDropped(staged)
        #expect(model.attachments.count == 2)
        model.discardMedia()
    }

    @Test("A continuous system pick returns its attachment ID and surfaces a refused provider")
    func systemPhotoProvider() async throws {
        let source = try sourceImage("library.png")
        defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }
        let model = FeedbackFormModel(kind: .feature)
        defer { model.discardMedia() }

        let photo = try #require(NSItemProvider(contentsOf: source))
        let id = await model.importPhoto(photo)
        let attachment = try #require(model.attachments.first)
        #expect(id == attachment.id)
        #expect(attachment.fileURL != source)

        let text = NSItemProvider(object: "Not a photo" as NSString)
        #expect(await model.importPhoto(text) == nil)
        #expect(model.attachments.count == 1)
        #expect(model.attachmentMessage == FeedbackAttachmentRejection.unreadable.errorDescription)
        #expect(model.importing == 0)
        model.remove(id: attachment.id)
        #expect(!FileManager.default.fileExists(atPath: attachment.fileURL.path))
    }

    @Test("Photo Library opens beside the form only on regular-width iPad and Duo windows")
    func libraryPlacement() {
        #expect(FeedbackPhotoLibraryPlacement.resolve(isMac: false, windowWidthClass: .regular) == .beside)
        #expect(FeedbackPhotoLibraryPlacement.resolve(isMac: false, windowWidthClass: .compact) == .presented)
        #expect(FeedbackPhotoLibraryPlacement.resolve(isMac: true, windowWidthClass: .regular) == .presented)
        #expect(FeedbackPhotoLibraryPlacement.resolve(isMac: true, windowWidthClass: .compact) == .presented)
    }

    @Test("Library ticks map to attachments both ways")
    func pickerLinks() {
        let diff = FeedbackPickerLinks<String>.changes(from: ["a", "b"], to: ["b", "c", "d", "c"])
        #expect(diff.added == ["c", "d"])
        #expect(diff.removed == ["a"])
        #expect(FeedbackPickerLinks<String>.changes(from: ["a"], to: ["a"]) == ([], []))

        var links = FeedbackPickerLinks<String>()
        let a = UUID(), b = UUID(), c = UUID()
        links.link("a", to: a)
        links.link("b", to: b)
        links.link("c", to: c)
        #expect(links.unlink("a") == a)
        #expect(links.unlink("a") == nil)
        #expect(links.unlink(attachmentID: b) == "b")
        #expect(links.unlink(attachmentID: b) == nil)
        #expect(links.prune(keeping: [c]).isEmpty)
        #expect(links.prune(keeping: []) == ["c"])
        #expect(links.attachmentIDs.isEmpty)
    }

    @Test("An attached photo loses its location; the original keeps it")
    func locationRemoved() async throws {
        let source = try sourceImage("trip.jpg", type: .jpeg, gps: true)
        defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }
        let model = FeedbackFormModel(kind: .bug)
        await model.importFiles(.success([source]))
        let attachment = try #require(model.attachments.first)
        #expect(!hasGPS(attachment.fileURL))
        #expect(hasGPS(source))
        #expect(attachment.byteCount == Int64(try Data(contentsOf: attachment.fileURL).count))
        model.discardMedia()
    }

    @Test("A submit is followed until the issue is filed")
    func submitFiled() async {
        let model = validBug()
        let transport = ScriptedTransport(
            submit: accepted(),
            statuses: [job("queued"), job("processing"), job("submitted", issue: 3, skipped: 1)]
        )
        model.submit(session: session(transport), platform: .ios)
        #expect(model.isSubmitting)
        #expect(model.isBusy)
        #expect(!model.canSubmit)
        await waitUntil { if case .finished = model.phase { true } else { false } }
        #expect(model.phase == .finished(.filed(issueNumber: 3, skipped: 1)))
        #expect(await transport.statusReads == 3)
    }

    @Test("An accepted report shows the filing phase, which closes without losing anything")
    func filingPhase() async {
        let model = validBug()
        model.submit(
            session: session(ScriptedTransport(submit: accepted(), statuses: [job("queued")])),
            platform: .ios
        )
        await waitUntil { model.isFiling }
        #expect(model.isFiling)
        #expect(model.isBusy)
        #expect(!model.isSubmitting)
        #expect(!model.canSubmit)
        model.cancelSubmit()
        #expect(model.isFiling)
        model.discardMedia()
        try? await Task.sleep(for: .milliseconds(30))
        #expect(model.isFiling)
    }

    @Test("A failed job returns to the form with a message")
    func jobFailed() async {
        let model = validBug()
        model.submit(
            session: session(ScriptedTransport(submit: accepted(), statuses: [job("failed")])),
            platform: .ios
        )
        await waitUntil { if case .failed = model.phase { true } else { false } }
        #expect(model.phase == .failed(FeedbackError.filingFailed.errorDescription ?? ""))
        model.acknowledgeFailure()
        #expect(model.canSubmit)
        #expect(model.title == "[Bug] Crash")
    }

    @Test(
        "An outcome the app can't follow reads as received",
        arguments: [
            "no ID", "unknown job", "status reads keep failing", "wait ran out",
        ]
    )
    func received(scenario: String) async {
        let model = validBug(timeout: scenario == "wait ran out" ? .milliseconds(30) : .seconds(60))
        let transport: ScriptedTransport
        switch scenario {
        case "no ID":
            transport = ScriptedTransport(
                submit: HTTPResult(status: 202, data: Data("{}".utf8)), statuses: [job("queued")]
            )
        case "unknown job":
            transport = ScriptedTransport(
                submit: accepted(),
                statuses: [.success(HTTPResult(status: 404, data: Data(#"{"code":"not_found"}"#.utf8)))]
            )
        case "status reads keep failing":
            transport = ScriptedTransport(
                submit: accepted(), statuses: [.failure(URLError(.notConnectedToInternet))]
            )
        default:
            transport = ScriptedTransport(submit: accepted(), statuses: [job("processing")])
        }
        model.submit(session: session(transport), platform: .ios)
        await waitUntil { if case .finished = model.phase { true } else { false } }
        #expect(model.phase == .finished(.received))
        if scenario == "status reads keep failing" {
            #expect(await transport.statusReads == FeedbackFormModel.pollFailureAllowance)
        }
    }

    @Test("One lost status read does not end the wait")
    func transientStatusFailure() async {
        let model = validBug()
        let transport = ScriptedTransport(
            submit: accepted(),
            statuses: [.failure(URLError(.timedOut)), job("submitted", issue: 8)]
        )
        model.submit(session: session(transport), platform: .ios)
        await waitUntil { if case .finished = model.phase { true } else { false } }
        #expect(model.phase == .finished(.filed(issueNumber: 8, skipped: 0)))
    }

    @Test("A refused submit keeps the input and can be acknowledged")
    func submitFails() async {
        let model = validBug()
        let busy = HTTPResult(
            status: 503, data: Data(#"{"error":"x","code":"feedback_busy"}"#.utf8),
            headers: ["Retry-After": "60"]
        )
        model.submit(session: session(CannedTransport(result: .success(busy))), platform: .macos)
        await waitUntil { !model.isSubmitting }
        #expect(model.phase == .failed(FeedbackError.busy.errorDescription ?? ""))
        #expect(model.title == "[Bug] Crash")
        model.acknowledgeFailure()
        #expect(model.phase == .editing)
        #expect(model.canSubmit)
    }

    @Test("Network failures and a broken client read as connection errors")
    func submitNetwork() async {
        let offline = validBug()
        offline.submit(
            session: session(CannedTransport(result: .failure(URLError(.notConnectedToInternet)))),
            platform: .ipados
        )
        await waitUntil { !offline.isSubmitting }
        #expect(offline.phase == .failed(FeedbackError.network.errorDescription ?? ""))

        let broken = validBug()
        broken.submit(
            session: FestivalSession(factory: { throw FestivalAPIError.insecureBaseURL }),
            platform: .ios
        )
        await waitUntil { !broken.isSubmitting }
        #expect(broken.phase == .failed(FeedbackError.network.errorDescription ?? ""))
    }

    @Test("Stop Sending returns to editing and a late reply is ignored")
    func cancelSubmit() async {
        let model = validBug()
        model.submit(session: session(HangingTransport()), platform: .iphoneDuo)
        #expect(model.isSubmitting)
        #expect(!model.acceptsMedia)
        model.cancelSubmit()
        #expect(model.phase == .editing)
        #expect(model.acceptsMedia)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(model.phase == .editing)
        #expect(model.hasUnsavedInput)
    }

    @Test("An invalid draft does not submit")
    func invalidDoesNotSubmit() {
        let model = FeedbackFormModel(kind: .bug)
        model.submit(session: session(HangingTransport()), platform: .ios)
        #expect(model.phase == .editing)
    }

    @Test("Client info names the OS version and device")
    func clientInfo() {
        #expect(FeedbackFormModel.osVersion.hasPrefix("macOS ") || FeedbackFormModel.osVersion.contains("OS "))
        #expect(FeedbackFormModel.clientInfo.hasPrefix(FeedbackFormModel.osVersion + "; "))
    }

    @Test("Closing the sheet purges every staged copy")
    func purge() async throws {
        let source = try sourceImage("shot.png")
        defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }
        let other = FeedbackFormModel(kind: .bug)
        defer { other.discardMedia() }
        await other.importFiles(.success([source]))
        let retained = try #require(other.attachments.first?.fileURL)
        try await FeedbackPickedMedia.$stagingScope.withValue(UUID()) {
            let model = FeedbackFormModel(kind: .bug)
            await model.importFiles(.success([source, source]))
            try #require(model.attachments.count == 2)
            FeedbackFormModel.purgeStagedMedia()
            for copy in model.attachments { #expect(!FileManager.default.fileExists(atPath: copy.fileURL.path)) }
            #expect(!FileManager.default.fileExists(atPath: FeedbackPickedMedia.stagingFolder.path))
        }
        #expect(FileManager.default.fileExists(atPath: retained.path))
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["stop", "dismiss"])
    func heldUploadReleasesForm(exit: String) async throws {
        let fake = HeldUploadTransport()
        let factoryCalls = OSAllocatedUnfairLock(initialState: 0)
        var session: FestivalSession? = try isolatedSession(fake, factoryCalls: factoryCalls)
        weak var weakSession = session
        var model: FeedbackFormModel? = validBug()
        let marker = "held-upload-\(exit)-\(UUID().uuidString)"
        model?.descriptionText = marker
        weak var weakModel = model
        var ownedBody: OwnedFeedbackBody?
        defer {
            let cleanup = cleanOwnedFeedbackBody(ownedBody)
            #expect(cleanup == .ok)
        }
        #expect(factoryCalls.withLock { $0 } == 0)
        // From submit to release(): no `try`, `#require` or early return.
        if let session { model?.submit(session: session, platform: .macos) }
        session = nil
        #expect(await within { await fake.started })
        let progressObserved = await within { model?.phase == .submitting(0.5) }
        #expect(progressObserved)
        if exit == "stop" {
            model?.cancelSubmit()
            let returnedToEditing = model?.phase == .editing
            let acceptsMedia = model?.acceptsMedia == true
            #expect(returnedToEditing)
            #expect(acceptsMedia)
        } else {
            model?.discardMedia()
        }
        #expect(await within { await fake.cancelled })
        #expect(await fake.isHeld)
        ownedBody = verifiedFeedbackBody(await fake.bodyURL, marker: marker)
        let bodyVerified = ownedBody != nil
        #expect(bodyVerified)
        model = nil
        let modelReleasedWhileHeld = await within { weakModel == nil }
        #expect(modelReleasedWhileHeld)
        #expect(await fake.isHeld)
        await fake.fireHeld(0.9)
        let modelStillReleased = weakModel == nil
        #expect(modelStillReleased)
        await fake.release()
        let sessionReleased = await within { weakSession == nil }
        #expect(sessionReleased)
        let modelReleasedAfterUpload = await within { weakModel == nil }
        #expect(modelReleasedAfterUpload)
        let bodyAbsent = await within { feedbackBodyAbsent(ownedBody) }
        #expect(bodyAbsent)
        #expect(await fake.uploads == 1)
        #expect(await fake.unexpected == 0)
        #expect(factoryCalls.withLock { $0 } == 1)
    }
}

// MARK: - Sent notice and its presentation order (issue #565)

@Suite("Feedback sent alert")
struct FeedbackSentPresentationTests {
    @Test("The sent alert names the issue, the skipped attachments or the received state")
    func noticeCopy() {
        let filed = FeedbackSentNotice(kind: .bug, outcome: .filed(issueNumber: 1, skipped: 0))
        #expect(filed.title == "Report Sent")
        #expect(filed.message == "Thank you! It was filed as issue #1.")
        let skippedOne = FeedbackSentNotice(kind: .feature, outcome: .filed(issueNumber: 7, skipped: 1))
        #expect(skippedOne.title == "Request Sent")
        #expect(skippedOne.message == "Thank you! It was filed as issue #7. 1 attachment couldn't be included.")
        let skippedTwo = FeedbackSentNotice(kind: .bug, outcome: .filed(issueNumber: nil, skipped: 2))
        #expect(skippedTwo.message == "Thank you! It has been filed. 2 attachments couldn't be included.")
        let received = FeedbackSentNotice(kind: .bug, outcome: .received)
        #expect(received.message == "Thank you! It was received and will be filed shortly.")
    }

    @Test("The alert waits for the sheet to go, then Done returns focus to the form's row")
    func alertFollowsDismissal() {
        var presentation = FeedbackSentPresentation()
        let notice = FeedbackSentNotice(kind: .feature, outcome: .received)
        presentation.formFinished(notice)
        // Never stacked on the closing sheet.
        #expect(presentation.shown == nil)
        #expect(presentation.pending == notice)
        presentation.formDismissed()
        #expect(presentation.shown == notice)
        #expect(presentation.pending == nil)
        #expect(presentation.acknowledge() == .feature)
        #expect(presentation.shown == nil)
        // A second Done (the binding's setter after the button) does nothing.
        #expect(presentation.acknowledge() == nil)
    }

    @Test("A form closed without sending shows no alert")
    func cancelShowsNothing() {
        var presentation = FeedbackSentPresentation()
        presentation.formDismissed()
        #expect(presentation.shown == nil)
        #expect(presentation.acknowledge() == nil)
    }
}
