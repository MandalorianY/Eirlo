# Cookiecutter provenance

The project-generation workflow was validated with Cookiecutter 2.7.1 and the
newest actively maintained Swift application Cookiecutter found during project
setup:

- Template: `cayde-6/ios-viper-template`
- Evaluated: 2026-08-13
- Relevant baseline: Xcode 26, Swift 6, declarative `project.yml`, unit and UI
  test targets, shared test scheme

The upstream template is iOS/VIPER-specific, so its UIKit source and VIPER
architecture were intentionally not copied. This macOS project adapts the
current generation workflow to:

- macOS 26
- SwiftUI menu-bar and window scenes
- Entity-Control-Boundary architecture
- XcodeGen as the reproducible Xcode project generator

Regenerate the checked-in Xcode project with:

```sh
xcodegen generate
```

The original template is MIT licensed. No upstream source code is included in
the application.
