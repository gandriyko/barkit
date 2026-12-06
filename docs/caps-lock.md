# Caps Lock layout switch

macOS's own Caps Lock and 🌐 switching waits to tell a tap from a hold and misses presses during fast typing. BarKit remaps Caps Lock to F18 with `hidutil` and selects the next layout directly.

- BarKit doesn't use the system input source shortcuts, so <kbd>⌃</kbd> <kbd>Space</kbd> stays free for autocomplete.
- With **Automatically switch to a document's input source** on, some text fields, such as Finder's rename field, don't record the switch and go back to the old layout. Turn that setting off in **System Settings → Keyboard → Input Sources**.
- Caps Lock no longer turns on capital letters; use Shift.
- BarKit removes the remap when you turn the switch off or quit BarKit.
- It cycles through the layouts in **System Settings → Keyboard → Input Sources**.
- If another app took F18 as a hot key, the item shows a yellow warning icon.
- Logs: `/usr/bin/log show --last 10m --predicate 'subsystem == "com.barkit.app" AND category == "CapsLockLayout"'`
