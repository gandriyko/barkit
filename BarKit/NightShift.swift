import AppKit
import OSLog

struct NightShiftState: Equatable {
    /// Night Shift colors the screen now.
    let isOn: Bool
    /// 0 is the least warm color (6000 K), 1 the warmest (2700 K).
    let strength: Double

    /// The white point on the screen now, in kelvin.
    var temperature: Double { isOn ? NightShift.temperature(strength: strength) : NightShift.whiteTemperature }
}

/// Reads and changes Night Shift through the private CBBlueLightClient class of CoreBrightness.
/// It is the same setting as System Settings > Displays > Night Shift and needs no permission.
final class NightShift {
    /// Unadjusted white, Night Shift off.
    static let whiteTemperature = 6500.0
    static let warmestTemperature = 2700.0
    static let leastWarmTemperature = 6000.0

    static func temperature(strength: Double) -> Double {
        leastWarmTemperature - strength.clamped(to: 0 ... 1) * (leastWarmTemperature - warmestTemperature)
    }

    private typealias GetStatusFunction = @convention(c) (AnyObject, Selector, UnsafeMutableRawPointer) -> Bool
    private typealias GetFloatFunction = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<Float>) -> Bool
    private typealias SetBoolFunction = @convention(c) (AnyObject, Selector, Bool) -> Bool
    private typealias SetFloatFunction = @convention(c) (AnyObject, Selector, Float, Bool) -> Bool
    private typealias SetIntFunction = @convention(c) (AnyObject, Selector, Int32) -> Bool

    private let logger = Logger(subsystem: "com.barkit.app", category: "NightShift")
    private let client: NSObject?

    init() {
        _ = dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_NOW)
        let selectors = ["getBlueLightStatus:", "getStrength:", "setEnabled:", "setStrength:commit:", "setMode:"]
        if let type = NSClassFromString("CBBlueLightClient") as? NSObject.Type {
            let client = type.init()
            self.client = selectors.allSatisfy { client.responds(to: NSSelectorFromString($0)) } ? client : nil
        } else {
            client = nil
        }
        if client == nil {
            logger.error("Night Shift is not available: CBBlueLightClient is missing or changed")
        }
    }

    /// nil when this Mac has no Night Shift.
    func read() -> NightShiftState? {
        guard let client else { return nil }

        // StatusData: BOOL active, BOOL enabled (on now), BOOL sunSchedulePermitted, int mode, ...
        let status = UnsafeMutableRawPointer.allocate(byteCount: 64, alignment: 8)
        defer { status.deallocate() }
        status.initializeMemory(as: UInt8.self, repeating: 0, count: 64)
        let statusSelector = NSSelectorFromString("getBlueLightStatus:")
        let getStatus = unsafeBitCast(client.method(for: statusSelector), to: GetStatusFunction.self)
        guard getStatus(client, statusSelector, status) else { return nil }

        var strength: Float = 0
        let strengthSelector = NSSelectorFromString("getStrength:")
        let getStrength = unsafeBitCast(client.method(for: strengthSelector), to: GetFloatFunction.self)
        guard getStrength(client, strengthSelector, &strength), strength.isFinite else { return nil }

        return NightShiftState(
            isOn: status.load(fromByteOffset: 1, as: UInt8.self) != 0,
            strength: Double(strength).clamped(to: 0 ... 1)
        )
    }

    func setOn(_ isOn: Bool) {
        guard let client else { return }
        let selector = NSSelectorFromString("setEnabled:")
        let function = unsafeBitCast(client.method(for: selector), to: SetBoolFunction.self)
        if !function(client, selector, isOn) { logger.error("Failed to turn Night Shift \(isOn ? "on" : "off")") }
    }

    func setStrength(_ strength: Double, commit: Bool) {
        guard let client else { return }
        let selector = NSSelectorFromString("setStrength:commit:")
        let function = unsafeBitCast(client.method(for: selector), to: SetFloatFunction.self)
        if !function(client, selector, Float(strength.clamped(to: 0 ... 1)), commit) {
            logger.error("Failed to set Night Shift strength")
        }
    }

    /// Turns the macOS Night Shift schedule off, so that it does not fight the BarKit schedule.
    func turnOffSystemSchedule() {
        guard let client else { return }
        let selector = NSSelectorFromString("setMode:")
        let function = unsafeBitCast(client.method(for: selector), to: SetIntFunction.self)
        if !function(client, selector, 0) { logger.error("Failed to turn off the Night Shift schedule") }
    }

    /// Shows a white point: 6500 K and above turns Night Shift off. It always sends the on or off
    /// state again: after a wake corebrightnessd can turn Night Shift off while the status read
    /// here still says on, or the read can fail.
    func apply(temperature: Double, commit: Bool = true) {
        guard client != nil else { return }
        if temperature >= NightShift.whiteTemperature {
            setOn(false)
            return
        }
        let strength = (Self.leastWarmTemperature - temperature) / (Self.leastWarmTemperature - Self.warmestTemperature)
        setStrength(strength, commit: commit)
        setOn(true)
    }
}

/// The temperatures BarKit offers. Night Shift covers 2700...6000 K; 6500 K is Night Shift off.
enum ColorTemperature {
    static let steps: [Double] = [6500, 6000, 5500, 5000, 4500, 4000, 3500, 3000, 2700]

    static func nearestStep(to temperature: Double) -> Int {
        steps.indices.min { abs(steps[$0] - temperature) < abs(steps[$1] - temperature) } ?? 0
    }
}

/// One temperature by day and another after sunset, like f.lux. BarKit runs the schedule itself
/// because macOS Night Shift has only one temperature. Sunrise and sunset come from the time zone
/// location in /usr/share/zoneinfo/zone.tab, so no Location permission is needed.
final class DayNightSchedule {
    /// Minutes the color takes to change after sunset and after sunrise.
    static let fadeMinutes = 40.0
    /// Seconds between checks that the screen still shows the schedule's color.
    static let checkSeconds = 5.0
    /// Seconds the check waits after a slider preview, so it does not undo the drag.
    static let previewSeconds = 5.0

    var onChange: (() -> Void)?

    private let nightShift: NightShift
    private let defaults: UserDefaults
    private let logger = Logger(subsystem: "com.barkit.app", category: "NightShift")
    private var timer: Timer?
    private var lastApplied: Double?
    private var previewEnds = Date.distantPast
    private var wakeObservers: [NSObjectProtocol] = []
    private var wakeRetries: [DispatchWorkItem] = []

    init(nightShift: NightShift, defaults: UserDefaults = .standard) {
        self.nightShift = nightShift
        self.defaults = defaults
    }

    var isEnabled: Bool {
        get { defaults.bool(forKey: "dayNightEnabled") }
        set {
            defaults.set(newValue, forKey: "dayNightEnabled")
            if newValue {
                nightShift.turnOffSystemSchedule()
                start()
            } else {
                stop()
                nightShift.apply(temperature: NightShift.whiteTemperature)
            }
            onChange?()
        }
    }

    var dayTemperature: Double {
        get { defaults.object(forKey: "dayTemperature") as? Double ?? 6500 }
        set { defaults.set(newValue, forKey: "dayTemperature"); applyNow(force: true) }
    }

    var nightTemperature: Double {
        get { defaults.object(forKey: "nightTemperature") as? Double ?? 3500 }
        set { defaults.set(newValue, forKey: "nightTemperature"); applyNow(force: true) }
    }

    var location: TimeZoneLocation? { TimeZoneLocation.current }

    func sunTimes(on date: Date = Date()) -> SunTimes? {
        guard let location else { return nil }
        return SunTimes(date: date, latitude: location.latitude, longitude: location.longitude)
    }

    func start() {
        guard isEnabled, timer == nil else { return }
        let timer = Timer(timeInterval: Self.checkSeconds, repeats: true) { [weak self] _ in self?.applyNow(force: false) }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        // corebrightnessd resets Night Shift when the Mac or the screens wake and when a monitor
        // comes back, so the schedule sets the color again then.
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            wakeObservers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                self?.reapplyAfterWake(note.name.rawValue)
            })
        }
        wakeObservers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] note in self?.reapplyAfterWake(note.name.rawValue) })
        applyNow(force: true)
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        for observer in wakeObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            NotificationCenter.default.removeObserver(observer)
        }
        wakeObservers = []
        wakeRetries.forEach { $0.cancel() }
        wakeRetries = []
        lastApplied = nil
    }

    /// Sets the color now and again a few seconds later: corebrightnessd and the monitor can
    /// still be waking when the notification comes.
    private func reapplyAfterWake(_ reason: String) {
        logger.notice("Night Shift schedule: reapply after \(reason, privacy: .public)")
        wakeRetries.forEach { $0.cancel() }
        wakeRetries = [3.0, 10.0].map { delay in
            let item = DispatchWorkItem { [weak self] in self?.applyNow(force: true) }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
            return item
        }
        applyNow(force: true)
    }

    /// Shows a temperature while its slider is dragged. applyNow(force: true) returns to the schedule.
    func preview(_ temperature: Double) {
        previewEnds = Date().addingTimeInterval(Self.previewSeconds)
        nightShift.apply(temperature: temperature, commit: false)
    }

    /// The temperature the schedule wants now.
    func targetTemperature(at date: Date = Date()) -> Double {
        let day = dayTemperature
        let night = nightTemperature
        guard let sun = sunTimes(on: date) else { return day }
        switch sun.kind {
        case .alwaysDay: return day
        case .alwaysNight: return night
        case let .normal(sunrise, sunset):
            let fade = Self.fadeMinutes * 60
            if date < sunrise { return night }
            if date < sunrise.addingTimeInterval(fade) {
                return night + (day - night) * date.timeIntervalSince(sunrise) / fade
            }
            if date < sunset { return day }
            if date < sunset.addingTimeInterval(fade) {
                return day + (night - day) * date.timeIntervalSince(sunset) / fade
            }
            return night
        }
    }

    /// Without force, it sets the color only when the screen shows another one. A change made
    /// elsewhere (Control Center, System Settings, another app) does not stay: while Day & Night
    /// is on, BarKit owns Night Shift.
    func applyNow(force: Bool) {
        guard isEnabled else { return }
        if !force, Date() < previewEnds { return }
        let target = targetTemperature().rounded()
        let current = nightShift.read()
        if !force, let lastApplied, abs(lastApplied - target) < 1, let current, Self.shows(current, target) { return }
        lastApplied = target
        let before = current.map { $0.isOn ? "\(Int($0.temperature.rounded())) K" : "off" } ?? "unreadable"
        nightShift.apply(temperature: target)
        logger.notice("Night Shift schedule: \(Int(target)) K, was \(before, privacy: .public)")
        onChange?()
    }

    private static func shows(_ state: NightShiftState, _ temperature: Double) -> Bool {
        if temperature >= NightShift.whiteTemperature { return !state.isOn }
        return state.isOn && abs(state.temperature - temperature) < 20
    }
}

struct TimeZoneLocation {
    let identifier: String
    let latitude: Double
    let longitude: Double

    static var current: TimeZoneLocation? {
        let identifier = TimeZone.current.identifier
        guard let table = try? String(contentsOfFile: "/usr/share/zoneinfo/zone.tab", encoding: .utf8) else { return nil }
        let aliases = [identifier, identifier.replacingOccurrences(of: "Kiev", with: "Kyiv")]
        for line in table.split(separator: "\n") where !line.hasPrefix("#") {
            let fields = line.split(separator: "\t")
            guard fields.count >= 3, aliases.contains(String(fields[2])),
                  let (latitude, longitude) = parse(String(fields[1])) else { continue }
            return TimeZoneLocation(identifier: identifier, latitude: latitude, longitude: longitude)
        }
        return nil
    }

    /// ISO 6709: ±DDMM±DDDMM or ±DDMMSS±DDDMMSS.
    private static func parse(_ text: String) -> (Double, Double)? {
        guard let split = text.dropFirst().firstIndex(where: { $0 == "+" || $0 == "-" }) else { return nil }
        func degrees(_ part: Substring, degreeDigits: Int) -> Double? {
            let sign: Double = part.first == "-" ? -1 : 1
            let digits = Array(part.dropFirst())
            guard digits.count >= degreeDigits + 2,
                  let d = Double(String(digits[0 ..< degreeDigits])),
                  let m = Double(String(digits[degreeDigits ..< degreeDigits + 2])) else { return nil }
            let s = digits.count >= degreeDigits + 4 ? Double(String(digits[degreeDigits + 2 ..< degreeDigits + 4])) ?? 0 : 0
            return sign * (d + m / 60 + s / 3600)
        }
        guard let latitude = degrees(text[..<split], degreeDigits: 2),
              let longitude = degrees(text[split...], degreeDigits: 3) else { return nil }
        return (latitude, longitude)
    }
}

/// Sunrise and sunset for one local day (NOAA approximation, about a minute of error).
struct SunTimes {
    enum Kind {
        case normal(sunrise: Date, sunset: Date)
        case alwaysDay
        case alwaysNight
    }

    let kind: Kind

    init?(date: Date, latitude: Double, longitude: Double) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let startOfDay = calendar.startOfDay(for: date)
        guard let dayOfYear = calendar.ordinality(of: .day, in: .year, for: date) else { return nil }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        guard let utcMidnight = utc.date(from: parts) else { return nil }

        func event(rising: Bool) -> Date?? {
            let rad = Double.pi / 180
            let lngHour = longitude / 15
            let t = Double(dayOfYear) + ((rising ? 6 : 18) - lngHour) / 24
            let m = 0.9856 * t - 3.289
            var l = m + 1.916 * sin(m * rad) + 0.020 * sin(2 * m * rad) + 282.634
            l = l.truncatingRemainder(dividingBy: 360)
            if l < 0 { l += 360 }
            var ra = atan(0.91764 * tan(l * rad)) / rad
            ra = ra.truncatingRemainder(dividingBy: 360)
            if ra < 0 { ra += 360 }
            ra += (floor(l / 90) - floor(ra / 90)) * 90
            ra /= 15
            let sinDec = 0.39782 * sin(l * rad)
            let cosDec = cos(asin(sinDec))
            let cosH = (cos(90.833 * rad) - sinDec * sin(latitude * rad)) / (cosDec * cos(latitude * rad))
            if cosH > 1 || cosH < -1 { return .some(nil) }
            let h = (rising ? 360 - acos(cosH) / rad : acos(cosH) / rad) / 15
            var ut = (h + ra - 0.06571 * t - 6.622 - lngHour).truncatingRemainder(dividingBy: 24)
            if ut < 0 { ut += 24 }
            var result = utcMidnight.addingTimeInterval(ut * 3600)
            // Keep the event on the local day.
            if result < startOfDay { result.addTimeInterval(86400) }
            if result >= startOfDay.addingTimeInterval(86400) { result.addTimeInterval(-86400) }
            return .some(result)
        }

        guard let sunrise = event(rising: true), let sunset = event(rising: false) else { return nil }
        if let sunrise, let sunset {
            kind = .normal(sunrise: sunrise, sunset: sunset)
        } else {
            // Polar day or night: the sun is up at noon when the latitude and the declination agree.
            let declination = -23.44 * cos(2 * Double.pi / 365 * (Double(dayOfYear) + 10))
            kind = latitude * declination > 0 ? .alwaysDay : .alwaysNight
        }
    }
}
