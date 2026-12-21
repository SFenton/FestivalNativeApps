#if os(macOS)
import AppKit
import FestivalCore
import ImageIO
import PhotosUI
import QuickLookThumbnailing
import UniformTypeIdentifiers

// MARK: - Native feedback

/// AppKit disables the standard close button on attached sheets. Route File > Close
/// through the same draft guard as Escape and the in-form Cancel button.
@MainActor
private final class AKFeedbackWindow: NSWindow {
    override func performClose(_ sender: Any?) {
        guard sheetParent != nil else { super.performClose(sender); return }
        guard attachedSheet == nil else { return }
        if delegate?.windowShouldClose?(self) != false { sheetParent?.endSheet(self) }
    }
}

/// A native Mac feedback sheet. The shared model owns validation, attachments, upload and job
/// polling; the Settings window owns the presentation and the sent notice that follows it.
@MainActor
final class AKSettingsFeedbackController: NSViewController, NSTextFieldDelegate, NSTextViewDelegate,
                                         NSWindowDelegate, PHPickerViewControllerDelegate {
    private let context: AKContext
    private let model: FeedbackFormModel
    private let finished: (FeedbackSentNotice?) -> Void
    private let form = NSStackView()
    private let status = NSStackView()
    private let statusText = NSStackView()
    private let titleField = NSTextField()
    private let descriptionField = AKFeedbackTextView()
    private let reproField = AKFeedbackTextView()
    private let expectedField = AKFeedbackTextView()
    private let submit = NSButton(title: "Submit", target: nil, action: nil)
    private let cancel = NSButton(title: "Cancel", target: nil, action: nil)
    private let validation = NSTextField(wrappingLabelWithString: "")
    private let attachments = NSStackView()
    private let attachmentNotice = NSTextField(wrappingLabelWithString: "")
    private let progress = AKFeedbackProgressIndicator()
    private let statusTitle = NSTextField(labelWithString: "")
    private let statusDetail = NSTextField(wrappingLabelWithString: "")
    private let spinner = NSProgressIndicator()
    private let stop = NSButton(title: "Stop Sending", target: nil, action: nil)
    private let stageSlot = NSView()
    private var observation: AKObservation?
    private var sheet: NSWindow?
    private var didFinish = false
    private var completionDelivered = false
    private var dismissalNotice: FeedbackSentNotice?
    private var lastPhase: FeedbackFormModel.Phase?
    private var attachmentKey: [UUID] = []
    private var statusStage: FeedbackSendingStage?
    private var previewError: String?
    private var photoPicker: PHPickerViewController?
    private var filePanel: NSOpenPanel?
    private var mediaTasks: [UUID: Task<Void, Never>] = [:]

    /// - Parameters:
    ///   - context: The one shared session and navigator.
    ///   - kind: The service's bug or feature form.
    ///   - finished: Called after dismissal, with a notice only after sending.
    init(context: AKContext, kind: FeedbackKind, finished: @escaping (FeedbackSentNotice?) -> Void) {
        self.context = context
        self.model = FeedbackFormModel(kind: kind)
        self.finished = finished
        super.init(nibName: nil, bundle: nil)
        title = kind.formTitle
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func loadView() {
        let drop = AKFeedbackDropView(frame: NSRect(x: 0, y: 0, width: 620, height: 680))
        drop.accepts = { [weak self] in self?.model.acceptsMedia ?? false }
        drop.importFiles = { [weak self] urls in
            self?.importFiles(.success(urls))
        }
        view = drop
        preferredContentSize = view.frame.size
        titleField.delegate = self
        titleField.stringValue = model.title
        titleField.setAccessibilityIdentifier("fst.settings.feedback.field.title")
        titleField.setAccessibilityLabel("Title")
        titleField.setAccessibilityHelp("Keep the \(model.draft.kind.titlePrefix.trimmingCharacters(in: .whitespaces)) prefix and enter a short title.")
        // AppKit may expose the native text cell rather than its owning field.
        titleField.cell?.setAccessibilityIdentifier(titleField.accessibilityIdentifier())
        titleField.cell?.setAccessibilityLabel(titleField.accessibilityLabel())
        titleField.cell?.setAccessibilityHelp(titleField.accessibilityHelp())
        submit.target = self
        submit.action = #selector(send)
        submit.keyEquivalent = "\r"
        submit.bezelStyle = .rounded
        AKLayout.label(submit, "fst.settings.feedback.submit", "Submit", role: .button)
        cancel.target = self
        cancel.action = #selector(requestClose)
        cancel.keyEquivalent = "\u{1b}"
        AKLayout.label(cancel, "fst.settings.feedback.close", "Cancel", role: .button)
        let bar = AKSettingsControls.stack([cancel, submit], horizontal: true)
        bar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            bar.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            submit.widthAnchor.constraint(greaterThanOrEqualToConstant: 64),
            cancel.widthAnchor.constraint(greaterThanOrEqualToConstant: 64),
        ])
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        let document = AKScrollDocument()
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document
        form.orientation = .vertical
        form.alignment = .leading
        form.spacing = 14
        form.translatesAutoresizingMaskIntoConstraints = false
        var fields: [NSView] = [
            AKSettingsControls.label("Title", detail: "Keep the \(model.draft.kind.titlePrefix.trimmingCharacters(in: .whitespaces)) prefix and enter a short title."),
            titleField,
        ]
        let description = model.draft.kind == .bug ? "What went wrong? Say which page you were on and what you saw." : "Describe the feature and how it would help you."
        fields += [AKSettingsControls.label("Description", detail: description), textBox(descriptionField, "Description", "fst.settings.feedback.field.description")]
        if model.draft.kind.includesReproduction {
            fields += [
                AKSettingsControls.label("Steps to Reproduce", detail: "List the steps that make it happen, one per line."),
                textBox(reproField, "Steps to Reproduce", "fst.settings.feedback.field.repro"),
                AKSettingsControls.label("Expected Behavior", detail: "What did you expect to happen instead?"),
                textBox(expectedField, "Expected Behavior", "fst.settings.feedback.field.expected"),
            ]
        }
        let media = AKSettingsControls.action("Attach Media", detail: "Optional screenshots or screen recordings: up to \(FeedbackLimits.attachments) photos or videos, 90 MB in total. You can also drag them here.",
                                               trailing: "Choose File…", identifier: "fst.settings.feedback.attach") { [weak self] in self?.chooseFiles() }
        let library = AKSettingsControls.action("Photo Library", identifier: "fst.settings.feedback.attach.media") { [weak self] in self?.choosePhotos() }
        let files = AKSettingsControls.action("Choose File…", identifier: "fst.settings.feedback.attach.files") { [weak self] in self?.chooseFiles() }
        attachments.orientation = .vertical
        attachments.alignment = .leading
        attachments.spacing = 6
        AKLayout.label(validation, "fst.settings.feedback.validation", "Validation", role: .staticText)
        AKLayout.label(attachmentNotice, "fst.settings.feedback.attachments.notice", "Attachment notice", role: .staticText)
        fields += [media, library, files, attachments, attachmentNotice, validation]
        fields.forEach { form.addArrangedSubview($0); $0.widthAnchor.constraint(equalTo: form.widthAnchor).isActive = true }
        document.addSubview(form)
        NSLayoutConstraint.activate([
            form.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 20),
            form.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -20),
            form.topAnchor.constraint(equalTo: document.topAnchor, constant: 16),
            form.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -24),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            document.heightAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.heightAnchor),
        ])
        view.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 12),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        configureStatus()
        view.addSubview(status)
        NSLayoutConstraint.activate([
            status.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            status.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            status.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, multiplier: 0.8),
        ])
        let statusWidth = status.widthAnchor.constraint(equalTo: view.widthAnchor, multiplier: 0.8)
        statusWidth.priority = .defaultHigh
        statusWidth.isActive = true
        observation = AKObservation(track: { [weak self] in
            _ = self?.model.phase
            _ = self?.model.attachments.map(\.id)
            _ = self?.model.attachmentMessage
            _ = self?.model.importing
        }, apply: { [weak self] in self?.render() })
        render()
        view.registerForDraggedTypes([.fileURL])
        drop.installHighlight()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(titleField)
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        observation?.cancel()
        observation = nil
    }

    private func textBox(_ text: NSTextView, _ label: String, _ identifier: String) -> NSView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        scroll.documentView = text
        text.delegate = self
        text.font = .preferredFont(forTextStyle: .body)
        text.isRichText = false
        text.allowsUndo = true
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.setAccessibilityIdentifier(identifier)
        text.setAccessibilityLabel(label)
        text.minSize = .zero
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 80).isActive = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        return scroll
    }

    private func configureStatus() {
        status.orientation = .vertical
        status.alignment = .centerX
        status.spacing = FeedbackSendingStatusView.spinnerSpacing
        status.translatesAutoresizingMaskIntoConstraints = false
        status.isHidden = true
        stageSlot.translatesAutoresizingMaskIntoConstraints = false
        statusText.orientation = .vertical
        statusText.alignment = .centerX
        statusText.spacing = 12
        statusText.translatesAutoresizingMaskIntoConstraints = false
        spinner.style = .spinning
        spinner.controlSize = .regular
        spinner.isDisplayedWhenStopped = false
        spinner.widthAnchor.constraint(equalToConstant: 28).isActive = true
        spinner.heightAnchor.constraint(equalToConstant: 28).isActive = true
        AKLayout.label(spinner, "fst.settings.feedback.sending.spinner", FeedbackSendingStage.busyLabel(for: model.draft.kind), role: .progressIndicator)
        progress.minValue = 0
        progress.maxValue = 100
        progress.isIndeterminate = false
        progress.translatesAutoresizingMaskIntoConstraints = false
        let progressWidth = progress.widthAnchor.constraint(equalToConstant: 220)
        progressWidth.priority = .defaultHigh
        progressWidth.isActive = true
        progress.widthAnchor.constraint(lessThanOrEqualToConstant: FeedbackSendingStatusView.barMaxWidth).isActive = true
        AKLayout.label(progress, "fst.settings.feedback.sending.progress", "Upload progress", role: .progressIndicator)
        progress.setAccessibilityMinValue(NSNumber(value: 0))
        progress.setAccessibilityMaxValue(NSNumber(value: 1))
        statusTitle.font = .preferredFont(forTextStyle: .title2)
        statusTitle.maximumNumberOfLines = 0
        statusTitle.lineBreakMode = .byWordWrapping
        statusTitle.alignment = .center
        statusTitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        AKLayout.label(statusTitle, "fst.settings.feedback.sending.title", "", role: .staticText)
        AKLayout.heading(statusTitle)
        statusDetail.font = .preferredFont(forTextStyle: .body)
        statusDetail.alignment = .center
        statusDetail.maximumNumberOfLines = 0
        statusDetail.lineBreakMode = .byWordWrapping
        statusDetail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        AKLayout.label(statusDetail, "fst.settings.feedback.sending.subtitle", "", role: .staticText)
        stop.target = self
        stop.action = #selector(stopSending)
        stop.bezelStyle = .rounded
        stop.heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
        AKLayout.label(stop, "fst.settings.feedback.sending.stop", "Stop Sending", role: .button)
        [statusTitle, statusDetail, progress, stop].forEach(statusText.addArrangedSubview)
        stageSlot.addSubview(statusText)
        NSLayoutConstraint.activate([
            statusText.leadingAnchor.constraint(equalTo: stageSlot.leadingAnchor),
            statusText.trailingAnchor.constraint(equalTo: stageSlot.trailingAnchor),
            statusText.topAnchor.constraint(equalTo: stageSlot.topAnchor),
            statusText.widthAnchor.constraint(equalTo: stageSlot.widthAnchor),
            stageSlot.heightAnchor.constraint(greaterThanOrEqualTo: statusText.heightAnchor),
            statusTitle.widthAnchor.constraint(lessThanOrEqualTo: statusText.widthAnchor),
            statusDetail.widthAnchor.constraint(lessThanOrEqualTo: statusText.widthAnchor),
            progress.widthAnchor.constraint(lessThanOrEqualTo: statusText.widthAnchor),
            stop.widthAnchor.constraint(lessThanOrEqualTo: statusText.widthAnchor),
        ])
        // Both stages reserve their own real text height, without exposing the sizing copies to AX.
        for stage in [FeedbackSendingStage.uploading, .filing] {
            let sizing = statusSizing(stage)
            stageSlot.addSubview(sizing)
            NSLayoutConstraint.activate([
                sizing.leadingAnchor.constraint(equalTo: stageSlot.leadingAnchor),
                sizing.trailingAnchor.constraint(equalTo: stageSlot.trailingAnchor),
                sizing.topAnchor.constraint(equalTo: stageSlot.topAnchor),
                stageSlot.heightAnchor.constraint(greaterThanOrEqualTo: sizing.heightAnchor),
            ])
        }
        [spinner, stageSlot].forEach(status.addArrangedSubview)
        stageSlot.widthAnchor.constraint(equalTo: status.widthAnchor).isActive = true
        statusText.setAccessibilityChildren([statusTitle])
        statusText.setAccessibilityChildrenInNavigationOrder([statusTitle])
    }

    /// - Parameter stage: The upload or filing text and controls that need space.
    /// - Returns: A hidden, non-accessible native stack that reserves the tallest stage.
    private func statusSizing(_ stage: FeedbackSendingStage) -> NSStackView {
        let title = NSTextField(wrappingLabelWithString: stage.title(for: model.draft.kind))
        title.font = statusTitle.font
        title.alignment = .center
        title.maximumNumberOfLines = 0
        title.lineBreakMode = .byWordWrapping
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        var views: [NSView] = [title]
        if let detail = stage.subtitle(for: model.draft.kind) {
            let subtitle = NSTextField(wrappingLabelWithString: detail)
            subtitle.font = statusDetail.font
            subtitle.alignment = .center
            subtitle.maximumNumberOfLines = 0
            subtitle.lineBreakMode = .byWordWrapping
            subtitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            views.append(subtitle)
        } else {
            let bar = NSView()
            bar.heightAnchor.constraint(equalToConstant: progress.fittingSize.height).isActive = true
            let button = NSView()
            button.heightAnchor.constraint(equalToConstant: stop.fittingSize.height).isActive = true
            views += [bar, button]
        }
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = statusText.spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        // A hidden AppKit stack contributes no measured height. Keep it in layout, but
        // never paint or expose its copies, so both stages reserve the same spinner position.
        stack.alphaValue = 0
        stack.setAccessibilityElement(false)
        stack.setAccessibilityChildren([])
        for item in views {
            item.setAccessibilityElement(false)
            item.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor).isActive = true
        }
        return stack
    }

    func controlTextDidChange(_ notification: Notification) {
        if notification.object as? NSTextField === titleField { model.title = titleField.stringValue }
        render()
    }

    func textDidChange(_ notification: Notification) {
        if notification.object as? NSTextView === descriptionField { model.descriptionText = descriptionField.string }
        if notification.object as? NSTextView === reproField { model.reproSteps = reproField.string }
        if notification.object as? NSTextView === expectedField { model.expectedBehavior = expectedField.string }
        render()
    }

    private func render() {
        if titleField.stringValue != model.title { titleField.stringValue = model.title }
        submit.isEnabled = model.canSubmit
        validation.stringValue = model.draft.validationIssue?.message ?? ""
        validation.isHidden = validation.stringValue.isEmpty
        attachmentNotice.stringValue = model.attachmentMessage ?? previewError ?? ""
        attachmentNotice.isHidden = attachmentNotice.stringValue.isEmpty
        cancel.title = model.isFiling ? "Close" : "Cancel"
        renderAttachments()
        let phase = model.phase
        if phase == lastPhase { return }
        lastPhase = phase
        switch phase {
        case .editing, .failed:
            form.isHidden = false
            status.isHidden = true
            spinner.stopAnimation(nil)
            statusStage = nil
            if case let .failed(message) = phase {
                let alert = NSAlert()
                alert.messageText = "Couldn't Send"
                alert.informativeText = message
                alert.addButton(withTitle: "OK")
                if let window = view.window { alert.beginSheetModal(for: window) { [weak self] _ in self?.model.acknowledgeFailure() } }
            }
        case let .submitting(fraction):
            showStatus(.uploading, fraction: fraction)
        case .filing:
            showStatus(.filing, fraction: nil)
        case let .finished(outcome):
            close(notice: FeedbackSentNotice(kind: model.draft.kind, outcome: outcome))
        }
    }

    private func showStatus(_ stage: FeedbackSendingStage, fraction: Double?) {
        let actual = model.attachments.isEmpty ? FeedbackSendingStage.filing : stage
        form.isHidden = true
        status.isHidden = false
        if spinner.isHidden { spinner.isHidden = false }
        if statusStage == nil { spinner.startAnimation(nil) }
        let changed = statusStage != actual
        statusStage = actual
        statusTitle.stringValue = actual.title(for: model.draft.kind)
        statusTitle.setAccessibilityLabel(statusTitle.stringValue)
        statusDetail.stringValue = actual.subtitle(for: model.draft.kind) ?? ""
        statusDetail.setAccessibilityLabel(statusDetail.stringValue)
        statusDetail.isHidden = statusDetail.stringValue.isEmpty
        progress.isHidden = actual != .uploading
        stop.isHidden = actual != .uploading
        if let fraction { progress.doubleValue = fraction * 100 }
        let children: [NSView] = actual == .uploading ? [statusTitle, progress, stop] : [statusTitle, statusDetail]
        statusText.setAccessibilityChildren(children)
        statusText.setAccessibilityChildrenInNavigationOrder(children)
        if changed && NSWorkspace.shared.isVoiceOverEnabled {
            NSAccessibility.post(element: statusTitle, notification: .announcementRequested, userInfo: [.announcement: statusTitle.stringValue])
        }
    }

    private func renderAttachments() {
        let ids = model.attachments.map(\.id)
        guard attachmentKey != ids else {
            for view in attachments.arrangedSubviews {
                for child in view.subviews {
                    if let open = child as? AKFeedbackAttachmentButton { open.isEnabled = model.acceptsMedia }
                    if let remove = child as? AKSettingsAction { remove.setEnabled(model.acceptsMedia) }
                }
            }
            return
        }
        attachmentKey = ids
        previewError = nil
        attachments.arrangedSubviews.forEach { attachments.removeArrangedSubview($0); $0.removeFromSuperview() }
        for (index, attachment) in model.attachments.enumerated() {
            let open = AKFeedbackAttachmentButton(attachment, position: index + 1) { [weak self] in
                guard let self else { return }
                if !NSWorkspace.shared.open(attachment.fileURL) {
                    self.previewError = "Couldn't open \(attachment.filename). Try another app."
                    self.render()
                } else if self.previewError != nil {
                    self.previewError = nil
                    self.render()
                }
            }
            let remove = AKSettingsControls.action("Remove \(attachment.filename)", trailing: "Remove",
                                                   identifier: "fst.settings.feedback.attachment.\(attachment.id).remove") { [weak self] in
                guard let self else { return }
                let next = self.model.attachments.drop(while: { $0.id != attachment.id }).dropFirst().first
                    ?? self.model.attachments.last(where: { $0.id != attachment.id })
                self.model.remove(attachment)
                self.renderAttachments()
                self.view.window?.makeFirstResponder(next.flatMap {
                    AKSettingsControls.find("fst.settings.feedback.attachment.\($0.id)", in: self.view)
                } ?? AKSettingsControls.find("fst.settings.feedback.attach", in: self.view))
            }
            open.isEnabled = model.acceptsMedia
            remove.setEnabled(model.acceptsMedia)
            let row = AKSettingsControls.stack([open, remove], horizontal: true)
            row.setAccessibilityChildren([open, remove])
            row.setAccessibilityChildrenInNavigationOrder([open, remove])
            attachments.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: attachments.widthAnchor).isActive = true
            open.widthAnchor.constraint(greaterThanOrEqualTo: remove.widthAnchor).isActive = true
        }
    }

    @objc private func send() {
        view.window?.makeFirstResponder(nil)
        model.submit(session: context.session, platform: .macos)
        render()
    }

    @objc private func stopSending() {
        let responder = view.window?.firstResponder
        let restoreFocus = responder === stop || responder === stop.cell
        model.cancelSubmit()
        render()
        if restoreFocus { view.window?.makeFirstResponder(submit) }
    }

    @objc private func requestClose() {
        guard !didFinish else { return }
        if let photoPicker {
            dismissPhotoPicker(photoPicker)
            return
        }
        if (model.hasUnsavedInput || !mediaTasks.isEmpty || model.importing > 0 || model.isSubmitting) && !model.isFiling {
            AKSettingsControls.confirm("Discard Changes?", message: "Your text and attached media will be lost.",
                                       cancel: "Keep Editing", confirm: "Discard Changes",
                                       cancelID: "fst.settings.feedback.discard.cancel", confirmID: "fst.settings.feedback.discard.confirm",
                                       from: view.window) { [weak self] confirmed in if confirmed { self?.close(notice: nil) } }
        } else { close(notice: nil) }
    }

    private func close(notice: FeedbackSentNotice?) {
        guard !didFinish else { return }
        prepareDismissal(notice)
        if let sheet, let parent = sheet.sheetParent {
            parent.endSheet(sheet)
        } else {
            completeDismissal()
        }
    }

    private func prepareDismissal(_ notice: FeedbackSentNotice?) {
        didFinish = true
        dismissalNotice = notice
        if let photoPicker { dismissPhotoPicker(photoPicker) }
        filePanel?.close()
        filePanel = nil
        mediaTasks.values.forEach { $0.cancel() }
        mediaTasks.removeAll()
        model.discardMedia()
    }

    private func completeDismissal() {
        guard didFinish, !completionDelivered else { return }
        completionDelivered = true
        sheet = nil
        finished(dismissalNotice)
    }

    /// Presents from the Settings window (not the main window's unrelated selected page).
    /// - Parameter window: The Settings window; when absent, there is no fake success.
    func present(from window: NSWindow?) {
        guard !didFinish, sheet == nil, let window, window.attachedSheet == nil else { return }
        let sheet = AKFeedbackWindow(contentRect: view.frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        sheet.title = title ?? "Feedback"
        sheet.contentViewController = self
        sheet.delegate = self
        sheet.isReleasedWhenClosed = false
        self.sheet = sheet
        window.beginSheet(sheet) { [weak self] _ in
            guard let self else { return }
            if !self.didFinish { self.prepareDismissal(nil) }
            // AppKit clears attachedSheet after invoking the completion handler.
            DispatchQueue.main.async { self.completeDismissal() }
        }
    }

    /// The title-bar Close and File Close use the same unsaved-input policy as Cancel.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard sender === sheet else { return true }
        guard !didFinish else { return true }
        requestClose()
        return false
    }

    /// Also clean up a sheet removed directly, without letting a second callback deliver the result.
    func windowWillClose(_ notification: Notification) {
        guard let sender = notification.object as? NSWindow, sender === sheet else { return }
        guard !didFinish else { return }
        prepareDismissal(nil)
        completeDismissal()
    }

    private func chooseFiles() {
        guard model.acceptsMedia, model.attachments.count < FeedbackLimits.attachments,
              filePanel == nil, photoPicker == nil, let window = view.window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .movie]
        panel.allowsMultipleSelection = true
        filePanel = panel
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, self.filePanel === panel, !self.didFinish else { return }
            if response == .OK {
                self.importFiles(.success(panel.urls)) { [weak self] in
                    guard let self, self.filePanel === panel else { return }
                    self.filePanel = nil
                }
            } else {
                self.filePanel = nil
            }
        }
    }

    /// The system photo picker is out of process and does not request library access.
    private func choosePhotos() {
        guard model.acceptsMedia, model.attachments.count < FeedbackLimits.attachments,
              photoPicker == nil, filePanel == nil, view.window != nil else { return }
        let picker = makePhotoPicker()
        photoPicker = picker
        presentAsSheet(picker)
    }

    /// - Returns: The genuine system picker, limited to the remaining image/video slots.
    func makePhotoPicker() -> PHPickerViewController {
        var configuration = PHPickerConfiguration()
        configuration.selectionLimit = max(1, FeedbackLimits.attachments - model.attachments.count)
        configuration.filter = .any(of: [.images, .videos])
        configuration.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        return picker
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        dismissPhotoPicker(picker)
        receivePhotoProviders(results.map(\.itemProvider))
    }

    /// - Parameter providers: The selected system item providers, staged in selection order.
    func receivePhotoProviders(_ providers: [NSItemProvider]) {
        guard !didFinish, model.acceptsMedia, !providers.isEmpty else { return }
        let id = UUID()
        mediaTasks[id] = Task { [weak self, model] in
            defer { self?.mediaTasks[id] = nil }
            for provider in providers {
                guard !Task.isCancelled else { return }
                _ = await model.importPhoto(provider)
            }
        }
    }

    private func dismissPhotoPicker(_ picker: PHPickerViewController) {
        guard photoPicker === picker else { return }
        photoPicker = nil
        picker.delegate = nil
        if picker.presentingViewController === self { dismiss(picker) }
    }

    private func importFiles(_ result: Result<[URL], Error>, completion: (() -> Void)? = nil) {
        guard !didFinish else { return }
        let id = UUID()
        mediaTasks[id] = Task { [weak self, model] in
            defer { self?.mediaTasks[id] = nil; completion?() }
            await model.importFiles(result)
        }
    }

    override func cancelOperation(_ sender: Any?) { requestClose() }
}

/// The native progress control keeps its 0–100 drawing range and exposes a normalized AX value.
@MainActor
private final class AKFeedbackProgressIndicator: NSProgressIndicator {
    override func accessibilityValue() -> NSNumber? { NSNumber(value: doubleValue / maxValue) }
    override func accessibilityMinValue() -> Any? { NSNumber(value: 0) }
    override func accessibilityMaxValue() -> Any? { NSNumber(value: 1) }
}

/// A native open action with a local thumbnail; the filename remains visible if a preview is unavailable.
@MainActor
private final class AKFeedbackAttachmentButton: NSButton {
    private let attachment: FeedbackAttachment
    private let invoke: () -> Void
    private var thumbnailTask: Task<Void, Never>?

    /// - Parameters:
    ///   - attachment: The scrubbed private copy.
    ///   - position: The current 1-based position in the strip.
    ///   - action: Opens the attachment in the system default app.
    init(_ attachment: FeedbackAttachment, position: Int, action: @escaping () -> Void) {
        self.attachment = attachment
        invoke = action
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        title = attachment.filename
        isBordered = false
        imagePosition = .imageLeading
        imageScaling = .scaleProportionallyUpOrDown
        setButtonType(.momentaryPushIn)
        focusRingType = .exterior
        target = self
        self.action = #selector(open)
        heightAnchor.constraint(greaterThanOrEqualToConstant: 52).isActive = true
        AKLayout.label(self, "fst.settings.feedback.attachment.\(attachment.id)", attachment.accessibilityLabel(position: position), role: .button)
        setAccessibilityHelp("Opens in the default app")
        let fallback = NSImage(systemSymbolName: attachment.isVideo ? "film" : "photo", accessibilityDescription: nil)
        fallback?.size = NSSize(width: 40, height: 40)
        image = fallback
    }

    private func loadThumbnail() {
        thumbnailTask = Task { [weak self, attachment] in
            let image: NSImage?
            if attachment.isVideo {
                let request = QLThumbnailGenerator.Request(
                    fileAt: attachment.fileURL, size: CGSize(width: 40, height: 40),
                    scale: NSScreen.main?.backingScaleFactor ?? 2, representationTypes: .thumbnail
                )
                image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
            } else {
                let url = attachment.fileURL
                let decoded = await Task.detached(priority: .utility) {
                    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil as PreparedArtwork? }
                    let options: [CFString: Any] = [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 120,
                        kCGImageSourceShouldCacheImmediately: true,
                    ]
                    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil as PreparedArtwork? }
                    return PreparedArtwork(image: image)
                }.value
                image = decoded.map { NSImage(cgImage: $0.image, size: NSSize(width: 40, height: 40)) }
            }
            guard !Task.isCancelled, let self, let image else { return }
            image.size = NSSize(width: 40, height: 40)
            self.image = image
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func accessibilityPerformPress() -> Bool { guard isEnabled else { return false }; open(); return true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            thumbnailTask?.cancel()
            thumbnailTask = nil
        } else if thumbnailTask == nil {
            loadThumbnail()
        }
    }

    @objc private func open() { if isEnabled { invoke() } }
}

/// The NSView destination forwards Finder/Photos/Preview drops through the same scrubber.
@MainActor
private final class AKFeedbackDropView: NSView {
    var accepts: () -> Bool = { false }
    var importFiles: ([URL]) -> Void = { _ in }
    private let hint = NSTextField(labelWithString: FeedbackDropAppearance.title)
    private var dropping = false

    func installHighlight() {
        hint.translatesAutoresizingMaskIntoConstraints = false
        hint.font = .preferredFont(forTextStyle: .headline)
        hint.textColor = .labelColor
        hint.drawsBackground = true
        hint.backgroundColor = .windowBackgroundColor
        hint.isHidden = true
        hint.setAccessibilityElement(false)
        addSubview(hint)
        NSLayoutConstraint.activate([
            hint.centerXAnchor.constraint(equalTo: centerXAnchor),
            hint.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16),
        ])
    }

    private func files(_ sender: any NSDraggingInfo) -> [URL] {
        (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL]) ?? []
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let supported = accepts() && files(sender).contains { FeedbackAttachmentPolicy.media(forFilename: $0.lastPathComponent) != nil }
        if dropping != supported {
            dropping = supported
            hint.isHidden = !supported
            needsDisplay = true
        }
        return supported ? .copy : []
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) { clearHighlight() }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        defer { clearHighlight() }
        guard accepts() else { return false }
        let items = files(sender)
        guard !items.isEmpty else { return false }
        importFiles(items)
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard dropping else { return }
        let rect = bounds.insetBy(dx: FeedbackDropAppearance.inset, dy: FeedbackDropAppearance.inset)
        NSColor.controlAccentColor.withAlphaComponent(FeedbackDropAppearance.fillOpacity).setFill()
        let path = NSBezierPath(roundedRect: rect, xRadius: FeedbackDropAppearance.cornerRadius, yRadius: FeedbackDropAppearance.cornerRadius)
        path.fill()
        NSColor.controlAccentColor.setStroke()
        path.lineWidth = FeedbackDropAppearance.borderWidth
        path.stroke()
    }

    private func clearHighlight() {
        dropping = false
        hint.isHidden = true
        needsDisplay = true
    }
}

/// A multiline field leaves Tab for native focus navigation and keeps Option-Tab for a tab.
@MainActor
private final class AKFeedbackTextView: NSTextView {
    override func insertTab(_ sender: Any?) {
        if NSEvent.modifierFlags.contains(.option) { super.insertTab(sender) } else { window?.selectNextKeyView(sender) }
    }

    override func insertBacktab(_ sender: Any?) { window?.selectPreviousKeyView(sender) }
}
#endif
