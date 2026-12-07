import Cocoa
import ServiceManagement

/// Manages the menu bar status item and dropdown menu.
@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var startStopItem: NSMenuItem?
    private var launchAtLoginItem: NSMenuItem?
    private var aspectRatioItems: [NSMenuItem] = []
    private var dimSlider: NSSlider?

    var onStartStop: (() -> Void)?
    var onAspectRatioChanged: ((_ presetIndex: Int) -> Void)?
    var onDimOpacityChanged: ((CGFloat) -> Void)?
    var onCheckPermissions: (() -> Void)?
    var onQuit: (() -> Void)?

    func setup(presetIndex: Int, dimOpacity: CGFloat) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem?.button?.image = NSImage(systemSymbolName: "rectangle.dashed", accessibilityDescription: "ScreenSlice")

        let menu = NSMenu()
        menu.delegate = self

        // Start/Stop — shows the global hotkey (⌃⌥⌘S)
        let startStop = item("Start Sharing", #selector(toggleSharing), key: "s")
        startStop.keyEquivalentModifierMask = [.control, .option, .command]
        menu.addItem(startStop)
        startStopItem = startStop

        menu.addItem(.separator())

        // Aspect ratio submenu
        let aspectMenu = NSMenu()
        aspectMenu.addItem(header("Landscape"))
        for (index, preset) in AspectPreset.all.enumerated() {
            if index == AspectPreset.portraitStart {
                aspectMenu.addItem(.separator())
                aspectMenu.addItem(header("Portrait"))
            }
            let presetItem = item(preset.name, #selector(selectAspectRatio(_:)))
            presetItem.tag = index
            aspectMenu.addItem(presetItem)
            aspectRatioItems.append(presetItem)
        }
        let aspectItem = NSMenuItem(title: "Aspect Ratio", action: nil, keyEquivalent: "")
        aspectItem.submenu = aspectMenu
        menu.addItem(aspectItem)
        setPreset(presetIndex)

        // Dim opacity slider
        let sliderContainer = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 46))
        let label = NSTextField(labelWithString: "Dim Effect")
        label.frame = NSRect(x: 14, y: 24, width: 172, height: 18)
        label.font = NSFont.menuFont(ofSize: 0)
        let slider = NSSlider(value: Double(dimOpacity), minValue: 0.0, maxValue: 0.8,
                              target: self, action: #selector(dimSliderChanged(_:)))
        slider.frame = NSRect(x: 22, y: 2, width: 164, height: 20)
        sliderContainer.addSubview(label)
        sliderContainer.addSubview(slider)
        dimSlider = slider
        let sliderItem = NSMenuItem()
        sliderItem.view = sliderContainer
        menu.addItem(sliderItem)

        menu.addItem(.separator())

        let login = item("Launch at Login", #selector(toggleLaunchAtLogin))
        menu.addItem(login)
        launchAtLoginItem = login
        menu.addItem(item("Check Permissions", #selector(checkPermissions)))

        menu.addItem(.separator())

        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        menu.addItem(item("ScreenSlice \(version) on GitHub", #selector(openGitHub)))
        menu.addItem(item("Quit ScreenSlice", #selector(quitApp), key: "q"))

        statusItem?.menu = menu
    }

    func updateSharingState(_ sharing: Bool) {
        startStopItem?.title = sharing ? "Stop Sharing" : "Start Sharing"
    }

    func setPreset(_ index: Int) {
        for (i, presetItem) in aspectRatioItems.enumerated() {
            presetItem.state = i == index ? .on : .off
        }
    }

    // MARK: - NSMenuDelegate

    /// Login item state can change in System Settings, so read it fresh.
    func menuWillOpen(_ menu: NSMenu) {
        launchAtLoginItem?.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    // MARK: - Actions

    @objc private func toggleSharing() { onStartStop?() }

    @objc private func selectAspectRatio(_ sender: NSMenuItem) {
        setPreset(sender.tag)
        onAspectRatioChanged?(sender.tag)
    }

    @objc private func dimSliderChanged(_ sender: NSSlider) {
        onDimOpacityChanged?(CGFloat(sender.doubleValue))
    }

    @objc private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't change Launch at Login"
            alert.informativeText = "\(error.localizedDescription)\n\nMove ScreenSlice to /Applications and try again."
            alert.runModal()
        }
    }

    @objc private func checkPermissions() { onCheckPermissions?() }

    @objc private func openGitHub() {
        NSWorkspace.shared.open(URL(string: "https://github.com/chadworthman/ScreenSlice")!)
    }

    @objc private func quitApp() { onQuit?() }

    // MARK: - Helpers

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let menuItem = NSMenuItem(title: title, action: action, keyEquivalent: key)
        menuItem.target = self
        return menuItem
    }

    private func header(_ title: String) -> NSMenuItem {
        let headerItem = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        headerItem.isEnabled = false
        return headerItem
    }
}
