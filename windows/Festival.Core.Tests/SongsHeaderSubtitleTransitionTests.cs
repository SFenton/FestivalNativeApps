using Microsoft.Extensions.Time.Testing;

namespace Festival.Core.Tests;

public sealed class SongsHeaderSubtitleTransitionTests
{
    [Fact]
    public void FirstLoad_AlreadyLoadedRevealsDirectlyWithoutHeaderSpinner()
    {
        var subject = new SongsHeaderSubtitleTransition(new FakeTimeProvider());
        subject.RevealFirst("728 Songs");
        Assert.Equal(SongsHeaderSubtitleTransition.Phase.Subtitle, subject.CurrentPhase);
        Assert.Equal(TimeSpan.FromMilliseconds(400), subject.SubtitleFade);
    }

    [Fact]
    public void Loading_IsLowestPriorityWithItsOwnCopy()
    {
        Assert.Equal(0, (int)SongsHeaderSubtitleTransition.Status.Loading);
        Assert.True((int)SongsHeaderSubtitleTransition.Status.Loading < (int)SongsHeaderSubtitleTransition.Status.Filtering);
        var subject = new SongsHeaderSubtitleTransition(new FakeTimeProvider());
        subject.Begin(SongsHeaderSubtitleTransition.Status.Loading, null);
        Assert.Equal("Loading Songs\u2026", subject.StatusText);
    }

    [Fact]
    public void Begin_FromHiddenEntersSpinnerAndFinishesToSubtitle()
    {
        var time = new FakeTimeProvider();
        var subject = new SongsHeaderSubtitleTransition(time);
        var revision = subject.Begin(SongsHeaderSubtitleTransition.Status.Loading, null);
        Assert.Equal(SongsHeaderSubtitleTransition.Phase.Spinner, subject.CurrentPhase);
        Assert.Null(subject.DisplayedSubtitle);
        Assert.True(subject.IsWorkPending);
        subject.FinishWork("728 Songs", revision);
        Assert.Equal(SongsHeaderSubtitleTransition.Phase.Spinner, subject.CurrentPhase);
        time.Advance(SongsHeaderSubtitleTransition.MinimumSpinner);
        subject.Advance();
        Assert.Equal(SongsHeaderSubtitleTransition.Phase.SpinnerOut, subject.CurrentPhase);
        time.Advance(SongsHeaderSubtitleTransition.StandaloneSpinnerOut);
        subject.Advance();
        Assert.Equal(SongsHeaderSubtitleTransition.Phase.Subtitle, subject.CurrentPhase);
        Assert.Equal("728 Songs", subject.DisplayedSubtitle);
    }

    [Fact]
    public void Loading_UpgradesToUpdatingAndNilSettlesHiddenThenRetrySpins()
    {
        var time = new FakeTimeProvider();
        var subject = new SongsHeaderSubtitleTransition(time);
        subject.Begin(SongsHeaderSubtitleTransition.Status.Loading, null);
        subject.Begin(SongsHeaderSubtitleTransition.Status.Updating, null, spinnerOutDuration: SongsHeaderSubtitleTransition.PublicationSpinnerOut);
        Assert.Equal(SongsHeaderSubtitleTransition.Status.Updating, subject.CurrentStatus);
        subject.Begin(SongsHeaderSubtitleTransition.Status.Loading, null);
        Assert.Equal(SongsHeaderSubtitleTransition.Status.Updating, subject.CurrentStatus);
        time.Advance(SongsHeaderSubtitleTransition.MinimumSpinner);
        subject.FinishWork(null);
        Assert.Equal(SongsHeaderSubtitleTransition.Phase.SpinnerOut, subject.CurrentPhase);
        time.Advance(SongsHeaderSubtitleTransition.PublicationSpinnerOut);
        subject.Advance();
        Assert.Equal(SongsHeaderSubtitleTransition.Phase.Hidden, subject.CurrentPhase);
        Assert.Null(subject.CurrentStatus);

        subject.Begin(SongsHeaderSubtitleTransition.Status.Loading, null);
        Assert.Equal(SongsHeaderSubtitleTransition.Phase.Spinner, subject.CurrentPhase);
        subject.Hide();
        Assert.Equal(SongsHeaderSubtitleTransition.Phase.SpinnerOut, subject.CurrentPhase);
    }

    [Fact]
    public void SubtitleOut_FreezesTheDisplayedText()
    {
        var (time, subject) = Settled();
        subject.Begin(SongsHeaderSubtitleTransition.Status.Filtering, "42 Filtered Songs · 728 Total Songs");
        Assert.Equal("728 Songs", subject.DisplayedSubtitle);
        time.Advance(TimeSpan.FromMilliseconds(149));
        subject.Advance();
        Assert.Equal(SongsHeaderSubtitleTransition.Phase.SubtitleOut, subject.CurrentPhase);
        time.Advance(TimeSpan.FromMilliseconds(1));
        subject.Advance();
        Assert.Equal(SongsHeaderSubtitleTransition.Phase.Spinner, subject.CurrentPhase);
        Assert.Equal("728 Songs", subject.DisplayedSubtitle);
    }

    [Fact]
    public void Spinner_WaitsForMinimumAndSlowWork()
    {
        var (time, subject) = Spinning();
        subject.FinishWork("new");
        time.Advance(TimeSpan.FromMilliseconds(399));
        subject.Advance();
        Assert.Equal(SongsHeaderSubtitleTransition.Phase.Spinner, subject.CurrentPhase);
        time.Advance(TimeSpan.FromMilliseconds(1));
        subject.Advance();
        Assert.Equal(SongsHeaderSubtitleTransition.Phase.SpinnerOut, subject.CurrentPhase);

        (time, subject) = Spinning();
        time.Advance(TimeSpan.FromSeconds(1));
        subject.Advance();
        Assert.Equal(SongsHeaderSubtitleTransition.Phase.Spinner, subject.CurrentPhase);
        subject.FinishWork("new");
        Assert.Equal(SongsHeaderSubtitleTransition.Phase.SpinnerOut, subject.CurrentPhase);
    }

    [Fact]
    public void ReduceMotion_RemovesFadesButKeepsSpinnerHold()
    {
        var (time, subject) = Settled();
        subject.Begin(SongsHeaderSubtitleTransition.Status.Filtering, "new");
        subject.Advance(reduceMotion: true);
        Assert.Equal(SongsHeaderSubtitleTransition.Phase.Spinner, subject.CurrentPhase);
        subject.FinishWork("new");
        time.Advance(TimeSpan.FromMilliseconds(399));
        subject.Advance(reduceMotion: true);
        Assert.Equal(SongsHeaderSubtitleTransition.Phase.Spinner, subject.CurrentPhase);
        time.Advance(TimeSpan.FromMilliseconds(1));
        subject.Advance(reduceMotion: true);
        Assert.Equal(SongsHeaderSubtitleTransition.Phase.SpinnerOut, subject.CurrentPhase);
        subject.Advance(reduceMotion: true);
        Assert.Equal(SongsHeaderSubtitleTransition.Phase.Subtitle, subject.CurrentPhase);
    }

    [Fact]
    public void RevealGate_LatestWinsAndPriorityArePreserved()
    {
        var (time, subject) = Settled();
        var revision = subject.Begin(SongsHeaderSubtitleTransition.Status.Updating, "next",
            spinnerOutDuration: SongsHeaderSubtitleTransition.PublicationSpinnerOut);
        time.Advance(TimeSpan.FromMilliseconds(150));
        subject.Advance();
        subject.FinishWork("next", revision, canReveal: false);
        Assert.Equal(SongsHeaderSubtitleTransition.Phase.Spinner, subject.CurrentPhase);
        var next = subject.Begin(SongsHeaderSubtitleTransition.Status.Filtering, "newer");
        Assert.Equal(SongsHeaderSubtitleTransition.Status.Updating, subject.CurrentStatus);
        subject.FinishWork("stale", revision, canReveal: true);
        Assert.Equal(SongsHeaderSubtitleTransition.Phase.Spinner, subject.CurrentPhase);
        Assert.True(next > revision);
        subject.FinishWork("newer", next, canReveal: true);
    }

    [Fact]
    public void CancelBeforeSpinner_ReturnsWithoutAStatusBlink()
    {
        var (_, subject) = Settled();
        subject.Begin(SongsHeaderSubtitleTransition.Status.Filtering, "different");
        subject.Cancel("728 Songs");
        Assert.Equal(SongsHeaderSubtitleTransition.Phase.Subtitle, subject.CurrentPhase);
        Assert.Null(subject.StatusText);
        Assert.Equal("728 Songs", subject.DisplayedSubtitle);
    }

    [Fact]
    public void SpinnerOut_RestartsForNewWorkAndNilTargetHides()
    {
        var (time, subject) = Spinning();
        time.Advance(SongsHeaderSubtitleTransition.MinimumSpinner);
        subject.FinishWork(null);
        Assert.Equal(SongsHeaderSubtitleTransition.Phase.SpinnerOut, subject.CurrentPhase);
        subject.Begin(SongsHeaderSubtitleTransition.Status.Refreshing, null);
        Assert.Equal(SongsHeaderSubtitleTransition.Phase.Spinner, subject.CurrentPhase);
        time.Advance(SongsHeaderSubtitleTransition.MinimumSpinner);
        subject.FinishWork(null);
        time.Advance(SongsHeaderSubtitleTransition.StandaloneSpinnerOut);
        subject.Advance();
        Assert.Equal(SongsHeaderSubtitleTransition.Phase.Hidden, subject.CurrentPhase);
    }

    [Fact]
    public void RevisionSurvivesTimedAdvance_AndHideSkipsSpinner()
    {
        var (time, subject) = Settled();
        var rev = subject.Begin(SongsHeaderSubtitleTransition.Status.Filtering, null);
        time.Advance(SongsHeaderSubtitleTransition.SubtitleOut);
        subject.Advance();
        Assert.Equal(SongsHeaderSubtitleTransition.Phase.Spinner, subject.CurrentPhase);

        // Debounced completion arrives with original Begin revision after subtitleOut -> spinner advance.
        time.Advance(TimeSpan.FromMilliseconds(100));
        subject.FinishWork("1 Filtered Song · 728 Total Songs", expectedRevision: rev, canReveal: true);
        Assert.False(subject.IsWorkPending);
        time.Advance(TimeSpan.FromMilliseconds(300));
        subject.Advance();
        Assert.Equal(SongsHeaderSubtitleTransition.Phase.SpinnerOut, subject.CurrentPhase);
        time.Advance(SongsHeaderSubtitleTransition.StandaloneSpinnerOut);
        subject.Advance();
        Assert.Equal(SongsHeaderSubtitleTransition.Phase.Subtitle, subject.CurrentPhase);
        Assert.Equal("1 Filtered Song · 728 Total Songs", subject.DisplayedSubtitle);

        // Direct hide fades subtitle out straight to hidden without showing a spinner.
        subject.Hide();
        Assert.Equal(SongsHeaderSubtitleTransition.Phase.SubtitleOut, subject.CurrentPhase);
        Assert.Null(subject.CurrentStatus);
        time.Advance(SongsHeaderSubtitleTransition.SubtitleOut);
        subject.Advance();
        Assert.Equal(SongsHeaderSubtitleTransition.Phase.Hidden, subject.CurrentPhase);
    }

    private static (FakeTimeProvider Time, SongsHeaderSubtitleTransition Subject) Settled()
    {
        var time = new FakeTimeProvider();
        var subject = new SongsHeaderSubtitleTransition(time);
        subject.RevealFirst("728 Songs");
        return (time, subject);
    }

    private static (FakeTimeProvider Time, SongsHeaderSubtitleTransition Subject) Spinning()
    {
        var pair = Settled();
        pair.Subject.Begin(SongsHeaderSubtitleTransition.Status.Filtering, "new");
        pair.Time.Advance(SongsHeaderSubtitleTransition.SubtitleOut);
        pair.Subject.Advance();
        return pair;
    }
}
