# Send captures somewhere

Keep captures on your disk, or send them to storage you already have.

FerroCapture has no server, no account and no subscription. An upload goes from your computer straight to the provider you choose.

![The storage settings, with cloud services and your own servers](../../images/app/storage.avif)

## Providers

| Provider | Sign in with | Makes a link | Available |
| --- | --- | --- | --- |
| Folder on this computer | Nothing | No | Yes |
| Google Drive | Your browser | Yes | Yes |
| Google Photos | Your browser | No. Share from Google Photos | Yes |
| iCloud Drive or Photos | Nothing extra | Share sheet | macOS only |
| Nextcloud or WebDAV | Browser or app password | Yes | Yes |
| S3, R2, B2 or MinIO | Access key | Yes | Yes |
| Microsoft OneDrive | Your browser | Yes | Coming soon |
| Dropbox | Your browser | Yes | Coming soon |
| Box | Your browser | Yes | Coming soon |

Google Drive access covers only the files that FerroCapture makes. Google Photos access covers only adding pictures and reading those it added.

## Connect one

1. Open **Settings**, then **Storage Providers**.
2. Select **Sign In**, or **Configure** for Nextcloud and S3.
3. Select **Set Default** if new captures should go there.

Passwords, keys and tokens stay in the macOS Keychain, the Windows Credential Manager or the Linux Secret Service.

## Upload from the terminal

Uploads are off for commands until you allow them each time:

```sh
ferro-capture --allow-upload storage-upload --provider google-drive --id <id>
```

## When an upload fails

It waits in a queue on your computer. Look at the queue, then try again:

```sh
ferro-capture storage-queue-status
ferro-capture --allow-upload storage-retry-dlq
```

A file that already arrived is not sent twice.
