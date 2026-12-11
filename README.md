# BikeShifters

Use a **Zwift Click v2** to shift gears and steer in **MyWhoosh**, on **macOS** or **Windows**.

BikeShifters is a small background app. It connects to the Click over Bluetooth and passes its button presses to MyWhoosh. It also works with the original Zwift Click and the Zwift Ride.

- **Direct connection (default):** MyWhoosh connects to BikeShifters over your local network using the open [OpenBikeControl](https://github.com/OpenBikeControl/openbikecontrol-protocol) protocol. No keyboard control is needed.
- **Keystroke mode (optional):** BikeShifters types keys into the app in front instead. This works with any app and any key.

> **Status:** early and community-made. Shifting and steering are implemented, but not every MyWhoosh version, Click firmware or PC has been tested. The **Windows version is new and hasn't been tested with a real Click yet.** Issues and logs are welcome.

**Install:** [macOS](#install-on-macos) · [Windows](#install-on-windows) — then [connect MyWhoosh](#connect-mywhoosh).

---

## Install on macOS

**You need:** macOS 14 Sonoma or later, the free Xcode Command Line Tools, and MyWhoosh for macOS 6.3 or later.

BikeShifters for macOS is built from source on your own Mac. It takes a few minutes the first time.

1. **Install the Command Line Tools.** Open **Terminal** and run:

   ```sh
   xcode-select --install
   ```

   Click **Install**. If it says they're already installed, carry on.

2. **Download BikeShifters.**

   ```sh
   git clone https://github.com/loperquin2002/Bikeshifters---Mywhoosh-compatability-for-Zwift-Click-V2.git BikeShifters
   cd BikeShifters
   ```

   Or, on GitHub, click **Code → Download ZIP**, unzip it, and `cd` into the folder in Terminal.

3. **Create a signing certificate** (recommended, once):

   ```sh
   bash scripts/create-signing-cert.sh
   ```

   This creates a self-signed certificate called "BikeShifters Local Signing" in your login keychain. It gives every build the same identity, so macOS remembers the permissions you grant.

4. **Build and install:**

   ```sh
   bash scripts/build-app.sh --install
   ```

   This builds the app, copies it to **/Applications/BikeShifters.app** and opens it. If macOS asks whether `codesign` may use the "BikeShifters Local Signing" key, enter your Mac login password and click **Always Allow**.

5. **First launch.** Allow **Bluetooth**, and allow **Local Network** access if asked. Press a button on **each** Click puck to wake it; each puck appears as its own device and connects automatically.

From now on, start BikeShifters from **Applications**, **Launchpad** or **Spotlight**. It lives in the menu bar (bicycle icon); closing its window leaves it running there.

## Install on Windows

**You need:** Windows 10 version 2004 or later, or Windows 11 (x64 or ARM); Bluetooth 4.0 (Bluetooth LE) or newer; and MyWhoosh for Windows.

1. **Download** `BikeShifters-win-x64.zip` from the [**Releases**](https://github.com/loperquin2002/Bikeshifters---Mywhoosh-compatability-for-Zwift-Click-V2/releases) page. Use `BikeShifters-win-arm64.zip` on ARM PCs (for example Snapdragon laptops).

   If there's no release yet, open the [**Actions**](https://github.com/loperquin2002/Bikeshifters---Mywhoosh-compatability-for-Zwift-Click-V2/actions/workflows/windows.yml) tab, open the latest successful run, and download **BikeShifters-windows** under *Artifacts* (you need to be signed in to GitHub). Or [build it yourself](#build-the-windows-version-from-source).

2. **Unzip** it and move `BikeShifters.exe` somewhere permanent, for example a `BikeShifters` folder in *Documents*. Nothing needs installing: .NET is included in the file.

3. **Run** `BikeShifters.exe`. The app isn't code-signed, so Windows SmartScreen may say *"Windows protected your PC"*. Click **More info → Run anyway**. You only need to do this once.

4. **Allow network access.** If Windows Defender Firewall asks, allow BikeShifters on **private networks**. MyWhoosh connects to it over the network, even on the same PC.

5. **Install Bonjour if MyWhoosh can't find BikeShifters.** MyWhoosh for Windows appears to look for OpenBikeControl devices through Apple's Bonjour service. Many PCs already have it (it comes with iTunes and some printer software). If not, install [Bonjour Print Services for Windows](https://support.apple.com/en-us/106380) from Apple, then restart BikeShifters. Without Bonjour, BikeShifters uses Windows' own network service announcements instead, which may not be enough for MyWhoosh.

6. **Wake the Click.** Press a button on **each** puck. Each puck appears as its own device and connects automatically. There's no need to pair the Click in Windows Settings; if you already did, that's fine.

BikeShifters lives in the **notification area** (system tray, bottom right; click **^** if it's hidden). Closing its window leaves it running there; right-click the icon and choose **Exit** to quit.

**Start automatically (optional):** press **Win + R**, type `shell:startup`, press Enter, and put a shortcut to `BikeShifters.exe` in the folder that opens.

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
2. **macOS only:** click **Grant Access…** and turn on BikeShifters under *System Settings → Privacy & Security → Device Control and Data Access* (*Accessibility* on older macOS). Windows needs no permission.
3. On the Buttons tab, click a key field and press the key to send.

By default, keys are only sent while MyWhoosh is the app in front. MyWhoosh's default keys are K (shift up), I (shift down), A / D (steer), H (show/hide UI) and 1–7 (emotes).

## Trainer bridge (macOS — cadence for trainers without a cadence sensor)

Some trainers, such as the Van Rysel D100, report power and speed but no cadence. With a single rear cog (Zwift Cog) the flywheel speed is proportional to cadence, so BikeShifters can work it out and hand it to MyWhoosh.

1. In the **Trainer** tab, turn on **Trainer bridge** (also available from the menu bar). BikeShifters connects to the trainer over Bluetooth.
2. In MyWhoosh, open **Device Connection** and pair **BikeShifters Trainer** as the trainer, instead of the trainer's own Bluetooth entry. Power and resistance control pass through unchanged; cadence is added.
3. Set **Gearing** to the chainring you ride in (default 50) and the rear cog (14 for the Zwift Cog).

Turn the bridge off to use the trainer as before: BikeShifters disconnects from it and MyWhoosh pairs with it over Bluetooth directly, without cadence.

Limits: cadence is derived from the physical gear, so it is wrong if you shift the front chainring without changing the setting. Coasting is detected from how fast the flywheel slows down, and reads 0.

## Troubleshooting

| Problem | What to try |
|---|---|
| The Click isn't found | Press a button on each puck to wake it, then click **Scan**. Make sure Zwift or the Zwift Companion app isn't connected to it at the same time. On Windows, check that Bluetooth is on. |
| The left puck connects but does nothing | Zwift locks the left puck to its own app. Connect the Click to the Zwift app once (the unlock lasts about 24 hours), then set **Handshake** to **Unlocked by Zwift app** and click **Re-send handshake**. Or use the right puck only: **+** shifts up, **B** shifts down. |
| "Zwift service not found" in the log | Update the Click's firmware with the Zwift Companion app. |
| MyWhoosh doesn't find BikeShifters | Check that BikeShifters is running and the Controller tab says *Waiting for MyWhoosh*. **macOS:** turn on Local Network access in *System Settings → Privacy & Security → Local Network*. **Windows:** install Bonjour (see step 5), and allow BikeShifters through Windows Defender Firewall on private networks. Then try the handlebar icon in MyWhoosh again. |
| A button doesn't do anything | Open the **Log** tab. It shows each press and why one was skipped, for example "MyWhoosh doesn't support it". Turn on **Log raw Bluetooth packets** for more detail. |
| macOS build fails with "errSecInternalComponent" | The keychain was locked. Unlock your Mac and run the build again. |
| Windows: "Windows protected your PC" | The app isn't code-signed. Click **More info → Run anyway**. |

When reporting a problem, include the contents of the **Log** tab (the **Copy** button copies it) and say whether you're on macOS or Windows.

## Updating

- **macOS:** `cd BikeShifters && git pull && bash scripts/build-app.sh --install`. Your settings and permissions are kept.
- **Windows:** exit BikeShifters, then replace `BikeShifters.exe` with the new one. Your settings are kept.

## Uninstalling

**macOS**
1. Quit BikeShifters from its menu-bar icon and delete **/Applications/BikeShifters.app**.
2. Optional: remove its settings with `defaults delete local.bikeshifters.BikeShifters`.
3. Optional: in **Keychain Access**, delete the "BikeShifters Local Signing" certificate and its key.

**Windows**
1. Right-click the notification-area icon, choose **Exit**, and delete `BikeShifters.exe` (and any startup shortcut).
2. Optional: delete the settings folder `%APPDATA%\BikeShifters`.

---

## For developers

### macOS (Swift)

```sh
bash scripts/test.sh                 # unit tests, including loopback network tests
bash scripts/build-app.sh            # build only, into build/BikeShifters.app
bash scripts/build-app.sh debug      # debug build
```

`scripts/test.sh` wraps `swift test`. With only the Command Line Tools, plain `swift test` sometimes can't find the Swift Testing macro plugin; the script passes its location explicitly. For the same reason, the SwiftUI views use `State<T>` rather than the `@State` macro. To sign with a different identity, set `SIGN_IDENTITY="…"` when running `build-app.sh`.

### Build the Windows version from source

Install the [.NET 10 SDK](https://dotnet.microsoft.com/download/dotnet/10.0), then from the repository folder:

```sh
dotnet test windows/BikeShifters.Windows.sln
dotnet publish windows/src/BikeShifters.App -c Release -r win-x64 --self-contained -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -o publish
```

The app is in `publish/BikeShifters.exe`. Use `-r win-arm64` for ARM PCs. The projects also compile on macOS and Linux, and the core tests run there; the Windows-only tests and the app itself need Windows. The [Windows workflow](.github/workflows/windows.yml) builds and tests on every change under `windows/`, and pushing a `v*` tag publishes a release with both zips.

### Project layout

```
Sources/BikeShiftersCore/        macOS core logic (Swift), unit-tested
Sources/BikeShifters/            macOS app: CoreBluetooth, SwiftUI, keystrokes, trainer bridge
scripts/                         macOS build, install, signing, icon and test scripts
windows/
  src/BikeShifters.Core/         Windows core logic (C#): same protocols, mappings and engine
  src/BikeShifters.App/          Windows app: WinRT Bluetooth LE, mDNS, SendInput, WinForms
  tests/BikeShifters.Core.Tests/ cross-platform unit and loopback network tests
  tests/BikeShifters.App.Tests/  Windows-only tests (mDNS registration, keystrokes)
.github/workflows/windows.yml    Windows build, test and release
```

### How it works

- **Zwift Click v2:** each puck advertises Zwift manufacturer data (company `0x094A`; type `0x0A` right, `0x0B` left). The app subscribes to the controller service (`FC82`) and sends the `RideOn` handshake. Button packets (`0x23`) carry a protobuf with an active-low button bitmap.
- **MyWhoosh:** BikeShifters advertises `_openbikecontrol._tcp` over mDNS (Bonjour on macOS; Bonjour or Windows' DNS-SD API on Windows) and listens on TCP port 36867 (or any free port). MyWhoosh connects and tells it which actions it supports. A press is `01 <action> 01` and a release `01 <action> 00`. Messages have no length prefix, so they're sent at least 50 ms apart.
- **Trainer bridge (macOS):** a Mac can't see a Bluetooth sensor it advertises itself, so the bridge reaches MyWhoosh over the network instead, as a Wahoo Direct Connect device (`_wahoo-fitness-tnp._tcp`, port 36866): Bluetooth GATT requests in a 6-byte header (`version, message, sequence, response code, length`). The trainer's Fitness Machine (`1826`) and Cycling Power (`1818`) services are passed through. Cadence is added to Indoor Bike Data (`2AD2`), as crank revolutions to the power measurement (`2A63`), and flagged in the feature value (`2ACC`). Cadence = wheel rpm × cog ÷ chainring, with the D100's wheel circumference measured at 2.1 m. The trainer's power figure stays above zero while the flywheel coasts, so coasting is detected from deceleration instead (the D100 loses about 15 % of its speed per second; pedalling stays within about 2 %).
- **Network exposure:** the ports are reachable from your local network. Other devices there could connect and see button presses or trainer data, but they can't control your computer through them.

## Acknowledgements

The Zwift controller protocol was reverse-engineered by [BikeControl](https://github.com/OpenBikeControl/bikecontrol) (formerly SwiftControl) and [qdomyos-zwift](https://github.com/cagnulein/qdomyos-zwift). The direct connection uses the [OpenBikeControl protocol](https://github.com/OpenBikeControl/openbikecontrol-protocol). The MyWhoosh key bindings come from BikeControl's MyWhoosh keymap.

BikeShifters is an independent project. It is not affiliated with, endorsed by or supported by Zwift, MyWhoosh, Apple or Microsoft. Zwift, Zwift Click and MyWhoosh are trademarks of their respective owners.

## License

[GNU General Public License v3.0](LICENSE). You may use, study, change and share BikeShifters; if you distribute a modified version, it must also be under the GPL-3.0.
