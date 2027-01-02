# Commands

All 45 commands, with their options and an example you can copy.

Each command has the same name and options over MCP, with underscores in place of hyphens. Add `--json` for machine-readable output, which is also the default when output goes to another program.

Get the same list from your own copy:

```sh
ferro-capture help --json
ferro-capture capture-region --help --json
```

## Status and setup

### status

Show the version, the number of captures, and the safety settings. Reads only.

```sh
ferro-capture status
```

### permissions

Check the macOS screen recording and audio permissions. Reads only.

```sh
ferro-capture permissions
```

### list-displays

List the displays with their size and scale. Reads only.

```sh
ferro-capture list-displays
```

### list-windows

List the visible windows with their IDs and positions. Reads only.

| Option | Value |
| --- | --- |
| `--limit` | Optional integer |

```sh
ferro-capture list-windows --limit 15
```

### settings-get

Read all saved settings, or one of them. Reads only.

| Option | Value |
| --- | --- |
| `--key` | Optional setting key (camelCase or snake_case) |

```sh
ferro-capture settings-get
ferro-capture settings-get --key defaultImageFormat
```

### settings-set

Check and save one setting. Writes on this computer.

| Option | Value |
| --- | --- |
| `--key` | Required setting key |
| `--value` | Required typed value |

```sh
ferro-capture settings-set --key defaultImageFormat --value PNG
```

## Capture

### capture-region

Capture part of the screen and save it in the vault. Writes on this computer, needs the Screen Recording permission.

| Option | Value |
| --- | --- |
| `--out` | Optional path |
| `--region` | Optional x,y,w,h |

```sh
ferro-capture capture-region --region 100,100,640,480
```

### capture-window

Capture one window, by ID or by choosing it. Writes on this computer, needs the Screen Recording permission.

| Option | Value |
| --- | --- |
| `--out` | Optional path |
| `--window-id` | Optional integer |

```sh
ferro-capture capture-window --window-id 42
```

### capture-display

Capture the main display. Writes on this computer, needs the Screen Recording permission.

| Option | Value |
| --- | --- |
| `--out` | Optional path |

```sh
ferro-capture capture-display
```

### scroll-stitch

Join pictures of a scrolled page into one PNG. Headers that stay in place appear once. Writes on this computer.

| Option | Value |
| --- | --- |
| `--paths` | Required comma-separated image paths |
| `--direction` | Optional vertical, horizontal (default vertical) |
| `--out` | Optional output .png path |

```sh
ferro-capture scroll-stitch --paths a.png,b.png --out stitched.png --direction vertical
```

## Record

### record-start

Start a recording. Without `--duration`, it runs until `record-stop`. Records the screen, needs the Screen Recording permission.

| Option | Value |
| --- | --- |
| `--camera` | Optional bool (requires --allow-av) |
| `--codec` | Optional h264, hevc (default h264) |
| `--cursor` | Optional bool (default true) |
| `--display` | Optional display ID integer |
| `--duration` | Optional seconds for single-shot timed MP4 recording |
| `--fps` | Optional integer (default 60) |
| `--mic` | Optional bool (requires --allow-av) |
| `--out` | Optional output .mp4 path |
| `--region` | Optional x,y,w,h |
| `--system-audio` | Optional bool (default false) |
| `--window-id` | Optional window ID integer |

```sh
ferro-capture record-start --duration 5 --out /tmp/demo.mp4 --fps 60 --codec h264
ferro-capture record-start --region 0,0,1280,720 --cursor true
```

### record-status

Show whether a recording is running, and the state of the replay buffer. Reads only.

```sh
ferro-capture record-status
```

### record-stop

Stop the recording, save the MP4 and add it to the vault. Writes on this computer.

```sh
ferro-capture record-stop
```

### replay-save

Save the last seconds from the replay buffer as an MP4. Writes on this computer.

| Option | Value |
| --- | --- |
| `--codec` | Optional h264, hevc (default h264) |
| `--last-seconds` | Optional trailing seconds to export |
| `--out` | Optional output .mp4 path |

```sh
ferro-capture replay-save --last-seconds 30
```

### replay-ask-ai

Ask a question about the last seconds of video. Reads only.

| Option | Value |
| --- | --- |
| `--last-seconds` | Optional trailing seconds (default 30) |
| `--offline` | Optional bool (default true) |
| `--path` | Optional video path (uses latest vault video if omitted) |
| `--prompt` | Optional question about the clip |

```sh
ferro-capture replay-ask-ai --last-seconds 30 --offline true
```

### video-reframe

Work out a crop for another aspect ratio, or export the cropped MP4. Writes on this computer.

| Option | Value |
| --- | --- |
| `--aspect` | 9:16, 1:1, 4:5, 16:9 (default 9:16) |
| `--focus-x` | Optional focus X 0..1 (default 0.5) |
| `--focus-y` | Optional focus Y 0..1 (default 0.5) |
| `--height` | Source height (geometry mode) |
| `--out` | Optional output .mp4 path |
| `--path` | Optional input video path to export reframed MP4 |
| `--width` | Source width (geometry mode) |

```sh
ferro-capture video-reframe --width 1920 --height 1080 --aspect 9:16
ferro-capture video-reframe --path in.mp4 --out out.mp4 --aspect 9:16
```

### video-silence-trim

Find silent pauses and export a shorter copy. The original stays as it is. Writes on this computer.

| Option | Value |
| --- | --- |
| `--path` | Required input video path |
| `--min-silence-sec` | Optional minimum silence duration (default 0.6) |
| `--out` | Optional output .mp4 path |
| `--threshold-db` | Optional dBFS threshold (default -42) |

```sh
ferro-capture video-silence-trim --path in.mp4 --out out.mp4
```

### sop-generate

Write a step-by-step guide, a pull request walkthrough or a bug ticket in Markdown. Writes on this computer.

| Option | Value |
| --- | --- |
| `--app` | Optional app name (default FerroCapture) |
| `--assets-dir` | Optional keyframe output directory |
| `--format` | Optional sop, pr, bug-ticket (default sop) |
| `--notes` | Optional step notes or transcript text |
| `--out` | Optional Markdown output path |
| `--path` | Optional video path for keyframe extraction |

```sh
ferro-capture sop-generate --format sop --out guide.md
```

## Read and hide

### ocr-extract

Read the text in a picture, without a network connection. Reads only.

| Option | Value |
| --- | --- |
| `--path` | Required image path |

```sh
ferro-capture ocr-extract --path shot.png
```

### qr-decode

Read QR codes and barcodes in a picture, without a network connection. Reads only.

| Option | Value |
| --- | --- |
| `--path` | Required image path |

```sh
ferro-capture qr-decode --path code.png
```

### redact-scan-pii

Find and mask keys, tokens, email addresses and IPv4 addresses in text. Reads only.

| Option | Value |
| --- | --- |
| `--text` | Required string |

```sh
ferro-capture redact-scan-pii --text "token=<your-api-token>"
```

## Edit and compare

### studio-export

Export a picture with the studio frame, in another format or scale. Writes on this computer.

| Option | Value |
| --- | --- |
| `--path` | Required input image path |
| `--auto-redact` | Optional bool (default false) |
| `--format` | Optional png, png-optimized, webp, heic, jpeg, pdf (default png) |
| `--out` | Optional output file path |
| `--scale` | Optional 1, 2 (default 1) |

```sh
ferro-capture studio-export --path in.png --out out.png --format png --scale 2 --auto-redact true
```

### capture-annotate

Draw arrows, text, redactions and other marks on a picture. Writes on this computer.

| Option | Value |
| --- | --- |
| `--path` | Required input image path |
| `--annotations` | Optional JSON array of VectorAnnotation objects |
| `--format` | Optional png, png-optimized, webp, heic, jpeg, pdf (default png) |
| `--out` | Optional output file path |
| `--scale` | Optional 0.5..3.0 (default 1) |

```sh
ferro-capture capture-annotate --path in.png --format webp --out out.webp
```

### capture-assert-visual

Compare a picture or the display with a baseline, and report whether the difference is allowed. Writes on this computer.

| Option | Value |
| --- | --- |
| `--baseline` | Required baseline image path |
| `--heatmap-out` | Optional heatmap PNG output path |
| `--max-diff-percent` | Optional allowed diff percent (default 0.0) |
| `--path` | Optional candidate image path (captures display if omitted) |
| `--pixel-threshold` | Optional channel delta threshold 0..255 (default 12) |
| `--region` | Optional x,y,w,h when capturing live |

```sh
ferro-capture capture-assert-visual --baseline base.png --path cand.png
```

### capture-wait-for-change

Wait until part of the screen changes, or until it stops changing. Writes on this computer, needs the Screen Recording permission.

| Option | Value |
| --- | --- |
| `--display` | Optional display ID integer |
| `--heatmap-out` | Optional heatmap PNG path |
| `--interval-ms` | Optional poll interval milliseconds (default 250) |
| `--left` | Optional baseline image path (skips live capture) |
| `--region` | Optional x,y,w,h |
| `--right` | Optional candidate image path (skips live capture) |
| `--stable-ms` | Optional stabilization wait ms |
| `--threshold` | Optional diff percent threshold (default 0.5) |
| `--timeout-ms` | Optional max wait milliseconds (default 10000) |

```sh
ferro-capture capture-wait-for-change --threshold 1.0 --timeout-ms 5000
```

## Vault

### vault-search

Search the vault by file name, app, recognized text or tag. Reads only.

| Option | Value |
| --- | --- |
| `--provider` | Optional provider id |
| `--query` | Optional string |
| `--type` | Optional image, video, gif, ocr |

```sh
ferro-capture vault-search --query onedrive
```

### vault-semantic-search

Search by meaning, color or a similar picture. Reads only.

| Option | Value |
| --- | --- |
| `--query` | Required search query |
| `--image` | Optional query image path for visual similarity |
| `--limit` | Optional max hits (default 20) |

```sh
ferro-capture vault-semantic-search --query "timeout error"
```

### vault-get

Show one capture by its ID. Reads only.

| Option | Value |
| --- | --- |
| `--id` | Required entry id |

```sh
ferro-capture vault-get --id <id>
```

### vault-tag

Add tags to a capture. Writes on this computer.

| Option | Value |
| --- | --- |
| `--id` | Required entry id |
| `--tags` | Required comma-separated tags |

```sh
ferro-capture vault-tag --id <id> --tags docs,oauth
```

### vault-delete

Move a capture to the Trash and take it out of the index. Writes on this computer.

| Option | Value |
| --- | --- |
| `--id` | Required entry id |

```sh
ferro-capture vault-delete --id <id>
```

### vault-sessions

Group captures by app and time. Reads only.

```sh
ferro-capture vault-sessions
```

### vault-diff

Compare the text and details of two captures. Reads only.

| Option | Value |
| --- | --- |
| `--left` | Left entry id |
| `--right` | Right entry id |

```sh
ferro-capture vault-diff --left <id1> --right <id2>
```

### vault-dedupe

Find near-identical captures. It changes nothing unless you pass `--apply true`. Writes on this computer.

| Option | Value |
| --- | --- |
| `--apply` | Optional bool (default false; dry-run) |
| `--max-distance` | Optional Hamming distance threshold (default 6) |

```sh
ferro-capture vault-dedupe --max-distance 6
```

### vault-retention

Plan which old captures to remove. It changes nothing unless you pass `--apply true`. Writes on this computer.

| Option | Value |
| --- | --- |
| `--apply` | Optional bool (default false; dry-run) |
| `--max-age-days` | Optional max age in days (default 30) |
| `--max-total-bytes` | Optional vault size cap in bytes |
| `--protect-pinned-and-tagged` | Optional bool (default true) |
| `--uploaded-only` | Optional bool (default true) |
| `--use-trash` | Optional bool (default true) |

```sh
ferro-capture vault-retention --max-age-days 30
```

## Storage

### storage-list-providers

List the storage providers and the access each one asks for. Reads only.

```sh
ferro-capture storage-list-providers
```

### storage-upload

Upload a capture. It needs `--allow-upload`. Uploads.

| Option | Value |
| --- | --- |
| `--id` | Required entry id |
| `--provider` | Required provider id |

```sh
ferro-capture --allow-upload storage-upload --provider onedrive --id <id>
```

### storage-queue-status

Show uploads that are waiting, and recent receipts. Reads only.

```sh
ferro-capture storage-queue-status
```

### storage-retry-dlq

Try waiting uploads again. It needs `--allow-upload`. Uploads.

```sh
ferro-capture --allow-upload storage-retry-dlq
```

## Automation

### pipeline-list

List the saved pipelines. Reads only.

```sh
ferro-capture pipeline-list
```

### pipeline-run

Run a pipeline from start to end. Its upload step needs `--allow-upload`. Writes on this computer.

| Option | Value |
| --- | --- |
| `--id` | Required pipeline id |
| `--path` | Optional existing image path |
| `--provider` | Optional override provider id |

```sh
ferro-capture pipeline-run --id quick-ocr-clipboard
```

### ai-build-pipeline

Turn a plain description into pipeline steps. Reads only.

| Option | Value |
| --- | --- |
| `--prompt` | Plain-English workflow description |

```sh
ferro-capture ai-build-pipeline --prompt "capture window redact secrets upload OneDrive"
```

### ai-analyze

Make a bug report, a stack trace summary or a design check from text or a picture. Reads only.

| Option | Value |
| --- | --- |
| `--text` | Required text |
| `--app` | Optional app name |
| `--mode` | Bug-report, stacktrace-pack, design-xray |
| `--model` | Optional Ollama model (default qwen2.5vl) |
| `--offline` | Optional bool |
| `--path` | Optional image path for vision |

```sh
ferro-capture ai-analyze --mode stacktrace-pack --text "fatal error" --model qwen2.5vl
```

### hotkeys-list

List the 26 shortcuts and any conflicts. Reads only.

```sh
ferro-capture hotkeys-list
```

### hotkeys-set

Change one shortcut. Writes on this computer.

| Option | Value |
| --- | --- |
| `--action` | Required action id |
| `--shortcut` | Required combo |

```sh
ferro-capture hotkeys-set --action capture_region --shortcut ⇧⌘4
```

### hotkeys-preset

Switch all shortcuts to another set. Writes on this computer.

| Option | Value |
| --- | --- |
| `--preset` | Required preset id |

```sh
ferro-capture hotkeys-preset --preset cleanshot
```
