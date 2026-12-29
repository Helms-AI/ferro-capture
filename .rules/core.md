---
description: "Repository scope, host boundaries, and verification gates for Helms-AI/ferro-capture."
mode: always
priority: 70
---

# Repo Scope: `Helms-AI/ferro-capture` (Cross-Platform Screen & Media Capture)

- **Owns:** Pure-Ferro screen, window, and media capture core, `plugger.lock`-bound OS capture hosts (`hosts/`), plugin surfaces, and capture benchmarks/tests.
- **Excludes:** Do not add desktop UI automation (belongs in `Helms-AI/ferro-desktop`) or compiler internals directly here; hand off upstream needs to dedicated repo sessions.
- **Verification:** Run `ferro check --json`, `ferro test`, and `node .rules/sync.mjs --check` before committing or opening PRs.
