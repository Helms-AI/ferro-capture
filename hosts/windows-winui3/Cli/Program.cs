using FerroCapture.Windows;

var engine = new WindowsCaptureEngine();
var exitCode = await WindowsCliMcpHost.RunAsync(args, Console.In, Console.Out, captureEngine: engine);
return exitCode;
