import SwiftUI
import FestivalCore
import FestivalDesign

// MARK: - Sheet

/// The native "What's New" changelog, ported from the web's `ChangelogModal`
/// (`components/modals/ChangelogModal.tsx`): a titled, scrolling list of sections with bullet
/// items and a full-width Dismiss button.
///
/// Presentation (operator, 2026-09-28): the launch presentation is a full-height cover on
/// iPhone (`whatsNewPresentation(isPresented:)`), so no rounded sheet corner exposes the page
/// behind it, and the background is opaque. Dismiss sits in an opaque bottom bar
/// (`safeAreaInset(.bottom)` over `cardBackground` with a hairline), so the list scrolls
/// **above** it and never shows beneath it. Close is the shared ``FestivalModal``'s system Close, top-right (issue #23).
/// A full-screen cover has no system swipe-to-dismiss, so pulling the list down past its top
/// and letting go dismisses it too (operator batch 6, item 6.14; iOS 18+).
struct WhatsNewSheet: View {
    /// App version shown after the title, like the web's `What's New · 0.1.133`.
    let version: String
    /// Entries to render (already filtered by `Changelog.displayEntries`).
    var entries: [ChangelogEntry] = Changelog.displayEntries()
    /// Called once when the user closes the sheet via Dismiss or Close.
    let onDismiss: () -> Void
    @Environment(\.deviceLayout) private var layout

    var body: some View {
        FestivalModal(
            Self.title(version: version), closeIdentifier: "fst.whats-new.close", onClose: onDismiss
        ) {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                        WhatsNewEntryView(entry: entry)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .modifier(PullDownToDismiss(action: onDismiss))
            .safeAreaInset(edge: .bottom, spacing: 0) {
                // `/duo` M1 (operator, 2026-10-02): with the iPhone Duo vertical bar the
                // sheet's Close sits in its own side bar, so the custom Dismiss bar would
                // be a second close control outside the managed bars; iPhone keeps it.
                if Self.showsDismissBar(layout) { dismissBar }
            }
            .background(BrandTokens.cardBackground)
            #if os(iOS)
            .toolbarBackground(BrandTokens.cardBackground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            #endif
        }
        .festivalSheet(.large)
        // Opaque, so neither the page behind nor a rounded sheet corner shows through.
        .presentationBackground(BrandTokens.cardBackground)
    }

    /// Opaque bottom bar holding Dismiss; the scroll view ends above it.
    private var dismissBar: some View {
        Button(action: onDismiss) {
            Text("Dismiss")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
        .tint(AccentText.prominentFill)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(alignment: .top) {
            BrandTokens.cardBackground
                .overlay(alignment: .top) {
                    Rectangle().fill(BrandTokens.glassBorder).frame(height: 1)
                }
                .ignoresSafeArea(edges: .bottom)
        }
        .accessibilityIdentifier("fst.whats-new.dismiss")
    }

    /// Whether the bottom Dismiss bar shows (`/duo` M1).
    ///
    /// - Parameter layout: Current `\.deviceLayout`.
    /// - Returns: False while the section chrome is the iPhone Duo vertical bar.
    static func showsDismissBar(_ layout: DeviceLayout) -> Bool {
        !layout.sectionChrome.isVerticalBar
    }

    /// Sheet title, e.g. "What's New · 1.0".
    ///
    /// - Parameter version: App version; omitted when empty.
    /// - Returns: Title text.
    static func title(version: String) -> String {
        version.isEmpty ? "What's New" : "What's New · \(version)"
    }
}

// MARK: - Entry

/// An optional heading followed by its category sections.
private struct WhatsNewEntryView: View {
    let entry: ChangelogEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let heading = entry.displayHeading {
                Text(heading)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(FestivalText.primary)
                    .accessibilityAddTraits(.isHeader)
            }
            ForEach(entry.sections) { section in
                WhatsNewSectionView(section: section)
            }
        }
    }
}

// MARK: - Section

/// One Title Case category heading (none for an unheaded list) with its bullet list.
private struct WhatsNewSectionView: View {
    let section: ChangelogSection

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !section.title.isEmpty {
                Text(section.displayTitle)
                    .font(.headline)
                    .foregroundStyle(FestivalText.primary)
                    .accessibilityAddTraits(.isHeader)
            }
            ForEach(Array(section.items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("•")
                        .foregroundStyle(FestivalText.primary)
                        .accessibilityHidden(true)
                    Text(item)
                        .font(.subheadline)
                        .foregroundStyle(FestivalText.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

// MARK: - Presentation

extension View {
    /// Present What's New full height: a cover on iPhone and iPad (no rounded sheet corners
    /// over the page), a large sheet elsewhere. On **every** iPhone Duo pose — the folded
    /// outer display, the unfolded inner display and the book/tent fold — a centered sheet
    /// instead, matching the app's other modals (Privacy Policy) on the same window
    /// (owner, 2026-12-26; HIG iPhone Duo: inner sheets are centered with horizontal bars;
    /// a cover stretched the iPhone page over the whole open display). ``WhatsNewPresentationStyle``
    /// decides the coverage from the one published ``DeviceLayout``.
    ///
    /// - Parameters:
    ///   - isPresented: Presentation binding.
    ///   - onDismiss: Runs after the presentation closes.
    ///   - content: The `WhatsNewSheet`.
    /// - Returns: The view with the presentation attached.
    func whatsNewPresentation<Content: View>(
        isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        #if os(iOS)
        festivalModalPresentation(
            isPresented: isPresented, onDismiss: onDismiss,
            coverage: { WhatsNewPresentationStyle.usesSheet($0) ? .sheet : .fullScreen },
            content: content
        )
        #else
        sheet(isPresented: isPresented, onDismiss: onDismiss, content: content)
        #endif
    }
}

/// Which presentation What's New uses on iOS.
enum WhatsNewPresentationStyle {
    /// Whether to use a centered sheet: every iPhone Duo pose — the folded outer display,
    /// the unfolded inner display and the book/tent fold — so the changelog matches the
    /// other Settings modals (Privacy Policy) on the same window (owner, 2026-12-26,
    /// refining the 2026-09-28 iPhone cover). iPhone, iPad and other standard-pose
    /// windows keep the full-screen cover ("a cover stretched the iPhone page";
    /// [modal-shell](../../../../.agents/patterns/modal-shell.md) R12).
    ///
    /// Coverage is this modal's decision; the sheet's form/page style comes from the same
    /// layout's ``DeviceLayout/windowWidthClass`` — the one published layout every
    /// coverage and sizing decision reads — so the two never diverge by input.
    ///
    /// - Parameter layout: The window's published layout.
    /// - Returns: True on every iPhone Duo pose.
    nonisolated static func usesSheet(_ layout: DeviceLayout) -> Bool {
        layout.pose != .standard
    }
}
