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
        static let dictationPushToTalk = "dictationPushToTalk"
        static let capsLockSwitchesLayout = "capsLockSwitchesLayout"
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

    var dictationDetectsLanguage: Bool {
        // On by default: an unset key reads as true.
        get { defaults.object(forKey: Key.dictationDetectsLanguage) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.dictationDetectsLanguage) }
    }

    var dictationPushToTalk: Bool {
        get { defaults.bool(forKey: Key.dictationPushToTalk) }
        set { defaults.set(newValue, forKey: Key.dictationPushToTalk) }
    }

    var capsLockSwitchesLayout: Bool {
        get { defaults.bool(forKey: Key.capsLockSwitchesLayout) }
        set { defaults.set(newValue, forKey: Key.capsLockSwitchesLayout) }
    }
}
