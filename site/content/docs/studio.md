# Edit a picture

Mark it, frame it and export it. You can change every mark later.

![The studio with a picture open. Tools are on the left, and the frame and export settings are on the right](../../images/app/studio.avif)

## Mark it

The tools on the left add arrows, numbered steps, rectangles, text, covered areas, a spotlight and a magnifier. Marks snap to the picture and to each other. Each one stays editable until you export.

## Frame it

The panel on the right sets the background, the space around the picture, the corners, the shadow and the shape. Turn off **Window frame chrome** to remove the title bar.

## Export it

| Format | Choose it for |
| --- | --- |
| PNG | Exact pixels |
| PNG, optimized | A smaller PNG with fewer colors |
| WebP, lossless | Exact pixels in a smaller file |
| HEIC | Small files for Apple devices |
| JPEG | Programs that accept nothing else |
| PDF | Documents and printing |

From the terminal:

```sh
ferro-capture studio-export --path in.png --out out.webp --format webp
```

Cover private text on the way out:

```sh
ferro-capture studio-export --path in.png --out safe.png --auto-redact true
```

## Add marks from a script

Give the marks as JSON. The kinds are `arrow`, `step_badge`, `rectangle`, `text`, `blur_redact`, `spotlight`, `crop`, `demo_sanitize` and `magnify_loupe`.

```sh
ferro-capture capture-annotate --help --json
```
