#if DEBUG && os(iOS)
import FestivalCore
import FestivalDesign
import Testing
import UIKit
@testable import FestivalUI

// MARK: - Shop grid card pulse and pill breathe

/// The Item Shop grid card shows its status like the Songs rows: a pulsing outline on
/// the shared ``ShopPulseClock`` (``UKRowPulseBorderView``) and, for Leaving Tomorrow,
/// a pill whose fill rises and falls with that outline on the same two-second curve
/// (``UKShopBreatheFillView``; one capsule with no separate badge background). A plain
/// offer keeps the neutral rim and no pulse (web `ShopCard` passes no highlight class).
/// HIG Motion: looping decoration stops under Reduce Motion and an inactive scene;
/// HIG Accessibility: the spoken state never depends on the animation.
@MainActor
@Suite(.serialized)
struct ShopGridCardPulseTests {
    // MARK: - Helpers

    private func descendants<T: UIView>(of type: T.Type, in root: UIView) -> [T] {
        var found = root.subviews.compactMap { $0 as? T }
        for sub in root.subviews { found += descendants(of: type, in: sub) }
        return found
    }

    private func offer(id: String, leaving: Bool, isNew: Bool) throws -> ShopSong {
        try JSONDecoder().decode(
            ShopSong.self,
            from: Data("""
            {
              "songId": "\(id)",
              "title": "Fixture \(id)",
              "artist": "Synthetic Quartet",
              "year": 2026,
              "albumArt": null,
              "shopUrl": "https://www.fortnite.com/item-shop/jam-tracks/\(id)",
              "leavingTomorrow": \(leaving),
              "isNew": \(isNew)
            }
            """.utf8)
        )
    }

    /// A session that never reaches a service; the card only needs identity.
    private func session() -> FestivalSession {
        FestivalSession(factory: { throw FestivalAPIError.invalidResource })
    }

    private func configuredCell(highlight: ShopHighlight?, id: String) -> (UKShopGridCell, ShopSong) {
        let song = try! offer(id: id, leaving: highlight == .leavingTomorrow, isNew: highlight == .new)
        let cell = UKShopGridCell(frame: CGRect(x: 0, y: 0, width: 180, height: 180))
        UIViewController().view.addSubview(cell)
        cell.configure(offer: song, highlight: highlight, session: session())
        return (cell, song)
    }

    /// The pulse ring's border colour as a UIKit colour, or nil without a ring.
    private func pulseColor(_ cell: UKShopGridCell) -> UIColor? {
        guard let ring = descendants(of: UKRowPulseBorderView.self, in: cell).first?.layer.sublayers?.first,
              let cg = ring.borderColor else { return nil }
        return UIColor(cgColor: cg)
    }

    // MARK: - Tests

    @Test("A Leaving Tomorrow card pulses its outline and breathes its pill")
    func leavingCardPulsesOutlineAndBreathesPill() throws {
        let (cell, song) = configuredCell(highlight: .leavingTomorrow, id: "grid-leaving")
        let pulse = try #require(descendants(of: UKRowPulseBorderView.self, in: cell).first)
        #expect(!pulse.isHidden, "the Leaving outline must pulse like the Songs row's")
        #expect(pulseColor(cell) == UIColor(red: 239 / 255, green: 68 / 255, blue: 68 / 255, alpha: 1))
        #expect(descendants(of: UKShopBreatheFillView.self, in: cell).count == 1,
                "the Leaving pill fill breathes from the resting base (web shopBreatheRed)")
        let proxy = try #require(descendants(of: UKRowAccessibilityView.self, in: cell).first {
            $0.accessibilityIdentifier == "fst.shop.external.\(song.songId)"
        })
        #expect(proxy.accessibilityLabel?.contains("Leaving Tomorrow") == true,
                "the spoken state stays whether or not the pulse runs")
    }

    @Test("A New card pulses its outline and draws no pill fill")
    func newCardPulsesOutlineWithoutPillFill() throws {
        let (cell, _) = configuredCell(highlight: .new, id: "grid-new")
        let pulse = try #require(descendants(of: UKRowPulseBorderView.self, in: cell).first)
        #expect(!pulse.isHidden)
        #expect(pulseColor(cell) == BrandUIColors.gold)
        #expect(descendants(of: UKShopBreatheFillView.self, in: cell).isEmpty,
                "New is the gold outline alone (shop-offer-status R1)")
    }

    @Test("A plain card keeps the neutral rim and no pulse")
    func plainCardKeepsRimWithoutPulse() throws {
        let (cell, _) = configuredCell(highlight: nil, id: "grid-plain")
        let pulse = try #require(descendants(of: UKRowPulseBorderView.self, in: cell).first)
        #expect(pulse.isHidden, "a plain offer must not pulse (web ShopCard)")
        #expect(descendants(of: UKShopBreatheFillView.self, in: cell).isEmpty)
    }

    @Test("A reused grid cell hides the outgoing pulse")
    func reuseHidesThePulse() throws {
        let (cell, song) = configuredCell(highlight: .leavingTomorrow, id: "grid-reuse")
        let pulse = try #require(descendants(of: UKRowPulseBorderView.self, in: cell).first)
        #expect(!pulse.isHidden)
        cell.prepareForReuse()
        #expect(pulse.isHidden)
        cell.configure(offer: song, highlight: nil, session: session())
        #expect(pulse.isHidden, "rebinding a plain offer must not revive the pulse")
    }

    @Test("The grid pill and outline share the two-second in-phase curve")
    func pillAndOutlineShareCurve() {
        #expect(ShopRowPulseBorder.period == 2)
        #expect(ShopRowPulseBorder.intensity(at: 0, animating: true) < 0.001)
        #expect(abs(ShopRowPulseBorder.intensity(at: 0.5, animating: true) - 0.5) < 0.001)
        #expect(abs(ShopRowPulseBorder.intensity(at: 1, animating: true) - 1) < 0.001,
                "the fill reaches the full status colour with the outline's peak")
        #expect(ShopRowPulseBorder.intensity(at: 2, animating: true) < 0.001)
        for time in [0, 0.25, 0.5, 1, 1.5, 2] {
            let intensity = ShopRowPulseBorder.intensity(at: time, animating: true)
            #expect(abs(ShopRowPulseBorder.opacity(at: time, animating: true)
                - ShopRowPulseBorder.peak * intensity) < 0.001)
        }
        #expect(ShopRowPulseBorder.intensity(at: 0.7, animating: false) == 1,
                "held motion shows the static full colour")
        #expect(ShopStatusTone.period == 3,
                "Song Detail keeps its independent three-second breathe")
        let geometry = ShopPulseShape.capsuleFill.geometry(in: CGSize(width: 80, height: 28))
        #expect(geometry.cornerRadius == 14 && geometry.borderWidth == 0)
        #expect(geometry.frame == CGRect(x: 0, y: 0, width: 80, height: 28))
    }

    @Test("The pill base and animated fill share one capsule geometry")
    func pillBaseAndFillShareCapsuleGeometry() {
        let fill = UKShopBreatheFillView(tone: .leaving)
        fill.frame = CGRect(x: 0, y: 0, width: 120, height: 32)
        fill.layoutIfNeeded()
        let pulses = descendants(of: ShopPulseView.self, in: fill)
        #expect(pulses.count == 2, "the pill has a base and an animated fill, not a badge background")
        let layers = pulses.compactMap { $0.layer.sublayers?.first }
        #expect(layers.count == 2)
        guard layers.count == 2 else { return }
        let base = layers[0]
        let animated = layers[1]
        #expect(base.frame == animated.frame)
        #expect(base.frame == CGRect(x: 0, y: 0, width: 120, height: 32))
        #expect(base.cornerRadius == animated.cornerRadius)
        #expect(base.cornerRadius == 16)
        #expect(base.borderWidth == 0 && animated.borderWidth == 0)
        #expect(base.backgroundColor != nil && animated.backgroundColor != nil)
    }
}
#endif
