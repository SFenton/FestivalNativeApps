import SwiftUI
import FestivalAppSupport
import FestivalCore
import FestivalDesign

// MARK: - Identifiers

/// Accessibility identifiers of one search surface: `fst.global-search.*` for global
/// search, `fst.profile.*` for the Profiles sheet (issue #600).
struct GlobalSearchIdentifiers: Equatable, Sendable {
    /// Prefix of every identifier, e.g. "fst.global-search".
    let prefix: String
    /// Backoff key prefix of the sections' service-status rows.
    let statusScope: String
    /// The sheet's own text field (macOS profile sheet and the Mac search sheet).
    let field: String
    /// The field's clear button.
    let clear: String
    /// Player rows carry one identifier per account (`fst.profile.result.<accountId>`)
    /// rather than one shared `result.player`.
    let perAccountPlayerRows: Bool

    /// The identifiers for a surface that searches `targets`.
    ///
    /// - Parameter targets: What the surface searches.
    init(_ targets: GlobalSearchTargets) {
        switch targets {
        case .global:
            prefix = "fst.global-search"
            statusScope = "global-search"
            field = "fst.global-search.field"
            clear = "fst.global-search.clear"
            perAccountPlayerRows = false
        case .profiles:
            prefix = "fst.profile"
            statusScope = "profile"
            field = "fst.profile.search"
            clear = "fst.profile.clear"
            perAccountPlayerRows = true
        }
    }

    /// `prefix.suffix`.
    ///
    /// - Parameter suffix: e.g. "scope", "hint", "section.players".
    /// - Returns: The full identifier.
    func callAsFunction(_ suffix: String) -> String { "\(prefix).\(suffix)" }

    /// A player result's identifier.
    ///
    /// - Parameter accountId: The result's account.
    /// - Returns: `result.player`, or `result.<accountId>` on the Profiles sheet.
    func player(_ accountId: String) -> String {
        self(perAccountPlayerRows ? "result.\(accountId)" : "result.player")
    }
}

// MARK: - Results

/// Search results: a scope bar (All · Songs · Players · Bands, or All · Players · Bands
/// on the Profiles sheet, issue #600) over song rows then player rows then band cards,
/// mirroring the web `SearchModal` (`.agents/controls/global-search/spec.md`, pattern
/// `search-scopes`). In "All" each rendered section has its
/// Songs / Players / Bands title (issue #348, section-headers R9); a single scope has
/// none, because the scope bar already names it (issue #299).
///
/// The search field and scope bar sit on top; results, one centred spinner or a centred
/// message fill the rest. Every result is its own `List` row
/// holding one action (`.agents/platforms/apple/architecture.md`, "List rows hold one
/// action"). In wide landscape (``WideColumns``, pattern `wide-columns`, issue #350) a
/// section's cards pair up two per row, row-major, each still its own plain-style
/// button; titles and failure messages stay full width. Placement per layout:
/// `.agents/controls/global-search/ios.md`.
struct GlobalSearchResults: View {
    @Bindable var model: GlobalSearchModel
    let session: FestivalSession
    /// Navigate to a result (Song Detail, player profile or Statistics).
    let open: (AppRoute) -> Void
    /// Draw the sheet's own ``GlobalSearchField``; false where the Search tab's system
    /// `.searchable` field holds the query (issue #92) or its bottom field does (iPhone
    /// Duo inner display, issue #349).
    var showsField = true
    /// The Search tab shows ``BottomSearchField`` (iPhone Duo inner display, issue
    /// #349): the scope bar takes the field's column, so both share their edges (full
    /// width, or the trailing page across a book-pose fold), and result rows fade out
    /// above the field. False elsewhere: 16 pt margins, no bottom fade.
    var hasBottomField = false
    /// ``BottomSearchFieldPlacement/pageHinge(for:)`` for that column.
    var bottomFieldHinge: CGRect?
    /// The bottom field's top in ``bottomFieldSpace``, for the rows' fade.
    var bottomFieldTop: CGFloat?
    /// Coordinate space shared with the bottom field.
    var bottomFieldSpace = "fst.global-search.page"
    /// Result set whose staggered fade has finished: rows the List rebuilds after that
    /// (scrolled away and back) appear without a fade (issue #30).
    @State private var fadeSettledResults: [String]?
    @State private var profileAccess: [String: Bool] = [:]
    @State private var bandAccess: [String: Bool] = [:]
    /// The results surface's size: page width on iOS, the resizable sheet on the Mac.
    @State private var surfaceSize: CGSize = .zero
    @Environment(\.deviceLayout) private var layout

    /// This surface's accessibility identifiers.
    private var ids: GlobalSearchIdentifiers { GlobalSearchIdentifiers(model.targets) }

    var body: some View {
        VStack(spacing: 10) {
            if showsField {
                GlobalSearchField(
                    text: $model.query,
                    prompt: GlobalSearch.prompt(for: model.scope, targets: model.targets),
                    accessibilityLabel: model.targets.fieldLabel,
                    identifier: ids.field, clearIdentifier: ids.clear,
                    submit: { model.submit() }
                )
                .padding(.horizontal, 16)
            }
            // HIG scope bar: a segmented control, broadest scope first.
            Picker("Search Scope", selection: $model.scope) {
                ForEach(model.targets.scopes) { scope in
                    Text(scope.title).tag(scope)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .modifier(GlobalSearchScopeColumn(
                alignsWithBottomField: hasBottomField, hinge: bottomFieldHinge
            ))
            .accessibilityIdentifier(ids("scope"))
            results
        }
        .padding(.top, 8)
        // Rotation or a resize only regroups the rows: the model (and its results) lives
        // above this view, so nothing reloads or fades in again.
        .onGeometryChange(for: CGSize.self) { $0.size } action: { surfaceSize = $0 }
        .task(id: session.syncToken(for: [.offlineData])) {
            for player in model.players { profileAccess[player.accountId] = await session.dataRouter.allowsProfile(player.accountId) }
            for band in model.bands { bandAccess[band.id] = await session.dataRouter.allowsBand(band.bandId) }
        }
        // A container element, so the identifier does not replace its children's own.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(ids("surface"))
        // Speak the result count once results settle; a newer query or scope cancels a
        // pending announcement, so fast typing speaks only the last count.
        .task(id: model.resultAnnouncement) {
            guard let text = model.resultAnnouncement else { return }
            do {
                try await Task.sleep(for: Self.announcementDelay)
            } catch {
                return
            }
            AccessibilityNotification.Announcement(text).post()
        }
    }

    /// Quiet period before announcing, so typing or a second section settling does not
    /// speak intermediate counts.
    static let announcementDelay: Duration = .milliseconds(700)

    /// The area below the scope bar: a centred hint, spinner or empty state, or the rows.
    @ViewBuilder private var results: some View {
        if !model.hasQuery {
            // Issue #299: the hint names what the scope searches, Bands included.
            centeredMessage(GlobalSearch.enterQueryHint(for: model.scope, targets: model.targets))
        } else if model.isSearching {
            // Issue #299: one spinner for the whole area, centred between the scope bar
            // and the field, keyboard or tab bar (HIG Progress indicators: "Display
            // progress indicators in a consistent location").
            searchingIndicator
        } else if model.isEmpty, let state = GlobalSearch.emptyState(
            scope: model.scope, query: model.query, targets: model.targets
        ) {
            // Issue #99: a centred title and subtitle, not an inline row.
            GlobalSearchEmptyStateView(state: state, identifier: ids("hint"))
        } else {
            let sections = model.scope.sections(in: model.targets)
            resultList {
                if sections.contains(.songs) { songRows }
                if sections.contains(.players) { playerRows }
                if sections.contains(.bands) { bandRows }
            }
        }
    }

    /// The one search spinner, centred in the results area.
    private var searchingIndicator: some View {
        FestivalLoadingView(accessibilityLabel: "Searching", placement: .fill)
            .accessibilityIdentifier(ids("loading"))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Web `SearchModal`: every result is its own frosted card, 4pt apart, on the
    /// sheet's standard 16pt margins (batch 6.4 / 6.5: no inset-grouped double inset).
    private func resultList<Rows: View>(@ViewBuilder rows: () -> Rows) -> some View {
        List {
            rows()
        }
        .listStyle(.plain)
        // Section-title rows hug their text (web `section` gap 8pt); cards are taller.
        .environment(\.defaultMinListRowHeight, 0)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
        // iPhone Duo inner display: rows fade out above the bottom field and are not
        // drawn beneath it (scroll-edge R1, issue #349), as on Songs.
        .modifier(BottomSearchFieldFade(
            chromeTop: bottomFieldTop, enabled: hasBottomField, space: bottomFieldSpace
        ))
        // Each result set's fade window (web `SearchModal` `resetRush`): scrolling while
        // it staggers in fades the rest in together (#323).
        .festivalScrollFadeInScope(resetKey: resultFadeKey)
        .task(id: resultFadeKey) {
            let key = resultFadeKey
            let slots = GlobalSearch.staggerSlotTotal(
                scope: model.scope, outcomes: model.outcomes, targets: model.targets
            )
            await FadeStagger.settle(afterRevealing: slots) { fadeSettledResults = key }
        }
    }

    /// Identity of the shown result set: each new set fades in once.
    private var resultFadeKey: [String] {
        model.songs.map(\.id) + model.players.map(\.accountId) + model.bands.map(\.id)
    }

    /// Stagger index for a result row, or -1 (instant) once its result set has settled.
    /// Slots run top to bottom: a section's title in "All", then its rows (web
    /// `SearchModal` stagger).
    ///
    /// - Parameters:
    ///   - section: `.songs`, `.players` or `.bands`.
    ///   - offset: Row position within the section, or nil when unknown.
    /// - Returns: Index to hand `festivalFadeIn(isLoaded:index:)`.
    private func resultFadeIndex(_ section: GlobalSearchScope, offset: Int?) -> Int {
        let outcomes = model.outcomes
        let start = GlobalSearch.staggerStart(
            of: section, scope: model.scope, outcomes: outcomes, targets: model.targets
        )
        let title = GlobalSearch.showsSectionTitle(section, scope: model.scope, outcomes: outcomes) ? 1 : 0
        return FadeStagger.index(
            offset.map { start + title + $0 } ?? Int.max,
            settled: fadeSettledResults == resultFadeKey
        )
    }

    /// One result card's List row chrome.
    private static let cardInsets = EdgeInsets(
        top: GlobalSearchResultLayout.cardVerticalInset, leading: GlobalSearchResultLayout.cardHorizontalInset,
        bottom: GlobalSearchResultLayout.cardVerticalInset, trailing: GlobalSearchResultLayout.cardHorizontalInset
    )

    // MARK: Wide landscape columns

    /// Result cards per row: two in wide landscape (pattern `wide-columns`), else one.
    private var columns: Int {
        #if os(macOS)
        WideColumns.count(size: surfaceSize)
        #else
        WideColumns.count(layout: layout, width: surfaceSize.width > 0 ? surfaceSize.width : nil)
        #endif
    }

    /// One section's result cards as List rows: one card per row, or row-major pairs in
    /// wide landscape whose gutter meets the iPhone Duo hinge (``HingeRow`` page hinge).
    /// Every card keeps its own button, identifier and staggered fade slot.
    ///
    /// - Parameters:
    ///   - items: The section's results, in service order.
    ///   - section: `.songs`, `.players` or `.bands`, for the fade slots.
    ///   - card: One result's card (a single plain-style action).
    /// - Returns: The rows.
    @ViewBuilder
    private func cardRows<Item: Identifiable, Card: View>(
        _ items: [Item], section: GlobalSearchScope, @ViewBuilder card: @escaping (Item) -> Card
    ) -> some View {
        let columns = columns
        if columns > 1 {
            ForEach(WideColumns.rows(items, columns: columns), id: \.first!.id) { row in
                HingeRow(spacing: WideColumns.spacing) {
                    ForEach(row) { item in
                        card(item)
                            .frame(maxWidth: .infinity)
                            .festivalFadeIn(isLoaded: true, index: fadeIndex(of: item, in: items, section: section))
                    }
                    ForEach(row.count..<columns, id: \.self) { _ in
                        Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                    }
                }
                .listRowInsets(Self.cardInsets)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
        } else {
            ForEach(items) { item in
                card(item)
                    .listRowInsets(Self.cardInsets)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    // Each new result set fades in, staggered like the web list.
                    .festivalFadeIn(isLoaded: true, index: fadeIndex(of: item, in: items, section: section))
            }
        }
    }

    /// A card's stagger slot from its position in its section.
    private func fadeIndex<Item: Identifiable>(of item: Item, in items: [Item], section: GlobalSearchScope) -> Int {
        resultFadeIndex(section, offset: items.firstIndex { $0.id == item.id })
    }

    // MARK: Section titles

    /// A section's Songs / Players / Bands title above its rows, in "All" only (issue
    /// #348, section-headers R9; web `SearchModal` `<h3>`). The shared section title, as
    /// a List row rather than a pinned header: the web title scrolls with its rows.
    ///
    /// - Parameter section: `.songs`, `.players` or `.bands`.
    @ViewBuilder private func sectionTitle(_ section: GlobalSearchScope) -> some View {
        let outcomes = model.outcomes
        if GlobalSearch.showsSectionTitle(section, scope: model.scope, outcomes: outcomes) {
            let isFirst = model.scope.sections(in: model.targets).first {
                GlobalSearch.rendersSection($0, outcomes: outcomes)
            } == section
            FestivalSectionHeader(section.title)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(ids("section.\(section.rawValue)"))
                // Web `section` / `sectionSpaced`: a gap above every title but the first,
                // the title inset 4pt inside the cards' margin.
                .listRowInsets(EdgeInsets(
                    top: GlobalSearchResultLayout.headingTopInset(first: isFirst),
                    leading: GlobalSearchResultLayout.headingHorizontalInset,
                    bottom: GlobalSearchResultLayout.headingBottomInset,
                    trailing: GlobalSearchResultLayout.headingHorizontalInset
                ))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .festivalFadeIn(
                    isLoaded: true,
                    index: FadeStagger.index(
                        GlobalSearch.staggerStart(
                            of: section, scope: model.scope, outcomes: outcomes, targets: model.targets
                        ),
                        settled: fadeSettledResults == resultFadeKey
                    )
                )
        }
    }

    /// Vertically centred between the scope bar and the bottom safe area.
    private func centeredMessage(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(FestivalText.primary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier(ids("hint"))
    }

    // MARK: Songs

    /// Song rows, or why songs failed. Shown once every section the scope shows settled.
    @ViewBuilder private var songRows: some View {
        switch model.songState {
        case .idle, .loading:
            EmptyView()
        case let .failed(issue):
            failureRow(issue, section: .songs)
        case .ready where model.songs.isEmpty:
            // "All" hides an empty section (web parity); the Songs scope's empty state
            // is drawn centred by `results`.
            EmptyView()
        case .ready:
            Section {
                sectionTitle(.songs)
                cardRows(model.songs, section: .songs) { song in
                    Button {
                        open(.songDetail(song))
                    } label: {
                        // Same art, fonts and padding as a Songs row (batch 6.3).
                        HStack(spacing: 12) {
                            ArtworkTile(raw: song.albumArt, session: session, size: GlobalSearchResultLayout.artworkSize)
                            VStack(alignment: .leading, spacing: 4) {
                                MarqueeText(song.title, font: .headline)
                                    .foregroundStyle(BrandTokens.textPrimary)
                                MarqueeText(Self.subtitle(for: song), font: .subheadline)
                                    .foregroundStyle(FestivalText.primary)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, GlobalSearchResultLayout.songVerticalPadding)
                        .festivalCard(cornerRadius: 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier(ids("result.song"))
                }
            }
            .modifier(ResultSectionChrome())
        }
    }

    // MARK: Players

    /// Player rows, or why players failed (a scrape freeze reads "Scores are updating",
    /// never "no players").
    @ViewBuilder private var playerRows: some View {
        switch model.playerState {
        case .idle, .loading:
            EmptyView()
        case let .failed(issue):
            failureRow(issue, section: .players)
        case .ready where model.players.isEmpty:
            // "All" hides an empty section, like the web (issue #99); the Players scope
            // and an all-empty "All" show the centred empty state instead.
            EmptyView()
        case .ready:
            Section {
                sectionTitle(.players)
                // One row per result (``PlayerSearchResultRows``' rule); wide rows pair
                // plain-style buttons, which iOS taps one at a time.
                cardRows(model.players, section: .players) { player in
                    Button {
                        // Web: the selected profile opens Statistics, others their page.
                        if session.selectedPlayer?.accountId == player.accountId {
                            open(.statistics)
                        } else {
                            open(.player(accountId: player.accountId, displayName: player.displayName))
                        }
                    } label: {
                        Label(player.displayName, systemImage: "person.crop.circle")
                            .foregroundStyle(BrandTokens.textPrimary)
                            .frame(
                                maxWidth: .infinity, minHeight: GlobalSearchResultLayout.playerCardMinimumHeight,
                                alignment: .leading
                            )
                            .padding(.horizontal, 16)
                            .festivalCard(cornerRadius: 12)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(profileAccess[player.accountId] == false)
                    .accessibilityLabel(player.displayName)
                    .accessibilityIdentifier(ids.player(player.accountId))
                }
            }
            .modifier(ResultSectionChrome())
        }
    }

    /// A failed section's message without Retry (issue #299): the keyboard's Search key
    /// re-runs the query, and a scrape freeze still retries on its own countdown.
    ///
    /// - Parameters:
    ///   - issue: Classified failure.
    ///   - section: `.songs`, `.players` or `.bands`.
    private func failureRow(_ issue: ServiceIssue, section: GlobalSearchScope) -> some View {
        Section {
            sectionTitle(section)
            ServiceStatusInline(
                issue, scope: "\(ids.statusScope).\(section.rawValue)", showsRetryButton: false,
                fallbackTitle: GlobalSearch.unavailableTitle(for: section)
            ) { model.retry() }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(ids("\(section.rawValue)-error"))
            .listRowInsets(Self.cardInsets)
            // Takes its slot after its title, like the web's failed section.
            .festivalFadeIn(isLoaded: true, index: resultFadeIndex(section, offset: 0))
        }
        .modifier(ResultSectionChrome())
    }

    // MARK: Bands

    /// Band cards (web `PlayerBandCard`: member names, instruments, appearance count), or
    /// why bands failed (issue #320). A result opens that band's page; native apps have
    /// no selected band profile, so the web's "selected band opens Statistics" never applies.
    @ViewBuilder private var bandRows: some View {
        switch model.bandState {
        case .idle, .loading:
            EmptyView()
        case let .failed(issue):
            failureRow(issue, section: .bands)
        case .ready where model.bands.isEmpty:
            // "All" hides an empty section; the Bands scope shows the centred empty state.
            EmptyView()
        case .ready:
            Section {
                sectionTitle(.bands)
                cardRows(model.bands, section: .bands) { band in
                    PlayerBandRow(
                        entry: band, open: open,
                        identifier: ids("result.band"), allowsProfile: bandAccess[band.id] ?? true
                    )
                }
            }
            .modifier(ResultSectionChrome())
        }
    }

    // MARK: Building blocks

    /// "artist · year · duration", like a Songs row.
    static func subtitle(for song: Song) -> String {
        var text = song.artist
        if let year = song.year, year != 0 { text += " · \(year)" }
        if let duration = song.formattedDuration { text += " · \(duration)" }
        return text
    }

}

// MARK: - Result geometry

/// Insets and minimums shared by the SwiftUI and UIKit result lists.
enum GlobalSearchResultLayout {
    static let cardVerticalInset: CGFloat = 2
    static let resultHorizontalInset: CGFloat = 16
    static let cardHorizontalInset = resultHorizontalInset
    static let headingHorizontalInset: CGFloat = 20
    static let headingBottomInset: CGFloat = 6
    static let artworkSize: CGFloat = 44
    static let songVerticalPadding: CGFloat = 10
    static let playerCardMinimumHeight: CGFloat = 54

    /// - Parameter first: Whether this is the first visible category.
    /// - Returns: The spacing before its heading.
    static func headingTopInset(first: Bool) -> CGFloat { first ? 2 : 16 }
}

/// Clear, separator-free chrome for a run of result cards (any title is its own row).
private struct ResultSectionChrome: ViewModifier {
    func body(content: Content) -> some View {
        content
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listSectionSeparator(.hidden)
    }
}

// MARK: - Sheet

/// Global search as a sheet, for the Mac shell (⌘K / ⌘F). A result dismisses the sheet,
/// then pushes on the presenting section. iOS uses the phone Search tab or the iPad
/// sidebar's Search row instead (``GlobalSearchTab``, issue #92), menu-bar shortcuts
/// included.
struct GlobalSearchSheet: View {
    let session: FestivalSession
    /// Pushes the chosen route on the presenting section (passed directly: environment
    /// actions do not reliably reach sheet content, see `ProfileSelectionSheet`).
    let open: (AppRoute) -> Void
    @State private var model = GlobalSearchModel()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        FestivalModal("Search", closeIdentifier: "fst.global-search.close") {
            GlobalSearchResults(model: model, session: session) { route in
                dismiss()
                open(route)
            }
            .task(id: model.runKey) { await model.search(session: session) }
            .task(id: session.catalogRevision) {
                await model.refreshSongsAfterCatalogueRevision(session: session)
            }
        }
    }
}

/// The sheet's own search field (not `.searchable`, whose active state hid the sheet's
/// title and Close and added a second X beside the field): magnifier, text, and a clear
/// button inside the field. Focused when the sheet opens.
///
/// Also the iPhone Duo bottom search field (``BottomSearchField``): Songs' "Filter
/// Songs" (issue #333), which floats over the list on Liquid Glass (issue #358) and
/// waits for a tap, and the Search tab's field on the inner display (issue #349).
struct GlobalSearchField: View {
    /// The field's backing.
    enum Surface {
        /// A faint capsule inside a sheet's header.
        case inline
        /// A Liquid Glass capsule floating over scrolling rows, like the system Search
        /// button beside it (owner-approved iPhone Duo variant, surface-materials R2, #358).
        case floating
    }

    @Binding var text: String
    let prompt: String
    /// Spoken name of the field.
    var accessibilityLabel = "Search songs, players and bands"
    /// UI-test identifier of the text field.
    var identifier = "fst.global-search.field"
    /// UI-test identifier of the clear button.
    var clearIdentifier = "fst.global-search.clear"
    /// Focus the field (keyboard up) when it appears, and again whenever this turns on
    /// (the iPhone Duo Search tab passes its selection, so re-choosing the tab focuses it).
    var focusesOnAppear = true
    /// The field's backing.
    var surface = Surface.inline
    /// The field's minimum height (the iPhone Duo bottom field matches the system Search
    /// button, issue #358).
    var minHeight: CGFloat = 44
    /// Return/Search was pressed (re-runs a failed or empty search, issue #299).
    var submit: () -> Void = {}
    @FocusState private var focused: Bool
    /// The clear button's minimum square hit target: the HIG's 44×44 pt default control size.
    static let clearTarget: CGFloat = 44

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(FestivalText.deemphasized)
                .accessibilityHidden(true)
            TextField(prompt, text: $text)
                .focused($focused)
                .submitLabel(.search)
                .onSubmit(submit)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .foregroundStyle(FestivalText.primary)
                .accessibilityLabel(accessibilityLabel)
                .accessibilityAddTraits(surface == .floating ? .isSearchField : [])
                .accessibilityIdentifier(identifier)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    // At least a 44 pt target around the glyph, growing with it at large
                    // text (HIG Accessibility, issue #474); the field's trailing padding
                    // narrows so the glyph stays centred in the capsule's end.
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(FestivalText.deemphasized)
                        .frame(minWidth: Self.clearTarget, minHeight: Self.clearTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear Search")
                .accessibilityIdentifier(clearIdentifier)
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, text.isEmpty ? 12 : 4)
        .frame(minHeight: minHeight)
        #if os(iOS)
        // The whole capsule focuses the field, not just its text line (issue #474).
        .background {
            Color.clear
                .contentShape(Capsule())
                .onTapGesture { focused = true }
                .accessibilityHidden(true)
        }
        #endif
        .modifier(GlobalSearchFieldSurface(surface: surface))
        .onAppear {
            guard focusesOnAppear else { return }
            Task { @MainActor in focused = true }
        }
        .onChange(of: focusesOnAppear) { _, focuses in
            if focuses { focused = true }
        }
    }
}

/// The scope bar's horizontal margins: the standard 16 pt, or the iPhone Duo bottom
/// search field's column so the bar and the field share their edges (issue #349).
private struct GlobalSearchScopeColumn: ViewModifier {
    let alignsWithBottomField: Bool
    let hinge: CGRect?

    func body(content: Content) -> some View {
        if alignsWithBottomField {
            content.bottomSearchFieldColumn(hinge: hinge)
        } else {
            content.padding(.horizontal, 16)
        }
    }
}

/// The backing for a ``GlobalSearchField/Surface``.
private struct GlobalSearchFieldSurface: ViewModifier {
    let surface: GlobalSearchField.Surface

    func body(content: Content) -> some View {
        switch surface {
        case .inline:
            content.background(Color.white.opacity(0.1), in: Capsule())
        case .floating:
            // Liquid Glass like the system's floating Search button (owner, #358); opaque
            // and bordered under Reduce Transparency or Increase Contrast (R4).
            content.festivalGlassCapsule(.control, interactive: true)
        }
    }
}

// MARK: - Toolbar button

/// The header Search button (every layout; operator 2026-09-28: search lives in the header).
struct GlobalSearchButton: View {
    /// Visible and spoken title ("Search"; the Mac toolbar says "Search Festival").
    var title = "Search"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: "magnifyingglass")
        }
        .tint(BrandTokens.textPrimary)
        .accessibilityHint("Searches songs, players and bands")
        .accessibilityIdentifier("fst.global-search.open")
    }
}

/// Environment action that opens the global search sheet (set by `FestivalRootView`).
struct OpenGlobalSearchAction {
    let handler: @MainActor () -> Void

    /// Present global search.
    @MainActor func callAsFunction() { handler() }
}

extension EnvironmentValues {
    /// Opens the global search sheet; nil outside the app shell (previews, hosted tests).
    @Entry var openGlobalSearch: OpenGlobalSearchAction? = nil
}

// MARK: - Account items for pushed pages

extension View {
    /// Add the account group (bell when a profile is selected, then the profile button)
    /// to a pushed page's toolbar, so the persistent top bar matches its tab root
    /// (issue #92). Where page tools float above the iPhone tab bar the two share one
    /// glass pill (issue #632).
    ///
    /// - Returns: The page with the trailing account items.
    func pageTrailingItems() -> some View {
        modifier(PageTrailingItems())
    }
}

/// Implementation of `pageTrailingItems()`.
struct PageTrailingItems: ViewModifier {
    @Environment(\.profileButtonAction) private var profileButtonAction
    @Environment(\.festivalSession) private var session
    @Environment(\.pushRoute) private var pushRoute
    @Environment(\.deviceLayout) private var layout
    /// A root screen pushed as a page (Leaderboards from the drawer) already ends its
    /// toolbar with `FestivalRootTrailingItems`, whose bell and avatar would otherwise
    /// appear twice.
    @State private var pageProvidesAccount = false
    /// The macOS shell shows the account items once for the whole window.
    @Environment(\.shellOwnsGlobalToolbar) private var shellOwnsGlobalToolbar
    /// Set where page tools float above the iPhone tab bar: the bell and profile then
    /// share one glass pill (issue #632).
    @Environment(\.pageToolsRegistry) private var pageTools
    @Environment(\.openNotifications) private var openNotifications

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(FestivalRootTrailingProvidedKey.self) { pageProvidesAccount = $0 }
            .toolbar {
                // The bell and profile stay top-right on every pushed page too (operator
                // batch 7, issue #92); root screens carry them in their own trailing items.
                // This outer modifier's items are laid out before the page's, so on iOS
                // they are the only `.primaryAction` items (pinned to the trailing edge),
                // in their own glass group after the page's tools (issue #85); on iPhone one
                // pill with the monogram inside (issue #632).
                if let session, !pageProvidesAccount, !shellOwnsGlobalToolbar {
                    #if os(iOS)
                    if #available(iOS 26.0, *) {
                        if RootChromeTrailingGroups.separatesAccount(chrome: layout.sectionChrome) {
                            ToolbarSpacer(.fixed, placement: .primaryAction)
                        }
                    }
                    let inAccountPill = pageTools != nil
                    if session.selectedPlayer != nil {
                        ToolbarItem(placement: .primaryAction) {
                            NotificationsButton(
                                session: session, pushRoute: pushRoute,
                                open: inAccountPill ? openNotifications.map { action in { action() } } : nil
                            )
                        }
                    }
                    // The monogram hides its item's glass ring (issue #311) except in the
                    // iPhone account pill (issue #632).
                    if #available(iOS 26.0, *) {
                        ToolbarItem(placement: .primaryAction) {
                            RootProfileButton(session: session, inAccountPill: inAccountPill) { profileButtonAction() }
                        }
                        .profileItemBackground(.resolve(
                            displayName: session.selectedPlayer?.displayName,
                            chrome: layout.sectionChrome
                        ), inAccountPill: inAccountPill)
                    } else {
                        ToolbarItem(placement: .primaryAction) {
                            RootProfileButton(session: session, inAccountPill: inAccountPill) { profileButtonAction() }
                        }
                    }
                    #else
                    ToolbarItem(placement: .primaryAction) {
                        RootProfileButton(session: session) { profileButtonAction() }
                    }
                    #endif
                }
            }
    }
}
