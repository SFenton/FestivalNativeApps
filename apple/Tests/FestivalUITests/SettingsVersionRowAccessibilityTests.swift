#if os(macOS)
import AppKit
import Testing
@testable import FestivalCore
@testable import FestivalUI
import FestivalDesign

// MARK: - Settings → Version accessibility (issue #387, for #3's App Version commit)
//
// #3 appended the release commit to Settings → App Version (`0.1.0 (42) · 42edc57`). These
// tests pin what VoiceOver and large text get from that region: each Version row is one
// static-text element read title → value (pattern `settings-value-row` R3), the App Version
// value names its build and commit instead of reading the parentheses and `·`, the rows read
// in visual order, and the value stacks under the title instead of squeezing it when the
// row is too narrow (R1). macOS hosting does not scale Dynamic Type, so large text is
// reproduced with a column narrower than the title, gap and value (the fit rule is
// width-based, so this is the same decision AX5 makes on an iPhone).

private var stampedInfo: [String: Any] { [
    "CFBundleShortVersionString": "2610.08.01", "CFBundleVersion": "42",
    AppBuildInfo.gitSHAKey: "42edc57a1b2c3d4e5f60718293a4b5c6d7e8f901",
] }

/// Host `content` in an offscreen window and return its settled accessibility tree.

/// Fitted height of `view` when offered `width`.

// MARK: - Labels, roles and values



// MARK: - Reading order


// MARK: - Text scaling (fit rule)



@Test func valueRowFitRuleCountsTitleGapAndValue() {
    #expect(SettingsValueRowLayout.fitsInline(titleWidth: 100, valueWidth: 188, available: 300))
    #expect(!SettingsValueRowLayout.fitsInline(titleWidth: 100, valueWidth: 189, available: 300))
    #expect(SettingsValueRowLayout.fitsInline(titleWidth: 500, valueWidth: 500, available: nil))
    #expect(SettingsValueRowLayout.fitsInline(titleWidth: 500, valueWidth: 500, available: .infinity))
    #expect(SettingsValueRowLayout.inlineGap == 12 && SettingsValueRowLayout.stackSpacing == 4)
}

@Test func valueRowLabelReadsTitleThenSupportingText() {
    #expect(SettingsValueRowLayout.spokenLabel(title: "App Version", detail: nil) == "App Version")
    #expect(SettingsValueRowLayout.spokenLabel(title: "App Version", detail: "") == "App Version")
    #expect(
        SettingsValueRowLayout.spokenLabel(title: "Leaderboard Service State", detail: "Loading")
            == "Leaderboard Service State, Loading"
    )
}

// MARK: - Service Info state row (same component)

#endif
