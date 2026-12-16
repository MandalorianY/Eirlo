# Using Eirlo

Start with the [simulator](https://github.com/MandalorianY/Eirlo#quick-start) to explore the controls without changing fan speeds. The screenshots below use simulated data, not recommended settings.

**Quick start** opens automatically on first launch. On Macs with fans, setup starts with the helper if it isn’t ready. For a trusted local build, open Eirlo from Applications and choose **Install Helper**. macOS handles administrator approval. Canceling leaves setup unfinished; relaunch Eirlo to resume. Fanless Macs don’t need a helper.

Choose **Done** at the end of the guide. To replay it later, open **Settings → Quick start**.

**Language:** Eirlo follows macOS by default. In **Settings → Language**, choose **English**, **Français** or **简体中文**. Quit Eirlo from the menu bar and reopen it to apply the change. Closing just the dashboard won’t restart the menu bar.

## Control fans from the menu bar

Use one slider for both fans or expand **Individual fan controls** to set each speed separately. Open **Profile** to switch cooling modes without opening the dashboard.

<p align="center">
  <img src="screenshots/menu.png" width="32%" alt="Shared speed slider for both fans">
  <img src="screenshots/individual.png" width="32%" alt="Separate speed sliders for each fan">
  <img src="screenshots/presets.png" width="30%" alt="Profile menu with five cooling modes">
</p>

| Mode | What it does |
| --- | --- |
| System | Returns fan control to macOS. |
| Balanced | Adjusts speed with temperature for everyday use. |
| Performance | Increases cooling sooner under load. |
| Max Cooling | Requests each fan’s reported maximum. |
| Personalised | Uses a custom curve or fixed speed. |

### Set a fixed speed for each fan

The blue sliders set targets. The readings beside the fan icons show current speeds, which can differ while the fans adjust.

![Personalised dashboard with separate fixed RPM targets and current readings for both fans](screenshots/custom.png)

## Build a curve around your workload

Assign a sensor to each point. This nine-point curve combines **Smart CPU + GPU** (blue), **Highest CPU temperature** (orange) and **Highest GPU temperature** (purple). The selected point sets a target of 5,003 RPM when the GPU reaches 80°C.

![Fan curve editor with nine color-coded points and the GPU threshold selected](screenshots/curves.png)

With **Smart CPU + GPU**, Eirlo calculates the cooling demand for each source and uses the higher demand. You can also choose a specific sensor for a point.

## Fan control and permissions

Temperature monitoring needs no helper. Fan control is experimental and requires a [supported Mac](compatibility.md) with a built-in fan. Only install a helper from a trusted build. Never run a pull request artifact’s installer with administrator privileges.

If macOS asks you to approve fan control, go to **System Settings → General → Login Items & Extensions** and enable the Eirlo helper under **App Background Activity** or **Background App Activity**, depending on your macOS version. **Open at Login** is separate and optional.

For a local source build, follow the [helper setup and removal instructions](development/hardware.md).

## Return control to macOS

Select **System** and confirm the handoff before quitting, upgrading or uninstalling. If Eirlo can’t confirm the change, don’t assume it succeeded. See [recovery behavior and limits](disaster-recovery.md).

## Uninstall Eirlo

1. Turn off **Open at Login** if enabled. If you used fan control, first confirm that **System** is active.
2. Quit Eirlo from the menu bar. If you only monitored temperatures, move the app to the Trash.
3. If you installed the local helper from a ZIP, run `"./Install Eirlo.command" --uninstall` from the same trusted, extracted ZIP and account. For a source install, follow [helper removal](development/hardware.md#remove-the-local-helper). If removal stops for recovery, do not delete the helper or its recovery files.

## Report a problem

Choose **About → Review report** to preview a diagnostic summary. **Copy diagnostics** puts it on your clipboard. Review it before adding it to a [bug report](https://github.com/MandalorianY/Eirlo/issues/new/choose). Include steps to reproduce the problem. See [what Eirlo stores and shares](privacy.md).

## Background activity

In **System** mode, periodic sensor polling stops when both the dashboard and menu are closed and live menu bar temperatures are off. Active cooling curves still need temperature readings. See [background behavior](development/performance.md#runtime-design).
