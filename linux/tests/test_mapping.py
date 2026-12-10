import asyncio
import json

import pytest

from bikeshifters.core.buttons import ControllerButton as B
from bikeshifters.core.engine import MappingEngine
from bikeshifters.core.keys import KeyCombo, Modifiers, key_code
from bikeshifters.core.mapping import (
    ButtonMapping, ButtonStateTracker, MappingProfile, PressAction, Pressed, Released,
)

K = KeyCombo.parse("K")
A = KeyCombo.parse("A")


def test_tracker_emits_edges_only_on_change():
    tracker = ButtonStateTracker()
    assert tracker.update({B.SHIFT_UP_RIGHT}) == [Pressed(B.SHIFT_UP_RIGHT)]
    assert tracker.update({B.SHIFT_UP_RIGHT}) == []  # repeated frame
    assert tracker.update({B.SHIFT_UP_RIGHT, B.B}) == [Pressed(B.B)]
    assert tracker.update({B.B}) == [Released(B.SHIFT_UP_RIGHT)]
    assert tracker.reset() == [Released(B.B)]
    assert not tracker.pressed


@pytest.mark.parametrize("text, code, modifiers, display", [
    ("K", 37, Modifiers.NONE, "K"),
    ("k", 37, Modifiers.NONE, "K"),
    ("Shift+Ctrl+K", 37, Modifiers.CTRL | Modifiers.SHIFT, "Ctrl+Shift+K"),
    ("Num +", 78, Modifiers.NONE, "Num +"),
    ("Shift+Num +", 78, Modifiers.SHIFT, "Shift+Num +"),
    ("Up", 103, Modifiers.NONE, "↑"),
    ("Page Down", 109, Modifiers.NONE, "Page Down"),
    ("Key 200", 200, Modifiers.NONE, "Key 200"),
])
def test_combo_parse_and_display(text, code, modifiers, display):
    combo = KeyCombo.parse(text)
    assert (combo.code, combo.modifiers, combo.display_name) == (code, modifiers, display)
    assert KeyCombo.parse(combo.display_name) == combo


@pytest.mark.parametrize("text", ["", "Hyper+K", "Ctrl+", "NotAKey"])
def test_combo_parse_rejects_garbage(text):
    with pytest.raises(ValueError):
        KeyCombo.parse(text)


def test_modifier_press_order():
    assert KeyCombo.parse("Super+Shift+Alt+Ctrl+1").modifier_codes == [29, 56, 42, 125]
    assert key_code("1") == 2 and key_code("0") == 11


def test_profile_round_trips_through_json():
    profile = MappingProfile(
        mappings={
            B.SHIFT_UP_RIGHT: ButtonMapping(K, PressAction.REPEAT),
            B.Z: ButtonMapping(KeyCombo.parse("Ctrl+Shift+1")),
            B.Y: ButtonMapping(None, PressAction.HOLD),
        },
        app="biketerra",
        repeat_interval_ms=250,
    )
    text = json.dumps(profile.to_json())
    assert '"shiftUpRight"' in text and '"Ctrl+Shift+1"' in text
    assert MappingProfile.from_json(json.loads(text)) == profile


def test_profile_from_json_skips_unknown_entries():
    data = {"mappings": {"warpDrive": {"key": "K"}, "b": {"key": "Bogus+K", "action": "explode"}}}
    profile = MappingProfile.from_json(data)
    assert profile.mappings == {B.B: ButtonMapping(None, PressAction.TAP)}


class FakeSink:
    def __init__(self):
        self.events: list[tuple[str, str]] = []
        self.blocked: str | None = None

    def press(self, combo):
        self.events.append(("down", str(combo)))

    def release(self, combo):
        self.events.append(("up", str(combo)))

    def problem(self):
        return self.blocked


def make_engine(**mappings: ButtonMapping):
    profile = MappingProfile(
        mappings={B(name): m for name, m in mappings.items()}, repeat_delay_ms=50, repeat_interval_ms=50,
    )
    sink = FakeSink()
    logs: list[str] = []
    return MappingEngine(profile, sink, logs.append), sink, logs


def test_tap_presses_and_releases_once():
    engine, sink, _ = make_engine(shiftUpRight=ButtonMapping(K))
    engine.handle(Pressed(B.SHIFT_UP_RIGHT))
    engine.handle(Released(B.SHIFT_UP_RIGHT))
    assert sink.events == [("down", "K"), ("up", "K")]


def test_hold_releases_with_button_even_if_mapping_changed():
    engine, sink, _ = make_engine(navigationLeft=ButtonMapping(A, PressAction.HOLD))
    engine.handle(Pressed(B.NAVIGATION_LEFT))
    assert sink.events == [("down", "A")]
    engine.profile = engine.profile.with_combo(B.NAVIGATION_LEFT, K)
    engine.handle(Released(B.NAVIGATION_LEFT))
    assert sink.events == [("down", "A"), ("up", "A")]


def test_shared_held_key_released_only_when_last_button_lets_go():
    engine, sink, _ = make_engine(
        navigationLeft=ButtonMapping(A, PressAction.HOLD), y=ButtonMapping(A, PressAction.HOLD),
    )
    engine.handle(Pressed(B.NAVIGATION_LEFT))
    engine.handle(Pressed(B.Y))
    engine.handle(Released(B.NAVIGATION_LEFT))
    assert ("up", "A") not in sink.events
    engine.handle(Released(B.Y))
    assert sink.events[-1] == ("up", "A")


def test_blocked_sink_logs_reason_and_sends_nothing():
    engine, sink, logs = make_engine(b=ButtonMapping(K))
    sink.blocked = "no access to /dev/uinput"
    engine.handle(Pressed(B.B))
    assert sink.events == []
    assert "no access to /dev/uinput" in logs[-1]


def test_disabled_engine_ignores_presses_and_releases_held_keys():
    engine, sink, _ = make_engine(a=ButtonMapping(A, PressAction.HOLD), b=ButtonMapping(K))
    engine.handle(Pressed(B.A))
    engine.enabled = False
    assert sink.events == [("down", "A"), ("up", "A")]
    engine.handle(Pressed(B.B))
    assert len(sink.events) == 2


def test_repeat_keeps_tapping_until_released():
    async def run():
        engine, sink, _ = make_engine(shiftUpRight=ButtonMapping(K, PressAction.REPEAT))
        engine.handle(Pressed(B.SHIFT_UP_RIGHT))
        await asyncio.sleep(0.18)  # first tap, then repeats after 50 ms delay every 50 ms
        engine.handle(Released(B.SHIFT_UP_RIGHT))
        taps = len(sink.events) // 2
        await asyncio.sleep(0.12)
        assert len(sink.events) // 2 == taps  # stopped
        return taps

    assert 3 <= asyncio.run(run()) <= 5


def test_release_all_stops_repeats():
    async def run():
        engine, sink, _ = make_engine(shiftUpRight=ButtonMapping(K, PressAction.REPEAT))
        engine.handle(Pressed(B.SHIFT_UP_RIGHT))
        engine.release_all()
        await asyncio.sleep(0.15)
        return sink.events

    assert asyncio.run(run()) == [("down", "K"), ("up", "K")]
