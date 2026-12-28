# Menu

Click the <img src="menu-icons/barkit.png" width="18" alt=""> BarKit icon in the menu bar. A badge appears on it while Keep Awake is on. While dictating, it turns into a plain microphone while the microphone starts (about 0.3 s), bars that follow your voice and the Tink sound when you can speak, then a waveform while the speech is transcribed.

<img src="menu.png" width="305" alt="BarKit menu">

## Menu at a glance

| | Item | What it does |
|:-:|---|---|
| <img src="menu-icons/pin.png" width="18" alt=""> | **Pin Microphone** | Keeps the chosen microphone as the system default |
| | &nbsp;&nbsp;Enabled | Turns Pin Microphone on or off |
| <img src="menu-icons/mic.png" width="18" alt=""> | &nbsp;&nbsp;*microphones* | Choosing one makes it the default and turns on Pin Microphone |
| <img src="menu-icons/slider.horizontal.3.png" width="18" alt=""> | **Volume & Brightness** | All sliders in one submenu, each with its value in percent |
| <img src="menu-icons/mic.fill.png" width="18" alt=""> | &nbsp;&nbsp;*microphone* | Input level of the current microphone |
| <img src="menu-icons/speaker.wave.2.fill.png" width="18" alt=""> | &nbsp;&nbsp;*output device* | Volume of the current output device |
| <img src="menu-icons/sun.max.fill.png" width="18" alt=""> | &nbsp;&nbsp;*displays* | Brightness of each display |
| <img src="menu-icons/moon.png" width="18" alt=""> | **Night Shift** | One screen color by day and another after sunset, instead of f.lux. The title shows the temperature while Night Shift is on. See below |
| | &nbsp;&nbsp;Day & Night | Turns the BarKit schedule on or off. Off by default; moving a slider turns it on |
| <img src="menu-icons/sun.max.png" width="18" alt=""> | &nbsp;&nbsp;Daytime | Temperature from sunrise to sunset, with **Melanopic Light** below the slider. 6500 K by default |
| <img src="menu-icons/moon.png" width="18" alt=""> | &nbsp;&nbsp;After Sunset | Temperature from sunset to sunrise. 3500 K by default |
| <img src="menu-icons/sunset.png" width="18" alt=""> | &nbsp;&nbsp;Sunrise, Sunset | Today's times for your time zone |
| <img src="menu-icons/cup.and.saucer.png" width="18" alt=""> | **Keep Mac Awake** | Shows the time left while a timed session runs |
| | &nbsp;&nbsp;Enabled | On: stays awake until you turn it off or quit BarKit. Off: the Mac sleeps normally |
| <img src="menu-icons/timer.png" width="18" alt=""> | &nbsp;&nbsp;30 Minutes … 5 Hours | Stays awake for the chosen time |
| <img src="menu-icons/display.png" width="18" alt=""> | &nbsp;&nbsp;Keep Display On | Also stops the display from sleeping |
| <img src="menu-icons/laptopcomputer.png" width="18" alt=""> | &nbsp;&nbsp;Prevent System Sleep on AC | Keeps the Mac awake with the lid closed and no display. Asks for an administrator password. See the warning below |
| <img src="menu-icons/waveform.and.mic.png" width="18" alt=""> | **Dictation (F5)** | System-wide dictation; the title shows the chosen key. See [Dictation](dictation.md) |
| | &nbsp;&nbsp;Enabled | Turns Dictation on or off |
| <img src="menu-icons/gearshape.png" width="18" alt=""> | &nbsp;&nbsp;Open … Settings | Shown only while Microphone or Accessibility is not allowed |
| <img src="menu-icons/keyboard.png" width="18" alt=""> | &nbsp;&nbsp;Key | F5, Right Option or Option-Space |
| <img src="menu-icons/character.bubble.png" width="18" alt=""> | &nbsp;&nbsp;Language | From Keyboard Layout, Detect from Speech, or always Ukrainian, English or Russian |
| <img src="menu-icons/cpu.png" width="18" alt=""> | &nbsp;&nbsp;Model | Fast (large-v3-turbo) or Accurate (large-v3), which BarKit downloads when missing, or Cloud (OpenAI). **OpenAI API Key…** adds, replaces or removes the key |
| <img src="menu-icons/translate.png" width="18" alt=""> | &nbsp;&nbsp;Translate to English | Off or Claude Code: a dictation that starts with "Англійською" or "English" is typed in English. Off by default. See [Translation](dictation.md#translation-claude-code) |
| <img src="menu-icons/book.png" width="18" alt=""> | &nbsp;&nbsp;Edit Config… | Opens `dictation.conf`: your terms and replacements. See [Dictation config](dictation.md#dictation-config) |
| | &nbsp;&nbsp;Show Text While Speaking | Shows the recognized text in a panel at the bottom of the screen during a recording. Off by default; local models only |
| | &nbsp;&nbsp;Off During macOS Screen Sharing | While another Mac watches this one through macOS Screen Sharing (not other remote desktop apps), the dictation key does nothing here: the BarKit on that Mac dictates. On by default |
| <img src="menu-icons/globe.png" width="18" alt=""> | **Switch Layout with Caps Lock** | Caps Lock switches to the next keyboard layout. See [Caps Lock layout switch](caps-lock.md) |
| | &nbsp;&nbsp;Enabled | Turns the Caps Lock switch on or off |
| <img src="menu-icons/power.png" width="18" alt=""> | **Launch at Login** | Starts BarKit with your Mac |
| <img src="menu-icons/rectangle.portrait.and.arrow.right.png" width="18" alt=""> | **Quit BarKit** | <kbd>⌘</kbd> <kbd>Q</kbd> |

## Details

- **Pin Microphone** switches back to your device whenever macOS changes the default input. A disconnected device shows as <img src="menu-icons/exclamationmark.triangle.png" width="18" alt=""> *Unavailable* and is restored when it reconnects. Turn Pin Microphone off to let macOS choose the input again.
- Devices without an adjustable volume level show as unavailable.
- Brightness for external monitors uses DDC/CI. Support depends on the monitor, cable, adapter or dock.
- **Night Shift** uses the macOS Night Shift. It needs no permission.
  - The sliders stop at 6500 K (Night Shift off), 6000 K, then every 500 K down to 3000 K, and 2700 K. macOS limits Night Shift to 2700–6000 K.
  - While you drag a slider, the screen shows that color. When you let go, the screen returns to the schedule.
  - The color changes over 40 minutes after sunrise and after sunset.
  - BarKit computes sunrise and sunset for the main city of your time zone, from `/usr/share/zoneinfo/zone.tab`. Far from that city, the times can differ by tens of minutes.
  - **Day & Night** turns off the macOS Night Shift schedule. Turning **Day & Night** off turns Night Shift off.
  - The schedule works only while BarKit runs. A change in Control Center stays until the next change of the schedule.
  - Quit f.lux when you use Night Shift: both change the screen colors, and the effects add up.
- **Melanopic Light** shows how much the screen white stimulates the melanopsin cells of the eye, compared with unadjusted white. It is an estimate: BarKit compares two blackbody spectra at the same luminance with the CIE S 026 melanopic curve, the slider color and 6500 K. The value does not include brightness.
- **Launch at Login** works most reliably when BarKit runs from `/Applications`.
