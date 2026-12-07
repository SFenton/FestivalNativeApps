import Testing
@testable import FestivalCore

@Suite("LoadMoreFooterTransition")
struct LoadMoreFooterTransitionTests {
    private func makeTransition(reduceMotion: Bool = false) -> LoadMoreFooterTransition {
        LoadMoreFooterTransition(timing: .standard(reduceMotion: reduceMotion))
    }

    @Test("the happy path grows, spins, fades, shrinks and collapses in order")
    func happyPath() {
        var transition = makeTransition()
        #expect(transition.reachEnd() == [.growSlot, .schedule(.grow)])
        #expect(transition.phase == .growing && transition.defersContent)
        #expect(transition.timerFired(.grow) == [
            .showSpinner(fade: .milliseconds(150)),
            .announceLoading,
            .schedule(.minimumSpinner),
        ])
        #expect(transition.contentReady().isEmpty)
        #expect(transition.timerFired(.minimumSpinner) == [
            .hideSpinner(fade: .milliseconds(500)), .schedule(.spinnerOut),
        ])
        #expect(transition.timerFired(.spinnerOut) == [
            .release(fades: true, announces: true), .shrinkSlot, .schedule(.shrink),
        ])
        #expect(transition.timerFired(.shrink).isEmpty)
        #expect(transition.phase == .collapsed && !transition.isActive)
    }

    @Test("content ready during grow skips the spinner")
    func readyDuringGrow() {
        var transition = makeTransition()
        _ = transition.reachEnd()
        #expect(transition.contentReady().isEmpty)
        #expect(transition.timerFired(.grow) == [
            .release(fades: true, announces: false), .shrinkSlot, .schedule(.shrink),
        ])
    }

    @Test("content ready after the minimum fades the spinner out immediately")
    func readyAfterMinimum() {
        var transition = makeTransition()
        _ = transition.reachEnd()
        _ = transition.timerFired(.grow)
        #expect(transition.timerFired(.minimumSpinner).isEmpty)
        #expect(transition.contentReady() == [
            .hideSpinner(fade: .milliseconds(500)), .schedule(.spinnerOut),
        ])
    }

    @Test("a boundary reached during shrink starts one more grow")
    func reachDuringShrink() {
        var transition = makeTransition()
        _ = transition.reachEnd()
        _ = transition.contentReady()
        _ = transition.timerFired(.grow)
        #expect(transition.phase == .shrinking)
        #expect(transition.reachEnd().isEmpty)
        #expect(transition.timerFired(.shrink) == [.growSlot, .schedule(.grow)])
        #expect(transition.phase == .growing)
    }

    @Test("ready while offscreen collapses instantly without a fade or announcement")
    func readyOffscreen() {
        var transition = makeTransition()
        _ = transition.reachEnd()
        #expect(transition.setFooterVisible(false).isEmpty)
        #expect(transition.contentReady() == [
            .hideSpinner(fade: .zero),
            .collapseSlot,
            .release(fades: false, announces: false),
        ])
        #expect(transition.phase == .collapsed)
    }

    @Test("hiding a ready footer releases it immediately")
    func hidesReadyFooter() {
        var transition = makeTransition()
        _ = transition.reachEnd()
        _ = transition.timerFired(.grow)
        _ = transition.contentReady()
        #expect(transition.setFooterVisible(false) == [
            .hideSpinner(fade: .zero),
            .collapseSlot,
            .release(fades: false, announces: false),
        ])
    }

    @Test("reset closes from every active phase and releases waiting content once")
    func resetEveryPhase() {
        for phase in LoadMoreFooterTransition.Phase.allCases {
            var transition = makeTransition()
            switch phase {
            case .collapsed: break
            case .growing:
                _ = transition.reachEnd()
                _ = transition.contentReady()
            case .spinning:
                _ = transition.reachEnd()
                _ = transition.timerFired(.grow)
                _ = transition.contentReady()
            case .spinnerOut:
                _ = transition.reachEnd()
                _ = transition.timerFired(.grow)
                _ = transition.timerFired(.minimumSpinner)
                _ = transition.contentReady()
            case .shrinking:
                _ = transition.reachEnd()
                _ = transition.contentReady()
                _ = transition.timerFired(.grow)
            }
            let effects = transition.reset()
            if phase == .collapsed {
                #expect(effects.isEmpty)
            } else {
                #expect(effects.contains(.hideSpinner(fade: .zero)))
                #expect(effects.contains(.collapseSlot))
                #expect(effects.contains(.release(fades: false, announces: false)) == (phase != .shrinking))
            }
            #expect(transition.phase == .collapsed)
        }
    }

    @Test("stale timers do not move or reveal the footer")
    func staleTimers() {
        var transition = makeTransition()
        let original = transition
        #expect(transition.timerFired(.spinnerOut).isEmpty)
        #expect(transition == original)
        _ = transition.reachEnd()
        #expect(transition.timerFired(.minimumSpinner).isEmpty)
        #expect(transition.phase == .growing)
    }

    @Test("Reduce Motion removes fades and resize but retains the 400 ms hold")
    func reducedMotionTiming() {
        let timing = LoadMoreFooterTransition.Timing.standard(reduceMotion: true)
        #expect(timing.resize == .zero)
        #expect(timing.spinner.spinnerIn == .zero)
        #expect(timing.spinner.spinnerOut == .zero)
        #expect(timing.spinner.minimumSpinner == .milliseconds(400))
        #expect(timing.duration(of: .grow) == .zero)
        #expect(timing.duration(of: .minimumSpinner) == .milliseconds(400))
        #expect(timing.duration(of: .spinnerOut) == .zero)
        #expect(timing.duration(of: .shrink) == .zero)
    }

    @Test("standard footer timing matches the shared spinner and accordion resize")
    func standardTiming() {
        let timing = LoadMoreFooterTransition.Timing.standard(reduceMotion: false)
        #expect(LoadMoreFooterTransition.Timing.resizeDuration == .milliseconds(150))
        #expect(timing.resize == .milliseconds(150))
        #expect(timing.spinner == ReloadTransition.Timing.standard(reduceMotion: false))
        #expect(LoadMoreFooterTransition.Timing.resizeDuration == .milliseconds(150))
    }
}

private extension LoadMoreFooterTransition.Phase {
    static var allCases: [Self] {
        [.collapsed, .growing, .spinning(minimumElapsed: false), .spinnerOut, .shrinking]
    }
}
