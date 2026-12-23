import AppKit
import os
import ServiceManagement
import SwiftUI

@main
struct LumaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuView()
                .environmentObject(delegate.state)
                .environmentObject(delegate.state.displays)
        } label: {
            Image(systemName: "sun.max")
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor lazy var state = AppState()

    @MainActor func applicationDidFinishLaunching(_ notification: Notification) {
        _ = state
    }

    @MainActor func applicationWillTerminate(_ notification: Notification) {
        state.displays.restoreOnQuit()
    }
}

/// App-wide settings and the keyboard integrations that act on the display model.
private let log = Logger(subsystem: "com.dinopuguh.luma", category: "keys")

@MainActor
final class AppState: ObservableObject {
    let displays = DisplayManager()
    private let defaults = UserDefaults.standard
    private var hotkeys: Hotkeys!
    private var keyTap: BrightnessKeyTap!
    private var permissionTimer: Timer?

    @Published var shortcutsEnabled: Bool {
        didSet {
            defaults.set(shortcutsEnabled, forKey: "shortcutsEnabled")
            hotkeys.isEnabled = shortcutsEnabled
        }
    }

    @Published var routeBrightnessKeys: Bool {
        didSet {
            defaults.set(routeBrightnessKeys, forKey: "routeBrightnessKeys")
            syncKeyTap()
            if routeBrightnessKeys && needsAccessibility { requestAccessibility() }
        }
    }

    @Published private(set) var needsAccessibility = false

    @Published var launchAtLogin: Bool {
        didSet {
            guard launchAtLogin != (SMAppService.mainApp.status == .enabled) else { return }
            do {
                if launchAtLogin { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSLog("Luma: launch at login change failed: \(error)")
                launchAtLogin = SMAppService.mainApp.status == .enabled
            }
        }
    }

    init() {
        // Brightness keys follow the pointer by default; it only needs Accessibility to be granted.
        defaults.register(defaults: ["shortcutsEnabled": true, "routeBrightnessKeys": true])
        shortcutsEnabled = defaults.bool(forKey: "shortcutsEnabled")
        routeBrightnessKeys = defaults.bool(forKey: "routeBrightnessKeys")
        launchAtLogin = SMAppService.mainApp.status == .enabled

        hotkeys = Hotkeys { [weak self] direction in
            Task { @MainActor in self?.stepUnderPointer(direction) }
        }
        keyTap = BrightnessKeyTap { [weak self] up in
            // Called on the main run loop (the tap's source is attached there).
            MainActor.assumeIsolated { self?.handleBrightnessKey(up: up) ?? false }
        }
        hotkeys.isEnabled = shortcutsEnabled
        syncKeyTap()
        // Ask once on first launch; afterwards the menu shows a "Grant…" button instead of nagging.
        if needsAccessibility && !defaults.bool(forKey: "askedAccessibility") {
            defaults.set(true, forKey: "askedAccessibility")
            requestAccessibility()
        }
    }

    /// Picks up an Accessibility grant made in System Settings (called when the menu opens).
    func recheckAccessibility() {
        if needsAccessibility && BrightnessKeyTap.hasPermission { syncKeyTap() }
    }

    func requestAccessibility() {
        BrightnessKeyTap.requestPermission()
        // There is no callback when the user grants it, so poll for up to two minutes; after that,
        // opening the menu re-checks. Keeps the app at zero wakeups once settled.
        permissionTimer?.invalidate()
        var ticks = 0
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            ticks += 1
            let expired = ticks >= 120
            Task { @MainActor in
                guard let self, !expired else { return timer.invalidate() }
                if BrightnessKeyTap.hasPermission { timer.invalidate(); self.syncKeyTap() }
            }
        }
    }

    private func syncKeyTap() {
        if routeBrightnessKeys {
            needsAccessibility = !keyTap.start()
            log.info("brightness key tap running=\(self.keyTap.isRunning, privacy: .public)")
        } else {
            keyTap.stop()
            needsAccessibility = false
        }
    }

    private func handleBrightnessKey(up: Bool) -> Bool {
        guard let id = DisplayManager.displayUnderPointer(),
              let display = displays.displays.first(where: { $0.id == id }) else { return false }
        // Let macOS keep handling its own displays (with its native OSD) unless we sync all displays.
        let handled = !(display.method == .native && !displays.linked)
        log.info("brightness key \(up ? "up" : "down", privacy: .public) over \(display.name, privacy: .public) [\(display.method.rawValue, privacy: .public)] handled=\(handled, privacy: .public)")
        if handled { stepUnderPointer(up ? 1 : -1) }
        return handled
    }

    private func stepUnderPointer(_ direction: Double) {
        let id = DisplayManager.displayUnderPointer() ?? CGMainDisplayID()
        guard let value = displays.step(direction / 16, displayID: id) else { return }
        let name = displays.linked ? "All displays" : (displays.displays.first { $0.id == id }?.name ?? "")
        HUD.shared.show(value, name: name, on: id)
    }
}
