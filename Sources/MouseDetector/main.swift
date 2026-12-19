import AppKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var monitor: DeviceMonitor?
    private let menu = NSMenu()

    private let statusLine = NSMenuItem(title: "Starting…", action: nil, keyEquivalent: "")
    private let mouseLine = NSMenuItem(title: "Mouse: none", action: nil, keyEquivalent: "")
    private let trackpadLine = NSMenuItem(title: "Trackpad: none", action: nil, keyEquivalent: "")
    private let scrollLine = NSMenuItem(title: "Natural scrolling: —", action: nil, keyEquivalent: "")
    private let launchAtLoginItem = NSMenuItem(
        title: "Launch at Login",
        action: #selector(toggleLaunchAtLogin),
        keyEquivalent: ""
    )

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        configureMenu()
        configureStatusItem()

        monitor = DeviceMonitor { [weak self] snapshot in
            self?.apply(snapshot)
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )

        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleScrollPreferenceChanged),
            name: Notification.Name("SwipeScrollDirectionDidChangeNotification"),
            object: nil
        )

        if let snapshot = monitor?.snapshot {
            apply(snapshot)
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        monitor?.refreshNow()
        refreshMenu()
    }

    private func configureStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "computermouse", accessibilityDescription: "MouseDetector")
        item.button?.image?.isTemplate = true
        item.menu = menu
        statusItem = item
    }

    private func configureMenu() {
        menu.delegate = self
        for item in [statusLine, mouseLine, trackpadLine, scrollLine] {
            item.isEnabled = false
            menu.addItem(item)
        }
        menu.addItem(.separator())
        launchAtLoginItem.target = self
        menu.addItem(launchAtLoginItem)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit MouseDetector", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        refreshMenu()
    }

    private func apply(_ snapshot: PointingSnapshot) {
        if let desired = snapshot.desiredNaturalScrolling {
            ScrollController.setNaturalScrolling(desired)
        }
        refreshMenu()
    }

    private func refreshMenu() {
        let snapshot = monitor?.snapshot ?? DeviceMonitor.currentSnapshot()
        let natural = ScrollController.naturalScrollingEnabled

        if snapshot.mouseConnected {
            statusLine.title = "Mouse connected — natural scrolling off"
            statusItem?.button?.image = NSImage(systemSymbolName: "computermouse.fill", accessibilityDescription: "Mouse connected")
        } else if snapshot.trackpadConnected {
            statusLine.title = "Trackpad only — natural scrolling on"
            statusItem?.button?.image = NSImage(systemSymbolName: "rectangle.and.hand.point.up.left", accessibilityDescription: "Trackpad only")
        } else {
            statusLine.title = "No mouse or trackpad detected"
            statusItem?.button?.image = NSImage(systemSymbolName: "questionmark.circle", accessibilityDescription: "No pointing device")
        }
        statusItem?.button?.image?.isTemplate = true

        mouseLine.title = deviceLine(label: "Mouse", devices: snapshot.mice)
        trackpadLine.title = deviceLine(label: "Trackpad", devices: snapshot.trackpads)
        scrollLine.title = "Natural scrolling: \(natural ? "On" : "Off")"
        launchAtLoginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off

        if !ScrollController.liveSwitchAvailable {
            scrollLine.title += " (logout may be required)"
        }
    }

    private func deviceLine(label: String, devices: [PointingDevice]) -> String {
        if devices.isEmpty { return "\(label): none" }
        return "\(label): \(devices.map(\.name).joined(separator: ", "))"
    }

    @objc private func handleWake() {
        monitor?.refreshNow()
    }

    @objc private func handleScrollPreferenceChanged() {
        refreshMenu()
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Could not update Launch at Login"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
        refreshMenu()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

if CommandLine.arguments.contains("--print-status") {
    MainActor.assumeIsolated {
        let snapshot = DeviceMonitor.currentSnapshot()
        print("mouseConnected=\(snapshot.mouseConnected)")
        print("trackpadConnected=\(snapshot.trackpadConnected)")
        print("mice=\(snapshot.mice.map(\.name).joined(separator: " | "))")
        print("trackpads=\(snapshot.trackpads.map(\.name).joined(separator: " | "))")
        if let desired = snapshot.desiredNaturalScrolling {
            print("desiredNaturalScrolling=\(desired)")
        } else {
            print("desiredNaturalScrolling=unchanged")
        }
        print("currentNaturalScrolling=\(ScrollController.naturalScrollingEnabled)")
        print("liveSwitchAvailable=\(ScrollController.liveSwitchAvailable)")
    }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
