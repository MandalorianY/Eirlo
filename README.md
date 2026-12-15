<img src="Eirlo/Assets.xcassets/AppIcon.appiconset/icon-128.png" width="80" alt="">

# Eirlo

Eirlo is a lightweight macOS menu bar temperature monitor and fan controller for Apple silicon Macs, with cooling presets and custom fan curves.

Check CPU and GPU temperatures at a glance. Choose **Balanced** for automatic cooling or leave macOS in charge with **System**. You don’t need to draw a curve to get started.

**macOS 26+ · Pre-release · [Build and try the simulator](#quick-start) · [GPL-3.0-only](LICENSE)**

## How much memory and CPU does Eirlo use?

| Menu bar process | Measured over 61 seconds |
| --- | ---: |
| Average physical footprint | **28.25 MiB** |
| Average CPU usage | **0.082% of one core** |
| Disk reads / writes | **0 bytes / 0 bytes** |

The installed app had been running for about 2½ hours when we sampled it with **Balanced** active. The dashboard and menu were closed, and live menu bar temperatures were off. This single run excludes the helper and watchdog. It’s not a battery-life test. [See the method](PERFORMANCE.md#balanced-in-the-background) and [sample data](docs/balanced-background.csv).

## Quick start

There’s no stable download yet. You can try the dashboard and menu bar with simulated readings without installing a helper or changing fan speeds. You’ll need an Apple silicon Mac running macOS 26 or later, Xcode 26 or newer, and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
git clone https://github.com/MandalorianY/Eirlo.git
cd Eirlo
make build
EIRLO_USE_SIMULATION=1 .derived/Build/Products/Debug/Eirlo.app/Contents/MacOS/Eirlo
```

Click the fan icon in the menu bar and choose **Open Dashboard**. Simulation uses separate preferences and works only in Debug builds. No Apple Developer account is required.

The first time you open the dashboard, **Quick start** shows you the menu bar, optional fan control setup and a practice curve. Choose **Skip guide** or press Escape at any time. To replay it, open **Settings → Quick start**.

**Language:** Eirlo follows macOS by default. In **Settings → Language**, choose **English**, **Français** or **简体中文**. Quit Eirlo from the menu bar and reopen it to apply the change. Closing just the dashboard won’t restart the menu bar.

On a real Mac, temperature monitoring needs no helper. If macOS asks you to approve fan control, go to **System Settings → General → Login Items & Extensions** and enable the Eirlo helper under **App Background Activity** or **Background App Activity**, depending on your macOS version. **Open at Login** is separate and optional.

![Eirlo dashboard showing two fan speeds, cooling presets and temperature sensors](docs/screenshots/overview.png)

*All screenshots use simulated data. The speeds and temperatures are examples, not recommendations.*

## Control fans from the menu bar

Use one slider for both fans or expand **Individual fan controls** to set each speed separately. Open **Preset** to switch cooling modes without opening the dashboard.

| Shared control | Individual speeds | Presets |
| :---: | :---: | :---: |
| [![CPU and GPU temperatures above a shared speed slider](docs/screenshots/menu.png)](docs/screenshots/menu.png) | [![Separate sliders targeting 5,124 RPM on the left and 3,237 RPM on the right](docs/screenshots/individual.png)](docs/screenshots/individual.png) | [![Preset menu with Personalised, System, Balanced, Performance and Max Cooling](docs/screenshots/presets.png)](docs/screenshots/presets.png) |

| Mode | What it does |
| --- | --- |
| System | Returns fan control to macOS. |
| Balanced | Adjusts speed with temperature for everyday use. |
| Performance | Increases cooling sooner under load. |
| Max Cooling | Requests each fan’s reported maximum. |
| Personalised | Uses a custom curve or fixed speed. |

### Set a fixed speed for each fan

The blue sliders set targets. The readings beside the fan icons show current speeds, which can differ while the fans adjust.

![Personalised dashboard with separate fixed RPM targets and current readings for both fans](docs/screenshots/custom.png)

## Build a curve around your workload

Assign a sensor to each point. This nine-point curve combines **Smart CPU + GPU** (blue), **Highest CPU temperature** (orange) and **Highest GPU temperature** (purple). The selected point sets a target of 5,003 RPM when the GPU reaches 80°C.

![Fan curve editor with nine color-coded points and the GPU threshold selected](docs/screenshots/curves.png)

With **Smart CPU + GPU**, Eirlo calculates the cooling demand for each source and uses the higher demand. You can also choose a specific sensor for a point.

## Compatibility and troubleshooting

| Hardware | Temperature monitoring | Fan control |
| --- | --- | --- |
| Apple silicon Mac with built-in fans, macOS 26+ | Available sensors vary by model | Experimental; requires a supported fan and approved helper |
| Fanless Apple silicon Mac, macOS 26+ | Available sensors only | Not applicable |
| Intel Mac or macOS before 26 | Unsupported | Unsupported |

[Recorded hardware checks](docs/compatibility.md) distinguish monitoring results from supervised control and recovery tests.

### Can I monitor temperatures without controlling the fans?

Yes. Quit the simulator, then run `open .derived/Build/Products/Debug/Eirlo.app` to read real sensors. Monitoring doesn’t require the privileged helper. Leave **System** selected to keep macOS in control.

### Does Eirlo work on a MacBook Air or an Intel Mac?

Apple silicon MacBook Air models can monitor temperatures. Fanless Macs have no fan speed to adjust. Available sensors vary by model. Intel Macs aren’t supported.

### Why can’t I change the fan speed?

Real fan control is experimental. It requires a detected built-in fan and an authorized helper. Check the [helper setup and removal guide](CONTRIBUTING.md#optional-supervised-hardware-work). Only install a helper from a trusted build. Never run an installer from a pull request artifact with administrator privileges.

### How do I return control to macOS?

Select **System** and confirm the handoff before quitting, upgrading or uninstalling. If Eirlo can’t confirm the change, don’t assume it succeeded. See [recovery behavior and limits](docs/disaster-recovery.md).

### How do I uninstall Eirlo?

Turn off **Open at Login** if enabled. If you used fan control, choose **System** and confirm the handoff first. Quit Eirlo from the menu bar. If you only monitored temperatures, move the app to the Trash. If you installed the local helper, use `"./Install Eirlo.command" --uninstall` from the same trusted, extracted ZIP and account that installed it. For a source install, follow [helper removal](CONTRIBUTING.md#optional-supervised-hardware-work). If removal stops for recovery, do not delete the helper or its recovery files.

### How do I report a problem?

Choose **About → Review report** to preview a short diagnostic summary. **Copy diagnostics** puts it on your clipboard, not on GitHub. Review it before sharing and include the steps that led to the problem. [What Eirlo stores and shares](PRIVACY.md).

### Does Eirlo keep polling when I close the dashboard?

In **System** mode, periodic sensor polling stops when both the dashboard and menu are closed and live menu bar temperatures are off. Active cooling curves still need temperature readings. See [background behavior](PERFORMANCE.md#runtime-design).

## Development

Eirlo uses Swift 6, SwiftUI and AppKit. XcodeGen creates the Xcode project from [project.yml](project.yml). Preferences and presets use UserDefaults. Signed releases use Sparkle for updates.

```mermaid
flowchart LR
    Menu[Menu bar] --> Controller[Dashboard controller]
    Dashboard[Dashboard process] --> Controller
    Controller --> Policy[Cooling policy]
    Controller --> Gateway[Hardware gateway]
    Gateway --> Sensors[Temperature sensors]
    Gateway -->|XPC| Helper[Privileged helper]
    Helper --> SMC[Apple SMC]
    Watchdog[Process watchdog] -. monitors .-> Helper
```

The menu bar process owns cooling decisions even when the dashboard closes. The helper validates clients and fan commands. A separate watchdog monitors helper progress. See [architecture and code layout](CONTRIBUTING.md#architecture).

| Command | When to use it |
| --- | --- |
| `make build` | Generate the project and compile the Debug app. |
| `make test-unit` | Run simulated unit tests without launching UI tests. |
| `make test-disasters` | Exercise helper recovery with fake hardware in a logged-in macOS session. |
| `make check-project` | Regenerate the project and check for uncommitted project differences. |
| `make check-lines` | Check the production Swift file length limit. |
| `make package` | Build and verify an ad hoc ARM64 preview ZIP without installing it. |
| `make dmg` | Build and verify a local disk image at `.derived-package/Eirlo-local-arm64.dmg` without a Developer ID. |

The local DMG contains an ad hoc signed monitoring build, not a simulator or a notarized download. It does not install a helper or receive updates. Don’t replace an existing helper-managed installation with it. For a first look without accessing hardware, use the [simulator](#quick-start).

For published builds, see [Releases](https://github.com/MandalorianY/Eirlo/releases). CI previews aren’t notarized releases. Maintainers should follow the [release guide](RELEASING.md) for signing, hardware checks, source archives and rollback.

## Get involved

- [Report a bug or suggest a feature](https://github.com/MandalorianY/Eirlo/issues/new/choose). Remove personal details from logs.
- [Report security concerns privately](SECURITY.md). Do not post them in issues.
- [Contribute](CONTRIBUTING.md) · [Test strategy](TESTING_STRATEGY.md) · [Code of conduct](CODE_OF_CONDUCT.md)
- [Changelog](CHANGELOG.md) · [Release guide](RELEASING.md) · [Third-party notices](THIRD_PARTY_NOTICES.md)
