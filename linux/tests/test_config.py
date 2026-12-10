from bikeshifters import config
from bikeshifters.core.buttons import ControllerButton as B
from bikeshifters.core.keys import KeyCombo
from bikeshifters.core.presets import PRESETS_BY_ID
from bikeshifters.core.zwift_protocol import HandshakeMode


def test_missing_or_corrupt_file_gives_defaults(tmp_path):
    path = tmp_path / "settings.json"
    assert config.load(path) == config.Settings()
    path.write_text("{not json")
    assert config.load(path) == config.Settings()
    assert config.Settings().profile.app == "zwift"


def test_round_trip(tmp_path):
    path = tmp_path / "nested" / "settings.json"
    settings = config.Settings(
        profile=PRESETS_BY_ID["biketerra"].profile().with_combo(B.Z, KeyCombo.parse("Ctrl+Alt+F5")),
        auto_connect=False,
        handshake_mode=HandshakeMode.UNLOCKED_BY_ZWIFT,
        show_all_buttons=True,
    )
    config.save(settings, path)
    assert config.load(path) == settings
    assert not path.with_suffix(".tmp").exists()


def test_bad_handshake_falls_back(tmp_path):
    path = tmp_path / "settings.json"
    path.write_text('{"handshakeMode": "telepathy"}')
    assert config.load(path).handshake_mode is HandshakeMode.CLICK_V2_SPLIT
