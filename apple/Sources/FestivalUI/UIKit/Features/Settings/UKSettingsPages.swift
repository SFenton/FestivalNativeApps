#if os(iOS)
import FestivalCore
import FestivalDesign
import FentonUIKit
import UIKit

// MARK: - Privacy policy

/// The policy's effective date and sections (``PrivacyPolicyContent``), shared by the Privacy
/// Policy sheet and the list/detail Settings' inline pane. The caller scrolls and pads it.
@MainActor
enum UKPrivacyPolicyContent {
    /// Builds the content column.
    ///
    /// - Parameters:
    ///   - policy: The policy to show.
    ///   - includeSections: Build all sections immediately for an inline pane.
    /// - Returns: The dated document column.
    static func make(policy: PrivacyPolicy = .current, includeSections: Bool = true) -> UIStackView {
        let column = UIStackView()
        column.axis = .vertical
        column.spacing = 24
        column.alignment = .fill
        column.translatesAutoresizingMaskIntoConstraints = false
        let date = UKLabel(policy.effectiveDateText, style: .subheadline, weight: .semibold)
        date.accessibilityIdentifier = "fst.privacy-policy.effective-date"
        column.addArrangedSubview(date)
        if includeSections {
            for section in policy.sections { append(section, to: column) }
        }
        return column
    }

        /// Appends one complete heading and its selectable paragraphs or bullets in reading order.
        static func append(_ section: PrivacyPolicy.Section, to column: UIStackView) {
            let block = UIStackView()
            block.axis = .vertical
            block.spacing = 10
            let heading = UKLabel(section.title, style: .headline).asHeader()
            heading.accessibilityIdentifier = "fst.privacy-policy.section.\(section.id)"
            block.addArrangedSubview(heading)
            for item in section.blocks {
                switch item {
                case let .paragraph(text):
                    block.addArrangedSubview(
                        UKPolicyTextView(PrivacyPolicy.styledText(text, boldLead: false)))
                case let .bullets(items):
                    let list = UIStackView()
                    list.axis = .vertical
                    list.spacing = 8
                    for bullet in items {
                        let row = UIStackView()
                        row.axis = .horizontal
                        row.alignment = .firstBaseline
                        row.spacing = 8
                        let dot = UKLabel("\u{2022}", style: .body)
                        dot.isAccessibilityElement = false
                        dot.setContentHuggingPriority(.required, for: .horizontal)
                        row.addArrangedSubview(dot)
                        row.addArrangedSubview(
                            UKPolicyTextView(PrivacyPolicy.styledText(bullet, boldLead: true)))
                        list.addArrangedSubview(row)
                    }
                    block.addArrangedSubview(list)
                }
            }
            column.addArrangedSubview(block)
    }
}

/// Selectable policy prose with native inline links; the policy page owns scrolling.
@MainActor
private final class UKPolicyTextView: UITextView {
    private let policyText: AttributedString

    /// Creates a read-only, wrapping paragraph from the policy's styled text.
    ///
    /// - Parameter text: The prose, emphasis and link ranges from the policy contract.
    init(_ text: AttributedString) {
        policyText = text
        super.init(frame: .zero, textContainer: nil)
        isEditable = false
        isSelectable = true
        isScrollEnabled = false
        backgroundColor = .clear
        textContainerInset = .zero
        textContainer.lineFragmentPadding = 0
        linkTextAttributes = [.foregroundColor: BrandUIColors.accentBlue]
        translatesAutoresizingMaskIntoConstraints = false
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
            (view: UKPolicyTextView, _: UITraitCollection) in
            view.applyText()
        }
        applyText()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func applyText() {
        let body = UKFont.font(.body)
        let bold = UKFont.font(.body, weight: .bold)
        let paragraph = NSMutableParagraphStyle()
        // The accessibility font already supplies the reference's line advance.
        if !UKFont.isAccessibilitySize(traitCollection) {
            let leading = UKFont.swiftUILeading(.body, traits: traitCollection).lineSpacing
            paragraph.lineSpacing = (body.lineHeight + leading).rounded() - body.lineHeight
        }
        let result = NSMutableAttributedString()
        for run in policyText.runs {
            let piece = NSMutableAttributedString(string: String(policyText[run.range].characters))
            let strong = run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true
            let whole = NSRange(location: 0, length: piece.length)
            piece.addAttributes([
                .font: strong ? bold : body,
                .foregroundColor: BrandUIColors.textPrimary,
                .paragraphStyle: paragraph,
            ], range: whole)
            if let link = run.link {
                piece.addAttribute(.link, value: link, range: whole)
            }
            result.append(piece)
        }
        attributedText = result
    }
}

/// The Privacy Policy sheet's page (``PrivacyPolicySheet``): the policy in a scroll view, a
/// 680 pt column with 20 pt side padding.
@MainActor
final class UKPrivacyPolicyViewController:
    UIViewController, UKModalScrollProviding, UKScrollReflowSource {
    private let containment = FentonContentContainmentView()
    private let scrollView = UKPinnedFadeScrollView()
    private let policy: PrivacyPolicy
    private lazy var content = UKPrivacyPolicyContent.make(policy: policy, includeSections: false)
    private var rowFade: UKPinnedFadeStack?
    private var fadeObserver: UKAccessibilityObserver?
    private var nextSection = 0
    private var opening: Task<Void, Never>?
    private var settledWidth: CGFloat = 0
    var ukModalScrollView: UIScrollView? { scrollView }

    /// Creates the page.
    ///
    /// - Parameter policy: The policy to show.
    init(policy: PrivacyPolicy = .current) {
        self.policy = policy
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        scrollView.accessibilityIdentifier = "fst.privacy-policy.content"
        // Let the scroll view inset its content without cutting off the sheet's scroll edges.
        scrollView.contentInsetAdjustmentBehavior = .always
        containment.contentInsetsOverride = .zero
        containment.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(containment)
        NSLayoutConstraint.activate([
            containment.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            containment.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            containment.topAnchor.constraint(equalTo: view.topAnchor),
            containment.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        containment.installContentView(scrollView)
        UKSettingsScrollPage.install(
            content, in: scrollView, side: 20, top: 8, bottom: 32,
            readableWidth: scrollView.safeAreaLayoutGuide.widthAnchor
        )
        rowFade = UKPinnedFadeStack(container: content, in: scrollView)
        scrollView.didLayOutRows = { [weak self] in self?.rowFade?.update() }
        fadeObserver = UKAccessibilityObserver { [weak self] in self?.rowFade?.update() }
        ukRegisterScrollReflow(scrollView, source: self)
        if UKAccessibility.reduceMotion || UIAccessibility.isVoiceOverRunning { appendRemainder(); return }
        if nextSection < policy.sections.count { appendNext() }
        opening = Task { [weak self] in
            let frame = UKOpeningFrame()
            while let self, nextSection < policy.sections.count {
                await frame.next()
                guard !Task.isCancelled, nextSection < policy.sections.count else { return }
                appendNext()
            }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let width = scrollView.bounds.width
        if abs(width - settledWidth) > 0.5 {
            settledWidth = width
            if UKSettingsScrollPage.settleWrappedText(in: scrollView) { scrollView.setNeedsLayout() }
        }
        scrollView.ukScrollReflowLayoutDidFinish()
        rowFade?.update()
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        view.layoutIfNeeded()
        while nextSection < policy.sections.count && content.bounds.height < scrollView.bounds.height {
            appendNext()
            scrollView.setNeedsLayout()
            scrollView.layoutIfNeeded()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        opening?.cancel()
        opening = nil
        appendRemainder()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        opening?.cancel()
        opening = nil
    }

    private func appendNext() {
        let section = policy.sections[nextSection]
        nextSection += 1
        UKPrivacyPolicyContent.append(section, to: content)
        scrollView.layoutIfNeeded()
        rowFade?.update()
    }

    private func appendRemainder() {
        while nextSection < policy.sections.count { appendNext() }
    }

    func ukScrollReflowPosition(in scrollView: UIScrollView) -> UKScrollReflowPosition? {
        UKScrollReflowStack.position(
            in: scrollView,
            sections: content.arrangedSubviews.enumerated().map {
                ($0.element.accessibilityIdentifier ?? "privacy-section:\($0.offset)", $0.element)
            }
        )
    }

    func ukScrollReflowFrame(
        for anchor: UKScrollReflowAnchor, in scrollView: UIScrollView
    ) -> CGRect? {
        UKScrollReflowStack.frame(for: anchor, in: scrollView)
    }

    /// Presents the policy as a large sheet.
    ///
    /// - Parameter presenter: The controller to present from.
    static func present(from presenter: UIViewController) {
        let page = UKPrivacyPolicyViewController()
        presenter.traitCollection.performAsCurrent { page.loadViewIfNeeded() }
        UKSheet.present(
            page, from: presenter, title: PrivacyPolicy.current.title,
            closeIdentifier: "fst.privacy-policy.close", size: .large
        )
    }
}

// MARK: - Licenses

/// `/settings/licenses` (``LicensesScreen``): one card listing this app's actual third-party
/// software, each row opening its full license text in a sheet.
@MainActor
final class UKLicensesViewController: UKSettingsScrollPage {
    private let entries: [SoftwareLicense]
    private lazy var background = UKBackgroundRegistration(session: context.session, mode: .carousel)

    /// Creates the page.
    ///
    /// - Parameters:
    ///   - context: The page's context.
    ///   - entries: Rows to list; the app's real manifest by default.
    init(context: UKContext, entries: [SoftwareLicense] = LicenseManifest.thirdPartySoftware) {
        self.entries = entries
        super.init(context: context)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        ukSetPageTitle("Licenses")
        let section = UKGroupSectionView("Third-Party Software", subtitle: "Open source packages bundled in this build.")
        if entries.isEmpty {
            let note = UKFootnoteLabel(
                "This build has no external Swift package dependencies — every module (FestivalCore, "
                    + "FestivalDesign, FestivalUI) is first-party. This list updates the day one is added."
            )
            note.accessibilityIdentifier = "fst.licenses.empty"
            section.setRows([note])
        } else {
            section.setRows(entries.map(licenseRow))
        }
        setCards([section])
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        background.viewWillAppear()
        ukInstallAccountItems()
        if let section = column.arrangedSubviews.first, section.alpha == 1 {
            UKFadeIn.fadeIn(section, staggerIndex: 0)
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        background.viewDidDisappear()
    }

    private func licenseRow(_ entry: SoftwareLicense) -> UIView {
        let control = UIControl()
        control.translatesAutoresizingMaskIntoConstraints = false
        let name = UKLabel(entry.name, style: .body, weight: .semibold)
        let role = UKLabel(entry.versionOrRole, style: .footnote)
        let texts = UIStackView(arrangedSubviews: [name, role])
        texts.axis = .vertical
        texts.spacing = 2
        let type = UKLabel(entry.licenseType, style: .caption1, weight: .semibold, lines: 1)
        let pill = UIView()
        pill.backgroundColor = BrandUIColors.surfaceFrosted
        pill.layer.cornerRadius = 12
        type.translatesAutoresizingMaskIntoConstraints = false
        pill.addSubview(type)
        NSLayoutConstraint.activate([
            type.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 8), type.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -8),
            type.topAnchor.constraint(equalTo: pill.topAnchor, constant: 4), type.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -4),
        ])
        pill.setContentHuggingPriority(.required, for: .horizontal)
        let chevron = UIImageView(image: UIImage(systemName: "chevron.forward"))
        chevron.preferredSymbolConfiguration = UIImage.SymbolConfiguration(font: UKFont.font(.footnote, weight: .semibold))
        chevron.tintColor = BrandUIColors.textPrimary
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [texts, pill, chevron])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 12
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        control.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: control.leadingAnchor), row.trailingAnchor.constraint(equalTo: control.trailingAnchor),
            row.topAnchor.constraint(equalTo: control.topAnchor), row.bottomAnchor.constraint(equalTo: control.bottomAnchor),
        ])
        control.isAccessibilityElement = true
        control.accessibilityTraits = .button
        control.accessibilityLabel = "\(entry.name), \(entry.versionOrRole), \(entry.licenseType)"
        control.accessibilityHint = "Shows the full license text"
        control.accessibilityIdentifier = "fst.licenses.\(entry.id)"
        control.addAction(UIAction { [weak self, weak control] _ in
            guard let self else { return }
            UKSheet.present(
                UKLicenseDetailViewController(entry: entry), from: self, title: "\(entry.name) · \(entry.licenseType)",
                closeIdentifier: "fst.licenses.close", size: .large
            )
            control?.accessibilityViewIsModal = false
        }, for: .touchUpInside)
        return control
    }
}

/// Full license text for one entry (``LicenseDetailSheet``).
@MainActor
final class UKLicenseDetailViewController: UIViewController, UKModalScrollProviding {
    private let entry: SoftwareLicense
    private let text = UITextView()
    var ukModalScrollView: UIScrollView? { text }

    /// Creates the page.
    ///
    /// - Parameter entry: The license to show.
    init(entry: SoftwareLicense) {
        self.entry = entry
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        text.isEditable = false
        text.backgroundColor = .clear
        text.textContainerInset = UIEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        text.adjustsFontForContentSizeCategory = true
        text.translatesAutoresizingMaskIntoConstraints = false
        let mono = UKFont.font(.footnote, monospaced: true)
        let result = NSMutableAttributedString()
        if let url = entry.url {
            result.append(NSAttributedString(string: url.absoluteString + "\n\n", attributes: [
                .font: UKFont.font(.footnote), .link: url,
            ]))
        }
        result.append(NSAttributedString(string: entry.licenseText, attributes: [
            .font: mono, .foregroundColor: BrandUIColors.textPrimary,
        ]))
        text.attributedText = result
        text.linkTextAttributes = [.foregroundColor: BrandUIColors.accentBlue]
        view.addSubview(text)
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: view.leadingAnchor), text.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            text.topAnchor.constraint(equalTo: view.topAnchor), text.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }
}
#endif
