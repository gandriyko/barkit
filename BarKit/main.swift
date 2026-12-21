import AppKit

let application = NSApplication.shared

// `BarKit --refocus <pid>`: take the focus, give it to <pid>, exit 0 once <pid> is frontmost. A running BarKit
// can't take the focus after a hot key (macOS lets an app activate after a click in it or a fresh launch),
// so dictation into Screen Sharing starts a fresh copy for this. See DictationManager.paste.
let arguments = CommandLine.arguments
if arguments.count == 3, arguments[1] == "--refocus", let pid = pid_t(arguments[2]),
   let target = NSRunningApplication(processIdentifier: pid) {
    application.setActivationPolicy(.accessory)
    let deadline = Date().addingTimeInterval(3)
    var tookFocus = false
    func step() {
        if tookFocus, NSWorkspace.shared.frontmostApplication == target { exit(0) }
        if Date() > deadline { exit(1) }
        if !tookFocus, application.isActive {
            tookFocus = true
            target.activate()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: step)
    }
    DispatchQueue.main.async {
        application.activate(ignoringOtherApps: true)
        step()
    }
    application.run()
}

let appDelegate = AppDelegate()

application.setActivationPolicy(.accessory)
application.delegate = appDelegate
application.run()
