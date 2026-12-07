import Cocoa
import CoreGraphics
import CGVirtualDisplayPrivate

/// Owns one virtual display per sharing session and mirrors captured frames
/// onto it. Resolution changes re-apply display settings instead of recreating
/// the display, so its ID stays the same and meeting apps keep sharing.
@MainActor
final class VirtualDisplayManager {
    private(set) var displayID: CGDirectDisplayID = 0
    var isActive: Bool { virtualDisplay != nil }

    private var virtualDisplay: CGVirtualDisplay?
    private var renderWindow: NSWindow?
    private var renderView: NSView?
    private var attachTimer: Timer?
    private var screenObserver: NSObjectProtocol?

    /// Largest size any preset needs (16:9 → 1920 wide, 9:16 → 1920 tall).
    private static let maxPixels: UInt32 = 1920

    func createDisplay(width: Int, height: Int) {
        tearDown()

        let descriptor = CGVirtualDisplayDescriptor()
        descriptor.setDispatchQueue(DispatchQueue.main)
        descriptor.name = "ScreenSlice"
        descriptor.maxPixelsWide = Self.maxPixels
        descriptor.maxPixelsHigh = Self.maxPixels
        // Physical size in mm — large enough to avoid HiDPI scaling
        descriptor.sizeInMillimeters = CGSize(width: 600, height: 340)
        descriptor.productID = 0x5C01
        descriptor.vendorID = 0x5C01
        descriptor.serialNum = 0x0001

        let display = CGVirtualDisplay(descriptor: descriptor)
        virtualDisplay = display
        displayID = display.displayID
        apply(width: width, height: height)

        // Keep the render window covering the display as its size changes
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.attachRenderWindow() }
        }
        waitForScreen()
    }

    /// Switches resolution in place. The display ID is unchanged.
    func setResolution(width: Int, height: Int) {
        guard virtualDisplay != nil else { return }
        apply(width: width, height: height)
    }

    func renderFrame(_ surface: IOSurface) {
        guard let view = renderView, let window = renderWindow else { return }
        view.layer?.contents = surface
        if window.alphaValue == 0 { window.alphaValue = 1 }
    }

    func tearDown() {
        attachTimer?.invalidate()
        attachTimer = nil
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        renderWindow?.orderOut(nil)
        renderWindow = nil
        renderView = nil
        virtualDisplay = nil
        displayID = 0
    }

    // MARK: - Private

    /// A single-mode settings list forces the display to exactly this size.
    private func apply(width: Int, height: Int) {
        let settings = CGVirtualDisplaySettings()
        settings.hiDPI = 0
        settings.modes = [CGVirtualDisplayMode(width: UInt(width), height: UInt(height), refreshRate: 60)]
        if virtualDisplay?.apply(settings) != true {
            ssLog("Failed to apply virtual display mode \(width)x\(height)")
        }
    }

    /// WindowServer registers a new display in ~0.1 s; poll briefly rather
    /// than waiting a fixed delay, and give up after 5 s.
    private func waitForScreen() {
        guard !attachRenderWindow() else { return }
        let deadline = Date().addingTimeInterval(5)
        attachTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.attachTick(deadline: deadline) }
        }
    }

    private func attachTick(deadline: Date) {
        if attachRenderWindow() {
            attachTimer?.invalidate()
            attachTimer = nil
        } else if Date() > deadline {
            attachTimer?.invalidate()
            attachTimer = nil
            ssLog("ERROR: Virtual display never appeared as a screen")
        }
    }

    /// Creates the render window, or resizes it to the display's current frame.
    /// Returns false if the display isn't an NSScreen yet.
    @discardableResult
    private func attachRenderWindow() -> Bool {
        guard virtualDisplay != nil,
              let screen = NSScreen.screens.first(where: { $0.displayID == displayID }) else {
            return false
        }

        if let window = renderWindow {
            if window.frame != screen.frame { window.setFrame(screen.frame, display: true) }
            return true
        }

        let window = NSWindow(contentRect: screen.frame, styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.setFrame(screen.frame, display: false)
        window.level = .normal
        window.backgroundColor = .black
        window.isOpaque = true
        window.animationBehavior = .none
        window.collectionBehavior = [.canJoinAllSpaces, .stationary]
        window.alphaValue = 0 // Hidden until the first frame arrives

        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.black.cgColor
        view.layer?.contentsGravity = .resizeAspect // no stretching mid-resize
        view.autoresizingMask = [.width, .height]
        window.contentView = view
        window.orderFront(nil)

        renderWindow = window
        renderView = view
        return true
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
    }
}
