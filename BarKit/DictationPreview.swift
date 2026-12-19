import AppKit

/// A small panel at the bottom of the screen with the text recognized so far. It never takes the focus or
/// clicks, so the dictated text still goes to the frontmost app.
final class DictationPreview {
    private static let width: CGFloat = 640
    private static let padding: CGFloat = 16
    /// About four lines. The start of a longer text goes away: the newest words matter.
    private static let maxCharacters = 260

    private let label = NSTextField(wrappingLabelWithString: "")
    private lazy var panel: NSPanel = {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        let background = NSVisualEffectView()
        // .hudWindow turns light gray over a white page, and the white text is hard to read on it.
        background.material = .windowBackground
        background.state = .active
        // A layer's corner radius doesn't cut the blur behind the window: its square corners stay visible.
        background.maskImage = Self.roundedMask(radius: 12)
        label.font = .systemFont(ofSize: 16)
        label.isSelectable = false
        background.addSubview(label)
        panel.contentView = background
        return panel
    }()

    /// A rounded rectangle that stretches to any size and keeps its corners.
    private static func roundedMask(radius: CGFloat) -> NSImage {
        let side = 2 * radius + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }

    /// Shows the text, or hides the panel when there is none.
    func show(_ text: String) {
        guard !text.isEmpty, let screen = NSScreen.main else { return panel.orderOut(nil) }
        label.stringValue = Self.newest(text)
        let textWidth = Self.width - 2 * Self.padding
        let height = ceil(label.sizeThatFits(NSSize(width: textWidth, height: .greatestFiniteMagnitude)).height)
        let area = screen.visibleFrame
        panel.setFrame(
            NSRect(x: area.midX - Self.width / 2, y: area.minY + 12, width: Self.width, height: height + 2 * Self.padding),
            display: true
        )
        label.frame = NSRect(x: Self.padding, y: Self.padding, width: textWidth, height: height)
        panel.orderFrontRegardless()
    }

    /// The end of a long text, from a whole word.
    private static func newest(_ text: String) -> String {
        guard text.count > maxCharacters else { return text }
        return "…" + text.suffix(maxCharacters).drop { !$0.isWhitespace }
    }
}
