#!/usr/bin/env python3
"""Pure-Python state stores, OS services, image editor, and video helpers for FerroCapture Linux.

Zero GTK/GUI dependency — 100% unit-testable headless on both macOS and Linux.
"""
from __future__ import annotations

import fcntl
import hashlib
import json
import os
import re
import shutil
import sqlite3
import subprocess
import urllib.error
import urllib.request
import uuid
from contextlib import closing, contextmanager
from dataclasses import asdict, dataclass, field, replace
from datetime import datetime, timedelta, timezone
from pathlib import Path
from tempfile import NamedTemporaryFile
from threading import Lock
from typing import Any, Callable, Iterator, Optional, TypedDict
from urllib.parse import quote

from ferro_capture_identity import DATA_FOLDER, IS_PREVIEW


RunFn = Callable[..., subprocess.CompletedProcess[str]]
WhichFn = Callable[[str], Optional[str]]

IMAGE_MIME_TYPES: tuple[str, ...] = (
    "image/png",
    "image/jpeg",
    "image/webp",
    "image/gif",
    "image/tiff",
    "image/bmp",
    "image/heic",
)

VIDEO_MIME_TYPES: tuple[str, ...] = (
    "video/mp4",
    "video/quicktime",
    "video/webm",
    "video/x-matroska",
)

ALL_DESKTOP_MIME_TYPES: tuple[str, ...] = IMAGE_MIME_TYPES + VIDEO_MIME_TYPES

IMAGE_EXTENSIONS: frozenset[str] = frozenset({".png", ".jpg", ".jpeg", ".webp", ".gif", ".tiff", ".tif", ".bmp", ".heic"})
VIDEO_EXTENSIONS: frozenset[str] = frozenset({".mp4", ".mov", ".webm", ".mkv", ".avi", ".m4v"})

DESKTOP_ENTRY_NAME = "ferro-capture.desktop"


def default_state_dir() -> Path:
    xdg = os.environ.get("XDG_CONFIG_HOME", "").strip()
    base = Path(xdg) if xdg else (Path.home() / ".config")
    return base / (DATA_FOLDER if IS_PREVIEW else "ferro-capture")


def default_vault_dir() -> Path:
    return Path.home() / "Pictures" / DATA_FOLDER


def default_applications_dir() -> Path:
    xdg = os.environ.get("XDG_DATA_HOME", "").strip()
    base = Path(xdg) if xdg else (Path.home() / ".local" / "share")
    return base / "applications"


def _atomic_write_json(path: Path, data: Any) -> None:
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    payload = json.dumps(data, indent=2, sort_keys=True) + "\n"
    with NamedTemporaryFile(mode="w", encoding="utf-8", dir=path.parent, delete=False) as temp:
        tmp = Path(temp.name)
        try:
            temp.write(payload)
            temp.flush()
            os.replace(tmp, path)
        finally:
            tmp.unlink(missing_ok=True)


def _now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


def _clock_local() -> str:
    return datetime.now().strftime("%H:%M:%S")


def format_bytes(size: int) -> str:
    if size < 1024:
        return f"{size} B"
    if size < 1024 * 1024:
        return f"{size / 1024.0:.1f} KB"
    if size < 1024 * 1024 * 1024:
        return f"{size / (1024.0 * 1024.0):.1f} MB"
    return f"{size / (1024.0 * 1024.0 * 1024.0):.2f} GB"


# --- Quick Shelf Policy & Live Privacy Rules ---

ALLOWED_QUICK_SHELF_AUTO_DISMISS_SECONDS: tuple[int, ...] = (3, 5, 6, 10, 15, 30, 0)
DEFAULT_QUICK_SHELF_AUTO_DISMISS_SECONDS = 6


def normalize_quick_shelf_auto_dismiss_seconds(value: int) -> int:
    try:
        ival = int(value)
    except (TypeError, ValueError):
        return DEFAULT_QUICK_SHELF_AUTO_DISMISS_SECONDS
    return ival if ival in ALLOWED_QUICK_SHELF_AUTO_DISMISS_SECONDS else DEFAULT_QUICK_SHELF_AUTO_DISMISS_SECONDS


@dataclass
class LivePrivacyRule:
    id: str
    label: str
    match_pattern: str
    enabled: bool = True


def default_live_privacy_rules() -> list[LivePrivacyRule]:
    return [
        LivePrivacyRule(id="env-secrets", label=".env & API key buffers", match_pattern=".env", enabled=True),
        LivePrivacyRule(id="slack-dms", label="Slack DM windows & toasts", match_pattern="slack", enabled=True),
        LivePrivacyRule(id="os-toasts", label="Incoming OS notification banners", match_pattern="notification", enabled=True),
    ]


def should_mask_window(
    title: str,
    owner_name: str,
    rules: list[LivePrivacyRule],
) -> Optional[LivePrivacyRule]:
    haystack = f"{owner_name} {title}".lower()
    for rule in rules:
        if rule.enabled and rule.match_pattern.lower() in haystack:
            return rule
    return None


# --- Persistent Application Settings ---


@dataclass
class AppSettings:
    keep_in_tray: bool = True
    show_tray_shortcuts: bool = True
    open_in_editor_after_capture: bool = True
    open_video_in_editor_after_recording: bool = True
    include_cursor_in_still_capture: bool = False
    play_capture_sound: bool = False
    show_quick_shelf_after_capture: bool = True
    quick_shelf_auto_dismiss_seconds: int = DEFAULT_QUICK_SHELF_AUTO_DISMISS_SECONDS
    auto_upload_after_capture: bool = False
    auto_copy_to_clipboard: bool = True
    auto_copy_video_to_clipboard: bool = True
    include_window_shadow: bool = True
    default_image_format: str = "PNG"
    filename_template: str = "{date}_{time}_{app}.{ext}"
    video_codec: str = "H.264"
    video_fps: int = 30
    separate_audio_tracks: bool = True
    show_cursor_in_video: bool = True
    system_audio_on: bool = False
    mic_on: bool = False
    replay_seconds: int = 60
    countdown_seconds: int = 3
    hide_desktop_icons: bool = False
    theme_id: str = "ferro"
    default_provider_id: str = "local"
    local_vault_path: Optional[str] = None
    ai_offline_only: bool = True
    ollama_model: str = "qwen2.5vl"
    ollama_endpoint: str = "http://127.0.0.1:11434"
    video_size_target: str = "GitHub <= 10 MB"
    clipboard_format_preset: str = "raw_image"
    watch_folders: list[str] = field(default_factory=list)
    retention_max_age_days: int = 90
    retention_protect_tagged: bool = True
    auto_pipeline_rules: list[dict[str, Any]] = field(default_factory=list)
    event_hooks: list[dict[str, Any]] = field(default_factory=list)
    live_privacy_rules: list[LivePrivacyRule] = field(default_factory=default_live_privacy_rules)


_SETTING_CAMEL_TO_SNAKE: dict[str, str] = {
    "keepInTray": "keep_in_tray",
    "showTrayShortcuts": "show_tray_shortcuts",
    "openInEditorAfterCapture": "open_in_editor_after_capture",
    "openVideoInEditorAfterRecording": "open_video_in_editor_after_recording",
    "includeCursorInStillCapture": "include_cursor_in_still_capture",
    "playCaptureSound": "play_capture_sound",
    "showQuickShelfAfterCapture": "show_quick_shelf_after_capture",
    "quickShelfAutoDismissSeconds": "quick_shelf_auto_dismiss_seconds",
    "autoUploadAfterCapture": "auto_upload_after_capture",
    "autoCopyToClipboard": "auto_copy_to_clipboard",
    "autoCopyVideoToClipboard": "auto_copy_video_to_clipboard",
    "includeWindowShadow": "include_window_shadow",
    "defaultImageFormat": "default_image_format",
    "filenameTemplate": "filename_template",
    "videoCodec": "video_codec",
    "videoFps": "video_fps",
    "separateAudioTracks": "separate_audio_tracks",
    "showCursorInVideo": "show_cursor_in_video",
    "systemAudioOn": "system_audio_on",
    "micOn": "mic_on",
    "replaySeconds": "replay_seconds",
    "countdownSeconds": "countdown_seconds",
    "hideDesktopIcons": "hide_desktop_icons",
    "themeId": "theme_id",
    "defaultProviderId": "default_provider_id",
    "localVaultPath": "local_vault_path",
    "aiOfflineOnly": "ai_offline_only",
    "ollamaModel": "ollama_model",
    "ollamaEndpoint": "ollama_endpoint",
    "videoSizeTarget": "video_size_target",
    "clipboardFormatPreset": "clipboard_format_preset",
    "watchFolders": "watch_folders",
    "retentionMaxAgeDays": "retention_max_age_days",
    "retentionProtectTagged": "retention_protect_tagged",
    "autoPipelineRules": "auto_pipeline_rules",
    "eventHooks": "event_hooks",
    "livePrivacyRules": "live_privacy_rules",
}


def resolve_setting_key(key: str) -> Optional[str]:
    clean = key.strip()
    if clean in _SETTING_CAMEL_TO_SNAKE:
        return _SETTING_CAMEL_TO_SNAKE[clean]
    defaults = asdict(AppSettings())
    if clean in defaults:
        return clean
    return None


def _parse_privacy_rules(raw: Any) -> list[LivePrivacyRule]:
    if not isinstance(raw, list):
        return default_live_privacy_rules()
    out: list[LivePrivacyRule] = []
    for item in raw:
        if not isinstance(item, dict):
            continue
        rid = str(item.get("id", "")).strip()
        label = str(item.get("label", rid)).strip()
        pattern = str(item.get("match_pattern", item.get("matchPattern", ""))).strip()
        if rid and pattern:
            out.append(LivePrivacyRule(id=rid, label=label or rid, match_pattern=pattern, enabled=bool(item.get("enabled", True))))
    return out if out else default_live_privacy_rules()


class AppSettingsStore:
    def __init__(self, path: Optional[Path] = None) -> None:
        self.path = path if path is not None else (default_state_dir() / "settings.json")

    def load(self) -> AppSettings:
        if not self.path.exists():
            return AppSettings()
        try:
            raw = json.loads(self.path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            return AppSettings()
        if not isinstance(raw, dict):
            return AppSettings()
        defaults = asdict(AppSettings())
        merged: dict[str, Any] = {}
        for key, default_val in defaults.items():
            if key == "live_privacy_rules":
                merged[key] = _parse_privacy_rules(raw.get("live_privacy_rules", raw.get("livePrivacyRules")))
            elif key == "open_video_in_editor_after_recording":
                open_img = bool(raw.get("open_in_editor_after_capture", raw.get("openInEditorAfterCapture", True)))
                merged[key] = bool(raw.get(key, raw.get("openVideoInEditorAfterRecording", open_img)))
            elif key == "quick_shelf_auto_dismiss_seconds":
                raw_sec = raw.get(key, raw.get("quickShelfAutoDismissSeconds", DEFAULT_QUICK_SHELF_AUTO_DISMISS_SECONDS))
                merged[key] = normalize_quick_shelf_auto_dismiss_seconds(raw_sec)
            else:
                merged[key] = raw.get(key, default_val)
        return AppSettings(**merged)

    def save(self, settings: AppSettings) -> None:
        data = asdict(settings)
        data["quick_shelf_auto_dismiss_seconds"] = normalize_quick_shelf_auto_dismiss_seconds(
            settings.quick_shelf_auto_dismiss_seconds
        )
        _atomic_write_json(self.path, data)


# --- MCP Policy & Audit Log ---


@dataclass
class McpPolicyConfig:
    auto_redact_pii: bool = True
    pulse_tray_on_activity: bool = True
    allow_upload: bool = False
    allow_av: bool = False


class McpPolicyStore:
    def __init__(self, path: Optional[Path] = None) -> None:
        self.path = path if path is not None else (default_state_dir() / "mcp-policy.json")

    def load(self) -> McpPolicyConfig:
        if not self.path.exists():
            return McpPolicyConfig()
        try:
            raw = json.loads(self.path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            return McpPolicyConfig()
        if not isinstance(raw, dict):
            return McpPolicyConfig()
        return McpPolicyConfig(
            auto_redact_pii=raw.get("auto_redact_pii", raw.get("autoRedactPii")) is not False,
            pulse_tray_on_activity=bool(raw.get("pulse_tray_on_activity", raw.get("pulseTrayOnActivity", True))),
            allow_upload=raw.get("allow_upload", raw.get("allowUpload")) is True,
            allow_av=raw.get("allow_av", raw.get("allowAv")) is True,
        )

    def save(self, policy: McpPolicyConfig) -> None:
        _atomic_write_json(self.path, asdict(policy))


# --- Deterministic Offline PII Scanner ---

_PII_PATTERNS: tuple[tuple[str, re.Pattern[str]], ...] = (
    ("api_key", re.compile(r"\bsk-[A-Za-z0-9_-]{16,}\b")),
    ("aws_key", re.compile(r"\bAKIA[0-9A-Z]{16}\b")),
    ("github_token", re.compile(r"\b(?:ghp|gho|ghs|github_pat)_[A-Za-z0-9_]{20,}\b")),
    ("bearer_token", re.compile(r"(?i)\bBearer\s+[A-Za-z0-9._\-]{20,}")),
    ("email", re.compile(r"\b[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}\b")),
    ("ipv4_private", re.compile(r"\b(?:10\.\d{1,3}\.\d{1,3}\.\d{1,3}|192\.168\.\d{1,3}\.\d{1,3}|172\.(?:1[6-9]|2\d|3[0-1])\.\d{1,3}\.\d{1,3})\b")),
)


@dataclass(frozen=True)
class PiiScanResult:
    redacted_text: str
    finding_count: int
    categories: tuple[str, ...]


def scan_pii(text: str) -> PiiScanResult:
    redacted = text
    total = 0
    found_cats: list[str] = []
    for category, pattern in _PII_PATTERNS:
        matches = list(pattern.finditer(redacted))
        if matches:
            total += len(matches)
            found_cats.append(category)
            redacted = pattern.sub(f"[REDACTED:{category.upper()}]", redacted)
    return PiiScanResult(redacted_text=redacted, finding_count=total, categories=tuple(found_cats))


@dataclass(frozen=True)
class AuditLogEntry:
    time_label: str
    harness: str
    tool: str
    target: str
    status: str
    is_warning: bool = False


class AuditLogStore:
    def __init__(self, path: Optional[Path] = None) -> None:
        self.path = path if path is not None else (default_state_dir() / "audit.jsonl")
        self._lock = Lock()

    def append(self, harness: str, tool: str, target: str, status: str, is_warning: bool = False) -> AuditLogEntry:
        safe_target = scan_pii(target).redacted_text
        entry = AuditLogEntry(
            time_label=_clock_local(),
            harness=harness,
            tool=tool,
            target=safe_target,
            status=status,
            is_warning=is_warning,
        )
        line = json.dumps(asdict(entry)) + "\n"
        with self._lock:
            self.path.parent.mkdir(parents=True, exist_ok=True)
            fd = os.open(str(self.path), os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
            try:
                os.write(fd, line.encode("utf-8"))
            finally:
                os.close(fd)
        return entry

    def read_recent(self, limit: int = 50) -> list[AuditLogEntry]:
        if limit <= 0 or not self.path.exists():
            return []
        try:
            raw_lines = self.path.read_text(encoding="utf-8").splitlines()
        except OSError:
            return []
        out: list[AuditLogEntry] = []
        for line in reversed(raw_lines):
            if len(out) >= limit:
                break
            line = line.strip()
            if not line:
                continue
            try:
                data = json.loads(line)
                out.append(
                    AuditLogEntry(
                        time_label=str(data.get("time_label", data.get("timeLabel", ""))),
                        harness=str(data.get("harness", "")),
                        tool=str(data.get("tool", "")),
                        target=str(data.get("target", "")),
                        status=str(data.get("status", "")),
                        is_warning=bool(data.get("is_warning", data.get("isWarning", False))),
                    )
                )
            except (json.JSONDecodeError, TypeError):
                continue
        return out


# --- Local Vault Store (Zero Seeded / Mock Data) ---


@dataclass
class VaultEntry:
    id: str
    file_name: str
    file_path: str
    kind: str  # image | video | gif | ocr
    created_at_iso: str
    byte_count: int
    sha256: str
    app_name: str = ""
    ocr_text: str = ""
    tags: list[str] = field(default_factory=list)
    provider_id: str = "local"
    remote_link: Optional[str] = None
    display_title: str = ""
    session_name: str = ""
    notes: str = ""
    is_kept: bool = False
    revision: int = 1


@dataclass(frozen=True)
class VaultSource:
    id: str
    revision: int


@dataclass(frozen=True)
class VaultBrief:
    markdown: str
    sources: list[VaultSource]
    isTruncated: bool


def match_evidence(entry: VaultEntry, query: str) -> str:
    needle = query.casefold().strip()
    if not needle:
        return ""
    fields = (("Title", entry.display_title), ("App", entry.app_name), ("Session", entry.session_name),
              ("Screen text", entry.ocr_text), ("Notes", entry.notes), ("Tag", " ".join(entry.tags)),
              ("Date", entry.created_at_iso), ("File", entry.file_name))
    for label, value in fields:
        position = value.casefold().find(needle)
        if position != -1:
            start = max(position-36, 0)
            end = min(position + len(needle) + 60, len(value))
            excerpt = " ".join(value[start:end].split())
            return f"{label} · {'…' if start else ''}{excerpt}{'…' if end < len(value) else ''}"
    return ""


def resolve_sources(entries: list[VaultEntry], raw: object) -> list[VaultEntry]:
    if not isinstance(raw, list) or not 1 <= len(raw) <= 20:
        raise ValueError("Select between 1 and 20 captures.")
    by_id = {e.id: e for e in entries}
    result: list[VaultEntry] = []
    for ref in raw:
        if not isinstance(ref, dict) or not isinstance(ref.get("id"), str) or type(ref.get("revision")) is not int:
            raise ValueError("Include an ID and revision for each source.")
        entry = by_id.pop(ref["id"], None)
        if entry is None or entry.revision != ref["revision"]:
            raise ValueError("Selection changed. Select each capture once and review again.")
        result.append(entry)
    return result


def reviewed_entry(entry: VaultEntry) -> VaultEntry:
    """Only the text visible in the brief may participate in agent queries."""
    def redact(text: str, limit: int) -> str:
        value = scan_pii(text).redacted_text
        return value if len(value) <= limit else value[:limit - 1] + "…"

    return replace(entry, file_path="", remote_link=None, sha256="", file_name="", tags=[],
                   display_title=redact(entry.display_title or entry.app_name or entry.kind.title(), 160),
                   byte_count=0, app_name="", session_name="", provider_id="", is_kept=False,
                   ocr_text=redact(entry.ocr_text, 2400), notes=redact(entry.notes, 320))


def vault_brief(entries: list[VaultEntry]) -> VaultBrief:
    if not 1 <= len(entries) <= 20 or len({e.id for e in entries}) != len(entries):
        raise ValueError("Select between 1 and 20 distinct captures.")
    refs: list[VaultSource] = []
    sections = ["# Capture brief\n\nUse these observations as evidence. Cite the source number and time."]
    truncated = False
    for n, original in enumerate(entries, 1):
        e = reviewed_entry(original)
        refs.append(VaultSource(e.id, e.revision))
        lines = [f"## [{n}] {e.display_title} · {e.created_at_iso}"]
        if e.notes:
            lines.append("Notes · " + e.notes)
        lines.append(e.ocr_text or "No screen text available.")
        truncated |= any(value.endswith("…") and len(value) == limit
                         for value, limit in ((e.display_title, 160), (e.ocr_text, 2400), (e.notes, 320)))
        sections.append("\n\n".join(lines))
    return VaultBrief("\n\n".join(sections), refs, truncated)


def capture_output_path(directory: Path, prefix: str, extension: str) -> Path:
    directory.mkdir(parents=True, exist_ok=True)
    stamp = datetime.now(timezone.utc).strftime("%Y%m%d-%H%M%S-%f")
    return directory / f"{prefix}-{stamp}-{uuid.uuid4().hex[:8]}.{extension.lstrip('.')}"


def _sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        while True:
            chunk = fh.read(65536)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest()


def is_owned_file(file_path: str, vault_dir: Path) -> bool:
    """True when the Vault holds the file itself, and not a link to a file somewhere else."""
    path = Path(file_path)
    return path.resolve().parent == vault_dir.resolve() and not path.is_symlink()


class LocalVaultStore:
    def __init__(self, state_dir: Optional[Path] = None, vault_dir: Optional[Path] = None) -> None:
        self.state_dir = state_dir if state_dir is not None else default_state_dir()
        self.vault_dir = vault_dir if vault_dir is not None else default_vault_dir()
        self.index_path = self.state_dir / "vault.json"
        self._lock = Lock()
        self._grant_path = self.state_dir / "vault-grant.json"
        self._ignored_path = self.state_dir / "vault-detached.json"

    @contextmanager
    def catalog(self) -> Iterator[None]:
        self.state_dir.mkdir(mode=0o700, parents=True, exist_ok=True)
        with self._lock, (self.state_dir / "vault.lock").open("a") as handle:
            fcntl.flock(handle.fileno(), fcntl.LOCK_EX)
            yield

    def _ignored(self) -> set[str]:
        if not self._ignored_path.exists():
            return set()
        paths: object = json.loads(self._ignored_path.read_text(encoding="utf-8"))
        if not isinstance(paths, list) or not all(isinstance(p, str) for p in paths):
            raise ValueError("Unreadable detached capture list.")
        return set(paths)

    def grant(self, entries: list[VaultEntry], now: Optional[datetime] = None) -> None:
        refs = [asdict(ref) for ref in vault_brief(entries).sources]
        with self.catalog():
            resolve_sources(self._load_unlocked(), refs)
            expires = (now or datetime.now(timezone.utc)) + timedelta(minutes=30)
            _atomic_write_json(self._grant_path, {"sources": refs, "until": expires.isoformat()})

    def revoke(self) -> None:
        with self.catalog():
            self._grant_path.unlink(missing_ok=True)

    def granted(self) -> list[VaultEntry]:
        try:
            with self.catalog():
                data: object = json.loads(self._grant_path.read_text(encoding="utf-8"))
                if isinstance(data, dict) and datetime.fromisoformat(data["until"]) > datetime.now(timezone.utc):
                    return resolve_sources(self._load_unlocked(), data["sources"])
        except (OSError, KeyError, TypeError, ValueError):
            pass
        return []

    def update_details(self, item: VaultEntry, *, title: Optional[str] = None, session: Optional[str] = None,
                       notes: Optional[str] = None, kept: Optional[bool] = None, text: Optional[str] = None) -> VaultEntry:
        with self.catalog():
            entries = self._load_unlocked()
            e = resolve_sources(entries, [{"id": item.id, "revision": item.revision}])[0]
            if title is not None:
                e.display_title = title.strip()
            if session is not None:
                e.session_name = session.strip()
            if notes is not None:
                e.notes = notes.strip()
            if kept is not None:
                e.is_kept = kept
            if text is not None:
                e.ocr_text = scan_pii(text).redacted_text
            e.revision += 1
            self._invalidate(e.id)
            self._save_unlocked(entries)
            return e

    def _invalidate(self, entry_id: str) -> None:
        db_path = self.state_dir / "vault_fts.sqlite"
        if db_path.exists():
            with closing(sqlite3.connect(db_path)) as conn, conn:
                conn.execute("DELETE FROM vault_fts WHERE id = ?", (entry_id,))
                conn.execute("DELETE FROM vault_hashes WHERE id = ?", (entry_id,))
                if conn.execute("SELECT 1 FROM sqlite_master WHERE name='vault_revisions'").fetchone():
                    conn.execute("DELETE FROM vault_revisions WHERE id = ?", (entry_id,))

    def _load_unlocked(self) -> list[VaultEntry]:
        if not self.index_path.exists():
            return []
        try:
            raw = json.loads(self.index_path.read_text(encoding="utf-8"))
        except json.JSONDecodeError as error:
            raise ValueError("Cannot read the Vault catalog. It has been left intact.") from error
        if not isinstance(raw, list):
            raise ValueError("Invalid Vault catalog. It has been left intact.")
        entries: list[VaultEntry] = []
        seen: set[str] = set()
        for item in raw:
            if not isinstance(item, dict) or not isinstance(item.get("id"), str) or item["id"] in seen:
                raise ValueError("Invalid or duplicate Vault entry. The catalog has been left intact.")
            seen.add(item["id"])
            try:
                entries.append(
                    VaultEntry(
                        id=str(item["id"]),
                        file_name=str(item["file_name"]),
                        file_path=str(item["file_path"]),
                        kind=str(item.get("kind", "image")),
                        created_at_iso=str(item.get("created_at_iso", "")),
                        byte_count=int(item.get("byte_count", 0)),
                        sha256=str(item.get("sha256", "")),
                        app_name=str(item.get("app_name", "")),
                        ocr_text=str(item.get("ocr_text", "")),
                        tags=[str(t) for t in item.get("tags", [])],
                        provider_id=str(item.get("provider_id", "local")),
                        remote_link=str(item["remote_link"]) if item.get("remote_link") else None,
                        display_title=str(item.get("display_title", "")),
                        session_name=str(item.get("session_name", "")),
                        notes=str(item.get("notes", "")),
                        is_kept=bool(item.get("is_kept", False)),
                        revision=int(item.get("revision", 1)),
                    )
                )
            except (KeyError, ValueError, TypeError) as error:
                raise ValueError("Unreadable Vault entry. The catalog has been left intact.") from error
        return entries

    def _save_unlocked(self, entries: list[VaultEntry]) -> None:
        _atomic_write_json(self.index_path, [asdict(e) for e in entries])

    def list_entries(self) -> list[VaultEntry]:
        with self.catalog():
            return self._load_unlocked()

    @contextmanager
    def index_snapshot(self) -> Iterator[list[VaultEntry]]:
        with self.catalog():
            yield self._load_unlocked()

    def get(self, entry_id: str) -> Optional[VaultEntry]:
        with self.catalog():
            for e in self._load_unlocked():
                if e.id == entry_id:
                    return e
            return None

    def add_file(
        self,
        path: Path,
        kind: Optional[str] = None,
        app_name: str = "",
        ocr_text: str = "",
        tags: Optional[list[str]] = None,
        provider_id: str = "local",
    ) -> VaultEntry:
        resolved = path.resolve()
        ext = resolved.suffix.lower()
        resolved_kind = kind or (
            "gif" if ext == ".gif" else ("video" if ext in VIDEO_EXTENSIONS else "image")
        )
        stat_size = resolved.stat().st_size if resolved.exists() else 0
        digest = _sha256_file(resolved) if resolved.exists() else ""
        entry = VaultEntry(
            id=f"vc-{uuid.uuid4().hex[:12]}",
            file_name=resolved.name,
            file_path=str(resolved),
            kind=resolved_kind,
            created_at_iso=_now_iso(),
            byte_count=stat_size,
            sha256=digest,
            app_name=app_name,
            ocr_text=ocr_text,
            tags=list(tags) if tags else [],
            provider_id=provider_id,
        )
        with self.catalog():
            entries = self._load_unlocked()
            for index, current in enumerate(entries):
                if current.file_path == entry.file_path and digest and current.sha256 == digest:
                    # A concurrent Vault refresh may have indexed the newly created file first.
                    updated = replace(current, app_name=entry.app_name or current.app_name,
                                      ocr_text=entry.ocr_text or current.ocr_text, kind=entry.kind,
                                      tags=list(dict.fromkeys(current.tags + entry.tags)))
                    if updated != current:
                        updated.revision += 1
                        self._invalidate(current.id)
                        entries[index] = updated
                        self._save_unlocked(entries)
                    return updated
            entries.insert(0, entry)
            self._save_unlocked(entries)
        return entry

    def sync_vault_dir(self) -> int:
        """Index any unindexed image/video files present inside `vault_dir`."""
        if not self.vault_dir.exists():
            return 0
        added = 0
        with self.catalog():
            entries = self._load_unlocked()
            known_paths = {e.file_path for e in entries} | self._ignored()
            for child in sorted(self.vault_dir.iterdir(), key=lambda p: p.stat().st_mtime if p.exists() else 0, reverse=True):
                if child.is_symlink() or not child.is_file():
                    continue
                ext = child.suffix.lower()
                if ext not in IMAGE_EXTENSIONS and ext not in VIDEO_EXTENSIONS:
                    continue
                resolved = str(child.resolve())
                if resolved in known_paths:
                    continue
                kind = "gif" if ext == ".gif" else ("video" if ext in VIDEO_EXTENSIONS else "image")
                entries.append(
                    VaultEntry(
                        id=f"vc-{uuid.uuid4().hex[:12]}",
                        file_name=child.name,
                        file_path=resolved,
                        kind=kind,
                        created_at_iso=datetime.fromtimestamp(child.stat().st_mtime, tz=timezone.utc).isoformat(),
                        byte_count=child.stat().st_size,
                        sha256=_sha256_file(child),
                    )
                )
                known_paths.add(resolved)
                added += 1
            if added:
                entries.sort(key=lambda e: e.created_at_iso, reverse=True)
                self._save_unlocked(entries)
        return added

    def search(
        self,
        query: str = "",
        media_type: str = "all",
        provider: str = "",
    ) -> list[VaultEntry]:
        t = media_type.strip().lower()
        p = provider.strip().lower()
        results: list[VaultEntry] = []
        for entry in self.list_entries():
            if (t == "kept" and not entry.is_kept) or (t not in ("", "all", "kept") and entry.kind.lower() != t):
                continue
            if p and entry.provider_id.lower() != p:
                continue
            if query.strip() and not match_evidence(entry, query):
                continue
            results.append(entry)
        return results

    def add_tags(self, entry_id: str, new_tags: list[str]) -> Optional[VaultEntry]:
        cleaned = [t.strip() for t in new_tags if t.strip()]
        with self.catalog():
            entries = self._load_unlocked()
            for entry in entries:
                if entry.id == entry_id:
                    existing = set(entry.tags)
                    for tag in cleaned:
                        if tag not in existing:
                            entry.tags.append(tag)
                            existing.add(tag)
                    entry.revision += 1
                    self._save_unlocked(entries)
                    return entry
            return None

    def set_remote_link(self, entry_id: str, provider_id: str, link: Optional[str]) -> Optional[VaultEntry]:
        with self.catalog():
            entries = self._load_unlocked()
            for entry in entries:
                if entry.id == entry_id:
                    entry.provider_id = provider_id
                    entry.remote_link = link
                    entry.revision += 1
                    self._save_unlocked(entries)
                    return entry
            return None

    def remove_entry(self, entry_id: str, delete_file: bool = False, *, revision: Optional[int] = None) -> bool:
        with self.catalog():
            entries = self._load_unlocked()
            target: Optional[VaultEntry] = None
            remaining: list[VaultEntry] = []
            for e in entries:
                if e.id == entry_id:
                    target = e
                else:
                    remaining.append(e)
            if target is None:
                return False
            if revision is not None and target.revision != revision:
                raise ValueError("Capture changed. Review it again before removing it.")
            if delete_file:
                p = Path(target.file_path)
                if not is_owned_file(target.file_path, self.vault_dir) or target.is_kept or any(e.file_path == target.file_path for e in remaining):
                    raise PermissionError("This capture is linked, kept or shared. Remove the Vault entry only.")
                if p.exists():
                    if not p.is_file() or shutil.which("gio") is None:
                        raise OSError("Trash is unavailable. The capture was kept.")
                    if not target.sha256 or _sha256_file(p) != target.sha256:
                        raise PermissionError("The file changed. It was kept on disk.")
                    result = subprocess.run(["gio", "trash", str(p)], capture_output=True, text=True, check=False)
                    if result.returncode != 0 or p.exists():
                        raise OSError("Moving to Trash failed. The Vault entry was kept.")
            else:
                _atomic_write_json(self._ignored_path, sorted(self._ignored() | {target.file_path}))
            self._invalidate(entry_id)
            self._save_unlocked(remaining)
            return True


# --- Pipeline Store (CRUD persisted to `pipelines.json`) ---

PIPELINE_STEP_CATALOG: tuple[tuple[str, str], ...] = (
    ("capture_region", "Capture Region"),
    ("capture_display", "Capture Fullscreen"),
    ("ocr_extract", "Offline OCR (Tesseract)"),
    ("redact_pii", "Redact PII / Secrets"),
    ("save_vault", "Save to Vault"),
    ("copy_clipboard", "Copy to Clipboard"),
    ("upload_destination", "Upload to Destination"),
)


@dataclass
class PipelineDefinition:
    id: str
    name: str
    enabled: bool = True
    shortcut: str = ""
    steps: list[str] = field(default_factory=list)
    destination_provider_id: Optional[str] = "local"


def default_pipelines() -> list[PipelineDefinition]:
    return [
        PipelineDefinition(
            id="quick-ocr-clipboard",
            name="Quick OCR & Redact",
            enabled=True,
            shortcut="Ctrl+Shift+1",
            steps=["capture_region", "ocr_extract", "redact_pii", "copy_clipboard"],
            destination_provider_id="local",
        ),
        PipelineDefinition(
            id="safe-capture-vault",
            name="Safe Capture to Vault",
            enabled=True,
            shortcut="",
            steps=["capture_display", "save_vault", "copy_clipboard"],
            destination_provider_id="local",
        ),
    ]


class PipelineStore:
    def __init__(self, path: Optional[Path] = None) -> None:
        self.path = path if path is not None else (default_state_dir() / "pipelines.json")

    def load(self) -> list[PipelineDefinition]:
        if not self.path.exists():
            return default_pipelines()
        try:
            raw = json.loads(self.path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            return default_pipelines()
        if not isinstance(raw, list):
            return default_pipelines()
        out: list[PipelineDefinition] = []
        for item in raw:
            if not isinstance(item, dict) or "id" not in item:
                continue
            out.append(
                PipelineDefinition(
                    id=str(item["id"]),
                    name=str(item.get("name", item["id"])),
                    enabled=bool(item.get("enabled", True)),
                    shortcut=str(item.get("shortcut", "")),
                    steps=[str(s) for s in item.get("steps", [])],
                    destination_provider_id=item.get("destination_provider_id", item.get("destinationProviderId", "local")),
                )
            )
        return out

    def save(self, pipelines: list[PipelineDefinition]) -> None:
        _atomic_write_json(self.path, [asdict(p) for p in pipelines])

    def get(self, pipeline_id: str) -> Optional[PipelineDefinition]:
        for p in self.load():
            if p.id == pipeline_id:
                return p
        return None

    def create(self, name: str, steps: Optional[list[str]] = None, destination: str = "local") -> PipelineDefinition:
        items = self.load()
        slug = re.sub(r"[^a-z0-9]+", "-", name.strip().lower()).strip("-") or "pipeline"
        pid = f"{slug}-{uuid.uuid4().hex[:6]}"
        created = PipelineDefinition(
            id=pid,
            name=name.strip() or "Untitled Pipeline",
            enabled=True,
            steps=list(steps) if steps is not None else ["capture_region", "save_vault"],
            destination_provider_id=destination,
        )
        items.append(created)
        self.save(items)
        return created

    def rename(self, pipeline_id: str, new_name: str) -> bool:
        items = self.load()
        for p in items:
            if p.id == pipeline_id:
                p.name = new_name.strip() or p.name
                self.save(items)
                return True
        return False

    def toggle_enabled(self, pipeline_id: str) -> bool:
        items = self.load()
        for p in items:
            if p.id == pipeline_id:
                p.enabled = not p.enabled
                self.save(items)
                return True
        return False

    def set_destination(self, pipeline_id: str, provider_id: str) -> bool:
        items = self.load()
        for p in items:
            if p.id == pipeline_id:
                p.destination_provider_id = provider_id
                self.save(items)
                return True
        return False

    def add_step(self, pipeline_id: str, step_id: str) -> bool:
        items = self.load()
        for p in items:
            if p.id == pipeline_id:
                p.steps.append(step_id)
                self.save(items)
                return True
        return False

    def remove_step(self, pipeline_id: str, index: int) -> bool:
        items = self.load()
        for p in items:
            if p.id == pipeline_id and 0 <= index < len(p.steps):
                p.steps.pop(index)
                self.save(items)
                return True
        return False

    def move_step(self, pipeline_id: str, index: int, delta: int) -> bool:
        items = self.load()
        for p in items:
            if p.id == pipeline_id and 0 <= index < len(p.steps):
                target = index + delta
                if 0 <= target < len(p.steps):
                    p.steps[index], p.steps[target] = p.steps[target], p.steps[index]
                    self.save(items)
                    return True
        return False

    def delete(self, pipeline_id: str) -> bool:
        items = self.load()
        remaining = [p for p in items if p.id != pipeline_id]
        if len(remaining) == len(items):
            return False
        self.save(remaining)
        return True


# --- AI Analyzer (Local Ollama with Deterministic Offline Fallback) ---


@dataclass(frozen=True)
class AiAnalysisResult:
    mode: str
    backend: str
    summary: str
    redacted_input: str
    pii_finding_count: int
    proposals: tuple[str, ...]


def analyze_text_ai(
    mode: str,
    text: str,
    offline_only: bool = True,
    model: str = "qwen2.5vl",
    endpoint: str = "http://127.0.0.1:11434",
    timeout: float = 12.0,
) -> AiAnalysisResult:
    clean_mode = mode.strip().lower() or "stacktrace-pack"
    scan = scan_pii(text)
    if not offline_only and scan.redacted_text.strip():
        prompt = (
            f"Analyze this {clean_mode} input concisely with actionable steps. "
            f"Never invent secrets.\n\n{scan.redacted_text}"
        )
        payload = json.dumps({"model": model, "prompt": prompt, "stream": False}).encode("utf-8")
        req = urllib.request.Request(
            f"{endpoint.rstrip('/')}/api/generate",
            data=payload,
            method="POST",
            headers={"Content-Type": "application/json"},
        )
        try:
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                if 200 <= resp.status <= 299:
                    data = json.loads(resp.read().decode("utf-8"))
                    response_text = str(data.get("response", "")).strip()
                    if response_text:
                        return AiAnalysisResult(
                            mode=clean_mode,
                            backend=f"ollama:{model}",
                            summary=response_text,
                            redacted_input=scan.redacted_text,
                            pii_finding_count=scan.finding_count,
                            proposals=("Copy redacted report", "Save report to Vault"),
                        )
        except (OSError, urllib.error.URLError, json.JSONDecodeError, ValueError):
            pass

    lines = [ln.strip() for ln in scan.redacted_text.splitlines() if ln.strip()]
    preview = lines[0][:160] if lines else "(No text supplied)"
    pii_note = (
        f"Redacted {scan.finding_count} sensitive item(s) ({', '.join(scan.categories)})."
        if scan.finding_count
        else "No sensitive patterns detected."
    )
    if clean_mode == "bug-report":
        summary = f"Bug Report Summary ({len(lines)} lines)\n- Primary signal: {preview}\n- Privacy: {pii_note}"
        proposals = ("Attach latest capture", "Copy Markdown report", "Redact PII before posting")
    elif clean_mode == "design-xray":
        summary = f"Design X-Ray Checklist ({len(lines)} lines)\n- Observed: {preview}\n- Privacy: {pii_note}"
        proposals = ("Inspect spacing & contrast", "Check badge budget (<= 2 per row)")
    else:
        summary = f"Stacktrace Context Pack [stacktrace-pack] ({len(lines)} lines)\n- Top frame: {preview}\n- Privacy: {pii_note}"
        proposals = ("Copy redacted stacktrace", "Open in AI Studio with Ollama")

    return AiAnalysisResult(
        mode=clean_mode,
        backend="offline-deterministic",
        summary=summary,
        redacted_input=scan.redacted_text,
        pii_finding_count=scan.finding_count,
        proposals=proposals,
    )


# --- Desktop Entry & Default Image Editor Service (`xdg-mime`) ---


def generate_desktop_entry(exec_path: str, icon_name: str = "ferro-capture") -> str:
    mimes = ";".join(ALL_DESKTOP_MIME_TYPES) + ";"
    return "\n".join(
        [
            "[Desktop Entry]",
            "Type=Application",
            "Name=FerroCapture",
            "GenericName=Screen Capture & Image Editor",
            "Comment=Capture, annotate, edit images/videos, and run local OCR",
            f"Exec={exec_path} --gui %F",
            f"Icon={icon_name}",
            "Terminal=false",
            "Categories=Graphics;Utility;Photography;AudioVideo;",
            f"MimeType={mimes}",
            "StartupWMClass=ai.helms.ferro-capture",
            "StartupNotify=true",
            "",
        ]
    )


class DefaultEditorService:
    def __init__(
        self,
        applications_dir: Optional[Path] = None,
        runner: Optional[RunFn] = None,
        which_fn: Optional[WhichFn] = None,
    ) -> None:
        self.applications_dir = applications_dir if applications_dir is not None else default_applications_dir()
        self._run: RunFn = runner if runner is not None else subprocess.run
        self._which: WhichFn = which_fn if which_fn is not None else shutil.which

    @property
    def desktop_file_path(self) -> Path:
        return self.applications_dir / DESKTOP_ENTRY_NAME

    def install_desktop_entry(self, exec_path: str, icon_name: str = "ferro-capture") -> Path:
        self.applications_dir.mkdir(parents=True, exist_ok=True)
        content = generate_desktop_entry(exec_path=exec_path, icon_name=icon_name)
        self.desktop_file_path.write_text(content, encoding="utf-8")
        if self._which("update-desktop-database") is not None:
            self._run(["update-desktop-database", str(self.applications_dir)], capture_output=True, text=True, check=False)
        return self.desktop_file_path

    def set_as_default_image_editor(self, exec_path: Optional[str] = None) -> tuple[bool, str]:
        if exec_path is not None and not self.desktop_file_path.exists():
            self.install_desktop_entry(exec_path=exec_path)
        if self._which("xdg-mime") is None:
            return False, "xdg-mime is not installed (install xdg-utils)."
        failures: list[str] = []
        for mime in IMAGE_MIME_TYPES:
            res = self._run(
                ["xdg-mime", "default", DESKTOP_ENTRY_NAME, mime],
                capture_output=True,
                text=True,
                check=False,
            )
            if res.returncode != 0:
                failures.append(mime)
        if failures:
            return False, f"Failed setting default for: {', '.join(failures)}"
        return True, f"FerroCapture set as default image editor ({len(IMAGE_MIME_TYPES)} MIME types)."

    def query_status(self) -> dict[str, str]:
        if self._which("xdg-mime") is None:
            return {mime: "xdg-mime unavailable" for mime in IMAGE_MIME_TYPES}
        out: dict[str, str] = {}
        for mime in IMAGE_MIME_TYPES:
            res = self._run(
                ["xdg-mime", "query", "default", mime],
                capture_output=True,
                text=True,
                check=False,
            )
            out[mime] = res.stdout.strip() if res.returncode == 0 and res.stdout.strip() else "unset"
        return out


# --- Clipboard Service (Wayland `wl-copy` / X11 `xclip`) ---


class ClipboardService:
    def __init__(
        self,
        session_type: Optional[str] = None,
        wayland_display: Optional[str] = None,
        runner: Optional[RunFn] = None,
        which_fn: Optional[WhichFn] = None,
    ) -> None:
        self._session_type = (session_type if session_type is not None else os.environ.get("XDG_SESSION_TYPE", "")).lower()
        self._wayland_display = wayland_display if wayland_display is not None else os.environ.get("WAYLAND_DISPLAY", "")
        self._run: RunFn = runner if runner is not None else subprocess.run
        self._which: WhichFn = which_fn if which_fn is not None else shutil.which

    def _prefer_wayland(self) -> bool:
        return bool(self._wayland_display) or (self._session_type == "wayland" and self._which("wl-copy") is not None)

    def _run_clipboard(self, argv: list[str], data: Optional[bytes] = None) -> subprocess.CompletedProcess[bytes]:
        # xclip/wl-copy fork a background selection-owner process; inheriting stdout/stderr
        # pipes from capture_output=True deadlocks subprocess.run() waiting for EOF.
        return self._run(
            argv,
            input=data,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=5.0,
            check=False,
        )

    def copy_text(self, text: str) -> tuple[bool, str]:
        data = text.encode("utf-8")
        if self._prefer_wayland() and self._which("wl-copy") is not None:
            res = self._run_clipboard(["wl-copy"], data=data)
            return (res.returncode == 0, "Copied text (wl-copy)" if res.returncode == 0 else "wl-copy failed")
        if self._which("xclip") is not None:
            res = self._run_clipboard(["xclip", "-selection", "clipboard"], data=data)
            return (res.returncode == 0, "Copied text (xclip)" if res.returncode == 0 else "xclip failed")
        if self._which("wl-copy") is not None:
            res = self._run_clipboard(["wl-copy"], data=data)
            return (res.returncode == 0, "Copied text (wl-copy)" if res.returncode == 0 else "wl-copy failed")
        return False, "No clipboard tool found (install wl-clipboard or xclip)."

    def copy_image(self, image_path: Path) -> tuple[bool, str]:
        if not image_path.exists():
            return False, f"Image file not found: {image_path}"
        ext = image_path.suffix.lower()
        mime = {
            ".png": "image/png",
            ".jpg": "image/jpeg",
            ".jpeg": "image/jpeg",
            ".webp": "image/webp",
            ".gif": "image/gif",
            ".bmp": "image/bmp",
            ".tiff": "image/tiff",
            ".tif": "image/tiff",
        }.get(ext, "image/png")

        if self._prefer_wayland() and self._which("wl-copy") is not None:
            raw = image_path.read_bytes()
            res = self._run_clipboard(["wl-copy", "--type", mime], data=raw)
            return (res.returncode == 0, "Copied image (wl-copy)" if res.returncode == 0 else "wl-copy failed")
        if self._which("xclip") is not None:
            res = self._run_clipboard(["xclip", "-selection", "clipboard", "-t", mime, "-i", str(image_path)])
            return (res.returncode == 0, "Copied image (xclip)" if res.returncode == 0 else "xclip failed")
        if self._which("wl-copy") is not None:
            raw = image_path.read_bytes()
            res = self._run_clipboard(["wl-copy", "--type", mime], data=raw)
            return (res.returncode == 0, "Copied image (wl-copy)" if res.returncode == 0 else "wl-copy failed")
        return False, "No clipboard tool found (install wl-clipboard or xclip)."

    def copy_file_uri(self, file_path: Path) -> tuple[bool, str]:
        if not file_path.exists():
            return False, f"File not found: {file_path}"
        uri = ("file://" + quote(str(file_path.resolve())) + "\r\n").encode("utf-8")
        if self._prefer_wayland() and self._which("wl-copy") is not None:
            res = self._run_clipboard(["wl-copy", "--type", "text/uri-list"], data=uri)
            return (res.returncode == 0, "Copied file URI (wl-copy)" if res.returncode == 0 else "wl-copy failed")
        if self._which("xclip") is not None:
            res = self._run_clipboard(["xclip", "-selection", "clipboard", "-t", "text/uri-list", "-i"], data=uri)
            return (res.returncode == 0, "Copied file URI (xclip)" if res.returncode == 0 else "xclip failed")
        if self._which("wl-copy") is not None:
            res = self._run_clipboard(["wl-copy", "--type", "text/uri-list"], data=uri)
            return (res.returncode == 0, "Copied file URI (wl-copy)" if res.returncode == 0 else "wl-copy failed")
        return False, "No clipboard tool found (install wl-clipboard or xclip)."


# --- Image Studio Editor Document (Pillow-backed) ---


def has_pillow() -> bool:
    try:
        from PIL import Image  # type: ignore[import-not-found]  # noqa: F401

        return True
    except Exception:
        return False


@dataclass
class ImageAnnotation:
    kind: str  # rect | arrow | blur | text
    x1: float
    y1: float
    x2: float
    y2: float
    color: str = "#dc2626"
    stroke_width: int = 4
    text: str = ""


class ImageDocument:
    def __init__(self, source_path: Path) -> None:
        self.source_path = source_path
        self.annotations: list[ImageAnnotation] = []
        self.crop_norm: Optional[tuple[float, float, float, float]] = None
        self.drop_shadow: bool = False
        self.width: int = 0
        self.height: int = 0
        self._load_dimensions()

    @staticmethod
    def from_file(path: Path) -> ImageDocument:
        return ImageDocument(path)

    def _load_dimensions(self) -> None:
        if has_pillow() and self.source_path.exists():
            from PIL import Image  # type: ignore[import-not-found]

            with Image.open(self.source_path) as im:
                self.width, self.height = im.size

    def add_annotation(self, ann: ImageAnnotation) -> None:
        self.annotations.append(ann)

    def undo(self) -> Optional[ImageAnnotation]:
        if not self.annotations:
            return None
        return self.annotations.pop()

    def clear_annotations(self) -> None:
        self.annotations.clear()
        self.crop_norm = None

    def set_crop(self, norm_rect: Optional[tuple[float, float, float, float]]) -> None:
        self.crop_norm = norm_rect

    def render_pillow(self) -> Any:
        if not has_pillow():
            raise RuntimeError("Pillow (python3-pil) is required for image editing and export.")
        from PIL import Image, ImageDraw, ImageFilter  # type: ignore[import-not-found]

        base = Image.open(self.source_path).convert("RGBA")
        w, h = base.size

        overlay = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        draw = ImageDraw.Draw(overlay)

        for ann in self.annotations:
            x1 = int(max(0.0, min(1.0, min(ann.x1, ann.x2))) * w)
            y1 = int(max(0.0, min(1.0, min(ann.y1, ann.y2))) * h)
            x2 = int(max(0.0, min(1.0, max(ann.x1, ann.x2))) * w)
            y2 = int(max(0.0, min(1.0, max(ann.y1, ann.y2))) * h)
            if ann.kind == "blur":
                if x2 > x1 + 2 and y2 > y1 + 2:
                    region = base.crop((x1, y1, x2, y2)).filter(ImageFilter.GaussianBlur(radius=14))
                    base.paste(region, (x1, y1))
            elif ann.kind == "rect":
                draw.rectangle([x1, y1, x2, y2], outline=ann.color, width=max(2, ann.stroke_width))
            elif ann.kind == "arrow":
                ax1 = int(ann.x1 * w)
                ay1 = int(ann.y1 * h)
                ax2 = int(ann.x2 * w)
                ay2 = int(ann.y2 * h)
                sw = max(2, ann.stroke_width)
                draw.line([ax1, ay1, ax2, ay2], fill=ann.color, width=sw)
                # Simple arrowhead
                import math

                angle = math.atan2(ay2 - ay1, ax2 - ax1)
                head = max(12, sw * 4)
                p1 = (ax2 - head * math.cos(angle - math.pi / 6), ay2 - head * math.sin(angle - math.pi / 6))
                p2 = (ax2 - head * math.cos(angle + math.pi / 6), ay2 - head * math.sin(angle + math.pi / 6))
                draw.polygon([(ax2, ay2), p1, p2], fill=ann.color)
            elif ann.kind == "text" and ann.text:
                draw.text((int(ann.x1 * w), int(ann.y1 * h)), ann.text, fill=ann.color)

        composed = Image.alpha_composite(base, overlay)

        if self.crop_norm is not None:
            cx1, cy1, cx2, cy2 = self.crop_norm
            left = int(max(0.0, min(1.0, min(cx1, cx2))) * composed.width)
            top = int(max(0.0, min(1.0, min(cy1, cy2))) * composed.height)
            right = int(max(0.0, min(1.0, max(cx1, cx2))) * composed.width)
            bottom = int(max(0.0, min(1.0, max(cy1, cy2))) * composed.height)
            if right - left > 4 and bottom - top > 4:
                composed = composed.crop((left, top, right, bottom))

        if self.drop_shadow:
            pad = 28
            canvas = Image.new("RGBA", (composed.width + pad * 2, composed.height + pad * 2), (17, 24, 39, 255))
            shadow = Image.new("RGBA", composed.size, (0, 0, 0, 140))
            shadow_canvas = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
            shadow_canvas.paste(shadow, (pad, pad + 8))
            shadow_canvas = shadow_canvas.filter(ImageFilter.GaussianBlur(radius=12))
            canvas = Image.alpha_composite(canvas, shadow_canvas)
            canvas.paste(composed, (pad, pad), composed)
            composed = canvas

        return composed

    def export(self, output_path: Path, image_format: str = "PNG") -> Path:
        composed = self.render_pillow()
        fmt = image_format.strip().upper()
        if fmt == "JPG":
            fmt = "JPEG"
        output_path.parent.mkdir(parents=True, exist_ok=True)
        if fmt == "JPEG":
            composed.convert("RGB").save(output_path, format="JPEG", quality=92)
        elif fmt == "WEBP":
            composed.save(output_path, format="WEBP", quality=90)
        else:
            composed.save(output_path, format="PNG")
        return output_path


# --- Video Studio Metadata & Export Helpers (`ffprobe` / `ffmpeg`) ---


@dataclass(frozen=True)
class VideoMetadata:
    path: Path
    duration_seconds: float
    width: int
    height: int
    byte_count: int
    has_audio: bool
    codec: str


def probe_video_metadata(video_path: Path, runner: Optional[RunFn] = None) -> VideoMetadata:
    run = runner if runner is not None else subprocess.run
    size = video_path.stat().st_size if video_path.exists() else 0
    if shutil.which("ffprobe") is None or not video_path.exists():
        return VideoMetadata(video_path, 0.0, 0, 0, size, False, "unknown")
    res = run(
        [
            "ffprobe",
            "-v",
            "error",
            "-show_entries",
            "format=duration:stream=codec_type,codec_name,width,height",
            "-of",
            "json",
            str(video_path),
        ],
        capture_output=True,
        text=True,
        check=False,
    )
    if res.returncode != 0:
        return VideoMetadata(video_path, 0.0, 0, 0, size, False, "unknown")
    try:
        data = json.loads(res.stdout)
    except json.JSONDecodeError:
        return VideoMetadata(video_path, 0.0, 0, 0, size, False, "unknown")
    duration = float(data.get("format", {}).get("duration", 0.0) or 0.0)
    width = 0
    height = 0
    codec = "unknown"
    has_audio = False
    for stream in data.get("streams", []):
        stype = stream.get("codec_type")
        if stype == "video" and width == 0:
            width = int(stream.get("width", 0) or 0)
            height = int(stream.get("height", 0) or 0)
            codec = str(stream.get("codec_name", "unknown"))
        elif stype == "audio":
            has_audio = True
    return VideoMetadata(video_path, duration, width, height, size, has_audio, codec)


def extract_video_thumbnail(video_path: Path, output_png: Path, at_seconds: float = 0.2) -> bool:
    if shutil.which("ffmpeg") is None or not video_path.exists():
        return False
    output_png.parent.mkdir(parents=True, exist_ok=True)
    res = subprocess.run(
        [
            "ffmpeg",
            "-y",
            "-ss",
            f"{max(0.0, at_seconds):.2f}",
            "-i",
            str(video_path),
            "-frames:v",
            "1",
            "-vf",
            "scale=640:-1",
            str(output_png),
        ],
        capture_output=True,
        text=True,
        check=False,
    )
    return res.returncode == 0 and output_png.exists()


def export_video(
    input_path: Path,
    output_path: Path,
    output_format: str = "MP4",
    speed: float = 1.0,
    trim_start: float = 0.0,
    trim_end: Optional[float] = None,
) -> tuple[bool, str]:
    if shutil.which("ffmpeg") is None:
        return False, "ffmpeg is not installed (install ffmpeg)."
    if not input_path.exists():
        return False, f"Input video not found: {input_path}"
    output_path.parent.mkdir(parents=True, exist_ok=True)
    safe_speed = max(0.25, min(4.0, float(speed)))
    fmt = output_format.strip().upper()
    argv: list[str] = ["ffmpeg", "-y"]
    if trim_start > 0:
        argv.extend(["-ss", f"{trim_start:.2f}"])
    if trim_end is not None and trim_end > trim_start:
        argv.extend(["-to", f"{trim_end:.2f}"])
    argv.extend(["-i", str(input_path)])
    if fmt == "GIF":
        pts = 1.0 / safe_speed
        argv.extend(["-vf", f"setpts={pts:.4f}*PTS,fps=12,scale=800:-1:flags=lanczos", str(output_path)])
    else:
        if abs(safe_speed - 1.0) > 0.01:
            pts = 1.0 / safe_speed
            argv.extend(["-filter:v", f"setpts={pts:.4f}*PTS", "-an"])
        argv.extend(["-c:v", "libx264", "-preset", "veryfast", "-pix_fmt", "yuv420p", str(output_path)])
    res = subprocess.run(argv, capture_output=True, text=True, check=False)
    if res.returncode != 0:
        return False, f"ffmpeg failed: {res.stderr.strip()[:240]}"
    return True, f"Exported {output_path.name} ({format_bytes(output_path.stat().st_size)})"


# --- Cross-Platform Parity Helpers (Reframe, Stitch, Silence Trim, Vault Sessions/Diff, AI Pipeline) ---


def compute_reframe_crop(
    width: int,
    height: int,
    aspect: str = "9:16",
    focus_x: float = 0.5,
    focus_y: float = 0.5,
) -> dict[str, int]:
    src_w = max(1, int(width))
    src_h = max(1, int(height))
    aspect_clean = aspect.strip()
    ratios: dict[str, float] = {
        "9:16": 9.0 / 16.0,
        "1:1": 1.0,
        "4:5": 4.0 / 5.0,
        "16:9": 16.0 / 9.0,
    }
    target_ratio = ratios.get(aspect_clean, 9.0 / 16.0)
    src_ratio = float(src_w) / float(src_h)
    if src_ratio > target_ratio:
        crop_h = src_h
        crop_w = max(1, min(src_w, int(round(src_h * target_ratio))))
    else:
        crop_w = src_w
        crop_h = max(1, min(src_h, int(round(src_w / target_ratio))))
    fx = max(0.0, min(1.0, float(focus_x)))
    fy = max(0.0, min(1.0, float(focus_y)))
    x = max(0, min(src_w - crop_w, int(round(fx * src_w - crop_w / 2.0))))
    y = max(0, min(src_h - crop_h, int(round(fy * src_h - crop_h / 2.0))))
    return {"x": x, "y": y, "width": crop_w, "height": crop_h}


def build_pipeline_from_prompt(
    prompt: str,
    existing_shortcuts: Optional[set[str]] = None,
) -> PipelineDefinition:
    lower = prompt.lower()
    steps: list[str] = ["capture_window" if "window" in lower else "capture_region"]
    if any(k in lower for k in ("redact", "secret", "pii")):
        steps.append("redact_pii")
    if any(k in lower for k in ("ocr", "text")):
        steps.append("ocr_extract")
    steps.append("save_vault")
    destination = "local"
    if "onedrive" in lower:
        destination = "onedrive"
        steps.append("upload_destination")
    elif "google drive" in lower or "drive" in lower:
        destination = "google-drive"
        steps.append("upload_destination")
    elif "dropbox" in lower:
        destination = "dropbox"
        steps.append("upload_destination")
    elif "s3" in lower or "r2" in lower:
        destination = "s3"
        steps.append("upload_destination")
    if "link" in lower or "copy" in lower:
        steps.append("copy_clipboard")
    used = existing_shortcuts or set()
    candidates = ("Ctrl+Shift+2", "Ctrl+Shift+6", "Ctrl+Shift+7", "Ctrl+Shift+8", "Ctrl+Shift+9")
    shortcut = next((c for c in candidates if c not in used), "Ctrl+Shift+9")
    return PipelineDefinition(
        id=f"ai-pipe-{uuid.uuid4().hex[:6]}",
        name="AI Custom Pipeline",
        enabled=True,
        shortcut=shortcut,
        steps=steps,
        destination_provider_id=destination,
    )


def stitch_images(
    paths: list[Path],
    output_path: Path,
    direction: str = "vertical",
) -> tuple[Path, int, int]:
    if not has_pillow():
        raise RuntimeError("Pillow (python3-pil) is required for scroll-stitch.")
    if not paths:
        raise ValueError("At least one image path is required for scroll-stitch.")
    from PIL import Image  # type: ignore[import-not-found]

    images = [Image.open(p).convert("RGBA") for p in paths]
    try:
        horiz = direction.strip().lower() == "horizontal"
        if horiz:
            total_w = sum(im.width for im in images)
            max_h = max(im.height for im in images)
            canvas = Image.new("RGBA", (total_w, max_h), (0, 0, 0, 0))
            offset_x = 0
            for im in images:
                canvas.paste(im, (offset_x, 0))
                offset_x += im.width
        else:
            max_w = max(im.width for im in images)
            # Deduplicate identical leading header rows across consecutive bands (FNV-1a-style hash check)
            row_hashes_prev: list[bytes] = []
            cropped_bands: list[Any] = []
            for idx, im in enumerate(images):
                if idx == 0:
                    cropped_bands.append(im)
                    row_hashes_prev = [im.crop((0, y, im.width, y + 1)).tobytes() for y in range(min(im.height, 120))]
                else:
                    skip = 0
                    limit = min(len(row_hashes_prev), im.height)
                    while skip < limit and im.crop((0, skip, im.width, skip + 1)).tobytes() == row_hashes_prev[skip]:
                        skip += 1
                    band = im.crop((0, skip, im.width, im.height)) if skip > 0 and skip < im.height else im
                    cropped_bands.append(band)
                    row_hashes_prev = [im.crop((0, y, im.width, y + 1)).tobytes() for y in range(min(im.height, 120))]
            total_h = sum(b.height for b in cropped_bands)
            canvas = Image.new("RGBA", (max_w, max(1, total_h)), (0, 0, 0, 0))
            offset_y = 0
            for b in cropped_bands:
                canvas.paste(b, (0, offset_y))
                offset_y += b.height
        output_path.parent.mkdir(parents=True, exist_ok=True)
        canvas.save(output_path, format="PNG")
        return output_path, canvas.width, canvas.height
    finally:
        for im in images:
            im.close()


def trim_video_silence(
    input_path: Path,
    output_path: Path,
    threshold_db: float = -42.0,
    min_silence_sec: float = 0.6,
) -> tuple[bool, str]:
    if shutil.which("ffmpeg") is None:
        return False, "ffmpeg is not installed (install ffmpeg)."
    if not input_path.exists():
        return False, f"Input video not found: {input_path}"
    output_path.parent.mkdir(parents=True, exist_ok=True)
    af = f"silenceremove=stop_periods=-1:stop_duration={max(0.1, min_silence_sec):.2f}:stop_threshold={threshold_db:.1f}dB"
    res = subprocess.run(
        ["ffmpeg", "-y", "-i", str(input_path), "-af", af, "-c:v", "copy", str(output_path)],
        capture_output=True,
        text=True,
        check=False,
    )
    if res.returncode != 0:
        return False, f"ffmpeg silence trim failed: {res.stderr.strip()[:240]}"
    return True, f"Trimmed {output_path.name} ({format_bytes(output_path.stat().st_size)})"


class VaultSession(TypedDict):
    app: str
    count: int
    total_bytes: int
    entry_ids: list[str]


def group_vault_sessions(entries: list[VaultEntry]) -> list[VaultSession]:
    grouped: list[VaultSession] = []
    current: dict[tuple[bool, str], tuple[datetime, VaultSession]] = {}
    timed: list[tuple[datetime, VaultEntry]] = []
    for e in entries:
        try:
            created = datetime.fromisoformat(e.created_at_iso.replace("Z", "+00:00")).astimezone(timezone.utc)
        except ValueError:
            created = datetime.min.replace(tzinfo=timezone.utc)
        timed.append((created, e))
    for at, e in sorted(timed, key=lambda row: row[0], reverse=True):
        label = e.session_name or e.app_name.strip() or "General"
        key = (bool(e.session_name), label)
        last = current.get(key)
        if last is None or (not e.session_name and last[0] - at > timedelta(minutes=30)):
            group = VaultSession(app=label, count=0, total_bytes=0, entry_ids=[])
            grouped.append(group)
        else:
            group = last[1]
        group["entry_ids"].append(e.id)
        group["count"] += 1
        group["total_bytes"] += e.byte_count
        current[key] = (at, group)
    return grouped


def diff_vault_entries(left: VaultEntry, right: VaultEntry) -> dict[str, Any]:
    left_lines = set(ln.strip() for ln in left.ocr_text.splitlines() if ln.strip())
    right_lines = set(ln.strip() for ln in right.ocr_text.splitlines() if ln.strip())
    return {
        "left_id": left.id,
        "right_id": right.id,
        "byte_delta": right.byte_count - left.byte_count,
        "same_hash": left.sha256 == right.sha256 and bool(left.sha256),
        "ocr_added": sorted(right_lines - left_lines),
        "ocr_removed": sorted(left_lines - right_lines),
        "tags_added": sorted(set(right.tags) - set(left.tags)),
        "tags_removed": sorted(set(left.tags) - set(right.tags)),
    }
