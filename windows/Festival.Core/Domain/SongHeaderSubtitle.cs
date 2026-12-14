using System.Globalization;

namespace Festival.Core.Domain;

#region Songs header subtitle
/// <summary>Formats the Songs page header subtitle showing total and filtered song counts.</summary>
public static class SongHeaderSubtitle
{
    /// <summary>
    /// Formats the Songs page header subtitle: <c>"{n} Songs"</c> when all available songs are shown, or
    /// <c>"{m} Filtered Songs · {n} Total Songs"</c> when search or filters narrow the visible count below the total.
    /// </summary>
    /// <param name="filteredCount">Visible songs after active search and filters (<c>m</c>).</param>
    /// <param name="totalCount">Total songs available in Festival (<c>n</c>).</param>
    /// <param name="culture">Culture used for integer grouping (defaults to <see cref="CultureInfo.CurrentCulture"/>).</param>
    /// <returns>The formatted header subtitle.</returns>
    public static string Format(int filteredCount, int totalCount, CultureInfo? culture = null)
    {
        var provider = culture ?? CultureInfo.CurrentCulture;
        var total = Math.Max(0, totalCount);
        var filtered = Math.Max(0, filteredCount);
        var totalText = string.Create(provider, $"{total:N0}");
        if (filtered == total)
            return $"{totalText} {(total == 1 ? "Song" : "Songs")}";
        var filteredText = string.Create(provider, $"{filtered:N0}");
        var filteredLabel = filtered == 1 ? "Filtered Song" : "Filtered Songs";
        var totalLabel = total == 1 ? "Total Song" : "Total Songs";
        return $"{filteredText} {filteredLabel} · {totalText} {totalLabel}";
    }
}
#endregion
