import Foundation
import Testing
@testable import FestivalCore

@Suite("FirstRunAlbumGridFit")
struct FirstRunAlbumGridFitTests {
    @Test("Target stages keep complete web-sized columns and fill all rows")
    func targetStages() {
        #expect(FirstRunAlbumGridFit.solve(width: 313, height: 241, scale: 3).capacity == 15)
        #expect(FirstRunAlbumGridFit.solve(width: 360, height: 285, scale: 3).capacity == 15)
        #expect(FirstRunAlbumGridFit.solve(width: 472, height: 402, scale: 3).capacity == 20)
        #expect(FirstRunAlbumGridFit.solve(width: 294, height: 312, scale: 3).capacity == 25)
        let se3 = FirstRunAlbumGridFit.solve(width: 375, height: 300, scale: 3)
        #expect(se3.rows >= 1 && se3.columns >= 1)
        #expect(se3.capacity > 0)
    }

    @Test("Row thresholds and column selection are pixel-floor deterministic")
    func thresholds() {
        #expect(FirstRunAlbumGridFit.solve(width: 472, height: 185.5, scale: 2).rows == 1)
        #expect(FirstRunAlbumGridFit.solve(width: 472, height: 186, scale: 2).rows == 2)
        #expect(FirstRunAlbumGridFit.solve(width: 360, height: 287.2, scale: 2).rows == 4)
        #expect(FirstRunAlbumGridFit.solve(width: 230, height: 300, scale: 2).columns == 4)
        let short = FirstRunAlbumGridFit.solve(width: 294, height: 40, scale: 2)
        #expect(short.rows == 1 && short.side == 40)
    }

    @Test("Sparse pools refit whole tiles without changing to a smaller tile")
    func sparsePools() {
        let full = FirstRunAlbumGridFit.solve(width: 472, height: 402, scale: 3)
        let fifteen = full.fitted(toPool: 15, width: 472, height: 402, scale: 3)
        #expect(fifteen.columns == 4 && fifteen.rows == 4)
        #expect(fifteen.side >= full.side && fifteen.side <= 115)
        let seven = full.fitted(toPool: 7, width: 472, height: 402, scale: 3)
        #expect(seven.columns == 2 && seven.rows == 4)
        #expect(seven.side >= full.side)
        #expect(full.fitted(toPool: 0, width: 472, height: 402, scale: 3) == full)
        #expect(full.fitted(toPool: full.capacity, width: 472, height: 402, scale: 3) == full)
    }

    @Test("Non-positive and non-finite geometry has no fit")
    func invalidGeometry() {
        #expect(FirstRunAlbumGridFit.solve(width: 0, height: 300, scale: 3).capacity == 0)
        #expect(FirstRunAlbumGridFit.solve(width: 300, height: -1, scale: 3).capacity == 0)
        #expect(FirstRunAlbumGridFit.solve(width: .infinity, height: 300, scale: 3).capacity == 0)
    }
}
