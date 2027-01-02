# Build from source

Build the macOS desktop app, and run the tests.

## What you need

- A Mac with Apple silicon, macOS 14 or later, and Xcode 16 or its command-line tools
- Git
- The [Ferro compiler](https://github.com/Helms-AI/ferro/releases), version 0.5.2

## Build the macOS app

Set `FERRO_BIN` to your copy of the compiler. The script gets the one library it needs.

```sh
git clone https://github.com/Helms-AI/ferro-capture.git && cd ferro-capture && FERRO_BIN="$(command -v ferro)" sh scripts/bundle-macos.sh && open dist/FerroCapture.app
```

## Sign your builds

macOS forgets the app's permissions when its signature changes. Name your certificate to keep them:

```sh
FERRO_CODESIGN_IDENTITY="Apple Development: you@example.com" sh scripts/bundle-macos.sh
```

## Run the tests

```sh
swift test --package-path hosts/macos-swiftui
```

## How it is made

| Part | Language | Folder |
| --- | --- | --- |
| Shared core | Ferro | `src` |
| macOS app and command-line tool | Swift | `hosts/macos-swiftui` |
| Linux app and command-line tool | Python with GTK 4 | `hosts/linux-gtk4-wayland` |
| Windows app and command-line tool | C# with WinUI 3 | `hosts/windows-winui3` |
| Agent plugin | JSON and a skill | `plugin` |

The core holds the screens and their state. Each app draws them with its own system's controls.
