namespace Festival.Core.Domain;

#region Songs header subtitle transition
/// <summary>Pure state machine for the Songs header subtitle and its inline status spinner.</summary>
public sealed class SongsHeaderSubtitleTransition(TimeProvider? timeProvider = null)
{
    /// <summary>Transition phase.</summary>
    public enum Phase
    {
        /// <summary>No subtitle is visible.</summary>
        Hidden,
        /// <summary>The settled count is visible.</summary>
        Subtitle,
        /// <summary>The frozen count is fading out.</summary>
        SubtitleOut,
        /// <summary>The status spinner is visible or holding.</summary>
        Spinner,
        /// <summary>The status spinner is fading out.</summary>
        SpinnerOut,
    }

    /// <summary>Header work status, ordered by priority.</summary>
    public enum Status
    {
        /// <summary>The catalogue is loading for the first time or retrying after a failure.</summary>
        Loading = 0,
        /// <summary>Search, filter, or filter reset is recomputing rows.</summary>
        Filtering = 1,
        /// <summary>A publication, setting, profile, or Shop update is recomputing rows.</summary>
        Updating = 2,
        /// <summary>A manual refresh is in progress.</summary>
        Refreshing = 3,
    }

    /// <summary>Subtitle fade duration.</summary>
    public static readonly TimeSpan SubtitleOut = TimeSpan.FromMilliseconds(150);
    /// <summary>Spinner fade-in duration.</summary>
    public static readonly TimeSpan SpinnerIn = TimeSpan.FromMilliseconds(150);
    /// <summary>Minimum spinner duration measured from its appearance.</summary>
    public static readonly TimeSpan MinimumSpinner = TimeSpan.FromMilliseconds(400);
    /// <summary>Subtitle reveal duration.</summary>
    public static readonly TimeSpan SubtitleIn = TimeSpan.FromMilliseconds(250);
    /// <summary>Cold first-reveal duration.</summary>
    public static readonly TimeSpan FirstReveal = TimeSpan.FromMilliseconds(400);
    /// <summary>Standalone search/filter spinner-out duration.</summary>
    public static readonly TimeSpan StandaloneSpinnerOut = TimeSpan.FromMilliseconds(200);
    /// <summary>Publication spinner-out duration.</summary>
    public static readonly TimeSpan PublicationSpinnerOut = TimeSpan.FromMilliseconds(500);

    private readonly TimeProvider time = timeProvider ?? TimeProvider.System;
    private DateTimeOffset phaseStartedAt;
    private DateTimeOffset? spinnerStartedAt;
    private bool revealReady;
    private bool hidesAtEnd;
    private TimeSpan spinnerOut = StandaloneSpinnerOut;

    /// <summary>Current phase.</summary>
    public Phase CurrentPhase { get; private set; } = Phase.Hidden;
    /// <summary>Text frozen while the subtitle layer fades out.</summary>
    public string? DisplayedSubtitle { get; private set; }
    /// <summary>Subtitle to show after work settles.</summary>
    public string? PendingSubtitle { get; private set; }
    /// <summary>Current status.</summary>
    public Status? CurrentStatus { get; private set; }
    /// <summary>Whether current work is pending.</summary>
    public bool IsWorkPending { get; private set; }
    /// <summary>Latest-wins work revision (unchanged across timed phase advances).</summary>
    public long Revision { get; private set; }
    /// <summary>State version incremented on every transition change for view observers.</summary>
    public long StateVersion { get; private set; }
    /// <summary>Duration of the active subtitle entrance.</summary>
    public TimeSpan SubtitleFade { get; private set; }

    /// <summary>Visible status copy.</summary>
    public string? StatusText => CurrentStatus switch
    {
        Status.Loading => "Loading Songs…",
        Status.Filtering => "Filtering Songs…",
        Status.Updating => "Updating Songs…",
        Status.Refreshing => "Refreshing Songs…",
        _ => null,
    };

    /// <summary>Reveals the first loaded count without a header spinner.</summary>
    public void RevealFirst(string subtitle, bool cold = true)
    {
        if (CurrentPhase != Phase.Hidden) return;
        CurrentPhase = Phase.Subtitle;
        DisplayedSubtitle = PendingSubtitle = subtitle;
        CurrentStatus = null;
        IsWorkPending = false;
        revealReady = false;
        hidesAtEnd = false;
        SubtitleFade = cold ? FirstReveal : SubtitleIn;
        phaseStartedAt = time.GetUtcNow();
        Revision++;
        StateVersion++;
    }

    /// <summary>Starts or updates work and returns its latest-wins revision.</summary>
    public long Begin(Status status, string? pendingSubtitle, bool isWorkPending = true, TimeSpan? spinnerOutDuration = null)
    {
        var now = time.GetUtcNow();
        Revision++;
        StateVersion++;
        PendingSubtitle = pendingSubtitle;
        IsWorkPending = isWorkPending;
        if (CurrentStatus is not { } current || (int)current <= (int)status) CurrentStatus = status;
        spinnerOut = spinnerOutDuration ?? StandaloneSpinnerOut;
        hidesAtEnd = pendingSubtitle is null;
        revealReady = false;
        switch (CurrentPhase)
        {
            case Phase.Hidden:
                // Nothing is drawn yet: show the spinner immediately so work that starts while
                // hidden (initial load, retry, publication rollover) cannot lock the header out.
                CurrentPhase = Phase.Spinner;
                DisplayedSubtitle = null;
                spinnerStartedAt = now;
                phaseStartedAt = now;
                break;
            case Phase.Subtitle:
                CurrentPhase = Phase.SubtitleOut;
                SubtitleFade = SubtitleOut;
                phaseStartedAt = now;
                break;
            case Phase.SpinnerOut:
                CurrentPhase = Phase.Spinner;
                spinnerStartedAt = now;
                phaseStartedAt = now;
                break;
        }
        return Revision;
    }

    /// <summary>Hides stale counts cleanly (e.g. on error or invalid filter) without showing a spinner.</summary>
    public void Hide()
    {
        if (CurrentPhase == Phase.Hidden) return;
        var now = time.GetUtcNow();
        Revision++;
        StateVersion++;
        PendingSubtitle = null;
        IsWorkPending = false;
        revealReady = true;
        hidesAtEnd = true;
        switch (CurrentPhase)
        {
            case Phase.Subtitle:
                CurrentStatus = null;
                CurrentPhase = Phase.SubtitleOut;
                SubtitleFade = SubtitleOut;
                phaseStartedAt = now;
                break;
            case Phase.SubtitleOut:
                CurrentStatus = null;
                break;
            case Phase.Spinner:
                CurrentPhase = Phase.SpinnerOut;
                phaseStartedAt = now;
                break;
        }
    }

    /// <summary>Cancels work that has not reached the spinner.</summary>
    public void Cancel(string? settledSubtitle)
    {
        if (CurrentPhase == Phase.Spinner)
        {
            FinishWork(settledSubtitle, canReveal: true);
            return;
        }
        if (CurrentPhase != Phase.SubtitleOut) return;
        Revision++;
        StateVersion++;
        IsWorkPending = revealReady = hidesAtEnd = false;
        CurrentStatus = null;
        PendingSubtitle = DisplayedSubtitle = settledSubtitle;
        CurrentPhase = settledSubtitle is null ? Phase.Hidden : Phase.Subtitle;
        SubtitleFade = settledSubtitle is null ? TimeSpan.Zero : SubtitleIn;
        phaseStartedAt = time.GetUtcNow();
    }

    /// <summary>Finishes work, ignoring completion from an older latest-wins revision.</summary>
    public void FinishWork(string? settledSubtitle, long? expectedRevision = null, bool canReveal = true)
    {
        if (expectedRevision is { } expected && expected != Revision) return;
        PendingSubtitle = settledSubtitle;
        IsWorkPending = false;
        hidesAtEnd = settledSubtitle is null;
        revealReady = canReveal;
        StateVersion++;
        Advance();
    }

    /// <summary>Advances completed fades and the minimum spinner hold.</summary>
    public void Advance(bool reduceMotion = false)
    {
        var now = time.GetUtcNow();
        TimeSpan Fade(TimeSpan duration) => reduceMotion ? TimeSpan.Zero : duration;
        switch (CurrentPhase)
        {
            case Phase.SubtitleOut when now - phaseStartedAt >= Fade(SubtitleOut):
                if (hidesAtEnd && CurrentStatus is null)
                {
                    CurrentPhase = Phase.Hidden;
                    DisplayedSubtitle = PendingSubtitle = null;
                    SubtitleFade = TimeSpan.Zero;
                    hidesAtEnd = false;
                }
                else
                {
                    CurrentPhase = Phase.Spinner;
                    spinnerStartedAt = now;
                }
                phaseStartedAt = now;
                break;
            case Phase.Spinner when !IsWorkPending && revealReady && spinnerStartedAt is { } started
                && now - started >= MinimumSpinner:
                CurrentPhase = Phase.SpinnerOut;
                phaseStartedAt = now;
                break;
            case Phase.SpinnerOut when now - phaseStartedAt >= Fade(spinnerOut):
                CurrentStatus = null;
                DisplayedSubtitle = PendingSubtitle;
                CurrentPhase = PendingSubtitle is null ? Phase.Hidden : Phase.Subtitle;
                SubtitleFade = PendingSubtitle is null ? TimeSpan.Zero : SubtitleIn;
                phaseStartedAt = now;
                hidesAtEnd = false;
                break;
            default:
                return;
        }
        StateVersion++;
    }
}
#endregion
