import Foundation
import Testing
@testable import FestivalCore

@Suite("Songs header subtitle transition")
struct SongsHeaderSubtitleTransitionTests {
    @Test("An already-loaded catalogue reveals directly into the subtitle")
    func firstLoad() {
        var transition = SongsHeaderSubtitleTransition()
        transition.revealFirst("728 Songs", now: .milliseconds(20), cold: true)
        #expect(transition.phase == .subtitle)
        #expect(transition.displayedSubtitle == "728 Songs")
        #expect(transition.subtitleFadeMilliseconds == 400)
    }

    @Test("Loading status has the lowest priority and its own copy")
    func loadingStatus() {
        #expect(SongsHeaderSubtitleTransition.Status.loading.rawValue == 0)
        #expect(SongsHeaderSubtitleTransition.Status.loading.text == "Loading Songs\u{2026}")
        #expect(SongsHeaderSubtitleTransition.Status.loading.rawValue
            < SongsHeaderSubtitleTransition.Status.filtering.rawValue)
    }

    @Test("Work beginning while hidden enters the spinner immediately")
    func loadingFromHidden() {
        var transition = SongsHeaderSubtitleTransition()
        transition.begin(.loading, pendingSubtitle: nil, now: .milliseconds(10))
        #expect(transition.phase == .spinner)
        #expect(transition.status == .loading)
        #expect(transition.status?.text == "Loading Songs…")
        #expect(transition.displayedSubtitle == nil)
        #expect(transition.isWorkPending)
        #expect(transition.nextDelayMilliseconds(now: .milliseconds(10)) == nil)
    }

    @Test("Loading finishes into the first count after the minimum hold")
    func loadingFinishesToSubtitle() {
        var transition = SongsHeaderSubtitleTransition()
        let revision = transition.begin(.loading, pendingSubtitle: nil, now: .milliseconds(0))
        transition.finishWork("728 Songs", revision: revision, revealReady: true, now: .milliseconds(100))
        #expect(transition.phase == .spinner)
        transition.advance(now: .milliseconds(400))
        #expect(transition.phase == .spinnerOut)
        transition.advance(now: .milliseconds(600))
        #expect(transition.phase == .subtitle)
        #expect(transition.displayedSubtitle == "728 Songs")
        #expect(transition.status == nil)
    }

    @Test("Loading that fails settles to hidden")
    func loadingFailureHides() {
        var transition = SongsHeaderSubtitleTransition()
        transition.begin(.loading, pendingSubtitle: nil, now: .milliseconds(0))
        transition.finishWork(nil, revealReady: true, now: .milliseconds(400))
        #expect(transition.phase == .spinnerOut)
        transition.advance(now: .milliseconds(600))
        #expect(transition.phase == .hidden)
        #expect(transition.displayedSubtitle == nil)
        #expect(transition.status == nil)
    }

    @Test("Publication work upgrades loading and does not lock out the count")
    func loadingUpgradesToUpdating() {
        var transition = SongsHeaderSubtitleTransition()
        transition.begin(.loading, pendingSubtitle: nil, now: .milliseconds(0))
        let revision = transition.begin(
            .updating, pendingSubtitle: nil, now: .milliseconds(50),
            spinnerOutMilliseconds: SongsHeaderSubtitleTransition.publicationSpinnerOutMilliseconds
        )
        #expect(transition.phase == .spinner)
        #expect(transition.status == .updating)
        transition.begin(.loading, pendingSubtitle: nil, now: .milliseconds(60))
        #expect(transition.status == .updating)
        transition.finishWork("3 Songs", revision: revision + 1, revealReady: true, now: .milliseconds(500))
        transition.advance(now: .milliseconds(1000))
        #expect(transition.phase == .subtitle)
        #expect(transition.displayedSubtitle == "3 Songs")
    }

    @Test("Hide from the loading spinner fades it out to hidden")
    func hideFromLoading() {
        var transition = SongsHeaderSubtitleTransition()
        transition.begin(.loading, pendingSubtitle: nil, now: .milliseconds(0))
        transition.hide(now: .milliseconds(10))
        #expect(transition.phase == .spinnerOut)
        transition.advance(now: .milliseconds(210))
        #expect(transition.phase == .hidden)
    }

    @Test("Retry after a failure re-enters the loading spinner")
    func retryAfterFailure() {
        var transition = SongsHeaderSubtitleTransition()
        transition.begin(.loading, pendingSubtitle: nil, now: .milliseconds(0))
        transition.finishWork(nil, now: .milliseconds(400))
        transition.advance(now: .milliseconds(600))
        #expect(transition.phase == .hidden)
        transition.begin(.loading, pendingSubtitle: nil, now: .milliseconds(700))
        #expect(transition.phase == .spinner)
        #expect(transition.status == .loading)
    }

    @Test("Subtitle remains frozen through its fade")
    func frozenSubtitle() {
        var transition = settled("728 Songs")
        transition.begin(.filtering, pendingSubtitle: "42 Filtered Songs · 728 Total Songs", now: .milliseconds(10))
        #expect(transition.phase == .subtitleOut)
        #expect(transition.displayedSubtitle == "728 Songs")
        transition.advance(now: .milliseconds(159))
        #expect(transition.phase == .subtitleOut)
        transition.advance(now: .milliseconds(160))
        #expect(transition.phase == .spinner)
        #expect(transition.displayedSubtitle == "728 Songs")
    }

    @Test("Spinner waits for the minimum hold and completed work")
    func minimumHold() {
        var transition = spinning()
        transition.finishWork("42 Filtered Songs · 728 Total Songs", now: .milliseconds(300))
        transition.advance(now: .milliseconds(549))
        #expect(transition.phase == .spinner)
        transition.advance(now: .milliseconds(550))
        #expect(transition.phase == .spinnerOut)
    }

    @Test("Spinner waits for slow work beyond the minimum")
    func slowWork() {
        var transition = spinning()
        transition.advance(now: .milliseconds(700))
        #expect(transition.phase == .spinner)
        transition.finishWork("42 Filtered Songs · 728 Total Songs", now: .milliseconds(800))
        #expect(transition.phase == .spinnerOut)
    }

    @Test("Reduce Motion removes fades but preserves the spinner hold")
    func reduceMotion() {
        var transition = settled()
        transition.begin(.filtering, pendingSubtitle: "new", now: .milliseconds(0))
        transition.advance(now: .milliseconds(0), reduceMotion: true)
        #expect(transition.phase == .spinner)
        transition.finishWork("new", now: .milliseconds(0))
        transition.advance(now: .milliseconds(399), reduceMotion: true)
        #expect(transition.phase == .spinner)
        transition.advance(now: .milliseconds(400), reduceMotion: true)
        #expect(transition.phase == .spinnerOut)
        transition.advance(now: .milliseconds(400), reduceMotion: true)
        #expect(transition.phase == .subtitle)
    }

    @Test("Publication reveal gate holds spinner and uses the longer fade")
    func revealGate() {
        var transition = settled()
        transition.begin(
            .updating,
            pendingSubtitle: nil,
            now: .milliseconds(1),
            spinnerOutMilliseconds: SongsHeaderSubtitleTransition.publicationSpinnerOutMilliseconds
        )
        transition.advance(now: .milliseconds(151))
        transition.finishWork("729 Songs", revealReady: false, now: .milliseconds(600))
        #expect(transition.phase == .spinner)
        transition.finishWork("729 Songs", revealReady: true, now: .milliseconds(600))
        transition.advance(now: .milliseconds(1099))
        #expect(transition.phase == .spinnerOut)
        transition.advance(now: .milliseconds(1100))
        #expect(transition.displayedSubtitle == "729 Songs")
    }

    @Test("Backspace cancellation before spinner never shows status")
    func cancelBeforeSpinner() {
        var transition = settled("728 Songs")
        transition.begin(.filtering, pendingSubtitle: nil, now: .milliseconds(20))
        transition.cancel("728 Songs", now: .milliseconds(80))
        #expect(transition.phase == .subtitle)
        #expect(transition.status == nil)
        #expect(transition.displayedSubtitle == "728 Songs")
    }

    @Test("New higher priority work during spinner out returns cleanly to spinner")
    func latestWinsSpinnerOut() {
        var transition = spinning()
        transition.finishWork("42 Filtered Songs · 728 Total Songs", now: .milliseconds(600))
        #expect(transition.phase == .spinnerOut)
        transition.begin(.refreshing, pendingSubtitle: nil, now: .milliseconds(650))
        #expect(transition.phase == .spinner)
        #expect(transition.status == .refreshing)
        #expect(transition.isWorkPending)
    }

    @Test("Lower priority work cannot replace updating or refreshing status")
    func statusPriority() {
        var transition = settled()
        transition.begin(.updating, pendingSubtitle: "Old", now: .milliseconds(1))
        transition.begin(.filtering, pendingSubtitle: "New", now: .milliseconds(10))
        #expect(transition.status == .updating)
        transition.begin(.refreshing, pendingSubtitle: "Newest", now: .milliseconds(20))
        transition.begin(.updating, pendingSubtitle: "Newest", now: .milliseconds(30))
        #expect(transition.status == .refreshing)
    }

    @Test("Nil result fades to hidden")
    func hideOnNilResult() {
        var transition = settled()
        transition.begin(.filtering, pendingSubtitle: nil, now: .milliseconds(1))
        transition.advance(now: .milliseconds(151))
        transition.finishWork(nil, now: .milliseconds(151))
        transition.advance(now: .milliseconds(551))
        #expect(transition.phase == .spinnerOut)
        transition.advance(now: .milliseconds(751))
        #expect(transition.phase == .hidden)
        #expect(transition.displayedSubtitle == nil)
    }

    @Test("Work revision survives timed phase advances and accepts debounced completion")
    func revisionSurvivesAdvanceIntoSpinner() {
        var transition = settled("110 Songs")
        let workRev = transition.begin(.filtering, pendingSubtitle: nil, now: .milliseconds(0))
        transition.advance(now: .milliseconds(150))
        #expect(transition.phase == .spinner)
        // Debounce finishes at 250ms while spinner is active with the original begin revision.
        transition.finishWork("1 Filtered Song · 110 Total Songs", revision: workRev, revealReady: true, now: .milliseconds(250))
        #expect(!transition.isWorkPending)
        #expect(transition.nextDelayMilliseconds(now: .milliseconds(250)) == 300)
        transition.advance(now: .milliseconds(550))
        #expect(transition.phase == .spinnerOut)
        transition.advance(now: .milliseconds(750))
        #expect(transition.phase == .subtitle)
        #expect(transition.displayedSubtitle == "1 Filtered Song · 110 Total Songs")
    }

    @Test("Direct hide fades subtitle to hidden without showing a spinner")
    func hideSkipsSpinner() {
        var transition = settled("110 Songs")
        transition.hide(now: .milliseconds(0))
        #expect(transition.phase == .subtitleOut)
        #expect(transition.status == nil)
        transition.advance(now: .milliseconds(150))
        #expect(transition.phase == .hidden)
        #expect(transition.displayedSubtitle == nil)
    }

    private func settled(_ subtitle: String = "728 Songs") -> SongsHeaderSubtitleTransition {
        var transition = SongsHeaderSubtitleTransition()
        transition.revealFirst(subtitle)
        return transition
    }

    private func spinning() -> SongsHeaderSubtitleTransition {
        var transition = settled()
        transition.begin(.filtering, pendingSubtitle: "42 Filtered Songs · 728 Total Songs", now: .milliseconds(0))
        transition.advance(now: .milliseconds(150))
        return transition
    }
}
