#if os(macOS)
import AppKit
import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Fixture

/// The controller's picker opens a system panel. Seed its real model from local files only;
/// native views, AX and actions below are still observed through the actual controller.
@MainActor
private func akFeedbackModel(_ controller: AKSettingsFeedbackController) throws -> FeedbackFormModel {
    try #require(Mirror(reflecting: controller).children.first { $0.label == "model" }?.value as? FeedbackFormModel)
}

/// Uses the real import and scrubbing path without opening Photos, Finder or the network.
@MainActor
private func akFeedbackImages(_ count: Int) throws -> [URL] {
    try #require(count >= 0)
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-ak-feedback-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return try (0..<count).map { index in
        let url = folder.appendingPathComponent("photo-\(index + 1).png")
        let context = try #require(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        let image = try #require(context.makeImage())
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        try #require(CGImageDestinationFinalize(destination))
        return url
    }
}

/// A readable, clean, one-frame movie; no Photos permission or external fixture is needed.
@MainActor
private func akFeedbackMovie(in folder: URL) async throws -> URL {
    let url = folder.appendingPathComponent("recording.mov")
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64,
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64,
    ])
    writer.add(input)
    try #require(writer.startWriting())
    writer.startSession(atSourceTime: .zero)
    try await akJourneyAwait { input.isReadyForMoreMediaData }
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &buffer)
    let pixels = try #require(buffer)
    try #require(adaptor.append(pixels, withPresentationTime: .zero))
    input.markAsFinished()
    await writer.finishWriting()
    try #require(writer.status == .completed)
    return url
}

/// The fixture never sends outside this process; upload progress and acceptance are gated.
private actor AKFeedbackEquivalenceTransport: HTTPUploadTransport {
    enum Event: Hashable { case started, cancelled, statusRead }

    private let job = "0123456789abcdef0123456789abcdef"
    private var upload: CheckedContinuation<HTTPResult, Error>?
    private var progress: (@Sendable (Double) -> Void)?
    private var cancelled = false
    private var statusReads = 0
    private var events: Set<Event> = []
    private var waiters: [Event: [CheckedContinuation<Void, Never>]] = [:]

    func started() -> Bool { upload != nil }
    func wasCancelled() -> Bool { cancelled }
    func reads() -> Int { statusReads }

    func wait(_ event: Event) async {
        if events.contains(event) { return }
        await withCheckedContinuation { waiters[event, default: []].append($0) }
    }

    private func record(_ event: Event) {
        events.insert(event)
        for waiter in waiters.removeValue(forKey: event) ?? [] { waiter.resume() }
    }

    func advance(_ fraction: Double) { progress?(fraction) }

    func accept() {
        let continuation = upload
        upload = nil
        progress = nil
        continuation?.resume(returning: HTTPResult(status: 202, data: Data(#"{"id":"0123456789abcdef0123456789abcdef","status":"queued"}"#.utf8)))
    }

    func cancelUpload() {
        cancelled = true
        let continuation = upload
        upload = nil
        progress = nil
        record(.cancelled)
        continuation?.resume(throwing: CancellationError())
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard request.httpMethod == "GET", request.url?.path == "/api/feedback/\(job)" else {
            throw URLError(.unsupportedURL)
        }
        statusReads += 1
        record(.statusRead)
        return HTTPResult(status: 200, data: Data(#"{"id":"0123456789abcdef0123456789abcdef","status":"processing","attachments":[]}"#.utf8))
    }

    func upload(_ request: URLRequest, fromFile fileURL: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> HTTPResult {
        guard request.httpMethod == "POST", request.url?.path == "/api/feedback",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: { $0.lowercased().hasPrefix("x-fst-selected-") }) != true,
              let data = try? Data(contentsOf: fileURL), !data.isEmpty else { throw URLError(.unsupportedURL) }
        self.progress = progress
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                upload = continuation
                record(.started)
            }
        } onCancel: {
            Task { await self.cancelUpload() }
        }
    }
}

@MainActor
private func akFeedbackContext(_ transport: AKFeedbackEquivalenceTransport? = nil) async throws -> AKContext {
    let session: FestivalSession
    if let transport {
        let origin = try await RivalsMockService.shared.baseURL()
        let client = try FestivalAPI(baseURL: origin, transport: transport)
        session = FestivalSession(factory: { client })
    } else {
        session = try await akJourneySession()
    }
    return AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil,
                     section: .settings, surface: .settingsWindow)
}

@MainActor
private func akFeedbackView(_ id: String, _ controller: AKSettingsFeedbackController) -> NSView? {
    AKSettingsControls.find("fst.settings.feedback.\(id)", in: controller.view)
}

@MainActor
private func akFeedbackFill(_ controller: AKSettingsFeedbackController) throws {
    let title = try #require(akFeedbackView("field.title", controller) as? NSTextField)
    title.stringValue = "[\(controller.title == "Report an Issue" ? "Bug" : "Feature")] Fixture"
    controller.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: title))
    let description = try #require(akFeedbackView("field.description", controller) as? NSTextView)
    description.string = "A local fixture description."
    controller.textDidChange(Notification(name: NSText.didChangeNotification, object: description))
}

@MainActor
private func akFeedbackSubmit(_ controller: AKSettingsFeedbackController) throws {
    let button = try #require(akFeedbackView("submit", controller) as? NSButton)
    try akJourneyPress(button)
}

@MainActor
private func akFeedbackAttach(_ controller: AKSettingsFeedbackController, from files: [URL]) async throws -> [FeedbackAttachment] {
    let model = try akFeedbackModel(controller)
    await model.importFiles(.success(files))
    try #require(model.attachments.count == files.count)
    try await akJourneyAwait {
        model.attachments.allSatisfy { akFeedbackView("attachment.\($0.id)", controller) != nil }
    }
    return model.attachments
}

@MainActor
private func akFeedbackAttachmentNodes(_ controller: AKSettingsFeedbackController) -> [AKJourneyAXNode] {
    akJourneyAX(controller.view, includeSubviews: false).filter { $0.id.hasPrefix("fst.settings.feedback.attachment.") && $0.isElement }
}

@MainActor
private func akFeedbackStatus(_ controller: AKSettingsFeedbackController) throws -> (NSProgressIndicator, NSTextField, NSTextField, NSProgressIndicator, NSButton) {
    let spinner = try #require(akFeedbackView("sending.spinner", controller) as? NSProgressIndicator)
    let title = try #require(akFeedbackView("sending.title", controller) as? NSTextField)
    let subtitle = try #require(title.superview?.subviews.compactMap { $0 as? NSTextField }.first { $0 !== title })
    let progress = try #require(akFeedbackView("sending.progress", controller) as? NSProgressIndicator)
    let stop = try #require(akFeedbackView("sending.stop", controller) as? NSButton)
    return (spinner, title, subtitle, progress, stop)
}

/// The scroll that owns the title field is the form scroller, not a field's own text scroller.
@MainActor
private func akFeedbackFormScroll(_ controller: AKSettingsFeedbackController) throws -> NSScrollView {
    let title = try #require(akFeedbackView("field.title", controller))
    var parent = title.superview
    var scroll: NSScrollView?
    while let view = parent {
        if let found = view as? NSScrollView { scroll = found; break }
        parent = view.superview
    }
    return try #require(scroll, "Feedback title is not in a native form scroller")
}

@MainActor
private func akFeedbackClean(_ files: [URL], model: FeedbackFormModel) {
    model.discardMedia()
    if let folder = files.first?.deletingLastPathComponent() { try? FileManager.default.removeItem(at: folder) }
}

// MARK: - Native AppKit feedback

@Suite(.serialized)
@MainActor
struct AKFeedbackEquivalenceTests {
    /// A prefix is editable content, not a substitute for a reachable Title label.
    @Test(arguments: [FeedbackKind.bug, .feature])
    func nativeTitleEditorPrecedesDescription(kind: FeedbackKind) async throws {
        let controller = AKSettingsFeedbackController(context: try await akFeedbackContext(), kind: kind) { _ in }
        let window = akJourneyWindow(controller)
        defer { window.close() }
        let fields = akJourneyReachableAX(controller.view).filter { $0.id.hasPrefix("fst.settings.feedback.field.") }
        #expect(fields.prefix(2).map(\.name) == ["Title", "Description"])
        let titles = fields.filter { $0.id == "fst.settings.feedback.field.title" }
        try #require(titles.count == 1)
        #expect(titles[0].role == "AXTextField" && titles[0].value == kind.titlePrefix)
    }

    /// The real attachment rows read thumbnail then remove, in file order. Removing by AX
    /// changes only the selected attachment and leaves the other native rows in order.
    @Test func akFeedbackAttachmentsReadInNativeOrderAndRemoveByAX() async throws {
        let controller = AKSettingsFeedbackController(context: try await akFeedbackContext(), kind: .bug) { _ in }
        let window = akJourneyWindow(controller)
        let model = try akFeedbackModel(controller)
        let files = try akFeedbackImages(4)
        defer { akFeedbackClean(files, model: model); window.close() }
        let movie = try await akFeedbackMovie(in: try #require(files.first).deletingLastPathComponent())
        let attachments = try await akFeedbackAttach(controller, from: Array(files.prefix(3)) + [movie])
        let expected = attachments.flatMap { ["fst.settings.feedback.attachment.\($0.id)", "fst.settings.feedback.attachment.\($0.id).remove"] }
        let nodes = akFeedbackAttachmentNodes(controller)
        #expect(nodes.map(\.id) == expected)
        #expect(nodes.allSatisfy { $0.role == "AXButton" && $0.enabled })
        for (index, attachment) in attachments.enumerated() {
            let openID = "fst.settings.feedback.attachment.\(attachment.id)"
            let removeID = "\(openID).remove"
            let openIndex = try #require(nodes.firstIndex { $0.id == openID })
            let removeIndex = try #require(nodes.firstIndex { $0.id == removeID })
            #expect(nodes.filter { $0.id == openID }.count == 1 && nodes.filter { $0.id == removeID }.count == 1)
            #expect(openIndex < removeIndex)
            let openNode = nodes[openIndex], removeNode = nodes[removeIndex]
            let kind = index == 3 ? "Video" : "Photo"
            let size = ByteCountFormatter.string(fromByteCount: attachment.byteCount, countStyle: .file)
            let label = "\(kind) \(index + 1), \(attachment.filename), \(size)"
            #expect(openNode.name == label)
            #expect(openNode.name == attachment.accessibilityLabel(position: index + 1))
            #expect(removeNode.name == "Remove \(attachment.filename)" && removeNode.enabled)
            let open = try #require(akFeedbackView("attachment.\(attachment.id)", controller) as? NSButton)
            let remove = try #require(akFeedbackView("attachment.\(attachment.id).remove", controller))
            #expect(open.accessibilityLabel() == label)
            #expect(open.accessibilityHelp() == "Opens in the default app")
            #expect(openNode.name == open.accessibilityLabel() && removeNode.name == remove.accessibilityLabel())
            let parent = open.superview
            let removeParent = remove.superview
            #expect(parent === removeParent)
        }
        let movieAttachment = try #require(attachments.last)
        #expect(movieAttachment.isVideo && movieAttachment.filename == "recording.mov")
        let second = try #require(attachments.dropFirst().first)
        let removed = try #require(akFeedbackView("attachment.\(second.id).remove", controller) as? AKSettingsAction)
        #expect(removed.accessibilityPerformPress())
        try await akJourneyAwait { model.attachments.count == 3 && akFeedbackAttachmentNodes(controller).count == 6 }
        #expect(model.attachments.map(\.id) == attachments.filter { $0.id != second.id }.map(\.id))
        #expect(!FileManager.default.fileExists(atPath: second.fileURL.path))
        #expect(FileManager.default.fileExists(atPath: movieAttachment.fileURL.path))
        let removedIDs = ["fst.settings.feedback.attachment.\(second.id)", "fst.settings.feedback.attachment.\(second.id).remove"]
        let remaining = akFeedbackAttachmentNodes(controller)
        #expect(remaining.map(\.id) == expected.filter { !removedIDs.contains($0) })
        for (index, attachment) in model.attachments.enumerated() {
            let kind = attachment.isVideo ? "Video" : "Photo"
            let size = ByteCountFormatter.string(fromByteCount: attachment.byteCount, countStyle: .file)
            let label = "\(kind) \(index + 1), \(attachment.filename), \(size)"
            let node = try #require(remaining.first { $0.id == "fst.settings.feedback.attachment.\(attachment.id)" })
            #expect(node.name == label)
            #expect(node.role == "AXButton" && node.enabled)
            #expect(akFeedbackView("attachment.\(attachment.id)", controller)?.accessibilityHelp() == "Opens in the default app")
        }
    }

    /// Four native attachment actions remain in AX even when the form's vertical scroller
    /// has to overflow; the neighbouring actions do not overlap or vanish.
    @Test func akFeedbackOverflowingAttachmentActionsRemainReachable() async throws {
        let controller = AKSettingsFeedbackController(context: try await akFeedbackContext(), kind: .bug) { _ in }
        let window = akJourneyWindow(controller, size: CGSize(width: 620, height: 380))
        let model = try akFeedbackModel(controller)
        let files = try akFeedbackImages(4)
        defer { akFeedbackClean(files, model: model); window.close() }
        let attachments = try await akFeedbackAttach(controller, from: files)
        let root = controller.view
        let scroll = try akFeedbackFormScroll(controller)
        let document = try #require(scroll.documentView)
        root.layoutSubtreeIfNeeded()
        scroll.layoutSubtreeIfNeeded()
        document.layoutSubtreeIfNeeded()
        #expect(document.frame.height > scroll.contentView.bounds.height)
        #expect(scroll.hasVerticalScroller && !scroll.hasHorizontalScroller)
        #expect(akFeedbackAttachmentNodes(controller).count == 8)
        let lastAttachment = try #require(attachments.last)
        let last = try #require(akFeedbackView("attachment.\(lastAttachment.id)", controller))
        let lastFrame = last.convert(last.bounds, to: document)
        #expect(lastFrame.minY >= scroll.contentView.documentVisibleRect.maxY - 1)
        var previous: CGRect?
        for attachment in attachments {
            let open = try #require(akFeedbackView("attachment.\(attachment.id)", controller))
            let remove = try #require(akFeedbackView("attachment.\(attachment.id).remove", controller))
            let openFrame = open.convert(open.bounds, to: root)
            let removeFrame = remove.convert(remove.bounds, to: root)
            #expect(openFrame.width > 0 && openFrame.height >= AKSettingsControls.minimumTarget)
            #expect(removeFrame.width > 0 && removeFrame.height >= AKSettingsControls.minimumTarget)
            #expect(openFrame.maxX <= removeFrame.minX + 1)
            if let previous { #expect(openFrame.maxY <= previous.minY + 1) }
            previous = openFrame
        }
        scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, document.frame.maxY - scroll.contentView.bounds.height)))
        scroll.reflectScrolledClipView(scroll.contentView)
        scroll.layoutSubtreeIfNeeded()
        let scrolledFrame = last.convert(last.bounds, to: document)
        #expect(scroll.contentView.documentVisibleRect.intersects(scrolledFrame))
        #expect(akFeedbackAttachmentNodes(controller).count == 8)
    }

    /// The real upload hides the whole attachment region and disables Submit; Stop cancels
    /// through accessibility and restores the same native controls and draft.
    @Test(.timeLimit(.minutes(1)), arguments: [FeedbackKind.bug, .feature])
    func akFeedbackUploadProgressAndAccessibleStopRestoreTheForm(kind: FeedbackKind) async throws {
        let transport = AKFeedbackEquivalenceTransport()
        let controller = AKSettingsFeedbackController(context: try await akFeedbackContext(transport), kind: kind) { _ in }
        let window = akJourneyWindow(controller)
        let model = try akFeedbackModel(controller)
        let files = try akFeedbackImages(4)
        defer { akFeedbackClean(files, model: model); window.close() }
        let attachments = try await akFeedbackAttach(controller, from: files)
        try akFeedbackFill(controller)
        try akFeedbackSubmit(controller)
        try await akJourneyAwait { akFeedbackView("sending.title", controller) != nil }
        let status = try akFeedbackStatus(controller)
        let spinner = status.0, title = status.1, progress = status.3, stop = status.4
        try await akJourneyAwait { !spinner.isHiddenOrHasHiddenAncestor }
        #expect(spinner.accessibilityLabel() == (kind == .bug ? "Sending your issue" : "Sending your request"))
        #expect(spinner.style == .spinning && spinner.isIndeterminate)
        #expect(title.stringValue == "Uploading Media")
        #expect(!progress.isHiddenOrHasHiddenAncestor && !progress.isIndeterminate)
        #expect(!stop.isHiddenOrHasHiddenAncestor && stop.isEnabled)
        #expect(stop.accessibilityLabel() == "Stop Sending" && stop.accessibilityRole() == .button)
        #expect(stop.bounds.height >= AKSettingsControls.minimumTarget && stop.bounds.width >= AKSettingsControls.minimumTarget)
        #expect(akFeedbackView("submit", controller)?.accessibilityIdentifier() == "fst.settings.feedback.submit")
        #expect((akFeedbackView("submit", controller) as? NSButton)?.isEnabled == false)
        for attachment in attachments {
            let open = try #require(akFeedbackView("attachment.\(attachment.id)", controller))
            let remove = try #require(akFeedbackView("attachment.\(attachment.id).remove", controller))
            #expect(open.isHiddenOrHasHiddenAncestor && remove.isHiddenOrHasHiddenAncestor)
        }
        #expect(akFeedbackAttachmentNodes(controller).isEmpty)
        try await akJourneyAwait { !title.isHiddenOrHasHiddenAncestor }
        await transport.wait(.started)
        #expect(await transport.started())
        await transport.advance(0.4)
        try await akJourneyAwait { progress.doubleValue == 40 }
        #expect(progress.minValue == 0 && progress.maxValue == 100)
        let nodes = akJourneyAX(controller.view, includeSubviews: false).filter { $0.id.hasPrefix("fst.settings.feedback.sending.") && $0.isElement }
        let spinnerIndex = try #require(nodes.firstIndex { $0.id == "fst.settings.feedback.sending.spinner" })
        let titleIndex = try #require(nodes.firstIndex { $0.id == "fst.settings.feedback.sending.title" })
        let progressIndex = try #require(nodes.firstIndex { $0.id == "fst.settings.feedback.sending.progress" })
        let stopIndex = try #require(nodes.firstIndex { $0.id == "fst.settings.feedback.sending.stop" })
        #expect(spinnerIndex < titleIndex && titleIndex < progressIndex && progressIndex < stopIndex)
        #expect(nodes[spinnerIndex].role == "AXProgressIndicator")
        #expect(nodes[titleIndex].role == "AXHeading")
        #expect(title.accessibilityRoleDescription() == "heading")
        #expect(nodes[progressIndex].role == "AXProgressIndicator")
        #expect(nodes[stopIndex].role == "AXButton" && nodes[stopIndex].name == "Stop Sending" && nodes[stopIndex].enabled)
        let spokenProgress = try #require(progress.accessibilityValue())
        #expect(spokenProgress.doubleValue == 40 || spokenProgress.doubleValue == 0.4)
        #expect(nodes[progressIndex].value == spokenProgress.stringValue)
        try akJourneyPress(stop)
        try await akJourneyAwait { !akFeedbackAttachmentNodes(controller).isEmpty && (akFeedbackView("submit", controller) as? NSButton)?.isEnabled == true }
        #expect(model.attachments.map(\.id) == attachments.map(\.id))
        #expect(model.descriptionText == "A local fixture description.")
        await transport.wait(.cancelled)
        #expect(await transport.wasCancelled())
    }

    /// No-media filing appears from Submit; the form is out of AX and the native status
    /// names the filing stage, without upload progress or Stop.
    @Test(arguments: [FeedbackKind.bug, .feature])
    func akFeedbackFilingWithoutMediaKeepsNativeAXAndNarrowText(kind: FeedbackKind) async throws {
        let transport = AKFeedbackEquivalenceTransport()
        let controller = AKSettingsFeedbackController(context: try await akFeedbackContext(transport), kind: kind) { _ in }
        let window = akJourneyWindow(controller, size: CGSize(width: 220, height: 680))
        let model = try akFeedbackModel(controller)
        defer { model.discardMedia(); window.close() }
        try akFeedbackFill(controller)
        try akFeedbackSubmit(controller)
        let status = try akFeedbackStatus(controller)
        let spinner = status.0, title = status.1, subtitle = status.2, progress = status.3, stop = status.4
        try await akJourneyAwait { !title.isHiddenOrHasHiddenAncestor }
        #expect(title.stringValue == (kind == .bug ? "Filing Issue" : "Filing Request"))
        #expect(subtitle.stringValue == "We\u{2019}re filing your \(kind == .bug ? "issue" : "request"). Please wait while we upload it.")
        #expect(spinner.accessibilityLabel() == (kind == .bug ? "Sending your issue" : "Sending your request"))
        #expect(!spinner.isHiddenOrHasHiddenAncestor && progress.isHiddenOrHasHiddenAncestor && stop.isHiddenOrHasHiddenAncestor)
        #expect(akFeedbackView("field.title", controller)?.isHiddenOrHasHiddenAncestor == true)
        let nodes = akJourneyAX(controller.view, includeSubviews: false)
        let spinnerIndex = try #require(nodes.firstIndex { $0.id == "fst.settings.feedback.sending.spinner" && $0.isElement })
        let titleIndex = try #require(nodes.firstIndex { $0.id == "fst.settings.feedback.sending.title" && $0.isElement })
        let subtitleIndex = try #require(nodes.firstIndex { $0.name == subtitle.stringValue && $0.isElement })
        #expect(spinnerIndex < titleIndex && titleIndex < subtitleIndex)
        #expect(nodes[spinnerIndex].role == "AXProgressIndicator" && nodes[titleIndex].role == "AXHeading")
        #expect(nodes[subtitleIndex].role == "AXStaticText")
        #expect(!nodes.contains { $0.isElement && ($0.id == "fst.settings.feedback.sending.stop" || $0.id == "fst.settings.feedback.sending.progress") })
        #expect(subtitle.maximumNumberOfLines == 0)
        #expect(subtitle.lineBreakMode == .byWordWrapping)
        let normal = subtitle.convert(subtitle.bounds, to: controller.view)
        let normalLineHeight = try #require(subtitle.font?.boundingRectForFont.height)
        #expect(normal.minX >= -1 && normal.maxX <= controller.view.bounds.width + 1)
        #expect(abs(normal.midX - controller.view.bounds.midX) < 1)
        #expect(normal.height >= normalLineHeight - 1)
        subtitle.font = .systemFont(ofSize: 28)
        controller.view.layoutSubtreeIfNeeded()
        let enlarged = subtitle.convert(subtitle.bounds, to: controller.view)
        let enlargedLineHeight = try #require(subtitle.font?.boundingRectForFont.height)
        #expect(enlarged.minX >= -1 && enlarged.maxX <= controller.view.bounds.width + 1)
        #expect(enlarged.height > normal.height)
        #expect(enlarged.height > enlargedLineHeight * 1.5)
    }

    /// A real accepted upload switches to filing. The same spinner is retained and centred
    /// horizontally; the upload controls disappear, while the native Close stays available.
    @Test(.timeLimit(.minutes(1)))
    func akFeedbackAcceptedUploadKeepsSpinnerAndHidesUploadControls() async throws {
        let transport = AKFeedbackEquivalenceTransport()
        let controller = AKSettingsFeedbackController(context: try await akFeedbackContext(transport), kind: .bug) { _ in }
        let window = akJourneyWindow(controller)
        let model = try akFeedbackModel(controller)
        let files = try akFeedbackImages(1)
        defer { akFeedbackClean(files, model: model); window.close() }
        _ = try await akFeedbackAttach(controller, from: files)
        try akFeedbackFill(controller)
        try akFeedbackSubmit(controller)
        let status = try akFeedbackStatus(controller)
        let spinner = status.0, title = status.1, progress = status.3, stop = status.4
        #expect(title.stringValue == "Uploading Media")
        controller.view.layoutSubtreeIfNeeded()
        let upload = spinner.convert(spinner.bounds, to: controller.view)
        let stack = try #require(spinner.superview)
        let uploadStack = stack.convert(stack.bounds, to: controller.view)
        #expect(abs(upload.midX - controller.view.bounds.midX) < 1)
        #expect(abs(uploadStack.midX - controller.view.bounds.midX) < 1 && abs(uploadStack.midY - controller.view.bounds.midY) < 1)
        await transport.wait(.started)
        #expect(await transport.started())
        await transport.accept()
        try await akJourneyAwait { title.stringValue == "Filing Issue" }
        controller.view.layoutSubtreeIfNeeded()
        let filing = spinner.convert(spinner.bounds, to: controller.view)
        let filingStack = stack.convert(stack.bounds, to: controller.view)
        #expect(akFeedbackView("sending.spinner", controller) === spinner)
        #expect(abs(filing.midX - controller.view.bounds.midX) < 1)
        #expect(abs(filingStack.midX - controller.view.bounds.midX) < 1 && abs(filingStack.midY - controller.view.bounds.midY) < 1)
        #expect(!spinner.isHiddenOrHasHiddenAncestor && progress.isHiddenOrHasHiddenAncestor && stop.isHiddenOrHasHiddenAncestor)
        #expect((akFeedbackView("close", controller) as? NSButton)?.title == "Close")
        #expect((akFeedbackView("submit", controller) as? NSButton)?.isEnabled == false)
        try await akJourneyAwait { akFeedbackView("field.title", controller)?.isHiddenOrHasHiddenAncestor == true }
        #expect(akFeedbackAttachmentNodes(controller).isEmpty)
        await transport.wait(.statusRead)
        #expect(await transport.reads() > 0)
    }
}
#endif
