import Foundation

final class Settings {
    private enum Key {
        static let pinEnabled = "pinEnabled"
        static let pinnedDeviceUID = "pinnedDeviceUID"
        static let pinnedDeviceName = "pinnedDeviceName"
        static let keepDisplayAwake = "keepDisplayAwake"
        static let keepAwakeOnPower = "keepAwakeOnPower"
        static let dictationEnabled = "dictationEnabled"
        static let dictationKey = "dictationKey"
        static let dictationDetectsLanguage = "dictationDetectsLanguage"
        static let dictationLanguage = "dictationLanguage"
        static let dictationModel = "dictationModel"
        static let capsLockSwitchesLayout = "capsLockSwitchesLayout"
        static let capsLockUsesShortcut = "capsLockUsesShortcut"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var pinEnabled: Bool {
        get { defaults.bool(forKey: Key.pinEnabled) }
        set { defaults.set(newValue, forKey: Key.pinEnabled) }
    }

    var pinnedDeviceUID: String? {
        get { defaults.string(forKey: Key.pinnedDeviceUID) }
        set { defaults.set(newValue, forKey: Key.pinnedDeviceUID) }
    }

    var pinnedDeviceName: String? {
        get { defaults.string(forKey: Key.pinnedDeviceName) }
        set { defaults.set(newValue, forKey: Key.pinnedDeviceName) }
    }

    var keepDisplayAwake: Bool {
        get { defaults.bool(forKey: Key.keepDisplayAwake) }
        set { defaults.set(newValue, forKey: Key.keepDisplayAwake) }
    }

    var keepAwakeOnPower: Bool {
        get { defaults.bool(forKey: Key.keepAwakeOnPower) }
        set { defaults.set(newValue, forKey: Key.keepAwakeOnPower) }
    }

    var dictationEnabled: Bool {
        get { defaults.bool(forKey: Key.dictationEnabled) }
        set { defaults.set(newValue, forKey: Key.dictationEnabled) }
    }

    var dictationKey: String? {
        get { defaults.string(forKey: Key.dictationKey) }
        set { defaults.set(newValue, forKey: Key.dictationKey) }
    }

    /// "layout", "auto", "uk", "en" or "ru". Unset: the older on/off key, on (Detect from Speech) by default.
    var dictationLanguage: String {
        get {
            defaults.string(forKey: Key.dictationLanguage)
                ?? (defaults.object(forKey: Key.dictationDetectsLanguage) as? Bool ?? true ? "auto" : "layout")
        }
        set { defaults.set(newValue, forKey: Key.dictationLanguage) }
    }

    /// The Whisper model file name in ~/.local/share/whisper-cpp; nil for the default.
    var dictationModel: String? {
        get { defaults.string(forKey: Key.dictationModel) }
        set { defaults.set(newValue, forKey: Key.dictationModel) }
    }

    var capsLockSwitchesLayout: Bool {
        get { defaults.bool(forKey: Key.capsLockSwitchesLayout) }
        set { defaults.set(newValue, forKey: Key.capsLockSwitchesLayout) }
    }

    /// Off (the default): Caps Lock selects the layout directly. On: it presses the input source shortcut.
    var capsLockUsesShortcut: Bool {
        get { defaults.bool(forKey: Key.capsLockUsesShortcut) }
        set { defaults.set(newValue, forKey: Key.capsLockUsesShortcut) }
    }
}
