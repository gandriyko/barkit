import AVFoundation

/// One dictation over a WebSocket to OpenAI's gpt-live-transcribe: the text comes while the user speaks, and the
/// final text after `finish`. Main thread only. Any problem ends the session: `finish` then gives nil, and the
/// caller uploads the whole recording instead.
final class OpenAILiveTranscriber {
    static let endpoint = URL(string: "wss://api.openai.com/v1/realtime?intent=transcription")!
    /// The only sample rate the API takes; recordings are 16 kHz.
    private static let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 24000, channels: 1, interleaved: true)!
    /// The wait for the final text after the end of the audio.
    private static let finishSeconds: TimeInterval = 10

    private let session = URLSession(configuration: .ephemeral, delegate: nil, delegateQueue: .main)
    private let socket: URLSessionWebSocketTask
    private let source: AVAudioFormat
    private let converter: AVAudioConverter?
    private var text = ""
    private var closed = false
    private var completion: ((String?) -> Void)?
    private let onText: (String) -> Void
    /// The reason of a failure, for the log.
    private(set) var problem: String?

    /// `source` is the format of the audio for `append`: 16-bit mono PCM.
    init(
        key: String, language: String, source: AVAudioFormat, endpoint: URL = endpoint, onText: @escaping (String) -> Void
    ) {
        self.source = source
        self.onText = onText
        converter = AVAudioConverter(from: source, to: Self.format)
        var request = URLRequest(url: endpoint)
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        socket = session.webSocketTask(with: request)
        socket.resume()
        var transcription: [String: Any] = [
            "model": "gpt-live-transcribe",
            "languages": OpenAITranscriber.languages(language),
        ]
        let keywords = OpenAITranscriber.keywords(language)
        if !keywords.isEmpty { transcription["keywords"] = keywords }
        send(["type": "session.update", "session": [
            "type": "transcription",
            "audio": ["input": [
                "format": ["type": "audio/pcm", "rate": 24000],
                "transcription": transcription,
                "turn_detection": NSNull(), // the model has no VAD: `finish` commits the whole recording
            ] as [String: Any]],
        ] as [String: Any]])
        receive()
    }

    deinit { session.invalidateAndCancel() }

    func append(_ pcm: Data) { append(pcm, last: false) }

    /// Ends the audio and gives the final text, or nil when the session failed.
    func finish(_ completion: @escaping (String?) -> Void) {
        guard !closed else { return completion(nil) }
        self.completion = completion
        append(Data(), last: true)
        send(["type": "input_audio_buffer.commit"])
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.finishSeconds) { [weak self] in
            self?.end(nil, problem: "no final text in \(Int(Self.finishSeconds)) s")
        }
    }

    /// Drops the session without a text.
    func cancel() {
        completion = nil
        end(nil, problem: nil)
    }

    private func end(_ text: String?, problem: String?) {
        guard !closed else { return }
        closed = true
        self.problem = problem
        socket.cancel(with: .normalClosure, reason: nil)
        let completion = self.completion
        self.completion = nil
        completion?(text)
    }

    private func append(_ pcm: Data, last: Bool) {
        guard !closed else { return }
        let audio = resample(pcm, last: last)
        if !audio.isEmpty { send(["type": "input_audio_buffer.append", "audio": audio.base64EncodedString()]) }
    }

    /// The converter keeps the resampler's state between calls; `last` also takes out the samples it still holds.
    private func resample(_ pcm: Data, last: Bool) -> Data {
        let frames = AVAudioFrameCount(pcm.count / 2)
        guard let converter, frames > 0 || last,
              let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: max(frames, 1)),
              let output = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: frames * 3 / 2 + 1024) else { return Data() }
        input.frameLength = frames
        if frames > 0, let samples = input.int16ChannelData?[0] {
            pcm.copyBytes(to: UnsafeMutableRawBufferPointer(start: samples, count: Int(frames) * 2))
        }
        var fed = frames == 0
        converter.convert(to: output, error: nil) { _, status in
            if fed {
                status.pointee = last ? .endOfStream : .noDataNow
                return nil
            }
            fed = true
            status.pointee = .haveData
            return input
        }
        guard let samples = output.int16ChannelData?[0] else { return Data() }
        return Data(bytes: samples, count: Int(output.frameLength) * 2)
    }

    /// Messages wait in order until the socket opens.
    private func send(_ event: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: event) else { return }
        socket.send(.string(String(decoding: data, as: UTF8.self))) { [weak self] error in
            if let error { self?.end(nil, problem: error.localizedDescription) }
        }
    }

    private func receive() {
        socket.receive { [weak self] result in
            guard let self, !self.closed else { return }
            switch result {
            case .failure(let error): self.end(nil, problem: error.localizedDescription)
            case .success(let message):
                if case .string(let string) = message { self.handle(Data(string.utf8)) }
                if !self.closed { self.receive() }
            }
        }
    }

    private func handle(_ data: Data) {
        guard let event = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        switch event["type"] as? String {
        case "conversation.item.input_audio_transcription.delta":
            text += event["delta"] as? String ?? ""
            onText(text)
        case "conversation.item.input_audio_transcription.completed":
            // One recording is one commit, so this is all of it.
            if completion != nil { end(event["transcript"] as? String, problem: nil) }
        case "conversation.item.input_audio_transcription.failed", "error":
            let error = event["error"] as? [String: Any]
            // OpenAI's own message for a wrong key quotes a part of it, and the problem goes to the log.
            let rejected = error?["code"] as? String == "invalid_api_key"
            end(nil, problem: rejected ? "OpenAI rejected the API key" : error?["message"] as? String ?? "unknown error")
        default: break
        }
    }
}
