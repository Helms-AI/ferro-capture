# Your first capture

Take a picture from the terminal, read its text, and find it again.

These steps use the command-line tool on macOS. [Install it](install) first.

## 1. Check the permissions

```sh
ferro-capture permissions
```

If Screen Recording is missing, macOS asks for it at your first capture. See [Permissions](permissions).

## 2. Take a picture

This saves the top left part of your screen. The numbers are the left edge, the top edge, the width and the height.

```sh
ferro-capture capture-region --region 0,0,800,500 --out first.png
```

The reply names the file and its ID in your [vault](vault).

## 3. Read the text in it

Text recognition runs on your computer.

```sh
ferro-capture ocr-extract --path first.png
```

## 4. Find it again

The vault searches the recognized text as well as the file name.

```sh
ferro-capture vault-search --query "a word from the picture"
```

## In the desktop app

Press Shift-Command-4 and drag across the part you want. A magnifier follows the edge, so you can place it on the exact pixel. The picture goes to your clipboard and opens in the [studio](studio).

![The Capture screen, with nine ways to capture](../../images/app/capture.avif)
