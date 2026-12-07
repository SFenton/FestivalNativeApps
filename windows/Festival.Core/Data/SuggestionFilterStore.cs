using Festival.Core.ViewModels;

namespace Festival.Core.Data;

#region Store abstraction
/// <summary>
/// Suggestions-filter adapter. Production uses <see cref="SessionSuggestionFilterStore"/>; the JSON implementation
/// remains only to migrate the pre-registry <c>suggestions-filter.json</c> file.
/// </summary>
public interface ISuggestionFilterStore
{
    /// <summary>Loads the saved filter; missing or corrupt data yields defaults.</summary>
    /// <returns>Filter.</returns>
    SuggestionFilterSettings Load();

    /// <summary>Persists the filter (an untouched filter removes the saved copy).</summary>
    /// <param name="filter">Filter.</param>
    void Save(SuggestionFilterSettings filter);
}

/// <summary>Thin Suggestions adapter over the launch-loaded <see cref="FestivalSession"/> settings.</summary>
/// <param name="session">Shared process session.</param>
public sealed class SessionSuggestionFilterStore(FestivalSession session) : ISuggestionFilterStore
{
    /// <inheritdoc />
    public SuggestionFilterSettings Load() => session.Settings.SuggestionFilter;

    /// <inheritdoc />
    public void Save(SuggestionFilterSettings filter) =>
        session.UpdateSettings(settings => settings with { SuggestionFilter = filter });
}

/// <summary>Non-persistent store for tests and previews.</summary>
/// <param name="initial">Starting value.</param>
public sealed class InMemorySuggestionFilterStore(SuggestionFilterSettings? initial = null) : ISuggestionFilterStore
{
    /// <summary>Last saved value.</summary>
    public SuggestionFilterSettings Current { get; private set; } = initial ?? SuggestionFilterSettings.Default;

    /// <summary>Number of saves.</summary>
    public int SaveCount { get; private set; }

    /// <inheritdoc />
    public SuggestionFilterSettings Load() => Current;

    /// <inheritdoc />
    public void Save(SuggestionFilterSettings filter)
    {
        Current = filter;
        SaveCount++;
    }
}
#endregion

#region JSON file store
/// <summary>
/// Legacy Suggestions filter at <c>%LOCALAPPDATA%\FestivalScoreTracker\suggestions-filter.json</c>. New launches
/// migrate this file into <see cref="AppSettings"/> and no longer use it as the authoritative store.
/// </summary>
/// <param name="path">File path.</param>
public sealed class JsonFileSuggestionFilterStore(string path) : ISuggestionFilterStore
{
    /// <summary>Default per-user path, beside the settings file.</summary>
    public static string DefaultPath => AppStateFiles.SuggestionsFilter.DefaultPath;

    /// <summary>File path.</summary>
    public string FilePath { get; } = path;

    /// <inheritdoc />
    public SuggestionFilterSettings Load()
    {
        try
        {
            if (!File.Exists(FilePath) || new FileInfo(FilePath).Length > SuggestionFilterSettings.MaxBytes)
                return SuggestionFilterSettings.Default;
            return SuggestionFilterSettings.Decode(File.ReadAllBytes(FilePath));
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            return SuggestionFilterSettings.Default;
        }
    }

    /// <inheritdoc />
    public void Save(SuggestionFilterSettings filter)
    {
        var bytes = filter.Encode();
        if (bytes.Length == 0)
        {
            File.Delete(FilePath);
            return;
        }
        Directory.CreateDirectory(Path.GetDirectoryName(FilePath)!);
        var temp = FilePath + ".tmp";
        File.WriteAllBytes(temp, bytes);
        File.Move(temp, FilePath, overwrite: true);
    }
}
#endregion
