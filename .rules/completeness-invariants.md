---
description: "Completeness, OAuth, persistence, Swift 6 concurrency, and zero-locked ratchet invariants for Helms-AI/ferro-capture."
mode: always
priority: 65
---

# Completeness & Zero-Lock Ratchet Invariants

These invariants are permanently locked at **0 remaining gaps** by `ferro-capture-dev check gaps` and must not regress in any PR or release:

- **Zero stubs, mock cards, or seeded demo data:** Every screen action, Studio control, Vault operation, and Pipeline Builder step must execute real behavior. Never reintroduce hardcoded mock cards (such as `"Acme BioLabs Inc"`), fake `"Connected via PKCE"` account identities, or `seedAuditEntries` fallbacks when `audit.jsonl` is empty. Render honest empty states instead.
- **Zero fake placeholder OAuth client IDs:** Never commit placeholder OAuth client IDs or secrets into source code (`StorageProviders.swift` or sibling hosts). Inject public desktop OAuth credentials at build time into `Info.plist` via `FERRO_OAUTH_*` environment variables (or local untracked `.env.oauth.local`) and support optional Keychain-backed BYO overrides. Keep `docs/OAUTH_APP_REGISTRATION.md` accurate for provider console setup.
- **Full settings persistence & honest Login Item status:** Every Settings control must persist across restarts through `AppSettingsStore` (atomic JSON load/save in `FerroCoreBridge.swift`) and honor configured capture/video defaults (`defaultImageFormat`, `defaultRetinaScale`, `includeWindowShadow`, `autoCopyToClipboard`, `separateAudioTracks`, `proRes422`). Bind Launch at Login to `SMAppService.mainApp` and report actual registration errors honestly.
- **Swift 6.0 CI concurrency safety:** When hopping back to `@MainActor` from `Task.detached`, use `Task { @MainActor [weak self] in ... }`. Guard non-`Sendable` lazy boxes with `NSLock`, and keep metadata helpers `nonisolated` returning `Sendable` value structs so macOS 15 Swift 6.0 CI runners build and test cleanly with zero data-race errors.
- **Monotonic ratchet permanently locked at `0`:** `.ratchet/full-implementation.json` (`currentCeiling: 0`) and `tools/dev/gaps.ferro` enforce all 46 completeness checks. Never raise `currentCeiling`, weaken an existing check, or bypass `check gaps` in CI. Run `ferro-capture-dev ci` before committing.
- **One developer CLI, no scripts:** Every build, test, check, packaging and release task is a `ferro-capture-dev` command in `tools/dev/*.ferro`. Never add standalone scripts. Build it with `mkdir -p .build && ferro build tools/dev -o .build/ferro-capture-dev`. Commands run through `sh` on CI, so quote every value with `q()` and use only POSIX shell.
