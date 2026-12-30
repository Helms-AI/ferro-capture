#!/usr/bin/env python3
"""Pure-Python state stores, OS services, image editor, and video helpers for FerroCapture Linux.

Zero GTK/GUI dependency — 100% unit-testable headless on both macOS and Linux.
"""
from __future__ import annotations

import hashlib
import json
import os
import re
import shutil
import subprocess
import urllib.error
import urllib.request
import uuid
from dataclasses import asdict, dataclass, field
from datetime import datetime, timezone
from pathlib import Path
from threading import Lock
from typing import Any, Callable, Optional
from urllib.parse import quote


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
    return base / "ferro-capture"


def default_vault_dir() -> Path:
    return Path.home() / "Pictures" / "FerroCapture"


def default_applications_dir() -> Path:
    xdg = os.environ.get("XDG_DATA_HOME", "").strip()
    base = Path(xdg) if xdg else (Path.home() / ".local" / "share")
    return base / "applications"


def _atomic_write_json(path: Path, data: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(data, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    os.replace(tmp, path)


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


# --- Persistent Application Settings ---


@dataclass
class AppSettings:
    keep_in_tray: bool = True
    show_tray_shortcuts: bool = True
    open_in_editor_after_capture: bool = True
    auto_copy_to_clipboard: bool = True
    auto_copy_video_to_clipboard: bool = True
    include_window_shadow: bool = True
    default_image_format: str = "PNG"
    filename_template: str = "{date}_{time}_{app}.{ext}"
    video_codec: str = "H.264"
    video_fps: int = 30
    separate_audio_tracks: bool = True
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
            merged[key] = raw.get(key, default_val)
        return AppSettings(**merged)

    def save(self, settings: AppSettings) -> None:
        _atomic_write_json(self.path, asdict(settings))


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
            auto_redact_pii=bool(raw.get("auto_redact_pii", raw.get("autoRedactPii", True))),
            pulse_tray_on_activity=bool(raw.get("pulse_tray_on_activity", raw.get("pulseTrayOnActivity", True))),
            allow_upload=bool(raw.get("allow_upload", raw.get("allowUpload", False))),
            allow_av=bool(raw.get("allow_av", raw.get("allowAv", False))),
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


def _sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        while True:
            chunk = fh.read(65536)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest()


class LocalVaultStore:
    def __init__(self, state_dir: Optional[Path] = None, vault_dir: Optional[Path] = None) -> None:
        self.state_dir = state_dir if state_dir is not None else default_state_dir()
        self.vault_dir = vault_dir if vault_dir is not None else default_vault_dir()
        self.index_path = self.state_dir / "vault.json"
        self._lock = Lock()

    def _load_unlocked(self) -> list[VaultEntry]:
        if not self.index_path.exists():
            return []
        try:
            raw = json.loads(self.index_path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            return []
        if not isinstance(raw, list):
            return []
        entries: list[VaultEntry] = []
        for item in raw:
            if not isinstance(item, dict):
                continue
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
                    )
                )
            except (KeyError, ValueError, TypeError):
                continue
        return entries

    def _save_unlocked(self, entries: list[VaultEntry]) -> None:
        _atomic_write_json(self.index_path, [asdict(e) for e in entries])

    def list_entries(self) -> list[VaultEntry]:
        with self._lock:
            return self._load_unlocked()

    def get(self, entry_id: str) -> Optional[VaultEntry]:
        with self._lock:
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
        with self._lock:
            entries = self._load_unlocked()
            entries.insert(0, entry)
            self._save_unlocked(entries)
        return entry

    def sync_vault_dir(self) -> int:
        """Index any unindexed image/video files present inside `vault_dir`."""
        if not self.vault_dir.exists():
            return 0
        added = 0
        with self._lock:
            entries = self._load_unlocked()
            known_paths = {e.file_path for e in entries}
            for child in sorted(self.vault_dir.iterdir(), key=lambda p: p.stat().st_mtime if p.exists() else 0, reverse=True):
                if not child.is_file():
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
        q = query.strip().lower()
        t = media_type.strip().lower()
        p = provider.strip().lower()
        results: list[VaultEntry] = []
        for entry in self.list_entries():
            if t and t != "all" and entry.kind.lower() != t:
                continue
            if p and entry.provider_id.lower() != p:
                continue
            if q:
                hay = " ".join([entry.file_name, entry.app_name, entry.ocr_text, " ".join(entry.tags)]).lower()
                if q not in hay:
                    continue
            results.append(entry)
        return results

    def add_tags(self, entry_id: str, new_tags: list[str]) -> Optional[VaultEntry]:
        cleaned = [t.strip() for t in new_tags if t.strip()]
        with self._lock:
            entries = self._load_unlocked()
            for entry in entries:
                if entry.id == entry_id:
                    existing = set(entry.tags)
                    for tag in cleaned:
                        if tag not in existing:
                            entry.tags.append(tag)
                            existing.add(tag)
                    self._save_unlocked(entries)
                    return entry
            return None

    def set_remote_link(self, entry_id: str, provider_id: str, link: Optional[str]) -> Optional[VaultEntry]:
        with self._lock:
            entries = self._load_unlocked()
            for entry in entries:
                if entry.id == entry_id:
                    entry.provider_id = provider_id
                    entry.remote_link = link
                    self._save_unlocked(entries)
                    return entry
            return None

    def remove_entry(self, entry_id: str, delete_file: bool = True) -> bool:
        with self._lock:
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
            if delete_file:
                p = Path(target.file_path)
                if p.exists():
                    if shutil.which("gio") is not None:
                        res = subprocess.run(["gio", "trash", str(p)], capture_output=True, text=True, check=False)
                        if res.returncode != 0 and p.exists():
                            p.unlink(missing_ok=True)
                    else:
                        p.unlink(missing_ok=True)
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
