import AppKit
import Carbon.HIToolbox
import Security

/// The cloud dictation model: sends a recording to OpenAI's gpt-transcribe. The API key lives in the login
/// Keychain, never in UserDefaults, in a file or on a command line.
enum OpenAITranscriber {
    static let model = "gpt-transcribe"
    static let endpoint = URL(string: "https://api.openai.com/v1/audio/transcriptions")!
    /// Terms to spell in English inside Ukrainian or Russian speech.
    private static let terms = ["GitHub", "commit", "push", "pull request", "git status", "worktree", "Herdr", "Claude", "Codex"]

    /// The language hints. In "auto" they are the languages of the Language menu.
    static func languages(_ language: String) -> [String] { language == "auto" ? ["uk", "en", "ru"] : [language] }
    /// The built-in terms, then the user's vocabulary terms, which go in every language.
    static func keywords(_ language: String, _ userTerms: [String] = []) -> [String] { (language == "en" ? [] : terms) + userTerms }

    /// Sends a WAV and waits for the JSON answer, or a problem. Runs off the main thread.
    static func transcribe(
        _ wav: Data, language: String, terms userTerms: [String] = [], key: String, endpoint: URL = endpoint
    ) -> (json: [String: Any]?, error: String?) {
        let boundary = "barkit-" + UUID().uuidString
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        field("model", model)
        field("response_format", "json")
        for code in languages(language) { field("languages[]", code) }
        for word in keywords(language, userTerms) { field("keywords[]", word) }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"dictation.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(wav)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var request = URLRequest(url: endpoint, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=" + boundary, forHTTPHeaderField: "Content-Type")

        // Ephemeral: no cache or cookies on disk.
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        var answer: (data: Data?, response: URLResponse?, error: Error?)
        let done = DispatchSemaphore(value: 0)
        session.uploadTask(with: request, from: body) { data, response, error in
            answer = (data, response, error)
            done.signal()
        }.resume()
        done.wait()

        if let error = answer.error { return (nil, "OpenAI: \(error.localizedDescription)") }
        let status = (answer.response as? HTTPURLResponse)?.statusCode ?? 0
        let json = answer.data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        // OpenAI's own message for 401 quotes a part of the key.
        if status == 401 { return (nil, "OpenAI rejected the API key") }
        guard status == 200, let json, json["text"] is String else {
            let message = (json?["error"] as? [String: Any])?["message"] as? String
            return (nil, "OpenAI error \(status)" + (message.map { ": " + $0.prefix(120) } ?? ""))
        }
        return (json, nil)
    }

    // MARK: - API key

    private static let item: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "com.barkit.app.openai",
        kSecAttrAccount: "api-key",
    ]

    /// Checks only that the item exists: it never reads the key, so macOS never asks for access.
    static var hasKey: Bool { SecItemCopyMatching(item as CFDictionary, nil) == errSecSuccess }

    static func key() -> String? {
        var result: CFTypeRef?
        let query = item.merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func save(_ key: String) -> OSStatus {
        let value = [kSecValueData: Data(key.utf8)]
        let status = SecItemUpdate(item as CFDictionary, value as CFDictionary)
        guard status == errSecItemNotFound else { return status }
        return SecItemAdd(item.merging(value) { $1 } as CFDictionary, nil)
    }

    /// Asks for the key and saves it. Returns true when a key is saved afterwards.
    static func askForKey() -> Bool {
        let saved = hasKey
        let alert = NSAlert()
        alert.messageText = "OpenAI API Key"
        alert.informativeText = "With the Cloud model, BarKit sends your recordings to OpenAI. OpenAI bills your account per minute of audio. BarKit keeps the key in your macOS Keychain."
        let field = KeyField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.placeholderString = saved ? "Saved. Paste a new key to replace it" : "sk-…"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        if saved { alert.addButton(withTitle: "Remove Key") }
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        let choice = alert.runModal()
        var status = errSecSuccess
        if choice == .alertFirstButtonReturn {
            let key = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty { status = save(key) }
        } else if choice == .alertThirdButtonReturn {
            status = SecItemDelete(item as CFDictionary)
        }
        if status != errSecSuccess {
            let failure = NSAlert()
            failure.messageText = "Keychain error"
            failure.informativeText = SecCopyErrorMessageString(status, nil) as String? ?? "\(status)"
            failure.runModal()
        }
        return hasKey
    }

    /// BarKit has no Edit menu, so ⌘V, ⌘A and ⌘X do nothing in a plain field. Key codes: they work in every layout.
    private final class KeyField: NSSecureTextField {
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            let actions: [Int: Selector] = [
                kVK_ANSI_V: #selector(NSText.paste(_:)),
                kVK_ANSI_A: #selector(NSText.selectAll(_:)),
                kVK_ANSI_X: #selector(NSText.cut(_:)),
            ]
            if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
               let action = actions[Int(event.keyCode)], NSApp.sendAction(action, to: nil, from: self) { return true }
            return super.performKeyEquivalent(with: event)
        }
    }
}
