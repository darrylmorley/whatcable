import Foundation
import Darwin
import IOKit
import WhatCableCore

/// Reads every network interface the Mac has, read-only: the registry side
/// (IOKit) and the network stack's media words and counters, the same
/// sources test-kit probe 56 records. Nothing here changes network state:
/// the two ioctls are `SIOCGIF*MEDIA` (get), and the counters come from the
/// per-interface MIB sysctl, read only. No address of any kind is read.
public enum NetworkAdapterReader {

    /// The class every network interface (`en0`, `en12`) conforms to; the
    /// watcher's notifications match it too.
    public static let interfaceClass = "IONetworkInterface"

    /// One reading per network interface. Runs off the main thread; callers
    /// decide which kinds to show.
    public static func readAll() -> [NetworkAdapterReading] {
        let sock = socket(AF_INET, SOCK_DGRAM, 0)
        defer { if sock >= 0 { close(sock) } }

        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(interfaceClass), &iterator) == KERN_SUCCESS
        else { return [] }
        defer { IOObjectRelease(iterator) }
        // Start from the interfaces: they are registered, and some
        // controllers (Apple's DriverKit Ethernet) are not, so matching on
        // the controller class would miss them.
        let readings = wcDrainAllRetrying(iterator) { interface -> NetworkAdapterReading? in
            guard var reading = registryReading(interface: interface) else { return nil }
            if sock >= 0, let media = readMedia(socket: sock, name: reading.bsdName) {
                reading.mediaActive = media.active
                reading.mediaStatus = media.status
                reading.mediaSupported = media.supported
            }
            reading.counters = readCounters(name: reading.bsdName)
            // A monotonic clock: rates divide by the real time between reads.
            reading.readAt = Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9
            return reading
        }
        return readings.compactMap { $0 }.sorted { $0.bsdName < $1.bsdName }
    }

    // MARK: - Registry

    static func registryReading(interface: io_service_t) -> NetworkAdapterReading? {
        var controller: io_registry_entry_t = 0
        guard IORegistryEntryGetParentEntry(interface, kIOServicePlane, &controller) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(controller) }
        let usb = usbDevice(above: controller)
        var driver: [String: Any]?
        var driverEntry: io_registry_entry_t = 0
        if IORegistryEntryGetParentEntry(controller, kIOServicePlane, &driverEntry) == KERN_SUCCESS {
            driver = properties(driverEntry, NetworkRegistryNodes.driverKeys)
            IOObjectRelease(driverEntry)
        }
        let nodes = NetworkRegistryNodes(
            controllerClass: className(controller),
            controller: properties(controller, NetworkRegistryNodes.controllerKeys),
            interfaceClass: className(interface),
            interface: properties(interface, NetworkRegistryNodes.interfaceKeys),
            usbDevice: usb?.properties, usbDeviceEntryID: usb?.entryID,
            thunderboltRootName: rootName(above: controller, prefix: "acio"),
            pcieTunnelRootName: usb == nil ? rootName(above: controller, prefix: "apciec") : nil,
            driver: driver,
            pciDevice: usb == nil ? pciEthernetDevice(above: controller) : nil,
            controllerEntryID: wcRegistryEntryID(controller))
        return NetworkAdapterReading(registry: nodes)
    }

    /// The nearest node above `entry` that publishes `UsbLinkSpeed`: the USB
    /// device the adapter is, or sits in. Nil when it is not on USB.
    static func usbDevice(above entry: io_registry_entry_t) -> (properties: [String: Any], entryID: UInt64)? {
        IOObjectRetain(entry)
        var current = entry
        defer { IOObjectRelease(current) }
        for _ in 0..<64 {
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent) == KERN_SUCCESS else { return nil }
            IOObjectRelease(current)
            current = parent
            if IORegistryEntryCreateCFProperty(current, "UsbLinkSpeed" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() != nil {
                return (properties(current, NetworkRegistryNodes.usbDeviceKeys), wcRegistryEntryID(current))
            }
        }
        return nil
    }

    /// The nearest PCI device above `entry` whose class code is Ethernet:
    /// the controller chip of Ethernet inside a Thunderbolt dock. Its IDs are
    /// read; nothing else.
    static func pciEthernetDevice(above entry: io_registry_entry_t) -> [String: Any]? {
        IOObjectRetain(entry)
        var current = entry
        defer { IOObjectRelease(current) }
        for _ in 0..<8 {
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent) == KERN_SUCCESS else { return nil }
            IOObjectRelease(current)
            current = parent
            let classCode = properties(current, [NetworkRegistryNodes.pciClassKey])[NetworkRegistryNodes.pciClassKey]
            if NetworkAdapterReading.pciWord(classCode) == NetworkRegistryNodes.pciEthernetClass {
                return properties(current, NetworkRegistryNodes.pciDeviceKeys)
            }
        }
        return nil
    }

    /// The `acioN` Thunderbolt controller root (Thunderbolt networking:
    /// `AppleThunderboltIPPort` <- `IOThunderboltLocalNode` <- ... <- `acioN`)
    /// or `apciecN` PCIe tunnel root (dock Ethernet) above `entry`.
    static func rootName(above entry: io_registry_entry_t, prefix: String) -> String? {
        IOObjectRetain(entry)
        var current = entry
        defer { IOObjectRelease(current) }
        for _ in 0..<32 {
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent) == KERN_SUCCESS else { return nil }
            IOObjectRelease(current)
            current = parent
            var name = [CChar](repeating: 0, count: 128)
            if IORegistryEntryGetName(current, &name) == KERN_SUCCESS {
                let text = String(cString: name)
                if RegistryRootNaming.isRootName(text, prefix: prefix) { return text }
            }
        }
        return nil
    }

    static func className(_ entry: io_registry_entry_t) -> String {
        IOObjectCopyClass(entry)?.takeRetainedValue() as String? ?? ""
    }

    static func properties(_ entry: io_registry_entry_t, _ keys: [String]) -> [String: Any] {
        var out: [String: Any] = [:]
        for key in keys {
            if let value = IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() {
                out[key] = value
            }
        }
        return out
    }

    // MARK: - Media (SIOCGIFXMEDIA)

    /// `_IOWR('i', 72, struct ifmediareq)` and `_IOWR('i', 56, ...)`. Swift
    /// does not import function-like macros; the values are pinned by a test
    /// against the struct size.
    static let getExtendedMedia: UInt = ioctlReadWrite(group: "i", number: 72)
    static let getMedia: UInt = ioctlReadWrite(group: "i", number: 56)

    static func ioctlReadWrite(group: Character, number: UInt) -> UInt {
        let inOut: UInt = 0xC000_0000                       // IOC_INOUT
        let length = UInt(MemoryLayout<ifmediareq>.size) & 0x1FFF  // IOCPARM_MASK
        return inOut | (length << 16) | (UInt(group.asciiValue!) << 8) | number
    }

    /// The most media words read per interface: probe 56's cap.
    static let maxMediaWords = 64

    struct Media: Equatable {
        var active: UInt32
        var status: UInt32
        var supported: [UInt32]
    }

    static func readMedia(socket sock: Int32, name: String) -> Media? {
        readMedia(socket: sock, name: name, request: getExtendedMedia)
            ?? readMedia(socket: sock, name: name, request: getMedia)
    }

    private static func readMedia(socket sock: Int32, name: String, request: UInt) -> Media? {
        var req = ifmediareq()
        guard setName(&req, name) else { return nil }
        guard ioctl(sock, request, &req) == 0 else { return nil }
        let first = req
        var words: [Int32] = []
        let count = min(Int(first.ifm_count), maxMediaWords)
        if count > 0 {
            var buffer = [Int32](repeating: 0, count: count)
            var again = ifmediareq()
            _ = setName(&again, name)
            again.ifm_count = Int32(count)
            let ok = buffer.withUnsafeMutableBufferPointer { ptr -> Bool in
                again.ifm_ulist = ptr.baseAddress
                return ioctl(sock, request, &again) == 0
            }
            if ok { words = Array(buffer.prefix(Int(min(again.ifm_count, Int32(count))))) }
        }
        return Media(active: UInt32(bitPattern: first.ifm_active),
                     status: UInt32(bitPattern: first.ifm_status),
                     supported: words.map { UInt32(bitPattern: $0) })
    }

    private static func setName(_ req: inout ifmediareq, _ name: String) -> Bool {
        let bytes = Array(name.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: req.ifm_name) else { return false }
        withUnsafeMutableBytes(of: &req.ifm_name) { raw in
            raw.initializeMemory(as: UInt8.self, repeating: 0)
            raw.copyBytes(from: bytes)
        }
        return true
    }

    // MARK: - Counters (IFMIB_IFDATA)

    /// Packet, byte and error counts for one interface, from the
    /// per-interface MIB `netstat` reads (`net.link.generic.ifdata.<index>`).
    /// Not the routing sysctl (`NET_RT_IFLIST2`): its `if_data64` byte counts
    /// wrap at 2^32 (the M5 MacBook's Wi-Fi, 2026-12-07: 1,661,859,840 there
    /// against 14,546,762,229 here and in `netstat`).
    static func readCounters(name: String) -> NetworkAdapterReading.Counters? {
        let index = if_nametoindex(name)
        guard index != 0 else { return nil }
        var mib: [Int32] = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, Int32(index), IFDATA_GENERAL]
        var data = ifmibdata()
        var size = MemoryLayout<ifmibdata>.size
        guard sysctl(&mib, UInt32(mib.count), &data, &size, nil, 0) == 0, size == MemoryLayout<ifmibdata>.size else { return nil }
        return counters(data.ifmd_data)
    }

    static func counters(_ d: if_data64) -> NetworkAdapterReading.Counters {
        .init(packetsIn: d.ifi_ipackets, packetsOut: d.ifi_opackets, bytesIn: d.ifi_ibytes, bytesOut: d.ifi_obytes,
              errorsIn: d.ifi_ierrors, errorsOut: d.ifi_oerrors, collisions: d.ifi_collisions)
    }
}
