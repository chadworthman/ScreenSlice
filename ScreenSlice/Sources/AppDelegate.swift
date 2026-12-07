import Cocoa
import OSLog
import ScreenCaptureKit

private let logger = Logger(subsystem: "com.chadworthman.screenslice", category: "app")

/// Public so messages are readable in Console / `log stream` (NSLog's are redacted).
func ssLog(_ message: String) {
    logger.notice("\(message, privacy: .public)")
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let menuBar = MenuBarController()
    private let virtualDisplay = VirtualDisplayManager()
    private let captureManager = ScreenCaptureManager()
    private let hotKey = GlobalHotKey()
    private var overlayWindow: OverlayWindow?

    private var isSharing = false
    private var isStarting = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        menuBar.setup(presetIndex: Preferences.presetIndex, dimOpacity: Preferences.dimOpacity)

        menuBar.onStartStop = { [weak self] in self?.toggleSharing() }
        hotKey.register { [weak self] in self?.toggleSharing() }

        menuBar.onAspectRatioChanged = { [weak self] index in
            self?.changeAspectRatio(presetIndex: index)
        }

        menuBar.onDimOpacityChanged = { [weak self] opacity in
            Preferences.dimOpacity = opacity
            self?.overlayWindow?.overlayView.dimOpacity = opacity
        }

        menuBar.onCheckPermissions = { Task { await Self.checkPermissions() } }

        menuBar.onQuit = { [weak self] in
            Task {
                await self?.stopSharing()
                NSApp.terminate(nil)
            }
        }

        captureManager.onFrameReceived = { [weak self] surface in
            Task { @MainActor in self?.virtualDisplay.renderFrame(surface) }
        }

        captureManager.onStopped = { [weak self] error in
            Task { await self?.handleStreamStopped(error) }
        }
    }

    // MARK: - Sharing Lifecycle

    private func toggleSharing() {
        Task { isSharing ? await stopSharing() : await startSharing() }
    }

    private func startSharing() async {
        guard !isSharing, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }

        // Share from the screen the mouse is on (the ultrawide, usually)
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main else {
            ssLog("ERROR: No screen found")
            return
        }
        let preset = Preferences.preset

        // 1. Overlay, with the last-used region (or a centered frame at 60% height)
        let overlay = OverlayWindow(screen: screen)
        let view = overlay.overlayView
        view.aspectRatio = preset.ratio
        view.dimOpacity = Preferences.dimOpacity
        let bounds = view.bounds
        let defaultHeight = bounds.height * 0.6
        let defaultRegion = NSRect(x: bounds.midX - defaultHeight * preset.ratio / 2,
                                   y: bounds.midY - defaultHeight / 2,
                                   width: defaultHeight * preset.ratio, height: defaultHeight)
        view.setRegion(Preferences.region(in: bounds) ?? defaultRegion)

        view.onRegionChanged = { [weak self] region in
            self?.captureManager.updateCaptureRect(region)
        }
        view.onRegionFinished = { region in
            Preferences.saveRegion(region, in: bounds)
        }
        overlay.show()
        overlayWindow = overlay

        // 2. Virtual display at the preset's resolution
        let size = preset.pixelSize
        virtualDisplay.createDisplay(width: size.width, height: size.height)
        ssLog("Virtual display \(size.width)x\(size.height), displayID=\(virtualDisplay.displayID)")

        // 3. Capture the region, scaled to the virtual display's size
        do {
            try await captureManager.startCapture(displayID: screen.displayID, rect: view.clearRegion,
                                                  outputSize: size, fps: 30)
            isSharing = true
            menuBar.updateSharingState(true)
            ssLog("Capture started")
        } catch {
            ssLog("Failed to start capture: \(error)")
            overlay.hide()
            overlayWindow = nil
            virtualDisplay.tearDown()
            showStartError(error)
        }
    }

    private func stopSharing() async {
        await captureManager.stopCapture()
        overlayWindow?.hide()
        overlayWindow = nil
        virtualDisplay.tearDown()
        isSharing = false
        menuBar.updateSharingState(false)
    }

    /// The system ended the stream. Clean up so the UI doesn't claim we're
    /// still sharing a frozen frame.
    private func handleStreamStopped(_ error: Error) async {
        guard isSharing else { return }
        await stopSharing()

        // Stopped from the macOS screen-sharing menu: the user meant it
        if (error as? SCStreamError)?.code == .userStopped { return }

        let alert = NSAlert()
        alert.messageText = "Sharing Stopped"
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }

    /// Switches resolution in place: the virtual display keeps its ID, so
    /// meeting apps carry on sharing.
    private func changeAspectRatio(presetIndex: Int) {
        Preferences.presetIndex = presetIndex
        let preset = Preferences.preset
        guard let view = overlayWindow?.overlayView else { return }

        view.aspectRatio = preset.ratio
        view.setRegion(view.clearRegion)
        Preferences.saveRegion(view.clearRegion, in: view.bounds)

        let size = preset.pixelSize
        ssLog("Aspect ratio \(preset.name) → \(size.width)x\(size.height)")
        virtualDisplay.setResolution(width: size.width, height: size.height)
        captureManager.setOutputSize(width: size.width, height: size.height)
        captureManager.updateCaptureRect(view.clearRegion)
    }

    // MARK: - Alerts

    private func showStartError(_ error: Error) {
        let alert = NSAlert()
        guard !CGPreflightScreenCaptureAccess() else {
            alert.messageText = "Couldn't Start Sharing"
            alert.informativeText = error.localizedDescription
            alert.runModal()
            return
        }
        alert.messageText = "Screen Recording Permission Required"
        alert.informativeText = "Enable ScreenSlice in System Settings → Privacy & Security → Screen Recording, then quit and relaunch it."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        }
    }

    private static func checkPermissions() async {
        let alert = NSAlert()
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            alert.messageText = "Permissions OK"
            alert.informativeText = "Screen Recording: Authorized\nDisplays: \(content.displays.count)"
        } catch {
            alert.messageText = "Permission Error"
            alert.informativeText = "Screen Recording: Denied\n\(error.localizedDescription)"
        }
        ssLog("\(alert.messageText): \(alert.informativeText)")
        alert.runModal()
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }
}
