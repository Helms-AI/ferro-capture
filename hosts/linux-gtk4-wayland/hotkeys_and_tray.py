#!/usr/bin/env python3
"""`@ferro/hotkeys@1` registry (all 26 actions, 4 presets, conflict detection)
and StatusNotifierItem (`org.kde.StatusNotifierItem`) categorized tray menu builder.
"""
from __future__ import annotations

from dataclasses import dataclass
from enum import Enum
import json
import os
from pathlib import Path
from typing import Callable, Optional


class HotkeyCategory(Enum):
    STILL = "Still Capture"
    VIDEO = "Video & Replay"
    TOOLS = "Tools, OCR & Pins"
    APP = "App, Vault & Pipelines"


class HotkeyPreset(Enum):
    FERRO = "ferro"
    MACOS_NATIVE = "macos"
    CLEANSHOT = "cleanshot"
    SHAREX = "sharex"


class HotkeyAction(Enum):
    # Still Capture (7)
    CAPTURE_REGION = "capture_region"
    CAPTURE_REGION_IMAGE = "capture_region_image"
    CAPTURE_WINDOW = "capture_window"
    CAPTURE_DISPLAY = "capture_display"
    CAPTURE_SCROLL = "capture_scroll"
    REPEAT_LAST_REGION = "repeat_last_region"
    SELF_TIMER_CAPTURE = "self_timer_capture"
    # Video & Replay (7)
    RECORD_VIDEO = "record_video"
    RECORD_REGION_VIDEO = "record_region_video"
    RECORD_GIF = "record_gif"
    SAVE_REPLAY = "save_replay"
    PAUSE_RESUME_RECORD = "pause_resume_record"
    PRESENTER_DRAW = "presenter_draw"
    TOGGLE_MIC = "toggle_mic"
    # Tools, OCR & Pins (7)
    ASK_AI_REGION = "ask_ai_region"
    ASK_AI_REPLAY = "ask_ai_replay"
    GRAB_TEXT_OCR = "grab_text_ocr"
    DECODE_QR = "decode_qr"
    PIN_CLIPBOARD = "pin_clipboard"
    RULER_COLOR_PICKER = "ruler_color_picker"
    HIDE_DESKTOP_ICONS = "hide_desktop_icons"
    # App, Vault & Pipelines (5)
    OPEN_MAIN_APP = "open_main_app"
    OPEN_VAULT = "open_vault"
    QUICK_UPLOAD_LAST = "quick_upload_last"
    RUN_PIPELINE_SAFE_SHARE = "run_pipeline_safe_share"
    OPEN_SETTINGS = "open_settings"


@dataclass(frozen=True)
class HotkeyBinding:
    action: HotkeyAction
    title: str
    category: HotkeyCategory
    display_string: str
    portal_trigger: str


@dataclass(frozen=True)
class HotkeyConflict:
    shortcut: str
    actions: tuple[HotkeyAction, ...]


@dataclass(frozen=True)
class TrayMenuItem:
    id: str
    title: str
    shortcut: Optional[str] = None
    status_suffix: Optional[str] = None


@dataclass(frozen=True)
class TrayMenuSection:
    id: str
    heading: str
    items: tuple[TrayMenuItem, ...]


def _base_bindings() -> tuple[HotkeyBinding, ...]:
    return (
        # Still Capture (7)
        HotkeyBinding(HotkeyAction.CAPTURE_REGION, "Capture Region", HotkeyCategory.STILL, "Ctrl+Shift+4", "<Control><Shift>4"),
        HotkeyBinding(HotkeyAction.CAPTURE_REGION_IMAGE, "Capture Region Image", HotkeyCategory.STILL, "Alt+Super+4", "<Alt><Super>4"),
        HotkeyBinding(HotkeyAction.CAPTURE_WINDOW, "Smart Window", HotkeyCategory.STILL, "Ctrl+Shift+W", "<Control><Shift>w"),
        HotkeyBinding(HotkeyAction.CAPTURE_DISPLAY, "Fullscreen / Display", HotkeyCategory.STILL, "Ctrl+Shift+3", "<Control><Shift>3"),
        HotkeyBinding(HotkeyAction.CAPTURE_SCROLL, "Scrolling 2D Capture", HotkeyCategory.STILL, "Ctrl+Shift+S", "<Control><Shift>s"),
        HotkeyBinding(HotkeyAction.REPEAT_LAST_REGION, "Repeat Last Region", HotkeyCategory.STILL, "Ctrl+Shift+L", "<Control><Shift>l"),
        HotkeyBinding(HotkeyAction.SELF_TIMER_CAPTURE, "Self-Timer Capture", HotkeyCategory.STILL, "Ctrl+Shift+T", "<Control><Shift>t"),
        # Video & Replay (7)
        HotkeyBinding(HotkeyAction.RECORD_VIDEO, "Record Video 4K", HotkeyCategory.VIDEO, "Ctrl+Shift+5", "<Control><Shift>5"),
        HotkeyBinding(HotkeyAction.RECORD_REGION_VIDEO, "Record Region Video", HotkeyCategory.VIDEO, "Alt+Super+5", "<Alt><Super>5"),
        HotkeyBinding(HotkeyAction.RECORD_GIF, "Record GIF / WebP", HotkeyCategory.VIDEO, "Ctrl+Shift+G", "<Control><Shift>g"),
        HotkeyBinding(HotkeyAction.SAVE_REPLAY, "Save Rolling Replay", HotkeyCategory.VIDEO, "Ctrl+Shift+R", "<Control><Shift>r"),
        HotkeyBinding(HotkeyAction.PAUSE_RESUME_RECORD, "Pause / Resume Recording", HotkeyCategory.VIDEO, "Ctrl+Shift+Space", "<Control><Shift>space"),
        HotkeyBinding(HotkeyAction.PRESENTER_DRAW, "Presenter Draw & Laser", HotkeyCategory.VIDEO, "Ctrl+Shift+D", "<Control><Shift>d"),
        HotkeyBinding(HotkeyAction.TOGGLE_MIC, "Toggle Microphone", HotkeyCategory.VIDEO, "Ctrl+Shift+M", "<Control><Shift>m"),
        # Tools, OCR & Pins (7)
        HotkeyBinding(HotkeyAction.ASK_AI_REGION, "Ask AI About Region", HotkeyCategory.TOOLS, "Ctrl+Shift+A", "<Control><Shift>a"),
        HotkeyBinding(HotkeyAction.ASK_AI_REPLAY, "Ask AI About Last 30s", HotkeyCategory.TOOLS, "Alt+Super+A", "<Alt><Super>a"),
        HotkeyBinding(HotkeyAction.GRAB_TEXT_OCR, "Grab Text (Offline OCR)", HotkeyCategory.TOOLS, "Ctrl+Shift+O", "<Control><Shift>o"),
        HotkeyBinding(HotkeyAction.DECODE_QR, "Decode QR / Barcode", HotkeyCategory.TOOLS, "Ctrl+Shift+Q", "<Control><Shift>q"),
        HotkeyBinding(HotkeyAction.PIN_CLIPBOARD, "Pin Clipboard to Screen", HotkeyCategory.TOOLS, "Ctrl+Alt+P", "<Control><Alt>p"),
        HotkeyBinding(HotkeyAction.RULER_COLOR_PICKER, "Ruler & Color Picker", HotkeyCategory.TOOLS, "Ctrl+Shift+P", "<Control><Shift>p"),
        HotkeyBinding(HotkeyAction.HIDE_DESKTOP_ICONS, "Hide Desktop Icons", HotkeyCategory.TOOLS, "Ctrl+Shift+H", "<Control><Shift>h"),
        # App, Vault & Pipelines (5)
        HotkeyBinding(HotkeyAction.OPEN_MAIN_APP, "Open FerroCapture", HotkeyCategory.APP, "Ctrl+Alt+F", "<Control><Alt>f"),
        HotkeyBinding(HotkeyAction.OPEN_VAULT, "Open Local Vault", HotkeyCategory.APP, "Ctrl+Shift+V", "<Control><Shift>v"),
        HotkeyBinding(HotkeyAction.QUICK_UPLOAD_LAST, "Quick-Upload Last Capture", HotkeyCategory.APP, "Ctrl+Shift+U", "<Control><Shift>u"),
        HotkeyBinding(HotkeyAction.RUN_PIPELINE_SAFE_SHARE, "Pipeline: Share Safe Capture", HotkeyCategory.APP, "Ctrl+Shift+1", "<Control><Shift>1"),
        HotkeyBinding(HotkeyAction.OPEN_SETTINGS, "Open Preferences", HotkeyCategory.APP, "Ctrl+,", "<Control>comma"),
    )


def preset_bindings(preset: HotkeyPreset) -> tuple[HotkeyBinding, ...]:
    base = _base_bindings()
    if preset is HotkeyPreset.FERRO:
        return base
    if preset is HotkeyPreset.MACOS_NATIVE:
        overrides = {
            HotkeyAction.CAPTURE_REGION: ("Ctrl+Alt+Shift+4", "<Control><Alt><Shift>4"),
            HotkeyAction.CAPTURE_DISPLAY: ("Ctrl+Alt+Shift+3", "<Control><Alt><Shift>3"),
            HotkeyAction.RECORD_VIDEO: ("Ctrl+Alt+Shift+5", "<Control><Alt><Shift>5"),
        }
    elif preset is HotkeyPreset.CLEANSHOT:
        overrides = {
            HotkeyAction.CAPTURE_REGION: ("Ctrl+Shift+2", "<Control><Shift>2"),
            HotkeyAction.CAPTURE_SCROLL: ("Ctrl+Shift+6", "<Control><Shift>6"),
            HotkeyAction.GRAB_TEXT_OCR: ("Ctrl+Shift+7", "<Control><Shift>7"),
            HotkeyAction.PIN_CLIPBOARD: ("Ctrl+Shift+8", "<Control><Shift>8"),
        }
    else:  # SHAREX
        overrides = {
            HotkeyAction.CAPTURE_REGION: ("Ctrl+Print", "<Control>Print"),
            HotkeyAction.CAPTURE_WINDOW: ("Alt+Print", "<Alt>Print"),
            HotkeyAction.CAPTURE_DISPLAY: ("Print", "Print"),
            HotkeyAction.RECORD_VIDEO: ("Shift+Print", "<Shift>Print"),
        }

    result: list[HotkeyBinding] = []
    for b in base:
        if b.action in overrides:
            disp, trigger = overrides[b.action]
            result.append(HotkeyBinding(b.action, b.title, b.category, disp, trigger))
        else:
            result.append(b)
    return tuple(result)


class HotkeyAndTrayRegistry:
    """Manages all 26 global hotkeys (XDG GlobalShortcuts portal / X11 fallback)
    and projects the full categorized StatusNotifierItem tray menu.
    """

    def __init__(self, preset: HotkeyPreset = HotkeyPreset.FERRO) -> None:
        self._preset = preset
        self._bindings: list[HotkeyBinding] = list(preset_bindings(preset))

    @property
    def preset(self) -> HotkeyPreset:
        return self._preset

    @property
    def bindings(self) -> tuple[HotkeyBinding, ...]:
        return tuple(self._bindings)

    def shortcut_for(self, action: HotkeyAction) -> str:
        for b in self._bindings:
            if b.action is action:
                return b.display_string
        return ""

    def apply_preset(self, preset: HotkeyPreset) -> None:
        self._preset = preset
        self._bindings = list(preset_bindings(preset))

    def update_binding(self, action: HotkeyAction, display_string: str, portal_trigger: Optional[str] = None) -> None:
        trimmed = display_string.strip()
        if not trimmed:
            return
        for idx, b in enumerate(self._bindings):
            if b.action is action:
                self._bindings[idx] = HotkeyBinding(
                    action=b.action,
                    title=b.title,
                    category=b.category,
                    display_string=trimmed,
                    portal_trigger=portal_trigger if portal_trigger is not None else b.portal_trigger,
                )
                return

    def detect_conflicts(self) -> tuple[HotkeyConflict, ...]:
        grouped: dict[str, list[HotkeyAction]] = {}
        for b in self._bindings:
            key = b.display_string.strip()
            if not key:
                continue
            grouped.setdefault(key.lower(), []).append(b.action)
        conflicts: list[HotkeyConflict] = []
        for actions in grouped.values():
            if len(actions) > 1:
                display = self.shortcut_for(actions[0])
                conflicts.append(HotkeyConflict(shortcut=display, actions=tuple(actions)))
        conflicts.sort(key=lambda c: c.shortcut.lower())
        return tuple(conflicts)

    def build_status_notifier_menu(
        self,
        default_provider_name: str,
        replay_seconds: int,
        is_recording: bool,
        hide_desktop_icons: bool,
        recent_count: int,
    ) -> tuple[TrayMenuSection, ...]:
        """Full categorized `org.kde.StatusNotifierItem` menu matching macOS/Windows 1:1."""
        return (
            TrayMenuSection(
                id="app",
                heading="FerroCapture",
                items=(
                    TrayMenuItem(
                        id="open_main_app",
                        title="Open FerroCapture",
                        shortcut=self.shortcut_for(HotkeyAction.OPEN_MAIN_APP),
                        status_suffix="Recording" if is_recording else f"Replay {replay_seconds}s · Ready",
                    ),
                ),
            ),
            TrayMenuSection(
                id="still",
                heading="Capture Still",
                items=(
                    TrayMenuItem("capture_region", "Capture Region", self.shortcut_for(HotkeyAction.CAPTURE_REGION)),
                    TrayMenuItem("capture_region_image", "Capture Region Image", self.shortcut_for(HotkeyAction.CAPTURE_REGION_IMAGE)),
                    TrayMenuItem("capture_window", "Smart Window", self.shortcut_for(HotkeyAction.CAPTURE_WINDOW)),
                    TrayMenuItem("capture_display", "Fullscreen / Display", self.shortcut_for(HotkeyAction.CAPTURE_DISPLAY)),
                    TrayMenuItem("capture_scroll", "Scrolling 2D Capture", self.shortcut_for(HotkeyAction.CAPTURE_SCROLL)),
                    TrayMenuItem("repeat_last_region", "Repeat Last Region", self.shortcut_for(HotkeyAction.REPEAT_LAST_REGION)),
                    TrayMenuItem("self_timer_capture", "Self-Timer Capture", "3s / 5s ▸"),
                ),
            ),
            TrayMenuSection(
                id="video",
                heading="Video & Motion",
                items=(
                    TrayMenuItem("record_video", "Record Video 4K", self.shortcut_for(HotkeyAction.RECORD_VIDEO)),
                    TrayMenuItem("record_region_video", "Record Region Video", self.shortcut_for(HotkeyAction.RECORD_REGION_VIDEO)),
                    TrayMenuItem("record_gif", "Record GIF / WebP", self.shortcut_for(HotkeyAction.RECORD_GIF)),
                    TrayMenuItem("save_replay", f"Save Rolling Replay ({replay_seconds}s)", self.shortcut_for(HotkeyAction.SAVE_REPLAY)),
                    TrayMenuItem("pause_resume_record", "Pause / Resume Recording", self.shortcut_for(HotkeyAction.PAUSE_RESUME_RECORD)),
                    TrayMenuItem("presenter_draw", "Presenter Draw & Laser", self.shortcut_for(HotkeyAction.PRESENTER_DRAW)),
                ),
            ),
            TrayMenuSection(
                id="tools",
                heading="Tools & Utilities",
                items=(
                    TrayMenuItem("ask_ai_region", "Ask AI About Region", self.shortcut_for(HotkeyAction.ASK_AI_REGION)),
                    TrayMenuItem("ask_ai_replay", "Ask AI About Last 30s", self.shortcut_for(HotkeyAction.ASK_AI_REPLAY)),
                    TrayMenuItem("grab_text_ocr", "Grab Text (Offline OCR)", self.shortcut_for(HotkeyAction.GRAB_TEXT_OCR)),
                    TrayMenuItem("decode_qr", "Decode QR / Barcode", self.shortcut_for(HotkeyAction.DECODE_QR)),
                    TrayMenuItem("pin_clipboard", "Pin Clipboard to Screen", self.shortcut_for(HotkeyAction.PIN_CLIPBOARD)),
                    TrayMenuItem("ruler_color_picker", "Ruler & Color Picker", self.shortcut_for(HotkeyAction.RULER_COLOR_PICKER)),
                    TrayMenuItem(
                        "hide_desktop_icons",
                        "Hide Desktop Icons",
                        self.shortcut_for(HotkeyAction.HIDE_DESKTOP_ICONS),
                        "On" if hide_desktop_icons else "Off",
                    ),
                ),
            ),
            TrayMenuSection(
                id="footer",
                heading="Destinations & App",
                items=(
                    TrayMenuItem("save_target", "Save Target", status_suffix=f"{default_provider_name} ▸"),
                    TrayMenuItem("recent_captures", "Recent Captures", status_suffix=f"{recent_count} items ▸"),
                    TrayMenuItem("run_pipeline", "Run Pipeline", status_suffix="▸"),
                    TrayMenuItem("open_vault", "Vault", self.shortcut_for(HotkeyAction.OPEN_VAULT)),
                    TrayMenuItem("open_settings", "Settings", self.shortcut_for(HotkeyAction.OPEN_SETTINGS)),
                    TrayMenuItem("quit", "Quit", "Ctrl+Q"),
                ),
            ),
        )


def _atomic_write_json(path: Path, payload: dict[str, object]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(payload, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    os.replace(tmp, path)


def save_hotkeys_registry(registry: HotkeyAndTrayRegistry, path: Path) -> None:
    """Persist preset and all 26 shortcut bindings atomically to `hotkeys.json`."""
    payload: dict[str, object] = {
        "schema_version": 1,
        "preset": registry.preset.value,
        "bindings": {
            b.action.value: {
                "display_string": b.display_string,
                "portal_trigger": b.portal_trigger,
            }
            for b in registry.bindings
        },
    }
    _atomic_write_json(path, payload)


def load_hotkeys_registry(path: Path) -> HotkeyAndTrayRegistry:
    """Load persisted `hotkeys.json` (returning default `ferro` preset when absent or invalid)."""
    if not path.exists():
        return HotkeyAndTrayRegistry(HotkeyPreset.FERRO)
    try:
        raw = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return HotkeyAndTrayRegistry(HotkeyPreset.FERRO)

    preset_val = str(raw.get("preset", HotkeyPreset.FERRO.value))
    preset = HotkeyPreset.FERRO
    for candidate in HotkeyPreset:
        if candidate.value == preset_val:
            preset = candidate
            break
    reg = HotkeyAndTrayRegistry(preset)
    raw_bindings = raw.get("bindings")
    if isinstance(raw_bindings, dict):
        for action in HotkeyAction:
            entry = raw_bindings.get(action.value)
            if isinstance(entry, dict):
                disp = entry.get("display_string")
                trig = entry.get("portal_trigger")
                if isinstance(disp, str) and disp.strip():
                    reg.update_binding(action, disp.strip(), str(trig) if isinstance(trig, str) else None)
    return reg


class GlobalHotkeyDispatcher:
    """Maps GTK/X11/Portal trigger strings to `HotkeyAction` callbacks."""

    def __init__(self, registry: HotkeyAndTrayRegistry) -> None:
        self._registry = registry
        self._handlers: dict[HotkeyAction, Callable[[], None]] = {}

    @property
    def registry(self) -> HotkeyAndTrayRegistry:
        return self._registry

    def register(self, action: HotkeyAction, handler: Callable[[], None]) -> None:
        self._handlers[action] = handler

    def dispatch_action(self, action: HotkeyAction) -> bool:
        fn = self._handlers.get(action)
        if fn is None:
            return False
        fn()
        return True

    def attach_gtk_shortcuts(self, window: object) -> int:
        """Attach GTK4 `ShortcutController` entries to the main window when `gi` is available."""
        try:
            import gi  # type: ignore[import-not-found]

            gi.require_version("Gtk", "4.0")
            from gi.repository import Gtk  # type: ignore[import-not-found]
        except Exception:
            return 0
        controller = Gtk.ShortcutController.new()
        controller.set_scope(Gtk.ShortcutScope.GLOBAL)
        added = 0
        for binding in self._registry.bindings:
            handler = self._handlers.get(binding.action)
            if handler is None or not binding.portal_trigger:
                continue
            trigger = Gtk.ShortcutTrigger.parse_string(binding.portal_trigger)
            if trigger is None:
                continue

            def _make_cb(cb: Callable[[], None]) -> Callable[..., bool]:
                def _inner(*_args: object) -> bool:
                    cb()
                    return True

                return _inner

            shortcut = Gtk.Shortcut.new(trigger, Gtk.CallbackAction.new(_make_cb(handler)))
            controller.add_shortcut(shortcut)
            added += 1
        add_ctrl = getattr(window, "add_controller", None)
        if callable(add_ctrl):
            add_ctrl(controller)
        return added


class TrayController:
    """Builds and exposes the StatusNotifierItem / AppIndicator tray menu when available."""

    def __init__(self, registry: HotkeyAndTrayRegistry) -> None:
        self._registry = registry
        self._indicator: object = None
        self.available = False

    def build_menu_sections(
        self,
        default_provider_name: str,
        replay_seconds: int,
        is_recording: bool,
        hide_desktop_icons: bool,
        recent_count: int,
    ) -> tuple[TrayMenuSection, ...]:
        return self._registry.build_status_notifier_menu(
            default_provider_name=default_provider_name,
            replay_seconds=replay_seconds,
            is_recording=is_recording,
            hide_desktop_icons=hide_desktop_icons,
            recent_count=recent_count,
        )

    def try_attach_indicator(
        self,
        on_action: Callable[[str], None],
        default_provider_name: str = "Local Folder",
        replay_seconds: int = 60,
        is_recording: bool = False,
        hide_desktop_icons: bool = False,
        recent_count: int = 0,
    ) -> bool:
        try:
            import gi  # type: ignore[import-not-found]

            gi.require_version("AyatanaAppIndicator3", "0.1")
            from gi.repository import AyatanaAppIndicator3, Gtk  # type: ignore[import-not-found]
        except Exception:
            self.available = False
            return False

        indicator = AyatanaAppIndicator3.Indicator.new(
            "ai.helms.ferro-capture",
            "camera-photo-symbolic",
            AyatanaAppIndicator3.IndicatorCategory.APPLICATION_STATUS,
        )
        indicator.set_status(AyatanaAppIndicator3.IndicatorStatus.ACTIVE)
        menu = Gtk.Menu()
        sections = self.build_menu_sections(
            default_provider_name, replay_seconds, is_recording, hide_desktop_icons, recent_count
        )
        for idx, section in enumerate(sections):
            if idx > 0:
                menu.append(Gtk.SeparatorMenuItem())
            for item in section.items:
                label = item.title
                if item.status_suffix:
                    label = f"{label} ({item.status_suffix})"
                elif item.shortcut:
                    label = f"{label}  {item.shortcut}"
                mi = Gtk.MenuItem(label=label)
                action_id = item.id
                mi.connect("activate", lambda _w, aid=action_id: on_action(aid))
                menu.append(mi)
        menu.show_all()
        indicator.set_menu(menu)
        self._indicator = indicator
        self.available = True
        return True
