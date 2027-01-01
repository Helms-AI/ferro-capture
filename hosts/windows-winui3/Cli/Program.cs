using System.Text;
using FerroCapture.Windows;

// Agents start this program without a console window, where setting Console.OutputEncoding throws.
await using var output = new StreamWriter(
    Console.OpenStandardOutput(),
    new UTF8Encoding(encoderShouldEmitUTF8Identifier: false)) { AutoFlush = true };
return await WindowsCliMcpHost.RunAsync(args, output, captureEngine: new WindowsCaptureEngine());
