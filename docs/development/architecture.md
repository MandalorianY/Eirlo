# Architecture

Eirlo uses Swift 6, SwiftUI and AppKit. XcodeGen creates the Xcode project from [project.yml](https://github.com/MandalorianY/Eirlo/blob/main/project.yml). Preferences and presets use UserDefaults. Signed releases use Sparkle for updates.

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

The menu bar process owns cooling decisions even when the dashboard closes. The helper validates clients and fan commands. A separate watchdog monitors helper progress.

## Code layout

`Eirlo/Controls` owns cooling and safety policy. `Eirlo/Boundaries` connects it to macOS and SwiftUI. `FanHelper` checks the XPC peer signature, enforces fan limits, and restores macOS control if the app disconnects or misses its watchdog heartbeat.

Keep production Swift files under 400 lines, including comments and blank lines.
Run `make check-lines` before submitting; CI enforces it. Test files are exempt.
Split by responsibility, keeping policy in Controls and platform I/O in Boundaries.

`DashboardController` is the observable entry point shared by the dashboard and
menu bar. It owns state and publishes changes on the main actor. Its extensions
organize use cases without introducing separate owners for that shared state:

| File suffix | Responsibility |
| --- | --- |
| `+Monitoring` | Polling, refresh serialization, sensor reads, and history retention |
| `+Profiles` | Preset activation and personalised fan settings |
| `+ControlRequests` | Queued user intent and serialized control changes |
| `+FanControl` | Applying policy decisions, retry timing, and fail-safe recovery |
| `+Lifecycle` | Sleep/wake, system thermal protection, and helper access |
| `+Presentation` | Read models, selection summaries, and temperature previews |

Shared implementation members are module-visible because Swift's `private`
access does not span files. Keep local helpers private and state setters private
where possible. UI callers should use the controller's presentation and user
action methods. Extend the existing policy collaborators when adding cooling
rules; keep the extensions focused on orchestration.

AppKit menu ownership stays in `NativeMenuBarController`.
`NativePresetMenuController` owns its submenu, cached rows, selection observation,
and highlighting; `invalidate()` tears down both controllers' observations.

Stream diagnostic events while reproducing an issue.

```sh
log stream --style compact --predicate 'subsystem == "io.pelagia.eirlo"'
```

## Project generation

Run `make generate` from the checkout after editing `project.yml`. XcodeGen produces the checked-in project.

During setup on 2026-08-13, we evaluated the MIT-licensed `cayde-6/ios-viper-template` with Cookiecutter 2.7.1 for its Xcode 26, Swift 6 and shared test scheme setup. Eirlo uses macOS SwiftUI and Entity-Control-Boundary instead of UIKit and VIPER. No template source is included.
