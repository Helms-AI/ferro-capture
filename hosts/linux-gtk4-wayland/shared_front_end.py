"""Starts the shared Ferro front end (`cli/`), which checks arguments and policy before this program runs anything."""
from __future__ import annotations

import json
import platform
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Optional


def default_program() -> Path:
    """The program sits beside the single-file runtime, or beside these modules in an installed package."""
    here = Path(__file__).resolve().parent
    folder = here.parent if here.is_file() else here
    name = f"ferro-capture-shared-linux-{platform.machine()}" if sys.platform == "linux" else "ferro-capture-shared"
    if (folder / name).exists() or here.is_file():
        return folder / name
    return here.parents[1] / "plugin" / "runtime" / name  # Running from a source checkout.


@dataclass(frozen=True)
class CheckedCommand:
    """One document from `plan` (see cli/command_line.ferro). `reply` is set when there is nothing to run."""

    command: str = ""
    arguments: Optional[dict[str, str]] = None
    state_dir: str = ""
    allow_upload: bool = False
    allow_av: bool = False
    redact_pii: bool = True
    reply: Optional[str] = None
    exit_code: int = 1
    refused_command: str = ""
    refused_target: str = ""


def read_checked_command(text: str) -> Optional[CheckedCommand]:
    """Returns None for anything that cannot be read exactly."""
    try:
        raw = json.loads(text)
    except ValueError:
        return None
    if not isinstance(raw, dict):
        return None
    for name in ("state_dir", "refused_command", "refused_target"):
        if not isinstance(raw.get(name, ""), str):
            return None
    state_dir = raw.get("state_dir", "")
    if "reply" in raw:
        reply, code = raw["reply"], raw.get("exit_code")
        if not isinstance(reply, str) or type(code) is not int:
            return None
        return CheckedCommand(
            reply=reply, exit_code=code, state_dir=state_dir,
            refused_command=raw.get("refused_command", ""), refused_target=raw.get("refused_target", ""),
        )
    command, arguments = raw.get("command"), raw.get("arguments")
    if not isinstance(command, str) or not isinstance(arguments, dict):
        return None
    if not all(isinstance(value, str) for value in arguments.values()):
        return None
    return CheckedCommand(
        command=command, arguments=arguments, state_dir=state_dir,
        allow_upload=raw.get("allow_upload") is True, allow_av=raw.get("allow_av") is True,
        redact_pii=raw.get("redact_pii") is not False,
    )


class SharedFrontEnd:
    def __init__(self, program: Path) -> None:
        self._program = program

    @property
    def is_installed(self) -> bool:
        return self._program.is_file()

    def run(self, arguments: list[str]) -> tuple[int, str]:
        done = subprocess.run([str(self._program), *arguments], stdout=subprocess.PIPE, stdin=subprocess.DEVNULL, check=False)
        return done.returncode, done.stdout.decode("utf-8", "replace")

    def start_relay(self, arguments: list[str]) -> "subprocess.Popen[str]":
        """Keeps this program's own stdin, so the agent talks to the relay directly."""
        return subprocess.Popen([str(self._program), "relay", *arguments], stdout=subprocess.PIPE, text=True, encoding="utf-8")
