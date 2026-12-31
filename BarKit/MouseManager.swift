import AppKit
import IOKit.hid
import OSLog

/// What BarKit changes for one mouse. nil: the macOS value.
struct MouseSettings: Codable, Equatable {
    var disablesAcceleration: Bool?
    /// 0…40. With the acceleration disabled, macOS 14 and later uses it as the tracking speed.
    var acceleration: Double?
    /// 0…1, the same scale as in LinearMouse.
    var speed: Double?
    var universalBackForward = false
    /// nil: the wheel works as in macOS.
    private var scrolling: ScrollSettings?

    var scroll: ScrollSettings {
        get { scrolling ?? ScrollSettings() }
        set { scrolling = newValue == ScrollSettings() ? nil : newValue }
    }

    var needsTap: Bool { universalBackForward || scroll.isActive }
}

/// The wheel of one mouse, with the scales of LinearMouse. The defaults change nothing.
struct ScrollSettings: Codable, Equatable {
    enum Mode: String, Codable, CaseIterable {
        case system, accelerated, lines, pixels
    }

    var mode = Mode.system
    /// 0…10, multiplies the distance that macOS computed.
    var acceleration = 1.0
    /// 0…128, points added to every wheel event.
    var speed = 0.0
    /// 0…10 lines for each wheel event.
    var lines = 3.0
    /// 0…128 points for each wheel event.
    var pixels = 36.0
    var reversesVertical = false
    var reversesHorizontal = false

    var isActive: Bool { mode != .system || reversesVertical || reversesHorizontal }
}

/// Pointer acceleration, pointer speed, the wheel and the side buttons, set separately for each mouse, as in LinearMouse
/// (github.com/linearmouse/linearmouse, MIT). The pointer values are properties of the HID service of the mouse,
/// so macOS does the work and other mice and trackpads keep their own values. macOS forgets them when the mouse
/// disconnects: BarKit writes them again. BarKit doesn't touch a mouse without settings.
final class MouseManager {
    struct Mouse {
        let key: String
        let name: String
        /// The values in effect: the settings of the mouse, or the macOS values.
        let disablesAcceleration: Bool
        let acceleration: Double
        let speed: Double
        let universalBackForward: Bool
        let scroll: ScrollSettings
    }

    private enum Property {
        static let resolution = "HIDPointerResolution"
        static let accelerationType = "HIDPointerAccelerationType"
        static let mouseAcceleration = "HIDMouseAcceleration"
        /// macOS 14 and later. Missing before.
        static let linearScaling = "HIDUseLinearScalingMouseAcceleration"
    }

    private let settings: Settings
    private let logger = Logger(subsystem: "com.barkit.app", category: "Mouse")
    /// The public "simple" client can't read or write the resolution.
    private let client = IOHIDEventSystemClientCreate(kCFAllocatorDefault)?.takeRetainedValue()
    private var stored: [String: MouseSettings] {
        didSet { settings.mouseSettings = stored }
    }
    /// Registry IDs of the services that BarKit wrote to, to give them the macOS values back.
    private var changedServices: Set<UInt64> = []
    private var eventTap: MouseEventTap?

    init(settings: Settings) {
        self.settings = settings
        stored = settings.mouseSettings
        guard let client else {
            logger.error("Cannot create the HID event system client")
            return
        }
        IOHIDEventSystemClientSetMatching(client, [
            kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey: kHIDUsage_GD_Mouse,
        ] as CFDictionary)
        IOHIDEventSystemClientRegisterDeviceMatchingBlock(client, { [weak self] _, _, _ in
            self?.apply()
            // macOS sets its own values on a new mouse too.
            self?.applySoon()
        }, nil, nil)
        // A change of the tracking speed in System Settings overwrites the values of every mouse.
        for property in [Property.mouseAcceleration, Property.linearScaling] {
            IOHIDEventSystemClientRegisterPropertyChangedCallback(client, property as CFString, { target, _, _, _ in
                guard let target else { return }
                Unmanaged<MouseManager>.fromOpaque(target).takeUnretainedValue().applySoon()
            }, Unmanaged.passUnretained(self).toOpaque(), nil)
        }
        IOHIDEventSystemClientScheduleWithDispatchQueue(client, .main)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.applySoon()
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [weak self] _ in
            self?.restoreAll()
        }
        apply()
    }

    // MARK: Mice and their settings

    /// The connected mice, one entry for each model: a dongle can have several services.
    var mice: [Mouse] {
        var seen: Set<String> = []
        return services().compactMap { service in
            let key = Self.key(of: service)
            guard seen.insert(key).inserted else { return nil }
            let own = stored[key] ?? MouseSettings()
            return Mouse(
                key: key,
                name: Self.property("Product", of: service) as? String ?? "Mouse",
                disablesAcceleration: own.disablesAcceleration ?? (systemValue(Property.linearScaling) == 1),
                acceleration: own.acceleration ?? max(0, systemAcceleration(for: service)),
                speed: own.speed ?? Self.speed(fromResolution: Self.defaultResolution(of: service)),
                universalBackForward: own.universalBackForward,
                scroll: own.scroll
            )
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func change(_ key: String, _ body: (inout MouseSettings) -> Void) {
        var own = stored[key] ?? MouseSettings()
        body(&own)
        stored[key] = own == MouseSettings() ? nil : own
        apply()
    }

    func useSystemSettings(_ key: String) {
        stored[key] = nil
        apply()
    }

    /// True when a setting needs to change the events of a mouse, but BarKit isn't allowed to change events.
    var needsAccessibility: Bool { stored.values.contains(where: \.needsTap) && !AXIsProcessTrusted() }

    func askForAccessibility() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
    }

    /// Brings every mouse to its settings. Writes only the values that differ, so it is cheap to repeat.
    func apply() {
        var tapSettings: [UInt64: MouseSettings] = [:]
        for service in services() {
            let id = Self.registryID(of: service)
            if let own = stored[Self.key(of: service)] {
                if own.needsTap { tapSettings[id] = own }
                changedServices.insert(id)
                write(own, to: service)
            } else if changedServices.remove(id) != nil {
                write(MouseSettings(), to: service)
            }
        }
        // The tap exists only while a connected mouse needs it. Without the Accessibility permission macOS refuses it.
        if tapSettings.isEmpty || !AXIsProcessTrusted() {
            eventTap = nil
        } else {
            let needsScroll = tapSettings.values.contains { $0.scroll.isActive }
            if eventTap?.takesScroll != needsScroll { eventTap = MouseEventTap(takesScroll: needsScroll) }
            eventTap?.settings = tapSettings
        }
    }

    private func applySoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.apply() }
    }

    private func restoreAll() {
        for service in services() where changedServices.contains(Self.registryID(of: service)) {
            write(MouseSettings(), to: service)
        }
        changedServices = []
    }

    // MARK: HID properties

    private func services() -> [IOHIDServiceClient] {
        guard let client, let all = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] else { return [] }
        return all.filter {
            IOHIDServiceClientConformsTo($0, UInt32(kHIDPage_GenericDesktop), UInt32(kHIDUsage_GD_Mouse)) != 0
                // Trackpads say that they are mice.
                && Self.property(Property.accelerationType, of: $0) as? String != "HIDTrackpadAcceleration"
        }
    }

    private func write(_ own: MouseSettings, to service: IOHIDServiceClient) {
        let disabled = own.disablesAcceleration ?? (systemValue(Property.linearScaling) == 1)
        let hasLinearScaling = Self.property(Property.linearScaling, of: service) != nil
        if hasLinearScaling { set(Property.linearScaling, disabled ? 1 : 0, of: service) }

        let resolution = own.speed.map(Self.resolution) ?? Self.defaultResolution(of: service)
        let changed = set(Property.resolution, Self.fixed(resolution), of: service)

        // -1 turns the acceleration off before macOS 14.
        let acceleration = disabled && !hasLinearScaling ? -1 : own.acceleration ?? systemAcceleration(for: service)
        // A new resolution takes effect only after a write of the acceleration.
        set(Self.accelerationProperty(of: service), Self.fixed(acceleration), of: service, always: changed)
    }

    /// True if it wrote the value.
    @discardableResult
    private func set(_ name: String, _ value: Int, of service: IOHIDServiceClient, always: Bool = false) -> Bool {
        guard always || Self.property(name, of: service) as? Int != value else { return false }
        if !IOHIDServiceClientSetProperty(service, name as CFString, value as CFNumber) {
            logger.error("Cannot set \(name, privacy: .public) to \(value) for \(Self.key(of: service), privacy: .public)")
        }
        return true
    }

    private func systemValue(_ name: String) -> Int? {
        client.flatMap { IOHIDEventSystemClientCopyProperty($0, name as CFString) } as? Int
    }

    private func systemAcceleration(for service: IOHIDServiceClient) -> Double {
        systemValue(Self.accelerationProperty(of: service)).map { Double($0) / 65536 } ?? 0.6875
    }

    private static func property(_ name: String, of service: IOHIDServiceClient) -> Any? {
        IOHIDServiceClientCopyProperty(service, name as CFString)
    }

    private static func registryID(of service: IOHIDServiceClient) -> UInt64 {
        (IOHIDServiceClientGetRegistryID(service) as? NSNumber)?.uint64Value ?? 0
    }

    private static func accelerationProperty(of service: IOHIDServiceClient) -> String {
        property(Property.accelerationType, of: service) as? String ?? Property.mouseAcceleration
    }

    /// Vendor, product and name, with the serial number if the mouse has one. Some mice have the same IDs for
    /// the cable and for Bluetooth, with different names. Two mice of one model without serial numbers share settings.
    private static func key(of service: IOHIDServiceClient) -> String {
        let ids = ["VendorID", "ProductID"].map { String(property($0, of: service) as? Int ?? 0, radix: 16) }
        let names = ["Product", "SerialNumber"].compactMap { property($0, of: service) as? String }
        return (ids + names).joined(separator: ":")
    }

    /// The resolution that the driver published. The service property has the changed one, by BarKit or another app.
    private static func defaultResolution(of service: IOHIDServiceClient) -> Double {
        let entry = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(registryID(of: service)))
        guard entry != 0 else { return 400 }
        defer { IOObjectRelease(entry) }
        let value = IORegistryEntryCreateCFProperty(entry, Property.resolution as CFString, kCFAllocatorDefault, 0)
        guard let value = value?.takeRetainedValue() as? Int, value > 0 else { return 400 }
        return Double(value) / 65536
    }

    private static func fixed(_ value: Double) -> Int { Int(value * 65536) }

    /// The speed goes from resolution 1200 (0) to 40 (1); a lower resolution moves the pointer faster.
    static func resolution(fromSpeed speed: Double) -> Double {
        1 / (1 / 1200 + speed * (1 / 40 - 1 / 1200))
    }

    static func speed(fromResolution resolution: Double) -> Double {
        ((1 / resolution - 1 / 1200) / (1 / 40 - 1 / 1200)).clamped(to: 0 ... 1)
    }
}

/// Changes the side buttons and the wheel of the mice in `settings` before the apps get the events. It has its
/// own thread: macOS holds the events back until the tap answers, and the main thread can be busy.
final class MouseEventTap {
    private static let logger = Logger(subsystem: "com.barkit.app", category: "Mouse")
    private static let runLoop: CFRunLoop = {
        let ready = DispatchSemaphore(value: 0)
        var runLoop: CFRunLoop!
        let thread = Thread {
            runLoop = CFRunLoopGetCurrent()
            RunLoop.current.add(NSMachPort(), forMode: .common) // A run loop without a source returns at once.
            ready.signal()
            while true { CFRunLoopRun() }
        }
        thread.name = "BarKit mouse events"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        return runLoop
    }()

    /// What the callback uses. The callback keeps it alive, so the tap can go away while an event is in it.
    private final class Context {
        let lock = NSLock()
        /// By registry ID of the HID service, which is the sender ID of an event.
        var settings: [UInt64: MouseSettings] = [:]
        var port: CFMachPort?
        /// Side buttons whose press became a swipe: their release must not reach the app either. Tap thread only.
        var swallowedButtons: Set<Int64> = []
    }

    let takesScroll: Bool
    private let context = Context()
    private let port: CFMachPort
    private let source: CFRunLoopSource

    var settings: [UInt64: MouseSettings] {
        get { context.lock.withLock { context.settings } }
        set { context.lock.withLock { context.settings = newValue } }
    }

    init?(takesScroll: Bool) {
        self.takesScroll = takesScroll
        var types: [CGEventType] = [.otherMouseDown, .otherMouseUp]
        if takesScroll { types.append(.scrollWheel) }
        let retained = Unmanaged.passRetained(context)
        guard let port = CGEvent.tapCreate(
            tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: types.reduce(0) { $0 | 1 << CGEventMask($1.rawValue) },
            callback: { _, type, event, info in
                guard let info else { return Unmanaged.passUnretained(event) }
                let context = Unmanaged<Context>.fromOpaque(info).takeUnretainedValue()
                return MouseEventTap.keeps(event, type, context) ? Unmanaged.passUnretained(event) : nil
            }, userInfo: retained.toOpaque()
        ), let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
            retained.release()
            Self.logger.error("Cannot create the event tap for the mouse")
            return nil
        }
        self.port = port
        self.source = source
        context.port = port
        CFRunLoopAddSource(Self.runLoop, source, .commonModes)
        CFRunLoopWakeUp(Self.runLoop)
    }

    deinit {
        let port = port, source = source, context = context, runLoop = Self.runLoop
        CGEvent.tapEnable(tap: port, enable: false)
        // On the tap thread, so no callback is running when the context goes away.
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue) {
            CFRunLoopRemoveSource(runLoop, source, .commonModes)
            CFMachPortInvalidate(port)
            context.lock.withLock { context.port = nil }
            Unmanaged.passUnretained(context).release()
        }
        CFRunLoopWakeUp(runLoop)
    }

    /// False if the event must not reach the app.
    private static func keeps(_ event: CGEvent, _ type: CGEventType, _ context: Context) -> Bool {
        let button = event.getIntegerValueField(.mouseEventButtonNumber)
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            context.lock.withLock {
                if let port = context.port { CGEvent.tapEnable(tap: port, enable: true) }
            }
            return true
        case .otherMouseUp:
            return context.swallowedButtons.remove(button) == nil
        case .otherMouseDown:
            context.swallowedButtons.remove(button)
            let pid = pid_t(event.getIntegerValueField(.eventTargetUnixProcessID))
            guard button == 3 || button == 4, settings(for: event, context)?.universalBackForward == true,
                  let app = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier, swipes(app) else { return true }
            context.swallowedButtons.insert(button)
            postSwipe(back: button == 3)
            return false
        case .scrollWheel:
            guard let scroll = settings(for: event, context)?.scroll, scroll.isActive else { return true }
            return change(event, scroll)
        default:
            return true
        }
    }

    /// The settings of the mouse that sent the event. nil for a trackpad or for an event from software.
    private static func settings(for event: CGEvent, _ context: Context) -> MouseSettings? {
        guard let hidEvent = CGEventCopyIOHIDEvent(event)?.takeRetainedValue() else { return nil }
        let sender = IOHIDEventGetSenderID(hidEvent)
        return context.lock.withLock { context.settings[sender] }
    }

    // MARK: Wheel

    /// The fields of one axis of a scroll event. macOS keeps the distance in lines, in fixed-point lines, in
    /// points and in the HID event under it, and apps read different ones.
    private struct Axis {
        let lines, fixed, points: CGEventField
        let hid: UInt32

        static let vertical = Axis(lines: .scrollWheelEventDeltaAxis1, fixed: .scrollWheelEventFixedPtDeltaAxis1,
                                   points: .scrollWheelEventPointDeltaAxis1, hid: 6 << 16 | 1)
        static let horizontal = Axis(lines: .scrollWheelEventDeltaAxis2, fixed: .scrollWheelEventFixedPtDeltaAxis2,
                                     points: .scrollWheelEventPointDeltaAxis2, hid: 6 << 16)

        func direction(_ event: CGEvent) -> Double {
            let value = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
                ? event.getDoubleValueField(points) : Double(event.getIntegerValueField(lines))
            return value == 0 ? 0 : value > 0 ? 1 : -1
        }

        /// A write of the lines changes the other fields too: read all of them first and write the lines first.
        func scale(_ event: CGEvent, by factor: Double) {
            let newLines = Double(event.getIntegerValueField(lines)) * factor
            let newFixed = event.getDoubleValueField(fixed) * factor
            let newPoints = event.getDoubleValueField(points) * factor
            // A short distance is still one line, not zero.
            let whole = newLines == 0 ? 0 : max(1, abs(newLines).rounded()) * (newLines > 0 ? 1 : -1)
            event.setIntegerValueField(lines, value: Int64(whole))
            event.setDoubleValueField(fixed, value: newFixed)
            event.setDoubleValueField(points, value: newPoints)
            if let hidEvent = CGEventCopyIOHIDEvent(event)?.takeRetainedValue() {
                IOHIDEventSetFloatValue(hidEvent, hid, IOHIDEventGetFloatValue(hidEvent, hid) * factor)
            }
        }
    }

    /// The same math as in LinearMouse. The mode changes only the vertical axis. False if the event must not reach the app.
    static func change(_ event: CGEvent, _ scroll: ScrollSettings) -> Bool {
        if scroll.reversesVertical { Axis.vertical.scale(event, by: -1) }
        if scroll.reversesHorizontal { Axis.horizontal.scale(event, by: -1) }

        let axis = Axis.vertical
        let direction = axis.direction(event)
        guard direction != 0 else { return true }
        switch scroll.mode {
        case .system:
            return true
        case .accelerated:
            if scroll.acceleration != 1 { axis.scale(event, by: scroll.acceleration) }
            if scroll.speed != 0 {
                let points = event.getDoubleValueField(axis.points) + direction * scroll.speed
                event.setIntegerValueField(axis.lines, value: Int64(direction * max(1, (abs(points) / 10).rounded(.down))))
                event.setDoubleValueField(axis.points, value: points)
                event.setDoubleValueField(axis.fixed, value: points / 10)
            }
            return true
        case .lines, .pixels:
            // The inertia of a Magic Mouse has no steps to count.
            guard event.getIntegerValueField(.scrollWheelEventMomentumPhase) == 0 else { return false }
            if scroll.mode == .lines {
                event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 0)
                event.setIntegerValueField(axis.lines, value: Int64(direction * scroll.lines))
                event.setIntegerValueField(Axis.horizontal.lines, value: 0)
            } else {
                event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                for (axis, points) in [(axis, direction * scroll.pixels), (Axis.horizontal, 0)] {
                    event.setDoubleValueField(axis.points, value: points)
                    event.setDoubleValueField(axis.fixed, value: points)
                }
            }
            return true
        }
    }

    // MARK: Universal back and forward

    /// Apps that go back and forward on a swipe but ignore the side buttons. The list is from LinearMouse.
    /// Other apps, such as Chrome, get the buttons as they are.
    private static func swipes(_ bundleID: String) -> Bool {
        bundleID.hasPrefix("com.apple.") || bundleID.hasPrefix("com.binarynights.ForkLift")
            || ["org.mozilla.firefox", "com.operasoftware.Opera"].contains(bundleID)
    }

    /// The navigation swipe of a trackpad: a "began" and an "ended" gesture event. The field numbers are
    /// private; WebKit has them in CoreGraphicsTestSPI.h.
    private static func postSwipe(back: Bool) {
        for (phase, direction) in [(1, back ? 4 : 8), (4, 0)] {
            guard let event = CGEvent(source: nil), let type = CGEventType(rawValue: UInt32(NSEvent.EventType.gesture.rawValue)) else { return }
            event.type = type
            for (field, value) in [(110, 16), (132, phase), (115, direction)] { // HID type (navigation swipe), phase, direction
                event.setIntegerValueField(CGEventField(rawValue: UInt32(field))!, value: Int64(value))
            }
            event.post(tap: .cgSessionEventTap)
        }
    }
}
