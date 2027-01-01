# Test what the screen shows

Compare a picture with a baseline, get the exact difference, and fail a test when it is too big.

## Compare two pictures

```sh
ferro-capture capture-assert-visual --baseline bench.png --path bench-after.png --pixel-threshold 40 --heatmap-out heat.png
```

These are the two pictures on the FerroCapture home page. One stack of washers is missing from the second. The heat map shows where:

![FerroCapture's heat map. Only the place of the missing washers is red](../../images/bench-heat.avif)

And this is the reply, shortened:

```json
{
  "ok": true,
  "command": "capture-assert-visual",
  "data": {
    "passed": false,
    "diffPercent": 1.197052001953125,
    "changedPixels": 18828,
    "totalPixels": 1572864,
    "maxDiffPercent": 0,
    "ocrAdded": [],
    "ocrRemoved": []
  }
}
```

`passed` is the result to test. `ok` says only that the comparison ran.

## Set what is allowed

- `--max-diff-percent` is how much of the picture may differ. The default is 0.
- `--pixel-threshold` is how much one pixel may differ, from 0 to 255. The default is 12. Raise it for compressed pictures.

## Use it in a script

```sh
ferro-capture capture-assert-visual --baseline base.png --path new.png --max-diff-percent 0.5 --json | grep -q '"passed":true'
```

The line succeeds when the pictures match closely enough, and fails when they do not.

## Wait until the screen settles

Wait for a change of at least 1%, for up to 5 seconds:

```sh
ferro-capture capture-wait-for-change --threshold 1.0 --timeout-ms 5000
```

Add `--stable-ms 500` to wait until the screen has been still for half a second.
