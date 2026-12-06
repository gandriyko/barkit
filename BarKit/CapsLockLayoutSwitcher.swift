import AppKit
import Carbon.HIToolbox
import OSLog

/// Caps Lock switches to the next keyboard layout, every time. macOS's own Caps Lock switch waits to tell a
/// tap from a hold and misses taps during fast typing. BarKit remaps Caps Lock to F18 with hidutil, so
/// the Caps Lock state never toggles, and catches F18 as a Carbon hot key. An event tap gets no key events
/// while an app holds Secure Event Input (Chrome leaves it on after a password field); a hot key still
/// fires. It selects the next layout with TISSelectInputSource. It doesn't press the system input source
/// shortcuts: Control-Space is also autocomplete in editors and terminals.
final class CapsLockLayoutSwitcher {
    /// HID usages: Caps Lock becomes F18, a key that Mac keyboards don't have.
    private static let capsLockUsage = 0x7_0000_0039
    private static let f18Usage = 0x7_0000_006D

    private let settings: Settings
    static let hotKeyID = EventHotKeyID(signature: OSType(0x424B_434C), id: 1) // "BKCL"

    private let logger = Logger(subsystem: "com.barkit.app", category: "CapsLockLayout")
    private var hotKey: EventHotKeyRef?
    /// A held key repeats: switch once per press.
    private var isHeld = false

    var isEnabled: Bool {
        get { settings.capsLockSwitchesLayout }
        set {
            settings.capsLockSwitchesLayout = newValue
            update()
        }
    }

    /// True when the switch is on but can't work: another app took F18.
    var isBroken: Bool { isEnabled && hotKey == nil }

    init(settings: Settings) {
        self.settings = settings
        var specs = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        // Every hot key of the app comes to every handler: pass on the ones that aren't F18.
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context,
                  hotKeySignature(of: event) == CapsLockLayoutSwitcher.hotKeyID.signature else {
                return OSStatus(eventNotHandledErr)
            }
            let switcher = Unmanaged<CapsLockLayoutSwitcher>.fromOpaque(context).takeUnretainedValue()
            switcher.hotKeyEvent(pressed: GetEventKind(event) == UInt32(kEventHotKeyPressed))
            return noErr
        }, specs.count, &specs, Unmanaged.passUnretained(self).toOpaque(), nil)
        update()
        // Caps Lock must work again after BarKit quits; the remap otherwise lasts until logout.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [weak self] _ in
            self?.removeHotKey()
        }
    }

    /// Registers the F18 hot key again. Caps Lock is remapped only while the hot key is there, so it never
    /// turns into a dead key. The hot key takes F18: it never reaches the apps.
    func update() {
        removeHotKey()
        guard isEnabled else { return }
        let status = RegisterEventHotKey(UInt32(kVK_F18), 0, Self.hotKeyID, GetApplicationEventTarget(), 0, &hotKey)
        guard status == noErr, hotKey != nil else {
            logger.error("Cannot register the F18 hot key: \(status)")
            hotKey = nil
            return
        }
        remap(on: true)
    }

    private func removeHotKey() {
        guard let hotKey else { return }
        remap(on: false)
        UnregisterEventHotKey(hotKey)
        self.hotKey = nil
    }

    private func hotKeyEvent(pressed: Bool) {
        if pressed, !isHeld { selectNextLayout() }
        isHeld = pressed
    }

    /// ponytail: replaces the whole UserKeyMapping; merge with other mappings if someone sets their own.
    private func remap(on: Bool) {
        let mapping = on
            ? "[{\"HIDKeyboardModifierMappingSrc\":\(Self.capsLockUsage),\"HIDKeyboardModifierMappingDst\":\(Self.f18Usage)}]"
            : "[]"
        run("/usr/bin/hidutil", ["property", "--set", "{\"UserKeyMapping\":\(mapping)}"])
    }

    private func run(_ path: String, _ arguments: [String]) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            logger.error("Cannot run \(path, privacy: .public): \(error.localizedDescription, privacy: .public)")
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
        let index = sources.firstIndex { Self.id($0) == Self.id(current) } ?? -1
        let next = sources[(index + 1) % sources.count]
        let status = TISSelectInputSource(next)
        if status != noErr { logger.error("Cannot select \(Self.id(next), privacy: .public): \(status)") }
    }

    private static func id(_ source: TISInputSource) -> String {
        guard let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return "" }
        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    }

    deinit {
        removeHotKey()
    }
}

/// The signature a hot key was registered with, so each handler takes only its own hot key.
func hotKeySignature(of event: EventRef) -> OSType {
    var id = EventHotKeyID()
    GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                      nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
    return id.signature
}
