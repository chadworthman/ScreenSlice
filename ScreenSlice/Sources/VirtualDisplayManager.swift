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
    private var settleTimer: Timer?
    private var screenObserver: NSObjectProtocol?
    /// Physical displays' modes from just before the virtual display appeared.
    private var physicalModes: [CGDirectDisplayID: Int32] = [:]

    /// Largest size any preset needs (16:9 → 1920 wide, 9:16 → 1920 tall).
    private static let maxPixels: UInt32 = 1920
    /// Fixed identity, so macOS keeps one saved configuration per display combination.
    private static let vendorID: UInt32 = 0x5C01

    func createDisplay(width: Int, height: Int) {
        tearDown()
        physicalModes = Self.currentPhysicalModes()

        let descriptor = CGVirtualDisplayDescriptor()
        descriptor.setDispatchQueue(DispatchQueue.main)
        descriptor.name = "ScreenSlice"
        descriptor.maxPixelsWide = Self.maxPixels
        descriptor.maxPixelsHigh = Self.maxPixels
        // Physical size in mm — large enough to avoid HiDPI scaling
        descriptor.sizeInMillimeters = CGSize(width: 600, height: 340)
        descriptor.productID = Self.vendorID
        descriptor.vendorID = Self.vendorID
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
        settle()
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
        settleTimer?.invalidate()
        settleTimer = nil
        physicalModes = [:]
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

    /// Polls while the new display settles: attaches the render window as
    /// soon as the display is an NSScreen (~0.1 s; gives up after 5 s), and
    /// for the first 3 s undoes any mode change macOS makes to physical displays.
    private func settle() {
        let start = Date()
        settleTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.settleTick(elapsed: Date().timeIntervalSince(start)) }
        }
        settleTick(elapsed: 0)
    }

    private func settleTick(elapsed: TimeInterval) {
        let attached = attachRenderWindow()
        if elapsed < 3 { restorePhysicalModes() }
        if !attached && elapsed > 5 { ssLog("ERROR: Virtual display never appeared as a screen") }
        if (attached && elapsed >= 3) || elapsed > 5 {
            settleTimer?.invalidate()
            settleTimer = nil
            physicalModes = [:]
        }
    }

    /// Adding a display makes macOS apply the saved settings for that display
    /// combination, or defaults if it has none: e.g. a MacBook set to 60 Hz
    /// jumps to 120 Hz, and the panel blanks. Set it back and save it as
    /// permanent, so macOS remembers it for this combination and the
    /// flash doesn't come back.
    private func restorePhysicalModes() {
        for (id, modeID) in physicalModes {
            guard let current = CGDisplayCopyDisplayMode(id), current.ioDisplayModeID != modeID else { continue }
            physicalModes[id] = nil // once per display; don't fight the user
            let options = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
            guard let modes = CGDisplayCopyAllDisplayModes(id, options) as? [CGDisplayMode],
                  let original = modes.first(where: { $0.ioDisplayModeID == modeID }) else { continue }
            var config: CGDisplayConfigRef?
            CGBeginDisplayConfiguration(&config)
            CGConfigureDisplayWithDisplayMode(config, id, original, nil)
            let result = CGCompleteDisplayConfiguration(config, .permanently)
            ssLog("Display \(id) changed to \(current.width)x\(current.height)@\(Int(current.refreshRate)); restored \(original.width)x\(original.height)@\(Int(original.refreshRate)) (\(result.rawValue))")
        }
    }

    private static func currentPhysicalModes() -> [CGDirectDisplayID: Int32] {
        var count: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        CGGetOnlineDisplayList(16, &ids, &count)
        var modes: [CGDirectDisplayID: Int32] = [:]
        for id in ids.prefix(Int(count)) where CGDisplayVendorNumber(id) != vendorID {
            if let mode = CGDisplayCopyDisplayMode(id) { modes[id] = mode.ioDisplayModeID }
        }
        return modes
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
