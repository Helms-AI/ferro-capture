# Find a capture

The vault keeps each capture on your disk, with its text, so you can search it.

![The vault with three captures](../../images/app/vault.avif)

Files are in `~/Pictures/FerroCapture`, next to a small SQLite index. Press Shift-Command-V to open the vault.

## Search

Search for a word in the picture, the file name, the app or a tag:

```sh
ferro-capture vault-search --query "timeout"
```

Search by meaning, or with a similar picture:

```sh
ferro-capture vault-semantic-search --query "timeout error"
ferro-capture vault-semantic-search --query "login" --image old-login.png
```

## Tag

Cleanup protects tagged and pinned captures.

```sh
ferro-capture vault-tag --id <id> --tags docs,login
```

## Remove duplicates

First look at what it finds. This changes nothing:

```sh
ferro-capture vault-dedupe
```

Then remove them:

```sh
ferro-capture vault-dedupe --apply true
```

## Clear old captures

This plans the removal of captures older than 30 days that you have already uploaded. It changes nothing until you add `--apply true`, and then it uses the Trash.

```sh
ferro-capture vault-retention --max-age-days 30
```
