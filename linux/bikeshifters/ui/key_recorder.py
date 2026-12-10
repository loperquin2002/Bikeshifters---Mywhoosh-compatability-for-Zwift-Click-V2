"""A button that shows a key combo; click it, then press a key (with modifiers) to record.
Esc cancels recording, Backspace / Delete clears the binding."""

from __future__ import annotations

from typing import Callable

from gi.repository import Gdk, Gtk

from ..core.keys import MODIFIER_CODES, KeyCombo, Modifiers

#: GDK reports X11-style keycodes, which are evdev codes + 8 on both X11 and Wayland.
_EVDEV_OFFSET = 8

_MODIFIER_MASKS = [
    (Gdk.ModifierType.CONTROL_MASK, Modifiers.CTRL),
    (Gdk.ModifierType.ALT_MASK, Modifiers.ALT),
    (Gdk.ModifierType.SHIFT_MASK, Modifiers.SHIFT),
    (Gdk.ModifierType.SUPER_MASK, Modifiers.SUPER),
]


class KeyRecorderButton(Gtk.Button):
    def __init__(self, on_change: Callable[[KeyCombo | None], None]) -> None:
        super().__init__(valign=Gtk.Align.CENTER, width_request=130)
        self.set_tooltip_text("Click, then press the key combination to send. Esc cancels, Backspace clears.")
        self._on_change = on_change
        self._combo: KeyCombo | None = None
        self._recording = False

        keys = Gtk.EventControllerKey(propagation_phase=Gtk.PropagationPhase.CAPTURE)
        keys.connect("key-pressed", self._key_pressed)
        self.add_controller(keys)
        focus = Gtk.EventControllerFocus()
        focus.connect("leave", lambda _: self._stop())
        self.add_controller(focus)
        self.connect("clicked", lambda _: self._stop() if self._recording else self._start())
        self._refresh()

    def set_combo(self, combo: KeyCombo | None) -> None:
        self._combo = combo
        self._refresh()

    def _start(self) -> None:
        self._recording = True
        self.grab_focus()
        self._refresh()

    def _stop(self) -> None:
        if self._recording:
            self._recording = False
            self._refresh()

    def _refresh(self) -> None:
        if self._recording:
            text = "Press a key…"
        else:
            text = self._combo.display_name if self._combo else "Not set"
        self.set_label(text)
        for css, on in (("suggested-action", self._recording), ("dim-label", not self._recording and not self._combo)):
            (self.add_css_class if on else self.remove_css_class)(css)

    def _key_pressed(self, _controller, keyval: int, keycode: int, state: Gdk.ModifierType) -> bool:
        if not self._recording:
            return False
        modifiers = Modifiers.NONE
        for mask, flag in _MODIFIER_MASKS:
            if state & mask:
                modifiers |= flag
        if modifiers == Modifiers.NONE and keyval == Gdk.KEY_Escape:
            self._stop()
            return True
        if modifiers == Modifiers.NONE and keyval in (Gdk.KEY_BackSpace, Gdk.KEY_Delete):
            self._stop()
            self._on_change(None)
            return True
        code = keycode - _EVDEV_OFFSET
        if code in MODIFIER_CODES or code <= 0:
            return True  # wait for the main key
        self._stop()
        self._on_change(KeyCombo(code, modifiers))
        return True
