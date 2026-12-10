"""Runs Bluetooth, the mapping engine and the virtual keyboard on an asyncio loop in a background thread.

The GTK UI calls the public methods from its own thread; they hand the work to the loop. Updates go
back to the UI through `post`, which runs a callable on the UI thread.
"""

from __future__ import annotations

import asyncio
import threading
from typing import Callable

from .ble import Snapshot, ZwiftClickManager
from .core.buttons import ControllerButton
from .core.engine import MappingEngine
from .core.keys import KeyCombo
from .core.mapping import ButtonStateTracker, MappingProfile
from .core.zwift_protocol import HandshakeMode


class Backend:
    def __init__(
        self,
        profile: MappingProfile,
        post: Callable[[Callable[[], None]], None],
        on_log: Callable[[str], None],
        on_snapshot: Callable[[Snapshot], None],
        on_buttons: Callable[[frozenset[ControllerButton]], None],
        on_keyboard: Callable[[str | None], None],
    ) -> None:
        self._initial_profile = profile
        self._post = post
        self._on_log = on_log
        self._on_snapshot = on_snapshot
        self._on_buttons = on_buttons
        self._on_keyboard = on_keyboard
        self._loop = asyncio.new_event_loop()
        self._thread = threading.Thread(target=self._run, name="bikeshifters-backend", daemon=True)
        self._ready = threading.Event()
        self._tracker = ButtonStateTracker()
        self._keyboard_problem: str | None = "starting…"
        # Created on the loop thread in _setup.
        self.manager: ZwiftClickManager
        self.engine: MappingEngine

    # MARK: Lifecycle

    def start(self, auto_connect: bool, handshake: HandshakeMode) -> None:
        self._thread.start()
        self._ready.wait()
        self._call(self._apply_connection_settings, auto_connect, handshake)
        self._call(self.manager.start_scanning)

    def stop(self) -> None:
        """Release held keys, disconnect controllers and stop the loop. Blocks for up to a few seconds."""
        if not self._thread.is_alive():
            return
        future = asyncio.run_coroutine_threadsafe(self._shutdown(), self._loop)
        try:
            future.result(timeout=5)
        except Exception:
            pass
        self._loop.call_soon_threadsafe(self._loop.stop)
        self._thread.join(timeout=2)

    # MARK: Thread-safe API for the UI

    def set_profile(self, profile: MappingProfile) -> None:
        self._call(setattr, self.engine, "profile", profile)

    def set_enabled(self, enabled: bool) -> None:
        self._call(setattr, self.engine, "enabled", enabled)

    def set_connection_settings(self, auto_connect: bool, handshake: HandshakeMode) -> None:
        self._call(self._apply_connection_settings, auto_connect, handshake)

    def set_log_raw_packets(self, enabled: bool) -> None:
        self._call(setattr, self.manager, "log_raw_packets", enabled)

    def scan(self) -> None:
        self._call(self.manager.start_scanning)

    def stop_scanning(self) -> None:
        self._call(self.manager.stop_scanning)

    def connect(self, address: str) -> None:
        self._call(self.manager.connect, address)

    def disconnect(self, address: str) -> None:
        self._spawn(self.manager.disconnect(address))

    def resend_handshake(self) -> None:
        self._spawn(self.manager.resend_handshake())

    def test_key(self, combo: KeyCombo, delay: float) -> None:
        """Send `combo` after `delay` seconds, giving the user time to focus the trainer app."""
        async def run() -> None:
            await asyncio.sleep(delay)
            self.engine.test(combo)
        self._spawn(run())

    # MARK: Loop thread

    def _run(self) -> None:
        asyncio.set_event_loop(self._loop)
        self._loop.call_soon(self._setup)
        self._loop.run_forever()
        self._loop.close()

    def _setup(self) -> None:
        from .keysender import UInputKeySender

        self.manager = ZwiftClickManager(
            log=self._log,
            on_change=lambda snapshot: self._post(lambda: self._on_snapshot(snapshot)),
            on_buttons=self._buttons_changed,
        )
        self.engine = MappingEngine(self._initial_profile, UInputKeySender(), self._log)
        self._loop.create_task(self._watch_keyboard())
        self._ready.set()

    def _apply_connection_settings(self, auto_connect: bool, handshake: HandshakeMode) -> None:
        self.manager.auto_connect = auto_connect
        self.manager.handshake_mode = handshake

    def _buttons_changed(self, buttons: frozenset[ControllerButton]) -> None:
        for edge in self._tracker.update(buttons):
            self.engine.handle(edge)
        if not buttons:
            self.engine.release_all()
        self._post(lambda: self._on_buttons(buttons))

    async def _watch_keyboard(self) -> None:
        """Report the virtual keyboard's status, re-checking while it's broken (the user may fix it)."""
        while True:
            problem = self.engine.sink.problem()
            if problem != self._keyboard_problem:
                self._keyboard_problem = problem
                self._log(f"Virtual keyboard: {problem or 'ready'}")
                self._post(lambda p=problem: self._on_keyboard(p))
            await asyncio.sleep(2.5)

    async def _shutdown(self) -> None:
        self.engine.release_all()
        await self.manager.shutdown()
        self.engine.sink.close()
        for task in asyncio.all_tasks():  # keyboard watcher, pending test keys
            if task is not asyncio.current_task():
                task.cancel()

    def _log(self, text: str) -> None:
        self._post(lambda: self._on_log(text))

    def _call(self, fn: Callable, *args) -> None:
        self._loop.call_soon_threadsafe(fn, *args)

    def _spawn(self, coro) -> None:
        asyncio.run_coroutine_threadsafe(coro, self._loop)
