# BikeShifters

A small macOS menu-bar app that connects to a **Zwift Click v2** (also Zwift Click v1 and Zwift Ride)
over Bluetooth and uses its buttons to shift and steer in **MyWhoosh**.

It can reach MyWhoosh in two ways:

| | Direct connection (default) | Keystrokes |
|---|---|---|
| How | MyWhoosh connects to BikeShifters using [OpenBikeControl](https://github.com/OpenBikeControl/openbikecontrol-protocol) | Types keys into the app in front |
| Permission | Local Network, if macOS asks | Device Control and Data Access (Accessibility on older macOS) |
| Actions | Those MyWhoosh supports | Any key combination, any app |
| MyWhoosh in front? | Not needed by the protocol | Yes, unless you turn that off |

## Build & run

Needs macOS 14+ and the Xcode Command Line Tools (full Xcode not required).

```sh
scripts/create-signing-cert.sh     # once: self-signed code-signing certificate in your login keychain
scripts/build-app.sh --install     # build, sign, install to /Applications and launch
scripts/test.sh                    # unit tests
```

`scripts/build-app.sh` without `--install` only builds `build/BikeShifters.app`.

**Signing.** The certificate, "BikeShifters Local Signing", is self-signed and not trusted anywhere. Its only
job is to give every build the same identity, which is what macOS ties permissions to. Without it the
build is ad-hoc signed and macOS treats each build as a new app. To use another identity, set
`SIGN_IDENTITY="…"`.

**Tests.** With only the Command Line Tools, plain `swift test` intermittently fails with "plugin for module
'TestingMacros' not found". `scripts/test.sh` passes the plugin folder explicitly, which avoids it.
SwiftUI's `@State` macro plugin isn't included there either, so the views use `State<T>` directly.

## Connecting to MyWhoosh

1. Open BikeShifters, allow **Bluetooth**, and press a button on each puck to wake it.
2. If macOS asks for **Local Network** access, allow it.
3. In MyWhoosh, open **Device Connection**, click the **handlebar icon** at the top right and choose **Yes**.
4. The Controller tab shows the connected app. **Test: Shift up / Shift down** sends a shift without the Click.

When MyWhoosh connects it can list the actions it supports. The Buttons tab marks any button set to an action
it doesn't support, and the Log tab shows the raw list.

Keystroke mode: choose it under **Send using**, then **Grant Access…**. Nothing asks for that permission otherwise.

## Buttons

Press a controller button to see its dot light up. Choose an action (direct) or record a key (keystrokes);
the two are stored separately. Each button can **Tap** once, **Hold** (steering) or **Repeat** while held.

| Click v2 button | Direct action | Key |
|---|---|---|
| Right **+** | Shift up | K |
| Left **−**, Right **B** | Shift down | I |
| Left ◀ / ▶ | Steer left / right | A / D |
| Right **Y** | Show / hide UI | H |

The keys come from BikeControl's MyWhoosh keymap. Mappings saved by older versions are kept, and their keys
are translated to the matching action.

## Zwift Click v2 caveats

- Each puck is a **separate Bluetooth device**.
- According to BikeControl, Zwift **locks the left puck** to its own app and the right puck is never locked.
  To use the left puck, connect the Click to the Zwift app once (the unlock lasts about 24 h), pick
  **Handshake → Unlocked by Zwift app** and press *Re-send handshake*.
- BikeControl's code for keeping the Click awake isn't public, so it isn't implemented here.
- If the Zwift service isn't found, update the Click's firmware with the Zwift Companion app.

## How it works

```
Sources/BikeShiftersCore/      unit-tested
  ZwiftProtocol.swift          Click: UUIDs, handshake, opcode + protobuf decoding
  Protobuf.swift               minimal protobuf wire-format reader
  ControllerButton.swift       button ↔ bitmask table
  OpenBikeControl.swift        MyWhoosh: actions, message encoding, stream parser
  OpenBikeControlServer.swift  MyWhoosh: Bonjour + TCP server
  Mapping.swift                profiles, defaults, migration, press/release tracking
  KeyCombo, KeyCodes, MyWhooshShortcuts
Sources/BikeShifters/          the app
  ZwiftClickManager.swift      CoreBluetooth: scan, connect, subscribe, handshake, reconnect
  MappingEngine.swift          presses → OpenBikeControl actions or keystrokes
  KeySender.swift              CGEvent keyboard injection (keystroke mode only)
  AppModel.swift, Views/       SwiftUI window + menu bar
```

- **Click:** manufacturer data company `0x094A`, type `0x0A` right / `0x0B` left. Service `FC82`; subscribe to
  `…0002` and `…0004`, write `RideOn 02 03` to `…0003`. Button packets are `0x23` plus a protobuf whose field 1
  is an active-low bitmap.
- **MyWhoosh:** BikeShifters advertises `_openbikecontrol._tcp` and MyWhoosh connects over TCP (port 36867, or any
  free port). A press is `01 <action> 01`, a release `01 <action> 00`. Messages have no length prefix, so they're
  sent 50 ms apart; a press and its release never share one. The periodic battery status message in the spec is
  not sent, matching BikeControl's working MyWhoosh implementation. The port is open to your local network:
  other devices there could connect and see button presses, but can't control your Mac through it.

The protocols come from [BikeControl](https://github.com/OpenBikeControl/bikecontrol),
[OpenBikeControl](https://github.com/OpenBikeControl/openbikecontrol-protocol) and
[qdomyos-zwift](https://github.com/cagnulein/qdomyos-zwift). Not affiliated with Zwift or MyWhoosh.
