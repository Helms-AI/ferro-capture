# Linux GTK4 / Wayland Host (`hosts/linux-gtk4-wayland/`)

Native Linux desktop host pairing with the cross-compiled pure-Ferro **`ferro-capture-core`** (`linux-aarch64`) over `stdio_ndjson` (`@ferro/shell@1`).

## Cross-Compiled Core Artifact

Built cleanly on macOS with the read-only external `ferro` compiler (`Helms-AI/ferro`):

```sh
ferro build --plugger plugger.lock --target linux-aarch64 src/main.ferro -o .build/ferro-capture-core-linux.o
```

- Output: **`.build/ferro-capture-core-linux.o`** (`78,544 bytes` / `76.7 KB`, `218 ms` compile time)
- Format: ELF 64-bit LSB relocatable, ARM aarch64 (link into `ferro-capture-core` on Linux)

## Host Parity Files

| File | Responsibility |
| :--- | :--- |
| `meson.build` | Meson install definition (`version: '0.6.0'`) installing `ferro_capture_gtk4.py`, `storage_providers.py`, and `hotkeys_and_tray.py` |
| `ferro_capture_gtk4.py` | Typed `stdio_ndjson` client matching `src/main.ferro`, all **11 screens**, all **6 `@ferro/theme@1` themes** (+ GTK4 CSS export), and `xdg-desktop-portal` / `grim`+`slurp` / `wf-recorder` / Tesseract capture abstraction |
| `hotkeys_and_tray.py` | All **26 `@ferro/hotkeys@1` actions** across 4 categories, **4 presets** (`ferro`, `macos`, `cleanshot`, `sharex`), live conflict detector, XDG `GlobalShortcuts` trigger mappings, and full categorized **StatusNotifierItem** tray menu |
| `storage_providers.py` | All **9 `@ferro/storage@1` provider contracts** (default-enabled; `icloud` marked `available_on_linux=False` for picker parity), RFC 7636 PKCE `S256`, custom Client ID override, `LibsecretSecretStore` (`secret-tool` / Secret Service), Google Photos `supports_share_link=False` (`appendonly` + `readonly.appcreateddata`), and EIP `IdempotentUploadRouter` + DLQ |

## Verification

```sh
python3 -m py_compile hosts/linux-gtk4-wayland/*.py
```

- Cross-compilation of `ferro-capture-core-linux.o`: **Verified** (`76.7 KB`, `218 ms`)
- Python syntax (`py_compile`) & parity assertions: **Verified on macOS**
- Live GTK4 / Wayland portal execution: **Pending Linux Wayland session**
