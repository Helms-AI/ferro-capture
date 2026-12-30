using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace FerroCapture.Windows.Views;

public sealed partial class VaultView : UserControl
{
    private readonly VaultIndexStore _vaultStore;
    private readonly Action<string> _openFile;
    private readonly Action _goCapture;

    public VaultView(VaultIndexStore vaultStore, Action<string> openFile, Action goCapture)
    {
        InitializeComponent();
        _vaultStore = vaultStore;
        _openFile = openFile;
        _goCapture = goCapture;
        Refresh();
    }

    public void Refresh()
    {
        var query = SearchBox.Text;
        var kind = (KindFilter.SelectedItem as ComboBoxItem)?.Content?.ToString();
        var items = _vaultStore.Search(query, kind);
        if (items.Count == 0)
        {
            VaultEmptyText.Visibility = Visibility.Visible;
            VaultList.Visibility = Visibility.Collapsed;
        }
        else
        {
            VaultEmptyText.Visibility = Visibility.Collapsed;
            VaultList.Visibility = Visibility.Visible;
            VaultList.ItemsSource = items;
        }
    }

    private void OnSearchChanged(object sender, TextChangedEventArgs e) => Refresh();
    private void OnFilterChanged(object sender, SelectionChangedEventArgs e) => Refresh();
    private void OnNewCaptureClick(object sender, RoutedEventArgs e) => _goCapture();

    private void OnVaultItemClick(object sender, ItemClickEventArgs e)
    {
        if (e.ClickedItem is VaultEntry entry)
        {
            _openFile(entry.FilePath);
        }
    }
}
