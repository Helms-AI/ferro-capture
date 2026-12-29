#!/usr/bin/env python3
"""`@ferro/hotkeys@1` registry (all 23 actions, 4 presets, conflict detection)
and StatusNotifierItem (`org.kde.StatusNotifierItem`) categorized tray menu builder.
"""
from __future__ import annotations

from dataclasses import dataclass
from enum import Enum
from typing import Optional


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
    # Still Capture (6)
    CAPTURE_REGION = "capture_region"
    CAPTURE_WINDOW = "capture_window"
    CAPTURE_DISPLAY = "capture_display"
    CAPTURE_SCROLL = "capture_scroll"
    REPEAT_LAST_REGION = "repeat_last_region"
    SELF_TIMER_CAPTURE = "self_timer_capture"
    # Video & Replay (6)
    RECORD_VIDEO = "record_video"
    RECORD_GIF = "record_gif"
    SAVE_REPLAY = "save_replay"
    PAUSE_RESUME_RECORD = "pause_resume_record"
    PRESENTER_DRAW = "presenter_draw"
    TOGGLE_MIC = "toggle_mic"
    # Tools, OCR & Pins (6)
    ASK_AI_REGION = "ask_ai_region"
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
        # Still Capture (6)
        HotkeyBinding(HotkeyAction.CAPTURE_REGION, "Capture Region", HotkeyCategory.STILL, "Ctrl+Shift+4", "<Control><Shift>4"),
        HotkeyBinding(HotkeyAction.CAPTURE_WINDOW, "Smart Window", HotkeyCategory.STILL, "Ctrl+Shift+W", "<Control><Shift>w"),
        HotkeyBinding(HotkeyAction.CAPTURE_DISPLAY, "Fullscreen / Display", HotkeyCategory.STILL, "Ctrl+Shift+3", "<Control><Shift>3"),
        HotkeyBinding(HotkeyAction.CAPTURE_SCROLL, "Scrolling 2D Capture", HotkeyCategory.STILL, "Ctrl+Shift+S", "<Control><Shift>s"),
        HotkeyBinding(HotkeyAction.REPEAT_LAST_REGION, "Repeat Last Region", HotkeyCategory.STILL, "Ctrl+Shift+L", "<Control><Shift>l"),
        HotkeyBinding(HotkeyAction.SELF_TIMER_CAPTURE, "Self-Timer Capture", HotkeyCategory.STILL, "Ctrl+Shift+T", "<Control><Shift>t"),
        # Video & Replay (6)
        HotkeyBinding(HotkeyAction.RECORD_VIDEO, "Record Video 4K", HotkeyCategory.VIDEO, "Ctrl+Shift+5", "<Control><Shift>5"),
        HotkeyBinding(HotkeyAction.RECORD_GIF, "Record GIF / WebP", HotkeyCategory.VIDEO, "Ctrl+Shift+G", "<Control><Shift>g"),
        HotkeyBinding(HotkeyAction.SAVE_REPLAY, "Save Rolling Replay", HotkeyCategory.VIDEO, "Ctrl+Shift+R", "<Control><Shift>r"),
        HotkeyBinding(HotkeyAction.PAUSE_RESUME_RECORD, "Pause / Resume Recording", HotkeyCategory.VIDEO, "Ctrl+Shift+Space", "<Control><Shift>space"),
        HotkeyBinding(HotkeyAction.PRESENTER_DRAW, "Presenter Draw & Laser", HotkeyCategory.VIDEO, "Ctrl+Shift+D", "<Control><Shift>d"),
        HotkeyBinding(HotkeyAction.TOGGLE_MIC, "Toggle Microphone", HotkeyCategory.VIDEO, "Ctrl+Shift+M", "<Control><Shift>m"),
        # Tools, OCR & Pins (6)
        HotkeyBinding(HotkeyAction.ASK_AI_REGION, "Ask AI About Region", HotkeyCategory.TOOLS, "Ctrl+Shift+A", "<Control><Shift>a"),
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
    """Manages all 23 global hotkeys (XDG GlobalShortcuts portal / X11 fallback)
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
