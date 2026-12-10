"""Button → key assignments, behaviour settings, and press/release tracking."""

from __future__ import annotations

from dataclasses import dataclass, field, replace
from enum import Enum
from typing import Any, Iterable

from .buttons import ControllerButton
from .keys import KeyCombo


class PressAction(str, Enum):
    """What happens while a controller button is held."""

    #: Press and release the key once when the button goes down.
    TAP = "tap"
    #: Key goes down with the button and comes up with it (good for steering).
    HOLD = "hold"
    #: Tap once, then keep tapping while the button is held (good for shifting several gears).
    REPEAT = "repeatWhileHeld"

    @property
    def label(self) -> str:
        return {PressAction.TAP: "Tap", PressAction.HOLD: "Hold", PressAction.REPEAT: "Repeat"}[self]


@dataclass(frozen=True)
class ButtonMapping:
    combo: KeyCombo | None = None
    action: PressAction = PressAction.TAP


@dataclass(frozen=True)
class MappingProfile:
    """The full set of button → key assignments plus behaviour settings. Saved as JSON."""

    mappings: dict[ControllerButton, ButtonMapping] = field(default_factory=dict)
    #: ID of the trainer-app preset the mappings came from; used to describe what each key does.
    app: str = "zwift"
    #: Repeat timing for `PressAction.REPEAT`, in milliseconds.
    repeat_delay_ms: int = 400
    repeat_interval_ms: int = 180

    def mapping(self, button: ControllerButton) -> ButtonMapping:
        return self.mappings.get(button, ButtonMapping())

    def with_mapping(self, button: ControllerButton, mapping: ButtonMapping) -> MappingProfile:
        return replace(self, mappings={**self.mappings, button: mapping})

    def with_combo(self, button: ControllerButton, combo: KeyCombo | None) -> MappingProfile:
        return self.with_mapping(button, replace(self.mapping(button), combo=combo))

    def with_action(self, button: ControllerButton, action: PressAction) -> MappingProfile:
        return self.with_mapping(button, replace(self.mapping(button), action=action))

    # MARK: JSON

    def to_json(self) -> dict[str, Any]:
        return {
            "version": 1,
            "app": self.app,
            "repeatDelayMs": self.repeat_delay_ms,
            "repeatIntervalMs": self.repeat_interval_ms,
            "mappings": {
                button.value: {
                    "key": mapping.combo.display_name if mapping.combo else None,
                    "action": mapping.action.value,
                }
                for button, mapping in sorted(self.mappings.items(), key=lambda kv: kv[0].value)
            },
        }

    @classmethod
    def from_json(cls, data: dict[str, Any], defaults: MappingProfile | None = None) -> MappingProfile:
        """Lenient: unknown buttons, keys or actions are skipped rather than failing the whole profile."""
        base = defaults or cls()
        mappings: dict[ControllerButton, ButtonMapping] = {}
        for name, raw in (data.get("mappings") or {}).items():
            try:
                button = ControllerButton(name)
            except ValueError:
                continue
            try:
                combo = KeyCombo.parse(raw["key"]) if raw.get("key") else None
            except ValueError:
                combo = None
            try:
                action = PressAction(raw.get("action", "tap"))
            except ValueError:
                action = PressAction.TAP
            mappings[button] = ButtonMapping(combo, action)
        return cls(
            mappings=mappings,
            app=str(data.get("app", base.app)),
            repeat_delay_ms=int(data.get("repeatDelayMs", base.repeat_delay_ms)),
            repeat_interval_ms=int(data.get("repeatIntervalMs", base.repeat_interval_ms)),
        )


@dataclass(frozen=True)
class Pressed:
    button: ControllerButton


@dataclass(frozen=True)
class Released:
    button: ControllerButton


Edge = Pressed | Released


class ButtonStateTracker:
    """Turns successive "which buttons are down" snapshots into press / release edges."""

    def __init__(self) -> None:
        self.pressed: frozenset[ControllerButton] = frozenset()

    def update(self, now: Iterable[ControllerButton]) -> list[Edge]:
        now = frozenset(now)
        up = [Released(b) for b in sorted(self.pressed - now, key=lambda b: b.value)]
        down = [Pressed(b) for b in sorted(now - self.pressed, key=lambda b: b.value)]
        self.pressed = now
        return up + down

    def reset(self) -> list[Edge]:
        """Release everything (e.g. on disconnect) so no key stays stuck down."""
        return self.update(())
