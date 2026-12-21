#if os(macOS)
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import PhotosUI
import Testing
import UniformTypeIdentifiers
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Local feedback closure

/// A model-backed transport that never reaches a socket.
private actor AKFeedbackClosureTransport: HTTPUploadTransport {
    private var upload: CheckedContinuation<HTTPResult, Error>?
    private var started = false
    private var cancelled = false
    private var submitted = false

    func hasCancelled() -> Bool { cancelled }

    func file() { submitted = true }

    func waitForUpload(cancelled expectedCancellation: Bool = false, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let deadline = ContinuousClock.now + .seconds(12)
        while !(expectedCancellation ? cancelled : started), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(expectedCancellation ? cancelled : started, "Fixture upload state not reached", sourceLocation: sourceLocation)
    }

    func accept() {
        let continuation = upload
        upload = nil
        continuation?.resume(returning: HTTPResult(status: 202, data: Data(#"{"id":"0123456789abcdef0123456789abcdef","status":"queued"}"#.utf8)))
    }

    func cancel() {
        cancelled = true
        let continuation = upload
        upload = nil
        continuation?.resume(throwing: CancellationError())
    }

    func upload(_ request: URLRequest, fromFile fileURL: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> HTTPResult {
        guard request.httpMethod == "POST", request.url?.path == "/api/feedback",
              let data = try? Data(contentsOf: fileURL), !data.isEmpty else { throw URLError(.unsupportedURL) }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                upload = continuation
                started = true
                progress(0.4)
            }
        } onCancel: { Task { await self.cancel() } }
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard request.httpMethod == "GET", request.url?.path == "/api/feedback/0123456789abcdef0123456789abcdef" else { throw URLError(.unsupportedURL) }
        let result = submitted
            ? #"{"id":"0123456789abcdef0123456789abcdef","status":"submitted","issueNumber":9,"attachments":[]}"#
            : #"{"id":"0123456789abcdef0123456789abcdef","status":"processing","attachments":[]}"#
        return HTTPResult(status: 200, data: Data(result.utf8))
    }
}

@MainActor
private func akFeedbackClosureController(_ kind: FeedbackKind, _ transport: AKFeedbackClosureTransport,
                                         finished: @escaping (FeedbackSentNotice?) -> Void = { _ in }) throws -> AKSettingsFeedbackController {
    let origin = try #require(URL(string: "http://127.0.0.1:1"))
    let client = try FestivalAPI(baseURL: origin, transport: transport)
    let context = AKContext(model: MacAppModel(session: FestivalSession(factory: { client }), storage: nil),
                            navigator: nil, section: .settings, surface: .sheet)
    return AKSettingsFeedbackController(context: context, kind: kind, finished: finished)
}

@MainActor
private func akFeedbackClosureModel(_ controller: AKSettingsFeedbackController) throws -> FeedbackFormModel {
    try #require(Mirror(reflecting: controller).children.first { $0.label == "model" }?.value as? FeedbackFormModel)
}

@MainActor
private func akFeedbackClosureView(_ identifier: String, _ controller: AKSettingsFeedbackController) throws -> NSView {
    try #require(AKSettingsControls.find("fst.settings.feedback.\(identifier)", in: controller.view))
}

@MainActor
private func akFeedbackClosureImage(_ name: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("fst-feedback-closure-\(UUID())-\(name)")
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let context = try #require(CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
    let image = try #require(context.makeImage())
    let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    try #require(CGImageDestinationFinalize(destination))
    return url
}

@MainActor
private func akFeedbackClosureFill(_ controller: AKSettingsFeedbackController) throws {
    let title = try #require(try akFeedbackClosureView("field.title", controller) as? NSTextField)
    title.stringValue = "[\(controller.title == "Report an Issue" ? "Bug" : "Feature")] Fixture"
    controller.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: title))
    let description = try #require(try akFeedbackClosureView("field.description", controller) as? NSTextView)
    description.string = "A fixture description."
    controller.textDidChange(Notification(name: NSText.didChangeNotification, object: description))
}

@MainActor
private func akFeedbackClosureSheet(_ controller: AKSettingsFeedbackController, _ parent: NSWindow) async throws -> NSWindow {
    parent.alphaValue = 0
    parent.ignoresMouseEvents = true
    parent.orderFrontRegardless()
    controller.present(from: parent)
    try await akJourneyAwait { parent.attachedSheet?.contentViewController === controller && controller.view.window != nil }
    return try #require(parent.attachedSheet)
}

@MainActor
private func akFeedbackClosureAlertButton(_ alert: NSWindow, _ identifier: String) throws -> NSButton {
    try #require(AKSettingsControls.find("fst.settings.feedback.discard.\(identifier)", in: alert.contentView ?? NSView()) as? NSButton)
}

@MainActor
private func akFeedbackClosureRequest(_ path: String, _ controller: AKSettingsFeedbackController, _ sheet: NSWindow) throws {
    switch path {
    case "cancel": try akJourneyPress(try #require(try akFeedbackClosureView("close", controller) as? NSButton))
    case "escape": controller.cancelOperation(nil)
    default: sheet.performClose(nil)
    }
}

@Suite(.serialized)
@MainActor
struct AKFeedbackClosureTests {
    /// Settings owns the attached title-only draft through both discard decisions.
    @Test func akFeedbackSettingsTitleOnlyDiscardJourney() async throws {
        let session = try await akJourneySession(player: true)
        let context = AKContext(model: MacAppModel(session: session, storage: nil),
                                navigator: nil, section: .settings)
        let settings = AKSettingsViewController(context: context, pane: .general, topic: .appSettings)
        let owner = akJourneyWindow(settings, size: CGSize(width: 620, height: 680))
        owner.alphaValue = 0
        owner.ignoresMouseEvents = true
        owner.orderFrontRegardless()
        defer { if let sheet = owner.attachedSheet { owner.endSheet(sheet) }; owner.close() }
        try await akJourneyAwait {
            AKSettingsControls.find("fst.settings.feedback.bug", in: settings.view)?.isHiddenOrHasHiddenAncestor == false
        }
        let entry = try #require(AKSettingsControls.find("fst.settings.feedback.bug", in: settings.view))
        #expect(akJourneyReachableAX(settings.view).contains { $0.id == "fst.settings.feedback.bug" && $0.enabled })
        try #require(owner.makeFirstResponder(entry))
        #expect(owner.firstResponder === entry)
        _ = try akJourneyBitmap(owner, name: "edge-4-5-settings", reachableOnly: true)
        try #require(entry.accessibilityPerformPress())
        try await akJourneyAwait { owner.attachedSheet?.contentViewController is AKSettingsFeedbackController }
        let sheet = try #require(owner.attachedSheet)
        let controller = try #require(sheet.contentViewController as? AKSettingsFeedbackController)
        let model = try akFeedbackClosureModel(controller)
        let title = try #require(try akFeedbackClosureView("field.title", controller) as? NSTextField)
        let submit = try #require(try akFeedbackClosureView("submit", controller) as? NSButton)
        try #require(sheet.makeFirstResponder(title))
        let editor = try #require(sheet.firstResponder as? NSTextView)
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        editor.insertText("Fixture", replacementRange: editor.selectedRange())
        try await akJourneyAwait { model.title == "[Bug] Fixture" }
        #expect(model.hasUnsavedInput && model.descriptionText.isEmpty && model.attachments.isEmpty)
        #expect(!submit.isEnabled && sheet.firstResponder === editor)
        let nodes = akJourneyReachableAX(controller.view)
        #expect(nodes.contains { $0.id == "fst.settings.feedback.field.title" && $0.role == "AXTextField" && $0.name == "Title" && $0.value == "[Bug] Fixture" })
        #expect(nodes.contains { $0.id == "fst.settings.feedback.submit" && !$0.enabled })
        print("edge-4-5 dirty focus: title field editor = \(sheet.firstResponder === editor)")
        _ = try akJourneyBitmap(sheet, name: "edge-4-5-dirty", reachableOnly: true)

        try akFeedbackClosureRequest("cancel", controller, sheet)
        try await akJourneyAwait { sheet.attachedSheet != nil }
        let alert = try #require(sheet.attachedSheet)
        let cancel = try akFeedbackClosureAlertButton(alert, "cancel")
        _ = try akFeedbackClosureAlertButton(alert, "confirm")
        let alertNodes = akJourneyReachableAX(try #require(alert.contentView))
        #expect(alertNodes.contains { $0.id == "fst.settings.feedback.discard.cancel" && $0.role == "AXButton" && $0.name == "Keep Editing" })
        #expect(alertNodes.contains { $0.id == "fst.settings.feedback.discard.confirm" && $0.role == "AXButton" && $0.name == "Discard Changes" })
        _ = try akJourneyBitmap(alert, name: "edge-4-5-confirmation", reachableOnly: true)
        try akJourneyPress(cancel)
        try await akJourneyAwait { sheet.attachedSheet == nil }
        #expect(owner.attachedSheet === sheet && model.title == "[Bug] Fixture" && model.hasUnsavedInput)
        #expect(!submit.isEnabled)
        #expect(sheet.firstResponder === editor)
        print("edge-4-5 kept focus: title field editor = \(sheet.firstResponder === editor), responder = \(String(describing: sheet.firstResponder))")
        _ = try akJourneyBitmap(sheet, name: "edge-4-5-kept", reachableOnly: true)

        try akFeedbackClosureRequest("cancel", controller, sheet)
        try await akJourneyAwait { sheet.attachedSheet != nil }
        let secondAlert = try #require(sheet.attachedSheet)
        try akJourneyPress(try akFeedbackClosureAlertButton(secondAlert, "confirm"))
        try await akJourneyAwait { owner.attachedSheet == nil }
        print("edge-4-5 discarded focus: entry = \(owner.firstResponder === entry), responder = \(String(describing: owner.firstResponder))")
        #expect(owner.firstResponder === entry)
        _ = try akJourneyBitmap(owner, name: "edge-4-5-discarded", reachableOnly: true)
        #expect(akJourneyReachableAX(settings.view).contains { $0.id == "fst.settings.feedback.bug" && $0.enabled })
    }

    /// The native Photos picker is out of process, permission-free, filtered and limited; its
    /// fixture item-provider callback follows the same staging and cleanup as a file.
    @Test func akFeedbackNativePhotoPickerUsesSystemSelectionAndFixtureProviders() async throws {
        let controller = try akFeedbackClosureController(.bug, AKFeedbackClosureTransport())
        let window = akJourneyWindow(controller)
        let model = try akFeedbackClosureModel(controller)
        let file = try akFeedbackClosureImage("photo.png")
        defer { model.discardMedia(); try? FileManager.default.removeItem(at: file); window.close() }
        let picker = controller.makePhotoPicker()
        #expect((picker.delegate as? AKSettingsFeedbackController) === controller)
        #expect(picker.configuration.selectionLimit == FeedbackLimits.attachments)
        #expect(picker.configuration.filter == .any(of: [.images, .videos]))
        #expect(picker.configuration.preferredAssetRepresentationMode == .current)
        let action = try #require(try akFeedbackClosureView("attach.media", controller) as? AKSettingsAction)
        #expect(action.accessibilityLabel() == "Photo Library")
        controller.picker(picker, didFinishPicking: [])
        #expect(model.attachments.isEmpty)
        let provider = try #require(NSItemProvider(contentsOf: file))
        controller.receivePhotoProviders([provider])
        try await akJourneyAwait { model.attachments.count == 1 }
        let attachment = try #require(model.attachments.first)
        #expect((attachment.filename as NSString).pathExtension == "png")
        #expect(!attachment.isVideo && attachment.mimeType == "image/png")
        #expect(attachment.fileURL != file)
        #expect(FileManager.default.fileExists(atPath: attachment.fileURL.path))
        #expect(controller.makePhotoPicker().configuration.selectionLimit == FeedbackLimits.attachments - 1)
        model.remove(attachment)
        #expect(!FileManager.default.fileExists(atPath: attachment.fileURL.path))
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    /// A failed provider after a valid selection keeps the imported photo and shows its refusal.
    @Test func akFeedbackNativePhotoProvidersKeepEarlierSuccessOnFailure() async throws {
        let controller = try akFeedbackClosureController(.bug, AKFeedbackClosureTransport())
        let window = akJourneyWindow(controller)
        let model = try akFeedbackClosureModel(controller)
        let file = try akFeedbackClosureImage("partial.png")
        defer { model.discardMedia(); try? FileManager.default.removeItem(at: file); window.close() }
        let provider = try #require(NSItemProvider(contentsOf: file))
        controller.receivePhotoProviders([provider, NSItemProvider()])
        let notice = try #require(try akFeedbackClosureView("attachments.notice", controller) as? NSTextField)
        try await akJourneyAwait {
            model.attachments.count == 1 && model.importing == 0 && model.attachmentMessage != nil
                && notice.stringValue == model.attachmentMessage
                && AKSettingsControls.find("fst.settings.feedback.attachment.\(model.attachments[0].id)", in: controller.view) != nil
        }
        let attachment = try #require(model.attachments.first)
        #expect(notice.stringValue == FeedbackAttachmentRejection.unreadable.errorDescription)
        #expect(!notice.isHiddenOrHasHiddenAncestor)
        #expect(FileManager.default.fileExists(atPath: attachment.fileURL.path))
        #expect(try akFeedbackClosureView("attachment.\(attachment.id)", controller) is NSButton)
        model.remove(attachment)
        try await akJourneyAwait { notice.isHidden }
        #expect(!FileManager.default.fileExists(atPath: attachment.fileURL.path))
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    /// Stop Sending cancels the upload, restores the editable draft and returns focus to Submit.
    @Test func akFeedbackNativeStopSendingRestoresDraftAndFocus() async throws {
        let transport = AKFeedbackClosureTransport()
        let controller = try akFeedbackClosureController(.bug, transport)
        let window = akJourneyWindow(controller)
        let model = try akFeedbackClosureModel(controller)
        let file = try akFeedbackClosureImage("stop.png")
        defer { model.discardMedia(); try? FileManager.default.removeItem(at: file); window.close() }
        await model.importFiles(.success([file]))
        let attachment = try #require(model.attachments.first)
        try akFeedbackClosureFill(controller)
        let submit = try #require(try akFeedbackClosureView("submit", controller) as? NSButton)
        try akJourneyPress(submit)
        try await transport.waitForUpload()
        let stop = try #require(try akFeedbackClosureView("sending.stop", controller) as? NSButton)
        try await akJourneyAwait { !stop.isHiddenOrHasHiddenAncestor }
        try #require(window.makeFirstResponder(stop))
        try akJourneyPress(stop)
        try await transport.waitForUpload(cancelled: true)
        try await akJourneyAwait { model.phase == .editing && submit.isEnabled && !submit.isHiddenOrHasHiddenAncestor }
        #expect(window.firstResponder === submit || window.firstResponder === submit.cell)
        #expect(model.title == "[Bug] Fixture" && model.descriptionText == "A fixture description.")
        #expect(model.attachments.map(\.id) == [attachment.id])
        #expect(FileManager.default.fileExists(atPath: attachment.fileURL.path))
        #expect(stop.isHiddenOrHasHiddenAncestor)
    }

    /// Every real dismissal path confirms a dirty draft, keeps it after Keep Editing, then
    /// cleans up private copies and delivers one callback only after the sheet is gone.
    @Test(arguments: ["cancel", "escape", "title-bar"])
    func akFeedbackNativeDirtyDismissalIsGuardedAndCleaned(path: String) async throws {
        var completions: [FeedbackSentNotice?] = []
        var attachedAtCompletion: [Bool] = []
        let parent = akJourneyWindow(NSViewController())
        let controller = try akFeedbackClosureController(.bug, AKFeedbackClosureTransport()) { notice in
            completions.append(notice)
            attachedAtCompletion.append(parent.attachedSheet != nil)
        }
        let sheet = try await akFeedbackClosureSheet(controller, parent)
        let model = try akFeedbackClosureModel(controller)
        let file = try akFeedbackClosureImage("photo.png")
        defer {
            model.discardMedia()
            try? FileManager.default.removeItem(at: file)
            if parent.attachedSheet != nil { sheet.close() }
            parent.close()
        }
        try akFeedbackClosureFill(controller)
        await model.importFiles(.success([file]))
        let attachment = try #require(model.attachments.first)
        #expect(sheet.styleMask.contains(.closable))
        #expect(sheet.delegate === controller)
        try akFeedbackClosureRequest(path, controller, sheet)
        try await akJourneyAwait { sheet.attachedSheet != nil }
        let alert = try #require(sheet.attachedSheet)
        #expect(completions.isEmpty && model.hasUnsavedInput)
        #expect(FileManager.default.fileExists(atPath: attachment.fileURL.path))
        try akJourneyPress(try akFeedbackClosureAlertButton(alert, "cancel"))
        try await akJourneyAwait { sheet.attachedSheet == nil }
        #expect(parent.attachedSheet === sheet && model.hasUnsavedInput)
        #expect(FileManager.default.fileExists(atPath: attachment.fileURL.path))
        #expect(completions.isEmpty)
        try akFeedbackClosureRequest(path, controller, sheet)
        try await akJourneyAwait { sheet.attachedSheet != nil }
        let discard = try #require(sheet.attachedSheet)
        try akJourneyPress(try akFeedbackClosureAlertButton(discard, "confirm"))
        try await akJourneyAwait { completions.count == 1 }
        #expect(attachedAtCompletion == [false])
        #expect(completions == [nil])
        #expect(parent.attachedSheet == nil && model.attachments.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: attachment.fileURL.path))
        #expect(FileManager.default.fileExists(atPath: file.path))
        controller.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: sheet))
        #expect(completions.count == 1)
    }

    /// Empty forms close directly; pending picker work is unsaved without needing a typed field.
    @Test(arguments: ["cancel", "escape", "title-bar"])
    func akFeedbackNativeEmptyDismissalAndPendingImport(path: String) async throws {
        var completions = 0
        let parent = akJourneyWindow(NSViewController())
        let controller = try akFeedbackClosureController(.feature, AKFeedbackClosureTransport()) { _ in completions += 1 }
        let sheet = try await akFeedbackClosureSheet(controller, parent)
        let model = try akFeedbackClosureModel(controller)
        defer { model.discardMedia(); if parent.attachedSheet != nil { sheet.close() }; parent.close() }
        #expect(!model.hasUnsavedInput)
        try akFeedbackClosureRequest(path, controller, sheet)
        try await akJourneyAwait { completions == 1 }
        #expect(sheet.attachedSheet == nil && parent.attachedSheet == nil)
        #expect(model.attachments.isEmpty)

        let nextParent = akJourneyWindow(NSViewController())
        let next = try akFeedbackClosureController(.feature, AKFeedbackClosureTransport())
        let nextSheet = try await akFeedbackClosureSheet(next, nextParent)
        let nextModel = try akFeedbackClosureModel(next)
        let file = try akFeedbackClosureImage("pending.png")
        defer {
            nextModel.discardMedia()
            try? FileManager.default.removeItem(at: file)
            if nextParent.attachedSheet != nil { nextSheet.close() }
            nextParent.close()
        }
        next.receivePhotoProviders([try #require(NSItemProvider(contentsOf: file))])
        try akFeedbackClosureRequest(path, next, nextSheet)
        try await akJourneyAwait { nextSheet.attachedSheet != nil }
        let alert = try #require(nextSheet.attachedSheet)
        try akJourneyPress(try akFeedbackClosureAlertButton(alert, "cancel"))
        try await akJourneyAwait { nextSheet.attachedSheet == nil && nextModel.attachments.count == 1 }
        #expect(nextParent.attachedSheet === nextSheet)
        let attachment = try #require(nextModel.attachments.first)
        #expect(FileManager.default.fileExists(atPath: attachment.fileURL.path))
        try akFeedbackClosureRequest(path, next, nextSheet)
        try await akJourneyAwait { nextSheet.attachedSheet != nil }
        let discard = try #require(nextSheet.attachedSheet)
        try akJourneyPress(try akFeedbackClosureAlertButton(discard, "confirm"))
        try await akJourneyAwait { nextParent.attachedSheet == nil }
        #expect(!FileManager.default.fileExists(atPath: attachment.fileURL.path))
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    /// The title-bar close never confirms once accepted; the form's completion remains
    /// serialized after dismissal, including when it is the service's own success path.
    @Test func akFeedbackNativeFilingAndSentDismissalDeliverAfterSheetRemoval() async throws {
        for sent in [false, true] {
            let transport = AKFeedbackClosureTransport()
            let parent = akJourneyWindow(NSViewController())
            var notices: [FeedbackSentNotice?] = []
            var attachedAtCompletion: [Bool] = []
            let controller = try akFeedbackClosureController(.bug, transport) { notice in
                notices.append(notice)
                attachedAtCompletion.append(parent.attachedSheet != nil)
            }
            let sheet = try await akFeedbackClosureSheet(controller, parent)
            let model = try akFeedbackClosureModel(controller)
            let file = try akFeedbackClosureImage("photo.png")
            defer {
                model.discardMedia()
                try? FileManager.default.removeItem(at: file)
                if parent.attachedSheet != nil { sheet.close() }
                parent.close()
            }
            await model.importFiles(.success([file]))
            let attachment = try #require(model.attachments.first)
            try akFeedbackClosureFill(controller)
            if sent { await transport.file() }
            try #require(model.canSubmit)
            let submit = try #require(try akFeedbackClosureView("submit", controller) as? NSButton)
            try #require(submit.isEnabled && submit.sendAction(submit.action, to: submit.target))
            try await transport.waitForUpload()
            await transport.accept()
            if sent {
                try await akJourneyAwait { notices.count == 1 }
                #expect(notices == [FeedbackSentNotice(kind: .bug, outcome: .filed(issueNumber: 9, skipped: 0))])
            } else {
                try await akJourneyAwait { model.isFiling }
                sheet.performClose(nil)
                try await akJourneyAwait { notices.count == 1 }
                #expect(notices == [nil] && sheet.attachedSheet == nil)
            }
            #expect(attachedAtCompletion == [false] && parent.attachedSheet == nil)
            #expect(!FileManager.default.fileExists(atPath: attachment.fileURL.path))
        }
    }

    /// Discard during upload cancels the fixture transport; Keep Editing does not.
    @Test func akFeedbackNativeTitleBarDiscardCancelsAnInFlightUpload() async throws {
        let transport = AKFeedbackClosureTransport()
        let parent = akJourneyWindow(NSViewController())
        var completions = 0
        let controller = try akFeedbackClosureController(.bug, transport) { _ in completions += 1 }
        let sheet = try await akFeedbackClosureSheet(controller, parent)
        let model = try akFeedbackClosureModel(controller)
        let file = try akFeedbackClosureImage("photo.png")
        defer {
            model.discardMedia()
            try? FileManager.default.removeItem(at: file)
            if parent.attachedSheet != nil { sheet.close() }
            parent.close()
        }
        await model.importFiles(.success([file]))
        let attachment = try #require(model.attachments.first)
        try akFeedbackClosureFill(controller)
        let submit = try #require(try akFeedbackClosureView("submit", controller) as? NSButton)
        try #require(submit.isEnabled && submit.sendAction(submit.action, to: submit.target))
        try await transport.waitForUpload()
        sheet.performClose(nil)
        try await akJourneyAwait { sheet.attachedSheet != nil }
        let alert = try #require(sheet.attachedSheet)
        try akJourneyPress(try akFeedbackClosureAlertButton(alert, "cancel"))
        try await akJourneyAwait { sheet.attachedSheet == nil }
        #expect(model.isSubmitting && !model.attachments.isEmpty)
        #expect(await transport.hasCancelled() == false)
        sheet.performClose(nil)
        try await akJourneyAwait { sheet.attachedSheet != nil }
        let discard = try #require(sheet.attachedSheet)
        try akJourneyPress(try akFeedbackClosureAlertButton(discard, "confirm"))
        try await akJourneyAwait { completions == 1 }
        try await transport.waitForUpload(cancelled: true)
        #expect(parent.attachedSheet == nil && model.attachments.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: attachment.fileURL.path))
    }

    /// A parent-ended sheet also runs cleanup and completion even without a feature action.
    @Test func akFeedbackNativeParentEndedSheetCleansItsPrivateMedia() async throws {
        let parent = akJourneyWindow(NSViewController())
        var completions = 0
        let controller = try akFeedbackClosureController(.bug, AKFeedbackClosureTransport()) { _ in completions += 1 }
        let sheet = try await akFeedbackClosureSheet(controller, parent)
        let model = try akFeedbackClosureModel(controller)
        let file = try akFeedbackClosureImage("photo.png")
        defer {
            model.discardMedia()
            try? FileManager.default.removeItem(at: file)
            if parent.attachedSheet != nil { sheet.close() }
            parent.close()
        }
        await model.importFiles(.success([file]))
        let attachment = try #require(model.attachments.first)
        parent.endSheet(sheet)
        try await akJourneyAwait { completions == 1 }
        #expect(parent.attachedSheet == nil && model.attachments.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: attachment.fileURL.path))
    }

    /// Actual local media gains a real thumbnail, semantic name, hint, and independently reachable actions.
    @Test func akFeedbackNativeMediaHasThumbnailAndAccessibleActions() async throws {
        let controller = try akFeedbackClosureController(.bug, AKFeedbackClosureTransport())
        let window = akJourneyWindow(controller, size: CGSize(width: 620, height: 380))
        let model = try akFeedbackClosureModel(controller)
        let file = try akFeedbackClosureImage("photo.png")
        defer { model.discardMedia(); try? FileManager.default.removeItem(at: file); window.close() }
        await model.importFiles(.success([file]))
        let attachment = try #require(model.attachments.first)
        try await akJourneyAwait { AKSettingsControls.find("fst.settings.feedback.attachment.\(attachment.id)", in: controller.view) != nil }
        let open = try #require(try akFeedbackClosureView("attachment.\(attachment.id)", controller) as? NSButton)
        let remove = try #require(try akFeedbackClosureView("attachment.\(attachment.id).remove", controller) as? AKSettingsAction)
        try await akJourneyAwait {
            guard let image = open.image?.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let pixel = NSBitmapImageRep(cgImage: image).colorAt(x: image.width / 2, y: image.height / 2)?.usingColorSpace(.sRGB)
            else { return false }
            return pixel.redComponent > 0.9 && pixel.blueComponent < 0.05
        }
        let image = try #require(open.image?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let pixel = try #require(NSBitmapImageRep(cgImage: image).colorAt(x: image.width / 2, y: image.height / 2)?.usingColorSpace(.sRGB))
        let source = try #require(NSBitmapImageRep(data: try Data(contentsOf: file)))
        let expected = try #require(source.colorAt(x: 16, y: 16)?.usingColorSpace(.sRGB))
        #expect(abs(pixel.redComponent - expected.redComponent) < 0.02)
        #expect(abs(pixel.greenComponent - expected.greenComponent) < 0.02)
        #expect(abs(pixel.blueComponent - expected.blueComponent) < 0.02)
        #expect(open.accessibilityLabel() == attachment.accessibilityLabel(position: 1))
        #expect(open.accessibilityHelp() == "Opens in the default app")
        #expect(open.title == attachment.filename)
        #expect(remove.accessibilityLabel() == "Remove \(attachment.filename)")
        #expect(open.superview === remove.superview)
        controller.view.layoutSubtreeIfNeeded()
        #expect(open.bounds.height >= 52 && remove.bounds.height >= AKSettingsControls.minimumTarget)
        #expect(open.convert(open.bounds, to: controller.view).maxX <= remove.convert(remove.bounds, to: controller.view).minX + 1)
        let nodes = akJourneyAX(controller.view)
        let openIndex = try #require(nodes.firstIndex { $0.id == "fst.settings.feedback.attachment.\(attachment.id)" })
        let removeIndex = try #require(nodes.firstIndex { $0.id == "fst.settings.feedback.attachment.\(attachment.id).remove" })
        #expect(openIndex < removeIndex && nodes[openIndex].role == "AXButton" && nodes[removeIndex].role == "AXButton")
        #expect(remove.accessibilityPerformPress())
        #expect(model.attachments.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: attachment.fileURL.path))
    }

    /// Upload and filing retain a single spinner, named heading and native progress/Stop AX.
    @Test(.timeLimit(.minutes(1)), arguments: [FeedbackKind.bug, .feature])
    func akFeedbackNativeStatusKeepsAXAndSpinnerAcrossStages(kind: FeedbackKind) async throws {
        let transport = AKFeedbackClosureTransport()
        let controller = try akFeedbackClosureController(kind, transport)
        let window = akJourneyWindow(controller, size: CGSize(width: 220, height: 680))
        let model = try akFeedbackClosureModel(controller)
        let file = try akFeedbackClosureImage("photo.png")
        defer { model.discardMedia(); try? FileManager.default.removeItem(at: file); window.close() }
        await model.importFiles(.success([file]))
        try await akJourneyAwait { model.attachments.count == 1 && AKSettingsControls.find("fst.settings.feedback.attachment.\(model.attachments[0].id)", in: controller.view) != nil }
        let attachment = try #require(model.attachments.first)
        let open = try #require(try akFeedbackClosureView("attachment.\(attachment.id)", controller) as? NSButton)
        let remove = try #require(try akFeedbackClosureView("attachment.\(attachment.id).remove", controller) as? AKSettingsAction)
        try akFeedbackClosureFill(controller)
        try akJourneyPress(try #require(try akFeedbackClosureView("submit", controller) as? NSButton))
        try await transport.waitForUpload()
        let spinner = try #require(try akFeedbackClosureView("sending.spinner", controller) as? NSProgressIndicator)
        let title = try #require(try akFeedbackClosureView("sending.title", controller) as? NSTextField)
        let detail = try #require(try akFeedbackClosureView("sending.subtitle", controller) as? NSTextField)
        let progress = try #require(try akFeedbackClosureView("sending.progress", controller) as? NSProgressIndicator)
        let stop = try #require(try akFeedbackClosureView("sending.stop", controller) as? NSButton)
        try await akJourneyAwait { progress.doubleValue == 40 }
        #expect(spinner.accessibilityLabel() == FeedbackSendingStage.busyLabel(for: kind))
        #expect(title.accessibilityRoleDescription() == "heading")
        #expect(title.maximumNumberOfLines == 0)
        #expect(progress.accessibilityLabel() == "Upload progress")
        #expect(progress.accessibilityValue()?.doubleValue == 0.4)
        #expect(!open.isEnabled && !remove.isAccessibilityEnabled())
        #expect(open.isHiddenOrHasHiddenAncestor && remove.isHiddenOrHasHiddenAncestor)
        let uploadNodes = akJourneyAX(controller.view)
        let spinnerIndex = try #require(uploadNodes.firstIndex { $0.id == "fst.settings.feedback.sending.spinner" })
        let titleIndex = try #require(uploadNodes.firstIndex { $0.id == "fst.settings.feedback.sending.title" })
        let progressIndex = try #require(uploadNodes.firstIndex { $0.id == "fst.settings.feedback.sending.progress" })
        let stopIndex = try #require(uploadNodes.firstIndex { $0.id == "fst.settings.feedback.sending.stop" })
        #expect(spinnerIndex < titleIndex && titleIndex < progressIndex && progressIndex < stopIndex)
        #expect(uploadNodes[titleIndex].role == "AXHeading")
        #expect(uploadNodes[progressIndex].value == "0.4")
        controller.view.layoutSubtreeIfNeeded()
        let uploadFrame = spinner.convert(spinner.bounds, to: controller.view)
        await transport.accept()
        try await akJourneyAwait { title.stringValue == FeedbackSendingStage.filing.title(for: kind) }
        controller.view.layoutSubtreeIfNeeded()
        let filingFrame = spinner.convert(spinner.bounds, to: controller.view)
        #expect(abs(filingFrame.minY - uploadFrame.minY) < 1)
        #expect(abs(filingFrame.midX - controller.view.bounds.midX) < 1)
        #expect(detail.stringValue == FeedbackSendingStage.filing.subtitle(for: kind))
        #expect(progress.isHiddenOrHasHiddenAncestor && stop.isHiddenOrHasHiddenAncestor)
        let filingNodes = akJourneyAX(controller.view)
        let filingTitleIndex = try #require(filingNodes.firstIndex { $0.id == "fst.settings.feedback.sending.title" })
        let detailIndex = try #require(filingNodes.firstIndex { $0.id == "fst.settings.feedback.sending.subtitle" })
        #expect(filingTitleIndex < detailIndex && filingNodes[detailIndex].name == detail.stringValue)
        #expect(!filingNodes.contains { $0.id == "fst.settings.feedback.sending.progress" || $0.id == "fst.settings.feedback.sending.stop" })
        title.font = .systemFont(ofSize: 28)
        detail.font = .systemFont(ofSize: 28)
        controller.view.layoutSubtreeIfNeeded()
        let titleFrame = title.convert(title.bounds, to: controller.view)
        let detailFrame = detail.convert(detail.bounds, to: controller.view)
        #expect(titleFrame.minX >= -1 && titleFrame.maxX <= controller.view.bounds.width + 1)
        #expect(detailFrame.minX >= -1 && detailFrame.maxX <= controller.view.bounds.width + 1)
        #expect(detailFrame.height > (detail.font?.boundingRectForFont.height ?? 0) * 1.5)
    }
}
#endif
