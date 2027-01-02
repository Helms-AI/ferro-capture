# Hide private text

Find keys, addresses and amounts in a picture or text, and cover them before you share it.

The check runs on your computer. Nothing is uploaded to find private text.

## What it finds

| Kind | Example |
| --- | --- |
| API keys | `sk-test-…`, `sk-live-…`, `sk-proj-…` |
| AWS access keys | `AKIA…` |
| GitHub tokens | `ghp_…`, `gho_…`, `ghu_…`, `ghs_…` |
| Access tokens | `Bearer …` |
| Email addresses | `ops@example.com` |
| IPv4 addresses | `10.0.4.17` |
| Amounts of money | `$12,450.00`, `EUR 300` |
| Internal host names | `db-02.corp`, `build.internal:8080` |
| Sender lines | `From: Sam` |
| US Social Security numbers | `219-09-9999` |
| Payment cards | 13 to 19 digits with a valid check digit |
| Phone numbers | `(555) 010-0199` |

The studio checks a picture for all of these. The `redact-scan-pii` command checks text for the first six kinds.

## Cover a picture

In the studio, select **Auto-Redact Secrets**. Look at the result before you share it. A pattern can miss text that is small, blurred or cut off.

From the terminal:

```sh
ferro-capture studio-export --path in.png --out safe.png --auto-redact true
```

## Check text

```sh
ferro-capture redact-scan-pii --text "Log in as ops@example.com with sk-test-4f9aQ2xLw81c"
```

The reply gives the kind and place of each find, and a copy of the text that is safe to share:

```json
{
  "ok": true,
  "schema_version": 1,
  "command": "redact-scan-pii",
  "data": {
    "findings": [
      { "kind": "email", "location": 10, "length": 15, "maskedPreview": "ops@••••" },
      { "kind": "api_key", "location": 31, "length": 20, "maskedPreview": "sk-t••••" }
    ],
    "redactedText": "Log in as [REDACTED:EMAIL] with [REDACTED:API_KEY]"
  }
}
```

## Keep windows out of recordings

Three rules are on by default. They keep windows with `.env` in the title, Slack and system notifications out of pictures, recordings, replay and GIFs. Change them in **Settings**, under **Capture and audio**.

On macOS, this works for windows that open during a recording too. A new `.env` window, or Slack when it starts during a recording, can show for about a second. Version 0.6.0 and earlier still show notifications in every capture, so turn on a Focus before you record with them.
