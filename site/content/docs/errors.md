# Errors

What each error means, and what to do next.

Each error reply has a code, a message and a hint. Many also name the command that helps:

```json
{
  "ok": false,
  "schema_version": 1,
  "error": {
    "code": "UNKNOWN_COMMAND",
    "message": "Unknown command",
    "hint": "Run ferro-capture help --json to list all commands.",
    "docs_command": "ferro-capture help --llms"
  }
}
```

## Codes

| Code | What to do |
| --- | --- |
| `PERMISSION_SCREEN_RECORDING_REQUIRED` | Turn on [Screen Recording](permissions#turn-on-screen-recording), then open the program again |
| `PERMISSION_MICROPHONE_REQUIRED`, `PERMISSION_CAMERA_REQUIRED`, `PERMISSION_SPEECH_RECOGNITION_REQUIRED` | Turn on that permission in System Settings |
| `POLICY_UPLOAD_DISABLED` | Add `--allow-upload` if you want this upload |
| `POLICY_AV_DISABLED` | Add `--allow-av` if you want the microphone or camera |
| `UNKNOWN_COMMAND` | Check the name in the [command list](commands) |
| `MISSING_ARGUMENT`, `INVALID_ARGUMENT` | Run the command with `--help --json` to see its options |
| `INVALID_ANNOTATION_KIND` | Use a kind from [Edit a picture](studio#add-marks-from-a-script) |
| `INVALID_DURATION`, `INVALID_RECORD_ARGS` | Check the length and the options of the recording |
| `UNKNOWN_SETTING_KEY`, `INVALID_SETTING_VALUE` | Check the name and value in [Settings](settings) |
| `NOT_FOUND` | Get the current ID with `vault-search` |
| `NOT_RECORDING` | Start a recording first |
| `CAPTURE_FAILED` | Check the permission, then check that the window or region is on a display |
| `VAULT_WRITE_FAILED`, `VAULT_DELETE_FAILED` | Check the free space and your access to `~/Pictures/FerroCapture` |

## Report a problem

Open an issue on [GitHub](https://github.com/Helms-AI/ferro-capture/issues). Include the error reply and the output of `ferro-capture status`.
