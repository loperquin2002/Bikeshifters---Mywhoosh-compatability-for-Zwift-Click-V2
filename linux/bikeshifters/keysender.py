"""Synthetic keystrokes through a uinput virtual keyboard.

uinput works at the kernel level, so it reaches X11, Wayland and Wine/Proton games alike, but it
needs write access to /dev/uinput (see packaging/60-bikeshifters-uinput.rules).
"""

from __future__ import annotations

import asyncio
import time

from .core.keys import KeyCombo

#: Taps shorter than this can be missed by games that poll key state once per frame,
#: so a release that follows its press too quickly is delayed until this much time has passed.
#: 50 ms matches BikeControl's key click duration.
MIN_PRESS_SECONDS = 0.05

FIX_HINT = "run linux/scripts/install.sh (installs a udev rule for /dev/uinput), then log out and back in"


class UInputKeySender:
    """Must be used from the asyncio event loop thread (delayed releases use the loop)."""

    def __init__(self) -> None:
        self._ui = None
        self._error: str | None = None
        self._last_attempt = 0.0
        self._pressed_at: dict[int, float] = {}
        #: Delayed releases, by key code.
        self._pending: dict[int, tuple[asyncio.TimerHandle, KeyCombo]] = {}
        self.open()

    def open(self) -> None:
        """Create the virtual keyboard. Done eagerly: compositors take a moment to notice a new
        input device, and keys sent before then are lost."""
        self._last_attempt = time.monotonic()
        try:
            from evdev import UInput, ecodes
        except ImportError:
            self._error = "python3-evdev is not installed"
            return
        try:
            # Advertise every ordinary key so any recorded "Key <n>" can be sent.
            self._ui = UInput({ecodes.EV_KEY: list(range(1, 249))}, name="BikeShifters virtual keyboard")
            self._error = None
        except PermissionError:
            self._error = f"no permission to write /dev/uinput – {FIX_HINT}"
        except FileNotFoundError:
            self._error = "/dev/uinput is missing – run `sudo modprobe uinput` or linux/scripts/install.sh"
        except Exception as e:  # evdev raises UInputError for other failures
            self._error = f"couldn't create the virtual keyboard: {e}"

    def problem(self) -> str | None:
        if self._ui is None and time.monotonic() - self._last_attempt > 2:
            self.open()  # the user may have fixed permissions meanwhile
        return self._error

    def press(self, combo: KeyCombo) -> None:
        """Press a combo and keep it held: modifiers go down first, then the key."""
        if self._ui is None:
            return
        self._flush(combo.code)
        for code in combo.modifier_codes:
            self._key(code, 1)
        self._key(combo.code, 1)
        self._pressed_at[combo.code] = time.monotonic()

    def release(self, combo: KeyCombo) -> None:
        """Release a combo previously passed to `press`: the key first, then modifiers in reverse."""
        if self._ui is None:
            return
        held_for = time.monotonic() - self._pressed_at.get(combo.code, 0)
        if held_for >= MIN_PRESS_SECONDS:
            self._release_now(combo)
            return
        try:
            loop = asyncio.get_running_loop()
        except RuntimeError:
            self._release_now(combo)
            return
        handle = loop.call_later(MIN_PRESS_SECONDS - held_for, self._release_now, combo)
        self._pending[combo.code] = (handle, combo)

    def close(self) -> None:
        for code in list(self._pending):
            self._flush(code)
        if self._ui is not None:
            self._ui.close()
            self._ui = None

    def _release_now(self, combo: KeyCombo) -> None:
        self._pending.pop(combo.code, None)
        self._pressed_at.pop(combo.code, None)
        if self._ui is None:
            return
        self._key(combo.code, 0)
        for code in reversed(combo.modifier_codes):
            self._key(code, 0)

    def _flush(self, code: int) -> None:
        """Run a delayed release now (before the same key is pressed again, or on close)."""
        pending = self._pending.pop(code, None)
        if pending is not None:
            handle, combo = pending
            handle.cancel()
            self._release_now(combo)

    def _key(self, code: int, value: int) -> None:
        from evdev import ecodes

        self._ui.write(ecodes.EV_KEY, code, value)
        self._ui.syn()
