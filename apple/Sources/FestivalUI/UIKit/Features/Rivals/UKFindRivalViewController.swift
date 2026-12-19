#if os(iOS)
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Navigation inside a sheet

/// What a page pushed inside a sheet asks of its host (``UKNavigating``): pushes stay in
/// the sheet's own navigation stack, as the SwiftUI Find Rival sheet pushes inside its own
/// `NavigationStack`. Section and shell commands do nothing in a sheet.
@MainActor
final class UKSheetPathNavigator: UKNavigating {
    private weak var navigation: UINavigationController?
    private let context: UKContext

    /// Creates the navigator.
    ///
    /// - Parameters:
    ///   - navigation: The sheet's stack.
    ///   - context: The sheet's context; pages pushed get a copy that names this navigator.
    init(navigation: UINavigationController, context: UKContext) {
        self.navigation = navigation
        self.context = context
    }

    private func page(for route: AppRoute) -> UIViewController {
        UKRouteDestination.make(route, context: context.with { $0.navigator = self; $0.surface = .sheet })
    }

    func push(_ route: AppRoute) { navigation?.pushViewController(page(for: route), animated: true) }
    func pop() { navigation?.popViewController(animated: true) }

    func replaceTop(with route: AppRoute) {
        guard let navigation else { return }
        var stack = navigation.viewControllers
        guard !stack.isEmpty else { return }
        stack[stack.count - 1] = page(for: route)
        navigation.setViewControllers(stack, animated: false)
    }

    func select(_ section: FestivalSection) {}
    func openDrawer() {}
    func presentProfile() {}
}

// MARK: - Find Rival

/// "Find Rival" search sheet (``FindRivalSheet``): a player search over the public account
/// search (`GET /api/account/search`), debounced 250 ms, whose chosen result pushes that
/// player's Rival Detail inside the sheet with no scope (Settings derive it).
final class UKFindRivalViewController: UKFormViewController, UITextFieldDelegate {
    private enum Phase {
        case enterQuery
        case loading
        case results([PlayerSearchResult])
        case failed(ServiceIssue)
    }

    private let context: UKContext
    private let field = UISearchTextField()
    private let stateHost = UIView()
    private let resultsGroup = UKGroupSectionView(surface: .form)
    private var phase = Phase.enterQuery
    private var searchTask: Task<Void, Never>?
    private var navigator: UKSheetPathNavigator?

    /// Creates the sheet's page.
    ///
    /// - Parameter context: The sheet's context.
    init(context: UKContext) {
        self.context = context
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { searchTask?.cancel() }

    override var scrollsAboveKeyboard: Bool { true }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if navigator == nil, let navigation = navigationController {
            navigator = UKSheetPathNavigator(navigation: navigation, context: context)
        }
        if case .enterQuery = phase, field.text?.isEmpty ?? true { field.becomeFirstResponder() }
    }

    override func build() {
        scroll.accessibilityIdentifier = "fst.rivals.findRival.form"
        scroll.keyboardDismissMode = .none
        stack.spacing = 16
        configureSearch()
        stack.addArrangedSubview(field)
        stack.addArrangedSubview(stateHost)
        stack.addArrangedSubview(resultsGroup)
        render()
    }

    // MARK: Search field

    private func configureSearch() {
        field.delegate = self
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.returnKeyType = .search
        field.placeholder = "Find Rival"
        field.clearButtonMode = .whileEditing
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.textColor = BrandUIColors.textPrimary
        field.accessibilityLabel = "Find Rival"
        field.accessibilityIdentifier = "fst.rivals.findRival.search"
        field.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        field.addAction(UIAction { [weak self] _ in self?.queryChanged() }, for: .editingChanged)
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    private func queryChanged() {
        phase = .enterQuery
        render()
        let top = CGPoint(x: 0, y: -scroll.adjustedContentInset.top)
        scroll.setContentOffset(top, animated: false)
        scheduleSearch()
    }

    // MARK: Search

    private func scheduleSearch() {
        searchTask?.cancel()
        let term = (field.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard term.count >= 2 else { return }
        phase = .loading
        render()
        let session = context.session
        searchTask = Task { @MainActor [weak self] in
            let next: Phase
            do {
                try await Task.sleep(for: .milliseconds(250))
                try session.requireOnline(.playerSearch)
                let response = try await session.client().searchPlayers(query: term)
                try Task.checkCancellation()
                next = .results(response.results)
            } catch is CancellationError {
                return
            } catch let error as URLError where error.code == .cancelled {
                return
            } catch {
                guard !Task.isCancelled else { return }
                next = .failed(ServiceIssue(error))
            }
            guard let self else { return }
            self.phase = next
            self.render()
        }
    }

    // MARK: Results

    private func render() {
        switch phase {
        case .enterQuery:
            let label = UKStateSubtitleLabel("Enter at least two characters to search for a rival.")
            label.accessibilityIdentifier = "fst.rivals.findRival.hint"
            showState(Self.inset(label, vertical: 24))
        case .loading:
            let loading = UKLoadingView(
                accessibilityLabel: "Searching Players", identifier: "fst.rivals.findRival.loading"
            )
            showState(Self.centred(loading, vertical: 24))
        case let .results(results):
            if results.isEmpty {
                let empty = UKEmptyStateView(
                    "No player results found",
                    subtitle: "Check the spelling or try another player name.",
                    placement: .inline, reading: .combined, identifier: "fst.rivals.findRival.empty"
                )
                showState(empty)
            } else {
                showResults(results)
            }
        case let .failed(issue):
            let status = UKServiceStatusInlineView(
                issue, scope: "find-rival-search", fallbackTitle: "Player search unavailable"
            ) { [weak self] in self?.scheduleSearch() }
            status.accessibilityIdentifier = "fst.rivals.findRival.error"
            showState(Self.inset(status, vertical: 16))
        }
    }

    private func showResults(_ results: [PlayerSearchResult]) {
        resultsGroup.setRows(results.map(resultRow))
        stateHost.isHidden = true
        resultsGroup.isHidden = false
        scroll.layoutIfNeeded()
        updateRowFade()
    }

    private func resultRow(_ player: PlayerSearchResult) -> UIView {
        let symbol = UIImageView(image: UIImage(systemName: "person.crop.circle"))
        symbol.tintColor = BrandUIColors.textPrimary
        symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .body)
        symbol.adjustsImageSizeForAccessibilityContentSizeCategory = true
        symbol.contentMode = .scaleAspectFit
        symbol.isAccessibilityElement = false
        let label = UKRowLabel(player.displayName)
        let row = UIStackView(arrangedSubviews: [symbol, label])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        row.isUserInteractionEnabled = false
        row.accessibilityElementsHidden = true
        let button = UIButton(type: .system)
        button.addSubview(row)
        NSLayoutConstraint.activate([
            symbol.widthAnchor.constraint(equalToConstant: 24),
            symbol.heightAnchor.constraint(equalTo: symbol.widthAnchor),
            row.leadingAnchor.constraint(equalTo: button.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: button.trailingAnchor),
            row.topAnchor.constraint(equalTo: button.topAnchor),
            row.bottomAnchor.constraint(equalTo: button.bottomAnchor),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
        button.accessibilityLabel = "View rivalry with \(player.displayName)"
        button.accessibilityIdentifier = "fst.rivals.findRival.result.\(player.accountId)"
        button.addAction(UIAction { [weak self] _ in
            self?.field.resignFirstResponder()
            self?.navigator?.push(.rivalDetail(rivalId: player.accountId, name: player.displayName, scope: nil))
        }, for: .primaryActionTriggered)
        return button
    }

    private func showState(_ view: UIView) {
        stateHost.subviews.forEach { $0.removeFromSuperview() }
        view.translatesAutoresizingMaskIntoConstraints = false
        stateHost.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: stateHost.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: stateHost.trailingAnchor),
            view.topAnchor.constraint(equalTo: stateHost.topAnchor),
            view.bottomAnchor.constraint(equalTo: stateHost.bottomAnchor),
        ])
        stateHost.isHidden = false
        resultsGroup.isHidden = true
        scroll.layoutIfNeeded()
        updateRowFade()
    }

    private static func centred(_ view: UIView, vertical: CGFloat) -> UIView {
        let holder = UIView()
        view.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(view)
        NSLayoutConstraint.activate([
            view.centerYAnchor.constraint(equalTo: holder.centerYAnchor),
            view.leadingAnchor.constraint(greaterThanOrEqualTo: holder.leadingAnchor, constant: 16),
            view.trailingAnchor.constraint(lessThanOrEqualTo: holder.trailingAnchor, constant: -16),
            view.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
            holder.heightAnchor.constraint(greaterThanOrEqualTo: view.heightAnchor, constant: vertical * 2),
        ])
        return holder
    }

    private static func inset(_ view: UIView, vertical: CGFloat) -> UIView {
        let holder = UIView()
        view.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: 16),
            view.trailingAnchor.constraint(equalTo: holder.trailingAnchor, constant: -16),
            view.topAnchor.constraint(equalTo: holder.topAnchor, constant: vertical),
            view.bottomAnchor.constraint(equalTo: holder.bottomAnchor, constant: -vertical),
        ])
        return holder
    }
}
#endif
