# Keyboard shortcuts

All 26 shortcuts, four ready-made sets, and how to change each one.

![The shortcut settings](../../images/app/hotkeys.avif)

The tables show the default set on macOS. Linux and Windows have the same 26 actions with their own keys.

## Pictures

| Action | Keys | Name in commands |
| --- | --- | --- |
| Capture a region | Shift-Command-4 | `capture_region` |
| Capture a region as a picture | Option-Command-4 | `capture_region_image` |
| Capture a window | Shift-Command-W | `capture_window` |
| Capture the display | Shift-Command-3 | `capture_display` |
| Capture a scrolling page | Shift-Command-S | `capture_scroll` |
| Capture the last region again | Shift-Command-L | `repeat_last_region` |
| Capture after a countdown | Shift-Command-T | `self_timer_capture` |

## Video and replay

| Action | Keys | Name in commands |
| --- | --- | --- |
| Record the screen | Shift-Command-5 | `record_video` |
| Record a region | Option-Command-5 | `record_region_video` |
| Record a GIF | Shift-Command-G | `record_gif` |
| Save the replay buffer | Shift-Command-R | `save_replay` |
| Pause or continue a recording | Shift-Command-Space | `pause_resume_record` |
| Draw on the screen | Shift-Command-D | `presenter_draw` |
| Turn the microphone on or off | Shift-Command-M | `toggle_mic` |

## Text, pins and tools

| Action | Keys | Name in commands |
| --- | --- | --- |
| Ask about a region | Shift-Command-A | `ask_ai_region` |
| Ask about the last 30 seconds | Option-Command-A | `ask_ai_replay` |
| Copy the text in a region | Shift-Command-O | `grab_text_ocr` |
| Read a QR code or barcode | Shift-Command-Q | `decode_qr` |
| Pin the clipboard to the screen | Option-Command-P | `pin_clipboard` |
| Measure, or pick a color | Shift-Command-P | `ruler_color_picker` |
| Hide the desktop icons | Shift-Command-H | `hide_desktop_icons` |

## App

| Action | Keys | Name in commands |
| --- | --- | --- |
| Open FerroCapture | Option-Command-F | `open_main_app` |
| Open the vault | Shift-Command-V | `open_vault` |
| Upload the last capture | Shift-Command-U | `quick_upload_last` |
| Run Share Safe Capture | Shift-Command-1 | `run_pipeline_safe_share` |
| Open the settings | Command-Comma | `open_settings` |

## Change a shortcut

In **Settings**, open **General & Hotkeys**, select the keys and press the new ones. The app warns you when another action uses them.

From the terminal:

```sh
ferro-capture hotkeys-set --action capture_region --shortcut '⇧⌘4'
```

## Use another set

| Set | Name in commands |
| --- | --- |
| Ferro Default | `ferro` |
| macOS Native | `macos` |
| CleanShot | `cleanshot` |
| ShareX | `sharex` |

```sh
ferro-capture hotkeys-preset --preset cleanshot
```

## A shortcut opens the macOS screenshot tool

macOS uses Shift-Command-3, 4 and 5 itself. In **General & Hotkeys**, select **macOS Shortcuts** to go to the right page of System Settings, and turn off the system ones there.
