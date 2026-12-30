using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace FerroCapture.Windows.Views;

public sealed partial class PipelinesView : UserControl
{
    private readonly PipelineStore _pipelineStore;

    public PipelinesView(PipelineStore pipelineStore)
    {
        InitializeComponent();
        _pipelineStore = pipelineStore;
        Refresh();
    }

    public void Refresh()
    {
        var items = _pipelineStore.Load();
        if (items.Count == 0)
        {
            PipelinesEmptyText.Visibility = Visibility.Visible;
            PipelinesList.Visibility = Visibility.Collapsed;
        }
        else
        {
            PipelinesEmptyText.Visibility = Visibility.Collapsed;
            PipelinesList.Visibility = Visibility.Visible;
            PipelinesList.ItemsSource = items;
        }
    }

    private void OnAddPipelineClick(object sender, RoutedEventArgs e)
    {
        var name = PipelineNameBox.Text.Trim();
        if (string.IsNullOrEmpty(name))
        {
            PipelineStatus.Text = "Enter a pipeline name before saving.";
            return;
        }

        var trigger = (TriggerCombo.SelectedItem as ComboBoxItem)?.Content?.ToString() ?? "After region capture";
        var current = _pipelineStore.Load().ToList();
        current.Add(new PipelineDefinition
        {
            Id = Guid.NewGuid().ToString("N")[..10],
            Name = name,
            Trigger = trigger,
            Steps = ["save_local"],
            TargetProviderId = "local",
            Enabled = true,
        });
        _pipelineStore.Save(current);
        PipelineNameBox.Text = string.Empty;
        PipelineStatus.Text = $"Saved pipeline '{name}'.";
        Refresh();
    }
}
