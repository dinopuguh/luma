import AppKit
import Combine
import CoreGraphics

struct Display: Identifiable, Equatable {
    enum Method: String, CaseIterable {
        case native, ddc, software

        var label: String {
            switch self {
            case .native: return "System"
            case .ddc: return "DDC/CI"
            case .software: return "Software"
            }
        }
    }

    let id: CGDirectDisplayID
    let key: String
    let name: String
    let isBuiltin: Bool
    let method: Method
    /// Methods this display can use; the user may switch between them.
    let available: [Method]
    var brightness: Double
}

/// Per-display brightness model: enumerates displays, picks a control method for each and applies
/// changes. DDC writes are coalesced on a background queue so dragging a slider never blocks the UI.
@MainActor
final class DisplayManager: ObservableObject {
    @Published private(set) var displays: [Display] = []
    @Published var linked: Bool { didSet { defaults.set(linked, forKey: "linked") } }

    private let defaults = UserDefaults.standard
    private let writer = DDCWriter()
    private var channels: [CGDirectDisplayID: DDCChannel] = [:]
    private var ddcMax: [CGDirectDisplayID: UInt16] = [:]
    /// DDC channels that answered a read; nil entry means "not probed yet".
    private var ddcWorks: [String: Bool] = [:]
    private var observers: [NSObjectProtocol] = []

    init() {
        linked = defaults.bool(forKey: "linked")
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reload(reapplySoftware: true) }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,
                                                                         object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reload(reapplySoftware: true) }
        })
        reload(reapplySoftware: true)
    }

    // MARK: Enumeration

    func reload(reapplySoftware: Bool = false) {
        let ids = Self.activeDisplayIDs()
        let names = Self.screenNames()
        let externals = ids.filter { CGDisplayIsBuiltin($0) == 0 && !NativeBrightness.isSupported($0) }
        channels = DDCDiscovery.match(displays: externals, candidates: DDCDiscovery.externalChannels())

        if reapplySoftware { GammaDimmer.restoreAll() }

        displays = ids.map { id in
            let key = Self.fingerprint(id)
            var available: [Display.Method] = []
            if NativeBrightness.isSupported(id) { available.append(.native) }
            if channels[id] != nil { available.append(.ddc) }
            available.append(.software)

            // Default: system control, else DDC unless the monitor failed to answer, else software.
            let fallback = available.first { $0 != .ddc || ddcWorks[key] != false } ?? .software
            let preferred = defaults.string(forKey: "method.\(key)").flatMap(Display.Method.init(rawValue:))
            let method = preferred.flatMap { available.contains($0) ? $0 : nil } ?? fallback
            let brightness: Double
            switch method {
            case .native: brightness = NativeBrightness.get(id) ?? 1
            case .ddc, .software: brightness = defaults.object(forKey: "brightness.\(key)") as? Double ?? 1
            }
            return Display(id: id, key: key, name: names[id] ?? (CGDisplayIsBuiltin(id) != 0 ? "Built-in Display" : "Display"),
                           isBuiltin: CGDisplayIsBuiltin(id) != 0, method: method, available: available,
                           brightness: brightness)
        }
        .sorted { ($0.isBuiltin ? 0 : 1, $0.name) < ($1.isBuiltin ? 0 : 1, $1.name) }

        for display in displays where display.method == .software && display.brightness < 1 {
            GammaDimmer.apply(display.id, display.brightness)
        }
        probeDDC()
    }

    /// Reads current brightness from DDC monitors (slow, ~100ms each) off the main thread. A monitor
    /// that never answers falls back to software dimming unless the user explicitly chose DDC.
    private func probeDDC() {
        let targets = displays.filter { $0.method == .ddc }.compactMap { d in channels[d.id].map { (d, $0) } }
        guard !targets.isEmpty else { return }
        writer.queue.async { [weak self] in
            let results = targets.map { ($0.0, $0.1.read(DDCChannel.brightnessVCP)) }
            Task { @MainActor in
                guard let self else { return }
                var needsReload = false
                for (display, reading) in results {
                    if let reading {
                        self.ddcWorks[display.key] = true
                        self.ddcMax[display.id] = reading.max
                        self.update(display.id) { $0.brightness = Double(reading.current) / Double(reading.max) }
                    } else if self.defaults.string(forKey: "method.\(display.key)") != Display.Method.ddc.rawValue {
                        self.ddcWorks[display.key] = false
                        needsReload = true
                    }
                }
                if needsReload { self.reload() }
            }
        }
    }

    /// Re-reads values the system can change behind our back (built-in keys, monitor OSD buttons).
    func refreshValues() {
        for display in displays where display.method == .native {
            if let value = NativeBrightness.get(display.id) { update(display.id) { $0.brightness = value } }
        }
        probeDDC()
    }

    // MARK: Changing brightness

    func setBrightness(_ value: Double, for id: CGDirectDisplayID) {
        let value = min(max(value, 0), 1)
        if linked {
            for display in displays { apply(value, to: display) }
        } else if let display = displays.first(where: { $0.id == id }) {
            apply(value, to: display)
        }
    }

    func setAll(_ value: Double) {
        for display in displays { apply(min(max(value, 0), 1), to: display) }
    }

    /// Steps the given display (or all, when linked) by `delta` and returns the new value.
    @discardableResult
    func step(_ delta: Double, displayID: CGDirectDisplayID) -> Double? {
        guard let display = displays.first(where: { $0.id == displayID }) ?? displays.first else { return nil }
        let steps = 16.0
        let next = ((display.brightness * steps).rounded() + delta * steps) / steps
        setBrightness(next, for: display.id)
        return displays.first(where: { $0.id == display.id })?.brightness
    }

    var averageBrightness: Double {
        displays.isEmpty ? 1 : displays.map(\.brightness).reduce(0, +) / Double(displays.count)
    }

    func setMethod(_ method: Display.Method, for id: CGDirectDisplayID) {
        guard let display = displays.first(where: { $0.id == id }) else { return }
        defaults.set(method.rawValue, forKey: "method.\(display.key)")
        if method == .ddc { ddcWorks[display.key] = nil }
        if display.method == .software { GammaDimmer.restoreAll() }
        reload()
    }

    func restoreOnQuit() {
        GammaDimmer.restoreAll()
    }

    private func apply(_ value: Double, to display: Display) {
        switch display.method {
        case .native:
            NativeBrightness.set(display.id, value)
        case .ddc:
            guard let channel = channels[display.id] else { return }
            let max = Double(ddcMax[display.id] ?? 100)
            writer.submit(display.id, channel: channel, value: UInt16((value * max).rounded()))
            defaults.set(value, forKey: "brightness.\(display.key)")
        case .software:
            GammaDimmer.apply(display.id, value)
            defaults.set(value, forKey: "brightness.\(display.key)")
        }
        update(display.id) { $0.brightness = value }
    }

    private func update(_ id: CGDirectDisplayID, _ change: (inout Display) -> Void) {
        guard let index = displays.firstIndex(where: { $0.id == id }) else { return }
        change(&displays[index])
    }

    // MARK: Helpers

    static func activeDisplayIDs() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &ids, &count)
        // Mirrored displays share one picture; only list the primary of each mirror set.
        return ids.prefix(Int(count)).filter { CGDisplayMirrorsDisplay($0) == kCGNullDirectDisplay }
    }

    static func screenNames() -> [CGDirectDisplayID: String] {
        var names: [CGDirectDisplayID: String] = [:]
        for screen in NSScreen.screens {
            if let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                names[number.uint32Value] = screen.localizedName
            }
        }
        return names
    }

    /// Stable across reconnects (display IDs are not), so settings follow the physical monitor.
    static func fingerprint(_ id: CGDirectDisplayID) -> String {
        CGDisplayIsBuiltin(id) != 0
            ? "builtin"
            : "\(CGDisplayVendorNumber(id))-\(CGDisplayModelNumber(id))-\(CGDisplaySerialNumber(id))"
    }

    static func displayUnderPointer() -> CGDirectDisplayID? {
        let location = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(location, $0.frame, false) }
        return (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}

/// Coalesces DDC writes: while one write is in flight, newer values replace older pending ones, so
/// a fast slider drag sends only the latest value instead of queueing hundreds of slow I2C writes.
final class DDCWriter: @unchecked Sendable {
    /// All I2C traffic (reads and writes) runs on this one queue so transactions never interleave.
    let queue = DispatchQueue(label: "app.luma.ddc", qos: .userInitiated)
    private let lock = NSLock()
    private var pending: [CGDirectDisplayID: (DDCChannel, UInt16)] = [:]
    private var draining = false

    func submit(_ id: CGDirectDisplayID, channel: DDCChannel, value: UInt16) {
        lock.lock()
        pending[id] = (channel, value)
        let start = !draining
        draining = true
        lock.unlock()
        if start { queue.async { self.drain() } }
    }

    private func drain() {
        while true {
            lock.lock()
            let batch = pending
            pending.removeAll()
            if batch.isEmpty { draining = false }
            lock.unlock()
            if batch.isEmpty { return }
            for (_, (channel, value)) in batch { channel.set(DDCChannel.brightnessVCP, value: value) }
        }
    }
}
