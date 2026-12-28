# FanGlass

A free, open source fan controller for the Mac, built in Swift with native Liquid Glass.

- **Presets:** Auto, Quiet, Balanced, Full Blast, and as many of your own as you like
- **Fan curves:** drag points to set fan speed by temperature
- **Rules:** switch presets by running app, charger, battery or time of day
- **Live view:** fan speeds and CPU and GPU temperatures, in a window and in the menu bar
- **Shortcut:** Control-Option-Command-F toggles Full Blast from anywhere

## Before you install

> [!WARNING]
> FanGlass changes how your Mac is cooled, using undocumented Apple interfaces. Use it at your own risk.

It has only been tested on a **MacBook Pro with M3 Pro, running macOS 27.2**. Other Apple silicon Macs with fans may work. Intel Macs are not supported, and a MacBook Air has no fans to control.

You need:

- macOS 26 or later
- Xcode 26 or later, opened once so it can finish setting up
- An administrator password

## Install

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

## Update

```sh
git pull
./build-app.sh
```

Quit FanGlass with the power button in its menu bar panel, then open it again. If it shows **Update…**, click it to update the helper.

## Uninstall

1. In FanGlass, open **Settings** and turn off **Launch at login** if it is on.
2. Click **Remove…** next to **Fan helper** and enter your password.
3. Quit FanGlass and delete `~/Applications/FanGlass.app`.

## Common questions

**Why does it take 6 to 10 seconds to start the fans?**
macOS stops the fans completely when the Mac is cool. It then has to release them, and they have to start turning. Changing speed while they are already turning is much faster. To avoid the wait with Quiet, open **Presets → Quiet** and turn off **Let macOS stop fans**. The fans then always turn at their minimum speed.

**How do I get my fans back to normal?**
Choose **Auto** or quit FanGlass. If something is still wrong, run this in the project folder, or restart your Mac:

```sh
sudo .build/release/fantest restore
```

## Safety

- Speeds always stay within the minimum and maximum your Mac reports.
- From 100 °C, the helper runs the fans at maximum until the chip cools to 90 °C.
- The helper gives the fans back to macOS if FanGlass quits, stops responding for 10 seconds, or temperatures cannot be read.
- The helper runs as root. It accepts connections only from the user who installed it, and can only set or release fan speeds. Any app running as that user can connect to it.

## Development

| Path | What it is |
|---|---|
| `Sources/FanGlass` | The app |
| `Sources/fanglassd` | The root helper |
| `Sources/SMCKit` | Sensor reading and fan control |
| `Sources/FanLogic` | Presets, curves and rules |
| `Sources/fantest` | Command line tool for testing a Mac |

Run the tests with `swift test`. If you change the helper or `SMCKit`, raise `HelperInfo.version` so the app offers to update it.

If you try FanGlass on another Mac, please open an issue with the model and the output of `fantest status`.

## License

[MIT](LICENSE)
