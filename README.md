<div align="center">

<img src="docs/logo.png" alt="FanGlass logo" width="160">

# FanGlass

**A free, open source fan controller for Apple silicon Macs, built with native Liquid Glass.**

[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![macOS 26 or later](https://img.shields.io/badge/macOS-26%2B-black?logo=apple)
![Swift 6.2 or later](https://img.shields.io/badge/Swift-6.2%2B-F05138?logo=swift&logoColor=white)
![Apple silicon](https://img.shields.io/badge/Apple%20silicon-only-555)
[![Pull requests welcome](https://img.shields.io/badge/PRs-welcome-brightgreen.svg)](#contributing)

[Features](#features) · [Screenshots](#screenshots) · [Install](#install) · [FAQ](#faq) · [Safety](#safety) · [Contributing](#contributing)

<img src="docs/screenshots/fans.png" alt="FanGlass window with two fans at about 6,800 RPM, a 60 degree chip temperature, preset buttons and a temperature graph" width="640">

</div>

## Features

| | |
|---|---|
| 🎛️ **Presets** | Auto, Quiet, Balanced, Full Blast, and as many of your own as you like |
| 📈 **Fan curves** | Drag points to set fan speed by temperature |
| ⚡ **Rules** | Switch presets by running app, charger, battery or time of day |
| 🌡️ **Live view** | Fan speeds and CPU and GPU temperatures, in a window and in the menu bar |
| ⌨️ **Shortcut** | <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>F</kbd> toggles Full Blast from anywhere |
| 🪟 **Native design** | SwiftUI and Liquid Glass, with no third-party dependencies |

> [!WARNING]
> FanGlass changes how your Mac is cooled, using undocumented Apple interfaces. Use it at your own risk.

## Screenshots

<table>
  <tr>
    <td align="center" width="33%"><img src="docs/screenshots/menu-bar.png" alt="Menu bar panel with temperature, fan speeds and preset buttons"><br><b>Menu bar</b></td>
    <td align="center" width="33%"><img src="docs/screenshots/presets.png" alt="Presets page with a list of presets and the selected preset"><br><b>Presets</b></td>
    <td align="center" width="33%"><img src="docs/screenshots/settings.png" alt="Settings page with launch, menu bar and helper options"><br><b>Settings</b></td>
  </tr>
</table>

## Compatibility

| Mac | Status |
|---|---|
| MacBook Pro with M3 Pro, macOS 27.2 | ✅ Tested |
| Other Apple silicon Macs with fans | ❔ May work, not tested |
| MacBook Air | ❌ Has no fans |
| Intel Macs | ❌ Not supported |

Tried it on another Mac? Please [open an issue](https://github.com/kinleyrabgay/FanGlass/issues/new) with the model and the output of `fantest status`.

## Install

You need macOS 26 or later, Xcode 26 or later (opened once so it can finish setting up), and an administrator password.

FanGlass is built on your own Mac, so there is no download to trust and no Apple security warning to bypass.

1. Quit any other fan control app, such as Macs Fan Control.
2. Check that your Mac's sensors can be read. This changes nothing:

   ```sh
   git clone https://github.com/kinleyrabgay/FanGlass.git
   cd FanGlass
   swift run -c release fantest status
   ```

   You should see your fans and a temperature. If you get an error, your Mac is probably not supported.
3. Build and install the app in `~/Applications`:

   ```sh
   ./build-app.sh
   open ~/Applications/FanGlass.app
   ```
4. Click **Install…** in FanGlass and enter your password. This installs the small helper that sets fan speeds.
5. Click **Full Blast** to try it, then **Auto** to give the fans back to macOS.

If the build says that a tool or SDK is missing, point the command line at Xcode and try again:

```sh
sudo xcode-select -s /Applications/Xcode.app
```

<details>
<summary><b>Update</b></summary>

```sh
git pull
./build-app.sh
```

Quit FanGlass with the power button in its menu bar panel, then open it again. If it shows **Update…**, click it to update the helper.

</details>

<details>
<summary><b>Uninstall</b></summary>

1. In FanGlass, open **Settings** and turn off **Launch at login** if it is on.
2. Click **Remove…** next to **Fan helper** and enter your password.
3. Quit FanGlass and delete `~/Applications/FanGlass.app`.

</details>

## FAQ

<details>
<summary><b>Why does it take 6 to 10 seconds to start the fans?</b></summary>

macOS stops the fans completely when the Mac is cool. It then has to release them, and they have to start turning. Changing speed while they are already turning is much faster.

To avoid the wait with Quiet, open **Presets → Quiet** and turn off **Let macOS stop fans**. The fans then always turn at their minimum speed.

</details>

<details>
<summary><b>How do I get my fans back to normal?</b></summary>

Choose **Auto** or quit FanGlass. If something is still wrong, run this in the project folder, or restart your Mac:

```sh
sudo .build/release/fantest restore
```

</details>

<details>
<summary><b>Can I use it together with Macs Fan Control?</b></summary>

No, two controllers would fight over the fans. FanGlass leaves the fans alone while Macs Fan Control is running.

</details>

## How it works

```mermaid
flowchart LR
    App["FanGlass app<br/>presets, curves, rules"] -- "requested speeds" --> Helper["Helper (root)<br/>limits and safety checks"]
    Helper -- "sets speeds" --> SMC["Mac fan hardware (SMC)"]
    SMC -- "temperatures and RPM" --> App
```

The app decides how fast the fans should turn. Only the helper can change them.

## Safety

- Speeds always stay within the minimum and maximum your Mac reports.
- From 100 °C, the helper runs the fans at maximum until the chip cools to 90 °C.
- The helper gives the fans back to macOS if FanGlass quits, stops responding for 10 seconds, or temperatures cannot be read.
- The helper runs as root. It accepts connections only from the user who installed it, and can only set or release fan speeds. Any app running as that user can connect to it.

## Contributing

Bug reports, test results from other Macs, and pull requests are welcome.

```sh
swift build    # build everything
swift test     # run the tests, no fans needed
```

| Path | What it is |
|---|---|
| `Sources/FanGlass` | The app |
| `Sources/fanglassd` | The root helper |
| `Sources/SMCKit` | Sensor reading and fan control |
| `Sources/FanLogic` | Presets, curves and rules |
| `Sources/fantest` | Command line tool for testing a Mac |

If you change the helper or `SMCKit`, raise `HelperInfo.version` so the app offers to update it.

## License

FanGlass is available under the [MIT License](LICENSE).
