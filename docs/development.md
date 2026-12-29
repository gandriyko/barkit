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

## Icons

- **App icon.** The source is `BarKit/AppIcon.svg`. After editing it, run `./Scripts/make-icon.sh` to regenerate `BarKit.icns` and `AppIcon-source.png`.
- **Menu icons.** After changing an SF Symbol in the menu, update the list in `Scripts/render-menu-icons.swift` and run `swift Scripts/render-menu-icons.swift docs/menu-icons`.
