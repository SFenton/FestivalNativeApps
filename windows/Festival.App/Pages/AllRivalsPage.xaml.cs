using System.ComponentModel;
using Festival.App.Controls;
using Festival.App.Services;
using Festival.Core.Domain;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Navigation;
using Microsoft.UI.Xaml.Shapes;
using Windows.UI.ViewManagement;

namespace Festival.App.Pages;

#region All rivals page
/// <summary>
/// All Rivals (<c>/rivals/all</c>): virtualized Ahead/Behind groups, one composed card
/// per bucket, sticky section chrome and split-aware navigation.
/// </summary>
public sealed partial class AllRivalsPage : Page
{
    private readonly UISettings uiSettings = new();
    private QuickLinksHost? quickLinksHost;
    private TopEdgeFade? edgeFade;
    private ScrollViewer? scroller;
    private bool tracking;

    /// <summary>Creates the page.</summary>
    public AllRivalsPage()
    {
        InitializeComponent();
        KeyboardAccelerators.Add(RivalsPage.Accelerator(
            Windows.System.VirtualKey.F5,
            Windows.System.VirtualKeyModifiers.None,
            () => ViewModel.RefreshCommand.Execute(null)
        ));
    }

    /// <summary>Page model (set on navigation).</summary>
    public AllRivalsViewModel ViewModel { get; private set; } = null!;

    /// <inheritdoc />
    protected override void OnNavigatedTo(NavigationEventArgs e)
    {
        base.OnNavigatedTo(e);
        ViewModel = new AllRivalsViewModel(App.Session, (AppRoute.AllRivals)e.Parameter);
        ScreenReader.Attach(
            this,
            [ViewModel],
            () => ViewModel.IsLoading,
            () => ViewModel.ShowContent
                ? ViewModel.Title
                : ViewModel.ShowEmpty
                    ? ViewModel.EmptyTitle
                    : null,
            "Loading rivals"
        );
        ViewModel.PropertyChanged += OnViewModelChanged;
        Bindings.Update();
        RebindGroups();
        ViewModel.Activate();
    }

    /// <inheritdoc />
    protected override void OnNavigatedFrom(NavigationEventArgs e)
    {
        ViewModel.PropertyChanged -= OnViewModelChanged;
        if (scroller is not null) scroller.ViewChanged -= OnScrollerViewChanged;
        ViewModel.Deactivate();
        base.OnNavigatedFrom(e);
    }

    /// <summary>Rebinds collection groups and the sticky title after a load settles.</summary>
    /// <param name="sender">Model.</param>
    /// <param name="e">Changed property.</param>
    private void OnViewModelChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName is nameof(AllRivalsViewModel.Rows)
            or nameof(AllRivalsViewModel.Sections)
            or nameof(AllRivalsViewModel.State))
        {
            DispatcherQueue.TryEnqueue(RebindGroups);
        }
    }

    /// <summary>Replaces the grouped source and asks the Quick Links host to remeasure it.</summary>
    private void RebindGroups()
    {
        GroupedRivals.Source = ViewModel.Sections;
        RivalList.UpdateLayout();
        UpdateStickyHeader();
        quickLinksHost?.Binder.Refresh();
    }

    /// <summary>Connects the list's internal scroller to Quick Links and the pinned edge fade.</summary>
    /// <param name="sender">List.</param>
    /// <param name="e">Unused.</param>
    private void OnRivalListLoaded(object sender, RoutedEventArgs e)
    {
        if (scroller is not null || FindScrollViewer(RivalList) is not { } found) return;
        scroller = found;
        scroller.ViewChanged += OnScrollerViewChanged;
        quickLinksHost ??= new QuickLinksHost(
            Root, scroller, ViewModel.QuickLinks, QuickLinksMenu, QuickLinksPane
        );
        edgeFade ??= new TopEdgeFade(ListFadeSource, ListFadeHost);
        edgeFade.Track(
            ElementCompositionPreview.GetScrollViewerManipulationPropertySet(scroller)
        );
        tracking = true;
        UpdateStickyHeader();
    }

    /// <summary>Names and group-slices each realized row.</summary>
    /// <param name="sender">List.</param>
    /// <param name="args">Container.</param>
    private void OnContainerContentChanging(
        ListViewBase sender, ContainerContentChangingEventArgs args
    )
    {
        if (args.InRecycleQueue || args.Item is not RivalRowItem row) return;
        AutomationProperties.SetName(args.ItemContainer, row.AccessibleName);
        AutomationProperties.SetAutomationId(
            args.ItemContainer, "fst.all-rivals.row." + row.RowKey
        );
        args.ItemContainer.IsHitTestVisible = row.HasProfile;
        args.ItemContainer.IsTabStop = row.HasProfile;
        GroupedRows.ApplyToGroupContainer(sender, args, ViewModel.Sections);
    }

    /// <summary>Opens the selected rival through the shell's split-aware navigation.</summary>
    /// <param name="sender">List.</param>
    /// <param name="e">Clicked row.</param>
    private void OnRivalClick(object sender, ItemClickEventArgs e)
    {
        if (e.ClickedItem is not RivalRowItem { HasProfile: true } row) return;
        MainWindow.Instance?.Navigate(row.Route);
    }

    /// <summary>Keeps the sticky title and row fade in step with the list's live scroll.</summary>
    /// <param name="sender">Scroller.</param>
    /// <param name="e">View change.</param>
    private void OnScrollerViewChanged(
        object? sender, ScrollViewerViewChangedEventArgs e
    ) => UpdateStickyHeader();

    /// <summary>
    /// Shows the current semantic bucket in the pinned bar and fades rows at its
    /// canonical 40 epx top edge.
    /// </summary>
    private void UpdateStickyHeader()
    {
        if (ViewModel is null) return;
        var panel = RivalList.ItemsPanelRoot as ItemsStackPanel;
        var index = panel is { FirstVisibleIndex: >= 0 } ? panel.FirstVisibleIndex : 0;
        var row = index >= 0 && index < ViewModel.Rows.Count ? ViewModel.Rows[index] : null;
        var title = row?.Direction switch
        {
            RivalDirection.Above => "Ahead",
            RivalDirection.Below => "Behind",
            _ => ViewModel.Sections.FirstOrDefault()?.Title ?? "",
        };
        StickyHeader.Text = title;
        var shown = ViewModel.ShowContent && title.Length > 0;
        StickyHeader.Visibility = shown ? Visibility.Visible : Visibility.Collapsed;
        AutomationProperties.SetAccessibilityView(
            StickyHeader, shown ? AccessibilityView.Content : AccessibilityView.Raw
        );
        if (!tracking || edgeFade is null || scroller is null) return;
        var enabled = SongHeaderEdgeFade.IsEnabled(
            ContrastTheme.IsOn,
            uiSettings.AdvancedEffectsEnabled,
            App.Session.Settings.LessTransparency,
            App.Session.Settings.MoreContrast
        );
        edgeFade.SetTitles(null, null, StickyBar.ActualHeight);
        edgeFade.Update(shown && enabled && scroller.VerticalOffset > 0);
        var depth = SongHeaderEdgeFade.FadeDepth(
            scroller.VerticalOffset,
            ownTitleTop: null,
            nextTitleTop: null,
            barHeight: StickyBar.ActualHeight
        );
        ListFadeHost.SetStatus(
            SongHeaderEdgeFade.Status(shown, enabled, scroller.VerticalOffset, depth)
        );
    }

    /// <summary>Clips the moving pinned copy to the bar's single-row band.</summary>
    /// <param name="sender">Bar.</param>
    /// <param name="e">New size.</param>
    private void OnStickyBarSizeChanged(object sender, SizeChangedEventArgs e)
    {
        StickyBar.Clip = new RectangleGeometry
        {
            Rect = new Windows.Foundation.Rect(0, 0, e.NewSize.Width, e.NewSize.Height),
        };
        UpdateStickyHeader();
    }

    /// <summary>Finds the ListView's virtualized scroll owner.</summary>
    /// <param name="root">Visual subtree root.</param>
    /// <returns>The first ScrollViewer, if realized.</returns>
    private static ScrollViewer? FindScrollViewer(DependencyObject root)
    {
        if (root is ScrollViewer viewer) return viewer;
        for (var index = 0; index < VisualTreeHelper.GetChildrenCount(root); index++)
        {
            if (FindScrollViewer(VisualTreeHelper.GetChild(root, index)) is { } nested)
                return nested;
        }
        return null;
    }
}
#endregion
