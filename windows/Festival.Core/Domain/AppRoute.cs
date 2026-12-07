using System.Globalization;

namespace Festival.Core.Domain;

#region Sections
/// <summary>Top-level navigation sections (Windows wide split set: Leaderboards and Rivals separate).</summary>
public enum AppSection
{
    /// <summary>Songs catalogue.</summary>
    Songs,
    /// <summary>Suggestions (player selected).</summary>
    Suggestions,
    /// <summary>Leaderboards.</summary>
    Leaderboards,
    /// <summary>Rivals (player selected).</summary>
    Rivals,
    /// <summary>Statistics (player selected).</summary>
    Statistics,
    /// <summary>Settings (footer).</summary>
    Settings,
    /// <summary>Item Shop (hidden while Hide Item Shop is on).</summary>
    Shop,
}

/// <summary>Section visibility and labels (app-navigation spec).</summary>
public static class AppSections
{
    /// <summary>Sections shown for the current selection, in pane order (Settings last).</summary>
    /// <param name="hasPlayer">Whether a player is selected.</param>
    /// <param name="hideShop">Whether the Item Shop is hidden in Settings.</param>
    /// <returns>Visible sections in the web sidebar's order (<c>Sidebar.tsx</c>): Songs, Suggestions*, Statistics*,
    /// Rivals*, Leaderboards, Item Shop (*selected player), then Settings in the footer. No Bands or Licenses items:
    /// Bands opens from search and leaderboard links, Licenses from Settings.</returns>
    public static IReadOnlyList<AppSection> Visible(bool hasPlayer, bool hideShop = false)
    {
        List<AppSection> sections = hasPlayer
            ? [AppSection.Songs, AppSection.Suggestions, AppSection.Statistics, AppSection.Rivals, AppSection.Leaderboards]
            : [AppSection.Songs, AppSection.Leaderboards];
        if (!hideShop) sections.Add(AppSection.Shop);
        sections.Add(AppSection.Settings);
        return sections;
    }

    /// <summary>Whether a section requires a selected player.</summary>
    /// <param name="section">Section.</param>
    /// <returns><see langword="true"/> for Suggestions, Rivals and Statistics.</returns>
    public static bool RequiresPlayer(this AppSection section) =>
        section is AppSection.Suggestions or AppSection.Rivals or AppSection.Statistics;

    /// <summary>Pane label.</summary>
    /// <param name="section">Section.</param>
    /// <returns>Title Case label.</returns>
    public static string Label(this AppSection section) => section == AppSection.Shop ? "Item Shop" : section.ToString();

    /// <summary>Stable automation ID (<c>fst.nav.*</c>).</summary>
    /// <param name="section">Section.</param>
    /// <returns>Automation ID.</returns>
    public static string AutomationId(this AppSection section) => "fst.nav." + section.ToString().ToLowerInvariant();

    /// <summary>Parses a debug tab name (case-insensitive).</summary>
    /// <param name="value">Name such as <c>songs</c>.</param>
    /// <param name="section">Parsed section.</param>
    /// <returns><see langword="true"/> when recognized.</returns>
    public static bool TryParse(string? value, out AppSection section) =>
        Enum.TryParse(value, ignoreCase: true, out section) && Enum.IsDefined(section);
}
#endregion

#region Routes
/// <summary>
/// Every pushable destination, mirroring the web <c>Routes</c> table and Apple's <c>AppRoute</c>
/// (the deprecated Manual route is omitted). Routes carry IDs, not objects, so a publication change
/// can re-resolve them against the new catalogue.
/// </summary>
public abstract record AppRoute
{
    /// <summary>Section whose stack owns this route when it is opened from a deep link.</summary>
    public abstract AppSection Section { get; }

    /// <summary>Web path for this route (for deep links and diagnostics).</summary>
    /// <returns>Path such as <c>/songs/abc</c>.</returns>
    public abstract string ToPath();

    /// <summary><c>/songs/:songId[?instrument=]</c>.</summary>
    /// <param name="SongId">Song.</param>
    /// <param name="Instrument">Initial chart.</param>
    public sealed record SongDetail(string SongId, Instrument? Instrument = null) : AppRoute
    {
        /// <inheritdoc />
        public override AppSection Section => AppSection.Songs;
        /// <inheritdoc />
        public override string ToPath() => $"/songs/{Esc(SongId)}" + (Instrument is { } i ? $"?instrument={i.ServiceId()}" : "");
    }

    /// <summary><c>/songs/:songId/:instrument[?page=][&amp;navToPlayer=true]</c>.</summary>
    /// <param name="SongId">Song.</param>
    /// <param name="Instrument">Chart.</param>
    /// <param name="Page">One-based page.</param>
    /// <param name="RevealSelected">Bring the selected player's row into view once the page loads (web <c>navToPlayer</c>, issue #307).</param>
    public sealed record SongLeaderboard(string SongId, Instrument Instrument, int Page = 1, bool RevealSelected = false) : AppRoute
    {
        /// <inheritdoc />
        public override AppSection Section => AppSection.Songs;
        /// <inheritdoc />
        public override string ToPath() =>
            $"/songs/{Esc(SongId)}/{Instrument.ServiceId()}" + PageQuery(Page, RevealSelected ? "navToPlayer" : null);
    }

    /// <summary><c>/songs/:songId/bands/:bandType[?page=][&amp;navToBand=true]</c>.</summary>
    /// <param name="SongId">Song.</param>
    /// <param name="BandType">Band type.</param>
    /// <param name="Page">One-based page.</param>
    /// <param name="RevealSelected">Bring the selected band's row into view once the page loads (web <c>navToBand</c>, issue #307).</param>
    public sealed record SongBandLeaderboard(string SongId, string BandType, int Page = 1, bool RevealSelected = false) : AppRoute
    {
        /// <inheritdoc />
        public override AppSection Section => AppSection.Songs;
        /// <inheritdoc />
        public override string ToPath() => $"/songs/{Esc(SongId)}/bands/{Esc(BandType)}" + PageQuery(Page, RevealSelected ? "navToBand" : null);
    }

    /// <summary>A board's <c>?page=N[&amp;flag=true]</c> query; page one is omitted unless a reveal flag needs a query.</summary>
    /// <param name="page">One-based page.</param>
    /// <param name="revealFlag">Reveal flag name, or <see langword="null"/>.</param>
    /// <returns>Query (with <c>?</c>) or empty.</returns>
    private static string PageQuery(int page, string? revealFlag)
    {
        var text = page.ToString(CultureInfo.InvariantCulture);
        return revealFlag is null ? page > 1 ? $"?page={text}" : "" : $"?page={text}&{revealFlag}=true";
    }

    /// <summary><c>/songs/:songId/:instrument/history</c>.</summary>
    /// <param name="SongId">Song.</param>
    /// <param name="Instrument">Chart.</param>
    public sealed record PlayerHistory(string SongId, Instrument Instrument) : AppRoute
    {
        /// <inheritdoc />
        public override AppSection Section => AppSection.Songs;
        /// <inheritdoc />
        public override string ToPath() => $"/songs/{Esc(SongId)}/{Instrument.ServiceId()}/history";
    }

    /// <summary><c>/player/:accountId</c>.</summary>
    /// <param name="AccountId">Account.</param>
    /// <param name="DisplayName">Name known from the originating row, shown until the read arrives (not part of the path).</param>
    public sealed record Player(string AccountId, string? DisplayName = null) : AppRoute
    {
        /// <inheritdoc />
        public override AppSection Section => AppSection.Leaderboards;
        /// <inheritdoc />
        public override string ToPath() => $"/player/{Esc(AccountId)}";
    }

    /// <summary><c>/bands/player/:accountId[?group=]</c> (web <c>Routes.playerBands</c>).</summary>
    /// <param name="AccountId">Account.</param>
    /// <param name="Group">Initial group filter (a profile group's View All opens that group).</param>
    /// <param name="PlayerName">Name known from the profile, used for the title until a row names the player (not part of the path).</param>
    public sealed record PlayerBands(string AccountId, PlayerBandGroup Group = PlayerBandGroup.All, string? PlayerName = null) : AppRoute
    {
        /// <inheritdoc />
        public override AppSection Section => AppSection.Leaderboards;
        /// <inheritdoc />
        public override string ToPath() =>
            $"/bands/player/{Esc(AccountId)}" + (Group == PlayerBandGroup.All ? "" : "?group=" + Group.ServiceId());
    }

    /// <summary><c>/bands</c>.</summary>
    public sealed record Bands : AppRoute
    {
        /// <inheritdoc />
        public override AppSection Section => AppSection.Leaderboards;
        /// <inheritdoc />
        public override string ToPath() => "/bands";
    }

    /// <summary><c>/bands/:bandId[?bandType=&amp;teamKey=]</c>; type and key let Band Detail use the safe rankings read.</summary>
    /// <param name="BandId">One-way band hash.</param>
    /// <param name="BandType">Optional band type from the originating row.</param>
    /// <param name="TeamKey">Optional team key from the originating row.</param>
    public sealed record Band(string BandId, string? BandType = null, string? TeamKey = null) : AppRoute
    {
        /// <inheritdoc />
        public override AppSection Section => AppSection.Leaderboards;
        /// <inheritdoc />
        public override string ToPath() => $"/bands/{Esc(BandId)}" + Query(("bandType", BandType), ("teamKey", TeamKey));
    }

    /// <summary><c>/leaderboards</c>.</summary>
    /// <param name="RankBy">Optional visit-only ranking metric.</param>
    public sealed record Leaderboards(string? RankBy = null) : AppRoute
    {
        /// <inheritdoc />
        public override AppSection Section => AppSection.Leaderboards;
        /// <inheritdoc />
        public override string ToPath() => "/leaderboards" + Query(("rankBy", RankBy));
    }

    /// <summary><c>/leaderboards/all?instrument=&amp;rankBy=[&amp;page=][&amp;navToPlayer=true]</c>, or <c>?combo=</c> for a combo board.</summary>
    /// <param name="Instrument">Chart (a combo route carries its first instrument).</param>
    /// <param name="RankBy">Optional visit-only metric; absent uses the shared saved preference.</param>
    /// <param name="Page">Page to open (web <c>page</c>; the profile's Global Rank opens the player's own page).</param>
    /// <param name="RevealSelected">
    /// Bring the selected player's row into view once the page loads (the song boards' <c>navToPlayer</c>; a Leaderboards
    /// card's "your rank" row, issue #370).
    /// </param>
    /// <param name="Combo">
    /// Within-group combo ID (web <c>Routes.fullComboRankings</c>, issue #602); <see langword="null"/> for an instrument board.
    /// </param>
    public sealed record FullRankings(Instrument Instrument, string? RankBy, int Page = 1, bool RevealSelected = false, string? Combo = null) : AppRoute
    {
        /// <summary>Route to a board's full rankings.</summary>
        /// <param name="board">Instrument or combo board.</param>
        /// <param name="rankBy">Ranking metric.</param>
        /// <param name="page">Page to open.</param>
        /// <param name="revealSelected">Bring the selected player's row into view.</param>
        /// <returns>Route.</returns>
        public static FullRankings For(RankingBoard board, string? rankBy, int page = 1, bool revealSelected = false) =>
            new(board.Instrument, rankBy, page, revealSelected, board.ComboId);

        /// <summary>The board: the valid combo, else the instrument.</summary>
        public RankingBoard Board => RankingBoard.Combo(Combo) ?? RankingBoard.Single(Instrument);

        /// <inheritdoc />
        public override AppSection Section => AppSection.Leaderboards;
        /// <inheritdoc />
        public override string ToPath() => "/leaderboards/all" + Query(
            Board.ComboId is { } combo ? ("combo", combo) : ("instrument", Instrument.ServiceId()), ("rankBy", RankBy),
            ("page", Page > 1 || RevealSelected ? Page.ToString(System.Globalization.CultureInfo.InvariantCulture) : null),
            ("navToPlayer", RevealSelected ? "true" : null));
    }

    /// <summary><c>/leaderboards/bands/:bandType</c>.</summary>
    /// <param name="BandType">Band type.</param>
    public sealed record BandRankings(string BandType) : AppRoute
    {
        /// <inheritdoc />
        public override AppSection Section => AppSection.Leaderboards;
        /// <inheritdoc />
        public override string ToPath() => $"/leaderboards/bands/{Esc(BandType)}";
    }

    /// <summary><c>/rivals</c>.</summary>
    public sealed record Rivals : AppRoute
    {
        /// <inheritdoc />
        public override AppSection Section => AppSection.Rivals;
        /// <inheritdoc />
        public override string ToPath() => "/rivals";
    }

    /// <summary><c>/rivals/all?category=&amp;mode=&amp;rankBy=</c>: one scope's full rival list.</summary>
    /// <param name="Scope">Typed scope (web <c>category</c>/<c>mode</c>/<c>rankBy</c>; Common Rivals may add <c>instruments</c>).</param>
    public sealed record AllRivals(RivalScope Scope) : AppRoute
    {
        /// <inheritdoc />
        public override AppSection Section => AppSection.Rivals;
        /// <inheritdoc />
        public override string ToPath() => "/rivals/all" + Query(Scope.ToAllRivalsQuery());
    }

    /// <summary><c>/rivals/:rivalId[?name=&amp;scope=]</c>.</summary>
    /// <param name="RivalId">Rival account.</param>
    /// <param name="Name">Rival display name from the originating row.</param>
    /// <param name="Scope">Scope that produced the row; <see langword="null"/> merges Settings-visible charts.</param>
    /// <param name="AllowLiveFallback">Opened from Find Rival: chart reads may be computed live for an untracked account
    /// (web navigation state, never part of the path, so a deep link never asks for it).</param>
    public sealed record RivalDetail(string RivalId, string? Name = null, RivalScope? Scope = null, bool AllowLiveFallback = false) : AppRoute
    {
        /// <inheritdoc />
        public override AppSection Section => AppSection.Rivals;
        /// <inheritdoc />
        public override string ToPath() => $"/rivals/{Esc(RivalId)}" + Query(("name", Name), ("scope", Scope?.ToToken()));
    }

    /// <summary><c>/rivals/:rivalId/rivalry?mode=[&amp;name=&amp;scope=]</c>: one category's songs head to head.</summary>
    /// <param name="RivalId">Rival account.</param>
    /// <param name="Mode">Category key such as <c>closest_battles</c>.</param>
    /// <param name="Name">Rival display name.</param>
    /// <param name="Scope">Scope forwarded from Rival Detail.</param>
    /// <param name="AllowLiveFallback">Forwarded from a Find Rival detail (navigation state, not in the path).</param>
    public sealed record Rivalry(string RivalId, string Mode, string? Name = null, RivalScope? Scope = null, bool AllowLiveFallback = false) : AppRoute
    {
        /// <inheritdoc />
        public override AppSection Section => AppSection.Rivals;
        /// <inheritdoc />
        public override string ToPath() =>
            $"/rivals/{Esc(RivalId)}/rivalry" + Query(("mode", Mode), ("name", Name), ("scope", Scope?.ToToken()));
    }

    /// <summary><c>/statistics</c>.</summary>
    public sealed record Statistics : AppRoute
    {
        /// <inheritdoc />
        public override AppSection Section => AppSection.Statistics;
        /// <inheritdoc />
        public override string ToPath() => "/statistics";
    }

    /// <summary><c>/suggestions</c>.</summary>
    public sealed record Suggestions : AppRoute
    {
        /// <inheritdoc />
        public override AppSection Section => AppSection.Suggestions;
        /// <inheritdoc />
        public override string ToPath() => "/suggestions";
    }

    /// <summary><c>/compete</c>.</summary>
    public sealed record Compete : AppRoute
    {
        /// <inheritdoc />
        public override AppSection Section => AppSection.Rivals;
        /// <inheritdoc />
        public override string ToPath() => "/compete";
    }

    /// <summary><c>/shop</c>.</summary>
    public sealed record Shop : AppRoute
    {
        /// <inheritdoc />
        public override AppSection Section => AppSection.Shop;
        /// <inheritdoc />
        public override string ToPath() => "/shop";
    }

    /// <summary><c>/search?q=&amp;scope=</c>: global search results (pushed on the current section's stack).</summary>
    /// <param name="Text">Initial query.</param>
    /// <param name="Scope">Initial scope.</param>
    public sealed record Search(string Text = "", SearchScope Scope = SearchScope.All) : AppRoute
    {
        /// <inheritdoc />
        public override AppSection Section => AppSection.Songs;
        /// <inheritdoc />
        public override string ToPath() =>
            "/search" + Query(("q", Text.Length > 0 ? Text : null), ("scope", Scope == SearchScope.All ? null : Scope.Token()));
    }

    /// <summary><c>/settings/licenses</c>.</summary>
    public sealed record Licenses : AppRoute
    {
        /// <inheritdoc />
        public override AppSection Section => AppSection.Settings;
        /// <inheritdoc />
        public override string ToPath() => "/settings/licenses";
    }

    /// <summary>Escapes a path segment.</summary>
    /// <param name="value">Raw segment.</param>
    /// <returns>Escaped segment.</returns>
    private protected static string Esc(string value) => Uri.EscapeDataString(value);

    /// <summary>Builds a query string from the non-null pairs.</summary>
    /// <param name="pairs">Key/value pairs.</param>
    /// <returns><c>?a=b&amp;c=d</c> or empty.</returns>
    private protected static string Query(params (string Key, string? Value)[] pairs)
    {
        var present = pairs.Where(p => p.Value is not null).Select(p => $"{p.Key}={Uri.EscapeDataString(p.Value!)}").ToArray();
        return present.Length == 0 ? "" : "?" + string.Join('&', present);
    }
}
#endregion
