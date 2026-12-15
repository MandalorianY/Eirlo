# Eirlo

Eirlo is a lightweight macOS menu bar temperature monitor and fan controller for Apple silicon Macs, with cooling presets and custom fan curves.

Check CPU and GPU temperatures from the menu bar. Choose a cooling preset, adjust each fan separately or let macOS manage cooling.

**Requires macOS 26 or later.** Fanless Macs support monitoring only. Fan control is experimental.

**Build from source.** There’s no notarized download yet. With Xcode 26 or newer and XcodeGen installed, follow the [Quick start](https://github.com/MandalorianY/Eirlo#quick-start) to try the app using simulated readings. No developer account or privileged helper is needed.

![Eirlo dashboard with simulated temperatures and fan speeds](screenshots/overview.png)

## Try a fan curve

Open **Fan curves**, select a point and choose a sensor. In simulation you can explore how the target speed changes without adjusting a real fan.

![Fan curve editor showing simulated temperature thresholds](screenshots/curves.png)

## Language and support

Choose English, Français or 简体中文 in **Settings → Language**, then quit and reopen Eirlo. The menu bar and dashboard use the same language.

[Compatibility](compatibility.md) · [Privacy](https://github.com/MandalorianY/Eirlo/blob/main/PRIVACY.md) · [Troubleshooting and removal](https://github.com/MandalorianY/Eirlo#compatibility-and-troubleshooting)

## Background resource use

With Balanced active and the interface closed, the menu bar app averaged **28.25 MiB of physical memory** and **0.082% of one CPU core** in a 61-second sample. Live menu bar temperatures were off. These figures exclude the helper and watchdog.

[Benchmark method and measurements](https://github.com/MandalorianY/Eirlo/blob/main/PERFORMANCE.md#balanced-in-the-background)
