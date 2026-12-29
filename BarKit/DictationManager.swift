import AppKit
import AVFoundation
import Carbon.HIToolbox
import OSLog

/// Global dictation: the dictation key (F5, right Option or Option-Space) starts recording, the key again transcribes the speech locally with whisper.cpp
/// (or with OpenAI, when the Cloud model is chosen) and types the text into the frontmost app. whisper.cpp and the models come from Homebrew and
/// ~/.local/share/whisper-cpp, the same setup as Herdr's status-copy dictation.
/// ponytail: the typed text comes from the whole recording at the end. Typing chunks while speaking was tried
/// and dropped: Whisper loses and garbles words on short pieces, and pauses inside words ("текст", "п'ять")
/// cut them. While the user speaks, a preview transcribes the recording so far again and again (`nextPreview`).
final class DictationManager {
    /// `starting` lasts until the microphone gives its first audio, about 0.2 s: speech before that is lost.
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

    /// The speech model. BarKit downloads the chosen Whisper model when it is missing; `cloud` runs at OpenAI.
    enum Model: String, CaseIterable {
        case fast = "ggml-large-v3-turbo.bin"
        case accurate = "ggml-large-v3.bin"
        case cloud = "gpt-transcribe"

        var title: String {
            switch self {
            case .fast: "Fast (large-v3-turbo, 1.6 GB)"
            case .accurate: "Accurate (large-v3, 3.1 GB)"
            case .cloud: "Cloud (OpenAI gpt-transcribe, paid)"
            }
        }

        /// The download's size, for its progress.
        var bytes: Int64 {
            switch self {
            case .fast: 1_624_555_275
            case .accurate: 3_095_033_483
            case .cloud: 0
            }
        }

        var path: String { DictationManager.modelDir + "/" + rawValue }
        var url: String { "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/" + rawValue }
        var isDownloaded: Bool { FileManager.default.fileExists(atPath: path) }
    }

    /// NX_DEVICERALTKEYMASK: the right Option key in NSEvent.modifierFlags.rawValue.
    private static let rightOptionMask: UInt = 0x40
    /// A safety cap for a forgotten recording.
    private static let maxSeconds = 300
    /// A recording with no speech for this long after the start is cancelled.
    private static let silenceSeconds: TimeInterval = 5
    /// A recording with this much silence after speech is cancelled too.
    private static let silenceAfterSpeechSeconds: TimeInterval = 10
    /// The level (see `level`) that counts as speech: about -38 dB. Raise it for a noisy room or a loud mic.
    private static let speechLevel: Float = 0.3
    fileprivate static let modelDir = NSHomeDirectory() + "/.local/share/whisper-cpp"
    private static let vadModel = modelDir + "/vad/ggml-silero-v6.2.0.bin"
    /// whisper-server listens here while a recording is in work. A Unix socket path is at most 104 bytes.
    private static let socket = NSTemporaryDirectory() + "barkit-whisper.sock"
    /// Apps started from Finder have a short PATH: add Homebrew's folders.
    private static let shellPath = "PATH=\"$PATH:/opt/homebrew/bin:/usr/local/bin\"; "

    private let settings: Settings
    /// When BarKit started (the manager is made at launch), for `relaunchForStaleAudio`.
    private let launched = Date()
    private let logger = Logger(subsystem: "com.barkit.app", category: "Dictation")
    private var hotKey: EventHotKeyRef?
    /// Global NSEvent monitor for the right Option key; it needs Accessibility.
    private var keyMonitor: Any?
    /// True while the right Option key is down and no other key was pressed with it.
    private var rightOptionAlone = false
    /// A press shorter than this is a tap: the recording goes on until the next tap. A longer one is
    /// push-to-talk: the release stops the recording.
    private static let holdSeconds: TimeInterval = 0.4
    /// When the current press started a recording; nil when it didn't. A key repeat during the hold doesn't
    /// stop the recording.
    private var pressStart: Date?
    /// The current press came during a recording: its release stops it.
    private var stopOnRelease = false
    private var recorder: AVAudioEngine?
    /// True during the tail between the stop and engine.stop().
    private var stopping = false
    private static let tailSeconds: TimeInterval = 0.3
    /// Loads the model while the user speaks, so the text comes about 0.9 s sooner after F5.
    private var server: Process?
    /// The OpenAI key while the recording in work goes to the cloud, nil for a local one. Set when it starts, so
    /// a change of the model during a recording counts from the next one.
    private var cloudKey: String?
    /// "uk", "ru" or "en", taken from the keyboard layout when the recording starts, or "auto".
    private var language = "uk"
    /// The user's terms and replacements, read at the start of each recording.
    private var vocabulary = Vocabulary()
    /// The language of the last transcribed recording, for the menu. In "auto", Whisper's detected one.
    private(set) var lastLanguage: String?
    /// Set when dictation is turned off during a recording or a transcription: the text is thrown away.
    private var cancelled = false
    /// Shown when a cancelled recording ends, nil for a silent cancel.
    private var cancelMessage: String?
    /// Main thread only: the recorded 16 kHz mono 16-bit audio.
    private var pcm = Data()
    private static let levelCount = 6
    private var levelTimer: Timer?
    /// The loudness of the last moments of a recording, 0...1, the newest last.
    private(set) var levels = [Float](repeating: 0, count: levelCount)
    /// Called about 20 times a second while recording, after `levels` changes.
    var onLevels: (() -> Void)?

    /// The curl of the preview in work. Main thread only.
    private var preview: Process?
    /// A preview takes only the newest audio, so its time doesn't grow with the recording.
    private static let previewSeconds = 20
    /// How much of the recording the preview in work takes, and when it started.
    private var previewBytes = 0
    private var previewStart = Date()
    /// The last finished preview. With no speech after it, its text is the final one (`covers`).
    private var ready: (text: String, language: String, bytes: Int, cut: Bool)?
    /// The whole recording while its final text comes from the preview still in work.
    private var awaited: Data?
    /// This much silence is a pause: a preview of everything said so far starts at once.
    private static let pauseSeconds: TimeInterval = 0.7
    /// The level that may be quiet speech: -44 dB, under `speechLevel`, so that no quiet word gets lost.
    private static let quietLevel: Float = 0.15
    /// Called with the text recognized so far, and with "" when the dictation ends.
    var onPreview: ((String) -> Void)?

    private(set) var phase = Phase.idle
    /// The last problem to show in the menu, cleared by the next recording.
    private(set) var message: String?
    var onStateChange: (() -> Void)?

    var isEnabled: Bool {
        get { settings.dictationEnabled }
        set {
            settings.dictationEnabled = newValue
            if newValue {
                requestPermissions()
                downloadIfMissing()
            } else {
                cancel()
            }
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

    /// "layout": the keyboard layout picks it. "auto": Whisper detects it. "uk", "en", "ru": always that one,
    /// with no detection; the fastest, and short phrases don't go to the wrong language.
    var languageMode: String {
        get { settings.dictationLanguage }
        set { settings.dictationLanguage = newValue }
    }

    var model: Model {
        get { settings.dictationModel.flatMap(Model.init) ?? .fast }
        set {
            settings.dictationModel = newValue.rawValue
            downloadIfMissing()
        }
    }

    /// The key does nothing while another Mac watches this one through Screen Sharing.
    var offWhenShared: Bool {
        get { settings.dictationOffWhenShared }
        set { settings.dictationOffWhenShared = newValue }
    }

    /// "claude": a dictation that starts with a translate word (`Vocabulary.translateWords`) goes to Claude Code
    /// and is typed in English. "": no translation.
    var translator: String {
        get { settings.dictationTranslator }
        set { settings.dictationTranslator = newValue }
    }

    /// Shows the text while the user speaks. A change works at once, also during a recording.
    var showsPreview: Bool {
        get { settings.dictationPreview }
        set {
            settings.dictationPreview = newValue
            if newValue { return nextPreview() }
            onPreview?("")
            guard awaited == nil else { return } // the final text comes from this preview
            preview?.terminate()
            preview = nil
        }
    }

    /// 0...1 while a model downloads, nil otherwise.
    private(set) var downloadProgress: Double?
    /// The model being downloaded.
    private(set) var downloading: Model?
    private var downloadTimer: Timer?

    /// Downloads the chosen model when it is missing, one at a time; a broken download resumes (`-C -`).
    /// Dictation goes on meanwhile with a model already here.
    func downloadIfMissing() {
        let model = self.model
        guard isEnabled, model != .cloud, !model.isDownloaded, downloading == nil else { return }
        let process = Self.shell(
            "mkdir -p \"$(dirname \"$1\")\" && curl -fsSL -C - -o \"$1.part\" \"$2\" && mv \"$1.part\" \"$1\"",
            [model.path, model.url]
        )
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { process in
            DispatchQueue.main.async { self.downloadEnded(model, process.terminationStatus) }
        }
        do { try process.run() } catch { return report("Cannot download the model: \(error.localizedDescription)") }
        logger.notice("Downloading \(model.rawValue, privacy: .public)")
        downloading = model
        downloadProgress = 0
        downloadTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            let size = (try? FileManager.default.attributesOfItem(atPath: model.path + ".part"))?[.size] as? Int64 ?? 0
            self?.downloadProgress = min(Double(size) / Double(model.bytes), 1)
            self?.onStateChange?()
        }
        onStateChange?()
    }

    private func downloadEnded(_ model: Model, _ status: Int32) {
        logger.notice("Download of \(model.rawValue, privacy: .public) ended: \(status)")
        downloadTimer?.invalidate()
        downloadTimer = nil
        downloading = nil
        downloadProgress = nil
        if status != 0 { return report("Model download failed (\(status)), choose it again to retry") }
        onStateChange?()
        downloadIfMissing() // the choice may have changed meanwhile
    }

    /// Shows a download problem in the menu; during a recording only the log gets it.
    private func report(_ problem: String) {
        logger.error("\(problem, privacy: .public)")
        if phase == .idle { set(.idle, message: problem) } else { onStateChange?() }
    }

    init(settings: Settings) {
        self.settings = settings
        var specs = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context, hotKeySignature(of: event) == OSType(0x424B_4454) else {
                return OSStatus(eventNotHandledErr)
            }
            let manager = Unmanaged<DictationManager>.fromOpaque(context).takeUnretainedValue()
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            DispatchQueue.main.async { pressed ? manager.keyPressed() : manager.keyReleased() }
            return noErr
        }, specs.count, &specs, Unmanaged.passUnretained(self).toOpaque(), nil)
        Self.killLeftoverServer()
        if isEnabled {
            requestPermissions()
            downloadIfMissing()
        }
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
        pressStart = nil
        stopOnRelease = false
    }

    /// The right Option key works like the other keys. Right Option with another key (ґ, —) is typing:
    /// a recording its press started is dropped without a sound, and its release does nothing.
    private func rightOptionEvent(_ event: NSEvent) {
        guard event.type == .flagsChanged, event.keyCode == UInt16(kVK_RightOption) else {
            if rightOptionAlone, pressStart != nil { cancel() }
            rightOptionAlone = false
            pressStart = nil
            stopOnRelease = false
            return
        }
        if event.modifierFlags.rawValue & Self.rightOptionMask != 0 {
            rightOptionAlone = true
            keyPressed()
        } else {
            if rightOptionAlone { keyReleased() }
            rightOptionAlone = false
        }
    }

    /// Stops the current recording or transcription without typing anything.
    private func cancel(message: String? = nil) {
        guard phase != .idle, !cancelled else { return }
        cancelled = true
        cancelMessage = message
        if let translation, translation.isRunning { kill(translation.processIdentifier, SIGKILL) }
        stopRecording() // recordingEnded sees the flag and drops the audio
    }

    /// A press while idle starts a recording; a press during one stops it on release.
    private func keyPressed() {
        switch phase {
        case .idle:
            // The Mac we share the screen with runs its own BarKit: its key reaches us too, and its own
            // dictation types the text through Screen Sharing.
            guard !offWhenShared || !Self.screenIsShared() else {
                logger.info("Screen Sharing session: the dictation key is left to the remote Mac")
                return
            }
            record()
            pressStart = phase == .idle ? nil : Date()
        case .starting, .recording: if pressStart == nil { stopOnRelease = true }
        // A translation may take up to `translateSeconds`: the key stops it, and the text is typed as spoken.
        case .transcribing:
            guard let translation, translation.isRunning else { break }
            translationSkipped = true
            kill(translation.processIdentifier, SIGKILL)
        }
    }

    /// The release of a held key (push-to-talk) or of the stopping tap ends the recording.
    private func keyReleased() {
        let held = pressStart.map { Date().timeIntervalSince($0) >= Self.holdSeconds } ?? false
        defer { pressStart = nil; stopOnRelease = false }
        guard held || stopOnRelease else { return }
        switch phase {
        // Before the tick: transcribe what the mic already gave; say so when it gave nothing, so the speech
        // isn't lost without a word.
        case .starting:
            if Self.hasSound(pcm) { stopRecording() } else { cancel(message: "Microphone not ready yet, nothing recorded") }
        case .recording: stopRecording()
        case .idle, .transcribing: break
        }
    }

    /// After a USB audio device reconnects, CoreAudio in this process can keep its old device objects
    /// (the server answers '!obj'): every new AVAudioEngine then gets device 0, while a new process sees the mic.
    /// No public API refreshes them, so BarKit starts again. At most once in 10 minutes, and not in the first
    /// minute after a start, so a Mac with no microphone doesn't restart on every press.
    private func relaunchForStaleAudio() -> Bool {
        let key = "dictationAudioRelaunchedAt"
        let now = Date()
        let last = UserDefaults.standard.object(forKey: key) as? Date ?? .distantPast
        guard now.timeIntervalSince(launched) > 60, now.timeIntervalSince(last) > 600 else { return false }
        UserDefaults.standard.set(now, forKey: key)
        logger.error("No input format from AVAudioEngine: restarting BarKit for a fresh CoreAudio state")
        // The shell waits until this process exits, then opens the app again: `open` on a running app only
        // activates it.
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        relaunch.arguments = [
            "-c", "while kill -0 \(getpid()) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"",
            Bundle.main.bundlePath,
        ]
        do {
            try relaunch.run()
        } catch {
            logger.error("Failed to restart BarKit: \(error.localizedDescription, privacy: .public)")
            return false
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.terminate(nil) } // after the beep
        return true
    }

    private func set(_ phase: Phase, message: String? = nil) {
        self.phase = phase
        self.message = message
        updateLevelTimer()
        logger.notice("Dictation phase \(String(describing: phase), privacy: .public): \(message ?? "ok", privacy: .public)")
        if message != nil { NSSound.beep() }
        if phase == .recording { nextPreview() }
        if phase == .idle { onPreview?("") }
        onStateChange?()
    }

    private func updateLevelTimer() {
        levelTimer?.invalidate()
        levelTimer = nil
        levels = [Float](repeating: 0, count: Self.levelCount)
        guard phase == .recording else { return }
        let start = Date()
        var heard = false
        var lastSpeech = start
        var paused = true
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            guard let self else { return }
            let level = Self.level(self.pcm)
            self.levels.removeFirst()
            self.levels.append(level)
            self.onLevels?()
            let now = Date()
            if level >= Self.speechLevel {
                if !heard {
                    self.logger.notice("Speech heard at \(now.timeIntervalSince(start), format: .fixed(precision: 2)) s, level \(level, format: .fixed(precision: 2))")
                }
                heard = true
                lastSpeech = now
                paused = false
            } else if !paused, now.timeIntervalSince(lastSpeech) >= Self.pauseSeconds {
                paused = true
                self.previewPause()
            }
            // A forgotten recording: drop it, so the text doesn't land in whatever app is in front by then.
            if now.timeIntervalSince(start) > TimeInterval(Self.maxSeconds) {
                self.stopRecording()
            } else if !heard, now.timeIntervalSince(start) > Self.silenceSeconds {
                self.cancel(message: "No speech heard, recording cancelled")
            } else if heard, now.timeIntervalSince(lastSpeech) > Self.silenceAfterSpeechSeconds {
                self.cancel(message: "Silence after speech, recording cancelled")
            }
        }
        // .common: the icon keeps moving while the menu is open.
        RunLoop.main.add(timer, forMode: .common)
        levelTimer = timer
    }

    /// The loudness of the last 50 ms: -50 dB and below is 0, -10 dB and above is 1.
    private static func level(_ pcm: Data) -> Float {
        let count = min(pcm.count / 2, 800)
        guard count > 0 else { return 0 }
        let start = (pcm.count / 2 - count) * 2
        let sum = pcm.withUnsafeBytes { bytes in
            (0..<count).reduce(Float(0)) { sum, i in
                let sample = Float(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: start + i * 2, as: Int16.self))) / 32768
                return sum + sample * sample
            }
        }
        let decibels = 10 * log10(max(sum / Float(count), 1e-10))
        return min(max((decibels + 50) / 40, 0), 1)
    }

    /// Records the microphone as raw 16 kHz mono PCM into memory and starts whisper-server meanwhile.
    private func record() {
        language = languageMode == "layout" ? Self.keyboardLanguage() : languageMode
        logger.notice("Dictation language: \(self.language, privacy: .public)")
        vocabulary = Vocabulary.load()
        let dropped = vocabulary.prompt("uk").dropped
        if dropped > 0 {
            logger.warning("dictation.conf: \(dropped) terms over \(Vocabulary.promptLimit) characters left out")
        }
        let started = Date() // the key press, for the timings in the log
        cloudKey = nil
        if model == .cloud {
            guard let key = OpenAITranscriber.key() else {
                return set(.idle, message: "No OpenAI API key: add it in Dictation → Model")
            }
            cloudKey = key
        } else if let problem = startServer() {
            return set(.idle, message: problem)
        }
        let bluetooth = AudioManager.defaultInputIsBluetooth()
        logger.notice("Dictation input is Bluetooth: \(bluetooth, privacy: .public)")
        // AVAudioEngine gives the first audio in about 0.2 s; ffmpeg took 0.3–0.9 s.
        // ponytail: a change of the input device during a recording stops the engine; the silence timeout
        // then cancels the recording.
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.inputFormat(forBus: 0)
        guard format.sampleRate > 0,
              let converter = AVAudioConverter(from: format, to: Self.pcmFormat) else {
            stopServer()
            if relaunchForStaleAudio() {
                return set(.idle, message: "Microphone lost after a device change: BarKit restarts, press the key again")
            }
            return set(.idle, message: "Recording failed: no microphone")
        }
        converter.downmix = true
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            let data = Self.convert(buffer, converter)
            // Each buffer goes to main in order, so the end of the recording arrives after its last bytes.
            DispatchQueue.main.async {
                guard self.recorder === engine else { return }
                let start = self.pcm.count
                self.pcm.append(data)
                if start == 0 {
                    self.logger.notice("First audio at \(Date().timeIntervalSince(started), format: .fixed(precision: 2)) s")
                }
                guard self.phase == .starting else { return }
                // Bluetooth mics (AirPods) send ~0.7 s of zeros while they switch profile, so for them the tick
                // waits for real sound. Other mics tick on the first audio: a USB webcam starts quiet, under the
                // threshold for 0.4–2.2 s, and waiting for its sound delayed the tick that long.
                if bluetooth {
                    guard Self.hasSound(self.pcm[start...]), !Self.hasSound(self.pcm[..<start]) else { return }
                    self.logger.notice("First sound at \(Date().timeIntervalSince(started), format: .fixed(precision: 2)) s")
                }
                // After the zeros AirPods still distort speech that starts within ~1 s, so a Bluetooth input
                // waits a bit more. The tick must play: with no output sound the AirPods mic turns to zeros
                // again after ~3 s.
                // ponytail: fixed 0.8 s from 4 test recordings and real use (0.5 s was not enough), raise it if first words still break.
                let warmUp = bluetooth ? 0.8 : 0
                DispatchQueue.main.asyncAfter(deadline: .now() + warmUp) {
                    guard self.phase == .starting, self.recorder === engine else { return }
                    NSSound(named: "Tink")?.play() // the level bars and a tick: speak now
                    self.set(.recording)
                }
            }
        }
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            stopServer()
            return set(.idle, message: "Recording failed: \(error.localizedDescription)")
        }
        recorder = engine
        pcm = Data()
        ready = nil
        set(.starting)
        // The silence timeouts run only once the tick played: a mic that never gives sound would hang here.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.silenceSeconds) {
            guard self.phase == .starting, self.recorder === engine else { return }
            self.cancel(message: "Microphone gave no sound, recording cancelled")
        }
    }

    /// 16 kHz mono 16-bit: what whisper-server and `level` take.
    private static let pcmFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!

    /// One microphone buffer as 16 kHz mono 16-bit PCM. The converter keeps the resampler's state between buffers.
    private static func convert(_ buffer: AVAudioPCMBuffer, _ converter: AVAudioConverter) -> Data {
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * 16000 / buffer.format.sampleRate) + 16
        guard let output = AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: capacity) else { return Data() }
        var fed = false
        converter.convert(to: output, error: nil) { _, status in
            if fed {
                status.pointee = .noDataNow
                return nil
            }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        guard let samples = output.int16ChannelData?[0] else { return Data() }
        return Data(bytes: samples, count: Int(output.frameLength) * 2)
    }

    /// Stops the microphone after a short tail; recordingEnded runs after the buffers already on their way to main.
    /// engine.stop() drops the audio still in the pipeline (about 0.1 s) and the last syllable with it: a live
    /// "Привіт, як справи" ended mid-word and came out "…справа". ffmpeg wrote that audio out on SIGINT.
    /// A cancel stops at once.
    /// ponytail: a fixed 0.3 s tail, it adds 0.3 s before the text; shorten it if the ends stay whole.
    private func stopRecording() {
        guard let engine = recorder, !stopping else { return }
        stopping = true
        // whisper-server takes one request at a time and drops one whose client is gone. The tail gives it the
        // time for that, so the final text doesn't wait for a preview. A preview with all the speech goes on:
        // its text is the final one.
        if cancelled || !previewIsWhole(pcm) {
            preview?.terminate()
            preview = nil
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (cancelled ? 0 : Self.tailSeconds)) {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            DispatchQueue.main.async {
                self.stopping = false
                self.recordingEnded()
            }
        }
    }

    private func recordingEnded() {
        recorder = nil
        if cancelled {
            cancelled = false
            pcm = Data()
            stopServer()
            defer { cancelMessage = nil }
            return set(.idle, message: cancelMessage)
        }
        logger.notice("Recording ended, \(self.pcm.count) bytes")
        guard !pcm.isEmpty else {
            stopServer()
            return set(.idle, message: "Recording failed: no audio")
        }
        set(.transcribing)
        let audio = pcm
        pcm = Data()
        if preview != nil, previewIsWhole(audio) {
            awaited = audio // nextPreview goes on with finish(audio)
        } else {
            preview?.terminate() // speech came in the tail
            preview = nil
            finish(audio)
        }
    }

    /// Types the text of the whole recording: the last preview's when no speech came after it, else a new one.
    private func finish(_ audio: Data) {
        if let ready, !ready.cut, Self.covers(ready.bytes, audio) {
            logger.notice("Final text from the preview of \(ready.bytes) bytes")
            return finish(ready.text, ready.language, nil)
        }
        let server = self.server, cloudKey = self.cloudKey
        DispatchQueue.global().async {
            let (text, language, error) = cloudKey.map { self.transcribeInCloud(audio, $0) } ?? self.transcribe(audio, server)
            DispatchQueue.main.async { self.finish(text, language, error) }
        }
    }

    private func finish(_ text: String, _ language: String, _ error: String?) {
        stopServer()
        if error == nil, !text.isEmpty { lastLanguage = language }
        if cancelled {
            cancelled = false
            return set(.idle)
        }
        if let error { return set(.idle, message: error) }
        if text.isEmpty { return set(.idle, message: "No speech heard") }
        guard translator == "claude", let request = Vocabulary.translateRequest(text) else { return deliver(text) }
        translate(request, vocabulary.translatePrompt())
    }

    /// Types the final text, or copies it when BarKit may not type.
    private func deliver(_ text: String, problem: String? = nil) {
        guard AXIsProcessTrusted() else {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            let copied = "Copied. Allow Accessibility for BarKit to type"
            return set(.idle, message: problem.map { $0 + ". " + copied } ?? copied)
        }
        type(text)
        set(.idle, message: problem)
    }

    private static let translateSeconds: TimeInterval = 20
    /// The `claude` of the translation in work, for a cancel to stop. Main thread only.
    private var translation: Process?
    /// The user stopped the translation in work with the dictation key.
    private var translationSkipped = false

    /// Translates the text into English with Claude Code (`claude -p`, with the user's own login there) and
    /// delivers the answer. A failed translation delivers the text as spoken, so the dictation isn't lost.
    private func translate(_ text: String, _ prompt: String) {
        // Files, not pipes and arguments: a pipe is read to its end, which never comes while a process that
        // `claude` left behind holds it, and arguments show the dictation to every process in `ps`.
        let folder = NSTemporaryDirectory() + "barkit-translate-\(UUID().uuidString)"
        let files = ["in", "out", "err"].map { folder + "/" + $0 }
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        for (file, contents) in zip(files, ["<dictation>\(text)</dictation>", "", ""]) {
            FileManager.default.createFile(atPath: file, contents: Data(contents.utf8))
        }
        // No tools, MCP servers, skills or settings: hooks and CLAUDE.md of the user would get into every
        // translation. Not `--bare`: it reads no claude.ai login. `~/.local/bin` is where Claude Code installs.
        let process = Self.shell(
            "PATH=\"$HOME/.local/bin:$PATH\"; exec claude -p --model haiku --tools '' --strict-mcp-config --disable-slash-commands --no-session-persistence --setting-sources '' --system-prompt \"$1\"",
            [prompt]
        )
        process.standardInput = FileHandle(forReadingAtPath: files[0])
        process.standardOutput = FileHandle(forWritingAtPath: files[1])
        process.standardError = FileHandle(forWritingAtPath: files[2])
        process.currentDirectoryURL = URL(fileURLWithPath: folder)
        process.terminationHandler = { process in
            let read = { (file: String) in (try? String(contentsOfFile: file, encoding: .utf8)) ?? "" }
            let (output, error) = (read(files[1]), read(files[2]))
            try? FileManager.default.removeItem(atPath: folder)
            DispatchQueue.main.async { self.translated(text, output, error, process) }
        }
        do { try process.run() } catch {
            try? FileManager.default.removeItem(atPath: folder)
            return deliver(text, problem: "Not translated: cannot run Claude Code: \(error.localizedDescription)")
        }
        translation = process
        // SIGKILL: `claude` has nothing to save, and a SIGTERM it ignores would leave dictation stuck.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.translateSeconds) {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }

    private func translated(_ text: String, _ output: String, _ error: String, _ process: Process) {
        translation = nil
        let skipped = translationSkipped
        translationSkipped = false
        if cancelled {
            cancelled = false
            return set(.idle)
        }
        if skipped { return deliver(text) }
        // One line, as the Whisper text is: a line break would press Return in the frontmost app.
        let answer = output
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "(?<!\\.)\\.$", with: "", options: .regularExpression)
        logger.notice("claude exited \(process.terminationStatus): \(text.count) characters in, \(answer.count) out")
        var problem: String?
        if process.terminationReason == .uncaughtSignal {
            problem = "Claude Code took over \(Int(Self.translateSeconds)) s"
        } else if process.terminationStatus != 0 || answer.isEmpty {
            // `claude -p` prints some problems, such as a missing login, to stdout.
            let said = Self.tail(error + " " + answer)
            problem = said.isEmpty ? "Claude Code gave no answer" : said
        } else if answer.count > text.count * 3 + 40 {
            // ponytail: a length check, not a language check. A much longer answer is the model replying to
            // the text and not translating it.
            problem = "the answer was not a translation"
        }
        deliver(problem == nil ? answer : text, problem: problem.map { "Not translated: " + $0 })
    }

    /// True when the first `bytes` of the audio hold all its speech: from 0.3 s before that point on there is
    /// at most 0.1 s of sound, such as the click of the dictation key.
    private static func covers(_ bytes: Int, _ audio: Data) -> Bool {
        var loud = 0
        var start = max(bytes - 9600, 0)
        while start < audio.count, loud < 3 {
            let end = min(start + 1600, audio.count) // 50 ms
            if level(audio[start..<end]) >= quietLevel { loud += 1 }
            start = end
        }
        return loud < 3
    }

    /// True when the preview in work takes the recording from its start and no speech came after that.
    private func previewIsWhole(_ audio: Data) -> Bool {
        previewBytes <= Self.previewSeconds * 32000 && Self.covers(previewBytes, audio)
    }

    /// The user paused: don't wait for a preview that started before the last words. One in work for over 1 s
    /// ends soon, and stopping it at every short pause would never show a text.
    private func previewPause() {
        if preview != nil, !Self.covers(previewBytes, pcm), Date().timeIntervalSince(previewStart) < 1 {
            preview?.terminate()
            preview = nil
        }
        nextPreview()
    }

    /// Transcribes the recording so far for `onPreview`, then starts over with the audio that came meanwhile.
    /// A failed preview is skipped: only the final transcription reports problems. The cloud has no
    /// preview: each one would be a paid upload of the same speech.
    private func nextPreview() {
        guard showsPreview, cloudKey == nil, phase == .recording, !stopping, preview == nil, let engine = recorder else { return }
        func again(after delay: TimeInterval) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                if self.recorder === engine { self.nextPreview() }
            }
        }
        // The model is still loading, or there is under 1 s of audio.
        guard pcm.count >= 32000, FileManager.default.fileExists(atPath: Self.socket) else { return again(after: 0.2) }
        // Silence since the last preview: its text is complete.
        if let ready, Self.covers(ready.bytes, pcm) { return again(after: 0.2) }
        let bytes = pcm.count, language = self.language
        let cut = pcm.count > Self.previewSeconds * 32000
        let wav = NSTemporaryDirectory() + "barkit-preview-\(UUID().uuidString).wav"
        // Whisper sometimes repeats itself on a phrase cut in the middle, for up to 7 s: give up after 4 s.
        let process = Self.curl(wav, language: language, prompt: prompt(language == "auto" ? "uk" : language), maxSeconds: 4)
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard FileManager.default.createFile(atPath: wav, contents: Self.wav(pcm.suffix(Self.previewSeconds * 32000))),
              (try? process.run()) != nil else {
            try? FileManager.default.removeItem(atPath: wav)
            return again(after: 1)
        }
        preview = process
        previewBytes = bytes
        previewStart = Date()
        DispatchQueue.global().async {
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            try? FileManager.default.removeItem(atPath: wav)
            let json = process.terminationStatus == 0 ? (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] : nil
            DispatchQueue.main.async {
                guard self.preview === process else { return } // stopped meanwhile
                self.preview = nil
                let text = json.map(self.text) ?? ""
                if !text.isEmpty {
                    self.ready = (text, language == "auto" ? json?["language"] as? String ?? language : language, bytes, cut)
                    if self.showsPreview { self.onPreview?(cut ? "…" + text : text) }
                }
                if let audio = self.awaited {
                    self.awaited = nil
                    return self.finish(audio)
                }
                again(after: 0.2)
            }
        }
    }

    /// Starts whisper-server with the model; it loads while the user speaks. Returns a problem or nil.
    private func startServer() -> String? {
        guard let model = whisperModel() else {
            return downloading == nil ? "No Whisper model in ~/.local/share/whisper-cpp" : "Downloading the Whisper model, try again later"
        }
        try? FileManager.default.removeItem(atPath: Self.socket)
        // ponytail: `-l en` also turns Ukrainian speech into English text. large-v3-turbo ignores `-tr`
        // (it was never trained to translate); a full large-v3 model with `-l auto -tr` translates better.
        let process = Self.shell(
            "exec whisper-server --host \"$1\" --vad --vad-model \"$2\" -m \"$3\" -l \"$4\" -nt -nlp",
            [Self.socket, Self.vadModel, model, language]
        )
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return "Cannot start whisper-server: \(error.localizedDescription)" }
        server = process
        return nil
    }

    /// A BarKit killed during a recording (pkill in install.sh, a crash) exits without deinit, and its
    /// whisper-server keeps running with about 1.75 GB. SIGKILL: the old server must not remove the socket
    /// file of a new one on its way out.
    private static func killLeftoverServer() {
        let pkill = Process()
        pkill.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        pkill.arguments = ["-9", "-f", "whisper-server --host \(socket) "]
        try? pkill.run()
        pkill.waitUntilExit()
    }

    private func stopServer() {
        server?.terminate()
        server = nil
        try? FileManager.default.removeItem(atPath: Self.socket)
    }

    /// Sends the recording to whisper-server and waits for the text. Runs off the main thread.
    private func transcribe(_ chunk: Data, _ server: Process?) -> (text: String, language: String, error: String?) {
        // The server opens its socket after it loads the model.
        let deadline = Date().addingTimeInterval(30)
        while !FileManager.default.fileExists(atPath: Self.socket) {
            guard let server, server.isRunning, Date() < deadline else {
                let status = server.map { $0.isRunning ? -1 : $0.terminationStatus } ?? -1
                return ("", language, status == 127 ? "whisper-server not found: brew install whisper-cpp" : "whisper-server didn't start (\(status))")
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        let wav = NSTemporaryDirectory() + "barkit-dictation-\(UUID().uuidString).wav"
        defer { try? FileManager.default.removeItem(atPath: wav) }
        guard FileManager.default.createFile(atPath: wav, contents: Self.wav(chunk)) else {
            return ("", language, "Cannot write \(wav)")
        }
        // ponytail: one pass, a second one costs 1.5 s. "auto" goes with the Ukrainian prompt: Whisper often
        // hears Ukrainian as Russian, and the prompt keeps the text Ukrainian, while English and Russian speech
        // stay as they are. A fixed `uk` breaks English instead ("Чеки гид статус").
        // Whisper pads every recording to a 30 s window. A 15 s window (audio_ctx 768) took 0.75 s instead of
        // 1.5 s but garbled short Ukrainian phrases in live use ("Праві текспра" for "Привіт, як справи"), so
        // the whole window stays.
        let first = inference(wav, language: language, prompt: prompt(language == "auto" ? "uk" : language))
        guard let json = first.json else { return ("", language, first.error) }
        // The server runs with -nlp: the probabilities of all languages cost 0.7 s. `language` still names the
        // detected one, as a word: "ukrainian".
        let spoken = language == "auto" ? json["language"] as? String ?? language : language
        logger.notice("Language \(spoken, privacy: .public)")
        let cleaned = text(json)
        logger.notice("\(chunk.count) bytes in, \(cleaned.count) characters out")
        return (cleaned, spoken, nil)
    }

    /// Sends the recording to OpenAI and waits for the text. Runs off the main thread.
    private func transcribeInCloud(_ audio: Data, _ key: String) -> (text: String, language: String, error: String?) {
        // No VAD here: a recording without speech would cost money and could come back as made-up words.
        guard !Self.covers(0, audio) else { return ("", language, nil) }
        let (json, error) = OpenAITranscriber.transcribe(Self.wav(audio), language: language, terms: vocabulary.terms, key: key)
        guard let json else { return ("", language, error ?? "OpenAI gave no answer") }
        let detected = (json["languages"] as? [[String: Any]])?.first?["code"] as? String
        let text = self.text(json)
        logger.notice("OpenAI: \(audio.count) bytes in, \(text.count) characters out")
        return (text, language == "auto" ? detected ?? language : language, nil)
    }

    /// The clean text of a whisper-server or OpenAI answer, with the vocabulary's replacements made.
    private func text(_ json: [String: Any]) -> String {
        let clean = (json["text"] as? String ?? "")
            .replacingOccurrences(of: "\\[[A-Z_ ]+\\]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
            // Whisper closes every recording with a period. "?", "!" and "..." stay.
            .replacingOccurrences(of: "(?<!\\.)\\.$", with: "", options: .regularExpression)
        return vocabulary.apply(to: clean)
    }

    /// The curl of one request to whisper-server, not started yet. `maxSeconds` 0 is no limit.
    private static func curl(_ wav: String, language: String, prompt: String, maxSeconds: Int = 0) -> Process {
        shell(
            "exec curl -sS --fail-with-body --max-time \"$5\" --unix-socket \"$1\" http://localhost/inference -F \"file=@$2\" --form-string response_format=verbose_json --form-string \"language=$3\" --form-string \"prompt=$4\"",
            [socket, wav, language, prompt, String(maxSeconds)]
        )
    }

    /// One request to whisper-server: its verbose JSON answer, or a problem.
    private func inference(_ wav: String, language: String, prompt: String) -> (json: [String: Any]?, error: String?) {
        let process = Self.curl(wav, language: language, prompt: prompt)
        let output = Pipe(), errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        do { try process.run() } catch {
            return (nil, "Cannot run curl: \(error.localizedDescription)")
        }
        // Read both pipes before waiting: a full pipe would block curl.
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let error = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        process.waitUntilExit()
        logger.notice("curl exited \(process.terminationStatus), language \(language, privacy: .public)")
        let text = String(data: data, encoding: .utf8) ?? ""
        if process.terminationStatus != 0 { return (nil, "Transcription failed: " + Self.tail(error + text)) }
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return (nil, "Transcription failed: " + Self.tail(text))
        }
        return (json, nil)
    }

    /// A Ukrainian or Russian prompt keeps English terms. It pulls English speech toward that language, so
    /// English goes without it. The config's terms come last.
    private func prompt(_ language: String) -> String {
        vocabulary.prompt(language).text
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
        // Screen Sharing sends the remote Mac key codes, not the Unicode string: each event comes out as "a".
        // It syncs the clipboard, so paste there.
        if let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == "com.apple.ScreenSharing" {
            return paste(text, source, app)
        }
        // One event carries at most 20 UTF-16 units; whole characters keep surrogate pairs together.
        var chunks = [""]
        for character in text {
            if chunks[chunks.count - 1].utf16.count + character.utf16.count > 20 { chunks.append("") }
            chunks[chunks.count - 1].append(character)
            // A terminal types only the space of an event that starts with one ("два,  дев'ять" for
            // "два, три, …, дев'ять"), so a leading space goes alone.
            if character.isWhitespace, chunks[chunks.count - 1].count == 1 { chunks.append("") }
        }
        for chunk in chunks where !chunk.isEmpty {
            let units = Array(chunk.utf16)
            for keyDown in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: keyDown)
                event?.flags = []
                event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                event?.post(tap: .cghidEventTap)
            }
        }
    }

    /// Pastes the text with Command-V and then puts the old clipboard back.
    /// Screen Sharing tells the remote Mac about a new clipboard only when its window becomes active ("send
    /// promises" in its log), not when the clipboard changes. So BarKit takes the focus for a moment and gives
    /// it back; without that the remote Mac pastes its own clipboard.
    /// The running BarKit can't take the focus after a hot key: NSApp.activate and Accessibility's
    /// AXFrontmost both left it inactive. A fresh copy (`BarKit --refocus <pid>`, see main.swift) can.
    /// ponytail: fixed 0.3 s for the remote Mac to take the new clipboard (it takes ~10 ms on a LAN) and 2 s
    /// before the restore. Raise them if a slow link pastes the old clipboard.
    private func paste(_ text: String, _ source: CGEventSource?, _ app: NSRunningApplication) {
        let board = NSPasteboard.general
        let saved: [NSPasteboardItem] = board.pasteboardItems?.map { item in
            let copy = NSPasteboardItem()
            for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        } ?? []
        board.clearContents()
        board.setString(text, forType: .string)
        let ours = board.changeCount
        let refocus = Process()
        refocus.executableURL = Bundle.main.executableURL
        refocus.arguments = ["--refocus", String(app.processIdentifier)]
        refocus.terminationHandler = { [weak self] process in
            DispatchQueue.main.async {
                // Command-V would go to another app; the text stays on the clipboard to paste by hand.
                guard process.terminationStatus == 0 else {
                    self?.logger.error("Screen Sharing didn't get the focus back; the text is on the clipboard")
                    return
                }
                self?.logger.info("Screen Sharing paste: focus back, pressing Command-V")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { Self.pressCommandV(source, then: board, ours, saved) }
            }
        }
        do {
            try refocus.run()
        } catch {
            logger.error("Cannot start BarKit --refocus: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Presses Command-V, then puts the saved clipboard back.
    private static func pressCommandV(_ source: CGEventSource?, then board: NSPasteboard, _ ours: Int, _ saved: [NSPasteboardItem]) {
        // Screen Sharing ignores the flags of a key event and sends only the modifier keys it saw go
        // down, so press Command itself around V. The pauses let it send each key in turn.
        // The flags of a real left Command key, device bit NX_DEVICELCMDKEYMASK included: with
        // .maskCommand alone the remote Mac typed a capital V.
        let command = CGEventFlags(rawValue: CGEventFlags.maskCommand.rawValue | CGEventFlags.maskNonCoalesced.rawValue | 0x08)
        let keys: [(CGKeyCode, Bool, CGEventFlags)] = [
            (CGKeyCode(kVK_Command), true, command),
            (CGKeyCode(kVK_ANSI_V), true, command),
            (CGKeyCode(kVK_ANSI_V), false, command),
            (CGKeyCode(kVK_Command), false, .maskNonCoalesced),
        ]
        for (key, keyDown, flags) in keys {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: keyDown)
            // A modifier key goes as flagsChanged, like a real one; as keyDown Screen Sharing drops it.
            if key == CGKeyCode(kVK_Command) { event?.type = .flagsChanged }
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
            Thread.sleep(forTimeInterval: 0.03)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            // The user copied something meanwhile: keep it.
            guard board.changeCount == ours else { return }
            board.clearContents()
            if !saved.isEmpty { board.writeObjects(saved) }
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

    /// The chosen model; while it downloads, another one already here.
    private func whisperModel() -> String? {
        if model.isDownloaded { return model.path }
        downloadIfMissing()
        if let other = Model.allCases.first(where: \.isDownloaded) { return other.path }
        let any = (try? FileManager.default.contentsOfDirectory(atPath: Self.modelDir))?
            .sorted()
            .first { $0.hasPrefix("ggml-") && $0.hasSuffix(".bin") }
        return any.map { Self.modelDir + "/" + $0 }
    }

    private static func shell(_ script: String, _ arguments: [String]) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", shellPath + script, "sh"] + arguments
        return process
    }

    /// True while another Mac watches this one: launchd starts screensharingd for a session and it quits
    /// when the session ends. netstat can't tell: run from the app it prints no sockets at all.
    /// ponytail: runs pgrep, a few ms, on each press from idle.
    private static func screenIsShared() -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        process.arguments = ["-x", "screensharingd"]
        process.standardOutput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    private static func tail(_ text: String) -> String {
        String(text.trimmingCharacters(in: .whitespacesAndNewlines).suffix(120))
    }

    deinit {
        recorder?.stop()
        preview?.terminate()
        server?.terminate()
        removeHotKey()
    }
}
