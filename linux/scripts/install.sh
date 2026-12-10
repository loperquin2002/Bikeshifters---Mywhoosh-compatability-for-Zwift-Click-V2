#!/usr/bin/env bash
# Installs BikeShifters for the current user on Fedora:
#   1. system packages (GTK 4, libadwaita, PyGObject, python3-evdev, python3-dbus-fast, BlueZ) via dnf
#   2. a udev rule so you can use /dev/uinput without root, and the uinput module at boot
#   3. a virtualenv in ~/.local/share/bikeshifters with bleak, plus a launcher and desktop entry
# Steps 1 and 2 use sudo. Re-run it after pulling changes to update the app.
set -euo pipefail

HERE="$(cd "$(dirname "$0")/.." && pwd)"
APP_ID="io.github.bikeshifters.BikeShifters"
DATA="${XDG_DATA_HOME:-$HOME/.local/share}"
VENV="$DATA/bikeshifters/venv"
BIN="$HOME/.local/bin"

echo "==> Installing system packages (sudo)"
sudo dnf install -y python3 python3-gobject gtk4 libadwaita python3-evdev python3-dbus-fast bluez

echo "==> Installing the uinput udev rule (sudo)"
sudo install -m 0644 "$HERE/packaging/60-bikeshifters-uinput.rules" /etc/udev/rules.d/60-bikeshifters-uinput.rules
echo uinput | sudo tee /etc/modules-load.d/bikeshifters-uinput.conf >/dev/null
sudo modprobe uinput
sudo udevadm control --reload-rules
sudo udevadm trigger --name-match=uinput || sudo udevadm trigger
sudo systemctl enable --now bluetooth.service

echo "==> Installing the app into $VENV"
# System site packages provide PyGObject (gi), evdev and dbus-fast from dnf; pip only adds bleak (pure Python).
python3 -m venv --system-site-packages "$VENV"
"$VENV/bin/pip" install --quiet --upgrade pip
"$VENV/bin/pip" install --quiet --upgrade "$HERE"

mkdir -p "$BIN" "$DATA/applications" "$DATA/icons/hicolor/256x256/apps"
ln -sf "$VENV/bin/bikeshifters" "$BIN/bikeshifters"
sed "s|@EXEC@|$VENV/bin/bikeshifters|" "$HERE/packaging/$APP_ID.desktop" > "$DATA/applications/$APP_ID.desktop"
install -m 0644 "$HERE/packaging/$APP_ID.png" "$DATA/icons/hicolor/256x256/apps/$APP_ID.png"
update-desktop-database "$DATA/applications" 2>/dev/null || true

echo
if [[ -w /dev/uinput ]]; then
    echo "Done. Start BikeShifters from the app grid, or run: bikeshifters"
else
    echo "Done. Log out and back in once so the /dev/uinput permission applies,"
    echo "then start BikeShifters from the app grid, or run: bikeshifters"
fi
