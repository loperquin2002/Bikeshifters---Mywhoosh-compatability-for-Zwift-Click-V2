# BikeShifters for Linux

Connects to a **Zwift Click v2** (also Zwift Click v1 and Zwift Ride) over Bluetooth and turns its buttons into
keystrokes for a trainer app. This is the Linux version of the macOS and Windows apps in this repository. It has
keystroke mode only: MyWhoosh, which their direct connection is for, doesn't run on Linux.

> **Status:** new, and not yet tried with a real Click. Its tests pass on Fedora and Ubuntu in CI (including the
> GTK window and real uinput keystrokes), but Bluetooth hasn't been tested on hardware. Please report what happens,
> with the contents of the **Log** tab.

Built for Fedora (GNOME on Wayland or X11). Other distributions should work with their own package names.

## Install

```sh
git clone -b linux-keystrokes https://github.com/loperquin2002/Bikeshifters---Mywhoosh-compatability-for-Zwift-Click-V2.git BikeShifters
BikeShifters/linux/scripts/install.sh   # dnf packages, udev rule for /dev/uinput, app + desktop entry (asks for sudo)
```

Or download **bikeshifters-linux** from the latest run of the
[Linux workflow](https://github.com/loperquin2002/Bikeshifters---Mywhoosh-compatability-for-Zwift-Click-V2/actions/workflows/linux.yml)
(sign in to GitHub first), unpack it and run `scripts/install.sh` inside.

Log out and back in once afterwards, so the `/dev/uinput` permission applies. Then start **BikeShifters** from the
app grid, or run `bikeshifters`. Re-run the script to update.

To run from the source tree without installing: `cd linux && python3 -m bikeshifters`. This needs the dnf packages
from the script and `pip install --user bleak`.

**Tests:** `linux/scripts/test.sh`. They need no controller. The GTK window test runs only when there's a display, and the real-uinput test only with `BIKESHIFTERS_UINPUT_TEST=1`.

## Trainer apps

On the **Buttons** tab, pick your app. That loads its keyboard shortcuts onto the buttons. **Undo** in the
notification puts your previous keys back. You can change any button afterwards: click its key field and press a
key. Each row says what its key does in the selected app.

| App | Runs on Linux | Click v2 defaults |
|---|---|---|
| Zwift | Wine/Proton | ▲ action bar, ▼ U-turn, ◀ ▶ turn/steer (hold), Y power-up, A select, B back |
| Biketerra | Browser | + W / − S and B shift, ◀ ▶ navigate, Y show/hide UI |
| TrainingPeaks Virtual | Maybe via Wine/Proton | + Num+ / − Num- and B shift, ◀ ▶ steer (hold), ▲ up, Y show/hide UI |
| Rouvy | Maybe via Wine/Proton | + . / − , and B shift, A back, Y kudos, Z pause |
| MyWhoosh | No | Same keys as the Mac app (K / I shift, A / D steer, H UI) |
| Tacx Training | No | Z pause, Y skip step, A change view, ▲ ▼ difficulty, ◀ ▶ screens |
| Other app | – | Nothing assigned. Record your own keys |

The keys come from [BikeControl](https://github.com/OpenBikeControl/bikecontrol)'s keymaps. Notes:

- **Zwift** has no keyboard shortcut for shifting. Pair the Click with Zwift Companion for gears, and use
  BikeShifters for navigation.
- On the Click v2, Zwift locks the left puck, so in every app with a shift-down key, **B** on the right puck also
  shifts down.
- **Tacx:** Esc quits the workout, so it isn't put on any button.
- Most other trainer apps (Incyclist, Auuki, Grimpa, …) take controller input only through the OpenBikeControl
  protocol, not the keyboard. If an app does have shortcuts, choose **Other app** and record them.

**Keys go to whichever window has focus.** Click into the trainer app before riding. Linux on Wayland has no
way to aim keys at one app, so the Mac app's "only when the target app is in front" option doesn't exist here.
Use **Send button presses** on the Controller tab to pause sending. **Test** on the Buttons tab sends a key three
seconds after you click it, so you can check that keys reach the app without a controller.

## Buttons

Press a controller button to see its dot light up. Each button can **Tap** once, **Hold** (key held with the button,
for steering) or **Repeat** while held (several gears). Settings are saved to `~/.config/bikeshifters/settings.json`.

## Troubleshooting

- **"no permission to write /dev/uinput":** run `install.sh`, then log out and back in. Check with
  `getfacl /dev/uinput`: your user should be listed.
- **"Bluetooth is off or no adapter found":** turn Bluetooth on in Settings; `systemctl status bluetooth`.
- **Click not found:** press a button on each puck to wake it, then press **Scan**. Disconnect it from your phone or
  another computer first. A Zwift Click v2 appears as two devices.
- **Left puck doesn't respond:** Zwift locks it. Connect the Click to the Zwift app once (the unlock lasts about
  24 h), pick **Handshake → Unlocked by Zwift app** and press **Re-send**, or use only the right puck.
- **A button does nothing:** turn on **Log raw Bluetooth packets** on the Log tab and press it.
- **Keys reach other apps but not the game:** some Wine/Proton games only take keys while their window is focused
  and the mouse is over it.

## How it works

```
bikeshifters/core/        pure Python, unit-tested; ported from the Mac app's BikeShiftersCore
  zwift_protocol.py       Click: UUIDs, handshake, opcode + protobuf decoding
  protobuf.py, buttons.py
  keys.py                 key combos as Linux evdev key codes (layout-independent, like macOS key codes)
  mapping.py              profiles, JSON, press/release tracking
  engine.py               presses → tap / hold / repeat keystrokes
  presets.py              per-app keyboard shortcuts and default buttons
bikeshifters/
  ble.py                  bleak (BlueZ over D-Bus): scan, connect, subscribe, handshake, reconnect
  keysender.py            uinput virtual keyboard ("BikeShifters virtual keyboard")
  backend.py              runs ble + engine + keyboard on an asyncio loop in a background thread
  ui/                     GTK 4 + libadwaita window
```

The virtual keyboard sends physical key positions: "K" means the key where K is on a US keyboard, whatever your
layout. Each tap is held for at least 50 ms (BikeControl's timing), so games that check keys once per frame see it.
