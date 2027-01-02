# Run steps after a capture

A pipeline is a list of steps that starts from one shortcut, command or folder.

![Two pipelines. The first captures a region, covers secrets, saves, uploads and copies a link](../../images/app/pipelines.avif)

Two pipelines are ready to use:

| Name | Steps | Shortcut on macOS |
| --- | --- | --- |
| Share Safe Capture | Capture a region, cover secrets, save, upload, copy the link | Shift-Command-1 |
| Quick OCR to Clipboard | Capture a region, read the text, copy it | Shift-Command-2 |

The first one uploads to Microsoft OneDrive, which is not available yet. Choose another **Upload Target** before you use it.

## Make one

In the app, open **Pipelines** and choose **New Pipeline**. Add steps and move them with the arrows.

You can also describe it. The reply shows the steps before you save anything:

```sh
ferro-capture ai-build-pipeline --prompt "capture window, redact secrets, copy to clipboard"
```

Read the steps it proposes. They can differ from your description.

## Run one

```sh
ferro-capture pipeline-list
ferro-capture pipeline-run --id quick-ocr-clipboard --path shot.png
```

An upload step runs only with `--allow-upload`. Without it, that step is skipped and the reply says so.

## Start one automatically

- **By app or window:** in **Auto-Triggers**, name an app or a window title.
- **By folder:** turn on **Watch Folder Auto-Ingest**. New pictures in that folder go to the vault, and duplicates are ignored.
