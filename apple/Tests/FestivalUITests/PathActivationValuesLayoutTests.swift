#if os(macOS)
import AppKit
import Testing
@testable import FestivalUI

// MARK: - Paths activation values (#626)

/// Equal columns need the widest value's natural width in each third, not just the sum.
@Test func activationValuesFitRuleUsesTheWidestColumn() {
    // 40 + 120 + 40 + gaps = 224 fits 300 by sum, but three 120-pt columns need 384.
    #expect(!PathActivationValuesLayout.fitsSideBySide(widths: [40, 120, 40], available: 300))
    #expect(PathActivationValuesLayout.fitsSideBySide(widths: [40, 120, 40], available: 384))
    #expect(!PathActivationValuesLayout.fitsSideBySide(widths: [40, 120, 40], available: 383))
    #expect(PathActivationValuesLayout.fitsSideBySide(widths: [40, 120, 40], available: nil))
}

#endif
