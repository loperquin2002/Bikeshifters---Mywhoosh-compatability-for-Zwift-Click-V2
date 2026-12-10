"""The main window: Controller, Buttons and Log pages."""

from __future__ import annotations

import time
from dataclasses import replace

from gi.repository import Adw, Gdk, GLib, Gtk

from .. import config
from ..backend import Backend
from ..ble import Snapshot, Status
from ..core.buttons import CLICK_V2_BUTTONS, ControllerButton
from ..core.keys import KeyCombo
from ..core.mapping import MappingProfile, PressAction
from ..core.presets import PRESETS, preset
from ..core.zwift_protocol import HandshakeMode
from .key_recorder import KeyRecorderButton

CSS = """
.button-dot { font-size: 14px; color: alpha(currentColor, 0.25); }
.button-dot.pressed { color: @success_color; }
.log-view { font-family: monospace; font-size: 0.9em; }
"""

_ACTIONS = list(PressAction)
_HANDSHAKES = list(HandshakeMode)
_TEST_DELAY = 3
_MAX_LOG_LINES = 1000


class MainWindow(Adw.ApplicationWindow):
    def __init__(self, app: Adw.Application, settings: config.Settings) -> None:
        super().__init__(application=app, title="BikeShifters", default_width=640, default_height=760)
        self.settings = settings
        self._updating = False
        self._button_rows: dict[ControllerButton, _ButtonRow] = {}
        self._device_rows: dict[str, Adw.ActionRow] = {}
        self._undo_profile: MappingProfile | None = None

        provider = Gtk.CssProvider()
        if hasattr(provider, "load_from_string"):  # GTK 4.12+
            provider.load_from_string(CSS)
        else:
            provider.load_from_data(CSS.encode())
        Gtk.StyleContext.add_provider_for_display(Gdk.Display.get_default(), provider,
                                                  Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)

        self.backend = Backend(
            settings.profile,
            post=lambda fn: GLib.idle_add(lambda: fn() and False),
            on_log=self._append_log,
            on_snapshot=self._show_snapshot,
            on_buttons=self._show_pressed,
            on_keyboard=self._show_keyboard,
        )

        stack = Adw.ViewStack()
        stack.add_titled_with_icon(self._controller_page(), "controller", "Controller", "bluetooth-symbolic")
        stack.add_titled_with_icon(self._buttons_page(), "buttons", "Buttons", "input-keyboard-symbolic")
        stack.add_titled_with_icon(self._log_page(), "log", "Log", "utilities-terminal-symbolic")

        header = Adw.HeaderBar(title_widget=Adw.ViewSwitcher(stack=stack, policy=Adw.ViewSwitcherPolicy.WIDE))
        view = Adw.ToolbarView(content=stack)
        view.add_top_bar(header)
        self._toasts = Adw.ToastOverlay(child=view)
        self.set_content(self._toasts)

        self._refresh_profile()
        self.backend.start(settings.auto_connect, settings.handshake_mode)

    # MARK: Controller page

    def _controller_page(self) -> Gtk.Widget:
        page = Adw.PreferencesPage()

        keyboard = Adw.PreferencesGroup(
            title="Keystrokes",
            description="Keys go to whichever window has focus, so click into the trainer app before riding.",
        )
        self._keyboard_row = Adw.ActionRow(title="Virtual keyboard", subtitle="Starting…", subtitle_selectable=True)
        self._keyboard_icon = Gtk.Image(icon_name="content-loading-symbolic")
        self._keyboard_row.add_prefix(self._keyboard_icon)
        keyboard.add(self._keyboard_row)
        enabled = Adw.SwitchRow(title="Send button presses", active=True)
        enabled.connect("notify::active", lambda row, _: self.backend.set_enabled(row.get_active()))
        keyboard.add(enabled)
        page.add(keyboard)

        status = Adw.PreferencesGroup(title="Status")
        self._bluetooth_row = Adw.ActionRow(title="Bluetooth", subtitle="Starting…")
        status.add(self._bluetooth_row)
        self._battery_row = Adw.ActionRow(title="Battery", visible=False)
        status.add(self._battery_row)
        page.add(status)

        self._devices = Adw.PreferencesGroup(
            title="Devices",
            description="A Zwift Click v2 appears as two devices, one per puck. Zwift locks the left puck to its "
                        "own app: if it doesn't respond, open Zwift once with the Click connected (the unlock "
                        "lasts about 24 h) and pick “Unlocked by Zwift app” below, or use only the right puck.",
        )
        suffix = Gtk.Box(spacing=6, valign=Gtk.Align.CENTER)
        self._spinner = Adw.Spinner(visible=False) if hasattr(Adw, "Spinner") else Gtk.Spinner(visible=False)
        self._scan_button = Gtk.Button(label="Scan", css_classes=["flat"])
        self._scan_button.connect("clicked", self._toggle_scan)
        suffix.append(self._spinner)
        suffix.append(self._scan_button)
        self._devices.set_header_suffix(suffix)
        self._no_devices_row = Adw.ActionRow(title="Searching… press any button on each Click puck to wake it.")
        self._no_devices_row.add_css_class("dim-label")
        self._devices.add(self._no_devices_row)
        self._scanning = False
        page.add(self._devices)

        connection = Adw.PreferencesGroup(title="Connection")
        auto = Adw.SwitchRow(title="Connect automatically", active=self.settings.auto_connect)
        auto.connect("notify::active", self._auto_connect_changed)
        connection.add(auto)
        handshake = Adw.ComboRow(title="Handshake", model=Gtk.StringList.new([m.label for m in _HANDSHAKES]),
                                 selected=_HANDSHAKES.index(self.settings.handshake_mode))
        handshake.connect("notify::selected", self._handshake_changed)
        connection.add(handshake)
        resend = Adw.ActionRow(title="Re-send handshake", subtitle="After changing the handshake")
        button = Gtk.Button(label="Re-send", valign=Gtk.Align.CENTER)
        button.connect("clicked", lambda _: self.backend.resend_handshake())
        resend.add_suffix(button)
        connection.add(resend)
        page.add(connection)
        return page

    def _toggle_scan(self, _button) -> None:
        if self._scanning:
            self.backend.stop_scanning()
        else:
            self.backend.scan()

    def _auto_connect_changed(self, row: Adw.SwitchRow, _) -> None:
        self.settings.auto_connect = row.get_active()
        self._save_settings()
        self.backend.set_connection_settings(self.settings.auto_connect, self.settings.handshake_mode)

    def _handshake_changed(self, row: Adw.ComboRow, _) -> None:
        self.settings.handshake_mode = _HANDSHAKES[row.get_selected()]
        self._save_settings()
        self.backend.set_connection_settings(self.settings.auto_connect, self.settings.handshake_mode)

    def _show_snapshot(self, snapshot: Snapshot) -> None:
        self._scanning = snapshot.scanning
        self._scan_button.set_label("Stop" if snapshot.scanning else "Scan")
        self._spinner.set_visible(snapshot.scanning)
        if isinstance(self._spinner, Gtk.Spinner):
            self._spinner.set_spinning(snapshot.scanning)
        self._bluetooth_row.set_subtitle(snapshot.status_text)
        self._battery_row.set_visible(snapshot.battery is not None)
        if snapshot.battery is not None:
            self._battery_row.set_subtitle(f"{snapshot.battery}%")

        addresses = {d.address for d in snapshot.devices}
        for address in list(self._device_rows):
            if address not in addresses:
                self._devices.remove(self._device_rows.pop(address))
        for device in snapshot.devices:
            row = self._device_rows.get(device.address)
            if row is None:
                row = self._device_rows[device.address] = self._make_device_row(device.address)
                self._devices.add(row)
            row.set_title(device.label)
            row.set_subtitle({
                Status.DISCOVERED: f"Signal {device.rssi} dBm" if device.rssi else "Not connected",
                Status.CONNECTING: "Connecting…",
                Status.SETTING_UP: "Setting up…",
                Status.CONNECTED: "Connected" + (f" · battery {device.battery}%" if device.battery is not None else ""),
            }[device.status])
            row.icon.set_from_icon_name("emblem-ok-symbolic" if device.status is Status.CONNECTED
                                        else "bluetooth-symbolic")
            row.button.set_label("Connect" if device.status is Status.DISCOVERED else "Disconnect")
            row.status = device.status
        self._no_devices_row.set_visible(not snapshot.devices)
        self._no_devices_row.set_title("Searching… press any button on each Click puck to wake it."
                                       if snapshot.scanning else "No controllers found yet. Press Scan.")

    def _make_device_row(self, address: str) -> Adw.ActionRow:
        row = Adw.ActionRow()
        row.icon = Gtk.Image()
        row.add_prefix(row.icon)
        row.button = Gtk.Button(valign=Gtk.Align.CENTER)
        row.status = Status.DISCOVERED

        def clicked(_):
            if row.status is Status.DISCOVERED:
                self.backend.connect(address)
            else:
                self.backend.disconnect(address)

        row.button.connect("clicked", clicked)
        row.add_suffix(row.button)
        return row

    def _show_keyboard(self, problem: str | None) -> None:
        self._keyboard_row.set_subtitle(problem or "Ready – keys are sent through /dev/uinput")
        self._keyboard_icon.set_from_icon_name("dialog-warning-symbolic" if problem else "emblem-ok-symbolic")
        (self._keyboard_icon.add_css_class if problem else self._keyboard_icon.remove_css_class)("warning")

    # MARK: Buttons page

    def _buttons_page(self) -> Gtk.Widget:
        page = Adw.PreferencesPage()

        app_group = Adw.PreferencesGroup(title="Trainer app")
        self._app_row = Adw.ComboRow(title="App", model=Gtk.StringList.new([p.name for p in PRESETS]))
        self._app_row.connect("notify::selected", self._app_changed)
        app_group.add(self._app_row)
        self._app_note = Gtk.Label(wrap=True, xalign=0, css_classes=["dim-label", "caption"], margin_top=6)
        app_group.add(self._app_note)
        reset = Adw.ActionRow(title="Reset buttons", subtitle="Load this app's default keys again")
        reset_button = Gtk.Button(label="Reset", valign=Gtk.Align.CENTER)
        reset_button.connect("clicked", lambda _: self._load_preset(self.settings.profile.app))
        reset.add_suffix(reset_button)
        app_group.add(reset)
        page.add(app_group)

        buttons = Adw.PreferencesGroup(
            title="Button → Key",
            description="Press a controller button to see its dot light up. Click a key field, then press the key "
                        "to send. Tap = once, Hold = held with the button (steering), Repeat = keeps sending "
                        "while held (shifting several gears).",
        )
        for button in ControllerButton:
            row = _ButtonRow(button, self._set_combo, self._set_action)
            self._button_rows[button] = row
            buttons.add(row)
        show_all = Adw.SwitchRow(title="Show Zwift Ride and Click v1 buttons", active=self.settings.show_all_buttons)
        show_all.connect("notify::active", self._show_all_changed)
        buttons.add(show_all)
        page.add(buttons)

        repeat = Adw.PreferencesGroup(title="Repeat")
        self._repeat_delay = Adw.SpinRow.new_with_range(100, 2000, 50)
        self._repeat_delay.set_title("Repeat starts after (ms)")
        self._repeat_delay.connect("notify::value", self._repeat_changed)
        repeat.add(self._repeat_delay)
        self._repeat_interval = Adw.SpinRow.new_with_range(100, 1000, 10)
        self._repeat_interval.set_title("Repeat every (ms)")
        self._repeat_interval.connect("notify::value", self._repeat_changed)
        repeat.add(self._repeat_interval)
        page.add(repeat)

        test = Adw.PreferencesGroup(title="Test")
        self._test_row = Adw.ActionRow(
            title="Send a test key",
            subtitle=f"Sends Right +'s key {_TEST_DELAY} s after you click, so you can switch to the trainer app",
        )
        test_button = Gtk.Button(label="Test", valign=Gtk.Align.CENTER)
        test_button.connect("clicked", self._test_key)
        self._test_row.add_suffix(test_button)
        test.add(self._test_row)
        page.add(test)
        return page

    def _app_changed(self, row: Adw.ComboRow, _) -> None:
        if self._updating:
            return
        app = PRESETS[row.get_selected()]
        if app.id != self.settings.profile.app:
            self._load_preset(app.id)

    def _load_preset(self, app_id: str) -> None:
        app = preset(app_id)
        previous = self.settings.profile
        self._set_profile(app.profile(previous))
        toast = Adw.Toast(title=f"Loaded {app.name} keys", button_label="Undo", timeout=6)
        toast.connect("button-clicked", lambda _: self._set_profile(previous))
        self._toasts.add_toast(toast)

    def _set_combo(self, button: ControllerButton, combo: KeyCombo | None) -> None:
        self._set_profile(self.settings.profile.with_combo(button, combo))

    def _set_action(self, button: ControllerButton, action: PressAction) -> None:
        if not self._updating:
            self._set_profile(self.settings.profile.with_action(button, action))

    def _repeat_changed(self, *_) -> None:
        if self._updating:
            return
        self._set_profile(replace(self.settings.profile,
                                  repeat_delay_ms=int(self._repeat_delay.get_value()),
                                  repeat_interval_ms=int(self._repeat_interval.get_value())))

    def _show_all_changed(self, row: Adw.SwitchRow, _) -> None:
        self.settings.show_all_buttons = row.get_active()
        self._save_settings()
        self._refresh_profile()

    def _test_key(self, _button) -> None:
        profile = self.settings.profile
        combo = profile.mapping(ControllerButton.SHIFT_UP_RIGHT).combo or next(
            (m.combo for m in profile.mappings.values() if m.combo), None)
        if combo is None:
            self._toasts.add_toast(Adw.Toast(title="No key is assigned to any button yet"))
            return
        self.backend.test_key(combo, _TEST_DELAY)
        self._toasts.add_toast(Adw.Toast(title=f"Sending {combo} in {_TEST_DELAY} s – switch to the trainer app",
                                         timeout=_TEST_DELAY))

    def _set_profile(self, profile: MappingProfile) -> None:
        self.settings.profile = profile
        self._save_settings()
        self.backend.set_profile(profile)
        self._refresh_profile()

    def _refresh_profile(self) -> None:
        """Show the current profile in every control, without feeding the changes back."""
        profile = self.settings.profile
        app = preset(profile.app)
        self._updating = True
        try:
            self._app_row.set_selected(PRESETS.index(app))
            self._app_note.set_label(app.linux_note)
            self._repeat_delay.set_value(profile.repeat_delay_ms)
            self._repeat_interval.set_value(profile.repeat_interval_ms)
            for button, row in self._button_rows.items():
                row.set_visible(self.settings.show_all_buttons or button in CLICK_V2_BUTTONS)
                row.show_mapping(profile.mapping(button), app)
        finally:
            self._updating = False

    def _show_pressed(self, pressed: frozenset[ControllerButton]) -> None:
        for button, row in self._button_rows.items():
            row.set_pressed(button in pressed)

    # MARK: Log page

    def _log_page(self) -> Gtk.Widget:
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6, margin_start=12, margin_end=12,
                      margin_top=6, margin_bottom=12)
        bar = Gtk.Box(spacing=6)
        raw = Gtk.CheckButton(label="Log raw Bluetooth packets", hexpand=True)
        raw.connect("toggled", lambda b: self.backend.set_log_raw_packets(b.get_active()))
        copy = Gtk.Button(label="Copy")
        copy.connect("clicked", self._copy_log)
        clear = Gtk.Button(label="Clear")
        clear.connect("clicked", lambda _: self._log_buffer.set_text(""))
        for widget in (raw, copy, clear):
            bar.append(widget)
        box.append(bar)

        self._log_view = Gtk.TextView(editable=False, cursor_visible=False, wrap_mode=Gtk.WrapMode.WORD_CHAR,
                                      css_classes=["log-view"], top_margin=6, left_margin=6, right_margin=6)
        self._log_buffer = self._log_view.get_buffer()
        scroller = Gtk.ScrolledWindow(child=self._log_view, vexpand=True, css_classes=["card"])
        box.append(scroller)
        return box

    def _append_log(self, text: str) -> None:
        stamp = time.strftime("%H:%M:%S")
        buffer = self._log_buffer
        buffer.insert(buffer.get_end_iter(), f"{stamp}  {text}\n")
        extra = buffer.get_line_count() - _MAX_LOG_LINES
        if extra > 0:
            buffer.delete(buffer.get_start_iter(), buffer.get_iter_at_line(extra)[1])
        self._log_view.scroll_to_mark(buffer.get_insert(), 0, False, 0, 0)
        buffer.place_cursor(buffer.get_end_iter())

    def _copy_log(self, _button) -> None:
        buffer = self._log_buffer
        text = buffer.get_text(buffer.get_start_iter(), buffer.get_end_iter(), False)
        content = Gdk.ContentProvider.new_for_bytes("text/plain;charset=utf-8", GLib.Bytes.new(text.encode()))
        self.get_clipboard().set_content(content)

    def _save_settings(self) -> None:
        try:
            config.save(self.settings)
        except OSError as e:
            self._append_log(f"Couldn't save settings: {e}")


class _ButtonRow(Adw.ActionRow):
    """One controller button: pressed dot, what the key does in the app, key recorder, behaviour."""

    def __init__(self, button: ControllerButton, on_combo, on_action) -> None:
        super().__init__(title=button.display_name)
        self._dot = Gtk.Label(label="●", css_classes=["button-dot"])
        self.add_prefix(self._dot)
        self._recorder = KeyRecorderButton(lambda combo: on_combo(button, combo))
        self.add_suffix(self._recorder)
        self._action = Gtk.DropDown.new_from_strings([a.label for a in _ACTIONS])
        self._action.set_valign(Gtk.Align.CENTER)
        self._action.connect("notify::selected", lambda d, _: on_action(button, _ACTIONS[d.get_selected()]))
        self.add_suffix(self._action)

    def show_mapping(self, mapping, app) -> None:
        self._recorder.set_combo(mapping.combo)
        self._action.set_selected(_ACTIONS.index(mapping.action))
        self._action.set_sensitive(mapping.combo is not None)
        if mapping.combo is None:
            self.set_subtitle("")
        elif description := app.describe(mapping.combo):
            self.set_subtitle(description)
        elif app.shortcuts:
            self.set_subtitle(f"Not a known {app.name} shortcut")
        else:
            self.set_subtitle("")

    def set_pressed(self, pressed: bool) -> None:
        (self._dot.add_css_class if pressed else self._dot.remove_css_class)("pressed")
