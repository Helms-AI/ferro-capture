#!/usr/bin/env python3
"""FerroCapture Linux CLI & stdio JSON-RPC 2.0 MCP server (`schema_version: 1`).

Matches the macOS `ferro-capture` AI-native CLI/MCP contract:
- the shared front end checks every command and agent request first (`shared_front_end.py`)
- `help --json` (RFC 8259 command/workflow/capability catalog)
- `mcp` (stdio JSON-RPC 2.0)
- `mcp-policy.json` enforcement + PII-redacted `audit.jsonl`
- `--gui [file]` delegating directly to the GTK4 multi-view host
"""
from __future__ import annotations

import hashlib
import json
import os
import platform
import shutil
import subprocess
import sys
import uuid
from dataclasses import asdict, dataclass
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Iterable, Optional

HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))

import ferro_capture_gtk4 as gtk_host  # noqa: E402
import ferro_capture_state as state  # noqa: E402
import ferro_capture_v04 as v04  # noqa: E402
import hotkeys_and_tray as ht  # noqa: E402
import storage_providers as sp  # noqa: E402
from ferro_capture_identity import VERSION  # noqa: E402
from shared_front_end import CheckedCommand, SharedFrontEnd, default_program, read_checked_command  # noqa: E402



@dataclass(frozen=True)
class CommandSpec:
    command: str
    mcp_tool: str
    summary: str
    side_effects: str
    args_schema: dict[str, str]
    requires_policy: tuple[str, ...] = ()
    examples: tuple[str, ...] = ()

    def to_dict(self) -> dict[str, Any]:
        return {
            "command": self.command,
            "mcp_tool": self.mcp_tool,
            "summary": self.summary,
            "side_effects": self.side_effects,
            "args_schema": self.args_schema,
            "requires_policy": list(self.requires_policy),
            "requires_permission": [],
            "examples": list(self.examples),
        }


COMMAND_SPECS: tuple[CommandSpec, ...] = (
    CommandSpec("status", "capture_status", "Return runtime version, display backend, vault count, and policy flags.", "read_only", {"scope": "optional vault"}, (), ("ferro-capture status --json",)),
    CommandSpec("permissions", "capture_permissions", "Report available Linux capture/clipboard/OCR/keyring tools.", "read_only", {}, (), ("ferro-capture permissions --json",)),
    CommandSpec("list-displays", "capture_list_displays", "List active displays and resolutions.", "read_only", {}, (), ("ferro-capture list-displays --json",)),
    CommandSpec("list-windows", "capture_list_windows", "List visible X11 windows via xdotool.", "read_only", {"limit": "optional integer"}, (), ("ferro-capture list-windows --limit 15 --json",)),
    CommandSpec("capture-region", "capture_region", "Capture a screen region (x,y,w,h or interactive) to the local vault.", "local_write", {"region": "optional x,y,w,h", "out": "optional output path"}, (), ("ferro-capture capture-region --region 0,0,640,480 --json",)),
    CommandSpec("capture-window", "capture_window", "Capture a window by ID or active window.", "local_write", {"window_id": "optional window id", "out": "optional output path"}, (), ("ferro-capture capture-window --json",)),
    CommandSpec("capture-display", "capture_display", "Capture the full primary display to the local vault.", "local_write", {"out": "optional output path"}, (), ("ferro-capture capture-display --json",)),
    CommandSpec("capture-wait-for-change", "capture_wait_for_change", "Poll display captures until pixel diff exceeds threshold.", "local_write", {"threshold": "optional percent (default 0.5)", "timeout_ms": "optional integer (default 10000)"}, (), ("ferro-capture capture-wait-for-change --threshold 0.5 --json",)),
    CommandSpec("capture-assert-visual", "capture_assert_visual", "Compare two images pixel-by-pixel with optional heatmap.", "read_only", {"baseline": "required image path", "path": "required image path", "max_diff_percent": "optional float (default 1.0)", "pixel_threshold": "optional 0-255 (default 12)", "heatmap_out": "optional output png path"}, (), ("ferro-capture capture-assert-visual --baseline a.png --path b.png --json",)),
    CommandSpec("capture-annotate", "capture_annotate", "Apply JSON annotations/crop/shadow and export image.", "local_write", {"path": "required input image", "out": "optional output path", "annotations": "optional JSON array", "format": "optional PNG|JPEG|WEBP", "shadow": "optional bool"}, (), ("ferro-capture capture-annotate --path in.png --annotations '[]' --json",)),
    CommandSpec("record-start", "record_start", "Start X11/Wayland screen recording (video-only by default).", "av_capture", {"out": "optional output mp4 path", "region": "optional x,y,w,h", "fps": "optional integer (default 30)", "mic": "optional bool"}, ("allow_av (only when mic=true)",), ("ferro-capture record-start --out clip.mp4 --json",)),
    CommandSpec("record-stop", "record_stop", "Stop active screen recording and index it in the vault.", "local_write", {}, (), ("ferro-capture record-stop --json",)),
    CommandSpec("record-status", "record_status", "Report whether a recording session is active.", "read_only", {}, (), ("ferro-capture record-status --json",)),
    CommandSpec("replay-save", "replay_save", "Save rolling replay buffer to an MP4 in the local vault.", "local_write", {"last_seconds": "optional trailing seconds", "out": "optional output mp4 path"}, (), ("ferro-capture replay-save --last-seconds 30 --json",)),
    CommandSpec("replay-ask-ai", "replay_ask_ai", "Analyze trailing replay log/text with PII scrubbing.", "read_only", {"text": "optional log/OCR text", "prompt": "optional question", "offline": "optional bool"}, (), ("ferro-capture replay-ask-ai --text \"error\" --json",)),
    CommandSpec("scroll-stitch", "scroll_stitch", "Stitch sequential scrolling frames into a single PNG.", "local_write", {"paths": "required csv image paths", "out": "optional output png path", "direction": "optional vertical|horizontal"}, (), ("ferro-capture scroll-stitch --paths a.png,b.png --out stitched.png --json",)),
    CommandSpec("studio-export", "studio_export", "Export an image file with optional drop shadow/format conversion.", "local_write", {"path": "required input image", "out": "optional output path", "format": "optional PNG|JPEG|WEBP", "shadow": "optional bool"}, (), ("ferro-capture studio-export --path in.png --format WEBP --json",)),
    CommandSpec("video-silence-trim", "video_silence_trim", "Trim silent pauses from a video via ffmpeg silenceremove.", "local_write", {"path": "required input video", "out": "optional output mp4 path", "threshold_db": "optional dBFS (default -42)", "min_silence_sec": "optional seconds (default 0.6)"}, (), ("ferro-capture video-silence-trim --path in.mp4 --out out.mp4 --json",)),
    CommandSpec("video-reframe", "video_reframe", "Compute cursor-aware 9:16, 1:1, 4:5, or 16:9 reframe crop rect (and optional export).", "local_write", {"width": "optional source width", "height": "optional source height", "aspect": "optional 9:16|1:1|4:5|16:9", "path": "optional video path", "out": "optional output mp4 path", "focus_x": "optional 0..1", "focus_y": "optional 0..1"}, (), ("ferro-capture video-reframe --width 1920 --height 1080 --aspect 9:16 --json",)),
    CommandSpec("sop-generate", "sop_generate", "Generate PII-scrubbed SOP, PR walkthrough, or bug ticket Markdown.", "read_only", {"format": "optional sop|pr|bug", "app": "optional app name", "notes": "optional step notes", "path": "optional video path"}, (), ("ferro-capture sop-generate --format sop --notes \"step 1\" --json",)),
    CommandSpec("vault-sessions", "vault_sessions", "Group local vault captures into app-based Smart Sessions.", "read_only", {}, (), ("ferro-capture vault-sessions --json",)),
    CommandSpec("vault-diff", "vault_diff", "Compute OCR and metadata diff between two vault entries.", "read_only", {"left": "required left entry id", "right": "required right entry id"}, (), ("ferro-capture vault-diff --left vc-1 --right vc-2 --json",)),
    CommandSpec("vault-semantic-search", "vault_semantic_search", "Search vault index using SQLite FTS5 BM25 ranking.", "read_only", {"query": "required query text", "limit": "optional integer"}, (), ("ferro-capture vault-semantic-search --query oauth --json",)),
    CommandSpec("vault-dedupe", "vault_dedupe", "Find near-duplicate vault images using 64-bit dHash.", "read_only", {"max_distance": "optional hamming distance (default 6)"}, (), ("ferro-capture vault-dedupe --max-distance 6 --json",)),
    CommandSpec("vault-retention", "vault_retention", "Plan or execute vault retention cleanup (dry-run default).", "local_write", {"max_age_days": "optional int", "max_total_bytes": "optional int", "apply": "optional bool (default false; dry-run)", "uploaded_only": "optional bool (default true)", "protect_pinned_and_tagged": "optional bool (default from settings)"}, (), ("ferro-capture vault-retention --max-age-days 90 --json",)),
    CommandSpec("ai-build-pipeline", "ai_build_pipeline", "Build a conflict-free pipeline definition from plain English.", "read_only", {"prompt": "required workflow description"}, (), ("ferro-capture ai-build-pipeline --prompt \"capture window redact secrets\" --json",)),
    CommandSpec("ocr-extract", "ocr_extract", "Run offline Tesseract OCR on an image file.", "read_only", {"path": "required image path"}, (), ("ferro-capture ocr-extract --path shot.png --json",)),
    CommandSpec("qr-decode", "qr_decode", "Decode QR/barcodes offline using zbarimg.", "read_only", {"path": "required image path"}, (), ("ferro-capture qr-decode --path qr.png --json",)),
    CommandSpec("redact-scan-pii", "redact_scan_pii", "Scan and redact secrets, tokens, emails, and private IPs.", "read_only", {"text": "required text"}, (), ("ferro-capture redact-scan-pii --text \"...\" --json",)),
    CommandSpec("vault-search", "vault_search", "Search local vault entries by filename, OCR text, tag, or type.", "read_only", {"query": "optional string", "type": "optional image|video|gif|ocr", "provider": "optional provider id"}, (), ("ferro-capture vault-search --query error --json",)),
    CommandSpec("vault-get", "vault_get", "Fetch one capture by ID or a redacted brief by sources. MCP reads only the shared selection.", "read_only", {"id": "single capture ID when sources is omitted", "sources": "ordered array of id and revision pairs for a redacted brief"}, (), ("ferro-capture vault-get --id vc-123 --json",)),
    CommandSpec("vault-tag", "vault_tag", "Attach comma-separated tags to a vault entry.", "local_write", {"id": "required entry id", "tags": "required csv tags"}, (), ("ferro-capture vault-tag --id vc-123 --tags docs,bug --json",)),
    CommandSpec("vault-delete", "vault_delete", "Delete a vault entry (Trash or DB-only).", "local_write", {"id": "required entry id", "delete_file": "optional bool (default false)"}, (), ("ferro-capture vault-delete --id vc-123 --json",)),
    CommandSpec("storage-list-providers", "storage_list_providers", "List storage providers with Linux availability status.", "read_only", {}, (), ("ferro-capture storage-list-providers --json",)),
    CommandSpec("storage-upload", "storage_upload", "Upload a vault entry to a provider (gated by allow_upload policy).", "network_upload", {"id": "required entry id", "provider": "required provider id"}, ("allow_upload",), ("ferro-capture --allow-upload storage-upload --id vc-123 --provider local --json",)),
    CommandSpec("storage-queue-status", "storage_queue_status", "Inspect offline upload queue count.", "read_only", {}, (), ("ferro-capture storage-queue-status --json",)),
    CommandSpec("storage-retry-dlq", "storage_retry_dlq", "Retry queued offline uploads (gated by allow_upload policy).", "network_upload", {}, ("allow_upload",), ("ferro-capture --allow-upload storage-retry-dlq --json",)),
    CommandSpec("pipeline-list", "pipeline_list", "List persisted automation pipelines from pipelines.json.", "read_only", {}, (), ("ferro-capture pipeline-list --json",)),
    CommandSpec("pipeline-run", "pipeline_run", "Execute a persisted pipeline by ID.", "local_write", {"id": "required pipeline id", "path": "optional existing image path"}, (), ("ferro-capture pipeline-run --id quick-ocr-clipboard --json",)),
    CommandSpec("hotkeys-list", "hotkeys_list", "List all 26 global hotkey bindings and conflict status.", "read_only", {}, (), ("ferro-capture hotkeys-list --json",)),
    CommandSpec("hotkeys-set", "hotkeys_set", "Update and persist a hotkey binding in hotkeys.json.", "local_write", {"action": "required action id", "shortcut": "required combo"}, (), ("ferro-capture hotkeys-set --action capture_region --shortcut Ctrl+Shift+4 --json",)),
    CommandSpec("hotkeys-preset", "hotkeys_preset", "Switch hotkey preset (ferro|macos|cleanshot|sharex).", "local_write", {"preset": "required preset id"}, (), ("ferro-capture hotkeys-preset --preset cleanshot --json",)),
    CommandSpec("ai-analyze", "ai_analyze", "Analyze text via local Ollama or deterministic offline fallback.", "read_only", {"mode": "bug-report|stacktrace-pack|design-xray", "sources": "ordered array of id and revision pairs instead of text", "text": "text unless sources supplied", "model": "optional Ollama model", "offline": "optional bool"}, (), ("ferro-capture ai-analyze --mode stacktrace-pack --text \"...\" --json",)),
    CommandSpec("settings-get", "settings_get", "Read persisted application settings (all or a single key).", "read_only", {"key": "optional setting key"}, (), ("ferro-capture settings-get --json",)),
    CommandSpec("settings-set", "settings_set", "Update and persist a typed setting in settings.json.", "local_write", {"key": "required setting key", "value": "required setting value"}, (), ("ferro-capture settings-set --key quick_shelf_auto_dismiss_seconds --value 10 --json",)),
)

_SPEC_BY_CMD: dict[str, CommandSpec] = {s.command: s for s in COMMAND_SPECS}
_SPEC_BY_MCP: dict[str, CommandSpec] = {s.mcp_tool: s for s in COMMAND_SPECS}


def build_help_json() -> dict[str, Any]:
    caps = gtk_host.detect_linux_capabilities()
    arch = platform.machine()
    return {
        "schema_version": 1,
        "tool": "ferro-capture",
        "version": VERSION,
        "platform": f"linux-{arch}",
        "core_binary": "ferro-capture-core",
        "external_compiler": "ferro (read-only Helms-AI/ferro)",
        "capabilities": {
            "offline_ocr": caps.has_tesseract,
            "qr_decode": caps.has_zbarimg,
            "screen_recording": caps.has_wf_recorder or caps.has_ffmpeg or caps.has_xdg_portal,
            "clipboard_wayland": caps.has_wl_copy,
            "clipboard_x11": caps.has_xclip,
            "pii_scanner": True,
            "ollama_with_offline_fallback": True,
            "stdio_mcp": True,
            "universal_hotkeys": True,
            "gtk4_studio": True,
        },
        "workflows": [
            {
                "id": "capture-and-redact",
                "summary": "Capture display or region, extract offline text, and redact secrets.",
                "steps": ["capture-display", "ocr-extract", "redact-scan-pii"],
            },
            {
                "id": "record-and-save",
                "summary": "Record a video-only MP4 clip via x11grab or wf-recorder.",
                "steps": ["record-start --out clip.mp4", "record-status", "record-stop"],
            },
            {
                "id": "safe-upload-pipeline",
                "summary": "List Linux storage providers and upload with explicit opt-in.",
                "steps": ["storage-list-providers", "--allow-upload storage-upload"],
            },
        ],
        "commands": [s.to_dict() for s in COMMAND_SPECS],
    }


def _ok(command: str, data: Any) -> dict[str, Any]:
    return {"ok": True, "schema_version": 1, "command": command, "data": data}


def _err(
    command: str,
    code: str,
    message: str,
    hint: str,
    fix_command: Optional[str] = None,
) -> dict[str, Any]:
    return {
        "ok": False,
        "schema_version": 1,
        "command": command,
        "error": {
            "code": code,
            "message": message,
            "hint": hint,
            "fix_command": fix_command,
            "docs_command": "ferro-capture help --llms",
        },
    }


def _is_truthy(val: Optional[str]) -> bool:
    return (val or "").strip().lower() in ("true", "1", "yes", "on")


def _parse_region(raw: Optional[str]) -> Optional[gtk_host.CaptureRegion]:
    if not raw or not raw.strip():
        return None
    parts = [p.strip() for p in raw.split(",")]
    if len(parts) != 4:
        raise ValueError("region must be formatted as x,y,w,h")
    x, y, w, h = (int(p) for p in parts)
    if w <= 0 or h <= 0:
        raise ValueError("region width and height must be positive")
    return gtk_host.CaptureRegion(x, y, w, h)


class LinuxCliDispatcher:
    def __init__(
        self,
        state_dir: Optional[Path] = None,
        vault_dir: Optional[Path] = None,
        engine: Optional[gtk_host.WaylandCaptureEngine] = None,
    ) -> None:
        self.state_dir = state_dir if state_dir is not None else state.default_state_dir()
        self.settings_store = state.AppSettingsStore(self.state_dir / "settings.json")
        settings = self.settings_store.load()
        configured_vault = Path(settings.local_vault_path) if settings.local_vault_path else state.default_vault_dir()
        self.vault_dir = vault_dir if vault_dir is not None else configured_vault
        self.vault = state.LocalVaultStore(state_dir=self.state_dir, vault_dir=self.vault_dir)
        self.policy_store = state.McpPolicyStore(self.state_dir / "mcp-policy.json")
        self.audit = state.AuditLogStore(self.state_dir / "audit.jsonl")
        self.events = v04.CaptureEventBus(self.state_dir / "events.jsonl")
        self.fts = v04.VaultIndexFts5(self.state_dir / "vault_fts.sqlite")
        self.pipelines = state.PipelineStore(self.state_dir / "pipelines.json")
        self.hotkeys_path = self.state_dir / "hotkeys.json"
        self.pid_file = self.state_dir / "recording.pid.json"
        self.engine = engine if engine is not None else gtk_host.WaylandCaptureEngine(pid_file=self.pid_file)
        self.upload_router = sp.IdempotentUploadRouter(local_dir=self.vault_dir)
        self.editor_service = state.DefaultEditorService()
        self.clipboard = state.ClipboardService()

    def _normalize_command(self, raw_cmd: str) -> str:
        if raw_cmd in _SPEC_BY_CMD:
            return raw_cmd
        spec = _SPEC_BY_MCP.get(raw_cmd)
        if spec is not None:
            return spec.command
        return raw_cmd

    def _check_policy(
        self,
        cmd: str,
        args: dict[str, str],
        allow_upload: bool,
        allow_av: bool,
    ) -> Optional[dict[str, Any]]:
        policy = self.policy_store.load()
        if cmd in ("storage-upload", "storage-retry-dlq") and not (policy.allow_upload or allow_upload):
            return _err(
                cmd,
                "POLICY_UPLOAD_DISABLED",
                "Cloud uploads are disabled for CLI/MCP by host policy.",
                "Enable 'Allow MCP cloud uploads' in Settings -> CLI & MCP, or pass --allow-upload.",
                "ferro-capture storage-upload --help --json",
            )
        wants_av = cmd == "record-start" and (_is_truthy(args.get("mic")) or _is_truthy(args.get("camera")))
        if wants_av and not (policy.allow_av or allow_av):
            return _err(
                cmd,
                "POLICY_AV_DISABLED",
                "Microphone and camera capture are disabled for CLI/MCP by host policy.",
                "Enable 'Allow MCP mic & camera' in Settings -> CLI & MCP, or pass --allow-av.",
                "ferro-capture record-start --help --json",
            )
        return None

    def dispatch(
        self,
        command: str,
        args: dict[str, str],
        harness: str = "CLI",
        allow_upload: bool = False,
        allow_av: bool = False,
        redact_pii: bool = True,
    ) -> dict[str, Any]:
        cmd = self._normalize_command(command)
        denied = self._check_policy(cmd, args, allow_upload=allow_upload, allow_av=allow_av)
        if denied is not None:
            self.audit.append(harness, cmd, json.dumps(args)[:120], "denied", is_warning=True)
            return denied
        if harness == "MCP" and cmd in ("vault-tag", "vault-delete", "vault-retention", "vault-dedupe", "storage-upload"):
            self.audit.append(harness, cmd, "", "denied", is_warning=True)
            return _err(cmd, "REVIEW_REQUIRED", "This operation requires review.", "Open Vault to review and apply changes.")
        unsupported = self._unsupported_argument(cmd, args)
        if unsupported is not None:
            return unsupported

        try:
            result = self._execute(cmd, args, redact_pii, agent=harness == "MCP")
        except ValueError as exc:
            self.audit.append(harness, cmd, "", "error", is_warning=True)
            return _err(cmd, "INVALID_ARGUMENT", str(exc), "Check input and review the current Vault selection.")
        except Exception as exc:
            self.audit.append(harness, cmd, str(exc)[:120], "error", is_warning=True)
            return _err(cmd, "EXECUTION_ERROR", str(exc), "Verify tool availability with `ferro-capture permissions --json`.")

        target = args.get("id") or args.get("path") or args.get("provider") or args.get("mode") or ""
        self.audit.append(harness, cmd, target, "ok" if result.get("ok") else "error", is_warning=not result.get("ok"))
        return result

    def audit_refusal(self, harness: str, command: str, target: str) -> None:
        """Records a refusal made by the shared front end."""
        self.audit.append(harness, command, target, "denied", is_warning=True)

    @staticmethod
    def _unsupported_argument(cmd: str, args: dict[str, str]) -> Optional[dict[str, Any]]:
        """Names an argument that the shared definition accepts but Linux would ignore, which could do the wrong thing without a message."""
        spec = _SPEC_BY_CMD.get(cmd)
        if spec is None:
            return None
        for name, value in args.items():
            if name in spec.args_schema or (cmd == "record-start" and name == "camera" and value == "false"):
                continue
            supported = ", ".join(spec.args_schema) or "no arguments"
            return _err(cmd, "UNSUPPORTED_ARGUMENT", f"{cmd} does not support {name} on Linux yet.", f"Supported on Linux: {supported}.", f"ferro-capture {cmd} --help --json")
        return None

    def _new_capture_path(self, prefix: str, ext: str) -> Path:
        return state.capture_output_path(self.vault_dir, prefix, ext)

    def _execute(self, cmd: str, args: dict[str, str], redact_pii: bool = True, *, agent: bool = False) -> dict[str, Any]:
        caps = self.engine.capabilities()
        settings = self.settings_store.load()
        policy = self.policy_store.load()

        if cmd == "status" and args.get("scope") == "vault":
            shared = self.vault.granted()
            identity = hashlib.sha256(str(self.vault.index_path.resolve()).encode()).hexdigest()[:16]
            return _ok(cmd, {"vaultIdentity": identity, "access": "selection" if shared else "none", "sourceCount":len(shared)})

        if agent and (cmd.startswith("vault-") or cmd == "storage-upload" or (cmd == "ai-analyze" and "sources" in args)):
            shared = self.vault.granted()
            if not shared:
                return _err(cmd, "VAULT_ACCESS_REQUIRED", "No active Vault selection.", "Review a brief in Vault and enable MCP access.")
            # The grant covers the reviewed text only. Never expose paths, remote links or unrelated metadata.
            entries = [state.reviewed_entry(e) for e in shared]
            if cmd in ("vault-search", "vault-semantic-search"):
                q = args.get("query", "")
                kind = args.get("type","all").lower()
                limit = max(1, min(20, int(args.get("limit","20"))))
                hits = []
                for e in entries:
                    evidence = state.match_evidence(e, q)
                    if (q.strip() and not evidence) or kind not in ("all", e.kind):
                        continue
                    hits.append({"id":e.id, "revision":e.revision, "kind":e.kind, "created_at_iso":e.created_at_iso,
                                 "title":e.display_title or e.app_name or e.kind.title(), "excerpt":evidence or e.ocr_text[:160]})
                return _ok(cmd, {"count":len(hits), "entries" if cmd == "vault-search" else "hits":hits[:limit]})
            if cmd == "vault-sessions":
                return _ok(cmd, {"sessions":state.group_vault_sessions(entries)})
            if cmd == "vault-diff":
                chosen = {e.id:e for e in entries}
                left, right = args.get("left",""), args.get("right","")
                if left not in chosen or right not in chosen or left == right:
                    raise ValueError("Select two different shared captures.")
                return _ok(cmd, state.diff_vault_entries(chosen[left], chosen[right]))
            if cmd == "vault-get" and "sources" not in args:
                entries = [e for e in entries if e.id == args.get("id")]
                return _ok(cmd, asdict(state.vault_brief(entries)))
            if cmd not in ("vault-get", "ai-analyze"):
                raise ValueError("Unavailable in this selection.")
        elif cmd in ("vault-get", "ai-analyze") and "sources" in args:
            entries = self.vault.list_entries()

        if cmd in ("vault-get", "ai-analyze") and "sources" in args:
            scoped = state.resolve_sources(entries, json.loads(args["sources"]))
            brief = state.vault_brief(scoped)
            if cmd == "vault-get":
                return _ok(cmd, asdict(brief))
            args = {**args, "text":brief.markdown, "offline":"true"}

        if cmd == "status":
            return _ok(
                cmd,
                {
                    "version": VERSION,
                    "platform": f"linux-{platform.machine()}",
                    "session_type": caps.session_type,
                    "still_backend": caps.preferred_still_backend.value,
                    "video_backend": caps.preferred_video_backend.value,
                    "vault_dir": "" if agent else str(self.vault_dir),
                    "vault_count": len(self.vault.granted() if agent else self.vault.list_entries()),
                    "recording_active": self.engine.active_recording_pid is not None,
                    "recording_pid": self.engine.active_recording_pid,
                    "theme_id": settings.theme_id,
                    "policy": {
                        "auto_redact_pii": policy.auto_redact_pii,
                        "allow_upload": policy.allow_upload,
                        "allow_av": policy.allow_av,
                    },
                },
            )

        if cmd == "permissions":
            return _ok(
                cmd,
                {
                    "session_type": caps.session_type,
                    "display_env": caps.display_env,
                    "wayland_display": caps.wayland_display,
                    "tools": {
                        "grim": caps.has_grim,
                        "slurp": caps.has_slurp,
                        "wf_recorder": caps.has_wf_recorder,
                        "import": caps.has_import,
                        "ffmpeg": caps.has_ffmpeg,
                        "xdotool": caps.has_xdotool,
                        "xclip": caps.has_xclip,
                        "wl_copy": caps.has_wl_copy,
                        "xdg_portal": caps.has_xdg_portal,
                        "xdg_mime": caps.has_xdg_mime,
                        "tesseract": caps.has_tesseract,
                        "zbarimg": caps.has_zbarimg,
                        "secret_tool": caps.has_secret_tool,
                        "pillow": state.has_pillow(),
                    },
                    "install_hints": {
                        k: v
                        for k, v in {
                            "wf-recorder": "sudo apt install wf-recorder (Wayland video)" if not caps.has_wf_recorder else "",
                            "tesseract": "sudo apt install tesseract-ocr (offline OCR)" if not caps.has_tesseract else "",
                            "zbarimg": "sudo apt install zbar-tools (offline QR)" if not caps.has_zbarimg else "",
                            "secret-tool": "sudo apt install libsecret-tools (Keyring storage)" if not caps.has_secret_tool else "",
                        }.items()
                        if v
                    },
                },
            )

        if cmd == "list-displays":
            return _ok(cmd, {"displays": self.engine.list_displays()})

        if cmd == "list-windows":
            limit = int(args.get("limit", "25") or "25")
            return _ok(cmd, {"windows": self.engine.list_windows(limit=limit)})

        if cmd == "capture-display":
            out = Path(args["out"]) if args.get("out") else self._new_capture_path("display", settings.default_image_format.lower())
            art = self.engine.capture_display(out)
            entry = self.vault.add_file(art.file_path, kind="image", app_name="Display")
            self.fts.index_current(self.vault, entry)
            self.events.emit("capture.created", {"id": entry.id, "file_name": entry.file_name, "backend": art.backend.value})
            return _ok(cmd, {"id": entry.id, "file_path": str(art.file_path), "backend": art.backend.value, "byte_count": entry.byte_count})

        if cmd == "capture-region":
            region = _parse_region(args.get("region"))
            out = Path(args["out"]) if args.get("out") else self._new_capture_path("region", settings.default_image_format.lower())
            art = self.engine.capture_region(out, region=region, interactive_slurp=region is None and caps.has_slurp)
            entry = self.vault.add_file(art.file_path, kind="image", app_name="Region")
            self.fts.index_current(self.vault, entry)
            self.events.emit("capture.created", {"id": entry.id, "file_name": entry.file_name, "backend": art.backend.value})
            return _ok(cmd, {"id": entry.id, "file_path": str(art.file_path), "backend": art.backend.value, "byte_count": entry.byte_count})

        if cmd == "capture-window":
            out = Path(args["out"]) if args.get("out") else self._new_capture_path("window", settings.default_image_format.lower())
            art = self.engine.capture_window(out, window_id=args.get("window_id"))
            entry = self.vault.add_file(art.file_path, kind="image", app_name="Window")
            self.fts.index_current(self.vault, entry)
            self.events.emit("capture.created", {"id": entry.id, "file_name": entry.file_name, "backend": art.backend.value})
            return _ok(cmd, {"id": entry.id, "file_path": str(art.file_path), "backend": art.backend.value, "byte_count": entry.byte_count})

        if cmd == "record-start":
            region = _parse_region(args.get("region"))
            out = Path(args["out"]) if args.get("out") else self._new_capture_path("recording", "mp4")
            audio = _is_truthy(args.get("mic"))
            art = self.engine.start_video_recording(out, region=region, audio=audio, fps=int(args.get("fps", "30")))
            return _ok(cmd, {"file_path": str(art.file_path), "backend": art.backend.value, "pid": art.pid})

        if cmd == "record-stop":
            art = self.engine.stop_video_recording()
            if art is None:
                return _err(cmd, "NO_ACTIVE_RECORDING", "No active recording session found.", "Start one with `ferro-capture record-start --json`.")
            entry = self.vault.add_file(art.file_path, kind="video", app_name="Recording") if art.file_path.exists() else None
            if entry is not None:
                self.fts.index_current(self.vault, entry)
                self.events.emit("recording.finished", {"id": entry.id, "file_name": entry.file_name})
            return _ok(cmd, {"file_path": str(art.file_path), "pid": art.pid, "id": entry.id if entry else None})

        if cmd == "record-status":
            pid = self.engine.active_recording_pid
            return _ok(cmd, {"recording": pid is not None, "pid": pid})

        if cmd == "ocr-extract":
            raw_path = args.get("path", "")
            if not raw_path:
                return _err(cmd, "MISSING_ARG", "Missing required --path argument.", "Provide an image path.")
            text = self.engine.extract_text_offline(Path(raw_path))
            if policy.auto_redact_pii and redact_pii:
                scan = state.scan_pii(text)
                return _ok(cmd, {"text": scan.redacted_text, "pii_redacted": scan.finding_count})
            return _ok(cmd, {"text": text, "pii_redacted": 0})

        if cmd == "qr-decode":
            raw_path = args.get("path", "")
            if not raw_path:
                return _err(cmd, "MISSING_ARG", "Missing required --path argument.", "Provide an image path.")
            codes = self.engine.decode_qr_codes(Path(raw_path))
            return _ok(cmd, {"codes": codes})

        if cmd == "redact-scan-pii":
            text = args.get("text", "")
            scan = state.scan_pii(text)
            return _ok(cmd, {"redacted_text": scan.redacted_text, "finding_count": scan.finding_count, "categories": list(scan.categories)})

        if cmd == "vault-search":
            hits = self.vault.search(query=args.get("query", ""), media_type=args.get("type", "all"), provider=args.get("provider", ""))
            return _ok(cmd, {"count": len(hits), "entries": [e.__dict__ for e in hits]})

        if cmd == "vault-get":
            entry = self.vault.get(args.get("id", ""))
            if entry is None:
                return _err(cmd, "NOT_FOUND", f"Vault entry '{args.get('id', '')}' not found.", "Run `ferro-capture vault-search --json`.")
            return _ok(cmd, entry.__dict__)

        if cmd == "vault-tag":
            tags = [t.strip() for t in args.get("tags", "").split(",") if t.strip()]
            entry = self.vault.add_tags(args.get("id", ""), tags)
            if entry is None:
                return _err(cmd, "NOT_FOUND", f"Vault entry '{args.get('id', '')}' not found.", "Run `ferro-capture vault-search --json`.")
            return _ok(cmd, entry.__dict__)

        if cmd == "vault-delete":
            delete_file = _is_truthy(args.get("delete_file"))
            removed = self.vault.remove_entry(args.get("id", ""), delete_file=delete_file)
            if not removed:
                return _err(cmd, "NOT_FOUND", f"Vault entry '{args.get('id', '')}' not found.", "Run `ferro-capture vault-search --json`.")
            return _ok(cmd, {"deleted": True, "id": args.get("id", ""), "delete_file": delete_file})

        if cmd == "storage-list-providers":
            items = []
            for p in sp.ALL_PROVIDER_CONTRACTS:
                items.append(
                    {
                        "id": p.id,
                        "code": p.code,
                        "display_name": p.display_name,
                        "auth_kind": p.auth_kind.value,
                        "available_on_linux": p.available_on_linux,
                        "availability": sp.provider_availability(p.id),
                        "supports_share_link": p.supports_share_link,
                    }
                )
            return _ok(cmd, {"providers": items})

        if cmd == "storage-upload":
            entry_id = args.get("id", "")
            provider_id = args.get("provider", settings.default_provider_id)
            entry = self.vault.get(entry_id)
            if entry is None:
                return _err(cmd, "NOT_FOUND", f"Vault entry '{entry_id}' not found.", "Pass a valid entry ID from vault-search.")
            p = Path(entry.file_path)
            if not p.exists():
                return _err(cmd, "FILE_MISSING", f"File missing on disk: {p}", "Select an existing vault entry.")
            payload = p.read_bytes()
            env = sp.UploadEnvelope(
                correlation_id=f"upl-{uuid.uuid4().hex[:10]}",
                vault_entry_id=entry.id,
                provider_id=provider_id,
                file_name=p.name,
                sha256=entry.sha256,
                byte_count=len(payload),
            )
            receipt = self.upload_router.upload_file(env, payload)
            self.vault.set_remote_link(entry.id, provider_id, receipt.share_link)
            self.events.emit("upload.completed", {"id": entry.id, "provider": provider_id, "status": receipt.status.value})
            return _ok(cmd, {"status": receipt.status.value, "provider": provider_id, "remote_path": receipt.remote_path, "share_link": receipt.share_link})

        if cmd == "storage-queue-status":
            return _ok(cmd, {"pending_count": len(self.upload_router.dlq), "receipt_count": len(self.upload_router.receipts)})

        if cmd == "storage-retry-dlq":
            retried = 0
            return _ok(cmd, {"retried": retried, "remaining": len(self.upload_router.dlq)})

        if cmd == "pipeline-list":
            return _ok(cmd, {"pipelines": [p.__dict__ for p in self.pipelines.load()]})

        if cmd == "pipeline-run":
            pid = args.get("id", "")
            pipeline = self.pipelines.get(pid)
            if pipeline is None:
                return _err(cmd, "NOT_FOUND", f"Pipeline '{pid}' not found.", "Run `ferro-capture pipeline-list --json`.")
            logs: list[str] = []
            current_path = Path(args["path"]) if args.get("path") else None
            current_text = ""
            for step in pipeline.steps:
                if step == "capture_display":
                    art = self.engine.capture_display(self._new_capture_path("pipe", "png"))
                    current_path = art.file_path
                    logs.append(f"captured:{current_path.name}")
                elif step == "capture_region":
                    art = self.engine.capture_region(self._new_capture_path("pipe", "png"), interactive_slurp=caps.has_slurp)
                    current_path = art.file_path
                    logs.append(f"captured:{current_path.name}")
                elif step == "ocr_extract" and current_path is not None and caps.has_tesseract:
                    current_text = self.engine.extract_text_offline(current_path)
                    logs.append(f"ocr:{len(current_text)}chars")
                elif step == "redact_pii" and current_text:
                    current_text = state.scan_pii(current_text).redacted_text
                    logs.append("redacted")
                elif step == "save_vault" and current_path is not None:
                    self.vault.add_file(current_path, ocr_text=current_text)
                    logs.append("saved_vault")
                elif step == "copy_clipboard":
                    if current_text:
                        ok, msg = self.clipboard.copy_text(current_text)
                        logs.append(f"clipboard:{ok}:{msg}")
                    elif current_path is not None:
                        ok, msg = self.clipboard.copy_image(current_path)
                        logs.append(f"clipboard:{ok}:{msg}")
            return _ok(cmd, {"pipeline_id": pid, "steps_run": logs})

        if cmd == "hotkeys-list":
            reg = ht.load_hotkeys_registry(self.hotkeys_path)
            conflicts = [{"shortcut": c.shortcut, "actions": [a.value for a in c.actions]} for c in reg.detect_conflicts()]
            return _ok(
                cmd,
                {
                    "preset": reg.preset.value,
                    "conflicts": conflicts,
                    "bindings": [
                        {"action": b.action.value, "title": b.title, "category": b.category.value, "shortcut": b.display_string}
                        for b in reg.bindings
                    ],
                },
            )

        if cmd == "hotkeys-set":
            action_id = args.get("action", "")
            shortcut = args.get("shortcut", "")
            reg = ht.load_hotkeys_registry(self.hotkeys_path)
            target = next((a for a in ht.HotkeyAction if a.value == action_id), None)
            if target is None:
                return _err(cmd, "INVALID_ACTION", f"Unknown hotkey action '{action_id}'.", "List valid actions with `ferro-capture hotkeys-list --json`.")
            reg.update_binding(target, shortcut)
            ht.save_hotkeys_registry(reg, self.hotkeys_path)
            return _ok(cmd, {"action": target.value, "shortcut": reg.shortcut_for(target)})

        if cmd == "hotkeys-preset":
            preset_id = args.get("preset", "")
            preset = next((p for p in ht.HotkeyPreset if p.value == preset_id), None)
            if preset is None:
                return _err(cmd, "INVALID_PRESET", f"Unknown preset '{preset_id}'.", "Use ferro|macos|cleanshot|sharex.")
            reg = ht.load_hotkeys_registry(self.hotkeys_path)
            reg.apply_preset(preset)
            ht.save_hotkeys_registry(reg, self.hotkeys_path)
            return _ok(cmd, {"preset": preset.value})

        if cmd == "ai-analyze":
            mode = args.get("mode", "stacktrace-pack")
            text = args.get("text", "")
            offline = _is_truthy(args["offline"]) if "offline" in args else settings.ai_offline_only
            model = args.get("model", settings.ollama_model)
            res = state.analyze_text_ai(mode=mode, text=text, offline_only=offline, model=model, endpoint=settings.ollama_endpoint)
            return _ok(
                cmd,
                {
                    "mode": res.mode,
                    "backend": res.backend,
                    "summary": res.summary,
                    "redacted_input": res.redacted_input,
                    "pii_finding_count": res.pii_finding_count,
                    "proposals": list(res.proposals),
                },
            )

        if cmd == "studio-export":
            raw_path = args.get("path", "")
            if not raw_path:
                return _err(cmd, "MISSING_ARG", "Missing required --path argument.", "Provide an image path.")
            src = Path(raw_path)
            fmt = args.get("format", settings.default_image_format).upper()
            ext = "jpg" if fmt == "JPEG" else fmt.lower()
            out = Path(args["out"]) if args.get("out") else src.with_name(f"{src.stem}-edited.{ext}")
            doc = state.ImageDocument.from_file(src)
            doc.drop_shadow = _is_truthy(args.get("shadow"))
            saved = doc.export(out, image_format=fmt)
            return _ok(cmd, {"output_path": str(saved), "format": fmt, "byte_count": saved.stat().st_size})

        if cmd == "default-editor-status":
            return _ok(cmd, {"handlers": self.editor_service.query_status()})

        if cmd == "default-editor-set":
            ok, msg = self.editor_service.set_as_default_image_editor(exec_path=gtk_host.launcher_exec_path())
            return _ok(cmd, {"configured": ok, "message": msg}) if ok else _err(cmd, "XDG_MIME_FAILED", msg, "Ensure xdg-utils is installed.")

        if cmd == "replay-save":
            return _err(
                cmd,
                "NO_REPLAY_BUFFER",
                "No active rolling replay buffer is running in this process.",
                "Start recording with `ferro-capture record-start --json` or enable Replay inside the desktop app.",
                "ferro-capture record-start --help --json",
            )

        if cmd == "scroll-stitch":
            raw_paths = args.get("paths", "")
            parts = [Path(p.strip()) for p in raw_paths.split(",") if p.strip()]
            if not parts:
                return _err(cmd, "MISSING_ARG", "Missing required --paths argument.", "Provide comma-separated image paths.")
            out = Path(args["out"]) if args.get("out") else self._new_capture_path("stitched", "png")
            saved, w, h = state.stitch_images(parts, out, direction=args.get("direction", "vertical"))
            entry = self.vault.add_file(saved, kind="image", app_name="Scroll Stitch")
            return _ok(cmd, {"id": entry.id, "output_path": str(saved), "width": w, "height": h, "byte_count": entry.byte_count})

        if cmd == "video-silence-trim":
            raw_path = args.get("path", "")
            if not raw_path:
                return _err(cmd, "MISSING_ARG", "Missing required --path argument.", "Provide an input video path.")
            src = Path(raw_path)
            out = Path(args["out"]) if args.get("out") else src.with_name(f"{src.stem}-trimmed.mp4")
            thr = float(args.get("threshold_db", "-42") or "-42")
            min_s = float(args.get("min_silence_sec", "0.6") or "0.6")
            ok, msg = state.trim_video_silence(src, out, threshold_db=thr, min_silence_sec=min_s)
            if not ok:
                return _err(cmd, "TRIM_FAILED", msg, "Ensure ffmpeg is installed and input contains an audio track.")
            entry = self.vault.add_file(out, kind="video", app_name="Silence Trim")
            return _ok(cmd, {"id": entry.id, "output_path": str(out), "message": msg, "byte_count": entry.byte_count})

        if cmd == "video-reframe":
            aspect = args.get("aspect", "9:16")
            fx = float(args.get("focus_x", "0.5") or "0.5")
            fy = float(args.get("focus_y", "0.5") or "0.5")
            raw_path = args.get("path", "")
            if raw_path:
                src = Path(raw_path)
                meta = state.probe_video_metadata(src)
                w = meta.width or int(args.get("width", "1920") or "1920")
                h = meta.height or int(args.get("height", "1080") or "1080")
                crop = state.compute_reframe_crop(w, h, aspect=aspect, focus_x=fx, focus_y=fy)
                out = Path(args["out"]) if args.get("out") else src.with_name(f"{src.stem}-reframed.mp4")
                if shutil.which("ffmpeg") is None:
                    return _err(cmd, "FFMPEG_MISSING", "ffmpeg is required to export reframed video.", "Install ffmpeg.")
                vf = f"crop={crop['width']}:{crop['height']}:{crop['x']}:{crop['y']}"
                res = subprocess.run(["ffmpeg", "-y", "-i", str(src), "-vf", vf, "-c:v", "libx264", "-preset", "veryfast", "-pix_fmt", "yuv420p", str(out)], capture_output=True, text=True, check=False)
                if res.returncode != 0:
                    return _err(cmd, "REFRAME_FAILED", f"ffmpeg crop failed: {res.stderr.strip()[:200]}", "Verify input video.")
                entry = self.vault.add_file(out, kind="video", app_name="Reframe")
                return _ok(cmd, {"crop": crop, "aspect": aspect, "file_path": str(out), "id": entry.id, "byte_count": entry.byte_count})
            w = int(args.get("width", "1920") or "1920")
            h = int(args.get("height", "1080") or "1080")
            crop = state.compute_reframe_crop(w, h, aspect=aspect, focus_x=fx, focus_y=fy)
            return _ok(cmd, {"crop": crop, "aspect": aspect})

        if cmd == "vault-sessions":
            return _ok(cmd, {"sessions": state.group_vault_sessions(self.vault.list_entries())})

        if cmd == "vault-diff":
            left = self.vault.get(args.get("left", ""))
            right = self.vault.get(args.get("right", ""))
            if left is None or right is None:
                return _err(cmd, "NOT_FOUND", "Both --left and --right vault entry IDs must exist.", "Run `ferro-capture vault-search --json`.")
            return _ok(cmd, state.diff_vault_entries(left, right))

        if cmd == "ai-build-pipeline":
            prompt = args.get("prompt", "")
            if not prompt.strip():
                return _err(cmd, "MISSING_ARG", "Missing required --prompt argument.", "Describe the capture pipeline in plain English.")
            existing = {p.shortcut for p in self.pipelines.load() if p.shortcut}
            built = state.build_pipeline_from_prompt(prompt, existing_shortcuts=existing)
            return _ok(cmd, built.__dict__)

        if cmd == "settings-get":
            from dataclasses import asdict as _asdict

            data = _asdict(self.settings_store.load())
            raw_key = args.get("key", "").strip()
            if raw_key:
                resolved = state.resolve_setting_key(raw_key)
                if resolved is None:
                    return _err(cmd, "INVALID_KEY", f"Unknown setting key '{raw_key}'.", "Run `ferro-capture settings-get --json` to list keys.")
                return _ok(cmd, {"key": resolved, "value": data[resolved]})
            return _ok(cmd, data)

        if cmd == "settings-set":
            from dataclasses import asdict as _asdict

            raw_key = args.get("key", "").strip()
            if not raw_key:
                return _err(cmd, "MISSING_ARG", "Missing required --key argument.", "Provide a setting key.")
            resolved = state.resolve_setting_key(raw_key)
            if resolved is None:
                return _err(cmd, "INVALID_KEY", f"Unknown setting key '{raw_key}'.", "Run `ferro-capture settings-get --json` to list keys.")
            if "value" not in args:
                return _err(cmd, "MISSING_ARG", "Missing required --value argument.", "Provide a value to persist.")
            raw_val = args["value"]
            curr = self.settings_store.load()
            current_attr = getattr(curr, resolved)
            if resolved == "quick_shelf_auto_dismiss_seconds":
                setattr(curr, resolved, state.normalize_quick_shelf_auto_dismiss_seconds(int(raw_val)))
            elif isinstance(current_attr, bool):
                setattr(curr, resolved, _is_truthy(raw_val))
            elif isinstance(current_attr, int):
                setattr(curr, resolved, int(raw_val))
            elif resolved == "live_privacy_rules":
                parsed_rules = json.loads(raw_val)
                setattr(curr, resolved, state._parse_privacy_rules(parsed_rules))
            else:
                setattr(curr, resolved, raw_val)
            self.settings_store.save(curr)
            return _ok(cmd, _asdict(self.settings_store.load()))

        if cmd == "capture-wait-for-change":
            threshold = float(args.get("threshold", "0.5") or "0.5")
            timeout_sec = float(args.get("timeout_ms", "10000") or "10000") / 1000
            res = v04.wait_for_display_change(
                capture_fn=lambda p: self.engine.capture_display(p).file_path,
                work_dir=self.state_dir / "wait-for-change",
                threshold_percent=threshold,
                timeout_sec=timeout_sec,
            )
            return _ok(cmd, res)

        if cmd == "capture-assert-visual":
            base_s = args.get("baseline", "")
            cand_s = args.get("path", "")
            if not base_s or not cand_s:
                return _err(cmd, "MISSING_ARG", "Both --baseline and --path are required.", "Pass two image file paths.")
            max_diff = float(args.get("max_diff_percent", "1.0") or "1.0")
            hm = Path(args["heatmap_out"]) if args.get("heatmap_out") else None
            res = v04.compare_images_pixel_diff(Path(base_s), Path(cand_s), pixel_threshold=int(args.get("pixel_threshold", "12")), max_diff_percent=max_diff, heatmap_path=hm)
            return _ok(cmd, res)

        if cmd == "capture-annotate":
            raw_path = args.get("path", "")
            if not raw_path:
                return _err(cmd, "MISSING_ARG", "Missing required --path argument.", "Provide an input image path.")
            src = Path(raw_path)
            fmt = args.get("format", settings.default_image_format).upper()
            ext = "jpg" if fmt == "JPEG" else fmt.lower()
            out = Path(args["out"]) if args.get("out") else src.with_name(f"{src.stem}-annotated.{ext}")
            anns = json.loads(args.get("annotations", "[]") or "[]")
            saved = v04.annotate_image_file(src, out, anns, image_format=fmt, drop_shadow=_is_truthy(args.get("shadow")))
            entry = self.vault.add_file(saved, kind="image", app_name="Annotate")
            self.fts.index_current(self.vault, entry)
            self.events.emit("capture.created", {"id": entry.id, "file_name": entry.file_name})
            return _ok(cmd, {"id": entry.id, "output_path": str(saved), "byte_count": entry.byte_count})

        if cmd == "vault-semantic-search":
            q = args.get("query", "")
            limit = int(args.get("limit", "25") or "25")
            with self.vault.index_snapshot() as snapshot:
                self.fts.reconcile(snapshot)
                hits = self.fts.search(q, limit=limit)
            return _ok(cmd, {"query": q, "count": len(hits), "hits": hits})

        if cmd == "vault-dedupe":
            max_dist = int(args.get("max_distance", "6") or "6")
            with self.vault.index_snapshot() as snapshot:
                self.fts.reconcile(snapshot)
                clusters = self.fts.find_near_duplicates(max_distance=max_dist)
            return _ok(cmd, {"max_distance": max_dist, "cluster_count": len(clusters), "clusters": clusters})

        if cmd == "vault-retention":
            max_age = int(args.get("max_age_days", str(settings.retention_max_age_days)) or str(settings.retention_max_age_days))
            max_bytes = int(args["max_total_bytes"]) if args.get("max_total_bytes") else None
            dry_run = args.get("apply") != "true"
            policy = v04.RetentionPolicy(
                max_age_days=max_age,
                max_total_bytes=max_bytes,
                protect_pinned_and_tagged=_is_truthy(args["protect_pinned_and_tagged"]) if "protect_pinned_and_tagged" in args else settings.retention_protect_tagged,
                uploaded_only=args.get("uploaded_only") != "false",
            )
            plan = v04.plan_vault_retention(self.vault.list_entries(), policy=policy, vault_dir=self.vault.vault_dir)
            return _ok(cmd, v04.execute_vault_retention(plan, self.vault, dry_run=dry_run))

        if cmd == "replay-ask-ai":
            offline = _is_truthy(args["offline"]) if "offline" in args else settings.ai_offline_only
            res = v04.analyze_replay_ai(
                text=args.get("text", ""),
                prompt=args.get("prompt", "What just happened and why did it fail?"),
                offline_only=offline,
                model=settings.ollama_model,
                endpoint=settings.ollama_endpoint,
            )
            return _ok(cmd, res)

        if cmd == "sop-generate":
            video_p = Path(args["path"]) if args.get("path") else None
            doc = v04.generate_workflow_document(
                fmt=args.get("format", "sop"),
                app_name=args.get("app", "FerroCapture"),
                notes=args.get("notes", ""),
                video_path=video_p,
            )
            return _ok(cmd, doc)

        return _err(cmd, "UNKNOWN_COMMAND", f"Unknown command '{cmd}'.", "Run `ferro-capture help --json` to list available commands.")


class LinuxMcpServer:
    """Thin stdio JSON-RPC 2.0 MCP server delegating `tools/call` to `LinuxCliDispatcher`."""

    def __init__(self, dispatcher: LinuxCliDispatcher, allow_upload: bool = False, allow_av: bool = False, redact_pii: bool = True) -> None:
        self._dispatcher = dispatcher
        self._allow_upload = allow_upload
        self._allow_av = allow_av
        self._redact_pii = redact_pii

    def run_loop(self, lines: Iterable[str]) -> None:
        """Reads lines from the shared relay (cli/mcp.ferro), never from the agent."""
        for raw_line in lines:
            line = raw_line.strip()
            if not line:
                continue
            resp = self.handle_checked_line(line)
            if resp is not None:
                sys.stdout.write(resp + "\n")
                sys.stdout.flush()

    def handle_checked_line(self, line: str) -> Optional[str]:
        """`=reply` to print, `!command TAB target TAB reply` for a refusal to audit and print, or a checked request to run."""
        if line.startswith("="):
            return line[1:]
        if not line.startswith("!"):
            return self.handle_line(line)
        fields = line[1:].split("\t", 2)
        if len(fields) != 3:
            return self._error(None, -32603, "Internal error: malformed relay line")
        self._dispatcher.audit_refusal("MCP", fields[0], fields[1])
        return fields[2]

    def handle_line(self, line: str) -> Optional[str]:
        try:
            req = json.loads(line)
        except json.JSONDecodeError:
            return self._error(None, -32700, "Parse error")
        if not isinstance(req, dict) or "method" not in req:
            return self._error(req.get("id") if isinstance(req, dict) else None, -32600, "Invalid Request")
        method = str(req["method"])
        if "id" not in req or req["id"] is None:
            return None
        req_id = req["id"]

        if method == "initialize":
            return self._result(
                req_id,
                {
                    "protocolVersion": "2024-11-05",
                    "serverInfo": {"name": "ferro-capture", "version": VERSION},
                    "capabilities": {"tools": {}},
                },
            )
        if method == "ping":
            return self._result(req_id, {})
        if method == "tools/list":
            tools = []
            for spec in COMMAND_SPECS:
                props: dict[str, object] = {k: {"type": "string", "description": v} for k, v in spec.args_schema.items()}
                if "sources" in props:
                    props["sources"] = {"type":"array", "minItems":1, "maxItems":20, "items":{
                        "type":"object", "required":["id","revision"], "properties":{"id":{"type":"string"},"revision":{"type":"integer"}}}}
                tools.append(
                    {
                        "name": spec.mcp_tool,
                        "description": f"{spec.summary} [side_effects={spec.side_effects}]",
                        "inputSchema": {"type": "object", "properties": props},
                    }
                )
            return self._result(req_id, {"tools": tools})
        if method == "tools/call":
            params = req.get("params")
            if not isinstance(params, dict) or not isinstance(params.get("name"), str):
                return self._error(req_id, -32602, "Invalid params: missing tool name")
            tool_name = params["name"]
            raw_args = params.get("arguments") or {}
            str_args: dict[str, str] = {}
            if isinstance(raw_args, dict):
                for k, v in raw_args.items():
                    if k == "sources" and not isinstance(v, str):  # The shared relay sends checked JSON text.
                        str_args["sources"] = json.dumps(v)
                    elif isinstance(v, bool):
                        str_args[str(k)] = "true" if v else "false"
                    else:
                        str_args[str(k)] = str(v)
            envelope = self._dispatcher.dispatch(tool_name, str_args, "MCP", self._allow_upload, self._allow_av, self._redact_pii)
            return self._result(
                req_id,
                {
                    "isError": not bool(envelope.get("ok")),
                    "content": [{"type": "text", "text": json.dumps(envelope)}],
                },
            )
        return self._error(req_id, -32601, f"Method not found: {method}")

    @staticmethod
    def _result(req_id: Any, result: dict[str, Any]) -> str:
        return json.dumps({"jsonrpc": "2.0", "id": req_id, "result": result})

    @staticmethod
    def _error(req_id: Any, code: int, message: str) -> str:
        return json.dumps({"jsonrpc": "2.0", "id": req_id, "error": {"code": code, "message": message}})


# Open the app or change the desktop, so they are not part of the shared command definition.
_DESKTOP_COMMANDS = ("default-editor-status", "default-editor-set")


def _open_app(path: Optional[Path]) -> int:
    core = Path(__file__).resolve().parents[2] / ".build" / gtk_host.DEFAULT_CORE_BINARY_NAME
    return gtk_host.run_gtk4_app(core_binary=core if core.exists() else None, open_path=path)


def _fail(code: str, message: str, hint: str) -> int:
    print(json.dumps(_err("ferro-capture", code, message, hint)))
    return 1


def _dispatcher_for(folder: str) -> LinuxCliDispatcher:
    """A folder named with --vault-root holds both the state and the captures."""
    return LinuxCliDispatcher(Path(folder), Path(folder)) if folder else LinuxCliDispatcher()


def _serve_agents(front: SharedFrontEnd, tokens: list[str], folder: str) -> int:
    server = LinuxMcpServer(
        _dispatcher_for(folder),
        allow_upload="--allow-upload" in tokens,
        allow_av="--allow-av" in tokens,
        redact_pii="--no-auto-redact-pii" not in tokens,
    )
    relay = front.start_relay(["--state-dir", folder or str(state.default_state_dir()), *tokens])
    assert relay.stdout is not None
    server.run_loop(relay.stdout)
    return relay.wait()


def _run_checked(checked: CheckedCommand) -> int:
    if checked.reply is not None:
        if checked.refused_command:
            _dispatcher_for(checked.state_dir).audit_refusal("CLI", checked.refused_command, checked.refused_target)
        print(checked.reply)
        return checked.exit_code
    if checked.command == "help":  # Describes what this machine can do, so the platform answers it.
        print(json.dumps(build_help_json()))
        return 0
    envelope = _dispatcher_for(checked.state_dir).dispatch(
        checked.command, checked.arguments or {}, "CLI", checked.allow_upload, checked.allow_av, checked.redact_pii
    )
    print(json.dumps(envelope))
    return 0 if envelope.get("ok") else 1


def main(argv: Optional[list[str]] = None, program: Optional[Path] = None) -> int:
    tokens = list(sys.argv[1:] if argv is None else argv)
    if not tokens or tokens[0] == "--gui":
        return _open_app(Path(tokens[1]) if len(tokens) > 1 else None)
    if tokens[0] in ("--version", "-V", "version"):
        print(f"ferro-capture {VERSION} (linux-{platform.machine()})")
        return 0
    if len(tokens) == 1 and tokens[0] not in _SPEC_BY_CMD and Path(tokens[0]).is_file():
        return _open_app(Path(tokens[0]))
    if tokens[0] in _DESKTOP_COMMANDS:
        envelope = LinuxCliDispatcher().dispatch(tokens[0], {})
        print(json.dumps(envelope))
        return 0 if envelope.get("ok") else 1

    # There is no way around the front end: without it, nothing else runs.
    front = SharedFrontEnd(program if program is not None else default_program())
    if not front.is_installed:
        return _fail("RUNTIME_MISSING", "The shared ferro-capture program is missing.", "Reinstall the plugin, or run ferro-kit build --platform linux-x86_64.")
    home = str(Path.home())
    if "mcp" in tokens:
        # "mcp" may also be a value, such as `vault-search --query mcp`, so the front end decides.
        code, route = front.run(["route", home, *tokens])
        if code != 0:
            return _fail("INVALID_ARGUMENT", "--vault-root needs one folder.", "Example: --vault-root ~/captures")
        if route.startswith("mcp "):
            return _serve_agents(front, tokens, route[4:].rstrip("\n"))
    _, plan = front.run(["plan", str(state.default_state_dir()), home, *tokens])
    checked = read_checked_command(plan)
    if checked is None:
        return _fail("INVALID_CHECKED_COMMAND", "The checked command could not be read.", "Reinstall the plugin so that both programs have the same version.")
    return _run_checked(checked)


if __name__ == "__main__":
    raise SystemExit(main())
