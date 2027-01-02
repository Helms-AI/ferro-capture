# Record video

Record the screen, save what just happened, and shorten the result.

## Record

Press Shift-Command-5 for the screen, or Option-Command-5 for a region. Press Shift-Command-Space to pause. From the terminal, give the length in seconds:

```sh
ferro-capture record-start --duration 5 --out demo.mp4
```

Without a length, the recording runs until you stop it:

```sh
ferro-capture record-start --region 0,0,1280,720
ferro-capture record-stop
```

Commands record the picture only. Your voice and camera need the `--allow-av` option as well, so that a script cannot switch them on unnoticed:

```sh
ferro-capture --allow-av record-start --mic true --duration 10
```

## Save what just happened

Replay is off until you turn it on. Press the Replay card on the Capture screen, and the app keeps the last 60 seconds in memory. Press Shift-Command-R after something happens, and that minute becomes a video.

You can keep 30, 60 or 120 seconds. Turn replay off, and the app forgets what it kept.

```sh
ferro-capture replay-save --last-seconds 30
```

## Remove the silence

This finds pauses of 0.6 seconds or longer and writes a shorter copy. Your original stays the same.

```sh
ferro-capture video-silence-trim --path demo.mp4 --out short.mp4
```

## Change the shape

Make an upright version for a phone. The crop follows the point you choose, from 0 to 1 across and down.

```sh
ferro-capture video-reframe --path demo.mp4 --out tall.mp4 --aspect 9:16 --focus-x 0.5
```

The other shapes are `1:1`, `4:5` and `16:9`.

## Turn a video into instructions

```sh
ferro-capture sop-generate --path demo.mp4 --format sop --out guide.md
```

Use `--format pr` for a pull request walkthrough and `--format bug-ticket` for a bug report.

## Edit in the app

The video studio trims each part, changes its speed from half to four times, and edits captions in place. It can zoom in where you clicked, and you can move each zoom.
