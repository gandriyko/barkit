import AppKit
import Carbon.HIToolbox
import OSLog

/// Caps Lock switches to the next keyboard layout, every time. macOS's own Caps Lock switch waits to tell a
/// tap from a hold and misses taps during fast typing. BarKit remaps Caps Lock to F18 with hidutil, so
/// the Caps Lock state never toggles, and catches F18 in an active event tap. It switches by pressing a
/// system input source shortcut: with "Automatically switch to a
/// document's input source" on, the focused text field doesn't record a TISSelectInputSource call from
/// another app, so a field such as Finder's rename field goes back to the old layout.
final class CapsLockLayoutSwitcher {
    /// HID usages: Caps Lock becomes F18, a key that Mac keyboards don't have.
    private static let capsLockUsage = 0x7_0000_0039
    private static let f18Usage = 0x7_0000_006D

    private let settings: Settings
    private let logger = Logger(subsystem: "com.barkit.app", category: "CapsLockLayout")
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    var isEnabled: Bool {
        get { settings.capsLockSwitchesLayout }
        set {
            settings.capsLockSwitchesLayout = newValue
            update()
        }
    }

    /// True when the switch is on but the event tap isn't there: Accessibility is missing.
    var isBroken: Bool { isEnabled && tap == nil }

    init(settings: Settings) {
        self.settings = settings
        update()
        // Caps Lock must work again after BarKit quits; the remap otherwise lasts until logout.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [weak self] _ in
            self?.removeTap()
        }
    }

    /// Creates the event tap again: also after Accessibility is granted. Caps Lock is remapped only while
    /// the tap is there, so it never turns into a dead key.
    func update() {
        removeTap()
        guard isEnabled else { return }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue | 1 << CGEventType.keyUp.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let switcher = Unmanaged<CapsLockLayoutSwitcher>.fromOpaque(context).takeUnretainedValue()
                return switcher.handle(type, event) ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            logger.error("Cannot create the Caps Lock event tap: Accessibility is missing")
            return
        }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        self.tap = tap
        runLoopSource = source
        remap(on: true)
    }

    private func removeTap() {
        guard let tap else { return }
        remap(on: false)
        CGEvent.tapEnable(tap: tap, enable: false)
        CFMachPortInvalidate(tap)
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
        self.tap = nil
        runLoopSource = nil
    }

    /// Returns true to drop the event: F18 (the remapped Caps Lock) never reaches the apps.
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        guard type == .keyDown || type == .keyUp,
              event.getIntegerValueField(.keyboardEventKeycode) == kVK_F18 else { return false }
        // A held key repeats: switch once per press.
        if type == .keyDown, event.getIntegerValueField(.keyboardEventAutorepeat) == 0 { selectNextLayout() }
        return true
    }

    /// ponytail: replaces the whole UserKeyMapping; merge with other mappings if someone sets their own.
    private func remap(on: Bool) {
        let mapping = on
            ? "[{\"HIDKeyboardModifierMappingSrc\":\(Self.capsLockUsage),\"HIDKeyboardModifierMappingDst\":\(Self.f18Usage)}]"
            : "[]"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hidutil")
        process.arguments = ["property", "--set", "{\"UserKeyMapping\":\(mapping)}"]
        process.standardOutput = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            logger.error("Cannot run hidutil: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func selectNextLayout() {
        let filter = [
            kTISPropertyInputSourceCategory: kTISCategoryKeyboardInputSource!,
            kTISPropertyInputSourceIsSelectCapable: true,
        ] as CFDictionary
        guard let sources = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource],
              !sources.isEmpty,
              let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return }
        // 60 is "Select the previous input source", the same as the next one only with two layouts.
        // 61 is "Select next source in Input menu".
        if pressSystemShortcut(sources.count == 2 ? "60" : "61") { return }
        let index = sources.firstIndex { Self.id($0) == Self.id(current) } ?? -1
        let next = sources[(index + 1) % sources.count]
        let status = TISSelectInputSource(next)
        if status != noErr { logger.error("Cannot select \(Self.id(next), privacy: .public): \(status)") }
    }

    /// Returns false when the shortcut is off in System Settings → Keyboard → Keyboard Shortcuts.
    private func pressSystemShortcut(_ id: String) -> Bool {
        let domain = "com.apple.symbolichotkeys" as CFString
        CFPreferencesAppSynchronize(domain)
        // The parameters are character, key code and modifiers.
        guard let hotKeys = CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, domain) as? [String: Any],
              let hotKey = hotKeys[id] as? [String: Any],
              hotKey["enabled"] as? Bool == true,
              let parameters = (hotKey["value"] as? [String: Any])?["parameters"] as? [Int],
              parameters.count == 3 else { return false }
        let code = CGKeyCode(parameters[1])
        let modifiers = [
            (CGEventFlags.maskControl, kVK_Control),
            (.maskAlternate, kVK_Option),
            (.maskShift, kVK_Shift),
            (.maskCommand, kVK_Command),
        ].filter { CGEventFlags(rawValue: UInt64(parameters[2])).contains($0.0) }
        let source = CGEventSource(stateID: .privateState)
        func post(_ key: CGKeyCode, down: Bool, _ flags: CGEventFlags) {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down) else { return }
            event.flags = flags
            event.post(tap: .cghidEventTap)
        }
        var flags: CGEventFlags = []
        for (flag, key) in modifiers {
            flags.insert(flag)
            post(CGKeyCode(key), down: true, flags)
        }
        post(code, down: true, flags)
        post(code, down: false, flags)
        // macOS may undo the switch when the modifiers go up together with the key.
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(30)) {
            for (flag, key) in modifiers.reversed() {
                flags.remove(flag)
                post(CGKeyCode(key), down: false, flags)
            }
        }
        return true
    }

    private static func id(_ source: TISInputSource) -> String {
        guard let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return "" }
        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    }

    deinit {
        removeTap()
    }
}
