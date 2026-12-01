import AppKit
import AVFoundation
import Carbon.HIToolbox
import OSLog

/// Global dictation: F5 starts recording, F5 again transcribes the speech locally with whisper.cpp
/// and types the text into the frontmost app. ffmpeg, whisper-cli and the models come from Homebrew and
/// ~/.local/share/whisper-cpp, the same setup as Herdr's status-copy dictation.
final class DictationManager {
    enum Phase { case idle, recording, transcribing }

    private static let hotKeyCode = UInt32(kVK_F5)
    private static let maxSeconds = 60
    private static let modelDir = NSHomeDirectory() + "/.local/share/whisper-cpp"
    private static let vadModel = modelDir + "/vad/ggml-silero-v6.2.0.bin"
    /// Apps started from Finder have a short PATH: add Homebrew's folders.
    private static let shellPath = "PATH=\"$PATH:/opt/homebrew/bin:/usr/local/bin\"; "
    /// Copy of VOICE_PROMPT in herdr-app lib/voice.js: Ukrainian with English terms and spoken numbers.
    private static let prompt = "Знайди задачу ді ей тринадцять сорок вісім і пі ар у GitHub. Зроби commit, push і відкрий pull request. Перевір git status, worktree, Herdr, Claude і Codex. Двадцять тисяч чотириста дев'яносто три, п'ять чотири три вісім дев'ять."

    private let settings: Settings
    private let logger = Logger(subsystem: "com.barkit.app", category: "Dictation")
    private var hotKey: EventHotKeyRef?
    private var recorder: Process?
    private var wavPath = ""

    private(set) var phase = Phase.idle
    /// The last problem to show in the menu, cleared by the next recording.
    private(set) var message: String?
    var onStateChange: (() -> Void)?

    var isEnabled: Bool {
        get { settings.dictationEnabled }
        set {
            settings.dictationEnabled = newValue
            if newValue { requestPermissions() }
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

    /// Asks for both permissions when dictation is turned on, so the first recording doesn't stop on a dialog.
    private func requestPermissions() {
        AVCaptureDevice.requestAccess(for: .audio) { _ in }
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
    }

    /// The hot key is registered only while dictation is on.
    private func updateHotKey() {
        let wanted = isEnabled
        if wanted, hotKey == nil {
            let id = EventHotKeyID(signature: OSType(0x424B_4454), id: 1) // "BKDT"
            let status = RegisterEventHotKey(Self.hotKeyCode, 0, id, GetApplicationEventTarget(), 0, &hotKey)
            if status != noErr { logger.error("Failed to register the F5 hot key: \(status)") }
        } else if !wanted, let hotKey {
            UnregisterEventHotKey(hotKey)
            self.hotKey = nil
        }
    }

    private func toggle() {
        switch phase {
        case .idle: record()
        case .recording: recorder?.interrupt() // SIGINT: ffmpeg finishes the file and exits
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

    private func record() {
        wavPath = NSTemporaryDirectory() + "barkit-dictation-\(UUID().uuidString).wav"
        // `exec` replaces sh with ffmpeg, so interrupt() reaches ffmpeg itself.
        let process = Self.shell(
            "exec ffmpeg -nostdin -hide_banner -loglevel error -y -f avfoundation -i :default -t \(Self.maxSeconds) -ar 16000 -ac 1 \"$1\"",
            [wavPath]
        )
        let errors = Pipe()
        process.standardError = errors
        process.terminationHandler = { [weak self] process in
            let output = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            DispatchQueue.main.async {
                guard let self else { return }
                self.recorder = nil
                let size = (try? FileManager.default.attributesOfItem(atPath: self.wavPath)[.size] as? Int) ?? -1
                self.logger.notice("ffmpeg exited \(process.terminationStatus), wav \(size) bytes, stderr: \(Self.tail(output), privacy: .public)")
                // ffmpeg exits with 255 after SIGINT and with 0 when it reaches the time limit.
                if [0, 255].contains(process.terminationStatus), FileManager.default.fileExists(atPath: self.wavPath) {
                    self.transcribe()
                } else {
                    self.set(.idle, message: "Recording failed: " + Self.tail(output))
                }
            }
        }
        do {
            try process.run()
            recorder = process
            set(.recording)
        } catch {
            set(.idle, message: "ffmpeg not found: brew install ffmpeg")
        }
    }

    private func transcribe() {
        guard let model = Self.whisperModel() else {
            return set(.idle, message: "No Whisper model in ~/.local/share/whisper-cpp")
        }
        let process = Self.shell(
            "exec whisper-cli --vad --vad-model \"$1\" -m \"$2\" -l uk -nt -np --prompt \"$3\" -f \"$4\"",
            [Self.vadModel, model, Self.prompt, wavPath]
        )
        let output = Pipe(), errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        do { try process.run() } catch {
            return set(.idle, message: "whisper-cli not found: brew install whisper-cpp")
        }
        set(.transcribing)
        let wav = wavPath
        DispatchQueue.global().async {
            // Read both pipes before waiting: a full pipe would block whisper-cli.
            let text = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let error = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            process.waitUntilExit()
            try? FileManager.default.removeItem(atPath: wav)
            let cleaned = text
                .replacingOccurrences(of: "\\[[A-Z_ ]+\\]", with: "", options: .regularExpression)
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            DispatchQueue.main.async {
                self.logger.notice("whisper-cli exited \(process.terminationStatus), \(cleaned.count) characters, AX trusted: \(AXIsProcessTrusted())")
                if process.terminationStatus != 0 {
                    self.set(.idle, message: "Transcription failed: " + Self.tail(error))
                } else if cleaned.isEmpty {
                    self.set(.idle, message: "No speech heard")
                } else {
                    self.set(.idle, message: self.type(cleaned))
                }
            }
        }
    }

    /// Types the text into the frontmost app as Unicode key events: the clipboard stays untouched and the
    /// keyboard layout doesn't matter. Returns a problem for the menu, or nil.
    private func type(_ text: String) -> String? {
        guard AXIsProcessTrusted() else {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            return "Copied. Allow Accessibility for BarKit to type"
        }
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
        return nil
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
        if let hotKey { UnregisterEventHotKey(hotKey) }
    }
}
