using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media.Imaging;

namespace FerroCapture.Windows.Views;

public sealed partial class ImageStudioView : UserControl
{
    private readonly IWindowsCaptureEngine _engine;
    private readonly IClipboardService _clipboard;
    private string? _loadedPath;

    public ImageStudioView(IWindowsCaptureEngine engine, IClipboardService clipboard)
    {
        InitializeComponent();
        _engine = engine;
        _clipboard = clipboard;
    }

    public void LoadImage(string filePath)
    {
        if (string.IsNullOrWhiteSpace(filePath) || !File.Exists(filePath))
        {
            ImageStatus.Text = "Image file not found.";
            return;
        }

        _loadedPath = filePath;
        FilePathBox.Text = filePath;
        PreviewImage.Source = new BitmapImage(new Uri(filePath));
        ImageStatus.Text = $"Loaded {Path.GetFileName(filePath)}.";
    }

    private void OnLoadClick(object sender, RoutedEventArgs e)
        => LoadImage(FilePathBox.Text.Trim());

    private void OnCopyFileClick(object sender, RoutedEventArgs e)
    {
        if (string.IsNullOrWhiteSpace(_loadedPath) || !File.Exists(_loadedPath))
        {
            ImageStatus.Text = "Load an image file before copying.";
            return;
        }

        var ok = _clipboard.CopyFileDrop([_loadedPath]);
        ImageStatus.Text = ok ? "Copied image file to clipboard." : "Clipboard copy unavailable.";
    }

    private async void OnOcrClick(object sender, RoutedEventArgs e)
    {
        if (string.IsNullOrWhiteSpace(_loadedPath) || !File.Exists(_loadedPath))
        {
            ImageStatus.Text = "Load an image file before running OCR.";
            return;
        }

        try
        {
            var text = await _engine.ExtractTextOfflineAsync(_loadedPath);
            OcrOutputBox.Text = text;
            ImageStatus.Text = string.IsNullOrWhiteSpace(text)
                ? "OCR completed with no text detected."
                : $"Extracted {text.Length} characters offline.";
        }
        catch (Exception ex)
        {
            ImageStatus.Text = ex.Message;
        }
    }
}
