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
| 💻 | **Prevent System Sleep** | Keeps the Mac awake with the lid closed and no display, through `pmset disablesleep`. macOS applies it on battery too |
| 🗣️ | **[Dictation](docs/dictation.md)** | F5, right Option or Option-Space in any app: speech to text on this Mac with whisper.cpp (or with OpenAI, if you choose it), typed into the frontmost app |
| 🌐 | **[Caps Lock Layout Switch](docs/caps-lock.md)** | Caps Lock switches to the next keyboard layout on every press, with no delay and no missed presses |
| 🖱️ | **[Mouse](docs/menu.md#details)** | Pointer acceleration and speed, scrolling, and universal back and forward side buttons, set separately for each mouse |
| 🚀 | **Launch at Login** | Starts with your Mac via `SMAppService` |

BarKit never changes the default output device and never asks for screen-recording permission. It records audio and asks for microphone permission only when **Dictation** is on. It asks for accessibility permission only for **Dictation** and for the **Scrolling** and **Universal Back and Forward** settings of a mouse.

## Quick start

> **Requirements:** macOS 13 Ventura or newer and the Apple Command Line Tools (`xcode-select --install`). A full Xcode install is not needed.

```zsh
git clone https://github.com/gandriyko/barkit.git && cd barkit
./Scripts/install.sh
```

This builds BarKit, quits any running copy, installs it to `/Applications/BarKit.app` and launches it. Dictation also needs whisper.cpp and two models: see [Dictation setup](docs/dictation.md#setup).

If you use Dictation or the mouse features that need a permission, create a signing certificate first. Otherwise macOS resets the permissions on every rebuild: see [Signing](docs/development.md#signing).

## Documentation

| Page | Contents |
|---|---|
| [Menu](docs/menu.md) | Every menu item and what it does |
| [Dictation](docs/dictation.md) | Usage, setup, languages, models, troubleshooting |
| [Caps Lock layout switch](docs/caps-lock.md) | How the switch works and its two methods |
| [Development](docs/development.md) | Project layout, build and install options, signing, icons |
