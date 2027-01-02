# Keyboard shortcuts

All 26 shortcuts, four ready-made sets, and how to change each one.

![The shortcut settings](../../images/app/hotkeys.avif)

The tables show the default set on macOS. Linux and Windows have the same 26 actions with their own keys.

## Pictures

| Action | Keys | Name in commands |
| --- | --- | --- |
| Area | Shift-Command-4 | `capture_region` |
| Area, picture at once | Option-Command-4 | `capture_region_image` |
| Window | Shift-Command-W | `capture_window` |
| Whole screen | Shift-Command-3 | `capture_display` |
| Long page | Shift-Command-S | `capture_scroll` |
| Last area again | Shift-Command-L | `repeat_last_region` |
| Picture after a delay | Shift-Command-T | `self_timer_capture` |

## Recording and replay

| Action | Keys | Name in commands |
| --- | --- | --- |
| Screen recording | Shift-Command-5 | `record_video` |
| Record an area | Option-Command-5 | `record_region_video` |
| GIF | Shift-Command-G | `record_gif` |
| Save replay | Shift-Command-R | `save_replay` |
| Pause or resume recording | Shift-Command-Space | `pause_resume_record` |
| Draw on the screen | Shift-Command-D | `presenter_draw` |
| Microphone on or off | Shift-Command-M | `toggle_mic` |

## Tools

| Action | Keys | Name in commands |
| --- | --- | --- |
| Ask AI about an area | Shift-Command-A | `ask_ai_region` |
| Ask AI about the last 30 seconds | Option-Command-A | `ask_ai_replay` |
| Copy text | Shift-Command-O | `grab_text_ocr` |
| Read a QR code or barcode | Shift-Command-Q | `decode_qr` |
| Pin the clipboard to the screen | Option-Command-P | `pin_clipboard` |
| Measure and pick a color | Shift-Command-P | `ruler_color_picker` |
| Hide desktop icons | Shift-Command-H | `hide_desktop_icons` |

## App

| Action | Keys | Name in commands |
| --- | --- | --- |
| Open FerroCapture | Option-Command-F | `open_main_app` |
| Open Vault | Shift-Command-V | `open_vault` |
| Upload the last capture | Shift-Command-U | `quick_upload_last` |
| Run Share Safe Capture | Shift-Command-1 | `run_pipeline_safe_share` |
| Open Settings | Command-Comma | `open_settings` |

## Change a shortcut

In **Settings**, open **General and shortcuts**, select the keys and press the new ones. The app warns you when another action uses them.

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

macOS uses Shift-Command-3, 4 and 5 itself. In **General and shortcuts**, select **macOS Shortcuts** to go to the right page of System Settings, and turn off the system ones there.
