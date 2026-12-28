import AppKit

/// A transparent, click-through window that shows a space's name in large text.
///
/// One of these lives on each desktop space. It stays visible on spaces you're not
/// looking at (so the name is baked into Mission Control's thumbnails) and fades out
/// on the space you're on, shortly after you arrive.
final class LabelWindow: NSPanel {
    let spaceID: UInt64
    private let labelView = LabelView()

    init(spaceID: UInt64, text: String, screen: NSScreen) {
        self.spaceID = spaceID
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        level = .statusBar
        // Deliberately NOT .canJoinAllSpaces / .stationary: the window belongs to one space.
        collectionBehavior = [.ignoresCycle, .fullScreenNone]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        canHide = false
        animationBehavior = .none
        contentView = labelView
        update(text: text, screen: screen)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func update(text: String, screen: NSScreen) {
        let frame = labelView.layout(text: text, screenSize: screen.frame.size)
        let origin = NSPoint(
            x: screen.frame.midX - frame.width / 2,
            y: screen.frame.midY - frame.height / 2
        )
        let newFrame = NSRect(origin: origin, size: frame)
        if newFrame != self.frame { setFrame(newFrame, display: true) }
    }
}

private final class LabelView: NSView {
    private var attributed = NSAttributedString()

    /// Picks a font size that is large enough to read in a Mission Control thumbnail
    /// and returns the window size needed to draw the text.
    func layout(text: String, screenSize: NSSize) -> NSSize {
        var fontSize = (screenSize.height * 0.16).rounded()
        let maxWidth = screenSize.width * 0.9
        var string = makeString(text, size: fontSize)
        while string.size().width > maxWidth && fontSize > 24 {
            fontSize -= 4
            string = makeString(text, size: fontSize)
        }
        attributed = string
        outline = makeOutline(text, size: fontSize)
        needsDisplay = true
        let size = string.size()
        let padding = fontSize * 0.3 // room for the outline and shadow
        return NSSize(width: ceil(size.width + padding * 2), height: ceil(size.height + padding * 2))
    }

    private var outline = NSAttributedString()

    private func makeString(_ text: String, size: CGFloat) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .heavy),
            .foregroundColor: NSColor.white,
        ])
    }

    /// Stroke-only copy drawn underneath the fill. System font glyphs are built from
    /// overlapping contours, so stroking the fill directly draws lines *inside* letters.
    /// Drawing a thick stroke first and the fill on top hides those inner lines and
    /// leaves only the outer half of the stroke visible.
    private func makeOutline(_ text: String, size: CGFloat) -> NSAttributedString {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.55)
        shadow.shadowBlurRadius = size * 0.12
        shadow.shadowOffset = .zero
        return NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .heavy),
            .strokeColor: NSColor.black.withAlphaComponent(0.85),
            .strokeWidth: 5, // positive = stroke only; % of font size, half of it shows outside
            .shadow: shadow,
        ])
    }

    override func draw(_ dirtyRect: NSRect) {
        let size = attributed.size()
        let point = NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2)
        outline.draw(at: point)
        attributed.draw(at: point)
    }
}
