using System.Net;
using Festival.App.Services;
using Microsoft.UI.Xaml;

namespace Festival.App;

#region Application
/// <summary>Festival Score Tracker for Windows: composition root and launch handling.</summary>
public partial class App : Application
{
    private MainWindow? window;
    private ControlLabWindow? labWindow;

    /// <summary>Loads XAML resources.</summary>
    public App()
    {
        PerfLog.Mark("app-constructor");
        // Before any XAML work: contended waits on the UI thread must not pump into WinUI's protected tick (#680).
        Festival.Core.Domain.NonReentrantWaitContext.InstallOnCurrentThread();
        InitializeComponent();
        UnhandledException += (_, e) => CrashLog.Write(e.Exception, e.Message);
        DebugSettings.BindingFailed += (_, e) => CrashLog.Write(null, "Binding failed: " + e.Message);
        DebugSettings.XamlResourceReferenceFailed += (_, e) => CrashLog.Write(null, "Resource failed: " + e.Message);
    }

    /// <summary>The process-lifetime session shared by every page.</summary>
    public static FestivalSession Session { get; private set; } = null!;

    /// <summary>Parsed launch/debug options.</summary>
    public static LaunchOptions Options { get; private set; } = new();

    /// <summary>Whether this launch runs in test automation mode (<see cref="AutomationLaunch"/>).</summary>
    public static bool Automation { get; private set; }

    /// <summary>Whether the <c>FST_*</c> environment hooks are honoured (Debug builds and automation launches).</summary>
    public static bool HooksEnabled { get; private set; }

    /// <summary>Environment lookup for launch hooks: the process environment when <see cref="HooksEnabled"/>, else empty.</summary>
    public static Func<string, string?> LaunchEnvironment { get; private set; } = _ => null;

    /// <summary>
    /// The one anonymous, receive-only <c>/api/ws</c> connection (issue #616; web <c>useAppWebSocket</c>), which the main
    /// window holds active while it is shown. <see langword="null"/> for a loopback fixture origin without the opt-in.
    /// </summary>
    public static PublicationLiveConnection? LiveUpdates { get; private set; }

    /// <summary>Builds services and shows the main window. Never calls a side-effecting endpoint.</summary>
    /// <param name="args">Launch details.</param>
    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
#if DEBUG
        const bool debugBuild = true;
#else
        const bool debugBuild = false;
#endif
        var arguments = Environment.GetCommandLineArgs().Skip(1).ToArray();
        // FST_* environment hooks are Debug-only; a Release launch honours them only in marker-gated automation mode.
        Automation = AutomationLaunch.Resolve(debugBuild, arguments, Environment.GetEnvironmentVariable, AppContext.BaseDirectory, File.Exists);
        HooksEnabled = debugBuild || Automation;
        LaunchEnvironment = HooksEnabled ? Environment.GetEnvironmentVariable : _ => null;
        var environment = LaunchEnvironment;
        // First, before any store resolves a default path: Debug and automation launches each get their own data folder.
        AppDataPaths.Configure(AppDataPaths.Resolve(HooksEnabled, environment, AppContext.BaseDirectory,
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData)));
        Options = LaunchOptions.Parse(arguments, environment);
        PerfLog.Configure(Options.PerfLogPath);
        var handler = new SocketsHttpHandler
        {
            AutomaticDecompression = DecompressionMethods.All,
            PooledConnectionLifetime = TimeSpan.FromMinutes(5),
            UseCookies = false,
        };
        var http = new HttpClient(handler);
        http.DefaultRequestHeaders.UserAgent.ParseAdd($"FestivalScoreTracker-Windows/{Festival.Core.Domain.AppVersionInfo.Display(typeof(App).Assembly)}");
        var api = new FestivalApiClient(new RequestGate(http), Options.BaseUri);
        var fileStore = new JsonFileSettingsStore(Options.SettingsPath ?? JsonFileSettingsStore.DefaultPath);
        ISettingsStore store = Options.InMemorySettings
            ? new InMemorySettingsStore(fileStore.Load(settings => settings with { SelectedPlayer = Options.DebugProfile }))
            : fileStore;
        Session = new FestivalSession(api, store) { AppStateFolder = AppDataPaths.Folder };
        if (HooksEnabled && Options.ControlLab is { } lab)
        {
            labWindow = new ControlLabWindow(lab, Options);
            labWindow.Activate();
            return;
        }
        LiveUpdates = PublicationLiveConnection.IsEnabled(api, environment)
            ? new PublicationLiveConnection(api, new ClientWebSocketPublicationLiveSocket())
            : null;
        window = new MainWindow(Session, Options);
        window.Activate();
        PerfLog.Mark("window-activated");
        if (Options.FrameStats && Options.PerfLogPath is not null) FrameStats.Start();
        if (Options.ScrollProbe && Options.PerfLogPath is not null && window.Content is FrameworkElement content) ScrollProbe.Start(content, Options.ScrollProbeTarget);
    }
}
#endregion
