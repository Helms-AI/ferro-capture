---
description: "Completeness, OAuth, persistence, Swift 6 concurrency, and zero-locked ratchet invariants for Helms-AI/ferro-capture."
mode: always
priority: 65
---

# Completeness & Zero-Lock Ratchet Invariants

These invariants are permanently locked at **0 remaining gaps** by `ferro-capture-dev check gaps` and must not regress in any PR or release:

- **Zero stubs, mock cards, or seeded demo data:** Every screen action, Studio control, Vault operation, and Pipeline Builder step must execute real behavior. Never reintroduce hardcoded mock cards (such as `"Acme BioLabs Inc"`), fake `"Connected via PKCE"` account identities, or `seedAuditEntries` fallbacks when `audit.jsonl` is empty. Render honest empty states instead.
- **Zero fake placeholder OAuth client IDs:** Never commit placeholder OAuth client IDs or secrets into source code (`StorageProviders.swift` or sibling hosts). Inject public desktop OAuth credentials at build time into `Info.plist` via `FERRO_OAUTH_*` environment variables (`ferro-kit` reads only the environment, so load a local untracked `.env.oauth.local` into the shell first) and support optional Keychain-backed BYO overrides. Keep `docs/OAUTH_APP_REGISTRATION.md` accurate for provider console setup.
- **Full settings persistence & honest Login Item status:** Every Settings control must persist across restarts through `AppSettingsStore` (atomic JSON load/save in `FerroCoreBridge.swift`) and honor configured capture/video defaults (`defaultImageFormat`, `defaultRetinaScale`, `includeWindowShadow`, `autoCopyToClipboard`, `separateAudioTracks`, `proRes422`). Bind Launch at Login to `SMAppService.mainApp` and report actual registration errors honestly.
- **Swift 6.0 CI concurrency safety:** When hopping back to `@MainActor` from `Task.detached`, use `Task { @MainActor [weak self] in ... }`. Guard non-`Sendable` lazy boxes with `NSLock`, and keep metadata helpers `nonisolated` returning `Sendable` value structs so macOS 15 Swift 6.0 CI runners build and test cleanly with zero data-race errors.
- **Monotonic ratchet permanently locked at `0`:** `.ratchet/full-implementation.json` (`currentCeiling: 0`) and `tools/dev/gaps.ferro` enforce every completeness check. Never raise `currentCeiling`, weaken an existing check, or bypass `check gaps` in CI. Run `ferro-capture-dev ci` before committing.
- **Use the tool that owns the task:**
  - `ferro-kit` builds, tests, versions, previews, packages and signs every program in `ferro.product.json`.
  - `ferro-ctl` starts and finishes work, updates pinned versions and releases. Releases start with `ferro-ctl release`, never by hand.
  - `ferro-capture-dev` (`tools/dev/*.ferro`) holds only the checks and tests that are specific to this repository.
- **No standalone scripts:** Add a repository task to `ferro-capture-dev`. The only shell files are the build steps that `ferro.product.json` names and the Linux package's own files. Commands run through `sh` on CI, so quote every value with `q()` and use only POSIX shell.
- **Every command on `PATH` has an install command:** It builds the program, compares it with the copy in `~/.local/bin`, and replaces that copy only if it changed. Never copy or link a program there by hand. For this repository: `mkdir -p .build && ferro build tools/dev -o .build/ferro-capture-dev && .build/ferro-capture-dev install`. After that, run `ferro-capture-dev install` again when `tools/dev` changes.
