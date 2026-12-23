import CoreGraphics
import Foundation
import IOKit

// Private IOKit symbols used to talk DDC/CI over the display's I2C bus on Apple Silicon.
@_silgen_name("IOAVServiceCreateWithService")
private func IOAVServiceCreateWithService(_ allocator: CFAllocator?, _ service: io_service_t) -> Unmanaged<CFTypeRef>?

@_silgen_name("IOAVServiceReadI2C")
private func IOAVServiceReadI2C(_ service: CFTypeRef, _ chipAddress: UInt32, _ offset: UInt32,
                                _ buffer: UnsafeMutableRawPointer, _ size: UInt32) -> IOReturn

@_silgen_name("IOAVServiceWriteI2C")
private func IOAVServiceWriteI2C(_ service: CFTypeRef, _ chipAddress: UInt32, _ dataAddress: UInt32,
                                 _ buffer: UnsafeMutableRawPointer, _ size: UInt32) -> IOReturn

/// One external display reachable over DDC/CI.
final class DDCChannel: @unchecked Sendable {
    static let brightnessVCP: UInt8 = 0x10

    private let service: CFTypeRef
    private let chipAddress: UInt32 = 0x37
    private let hostAddress: UInt32 = 0x51
    private let displayAddress: UInt8 = 0x6E

    init(service: CFTypeRef) {
        self.service = service
    }

    /// Reads a VCP feature. Returns (current, max) or nil when the monitor did not answer.
    func read(_ vcp: UInt8, attempts: Int = 4) -> (current: UInt16, max: UInt16)? {
        var request: [UInt8] = [0x82, 0x01, vcp, 0]
        request[3] = checksum(request[0..<3], seed: displayAddress ^ UInt8(hostAddress))

        for _ in 0..<attempts {
            // Many monitors answer a single request with a DDC "null message" (0x6E 0x80 …, i.e.
            // not ready); sending the request twice before reading gets a real reply.
            var sent = false
            for _ in 0..<2 {
                usleep(10_000)
                sent = write(&request) || sent
            }
            guard sent else { usleep(20_000); continue }
            usleep(50_000)
            var reply = [UInt8](repeating: 0, count: 11)
            let status = reply.withUnsafeMutableBytes {
                IOAVServiceReadI2C(service, chipAddress, 0, $0.baseAddress!, UInt32($0.count))
            }
            // Reply: [src 0x6E, len 0x88, 0x02 (get-reply), result, vcp, type, maxHi, maxLo, curHi, curLo, chk]
            // where chk XORs the bytes before it with the virtual host address 0x50.
            if status == kIOReturnSuccess, reply[1] == 0x88, reply[2] == 0x02, reply[3] == 0x00, reply[4] == vcp,
               checksum(reply[0..<10], seed: 0x50) == reply[10] {
                let max = UInt16(reply[6]) << 8 | UInt16(reply[7])
                let current = UInt16(reply[8]) << 8 | UInt16(reply[9])
                if max > 0 { return (current, max) }
            }
            usleep(30_000)
        }
        return nil
    }

    @discardableResult
    func set(_ vcp: UInt8, value: UInt16) -> Bool {
        var packet: [UInt8] = [0x84, 0x03, vcp, UInt8(value >> 8), UInt8(value & 0xFF), 0]
        packet[5] = checksum(packet[0..<5], seed: displayAddress ^ UInt8(hostAddress))
        // Some monitors drop the first write after idle; sending twice is the usual workaround.
        var ok = false
        for _ in 0..<2 {
            ok = write(&packet) || ok
            usleep(10_000)
        }
        return ok
    }

    private func write(_ bytes: inout [UInt8]) -> Bool {
        let count = UInt32(bytes.count)
        return bytes.withUnsafeMutableBytes {
            IOAVServiceWriteI2C(service, chipAddress, hostAddress, $0.baseAddress!, count)
        } == kIOReturnSuccess
    }

    private func checksum(_ bytes: ArraySlice<UInt8>, seed: UInt8) -> UInt8 {
        bytes.reduce(seed, ^)
    }
}

/// Finds external DCPAVServiceProxy nodes and pairs each with the framebuffer (AppleCLCD2) that
/// precedes it in the IORegistry, which carries the EDID vendor/product used to match a CGDisplay.
enum DDCDiscovery {
    struct Candidate {
        let vendor: UInt32?
        let product: UInt32?
        let serial: UInt32?
        let name: String?
        let channel: DDCChannel
    }

    static func externalChannels() -> [Candidate] {
        var iterator = io_iterator_t()
        let root = IORegistryGetRootEntry(kIOMainPortDefault)
        defer { IOObjectRelease(root) }
        guard IORegistryEntryCreateIterator(root, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively),
                                            &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }

        var results: [Candidate] = []
        var lastAttributes: [String: Any]?

        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            let className = ioClassName(entry)

            if className == "AppleCLCD2" || className == "IOMobileFramebufferShim" {
                lastAttributes = productAttributes(entry)
                continue
            }
            guard className == "DCPAVServiceProxy",
                  property(entry, "Location") as? String == "External",
                  let service = IOAVServiceCreateWithService(kCFAllocatorDefault, entry)?.takeRetainedValue()
            else { continue }

            let attrs = lastAttributes ?? [:]
            results.append(Candidate(
                vendor: (attrs["LegacyManufacturerID"] as? NSNumber)?.uint32Value,
                product: (attrs["ProductID"] as? NSNumber)?.uint32Value,
                serial: (attrs["SerialNumber"] as? NSNumber)?.uint32Value,
                name: attrs["ProductName"] as? String,
                channel: DDCChannel(service: service)
            ))
            lastAttributes = nil
        }
        return results
    }

    /// Pairs CGDisplay IDs with DDC channels: exact EDID match first, then any leftover 1:1.
    static func match(displays: [CGDirectDisplayID], candidates: [Candidate]) -> [CGDirectDisplayID: DDCChannel] {
        var remaining = candidates
        var unmatched: [CGDirectDisplayID] = []
        var result: [CGDirectDisplayID: DDCChannel] = [:]

        for id in displays {
            let vendor = CGDisplayVendorNumber(id), model = CGDisplayModelNumber(id), serial = CGDisplaySerialNumber(id)
            let index = remaining.firstIndex { $0.vendor == vendor && $0.product == model && ($0.serial ?? 0) == serial }
                ?? remaining.firstIndex { $0.vendor == vendor && $0.product == model }
            if let index {
                result[id] = remaining.remove(at: index).channel
            } else {
                unmatched.append(id)
            }
        }
        if unmatched.count == 1, remaining.count == 1 {
            result[unmatched[0]] = remaining[0].channel
        }
        return result
    }

    private static func ioClassName(_ entry: io_registry_entry_t) -> String {
        var buffer = [CChar](repeating: 0, count: 128)
        IOObjectGetClass(entry, &buffer)
        return String(cString: buffer)
    }

    private static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    private static func productAttributes(_ entry: io_registry_entry_t) -> [String: Any]? {
        (property(entry, "DisplayAttributes") as? [String: Any])?["ProductAttributes"] as? [String: Any]
    }
}
