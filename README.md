<img src="Eirlo/Assets.xcassets/AppIcon.appiconset/icon-128.png" width="80" alt="">

# Eirlo

Eirlo is a lightweight macOS menu bar temperature monitor and fan controller for Apple silicon Macs, with cooling presets and custom fan curves.

**Apple silicon · macOS 26+ · [GPL-3.0-only](LICENSE)**

![Eirlo dashboard showing simulated fan speeds, cooling presets and temperature sensors](docs/screenshots/overview.png)

## Quick start

There’s no stable download yet. You can try the dashboard and menu bar with simulated readings without installing a helper or changing fan speeds. You’ll need an Apple silicon Mac running macOS 26 or later, Xcode 26 or newer, and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
git clone https://github.com/MandalorianY/Eirlo.git
cd Eirlo
make build
EIRLO_USE_SIMULATION=1 .derived/Build/Products/Debug/Eirlo.app/Contents/MacOS/Eirlo
```

Click the fan icon in the menu bar and choose **Open Dashboard**. Simulation uses separate preferences and works only in Debug builds. No Apple Developer account is required.

## Using Eirlo

To read real temperatures, quit the simulator and run `open .derived/Build/Products/Debug/Eirlo.app`. Leave **System** selected to let macOS manage cooling. Monitoring needs no helper, even on fanless Macs.

Fan control is experimental. It requires a supported fan and an approved helper. If you use it, select **System** and confirm the handoff before quitting or uninstalling.

- [User guide](docs/guide.md) — presets, custom curves, permissions and removal
- [Mac compatibility](docs/compatibility.md) and [background resource use](docs/development/performance.md#balanced-in-the-background)
- [Privacy](docs/privacy.md) and [private security reporting](SECURITY.md)

## Get involved

[Report a bug or suggest a feature](https://github.com/MandalorianY/Eirlo/issues/new/choose) · [Contribute](CONTRIBUTING.md) · [Documentation](docs/index.md) · [Changelog](CHANGELOG.md) · [Third-party notices](docs/notices.md)
