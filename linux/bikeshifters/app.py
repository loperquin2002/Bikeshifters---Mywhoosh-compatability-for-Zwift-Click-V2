"""Entry point: `bikeshifters` or `python -m bikeshifters`."""

from __future__ import annotations

import sys

import gi

gi.require_version("Gtk", "4.0")
gi.require_version("Adw", "1")
from gi.repository import Adw  # noqa: E402

from . import config  # noqa: E402

APP_ID = "io.github.bikeshifters.BikeShifters"


class BikeShiftersApp(Adw.Application):
    def __init__(self) -> None:
        super().__init__(application_id=APP_ID)
        self._window = None
        self.connect("shutdown", self._shutdown)

    def do_activate(self) -> None:
        if self._window is None:
            from .ui.window import MainWindow

            self._window = MainWindow(self, config.load())
        self._window.present()

    def _shutdown(self, _app) -> None:
        if self._window is not None:
            self._window.backend.stop()  # release held keys, disconnect controllers


def main() -> int:
    return BikeShiftersApp().run(sys.argv)


if __name__ == "__main__":
    sys.exit(main())
