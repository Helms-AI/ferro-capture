# Settings

Every setting, its default value and its name in commands.

Change a setting in the app, or from the terminal:

```sh
ferro-capture settings-get --key defaultImageFormat
ferro-capture settings-set --key defaultImageFormat --value PNG
```

The tool checks a value before it saves it, and refuses a name it does not know.

![Capture and audio settings](../../images/app/defaults.avif)

## Pictures

| Setting | Name | Default |
| --- | --- | --- |
| Format of new pictures | `defaultImageFormat` | `PNG` |
| Scale on sharp displays | `defaultRetinaScale` | `2×` |
| File name pattern | `filenameTemplate` | `{date}_{time}_{app}.{ext}` |
| Keep the shadow around a window | `includeWindowShadow` | On |
| Show the cursor in pictures | `includeCursorInStillCapture` | Off |
| Length of the countdown | `countdownSeconds` | `3` |
| Hide desktop icons, until you change it back | `hideDesktopIcons` | Off |
| Play a sound | `playCaptureSound` | Off |
| Copy each picture | `autoCopyToClipboard` | On |
| What goes to the clipboard: the picture, a Markdown link, a table or the text | `clipboardFormatPreset` | `raw_image` |
| Open the studio after a capture | `openInEditorAfterCapture` | On |
| Show the small shelf after a capture | `showQuickShelfAfterCapture` | On |
| Seconds before the shelf closes | `quickShelfAutoDismissSeconds` | `6` |
| Upload each capture | `autoUploadAfterCapture` | Off |

## Video

| Setting | Name | Default |
| --- | --- | --- |
| Encoder | `videoCodec` | `H.264 Hardware` |
| Frames per second | `videoFps` | `60 fps` |
| Format of exported videos | `videoExportFormat` | `MP4 · H.264 Hardware` |
| Size to aim for | `videoSizeTarget` | `GitHub ≤ 10 MB` |
| Seconds that replay keeps once it is on | `replaySeconds` | `60` |
| Record system sound in the app | `systemAudioOn` | On |
| Record the microphone in the app | `micOn` | On |
| Keep voice and system sound apart | `separateAudioTracks` | On |
| Show the cursor | `showCursorInVideo` | On |
| Zoom in on clicks | `videoAutoZoom` | On |
| Blur fast cursor movement | `videoMotionBlur` | On |
| Show clicks and keys | `videoClickRipples` | Off |
| Cursor smoothing, from 0 to 1 | `videoCursorSmoothing` | `0.78` |
| Place of the webcam | `videoWebcamLayout` | `Circle · Bottom Right` |
| Open the video studio after a recording | `openVideoInEditorAfterRecording` | On |
| Copy each video | `autoCopyVideoToClipboard` | On |

## App, privacy and AI

| Setting | Name | Default |
| --- | --- | --- |
| Theme | `themeId` | `ferro` |
| Start at login | `launchAtLogin` | Off |
| Stay in the menu bar | `keepInTray` | On |
| Show shortcuts in the menu | `showTrayShortcuts` | On |
| Where captures go by default | `defaultProviderId` | `local` |
| Keep AI features on this computer | `aiOfflineOnly` | On |
| Ask before AI changes anything | `aiProposeMode` | On |

On a Mac, macOS keeps `launchAtLogin` and `hideDesktopIcons`. Change them in the app, because `settings-set` refuses them there.

## Windows left out of recordings

Three rules are on by default. They keep windows with `.env` in the title, Slack and system notifications out of pictures, recordings, replay and GIFs.

On macOS, this works for windows that open during a recording too. A new `.env` window, or Slack when it starts during a recording, can show for about a second. Version 0.6.0 and earlier still show notifications in every capture, so turn on a Focus before you record with them.

## Themes

There are six: Ferro, Ferro Light, Obsidian, Paper, Helms and High Contrast.

![The six themes](../../images/app/themes.avif)
