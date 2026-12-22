import Foundation
import OSLog

/// Reads and changes the pmset disablesleep setting, which keeps the Mac awake even with the lid closed.
/// macOS stores it once for the whole system: pmset accepts -c, but the setting also applies on battery.
/// It outlives BarKit and stays until something turns it off.
final class SystemSleepManager {
    enum Failure: Error {
        case canceled
        case failed(String)
    }

    /// Nil until the first check ends, or when pmset cannot be read.
    private(set) var isSleepDisabled: Bool?
    /// True while the administrator dialog is open or pmset runs.
    private(set) var isChanging = false
    var onStateChange: (() -> Void)?
    /// Called for errors only, not when the user cancels the administrator dialog.
    var onError: ((String) -> Void)?

    /// Serial: a refresh waits for a running change, so it cannot report the state from before it.
    private let queue = DispatchQueue(label: "com.barkit.app.system-sleep", qos: .userInitiated)
    private let logger = Logger(subsystem: "com.barkit.app", category: "SystemSleep")

    func refresh() {
        queue.async { [weak self] in
            let state = Self.readState()
            DispatchQueue.main.async { self?.apply(state) }
        }
    }

    func setSleepDisabled(_ disabled: Bool) {
        guard !isChanging else { return }
        isChanging = true
        onStateChange?()

        queue.async { [weak self] in
            let result = Self.runPmset(disabled: disabled)
            let state = Self.readState()
            DispatchQueue.main.async {
                guard let self else { return }
                self.isChanging = false
                self.apply(state)
                switch result {
                case .success where state != disabled:
                    self.report("pmset finished, but the setting did not change.")
                case .success:
                    self.logger.notice("disablesleep is now \(disabled ? 1 : 0)")
                case .failure(.canceled):
                    self.logger.notice("The administrator dialog was canceled")
                case .failure(.failed(let message)):
                    self.report(message)
                }
            }
        }
    }

    private func apply(_ state: Bool?) {
        if state == nil { logger.error("Cannot read SleepDisabled from pmset") }
        isSleepDisabled = state
        onStateChange?()
    }

    private func report(_ message: String) {
        logger.error("Cannot change disablesleep: \(message, privacy: .public)")
        onError?(message)
    }

    private static func readState() -> Bool? {
        guard let result = try? run("/usr/bin/pmset", ["-g"]), result.status == 0 else { return nil }
        return parseState(result.output)
    }

    /// pmset can leave the SleepDisabled line out when nobody has ever set it: that means off.
    static func parseState(_ output: String) -> Bool? {
        guard !output.isEmpty else { return nil }
        for line in output.split(separator: "\n") {
            let fields = line.split(whereSeparator: \.isWhitespace)
            if fields.first == "SleepDisabled", fields.count > 1 { return fields[1] == "1" }
        }
        return false
    }

    /// osascript rather than NSAppleScript, which would block the main thread while the dialog is open.
    private static func runPmset(disabled: Bool) -> Result<Void, Failure> {
        let command = "/usr/bin/pmset -c disablesleep \(disabled ? 1 : 0)"
        let prompt = "BarKit wants to \(disabled ? "prevent" : "allow") system sleep."
        let script = "do shell script \"\(command)\" with prompt \"\(prompt)\" with administrator privileges"
        do {
            let result = try run("/usr/bin/osascript", ["-e", script])
            if result.status == 0 { return .success(()) }
            let message = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            // -128 is userCanceledErr. The text before it is localized.
            if message.hasSuffix("(-128)") { return .failure(.canceled) }
            return .failure(.failed(message.isEmpty ? "osascript ended with status \(result.status)." : message))
        } catch {
            return .failure(.failed(error.localizedDescription))
        }
    }

    /// The output holds both stdout and stderr.
    private static func run(_ path: String, _ arguments: [String]) throws -> (status: Int32, output: String) {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}
