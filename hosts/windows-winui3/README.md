# Windows WinUI 3 Host (`hosts/windows-winui3/`)

Native Windows 11 host pairing with the cross-compiled pure-Ferro **`ferro-capture-core`** (`windows-x86_64`) over `stdio_ndjson` (`@ferro/shell@1`).

## Cross-Compiled Core Artifact

Built cleanly on macOS with the read-only external `ferro` compiler (`Helms-AI/ferro`):

```sh
ferro build --plugger plugger.lock --target windows-x86_64 src/main.ferro -o .build/ferro-capture-core-win64.obj
```

- Output: **`.build/ferro-capture-core-win64.obj`** (`73,779 bytes` / `72.0 KB`, `234 ms` compile time)
- Format: Intel amd64 COFF object file (link into `ferro-capture-core.exe` on Windows MSVC/LLD toolchain)

## Host Parity Files

| File | Responsibility |
| :--- | :--- |
| `FerroCapture.csproj` | WinUI 3 / Windows App SDK project (`net8.0-windows10.0.22621.0`, `Nullable`, `TreatWarningsAsErrors`, version `0.2.0`) |
| `FerroCoreBridge.cs` | `stdio_ndjson` client matching `src/main.ferro` (`nav`, `theme`, `toggle`, `select`, `action`, `quit`), all **11 screens**, and all **6 `@ferro/theme@1` themes** (`ferro`, `ferro-light`, `obsidian`, `paper`, `helms`, `high-contrast`) |
| `WindowsCaptureEngine.cs` | `IWindowsCaptureEngine` targeting `Windows.Graphics.Capture` (WGC), DXGI/D3D11, Media Foundation (NVENC / Intel QSV / AMD AMF), WASAPI loopback + mic, `Windows.Media.Ocr`, QR decoding, and rolling replay buffer |
| `HotkeyAndTrayHost.cs` | All **23 `@ferro/hotkeys@1` actions** across 4 categories, **4 presets** (`ferro`, `macos`, `cleanshot`, `sharex`), live conflict detector, Win32 `RegisterHotKey` backend interface, and full categorized NotifyIcon tray menu |
| `StorageProviderClient.cs` | All **9 `@ferro/storage@1` provider contracts** (default-enabled; `icloud` marked `AvailableOnWindows: false` for picker parity), RFC 7636 PKCE `S256`, custom Client ID override, `CredentialLockerSecretStore` (`PasswordVault` / `CredWriteW`) abstraction, Google Photos `SupportsShareLink: false` (`appendonly` + `readonly.appcreateddata`), and EIP `IdempotentUploadRouter` + DLQ |
| `MainWindow.xaml` | Frameless 50pt top bar + 44pt sub-bar WinUI 3 shell using `@ferro/theme@1` brush keys (zero WebView/Electron, 1 primary CTA) |

## Verification Status

- Cross-compilation of `ferro-capture-core-win64.obj`: **Verified** (`72.0 KB`, `234 ms`)
- XAML well-formedness: **Verified** (XML parse check)
- Native `dotnet build` / WGC runtime execution: **Pending Windows 11 build host** (`dotnet` SDK not installed on macOS build machine)
