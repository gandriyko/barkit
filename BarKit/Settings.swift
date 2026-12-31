import Foundation

final class Settings {
    private enum Key {
        static let pinEnabled = "pinEnabled"
        static let pinnedDeviceUID = "pinnedDeviceUID"
        static let pinnedDeviceName = "pinnedDeviceName"
        static let keepDisplayAwake = "keepDisplayAwake"
        static let dictationEnabled = "dictationEnabled"
        static let dictationKey = "dictationKey"
        static let dictationDetectsLanguage = "dictationDetectsLanguage"
        static let dictationLanguage = "dictationLanguage"
        static let dictationModel = "dictationModel"
        static let dictationPreview = "dictationPreview"
        static let dictationOffWhenShared = "dictationOffWhenShared"
        static let dictationTranslator = "dictationTranslator"
        static let capsLockSwitchesLayout = "capsLockSwitchesLayout"
        static let mouseSettings = "mouseSettings"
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

    /// DictationManager.Model: a file name in ~/.local/share/whisper-cpp or "gpt-transcribe"; nil for the default.
    var dictationModel: String? {
        get { defaults.string(forKey: Key.dictationModel) }
        set { defaults.set(newValue, forKey: Key.dictationModel) }
    }

    /// Off by default.
    var dictationPreview: Bool {
        get { defaults.bool(forKey: Key.dictationPreview) }
        set { defaults.set(newValue, forKey: Key.dictationPreview) }
    }

    /// On by default.
    var dictationOffWhenShared: Bool {
        get { defaults.object(forKey: Key.dictationOffWhenShared) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.dictationOffWhenShared) }
    }

    /// "claude", or "" for no translation, the default.
    var dictationTranslator: String {
        get { defaults.string(forKey: Key.dictationTranslator) ?? "" }
        set { defaults.set(newValue, forKey: Key.dictationTranslator) }
    }

    var capsLockSwitchesLayout: Bool {
        get { defaults.bool(forKey: Key.capsLockSwitchesLayout) }
        set { defaults.set(newValue, forKey: Key.capsLockSwitchesLayout) }
    }

    /// By MouseManager's key of the mouse. A mouse without an entry has the macOS values.
    var mouseSettings: [String: MouseSettings] {
        get {
            defaults.data(forKey: Key.mouseSettings)
                .flatMap { try? JSONDecoder().decode([String: MouseSettings].self, from: $0) } ?? [:]
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: Key.mouseSettings) }
    }
}
