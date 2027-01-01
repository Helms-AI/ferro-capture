# Coding agents

Give Claude Code, Codex, Cursor or Antigravity a way to see your screen, with limits you control.

All 45 commands are also MCP tools. The [command list](commands) shows each one.

![The agent settings, with safety switches and a log of every call](../../images/app/agents.avif)

## Connect with the plugin

```sh
claude plugin marketplace add Helms-AI/ferro-marketplace && claude plugin install ferro-capture@ferro
```

```sh
codex plugin marketplace add Helms-AI/ferro-marketplace && codex plugin add ferro-capture@ferro
```

## Connect any MCP client

[Install the tool](install), then add this server to the client's settings. Write the full path, because many clients do not read your shell's path.

```json
{
  "mcpServers": {
    "ferro-capture": {
      "type": "stdio",
      "command": "/Users/you/.local/bin/ferro-capture",
      "args": ["mcp"]
    }
  }
}
```

## Things to ask for

- "Capture the browser window and tell me why the button looks wrong."
- "Read the error in this screenshot and find it in the code."
- "Compare the page with `baseline.png` and stop if it changed."

## What an agent can and cannot do

| Protection | At first | Change it with |
| --- | --- | --- |
| Keys, tokens and email addresses are masked before a result goes back | On | `--no-auto-redact-pii` |
| Uploads | Off | `--allow-upload` |
| Microphone and camera | Off | `--allow-av` |
| The menu bar icon shows when an agent works | On | **Settings**, **Advanced & CLI/MCP** |

You set these when you start the tool, or in the app. A tool call cannot change them. Each call goes into a log, which the same settings page shows.

## Let an agent learn the tool

One call gives a short summary made for a model. Another gives everything as JSON:

```sh
ferro-capture help --llms
ferro-capture help --json
```
