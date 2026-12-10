"""Settings, saved as JSON in $XDG_CONFIG_HOME/bikeshifters/settings.json."""

from __future__ import annotations

import json
import os
from dataclasses import dataclass, field
from pathlib import Path

from .core.mapping import MappingProfile
from .core.presets import DEFAULT_PRESET
from .core.zwift_protocol import HandshakeMode


@dataclass
class Settings:
    profile: MappingProfile = field(default_factory=DEFAULT_PRESET.profile)
    auto_connect: bool = True
    handshake_mode: HandshakeMode = HandshakeMode.CLICK_V2_SPLIT
    show_all_buttons: bool = False


def config_path() -> Path:
    base = os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config"
    return Path(base) / "bikeshifters" / "settings.json"


def load(path: Path | None = None) -> Settings:
    path = path or config_path()
    try:
        data = json.loads(path.read_text())
    except (OSError, ValueError):
        return Settings()
    defaults = Settings()
    try:
        handshake = HandshakeMode(data.get("handshakeMode", defaults.handshake_mode.value))
    except ValueError:
        handshake = defaults.handshake_mode
    return Settings(
        profile=MappingProfile.from_json(data["profile"]) if "profile" in data else defaults.profile,
        auto_connect=bool(data.get("autoConnect", True)),
        handshake_mode=handshake,
        show_all_buttons=bool(data.get("showAllButtons", False)),
    )


def save(settings: Settings, path: Path | None = None) -> None:
    path = path or config_path()
    data = {
        "profile": settings.profile.to_json(),
        "autoConnect": settings.auto_connect,
        "handshakeMode": settings.handshake_mode.value,
        "showAllButtons": settings.show_all_buttons,
    }
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n")
    tmp.replace(path)
