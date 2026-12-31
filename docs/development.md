# Development

```
BarKit/            Swift sources, Info.plist, app icon
Scripts/
  build.sh         Compile a universal app with swiftc, signed with a local certificate or ad-hoc
  install.sh       Build and install to /Applications
  make-icon.sh     Regenerate BarKit.icns from AppIcon.svg
  render-menu-icons.swift   Render the menu SF Symbols used in the docs
docs/              User docs, the menu screenshot and docs/menu-icons
```

The app is built directly with `swiftc`, without an Xcode project build, and uses only system frameworks: AppKit, AVFoundation, Carbon, CoreAudio, CoreGraphics, IOKit and ServiceManagement. Dictation records with AVAudioEngine and runs the Homebrew `whisper-server` (through `curl` on a Unix socket); its Cloud model sends the recording to OpenAI with URLSession (`OpenAITranscriber.swift`). The Caps Lock layout switch runs the system `hidutil`. Prevent System Sleep runs `pmset`, with `osascript` for the administrator dialog.

## Install options

| Command | Result |
|---|---|
| `./Scripts/install.sh` | Build, install to `/Applications` and launch |
| `./Scripts/install.sh --no-launch` | Build and install without launching |
| `INSTALL_DIR=~/Applications ./Scripts/install.sh` | Install to another folder |
| `./Scripts/build.sh` | Build only, to `build.noindex/Release/BarKit.app` |

If you get a permission error writing to `/Applications`, run the install with `sudo` or use `INSTALL_DIR=~/Applications`.

To keep the macOS permissions across rebuilds, sign with a certificate: see [Signing](#signing).

## Signing

macOS ties the Microphone and Accessibility permissions to the signature of the app. **Dictation** needs both; **Scrolling** and **Universal Back and Forward** in the **Mouse** menu need Accessibility. Without a certificate the build is signed ad-hoc: its signature changes on every build, and macOS resets the permissions. A self-signed certificate keeps them. It needs no Apple ID.

### Create the certificate

Do this once on each Mac:

1. Open Keychain Access. In the menu bar, choose **Keychain Access → Certificate Assistant → Create a Certificate…**
2. Keep the suggested Name (the account name), keep Identity Type **Self Signed Root**, set Certificate Type **Code Signing**.
3. Click **Create**, then **Continue**, then **Done**.
4. Rebuild: `./Scripts/install.sh`
5. Allow the permissions again if macOS asks: the signature changed one last time.

`Scripts/build.sh` signs with the certificate named after the account (`$USER`) and prints a warning when it is missing. To use another name, set `BARKIT_SIGN_IDENTITY`:

```zsh
BARKIT_SIGN_IDENTITY="My Certificate" ./Scripts/install.sh
```

### Check the signature

- `security find-identity -p codesigning` lists the certificate. The `CSSMERR_TP_NOT_TRUSTED` note is expected and harmless.
- `codesign -dvv /Applications/BarKit.app 2>&1 | grep -E "Authority|Signature="` shows `Authority=` with the certificate name. `Signature=adhoc` means that the app was signed without the certificate.

### `errSecInternalComponent`

`codesign` prints this when it can't use the private key: the login Keychain is locked, or macOS can't show its dialog, for example over SSH or in an agent's shell. The build stops, and the installed app stays as it was. In Terminal on the Mac itself:

1. Unlock the Keychain. It asks for the login password: `security unlock-keychain`
2. Build again: `./Scripts/install.sh`
3. If macOS asks whether `codesign` can use the key, click **Always Allow**.

## Icons

- **App icon.** The source is `BarKit/AppIcon.svg`. After editing it, run `./Scripts/make-icon.sh` to regenerate `BarKit.icns` and `AppIcon-source.png`.
- **Menu icons.** After changing an SF Symbol in the menu, update the list in `Scripts/render-menu-icons.swift` and run `swift Scripts/render-menu-icons.swift docs/menu-icons`.
