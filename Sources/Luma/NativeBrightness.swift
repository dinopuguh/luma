import CoreGraphics
import Foundation

/// Brightness for displays macOS controls itself (built-in panels, Studio Display, Pro Display XDR),
/// via the private DisplayServices framework that the system brightness slider uses.
enum NativeBrightness {
    private typealias CanChange = @convention(c) (CGDirectDisplayID) -> Bool
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)

    private static func symbol<T>(_ name: String, as _: T.Type) -> T? {
        guard let handle, let pointer = dlsym(handle, name) else { return nil }
        return unsafeBitCast(pointer, to: T.self)
    }

    private static let canChangeFn = symbol("DisplayServicesCanChangeBrightness", as: CanChange.self)
    private static let getFn = symbol("DisplayServicesGetBrightness", as: Get.self)
    private static let setFn = symbol("DisplayServicesSetBrightness", as: Set.self)

    static func isSupported(_ id: CGDirectDisplayID) -> Bool {
        guard let canChangeFn, getFn != nil, setFn != nil else { return false }
        return canChangeFn(id)
    }

    static func get(_ id: CGDirectDisplayID) -> Double? {
        guard let getFn else { return nil }
        var value: Float = 0
        return getFn(id, &value) == 0 ? Double(value) : nil
    }

    @discardableResult
    static func set(_ id: CGDirectDisplayID, _ value: Double) -> Bool {
        guard let setFn else { return false }
        return setFn(id, Float(min(max(value, 0), 1))) == 0
    }
}

/// Software dimming by scaling the display's gamma table. Works on any display (including ones
/// behind docks/adapters that block DDC) but cannot go brighter than the hardware setting.
enum GammaDimmer {
    /// Never scale below this, so a display can't be dimmed to unreadable black by accident.
    static let floor = 0.08

    private struct Table { var red, green, blue: [CGGammaValue] }
    private static var baselines: [CGDirectDisplayID: Table] = [:]

    static func apply(_ id: CGDirectDisplayID, _ value: Double) {
        guard let base = baseline(id) else { return }
        let factor = CGGammaValue(floor + (1 - floor) * min(max(value, 0), 1))
        let red = base.red.map { $0 * factor }, green = base.green.map { $0 * factor }, blue = base.blue.map { $0 * factor }
        CGSetDisplayTransferByTable(id, UInt32(red.count), red, green, blue)
    }

    /// Puts every display back on its ColorSync profile and forgets cached tables, so the next
    /// `apply` captures a clean baseline (also used after reconfiguration, which may reload profiles).
    static func restoreAll() {
        baselines.removeAll()
        CGDisplayRestoreColorSyncSettings()
    }

    private static func baseline(_ id: CGDirectDisplayID) -> Table? {
        if let table = baselines[id] { return table }
        let capacity = CGDisplayGammaTableCapacity(id)
        guard capacity > 0 else { return nil }
        var red = [CGGammaValue](repeating: 0, count: Int(capacity))
        var green = red, blue = red
        var count: UInt32 = 0
        guard CGGetDisplayTransferByTable(id, capacity, &red, &green, &blue, &count) == .success, count > 0 else { return nil }
        let table = Table(red: Array(red.prefix(Int(count))), green: Array(green.prefix(Int(count))),
                          blue: Array(blue.prefix(Int(count))))
        baselines[id] = table
        return table
    }
}
