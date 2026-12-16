# Supervised hardware work

Only use a trusted checkout. Monitor temperatures independently and confirm System control before ending the session. These steps are not required for normal development.

To use the installed local fan helper with Debug builds, put `CODE_SIGN_IDENTITY = <certificate SHA-1>` in `Debug.local.xcconfig` using an Apple Development identity from `security find-identity -v -p codesigning`. Build once, quit Eirlo, then run `sudo ./Scripts/install-local-helper.sh --allow-debug .derived/Build/Products/Debug/Eirlo.app`. The helper accepts subsequent Debug builds signed with that certificate. Repeat authorization after replacing the local helper or changing certificates.

## Use fan control without a Developer ID

Build an ad hoc app and install its fan helper with your Mac administrator password:

```sh
make package
sudo ./Scripts/install-local-helper.sh .derived-package/Build/Products/Release/Eirlo.app
open .derived-package/Build/Products/Release/Eirlo.app
```

If macOS asks for approval, the installer opens Login Items & Extensions. Allow
**EirloFanHelper** and press Return in Terminal. If you skip approval, run the
installer with `--approve` to finish setup. Fan controls are available after
Eirlo connects to the approved helper.

For subsequent local preview rebuilds, run `make reinstall`. It rebuilds the
preview, quits the installed app, waits for the helper to finish restoring System
control, and replaces the app and helper at their existing paths to retain macOS
background approval. It checks the installed signature and opens
`/Applications/Eirlo.app`. It asks for your administrator password when needed
and stops if the app or helper cannot shut down safely.
It replaces previews that use the `.local` LaunchDaemon. Use the original
installer to remove any conflicting helper before reinstalling.

The helper checks the account that ran `sudo` and the app's code signature hash. The ad hoc preview runs without hardened runtime, so use this setup only on a Mac and account you trust.

## Remove the local helper

To remove it or install a new build, select **System**, confirm the handoff, quit Eirlo, wait for the helper to exit, and run `sudo ./Scripts/install-local-helper.sh --remove`. If you previously used the signed release helper, disable it in **System Settings → General → Login Items & Extensions** before installing the local helper.

## Verify a unified community update

Use two community builds signed by the same publisher. With System control confirmed, update Eirlo in Applications through Sparkle, Homebrew or a DMG and launch it. Test each case:

- Same helper build: no authorization prompt. Verify access to the existing helper.
- New helper build: approve the macOS prompt. Confirm that the helper and watchdog changed together, the launch daemon configuration stayed intact and Eirlo regained access.
- Cancel authorization: confirm the old compatible helper still works. Relaunch Eirlo to retry.

If startup or the XPC check fails, the installer attempts to restore the previous pair. If rollback cannot safely complete, retain the installation lock directory for recovery. Confirm System control before ending the session.
