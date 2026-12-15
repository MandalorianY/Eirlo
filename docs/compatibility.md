# Mac compatibility

Eirlo targets Apple silicon Macs running macOS 26 or later. Available sensors and fan controls depend on the hardware. A temperature reading does not establish that a fan can be controlled safely.

| Model | Chip | macOS / build | Sensor evidence | Fan count | Control / return to System | Sleep/wake |
| --- | --- | --- | --- | --- | --- | --- |
| [Mac16,1 · 14-inch MacBook Pro (2024)](https://support.apple.com/en-us/108052) | M4 | 27.3 / 0.1.0 (1) | Background sample only; sensors not listed | Not recorded | Not verified | Not recorded |
| MacBookPro21,1 | Not recorded | 26 / historical Debug | Read-only SMC snapshots; sensors not listed | Not recorded | Not verified | Not recorded |
| Fanless Mac | Apple silicon | 26+ | Model-specific readings not verified here | 0 | Not applicable | Not recorded |
| Intel Mac | Intel | Unsupported | Unsupported | — | Unsupported | Unsupported |

The first two entries come from [performance measurements](https://github.com/MandalorianY/Eirlo/blob/main/PERFORMANCE.md), not release certification. The M4 identification comes from Apple’s model list. The historical identifier is reproduced as recorded and needs confirmation. Automated simulation and fake-hardware recovery tests are not physical Mac results.

For an issue, share **About → Review report** if you are comfortable with the fields shown. Include your chip, install method and the symptom. You do not need to enable fan control or repeat an unsafe action to submit a report.

For maintainers: record model, chip, macOS version, app build, sensor coverage and fan count. Only mark control, return to System and sleep/wake as verified after separate supervised checks in the [release checklist](https://github.com/MandalorianY/Eirlo/blob/main/RELEASING.md).
