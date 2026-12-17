<img src="Eirlo/Assets.xcassets/AppIcon.appiconset/icon-128.png" width="80" alt="">

# Eirlo

Eirlo is a lightweight macOS menu bar temperature monitor and fan controller for Apple silicon Macs, with cooling presets and custom fan curves.

**Apple silicon · macOS 26+ · [GPL-3.0-only](LICENSE)**

![Eirlo dashboard showing simulated fan speeds, cooling presets and temperature sensors](docs/screenshots/overview.png)

## Low background footprint

Even with **Balanced** actively checking temperatures, the menu bar process averaged less than **0.1% of one CPU core**.

| Memory (average) | CPU (average) | Disk reads / writes |
| ---: | ---: | ---: |
| 28.25 MiB | 0.082% of one core | 0 / 0 bytes |

One 61.2-second sample on an M4 MacBook Pro, with the dashboard and menu closed and live menu bar temperatures off. Excludes the helper and watchdog. [Method](docs/development/performance.md#balanced-in-the-background) · [Raw data](docs/balanced-background.csv)

## Fan controls

From the menu bar, adjust both fans together, set each fan separately or switch presets.

<p align="center">
  <img src="docs/screenshots/menu.png" width="32%" alt="Shared speed slider for both fans">
  <img src="docs/screenshots/individual.png" width="32%" alt="Separate speed sliders for each fan">
  <img src="docs/screenshots/presets.png" width="30%" alt="Profile menu with five cooling modes">
</p>

In the dashboard, build a curve that changes fan speed with temperature.

![Fan curve editor with nine color-coded points and the GPU threshold selected](docs/screenshots/curves.png)

## Quick start

Community builds are self-signed, not notarized by Apple. macOS may block them. [Release and upgrade policy](docs/development/releasing.md#community-releases-without-a-paid-apple-membership). You can try the dashboard and menu bar with simulated readings without installing a helper or changing fan speeds. You’ll need an Apple silicon Mac running macOS 26 or later, Xcode 26 or newer, and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
git clone https://github.com/MandalorianY/Eirlo.git
cd Eirlo
make build
EIRLO_USE_SIMULATION=1 .derived/Build/Products/Debug/Eirlo.app/Contents/MacOS/Eirlo
```

Click the fan icon in the menu bar and choose **Open Dashboard**. Simulation uses separate preferences and works only in Debug builds. No Apple Developer account is required.

## Using Eirlo

To read real temperatures, quit the simulator and run `open .derived/Build/Products/Debug/Eirlo.app`. Leave **System** selected to let macOS manage cooling. Monitoring needs no helper, even on fanless Macs.

Fan control is experimental. It requires a supported fan and an approved helper. Community builds update the helper with Eirlo. If a newer helper is included, macOS asks for administrator approval on the next launch. If you use it, select **System** and confirm the handoff before quitting or uninstalling.

- [User guide](docs/guide.md) — presets, custom curves, permissions and removal
- [Mac compatibility](docs/compatibility.md) and [project website](https://mandaloriany.github.io/Eirlo/)
- [Privacy](docs/privacy.md) and [private security reporting](SECURITY.md)

## Get involved

[Report a bug or suggest a feature](https://github.com/MandalorianY/Eirlo/issues/new/choose) · [Contribute](CONTRIBUTING.md) · [Documentation](docs/index.md) · [Changelog](CHANGELOG.md) · [Third-party notices](docs/notices.md)
