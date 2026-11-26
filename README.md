# BikeShifters

Use a **Zwift Click v2** to shift gears and steer in **MyWhoosh** on a Mac.

BikeShifters is a small menu-bar app. It connects to the Click over Bluetooth and passes its button presses to MyWhoosh. It also works with the original Zwift Click and the Zwift Ride.

- **Direct connection (default):** MyWhoosh connects to BikeShifters over your local network using the open [OpenBikeControl](https://github.com/OpenBikeControl/openbikecontrol-protocol) protocol. No keyboard control or special macOS permission is needed.
- **Keystroke mode (optional):** BikeShifters types keys into the app in front instead. This works with any app and any key, but needs the *Device Control and Data Access* permission (called *Accessibility* on older macOS).

> **Status:** early and community-made. Shifting and steering are implemented, but not every MyWhoosh version or Click firmware has been tested. Issues and logs are welcome.

---

## Requirements

- A Mac running **macOS 14 Sonoma or later**, with Bluetooth
- **Xcode Command Line Tools** (free; the full Xcode app isn't needed)
- **MyWhoosh** for macOS, version 6.3 or later (for the direct connection)
- A **Zwift Click v2** (or Zwift Click / Zwift Ride)

## Installation

BikeShifters is distributed as source code. You build it on your own Mac, which takes a few minutes the first time.

### 1. Install the Command Line Tools

Open **Terminal** and run:

```sh
xcode-select --install
```

Click **Install** in the window that appears. If it says the tools are already installed, continue to the next step.

### 2. Download BikeShifters

```sh
git clone https://github.com/loperquin2002/Bikeshifters---Mywhoosh-compatability-for-Zwift-Click-V2.git BikeShifters
cd BikeShifters
```

Or, on GitHub, click **Code → Download ZIP**, unzip it, and in Terminal `cd` into the unzipped folder.

### 3. Create a signing certificate (recommended, once)

```sh
bash scripts/create-signing-cert.sh
```

This creates a self-signed certificate called "BikeShifters Local Signing" in your login keychain. It gives every build the same identity, so macOS remembers the permissions you grant. Without it, macOS treats each new build as a different app and asks again.

### 4. Build and install

```sh
bash scripts/build-app.sh --install
```

This builds the app, copies it to **/Applications/BikeShifters.app** and opens it. If macOS asks whether `codesign` may use the "BikeShifters Local Signing" key, enter your Mac login password and click **Always Allow**.

From now on, start BikeShifters from **Applications**, **Launchpad** or **Spotlight** like any other app. It lives in the menu bar (bicycle icon). Closing its window leaves it running there.

### 5. First launch

1. Allow **Bluetooth** when macOS asks.
2. If macOS asks for **Local Network** access, allow it. MyWhoosh needs it to find BikeShifters.
3. Press any button on **each** Click puck to wake it. Each puck appears as its own device and connects automatically.

## Connect MyWhoosh

1. Open MyWhoosh and go to **Device Connection**.
2. Click the **handlebar icon** at the top right.
3. When MyWhoosh says *"OpenBikeControl Instance Found"*, click **Yes**.
4. In BikeShifters, the **MyWhoosh** line on the Controller tab changes to **Connected**. Click **Test: Shift up** to check that the gear changes in MyWhoosh.

Then ride. The defaults are:

| Click v2 button | Action |
|---|---|
| Right puck **+** | Shift up (harder) |
| Left puck **−** or right puck **B** | Shift down (easier) |
| Left puck **◀ / ▶** | Steer left / right (hold) |
| Right puck **Y** | Show / hide the MyWhoosh UI* |

\* MyWhoosh may not accept this action over the direct connection. If it doesn't, the Buttons tab marks it.

Change any of these on the **Buttons** tab. Press a button on the Click to see its dot light up, then pick an action. Each button can **Tap** once, **Hold** (for steering) or **Repeat** while held (to shift several gears).

## Keystroke mode (optional)

Use this to control another app, or to send keys MyWhoosh doesn't accept over the direct connection.

1. On the Controller tab, set **Send using** to **Keystrokes**.
2. Click **Grant Access…** and turn on BikeShifters under *System Settings → Privacy & Security → Device Control and Data Access* (*Accessibility* on older macOS).
3. On the Buttons tab, click a key field and press the key to send.

By default, keys are only sent while MyWhoosh is the app in front. MyWhoosh's default keys are K (shift up), I (shift down), A / D (steer), H (show/hide UI) and 1–7 (emotes).

## Troubleshooting

| Problem | What to try |
|---|---|
| The Click isn't found | Press a button on each puck to wake it, then click **Scan**. Make sure the Zwift Companion app or Zwift isn't connected to it at the same time. |
| The left puck connects but does nothing | Zwift locks the left puck to its own app. Connect the Click to the Zwift app once (the unlock lasts about 24 hours), then set **Handshake** to **Unlocked by Zwift app** and click **Re-send handshake**. Or use the right puck only: **+** shifts up, **B** shifts down. |
| "Zwift service not found" in the log | Update the Click's firmware with the Zwift Companion app. |
| MyWhoosh doesn't find BikeShifters | Check that BikeShifters is running and that Local Network access is on: *System Settings → Privacy & Security → Local Network*. Then try the handlebar icon in MyWhoosh again. |
| A button doesn't do anything | Open the **Log** tab. It shows each press and why one was skipped, for example "MyWhoosh doesn't support it". Turn on **Log raw Bluetooth packets** for more detail. |
| The build fails with "errSecInternalComponent" | The keychain was locked. Unlock your Mac and run the build again. |

When reporting a problem, include the contents of the **Log** tab (the **Copy** button copies it).

## Updating

```sh
cd BikeShifters
git pull
bash scripts/build-app.sh --install
```

Your settings and permissions are kept.

## Uninstalling

1. Quit BikeShifters from its menu-bar icon.
2. Delete **/Applications/BikeShifters.app**.
3. Optional: remove its settings with `defaults delete local.bikeshifters.BikeShifters`.
4. Optional: in **Keychain Access**, delete the "BikeShifters Local Signing" certificate and its key.

---

## For developers

```sh
bash scripts/test.sh                 # unit tests, including loopback network tests
bash scripts/build-app.sh            # build only, into build/BikeShifters.app
bash scripts/build-app.sh debug      # debug build
```

`scripts/test.sh` wraps `swift test`. With only the Command Line Tools, plain `swift test` sometimes can't find the Swift Testing macro plugin; the script passes its location explicitly. For the same reason, the SwiftUI views use `State<T>` rather than the `@State` macro.

To sign with a different identity, set `SIGN_IDENTITY="…"` when running `build-app.sh`.

### Project layout

```
Sources/BikeShiftersCore/      core logic, unit-tested
  ZwiftProtocol.swift          Zwift controller: UUIDs, handshake, message decoding
  Protobuf.swift               minimal protobuf reader
  ControllerButton.swift       controller buttons and their bitmasks
  OpenBikeControl.swift        OpenBikeControl actions, encoding, stream parser
  OpenBikeControlServer.swift  Bonjour advertisement and TCP server
  Mapping.swift                button mappings, defaults, settings migration
  KeyCombo.swift, KeyCodes.swift, MyWhooshShortcuts.swift
Sources/BikeShifters/          the macOS app
  ZwiftClickManager.swift      Bluetooth: scan, connect, handshake, reconnect
  MappingEngine.swift          button presses → actions or keystrokes
  KeySender.swift              keystroke injection (keystroke mode only)
  AppModel.swift, Views/       SwiftUI window and menu bar
scripts/                       build, install, signing, icon and test scripts
```

### How it works

- **Zwift Click v2:** each puck advertises Zwift manufacturer data (company `0x094A`; type `0x0A` right, `0x0B` left). The app subscribes to the controller service (`FC82`) and sends the `RideOn` handshake. Button packets (`0x23`) carry a protobuf with an active-low button bitmap.
- **MyWhoosh:** BikeShifters advertises `_openbikecontrol._tcp` over Bonjour and listens on TCP port 36867 (or any free port). MyWhoosh connects and tells it which actions it supports. A press is `01 <action> 01` and a release `01 <action> 00`. Messages have no length prefix, so they're sent at least 50 ms apart.
- **Network exposure:** the port is reachable from your local network. Other devices there could connect and see button presses, but they can't control your Mac through it.

## Acknowledgements

The Zwift controller protocol was reverse-engineered by [BikeControl](https://github.com/OpenBikeControl/bikecontrol) (formerly SwiftControl) and [qdomyos-zwift](https://github.com/cagnulein/qdomyos-zwift). The direct connection uses the [OpenBikeControl protocol](https://github.com/OpenBikeControl/openbikecontrol-protocol). The MyWhoosh key bindings come from BikeControl's MyWhoosh keymap.

BikeShifters is an independent project. It is not affiliated with, endorsed by or supported by Zwift or MyWhoosh. Zwift, Zwift Click and MyWhoosh are trademarks of their respective owners.

## License

[GNU General Public License v3.0](LICENSE). You may use, study, change and share BikeShifters; if you distribute a modified version, it must also be under the GPL-3.0.
