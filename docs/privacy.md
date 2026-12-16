# Privacy in Eirlo

Eirlo reads temperatures and fan speeds on your Mac. Monitoring does not require an account or the fan helper. Eirlo does not send sensor readings, fan settings or usage analytics to the project.

## What stays on the Mac

- The menu bar app and dashboard exchange state locally. Temperature samples are held in memory. Preferences, selected controls and custom presets are saved in macOS user defaults and can remain after you remove the app.
- If you enable fan control, a privileged helper changes fan settings and a watchdog assists recovery. Recovery state may remain on disk until control has returned to macOS. Do not remove recovery files manually.
- The app and helper write operational events and errors to macOS logs. macOS controls log retention. Review screenshots and logs before sharing them; they may contain identifying information.

## What leaves the app

- **About → Review report** shows exactly what **Copy diagnostics** will put on the system clipboard: app and macOS versions, model identifier or simulation, language, fan count, control access and an issue code. It does not include serial numbers, accounts, preset names or raw logs. Copying is optional and does not file an issue. Other apps or devices with clipboard access may read the copy.
- In signed distribution builds, **Check for Updates** uses Sparkle to request the update feed from GitHub Pages. Downloads come from GitHub Releases. Automatic checks and Sparkle system profiling are off. Local test builds disable update checks.
- Opening GitHub links uses your browser. GitHub receives normal web request information, such as your IP address. Anything you post on a public issue may be visible to others.

See [removal instructions](guide.md#uninstall-eirlo) and [private security reporting](https://github.com/MandalorianY/Eirlo/blob/main/SECURITY.md).
