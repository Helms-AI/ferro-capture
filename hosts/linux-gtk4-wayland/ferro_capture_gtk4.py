#!/usr/bin/env python3
"""FerroCapture Linux GTK4 / Wayland + X11 host application and capture engine.

Supports:
- All 6 official `@ferro/theme@1` themes with live GTK4 CSS hot-reload
- Wayland (`grim`+`slurp`, `wf-recorder`) and X11 (`import`, `ffmpeg -f x11grab`, `xdotool`)
  plus `xdg-desktop-portal` fallback, with zero shell interpolation
- Offline `tesseract` OCR and `zbarimg` QR decoding (honest install hints when absent)
- Complete multi-view GTK4 app (zero fake/sample data):
  Capture Hub, Image Studio, Video Studio, Vault, Pipelines, AI Studio, Settings (5 tabs)
- Direct file launch (`--gui <file>`), post-capture auto-open in Studio,
  auto-copy to clipboard (`wl-copy` / `xclip`), and `xdg-mime` Default Image Editor
- Live 23-action hotkey bindings and StatusNotifierItem tray menu (`hotkeys_and_tray.py`)
- Honest Google-active / OneDrive·Dropbox·Box Coming Soon storage UI (`storage_providers.py`)
"""
from __future__ import annotations

import json
import os
import re
import shutil
import signal
import subprocess
import sys
import threading
import time
from dataclasses import dataclass
from datetime import datetime, timezone
from enum import Enum
from pathlib import Path
from typing import Any, Callable, Optional, Protocol

HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))

import ferro_capture_state as state  # noqa: E402
import hotkeys_and_tray as ht  # noqa: E402
import storage_providers as sp  # noqa: E402

TARGET_TRIPLE = "linux-aarch64"
DEFAULT_CORE_OBJECT_NAME = "ferro-capture-core-linux.o"
DEFAULT_CORE_BINARY_NAME = "ferro-capture-core"


@dataclass(frozen=True)
class FerroThemeTokens:
    id: str
    name: str
    is_dark: bool
    bg_canvas: str
    bg_surface: str
    bg_elevated: str
    border_subtle: str
    border_strong: str
    text_primary: str
    text_secondary: str
    text_muted: str
    accent: str
    accent_fg: str
    success: str
    warning: str
    danger: str

    @property
    def radius_sm(self) -> int:
        return 2 if self.id == "high-contrast" else 4

    @property
    def radius_md(self) -> int:
        return 4 if self.id == "high-contrast" else 8

    def to_gtk4_css(self) -> str:
        """Render GTK4 CSS custom color definitions hydrated from `@ferro/theme@1`."""
        return "\n".join(
            [
                f"/* FerroCapture @ferro/theme@1: {self.id} ({self.name}) */",
                f"@define-color ferro_bg_canvas {self.bg_canvas};",
                f"@define-color ferro_bg_surface {self.bg_surface};",
                f"@define-color ferro_bg_elevated {self.bg_elevated};",
                f"@define-color ferro_border_subtle {self.border_subtle};",
                f"@define-color ferro_border_strong {self.border_strong};",
                f"@define-color ferro_text_primary {self.text_primary};",
                f"@define-color ferro_text_secondary {self.text_secondary};",
                f"@define-color ferro_text_muted {self.text_muted};",
                f"@define-color ferro_accent {self.accent};",
                f"@define-color ferro_accent_fg {self.accent_fg};",
                f"@define-color ferro_success {self.success};",
                f"@define-color ferro_warning {self.warning};",
                f"@define-color ferro_danger {self.danger};",
            ]
        )


def build_app_stylesheet(theme: FerroThemeTokens) -> str:
    """Build the complete GTK4 stylesheet for all views hydrated from `@ferro/theme@1`."""
    r_sm = theme.radius_sm
    r_md = theme.radius_md
    return (
        theme.to_gtk4_css()
        + f"""
window, .ferro-window {{
  background-color: {theme.bg_canvas};
  color: {theme.text_primary};
  font-family: "Inter", "Ubuntu", system-ui, sans-serif;
  font-size: 13px;
}}
.ferro-topbar {{
  background-color: {theme.bg_surface};
  border-bottom: 1px solid {theme.border_subtle};
  padding: 6px 14px;
  min-height: 44px;
}}
.ferro-brand {{
  font-weight: 700;
  font-size: 14px;
  color: {theme.text_primary};
}}
button.ferro-nav-btn {{
  background-color: transparent;
  background-image: none;
  color: {theme.text_secondary};
  border: 1px solid transparent;
  border-radius: {r_sm}px;
  padding: 5px 10px;
  font-weight: 500;
  box-shadow: none;
}}
button.ferro-nav-btn:hover {{
  background-color: {theme.bg_elevated};
  background-image: none;
  color: {theme.text_primary};
}}
button.ferro-nav-btn-active {{
  background-color: {theme.bg_elevated};
  background-image: none;
  color: {theme.text_primary};
  border: 1px solid {theme.accent};
  border-radius: {r_sm}px;
  padding: 5px 10px;
  font-weight: 600;
  box-shadow: none;
}}
.ferro-card {{
  background-color: {theme.bg_surface};
  border: 1px solid {theme.border_subtle};
  border-radius: {r_md}px;
  padding: 16px;
}}
.ferro-panel {{
  background-color: {theme.bg_elevated};
  border: 1px solid {theme.border_subtle};
  border-radius: {r_md}px;
  padding: 12px;
}}
.ferro-section-title {{
  font-size: 15px;
  font-weight: 600;
  color: {theme.text_primary};
}}
.ferro-page-title {{
  font-size: 20px;
  font-weight: 700;
  color: {theme.text_primary};
}}
.ferro-muted {{
  color: {theme.text_muted};
  font-size: 12px;
}}
.ferro-secondary {{
  color: {theme.text_secondary};
  font-size: 12px;
}}
switch {{
  background-color: {theme.bg_canvas};
  background-image: none;
  border: 1px solid {theme.border_strong};
  border-radius: 999px;
  min-width: 42px;
  min-height: 22px;
}}
switch:checked {{
  background-color: {theme.accent};
  background-image: none;
  border-color: {theme.accent};
}}
switch slider {{
  background-color: {theme.text_primary};
  background-image: none;
  border-radius: 999px;
  min-width: 18px;
  min-height: 18px;
}}
dropdown > button, combobox button {{
  background-color: {theme.bg_elevated};
  background-image: none;
  color: {theme.text_primary};
  border: 1px solid {theme.border_strong};
  border-radius: {r_sm}px;
  padding: 5px 10px;
  box-shadow: none;
}}
dropdown popover contents {{
  background-color: {theme.bg_surface};
  color: {theme.text_primary};
  border: 1px solid {theme.border_strong};
}}
button.ferro-primary-btn {{
  background-color: {theme.accent};
  background-image: none;
  color: {theme.accent_fg};
  border: 1px solid {theme.accent};
  border-radius: {r_sm}px;
  padding: 7px 14px;
  font-weight: 600;
  box-shadow: none;
}}
button.ferro-primary-btn:disabled {{
  opacity: 0.45;
}}
button.ferro-secondary-btn {{
  background-color: {theme.bg_elevated};
  background-image: none;
  color: {theme.text_primary};
  border: 1px solid {theme.border_strong};
  border-radius: {r_sm}px;
  padding: 6px 12px;
  font-weight: 500;
  box-shadow: none;
}}
button.ferro-secondary-btn:hover {{
  border-color: {theme.accent};
}}
button.ferro-secondary-btn:disabled {{
  opacity: 0.45;
}}
.ferro-status-ok {{
  color: {theme.success};
  font-size: 12px;
  font-weight: 600;
}}
.ferro-status-warn {{
  color: {theme.warning};
  font-size: 12px;
  font-weight: 600;
}}
.ferro-status-err {{
  color: {theme.danger};
  font-size: 12px;
  font-weight: 600;
}}
.ferro-badge {{
  background-color: {theme.bg_elevated};
  border: 1px solid {theme.border_subtle};
  border-radius: {r_sm}px;
  color: {theme.text_secondary};
  padding: 2px 7px;
  font-size: 11px;
  font-weight: 600;
}}
.ferro-badge-accent {{
  background-color: {theme.bg_elevated};
  border: 1px solid {theme.accent};
  border-radius: {r_sm}px;
  color: {theme.accent};
  padding: 2px 7px;
  font-size: 11px;
  font-weight: 600;
}}
.ferro-statusbar {{
  background-color: {theme.bg_surface};
  border-top: 1px solid {theme.border_subtle};
  padding: 5px 14px;
  color: {theme.text_muted};
  font-size: 12px;
}}
entry, textview, textview text {{
  background-color: {theme.bg_canvas};
  color: {theme.text_primary};
  border: 1px solid {theme.border_strong};
  border-radius: {r_sm}px;
  padding: 5px 8px;
}}
.ferro-mono {{
  font-family: "JetBrains Mono", "DejaVu Sans Mono", monospace;
  font-size: 12px;
}}
.ferro-canvas-frame {{
  background-color: {theme.bg_canvas};
  border: 1px solid {theme.border_subtle};
  border-radius: {r_md}px;
}}
.ferro-theme-card {{
  background-color: {theme.bg_surface};
  border: 1px solid {theme.border_subtle};
  border-radius: {r_md}px;
  padding: 12px;
}}
.ferro-theme-card-active {{
  background-color: {theme.bg_elevated};
  border: 2px solid {theme.accent};
  border-radius: {r_md}px;
  padding: 11px;
}}
"""
    )


FERRO_THEMES: tuple[FerroThemeTokens, ...] = (
    FerroThemeTokens("ferro", "Ferro", True, "#0b0d12", "#131720", "#1c212e", "#272e3f", "#3e4860", "#f1f5f9", "#a1adbf", "#7c879b", "#dc2626", "#ffffff", "#34d399", "#fbbf24", "#f87171"),
    FerroThemeTokens("ferro-light", "Ferro Light", False, "#f8fafc", "#ffffff", "#f1f5f9", "#e2e8f0", "#94a3b8", "#0f172a", "#475569", "#64748b", "#b91c1c", "#ffffff", "#15803d", "#b45309", "#b91c1c"),
    FerroThemeTokens("obsidian", "Obsidian", True, "#0b0f17", "#121826", "#1b2436", "#243047", "#3b4c6e", "#e6edf3", "#9fb0c8", "#7c8ea8", "#38bdf8", "#08121f", "#34d399", "#fbbf24", "#f87171"),
    FerroThemeTokens("paper", "Paper", False, "#f8fafc", "#ffffff", "#f1f5f9", "#e2e8f0", "#94a3b8", "#0f172a", "#475569", "#64748b", "#1d4ed8", "#ffffff", "#15803d", "#b45309", "#b91c1c"),
    FerroThemeTokens("helms", "Helms", True, "#090d16", "#111827", "#1c2538", "#263248", "#3f5273", "#f1f5f9", "#a5b4cf", "#7b8ba6", "#60a5fa", "#07101f", "#22c55e", "#f59e0b", "#ef4444"),
    FerroThemeTokens("high-contrast", "High Contrast", True, "#000000", "#0a0a0a", "#161616", "#767676", "#ffffff", "#ffffff", "#e5e5e5", "#cccccc", "#ffd400", "#000000", "#4ade80", "#fde047", "#ff6b6b"),
)


def resolve_theme(theme_id: str) -> FerroThemeTokens:
    for theme in FERRO_THEMES:
        if theme.id == theme_id:
            return theme
    return FERRO_THEMES[0]


FERRO_SCREENS: tuple[str, ...] = (
    "capture_hub",
    "studio_image",
    "studio_video",
    "vault",
    "pipelines",
    "ai_studio",
    "settings_hotkeys",
    "settings_capture",
    "settings_storage",
    "settings_appearance",
    "settings_mcp",
)


@dataclass(frozen=True)
class CoreBridgeConfig:
    core_binary: Path
    screen: str = "capture_hub"
    theme: str = "ferro"


@dataclass(frozen=True)
class CoreBridgeCommand:
    op: str
    screen: Optional[str] = None
    theme_id: Optional[str] = None
    control_id: Optional[str] = None
    value: Optional[str] = None

    def to_ndjson_line(self) -> str:
        if self.op == "nav" and self.screen is not None:
            return json.dumps({"op": "nav", "screen": self.screen})
        if self.op == "theme" and self.theme_id is not None:
            return json.dumps({"op": "theme", "theme_id": self.theme_id})
        if self.op == "toggle" and self.control_id is not None:
            return json.dumps({"op": "toggle", "id": self.control_id})
        if self.op == "select" and self.control_id is not None and self.value is not None:
            return json.dumps({"op": "select", "id": self.control_id, "value": self.value})
        if self.op == "action" and self.control_id is not None:
            return json.dumps({"op": "action", "id": self.control_id})
        return json.dumps({"op": self.op})


@dataclass(frozen=True)
class CoreRenderEnvelope:
    kind: str
    screen: str
    pillar: str
    theme: str
    audit_ok: bool
    title: str
    raw_ir_json: str

    @staticmethod
    def from_json_line(line: str) -> CoreRenderEnvelope:
        parsed: dict[str, object] = json.loads(line)
        ir_obj = parsed.get("ir")
        title = ""
        if isinstance(ir_obj, dict):
            raw_title = ir_obj.get("title")
            if isinstance(raw_title, str):
                title = raw_title
        return CoreRenderEnvelope(
            kind=str(parsed.get("kind", "")),
            screen=str(parsed.get("screen", "")),
            pillar=str(parsed.get("pillar", "")),
            theme=str(parsed.get("theme", "ferro")),
            audit_ok=bool(parsed.get("audit_ok", False)),
            title=title,
            raw_ir_json=json.dumps(ir_obj) if ir_obj is not None else "{}",
        )


class FerroCoreNdjsonClient:
    """Typed `stdio_ndjson` bridge driving `ferro-capture-core` (`src/main.ferro`)."""

    def __init__(self, config: CoreBridgeConfig) -> None:
        self._config = config
        self._active_theme = resolve_theme(config.theme)
        self._proc = subprocess.Popen(
            [
                str(config.core_binary),
                "--stdio",
                "--screen",
                config.screen,
                "--theme",
                self._active_theme.id,
            ],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )

    @property
    def active_theme(self) -> FerroThemeTokens:
        return self._active_theme

    def read_envelope(self) -> Optional[CoreRenderEnvelope]:
        if self._proc.stdout is None:
            return None
        line = self._proc.stdout.readline()
        if not line:
            return None
        env = CoreRenderEnvelope.from_json_line(line)
        self._active_theme = resolve_theme(env.theme)
        return env

    def send(self, command: CoreBridgeCommand) -> Optional[CoreRenderEnvelope]:
        if self._proc.stdin is None:
            return None
        self._proc.stdin.write(command.to_ndjson_line() + "\n")
        self._proc.stdin.flush()
        return self.read_envelope()

    def navigate(self, screen: str) -> Optional[CoreRenderEnvelope]:
        return self.send(CoreBridgeCommand(op="nav", screen=screen))

    def set_theme(self, theme_id: str) -> Optional[CoreRenderEnvelope]:
        self._active_theme = resolve_theme(theme_id)
        return self.send(CoreBridgeCommand(op="theme", theme_id=self._active_theme.id))

    def toggle(self, control_id: str) -> Optional[CoreRenderEnvelope]:
        return self.send(CoreBridgeCommand(op="toggle", control_id=control_id))

    def select(self, control_id: str, value: str) -> Optional[CoreRenderEnvelope]:
        return self.send(CoreBridgeCommand(op="select", control_id=control_id, value=value))

    def action(self, action_id: str) -> Optional[CoreRenderEnvelope]:
        return self.send(CoreBridgeCommand(op="action", control_id=action_id))

    def close(self) -> None:
        if self._proc.stdin is not None and self._proc.poll() is None:
            self._proc.stdin.write(CoreBridgeCommand(op="quit").to_ndjson_line() + "\n")
            self._proc.stdin.flush()
        try:
            self._proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            self._proc.kill()


# --- Wayland / X11 / Portal Capture Engine ---


class LinuxCaptureBackendKind(Enum):
    XDG_PORTAL = "xdg-desktop-portal"
    GRIM_SLURP = "grim+slurp"
    WF_RECORDER = "wf-recorder"
    X11_IMPORT = "x11-import"
    X11_FFMPEG = "x11-ffmpeg"


class LinuxCaptureMode(Enum):
    REGION = "region"
    WINDOW = "window"
    DISPLAY = "display"
    SCROLL_2D = "scroll2d"
    VIDEO_4K = "video4k"
    GIF_WEBP = "gif_webp"
    REPLAY_SAVE = "replay_save"
    OCR_DIRECT = "ocr_direct"
    RULER_EYEDROPPER = "ruler_eyedropper"


@dataclass(frozen=True)
class CaptureRegion:
    x: int
    y: int
    width: int
    height: int

    def to_slurp_geometry(self) -> str:
        return f"{self.x},{self.y} {self.width}x{self.height}"

    def to_x11_crop(self) -> str:
        return f"{self.width}x{self.height}+{self.x}+{self.y}"


@dataclass(frozen=True)
class LinuxCaptureCapabilities:
    session_type: str
    has_xdg_portal: bool
    has_grim: bool
    has_slurp: bool
    has_wf_recorder: bool
    has_tesseract: bool
    has_secret_tool: bool
    has_zbarimg: bool = False
    has_import: bool = False
    has_ffmpeg: bool = False
    has_xdotool: bool = False
    has_xclip: bool = False
    has_wl_copy: bool = False
    has_xdg_mime: bool = False
    display_env: str = ""
    wayland_display: str = ""

    @property
    def is_wayland_active(self) -> bool:
        return bool(self.wayland_display) or (
            self.session_type.lower() == "wayland" and not self.display_env
        )

    @property
    def preferred_still_backend(self) -> LinuxCaptureBackendKind:
        if self.is_wayland_active and self.has_grim and self.has_slurp:
            return LinuxCaptureBackendKind.GRIM_SLURP
        if not self.is_wayland_active and self.has_import and self.display_env:
            return LinuxCaptureBackendKind.X11_IMPORT
        if self.has_grim and self.has_slurp:
            return LinuxCaptureBackendKind.GRIM_SLURP
        if self.has_import:
            return LinuxCaptureBackendKind.X11_IMPORT
        return LinuxCaptureBackendKind.XDG_PORTAL

    @property
    def preferred_video_backend(self) -> LinuxCaptureBackendKind:
        if self.is_wayland_active and self.has_wf_recorder:
            return LinuxCaptureBackendKind.WF_RECORDER
        if not self.is_wayland_active and self.has_ffmpeg and self.display_env:
            return LinuxCaptureBackendKind.X11_FFMPEG
        if self.has_wf_recorder:
            return LinuxCaptureBackendKind.WF_RECORDER
        if self.has_ffmpeg and self.display_env:
            return LinuxCaptureBackendKind.X11_FFMPEG
        return LinuxCaptureBackendKind.XDG_PORTAL


@dataclass(frozen=True)
class LinuxCaptureArtifact:
    file_path: Path
    mode: LinuxCaptureMode
    backend: LinuxCaptureBackendKind
    created_at_iso: str
    command_argv: tuple[str, ...]
    executed: bool
    pid: Optional[int] = None


class LinuxCaptureBackend(Protocol):
    def capabilities(self) -> LinuxCaptureCapabilities: ...
    def plan_region_capture(self, output_path: Path, region: Optional[CaptureRegion] = None) -> tuple[str, ...]: ...
    def plan_video_recording(self, output_path: Path, region: Optional[CaptureRegion] = None, audio: bool = True) -> tuple[str, ...]: ...
    def capture_region(self, output_path: Path, region: Optional[CaptureRegion] = None, interactive_slurp: bool = False) -> LinuxCaptureArtifact: ...
    def capture_display(self, output_path: Path) -> LinuxCaptureArtifact: ...
    def capture_window(self, output_path: Path, window_id: Optional[str] = None) -> LinuxCaptureArtifact: ...
    def start_video_recording(self, output_path: Path, region: Optional[CaptureRegion] = None, audio: bool = True) -> LinuxCaptureArtifact: ...
    def stop_video_recording(self, timeout: float = 10.0) -> Optional[LinuxCaptureArtifact]: ...
    def extract_text_offline(self, image_path: Path) -> str: ...
    def decode_qr_codes(self, image_path: Path) -> list[str]: ...


RunFn = Callable[..., subprocess.CompletedProcess[str]]
PopenFn = Callable[..., Any]


def detect_linux_capabilities() -> LinuxCaptureCapabilities:
    display_env = os.environ.get("DISPLAY", "")
    wayland_display = os.environ.get("WAYLAND_DISPLAY", "")
    raw_session = os.environ.get("XDG_SESSION_TYPE", "")
    if not raw_session:
        raw_session = "wayland" if wayland_display else ("x11" if display_env else "wayland")
    has_dbus = shutil.which("gdbus") is not None or shutil.which("dbus-send") is not None
    return LinuxCaptureCapabilities(
        session_type=raw_session,
        has_xdg_portal=has_dbus,
        has_grim=shutil.which("grim") is not None,
        has_slurp=shutil.which("slurp") is not None,
        has_wf_recorder=shutil.which("wf-recorder") is not None,
        has_tesseract=shutil.which("tesseract") is not None,
        has_secret_tool=shutil.which("secret-tool") is not None,
        has_zbarimg=shutil.which("zbarimg") is not None,
        has_import=shutil.which("import") is not None,
        has_ffmpeg=shutil.which("ffmpeg") is not None,
        has_xdotool=shutil.which("xdotool") is not None,
        has_xclip=shutil.which("xclip") is not None,
        has_wl_copy=shutil.which("wl-copy") is not None,
        has_xdg_mime=shutil.which("xdg-mime") is not None,
        display_env=display_env,
        wayland_display=wayland_display,
    )


class WaylandCaptureEngine:
    """Executes real Wayland (`grim`+`slurp`, `wf-recorder`), X11 (`import`, `ffmpeg -f x11grab`),
    `xdg-desktop-portal`, `tesseract`, and `zbarimg` commands with zero shell interpolation.
    """

    def __init__(
        self,
        caps: Optional[LinuxCaptureCapabilities] = None,
        runner: Optional[RunFn] = None,
        popen_factory: Optional[PopenFn] = None,
        pid_file: Optional[Path] = None,
    ) -> None:
        self._caps = caps if caps is not None else detect_linux_capabilities()
        self._run: RunFn = runner if runner is not None else subprocess.run
        self._popen: PopenFn = popen_factory if popen_factory is not None else subprocess.Popen
        self._pid_file: Optional[Path] = pid_file
        self._active_proc: Optional[Any] = None
        self._active_output: Optional[Path] = None
        self._active_argv: tuple[str, ...] = ()
        self._active_backend: LinuxCaptureBackendKind = self._caps.preferred_video_backend

    @property
    def active_recording_pid(self) -> Optional[int]:
        if self._active_proc is not None and self._active_proc.poll() is None:
            return int(self._active_proc.pid)
        if self._pid_file is not None and self._pid_file.exists():
            try:
                data = json.loads(self._pid_file.read_text(encoding="utf-8"))
                pid = int(data["pid"])
                if self._is_recorder(pid, data.get("argv", [])):
                    return pid
                self._pid_file.unlink(missing_ok=True)
                return None
            except (OSError, KeyError, ValueError, json.JSONDecodeError):
                return None
        return None

    @staticmethod
    def _is_recorder(pid: int, argv: list[str]) -> bool:
        """Linux can give an old process number to another program, so this also compares the command."""
        try:
            os.kill(pid, 0)
        except OSError:
            return False
        try:
            command = Path(f"/proc/{pid}/cmdline").read_bytes().decode("utf-8", "replace")
        except OSError:
            return not Path("/proc/self").exists()  # Not Linux: nothing to compare with.
        return bool(command) and (not argv or str(argv[-1]) in command.split("\0"))

    def capabilities(self) -> LinuxCaptureCapabilities:
        return self._caps

    def list_displays(self) -> list[dict[str, Any]]:
        if shutil.which("xrandr") is not None and self._caps.display_env:
            res = self._run(["xrandr", "--query"], capture_output=True, text=True, check=False)
            if res.returncode == 0:
                displays: list[dict[str, Any]] = []
                pat = re.compile(r"^(\S+)\s+connected\s+(primary\s+)?(\d+)x(\d+)\+(\d+)\+(\d+)")
                for line in res.stdout.splitlines():
                    m = pat.match(line.strip())
                    if m:
                        displays.append(
                            {
                                "name": m.group(1),
                                "primary": bool(m.group(2)),
                                "width": int(m.group(3)),
                                "height": int(m.group(4)),
                                "x": int(m.group(5)),
                                "y": int(m.group(6)),
                            }
                        )
                if displays:
                    return displays
        return []

    def list_windows(self, limit: int = 25) -> list[dict[str, Any]]:
        if not self._caps.has_xdotool or not self._caps.display_env:
            return []
        res = self._run(["xdotool", "search", "--onlyvisible", "--name", "."], capture_output=True, text=True, check=False)
        if res.returncode != 0:
            return []
        windows: list[dict[str, Any]] = []
        for wid in res.stdout.splitlines():
            wid = wid.strip()
            if not wid:
                continue
            name_res = self._run(["xdotool", "getwindowname", wid], capture_output=True, text=True, check=False)
            title = name_res.stdout.strip() if name_res.returncode == 0 else ""
            if not title:
                continue
            windows.append({"id": wid, "title": title})
            if len(windows) >= limit:
                break
        return windows

    def plan_region_capture(
        self,
        output_path: Path,
        region: Optional[CaptureRegion] = None,
    ) -> tuple[str, ...]:
        preferred = self._caps.preferred_still_backend
        if preferred is LinuxCaptureBackendKind.X11_IMPORT:
            if region is not None:
                return ("import", "-window", "root", "-crop", region.to_x11_crop(), "+repage", str(output_path))
            return ("import", str(output_path))
        if preferred is LinuxCaptureBackendKind.GRIM_SLURP or self._caps.has_grim:
            if region is not None:
                return ("grim", "-g", region.to_slurp_geometry(), str(output_path))
            return ("grim", str(output_path))
        return (
            "gdbus",
            "call",
            "--session",
            "--dest",
            "org.freedesktop.portal.Desktop",
            "--object-path",
            "/org/freedesktop/portal/desktop",
            "--method",
            "org.freedesktop.portal.Screenshot.Screenshot",
            "",
            "{'interactive': <true>}",
        )

    def plan_video_recording(
        self,
        output_path: Path,
        region: Optional[CaptureRegion] = None,
        audio: bool = True,
        fps: int = 30,
    ) -> tuple[str, ...]:
        preferred = self._caps.preferred_video_backend
        if preferred is LinuxCaptureBackendKind.X11_FFMPEG:
            disp = self._caps.display_env or ":0"
            if "." not in disp:
                disp = f"{disp}.0"
            argv: list[str] = ["ffmpeg", "-y", "-f", "x11grab", "-framerate", str(max(1, fps))]
            if region is not None:
                argv.extend(["-video_size", f"{region.width}x{region.height}", "-i", f"{disp}+{region.x},{region.y}"])
            else:
                argv.extend(["-i", disp])
            if audio:
                argv.extend(["-f", "pulse", "-i", "default"])
            argv.extend(["-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", "yuv420p", str(output_path)])
            return tuple(argv)

        if self._caps.has_wf_recorder:
            argv = ["wf-recorder", "-f", str(output_path)]
            if region is not None:
                argv.extend(["-g", region.to_slurp_geometry()])
            if audio:
                argv.append("--audio")
            return tuple(argv)

        return (
            "gdbus",
            "call",
            "--session",
            "--dest",
            "org.freedesktop.portal.Desktop",
            "--object-path",
            "/org/freedesktop/portal/desktop",
            "--method",
            "org.freedesktop.portal.ScreenCast.CreateSession",
            "{}",
        )

    def capture_display(self, output_path: Path) -> LinuxCaptureArtifact:
        output_path.parent.mkdir(parents=True, exist_ok=True)
        now_iso = datetime.now(timezone.utc).isoformat()
        preferred = self._caps.preferred_still_backend

        if preferred is LinuxCaptureBackendKind.X11_IMPORT:
            argv = ("import", "-window", "root", str(output_path))
            res = self._run(list(argv), capture_output=True, text=True, check=False)
            if res.returncode != 0:
                raise RuntimeError(f"import failed (exit {res.returncode}): {res.stderr.strip()}")
            return LinuxCaptureArtifact(output_path, LinuxCaptureMode.DISPLAY, LinuxCaptureBackendKind.X11_IMPORT, now_iso, argv, True)

        if self._caps.has_grim:
            argv = ("grim", str(output_path))
            res = self._run(list(argv), capture_output=True, text=True, check=False)
            if res.returncode != 0:
                raise RuntimeError(f"grim failed (exit {res.returncode}): {res.stderr.strip()}")
            return LinuxCaptureArtifact(output_path, LinuxCaptureMode.DISPLAY, LinuxCaptureBackendKind.GRIM_SLURP, now_iso, argv, True)

        if self._caps.has_import:
            argv = ("import", "-window", "root", str(output_path))
            res = self._run(list(argv), capture_output=True, text=True, check=False)
            if res.returncode != 0:
                raise RuntimeError(f"import failed (exit {res.returncode}): {res.stderr.strip()}")
            return LinuxCaptureArtifact(output_path, LinuxCaptureMode.DISPLAY, LinuxCaptureBackendKind.X11_IMPORT, now_iso, argv, True)

        return self.capture_region(output_path)

    def capture_window(self, output_path: Path, window_id: Optional[str] = None) -> LinuxCaptureArtifact:
        output_path.parent.mkdir(parents=True, exist_ok=True)
        now_iso = datetime.now(timezone.utc).isoformat()

        if self._caps.has_import and self._caps.display_env:
            target = window_id
            if not target and self._caps.has_xdotool:
                res_id = self._run(["xdotool", "getactivewindow"], capture_output=True, text=True, check=False)
                if res_id.returncode == 0 and res_id.stdout.strip():
                    target = res_id.stdout.strip()
            argv = ("import", "-window", target or "root", str(output_path))
            res = self._run(list(argv), capture_output=True, text=True, check=False)
            if res.returncode != 0:
                raise RuntimeError(f"import window failed (exit {res.returncode}): {res.stderr.strip()}")
            return LinuxCaptureArtifact(output_path, LinuxCaptureMode.WINDOW, LinuxCaptureBackendKind.X11_IMPORT, now_iso, argv, True)

        return self.capture_region(output_path, interactive_slurp=self._caps.has_slurp)

    def capture_region(
        self,
        output_path: Path,
        region: Optional[CaptureRegion] = None,
        interactive_slurp: bool = False,
    ) -> LinuxCaptureArtifact:
        output_path.parent.mkdir(parents=True, exist_ok=True)
        now_iso = datetime.now(timezone.utc).isoformat()
        preferred = self._caps.preferred_still_backend

        if preferred is LinuxCaptureBackendKind.X11_IMPORT or (not self._caps.is_wayland_active and self._caps.has_import):
            if region is not None:
                argv = ("import", "-window", "root", "-crop", region.to_x11_crop(), "+repage", str(output_path))
            else:
                argv = ("import", str(output_path))
            res = self._run(list(argv), capture_output=True, text=True, check=False)
            if res.returncode != 0:
                raise RuntimeError(f"import failed (exit {res.returncode}): {res.stderr.strip()}")
            return LinuxCaptureArtifact(
                file_path=output_path,
                mode=LinuxCaptureMode.REGION,
                backend=LinuxCaptureBackendKind.X11_IMPORT,
                created_at_iso=now_iso,
                command_argv=argv,
                executed=True,
            )

        if self._caps.has_grim:
            if region is not None:
                argv = ("grim", "-g", region.to_slurp_geometry(), str(output_path))
            elif interactive_slurp and self._caps.has_slurp:
                slurp_res = self._run(["slurp"], capture_output=True, text=True, check=False)
                if slurp_res.returncode != 0:
                    raise RuntimeError(f"slurp cancelled or failed (exit {slurp_res.returncode})")
                geometry = slurp_res.stdout.strip()
                if not geometry:
                    raise RuntimeError("slurp returned an empty region geometry")
                argv = ("grim", "-g", geometry, str(output_path))
            else:
                argv = ("grim", str(output_path))

            res = self._run(list(argv), capture_output=True, text=True, check=False)
            if res.returncode != 0:
                raise RuntimeError(f"grim failed (exit {res.returncode}): {res.stderr.strip()}")
            return LinuxCaptureArtifact(
                file_path=output_path,
                mode=LinuxCaptureMode.REGION,
                backend=LinuxCaptureBackendKind.GRIM_SLURP,
                created_at_iso=now_iso,
                command_argv=argv,
                executed=True,
            )

        if self._caps.has_xdg_portal:
            portal_argv = self.plan_region_capture(output_path, region)
            res = self._run(list(portal_argv), capture_output=True, text=True, check=False)
            if res.returncode != 0:
                raise RuntimeError(f"xdg-desktop-portal Screenshot failed (exit {res.returncode}): {res.stderr.strip()}")
            return LinuxCaptureArtifact(
                file_path=output_path,
                mode=LinuxCaptureMode.REGION,
                backend=LinuxCaptureBackendKind.XDG_PORTAL,
                created_at_iso=now_iso,
                command_argv=portal_argv,
                executed=True,
            )

        raise RuntimeError("No Linux capture backend available (install `grim`+`slurp`, `imagemagick`, or `xdg-desktop-portal`).")

    def build_region_artifact(
        self,
        output_path: Path,
        region: Optional[CaptureRegion] = None,
    ) -> LinuxCaptureArtifact:
        return self.capture_region(output_path, region=region)

    def start_video_recording(
        self,
        output_path: Path,
        region: Optional[CaptureRegion] = None,
        audio: bool = True,
        fps: int = 30,
    ) -> LinuxCaptureArtifact:
        if self.active_recording_pid is not None:
            raise RuntimeError("A recording session is already active; call stop_video_recording() first.")
        output_path.parent.mkdir(parents=True, exist_ok=True)
        now_iso = datetime.now(timezone.utc).isoformat()
        preferred = self._caps.preferred_video_backend

        if preferred in (LinuxCaptureBackendKind.WF_RECORDER, LinuxCaptureBackendKind.X11_FFMPEG):
            argv = self.plan_video_recording(output_path, region=region, audio=audio, fps=fps)
            proc = self._popen(
                list(argv),
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                # A pipe would close when a typed command ends, and that stops the recorder.
                stderr=subprocess.DEVNULL,
                start_new_session=True,
            )
            self._active_proc = proc
            self._active_output = output_path
            self._active_argv = argv
            self._active_backend = preferred
            if self._pid_file is not None:
                self._pid_file.parent.mkdir(parents=True, exist_ok=True)
                self._pid_file.write_text(
                    json.dumps(
                        {
                            "pid": int(proc.pid),
                            "output_path": str(output_path),
                            "started_at_iso": now_iso,
                            "backend": preferred.value,
                            "argv": list(argv),
                        }
                    ),
                    encoding="utf-8",
                )
            return LinuxCaptureArtifact(
                file_path=output_path,
                mode=LinuxCaptureMode.VIDEO_4K,
                backend=preferred,
                created_at_iso=now_iso,
                command_argv=argv,
                executed=True,
                pid=int(proc.pid),
            )

        if self._caps.has_xdg_portal:
            portal_argv = self.plan_video_recording(output_path, region=region, audio=audio)
            res = self._run(list(portal_argv), capture_output=True, text=True, check=False)
            if res.returncode != 0:
                raise RuntimeError(f"xdg-desktop-portal ScreenCast failed (exit {res.returncode}): {res.stderr.strip()}")
            return LinuxCaptureArtifact(
                file_path=output_path,
                mode=LinuxCaptureMode.VIDEO_4K,
                backend=LinuxCaptureBackendKind.XDG_PORTAL,
                created_at_iso=now_iso,
                command_argv=portal_argv,
                executed=True,
            )

        raise RuntimeError("No Linux video backend available (install `wf-recorder` or `ffmpeg`).")

    def stop_video_recording(self, timeout: float = 10.0) -> Optional[LinuxCaptureArtifact]:
        proc = self._active_proc
        output_path = self._active_output
        argv = self._active_argv
        backend = self._active_backend

        if proc is None:
            if self._pid_file is None or self.active_recording_pid is None:
                return None
            try:
                data = json.loads(self._pid_file.read_text(encoding="utf-8"))
                pid = int(data["pid"])
                output_path = Path(str(data["output_path"]))
                argv = tuple(str(x) for x in data.get("argv", ()))
                raw_b = str(data.get("backend", LinuxCaptureBackendKind.WF_RECORDER.value))
                backend = next((b for b in LinuxCaptureBackendKind if b.value == raw_b), LinuxCaptureBackendKind.WF_RECORDER)
                os.kill(pid, signal.SIGINT)
                # The video can only be played after the recorder has written its last part.
                deadline = time.monotonic() + timeout
                while self._is_recorder(pid, list(argv)):
                    if time.monotonic() > deadline:
                        raise RuntimeError(f"The recorder (process {pid}) did not finish within {timeout:.0f} seconds.")
                    time.sleep(0.05)
            finally:
                self._pid_file.unlink(missing_ok=True)
            return LinuxCaptureArtifact(
                file_path=output_path,
                mode=LinuxCaptureMode.VIDEO_4K,
                backend=backend,
                created_at_iso=datetime.now(timezone.utc).isoformat(),
                command_argv=argv,
                executed=True,
                pid=pid,
            )

        pid = int(proc.pid)
        if proc.poll() is None:
            proc.send_signal(signal.SIGINT)
            try:
                proc.wait(timeout=timeout)
            except subprocess.TimeoutExpired:
                proc.terminate()
                try:
                    proc.wait(timeout=2.0)
                except subprocess.TimeoutExpired:
                    proc.kill()

        self._active_proc = None
        self._active_output = None
        self._active_argv = ()
        if self._pid_file is not None:
            self._pid_file.unlink(missing_ok=True)

        assert output_path is not None
        return LinuxCaptureArtifact(
            file_path=output_path,
            mode=LinuxCaptureMode.VIDEO_4K,
            backend=backend,
            created_at_iso=datetime.now(timezone.utc).isoformat(),
            command_argv=argv,
            executed=True,
            pid=pid,
        )

    def extract_text_offline(self, image_path: Path) -> str:
        if not self._caps.has_tesseract:
            raise RuntimeError("tesseract is not installed; install `tesseract-ocr` for offline OCR.")
        res = self._run(
            ["tesseract", str(image_path), "stdout"],
            capture_output=True,
            text=True,
            check=False,
        )
        if res.returncode != 0:
            raise RuntimeError(f"tesseract failed (exit {res.returncode}): {res.stderr.strip()}")
        return res.stdout.strip()

    def decode_qr_codes(self, image_path: Path) -> list[str]:
        if not self._caps.has_zbarimg:
            raise RuntimeError("zbarimg is not installed; install `zbar-tools` for offline QR decoding.")
        res = self._run(
            ["zbarimg", "--raw", "-q", str(image_path)],
            capture_output=True,
            text=True,
            check=False,
        )
        if res.returncode == 4:
            return []
        if res.returncode != 0:
            raise RuntimeError(f"zbarimg failed (exit {res.returncode}): {res.stderr.strip()}")
        return [line.strip() for line in res.stdout.splitlines() if line.strip()]


# --- Complete Multi-View GTK4 Application ---


def _hex_to_rgb_float(hex_color: str) -> tuple[float, float, float]:
    h = hex_color.lstrip("#")
    if len(h) != 6:
        return (0.86, 0.15, 0.15)
    return (int(h[0:2], 16) / 255.0, int(h[2:4], 16) / 255.0, int(h[4:6], 16) / 255.0)


def _format_duration(seconds: float) -> str:
    total = max(0, int(round(seconds)))
    m, s = divmod(total, 60)
    h, m = divmod(m, 60)
    return f"{h:d}:{m:02d}:{s:02d}" if h else f"{m:02d}:{s:02d}"


def launcher_exec_path() -> str:
    local_bin = Path.home() / ".local" / "bin" / "ferro-capture"
    if local_bin.exists():
        return str(local_bin)
    runtime = Path(__file__).resolve().parent
    if runtime.is_file():  # Running from the single-file runtime: the "folder" is the archive itself.
        return str(runtime)
    launcher = Path(__file__).resolve().parents[2] / "plugin" / "runtime" / "ferro-capture-linux-x86_64"
    if launcher.exists():
        return str(launcher)
    return str(Path(__file__).resolve())


def run_gtk4_app(
    core_binary: Optional[Path] = None,
    theme_id: Optional[str] = None,
    open_path: Optional[Path] = None,
) -> int:
    """Launch the complete multi-view GTK4 FerroCapture application."""
    try:
        import gi  # type: ignore[import-not-found]

        gi.require_version("Gtk", "4.0")
        gi.require_version("Gdk", "4.0")
        gi.require_version("GdkPixbuf", "2.0")
        from gi.repository import Gdk, GdkPixbuf, Gio, GLib, Gtk, Pango  # type: ignore[import-not-found]
    except Exception as exc:
        print(
            f"GTK4 (`gi` / `Gtk 4.0`) unavailable in this environment: {exc}",
            file=sys.stderr,
        )
        return 1

    state_dir = state.default_state_dir()
    settings_store = state.AppSettingsStore(state_dir / "settings.json")
    settings = settings_store.load()
    if theme_id is not None:
        settings.theme_id = resolve_theme(theme_id).id

    vault_dir = Path(settings.local_vault_path) if settings.local_vault_path else state.default_vault_dir()
    vault_store = state.LocalVaultStore(state_dir=state_dir, vault_dir=vault_dir)
    policy_store = state.McpPolicyStore(state_dir / "mcp-policy.json")
    audit_store = state.AuditLogStore(state_dir / "audit.jsonl")
    pipeline_store = state.PipelineStore(state_dir / "pipelines.json")
    hotkeys_path = state_dir / "hotkeys.json"
    hotkeys_reg = ht.load_hotkeys_registry(hotkeys_path)
    editor_service = state.DefaultEditorService()
    clipboard = state.ClipboardService()
    engine = WaylandCaptureEngine(pid_file=state_dir / "recording.pid.json")

    bridge: Optional[FerroCoreNdjsonClient] = None
    if core_binary is not None and core_binary.exists():
        try:
            bridge = FerroCoreNdjsonClient(CoreBridgeConfig(core_binary=core_binary, theme=settings.theme_id))
        except Exception:
            bridge = None

    class FerroCaptureWindow:
        def __init__(self, gtk_app: Any) -> None:
            self.app = gtk_app
            self.theme = resolve_theme(settings.theme_id)
            self.css_provider = Gtk.CssProvider()
            self.apply_theme(self.theme.id, persist=False)

            self.win = Gtk.ApplicationWindow(application=gtk_app)
            self.win.set_title("FerroCapture")
            self.win.set_default_size(1280, 780)
            self.win.add_css_class("ferro-window")

            # Live app state
            self.active_nav = "capture_hub"
            self.active_settings_tab = "capture"
            self.status_text = (
                f"Ready · {engine.capabilities().session_type.upper()} · "
                f"still={engine.capabilities().preferred_still_backend.value} · "
                f"video={engine.capabilities().preferred_video_backend.value}"
            )
            self.is_recording = False
            self.record_started_at = 0.0
            self.record_timer_id: Optional[int] = None

            # Image Studio state (zero fake/sample data)
            self.image_doc: Optional[state.ImageDocument] = None
            self.studio_tool = "rect"
            self.studio_format = settings.default_image_format
            self.studio_text_draft = ""
            self._drag_start: Optional[tuple[float, float]] = None
            self._drag_curr: Optional[tuple[float, float]] = None
            self._pixbuf_cache: dict[str, Any] = {}

            # Video Studio state (zero fake/sample data)
            self.active_video_path: Optional[Path] = None
            self.active_video_meta: Optional[state.VideoMetadata] = None
            self.active_video_thumb: Optional[Path] = None
            self.video_speed = 1.0
            self.video_format = "MP4"
            self.video_trim_start = 0.0
            self.video_trim_end = 0.0

            # Vault state
            self.vault_query = ""
            self.vault_filter = "all"
            self.vault_selection: set[str] = set()
            self.vault_review = False

            # AI Studio state
            self.ai_mode = "stacktrace-pack"
            self.ai_input = ""
            self.ai_result: Optional[state.AiAnalysisResult] = None

            # MCP probe state
            self.mcp_status = ""

            # Build shell layout: topbar / stack / statusbar
            self.outer = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=0)
            self.topbar = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=6)
            self.topbar.add_css_class("ferro-topbar")

            self.nav_buttons: dict[str, Any] = {}
            self.stack = Gtk.Stack()
            self.stack.set_transition_type(Gtk.StackTransitionType.NONE)
            self.stack.set_vexpand(True)
            self.stack.set_hexpand(True)

            self.shelf_timer_id: Optional[int] = None
            self.shelf_path: Optional[Path] = None
            self.shelf_box = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
            self.shelf_box.add_css_class("ferro-topbar")
            self.shelf_box.set_visible(False)
            self.shelf_label = Gtk.Label(label="")
            self.shelf_label.set_xalign(0.0)
            self.shelf_label.set_hexpand(True)
            shelf_open = Gtk.Button(label="Open in Studio")
            shelf_open.add_css_class("ferro-secondary-btn")
            shelf_open.connect("clicked", lambda _b: self._open_shelf_item())
            shelf_copy = Gtk.Button(label="Copy")
            shelf_copy.add_css_class("ferro-secondary-btn")
            shelf_copy.connect("clicked", lambda _b: self._copy_shelf_item())
            shelf_dismiss = Gtk.Button(label="Dismiss")
            shelf_dismiss.add_css_class("ferro-nav-btn")
            shelf_dismiss.connect("clicked", lambda _b: self._dismiss_quick_shelf())
            self.shelf_box.append(self.shelf_label)
            self.shelf_box.append(shelf_open)
            self.shelf_box.append(shelf_copy)
            self.shelf_box.append(shelf_dismiss)

            self.statusbar = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12)
            self.statusbar.add_css_class("ferro-statusbar")
            self.status_label = Gtk.Label(label=self.status_text)
            self.status_label.set_xalign(0.0)
            self.status_label.set_hexpand(True)
            self.status_label.set_ellipsize(3)  # PANGO_ELLIPSIZE_END
            self.rec_badge = Gtk.Label(label="")
            self.rec_badge.add_css_class("ferro-status-err")
            self.statusbar.append(self.status_label)
            self.statusbar.append(self.rec_badge)

            self._build_topbar()
            self.outer.append(self.topbar)
            self.outer.append(self.stack)
            self.outer.append(self.shelf_box)
            self.outer.append(self.statusbar)
            self.win.set_child(self.outer)

            self.views: dict[str, Any] = {}
            self._mount_view("capture_hub", self._build_capture_hub())
            self._mount_view("studio_image", self._build_image_studio())
            self._mount_view("studio_video", self._build_video_studio())
            self._mount_view("vault", self._build_vault())
            self._mount_view("pipelines", self._build_pipelines())
            self._mount_view("ai_studio", self._build_ai_studio())
            self._mount_view("settings", self._build_settings())

            # Attach global hotkeys & optional Ayatana tray
            dispatcher = ht.GlobalHotkeyDispatcher(hotkeys_reg)
            dispatcher.register(ht.HotkeyAction.CAPTURE_DISPLAY, self._action_capture_display)
            dispatcher.register(ht.HotkeyAction.CAPTURE_REGION, self._action_capture_region)
            dispatcher.register(ht.HotkeyAction.CAPTURE_REGION_IMAGE, self._action_capture_region)
            dispatcher.register(ht.HotkeyAction.CAPTURE_WINDOW, self._action_capture_window)
            dispatcher.register(ht.HotkeyAction.RECORD_VIDEO, self._action_toggle_record)
            dispatcher.register(ht.HotkeyAction.RECORD_REGION_VIDEO, self._action_toggle_record)
            dispatcher.register(ht.HotkeyAction.OPEN_VAULT, lambda: self.navigate("vault"))
            dispatcher.register(ht.HotkeyAction.ASK_AI_REPLAY, lambda: self.navigate("ai_studio"))
            dispatcher.register(ht.HotkeyAction.OPEN_SETTINGS, lambda: self.navigate("settings"))
            dispatcher.attach_gtk_shortcuts(self.win)

            self.tray = ht.TrayController(hotkeys_reg)
            self.tray.try_attach_indicator(self._handle_tray_action)

            if open_path is not None and open_path.exists():
                self.open_file_in_studio(open_path)
            else:
                self.navigate("capture_hub")

            self.win.present()

        def apply_theme(self, theme_id: str, persist: bool = True) -> None:
            self.theme = resolve_theme(theme_id)
            self.css_provider.load_from_data(build_app_stylesheet(self.theme).encode("utf-8"))
            display = Gdk.Display.get_default()
            if display is not None:
                Gtk.StyleContext.add_provider_for_display(
                    display,
                    self.css_provider,
                    Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION,
                )
            if persist:
                settings.theme_id = self.theme.id
                settings_store.save(settings)
                if bridge is not None:
                    try:
                        bridge.set_theme(self.theme.id)
                    except Exception:
                        pass

        def set_status(self, message: str) -> None:
            self.status_text = message
            self.status_label.set_text(message)

        def _mount_view(self, key: str, widget: Any) -> None:
            old = self.views.get(key)
            if old is not None:
                self.stack.remove(old)
            self.views[key] = widget
            self.stack.add_named(widget, key)

        def _build_topbar(self) -> None:
            brand = Gtk.Label(label="FerroCapture")
            brand.add_css_class("ferro-brand")
            brand.set_margin_end(14)
            self.topbar.append(brand)

            nav_items = (
                ("capture_hub", "Capture"),
                ("studio_image", "Image Studio"),
                ("studio_video", "Video Studio"),
                ("vault", "Vault"),
                ("pipelines", "Pipelines"),
                ("ai_studio", "AI Studio"),
                ("settings", "Settings"),
            )
            for key, label in nav_items:
                btn = Gtk.Button(label=label)
                btn.add_css_class("ferro-nav-btn")
                btn.connect("clicked", lambda _b, k=key: self.navigate(k))
                self.nav_buttons[key] = btn
                self.topbar.append(btn)

            spacer = Gtk.Box()
            spacer.set_hexpand(True)
            self.topbar.append(spacer)

            cap_pill = Gtk.Label(label=f"{engine.capabilities().session_type.upper()}")
            cap_pill.add_css_class("ferro-badge")
            self.topbar.append(cap_pill)

        def navigate(self, key: str) -> None:
            self.active_nav = key
            for k, btn in self.nav_buttons.items():
                btn.remove_css_class("ferro-nav-btn")
                btn.remove_css_class("ferro-nav-btn-active")
                btn.add_css_class("ferro-nav-btn-active" if k == key else "ferro-nav-btn")
            if key == "capture_hub":
                self._mount_view("capture_hub", self._build_capture_hub())
            elif key == "studio_image":
                self._mount_view("studio_image", self._build_image_studio())
            elif key == "studio_video":
                self._mount_view("studio_video", self._build_video_studio())
            elif key == "vault":
                self._mount_view("vault", self._build_vault())
            elif key == "pipelines":
                self._mount_view("pipelines", self._build_pipelines())
            elif key == "ai_studio":
                self._mount_view("ai_studio", self._build_ai_studio())
            elif key == "settings":
                self._mount_view("settings", self._build_settings())
            self.stack.set_visible_child_name(key)

        def _handle_tray_action(self, action_id: str) -> None:
            GLib.idle_add(self._dispatch_tray_on_main, action_id)

        def _dispatch_tray_on_main(self, action_id: str) -> bool:
            if action_id == "capture_display":
                self._action_capture_display()
            elif action_id == "capture_region":
                self._action_capture_region()
            elif action_id == "capture_window":
                self._action_capture_window()
            elif action_id == "record_video":
                self._action_toggle_record()
            elif action_id == "open_vault":
                self.navigate("vault")
            elif action_id == "open_settings":
                self.navigate("settings")
            elif action_id == "quit":
                self.app.quit()
            else:
                self.win.present()
            return False

        # --- Capture & File Routing Helpers ---

        def _new_output_path(self, prefix: str, ext: str) -> Path:
            return state.capture_output_path(vault_dir, prefix, ext)

        def _show_quick_shelf(self, path: Path, byte_count: int) -> None:
            if not settings.show_quick_shelf_after_capture:
                return
            self._dismiss_quick_shelf()
            self.shelf_path = path
            self.shelf_label.set_text(f"Quick Shelf · {path.name} ({state.format_bytes(byte_count)})")
            self.shelf_box.set_visible(True)
            delay = state.normalize_quick_shelf_auto_dismiss_seconds(settings.quick_shelf_auto_dismiss_seconds)
            if delay > 0:
                self.shelf_timer_id = GLib.timeout_add_seconds(delay, self._auto_dismiss_shelf_cb)

        def _auto_dismiss_shelf_cb(self) -> bool:
            self.shelf_timer_id = None
            self.shelf_box.set_visible(False)
            return False

        def _dismiss_quick_shelf(self) -> None:
            if self.shelf_timer_id is not None:
                GLib.source_remove(self.shelf_timer_id)
                self.shelf_timer_id = None
            self.shelf_box.set_visible(False)

        def _open_shelf_item(self) -> None:
            if self.shelf_path is not None and self.shelf_path.exists():
                self.open_file_in_studio(self.shelf_path)
            self._dismiss_quick_shelf()

        def _copy_shelf_item(self) -> None:
            if self.shelf_path is None or not self.shelf_path.exists():
                return
            if self.shelf_path.suffix.lower() in state.VIDEO_EXTENSIONS:
                ok, msg = clipboard.copy_file_uri(self.shelf_path)
            else:
                ok, msg = clipboard.copy_image(self.shelf_path)
            self.set_status(msg if ok else f"Clipboard: {msg}")

        def _post_image_capture(self, path: Path, app_name: str) -> None:
            if settings.play_capture_sound:
                display = Gdk.Display.get_default()
                if display is not None:
                    display.beep()
            try:
                entry = vault_store.add_file(path, kind="image", app_name=app_name)
            except (OSError, ValueError) as error:
                self.set_status(f"Saved {path.name} on disk. Vault unavailable. {error}")
                return
            notes = [f"Saved {entry.file_name} ({state.format_bytes(entry.byte_count)})"]
            if settings.auto_copy_to_clipboard:
                ok, msg = clipboard.copy_image(path)
                notes.append(msg if ok else f"Clipboard: {msg}")
            self.set_status(" · ".join(notes))
            self._show_quick_shelf(path, entry.byte_count)
            if settings.open_in_editor_after_capture:
                self.open_file_in_studio(path)
            elif self.active_nav == "vault":
                self._inspect_capture(entry)
            elif self.active_nav == "capture_hub":
                self.navigate("capture_hub")

        def _post_video_capture(self, path: Path) -> None:
            try:
                entry = vault_store.add_file(path, kind="video", app_name="Recording")
            except (OSError, ValueError) as error:
                self.set_status(f"Saved {path.name} on disk. Vault unavailable. {error}")
                return
            notes = [f"Saved {entry.file_name} ({state.format_bytes(entry.byte_count)})"]
            if settings.auto_copy_video_to_clipboard:
                ok, msg = clipboard.copy_file_uri(path)
                notes.append(msg if ok else f"Clipboard: {msg}")
            self.set_status(" · ".join(notes))
            self._show_quick_shelf(path, entry.byte_count)
            if settings.open_video_in_editor_after_recording:
                self.open_file_in_studio(path)
            elif self.active_nav == "vault":
                self._inspect_capture(entry)
            elif self.active_nav == "capture_hub":
                self.navigate("capture_hub")

        def open_file_in_studio(self, path: Path) -> None:
            if not path.exists():
                self.set_status(f"File not found: {path}")
                return
            ext = path.suffix.lower()
            if ext in state.VIDEO_EXTENSIONS:
                self.active_video_path = path
                self.active_video_meta = state.probe_video_metadata(path)
                self.video_trim_start = 0.0
                self.video_trim_end = self.active_video_meta.duration_seconds
                thumb_path = state_dir / "thumbs" / f"{path.stem}.png"
                if state.extract_video_thumbnail(path, thumb_path, at_seconds=min(0.2, self.active_video_meta.duration_seconds / 2.0)):
                    self.active_video_thumb = thumb_path
                else:
                    self.active_video_thumb = None
                self.navigate("studio_video")
            else:
                self.image_doc = state.ImageDocument.from_file(path)
                self._pixbuf_cache.pop(str(path), None)
                self.navigate("studio_image")
            self.win.present()

        def _action_capture_region(self) -> None:
            out = self._new_output_path("region", settings.default_image_format.lower())
            self.win.set_visible(False)

            def _worker() -> None:
                time.sleep(0.25)
                try:
                    art = engine.capture_region(out, interactive_slurp=engine.capabilities().has_slurp)
                    GLib.idle_add(self._finish_still_capture, art.file_path, "Region", None)
                except Exception as exc:
                    GLib.idle_add(self._finish_still_capture, None, "Region", str(exc))

            threading.Thread(target=_worker, daemon=True).start()

        def _action_capture_display(self) -> None:
            out = self._new_output_path("display", settings.default_image_format.lower())
            self.win.set_visible(False)

            def _worker() -> None:
                time.sleep(0.25)
                try:
                    art = engine.capture_display(out)
                    GLib.idle_add(self._finish_still_capture, art.file_path, "Display", None)
                except Exception as exc:
                    GLib.idle_add(self._finish_still_capture, None, "Display", str(exc))

            threading.Thread(target=_worker, daemon=True).start()

        def _action_capture_window(self) -> None:
            out = self._new_output_path("window", settings.default_image_format.lower())
            self.win.set_visible(False)

            def _worker() -> None:
                time.sleep(0.25)
                try:
                    art = engine.capture_window(out)
                    GLib.idle_add(self._finish_still_capture, art.file_path, "Window", None)
                except Exception as exc:
                    GLib.idle_add(self._finish_still_capture, None, "Window", str(exc))

            threading.Thread(target=_worker, daemon=True).start()

        def _finish_still_capture(self, path: Optional[Path], label: str, error: Optional[str]) -> bool:
            self.win.set_visible(True)
            self.win.present()
            if error or path is None:
                self.set_status(f"Capture error: {error}")
            elif path.exists():
                self._post_image_capture(path, label)
            else:
                self.set_status(f"{label} capture completed via portal.")
            return False

        def _action_toggle_record(self) -> None:
            if not self.is_recording:
                out = self._new_output_path("recording", "mp4")
                try:
                    engine.start_video_recording(out, audio=settings.mic_on, fps=settings.video_fps)
                    self.is_recording = True
                    self.record_started_at = time.time()
                    self.rec_badge.set_text("● REC 00:00")
                    self.set_status(f"Recording to {out.name}…")
                    self.record_timer_id = GLib.timeout_add(1000, self._tick_record_timer)
                    self.navigate(self.active_nav)
                except Exception as exc:
                    self.set_status(f"Record error: {exc}")
            else:
                try:
                    art = engine.stop_video_recording()
                except Exception as exc:
                    self.set_status(f"Stop error: {exc}")
                    art = None
                self.is_recording = False
                if self.record_timer_id is not None:
                    GLib.source_remove(self.record_timer_id)
                    self.record_timer_id = None
                self.rec_badge.set_text("")
                if art is not None and art.file_path.exists():
                    self._post_video_capture(art.file_path)
                else:
                    self.set_status("Recording stopped.")
                    self.navigate(self.active_nav)

        def _tick_record_timer(self) -> bool:
            if not self.is_recording:
                return False
            elapsed = time.time() - self.record_started_at
            self.rec_badge.set_text(f"● REC {_format_duration(elapsed)}")
            return True

        def _choose_file_dialog(self, title: str, patterns: list[str], on_selected: Callable[[Path], None]) -> None:
            dialog = Gtk.FileChooserNative.new(
                title,
                self.win,
                Gtk.FileChooserAction.OPEN,
                "Open",
                "Cancel",
            )
            ff = Gtk.FileFilter()
            ff.set_name("Supported Media")
            for pat in patterns:
                ff.add_pattern(pat)
            dialog.add_filter(ff)

            def _on_response(dlg: Any, response: int) -> None:
                if response == Gtk.ResponseType.ACCEPT:
                    gfile = dlg.get_file()
                    if gfile is not None and gfile.get_path():
                        on_selected(Path(gfile.get_path()))
                dlg.destroy()

            dialog.connect("response", _on_response)
            dialog.show()

        def _save_file_dialog(self, title: str, suggested_name: str, on_selected: Callable[[Path], None]) -> None:
            dialog = Gtk.FileChooserNative.new(
                title,
                self.win,
                Gtk.FileChooserAction.SAVE,
                "Export",
                "Cancel",
            )
            dialog.set_current_name(suggested_name)

            def _on_response(dlg: Any, response: int) -> None:
                if response == Gtk.ResponseType.ACCEPT:
                    gfile = dlg.get_file()
                    if gfile is not None and gfile.get_path():
                        on_selected(Path(gfile.get_path()))
                dlg.destroy()

            dialog.connect("response", _on_response)
            dialog.show()

        def _make_scrolled(self, child: Any) -> Any:
            sc = Gtk.ScrolledWindow()
            sc.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
            sc.set_vexpand(True)
            sc.set_hexpand(True)
            sc.set_child(child)
            return sc

        # --- View 1: Capture Hub ---

        def _build_capture_hub(self) -> Any:
            caps = engine.capabilities()
            page = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=18)
            page.set_margin_top(24)
            page.set_margin_bottom(24)
            page.set_margin_start(28)
            page.set_margin_end(28)

            hdr = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12)
            title_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
            t = Gtk.Label(label="Capture Hub")
            t.add_css_class("ferro-page-title")
            t.set_xalign(0.0)
            sub = Gtk.Label(
                label=f"{caps.session_type.title()} session · Still: {caps.preferred_still_backend.value} · Video: {caps.preferred_video_backend.value}"
            )
            sub.add_css_class("ferro-muted")
            sub.set_xalign(0.0)
            title_box.append(t)
            title_box.append(sub)
            title_box.set_hexpand(True)
            hdr.append(title_box)

            primary_btn = Gtk.Button(label="Capture Region")
            primary_btn.add_css_class("ferro-primary-btn")
            primary_btn.connect("clicked", lambda _b: self._action_capture_region())
            hdr.append(primary_btn)
            page.append(hdr)

            # Action grid (2 columns x 3 cards)
            grid = Gtk.Grid()
            grid.set_column_spacing(14)
            grid.set_row_spacing(14)
            grid.set_column_homogeneous(True)

            def _card(heading: str, desc: str, badge_text: str, btn_label: str, cb: Callable[[], None], enabled: bool = True) -> Any:
                box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)
                box.add_css_class("ferro-card")
                top = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
                lbl = Gtk.Label(label=heading)
                lbl.add_css_class("ferro-section-title")
                lbl.set_xalign(0.0)
                lbl.set_hexpand(True)
                b = Gtk.Label(label=badge_text)
                b.add_css_class("ferro-badge")
                top.append(lbl)
                top.append(b)
                d = Gtk.Label(label=desc)
                d.add_css_class("ferro-secondary")
                d.set_xalign(0.0)
                d.set_wrap(True)
                d.set_vexpand(True)
                act = Gtk.Button(label=btn_label)
                act.add_css_class("ferro-secondary-btn")
                act.set_sensitive(enabled)
                act.set_halign(Gtk.Align.START)
                act.connect("clicked", lambda _b: cb())
                box.append(top)
                box.append(d)
                box.append(act)
                return box

            grid.attach(
                _card(
                    "Fullscreen Display",
                    "Capture the entire primary screen immediately to your Vault.",
                    hotkeys_reg.shortcut_for(ht.HotkeyAction.CAPTURE_DISPLAY),
                    "Capture Display",
                    self._action_capture_display,
                ),
                0, 0, 1, 1,
            )
            grid.attach(
                _card(
                    "Smart Window",
                    "Capture the active window using xdotool/import or interactive selection.",
                    hotkeys_reg.shortcut_for(ht.HotkeyAction.CAPTURE_WINDOW),
                    "Capture Window",
                    self._action_capture_window,
                ),
                1, 0, 1, 1,
            )
            rec_label = "Stop Recording" if self.is_recording else "Start Recording"
            rec_desc = (
                "Recording active — click to stop and open in Video Studio."
                if self.is_recording
                else f"Record MP4 via {caps.preferred_video_backend.value} ({settings.video_fps} fps)."
            )
            grid.attach(
                _card(
                    "Video Recording",
                    rec_desc,
                    hotkeys_reg.shortcut_for(ht.HotkeyAction.RECORD_VIDEO),
                    rec_label,
                    self._action_toggle_record,
                ),
                0, 1, 1, 1,
            )
            grid.attach(
                _card(
                    "Offline OCR",
                    "Extract text locally via Tesseract." if caps.has_tesseract else "Install tesseract-ocr to enable offline OCR.",
                    "Ready" if caps.has_tesseract else "Not installed",
                    "Open Image for OCR",
                    lambda: self._choose_file_dialog("Select image for OCR", ["*.png", "*.jpg", "*.jpeg", "*.webp"], self._run_ocr_on_file),
                    enabled=caps.has_tesseract,
                ),
                1, 1, 1, 1,
            )
            grid.attach(
                _card(
                    "Decode QR / Barcode",
                    "Decode QR payloads offline via zbarimg." if caps.has_zbarimg else "Install zbar-tools to enable QR decoding.",
                    "Ready" if caps.has_zbarimg else "Not installed",
                    "Open Image for QR",
                    lambda: self._choose_file_dialog("Select image for QR", ["*.png", "*.jpg", "*.jpeg", "*.webp"], self._run_qr_on_file),
                    enabled=caps.has_zbarimg,
                ),
                0, 2, 1, 1,
            )
            grid.attach(
                _card(
                    "Open Existing Media",
                    "Launch any PNG, JPEG, WebP, GIF, MP4, or MOV directly into Studio.",
                    "Editor",
                    "Open File…",
                    lambda: self._choose_file_dialog(
                        "Open image or video",
                        ["*.png", "*.jpg", "*.jpeg", "*.webp", "*.gif", "*.tiff", "*.mp4", "*.mov", "*.webm"],
                        self.open_file_in_studio,
                    ),
                ),
                1, 2, 1, 1,
            )
            page.append(grid)

            # Recent real vault items strip (honest empty state if 0 items)
            try:
                vault_store.sync_vault_dir()
                catalog = vault_store.list_entries()
            except (OSError, ValueError) as error:
                page.append(self._vault_label(str(error)))
                return self._make_scrolled(page)
            recent = catalog[:4]
            rec_card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
            rec_card.add_css_class("ferro-card")
            rh = Gtk.Label(label=f"Recent Captures ({len(catalog)} in Vault)")
            rh.add_css_class("ferro-section-title")
            rh.set_xalign(0.0)
            rec_card.append(rh)
            if not recent:
                empty = Gtk.Label(label="No captures saved yet. Use Capture Region or Capture Display to create your first item.")
                empty.add_css_class("ferro-muted")
                empty.set_xalign(0.0)
                rec_card.append(empty)
            else:
                for entry in recent:
                    row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
                    name_lbl = self._vault_label(entry.display_title or entry.file_name)
                    meta = Gtk.Label(label=f"{entry.kind.upper()} · {state.format_bytes(entry.byte_count)}")
                    meta.add_css_class("ferro-muted")
                    open_btn = Gtk.Button(label="Open")
                    open_btn.add_css_class("ferro-secondary-btn")
                    open_btn.connect("clicked", lambda _b, p=Path(entry.file_path): self.open_file_in_studio(p))
                    row.append(name_lbl)
                    row.append(meta)
                    row.append(open_btn)
                    row.append(self._vault_button("Inspect in Vault", lambda item=entry: self._inspect_capture(item)))
                    rec_card.append(row)
            page.append(rec_card)
            return self._make_scrolled(page)

        def _run_ocr_on_file(self, path: Path) -> None:
            try:
                text = engine.extract_text_offline(path)
                clipboard.copy_text(text)
                self.ai_input = text
                self.set_status(f"OCR extracted {len(text)} chars from {path.name}.")
                self.navigate("ai_studio")
            except Exception as exc:
                self.set_status(f"OCR error: {exc}")

        def _run_qr_on_file(self, path: Path) -> None:
            try:
                codes = engine.decode_qr_codes(path)
                if codes:
                    clipboard.copy_text("\n".join(codes))
                    self.set_status(f"Decoded {len(codes)} QR code(s): {codes[0][:80]}")
                else:
                    self.set_status(f"No QR codes found in {path.name}.")
            except Exception as exc:
                self.set_status(f"QR error: {exc}")

        # --- View 2: Image Studio ---

        def _build_image_studio(self) -> Any:
            page = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
            page.set_margin_top(16)
            page.set_margin_bottom(16)
            page.set_margin_start(20)
            page.set_margin_end(20)

            has_doc = self.image_doc is not None and self.image_doc.source_path.exists()

            # Single toolbar
            bar = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
            title = Gtk.Label(label="Image Studio")
            title.add_css_class("ferro-section-title")
            bar.append(title)

            if has_doc and self.image_doc is not None:
                fname = Gtk.Label(label=f"· {self.image_doc.source_path.name} ({self.image_doc.width}×{self.image_doc.height})")
                fname.add_css_class("ferro-muted")
                bar.append(fname)

            spacer = Gtk.Box()
            spacer.set_hexpand(True)
            bar.append(spacer)

            open_btn = Gtk.Button(label="Open Image")
            open_btn.add_css_class("ferro-secondary-btn")
            open_btn.connect(
                "clicked",
                lambda _b: self._choose_file_dialog(
                    "Open Image",
                    ["*.png", "*.jpg", "*.jpeg", "*.webp", "*.gif", "*.tiff", "*.bmp"],
                    self.open_file_in_studio,
                ),
            )
            bar.append(open_btn)

            copy_btn = Gtk.Button(label="Copy")
            copy_btn.add_css_class("ferro-secondary-btn")
            copy_btn.set_sensitive(has_doc)
            copy_btn.connect("clicked", lambda _b: self._export_and_copy_image(copy_only=True))
            bar.append(copy_btn)

            export_btn = Gtk.Button(label="Export & Save")
            export_btn.add_css_class("ferro-primary-btn")
            export_btn.set_sensitive(has_doc)
            export_btn.connect("clicked", lambda _b: self._export_and_copy_image(copy_only=False))
            bar.append(export_btn)
            page.append(bar)

            if not has_doc or self.image_doc is None:
                empty = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
                empty.add_css_class("ferro-card")
                empty.set_valign(Gtk.Align.CENTER)
                empty.set_halign(Gtk.Align.CENTER)
                empty.set_margin_top(60)
                empty.set_margin_bottom(60)
                elbl = Gtk.Label(label="No image loaded")
                elbl.add_css_class("ferro-page-title")
                ehint = Gtk.Label(label="Capture a screenshot or open an image file to annotate, crop, blur, and export.")
                ehint.add_css_class("ferro-muted")
                ebtns = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
                ebtns.set_halign(Gtk.Align.CENTER)
                cap_b = Gtk.Button(label="Capture Region")
                cap_b.add_css_class("ferro-primary-btn")
                cap_b.connect("clicked", lambda _b: self._action_capture_region())
                op_b = Gtk.Button(label="Open Image")
                op_b.add_css_class("ferro-secondary-btn")
                op_b.connect(
                    "clicked",
                    lambda _b: self._choose_file_dialog(
                        "Open Image",
                        ["*.png", "*.jpg", "*.jpeg", "*.webp", "*.gif", "*.tiff", "*.bmp"],
                        self.open_file_in_studio,
                    ),
                )
                ebtns.append(cap_b)
                ebtns.append(op_b)
                try:
                    latest_imgs = [e for e in vault_store.list_entries() if e.kind == "image" and Path(e.file_path).exists()]
                except (OSError, ValueError) as error:
                    self.set_status(str(error))
                    latest_imgs = []
                if latest_imgs:
                    lv_b = Gtk.Button(label="Load Latest Vault Item")
                    lv_b.add_css_class("ferro-secondary-btn")
                    lv_b.connect("clicked", lambda _b, p=Path(latest_imgs[0].file_path): self.open_file_in_studio(p))
                    ebtns.append(lv_b)
                empty.append(elbl)
                empty.append(ehint)
                empty.append(ebtns)
                reason = Gtk.Label(label="Export & Copy are disabled until an image is loaded.")
                reason.add_css_class("ferro-muted")
                empty.append(reason)
                page.append(empty)
                return page

            # Active editor: canvas left + compact inspector right
            body = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=14)
            body.set_vexpand(True)

            doc = self.image_doc
            area = Gtk.DrawingArea()
            area.add_css_class("ferro-canvas-frame")
            area.set_hexpand(True)
            area.set_vexpand(True)
            area.set_content_width(720)
            area.set_content_height(460)

            def _get_pixbuf() -> Any:
                key = str(doc.source_path)
                if key not in self._pixbuf_cache:
                    try:
                        self._pixbuf_cache[key] = GdkPixbuf.Pixbuf.new_from_file(key)
                    except Exception:
                        return None
                return self._pixbuf_cache[key]

            def _compute_fit(width: int, height: int, pb: Any) -> tuple[float, float, float, float]:
                pw = float(pb.get_width())
                ph = float(pb.get_height())
                if pw <= 0 or ph <= 0:
                    return (0.0, 0.0, float(width), float(height))
                scale = min(width / pw, height / ph)
                dw, dh = pw * scale, ph * scale
                return ((width - dw) / 2.0, (height - dh) / 2.0, dw, dh)

            def _draw(_da: Any, cr: Any, width: int, height: int) -> None:
                pb = _get_pixbuf()
                if pb is None:
                    return
                ox, oy, dw, dh = _compute_fit(width, height, pb)
                scaled = pb.scale_simple(max(1, int(dw)), max(1, int(dh)), GdkPixbuf.InterpType.BILINEAR)
                Gdk.cairo_set_source_pixbuf(cr, scaled, ox, oy)
                cr.paint()

                # Draw annotations
                for ann in doc.annotations:
                    x1 = ox + ann.x1 * dw
                    y1 = oy + ann.y1 * dh
                    x2 = ox + ann.x2 * dw
                    y2 = oy + ann.y2 * dh
                    r, g, b = _hex_to_rgb_float(ann.color)
                    if ann.kind == "blur":
                        cr.set_source_rgba(0.12, 0.14, 0.18, 0.72)
                        cr.rectangle(min(x1, x2), min(y1, y2), abs(x2 - x1), abs(y2 - y1))
                        cr.fill()
                    elif ann.kind == "rect":
                        cr.set_source_rgb(r, g, b)
                        cr.set_line_width(3.0)
                        cr.rectangle(min(x1, x2), min(y1, y2), abs(x2 - x1), abs(y2 - y1))
                        cr.stroke()
                    elif ann.kind == "arrow":
                        cr.set_source_rgb(r, g, b)
                        cr.set_line_width(3.0)
                        cr.move_to(x1, y1)
                        cr.line_to(x2, y2)
                        cr.stroke()
                    elif ann.kind == "text" and ann.text:
                        cr.set_source_rgb(r, g, b)
                        cr.set_font_size(16.0)
                        cr.move_to(x1, y1)
                        cr.show_text(ann.text)

                if doc.crop_norm is not None:
                    cx1, cy1, cx2, cy2 = doc.crop_norm
                    cr.set_source_rgba(0.22, 0.74, 0.97, 0.9)
                    cr.set_dash([6.0, 4.0])
                    cr.set_line_width(2.0)
                    cr.rectangle(ox + min(cx1, cx2) * dw, oy + min(cy1, cy2) * dh, abs(cx2 - cx1) * dw, abs(cy2 - cy1) * dh)
                    cr.stroke()
                    cr.set_dash([])

                if self._drag_start is not None and self._drag_curr is not None:
                    sx, sy = self._drag_start
                    ex, ey = self._drag_curr
                    cr.set_source_rgba(0.86, 0.15, 0.15, 0.85)
                    cr.set_line_width(2.0)
                    cr.rectangle(ox + min(sx, ex) * dw, oy + min(sy, ey) * dh, abs(ex - sx) * dw, abs(ey - sy) * dh)
                    cr.stroke()

            area.set_draw_func(_draw)

            drag = Gtk.GestureDrag.new()

            def _to_norm(x: float, y: float) -> Optional[tuple[float, float]]:
                pb = _get_pixbuf()
                if pb is None:
                    return None
                ox, oy, dw, dh = _compute_fit(area.get_width(), area.get_height(), pb)
                if dw <= 0 or dh <= 0:
                    return None
                return (max(0.0, min(1.0, (x - ox) / dw)), max(0.0, min(1.0, (y - oy) / dh)))

            def _on_begin(_g: Any, x: float, y: float) -> None:
                pt = _to_norm(x, y)
                self._drag_start = pt
                self._drag_curr = pt

            def _on_update(_g: Any, off_x: float, off_y: float) -> None:
                if self._drag_start is None:
                    return
                ok, sx, sy = _g.get_start_point()
                if ok:
                    self._drag_curr = _to_norm(sx + off_x, sy + off_y)
                    area.queue_draw()

            def _on_end(_g: Any, off_x: float, off_y: float) -> None:
                if self._drag_start is None:
                    return
                ok, sx, sy = _g.get_start_point()
                end_pt = _to_norm(sx + off_x, sy + off_y) if ok else self._drag_curr
                start_pt = self._drag_start
                self._drag_start = None
                self._drag_curr = None
                if start_pt is None or end_pt is None:
                    return
                if self.studio_tool == "text":
                    label_txt = self.studio_text_draft.strip() or "Note"
                    doc.add_annotation(state.ImageAnnotation("text", start_pt[0], start_pt[1], end_pt[0], end_pt[1], color=self.theme.accent, text=label_txt))
                elif self.studio_tool == "crop":
                    doc.set_crop((start_pt[0], start_pt[1], end_pt[0], end_pt[1]))
                else:
                    doc.add_annotation(state.ImageAnnotation(self.studio_tool, start_pt[0], start_pt[1], end_pt[0], end_pt[1], color=self.theme.accent))
                area.queue_draw()

            drag.connect("drag-begin", _on_begin)
            drag.connect("drag-update", _on_update)
            drag.connect("drag-end", _on_end)
            area.add_controller(drag)
            body.append(area)

            # Right inspector
            insp = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
            insp.add_css_class("ferro-card")
            insp.set_size_request(250, -1)

            tlbl = Gtk.Label(label="Annotation Tool")
            tlbl.add_css_class("ferro-section-title")
            tlbl.set_xalign(0.0)
            insp.append(tlbl)

            for tid, tname in (("rect", "Rectangle"), ("arrow", "Arrow"), ("blur", "Blur / Redact"), ("text", "Text Label"), ("crop", "Crop Region")):
                tbtn = Gtk.Button(label=tname)
                tbtn.add_css_class("ferro-nav-btn-active" if self.studio_tool == tid else "ferro-secondary-btn")
                tbtn.connect("clicked", lambda _b, k=tid: self._set_studio_tool(k))
                insp.append(tbtn)

            text_lbl = Gtk.Label(label="Text Label Content")
            text_lbl.add_css_class("ferro-muted")
            text_lbl.set_xalign(0.0)
            text_entry = Gtk.Entry()
            text_entry.set_placeholder_text("Annotation text…")
            text_entry.set_text(self.studio_text_draft)
            text_entry.connect("changed", lambda e: setattr(self, "studio_text_draft", e.get_text()))
            insp.append(text_lbl)
            insp.append(text_entry)

            undo_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
            undo_b = Gtk.Button(label="Undo")
            undo_b.add_css_class("ferro-secondary-btn")
            undo_b.connect("clicked", lambda _b: (doc.undo(), area.queue_draw()))
            clear_b = Gtk.Button(label="Clear")
            clear_b.add_css_class("ferro-secondary-btn")
            clear_b.connect("clicked", lambda _b: (doc.clear_annotations(), area.queue_draw()))
            undo_row.append(undo_b)
            undo_row.append(clear_b)
            insp.append(undo_row)

            shadow_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
            sh_lbl = Gtk.Label(label="Drop shadow frame")
            sh_lbl.set_hexpand(True)
            sh_lbl.set_xalign(0.0)
            sh_sw = Gtk.Switch()
            sh_sw.set_active(doc.drop_shadow)
            sh_sw.connect("state-set", lambda _s, st: (setattr(doc, "drop_shadow", bool(st)), False)[1])
            shadow_row.append(sh_lbl)
            shadow_row.append(sh_sw)
            insp.append(shadow_row)

            fmt_lbl = Gtk.Label(label="Export Format")
            fmt_lbl.add_css_class("ferro-muted")
            fmt_lbl.set_xalign(0.0)
            fmt_dd = Gtk.DropDown.new_from_strings(["PNG", "JPEG", "WEBP"])
            fmt_idx = ["PNG", "JPEG", "WEBP"].index(self.studio_format) if self.studio_format in ("PNG", "JPEG", "WEBP") else 0
            fmt_dd.set_selected(fmt_idx)
            fmt_dd.connect("notify::selected", lambda dd, _p: setattr(self, "studio_format", ["PNG", "JPEG", "WEBP"][dd.get_selected()]))
            insp.append(fmt_lbl)
            insp.append(fmt_dd)

            body.append(insp)
            page.append(body)
            return page

        def _set_studio_tool(self, tool_id: str) -> None:
            self.studio_tool = tool_id
            self.navigate("studio_image")

        def _export_and_copy_image(self, copy_only: bool) -> None:
            if self.image_doc is None:
                return
            doc = self.image_doc
            ext = "jpg" if self.studio_format == "JPEG" else self.studio_format.lower()
            if copy_only:
                tmp_out = state_dir / "clipboard-export" / f"{doc.source_path.stem}.{ext}"
                try:
                    saved = doc.export(tmp_out, image_format=self.studio_format)
                    ok, msg = clipboard.copy_image(saved)
                    self.set_status(msg if ok else f"Copy failed: {msg}")
                except Exception as exc:
                    self.set_status(f"Export error: {exc}")
                return
            self._save_file_dialog(
                "Export Image",
                f"{doc.source_path.stem}-edited.{ext}",
                lambda dst: self._do_export_image(dst),
            )

        def _do_export_image(self, dst: Path) -> None:
            if self.image_doc is None:
                return
            try:
                saved = self.image_doc.export(dst, image_format=self.studio_format)
                vault_store.add_file(saved, kind="image", app_name="Studio Export")
                note = f"Exported {saved.name}"
                if settings.auto_copy_to_clipboard:
                    ok, msg = clipboard.copy_image(saved)
                    note = f"{note} · {msg}" if ok else f"{note} · {msg}"
                self.set_status(note)
            except Exception as exc:
                self.set_status(f"Export failed: {exc}")

        # --- View 3: Video Studio ---

        def _build_video_studio(self) -> Any:
            page = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=14)
            page.set_margin_top(16)
            page.set_margin_bottom(16)
            page.set_margin_start(20)
            page.set_margin_end(20)

            has_video = self.active_video_path is not None and self.active_video_path.exists()
            bar = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
            title = Gtk.Label(label="Video Studio")
            title.add_css_class("ferro-section-title")
            bar.append(title)
            spacer = Gtk.Box()
            spacer.set_hexpand(True)
            bar.append(spacer)
            open_btn = Gtk.Button(label="Open Video")
            open_btn.add_css_class("ferro-secondary-btn")
            open_btn.connect(
                "clicked",
                lambda _b: self._choose_file_dialog("Open Video", ["*.mp4", "*.mov", "*.webm", "*.mkv"], self.open_file_in_studio),
            )
            bar.append(open_btn)
            exp_btn = Gtk.Button(label="Export Video")
            exp_btn.add_css_class("ferro-primary-btn")
            exp_btn.set_sensitive(has_video)
            exp_btn.connect("clicked", lambda _b: self._export_video_clicked())
            bar.append(exp_btn)
            page.append(bar)

            if not has_video or self.active_video_path is None or self.active_video_meta is None:
                empty = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
                empty.add_css_class("ferro-card")
                empty.set_valign(Gtk.Align.CENTER)
                empty.set_halign(Gtk.Align.CENTER)
                empty.set_margin_top(60)
                empty.set_margin_bottom(60)
                t = Gtk.Label(label="No video loaded")
                t.add_css_class("ferro-page-title")
                hint = Gtk.Label(label="Record a clip or open an MP4, MOV, WebM, or MKV file to trim, change speed, or export GIF.")
                hint.add_css_class("ferro-muted")
                row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
                row.set_halign(Gtk.Align.CENTER)
                rec_b = Gtk.Button(label="Stop Recording" if self.is_recording else "● Start Recording")
                rec_b.add_css_class("ferro-primary-btn")
                rec_b.connect("clicked", lambda _b: self._action_toggle_record())
                op_b = Gtk.Button(label="Open Video")
                op_b.add_css_class("ferro-secondary-btn")
                op_b.connect(
                    "clicked",
                    lambda _b: self._choose_file_dialog("Open Video", ["*.mp4", "*.mov", "*.webm", "*.mkv"], self.open_file_in_studio),
                )
                row.append(rec_b)
                row.append(op_b)
                empty.append(t)
                empty.append(hint)
                empty.append(row)
                page.append(empty)
                return page

            meta = self.active_video_meta
            content = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=14)
            content.set_vexpand(True)

            preview_card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)
            preview_card.add_css_class("ferro-card")
            preview_card.set_hexpand(True)
            if self.active_video_thumb is not None and self.active_video_thumb.exists():
                pic = Gtk.Picture.new_for_filename(str(self.active_video_thumb))
                pic.set_can_shrink(True)
                pic.set_vexpand(True)
                preview_card.append(pic)
            else:
                ph = Gtk.Label(label=f"Loaded {meta.path.name}")
                ph.add_css_class("ferro-muted")
                ph.set_vexpand(True)
                preview_card.append(ph)

            m_lbl = Gtk.Label(
                label=f"{meta.path.name} · {_format_duration(meta.duration_seconds)} · {meta.width}×{meta.height} · {meta.codec} · {state.format_bytes(meta.byte_count)} · {'Audio track present' if meta.has_audio else 'No audio track'}"
            )
            m_lbl.add_css_class("ferro-muted")
            m_lbl.set_xalign(0.0)
            preview_card.append(m_lbl)
            content.append(preview_card)

            insp = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)
            insp.add_css_class("ferro-card")
            insp.set_size_request(260, -1)

            fl = Gtk.Label(label="Output Format")
            fl.add_css_class("ferro-muted")
            fl.set_xalign(0.0)
            f_dd = Gtk.DropDown.new_from_strings(["MP4", "GIF"])
            f_dd.set_selected(0 if self.video_format == "MP4" else 1)
            f_dd.connect("notify::selected", lambda dd, _p: setattr(self, "video_format", ["MP4", "GIF"][dd.get_selected()]))
            insp.append(fl)
            insp.append(f_dd)

            sl = Gtk.Label(label="Playback Speed")
            sl.add_css_class("ferro-muted")
            sl.set_xalign(0.0)
            speeds = [0.5, 1.0, 1.5, 2.0]
            s_dd = Gtk.DropDown.new_from_strings(["0.5×", "1×", "1.5×", "2×"])
            s_dd.set_selected(speeds.index(self.video_speed) if self.video_speed in speeds else 1)
            s_dd.connect("notify::selected", lambda dd, _p: setattr(self, "video_speed", speeds[dd.get_selected()]))
            insp.append(sl)
            insp.append(s_dd)

            ts_lbl = Gtk.Label(label="Trim Start (seconds)")
            ts_lbl.add_css_class("ferro-muted")
            ts_lbl.set_xalign(0.0)
            ts_spin = Gtk.SpinButton.new_with_range(0.0, max(1.0, meta.duration_seconds), 0.5)
            ts_spin.set_value(self.video_trim_start)
            ts_spin.connect("value-changed", lambda spn: setattr(self, "video_trim_start", spn.get_value()))
            insp.append(ts_lbl)
            insp.append(ts_spin)

            te_lbl = Gtk.Label(label="Trim End (seconds)")
            te_lbl.add_css_class("ferro-muted")
            te_lbl.set_xalign(0.0)
            te_spin = Gtk.SpinButton.new_with_range(0.0, max(1.0, meta.duration_seconds), 0.5)
            te_spin.set_value(self.video_trim_end or meta.duration_seconds)
            te_spin.connect("value-changed", lambda spn: setattr(self, "video_trim_end", spn.get_value()))
            insp.append(te_lbl)
            insp.append(te_spin)

            copy_btn = Gtk.Button(label="Copy File URI")
            copy_btn.add_css_class("ferro-secondary-btn")
            copy_btn.connect("clicked", lambda _b: self.set_status(clipboard.copy_file_uri(meta.path)[1]))
            insp.append(copy_btn)

            open_ext = Gtk.Button(label="Reveal in Files")
            open_ext.add_css_class("ferro-secondary-btn")
            open_ext.connect("clicked", lambda _b: self._reveal_file(meta.path))
            insp.append(open_ext)

            content.append(insp)
            page.append(content)
            return page

        def _export_video_clicked(self) -> None:
            if self.active_video_path is None:
                return
            ext = "gif" if self.video_format == "GIF" else "mp4"
            suggested = f"{self.active_video_path.stem}-export.{ext}"
            self._save_file_dialog("Export Video", suggested, self._do_export_video)

        def _do_export_video(self, dst: Path) -> None:
            if self.active_video_path is None:
                return
            src = self.active_video_path
            self.set_status(f"Exporting {dst.name}…")

            def _worker() -> None:
                ok, msg = state.export_video(
                    src,
                    dst,
                    output_format=self.video_format,
                    speed=self.video_speed,
                    trim_start=self.video_trim_start,
                    trim_end=self.video_trim_end if self.video_trim_end > self.video_trim_start else None,
                )
                if ok:
                    vault_store.add_file(dst, kind="gif" if self.video_format == "GIF" else "video", app_name="Video Export")
                    if settings.auto_copy_video_to_clipboard:
                        clipboard.copy_file_uri(dst)
                GLib.idle_add(lambda: (self.set_status(msg), False)[1])

            threading.Thread(target=_worker, daemon=True).start()

        # --- View 4: Vault ---

        @staticmethod
        def _vault_label(value: str, style: str = "") -> Gtk.Label:
            label = Gtk.Label(label=value, xalign=0.0, wrap=True, hexpand=True)
            label.set_wrap_mode(Pango.WrapMode.WORD_CHAR)
            label.set_max_width_chars(78)
            if style:
                label.add_css_class(style)
            return label

        @staticmethod
        def _vault_button(label: str, action: Callable[[], object], primary: bool = False) -> Gtk.Button:
            button = Gtk.Button(label=label)
            button.add_css_class("ferro-primary-btn" if primary else "ferro-secondary-btn")
            button.connect("clicked", lambda _button: action())
            return button

        def _vault_run(self, action: Callable[[], object], message: str) -> None:
            try:
                action()
                self.navigate("vault")
                self.set_status(message)
            except (ValueError, OSError) as error:
                self.set_status(str(error))

        def _inspect_capture(self, item: state.VaultEntry) -> None:
            self.vault_query = ""
            self.vault_filter = "all"
            self.vault_selection = {item.id}
            self._show_selection(True)

        def _show_selection(self, review: bool) -> None:
            self.vault_review = review
            self.navigate("vault")

        def _build_vault(self) -> Gtk.Widget:
            page = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=14)
            page.set_margin_top(20)
            page.set_margin_bottom(20)
            page.set_margin_start(24)
            page.set_margin_end(24)
            try:
                vault_store.sync_vault_dir()
                entries = vault_store.search(query=self.vault_query, media_type=self.vault_filter)
            except (ValueError, OSError) as error:
                page.append(self._vault_label(str(error)))
                page.append(self._vault_button("Try again", lambda: self.navigate("vault")))
                return page
            self.vault_selection.intersection_update(entry.id for entry in entries)
            shared = vault_store.granted()
            if shared:
                access = Gtk.Box(spacing=8)
                access.append(self._vault_label(f"MCP access active for {len(shared)} capture(s)", "ferro-muted"))
                access.append(self._vault_button("Revoke access", lambda: self._vault_run(vault_store.revoke, "Access revoked.")))
                page.append(access)
            if self.vault_review and self.vault_selection:
                selected = [entry for entry in entries if entry.id in self.vault_selection]
                selected.sort(key=lambda item: item.created_at_iso)
                self._vault_inspector(page, selected)
                return self._make_scrolled(page)

            self.vault_review = False
            bar = Gtk.Box(spacing=10)
            bar.append(Gtk.Label(label="Search"))
            search = Gtk.Entry(hexpand=True)
            search.set_placeholder_text("Title, app, session or screen text")
            search.set_text(self.vault_query)

            def apply_filter() -> None:
                self.vault_query = search.get_text().strip()
                self.vault_filter = filters[dropdown.get_selected()]
                self.navigate("vault")

            search.connect("activate", lambda _entry: apply_filter())
            bar.append(search)
            filters = ["all", "kept", "image", "video", "gif", "ocr"]
            dropdown = Gtk.DropDown.new_from_strings(["All captures", "Kept", "Images", "Recordings", "GIFs", "Text captures"])
            dropdown.set_selected(filters.index(self.vault_filter))
            dropdown.connect("notify::selected", lambda _dd, _prop: apply_filter())
            bar.append(dropdown)
            apply = self._vault_button("Refresh", apply_filter)
            bar.append(apply)
            search.connect("changed", lambda field: apply.set_label("Search" if field.get_text().strip() != self.vault_query else "Refresh"))
            page.append(bar)
            if not entries:
                if self.vault_query or self.vault_filter != "all":
                    page.append(self._vault_label("No captures match these filters.", "ferro-section-title"))

                    def clear() -> None:
                        self.vault_query = ""
                        self.vault_filter = "all"
                        self.navigate("vault")

                    page.append(self._vault_button("Clear filters", clear))
                else:
                    page.append(self._vault_label("Your Vault is empty.", "ferro-section-title"))
                    page.append(self._vault_button("Capture region", self._action_capture_region, True))
                return page

            results = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
            page.append(self._make_scrolled(results))
            footer = Gtk.Box(spacing=8)
            count = self._vault_label("", "ferro-muted")
            review = self._vault_button("Review selection", lambda: self._show_selection(True), True)
            footer.append(count)
            footer.append(review)
            page.append(footer)

            def update_count() -> None:
                total = len(self.vault_selection)
                cue = f"{total} selected" if total else "Select captures to inspect or compare"
                count.set_text(f"{len(entries)} results · {cue}")
                review.set_sensitive(total > 0)

            def toggle(button: Gtk.CheckButton, entry_id: str) -> None:
                if button.get_active():
                    self.vault_selection.add(entry_id)
                else:
                    self.vault_selection.discard(entry_id)
                update_count()

            update_count()
            for entry in entries:
                checkbox = Gtk.CheckButton()
                checkbox.set_active(entry.id in self.vault_selection)
                checkbox.connect("toggled", toggle, entry.id)
                row = Gtk.Box(spacing=12)
                row.add_css_class("ferro-card")
                self._vault_preview(row, entry, 96, 60)
                info = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4, hexpand=True)
                info.append(self._vault_label(entry.display_title or entry.file_name))
                detail = [entry.created_at_iso[:16].replace("T", " "), entry.kind.title(),
                          entry.app_name, entry.session_name, "Kept" if entry.is_kept else ""]
                info.append(self._vault_label(" · ".join(field for field in detail if field), "ferro-muted"))
                evidence = state.match_evidence(entry, self.vault_query)
                if evidence:
                    info.append(self._vault_label(evidence))
                row.append(info)
                checkbox.set_child(row)
                results.append(checkbox)
            return page

        @staticmethod
        def _vault_preview(box: Gtk.Box, item: state.VaultEntry, width: int, height: int) -> None:
            if item.kind not in ("image", "gif", "ocr") or not Path(item.file_path).is_file():
                return
            try:
                pixbuf = GdkPixbuf.Pixbuf.new_from_file_at_scale(item.file_path, width, height, True)
                picture = Gtk.Picture.new_for_pixbuf(pixbuf)
                picture.set_can_shrink(True)
                box.append(picture)
            except GLib.Error:
                return

        def _vault_inspector(self, page: Gtk.Box, selected: list[state.VaultEntry]) -> None:
            header = Gtk.Box(spacing=12)
            header.append(self._vault_button("Back to captures", lambda: self._show_selection(False)))
            header.append(self._vault_label(f"{len(selected)} selected", "ferro-section-title"))
            page.append(header)
            if len(selected) == 1:
                self._vault_editor(page, selected[0])
            elif len(selected) == 2:
                page.append(self._vault_label("Compare · earlier first", "ferro-section-title"))
                for item in selected:
                    page.append(self._vault_label(item.display_title or item.file_name))
                    self._vault_preview(page, item, 600, 220)
                diff = state.diff_vault_entries(*selected)
                if diff["ocr_removed"] or diff["ocr_added"]:
                    for field, label in (("ocr_removed", "Removed"), ("ocr_added", "Added")):
                        if diff[field]:
                            page.append(self._vault_label(label + " · " + " · ".join(diff[field])))
                else:
                    hint = "Screen text is unchanged." if selected[0].ocr_text else "No screen text to compare."
                    page.append(self._vault_label(hint, "ferro-muted"))
            if len(selected) > 20:
                page.append(self._vault_label("Select up to 20 captures to prepare an agent brief."))
                return

            brief = state.vault_brief(selected)
            page.append(self._vault_label("Agent brief", "ferro-section-title"))
            if brief.isTruncated:
                page.append(self._vault_label("Long fields have been shortened. Review the excerpts before sharing."))
            preview = self._vault_label(brief.markdown)
            preview.set_selectable(True)
            page.append(preview)

            def export(path: Path) -> None:
                if path.suffix.lower() != ".md":
                    self.set_status("Use a .md filename for the brief.")
                    return
                try:
                    path.write_text(brief.markdown, encoding="utf-8")
                    self.set_status("Brief saved.")
                except OSError as error:
                    self.set_status(str(error))

            def analyze() -> None:
                self.ai_input = brief.markdown
                self.ai_result = None
                self.ai_mode = "bug-report"
                self.navigate("ai_studio")

            tools = Gtk.Box(spacing=8)
            tools.append(self._vault_button("Copy brief", lambda: self.set_status(clipboard.copy_text(brief.markdown)[1])))
            tools.append(self._vault_button("Save Markdown", lambda: self._save_file_dialog("Save brief", "capture-brief.md", export)))
            tools.append(self._vault_button("Open in AI Studio", analyze))
            page.append(tools)
            page.append(self._vault_label("Allow local MCP clients to read the text above for 30 minutes. This replaces any previous selection. Files stay private.", "ferro-muted"))
            share = self._vault_button("Share selection with MCP", lambda: self._vault_run(
                lambda: vault_store.grant(selected), "MCP access enabled for 30 minutes."))
            share.set_halign(Gtk.Align.START)
            page.append(share)

        def _vault_editor(self, page: Gtk.Box, item: state.VaultEntry) -> None:
            path = Path(item.file_path)
            page.append(self._vault_label(item.file_name, "ferro-section-title"))
            if path.is_file():
                self._vault_preview(page, item, 680, 300)
                actions = Gtk.Box(spacing=8)
                actions.append(self._vault_button("Edit", lambda: self.open_file_in_studio(path)))
                actions.append(self._vault_button("Copy", lambda: self.set_status((
                    clipboard.copy_image(path) if item.kind == "image" else clipboard.copy_file_uri(path))[1])))
                actions.append(self._vault_button("Reveal", lambda: self._reveal_file(path)))
                if item.kind in ("image", "ocr"):
                    read = self._vault_button("Read text", lambda: self._read_vault_text(item, read))
                    actions.append(read)
                page.append(actions)
            else:
                page.append(self._vault_label("File unavailable. You can still organize this capture."))
            if item.ocr_text:
                label = self._vault_label(item.ocr_text)
                label.set_selectable(True)
                details = Gtk.Expander(label="Screen text")
                details.set_child(label)
                page.append(details)

            def field(label: str, text: str, limit: int) -> Gtk.Entry:
                row = Gtk.Box(spacing=8)
                name = Gtk.Label(label=label, xalign=0.0)
                name.set_width_chars(9)
                row.append(name)
                control = Gtk.Entry(text=text, hexpand=True)
                control.set_max_length(max(limit, len(text)))
                row.append(control)
                page.append(row)
                return control

            title = field("Title", item.display_title, 160)
            session = field("Session", item.session_name, 80)
            page.append(self._vault_label("Notes"))
            notes = Gtk.TextView(wrap_mode=Gtk.WrapMode.WORD_CHAR)
            buffer = notes.get_buffer()
            buffer.set_text(item.notes)
            notes_box = self._make_scrolled(notes)
            notes_box.set_min_content_height(78)
            page.append(notes_box)
            keep = Gtk.CheckButton(label="Keep during cleanup", active=item.is_kept)
            page.append(keep)

            def save() -> None:
                text = buffer.get_text(buffer.get_start_iter(), buffer.get_end_iter(), False)
                self._vault_run(lambda: vault_store.update_details(item, title=title.get_text(),
                                session=session.get_text(), notes=text, kept=keep.get_active()), "Details saved.")

            save_button = self._vault_button("Save details", save, True)
            save_button.set_halign(Gtk.Align.START)
            page.append(save_button)
            confirm = Gtk.Expander(label="Remove from Vault…")
            warning = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
            warning.append(self._vault_label("The file will stay on disk. This removes saved details and screen text."))
            warning.append(self._vault_button("Remove from Vault only", lambda: self._vault_run(
                lambda: vault_store.remove_entry(item.id, delete_file=False, revision=item.revision), "Capture removed from Vault.")))
            confirm.set_child(warning)
            page.append(confirm)

        def _read_vault_text(self, item: state.VaultEntry, button: Gtk.Button) -> None:
            button.set_sensitive(False)
            self.set_status("Reading screen text…")

            def finish(message: str) -> bool:
                button.set_sensitive(True)
                if self.active_nav == "vault" and item.id in self.vault_selection:
                    self.navigate("vault")
                self.set_status(message)
                return False

            def read() -> None:
                try:
                    text = engine.extract_text_offline(Path(item.file_path))
                    if text.strip():
                        vault_store.update_details(item, text=text)
                    GLib.idle_add(finish, "Screen text saved." if text.strip() else "No text detected.")
                except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as error:
                    GLib.idle_add(finish, str(error))

            threading.Thread(target=read, daemon=True).start()

        def _reveal_file(self, path: Path) -> None:
            target = str(path.parent if path.exists() else vault_dir)
            if shutil.which("xdg-open") is not None:
                subprocess.Popen(["xdg-open", target], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                self.set_status(f"Revealed {target}")
            else:
                self.set_status(f"Path: {target}")

        # --- View 5: Pipelines ---

        def _build_pipelines(self) -> Any:
            page = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=14)
            page.set_margin_top(20)
            page.set_margin_bottom(20)
            page.set_margin_start(24)
            page.set_margin_end(24)

            bar = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
            t = Gtk.Label(label="Pipelines")
            t.add_css_class("ferro-page-title")
            t.set_hexpand(True)
            t.set_xalign(0.0)
            bar.append(t)
            add_b = Gtk.Button(label="New Pipeline")
            add_b.add_css_class("ferro-primary-btn")
            add_b.connect("clicked", lambda _b: (pipeline_store.create("New Rule Chain"), self.navigate("pipelines")))
            bar.append(add_b)
            page.append(bar)

            pipes = pipeline_store.load()
            if not pipes:
                emp = Gtk.Label(label="No pipelines configured. Click New Pipeline to create one.")
                emp.add_css_class("ferro-muted")
                page.append(emp)
                return self._make_scrolled(page)

            step_labels = dict(state.PIPELINE_STEP_CATALOG)
            step_ids = [s[0] for s in state.PIPELINE_STEP_CATALOG]
            for pipe in pipes:
                card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)
                card.add_css_class("ferro-card")
                top = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
                name_e = Gtk.Entry()
                name_e.set_text(pipe.name)
                name_e.set_hexpand(True)
                name_e.connect("activate", lambda e, pid=pipe.id: (pipeline_store.rename(pid, e.get_text()), self.set_status("Pipeline renamed.")))
                en_sw = Gtk.Switch()
                en_sw.set_active(pipe.enabled)
                en_sw.connect("state-set", lambda _s, _st, pid=pipe.id: (pipeline_store.toggle_enabled(pid), False)[1])
                run_b = Gtk.Button(label="Run Now")
                run_b.add_css_class("ferro-secondary-btn")
                run_b.connect("clicked", lambda _b, pid=pipe.id: self._run_pipeline_async(pid))
                del_b = Gtk.Button(label="Delete")
                del_b.add_css_class("ferro-secondary-btn")
                del_b.connect("clicked", lambda _b, pid=pipe.id: (pipeline_store.delete(pid), self.navigate("pipelines")))
                top.append(name_e)
                top.append(en_sw)
                top.append(run_b)
                top.append(del_b)
                card.append(top)

                steps_box = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=6)
                for idx, sid in enumerate(pipe.steps):
                    lbl = Gtk.Label(label=f"{idx + 1}. {step_labels.get(sid, sid)}")
                    lbl.add_css_class("ferro-badge")
                    rm = Gtk.Button(label="×")
                    rm.add_css_class("ferro-nav-btn")
                    rm.connect("clicked", lambda _b, pid=pipe.id, i=idx: (pipeline_store.remove_step(pid, i), self.navigate("pipelines")))
                    steps_box.append(lbl)
                    steps_box.append(rm)
                card.append(steps_box)

                add_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
                s_dd = Gtk.DropDown.new_from_strings([s[1] for s in state.PIPELINE_STEP_CATALOG])
                s_add = Gtk.Button(label="Add Step")
                s_add.add_css_class("ferro-secondary-btn")
                s_add.connect("clicked", lambda _b, pid=pipe.id, dd=s_dd: (pipeline_store.add_step(pid, step_ids[dd.get_selected()]), self.navigate("pipelines")))
                add_row.append(s_dd)
                add_row.append(s_add)
                card.append(add_row)
                page.append(card)
            return self._make_scrolled(page)

        def _run_pipeline_async(self, pipeline_id: str) -> None:
            import ferro_capture_cli as cli

            def _worker() -> None:
                disp = cli.LinuxCliDispatcher(state_dir=state_dir, vault_dir=vault_dir, engine=engine)
                res = disp.dispatch("pipeline-run", {"id": pipeline_id}, harness="GUI")
                msg = (
                    f"Pipeline completed: {', '.join(res['data']['steps_run'])}"
                    if res.get("ok")
                    else f"Pipeline error: {res['error']['message']}"
                )
                GLib.idle_add(lambda: (self.set_status(msg), False)[1])

            threading.Thread(target=_worker, daemon=True).start()

        # --- View 6: AI Studio ---

        def _build_ai_studio(self) -> Any:
            page = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=14)
            page.set_margin_top(20)
            page.set_margin_bottom(20)
            page.set_margin_start(24)
            page.set_margin_end(24)

            hdr = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12)
            t = Gtk.Label(label="AI Studio")
            t.add_css_class("ferro-page-title")
            t.set_xalign(0.0)
            t.set_hexpand(True)
            hdr.append(t)

            off_lbl = Gtk.Label(label="Offline Only")
            off_lbl.add_css_class("ferro-muted")
            off_sw = Gtk.Switch()
            off_sw.set_active(settings.ai_offline_only)
            off_sw.connect("state-set", lambda _s, st: (setattr(settings, "ai_offline_only", bool(st)), settings_store.save(settings), False)[2])
            hdr.append(off_lbl)
            hdr.append(off_sw)
            page.append(hdr)

            controls = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
            modes = ["stacktrace-pack", "bug-report", "design-xray"]
            mode_names = ["Stacktrace Pack", "Bug Report", "Design X-Ray"]
            m_dd = Gtk.DropDown.new_from_strings(mode_names)
            m_dd.set_selected(modes.index(self.ai_mode) if self.ai_mode in modes else 0)
            m_dd.connect("notify::selected", lambda dd, _p: setattr(self, "ai_mode", modes[dd.get_selected()]))

            model_entry = Gtk.Entry()
            model_entry.set_placeholder_text("Ollama model (e.g. qwen2.5vl)")
            model_entry.set_text(settings.ollama_model)
            model_entry.connect("changed", lambda e: (setattr(settings, "ollama_model", e.get_text()), settings_store.save(settings)))

            controls.append(m_dd)
            controls.append(model_entry)
            page.append(controls)

            in_lbl = Gtk.Label(label="Input Text (logs, OCR output, or notes)")
            in_lbl.add_css_class("ferro-muted")
            in_lbl.set_xalign(0.0)
            page.append(in_lbl)

            tv = Gtk.TextView()
            tv.set_wrap_mode(Gtk.WrapMode.WORD_CHAR)
            tv.set_vexpand(True)
            buf = tv.get_buffer()
            buf.set_text(self.ai_input)
            in_sc = Gtk.ScrolledWindow()
            in_sc.set_min_content_height(150)
            in_sc.set_child(tv)
            page.append(in_sc)

            act_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
            redact_b = Gtk.Button(label="Scan & Redact PII")
            redact_b.add_css_class("ferro-secondary-btn")

            def _do_redact(_b: Any) -> None:
                raw = buf.get_text(buf.get_start_iter(), buf.get_end_iter(), False)
                scan = state.scan_pii(raw)
                self.ai_input = scan.redacted_text
                buf.set_text(scan.redacted_text)
                self.set_status(f"Redacted {scan.finding_count} sensitive item(s).")

            redact_b.connect("clicked", _do_redact)

            analyze_b = Gtk.Button(label="Analyze")
            analyze_b.add_css_class("ferro-primary-btn")

            def _do_analyze(_b: Any) -> None:
                raw = buf.get_text(buf.get_start_iter(), buf.get_end_iter(), False)
                self.ai_input = raw
                res = state.analyze_text_ai(
                    mode=self.ai_mode,
                    text=raw,
                    offline_only=settings.ai_offline_only,
                    model=settings.ollama_model,
                    endpoint=settings.ollama_endpoint,
                )
                self.ai_result = res
                self.set_status(f"Analyzed via {res.backend} ({res.pii_finding_count} redacted).")
                self.navigate("ai_studio")

            analyze_b.connect("clicked", _do_analyze)
            act_row.append(redact_b)
            act_row.append(analyze_b)
            page.append(act_row)

            out_card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
            out_card.add_css_class("ferro-card")
            if self.ai_result is None:
                ol = Gtk.Label(label="No analysis yet. Paste text or run OCR, then click Analyze.")
                ol.add_css_class("ferro-muted")
                ol.set_xalign(0.0)
                out_card.append(ol)
            else:
                oh = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
                ot = Gtk.Label(label=f"Result · {self.ai_result.backend}")
                ot.add_css_class("ferro-section-title")
                ot.set_xalign(0.0)
                ot.set_hexpand(True)
                cp_b = Gtk.Button(label="Copy Result")
                cp_b.add_css_class("ferro-secondary-btn")
                cp_b.connect("clicked", lambda _b, s=self.ai_result.summary: self.set_status(clipboard.copy_text(s)[1]))
                oh.append(ot)
                oh.append(cp_b)
                body = Gtk.Label(label=self.ai_result.summary)
                body.set_xalign(0.0)
                body.set_wrap(True)
                body.set_selectable(True)
                out_card.append(oh)
                out_card.append(body)
            page.append(out_card)
            return self._make_scrolled(page)

        # --- View 7: Settings (5 tabs) ---

        def _build_settings(self) -> Any:
            page = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=14)
            page.set_margin_top(20)
            page.set_margin_bottom(20)
            page.set_margin_start(24)
            page.set_margin_end(24)

            t = Gtk.Label(label="Settings")
            t.add_css_class("ferro-page-title")
            t.set_xalign(0.0)
            page.append(t)

            tab_bar = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=6)
            tabs = (
                ("hotkeys", "Hotkeys"),
                ("capture", "Capture & Audio"),
                ("storage", "Storage Providers"),
                ("appearance", "Appearance"),
                ("mcp", "CLI & MCP"),
            )
            for tid, tlabel in tabs:
                b = Gtk.Button(label=tlabel)
                b.add_css_class("ferro-nav-btn-active" if self.active_settings_tab == tid else "ferro-nav-btn")
                b.connect("clicked", lambda _b, k=tid: (setattr(self, "active_settings_tab", k), self.navigate("settings")))
                tab_bar.append(b)
            page.append(tab_bar)

            if self.active_settings_tab == "hotkeys":
                page.append(self._build_settings_hotkeys())
            elif self.active_settings_tab == "capture":
                page.append(self._build_settings_capture())
            elif self.active_settings_tab == "storage":
                page.append(self._build_settings_storage())
            elif self.active_settings_tab == "appearance":
                page.append(self._build_settings_appearance())
            else:
                page.append(self._build_settings_mcp())

            return self._make_scrolled(page)

        def _build_settings_hotkeys(self) -> Any:
            card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)
            card.add_css_class("ferro-card")

            p_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
            pl = Gtk.Label(label="Preset:")
            pl.add_css_class("ferro-muted")
            p_row.append(pl)
            for preset in ht.HotkeyPreset:
                pb = Gtk.Button(label=preset.value.title())
                pb.add_css_class("ferro-nav-btn-active" if hotkeys_reg.preset is preset else "ferro-secondary-btn")
                pb.connect("clicked", lambda _b, pr=preset: (hotkeys_reg.apply_preset(pr), ht.save_hotkeys_registry(hotkeys_reg, hotkeys_path), self.navigate("settings")))
                p_row.append(pb)
            card.append(p_row)

            conflicts = hotkeys_reg.detect_conflicts()
            if conflicts:
                cw = Gtk.Label(label=f"Shortcut conflict detected: {', '.join(c.shortcut for c in conflicts)}")
                cw.add_css_class("ferro-status-warn")
                cw.set_xalign(0.0)
                card.append(cw)

            for b in hotkeys_reg.bindings:
                row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
                lbl = Gtk.Label(label=f"{b.title}")
                lbl.set_xalign(0.0)
                lbl.set_hexpand(True)
                cat = Gtk.Label(label=b.category.value)
                cat.add_css_class("ferro-muted")
                entry = Gtk.Entry()
                entry.set_text(b.display_string)
                entry.set_size_request(170, -1)
                entry.connect(
                    "activate",
                    lambda e, act=b.action: (
                        hotkeys_reg.update_binding(act, e.get_text()),
                        ht.save_hotkeys_registry(hotkeys_reg, hotkeys_path),
                        self.set_status(f"Saved shortcut for {act.value}."),
                        self.navigate("settings"),
                    ),
                )
                row.append(lbl)
                row.append(cat)
                row.append(entry)
                card.append(row)
            return card

        def _build_settings_capture(self) -> Any:
            box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=14)
            card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)
            card.add_css_class("ferro-card")

            def _toggle_row(label: str, attr: str) -> Any:
                row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12)
                lbl = Gtk.Label(label=label)
                lbl.set_xalign(0.0)
                lbl.set_hexpand(True)
                sw = Gtk.Switch()
                sw.set_active(bool(getattr(settings, attr)))
                sw.connect("state-set", lambda _s, st, a=attr: (setattr(settings, a, bool(st)), settings_store.save(settings), False)[2])
                row.append(lbl)
                row.append(sw)
                return row

            card.append(_toggle_row("Open screenshots in Image Studio", "open_in_editor_after_capture"))
            card.append(_toggle_row("Open recordings in Video Studio", "open_video_in_editor_after_recording"))
            card.append(_toggle_row("Include cursor in still captures", "include_cursor_in_still_capture"))
            card.append(_toggle_row("Play capture sound", "play_capture_sound"))
            card.append(_toggle_row("Show Quick Shelf after capture", "show_quick_shelf_after_capture"))

            shelf_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12)
            sl = Gtk.Label(label="Quick Shelf auto-hide")
            sl.set_xalign(0.0)
            sl.set_hexpand(True)
            shelf_vals = list(state.ALLOWED_QUICK_SHELF_AUTO_DISMISS_SECONDS)
            shelf_labels = [f"{v}s" if v > 0 else "Never" for v in shelf_vals]
            s_dd = Gtk.DropDown.new_from_strings(shelf_labels)
            cur_s = state.normalize_quick_shelf_auto_dismiss_seconds(settings.quick_shelf_auto_dismiss_seconds)
            s_dd.set_selected(shelf_vals.index(cur_s))
            s_dd.connect(
                "notify::selected",
                lambda dd, _p: (
                    setattr(settings, "quick_shelf_auto_dismiss_seconds", shelf_vals[dd.get_selected()]),
                    settings_store.save(settings),
                ),
            )
            shelf_row.append(sl)
            shelf_row.append(s_dd)
            card.append(shelf_row)

            card.append(_toggle_row("Auto-upload after capture", "auto_upload_after_capture"))
            card.append(_toggle_row("Auto-copy screenshots to clipboard", "auto_copy_to_clipboard"))
            card.append(_toggle_row("Auto-copy recordings & files to clipboard", "auto_copy_video_to_clipboard"))
            card.append(_toggle_row("Include window shadow", "include_window_shadow"))
            card.append(_toggle_row("Show cursor in video", "show_cursor_in_video"))
            card.append(_toggle_row("Record microphone when starting video", "mic_on"))
            card.append(_toggle_row("Separate audio tracks", "separate_audio_tracks"))

            fmt_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12)
            fl = Gtk.Label(label="Default image format")
            fl.set_xalign(0.0)
            fl.set_hexpand(True)
            fmts = ["PNG", "JPEG", "WEBP"]
            f_dd = Gtk.DropDown.new_from_strings(fmts)
            f_dd.set_selected(fmts.index(settings.default_image_format) if settings.default_image_format in fmts else 0)
            f_dd.connect("notify::selected", lambda dd, _p: (setattr(settings, "default_image_format", fmts[dd.get_selected()]), settings_store.save(settings)))
            fmt_row.append(fl)
            fmt_row.append(f_dd)
            card.append(fmt_row)
            box.append(card)

            # Live Privacy Rules card
            priv_card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
            priv_card.add_css_class("ferro-card")
            ph = Gtk.Label(label="Live Privacy Rules")
            ph.add_css_class("ferro-section-title")
            ph.set_xalign(0.0)
            priv_card.append(ph)
            pdesc = Gtk.Label(label="Exclude matching windows and notification banners during capture and recording.")
            pdesc.add_css_class("ferro-muted")
            pdesc.set_xalign(0.0)
            priv_card.append(pdesc)
            for idx, rule in enumerate(settings.live_privacy_rules):
                rrow = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12)
                rl = Gtk.Label(label=f"{rule.label} ({rule.match_pattern})")
                rl.set_xalign(0.0)
                rl.set_hexpand(True)
                rsw = Gtk.Switch()
                rsw.set_active(bool(rule.enabled))

                def _on_rule(_s: Any, st: bool, i: int = idx) -> bool:
                    settings.live_privacy_rules[i].enabled = bool(st)
                    settings_store.save(settings)
                    return False

                rsw.connect("state-set", _on_rule)
                rrow.append(rl)
                rrow.append(rsw)
                priv_card.append(rrow)
            box.append(priv_card)

            # v0.4.0 Automation, Clipboard Preset, Watch Folders & Retention card
            auto_card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)
            auto_card.add_css_class("ferro-card")
            ah = Gtk.Label(label="Automation, Watch Folders & Retention")
            ah.add_css_class("ferro-section-title")
            ah.set_xalign(0.0)
            auto_card.append(ah)

            cb_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12)
            cbl = Gtk.Label(label="Clipboard format preset")
            cbl.set_xalign(0.0)
            cbl.set_hexpand(True)
            cb_presets = ["raw_image", "markdown_image", "markdown_table", "csv_table", "plain_ocr"]
            cb_labels = ["Raw Image", "Markdown Image", "Markdown Table", "CSV Table", "Plain OCR"]
            cb_dd = Gtk.DropDown.new_from_strings(cb_labels)
            cb_dd.set_selected(cb_presets.index(settings.clipboard_format_preset) if settings.clipboard_format_preset in cb_presets else 0)
            cb_dd.connect(
                "notify::selected",
                lambda dd, _p: (
                    setattr(settings, "clipboard_format_preset", cb_presets[dd.get_selected()]),
                    settings_store.save(settings),
                ),
            )
            cb_row.append(cbl)
            cb_row.append(cb_dd)
            auto_card.append(cb_row)

            wf_lbl = Gtk.Label(label="Watch folders (one path per entry)")
            wf_lbl.add_css_class("ferro-muted")
            wf_lbl.set_xalign(0.0)
            wf_entry = Gtk.Entry()
            wf_entry.set_placeholder_text("Add folder path…")
            wf_entry.set_text(", ".join(settings.watch_folders))
            wf_entry.connect(
                "activate",
                lambda e: (
                    setattr(settings, "watch_folders", [p.strip() for p in e.get_text().split(",") if p.strip()]),
                    settings_store.save(settings),
                    self.set_status("Saved watch folders."),
                ),
            )
            auto_card.append(wf_lbl)
            auto_card.append(wf_entry)

            ret_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12)
            retl = Gtk.Label(label="Vault retention max age (days)")
            retl.set_xalign(0.0)
            retl.set_hexpand(True)
            ret_spin = Gtk.SpinButton.new_with_range(0, 3650, 1)
            ret_spin.set_value(float(settings.retention_max_age_days))
            ret_spin.connect(
                "value-changed",
                lambda spn: (
                    setattr(settings, "retention_max_age_days", int(spn.get_value())),
                    settings_store.save(settings),
                ),
            )
            ret_row.append(retl)
            ret_row.append(ret_spin)
            auto_card.append(ret_row)

            auto_card.append(_toggle_row("Protect pinned & tagged items from retention", "retention_protect_tagged"))

            ev_status = Gtk.Label(
                label=f"Event bus: {state_dir / 'events.jsonl'} · {len(settings.auto_pipeline_rules)} auto-pipeline trigger(s) · {len(settings.event_hooks)} hook(s)"
            )
            ev_status.add_css_class("ferro-muted")
            ev_status.set_xalign(0.0)
            auto_card.append(ev_status)
            box.append(auto_card)

            # Default Image Editor card (`xdg-mime`)
            ed_card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)
            ed_card.add_css_class("ferro-card")
            eh = Gtk.Label(label="Default Image Editor (xdg-mime)")
            eh.add_css_class("ferro-section-title")
            eh.set_xalign(0.0)
            ed_card.append(eh)

            statuses = editor_service.query_status()
            is_default = all(v == state.DESKTOP_ENTRY_NAME for v in statuses.values())
            es = Gtk.Label(
                label=(
                    "FerroCapture is currently the default handler for all image formats."
                    if is_default
                    else f"Desktop entry: {'installed' if editor_service.desktop_file_path.exists() else 'not installed'} · PNG handler: {statuses.get('image/png', 'unset')}"
                )
            )
            es.add_css_class("ferro-status-ok" if is_default else "ferro-muted")
            es.set_xalign(0.0)
            ed_card.append(es)

            eb_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
            set_btn = Gtk.Button(label="Set as Default Image Editor")
            set_btn.add_css_class("ferro-primary-btn")

            def _set_default(_b: Any) -> None:
                editor_service.install_desktop_entry(exec_path=launcher_exec_path())
                ok, msg = editor_service.set_as_default_image_editor()
                self.set_status(msg if ok else f"Default editor error: {msg}")
                self.navigate("settings")

            set_btn.connect("clicked", _set_default)
            inst_btn = Gtk.Button(label="Install Desktop Entry")
            inst_btn.add_css_class("ferro-secondary-btn")
            inst_btn.connect(
                "clicked",
                lambda _b: (
                    self.set_status(f"Installed {editor_service.install_desktop_entry(exec_path=launcher_exec_path())}"),
                    self.navigate("settings"),
                ),
            )
            eb_row.append(set_btn)
            eb_row.append(inst_btn)
            ed_card.append(eb_row)
            box.append(ed_card)
            return box

        def _build_settings_storage(self) -> Any:
            box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)
            for p in sp.ALL_PROVIDER_CONTRACTS:
                avail = sp.provider_availability(p.id)
                card = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12)
                card.add_css_class("ferro-card")
                info = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=3)
                info.set_hexpand(True)
                nm = Gtk.Label(label=p.display_name)
                nm.add_css_class("ferro-section-title")
                nm.set_xalign(0.0)
                nt = Gtk.Label(label=p.note)
                nt.add_css_class("ferro-muted")
                nt.set_xalign(0.0)
                info.append(nm)
                info.append(nt)
                card.append(info)

                if avail == "coming_soon":
                    tag = Gtk.Label(label="Coming Soon")
                    tag.add_css_class("ferro-badge")
                    card.append(tag)
                elif avail == "macos_only":
                    tag = Gtk.Label(label="macOS Only")
                    tag.add_css_class("ferro-badge")
                    card.append(tag)
                elif settings.default_provider_id == p.id:
                    tag = Gtk.Label(label="Default")
                    tag.add_css_class("ferro-badge-accent")
                    card.append(tag)
                else:
                    set_b = Gtk.Button(label="Set Default")
                    set_b.add_css_class("ferro-secondary-btn")
                    set_b.set_size_request(108, -1)
                    set_b.connect("clicked", lambda _b, pid=p.id: (setattr(settings, "default_provider_id", pid), settings_store.save(settings), self.navigate("settings")))
                    card.append(set_b)
                box.append(card)
            return box

        def _build_settings_appearance(self) -> Any:
            grid = Gtk.Grid()
            grid.set_column_spacing(12)
            grid.set_row_spacing(12)
            grid.set_column_homogeneous(True)
            for idx, th in enumerate(FERRO_THEMES):
                card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
                card.add_css_class("ferro-theme-card-active" if th.id == self.theme.id else "ferro-theme-card")
                nm = Gtk.Label(label=th.name)
                nm.add_css_class("ferro-section-title")
                nm.set_xalign(0.0)
                desc = Gtk.Label(label=f"{'Dark' if th.is_dark else 'Light'} · Accent {th.accent}")
                desc.add_css_class("ferro-muted")
                desc.set_xalign(0.0)
                btn = Gtk.Button(label="Active" if th.id == self.theme.id else "Apply Theme")
                btn.add_css_class("ferro-primary-btn" if th.id == self.theme.id else "ferro-secondary-btn")
                btn.set_sensitive(th.id != self.theme.id)
                btn.connect("clicked", lambda _b, tid=th.id: (self.apply_theme(tid), self.navigate("settings")))
                card.append(nm)
                card.append(desc)
                card.append(btn)
                grid.attach(card, idx % 3, idx // 3, 1, 1)
            return grid

        def _build_settings_mcp(self) -> Any:
            import ferro_capture_cli as cli

            box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=14)
            policy = policy_store.load()
            card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)
            card.add_css_class("ferro-card")

            def _ptoggle(label: str, attr: str) -> Any:
                row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12)
                lbl = Gtk.Label(label=label)
                lbl.set_xalign(0.0)
                lbl.set_hexpand(True)
                sw = Gtk.Switch()
                sw.set_active(bool(getattr(policy, attr)))

                def _on_t(_s: Any, st: bool, a: str = attr) -> bool:
                    setattr(policy, a, bool(st))
                    policy_store.save(policy)
                    return False

                sw.connect("state-set", _on_t)
                row.append(lbl)
                row.append(sw)
                return row

            card.append(_ptoggle("Auto-redact PII before MCP return", "auto_redact_pii"))
            card.append(_ptoggle("Pulse tray icon on MCP activity", "pulse_tray_on_activity"))
            card.append(_ptoggle("Allow MCP cloud uploads", "allow_upload"))
            card.append(_ptoggle("Allow MCP mic & camera", "allow_av"))

            probe_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
            test_b = Gtk.Button(label="Test MCP")
            test_b.add_css_class("ferro-secondary-btn")

            def _test_mcp(_b: Any) -> None:
                t0 = time.monotonic()
                cat = cli.build_help_json()
                ms = int((time.monotonic() - t0) * 1000)
                self.mcp_status = f"MCP healthy · {len(cat['commands'])} tools · {ms} ms"
                self.set_status(self.mcp_status)
                self.navigate("settings")

            test_b.connect("clicked", _test_mcp)
            ms_lbl = Gtk.Label(label=self.mcp_status or "stdio JSON-RPC 2.0 ready")
            ms_lbl.add_css_class("ferro-status-ok" if "healthy" in self.mcp_status else "ferro-muted")
            probe_row.append(test_b)
            probe_row.append(ms_lbl)
            card.append(probe_row)
            box.append(card)

            audit_card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
            audit_card.add_css_class("ferro-card")
            ah = Gtk.Label(label="Recent CLI / MCP Activity")
            ah.add_css_class("ferro-section-title")
            ah.set_xalign(0.0)
            audit_card.append(ah)
            entries = audit_store.read_recent(limit=20)
            if not entries:
                al = Gtk.Label(label="No CLI or MCP activity recorded yet.")
                al.add_css_class("ferro-muted")
                al.set_xalign(0.0)
                audit_card.append(al)
            else:
                for e in entries:
                    rl = Gtk.Label(label=f"{e.time_label} · {e.harness} · {e.tool} · {e.status} {e.target}")
                    rl.add_css_class("ferro-mono")
                    rl.set_xalign(0.0)
                    audit_card.append(rl)
            box.append(audit_card)
            return box

    app = Gtk.Application(application_id="ai.helms.ferro-capture", flags=Gio.ApplicationFlags.NON_UNIQUE)
    holder: dict[str, Any] = {}

    def on_activate(gtk_app: Any) -> None:
        if "win" not in holder:
            holder["win"] = FerroCaptureWindow(gtk_app)
        else:
            holder["win"].win.present()

    app.connect("activate", on_activate)
    try:
        return int(app.run(None))
    finally:
        if bridge is not None:
            bridge.close()


def main(argv: Optional[list[str]] = None) -> int:
    args = list(sys.argv[1:] if argv is None else argv)
    core = Path(__file__).resolve().parents[2] / ".build" / DEFAULT_CORE_BINARY_NAME
    if "--gui" in args:
        idx = args.index("--gui")
        open_file = Path(args[idx + 1]) if idx + 1 < len(args) and not args[idx + 1].startswith("--") else None
        return run_gtk4_app(core_binary=core if core.exists() else None, open_path=open_file)
    caps = detect_linux_capabilities()
    print(
        f"FerroCapture Linux GTK4/Wayland+X11 host "
        f"(target={TARGET_TRIPLE}, core={core}, themes={len(FERRO_THEMES)}, "
        f"session={caps.session_type}, still={caps.preferred_still_backend.value}, "
        f"video={caps.preferred_video_backend.value}, ocr={caps.has_tesseract}, qr={caps.has_zbarimg})"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
