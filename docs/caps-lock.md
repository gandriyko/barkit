# Caps Lock layout switch

macOS's own Caps Lock and 🌐 switching waits to tell a tap from a hold and misses presses during fast typing. BarKit remaps Caps Lock to F18 with `hidutil` and selects the next layout directly.

- With **Automatically switch to a document's input source** on, some text fields, such as Finder's rename field, don't record a direct switch and go back to the old layout. For this case, choose **Switch Layout with Caps Lock → Switch Method → With Input Source Shortcut**.
- With that method, BarKit presses a system shortcut: **Select the previous input source** with two layouts, **Select next source in Input menu** with more. BarKit turns both on in **System Settings → Keyboard → Keyboard Shortcuts → Input Sources** (by default <kbd>⌃</kbd> <kbd>Space</kbd> and <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>Space</kbd>, your own combinations are kept) and leaves them on. If a shortcut is off, BarKit selects the layout directly.
- Caps Lock no longer turns on capital letters; use Shift.
- BarKit removes the remap when you turn the switch off or quit BarKit.
- It cycles through the layouts in **System Settings → Keyboard → Input Sources**.
- It needs Accessibility permission. Without it, the item shows a yellow warning icon.
- Logs: `/usr/bin/log show --last 10m --predicate 'subsystem == "com.barkit.app" AND category == "CapsLockLayout"'`
