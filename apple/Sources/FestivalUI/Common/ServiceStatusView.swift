import SwiftUI
import FestivalCore
import FestivalDesign

// MARK: - Countdown clock

extension EnvironmentValues {
    /// Clock that paces automatic-retry countdowns: the real continuous clock in
    /// the app; hosted tests inject a manual clock so a countdown never races
    /// wall-clock deadlines on a busy shared main actor.
    @Entry var serviceRetryClock: any Clock<Duration> = ContinuousClock()
}

// MARK: - Shared retry backoff

/// Process-wide automatic-retry history so consecutive freezes on one screen back off
/// even though each failure recreates the status view.
@MainActor
enum ServiceRetryScheduler {
    private static var backoff = ServiceRetryBackoff()

    /// Record a failure and return the countdown length for the next automatic retry.
    ///
    /// - Parameters:
    ///   - scope: Stable screen identifier.
    ///   - retryAfter: Server-suggested delay in seconds.
    /// - Returns: Seconds to count down.
    static func nextDelay(scope: String, retryAfter: Int?) -> Int {
        backoff.nextDelay(scope: scope, retryAfter: retryAfter)
    }

    /// Announcement sink invoked by ``countdown(issue:scope:announcing:clock:update:retry:)``
    /// when a full-page status announces. Replaceable in tests to assert silence or spoken copy
    /// without requiring the VoiceOver daemon.
    static var announcer: (String) -> Void = {
        AccessibilityNotification.Announcement($0).post()
    }

    /// Drive one status view: optionally announce, then count down and retry
    /// when the issue retries automatically. Returns early when cancelled.
    ///
    /// - Parameters:
    ///   - issue: Failure being shown.
    ///   - scope: Backoff identifier.
    ///   - heading: Spoken heading, or nil to stay silent (inline sections).
    ///   - clock: Paces the one-second ticks.
    ///   - update: Receives the remaining seconds, or nil when not counting down.
    ///   - retry: Called when the countdown reaches zero.
    static func countdown(
        issue: ServiceIssue, scope: String, announcing heading: String?,
        clock: any Clock<Duration>, update: (Int?) -> Void, retry: () -> Void
    ) async {
        guard issue.retriesAutomatically else {
            update(nil)
            if let heading {
                announcer("\(heading). \(issue.message)")
            }
            return
        }
        let delay = nextDelay(scope: scope, retryAfter: issue.retryAfter)
        update(delay)
        if let heading {
            announcer("\(heading). Trying again automatically in \(delay) seconds.")
        }
        for tick in stride(from: delay - 1, through: 0, by: -1) {
            do {
                try await clock.sleep(for: .seconds(1))
            } catch {
                return
            }
            update(tick)
        }
        retry()
    }
}

// MARK: - Status view

/// The one full-page status for a failed public read: scrape freeze ("Scores are
/// updating" with an automatic countdown), generic outage, offline, syncing, not
/// found and other errors.
///
/// Built from scalable native text rather than `ContentUnavailableView`, which
/// failed iOS 26.5 Dynamic Type audits. Announces its state to VoiceOver on
/// appearance and honours system and in-app Reduce Motion.
struct ServiceStatusView: View {
    let issue: ServiceIssue
    let fallbackTitle: String
    let scope: String
    /// State-specific SF Symbol (a paused or syncing region), or nil for the issue's own.
    let systemImage: String?
    let retry: () -> Void
    var action: StatusAction? = nil
    var message: String? = nil
    var titleIdentifier = "fst.service-status.title"
    var messageIdentifier = "fst.service-status.message"
    var onViewTop: (() -> Void)?

    @State private var remaining: Int?
    @Environment(\.serviceRetryClock) private var clock
    @Environment(\.openSyncSettings) private var openSyncSettings
    @AppStorage("fst.accessibility.reduceMotion") private var appReduceMotion = false
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    /// Create a status view for one failed read.
    ///
    /// - Parameters:
    ///   - issue: Classified failure, usually `ServiceIssue(error)`.
    ///   - title: Screen-specific heading (for example "Rankings unavailable"),
    ///     used unless the issue has its own global heading.
    ///   - scope: Backoff identifier; defaults to `title`.
    ///   - systemImage: Symbol overriding the issue family's (paused/unavailable states).
    ///   - retry: Reloads the screen; also called when the countdown ends.
    init(
        _ issue: ServiceIssue, title: String, scope: String? = nil,
        systemImage: String? = nil, retry: @escaping () -> Void,
        message: String? = nil, action: StatusAction? = nil,
        titleIdentifier: String = "fst.service-status.title", messageIdentifier: String = "fst.service-status.message",
        onViewTop: (() -> Void)? = nil
    ) {
        self.issue = issue
        fallbackTitle = title
        self.scope = scope ?? title
        self.systemImage = systemImage
        self.retry = retry
        self.message = message
        self.action = action
        self.titleIdentifier = titleIdentifier
        self.messageIdentifier = messageIdentifier
        self.onViewTop = onViewTop
    }

    private var reduceMotion: Bool { appReduceMotion || systemReduceMotion }
    private var heading: String { issue.title ?? fallbackTitle }
    var resolvedAction: StatusAction? {
        if let action { return action }
        return StatusAction.offline(issue, openSettings: { openSyncSettings?($0) }, onViewTop: onViewTop)
    }
    private var resolvedTitleIdentifier: String {
        if case .offlineUnavailable(.sync) = issue { return OfflineSyncAccessibility.title }
        if case let .offlineUnavailable(.profileDetailRequiresConnection(kind)) = issue {
            return OfflineUnavailability.profileDetailRequiresConnection(kind).identifier ?? titleIdentifier
        }
        return titleIdentifier
    }
    private var resolvedMessageIdentifier: String {
        if case .offlineUnavailable(.sync) = issue { return OfflineSyncAccessibility.message }
        return messageIdentifier
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 16) {
                    symbol
                    Text(heading)
                        .font(.title2.bold())
                        .foregroundStyle(BrandTokens.textPrimary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier(resolvedTitleIdentifier)
                    Text(message ?? issue.message)
                        .font(.body)
                        .foregroundStyle(FestivalText.primary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier(resolvedMessageIdentifier)
                    if let remaining {
                        countdown(remaining)
                    }
                    if resolvedAction?.title != nil || resolvedAction == nil { retryButton }
                }
                .padding(24)
                .frame(maxWidth: .infinity)
                .frame(minHeight: geometry.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .task(id: issue) { await run() }
    }

    // MARK: - Parts

    /// The state's symbol; an automatic retry's pulses until the countdown ends.
    ///
    /// The pulse is perpetual, so it holds still under Reduce Motion and the Debug
    /// UI-test `FST_DEBUG_STILL_BACKGROUND=1` override, like every perpetual animation
    /// (`empty-error-states`): otherwise XCUITest's idle wait times out before every
    /// query on the retry state (#699).
    @ViewBuilder
    private var symbol: some View {
        let image = Image(systemName: systemImage ?? Self.symbolName(for: issue))
            .font(.largeTitle)
            .foregroundStyle(issue.retriesAutomatically ? BrandTokens.gold : FestivalText.primary)
            .accessibilityHidden(true)
        if Self.pulses(
            retriesAutomatically: issue.retriesAutomatically, reduceMotion: reduceMotion,
            still: DebugAnimationOverride.stillBackground
        ) {
            image.symbolEffect(.pulse, options: .repeating)
        } else {
            image
        }
    }

    /// Whether the symbol pulses.
    ///
    /// - Parameters:
    ///   - retriesAutomatically: The issue counts down to an automatic retry.
    ///   - reduceMotion: System or in-app Reduce Motion.
    ///   - still: The Debug UI-test still override (`DebugAnimationOverride.stillBackground`).
    /// - Returns: True only for an automatic retry with motion allowed and no still override.
    nonisolated static func pulses(retriesAutomatically: Bool, reduceMotion: Bool, still: Bool) -> Bool {
        retriesAutomatically && !reduceMotion && !still
    }

    private func countdown(_ seconds: Int) -> some View {
        Text("Trying again in \(Self.clock(seconds))")
            .font(.body.monospacedDigit())
            .foregroundStyle(FestivalText.primary)
            .contentTransition(reduceMotion ? .identity : .numericText(countsDown: true))
            .animation(reduceMotion ? nil : .default, value: seconds)
            .accessibilityLabel("Trying again automatically in \(seconds) seconds")
            .accessibilityIdentifier("fst.service-status.countdown")
    }

    private var retryButton: some View {
        Button(action: resolvedAction?.handler ?? retry) {
            Text(resolvedAction?.title ?? (remaining == nil ? "Retry" : "Retry Now"))
                .font(.body)
                .foregroundStyle(BrandTokens.textPrimary)
                .frame(minWidth: 44, minHeight: 44)
                .padding(.horizontal, 12)
                .background(BrandTokens.cardBackground, in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(resolvedAction?.identifier ?? "fst.service-status.retry")
    }

    // MARK: - Behavior

    /// Announce the state, then count down and retry for a scrape freeze.
    private func run() async {
        await ServiceRetryScheduler.countdown(
            issue: issue, scope: scope, announcing: heading, clock: clock,
            update: { remaining = $0 }, retry: retry
        )
    }

    /// SF Symbol for each issue family.
    ///
    /// - Parameter issue: Classified failure.
    /// - Returns: System symbol name.
    nonisolated static func symbolName(for issue: ServiceIssue) -> String {
        switch issue {
        case .scrapeInProgress: "arrow.triangle.2.circlepath"
        case .unavailable: "exclamationmark.icloud"
        case .syncing: "hourglass"
        case .notFound: "questionmark.folder"
        case .appUpdateRequired: "arrow.down.app"
        case .unexpected: "exclamationmark.triangle"
        case .offline: "wifi.slash"
        case let .offlineUnavailable(unavailability): unavailability.symbolName
        case .other: "exclamationmark.triangle"
        }
    }

    /// Format a countdown as `m:ss`.
    ///
    /// - Parameter seconds: Remaining seconds.
    /// - Returns: For example `0:27` or `2:00`.
    nonisolated static func clock(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        return "\(clamped / 60):" + String(format: "%02d", clamped % 60)
    }
}

// MARK: - Inline variant

/// Compact status for one section of a multi-section page (a Leaderboards card,
/// a Rivals instrument section), sharing `ServiceStatusView`'s vocabulary and
/// countdown. It does not announce, so a page with many failing sections does
/// not flood VoiceOver.
struct ServiceStatusInline: View {
    let issue: ServiceIssue
    let scope: String
    let retry: () -> Void
    /// Draw the Retry button; the automatic countdown retry runs either way.
    let showsRetryButton: Bool
    /// Names what failed when the issue has no title of its own (e.g. "Players
    /// unavailable"), for sections without a heading.
    let fallbackTitle: String?
    var message: String? = nil
    var action: StatusAction? = nil
    var systemImage: String?
    var titleIdentifier = "fst.service-status.title"
    var messageIdentifier = "fst.service-status.message"
    var onViewTop: (() -> Void)?

    @State private var remaining: Int?
    @Environment(\.serviceRetryClock) private var clock
    @Environment(\.openSyncSettings) private var openSyncSettings
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Create an inline status.
    ///
    /// - Parameters:
    ///   - issue: Classified failure.
    ///   - scope: Backoff identifier, unique per section.
    ///   - retry: Reloads just this section.
    ///   - showsRetryButton: False hides Retry (global search, issue #299).
    ///   - fallbackTitle: Shown instead of the message when the issue has no title.
    init(
        _ issue: ServiceIssue, scope: String, showsRetryButton: Bool = true,
        fallbackTitle: String? = nil, retry: @escaping () -> Void,
        message: String? = nil, action: StatusAction? = nil, systemImage: String? = nil,
        titleIdentifier: String = "fst.service-status.title", messageIdentifier: String = "fst.service-status.message",
        onViewTop: (() -> Void)? = nil
    ) {
        self.issue = issue
        self.scope = scope
        self.retry = retry
        self.showsRetryButton = showsRetryButton
        self.fallbackTitle = fallbackTitle
        self.message = message
        self.action = action
        self.systemImage = systemImage
        self.titleIdentifier = titleIdentifier
        self.messageIdentifier = messageIdentifier
        self.onViewTop = onViewTop
    }

    var body: some View {
        // At accessibility sizes Retry moves under the message: beside it, a folded iPhone
        // Duo column left the message a few characters wide, hyphenated mid-word (`/duo`
        // Stage 5 Dynamic Type check).
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        layout {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: systemImage ?? ServiceStatusView.symbolName(for: issue))
                    .foregroundStyle(BrandTokens.gold)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(issue.title ?? fallbackTitle ?? message ?? issue.message)
                        .font(.footnote)
                        .foregroundStyle(FestivalText.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier(resolvedTitleIdentifier)
                    if let message = resolvedMessage {
                        Text(message).font(.footnote).accessibilityIdentifier(resolvedMessageIdentifier)
                    }
                    if let remaining {
                        Text("Trying again in \(ServiceStatusView.clock(remaining))")
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(FestivalText.primary)
                            .accessibilityLabel("Trying again automatically in \(remaining) seconds")
                    }
                }
            }
            if !stacked {
                Spacer(minLength: 8)
            }
            if showsRetryButton && (resolvedAction?.title != nil || resolvedAction == nil) {
                retryButton
            }

        }
        // A container first: an identifier on the bare stack replaces Retry's
        // `fst.service-status.retry` and the message's own (#463).
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("fst.service-status.inline")
        .task(id: issue) {
            await ServiceRetryScheduler.countdown(
                issue: issue, scope: scope, announcing: nil, clock: clock,
                update: { remaining = $0 }, retry: retry
            )
        }
    }

    private var resolvedMessage: String? {
        if case .offlineUnavailable(.sync) = issue { return issue.message }
        if case .offlineUnavailable(.publicationMismatchPaused) = issue { return issue.message }
        if case .offlineUnavailable(.beyondTopN) = issue { return issue.message }
        if case .offlineUnavailable(.onlineOnly) = issue { return issue.message }
        return message
    }

    private var resolvedTitleIdentifier: String {
        if case .offlineUnavailable(.sync) = issue { return OfflineSyncAccessibility.title }
        if case let .offlineUnavailable(.profileDetailRequiresConnection(kind)) = issue {
            return OfflineUnavailability.profileDetailRequiresConnection(kind).identifier ?? titleIdentifier
        }
        return titleIdentifier
    }

    private var resolvedMessageIdentifier: String {
        if case .offlineUnavailable(.sync) = issue { return OfflineSyncAccessibility.message }
        return messageIdentifier
    }

    var resolvedAction: StatusAction? {
        if let action { return action }
        return StatusAction.offline(issue, openSettings: { openSyncSettings?($0) }, onViewTop: onViewTop)
    }

    /// Retry, a 44×44 pt target on iOS/iPadOS (HIG Accessibility: "Strive for the
    /// platform's recommended minimum control size").
    private var retryButton: some View {
        let title = resolvedAction?.title ?? (remaining == nil ? "Retry" : "Retry Now")
        #if os(macOS)
        // The system push button keeps its own size (HIG macOS default 28×28 pt).
        return Button(title, action: resolvedAction?.handler ?? retry)
            .font(.footnote.weight(.semibold))
            .frame(minHeight: 44)
            .accessibilityIdentifier(resolvedAction?.identifier ?? "fst.service-status.retry")
        #else
        // The frame sits inside the label, as `SectionViewAllLink`'s does: outside it
        // only padded the layout and left a text-sized target (#463).
        return Button(action: resolvedAction?.handler ?? retry) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier(resolvedAction?.identifier ?? "fst.service-status.retry")
        #endif
    }
}

// MARK: - Overlay modifier

extension View {
    /// Cover this view with the shared service status while `issue` is non-nil.
    ///
    /// - Parameters:
    ///   - issue: Current failure, or nil to show the content.
    ///   - title: Screen-specific heading for issues without a global one.
    ///   - retry: Reloads the screen.
    /// - Returns: The view, overlaid with an opaque status when failing.
    func serviceStatusOverlay(
        _ issue: ServiceIssue?, title: String, retry: @escaping () -> Void
    ) -> some View {
        overlay {
            if let issue {
                ServiceStatusView(issue, title: title, retry: retry)
                    .background(BrandTokens.appBackground)
            }
        }
    }
}
