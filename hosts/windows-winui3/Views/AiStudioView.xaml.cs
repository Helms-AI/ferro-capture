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

    public void LoadBrief(VaultBrief brief)
    {
        InputTextBox.Text = brief.Markdown;
        OutputTextBox.Text = "";
        AiStatus.Text = "Review the Vault brief and check for sensitive text before sharing.";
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
