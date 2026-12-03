import AppKit
import CoreAudio
import OSLog

final class StatusBarController: NSObject, NSMenuDelegate {
    private let audioManager: AudioManager
    private let displayManager: DisplayManager
    private let loginItemManager: LoginItemManager
    private let keepAwakeManager = KeepAwakeManager(settings: Settings())
    private let dictationManager = DictationManager(settings: Settings())
    private let layoutSwitcher = CapsLockLayoutSwitcher(settings: Settings())
    private let layoutItem = NSMenuItem(title: "Switch Layout with Caps Lock", action: #selector(toggleLayoutSwitch), keyEquivalent: "")
    private let dictationItem = NSMenuItem(title: "Dictation", action: #selector(toggleDictation), keyEquivalent: "")
    private let dictationOptionsItem = NSMenuItem(title: "Dictation Options", action: nil, keyEquivalent: "")
    private let dictationKeyItem = NSMenuItem(title: "Key", action: nil, keyEquivalent: "")
    private let dictationKeyItems = DictationManager.Key.allCases.map { key in
        let item = NSMenuItem(title: key.title, action: #selector(selectDictationKey), keyEquivalent: "")
        item.representedObject = key.rawValue
        return item
    }
    private let dictationLanguageItem = NSMenuItem(title: "Language", action: nil, keyEquivalent: "")
    private let dictationModelItem = NSMenuItem(title: "Model", action: nil, keyEquivalent: "")
    private let dictationModelItems = DictationManager.Model.allCases.map { model in
        let item = NSMenuItem(title: model.title, action: #selector(selectDictationModel), keyEquivalent: "")
        item.representedObject = model.rawValue
        return item
    }
    /// representedObject: DictationManager.languageMode. A nil mode is the separator.
    private let dictationLanguageItems = [
        ("From Keyboard Layout", "layout"), ("Detect from Speech", "auto"), ("", nil),
        ("Ukrainian", "uk"), ("English", "en"), ("Russian", "ru"),
    ].map { title, mode in
        guard let mode else { return NSMenuItem.separator() }
        let item = NSMenuItem(title: title, action: #selector(selectDictationLanguage), keyEquivalent: "")
        item.representedObject = mode
        return item
    }
    /// Shown under the dictation item, one for each missing permission.
    private let permissionItems = ["Microphone", "Accessibility"].map { name in
        let item = NSMenuItem(title: "Open \(name) Settings…", action: #selector(openPermissionSettings), keyEquivalent: "")
        item.representedObject = name
        item.indentationLevel = 1
        item.isHidden = true
        return item
    }
    private let statusItem: NSStatusItem
    private let logger = Logger(subsystem: "com.barkit.app", category: "StatusBar")
    private let menu = NSMenu()
    private let pinItem = NSMenuItem(title: "Pin Input", action: #selector(togglePin), keyEquivalent: "")
    private let deviceItem = NSMenuItem(title: "Input Device", action: nil, keyEquivalent: "")
    private let deviceMenu = NSMenu(title: "Input Device")
    private let microphoneVolumeItem = NSMenuItem(title: "Microphone Volume", action: nil, keyEquivalent: "")
    private let microphoneVolumeMenu = NSMenu(title: "Microphone Volume")
    private let outputVolumeItem = NSMenuItem(title: "Output Volume", action: nil, keyEquivalent: "")
    private let outputVolumeMenu = NSMenu(title: "Output Volume")
    private let brightnessItem = NSMenuItem(title: "Display Brightness", action: nil, keyEquivalent: "")
    private let brightnessMenu = NSMenu(title: "Display Brightness")
    private let keepAwakeItem = NSMenuItem(title: "Keep Mac Awake", action: nil, keyEquivalent: "")
    private let keepAwakeMenu = NSMenu(title: "Keep Mac Awake")
    private let keepAwakeOffItem = NSMenuItem(title: "Off", action: #selector(stopKeepingAwake), keyEquivalent: "")
    private let keepAwakeTimedItems = [
        ("30 Minutes", 30), ("1 Hour", 60), ("2 Hours", 120), ("3 Hours", 180), ("5 Hours", 300),
    ].map { title, minutes in
        let item = NSMenuItem(title: title, action: #selector(keepAwakeForDuration(_:)), keyEquivalent: "")
        item.tag = minutes * 60
        return item
    }
    private let keepAwakeUntilOffItem = NSMenuItem(title: "Until Turned Off", action: #selector(keepAwakeUntilTurnedOff), keyEquivalent: "")
    private let keepDisplayOnItem = NSMenuItem(title: "Keep Display On", action: #selector(toggleKeepDisplayOn), keyEquivalent: "")
    private let keepAwakeOnPowerItem = NSMenuItem(
        title: "Turn On When Connected to Power",
        action: #selector(toggleKeepAwakeOnPower),
        keyEquivalent: ""
    )
    private let launchAtLoginItem = NSMenuItem(
        title: "Launch at Login",
        action: #selector(toggleLaunchAtLogin),
        keyEquivalent: ""
    )

    private var state = AudioState(
        devices: [],
        defaultDeviceUID: nil,
        defaultOutputDevice: nil,
        pinEnabled: false,
        pinnedDeviceUID: nil,
        pinnedDeviceName: nil
    )
    private var displayState = DisplayState(displays: [])

    init(audioManager: AudioManager, displayManager: DisplayManager, loginItemManager: LoginItemManager) {
        self.audioManager = audioManager
        self.displayManager = displayManager
        self.loginItemManager = loginItemManager
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        configureMenu()
        if statusItem.button == nil {
            logger.error("Failed to create the BarKit status-bar button")
        } else {
            logger.notice("Created the BarKit status-bar button")
        }
        audioManager.onStateChange = { [weak self] state in
            self?.apply(state)
        }
        displayManager.onStateChange = { [weak self] state in
            self?.apply(state)
        }
        keepAwakeManager.onStateChange = { [weak self] in
            self?.updateKeepAwakeMenu()
            self?.updateStatusIcon()
        }
        dictationManager.onStateChange = { [weak self] in
            self?.updateDictationItem()
            self?.updateStatusIcon()
        }
        dictationManager.onLevels = { [weak self] in
            guard let self else { return }
            self.statusItem.button?.image = Self.levelsImage(self.dictationManager.levels)
        }
    }

    /// Bars, one for each recent loudness level, the newest on the right.
    private static func levelsImage(_ levels: [Float]) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            NSColor.black.setFill()
            for (index, level) in levels.enumerated() {
                let height = 2 + CGFloat(level) * 14
                let bar = NSRect(x: CGFloat(index) * 3 + 0.5, y: (rect.height - height) / 2, width: 2, height: height)
                NSBezierPath(roundedRect: bar, xRadius: 1, yRadius: 1).fill()
            }
            return true
        }
        // A template: white on a dark menu bar, black on a light one.
        image.isTemplate = true
        image.accessibilityDescription = "Dictation: recording"
        return image
    }

    /// The menu-bar icon: a letter B with a slanted cut. A square around it looked like the input source indicator.
    private static func logoImage() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            let letter = "B" as NSString
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 17, weight: .heavy)]
            let size = letter.size(withAttributes: attributes)
            letter.draw(at: NSPoint(x: (rect.width - size.width) / 2, y: (rect.height - size.height) / 2), withAttributes: attributes)
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            let slash = NSBezierPath()
            slash.lineWidth = 1.3
            slash.lineCapStyle = .round
            slash.move(to: NSPoint(x: 1, y: 5))
            slash.line(to: NSPoint(x: 17, y: 12))
            slash.stroke()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "BarKit"
        return image
    }

    private static func symbol(_ name: String, _ description: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: description)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .regular))
    }

    private func configureMenuIcons() {
        let icons: [(NSMenuItem, String)] = [
            (pinItem, "pin"),
            (deviceItem, "mic"),
            (microphoneVolumeItem, "waveform"),
            (outputVolumeItem, "speaker.wave.2"),
            (brightnessItem, "sun.max"),
            (keepAwakeItem, "cup.and.saucer"),
            (keepAwakeOffItem, "moon.zzz"),
            (keepAwakeUntilOffItem, "infinity"),
            (keepDisplayOnItem, "display"),
            (keepAwakeOnPowerItem, "powerplug"),
            (dictationItem, "waveform.and.mic"),
            (launchAtLoginItem, "power"),
        ] + keepAwakeTimedItems.map { ($0, "timer") }
        for (item, name) in icons {
            item.image = Self.symbol(name, item.title)
        }
    }

    private func configureMenu() {
        configureMenuIcons()

        pinItem.target = self
        menu.addItem(pinItem)

        deviceItem.submenu = deviceMenu
        menu.addItem(deviceItem)

        microphoneVolumeItem.submenu = microphoneVolumeMenu
        menu.addItem(microphoneVolumeItem)
        rebuildMicrophoneVolumeMenu()

        outputVolumeItem.submenu = outputVolumeMenu
        menu.addItem(outputVolumeItem)
        rebuildOutputVolumeMenu()

        brightnessItem.submenu = brightnessMenu
        menu.addItem(brightnessItem)
        rebuildBrightnessMenu()

        keepAwakeItem.submenu = keepAwakeMenu
        menu.addItem(keepAwakeItem)
        for item in [keepAwakeOffItem] + keepAwakeTimedItems + [keepAwakeUntilOffItem] {
            item.target = self
            keepAwakeMenu.addItem(item)
        }
        keepAwakeMenu.addItem(.separator())
        for item in [keepDisplayOnItem, keepAwakeOnPowerItem] {
            item.target = self
            keepAwakeMenu.addItem(item)
        }
        updateKeepAwakeMenu()

        dictationItem.target = self
        menu.addItem(dictationItem)
        dictationKeyItem.submenu = NSMenu(title: "Key")
        dictationKeyItem.image = Self.symbol("keyboard", "Key")
        for item in dictationKeyItems {
            item.target = self
            dictationKeyItem.submenu?.addItem(item)
        }
        dictationLanguageItem.submenu = NSMenu(title: "Language")
        dictationLanguageItem.image = Self.symbol("character.bubble", "Language")
        for item in dictationLanguageItems {
            item.target = self
            dictationLanguageItem.submenu?.addItem(item)
        }
        dictationOptionsItem.submenu = NSMenu(title: "Dictation Options")
        dictationOptionsItem.submenu?.addItem(dictationKeyItem)
        dictationOptionsItem.submenu?.addItem(dictationLanguageItem)
        dictationModelItem.submenu = NSMenu(title: "Model")
        dictationModelItem.image = Self.symbol("cpu", "Model")
        for item in dictationModelItems {
            item.target = self
            dictationModelItem.submenu?.addItem(item)
        }
        dictationOptionsItem.submenu?.addItem(dictationModelItem)
        dictationOptionsItem.indentationLevel = 1
        dictationOptionsItem.image = Self.symbol("slider.horizontal.3", "Dictation Options")
        menu.addItem(dictationOptionsItem)
        for item in permissionItems {
            item.target = self
            item.image = Self.symbol("gearshape", item.title)
            menu.addItem(item)
        }
        updateDictationItem()

        layoutItem.target = self
        menu.addItem(layoutItem)
        updateLayoutItem()

        menu.addItem(.separator())

        launchAtLoginItem.target = self
        menu.addItem(launchAtLoginItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit BarKit", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        quitItem.image = Self.symbol("rectangle.portrait.and.arrow.right", "Quit BarKit")
        menu.addItem(quitItem)

        menu.delegate = self
        statusItem.menu = menu
        updateStatusIcon()
        updateLaunchAtLoginItem()
    }

    private func apply(_ state: AudioState) {
        self.state = state
        pinItem.state = state.pinEnabled ? .on : .off
        updateStatusIcon()
        rebuildDeviceMenu(with: state.devices)
        rebuildMicrophoneVolumeMenu()
        rebuildOutputVolumeMenu()
    }

    private func apply(_ state: DisplayState) {
        displayState = state
        rebuildBrightnessMenu()
    }

    private func rebuildBrightnessMenu() {
        brightnessMenu.removeAllItems()

        if displayState.displays.isEmpty {
            let loadingItem = NSMenuItem(title: "Detecting Displays…", action: nil, keyEquivalent: "")
            loadingItem.isEnabled = false
            brightnessMenu.addItem(loadingItem)
            return
        }

        for (index, display) in displayState.displays.enumerated() {
            let item = NSMenuItem()
            item.view = makeBrightnessView(for: display)
            brightnessMenu.addItem(item)
            if index < displayState.displays.count - 1 {
                brightnessMenu.addItem(.separator())
            }
        }
    }

    private func rebuildMicrophoneVolumeMenu() {
        microphoneVolumeMenu.removeAllItems()

        guard let device = state.devices.first(where: { $0.uid == state.defaultDeviceUID }) else {
            addUnavailableMicrophoneVolumeItem("No Input Device")
            return
        }
        guard let volume = device.inputVolume else {
            addUnavailableMicrophoneVolumeItem("Volume control unavailable")
            return
        }

        let view = NSView(frame: NSRect(x: 0, y: 0, width: 270, height: 58))
        let label = NSTextField(labelWithString: device.name)
        label.frame = NSRect(x: 14, y: 34, width: 242, height: 18)
        label.lineBreakMode = .byTruncatingTail
        label.toolTip = device.name
        view.addSubview(label)

        let icon = NSImageView(frame: NSRect(x: 14, y: 8, width: 16, height: 16))
        icon.image = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: "Microphone volume")
        icon.contentTintColor = .secondaryLabelColor
        view.addSubview(icon)

        let slider = MicrophoneVolumeSlider(
            value: volume,
            minValue: 0,
            maxValue: 1,
            target: self,
            action: #selector(changeMicrophoneVolume(_:))
        )
        slider.deviceID = device.id
        slider.isContinuous = true
        slider.frame = NSRect(x: 38, y: 1, width: 218, height: 28)
        view.addSubview(slider)

        let item = NSMenuItem()
        item.view = view
        microphoneVolumeMenu.addItem(item)
    }

    private func addUnavailableMicrophoneVolumeItem(_ title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        microphoneVolumeMenu.addItem(item)
    }

    private func rebuildOutputVolumeMenu() {
        outputVolumeMenu.removeAllItems()

        guard let device = state.defaultOutputDevice else {
            addUnavailableOutputVolumeItem("No Output Device")
            return
        }
        guard let volume = device.volume else {
            addUnavailableOutputVolumeItem("Volume control unavailable")
            return
        }

        let view = NSView(frame: NSRect(x: 0, y: 0, width: 270, height: 58))
        let label = NSTextField(labelWithString: device.name)
        label.frame = NSRect(x: 14, y: 34, width: 242, height: 18)
        label.lineBreakMode = .byTruncatingTail
        label.toolTip = device.name
        view.addSubview(label)

        let icon = NSImageView(frame: NSRect(x: 14, y: 8, width: 16, height: 16))
        icon.image = NSImage(systemSymbolName: "speaker.wave.2.fill", accessibilityDescription: "Output volume")
        icon.contentTintColor = .secondaryLabelColor
        view.addSubview(icon)

        let slider = OutputVolumeSlider(
            value: volume,
            minValue: 0,
            maxValue: 1,
            target: self,
            action: #selector(changeOutputVolume(_:))
        )
        slider.deviceID = device.id
        slider.isContinuous = true
        slider.frame = NSRect(x: 38, y: 1, width: 218, height: 28)
        view.addSubview(slider)

        let item = NSMenuItem()
        item.view = view
        outputVolumeMenu.addItem(item)
    }

    private func addUnavailableOutputVolumeItem(_ title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        outputVolumeMenu.addItem(item)
    }

    private func makeBrightnessView(for display: DisplayDevice) -> NSView {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 270, height: display.isSupported ? 58 : 38))
        let label = NSTextField(labelWithString: display.name)
        label.frame = NSRect(x: 14, y: display.isSupported ? 34 : 11, width: 242, height: 18)
        label.lineBreakMode = .byTruncatingTail
        label.toolTip = display.name
        view.addSubview(label)

        guard display.isSupported, let brightness = display.brightness else {
            let unsupported = NSTextField(labelWithString: "Brightness control unavailable")
            unsupported.textColor = .secondaryLabelColor
            unsupported.font = .systemFont(ofSize: 11)
            unsupported.frame = NSRect(x: 14, y: -2, width: 242, height: 16)
            view.frame.size.height = 54
            label.frame.origin.y = 28
            view.addSubview(unsupported)
            return view
        }

        let icon = NSImageView(frame: NSRect(x: 14, y: 8, width: 16, height: 16))
        icon.image = NSImage(systemSymbolName: "sun.max.fill", accessibilityDescription: "Brightness")
        icon.contentTintColor = .secondaryLabelColor
        view.addSubview(icon)

        let slider = BrightnessSlider(value: brightness, minValue: 0, maxValue: 1, target: self, action: #selector(changeBrightness(_:)))
        slider.displayID = display.id
        slider.isContinuous = true
        slider.frame = NSRect(x: 38, y: 1, width: 218, height: 28)
        view.addSubview(slider)
        return view
    }

    private func rebuildDeviceMenu(with devices: [AudioDevice]) {
        deviceMenu.removeAllItems()

        if state.pinEnabled,
           let pinnedUID = state.pinnedDeviceUID,
           !devices.contains(where: { $0.uid == pinnedUID }) {
            let pinnedName = state.pinnedDeviceName ?? "Saved Input Device"
            let pinnedItem = NSMenuItem(
                title: "Pinned: \(pinnedName) — Unavailable",
                action: nil,
                keyEquivalent: ""
            )
            pinnedItem.isEnabled = false
            pinnedItem.image = Self.symbol("exclamationmark.triangle", "Unavailable")
            deviceMenu.addItem(pinnedItem)
            if !devices.isEmpty {
                deviceMenu.addItem(.separator())
            }
        }

        if devices.isEmpty {
            let unavailableItem = NSMenuItem(title: "No Input Devices", action: nil, keyEquivalent: "")
            unavailableItem.isEnabled = false
            deviceMenu.addItem(unavailableItem)
            return
        }

        for device in devices {
            let item = NSMenuItem(title: device.name, action: #selector(selectDevice(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = device.uid
            item.image = Self.symbol("mic", device.name)
            item.state = device.uid == state.defaultDeviceUID ? .on : .off
            deviceMenu.addItem(item)
        }
    }

    private func updateStatusIcon() {
        guard let button = statusItem.button else { return }
        // While dictating, the icon shows the phase: a plain mic while the microphone starts,
        // bars that follow the voice while recording, a waveform while transcribing.
        let dictationSymbol: String? = switch dictationManager.phase {
        case .idle: nil
        case .starting: "mic"
        case .recording: "" // drawn as level bars
        case .transcribing: "waveform"
        }
        if let dictationSymbol {
            button.image = dictationManager.phase == .recording
                ? Self.levelsImage(dictationManager.levels)
                : NSImage(systemSymbolName: dictationSymbol, accessibilityDescription: "Dictation")?
                    .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 14, weight: .regular))
            button.toolTip = dictationManager.phase == .transcribing
                ? "BarKit: Transcribing"
                : "BarKit: Recording, press \(dictationManager.key.title) to stop"
            return
        }
        let isAwake = keepAwakeManager.isActive
        let logo = Self.logoImage()
        let badge = NSImage(
            systemSymbolName: "exclamationmark.circle.fill",
            accessibilityDescription: "Keep Awake On"
        )?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9, weight: .bold))

        if isAwake, let badge {
            // Exclamation badge in the top-right corner, with a gap cut around it so it reads apart from the logo.
            let image = NSImage(size: NSSize(width: 22, height: 18), flipped: false) { rect in
                let logoSize = logo.size
                logo.draw(
                    in: NSRect(x: 0, y: (rect.height - logoSize.height) / 2, width: logoSize.width, height: logoSize.height),
                    from: .zero,
                    operation: .sourceOver,
                    fraction: 1
                )
                let badgeSize = badge.size
                let badgeRect = NSRect(
                    x: rect.width - badgeSize.width,
                    y: rect.height - badgeSize.height,
                    width: badgeSize.width,
                    height: badgeSize.height
                )
                NSGraphicsContext.current?.compositingOperation = .destinationOut
                NSBezierPath(ovalIn: badgeRect.insetBy(dx: -1.5, dy: -1.5)).fill()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
                badge.draw(in: badgeRect, from: .zero, operation: .sourceOver, fraction: 1)
                return true
            }
            image.isTemplate = true
            button.image = image
        } else {
            button.image = logo
        }
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyDown
        button.title = ""
        button.toolTip = "BarKit: Pin \(state.pinEnabled ? "On" : "Off")" + (isAwake ? ", Keep Awake On" : "")
    }

    @objc private func togglePin() {
        audioManager.setPinEnabled(!state.pinEnabled)
    }

    @objc private func selectDevice(_ sender: NSMenuItem) {
        guard let uid = sender.representedObject as? String else { return }
        audioManager.selectInputDevice(uid: uid)
    }

    func menuWillOpen(_ menu: NSMenu) {
        updateLaunchAtLoginItem()
        updateKeepAwakeMenu()
        updateDictationItem()
        updateLayoutItem()
        audioManager.refresh()
        displayManager.refresh()
    }

    private func updateKeepAwakeMenu() {
        let isActive = keepAwakeManager.isActive
        keepAwakeItem.state = isActive ? .on : .off
        keepAwakeOffItem.state = isActive ? .off : .on
        for item in keepAwakeTimedItems {
            item.state = isActive && keepAwakeManager.selectedDuration == TimeInterval(item.tag) ? .on : .off
        }
        keepAwakeUntilOffItem.state = isActive && keepAwakeManager.selectedDuration == nil ? .on : .off
        keepDisplayOnItem.state = keepAwakeManager.keepsDisplayAwake ? .on : .off
        keepAwakeOnPowerItem.state = keepAwakeManager.startsOnPower ? .on : .off

        if let endDate = keepAwakeManager.endDate {
            let minutesLeft = max(1, Int(ceil(endDate.timeIntervalSinceNow / 60)))
            keepAwakeItem.title = "Keep Mac Awake — \(minutesLeft) min left"
        } else {
            keepAwakeItem.title = "Keep Mac Awake"
        }
    }

    private func updateDictationItem() {
        dictationItem.state = dictationManager.isEnabled ? .on : .off
        // A missing permission outranks the last message: nothing works fully until it is granted.
        let missing = dictationManager.isEnabled ? dictationManager.missingPermissions : []
        let problem = missing.isEmpty ? dictationManager.message : "Allow " + missing.joined(separator: ", ")
        let title = "Dictation (\(dictationManager.key.title))"
        dictationItem.title = problem.map { "\(title) — \($0)" } ?? title
        for item in dictationKeyItems {
            item.state = item.representedObject as? String == dictationManager.key.rawValue ? .on : .off
        }
        for item in dictationLanguageItems {
            item.state = item.representedObject as? String == dictationManager.languageMode ? .on : .off
        }
        for item in dictationModelItems {
            guard let model = (item.representedObject as? String).flatMap(DictationManager.Model.init) else { continue }
            item.state = model == dictationManager.model ? .on : .off
            let progress = dictationManager.downloading == model ? dictationManager.downloadProgress : nil
            item.title = progress.map { "\(model.title) — downloading \(Int($0 * 100))%" } ?? model.title
        }
        // Shows when Detect from Speech picks the wrong language.
        // A code ("uk") from the keyboard layout, a word ("ukrainian") from Detect from Speech.
        let last = dictationManager.lastLanguage.map { Locale(identifier: "en").localizedString(forLanguageCode: $0) ?? $0.capitalized }
        dictationLanguageItem.title = last.map { "Language (last: \($0))" } ?? "Language"
        dictationItem.toolTip = missing.isEmpty ? nil : "System Settings → Privacy & Security → " + missing.joined(separator: ", ")
        dictationItem.image = missing.isEmpty
            ? Self.symbol("waveform.and.mic", "Dictation")
            : Self.symbol("exclamationmark.triangle.fill", "Permission missing")?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [.black, .systemYellow]))
        for item in permissionItems {
            item.isHidden = !missing.contains(item.representedObject as? String ?? "")
        }
    }

    private func updateLayoutItem() {
        // Accessibility may have come since the last try: try the event tap again.
        if layoutSwitcher.isBroken { layoutSwitcher.update() }
        let broken = layoutSwitcher.isBroken
        layoutItem.state = layoutSwitcher.isEnabled ? .on : .off
        layoutItem.title = broken ? "Switch Layout with Caps Lock — Allow Accessibility" : "Switch Layout with Caps Lock"
        layoutItem.toolTip = broken ? "System Settings → Privacy & Security → Accessibility" : nil
        layoutItem.image = broken
            ? Self.symbol("exclamationmark.triangle.fill", "Permission missing")?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [.black, .systemYellow]))
            : Self.symbol("globe", "Switch Layout with Caps Lock")
    }

    @objc private func toggleLayoutSwitch() {
        layoutSwitcher.isEnabled.toggle()
        updateLayoutItem()
    }

    @objc private func openPermissionSettings(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        dictationManager.openSettings(for: name)
    }

    @objc private func selectDictationKey(_ sender: NSMenuItem) {
        guard let key = (sender.representedObject as? String).flatMap(DictationManager.Key.init) else { return }
        dictationManager.key = key
        updateDictationItem()
    }

    @objc private func selectDictationModel(_ sender: NSMenuItem) {
        guard let model = (sender.representedObject as? String).flatMap(DictationManager.Model.init) else { return }
        dictationManager.model = model
        updateDictationItem()
    }

    @objc private func selectDictationLanguage(_ sender: NSMenuItem) {
        guard let mode = sender.representedObject as? String else { return }
        dictationManager.languageMode = mode
        updateDictationItem()
    }

    @objc private func toggleDictation() {
        dictationManager.isEnabled.toggle()
        updateDictationItem()
    }

    @objc private func stopKeepingAwake() {
        keepAwakeManager.stop()
    }

    @objc private func keepAwakeForDuration(_ sender: NSMenuItem) {
        keepAwakeManager.start(duration: TimeInterval(sender.tag))
    }

    @objc private func keepAwakeUntilTurnedOff() {
        keepAwakeManager.start(duration: nil)
    }

    @objc private func toggleKeepDisplayOn() {
        keepAwakeManager.keepsDisplayAwake.toggle()
        updateKeepAwakeMenu()
    }

    @objc private func toggleKeepAwakeOnPower() {
        keepAwakeManager.startsOnPower.toggle()
        updateKeepAwakeMenu()
    }

    @objc private func changeBrightness(_ sender: BrightnessSlider) {
        displayManager.setBrightness(sender.doubleValue, for: sender.displayID)
    }

    @objc private func changeMicrophoneVolume(_ sender: MicrophoneVolumeSlider) {
        audioManager.setInputVolume(sender.doubleValue, for: sender.deviceID)
    }

    @objc private func changeOutputVolume(_ sender: OutputVolumeSlider) {
        audioManager.setOutputVolume(sender.doubleValue, for: sender.deviceID)
    }

    private func updateLaunchAtLoginItem() {
        switch loginItemManager.status {
        case .enabled:
            launchAtLoginItem.title = "Launch at Login"
            launchAtLoginItem.state = .on
            launchAtLoginItem.isEnabled = true
        case .disabled:
            launchAtLoginItem.title = "Launch at Login"
            launchAtLoginItem.state = .off
            launchAtLoginItem.isEnabled = true
        case .requiresApproval:
            launchAtLoginItem.title = "Launch at Login — Approval Required"
            launchAtLoginItem.state = .off
            launchAtLoginItem.isEnabled = true
        case .unavailable:
            launchAtLoginItem.title = "Launch at Login — Unavailable"
            launchAtLoginItem.state = .off
            launchAtLoginItem.isEnabled = false
        }
    }

    @objc private func toggleLaunchAtLogin() {
        let shouldEnable = loginItemManager.status != .enabled
        _ = loginItemManager.setEnabled(shouldEnable)
        updateLaunchAtLoginItem()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

private final class BrightnessSlider: NSSlider {
    var displayID: CGDirectDisplayID = 0
}

private final class MicrophoneVolumeSlider: NSSlider {
    var deviceID: AudioDeviceID = kAudioObjectUnknown
}

private final class OutputVolumeSlider: NSSlider {
    var deviceID: AudioDeviceID = kAudioObjectUnknown
}
