<div align="center">

<img src="BarKit/AppIcon-source.png" width="128" alt="BarKit icon">

# BarKit

**Small Mac tweaks, one menu bar icon.**

Pin your microphone, adjust volume and brightness, keep your Mac awake, dictate in any app and switch the keyboard layout with Caps Lock, all from the menu bar.

![macOS 13+](https://img.shields.io/badge/macOS-13%2B-black?logo=apple)
![Swift 5](https://img.shields.io/badge/Swift-5-F05138?logo=swift&logoColor=white)
![Universal](https://img.shields.io/badge/Apple%20Silicon%20%2B%20Intel-Universal-4C6EF5)
![No dependencies](https://img.shields.io/badge/dependencies-none-34C759)

<img src="docs/menu.png" width="305" alt="BarKit menu">

</div>

---

## Features

| | Feature | What it does |
|---|---|---|
| 🎙️ | **Pin Microphone** | Keeps the microphone you picked as the system default, even when macOS switches it or the device reconnects |
| 🔊 | **Volume** | Separate sliders for microphone input level and output volume |
| ☀️ | **Brightness** | Controls the built-in display and DDC/CI external monitors independently |
| ☕ | **Keep Awake** | Prevents idle sleep for 30 min, 1, 2, 3 or 5 hours, or until you turn it off |
| 🔌 | **Awake on Power** | Turns Keep Awake on when the power adapter is connected and off when it is removed |
| 🗣️ | **Dictation** | F5, right Option or Option-Space in any app: speech to text on this Mac with whisper.cpp, typed into the frontmost app |
| 🌐 | **Caps Lock Layout Switch** | Caps Lock switches to the next keyboard layout on every press, with no delay and no missed presses |
| 🚀 | **Launch at Login** | Starts with your Mac via `SMAppService` |

BarKit never changes the default output device and never asks for screen-recording permission. It records audio and asks for microphone and accessibility permission only when **Dictation** is on. **Switch Layout with Caps Lock** also needs accessibility permission.

## Quick start

> **Requirements:** macOS 13 Ventura or newer and the Apple Command Line Tools (`xcode-select --install`). A full Xcode install is not needed.

```zsh
git clone https://github.com/gandriyko/barkit.git && cd barkit
./Scripts/install.sh
```

This builds BarKit, quits any running copy, installs it to `/Applications/BarKit.app` and launches it.

<details>
<summary><b>Install options</b></summary>

| Command | Result |
|---|---|
| `./Scripts/install.sh` | Build, install to `/Applications` and launch |
| `./Scripts/install.sh --no-launch` | Build and install without launching |
| `INSTALL_DIR=~/Applications ./Scripts/install.sh` | Install to another folder |
| `./Scripts/build.sh` | Build only, to `build/Release/BarKit.app` |

If you get a permission error writing to `/Applications`, run the install with `sudo` or use `INSTALL_DIR=~/Applications`.

</details>

## Usage

Click the <img src="docs/menu-icons/barkit.png" width="18" alt=""> BarKit icon in the menu bar. A badge appears on it while Keep Awake is on. While dictating, it turns into a plain microphone while the microphone starts (about 0.3 s), bars that follow your voice and the Tink sound when you can speak, then a waveform while the speech is transcribed.

### Menu at a glance

| | Item | What it does |
|:-:|---|---|
| <img src="docs/menu-icons/pin.png" width="18" alt=""> | **Pin Microphone** | Keeps the chosen microphone as the system default |
| | &nbsp;&nbsp;Enabled | Turns Pin Microphone on or off |
| <img src="docs/menu-icons/mic.png" width="18" alt=""> | &nbsp;&nbsp;*microphones* | Choosing one makes it the default and turns on Pin Microphone |
| <img src="docs/menu-icons/slider.horizontal.3.png" width="18" alt=""> | **Volume & Brightness** | All sliders in one submenu |
| <img src="docs/menu-icons/mic.fill.png" width="18" alt=""> | &nbsp;&nbsp;*microphone* | Input level of the current microphone |
| <img src="docs/menu-icons/speaker.wave.2.fill.png" width="18" alt=""> | &nbsp;&nbsp;*output device* | Volume of the current output device |
| <img src="docs/menu-icons/sun.max.fill.png" width="18" alt=""> | &nbsp;&nbsp;*displays* | Brightness of each display |
| <img src="docs/menu-icons/cup.and.saucer.png" width="18" alt=""> | **Keep Mac Awake** | Shows the time left while a timed session runs |
| | &nbsp;&nbsp;Enabled | On: stays awake until you turn it off or quit BarKit. Off: the Mac sleeps normally |
| <img src="docs/menu-icons/timer.png" width="18" alt=""> | &nbsp;&nbsp;30 Minutes … 5 Hours | Stays awake for the chosen time |
| <img src="docs/menu-icons/display.png" width="18" alt=""> | &nbsp;&nbsp;Keep Display On | Also stops the display from sleeping |
| <img src="docs/menu-icons/powerplug.png" width="18" alt=""> | &nbsp;&nbsp;Turn On When Connected to Power | Starts Keep Awake on the adapter, ends it on battery |
| <img src="docs/menu-icons/waveform.and.mic.png" width="18" alt=""> | **Dictation (F5)** | System-wide dictation; the title shows the chosen key |
| | &nbsp;&nbsp;Enabled | Turns Dictation on or off |
| <img src="docs/menu-icons/gearshape.png" width="18" alt=""> | &nbsp;&nbsp;Open … Settings | Shown only while Microphone or Accessibility is not allowed |
| <img src="docs/menu-icons/keyboard.png" width="18" alt=""> | &nbsp;&nbsp;Key | F5, Right Option or Option-Space |
| <img src="docs/menu-icons/character.bubble.png" width="18" alt=""> | &nbsp;&nbsp;Language | From Keyboard Layout, Detect from Speech, or always Ukrainian, English or Russian |
| <img src="docs/menu-icons/cpu.png" width="18" alt=""> | &nbsp;&nbsp;Model | Fast (large-v3-turbo) or Accurate (large-v3); BarKit downloads a missing one |
| <img src="docs/menu-icons/globe.png" width="18" alt=""> | **Switch Layout with Caps Lock** | Caps Lock switches to the next keyboard layout |
| | &nbsp;&nbsp;Enabled | Turns the Caps Lock switch on or off |
| <img src="docs/menu-icons/arrow.left.arrow.right.png" width="18" alt=""> | &nbsp;&nbsp;Switch Method | Directly (default) or With Input Source Shortcut |
| <img src="docs/menu-icons/power.png" width="18" alt=""> | **Launch at Login** | Starts BarKit with your Mac |
| <img src="docs/menu-icons/rectangle.portrait.and.arrow.right.png" width="18" alt=""> | **Quit BarKit** | <kbd>⌘</kbd> <kbd>Q</kbd> |

### Details

- **Pin Microphone** switches back to your device whenever macOS changes the default input. A disconnected device shows as <img src="docs/menu-icons/exclamationmark.triangle.png" width="18" alt=""> *Unavailable* and is restored when it reconnects. Turn Pin Microphone off to let macOS choose the input again.
- Devices without an adjustable volume level show as unavailable.
- Brightness for external monitors uses DDC/CI. Support depends on the monitor, cable, adapter or dock.
- A manually started Keep Awake session ends when BarKit quits and does not resume on relaunch.
- **Dictation**: tap the dictation key to start recording and tap it again to stop. Or hold it while you speak (push-to-talk): the release stops the recording. A press shorter than 0.4 s is a tap. Start speaking after the tick: the microphone needs about 0.2 s to start (a Bluetooth headset longer). The key is <kbd>F5</kbd> by default; **Dictation → Key** changes it to <kbd>Right ⌥</kbd> or <kbd>⌥</kbd> <kbd>Space</kbd>. Right Option with another key types as usual: the recording that its press started is dropped without a sound. BarKit types the text into the frontmost app as key events about a second after the recording stops: the model loads while you speak. The clipboard stays untouched. BarKit drops the final period that Whisper adds. A forgotten recording is dropped without typing anything: after 5 seconds with no speech from the start, or after 10 seconds of silence after speech. Recording stops by itself after 5 minutes. Problems (no speech, missing tools) show next to the menu item. While Dictation is on and Microphone or Accessibility is not allowed, the item shows a yellow warning icon and names the missing permission, and an item under **Enabled** in its submenu opens that permission's settings.
- **Switch Layout with Caps Lock**: macOS's own Caps Lock and 🌐 switching waits to tell a tap from a hold and misses presses during fast typing. BarKit remaps Caps Lock to F18 with `hidutil` and selects the next layout directly. With **Automatically switch to a document's input source** on, some text fields, such as Finder's rename field, don't record a direct switch and go back to the old layout. For this case, choose **Switch Layout with Caps Lock → Switch Method → With Input Source Shortcut**. Then BarKit presses a system shortcut: **Select the previous input source** with two layouts, **Select next source in Input menu** with more. BarKit turns both on in **System Settings → Keyboard → Keyboard Shortcuts → Input Sources** (by default <kbd>⌃</kbd> <kbd>Space</kbd> and <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>Space</kbd>, your own combinations are kept) and leaves them on. If a shortcut is off, BarKit selects the layout directly. Caps Lock no longer turns on capital letters; use Shift. BarKit removes the remap when you turn it off or quit BarKit. It cycles through the layouts in **System Settings → Keyboard → Input Sources** and needs Accessibility permission. Without it, the item shows a yellow warning icon.
- **Launch at Login** works most reliably when BarKit runs from `/Applications`.

## Dictation setup

Dictation runs everything on this Mac, offline. BarKit records the microphone itself (AVAudioEngine). It needs three things:

| What | Where BarKit looks | Size |
|---|---|---|
| `whisper-server` and `whisper-cli` from `whisper-cpp` (speech to text) | `PATH`, `/opt/homebrew/bin`, `/usr/local/bin` | Homebrew |
| Whisper model: `ggml-large-v3-turbo.bin` (**Fast**, the default) or `ggml-large-v3.bin` (**Accurate**). BarKit downloads the chosen one from Hugging Face when it is missing | `~/.local/share/whisper-cpp/` (any other `ggml-*.bin` there also works) | 1.6 GB / 3.1 GB |
| [Silero VAD](https://github.com/snakers4/silero-vad) model `ggml-silero-v6.2.0.bin` (voice activity detection: cuts silence and pauses before Whisper, so a recording without speech types nothing) | `~/.local/share/whisper-cpp/vad/` | under 1 MB |

### Install (an AI agent can run these steps as is)

Every step is safe to run again: it skips what is already in place.

1. Install whisper.cpp. No `brew`? Install Homebrew first from https://brew.sh

   ```zsh
   brew list whisper-cpp >/dev/null 2>&1 || brew install whisper-cpp
   ```

2. Download the Whisper model (1.6 GB, a few minutes). BarKit also does this by itself when Dictation is on, and shows the progress in **Dictation → Model**:

   ```zsh
   test -s ~/.local/share/whisper-cpp/ggml-large-v3-turbo.bin || curl -fL --create-dirs \
     -o ~/.local/share/whisper-cpp/ggml-large-v3-turbo.bin \
     https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo.bin
   ```

3. Download the speech detection model:

   ```zsh
   test -s ~/.local/share/whisper-cpp/vad/ggml-silero-v6.2.0.bin || curl -fL --create-dirs \
     -o ~/.local/share/whisper-cpp/vad/ggml-silero-v6.2.0.bin \
     https://huggingface.co/ggml-org/whisper-vad/resolve/main/ggml-silero-v6.2.0.bin
   ```

4. Check the whole pipeline without a microphone. macOS `say` makes a test phrase:

   ```zsh
   t=$(mktemp -d) && say -o "$t/check.aiff" "Testing BarKit dictation" \
     && afconvert -f WAVE -d LEI16@16000 -c 1 "$t/check.aiff" "$t/check.wav" \
     && whisper-cli --vad --vad-model ~/.local/share/whisper-cpp/vad/ggml-silero-v6.2.0.bin \
          -m ~/.local/share/whisper-cpp/ggml-large-v3-turbo.bin -l en -nt -np -f "$t/check.wav" 2>/dev/null
   ```

   Expected output: ` Testing bar kit dictation.` (spelling may differ). Empty output or an error means a step above failed.

5. Build and install BarKit: `./Scripts/install.sh`

### Steps only a person can do

An agent can't click through these macOS dialogs. Ask the user to:

1. Create a signing certificate once (no Apple ID needed). It keeps the permissions below across rebuilds:
   1. Open Keychain Access. In the menu bar, choose **Keychain Access → Certificate Assistant → Create a Certificate…**
   2. Keep the suggested Name (the account name), keep Identity Type **Self Signed Root**, set Certificate Type **Code Signing**.
   3. Click **Create**, then **Continue**, then **Done**.
   4. Rebuild: `./Scripts/install.sh`
2. Open the BarKit menu and turn on **Dictation (F5)**.
3. Allow microphone access in the dialog.
4. Turn BarKit on in **System Settings → Privacy & Security → Accessibility**. BarKit needs it to type the text. Without it, BarKit copies the text to the clipboard instead.

To check the certificate from a terminal: `security find-identity -p codesigning` lists it (the `CSSMERR_TP_NOT_TRUSTED` note is expected and harmless). `Scripts/build.sh` signs with the certificate named after the account (`$USER`) and prints a warning when it is missing. Set `BARKIT_SIGN_IDENTITY` to use another name. Without the certificate the build is signed ad-hoc, its signature changes on every build, and macOS resets both permissions.

### Notes

- By default (**Dictation → Language → Detect from Speech**) Whisper detects the language from the speech (`-l auto`), whatever the keyboard layout, in one pass. It always goes with the Ukrainian prompt: Whisper often hears Ukrainian as Russian, and the prompt keeps the text Ukrainian, while English and Russian speech stay English and Russian. Short phrases often come out in the wrong language: about half of the live "Привіт, як справи" tries were heard as Russian ("Прави так справжі"). **Language** shows the language Whisper detected last. `whisper-server` runs with `-nlp`: the probabilities of all languages cost 0.7 s per recording.
- With **From Keyboard Layout**, the layout at the first press of the dictation key sets the language: a Ukrainian layout gives Ukrainian (`-l uk`), a Russian layout gives Russian (`-l ru`), any other layout gives English (`-l en`). Ukrainian speech with an English layout also comes out as English text: Whisper translates it, with rougher wording. `large-v3-turbo` ignores Whisper's `-tr` translate flag. Ukrainian and Russian use a prompt that keeps English technical terms; English goes without it. The prompt is a constant in `BarKit/DictationManager.swift`.
- **Ukrainian**, **English** or **Russian** fixes the language: no detection, so it is the fastest, and short phrases don't go to the wrong language. Speech in another language comes out garbled or translated: with Ukrainian, English speech gives "Чеки гид статус".
- **Dictation → Model**: **Fast** (large-v3-turbo) takes about 0.8 s for a short phrase and 1.9 GB of memory while a recording is in work. **Accurate** (large-v3) writes technical terms better ("git status" instead of "дзецтейтіс"), takes 1.1–1.3 s (2.3 s for a 12 s phrase) and 3.5 GB. The memory is used only from the key press until the text is typed: `whisper-server` stops after each recording. A missing model downloads in the background (`curl -C -` resumes a broken download); dictation goes on with the model already there until it is done.
- On Apple keyboards, F5 reaches apps only with `fn` or with **Use F1, F2, etc. keys as standard function keys** turned on. Right Option and Option-Space work without it. Right Option needs Accessibility permission.
- Dictation does nothing: open the BarKit menu. The problem shows next to **Dictation (F5)**. Logs: `/usr/bin/log show --last 10m --predicate 'subsystem == "com.barkit.app" AND category == "Dictation"'`

## Development

```
BarKit/            Swift sources, Info.plist, app icon
Scripts/
  build.sh         Compile a universal app with swiftc, signed with a local certificate or ad-hoc
  install.sh       Build and install to /Applications
  make-icon.sh     Regenerate BarKit.icns from AppIcon.svg
  render-menu-icons.swift   Render the menu SF Symbols used in this README
docs/menu-icons/   Menu icon images for this README
```

The app is built directly with `swiftc`, without an Xcode project build, and uses only system frameworks: AppKit, AVFoundation, Carbon, CoreAudio, CoreGraphics, IOKit and ServiceManagement. Dictation records with AVAudioEngine and runs the Homebrew `whisper-server` (through `curl` on a Unix socket). The Caps Lock layout switch runs the system `hidutil`.

**App icon.** The source is `BarKit/AppIcon.svg`. After editing it, run `./Scripts/make-icon.sh` to regenerate `BarKit.icns` and `AppIcon-source.png`.
