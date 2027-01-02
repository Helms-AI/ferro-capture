using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.Storage;
using Windows.Storage.Pickers;

namespace FerroCapture.Windows.Views;

public sealed record VaultRow(VaultEntry Entry, string Title, string Detail);

public sealed partial class VaultView : UserControl
{
    private readonly Window _owner;
    private readonly VaultIndexStore _store;
    private readonly IWindowsCaptureEngine _engine;
    private readonly IClipboardService _clipboard;
    private readonly Action<string> _openFile;
    private readonly Action<VaultBrief> _openBrief;
    private VaultEntry[] _selection = [];
    private VaultBrief? _brief;
    private bool _ready;
    private bool _reviewing;

    public VaultView(Window owner, VaultIndexStore store, IWindowsCaptureEngine engine,
        IClipboardService clipboard, Action<string> openFile, Action<VaultBrief> openBrief)
    {
        _owner = owner;
        _store = store;
        _engine = engine;
        _clipboard = clipboard;
        _openFile = openFile;
        _openBrief = openBrief;
        InitializeComponent();
        _ready = true;
        Refresh();
    }

    public void Refresh()
    {
        if (!_ready) return;
        var ids = _selection.Select(x => x.Id).ToHashSet();
        string query = SearchBox.Text;
        string kind = (KindFilter.SelectedItem as ComboBoxItem)?.Tag as string ?? "all";
        bool filtered = !string.IsNullOrWhiteSpace(query) || kind != "all";
        _ready = false;
        try
        {
            var rows = _store.Search(query,kind).Select(e =>
            {
                string evidence = VaultWorkspace.Match(e, query);
                var timestamp = DateTimeOffset.TryParse(e.CreatedAtIso, out var at) ? at.ToLocalTime().ToString("g") : e.CreatedAtIso;
                string detail = string.Join(" · ", new[] {timestamp,e.Kind,e.SourceApp,e.SessionName,e.IsKept ? "Kept" : "",evidence}
                    .Where(s=>!string.IsNullOrWhiteSpace(s)));
                return new VaultRow(e,string.IsNullOrEmpty(e.DisplayTitle) ? e.FileName : e.DisplayTitle,detail);
            }).ToArray();
            VaultList.ItemsSource = rows;
            foreach (var row in rows.Where(r=>ids.Contains(r.Entry.Id))) VaultList.SelectedItems.Add(row);
            VaultList.Visibility = Show(rows.Length > 0);
            Empty.Visibility = Show(rows.Length == 0);
            EmptyMessage.Text = filtered ? "No captures match this search." : "Your Vault is empty. Take a capture to get started.";
            ResultCount.Text = rows.Length == 1 ? "1 result" : $"{rows.Length} results";
            ClearFilters.Visibility = Show(filtered);
            ShowAccess();
        }
        catch (Exception error) { Notice.Text = error.Message; }
        finally { _ready = true; }
        InspectSelection();
    }

    public void Inspect(VaultEntry entry)
    {
        _ready = false;
        SearchBox.Text = "";
        KindFilter.SelectedIndex = 0;
        _selection = [entry];
        _ready = true;
        Refresh();
        if (_selection.Length == 0) { Notice.Text = "Capture no longer available."; return; }
        _reviewing = true;
        ArrangePanels();
        VaultList.ScrollIntoView(VaultList.SelectedItems[0]);
    }

    private void ShowAccess()
    {
        int count = _store.Granted().Count;
        Revoke.Visibility = Show(count != 0);
        Notice.Text = count == 0 ? "" : $"MCP access is active for {count} selected capture(s).";
    }

    private static Visibility Show(bool visible) => visible ? Visibility.Visible : Visibility.Collapsed;

    private void ArrangePanels()
    {
        if (!_ready) return;
        bool narrow = Workspace.ActualWidth < 880;
        bool any = _selection.Length > 0;
        if (!any || !narrow) _reviewing = false;
        Library.Visibility = Show(!_reviewing);
        Inspector.Visibility = Show(any && (!narrow || _reviewing));
        Dock.Width = new GridLength(!narrow && any ? 380 : 0);
        Grid.SetColumn(Inspector,narrow ? 0 : 1);
        Back.Visibility = Show(narrow);
        Review.Visibility = Show(narrow && any);
    }

    private void InspectSelection()
    {
        if (!_ready) return;
        _selection = VaultList.SelectedItems.OfType<VaultRow>().Select(r=>r.Entry).OrderBy(e=>e.CreatedAtIso).ToArray();
        ArrangePanels();
        Pictures.Children.Clear();
        _brief = null;
        if (_selection.Length == 0) return;
        bool single = _selection.Length == 1;
        bool compare = _selection.Length == 2 && _selection.All(e=>e.Kind is "image" or "ocr");
        SelectionTitle.Text = compare ? "Compare · earlier first" : $"{_selection.Length} selected";
        SingleItem.Visibility = Show(single);
        if (single || compare)
        {
            foreach (var item in _selection)
            {
                if (compare) Pictures.Children.Add(new TextBlock { Text=item.FileName,TextWrapping=TextWrapping.Wrap });
                if (item.Kind == "video" || !File.Exists(item.FilePath) || !Uri.TryCreate(item.FilePath, UriKind.Absolute, out var uri)) continue;
                var image = new Image {MaxHeight=200};
                image.ImageFailed += (_,_)=>image.Visibility=Visibility.Collapsed;
                image.Source = new BitmapImage(uri) { DecodePixelWidth=640 };
                Pictures.Children.Add(image);
            }
        }
        if (compare)
        {
            var diff = VaultWorkspace.Compare(_selection[0], _selection[1]);
            var changes = diff.Removed.Select(line => $"− {line}").Concat(diff.Added.Select(line => $"+ {line}"));
            string text = string.Join("\n", changes);
            Pictures.Children.Add(new TextBlock
            {
                Text = text.Length > 0 ? text : string.IsNullOrWhiteSpace(_selection[0].OcrText)
                    ? "No screen text to compare." : "Screen text is unchanged.",
                TextWrapping = TextWrapping.Wrap,
                IsTextSelectionEnabled = true,
            });
        }
        if (single)
        {
            var item = _selection[0];
            bool available = File.Exists(item.FilePath);
            FileLabel.Text = available ? item.FileName : $"File unavailable · {item.FileName}";
            DisplayTitle.Text = item.DisplayTitle;
            Session.Text = item.SessionName;
            Notes.Text = item.Notes;
            Kept.IsChecked = item.IsKept;
            Edit.Visibility = Show(available);
            ReadText.Visibility = Show(available && item.Kind != "video");
            ScreenText.Text = item.OcrText ?? "";
        }
        BriefActions.Visibility = Show(_selection.Length<=20);
        if (_selection.Length<=20) _brief = VaultWorkspace.Brief(_selection);
        BriefText.Text = _brief?.Markdown ?? "Select up to 20 captures for a brief.";
    }

    private void OnRefresh(object sender,RoutedEventArgs e) => Refresh();
    private void OnSearchChanged(object sender,TextChangedEventArgs e) => Refresh();
    private void OnFilterChanged(object sender,SelectionChangedEventArgs e) => Refresh();
    private void OnSelectionChanged(object sender,SelectionChangedEventArgs e) => InspectSelection();
    private void OnLayoutChanged(object sender,SizeChangedEventArgs e) => ArrangePanels();
    private void OnClearFilters(object sender,RoutedEventArgs e) { SearchBox.Text=""; KindFilter.SelectedIndex=0; }
    private void OnBack(object sender,RoutedEventArgs e) { _reviewing=false; ArrangePanels(); }
    private void OnReview(object sender,RoutedEventArgs e) { _reviewing=true; ArrangePanels(); }
    private void OnEdit(object sender,RoutedEventArgs e) { if (_selection.Length==1) _openFile(_selection[0].FilePath); }
    private void OnAiStudio(object sender,RoutedEventArgs e) { if (_brief is not null) _openBrief(_brief); }

    private void OnCopy(object sender,RoutedEventArgs e)
    {
        if (_brief is not null) Notice.Text = _clipboard.CopyText(_brief.Markdown) ? "Brief copied." : "Clipboard unavailable.";
    }

    private void Run(Action action)
    {
        try { action(); Refresh(); }
        catch (Exception error) { Notice.Text = error.Message; }
    }

    private void OnGrant(object sender,RoutedEventArgs e) => Run(()=>_store.Grant(_selection,DateTimeOffset.UtcNow));
    private void OnRevoke(object sender,RoutedEventArgs e) => Run(_store.Revoke);

    private void OnSave(object sender,RoutedEventArgs e)
    {
        if (_selection.Length != 1) return;
        Run(()=>_store.Upsert(_selection[0] with
        {
            DisplayTitle=DisplayTitle.Text.Trim(),SessionName=Session.Text.Trim(),
            Notes=Notes.Text.Trim(),IsKept=Kept.IsChecked==true,
        },requireExisting:true));
    }

    private async void OnRemove(object sender,RoutedEventArgs e)
    {
        if (_selection.Length != 1) return;
        var item = _selection[0];
        var dialog = new ContentDialog
        {
            XamlRoot=XamlRoot,Title="Remove from Vault?",Content=$"{item.FileName} will stay on disk.",
            PrimaryButtonText="Remove",CloseButtonText="Cancel",DefaultButton=ContentDialogButton.Close
        };
        if (await dialog.ShowAsync() == ContentDialogResult.Primary)
            Run(()=>_store.Delete(item.Id,item.Revision));
    }

    private async void OnReadText(object sender,RoutedEventArgs e)
    {
        if (_selection.Length != 1) return;
        var item = _selection[0];
        try
        {
            ReadText.IsEnabled=false;
            Notice.Text="Reading screen text…";
            string text=await _engine.ExtractTextOfflineAsync(item.FilePath);
            if (string.IsNullOrWhiteSpace(text)) { Notice.Text="No text detected."; return; }
            Run(()=>_store.Upsert(item with { OcrText=PiiScanner.Scan(text).RedactedText },requireExisting:true));
        }
        catch (Exception error) { Notice.Text=error.Message; }
        finally { ReadText.IsEnabled=true; }
    }

    private async void OnExport(object sender,RoutedEventArgs e)
    {
        if (_brief is not { } brief) return;
        try
        {
            var picker=new FileSavePicker { SuggestedFileName="Capture brief" };
            picker.FileTypeChoices.Add("Markdown",new List<string> {".md"});
            WinRT.Interop.InitializeWithWindow.Initialize(picker,WinRT.Interop.WindowNative.GetWindowHandle(_owner));
            var target=await picker.PickSaveFileAsync();
            if (target is null) return;
            await FileIO.WriteTextAsync(target,brief.Markdown);
            Notice.Text="Brief saved.";
        }
        catch (Exception error) { Notice.Text=error.Message; }
    }
}
