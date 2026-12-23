import AppKit
import Carbon.HIToolbox

/// Global shortcuts that need no permission: ⌃⌥⌘↑ / ⌃⌥⌘↓ step the display under the pointer.
final class Hotkeys {
    private var refs: [EventHotKeyRef?] = []
    private var handler: EventHandlerRef?
    private let onStep: (Double) -> Void

    init(onStep: @escaping (Double) -> Void) {
        self.onStep = onStep
    }

    var isEnabled = false {
        didSet { isEnabled ? register() : unregister() }
    }

    private func register() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let hotkeys = Unmanaged<Hotkeys>.fromOpaque(context).takeUnretainedValue()
            hotkeys.onStep(id.id == 1 ? 1 : -1)
            return noErr
        }, 1, &spec, context, &handler)

        let modifiers = UInt32(controlKey | optionKey | cmdKey)
        for (index, key) in [kVK_UpArrow, kVK_DownArrow].enumerated() {
            var ref: EventHotKeyRef?
            RegisterEventHotKey(UInt32(key), modifiers, EventHotKeyID(signature: OSType(0x4C554D41), id: UInt32(index + 1)),
                                GetApplicationEventTarget(), 0, &ref)
            refs.append(ref)
        }
    }

    private func unregister() {
        refs.compactMap { $0 }.forEach { UnregisterEventHotKey($0) }
        refs.removeAll()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }
}

/// Routes the keyboard's brightness keys to the display under the pointer. macOS only sends them
/// to the built-in panel, so this intercepts them with an event tap (requires Accessibility).
/// Keys pressed over a display macOS already controls pass through untouched unless displays are linked.
final class BrightnessKeyTap {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var swallowing = false
    /// Return true when the key was handled and should be swallowed.
    private let onKey: (_ up: Bool) -> Bool

    init(onKey: @escaping (_ up: Bool) -> Bool) {
        self.onKey = onKey
    }

    static var hasPermission: Bool { AXIsProcessTrusted() }

    static func requestPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
    }

    var isRunning: Bool { tap != nil }

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        guard Self.hasPermission else { return false }
        let mask = CGEventMask(1 << 14) // NSEvent.EventType.systemDefined
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let me = Unmanaged<BrightnessKeyTap>.fromOpaque(context).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let tap = me.tap { CGEvent.tapEnable(tap: tap, enable: true) }
                return Unmanaged.passUnretained(event)
            }
            return me.handle(event) ? nil : Unmanaged.passUnretained(event)
        }, userInfo: context) else { return false }

        self.tap = tap
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
    }

    private func handle(_ event: CGEvent) -> Bool {
        guard let ns = NSEvent(cgEvent: event), ns.type == .systemDefined, ns.subtype.rawValue == 8 else { return false }
        let keyCode = (ns.data1 & 0xFFFF_0000) >> 16
        let isDown = ((ns.data1 & 0xFF00) >> 8) == 0xA
        // NX_KEYTYPE_BRIGHTNESS_UP = 2, NX_KEYTYPE_BRIGHTNESS_DOWN = 3
        guard keyCode == 2 || keyCode == 3 else { return false }
        // Key-ups follow whatever we decided for the matching key-down.
        guard isDown else { return swallowing }
        swallowing = onKey(keyCode == 2)
        return swallowing
    }
}
