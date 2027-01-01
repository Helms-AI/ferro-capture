using System.Diagnostics;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace FerroCapture.Windows;

/// <summary>
/// The shared Ferro front end (<c>cli/</c>), which checks arguments and policy before this program runs anything.
/// </summary>
public sealed class SharedFrontEnd(string programPath)
{
    public static string DefaultProgramPath => Path.Combine(
        AppContext.BaseDirectory,
        OperatingSystem.IsWindows() ? "ferro-capture-shared-windows-x86_64.exe" : "ferro-capture-shared");

    public bool IsInstalled => File.Exists(programPath);

    public async Task<(int ExitCode, string Output)> RunAsync(IEnumerable<string> arguments, CancellationToken ct)
    {
        using var process = Start(arguments);
        var output = await process.StandardOutput.ReadToEndAsync(ct);
        await process.WaitForExitAsync(ct);
        return (process.ExitCode, output);
    }

    /// <summary>Starts the program with this process's own stdin, so the agent talks to it directly.</summary>
    public Process Start(IEnumerable<string> arguments)
    {
        var info = new ProcessStartInfo(programPath)
        {
            UseShellExecute = false,
            RedirectStandardOutput = true,
            StandardOutputEncoding = new UTF8Encoding(encoderShouldEmitUTF8Identifier: false),
        };
        foreach (var argument in arguments) info.ArgumentList.Add(argument);
        return Process.Start(info) ?? throw new InvalidOperationException("The shared front end did not start.");
    }
}

/// <summary>
/// One typed command, already checked by the shared front end (<c>cli/command_line.ferro</c>).
/// Policy is checked again here. Anything that cannot be read exactly is refused.
/// </summary>
public static class CheckedCommand
{
    public sealed record Outcome(string Reply, int ExitCode);

    private sealed record Plan(
        [property: JsonPropertyName("reply")] string? Reply,
        [property: JsonPropertyName("exit_code")] int? ExitCode,
        [property: JsonPropertyName("state_dir")] string? StateDirectory,
        [property: JsonPropertyName("refused_command")] string? RefusedCommand,
        [property: JsonPropertyName("refused_target")] string? RefusedTarget,
        [property: JsonPropertyName("command")] string? Command,
        [property: JsonPropertyName("arguments")] Dictionary<string, string>? Arguments,
        [property: JsonPropertyName("allow_upload")] bool? AllowUpload,
        [property: JsonPropertyName("allow_av")] bool? AllowAv,
        [property: JsonPropertyName("redact_pii")] bool? RedactPii);

    public static async Task<Outcome> RunAsync(
        string json,
        string defaultStateDirectory,
        IWindowsCaptureEngine? captureEngine,
        CancellationToken ct = default)
    {
        Plan? plan;
        try
        {
            plan = JsonSerializer.Deserialize<Plan>(json);
        }
        catch (JsonException)
        {
            plan = null;
        }
        if (plan is null) return Unreadable();

        WindowsCliDispatcher MakeDispatcher() => new(
            string.IsNullOrEmpty(plan.StateDirectory) ? defaultStateDirectory : plan.StateDirectory,
            captureEngine);

        if (plan.Reply is { } reply && plan.ExitCode is { } exitCode)
        {
            if (plan.RefusedCommand is { } refused) MakeDispatcher().AuditRefusal("CLI", refused, plan.RefusedTarget ?? string.Empty);
            return new Outcome(reply, exitCode);
        }
        if (plan.Command is not { } command || plan.Arguments is not { } arguments) return Unreadable();

        // Root help describes what this platform can do, so the platform answers it.
        if (command == "help") return new Outcome(WindowsAiNativeHelp.RootHelpJson(), 0);

        var envelope = await MakeDispatcher().DispatchAsync(
            command, arguments, "CLI", plan.AllowUpload ?? false, plan.AllowAv ?? false, plan.RedactPii == false, ct);
        return new Outcome(envelope.ToJsonString(), envelope.Ok ? 0 : 1);
    }

    private static Outcome Unreadable() => new(
        CliEnvelope.Failure("run-checked", new CliErrorDetail(
            "INVALID_CHECKED_COMMAND",
            "The checked command could not be read.",
            "Reinstall the plugin so that both programs have the same version.")).ToJsonString(),
        1);
}
