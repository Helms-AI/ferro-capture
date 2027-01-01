# Windows WinUI 3 Host (`hosts/windows-winui3/`)

Native Windows 11 WinUI 3 host pairing with the pure-Ferro **`ferro-capture-core`** (`windows-x86_64`) over `stdio_ndjson` (`@ferro/shell@1`).

## Host Parity Files

| File | Responsibility |
| :--- | :--- |
| `FerroCapture.csproj` | WinUI 3 / Windows App SDK MSIX project (`net8.0-windows10.0.22621.0`, `Nullable`, `TreatWarningsAsErrors`, `WINDOWS_APP_SDK`, version `0.5.0`) |
| `Package.appxmanifest` | Declares `uap:FileTypeAssociation` for `.png`, `.jpg`, `.jpeg`, `.webp`, `.gif`, `.bmp` (Image Studio) and `.mp4`, `.mov` (Video Studio) |
| `App.xaml` / `App.xaml.cs` | Routes headless CLI/MCP invocations (`--cli`, `help`, `mcp`) and handles MSIX/command-line file activation into Image Studio or Video Studio |
| `MainWindow.xaml` / `MainWindow.xaml.cs` | Frameless 50pt top bar + 44pt sub-bar shell with live 6-theme `@ferro/theme@1` brush switching, settings persistence, and auto-open/auto-copy defaults |
| `Views/` | Modular views for Capture Hub, Image Studio, Video Studio, Vault, Pipelines, AI Studio (offline PII redactor), and Settings (5 tabs: Hotkeys, Capture & Audio + Set as Default Image Editor, Storage Providers, Appearance, CLI/MCP policy) |
| `FerroCoreBridge.cs` | `stdio_ndjson` client matching `src/main.ferro`, all **11 screens**, and all **6 `@ferro/theme@1` themes** |
| `WindowsCaptureEngine.cs` | Win32 display/window capture, segmented recording with real pause/resume (`SegmentedRecordingPlan`), rolling segmented ring-buffer replay (`RollingReplayBuffer` + `SaveRollingReplayAsync`), native `Windows.Media.Ocr` with `tesseract` fallback, Win32 `CF_DIB`/`CF_HDROP`/`CF_UNICODETEXT` clipboard helper, and HKCU default image editor registrar |
| `WindowsSettingsStore.cs` | Atomic JSON persistence for `settings.json`, `mcp-policy.json`, `vault-index.json`, `pipelines.json`, `audit.jsonl`, and `FileActivationRouter` |
| `WindowsCliMcpHost.cs` | Runs CLI commands and MCP requests that the shared front end has checked, checks policy again, and refuses what Windows cannot do |
| `SharedFrontEnd.cs` | Starts the shared Ferro front end (`cli/`) for every command and MCP session. Without it, nothing runs |
| `HotkeyAndTrayHost.cs` | All **26 `@ferro/hotkeys@1` actions**, **4 presets**, conflict detector, Win32 `RegisterHotKey` backend, and categorized NotifyIcon tray menu builder |
| `StorageProviderClient.cs` | `@ferro/storage@1` contracts (zero placeholder client IDs), `OAuthAppConfig` resolving `FERRO_OAUTH_*` env/BYO overrides, Google active + OneDrive/Dropbox/Box marked **Coming Soon** unless configured, RFC 7636 PKCE `S256`, Credential Locker secret store, and idempotent upload router + DLQ |
| `Tests/` | Portable `net8.0` xUnit test suite (`FerroCapture.Windows.Tests.csproj`) compiling all non-WinUI source files with `TreatWarningsAsErrors=true` |

## Verification

- Portable .NET unit tests (Linux/Windows): `dotnet test hosts/windows-winui3/Tests/FerroCapture.Windows.Tests.csproj`
- Full portable check (tests, CLI build and run, shipped runtime version): `ferro-capture-dev test windows`. CI runs it on every PR.
- Rebuild the shipped runtime after changing the Windows CLI or the version: `ferro-capture-dev build windows`
- Completeness ratchet: `ferro-capture-dev check gaps` (`0`)
- Native WinUI 3 MSIX build (`dotnet build -p:Platform=x64`): requires Windows 10/11 SDK with Windows App SDK workload. CI does not compile this app yet; it only checks XML and C# syntax.
