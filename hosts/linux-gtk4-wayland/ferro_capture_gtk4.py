#!/usr/bin/env python3
"""FerroCapture Linux GTK4 / Wayland host parity module.

Pairs with cross-compiled `ferro-capture-core` (`linux-aarch64`) over `stdio_ndjson`
and provides real OS execution backends for:
- All 6 official `@ferro/theme@1` themes + GTK4 CSS token export
- `grim` + `slurp` (zero shell interpolation), `wf-recorder` (start/stop PID tracking),
  and `xdg-desktop-portal` (`Screenshot` / `ScreenCast`) over DBus
- Offline `tesseract <path> stdout` OCR and `zbarimg --raw -q <path>` QR decoding
- Runnable GTK4 `Gtk.Application` shell entrypoint when `gi` (`Gtk 4.0`) is installed
- Full 23-action hotkey registry, StatusNotifierItem tray menu (`hotkeys_and_tray.py`)
- All 9 `@ferro/storage@1` provider contracts + PKCE S256 + `libsecret` (`storage_providers.py`)
"""
from __future__ import annotations

import json
import os
import shutil
import signal
import subprocess
import sys
from dataclasses import dataclass
from datetime import datetime, timezone
from enum import Enum
from pathlib import Path
from typing import Any, Callable, Optional, Protocol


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


# --- Wayland / Portal / grim+slurp / wf-recorder Real Capture Engine ---


class LinuxCaptureBackendKind(Enum):
    XDG_PORTAL = "xdg-desktop-portal"
    GRIM_SLURP = "grim+slurp"
    WF_RECORDER = "wf-recorder"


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

    @property
    def preferred_still_backend(self) -> LinuxCaptureBackendKind:
        if self.has_grim and self.has_slurp:
            return LinuxCaptureBackendKind.GRIM_SLURP
        return LinuxCaptureBackendKind.XDG_PORTAL

    @property
    def preferred_video_backend(self) -> LinuxCaptureBackendKind:
        if self.has_wf_recorder:
            return LinuxCaptureBackendKind.WF_RECORDER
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
    def start_video_recording(self, output_path: Path, region: Optional[CaptureRegion] = None, audio: bool = True) -> LinuxCaptureArtifact: ...
    def stop_video_recording(self, timeout: float = 10.0) -> Optional[LinuxCaptureArtifact]: ...
    def extract_text_offline(self, image_path: Path) -> str: ...
    def decode_qr_codes(self, image_path: Path) -> list[str]: ...


RunFn = Callable[..., subprocess.CompletedProcess[str]]
PopenFn = Callable[..., Any]


def detect_linux_capabilities() -> LinuxCaptureCapabilities:
    session_type = os.environ.get("XDG_SESSION_TYPE", "wayland")
    has_dbus = shutil.which("gdbus") is not None or shutil.which("dbus-send") is not None
    return LinuxCaptureCapabilities(
        session_type=session_type,
        has_xdg_portal=has_dbus,
        has_grim=shutil.which("grim") is not None,
        has_slurp=shutil.which("slurp") is not None,
        has_wf_recorder=shutil.which("wf-recorder") is not None,
        has_tesseract=shutil.which("tesseract") is not None,
        has_secret_tool=shutil.which("secret-tool") is not None,
        has_zbarimg=shutil.which("zbarimg") is not None,
    )


class WaylandCaptureEngine:
    """Executes real `grim`+`slurp`, `wf-recorder` (with PID tracking), `xdg-desktop-portal`,
    `tesseract`, and `zbarimg` commands with zero shell interpolation.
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

    @property
    def active_recording_pid(self) -> Optional[int]:
        if self._active_proc is not None and self._active_proc.poll() is None:
            return int(self._active_proc.pid)
        if self._pid_file is not None and self._pid_file.exists():
            try:
                data = json.loads(self._pid_file.read_text(encoding="utf-8"))
                return int(data["pid"])
            except (OSError, KeyError, ValueError, json.JSONDecodeError):
                return None
        return None

    def capabilities(self) -> LinuxCaptureCapabilities:
        return self._caps

    def plan_region_capture(
        self,
        output_path: Path,
        region: Optional[CaptureRegion] = None,
    ) -> tuple[str, ...]:
        if self._caps.has_grim:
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
    ) -> tuple[str, ...]:
        if self._caps.has_wf_recorder:
            argv: list[str] = ["wf-recorder", "-f", str(output_path)]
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

    def capture_region(
        self,
        output_path: Path,
        region: Optional[CaptureRegion] = None,
        interactive_slurp: bool = False,
    ) -> LinuxCaptureArtifact:
        output_path.parent.mkdir(parents=True, exist_ok=True)
        now_iso = datetime.now(timezone.utc).isoformat()

        if self._caps.has_grim:
            argv: tuple[str, ...]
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

        raise RuntimeError("No Linux capture backend available (install `grim`+`slurp` or `xdg-desktop-portal`).")

    def build_region_artifact(
        self,
        output_path: Path,
        region: Optional[CaptureRegion] = None,
    ) -> LinuxCaptureArtifact:
        """Executes a real region capture (alias kept for backwards compatibility)."""
        return self.capture_region(output_path, region=region)

    def start_video_recording(
        self,
        output_path: Path,
        region: Optional[CaptureRegion] = None,
        audio: bool = True,
    ) -> LinuxCaptureArtifact:
        if self.active_recording_pid is not None:
            raise RuntimeError("A recording session is already active; call stop_video_recording() first.")
        output_path.parent.mkdir(parents=True, exist_ok=True)
        now_iso = datetime.now(timezone.utc).isoformat()

        if self._caps.has_wf_recorder:
            argv = self.plan_video_recording(output_path, region=region, audio=audio)
            proc = self._popen(
                list(argv),
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.PIPE,
            )
            self._active_proc = proc
            self._active_output = output_path
            self._active_argv = argv
            if self._pid_file is not None:
                self._pid_file.parent.mkdir(parents=True, exist_ok=True)
                self._pid_file.write_text(
                    json.dumps(
                        {
                            "pid": int(proc.pid),
                            "output_path": str(output_path),
                            "started_at_iso": now_iso,
                            "argv": list(argv),
                        }
                    ),
                    encoding="utf-8",
                )
            return LinuxCaptureArtifact(
                file_path=output_path,
                mode=LinuxCaptureMode.VIDEO_4K,
                backend=LinuxCaptureBackendKind.WF_RECORDER,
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

        raise RuntimeError("No Linux video backend available (install `wf-recorder` or `xdg-desktop-portal`).")

    def stop_video_recording(self, timeout: float = 10.0) -> Optional[LinuxCaptureArtifact]:
        proc = self._active_proc
        output_path = self._active_output
        argv = self._active_argv

        if proc is None:
            if self._pid_file is None or not self._pid_file.exists():
                return None
            try:
                data = json.loads(self._pid_file.read_text(encoding="utf-8"))
                pid = int(data["pid"])
                output_path = Path(str(data["output_path"]))
                argv = tuple(str(x) for x in data.get("argv", ()))
                os.kill(pid, signal.SIGINT)
            finally:
                self._pid_file.unlink(missing_ok=True)
            return LinuxCaptureArtifact(
                file_path=output_path,
                mode=LinuxCaptureMode.VIDEO_4K,
                backend=LinuxCaptureBackendKind.WF_RECORDER,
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
            backend=LinuxCaptureBackendKind.WF_RECORDER,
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
        # zbarimg exit code 4 means "no barcode found in image"
        if res.returncode == 4:
            return []
        if res.returncode != 0:
            raise RuntimeError(f"zbarimg failed (exit {res.returncode}): {res.stderr.strip()}")
        return [line.strip() for line in res.stdout.splitlines() if line.strip()]


def run_gtk4_app(
    core_binary: Optional[Path] = None,
    theme_id: str = "ferro",
) -> int:
    """Launch the native GTK4 `Gtk.Application` shell hydrated with `@ferro/theme@1` tokens."""
    try:
        import gi  # type: ignore[import-not-found]

        gi.require_version("Gtk", "4.0")
        from gi.repository import Gdk, Gtk  # type: ignore[import-not-found]
    except Exception as exc:
        print(
            f"GTK4 (`gi` / `Gtk 4.0`) unavailable in this environment: {exc}",
            file=sys.stderr,
        )
        return 1

    theme = resolve_theme(theme_id)
    engine = WaylandCaptureEngine()
    bridge: Optional[FerroCoreNdjsonClient] = None
    if core_binary is not None and core_binary.exists():
        bridge = FerroCoreNdjsonClient(CoreBridgeConfig(core_binary=core_binary, theme=theme.id))

    app = Gtk.Application(application_id="ai.helms.ferro-capture")

    def on_activate(gtk_app: Any) -> None:
        provider = Gtk.CssProvider()
        provider.load_from_data(theme.to_gtk4_css().encode("utf-8"))
        display = Gdk.Display.get_default()
        if display is not None:
            Gtk.StyleContext.add_provider_for_display(
                display,
                provider,
                Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION,
            )

        win = Gtk.ApplicationWindow(application=gtk_app)
        win.set_title("FerroCapture")
        win.set_default_size(1280, 760)

        root_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
        root_box.set_margin_top(16)
        root_box.set_margin_bottom(16)
        root_box.set_margin_start(24)
        root_box.set_margin_end(24)

        status_label = Gtk.Label(
            label=f"Ready · still={engine.capabilities().preferred_still_backend.value} · video={engine.capabilities().preferred_video_backend.value}"
        )
        status_label.set_xalign(0.0)

        capture_btn = Gtk.Button(label="Capture Region")

        def on_capture(_btn: Any) -> None:
            out_dir = Path.home() / "Pictures" / "FerroCapture"
            out_path = out_dir / f"ferro-{datetime.now(timezone.utc).strftime('%Y%m%d-%H%M%S')}.png"
            try:
                artifact = engine.capture_region(out_path, interactive_slurp=True)
                status_label.set_text(f"Saved {artifact.file_path.name}")
            except Exception as err:
                status_label.set_text(f"Capture error: {err}")

        capture_btn.connect("clicked", on_capture)
        root_box.append(capture_btn)
        root_box.append(status_label)
        win.set_child(root_box)
        win.present()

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
        return run_gtk4_app(core_binary=core if core.exists() else None)
    caps = detect_linux_capabilities()
    print(
        f"FerroCapture Linux GTK4/Wayland host "
        f"(target={TARGET_TRIPLE}, core={core}, themes={len(FERRO_THEMES)}, "
        f"still={caps.preferred_still_backend.value}, video={caps.preferred_video_backend.value}, "
        f"ocr={caps.has_tesseract}, qr={caps.has_zbarimg})"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
