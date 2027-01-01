# Permissions

What macOS asks for, why, and what works without it.

FerroCapture asks for each permission when you first use a feature that needs it.

| Permission | Needed for | Without it |
| --- | --- | --- |
| Screen Recording | Every picture and video of the screen | You can still edit, export, compare and read existing pictures |
| Accessibility | Snapping to windows, and following the cursor for automatic zoom | You select areas by hand |
| Microphone | Recording your voice | Videos have no voice track |
| Camera | A webcam picture in a recording | Videos show only the screen |
| Speech Recognition | Captions made on your computer | Videos have no automatic captions |

## Turn on Screen Recording

1. Open **System Settings**, then **Privacy & Security**, then **Screen & System Audio Recording**.
2. Turn on the program that runs the capture. For the desktop app, this is FerroCapture. For the command-line tool, it is your terminal.
3. Quit that program and open it again.

Check the result:

```sh
ferro-capture permissions
```

## The permission disappears after each build

macOS connects a permission to the app's signature. If you build the app yourself, sign each build with the same certificate. [Build from source](build#sign-your-builds) shows how.
