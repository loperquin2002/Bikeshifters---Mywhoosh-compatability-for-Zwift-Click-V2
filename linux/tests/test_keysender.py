"""UInputKeySender's delayed-release bookkeeping, against a fake uinput device (no /dev/uinput needed)."""

import asyncio
import sys
import types

import pytest

from bikeshifters.core.keys import KeyCombo


@pytest.fixture
def sender(monkeypatch):
    writes = []

    class FakeUInput:
        def __init__(self, *args, **kwargs):
            pass

        def write(self, _type, code, value):
            writes.append((code, value))

        def syn(self):
            pass

        def close(self):
            writes.append("closed")

    fake = types.ModuleType("evdev")
    fake.ecodes = types.SimpleNamespace(EV_KEY=1)
    fake.UInput = FakeUInput
    monkeypatch.setitem(sys.modules, "evdev", fake)
    from bikeshifters.keysender import UInputKeySender

    return UInputKeySender(), writes


def test_quick_release_is_delayed_then_sent(sender):
    s, writes = sender

    async def run():
        s.press(KeyCombo.parse("Ctrl+K"))
        s.release(KeyCombo.parse("Ctrl+K"))
        assert writes == [(29, 1), (37, 1)]  # release not sent yet
        await asyncio.sleep(0.08)

    asyncio.run(run())
    assert writes == [(29, 1), (37, 1), (37, 0), (29, 0)]


def test_repress_and_close_flush_pending_releases(sender):
    s, writes = sender

    async def run():
        a = KeyCombo.parse("A")
        s.press(a)
        s.release(a)
        s.press(a)  # flushes the first release
        s.release(a)
        s.close()  # flushes the second, so nothing stays held

    asyncio.run(run())
    assert writes == [(30, 1), (30, 0), (30, 1), (30, 0), "closed"]


def test_missing_evdev_is_reported(monkeypatch):
    monkeypatch.setitem(sys.modules, "evdev", None)
    from bikeshifters.keysender import UInputKeySender

    s = UInputKeySender()
    assert "evdev" in s.problem()
    s.press(KeyCombo.parse("A"))  # harmless no-ops
    s.release(KeyCombo.parse("A"))
