# Take pictures

Capture a region, a window, a display or a page that scrolls.

![The Capture screen in the macOS app](../../images/app/capture.avif)

## Choose what to capture

| Mode | Shortcut on macOS | Use it for |
| --- | --- | --- |
| Region | Shift-Command-4 | Any rectangle. The magnifier shows 8 times the size, with the position and color |
| Window | Shift-Command-W | One window, with or without its shadow |
| Display | Shift-Command-3 | The whole screen |
| Scrolling page | Shift-Command-S | A page longer than the screen |
| Last region again | Shift-Command-L | The same place, a moment later |
| Timer | Shift-Command-T | Menus and other things that close when you click |

You can [change every shortcut](shortcuts).

## From the terminal

Capture a rectangle:

```sh
ferro-capture capture-region --region 100,100,640,480
```

Capture one window. List the windows first to get the ID:

```sh
ferro-capture list-windows --limit 15
ferro-capture capture-window --window-id 42
```

## Join a long page

If you already have pictures of each part, join them from top to bottom. A header that stays in place appears once.

```sh
ferro-capture scroll-stitch --paths a.png,b.png --out page.png --direction vertical
```

## Measure and pick colors

Press Shift-Command-P for the ruler and the color picker. It copies a color as HEX, RGB, HSL or OKLCH.

## Keep a picture on top

Press Option-Command-P to pin what is on the clipboard. The pin floats above your other windows.

## Where pictures go

Each capture goes to three places by default: your clipboard, the [vault](vault) and the [studio](studio). [Settings](settings) lets you turn off each one.
