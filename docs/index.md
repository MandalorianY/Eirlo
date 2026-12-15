# Eirlo

Eirlo is a lightweight macOS menu bar temperature monitor and fan controller for Apple silicon Macs, with cooling presets and custom fan curves.

Check CPU and GPU temperatures from the menu bar. Choose a cooling preset, adjust each fan separately or let macOS manage cooling.

**Requires macOS 26 or later.** Fanless Macs support monitoring only. Fan control is experimental.

[Build and try Eirlo in simulation](https://github.com/MandalorianY/Eirlo#quick-start) · [Releases](https://github.com/MandalorianY/Eirlo/releases)

![Eirlo dashboard with simulated temperatures and fan speeds](screenshots/overview.png)

## Background resource use

With Balanced active and the interface closed, the menu bar app averaged **28.25 MiB of physical memory** and **0.082% of one CPU core** in a 61-second sample. Live menu bar temperatures were off. These figures exclude the helper and watchdog.

[Benchmark method and measurements](https://github.com/MandalorianY/Eirlo/blob/main/PERFORMANCE.md#balanced-in-the-background)
