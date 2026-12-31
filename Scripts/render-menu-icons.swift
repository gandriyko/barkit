import AppKit
// Renders the SF Symbols used in the menu to docs/menu-icons for the README.
// Usage: swift Scripts/render-menu-icons.swift docs/menu-icons
let out = CommandLine.arguments[1]
let names = [
    "pin", "mic", "exclamationmark.triangle",
    "slider.horizontal.3", "mic.fill", "speaker.wave.2.fill", "sun.max.fill",
    "moon", "sun.max", "sunset",
    "cup.and.saucer", "timer", "display", "laptopcomputer",
    "waveform.and.mic", "gearshape", "keyboard", "character.bubble", "cpu", "book", "translate",
    "globe", "computermouse", "hare", "cursorarrow.motionlines", "arrow.up.and.down",
    "power", "rectangle.portrait.and.arrow.right",
]
let canvas: CGFloat = 40
for n in names {
    let cfg = NSImage.SymbolConfiguration(pointSize: 28, weight: .regular)
    let sym = NSImage(systemSymbolName: n, accessibilityDescription: nil)!.withSymbolConfiguration(cfg)!
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(canvas), pixelsHigh: Int(canvas), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = sym.size
    let scale = min(canvas / s.width, canvas / s.height, 1)
    let w = s.width * scale, h = s.height * scale
    sym.draw(in: NSRect(x: (canvas - w) / 2, y: (canvas - h) / 2, width: w, height: h))
    NSColor(srgbRed: 0.53, green: 0.55, blue: 0.60, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: canvas, height: canvas).fill(using: .sourceAtop)
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/\(n).png"))
}

// The BarKit menu-bar icon, the same drawing as StatusBarController.logoImage().
let logo = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(canvas), pixelsHigh: Int(canvas), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: logo)
let zoom = NSAffineTransform()
zoom.scale(by: canvas / 18)
zoom.concat()
let letter = "B" as NSString
let attributes: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 17, weight: .heavy),
    .foregroundColor: NSColor(srgbRed: 0.53, green: 0.55, blue: 0.60, alpha: 1),
]
let size = letter.size(withAttributes: attributes)
letter.draw(at: NSPoint(x: (18 - size.width) / 2, y: (18 - size.height) / 2), withAttributes: attributes)
NSGraphicsContext.current?.compositingOperation = .destinationOut
let slash = NSBezierPath()
slash.lineWidth = 1.3
slash.lineCapStyle = .round
slash.move(to: NSPoint(x: 1, y: 5))
slash.line(to: NSPoint(x: 17, y: 12))
slash.stroke()
try! logo.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/barkit.png"))
