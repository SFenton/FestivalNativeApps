import Foundation
import Testing
@testable import FestivalCore

@Suite("Songs header subtitle")
struct SongsHeaderSubtitleTests {
    private let us = Locale(identifier: "en_US")

    @Test("Unfiltered catalogue shows total songs count")
    func unfilteredTotals() {
        #expect(SongsHeaderSubtitle.format(filteredCount: 0, totalCount: 0, locale: us) == "0 Songs")
        #expect(SongsHeaderSubtitle.format(filteredCount: 1, totalCount: 1, locale: us) == "1 Song")
        #expect(SongsHeaderSubtitle.format(filteredCount: 728, totalCount: 728, locale: us) == "728 Songs")
        #expect(SongsHeaderSubtitle.format(filteredCount: 1234, totalCount: 1234, locale: us) == "1,234 Songs")
    }

    @Test("Filtered catalogue with m != n shows filtered and total counts separated by a middle dot")
    func filteredTotals() {
        #expect(
            SongsHeaderSubtitle.format(filteredCount: 42, totalCount: 728, locale: us)
                == "42 Filtered Songs · 728 Total Songs"
        )
        #expect(
            SongsHeaderSubtitle.format(filteredCount: 1, totalCount: 728, locale: us)
                == "1 Filtered Song · 728 Total Songs"
        )
        #expect(
            SongsHeaderSubtitle.format(filteredCount: 0, totalCount: 728, locale: us)
                == "0 Filtered Songs · 728 Total Songs"
        )
        #expect(
            SongsHeaderSubtitle.format(filteredCount: 0, totalCount: 1, locale: us)
                == "0 Filtered Songs · 1 Total Song"
        )
        #expect(
            SongsHeaderSubtitle.format(filteredCount: 1005, totalCount: 1234, locale: us)
                == "1,005 Filtered Songs · 1,234 Total Songs"
        )
    }

    @Test("Negative counts clamp to zero")
    func clampsNegativeValues() {
        #expect(SongsHeaderSubtitle.format(filteredCount: -3, totalCount: 10, locale: us) == "0 Filtered Songs · 10 Total Songs")
        #expect(SongsHeaderSubtitle.format(filteredCount: -1, totalCount: -5, locale: us) == "0 Songs")
    }
}
