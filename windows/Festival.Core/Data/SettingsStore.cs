using System.Text.Json;
using System.Text.Json.Nodes;

namespace Festival.Core.Data;

#region Store abstraction
/// <summary>Loads and saves <see cref="AppSettings"/>.</summary>
public interface ISettingsStore
{
    /// <summary>Loads settings, falling back to defaults for missing or corrupt data.</summary>
    /// <returns>Sanitized settings.</returns>
    AppSettings Load();

    /// <summary>Persists settings.</summary>
    /// <param name="settings">Settings to write.</param>
    void Save(AppSettings settings);

    /// <summary>Whether the last <see cref="Load"/> discarded corrupt data.</summary>
    bool RecoveredFromCorruption { get; }
}

/// <summary>Non-persistent store for tests and previews.</summary>
public sealed class InMemorySettingsStore(AppSettings? initial = null) : ISettingsStore
{
    /// <summary>Last saved value.</summary>
    public AppSettings Current { get; private set; } = initial ?? new AppSettings();

    /// <summary>Number of saves.</summary>
    public int SaveCount { get; private set; }

    /// <inheritdoc />
    public bool RecoveredFromCorruption => false;

    /// <inheritdoc />
    public AppSettings Load() => Current.Sanitized();

    /// <inheritdoc />
    public void Save(AppSettings settings)
    {
        Current = settings;
        SaveCount++;
    }
}
#endregion

#region JSON file store
/// <summary>
/// JSON settings under <c>%LOCALAPPDATA%\FestivalScoreTracker\settings.json</c>, written atomically
/// (temp file + replace) so a crash never leaves half a file.
/// </summary>
/// <param name="path">Settings file path.</param>
public sealed class JsonFileSettingsStore(string path) : ISettingsStore
{
    /// <summary>Default per-user settings path (in <see cref="AppDataPaths.Folder"/>).</summary>
    public static string DefaultPath => AppStateFiles.Settings.DefaultPath;

    /// <summary>File path.</summary>
    public string FilePath { get; } = path;

    /// <inheritdoc />
    public bool RecoveredFromCorruption { get; private set; }

    /// <inheritdoc />
    public AppSettings Load() => Load(static settings => settings);

    /// <summary>
    /// Loads settings with a launch-only change applied <b>before</b> sanitization and never saved, so an in-memory
    /// launch player (<c>FST_DEBUG_PROFILE</c>) keeps a saved player-only Songs sort that a profile-less load would
    /// normalize to Title (page-preferences R5).
    /// </summary>
    /// <param name="launchOverlay">Launch-only change, such as the in-memory debug profile.</param>
    /// <returns>Sanitized settings including the overlay.</returns>
    public AppSettings Load(Func<AppSettings, AppSettings> launchOverlay)
    {
        RecoveredFromCorruption = false;
        if (!File.Exists(FilePath))
        {
            var defaults = new AppSettings();
            return File.Exists(LegacySuggestionFilterPath)
                ? launchOverlay(MigrateSuggestionFilter(defaults)).Sanitized()
                : launchOverlay(defaults);
        }
        try
        {
            var bytes = File.ReadAllBytes(FilePath);
            if (bytes.Length > 256_000) throw new JsonException("Settings file too large.");
            using var document = JsonDocument.Parse(bytes);
            var settings = DeserializeSettings(bytes, document.RootElement);
            if (document.RootElement.ValueKind != JsonValueKind.Object ||
                !document.RootElement.TryGetProperty("suggestionFilter", out _))
                settings = MigrateSuggestionFilter(settings);
            return launchOverlay(settings).Sanitized();
        }
        catch (Exception error) when (error is JsonException or IOException or NotSupportedException or UnauthorizedAccessException)
        {
            RecoveredFromCorruption = true;
            return launchOverlay(new AppSettings());
        }
    }

    /// <summary>Replaces removed preference enum names before deserialization, preserving unrelated settings.</summary>
    /// <param name="bytes">Saved JSON.</param>
    /// <param name="root">Parsed JSON root.</param>
    /// <returns>Deserialized settings.</returns>
    private static AppSettings DeserializeSettings(byte[] bytes, JsonElement root)
    {
        JsonObject? repaired = null;
        if (root.ValueKind == JsonValueKind.Object)
        {
            foreach (var property in PagePreferenceRegistry.Entries.SelectMany(entry => entry.Properties))
            {
                if (property.DefaultValue is not Enum fallback ||
                    !root.TryGetProperty(property.JsonName, out var value) ||
                    value.ValueKind != JsonValueKind.String ||
                    Enum.TryParse(fallback.GetType(), value.GetString(), true, out _)) continue;
                repaired ??= JsonNode.Parse(bytes)!.AsObject();
                repaired[property.JsonName] = fallback.ToString();
            }
        }
        return (repaired is null
            ? JsonSerializer.Deserialize(bytes, FestivalJsonContext.Default.AppSettings)
            : JsonSerializer.Deserialize(repaired, FestivalJsonContext.Default.AppSettings)) ?? new AppSettings();
    }

    private string LegacySuggestionFilterPath =>
        Path.Combine(Path.GetDirectoryName(Path.GetFullPath(FilePath))!, "suggestions-filter.json");

    /// <summary>Copies the legacy Suggestions filter into settings once and makes settings authoritative.</summary>
    /// <param name="settings">Current settings loaded without a Suggestions preference.</param>
    /// <returns>Unsanitized settings with the migrated preference (the saved copy is sanitized).</returns>
    private AppSettings MigrateSuggestionFilter(AppSettings settings)
    {
        var migrated = settings with
        {
            SuggestionFilter = new JsonFileSuggestionFilterStore(LegacySuggestionFilterPath).Load(),
        };
        Save(migrated);
        return migrated;
    }

    /// <inheritdoc />
    public void Save(AppSettings settings)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(FilePath)!);
        var temp = FilePath + ".tmp";
        File.WriteAllBytes(temp, JsonSerializer.SerializeToUtf8Bytes(settings.Sanitized(), FestivalJsonContext.Default.AppSettings));
        File.Move(temp, FilePath, overwrite: true);
    }
}
#endregion
