#if os(macOS)
import AppKit
import Testing
@testable import FestivalUI
import FestivalDesign

// MARK: - Choreography (pattern `accordion`, issue #561)

@Test func accordionOpensContainerThenFadesContentIn() {
    let steps = AccordionChoreography.plan(expanded: true, from: .settled(false), reduceMotion: false)
    #expect(steps == [
        .init(delay: 0, change: .open),
        .init(delay: AccordionChoreography.resizeDuration, change: .showContent),
    ])
}

@Test func accordionFadesContentOutThenClosesContainer() {
    let steps = AccordionChoreography.plan(expanded: false, from: .settled(true), reduceMotion: false)
    #expect(steps == [
        .init(delay: 0, change: .hideContent),
        .init(delay: AccordionChoreography.fadeDuration, change: .close),
    ])
}

@Test func accordionReversesFromWhereTheMotionIs() {
    let openHidden = AccordionChoreography.Phase(isOpen: true, showsContent: false)
    // Reopened while the close was still fading: only the fade-in remains.
    #expect(AccordionChoreography.plan(expanded: true, from: openHidden, reduceMotion: false)
        == [.init(delay: 0, change: .showContent)])
    // Closed before the content faded in: the container closes at once.
    #expect(AccordionChoreography.plan(expanded: false, from: openHidden, reduceMotion: false)
        == [.init(delay: 0, change: .close)])
    #expect(AccordionChoreography.plan(expanded: true, from: .settled(true), reduceMotion: false).isEmpty)
    #expect(AccordionChoreography.plan(expanded: false, from: .settled(false), reduceMotion: false).isEmpty)
}

@Test func accordionMotionMatchesWebQuickFade() {
    // Web `QUICK_FADE_MS` (150 ms) per half; together the web `CollapseOnExit` 300 ms exit.
    #expect(AccordionChoreography.resizeDuration == 0.15)
    #expect(AccordionChoreography.fadeDuration == 0.15)
    #expect(AccordionChoreography.resizeDuration + AccordionChoreography.fadeDuration == 0.3)
}

@Test func accordionPhaseFollowsEachChange() {
    var phase = AccordionChoreography.Phase.settled(false)
    let sequence = AccordionChoreography.plan(expanded: true, from: phase, reduceMotion: false)
        + AccordionChoreography.plan(expanded: false, from: .settled(true), reduceMotion: false)
    var seen: [AccordionChoreography.Phase] = []
    for step in sequence {
        phase = phase.applying(step.change)
        seen.append(phase)
    }
    #expect(seen == [
        .init(isOpen: true, showsContent: false),
        .init(isOpen: true, showsContent: true),
        .init(isOpen: true, showsContent: false),
        .init(isOpen: false, showsContent: false),
    ])
}

@Test func accordionStateSwapsContentInPlaceWhileOpen() {
    var state = FestivalAccordionState<String>("Lead")
    state.request("Bass")
    #expect(state.shown == "Bass")
    #expect(state.showsContent)
    #expect(AccordionChoreography.plan(expanded: true, from: state.phase, reduceMotion: false).isEmpty)

    var closed = FestivalAccordionState<String>(nil)
    closed.request("Drums")
    // Nothing is laid out until the planned `open` step.
    #expect(closed.shown == nil)
    closed.apply(.open)
    #expect(closed.shown == "Drums")
    #expect(!closed.showsContent)
    closed.apply(.showContent)
    #expect(closed.phase == .settled(true))
    closed.request(nil)
    #expect(closed.shown == "Drums")
    closed.apply(.hideContent)
    closed.apply(.close)
    #expect(closed.shown == nil)
    #expect(closed.phase == .settled(false))
}

@Test func accordionBoolStateReportsRequestedDisclosure() {
    var state = FestivalAccordionState(expanded: false)
    #expect(!state.isExpanded)
    state.request(true)
    // VoiceOver hears the new state at once, while the sequence still runs.
    #expect(state.isExpanded)
    #expect(FestivalAccordionState(expanded: true).phase == .settled(true))
}

// MARK: - Reduce Motion (accessibility)

@Test func accordionUnderReduceMotionKeepsOnlyTheFade() {
    #expect(AccordionChoreography.animation(for: .open, reduceMotion: true) == nil)
    #expect(AccordionChoreography.animation(for: .close, reduceMotion: true) == nil)
    #expect(AccordionChoreography.animation(for: .showContent, reduceMotion: true) != nil)
    #expect(AccordionChoreography.animation(for: .hideContent, reduceMotion: true) != nil)
    #expect(AccordionChoreography.animation(for: .open, reduceMotion: false) != nil)
    let steps = AccordionChoreography.plan(expanded: true, from: .settled(false), reduceMotion: true)
    #expect(steps.map(\.change) == [.open, .showContent])
    #expect(steps[1].delay == AccordionChoreography.reducedMotionSettle)
    #expect(steps[1].delay < AccordionChoreography.resizeDuration)
}

// MARK: - Hosted accessibility











#endif
