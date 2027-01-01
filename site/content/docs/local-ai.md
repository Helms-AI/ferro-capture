# Ask about a capture

Get a bug report, a stack trace summary or an answer, with a model on your own computer.

![The AI screen with a capture attached](../../images/app/ai.avif)

## Choose where it runs

| Choice | Needs | Picture leaves your computer |
| --- | --- | --- |
| Built-in helpers | Nothing | No |
| Ollama | Ollama and a model that can see | No |
| Claude Code or Codex | The program, signed in | Yes, to that service |

**Offline-only AI mode** is on at first. FerroCapture checks for private text before it sends a picture to Claude Code or Codex.

## From the terminal

```sh
ferro-capture ai-analyze --mode stacktrace-pack --text "fatal error: index out of range"
```

The modes are `bug-report`, `stacktrace-pack` and `design-xray`. Add a picture with `--path`, and choose an Ollama model with `--model`.

Ask about the last 30 seconds:

```sh
ferro-capture replay-ask-ai --last-seconds 30 --prompt "What went wrong?"
```

## It proposes, and you decide

In **Propose** mode, the model can suggest an edit or a pipeline. Nothing changes until you approve it. In **Read-Only** mode, it only answers.
