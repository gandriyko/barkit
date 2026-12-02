import AppKit
import AVFoundation
import Carbon.HIToolbox
import OSLog

/// Global dictation: the dictation key (F5, right Option or Option-Space) starts recording, the key again transcribes the speech locally with whisper.cpp
/// and types the text into the frontmost app. ffmpeg, whisper.cpp and the models come from Homebrew and
/// ~/.local/share/whisper-cpp, the same setup as Herdr's status-copy dictation.
/// ponytail: whole recording at the end. Streaming chunks while speaking was tried and dropped: Whisper
/// loses and garbles words on short pieces, and pauses inside words ("текст", "п'ять") cut them.
final class DictationManager {
    /// `starting` lasts until the microphone gives its first audio, about 0.3 s: speech before that is lost.
    enum Phase { case idle, starting, recording, transcribing }

    /// The key that starts and stops a recording.
    enum Key: String, CaseIterable {
        case f5, rightOption, optionSpace

        var title: String {
            switch self {
            case .f5: "F5"
            case .rightOption: "Right Option"
            case .optionSpace: "Option-Space"
            }
        }
    }

    /// NX_DEVICERALTKEYMASK: the right Option key in NSEvent.modifierFlags.rawValue.
    private static let rightOptionMask: UInt = 0x40
    /// A safety cap for a forgotten recording.
    private static let maxSeconds = 300
    private static let modelDir = NSHomeDirectory() + "/.local/share/whisper-cpp"
    private static let vadModel = modelDir + "/vad/ggml-silero-v6.2.0.bin"
    /// whisper-server listens here while a recording is in work. A Unix socket path is at most 104 bytes.
    private static let socket = NSTemporaryDirectory() + "barkit-whisper.sock"
    /// Apps started from Finder have a short PATH: add Homebrew's folders.
    private static let shellPath = "PATH=\"$PATH:/opt/homebrew/bin:/usr/local/bin\"; "
    /// Copy of VOICE_PROMPT in herdr-app lib/voice.js: Ukrainian with English terms and spoken numbers.
    private static let promptUk = "Знайди задачу ді ей тринадцять сорок вісім і пі ар у GitHub. Зроби commit, push і відкрий pull request. Перевір git status, worktree, Herdr, Claude і Codex. Двадцять тисяч чотириста дев'яносто три, п'ять чотири три вісім дев'ять."
    /// The same sentences in Russian.
    private static let promptRu = "Найди задачу ди эй тринадцать сорок восемь и пи ар в GitHub. Сделай commit, push и открой pull request. Проверь git status, worktree, Herdr, Claude и Codex. Двадцать тысяч четыреста девяносто три, пять четыре три восемь девять."

    private let settings: Settings
    private let logger = Logger(subsystem: "com.barkit.app", category: "Dictation")
    private var hotKey: EventHotKeyRef?
    /// Global NSEvent monitor for the right Option key; it needs Accessibility.
    private var keyMonitor: Any?
    /// True while the right Option key is down and no other key was pressed with it.
    private var rightOptionAlone = false
    private var recorder: Process?
    /// Loads the model while the user speaks, so the text comes about 0.9 s sooner after F5.
    private var server: Process?
    /// "uk", "ru" or "en", taken from the keyboard layout when the recording starts.
    private var language = "uk"
    /// Set when dictation is turned off during a recording or a transcription: the text is thrown away.
    private var cancelled = false
    /// Main thread only: the recorded 16 kHz mono 16-bit audio.
    private var pcm = Data()

    private(set) var phase = Phase.idle
    /// The last problem to show in the menu, cleared by the next recording.
    private(set) var message: String?
    var onStateChange: (() -> Void)?

    var isEnabled: Bool {
        get { settings.dictationEnabled }
        set {
            settings.dictationEnabled = newValue
            if newValue { requestPermissions() } else { cancel() }
            updateHotKey()
        }
    }

    var key: Key {
        get { settings.dictationKey.flatMap(Key.init) ?? .f5 }
        set {
            settings.dictationKey = newValue.rawValue
            updateHotKey()
        }
    }

    init(settings: Settings) {
        self.settings = settings
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return noErr }
            let manager = Unmanaged<DictationManager>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { manager.toggle() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
        if isEnabled { requestPermissions() }
        updateHotKey()
    }

    /// Names of the permissions dictation still needs, empty when all are granted.
    var missingPermissions: [String] {
        var missing: [String] = []
        if AVCaptureDevice.authorizationStatus(for: .audio) != .authorized { missing.append("Microphone") }
        if !AXIsProcessTrusted() { missing.append("Accessibility") }
        return missing
    }

    /// Opens the Privacy & Security pane for a name from `missingPermissions`.
    func openSettings(for permission: String) {
        // macOS lists an app under Microphone only after it has asked once, so ask first.
        if permission == "Microphone", AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
            return
        }
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(permission)") else { return }
        NSWorkspace.shared.open(url)
    }

    /// Asks for both permissions when dictation is turned on, so the first recording doesn't stop on a dialog.
    private func requestPermissions() {
        AVCaptureDevice.requestAccess(for: .audio) { _ in }
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
    }

    /// The key is registered only while dictation is on. A change of the key re-registers it.
    private func updateHotKey() {
        removeHotKey()
        guard isEnabled else { return }
        switch key {
        case .f5: registerHotKey(kVK_F5, 0)
        case .optionSpace: registerHotKey(kVK_Space, optionKey)
        case .rightOption:
            // ponytail: global monitor only; BarKit has no windows that take keys itself.
            keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] in
                self?.rightOptionEvent($0)
            }
        }
    }

    private func registerHotKey(_ code: Int, _ modifiers: Int) {
        let id = EventHotKeyID(signature: OSType(0x424B_4454), id: 1) // "BKDT"
        let status = RegisterEventHotKey(UInt32(code), UInt32(modifiers), id, GetApplicationEventTarget(), 0, &hotKey)
        if status != noErr { logger.error("Failed to register the \(self.key.title, privacy: .public) hot key: \(status)") }
    }

    private func removeHotKey() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        rightOptionAlone = false
    }

    /// The right Option key alone toggles on release. Right Option with another key (ґ, —) does nothing.
    private func rightOptionEvent(_ event: NSEvent) {
        guard event.type == .flagsChanged, event.keyCode == UInt16(kVK_RightOption) else {
            rightOptionAlone = false
            return
        }
        if event.modifierFlags.rawValue & Self.rightOptionMask != 0 {
            rightOptionAlone = true
        } else if rightOptionAlone {
            rightOptionAlone = false
            toggle()
        }
    }

    /// Stops the current recording or transcription without typing anything.
    private func cancel() {
        guard phase != .idle else { return }
        cancelled = true
        recorder?.interrupt() // recordingEnded sees the flag and drops the audio
    }

    private func toggle() {
        switch phase {
        case .idle: record()
        case .starting, .recording: recorder?.interrupt() // SIGINT: ffmpeg finishes the file and exits
        case .transcribing: break
        }
    }

    private func set(_ phase: Phase, message: String? = nil) {
        self.phase = phase
        self.message = message
        logger.notice("Dictation phase \(String(describing: phase), privacy: .public): \(message ?? "ok", privacy: .public)")
        if message != nil { NSSound.beep() }
        onStateChange?()
    }

    /// Records the microphone as raw 16 kHz mono PCM into memory and starts whisper-server meanwhile.
    private func record() {
        language = Self.keyboardLanguage()
        logger.notice("Dictation language: \(self.language, privacy: .public)")
        if let problem = startServer() { return set(.idle, message: problem) }
        let bluetooth = AudioManager.defaultInputIsBluetooth()
        logger.notice("Dictation input is Bluetooth: \(bluetooth, privacy: .public)")
        // `exec` replaces sh with ffmpeg, so interrupt() reaches ffmpeg itself.
        let process = Self.shell(
            "exec ffmpeg -nostdin -hide_banner -loglevel error -f avfoundation -i :default -t \(Self.maxSeconds) -ar 16000 -ac 1 -f s16le -",
            []
        )
        let output = Pipe(), errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        do { try process.run() } catch {
            stopServer()
            return set(.idle, message: "ffmpeg not found: brew install ffmpeg")
        }
        recorder = process
        pcm = Data()
        set(.starting)
        DispatchQueue.global().async {
            // Each read goes to main in order, so the end of the recording arrives after its last bytes.
            while true {
                let data = output.fileHandleForReading.availableData
                if data.isEmpty { break }
                DispatchQueue.main.async {
                    let start = self.pcm.count & ~1 // a chunk can split a sample; the whole buffer keeps alignment
                    self.pcm.append(data)
                    // Bluetooth mics (AirPods) send ~0.7 s of zeros while they switch profile, so the tick waits for
                    // real sound. The built-in mic noise passes the threshold in ~0.05 s.
                    guard self.phase == .starting, Self.hasSound(self.pcm[start...]),
                          !Self.hasSound(self.pcm[..<start]) else { return }
                    // After the zeros AirPods still distort speech that starts within ~1 s, so a Bluetooth input
                    // or a cold start (over 0.2 s of zeros, for a headset that is not Bluetooth) waits a bit more.
                    // The tick must play: with no output sound the AirPods mic turns to zeros again after ~3 s.
                    // ponytail: fixed 0.8 s from 4 test recordings and real use (0.5 s was not enough), raise it if first words still break.
                    let warmUp = bluetooth || start > 6400 ? 0.8 : 0
                    DispatchQueue.main.asyncAfter(deadline: .now() + warmUp) {
                        guard self.phase == .starting, self.recorder === process else { return }
                        NSSound(named: "Tink")?.play() // the red mic and a tick: speak now
                        self.set(.recording)
                    }
                }
            }
            process.waitUntilExit()
            let error = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            DispatchQueue.main.async { self.recordingEnded(process.terminationStatus, error) }
        }
    }

    private func recordingEnded(_ status: Int32, _ error: String) {
        recorder = nil
        if cancelled {
            cancelled = false
            pcm = Data()
            stopServer()
            return set(.idle)
        }
        logger.notice("ffmpeg exited \(status), \(self.pcm.count) bytes, stderr: \(Self.tail(error), privacy: .public)")
        // ffmpeg exits with 255 after SIGINT and with 0 when it reaches the time limit.
        guard [0, 255].contains(status), !pcm.isEmpty else {
            stopServer()
            return set(.idle, message: "Recording failed: " + Self.tail(error))
        }
        set(.transcribing)
        let audio = pcm, server = self.server
        pcm = Data()
        DispatchQueue.global().async {
            let (text, error) = self.transcribe(audio, server)
            DispatchQueue.main.async {
                self.stopServer()
                if self.cancelled {
                    self.cancelled = false
                    return self.set(.idle)
                }
                if let error { return self.set(.idle, message: error) }
                if text.isEmpty { return self.set(.idle, message: "No speech heard") }
                guard AXIsProcessTrusted() else {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    return self.set(.idle, message: "Copied. Allow Accessibility for BarKit to type")
                }
                self.type(text)
                self.set(.idle)
            }
        }
    }

    /// Starts whisper-server with the model; it loads while the user speaks. Returns a problem or nil.
    private func startServer() -> String? {
        guard let model = Self.whisperModel() else { return "No Whisper model in ~/.local/share/whisper-cpp" }
        try? FileManager.default.removeItem(atPath: Self.socket)
        // ponytail: `-l en` also turns Ukrainian speech into English text. large-v3-turbo ignores `-tr`
        // (it was never trained to translate); a full large-v3 model with `-l auto -tr` translates better.
        let process = Self.shell(
            "exec whisper-server --host \"$1\" --vad --vad-model \"$2\" -m \"$3\" -l \"$4\" -nt",
            [Self.socket, Self.vadModel, model, language]
        )
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return "Cannot start whisper-server: \(error.localizedDescription)" }
        server = process
        return nil
    }

    private func stopServer() {
        server?.terminate()
        server = nil
        try? FileManager.default.removeItem(atPath: Self.socket)
    }

    /// Sends the recording to whisper-server and waits for the text. Runs off the main thread.
    private func transcribe(_ chunk: Data, _ server: Process?) -> (text: String, error: String?) {
        // The server opens its socket after it loads the model.
        let deadline = Date().addingTimeInterval(30)
        while !FileManager.default.fileExists(atPath: Self.socket) {
            guard let server, server.isRunning, Date() < deadline else {
                let status = server.map { $0.isRunning ? -1 : $0.terminationStatus } ?? -1
                return ("", status == 127 ? "whisper-server not found: brew install whisper-cpp" : "whisper-server didn't start (\(status))")
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        let wav = NSTemporaryDirectory() + "barkit-dictation-\(UUID().uuidString).wav"
        defer { try? FileManager.default.removeItem(atPath: wav) }
        guard FileManager.default.createFile(atPath: wav, contents: Self.wav(chunk)) else {
            return ("", "Cannot write \(wav)")
        }
        let process = Self.shell(
            "exec curl -sS --fail-with-body --unix-socket \"$1\" http://localhost/inference -F \"file=@$2\" --form-string response_format=text --form-string \"prompt=$3\"",
            // A Ukrainian or Russian prompt pulls English speech toward that language, so English goes without it.
            [Self.socket, wav, ["uk": Self.promptUk, "ru": Self.promptRu][language] ?? ""]
        )
        let output = Pipe(), errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        do { try process.run() } catch {
            return ("", "Cannot run curl: \(error.localizedDescription)")
        }
        // Read both pipes before waiting: a full pipe would block curl.
        let text = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let error = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        process.waitUntilExit()
        let cleaned = text
            .replacingOccurrences(of: "\\[[A-Z_ ]+\\]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
            // Whisper closes every recording with a period. "?", "!" and "..." stay.
            .replacingOccurrences(of: "(?<!\\.)\\.$", with: "", options: .regularExpression)
        logger.notice("curl exited \(process.terminationStatus), \(chunk.count) bytes in, \(cleaned.count) characters out")
        if process.terminationStatus != 0 { return ("", "Transcription failed: " + Self.tail(error + text)) }
        return (cleaned, nil)
    }

    /// Ukrainian keyboard layout → "uk", Russian → "ru", any other layout → "en".
    private static func keyboardLanguage() -> String {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages) else { return "en" }
        let languages = Unmanaged<CFArray>.fromOpaque(raw).takeUnretainedValue() as? [String] ?? []
        return ["uk", "ru"].first { $0 == languages.first } ?? "en"
    }

    /// A 44-byte WAV header for 16 kHz mono 16-bit PCM.
    private static func wav(_ pcm: Data) -> Data {
        var data = Data()
        func text(_ value: String) { data.append(contentsOf: Array(value.utf8)) }
        func int(_ value: Int, _ bytes: Int) { for i in 0..<bytes { data.append(UInt8((value >> (8 * i)) & 0xFF)) } }
        text("RIFF"); int(36 + pcm.count, 4); text("WAVE")
        text("fmt "); int(16, 4); int(1, 2); int(1, 2); int(16000, 4); int(32000, 4); int(2, 2); int(16, 2)
        text("data"); int(pcm.count, 4)
        return data + pcm
    }

    /// Types the text into the frontmost app as Unicode key events: the clipboard stays untouched and the
    /// keyboard layout doesn't matter.
    private func type(_ text: String) {
        // An event without a Unicode string types its virtual key 0: "a" ("ф" in a Ukrainian layout).
        guard !text.isEmpty else { return }
        let source = CGEventSource(stateID: .hidSystemState)
        // One event carries at most 20 UTF-16 units; whole characters keep surrogate pairs together.
        var chunks = [""]
        for character in text {
            if chunks[chunks.count - 1].utf16.count + character.utf16.count > 20 { chunks.append("") }
            chunks[chunks.count - 1].append(character)
        }
        for chunk in chunks {
            let units = Array(chunk.utf16)
            for keyDown in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: keyDown)
                event?.flags = []
                event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                event?.post(tap: .cghidEventTap)
            }
        }
    }

    /// True when 16-bit little-endian PCM (starting on a sample boundary) has a sample above the zero-noise level.
    static func hasSound(_ pcm: Data) -> Bool {
        var index = pcm.startIndex
        while index + 1 < pcm.endIndex {
            let sample = Int16(bitPattern: UInt16(pcm[index]) | UInt16(pcm[index + 1]) << 8)
            if abs(Int(sample)) > 30 { return true }
            index += 2
        }
        return false
    }

    private static func whisperModel() -> String? {
        let turbo = modelDir + "/ggml-large-v3-turbo.bin"
        if FileManager.default.fileExists(atPath: turbo) { return turbo }
        let any = (try? FileManager.default.contentsOfDirectory(atPath: modelDir))?
            .sorted()
            .first { $0.hasPrefix("ggml-") && $0.hasSuffix(".bin") }
        return any.map { modelDir + "/" + $0 }
    }

    private static func shell(_ script: String, _ arguments: [String]) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", shellPath + script, "sh"] + arguments
        return process
    }

    private static func tail(_ text: String) -> String {
        String(text.trimmingCharacters(in: .whitespacesAndNewlines).suffix(120))
    }

    deinit {
        recorder?.interrupt()
        server?.terminate()
        removeHotKey()
    }
}
