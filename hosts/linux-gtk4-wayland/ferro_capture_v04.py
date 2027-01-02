#!/usr/bin/env python3
"""FerroCapture Linux v0.4.0 parity engines (pure Python + stdlib sqlite3 FTS5 + optional Pillow).

Provides:
- SQLite FTS5 semantic vault index (`VaultIndexFts5`) + 64-bit `dHash` near-duplicate detection
- Visual pixel-diff & heatmap generator (`compare_images_pixel_diff`)
- Screen wait-for-change polling helper (`wait_for_display_change`)
- JSON-driven batch image annotation (`annotate_image_file`)
- Retention planner & safe executor (`RetentionPolicy`, `plan_vault_retention`, `execute_vault_retention`)
- 1-click Recording -> SOP / PR Walkthrough / Bug Ticket Markdown generator (`generate_workflow_document`)
- Replay Co-Pilot PII-scrubbed analysis (`analyze_replay_ai`)
- Append-only JSONL `CaptureEventBus` (`events.jsonl`) + allowlisted non-shell hook runner
- Watch-folder auto-ingest (`scan_watch_folder_once`) with SHA-256 deduplication
- Smart clipboard format presets & context-aware auto-pipeline matcher
"""
from __future__ import annotations

import hashlib
import json
import os
import re
import sqlite3
import subprocess
import time
import uuid
from contextlib import closing
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path
from threading import Lock
from typing import Any, Callable, Optional

import ferro_capture_state as state

CLIPBOARD_FORMAT_PRESETS: tuple[str, ...] = (
    "raw_image",
    "markdown_image",
    "markdown_table",
    "csv_table",
    "plain_ocr",
)


# --- 64-bit Perceptual dHash ---


def compute_dhash(image_path: Path) -> str:
    """Compute a 64-bit horizontal gradient difference hash (16 hex chars)."""
    if not image_path.exists():
        return "0" * 16
    if state.has_pillow():
        try:
            from PIL import Image  # type: ignore[import-not-found]

            with Image.open(image_path) as im:
                small = im.convert("L").resize((9, 8))
                pixels = list(small.getdata())
                bits = 0
                for row in range(8):
                    base = row * 9
                    for col in range(8):
                        if pixels[base + col] > pixels[base + col + 1]:
                            bits |= 1 << (row * 8 + col)
                return f"{bits:016x}"
        except Exception:
            pass
    # Fallback when Pillow is absent or image header is invalid/truncated
    return hashlib.sha256(image_path.read_bytes()).hexdigest()[:16]


def hamming_distance(hex_a: str, hex_b: str) -> int:
    try:
        return (int(hex_a, 16) ^ int(hex_b, 16)).bit_count()
    except ValueError:
        return 64


# --- SQLite FTS5 Vault Index & Near-Duplicate Clustering ---


class VaultIndexFts5:
    def __init__(self, db_path: Optional[Path] = None) -> None:
        self.db_path = db_path if db_path is not None else (state.default_state_dir() / "vault_fts.sqlite")
        self._lock = Lock()
        self._ensure_schema()

    def _connect(self) -> sqlite3.Connection:
        self.db_path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        conn = sqlite3.connect(str(self.db_path))
        conn.row_factory = sqlite3.Row
        return conn

    def _ensure_schema(self) -> None:
        with self._lock, closing(self._connect()) as conn, conn:
            self.db_path.chmod(0o600)
            conn.execute("CREATE TABLE IF NOT EXISTS vault_revisions (id TEXT PRIMARY KEY, revision INTEGER, modified INTEGER)")
            conn.execute(
                """
                CREATE VIRTUAL TABLE IF NOT EXISTS vault_fts USING fts5(
                    id UNINDEXED,
                    file_name,
                    app_name,
                    ocr_text,
                    tags,
                    window_title
                )
                """
            )
            conn.execute(
                """
                CREATE TABLE IF NOT EXISTS vault_hashes (
                    id TEXT PRIMARY KEY,
                    dhash TEXT NOT NULL,
                    width INTEGER NOT NULL DEFAULT 0,
                    height INTEGER NOT NULL DEFAULT 0
                )
                """
            )

    def reconcile(self, entries: list[state.VaultEntry]) -> None:
        live = {entry.id for entry in entries}
        with self._lock, closing(self._connect()) as conn, conn:
            existing = {row[0] for row in conn.execute("SELECT id FROM vault_fts UNION SELECT id FROM vault_hashes")}
            versions = {row[0]: (row[1], row[2]) for row in conn.execute("SELECT id, revision, modified FROM vault_revisions")}
            stale = [(item,) for item in (existing | versions.keys()) - live]
            conn.executemany("DELETE FROM vault_fts WHERE id = ?", stale)
            conn.executemany("DELETE FROM vault_hashes WHERE id = ?", stale)
            conn.executemany("DELETE FROM vault_revisions WHERE id = ?", stale)
        for entry in entries:
            if entry.id in existing and versions.get(entry.id) == (entry.revision, self._modified(Path(entry.file_path))):
                continue
            detail = " ".join([entry.display_title, entry.session_name, entry.notes]).strip()
            self.index_entry(entry, window_title=detail)

    @staticmethod
    def _modified(path: Path) -> int:
        try:
            return path.stat().st_mtime_ns
        except OSError:
            return -1

    def index_current(self, vault: state.LocalVaultStore, entry: state.VaultEntry) -> None:
        with vault.index_snapshot() as entries:
            if entry in entries:
                self.index_entry(entry, window_title=" ".join([entry.display_title, entry.session_name, entry.notes]).strip())

    def index_entry(
        self,
        entry: state.VaultEntry,
        image_path: Optional[Path] = None,
        window_title: str = "",
    ) -> None:
        tags_str = " ".join(entry.tags)
        src = image_path if image_path is not None else Path(entry.file_path)
        modified = self._modified(src)
        dhash = ""
        width = 0
        height = 0
        if src.is_file() and src.suffix.lower() in state.IMAGE_EXTENSIONS:
            dhash = compute_dhash(src)
            if state.has_pillow():
                from PIL import Image  # type: ignore[import-not-found]

                try:
                    with Image.open(src) as im:
                        width, height = im.size
                except OSError:
                    pass

        with self._lock, closing(self._connect()) as conn, conn:
            conn.execute("INSERT OR REPLACE INTO vault_revisions (id, revision, modified) VALUES (?, ?, ?)",
                         (entry.id, entry.revision, modified))
            conn.execute("DELETE FROM vault_fts WHERE id = ?", (entry.id,))
            conn.execute(
                "INSERT INTO vault_fts (id, file_name, app_name, ocr_text, tags, window_title) VALUES (?, ?, ?, ?, ?, ?)",
                (entry.id, entry.file_name, entry.app_name, entry.ocr_text, tags_str, window_title),
            )
            if not dhash:
                conn.execute("DELETE FROM vault_hashes WHERE id = ?", (entry.id,))
            else:
                conn.execute(
                    """
                    INSERT INTO vault_hashes (id, dhash, width, height)
                    VALUES (?, ?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET dhash = excluded.dhash, width = excluded.width, height = excluded.height
                    """,
                    (entry.id, dhash, width, height),
                )

    def search(self, query: str, limit: int = 25) -> list[dict[str, Any]]:
        tokens = [re.sub(r"[^A-Za-z0-9_]+", "", t) for t in query.strip().split()]
        tokens = [t for t in tokens if t]
        if not tokens:
            return []
        fts_query = " OR ".join(f"{t}*" for t in tokens)
        with self._lock, closing(self._connect()) as conn, conn:
            rows = conn.execute(
                """
                SELECT id, file_name, app_name, ocr_text, tags, window_title, bm25(vault_fts) AS rank
                FROM vault_fts
                WHERE vault_fts MATCH ?
                ORDER BY rank
                LIMIT ?
                """,
                (fts_query, max(1, int(limit))),
            ).fetchall()
        return [
            {
                "id": str(r["id"]),
                "file_name": str(r["file_name"]),
                "app_name": str(r["app_name"]),
                "ocr_text": str(r["ocr_text"]),
                "tags": str(r["tags"]).split() if r["tags"] else [],
                "window_title": str(r["window_title"]),
                "score": round(float(abs(r["rank"])), 4),
            }
            for r in rows
        ]

    def find_near_duplicates(self, max_distance: int = 6) -> list[dict[str, Any]]:
        with self._lock, closing(self._connect()) as conn, conn:
            rows = conn.execute("SELECT id, dhash, width, height FROM vault_hashes ORDER BY id").fetchall()
        items = [{"id": str(r["id"]), "dhash": str(r["dhash"]), "width": int(r["width"]), "height": int(r["height"])} for r in rows]
        visited: set[str] = set()
        clusters: list[dict[str, Any]] = []
        for i, base in enumerate(items):
            if base["id"] in visited:
                continue
            members = [base["id"]]
            for other in items[i + 1 :]:
                if other["id"] in visited:
                    continue
                if hamming_distance(base["dhash"], other["dhash"]) <= max_distance:
                    members.append(other["id"])
                    visited.add(other["id"])
            if len(members) > 1:
                visited.add(base["id"])
                clusters.append({"representative_id": base["id"], "dhash": base["dhash"], "member_ids": members})
        return clusters


# --- Visual Pixel-Diff & Heatmap ---


def compare_images_pixel_diff(
    baseline_path: Path,
    candidate_path: Path,
    pixel_threshold: int = 12,
    max_diff_percent: float = 1.0,
    heatmap_path: Optional[Path] = None,
) -> dict[str, Any]:
    if not baseline_path.exists() or not candidate_path.exists():
        raise FileNotFoundError("Both baseline and candidate image paths must exist.")
    if not state.has_pillow():
        b_bytes = baseline_path.read_bytes()
        c_bytes = candidate_path.read_bytes()
        same = b_bytes == c_bytes
        diff_pct = 0.0 if same else 100.0
        return {
            "diff_percent": diff_pct,
            "changed_pixel_count": 0 if same else 1,
            "total_pixel_count": 1,
            "passed": diff_pct <= max_diff_percent,
            "max_diff_percent": max_diff_percent,
            "heatmap_path": None,
        }

    from PIL import Image  # type: ignore[import-not-found]

    with Image.open(baseline_path) as left_im, Image.open(candidate_path) as right_im:
        left = left_im.convert("RGB")
        right = right_im.convert("RGB")
        if right.size != left.size:
            right = right.resize(left.size)
        w, h = left.size
        lp = list(left.getdata())
        rp = list(right.getdata())
        total = max(1, w * h)
        changed = 0
        heat_pixels: list[tuple[int, int, int]] = [] if heatmap_path is not None else []
        for idx in range(total):
            lr, lg, lb = lp[idx]
            rr, rg, rb = rp[idx]
            delta = max(abs(lr - rr), abs(lg - rg), abs(lb - rb))
            if delta > pixel_threshold:
                changed += 1
                if heatmap_path is not None:
                    heat_pixels.append((255, max(0, 200 - delta), 40))
            elif heatmap_path is not None:
                gray = (lr + lg + lb) // 6
                heat_pixels.append((gray, gray, gray))
        diff_pct = round((float(changed) / float(total)) * 100.0, 4)
        out_heat: Optional[str] = None
        if heatmap_path is not None:
            heatmap_path.parent.mkdir(parents=True, exist_ok=True)
            hm = Image.new("RGB", (w, h))
            hm.putdata(heat_pixels)
            hm.save(heatmap_path, format="PNG")
            out_heat = str(heatmap_path)
        return {
            "diff_percent": diff_pct,
            "changed_pixel_count": changed,
            "total_pixel_count": total,
            "passed": diff_pct <= max_diff_percent,
            "max_diff_percent": max_diff_percent,
            "heatmap_path": out_heat,
        }


def wait_for_display_change(
    capture_fn: Callable[[Path], Path],
    work_dir: Path,
    threshold_percent: float = 0.5,
    timeout_sec: float = 10.0,
    interval_sec: float = 0.25,
) -> dict[str, Any]:
    work_dir.mkdir(parents=True, exist_ok=True)
    baseline = capture_fn(work_dir / "baseline.png")
    base_bytes = baseline.read_bytes() if baseline.exists() else b""
    deadline = time.monotonic() + max(0.05, timeout_sec)
    attempts = 0
    while time.monotonic() <= deadline:
        time.sleep(max(0.01, interval_sec))
        attempts += 1
        cand = capture_fn(work_dir / "candidate.png")
        if cand.exists() and cand.read_bytes() == base_bytes:
            continue
        if state.has_pillow():
            try:
                diff = compare_images_pixel_diff(baseline, cand, max_diff_percent=threshold_percent)
                if diff["diff_percent"] >= threshold_percent:
                    return {
                        "changed": True,
                        "attempts": attempts,
                        "diff_percent": diff["diff_percent"],
                        "path": str(cand),
                    }
            except Exception:
                return {"changed": True, "attempts": attempts, "diff_percent": 100.0, "path": str(cand)}
        else:
            return {"changed": True, "attempts": attempts, "diff_percent": 100.0, "path": str(cand)}
    return {"changed": False, "attempts": attempts, "diff_percent": 0.0, "path": str(baseline)}


# --- JSON-driven Image Annotation ---


def annotate_image_file(
    source_path: Path,
    output_path: Path,
    annotations: list[dict[str, Any]],
    image_format: str = "PNG",
    drop_shadow: bool = False,
    crop_norm: Optional[tuple[float, float, float, float]] = None,
) -> Path:
    doc = state.ImageDocument.from_file(source_path)
    doc.drop_shadow = drop_shadow
    if crop_norm is not None:
        doc.set_crop(crop_norm)
    for item in annotations:
        doc.add_annotation(
            state.ImageAnnotation(
                kind=str(item.get("kind", "rect")),
                x1=float(item.get("x1", 0.0)),
                y1=float(item.get("y1", 0.0)),
                x2=float(item.get("x2", 0.2)),
                y2=float(item.get("y2", 0.2)),
                color=str(item.get("color", "#dc2626")),
                stroke_width=int(item.get("stroke_width", 4)),
                text=str(item.get("text", "")),
            )
        )
    return doc.export(output_path, image_format=image_format)


# --- Retention Planner ---


@dataclass(frozen=True)
class RetentionPolicy:
    max_age_days: int = 90
    max_total_bytes: Optional[int] = None
    protect_pinned_and_tagged: bool = True
    uploaded_only: bool = True


def plan_vault_retention(
    entries: list[state.VaultEntry],
    policy: RetentionPolicy,
    now: Optional[datetime] = None,
    vault_dir: Optional[Path] = None,
) -> dict[str, Any]:
    """Files outside `vault_dir` are only linked, so cleanup leaves them alone."""
    ref_now = now if now is not None else datetime.now(timezone.utc)
    delete_ids: list[str] = []
    protected_ids: list[str] = []
    reclaimable_bytes = 0
    kept: list[state.VaultEntry] = []

    for entry in entries:
        # Only a share link proves an upload: the provider is also set when an upload fails.
        is_protected = (
            entry.is_kept
            or (vault_dir is not None and not state.is_owned_file(entry.file_path, vault_dir))
            or (policy.protect_pinned_and_tagged and bool(entry.tags))
            or (policy.uploaded_only and not entry.remote_link)
        )
        if is_protected:
            protected_ids.append(entry.id)
            kept.append(entry)
            continue
        expired = False
        if policy.max_age_days >= 0 and entry.created_at_iso:
            try:
                created = datetime.fromisoformat(entry.created_at_iso.replace("Z", "+00:00"))
                if (ref_now - created).total_seconds() > policy.max_age_days * 86400:
                    expired = True
            except ValueError:
                expired = False
        if expired:
            delete_ids.append(entry.id)
            reclaimable_bytes += entry.byte_count
        else:
            kept.append(entry)

    if policy.max_total_bytes is not None and policy.max_total_bytes >= 0:
        kept_sorted = sorted(kept, key=lambda e: e.created_at_iso, reverse=True)
        running_bytes = 0
        for entry in kept_sorted:
            if entry.id in protected_ids:
                running_bytes += entry.byte_count
                continue
            if running_bytes + entry.byte_count > policy.max_total_bytes:
                if entry.id not in delete_ids:
                    delete_ids.append(entry.id)
                    reclaimable_bytes += entry.byte_count
            else:
                running_bytes += entry.byte_count

    return {
        "delete_ids": delete_ids,
        "revisions": {entry.id: entry.revision for entry in entries},
        "protected_ids": protected_ids,
        "reclaimable_bytes": reclaimable_bytes,
        "total_scanned": len(entries),
        "policy": {
            "max_age_days": policy.max_age_days,
            "max_total_bytes": policy.max_total_bytes,
            "protect_pinned_and_tagged": policy.protect_pinned_and_tagged,
            "uploaded_only": policy.uploaded_only,
        },
    }


def execute_vault_retention(
    plan: dict[str, Any],
    vault: state.LocalVaultStore,
    dry_run: bool = True,
) -> dict[str, Any]:
    deleted = 0
    if not dry_run:
        revisions = plan.get("revisions")
        for eid in plan.get("delete_ids", []):
            if not isinstance(revisions, dict) or type(revisions.get(eid)) is not int:
                raise ValueError("Run a fresh cleanup preview before removing captures.")
            if vault.remove_entry(str(eid), delete_file=True, revision=revisions[eid]):
                deleted += 1
    return {**plan, "dry_run": dry_run, "deleted_count": deleted}


# --- Recording -> SOP / PR Walkthrough / Bug Ticket ---


def generate_workflow_document(
    fmt: str = "sop",
    app_name: str = "FerroCapture",
    notes: str = "",
    video_path: Optional[Path] = None,
) -> dict[str, Any]:
    clean_fmt = fmt.strip().lower()
    if clean_fmt not in ("sop", "pr", "bug"):
        clean_fmt = "sop"
    scrubbed = state.scan_pii(notes)
    meta_line = ""
    if video_path is not None and video_path.exists():
        meta = state.probe_video_metadata(video_path)
        meta_line = f"- Clip: `{video_path.name}` ({meta.width}x{meta.height}, {meta.duration_seconds:.1f}s, {state.format_bytes(meta.byte_count)})"
    lines = [ln.strip() for ln in scrubbed.redacted_text.splitlines() if ln.strip()]
    steps = lines if lines else ["Review captured recording and verify reproduction steps."]
    step_md = "\n".join(f"{i + 1}. {s}" for i, s in enumerate(steps))

    if clean_fmt == "pr":
        md = f"## PR Walkthrough — {app_name}\n\n{meta_line}\n\n### Changes Demonstrated\n{step_md}\n\n### Privacy\n- PII redacted: {scrubbed.finding_count}\n"
    elif clean_fmt == "bug":
        md = f"## Bug Ticket — {app_name}\n\n{meta_line}\n\n### Reproduction Steps\n{step_md}\n\n### Privacy\n- PII redacted: {scrubbed.finding_count}\n"
    else:
        md = f"## Standard Operating Procedure — {app_name}\n\n{meta_line}\n\n### Steps\n{step_md}\n\n### Privacy\n- PII redacted: {scrubbed.finding_count}\n"
    return {
        "format": clean_fmt,
        "app_name": app_name,
        "pii_redacted": scrubbed.finding_count,
        "steps": steps,
        "markdown": md.strip() + "\n",
    }


# --- Replay Co-Pilot AI ---


def analyze_replay_ai(
    text: str = "",
    prompt: str = "What just happened and why did it fail?",
    offline_only: bool = True,
    model: str = "qwen2.5vl",
    endpoint: str = "http://127.0.0.1:11434",
) -> dict[str, Any]:
    scrubbed = state.scan_pii(text)
    error_lines = [
        ln.strip()
        for ln in scrubbed.redacted_text.splitlines()
        if any(k in ln.lower() for k in ("error", "panic", "exception", "fatal", "traceback", "failed"))
    ]
    res = state.analyze_text_ai(
        mode="stacktrace-pack",
        text=f"{prompt}\n{scrubbed.redacted_text}",
        offline_only=offline_only,
        model=model,
        endpoint=endpoint,
    )
    return {
        "summary": res.summary,
        "error_lines": error_lines[:12],
        "pii_finding_count": scrubbed.finding_count,
        "used_offline_fallback": res.backend == "offline-deterministic",
        "backend": res.backend,
        "proposals": list(res.proposals),
    }


# --- Append-Only JSONL Event Bus (`events.jsonl`) ---


class CaptureEventBus:
    def __init__(self, path: Optional[Path] = None) -> None:
        self.path = path if path is not None else (state.default_state_dir() / "events.jsonl")
        self._lock = Lock()

    def emit(self, event_kind: str, payload: dict[str, Any]) -> dict[str, Any]:
        safe_payload_json = state.scan_pii(json.dumps(payload)).redacted_text
        evt: dict[str, Any] = {
            "schema_version": 1,
            "event_id": f"evt-{uuid.uuid4().hex[:10]}",
            "kind": event_kind,
            "timestamp": datetime.now(timezone.utc).isoformat(),
            "payload": json.loads(safe_payload_json),
        }
        line = json.dumps(evt) + "\n"
        with self._lock:
            self.path.parent.mkdir(parents=True, exist_ok=True)
            fd = os.open(str(self.path), os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
            try:
                os.write(fd, line.encode("utf-8"))
            finally:
                os.close(fd)
        return evt

    def read_recent(self, limit: int = 50) -> list[dict[str, Any]]:
        if not self.path.exists() or limit <= 0:
            return []
        lines = self.path.read_text(encoding="utf-8").splitlines()
        out: list[dict[str, Any]] = []
        for raw in reversed(lines):
            if len(out) >= limit:
                break
            raw = raw.strip()
            if not raw:
                continue
            try:
                out.append(json.loads(raw))
            except json.JSONDecodeError:
                continue
        return out


# --- Watch-Folder Auto-Ingest ---


def scan_watch_folder_once(
    folder: Path,
    vault: state.LocalVaultStore,
    event_bus: Optional[CaptureEventBus] = None,
) -> list[state.VaultEntry]:
    if not folder.exists() or not folder.is_dir():
        return []
    existing_hashes = {e.sha256 for e in vault.list_entries() if e.sha256}
    ingested: list[state.VaultEntry] = []
    for child in sorted(folder.iterdir()):
        if not child.is_file():
            continue
        ext = child.suffix.lower()
        if ext not in state.IMAGE_EXTENSIONS and ext not in state.VIDEO_EXTENSIONS:
            continue
        digest = hashlib.sha256(child.read_bytes()).hexdigest()
        if digest in existing_hashes:
            continue
        kind = "gif" if ext == ".gif" else ("video" if ext in state.VIDEO_EXTENSIONS else "image")
        entry = vault.add_file(child, kind=kind, app_name="WatchFolder")
        existing_hashes.add(digest)
        ingested.append(entry)
        if event_bus is not None:
            event_bus.emit("watch.ingested", {"id": entry.id, "file_name": entry.file_name, "folder": str(folder)})
    return ingested


def run_allowlisted_hook(executable: Path, event: dict[str, Any], allowlist: list[str]) -> bool:
    resolved = str(executable.resolve())
    if resolved not in allowlist or not executable.exists() or not os.access(resolved, os.X_OK):
        return False
    res = subprocess.run(
        [resolved],
        input=json.dumps(event).encode("utf-8"),
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        timeout=5.0,
        check=False,
    )
    return res.returncode == 0
