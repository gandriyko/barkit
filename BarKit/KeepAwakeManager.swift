import Foundation
import IOKit.ps

final class KeepAwakeManager {
    private let settings: Settings
    private var activity: NSObjectProtocol?
    private var expirationTimer: Timer?

    private(set) var endDate: Date?
    private(set) var selectedDuration: TimeInterval?
    var onStateChange: (() -> Void)?

    var isActive: Bool { activity != nil }

    var keepsDisplayAwake: Bool {
        get { settings.keepDisplayAwake }
        set {
            settings.keepDisplayAwake = newValue
            restartActivity()
        }
    }

    init(settings: Settings) {
        self.settings = settings
    }

    /// A nil duration keeps the Mac awake until the user turns this off or BarKit quits.
    func start(duration: TimeInterval?) {
        stop()

        activity = beginActivity()
        selectedDuration = duration

        if let duration {
            endDate = Date().addingTimeInterval(duration)
            let timer = Timer(timeInterval: duration, repeats: false) { [weak self] _ in
                self?.stop()
            }
            expirationTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }

        onStateChange?()
    }

    func stop() {
        expirationTimer?.invalidate()
        expirationTimer = nil
        endDate = nil
        selectedDuration = nil

        guard let activity else { return }
        ProcessInfo.processInfo.endActivity(activity)
        self.activity = nil
        onStateChange?()
    }

    private func beginActivity() -> NSObjectProtocol {
        ProcessInfo.processInfo.beginActivity(
            options: settings.keepDisplayAwake ? [.idleSystemSleepDisabled, .idleDisplaySleepDisabled] : .idleSystemSleepDisabled,
            reason: "BarKit Keep Mac Awake"
        )
    }

    /// Swaps the running activity for one with the current display setting, keeping the timer as is.
    private func restartActivity() {
        guard let oldActivity = activity else { return }
        activity = beginActivity()
        ProcessInfo.processInfo.endActivity(oldActivity)
    }

    static var isOnPower: Bool {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        return IOPSGetProvidingPowerSourceType(info).takeUnretainedValue() as String == kIOPSACPowerValue
    }

    deinit {
        expirationTimer?.invalidate()
        if let activity {
            ProcessInfo.processInfo.endActivity(activity)
        }
    }
}
