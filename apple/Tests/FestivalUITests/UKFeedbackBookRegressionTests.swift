#if os(iOS)
import FestivalCore
import PhotosUI
import Testing
import UIKit
@testable import FestivalUI

// MARK: - Mounted feedback panes

/// The native counterpart of `FeedbackFormPanesHostedTests` (R17 T0844, #373).
@MainActor
@Suite("UIKit feedback book-pose regressions", .serialized)
struct UKFeedbackBookRegressionTests {
    private let windowSize = CGSize(width: 951, height: 669)
    private let fold = CGRect(x: 455, y: 0, width: 40, height: 669)
    private let sheet = CGRect(x: 40, y: 0, width: 831, height: 669)

    @Test("R17 T0844: opening the real feedback Photo Library starts after the book-pose fold")
    func openingTheNativeLibraryStartsAfterTheFold() throws {
        let host = try mount()
        defer { host.close() }
        let panes = try #require(find(UKHingeColumnsView.self, in: host.form.view))
        let scroll = try #require(panes.leadingContent.subviews.first as? UKPinnedFadeScrollView)
        let attach = try #require(find("fst.settings.feedback.attach", in: panes.leadingContent) as? UIButton)

        #expect(host.form.ukWindowLayout.pose == .partiallyFolded)
        #expect(host.form.ukWindowLayout.splitHinge == fold)
        #expect(!panes.showsTrailingContent)
        #expect(panes.trailingContent.isHidden)
        #expect(host.form.children.isEmpty)
        #expect(host.form.presentedViewController == nil)
        #expect(frame(panes.leadingContent) == sheet)
        #expect(frame(scroll) == sheet)
        #expect(frame(scroll).maxX > fold.maxX)
        #expect(attach.isAccessibilityElement)
        #expect(attach.accessibilityTraits.contains(.button))
        #expect(attach.configuration?.title == "Attach Media")
        #expect((attach.accessibilityLabel ?? attach.titleLabel?.text) == "Attach Media")
        #expect(attach.showsMenuAsPrimaryAction)

        let photo = try #require(try action("Photo Library", in: attach))
        #expect(photo.accessibilityIdentifier == "fst.settings.feedback.attach.media")
        #expect(try action("Choose File…", in: attach)?.accessibilityIdentifier == "fst.settings.feedback.attach.files")
        photo.performWithSender(nil, target: nil)
        host.layout()

        #expect(panes.showsTrailingContent)
        #expect(!panes.trailingContent.isHidden)
        #expect(host.form.presentedViewController == nil)
        let library = try #require(host.form.children.first as? UKFeedbackPhotoLibrary)
        #expect(library.parent === host.form)
        #expect(library.view.superview === panes.trailingContent)
        #expect(library.view.accessibilityIdentifier == "fst.settings.feedback.library")
        #expect(library.view.accessibilityContainerType == .semanticGroup)
        #expect(panes.subviews == [panes.leadingContent, panes.trailingContent])
        #expect(frame(panes.leadingContent) == CGRect(x: sheet.minX, y: 0, width: fold.minX - sheet.minX, height: sheet.height))
        #expect(frame(panes.trailingContent) == CGRect(x: fold.maxX, y: 0, width: sheet.maxX - fold.maxX, height: sheet.height))
        #expect(frame(scroll) == frame(panes.leadingContent))
        #expect(frame(library.view).minX == frame(panes.trailingContent).minX)
        #expect(frame(library.view).width == frame(panes.trailingContent).width)
        #expect(frame(library.view).minY == safeFrame(host.form).minY)
        #expect(frame(library.view).maxY == safeFrame(host.form).maxY)
        #expect(frame(library.view).minX > frame(scroll).maxX)
        #expect(abs(frame(panes.leadingContent).maxX - fold.minX) <= 0.5)
        #expect(abs(frame(library.view).minX - fold.maxX) <= 0.5)
        #expect(try action("Hide Photo Library", in: attach)?.accessibilityIdentifier == "fst.settings.feedback.attach.media")
        #expect(try action("Photo Library", in: attach) == nil)

        let header = try #require(library.view.subviews.compactMap { $0 as? UIStackView }.first?.arrangedSubviews.first as? UIStackView)
        let heading = try #require(header.arrangedSubviews.first as? UKLabel)
        let hide = try #require(header.arrangedSubviews.last as? UIButton)
        #expect(heading.text == "Photo Library")
        #expect(heading.isAccessibilityElement)
        #expect((heading.accessibilityLabel ?? heading.text) == "Photo Library")
        #expect(heading.accessibilityTraits.contains(.header))
        #expect(header.arrangedSubviews == [heading, hide])
        #expect(hide.configuration?.title == "Hide")
        #expect(hide.accessibilityIdentifier == "fst.settings.feedback.library.hide")
        #expect(hide.accessibilityLabel == "Hide Photo Library")
        #expect(hide.isAccessibilityElement)
        #expect(hide.accessibilityTraits.contains(.button))
        #expect(hide.bounds.width >= 44 && hide.bounds.height >= 44)
        #expect(frame(heading).maxX <= frame(hide).minX)
        #expect(frame(heading).minX >= fold.maxX)
        #expect(frame(hide).maxX <= sheet.maxX)

        let picker = try #require(library.children.first as? PHPickerViewController)
        #expect(picker.parent === library)
        #expect(picker.view.superview === library.view.subviews.compactMap { $0 as? UIStackView }.first)
        #expect(frame(picker.view).minX >= fold.maxX)
        #expect(frame(picker.view).maxX <= sheet.maxX)

        hide.sendActions(for: .primaryActionTriggered)
        host.layout()
        #expect(!panes.showsTrailingContent)
        #expect(panes.trailingContent.isHidden)
        #expect(host.form.presentedViewController == nil)
        #expect(frame(scroll) == sheet)
        #expect(host.form.children.first === library)
        #expect(library.view.superview === panes.trailingContent)
        #expect(try action("Photo Library", in: attach) != nil)
        #expect(try action("Hide Photo Library", in: attach) == nil)

        try #require(try action("Photo Library", in: attach)).performWithSender(nil, target: nil)
        host.layout()
        #expect(panes.showsTrailingContent)
        #expect(host.form.children.count == 1)
        #expect(host.form.children.first === library)
        #expect(library.children.first === picker)
        #expect(frame(library.view).minX == frame(panes.trailingContent).minX)
        #expect(frame(library.view).width == frame(panes.trailingContent).width)
        #expect(abs(frame(library.view).minX - fold.maxX) <= 0.5)
    }

    @Test("R17 T0844: the native library keeps its heading and Hide target readable at AX5 on the trailing side")
    func libraryRemainsAccessibleAtAX5() throws {
        let host = try mount()
        defer { host.close() }
        let panes = try #require(find(UKHingeColumnsView.self, in: host.form.view))
        let attach = try #require(find("fst.settings.feedback.attach", in: panes.leadingContent) as? UIButton)
        try #require(try action("Photo Library", in: attach)).performWithSender(nil, target: nil)
        host.layout()

        let library = try #require(host.form.children.first as? UKFeedbackPhotoLibrary)
        let header = try #require(library.view.subviews.compactMap { $0 as? UIStackView }.first?.arrangedSubviews.first as? UIStackView)
        let heading = try #require(header.arrangedSubviews.first as? UKLabel)
        let hide = try #require(header.arrangedSubviews.last as? UIButton)
        let standardHeading = heading.font.pointSize
        let standardTarget = hide.bounds.size

        host.form.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        heading.updateTraitsIfNeeded()
        hide.updateTraitsIfNeeded()
        host.layout()

        #expect(heading.font.pointSize > standardHeading * 1.35)
        #expect(heading.text == "Photo Library")
        #expect(heading.accessibilityTraits.contains(.header))
        #expect(heading.bounds.height >= heading.intrinsicContentSize.height - 0.5)
        #expect(hide.accessibilityLabel == "Hide Photo Library")
        #expect(hide.accessibilityTraits.contains(.button))
        #expect(hide.bounds.width >= 44 && hide.bounds.height >= 44)
        #expect(hide.bounds.height >= standardTarget.height)
        #expect(frame(heading).maxX <= frame(hide).minX)
        #expect(frame(heading).minX >= fold.maxX)
        #expect(frame(hide).maxX <= sheet.maxX)
        #expect(abs(frame(panes.leadingContent).maxX - fold.minX) <= 0.5)
        #expect(abs(frame(library.view).minX - fold.maxX) <= 0.5)
        #expect(frame(library.view).height == safeFrame(host.form).height)
    }

    // MARK: - Host

    private struct Host {
        let window: UIWindow
        let form: UKFeedbackFormViewController

        func layout() {
            form.view.setNeedsLayout()
            window.layoutIfNeeded()
            form.view.layoutIfNeeded()
        }

        func close() {
            form.willMove(toParent: nil)
            form.view.removeFromSuperview()
            form.removeFromParent()
            window.rootViewController = nil
            window.isHidden = true
        }
    }

    /// Mounts the actual form under a shell with a deterministic Duo layout, not a stand-in pane.
    private func mount() throws -> Host {
        let window = UIWindow(frame: CGRect(origin: .zero, size: windowSize))
        let outer = UIViewController()
        outer.traitOverrides.preferredContentSizeCategory = .large
        window.rootViewController = outer
        window.makeKeyAndVisible()

        let layout = DeviceLayout.resolve(LayoutSignals(
            uikitSize: windowSize, widthClass: .regular, heightClass: .regular,
            safeArea: .zero, verticalBarIsLeading: false, hinge: .partiallyOpen,
            occlusions: [], divisions: [fold], hinges: [fold], usesSidebarShell: false
        ))
        let shell = UKRootViewController()
        shell.layout = layout
        shell.layoutOverride = layout
        shell.shellState.layout = layout
        shell.view = UIView(frame: outer.view.bounds)
        outer.addChild(shell)
        outer.view.addSubview(shell.view)
        shell.didMove(toParent: outer)

        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let form = UKFeedbackFormViewController(kind: .bug, session: session, onSent: { _ in })
        form.traitOverrides.preferredContentSizeCategory = .large
        shell.addChild(form)
        form.view.frame = sheet
        shell.view.addSubview(form.view)
        form.didMove(toParent: shell)
        let host = Host(window: window, form: form)
        host.layout()
        return host
    }

    /// The native button's action; invoking it does not open a system menu or automate a picker.
    private func action(_ title: String, in button: UIButton) throws -> UIAction? {
        let menu = try #require(button.menu)
        return menu.children.compactMap { $0 as? UIAction }.first { $0.title == title }
    }

    /// Converts a real mounted view to window coordinates (the fold uses those coordinates).
    private func frame(_ view: UIView) -> CGRect {
        view.convert(view.bounds, to: nil)
    }

    /// The native library pins to the form's safe vertical edges, not the pane's raw bounds.
    private func safeFrame(_ form: UIViewController) -> CGRect {
        form.view.convert(form.view.safeAreaLayoutGuide.layoutFrame, to: nil)
    }

    /// Finds a native view without traversing the system picker once it is open.
    private func find<T: UIView>(_ type: T.Type, in root: UIView) -> T? {
        if let match = root as? T { return match }
        return root.subviews.lazy.compactMap { find(type, in: $0) }.first
    }

    /// Finds an identifier in the real form, before any picker is mounted there.
    private func find(_ identifier: String, in root: UIView) -> UIView? {
        if root.accessibilityIdentifier == identifier { return root }
        return root.subviews.lazy.compactMap { find(identifier, in: $0) }.first
    }
}
#endif
