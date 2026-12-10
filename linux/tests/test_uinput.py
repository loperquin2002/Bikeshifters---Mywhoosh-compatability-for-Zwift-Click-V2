"""Sends keys through the real uinput virtual keyboard and reads them back. Needs read/write access to
/dev/uinput and /dev/input/event*, so it only runs when BIKESHIFTERS_UINPUT_TEST=1 (set in CI)."""

import asyncio
import os
import time

import pytest

if os.environ.get("BIKESHIFTERS_UINPUT_TEST") != "1":
    pytest.skip("set BIKESHIFTERS_UINPUT_TEST=1 to test the real /dev/uinput", allow_module_level=True)

evdev = pytest.importorskip("evdev")

from bikeshifters.core.keys import KeyCombo  # noqa: E402
from bikeshifters.keysender import MIN_PRESS_SECONDS, UInputKeySender  # noqa: E402


def find_device(name: str) -> "evdev.InputDevice":
    deadline = time.monotonic() + 5
    while time.monotonic() < deadline:
        for path in evdev.list_devices():
            device = evdev.InputDevice(path)
            if device.name == name:
                return device
            device.close()
        time.sleep(0.1)
    raise AssertionError(f"{name!r} not found in {evdev.list_devices()}")


def key_events(device) -> list[tuple[int, int, float]]:
    events = []
    while (event := device.read_one()) is not None:
        if event.type == evdev.ecodes.EV_KEY:
            events.append((event.code, event.value, event.timestamp()))
    return events


def test_combo_reaches_the_virtual_keyboard_in_order_with_minimum_tap_length():
    sender = UInputKeySender()
    assert sender.problem() is None
    device = find_device("BikeShifters virtual keyboard")
    try:
        assert evdev.ecodes.KEY_K in device.capabilities()[evdev.ecodes.EV_KEY]

        async def tap():
            combo = KeyCombo.parse("Ctrl+Shift+K")
            sender.press(combo)
            sender.release(combo)  # immediately, like a Tap; the sender holds it for MIN_PRESS_SECONDS
            await asyncio.sleep(MIN_PRESS_SECONDS + 0.1)

        asyncio.run(tap())
        time.sleep(0.1)
        events = key_events(device)
        e = evdev.ecodes
        assert [(code, value) for code, value, _ in events] == [
            (e.KEY_LEFTCTRL, 1), (e.KEY_LEFTSHIFT, 1), (e.KEY_K, 1),
            (e.KEY_K, 0), (e.KEY_LEFTSHIFT, 0), (e.KEY_LEFTCTRL, 0),
        ]
        k_down = next(t for code, value, t in events if code == e.KEY_K and value == 1)
        k_up = next(t for code, value, t in events if code == e.KEY_K and value == 0)
        assert k_up - k_down >= MIN_PRESS_SECONDS * 0.9
    finally:
        device.close()
        sender.close()


def test_pressing_again_during_a_tap_sends_the_delayed_release_first():
    sender = UInputKeySender()
    device = find_device("BikeShifters virtual keyboard")
    try:
        async def double_tap():
            combo = KeyCombo.parse("A")
            sender.press(combo)
            sender.release(combo)  # delayed…
            sender.press(combo)  # …but sent now, before this press
            sender.release(combo)
            await asyncio.sleep(MIN_PRESS_SECONDS + 0.1)

        asyncio.run(double_tap())
        time.sleep(0.1)
        a = evdev.ecodes.KEY_A
        assert [(code, value) for code, value, _ in key_events(device)] == [(a, 1), (a, 0), (a, 1), (a, 0)]
    finally:
        device.close()
        sender.close()
