"""Turns button press/release edges into keystrokes, per the current profile."""

from __future__ import annotations

import asyncio
from typing import Callable, Protocol

from .buttons import ControllerButton
from .keys import KeyCombo
from .mapping import Edge, MappingProfile, PressAction, Pressed


class KeySink(Protocol):
    def press(self, combo: KeyCombo) -> None: ...
    def release(self, combo: KeyCombo) -> None: ...
    #: Why keys can't be sent right now, or None if they can.
    def problem(self) -> str | None: ...


class MappingEngine:
    """Must be used from a single asyncio event loop thread (repeat timers are asyncio tasks)."""

    def __init__(self, profile: MappingProfile, sink: KeySink, log: Callable[[str], None] = lambda _: None):
        self.profile = profile
        self.sink = sink
        self.log = log
        self._enabled = True
        self._repeat_tasks: dict[ControllerButton, asyncio.Task] = {}
        #: Combos currently held down by HOLD buttons, so release sends the same combo even if the
        #: mapping changed while the button was down.
        self._held: dict[ControllerButton, KeyCombo] = {}

    @property
    def enabled(self) -> bool:
        return self._enabled

    @enabled.setter
    def enabled(self, value: bool) -> None:
        self._enabled = value
        if not value:
            self.release_all()

    def handle(self, edge: Edge) -> None:
        if isinstance(edge, Pressed):
            self._pressed(edge.button)
        else:
            self._released(edge.button)

    def release_all(self) -> None:
        """Release anything still held (on disconnect, disable, or quit)."""
        for task in self._repeat_tasks.values():
            task.cancel()
        self._repeat_tasks.clear()
        combos = set(self._held.values())
        self._held.clear()
        for combo in combos:
            self.sink.release(combo)

    def test(self, combo: KeyCombo) -> None:
        """Send one key, independent of any controller button."""
        if problem := self._down(combo):
            self.log(f"Test {combo}: skipped – {problem}")
            return
        self.sink.release(combo)
        self.log(f"Test → {combo}")

    def _pressed(self, button: ControllerButton) -> None:
        mapping = self.profile.mapping(button)
        combo = mapping.combo
        if not self._enabled or combo is None:
            return
        if problem := self._down(combo):
            self.log(f"{button.display_name}: {combo} skipped – {problem}")
            return
        if mapping.action is PressAction.HOLD:
            self._held[button] = combo
            self.log(f"{button.display_name} → {combo} (down)")
            return
        self.sink.release(combo)
        self.log(f"{button.display_name} → {combo}")
        if mapping.action is PressAction.REPEAT:
            if old := self._repeat_tasks.pop(button, None):
                old.cancel()
            self._repeat_tasks[button] = asyncio.get_running_loop().create_task(self._repeat(combo))

    async def _repeat(self, combo: KeyCombo) -> None:
        await asyncio.sleep(max(50, self.profile.repeat_delay_ms) / 1000)
        while self._enabled and self._down(combo) is None:
            self.sink.release(combo)
            await asyncio.sleep(max(50, self.profile.repeat_interval_ms) / 1000)

    def _released(self, button: ControllerButton) -> None:
        if task := self._repeat_tasks.pop(button, None):
            task.cancel()
        combo = self._held.pop(button, None)
        if combo is None:
            return
        # Another button may still be holding the same key.
        if combo not in self._held.values():
            self.sink.release(combo)
        self.log(f"{button.display_name} → {combo} (up)")

    def _down(self, combo: KeyCombo) -> str | None:
        """Press. Returns why it couldn't be sent, or None on success."""
        if problem := self.sink.problem():
            return problem
        self.sink.press(combo)
        return None
