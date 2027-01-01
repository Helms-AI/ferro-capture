# Install

Get the command-line tool with one line, add it to your coding agent, or build the desktop app.

Version 0.4.0 comes in two parts. The **command-line tool** is ready to download for macOS. It also runs the MCP server for coding agents. The **desktop app** has no download yet, so you build it from source.

## macOS command line

This needs a Mac with Apple silicon. The line downloads the tool to `~/.local/bin`, makes it runnable and checks that it starts.

```sh
mkdir -p ~/.local/bin && curl -fsSL https://github.com/Helms-AI/ferro-capture/releases/latest/download/ferro-capture-macos-arm64 -o ~/.local/bin/ferro-capture && chmod +x ~/.local/bin/ferro-capture && ~/.local/bin/ferro-capture status
```

If your terminal then says `command not found: ferro-capture`, add the folder to your path:

```sh
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshrc && source ~/.zshrc
```

## Linux app and command line

This installs the GTK 4 app, the command-line tool and a desktop entry into `~/.local`. It needs Git and Python 3, and GTK 4 for the app window.

```sh
git clone --depth 1 https://github.com/Helms-AI/ferro-capture.git && sh ferro-capture/scripts/package-linux.sh --install
```

Use the script, not the Linux file on the release page. That file only starts an installed copy.

## Windows command line

Run this in PowerShell. It needs a 64-bit PC with the .NET 8 runtime.

```powershell
iwr https://github.com/Helms-AI/ferro-capture/releases/latest/download/ferro-capture-windows-x86_64.exe -OutFile ferro-capture.exe; .\ferro-capture.exe status
```

The project tests the Windows tool with its automated suite. It has not yet confirmed the Windows desktop app on a real Windows 11 desktop.

## Coding agents

The plugin brings the tool, the MCP server and a skill that explains them.

```sh
claude plugin marketplace add Helms-AI/ferro-marketplace && claude plugin install ferro-capture@ferro
```

For Codex:

```sh
codex plugin marketplace add Helms-AI/ferro-marketplace && codex plugin add ferro-capture@ferro
```

See [Coding agents](agents) for other programs and for the safety settings.

## macOS desktop app

Follow [Build from source](build). You need the Swift toolchain and the Ferro compiler.

## Check the download

Each release lists SHA-256 checksums. Compare them with your file:

```sh
curl -fsSL https://github.com/Helms-AI/ferro-capture/releases/latest/download/SHA256SUMS.txt
shasum -a 256 ~/.local/bin/ferro-capture
```

## Remove it

Delete the tool. Your captures stay in `~/Pictures/FerroCapture` until you delete that folder too.

```sh
rm ~/.local/bin/ferro-capture
```
