using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace FerroCapture.Windows.Views;

public sealed partial class AiStudioView : UserControl
{
    private readonly IWindowsCaptureEngine _engine;

    public AiStudioView(IWindowsCaptureEngine engine)
    {
        InitializeComponent();
        _engine = engine;
    }

    private void OnRedactClick(object sender, RoutedEventArgs e)
    {
        var result = PiiScanner.Scan(InputTextBox.Text);
        OutputTextBox.Text = result.RedactedText;
        AiStatus.Text = result.Findings.Count == 0
            ? "No secrets, emails, or IPv4 addresses detected."
            : $"Redacted {result.Findings.Count} sensitive item(s) locally.";
        _ = _engine;
    }
}
