import pytest

from bikeshifters.core.buttons import ControllerButton as B
from bikeshifters.core.keys import KeyCombo
from bikeshifters.core.mapping import MappingProfile, PressAction
from bikeshifters.core.presets import DEFAULT_PRESET, PRESETS, PRESETS_BY_ID, preset


@pytest.mark.parametrize("app", PRESETS, ids=lambda p: p.id)
def test_every_shortcut_parses_and_every_mapped_key_is_a_known_shortcut(app):
    for key in app.shortcuts:
        KeyCombo.parse(key)
    for button, mapping in app.profile().mappings.items():
        assert app.describe(mapping.combo), f"{app.id}: {button} → {mapping.combo} has no description"


def test_ids_are_unique():
    assert len(PRESETS_BY_ID) == len(PRESETS)


def test_mywhoosh_matches_the_mac_defaults():
    profile = PRESETS_BY_ID["mywhoosh"].profile()
    assert str(profile.mapping(B.SHIFT_UP_RIGHT).combo) == "K"
    assert str(profile.mapping(B.SHIFT_UP_LEFT).combo) == "I"
    assert str(profile.mapping(B.B).combo) == "I"
    assert profile.mapping(B.NAVIGATION_LEFT).action is PressAction.HOLD
    assert str(profile.mapping(B.Y).combo) == "H"
    assert profile.mapping(B.Z).combo is None


def test_ride_and_click_v1_buttons_copy_their_click_v2_equivalents():
    profile = PRESETS_BY_ID["biketerra"].profile()
    w = profile.mapping(B.SHIFT_UP_RIGHT)
    s = profile.mapping(B.SHIFT_UP_LEFT)
    assert str(w.combo) == "W" and str(s.combo) == "S"
    assert profile.mapping(B.CLICK_PLUS) == profile.mapping(B.SHIFT_DOWN_RIGHT) == w
    assert profile.mapping(B.CLICK_MINUS) == profile.mapping(B.SHIFT_DOWN_LEFT) == s
    assert str(profile.mapping(B.ON_OFF_LEFT).combo) == "U"


def test_tacx_never_maps_quit():
    esc = KeyCombo.parse("Esc")
    assert all(m.combo != esc for m in PRESETS_BY_ID["tacx"].profile().mappings.values())


def test_profile_keeps_repeat_timing_and_records_app():
    base = MappingProfile(repeat_delay_ms=700, repeat_interval_ms=300)
    profile = PRESETS_BY_ID["rouvy"].profile(base)
    assert (profile.app, profile.repeat_delay_ms, profile.repeat_interval_ms) == ("rouvy", 700, 300)


def test_describe_and_fallbacks():
    assert DEFAULT_PRESET.describe(KeyCombo.parse("Space")) == "Use power-up"
    assert DEFAULT_PRESET.describe(KeyCombo.parse("Shift+Space")) is None
    assert DEFAULT_PRESET.describe(None) is None
    assert preset("nope").id == "custom"
    assert preset("custom").profile().mappings == {}
