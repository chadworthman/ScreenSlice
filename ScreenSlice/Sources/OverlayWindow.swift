import Cocoa

/// Full-screen transparent window that dims everything except the capture frame.
class OverlayWindow: NSWindow {
    let overlayView: OverlayContentView

    init(screen: NSScreen) {
        // Screen-local coordinates: (0,0) is this screen's bottom-left corner
        overlayView = OverlayContentView(frame: NSRect(origin: .zero, size: screen.frame.size))
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        setFrame(screen.frame, display: false)

        overlayView.overlayWindow = self
        contentView = overlayView

        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.level = .floating
        self.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        self.animationBehavior = .none
        self.ignoresMouseEvents = false
        self.acceptsMouseMovedEvents = true
    }

    func show() { orderFront(nil) }
    func hide() { orderOut(nil) }
}
