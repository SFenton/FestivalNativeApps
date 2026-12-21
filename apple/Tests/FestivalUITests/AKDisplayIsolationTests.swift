#if os(macOS)
import Foundation
import Testing
@testable import FestivalUI
import AppKit

private final class DIFixedDefaults: UserDefaults {
    private let values: [String: Bool]

    init(_ values: [String: Bool]) {
        self.values = values
        super.init(suiteName: "fst.di.fixed.\(UUID().uuidString)")!
    }

    override func bool(forKey defaultName: String) -> Bool {
        values[defaultName] ?? false
    }

    override func object(forKey defaultName: String) -> Any? {
        values[defaultName].map(NSNumber.init(value:))
    }

    override func set(_ value: Any?, forKey defaultName: String) {
        Issue.record("DI fixture write")
    }

    override func set(_ value: Bool, forKey defaultName: String) {
        Issue.record("DI fixture write")
    }

    override func removeObject(forKey defaultName: String) {
        Issue.record("DI fixture write")
    }
}

private struct N3SurfaceCase: Sendable {
    let input: (Bool, Bool, Bool, Bool)
    let expected: (Bool, Bool, Bool, Bool)
}

private struct N3MotionCase: Sendable {
    let system: Bool
    let app: Bool
    let expected: Bool
}

@MainActor
@Suite(.serialized)
struct AKDisplayIsolationTests {
    @Test(arguments: [
        N3SurfaceCase(input: (false, false, false, false), expected: (false, false, false, false)),
        .init(input: (false, false, false, true),  expected: (false, false, false, true)),
        .init(input: (false, false, true,  false), expected: (false, false, true,  false)),
        .init(input: (false, false, true,  true),  expected: (false, false, true,  true)),
        .init(input: (false, true,  false, false), expected: (false, true,  false, false)),
        .init(input: (false, true,  false, true),  expected: (false, true,  false, true)),
        .init(input: (false, true,  true,  false), expected: (false, true,  true,  false)),
        .init(input: (false, true,  true,  true),  expected: (false, true,  true,  true)),
        .init(input: (true,  false, false, false), expected: (true,  false, false, false)),
        .init(input: (true,  false, false, true),  expected: (true,  false, false, true)),
        .init(input: (true,  false, true,  false), expected: (true,  false, true,  false)),
        .init(input: (true,  false, true,  true),  expected: (true,  false, true,  true)),
        .init(input: (true,  true,  false, false), expected: (true,  true,  false, false)),
        .init(input: (true,  true,  false, true),  expected: (true,  true,  false, true)),
        .init(input: (true,  true,  true,  false), expected: (true,  true,  true,  false)),
        .init(input: (true,  true,  true,  true),  expected: (true,  true,  true,  true)),
    ], [false, true])
    fileprivate func n3CardSurfacePreferenceMatrix(_ row: N3SurfaceCase, appReduceMotion: Bool) {
        let (systemTransparency, systemContrast, lessTransparency, moreContrast) = row.input
        let defaults = DIFixedDefaults([
            "fst.accessibility.lessTransparency": lessTransparency,
            "fst.accessibility.moreContrast": moreContrast,
            "fst.accessibility.reduceMotion": appReduceMotion,
        ])

        let actual = AKLayout.cardSurface(
            defaults: defaults, systemTransparency: systemTransparency, systemContrast: systemContrast
        )
        #expect(actual.systemTransparency == row.expected.0)
        #expect(actual.systemContrast == row.expected.1)
        #expect(actual.lessTransparency == row.expected.2)
        #expect(actual.moreContrast == row.expected.3)
    }

    @Test(arguments: [
        N3MotionCase(system: false, app: false, expected: false),
        .init(system: false, app: true, expected: true),
        .init(system: true, app: false, expected: true),
        .init(system: true, app: true, expected: true),
    ])
    fileprivate func n3ReduceMotionPreferenceMatrix(_ row: N3MotionCase) {
        let defaults = DIFixedDefaults(["fst.accessibility.reduceMotion": row.app])

        let actual = AKLayout.reduceMotion(defaults: defaults, system: row.system)
        #expect(actual == row.expected)
    }
#if DEBUG
    @Test func n1PrecedenceAndRebinding() throws {
        let f = DIFixtures()
        weak var weakCard: AKCardView?, weakRebound: AKCardView?, weakCaptured: AKCardView?
        try autoreleasepool {
            try AKLayout.$liveFallbackProbe.withValue(f.probe) {
                let a = DIHostWindow(f.a), b = DIHostWindow(f.b)
                let nilHost = DIHostWindow(nil), plain = DIChainWindow()
                defer { diTeardown([a, b, nilHost, plain]) }
                let card = AKLayout.$displayInputs.withValue(f.c) { AKCardView(frame: .zero) }
                weakCard = card

                var d = f.probe.count
                try AKLayout.$displayInputs.withValue(f.b) {
                    try diMount(card, in: a, expect: f.a.defaults)
                    #expect(AKLayout.displayInputs(for: card, captured: f.c) === f.a)
                    diSurface(card.surfaceSettings(), diA)
                    #expect(card.usesOpaqueFill)
                }
                #expect(f.probe.count - d == 0)
                d = f.probe.count
                try AKLayout.$displayInputs.withValue(f.b) {
                    try diMount(card, in: plain, expect: f.b.defaults)
                    #expect(AKLayout.displayInputs(for: card, captured: f.c) === f.b)
                    diSurface(card.surfaceSettings(), diB)
                }
                #expect(f.probe.count - d == 0)
                d = f.probe.count
                diSurface(card.surfaceSettings(), diC)
                #expect(f.probe.count - d == 0)
                d = f.probe.count
                try AKLayout.$displayInputs.withValue(f.b) {
                    try diMount(card, in: nilHost, expect: f.b.defaults)
                    #expect(AKLayout.displayInputs(for: card, captured: f.c) === f.b)
                    diSurface(card.surfaceSettings(), diB)
                }
                #expect(f.probe.count - d == 0)
                try diDetach(card)

                let unscoped = NSView()
                d = f.probe.count
                #expect(AKLayout.displayInputs(for: unscoped, captured: nil) == nil)
                #expect(f.probe.count - d == 0)
                diMountView(unscoped, in: plain)
                #expect(AKLayout.displayInputs(for: unscoped, captured: nil) == nil)
                #expect(f.probe.count - d == 0)
                diSurface(AKLayout.cardSurface(for: unscoped, captured: .none), diS)
                #expect(f.probe.count - d >= 1)
                unscoped.removeFromSuperview()

                let rebound = AKCardView(frame: .zero)
                weakRebound = rebound
                for (host, inputs, surface, opaque) in [(a, f.a, diA, true), (b, f.b, diB, false), (a, f.a, diA, true)] {
                    d = f.probe.count
                    try diMount(rebound, in: host, expect: inputs.defaults)
                    diSurface(rebound.surfaceSettings(), surface)
                    #expect(rebound.usesOpaqueFill == opaque)
                    rebound.refreshSurface()
                    diSurface(rebound.surfaceSettings(), surface)
                    #expect(rebound.usesOpaqueFill == opaque)
                    #expect(f.probe.count - d == 0)
                }
                d = f.probe.count
                try diDetach(rebound)
                diSurface(rebound.surfaceSettings(), diS)
                #expect(f.probe.count - d >= 1)

                let captured = AKLayout.$displayInputs.withValue(f.c) { AKCardView(frame: .zero) }
                weakCaptured = captured
                d = f.probe.count
                try diMount(captured, in: a, expect: f.a.defaults)
                diSurface(captured.surfaceSettings(), diA)
                #expect(captured.usesOpaqueFill)
                captured.refreshSurface()
                diSurface(captured.surfaceSettings(), diA)
                #expect(captured.usesOpaqueFill)
                #expect(f.probe.count - d == 0)
                d = f.probe.count
                try diMount(captured, in: plain, expect: f.c.defaults)
                diSurface(captured.surfaceSettings(), diC)
                #expect(captured.usesOpaqueFill)
                captured.refreshSurface()
                diSurface(captured.surfaceSettings(), diC)
                #expect(captured.usesOpaqueFill)
                #expect(f.probe.count - d == 0)
                try diDetach(captured)
            }
        }
        try #require(weakCard == nil)
        try #require(weakRebound == nil)
        try #require(weakCaptured == nil)
    }

    @Test func n1WindowlessAndReattachment() throws {
        let f = DIFixtures()
        weak var weakCard: AKCardView?
        try autoreleasepool {
            try AKLayout.$liveFallbackProbe.withValue(f.probe) {
                let a = DIHostWindow(f.a), b = DIHostWindow(f.b)
                defer { diTeardown([a, b]) }
                let card = AKCardView(frame: NSRect(x: 0, y: 0, width: 100, height: 40))
                weakCard = card
                #expect(card.subviews.count == 1)
                let rim = try #require(card.subviews.first)
                #expect(!rim.isAccessibilityElement())
                #expect(rim.frame == .zero)
                var d = f.probe.count
                card.refreshSurface()
                #expect(rim.frame == card.bounds)
                #expect(!card.usesOpaqueFill)
                #expect(f.probe.count - d == 0)
                rim.frame = .zero
                card.setFrameSize(NSSize(width: 160, height: 60))
                #expect(rim.frame == NSRect(x: 0, y: 0, width: 60, height: 20))
                card.refreshSurface()
                #expect(rim.frame == card.bounds)
                #expect(f.probe.count - d == 0)
                d = f.probe.count
                try diMount(card, in: a, expect: f.a.defaults)
                diSurface(card.surfaceSettings(), diA)
                #expect(card.usesOpaqueFill)
                #expect(f.probe.count - d == 0)
                d = f.probe.count
                try diDetach(card)
                #expect(f.probe.count - d == 0)
                try diMount(card, in: a, expect: f.a.defaults)
                d = f.probe.count
                a.contentView = nil
                try #require(card.observerScopeForTesting.suite == nil && !card.observerScopeForTesting.workspace)
                #expect(f.probe.count - d == 0)
                d = f.probe.count
                try diMount(card, in: b, expect: f.b.defaults)
                diSurface(card.surfaceSettings(), diB)
                #expect(!card.usesOpaqueFill)
                #expect(f.probe.count - d == 0)
                try diDetach(card)
                d = f.probe.count
                diSurface(card.surfaceSettings(), diS)
                #expect(f.probe.count - d >= 1)
            }
        }
        try #require(weakCard == nil)
    }

    @Test(arguments: 0..<8) func n1WindowChain(_ scenario: Int) throws {
        let f = DIFixtures()
        weak var weakCard: AKCardView?
        try autoreleasepool {
            try AKLayout.$liveFallbackProbe.withValue(f.probe) {
                let count = scenario == 5 ? 7 : scenario == 6 ? 8 : scenario == 2 || scenario == 7 ? 2 : 1
                let chain = (0..<count).map { _ in DIChainWindow() }
                let a = DIHostWindow(f.a), b = DIHostWindow(f.b)
                let c = DIHostWindow(f.c), empty = DIHostWindow(nil)
                let windows = chain + [a, b, c, empty]
                defer { diTeardown(windows) }
                var expected = f.a
                var surface = diA
                switch scenario {
                case 0:
                    chain[0].stubSheetParent = a
                    #expect(chain[0].stubParent == nil)
                case 1:
                    chain[0].stubParent = b
                    #expect(chain[0].stubSheetParent == nil)
                    expected = f.b; surface = diB
                case 2:
                    chain[0].stubParent = chain[1]
                    chain[1].stubSheetParent = c
                    #expect(chain[0].stubSheetParent == nil)
                    #expect(chain[1].stubParent == nil)
                    expected = f.c; surface = diC
                case 3:
                    chain[0].stubSheetParent = a
                    chain[0].stubParent = b
                case 4:
                    chain[0].stubSheetParent = empty
                    empty.stubParent = b
                    #expect(chain[0].stubParent == nil)
                    #expect(empty.stubSheetParent == nil)
                    expected = f.b; surface = diB
                case 5, 6:
                    for index in 0..<(chain.count - 1) {
                        chain[index].stubParent = chain[index + 1]
                    }
                    chain[chain.count - 1].stubParent = a
                    for link in chain { #expect(link.stubSheetParent == nil) }
                    if scenario == 6 { expected = f.b; surface = diB }
                default:
                    chain[0].stubParent = chain[1]
                    chain[1].stubParent = chain[0]
                    #expect(chain[0].stubSheetParent == nil)
                    #expect(chain[1].stubSheetParent == nil)
                    expected = f.b; surface = diB
                }
                let card = AKCardView(frame: .zero)
                weakCard = card
                let d = f.probe.count
                let check = {
                    try diMount(card, in: chain[0], expect: expected.defaults)
                    card.refreshSurface()
                    #expect(AKLayout.displayInputs(for: card, captured: nil) === expected)
                    diSurface(card.surfaceSettings(), surface)
                    #expect(card.usesOpaqueFill == (surface.systemTransparency || surface.lessTransparency || surface.moreContrast))
                }
                if scenario >= 6 {
                    try AKLayout.$displayInputs.withValue(f.b, operation: check)
                } else {
                    try check()
                }
                #expect(f.probe.count - d == 0)
                try diDetach(card)
                #expect(f.probe.count - d == 0)
            }
        }
        try #require(weakCard == nil)
    }

    @Test func n1ContrastAndMotionReaders() throws {
        let f = DIFixtures()
        weak var weakCard: AKCardView?
        try autoreleasepool {
            try AKLayout.$liveFallbackProbe.withValue(f.probe) {
                let a = DIHostWindow(f.a), b = DIHostWindow(f.b), plain = DIChainWindow()
                defer { diTeardown([a, b, plain]) }
                var d = f.probe.count
                AKLayout.$displayInputs.withValue(f.a) { #expect(!AKLayout.increasedContrast) }
                AKLayout.$displayInputs.withValue(f.b) { #expect(AKLayout.increasedContrast) }
                AKLayout.$displayInputs.withValue(f.c) { #expect(AKLayout.increasedContrast) }
                let card = AKCardView(frame: .zero)
                weakCard = card
                try diMount(card, in: b, expect: f.b.defaults)
                #expect(AKLayout.increasedContrast(for: card, captured: .none))
                #expect(f.probe.count - d == 0)
                try diDetach(card)

                weak var weakView: NSView?
                let reader = autoreleasepool {
                    let view = NSView()
                    weakView = view
                    let read = AKLayout.motionReader(anchoredTo: view)
                    diMountView(view, in: a)
                    #expect(read())
                    diMountView(view, in: b)
                    #expect(!read())
                    view.removeFromSuperview()
                    b.contentView = nil
                    return read
                }
                try #require(weakView == nil)
                #expect(f.probe.count - d == 0)
                d = f.probe.count
                #expect(!reader())
                #expect(f.probe.count - d >= 1)

                weak var weakCaptured: NSView?
                d = f.probe.count
                let capturedReader = autoreleasepool {
                    let view = NSView()
                    weakCaptured = view
                    let read = AKLayout.$displayInputs.withValue(f.c) {
                        AKLayout.motionReader(anchoredTo: view)
                    }
                    diMountView(view, in: b)
                    #expect(!read())
                    view.removeFromSuperview()
                    b.contentView = nil
                    return read
                }
                try #require(weakCaptured == nil)
                #expect(capturedReader())
                #expect(f.probe.count - d == 0)

                let view = NSView()
                let callTimeReader = AKLayout.motionReader(anchoredTo: view)
                diMountView(view, in: plain)
                d = f.probe.count
                AKLayout.$displayInputs.withValue(f.c) { #expect(callTimeReader()) }
                let captured = AKLayout.$displayInputs.withValue(f.a) { AKLayout.motionReader() }
                #expect(captured())
                AKLayout.$displayInputs.withValue(f.b) { #expect(captured()) }
                let unscoped = AKLayout.motionReader()
                AKLayout.$displayInputs.withValue(f.c) {
                    #expect(unscoped())
                    #expect(AKLayout.reduceMotion)
                }
                AKLayout.$displayInputs.withValue(f.b) { #expect(!AKLayout.reduceMotion) }
                #expect(f.probe.count - d == 0)
                d = f.probe.count
                #expect(!unscoped())
                #expect(f.probe.count - d >= 1)
            }
        }
        try #require(weakCard == nil)
    }

    @Test func n1InjectedSurface() throws {
        let f = DIFixtures()
        weak var weakCard: AKCardView?
        try autoreleasepool {
            try AKLayout.$liveFallbackProbe.withValue(f.probe) {
                let a = DIHostWindow(f.a), plain = DIChainWindow()
                defer { diTeardown([a, plain]) }
                let card = AKCardView(frame: .zero)
                weakCard = card
                var d = f.probe.count
                card.surfaceSettings = { diS }
                try diMount(card, in: a, expect: f.a.defaults)
                #expect(!card.usesOpaqueFill)
                diSurface(card.surfaceSettings(), diS)
                #expect(f.probe.count - d == 0)
                d = f.probe.count
                card.surfaceSettings = { diA }
                #expect(card.usesOpaqueFill)
                diSurface(card.surfaceSettings(), diA)
                try AKLayout.$displayInputs.withValue(f.b) {
                    try diMount(card, in: plain, expect: f.b.defaults)
                }
                #expect(card.usesOpaqueFill)
                diSurface(card.surfaceSettings(), diA)
                #expect(f.probe.count - d == 0)
                try diDetach(card)
                d = f.probe.count
                card.refreshSurface()
                #expect(card.usesOpaqueFill)
                #expect(f.probe.count - d == 0)
            }
        }
        try #require(weakCard == nil)
    }

    @Test func n2TwoHostsSwap() throws {
        let f = DIFixtures()
        weak var weakFirst: AKCardView?, weakSecond: AKCardView?
        try autoreleasepool {
            try AKLayout.$liveFallbackProbe.withValue(f.probe) {
                let a = DIHostWindow(f.a), b = DIHostWindow(f.b)
                defer { diTeardown([a, b]) }
                let first = AKCardView(frame: .zero), second = AKCardView(frame: .zero)
                weakFirst = first; weakSecond = second
                var d = f.probe.count
                try diMount(first, in: a, expect: f.a.defaults)
                try diMount(second, in: b, expect: f.b.defaults)
                diSurface(first.surfaceSettings(), diA)
                diSurface(second.surfaceSettings(), diB)
                #expect(first.usesOpaqueFill && !second.usesOpaqueFill)
                #expect(f.probe.count - d == 0)
                d = f.probe.count
                try diDetach(first)
                try diDetach(second)
                try diMount(first, in: b, expect: f.b.defaults)
                try diMount(second, in: a, expect: f.a.defaults)
                diSurface(first.surfaceSettings(), diB)
                diSurface(second.surfaceSettings(), diA)
                #expect(!first.usesOpaqueFill && second.usesOpaqueFill)
                #expect(f.probe.count - d == 0)
                try diDetach(first)
                try diDetach(second)
            }
        }
        try #require(weakFirst == nil)
        try #require(weakSecond == nil)
    }

    @Test func n3ScopedReadersMatchPureHelpers() throws {
        let f = DIFixtures()
        try AKLayout.$liveFallbackProbe.withValue(f.probe) {
            for inputs in [f.a, f.b, f.c] {
                weak var weakCard: AKCardView?
                try autoreleasepool {
                    let host = DIHostWindow(inputs)
                    defer { diTeardown([host]) }
                    let card = AKCardView(frame: .zero)
                    weakCard = card
                    let d = f.probe.count
                    try diMount(card, in: host, expect: inputs.defaults)
                    let actual = AKLayout.cardSurface(for: card, captured: .none)
                    let expected = AKLayout.cardSurface(
                        defaults: inputs.defaults, systemTransparency: inputs.reduceTransparency,
                        systemContrast: inputs.increaseContrast
                    )
                    diSurface(actual, expected)
                    #expect(AKLayout.reduceMotion(for: card, captured: .none) ==
                            AKLayout.reduceMotion(defaults: inputs.defaults, system: inputs.reduceMotion))
                    #expect(AKLayout.increasedContrast(for: card, captured: .none) ==
                            (inputs.increaseContrast || inputs.defaults.bool(forKey: "fst.accessibility.moreContrast")))
                    #expect(f.probe.count - d == 0)
                    try diDetach(card)
                }
                try #require(weakCard == nil)
            }
        }
    }

    @Test func di1rtObserverRouting() throws {
        let f = DIFixtures()
        try #require(f.a.defaults !== f.b.defaults && f.a.defaults !== f.c.defaults &&
                     f.b.defaults !== f.c.defaults)
        weak var weakRehosted: AKCardView?, weakCaptured: AKCardView?, weakChained: AKCardView?
        try autoreleasepool {
            try AKLayout.$liveFallbackProbe.withValue(f.probe) {
                let a = DIHostWindow(f.a), b = DIHostWindow(f.b)
                let plain = DIChainWindow(), chain = DIChainWindow(), chainHost = DIHostWindow(f.a)
                defer { diTeardown([a, b, plain, chain, chainHost]) }
                let d = f.probe.count

                let rehosted = AKCardView(frame: .zero)
                weakRehosted = rehosted
                try diMount(rehosted, in: a, expect: f.a.defaults)
                rehosted.refreshSurface()
                try #require(rehosted.observerScopeForTesting.suite === f.a.defaults &&
                             !rehosted.observerScopeForTesting.workspace)
                #expect(f.probe.count - d == 0)
                try diMount(rehosted, in: b, expect: f.b.defaults)
                #expect(f.probe.count - d == 0)
                try diDetach(rehosted)
                #expect(f.probe.count - d == 0)

                let captured = AKLayout.$displayInputs.withValue(f.c) { AKCardView(frame: .zero) }
                weakCaptured = captured
                try diMount(captured, in: plain, expect: f.c.defaults)
                #expect(f.probe.count - d == 0)
                try diDetach(captured)

                chain.stubSheetParent = chainHost
                let chained = AKCardView(frame: .zero)
                weakChained = chained
                try diMount(chained, in: chain, expect: f.a.defaults)
                #expect(f.probe.count - d == 0)
                try diDetach(chained)
                #expect(f.probe.count - d == 0)
            }
        }
        try #require(weakRehosted == nil)
        try #require(weakCaptured == nil)
        try #require(weakChained == nil)
    }

#endif
}
#if DEBUG
@MainActor
private class DIChainWindow: NSWindow {
    weak var stubSheetParent: NSWindow?
    weak var stubParent: NSWindow?

    override var sheetParent: NSWindow? { stubSheetParent }
    override var parent: NSWindow? {
        get { stubParent }
        set { stubParent = newValue }
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(di: Void = ()) {
        super.init(contentRect: NSRect(x: -10_000, y: -10_000, width: 200, height: 100),
                   styleMask: .borderless, backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        #expect(!isVisible)
    }
}

@MainActor
private final class DIHostWindow: DIChainWindow, AKDisplayInputsHost {
    var displayInputs: AKLayout.DisplayInputs?

    init(_ inputs: AKLayout.DisplayInputs?) {
        self.displayInputs = inputs
        super.init()
    }
}

@MainActor
private final class DIFixtures {
    let a: AKLayout.DisplayInputs
    let b: AKLayout.DisplayInputs
    let c: AKLayout.DisplayInputs
    let probe = AKLayout.LiveFallbackProbe()

    init() {
        a = AKLayout.DisplayInputs(defaults: DIFixedDefaults([:]))
        a.reduceTransparency = true
        a.reduceMotion = true
        b = AKLayout.DisplayInputs(defaults: DIFixedDefaults([:]))
        b.increaseContrast = true
        c = AKLayout.DisplayInputs(defaults: DIFixedDefaults([
            "fst.accessibility.lessTransparency": true,
            "fst.accessibility.moreContrast": true,
            "fst.accessibility.reduceMotion": true,
        ]))
    }
}

@MainActor
private func diMountView(_ view: NSView, in window: DIChainWindow) {
    view.removeFromSuperview()
    let container = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
    window.contentView = container
    container.addSubview(view)
    #expect(view.superview === container)
    #expect(view.window === window)
}

@MainActor
private func diMount(_ card: AKCardView, in window: DIChainWindow, expect suite: UserDefaults) throws {
    try diDetach(card)
    diMountView(card, in: window)
    let scope = card.observerScopeForTesting
    try #require(scope.suite === suite && !scope.workspace)
}

@MainActor
private func diDetach(_ card: AKCardView) throws {
    card.removeFromSuperview()
    let scope = card.observerScopeForTesting
    try #require(scope.suite == nil && !scope.workspace)
}

@MainActor
private func diTeardown(_ windows: [DIChainWindow]) {
    for window in windows { window.contentView = nil }
    for window in windows {
        window.stubSheetParent = nil
        window.stubParent = nil
        #expect(!window.isVisible)
    }
}

@MainActor
private func diSurface(_ actual: AKLayout.Surface, _ expected: AKLayout.Surface) {
    #expect(actual.systemTransparency == expected.systemTransparency)
    #expect(actual.systemContrast == expected.systemContrast)
    #expect(actual.lessTransparency == expected.lessTransparency)
    #expect(actual.moreContrast == expected.moreContrast)
}

private let diA: AKLayout.Surface = (true, false, false, false)
private let diB: AKLayout.Surface = (false, true, false, false)
private let diC: AKLayout.Surface = (false, false, true, true)
private let diS: AKLayout.Surface = (false, false, false, false)

extension AKDisplayIsolationTests {
    @MainActor
    @Suite(.serialized, .enabled(if: AKLayout.liveFallbackPolicy == .deny))
    struct DenyProcess {
        @Test func denyUnscopedReaders() {
            var n = AKLayout.liveFallbackCount
            diSurface(AKLayout.cardSurface, diS)
            #expect(AKLayout.liveFallbackCount - n >= 1)
            n = AKLayout.liveFallbackCount
            #expect(!AKLayout.increasedContrast)
            #expect(AKLayout.liveFallbackCount - n >= 1)
            n = AKLayout.liveFallbackCount
            #expect(!AKLayout.reduceMotion)
            #expect(AKLayout.liveFallbackCount - n >= 1)
            n = AKLayout.liveFallbackCount
            let reader = AKLayout.motionReader()
            #expect(!reader())
            #expect(AKLayout.liveFallbackCount - n == 1)
        }

        @Test func denyWindowlessCardAndScopedProbe() throws {
            weak var weakCard: AKCardView?
            try autoreleasepool {
                let card = AKCardView(frame: .zero)
                weakCard = card
                var n = AKLayout.liveFallbackCount
                diSurface(card.surfaceSettings(), diS)
                #expect(AKLayout.liveFallbackCount - n >= 1)
                try diDetach(card)
                let probe = AKLayout.LiveFallbackProbe()
                n = AKLayout.liveFallbackCount
                let p = probe.count
                AKLayout.$liveFallbackProbe.withValue(probe) {
                    diSurface(AKLayout.cardSurface, diS)
                }
                #expect(probe.count - p == 1)
                #expect(AKLayout.liveFallbackCount - n == 1)
            }
            try #require(weakCard == nil)
        }
    }
}
#endif
#endif
