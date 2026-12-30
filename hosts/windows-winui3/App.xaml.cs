using Microsoft.UI.Xaml;
using Microsoft.Windows.AppLifecycle;
using Windows.ApplicationModel.Activation;
using Windows.Storage;

namespace FerroCapture.Windows;

/// <summary>
/// WinUI 3 application entry point supporting headless CLI/MCP execution and MSIX/command-line file activation.
/// </summary>
public partial class App : Application
{
    private MainWindow? _window;

    public App()
    {
        InitializeComponent();
    }

    protected override void OnLaunched(Microsoft.UI.Xaml.LaunchActivatedEventArgs args)
    {
        var cliArgs = Environment.GetCommandLineArgs().Skip(1).ToArray();
        if (WindowsCliMcpHost.IsCliInvocation(cliArgs))
        {
            var engine = new WindowsCaptureEngine();
            var exitCode = WindowsCliMcpHost
                .RunAsync(cliArgs, Console.In, Console.Out, captureEngine: engine)
                .GetAwaiter()
                .GetResult();
            Environment.ExitCode = exitCode;
            Exit();
            return;
        }

        _window = new MainWindow();
        _window.Activate();

        // Check Windows App SDK file activation payload (uap:FileTypeAssociation).
        var activatedPath = TryExtractFileActivationPath(AppInstance.GetCurrent().GetActivatedEventArgs());
        if (activatedPath is null)
        {
            // Fallback: check command-line argument passed by HKCU OpenWith/Default Editor handler.
            activatedPath = cliArgs.FirstOrDefault(p =>
                !p.StartsWith("--", StringComparison.Ordinal)
                && FileActivationRouter.ResolveTargetScreen(p) is not null
                && File.Exists(p));
        }

        if (activatedPath is not null)
        {
            _window.OpenActivatedFile(activatedPath);
        }
    }

    /// <summary>
    /// Handles subsequent file activations when the app is redirected or reactivated with a media file.
    /// </summary>
    public void OnActivated(AppActivationArguments args)
    {
        if (_window is null)
        {
            _window = new MainWindow();
            _window.Activate();
        }

        var activatedPath = TryExtractFileActivationPath(args);
        if (activatedPath is not null)
        {
            _window.DispatcherQueue.TryEnqueue(() => _window.OpenActivatedFile(activatedPath));
        }
    }

    private static string? TryExtractFileActivationPath(AppActivationArguments? args)
    {
        if (args is null || args.Kind != ExtendedActivationKind.File)
        {
            return null;
        }

        if (args.Data is IFileActivatedEventArgs fileArgs && fileArgs.Files.Count > 0)
        {
            if (fileArgs.Files[0] is IStorageFile storageFile && !string.IsNullOrWhiteSpace(storageFile.Path))
            {
                return storageFile.Path;
            }
        }

        return null;
    }
}
