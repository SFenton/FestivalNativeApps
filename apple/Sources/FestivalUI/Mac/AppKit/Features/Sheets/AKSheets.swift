#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore

// MARK: - Sheet factory

/// The native Mac sheets. Features own their content; the shell queues these controllers.
@MainActor
enum AKSheets {
    /// - Parameter context: The active shell and shared session.
    /// - Returns: The global song, player and band search.
    static func search(context: AKContext) -> NSViewController {
        AKSearchSheetController(targets: .global, context: context)
    }

    /// - Parameter context: The active shell and shared session.
    /// - Returns: The player and band discovery sheet.
    static func profile(context: AKContext) -> NSViewController {
        AKSearchSheetController(targets: .profiles, context: context)
    }

    /// - Parameter context: The active shell and shared session.
    /// - Returns: The selected player's notifications.
    static func notifications(context: AKContext) -> NSViewController {
        AKNotificationsSheetController(context: context)
    }

    /// - Parameter context: The active shell and shared session.
    /// - Returns: The current changelog, with dismissal persisted once.
    static func whatsNew(context: AKContext) -> NSViewController {
        AKWhatsNewSheetController(context: context)
    }

    /// The automatic guide; an explicit replay uses ``replayFirstRun(page:context:)``.
    /// - Parameters:
    ///   - page: The page the guide explains.
    ///   - context: The active shell and shared session.
    /// - Returns: The native carousel; an empty guide has no presentation.
    static func firstRun(page: FirstRunPageKey, context: AKContext) -> NSViewController {
        AKFirstRunSheetController(page: page, context: context)
    }

    /// Opens the full ungated guide for Settings without clearing earlier seen state.
    /// - Parameters:
    ///   - page: The guide to replay.
    ///   - context: The active shell and shared session.
    /// - Returns: The guide, or nil when another carousel owns the shared slot.
    static func replayFirstRun(page: FirstRunPageKey, context: AKContext) -> NSViewController? {
        guard let slides = context.session.firstRunCenter.beginReplay(page) else { return nil }
        return AKFirstRunSheetController(page: page, slides: slides, context: context)
    }

    /// Confirms deselection before clearing the selected player and its dependent routes.
    /// - Parameters:
    ///   - context: The shared session and shell.
    ///   - window: The sheet or window to attach the alert to.
    static func confirmDeselect(context: AKContext, from window: NSWindow?) {
        guard context.session.selectedPlayer != nil else { return }
        let alert = NSAlert()
        alert.messageText = "Deselect Profile?"
        alert.informativeText = "Scores and profile-only content will be hidden; app Settings stay saved."
        alert.addButton(withTitle: "Deselect Profile")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        let perform = {
            context.session.deselectPlayer()
            if context.navigator == nil { return }
            context.navigator?.select(.songs)
        }
        if let window {
            alert.beginSheetModal(for: window) { response in
                if response == .alertFirstButtonReturn { perform() }
            }
        } else if alert.runModal() == .alertFirstButtonReturn {
            perform()
        }
    }
}

// MARK: - Sheet chrome

/// Native modal framing shared by the sheets in this feature; the system owns the window.
@MainActor
class AKSheetsController: NSViewController {
    let context: AKContext
    let heading: String
    let closeID: String
    let sheetSize: NSSize
    var resizable = false
    private(set) var closeButton: NSButton!
    private let body = NSView()
    private var appeared = false
    var onSheetClose: (() -> Void)?

    /// - Parameters:
    ///   - heading: The short title announced before the sheet's content.
    ///   - closeID: The stable close identifier.
    ///   - size: The sheet's preferred content size.
    ///   - context: The active shell and shared session.
    init(heading: String, closeID: String, size: NSSize, context: AKContext) {
        self.context = context
        self.heading = heading
        self.closeID = closeID
        self.sheetSize = size
        super.init(nibName: nil, bundle: nil)
        title = heading
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func loadView() {
        view = NSView(frame: NSRect(origin: .zero, size: sheetSize))
        preferredContentSize = sheetSize
        let title = NSTextField(labelWithString: heading)
        title.font = .preferredFont(forTextStyle: .title2)
        AKLayout.label(title, closeID + ".title", heading, role: .staticText)
        title.setAccessibilityRole(.staticText)
        title.setAccessibilityRoleDescription("heading")
        title.translatesAutoresizingMaskIntoConstraints = false
        closeButton = NSButton(title: "Close", target: self, action: #selector(closeSheet))
        closeButton.bezelStyle = .rounded
        AKLayout.label(closeButton, closeID, "Close", role: .button)
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        body.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(title)
        view.addSubview(closeButton)
        view.addSubview(body)
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            title.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            closeButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            closeButton.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            closeButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 64),
            closeButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 28),
            body.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            body.topAnchor.constraint(equalTo: closeButton.bottomAnchor, constant: 12),
            body.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        view.setAccessibilityIdentifier(closeID.split(separator: ".").dropLast().joined(separator: ".") + ".surface")
        view.setAccessibilityRole(.group)
        view.setAccessibilityLabel(heading)
        view.setAccessibilityElement(false)
        buildBody(in: body)
        if let closeButton {
            view.setAccessibilityChildren([title, body, closeButton])
            view.setAccessibilityChildrenInNavigationOrder([title, body, closeButton])
        }
    }

    /// - Parameter container: The area below the sheet title and Close.
    func buildBody(in container: NSView) {}

    /// The initial focus belongs to the content, not to the window's Close button.
    func initialFocus() -> NSView? { closeButton }

    override func viewDidAppear() {
        super.viewDidAppear()
        guard !appeared else { return }
        appeared = true
        if resizable, let window = view.window {
            window.styleMask.insert(.resizable)
            window.minSize = NSSize(width: 560, height: 520)
        }
        if let focus = initialFocus() { view.window?.makeFirstResponder(focus) }
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        if appeared { onSheetClose?(); onSheetClose = nil }
        appeared = false
    }

    override func cancelOperation(_ sender: Any?) { closeSheet() }

    /// Dismisses through the shell (which restores focus and serializes subsequent sheets).
    @objc func closeSheet() {
        onSheetClose?()
        onSheetClose = nil
        context.navigator?.dismissSheet()
    }

    /// Dismisses and then navigates without starting a second transition in the sheet.
    /// - Parameter route: The destination on the current section.
    func open(_ route: AppRoute) {
        closeSheet()
        context.navigator?.push(route)
    }
}

#endif
