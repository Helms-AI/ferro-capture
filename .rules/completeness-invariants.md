---
description: "Completeness, OAuth, persistence, Swift 6 concurrency, and zero-locked ratchet invariants for Helms-AI/ferro-capture."
mode: always
priority: 65
---

# Completeness & Zero-Lock Ratchet Invariants

These invariants are permanently locked at **0 remaining gaps** by `bash scripts/ratchet-completeness.sh` and must not regress in any PR or release:

- **Zero stubs, mock cards, or seeded demo data:** Every screen action, Studio control, Vault operation, and Pipeline Builder step must execute real behavior. Never reintroduce hardcoded mock cards (such as `"Acme BioLabs Inc"`), fake `"Connected via PKCE"` account identities, or `seedAuditEntries` fallbacks when `audit.jsonl` is empty. Render honest empty states instead.
- **Zero fake placeholder OAuth client IDs:** Never commit placeholder OAuth client IDs or secrets into source code (`StorageProviders.swift` or sibling hosts). Inject public desktop OAuth credentials at build time into `Info.plist` via `FERRO_OAUTH_*` environment variables (or local untracked `.env.oauth.local`) and support optional Keychain-backed BYO overrides. Keep `docs/OAUTH_APP_REGISTRATION.md` accurate for provider console setup.
- **Full settings persistence & honest Login Item status:** Every Settings control must persist across restarts through `AppSettingsStore` (atomic JSON load/save in `FerroCoreBridge.swift`) and honor configured capture/video defaults (`defaultImageFormat`, `defaultRetinaScale`, `includeWindowShadow`, `autoCopyToClipboard`, `separateAudioTracks`, `proRes422`). Bind Launch at Login to `SMAppService.mainApp` and report actual registration errors honestly.
- **Swift 6.0 CI concurrency safety:** When hopping back to `@MainActor` from `Task.detached`, use `Task { @MainActor [weak self] in ... }`. Guard non-`Sendable` lazy boxes with `NSLock`, and keep metadata helpers `nonisolated` returning `Sendable` value structs so macOS 15 Swift 6.0 CI runners build and test cleanly with zero data-race errors.
- **Monotonic ratchet permanently locked at `0`:** `.ratchet/full-implementation.json` (`currentCeiling: 0`) and `scripts/ratchet-completeness.sh` enforce all 30 completeness checks. Never raise `currentCeiling`, weaken an existing check, or bypass `scripts/ratchet-ci.sh`. Run `bash scripts/ratchet-completeness.sh --verbose` and `sh scripts/verify-crossplatform-ci.sh` before committing.
- **CI runner shell compatibility:** Never assume `rg` (ripgrep) or bashisms are installed on CI runners. Use `grep -Erq` fallback for recursive regex checks in scripts (tested with `PATH="/usr/bin:/bin" bash scripts/ratchet-completeness.sh`), and keep `scripts/verify-crossplatform-ci.sh` POSIX `sh`-compatible because `plugin/vendor.json` invokes `sh ../scripts/verify-crossplatform-ci.sh`.
