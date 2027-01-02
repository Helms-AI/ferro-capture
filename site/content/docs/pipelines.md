# Run steps after a capture

A pipeline is a list of steps that starts from one shortcut, one command or a rule.

![Two pipelines. The first captures an area, covers secrets, saves, uploads and copies a link](../../images/app/pipelines.avif)

Two pipelines are ready to use:

| Name | Steps | Shortcut on macOS |
| --- | --- | --- |
| Share Safe Capture | Capture a region, cover secrets, save, upload, copy the link | Shift-Command-1 |
| Quick OCR to Clipboard | Capture a region, read the text, copy it | Shift-Command-2 |

The first one uploads to Microsoft OneDrive, which is not available yet. Choose **Edit**, then another place under **Upload to**, before you use it.

## Make one

In the app, open **Pipelines** and choose **New pipeline**. Then choose **Edit** to name it, add steps and move them with the arrows.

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

## Run one after a capture

On macOS, a rule can start a pipeline for you:

1. Open **Pipelines** and go to **Run after a capture**.
2. Fill in a part of the app name, a part of the window title, or both.
3. Choose the pipeline and then **Add rule**.

The rule looks at each picture of an area, a window or a long page. The first rule that fits runs its pipeline on that picture, and no second picture is taken. An area counts for an app only when it lies inside one of its windows.

**Check what the pipeline uploads.** A rule doesn't ask before an upload. The screen names the place under the rule. When a rule runs, the general upload after a capture is skipped, so a pipeline that covers secrets doesn't also send the original.

Rules from version 0.6.0 and earlier never ran. They start turned off, so turn on the ones you want.

## Collect pictures from a folder

On macOS, choose a folder under **Collect pictures from a folder** and turn it on. FerroCapture adds the pictures that are in the folder now, and each new one that arrives. The files stay where they are, and the same picture is added only once.

The switch goes off when the folder is moved or deleted. **Add once** adds the pictures without watching the folder.
