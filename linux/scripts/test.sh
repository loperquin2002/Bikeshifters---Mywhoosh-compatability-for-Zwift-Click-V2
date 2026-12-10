#!/usr/bin/env bash
# Runs the unit tests. They cover the protocol, mappings, presets, the key engine and the Bluetooth
# manager (with fake bleak objects), and need neither GTK nor a controller.
set -euo pipefail
cd "$(dirname "$0")/.."
VENV="${XDG_DATA_HOME:-$HOME/.local/share}/bikeshifters/venv"
PY="python3"
[[ -x "$VENV/bin/python" ]] && PY="$VENV/bin/python"
"$PY" -m pytest --version >/dev/null 2>&1 || "$PY" -m pip install --quiet pytest
exec "$PY" -m pytest "$@"
