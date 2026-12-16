#if DEBUG && os(iOS)
import UIKit

// MARK: - Page reports

extension UKSongsViewController: UKLayoutParityReporting {
    /// Reports Songs' rendered catalogue-card column count and measured full-width views.
    var ukLayoutParityReport: UKLayoutParityReport {
        UKLayoutParityPageReport.make(for: self, activeColumns: songColumns)
    }
}

extension UKSongDetailViewController: UKLayoutParityReporting {
    /// Reports the rendered instrument/band preview grids and measured full-width sections.
    var ukLayoutParityReport: UKLayoutParityReport {
        UKLayoutParityPageReport.make(for: self)
    }
}

extension UKLeaderboardsViewController: UKLayoutParityReporting {
    /// Reports the overview's mounted paired card rows and measured full-width chrome.
    var ukLayoutParityReport: UKLayoutParityReport {
        UKLayoutParityPageReport.make(for: self)
    }
}

extension UKFullRankingsViewController: UKLayoutParityReporting {
    /// Reports full/combination ranking rows from the mounted board view.
    var ukLayoutParityReport: UKLayoutParityReport {
        UKLayoutParityPageReport.make(for: self)
    }
}

extension UKBandRankingsViewController: UKLayoutParityReporting {
    /// Reports band ranking rows from the mounted board view.
    var ukLayoutParityReport: UKLayoutParityReport {
        UKLayoutParityPageReport.make(for: self)
    }
}

extension UKRivalsPageViewController: UKLayoutParityReporting {
    /// Reports hub/category/rival-card grids and measured full-width heroes and headers.
    var ukLayoutParityReport: UKLayoutParityReport {
        UKLayoutParityPageReport.make(for: self)
    }
}

extension UKSettingsViewController: UKLayoutParityReporting {
    /// Reports the root topic grid and measured full-width sections.
    var ukLayoutParityReport: UKLayoutParityReport {
        UKLayoutParityPageReport.make(for: self, activeColumns: rootTopicColumns)
    }
}

extension UKShopViewController: UKLayoutParityReporting {
    /// Reports the Shop's rendered list/grid column count and measured full-width chrome.
    var ukLayoutParityReport: UKLayoutParityReport {
        UKLayoutParityPageReport.make(for: self)
    }
}

extension UKGlobalSearchViewController: UKLayoutParityReporting {
    /// Reports Global Search results and measured full-width chrome.
    var ukLayoutParityReport: UKLayoutParityReport {
        UKLayoutParityPageReport.make(for: self)
    }
}

extension UKPlayerBandsViewController: UKLayoutParityReporting {
    /// Reports paired band cards and measured full-width chrome.
    var ukLayoutParityReport: UKLayoutParityReport {
        UKLayoutParityPageReport.make(for: self)
    }
}
#endif
