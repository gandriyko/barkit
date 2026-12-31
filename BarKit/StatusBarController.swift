import AppKit
import CoreAudio
import OSLog

final class StatusBarController: NSObject, NSMenuDelegate {
    private let audioManager: AudioManager
    private let displayManager: DisplayManager
    private let loginItemManager: LoginItemManager
    private let keepAwakeManager = KeepAwakeManager(settings: Settings())
    private let nightShift = NightShift()
    private lazy var dayNight = DayNightSchedule(nightShift: nightShift)
    private let nightShiftItem = NSMenuItem(title: "Night Shift", action: nil, keyEquivalent: "")
    private let nightShiftMenu = NSMenu(title: "Night Shift")
    private var nightShiftState: NightShiftState?
    private let systemSleepManager = SystemSleepManager()
    private let dictationManager = DictationManager(settings: Settings())
    private let layoutSwitcher = CapsLockLayoutSwitcher(settings: Settings())
    private let layoutItem = NSMenuItem(title: "Switch Layout with Caps Lock", action: nil, keyEquivalent: "")
    private let layoutEnabledItem = NSMenuItem(title: "Enabled", action: #selector(toggleLayoutSwitch), keyEquivalent: "")
    private let mouseManager = MouseManager(settings: Settings())
    private let mouseItem = NSMenuItem(title: "Mouse", action: nil, keyEquivalent: "")
    private let mouseMenu = NSMenu(title: "Mouse")
    private let dictationPreview = DictationPreview()
    private let dictationItem = NSMenuItem(title: "Dictation", action: nil, keyEquivalent: "")
    private let dictationEnabledItem = NSMenuItem(title: "Enabled", action: #selector(toggleDictation), keyEquivalent: "")
    private let dictationPreviewItem = NSMenuItem(title: "Show Text While Speaking", action: #selector(toggleDictationPreview), keyEquivalent: "")
    private let dictationSharedItem = NSMenuItem(title: "Off During macOS Screen Sharing", action: #selector(toggleDictationShared), keyEquivalent: "")
    private let dictationTranslateItem = NSMenuItem(title: "Translate to English", action: nil, keyEquivalent: "")
    private let dictationTranslateItems = [("Off", ""), ("Claude Code", "claude")].map { title, translator in
        let item = NSMenuItem(title: title, action: #selector(selectDictationTranslator), keyEquivalent: "")
        item.representedObject = translator
        return item
    }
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
    private let openAIKeyItem = NSMenuItem(title: "OpenAI API Key…", action: #selector(editOpenAIKey), keyEquivalent: "")
    private let vocabularyItem = NSMenuItem(title: "Edit Config…", action: #selector(editVocabulary), keyEquivalent: "")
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
    /// Shown under Enabled in the Dictation submenu, one for each missing permission.
    private let permissionItems = ["Microphone", "Accessibility"].map { name in
        let item = NSMenuItem(title: "Open \(name) Settings…", action: #selector(openPermissionSettings), keyEquivalent: "")
        item.representedObject = name
        item.isHidden = true
        return item
    }
    private let statusItem: NSStatusItem
    private let logger = Logger(subsystem: "com.barkit.app", category: "StatusBar")
    private let menu = NSMenu()
    private let pinItem = NSMenuItem(title: "Pin Microphone", action: nil, keyEquivalent: "")
    private let pinEnabledItem = NSMenuItem(title: "Enabled", action: #selector(togglePin), keyEquivalent: "")
    /// Enabled, then the input devices: choosing one also turns Pin Microphone on.
    private let deviceMenu = NSMenu(title: "Pin Microphone")
    private let levelsItem = NSMenuItem(title: "Volume & Brightness", action: nil, keyEquivalent: "")
    /// Microphone volume, output volume, then a brightness slider for each display.
    private let levelsMenu = NSMenu(title: "Volume & Brightness")
    private let keepAwakeItem = NSMenuItem(title: "Keep Mac Awake", action: nil, keyEquivalent: "")
    private let keepAwakeMenu = NSMenu(title: "Keep Mac Awake")
    /// On: awake until turned off. A timed item below sets a duration instead.
    private let keepAwakeEnabledItem = NSMenuItem(title: "Enabled", action: #selector(toggleKeepAwake), keyEquivalent: "")
    private let keepAwakeTimedItems = [
        ("30 Minutes", 30), ("1 Hour", 60), ("2 Hours", 120), ("3 Hours", 180), ("5 Hours", 300),
    ].map { title, minutes in
        let item = NSMenuItem(title: title, action: #selector(keepAwakeForDuration(_:)), keyEquivalent: "")
        item.tag = minutes * 60
        return item
    }
    private let keepDisplayOnItem = NSMenuItem(title: "Keep Display On", action: #selector(toggleKeepDisplayOn), keyEquivalent: "")
    /// The pmset disablesleep setting, separate from the Keep Awake session above it.
    private let preventSleepItem = NSMenuItem(
        title: "Prevent System Sleep on AC",
        action: #selector(togglePreventSleep),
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
        systemSleepManager.onStateChange = { [weak self] in self?.updatePreventSleepItem() }
        systemSleepManager.onError = { message in
            let alert = NSAlert()
            alert.messageText = "Cannot change Prevent System Sleep"
            alert.informativeText = message
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
        systemSleepManager.refresh()
        dictationManager.onStateChange = { [weak self] in
            self?.updateDictationItem()
            self?.updateStatusIcon()
        }
        dictationManager.onPreview = { [weak self] in self?.dictationPreview.show($0) }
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
            (levelsItem, "slider.horizontal.3"),
            (nightShiftItem, "moon"),
            (keepAwakeItem, "cup.and.saucer"),
            (keepDisplayOnItem, "display"),
            (preventSleepItem, "laptopcomputer"),
            (dictationItem, "waveform.and.mic"),
            (launchAtLoginItem, "power"),
        ] + keepAwakeTimedItems.map { ($0, "timer") }
        for (item, name) in icons {
            item.image = Self.symbol(name, item.title)
        }
    }

    private func configureMenu() {
        configureMenuIcons()

        pinEnabledItem.target = self
        pinItem.submenu = deviceMenu
        menu.addItem(pinItem)

        levelsItem.submenu = levelsMenu
        menu.addItem(levelsItem)
        rebuildLevelsMenu()

        nightShiftItem.submenu = nightShiftMenu
        nightShiftMenu.autoenablesItems = false
        menu.addItem(nightShiftItem)
        dayNight.onChange = { [weak self] in self?.updateNightShiftTitle() }
        dayNight.start()
        updateNightShiftMenu()

        keepAwakeItem.submenu = keepAwakeMenu
        menu.addItem(keepAwakeItem)
        keepAwakeEnabledItem.target = self
        keepAwakeMenu.addItem(keepAwakeEnabledItem)
        keepAwakeMenu.addItem(.separator())
        for item in keepAwakeTimedItems {
            item.target = self
            keepAwakeMenu.addItem(item)
        }
        keepAwakeMenu.addItem(.separator())
        keepDisplayOnItem.target = self
        keepAwakeMenu.addItem(keepDisplayOnItem)
        keepAwakeMenu.addItem(.separator())
        // Without this, AppKit enables every item that has an action.
        keepAwakeMenu.autoenablesItems = false
        preventSleepItem.target = self
        preventSleepItem.toolTip = "Keeps the Mac awake with the lid closed and no display. "
            + "macOS applies this on battery too, and it stays on after BarKit quits. Needs an administrator password"
        keepAwakeMenu.addItem(preventSleepItem)
        updateKeepAwakeMenu()
        updatePreventSleepItem()

        let dictationMenu = NSMenu(title: "Dictation")
        dictationItem.submenu = dictationMenu
        menu.addItem(dictationItem)
        dictationEnabledItem.target = self
        dictationMenu.addItem(dictationEnabledItem)
        for item in permissionItems {
            item.target = self
            item.image = Self.symbol("gearshape", item.title)
            dictationMenu.addItem(item)
        }
        dictationMenu.addItem(.separator())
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
        dictationMenu.addItem(dictationKeyItem)
        dictationMenu.addItem(dictationLanguageItem)
        dictationModelItem.submenu = NSMenu(title: "Model")
        dictationModelItem.image = Self.symbol("cpu", "Model")
        for item in dictationModelItems {
            item.target = self
            dictationModelItem.submenu?.addItem(item)
        }
        dictationModelItem.submenu?.addItem(.separator())
        openAIKeyItem.target = self
        dictationModelItem.submenu?.addItem(openAIKeyItem)
        dictationMenu.addItem(dictationModelItem)
        dictationTranslateItem.submenu = NSMenu(title: "Translate to English")
        dictationTranslateItem.image = Self.symbol("translate", "Translate to English")
        dictationTranslateItem.toolTip = "Start a dictation with “Англійською”: BarKit types the rest in English"
        for item in dictationTranslateItems {
            item.target = self
            dictationTranslateItem.submenu?.addItem(item)
        }
        dictationTranslateItems[1].toolTip = "The text goes to Anthropic through Claude Code (claude -p), which must be installed and logged in"
        dictationMenu.addItem(dictationTranslateItem)
        vocabularyItem.target = self
        vocabularyItem.image = Self.symbol("book", "Dictation config")
        vocabularyItem.toolTip = "dictation.conf: terms and replacements. Read at the start of each recording"
        dictationMenu.addItem(vocabularyItem)
        dictationMenu.addItem(.separator())
        dictationPreviewItem.target = self
        dictationMenu.addItem(dictationPreviewItem)
        dictationSharedItem.target = self
        dictationSharedItem.toolTip = "While another Mac watches this one through macOS Screen Sharing, its own BarKit dictates. Other remote apps don't count"
        dictationMenu.addItem(dictationSharedItem)
        updateDictationItem()

        let layoutMenu = NSMenu(title: "Switch Layout with Caps Lock")
        layoutItem.submenu = layoutMenu
        menu.addItem(layoutItem)
        layoutEnabledItem.target = self
        layoutMenu.addItem(layoutEnabledItem)
        updateLayoutItem()

        mouseItem.submenu = mouseMenu
        menu.addItem(mouseItem)
        updateMouseMenu()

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
        pinEnabledItem.state = pinItem.state
        updateStatusIcon()
        rebuildDeviceMenu(with: state.devices)
        rebuildLevelsMenu()
    }

    private func apply(_ state: DisplayState) {
        displayState = state
        rebuildLevelsMenu()
    }

    private func rebuildLevelsMenu() {
        levelsMenu.removeAllItems()
        addMicrophoneVolumeItem()
        levelsMenu.addItem(.separator())
        addOutputVolumeItem()
        levelsMenu.addItem(.separator())
        addBrightnessItems()
    }


    private func addUnavailableLevelsItem(_ title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        levelsMenu.addItem(item)
    }

    private func addBrightnessItems() {
        if displayState.displays.isEmpty {
            addUnavailableLevelsItem("Detecting Displays…")
            return
        }

        for (index, display) in displayState.displays.enumerated() {
            if index > 0 { levelsMenu.addItem(.separator()) }
            let item = NSMenuItem()
            item.view = makeBrightnessView(for: display)
            levelsMenu.addItem(item)
        }
    }

    private func addMicrophoneVolumeItem() {
        guard let device = state.devices.first(where: { $0.uid == state.defaultDeviceUID }) else {
            addUnavailableLevelsItem("No Input Device")
            return
        }
        guard let volume = device.inputVolume else {
            addUnavailableLevelsItem("Microphone volume control unavailable")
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
        slider.place(in: view)

        let item = NSMenuItem()
        item.view = view
        levelsMenu.addItem(item)
    }

    private func addOutputVolumeItem() {
        guard let device = state.defaultOutputDevice else {
            addUnavailableLevelsItem("No Output Device")
            return
        }
        guard let volume = device.volume else {
            addUnavailableLevelsItem("Output volume control unavailable")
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
        slider.place(in: view)

        let item = NSMenuItem()
        item.view = view
        levelsMenu.addItem(item)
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
        slider.place(in: view)
        return view
    }

    private func rebuildDeviceMenu(with devices: [AudioDevice]) {
        deviceMenu.removeAllItems()
        deviceMenu.addItem(pinEnabledItem)
        deviceMenu.addItem(.separator())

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
        updateNightShiftMenu()
        updateKeepAwakeMenu()
        updatePreventSleepItem()
        systemSleepManager.refresh()
        updateDictationItem()
        updateLayoutItem()
        mouseManager.apply()
        updateMouseMenu()
        audioManager.refresh()
        displayManager.refresh()
    }

    private func updateKeepAwakeMenu() {
        let isActive = keepAwakeManager.isActive
        keepAwakeEnabledItem.state = isActive ? .on : .off
        updateKeepAwakeCheckmark()
        for item in keepAwakeTimedItems {
            item.state = isActive && keepAwakeManager.selectedDuration == TimeInterval(item.tag) ? .on : .off
        }
        keepDisplayOnItem.state = keepAwakeManager.keepsDisplayAwake ? .on : .off

        if let endDate = keepAwakeManager.endDate {
            let minutesLeft = max(1, Int(ceil(endDate.timeIntervalSinceNow / 60)))
            keepAwakeItem.title = "Keep Mac Awake — \(minutesLeft) min left"
        } else {
            keepAwakeItem.title = "Keep Mac Awake"
        }
    }

    /// Keep Display On doesn't count: it does nothing until Keep Mac Awake is on.
    private func updateKeepAwakeCheckmark() {
        let isOn = keepAwakeManager.isActive || systemSleepManager.isSleepDisabled == true
        keepAwakeItem.state = isOn ? .on : .off
    }

    private func updatePreventSleepItem() {
        let isOn = systemSleepManager.isSleepDisabled
        preventSleepItem.state = isOn == true ? .on : .off
        updateKeepAwakeCheckmark()
        preventSleepItem.isEnabled = isOn != nil && !systemSleepManager.isChanging
        if isOn == true, !KeepAwakeManager.isOnPower {
            preventSleepItem.title = "Prevent System Sleep on AC — Active on Battery"
        } else {
            preventSleepItem.title = "Prevent System Sleep on AC"
        }
    }

    private func updateDictationItem() {
        dictationItem.state = dictationManager.isEnabled ? .on : .off
        dictationEnabledItem.state = dictationItem.state
        dictationPreviewItem.state = dictationManager.showsPreview ? .on : .off
        dictationPreviewItem.toolTip = dictationManager.model == .cloud ? "Works only with the local models" : nil
        dictationSharedItem.state = dictationManager.offWhenShared ? .on : .off
        for item in dictationTranslateItems {
            item.state = item.representedObject as? String == dictationManager.translator ? .on : .off
        }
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
        // F18 may be free since the last try: register again.
        if layoutSwitcher.isBroken { layoutSwitcher.update() }
        let broken = layoutSwitcher.isBroken
        layoutItem.state = layoutSwitcher.isEnabled ? .on : .off
        layoutEnabledItem.state = layoutItem.state
        layoutItem.title = broken ? "Switch Layout with Caps Lock — F18 Is Taken" : "Switch Layout with Caps Lock"
        layoutItem.toolTip = broken ? "Another app uses F18 as a hot key" : nil
        layoutItem.image = broken
            ? Self.symbol("exclamationmark.triangle.fill", "F18 is taken")?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [.black, .systemYellow]))
            : Self.symbol("globe", "Switch Layout with Caps Lock")
    }

    @objc private func toggleLayoutSwitch() {
        layoutSwitcher.isEnabled.toggle()
        updateLayoutItem()
    }

    // MARK: Mouse

    /// A section for each connected mouse.
    private func updateMouseMenu() {
        let needsAccessibility = mouseManager.needsAccessibility
        mouseItem.title = needsAccessibility ? "Mouse — Allow Accessibility" : "Mouse"
        mouseItem.image = needsAccessibility
            ? Self.symbol("exclamationmark.triangle.fill", "Permission missing")?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [.black, .systemYellow]))
            : Self.symbol("computermouse", "Mouse")

        mouseMenu.removeAllItems()
        if needsAccessibility {
            let item = NSMenuItem(title: "Open Accessibility Settings…", action: #selector(openPermissionSettings), keyEquivalent: "")
            item.target = self
            item.representedObject = "Accessibility"
            item.image = Self.symbol("gearshape", item.title)
            mouseMenu.addItem(item)
            mouseMenu.addItem(.separator())
        }
        let mice = mouseManager.mice
        let hasCheckmark = mice.contains { $0.disablesAcceleration || $0.scroll.isActive || $0.universalBackForward }
        mouseItem.state = hasCheckmark ? .on : .off
        if mice.isEmpty {
            mouseMenu.addItem(NSMenuItem(title: "No Mouse Connected", action: nil, keyEquivalent: ""))
        }
        for (index, mouse) in mice.enumerated() {
            if index > 0 { mouseMenu.addItem(.separator()) }
            let nameItem = NSMenuItem(title: mouse.name, action: nil, keyEquivalent: "")
            nameItem.image = Self.symbol("computermouse", mouse.name)
            mouseMenu.addItem(nameItem)

            let disableItem = addMouseItem("Disable Pointer Acceleration", #selector(toggleMouseAcceleration), mouse)
            disableItem.state = mouse.disablesAcceleration ? .on : .off
            if mouse.disablesAcceleration {
                addMouseSlider("Tracking Speed", icon: "hare", mouse, mouse.acceleration, maximum: 40) { $0.acceleration = $1 }
            } else {
                addMouseSlider("Pointer Acceleration", icon: "hare", mouse, mouse.acceleration, maximum: 40) { $0.acceleration = $1 }
                addMouseSlider("Pointer Speed", icon: "cursorarrow.motionlines", mouse, mouse.speed, maximum: 1, decimals: 2) { $0.speed = $1 }
            }

            addScrollItem(for: mouse)

            let backItem = addMouseItem("Universal Back and Forward", #selector(toggleMouseBackForward), mouse)
            backItem.state = mouse.universalBackForward ? .on : .off
            backItem.toolTip = "The side buttons send a swipe to apps that ignore them, such as Safari and Finder"
            addMouseItem("Use System Settings", #selector(resetMouse), mouse).toolTip = "Forgets the settings of this mouse"
        }
    }

    @discardableResult
    private func addMouseItem(_ title: String, _ action: Selector, _ mouse: MouseManager.Mouse) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = mouse.key
        mouseMenu.addItem(item)
        return item
    }

    /// The Scrolling submenu: a mode, its sliders and the direction. Off means that all of it is as in macOS.
    private func addScrollItem(for mouse: MouseManager.Mouse) {
        let scroll = mouse.scroll
        let scrollMenu = NSMenu(title: "Scrolling")
        let scrollItem = NSMenuItem(title: "Scrolling", action: nil, keyEquivalent: "")
        scrollItem.submenu = scrollMenu
        scrollItem.state = scroll.isActive ? .on : .off
        mouseMenu.addItem(scrollItem)

        let titles: [ScrollSettings.Mode: String] = [
            .system: "System Default", .accelerated: "Accelerated", .lines: "By Lines", .pixels: "By Pixels",
        ]
        for mode in ScrollSettings.Mode.allCases {
            addScrollChange(titles[mode] ?? "", isOn: scroll.mode == mode, to: scrollMenu, mouse) { $0.mode = mode }
        }
        switch scroll.mode {
        case .system: break
        case .accelerated:
            scrollMenu.addItem(.separator())
            addMouseSlider("Scrolling Acceleration", icon: "hare", mouse, scroll.acceleration, maximum: 10, to: scrollMenu) { $0.scroll.acceleration = $1 }
            addMouseSlider("Scrolling Speed", icon: "arrow.up.and.down", mouse, scroll.speed, maximum: 128, to: scrollMenu) { $0.scroll.speed = $1 }
        case .lines:
            scrollMenu.addItem(.separator())
            addMouseSlider("Lines", icon: "arrow.up.and.down", mouse, scroll.lines, maximum: 10, decimals: 0, to: scrollMenu) { $0.scroll.lines = $1 }
        case .pixels:
            scrollMenu.addItem(.separator())
            addMouseSlider("Pixels", icon: "arrow.up.and.down", mouse, scroll.pixels, maximum: 128, to: scrollMenu) { $0.scroll.pixels = $1 }
        }
        scrollMenu.addItem(.separator())
        addScrollChange("Reverse Vertical Scrolling", isOn: scroll.reversesVertical, to: scrollMenu, mouse) { $0.reversesVertical.toggle() }
        addScrollChange("Reverse Horizontal Scrolling", isOn: scroll.reversesHorizontal, to: scrollMenu, mouse) { $0.reversesHorizontal.toggle() }
    }

    private func addScrollChange(
        _ title: String, isOn: Bool, to menu: NSMenu, _ mouse: MouseManager.Mouse, change: @escaping (inout ScrollSettings) -> Void
    ) {
        let item = NSMenuItem(title: title, action: #selector(changeScroll), keyEquivalent: "")
        item.target = self
        item.state = isOn ? .on : .off
        item.representedObject = { [weak self] in
            guard let self else { return }
            self.mouseManager.change(mouse.key) { change(&$0.scroll) }
            if self.mouseManager.needsAccessibility { self.mouseManager.askForAccessibility() }
        } as () -> Void
        menu.addItem(item)
    }

    @objc private func changeScroll(_ sender: NSMenuItem) {
        (sender.representedObject as? () -> Void)?()
        updateMouseMenu()
    }

    private func addMouseSlider(
        _ title: String, icon: String, _ mouse: MouseManager.Mouse, _ value: Double, maximum: Double,
        decimals: Int = 1, to menu: NSMenu? = nil,
        set: @escaping (inout MouseSettings, Double) -> Void
    ) {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 270, height: 58))
        let label = NSTextField(labelWithString: title)
        label.frame = NSRect(x: 14, y: 34, width: 242, height: 18)
        view.addSubview(label)

        let iconView = NSImageView(frame: NSRect(x: 14, y: 8, width: 16, height: 16))
        iconView.image = NSImage(systemSymbolName: icon, accessibilityDescription: title)
        iconView.contentTintColor = .secondaryLabelColor
        view.addSubview(iconView)

        let slider = MouseSlider(value: 0, minValue: 0, maxValue: 1, target: self, action: #selector(changeMouse(_:)))
        slider.maximum = maximum
        slider.decimals = decimals
        slider.setting = value
        slider.toolTip = "0–\(Int(maximum))"
        slider.onChange = { [weak self] value in self?.mouseManager.change(mouse.key) { set(&$0, value) } }
        slider.place(in: view)

        let item = NSMenuItem()
        item.view = view
        (menu ?? mouseMenu).addItem(item)
    }

    @objc private func changeMouse(_ sender: MouseSlider) {
        sender.updateLabel()
        sender.onChange?(sender.setting)
    }

    @objc private func toggleMouseAcceleration(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        mouseManager.change(key) { $0.disablesAcceleration = sender.state == .off }
    }

    @objc private func toggleMouseBackForward(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        mouseManager.change(key) { $0.universalBackForward = sender.state == .off }
        if mouseManager.needsAccessibility { mouseManager.askForAccessibility() }
        updateMouseMenu()
    }

    @objc private func resetMouse(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        mouseManager.useSystemSettings(key)
        updateMouseMenu()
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
        // Without a key the choice stays as it was.
        if model == .cloud, !OpenAITranscriber.hasKey, !OpenAITranscriber.askForKey() { return }
        dictationManager.model = model
        updateDictationItem()
    }

    @objc private func editOpenAIKey() {
        _ = OpenAITranscriber.askForKey()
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

    @objc private func editVocabulary() {
        Vocabulary.openInEditor()
    }

    @objc private func toggleDictationPreview() {
        dictationManager.showsPreview.toggle()
        updateDictationItem()
    }

    @objc private func toggleDictationShared() {
        dictationManager.offWhenShared.toggle()
        updateDictationItem()
    }

    @objc private func selectDictationTranslator(_ sender: NSMenuItem) {
        guard let translator = sender.representedObject as? String else { return }
        dictationManager.translator = translator
        updateDictationItem()
    }

    @objc private func toggleKeepAwake() {
        if keepAwakeManager.isActive { keepAwakeManager.stop() } else { keepAwakeManager.start(duration: nil) }
    }

    @objc private func keepAwakeForDuration(_ sender: NSMenuItem) {
        keepAwakeManager.start(duration: TimeInterval(sender.tag))
    }

    @objc private func toggleKeepDisplayOn() {
        keepAwakeManager.keepsDisplayAwake.toggle()
        updateKeepAwakeMenu()
    }

    @objc private func togglePreventSleep() {
        guard let isOn = systemSleepManager.isSleepDisabled else { return }
        systemSleepManager.setSleepDisabled(!isOn)
    }

    @objc private func changeBrightness(_ sender: BrightnessSlider) {
        sender.updatePercent()
        displayManager.setBrightness(sender.doubleValue, for: sender.displayID)
    }

    @objc private func changeMicrophoneVolume(_ sender: MicrophoneVolumeSlider) {
        sender.updatePercent()
        audioManager.setInputVolume(sender.doubleValue, for: sender.deviceID)
    }

    @objc private func changeOutputVolume(_ sender: OutputVolumeSlider) {
        sender.updatePercent()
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

    // MARK: Night Shift

    private func updateNightShiftTitle() {
        nightShiftItem.state = dayNight.isEnabled ? .on : .off
        guard let state = nightShift.read(), state.isOn else {
            nightShiftItem.title = "Night Shift"
            return
        }
        nightShiftItem.title = "Night Shift (\(Int(state.temperature.rounded())) K)"
    }

    private func updateNightShiftMenu() {
        updateNightShiftTitle()
        nightShiftMenu.removeAllItems()
        guard nightShift.read() != nil else {
            let item = NSMenuItem(title: "Night Shift unavailable", action: nil, keyEquivalent: "")
            item.isEnabled = false
            nightShiftMenu.addItem(item)
            return
        }

        let enabledItem = NSMenuItem(title: "Day & Night", action: #selector(toggleDayNight), keyEquivalent: "")
        enabledItem.target = self
        enabledItem.state = dayNight.isEnabled ? .on : .off
        enabledItem.toolTip = "BarKit sets the daytime temperature at sunrise and the evening one at sunset. "
            + "It turns off the macOS Night Shift schedule"
        nightShiftMenu.addItem(enabledItem)

        nightShiftMenu.addItem(makeTemperatureItem(title: "Daytime", temperature: dayTemperature, isNight: false))
        nightShiftMenu.addItem(makeTemperatureItem(title: "After Sunset", temperature: nightTemperature, isNight: true))

        nightShiftMenu.addItem(.separator())
        let sunItem = NSMenuItem(title: sunTitle(), action: nil, keyEquivalent: "")
        sunItem.image = Self.symbol("sunset", "Sunrise and sunset")
        sunItem.isEnabled = false
        if let location = dayNight.location {
            sunItem.toolTip = String(
                format: "For %@ (%.2f, %.2f), from the time zone. The color changes over %d minutes",
                location.identifier, location.latitude, location.longitude, Int(DayNightSchedule.fadeMinutes)
            )
        }
        nightShiftMenu.addItem(sunItem)
    }

    private var dayTemperature: Double { dayNight.dayTemperature }
    private var nightTemperature: Double { dayNight.nightTemperature }

    private func sunTitle() -> String {
        guard let sun = dayNight.sunTimes() else { return "Sunset unknown for this time zone" }
        switch sun.kind {
        case .alwaysDay: return "Polar day: no sunset today"
        case .alwaysNight: return "Polar night: no sunrise today"
        case let .normal(sunrise, sunset):
            let formatter = DateFormatter()
            formatter.dateFormat = "HH:mm"
            return "Sunrise \(formatter.string(from: sunrise)), Sunset \(formatter.string(from: sunset))"
        }
    }

    private func makeTemperatureItem(title: String, temperature: Double, isNight: Bool) -> NSMenuItem {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 270, height: 64))
        let label = NSTextField(labelWithString: title)
        label.frame = NSRect(x: 14, y: 40, width: 160, height: 18)
        view.addSubview(label)

        let icon = NSImageView(frame: NSRect(x: 14, y: 14, width: 16, height: 16))
        icon.image = NSImage(systemSymbolName: isNight ? "moon" : "sun.max", accessibilityDescription: title)
        icon.contentTintColor = .secondaryLabelColor
        view.addSubview(icon)

        let slider = ColorTemperatureSlider(
            value: Double(ColorTemperature.nearestStep(to: temperature)),
            minValue: 0,
            maxValue: Double(ColorTemperature.steps.count - 1),
            target: self,
            action: #selector(changeColorTemperature(_:))
        )
        slider.isNight = isNight
        slider.toolTip = "Left: 6500 K, Night Shift off. Right: 2700 K, the warmest Night Shift color"
        slider.place(in: view)

        let item = NSMenuItem()
        item.view = view
        return item
    }

    @objc private func toggleDayNight() {
        dayNight.isEnabled.toggle()
        updateNightShiftMenu()
    }

    @objc private func changeColorTemperature(_ sender: ColorTemperatureSlider) {
        sender.updateLabels()
        let temperature = sender.temperature
        let isDragging = NSApp.currentEvent?.type == .leftMouseDragged
        if isDragging {
            // Show the color on the screen while the knob moves.
            dayNight.preview(temperature)
            return
        }
        if sender.isNight {
            dayNight.nightTemperature = temperature
        } else {
            dayNight.dayTemperature = temperature
        }
        if !dayNight.isEnabled {
            dayNight.isEnabled = true
            updateNightShiftMenu()
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

/// A 0…1 slider with a percent label to its right that follows the knob while it is dragged.
private class PercentSlider: NSSlider {
    private let percentLabel = NSTextField(labelWithString: "")

    func place(in view: NSView) {
        isContinuous = true
        frame = NSRect(x: 38, y: 1, width: 180, height: 28)
        percentLabel.frame = NSRect(x: 220, y: 7, width: 36, height: 16)
        percentLabel.alignment = .right
        percentLabel.textColor = .secondaryLabelColor
        percentLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        view.addSubview(self)
        view.addSubview(percentLabel)
        updatePercent()
    }

    func updatePercent() {
        percentLabel.stringValue = "\(Int((doubleValue * 100).rounded()))%"
    }
}

/// A color temperature from ColorTemperature.steps, one tick mark for each. Shows the temperature to
/// the right; it follows the knob while it is dragged.
private final class ColorTemperatureSlider: NSSlider {
    var isNight = false
    private let temperatureLabel = NSTextField(labelWithString: "")

    var temperature: Double {
        ColorTemperature.steps[Int(doubleValue.rounded()).clamped(to: 0 ... ColorTemperature.steps.count - 1)]
    }

    func place(in view: NSView) {
        isContinuous = true
        numberOfTickMarks = ColorTemperature.steps.count
        allowsTickMarkValuesOnly = true
        tickMarkPosition = .below
        frame = NSRect(x: 38, y: 4, width: 172, height: 30)
        temperatureLabel.frame = NSRect(x: 210, y: 14, width: 46, height: 16)
        temperatureLabel.alignment = .right
        temperatureLabel.textColor = .secondaryLabelColor
        temperatureLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        view.addSubview(self)
        view.addSubview(temperatureLabel)
        updateLabels()
    }

    func updateLabels() {
        temperatureLabel.stringValue = "\(Int(temperature)) K"
    }
}

/// A setting from 0 to `maximum`, with the value to the right. The knob goes with the square root of the
/// value: the useful values are small, so they get most of the slider.
private final class MouseSlider: NSSlider {
    var maximum = 1.0
    var decimals = 1
    var onChange: ((Double) -> Void)?
    private let valueLabel = NSTextField(labelWithString: "")

    /// Rounded to what the label shows.
    var setting: Double {
        get {
            let scale = pow(10, Double(decimals))
            return (doubleValue * doubleValue * maximum * scale).rounded() / scale
        }
        set { doubleValue = (newValue / maximum).squareRoot() }
    }

    func place(in view: NSView) {
        isContinuous = true
        frame = NSRect(x: 38, y: 1, width: 180, height: 28)
        valueLabel.frame = NSRect(x: 220, y: 7, width: 36, height: 16)
        valueLabel.alignment = .right
        valueLabel.textColor = .secondaryLabelColor
        valueLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        view.addSubview(self)
        view.addSubview(valueLabel)
        updateLabel()
    }

    func updateLabel() {
        valueLabel.stringValue = String(format: "%.\(decimals)f", locale: .current, setting)
    }
}

private final class BrightnessSlider: PercentSlider {
    var displayID: CGDirectDisplayID = 0
}

private final class MicrophoneVolumeSlider: PercentSlider {
    var deviceID: AudioDeviceID = kAudioObjectUnknown
}

private final class OutputVolumeSlider: PercentSlider {
    var deviceID: AudioDeviceID = kAudioObjectUnknown
}
