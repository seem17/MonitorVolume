import Foundation
import IOKit

// Private IOKit API (Apple Silicon). Same path BetterDisplay / MonitorControl use for DDC/CI.
@_silgen_name("IOAVServiceCreateWithService")
private func IOAVServiceCreateWithService(_ allocator: CFAllocator?, _ service: io_service_t) -> Unmanaged<CFTypeRef>?
@_silgen_name("IOAVServiceReadI2C")
private func IOAVServiceReadI2C(_ service: CFTypeRef, _ chip: UInt32, _ offset: UInt32, _ buf: UnsafeMutableRawPointer, _ size: UInt32) -> IOReturn
@_silgen_name("IOAVServiceWriteI2C")
private func IOAVServiceWriteI2C(_ service: CFTypeRef, _ chip: UInt32, _ addr: UInt32, _ buf: UnsafeMutableRawPointer, _ size: UInt32) -> IOReturn

enum VCP {
    static let volume: UInt8 = 0x62
    static let mute: UInt8 = 0x8D   // 1 = muted, 2 = unmuted
}

/// One external display reachable over DDC/CI. Not thread safe: use from a single serial queue.
final class DDCDisplay {
    private static let chip: UInt32 = 0x37
    private static let dataAddress: UInt32 = 0x51
    private static let checksumSeed: UInt8 = 0x6E ^ 0x51

    private let service: CFTypeRef

    private init(service: CFTypeRef) {
        self.service = service
    }

    static func externalDisplays() -> [DDCDisplay] {
        var result: [DDCDisplay] = []
        var iterator = io_iterator_t()
        guard IORegistryCreateIterator(kIOMainPortDefault, kIOServicePlane,
                                       IOOptionBits(kIORegistryIterateRecursively), &iterator) == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(iterator) }

        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            var name = [CChar](repeating: 0, count: 128)
            IORegistryEntryGetName(entry, &name)
            guard String(cString: name) == "DCPAVServiceProxy" else { continue }

            let location = IORegistryEntryCreateCFProperty(entry, "Location" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? String
            guard location == "External",
                  let service = IOAVServiceCreateWithService(kCFAllocatorDefault, entry) else { continue }
            result.append(DDCDisplay(service: service.takeRetainedValue()))
        }
        return result
    }

    /// Reads a VCP feature. Returns nil if the monitor does not answer or does not support it.
    func read(_ code: UInt8) -> (current: Int, max: Int)? {
        for _ in 0..<5 {
            var request: [UInt8] = [0x82, 0x01, code, 0]
            request[3] = request[0..<3].reduce(Self.checksumSeed, ^)
            guard IOAVServiceWriteI2C(service, Self.chip, Self.dataAddress, &request, UInt32(request.count)) == KERN_SUCCESS else {
                usleep(50_000)
                continue
            }
            usleep(50_000)

            var reply = [UInt8](repeating: 0, count: 12)
            guard IOAVServiceReadI2C(service, Self.chip, 0, &reply, UInt32(reply.count)) == KERN_SUCCESS else {
                usleep(50_000)
                continue
            }
            // Reply layout: 6E 88 02 result vcp type maxHi maxLo curHi curLo checksum
            guard reply[2] == 0x02, reply[4] == code else {
                usleep(50_000)
                continue
            }
            guard reply[3] == 0 else { return nil }   // monitor says "unsupported VCP"
            let maxValue = Int(reply[6]) << 8 | Int(reply[7])
            let current = Int(reply[8]) << 8 | Int(reply[9])
            return (current, maxValue)
        }
        return nil
    }

    @discardableResult
    func write(_ code: UInt8, _ value: Int) -> Bool {
        var packet: [UInt8] = [0x84, 0x03, code, UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF), 0]
        packet[5] = packet[0..<5].reduce(Self.checksumSeed, ^)
        for _ in 0..<3 {
            if IOAVServiceWriteI2C(service, Self.chip, Self.dataAddress, &packet, UInt32(packet.count)) == KERN_SUCCESS {
                usleep(10_000)
                return true
            }
            usleep(20_000)
        }
        return false
    }
}
