"""Opens the real GTK window and drives it. Needs PyGObject, GTK 4, libadwaita and a display (CI runs it
under Xvfb); skipped otherwise. Bluetooth and /dev/uinput may be missing: the window must cope."""

import os
import sys

import pytest

gi = pytest.importorskip("gi")
if not (os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY")):
    pytest.skip("no display", allow_module_level=True)
try:
    gi.require_version("Gtk", "4.0")
    gi.require_version("Gdk", "4.0")
    gi.require_version("Adw", "1")
except ValueError as e:
    pytest.skip(str(e), allow_module_level=True)

from gi.repository import Gdk, Gio, GLib  # noqa: E402

from bikeshifters.ble import Device, Snapshot, Status  # noqa: E402
from bikeshifters.core.buttons import ControllerButton as B  # noqa: E402
from bikeshifters.core.keys import KeyCombo  # noqa: E402
from bikeshifters.core.mapping import PressAction  # noqa: E402
from bikeshifters.core.presets import PRESETS, PRESETS_BY_ID  # noqa: E402
from bikeshifters.core.zwift_protocol import DeviceType  # noqa: E402


def test_window_opens_and_every_control_works(tmp_path, monkeypatch):
    monkeypatch.setenv("XDG_CONFIG_HOME", str(tmp_path))
    errors = []
    monkeypatch.setattr(sys, "excepthook", lambda *exc: errors.append(exc))

    from bikeshifters.app import BikeShiftersApp

    app = BikeShiftersApp()
    app.set_flags(Gio.ApplicationFlags.NON_UNIQUE)
    results = {}

    def drive():
        try:
            w = app._window
            results["default app"] = w.settings.profile.app

            device = Device("AA:BB", "Zwift Click", DeviceType.CLICK_V2_RIGHT, -50, Status.CONNECTED, 80)
            w._show_snapshot(Snapshot((device,), True, "Connected: Zwift Click v2 (right)", 80))
            results["device rows"] = len(w._device_rows)
            results["device title"] = w._device_rows["AA:BB"].get_title()
            w._show_snapshot(Snapshot((), False, "Not connected", None))
            results["device rows after"] = len(w._device_rows)

            w._show_pressed(frozenset({B.SHIFT_UP_RIGHT}))
            results["dot pressed"] = w._button_rows[B.SHIFT_UP_RIGHT]._dot.has_css_class("pressed")

            w._app_row.set_selected(PRESETS.index(PRESETS_BY_ID["biketerra"]))
            results["app"] = w.settings.profile.app
            results["+ key"] = str(w.settings.profile.mapping(B.SHIFT_UP_RIGHT).combo)
            results["+ subtitle"] = w._button_rows[B.SHIFT_UP_RIGHT].get_subtitle()

            recorder = w._button_rows[B.Z]._recorder
            recorder.emit("clicked")
            recorder._key_pressed(None, Gdk.KEY_F5, 63 + 8, Gdk.ModifierType.CONTROL_MASK)
            results["recorded"] = str(w.settings.profile.mapping(B.Z).combo)
            results["recorded subtitle"] = w._button_rows[B.Z].get_subtitle()
            results["recorder label"] = recorder.get_label()

            w._button_rows[B.Z]._action.set_selected(1)
            results["z action"] = w.settings.profile.mapping(B.Z).action

            w._repeat_delay.set_value(600)
            results["repeat delay"] = w.settings.profile.repeat_delay_ms

            w.settings.show_all_buttons = True
            w._refresh_profile()
            results["ride row visible"] = w._button_rows[B.ON_OFF_LEFT].get_visible()

            w._show_keyboard("no permission to write /dev/uinput")
            w._show_keyboard(None)
            for i in range(1100):
                w._append_log(f"line {i}")
            results["log lines"] = w._log_buffer.get_line_count()
            w._copy_log(None)
            w._test_key(None)
        except Exception as e:  # report instead of hanging the main loop
            errors.append(e)
        finally:
            app.quit()
        return False

    app.connect("activate", lambda _: GLib.timeout_add(1500, drive))
    app.run([])

    assert not errors, errors
    assert results["default app"] == "zwift"
    assert results["device rows"] == 1 and results["device title"] == "Zwift Click v2 (right)"
    assert results["device rows after"] == 0
    assert results["dot pressed"]
    assert (results["app"], results["+ key"], results["+ subtitle"]) == ("biketerra", "W", "Shift up – harder gear")
    assert results["recorded"] == KeyCombo.parse("Ctrl+F5").display_name
    assert results["recorded subtitle"] == "Not a known Biketerra shortcut"
    assert results["recorder label"] == "Ctrl+F5"
    assert results["z action"] is PressAction.HOLD
    assert results["repeat delay"] == 600
    assert results["ride row visible"]
    assert results["log lines"] <= 1001
    assert (tmp_path / "bikeshifters" / "settings.json").exists()
