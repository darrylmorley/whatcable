import Foundation

/// An Ethernet adapter's real top speed, from its chip, never from the
/// driver's supported-media list: Apple's generic USB Ethernet driver
/// (AppleUserECM) lists 2500Base-T and 5000Base-T for a gigabit RTL8153.
///
/// The table holds only chips seen in the corpus (sweep 2026-12-08: 117 USB
/// Ethernet adapters, 6 Thunderbolt-dock PCIe controllers). PCI IDs are
/// checked against the Linux drivers' ID lists (igb `e1000_hw.h`, igc
/// `igc_hw.h`). Anything else is unknown, unless its USB product name spells
/// its speeds out ("USB 10/100/1G/2.5G LAN").
public enum EthernetChips {
    public enum Source: Equatable, Sendable {
        /// The chip's USB or PCI ID.
        case chip
        /// Speeds spelled out in the USB product name.
        case productName
    }

    public struct TopSpeed: Equatable, Sendable {
        public let bitsPerSecond: UInt64
        public let source: Source
        public init(bitsPerSecond: UInt64, source: Source) {
            self.bitsPerSecond = bitsPerSecond
            self.source = source
        }
    }

    struct Entry {
        let bitsPerSecond: UInt64
        var name: String? = nil
        /// A product-name fragment the entry also needs, for an ID shared by
        /// chips of different speeds.
        let nameMustContain: String?
    }

    static let megabit: UInt64 = 1_000_000
    static let gigabit: UInt64 = 1_000_000_000

    /// USB vendor:product. 0B95:1790 is the ID of every ASIX AX88179 part,
    /// and ASIX reuses it, so it counts only when the name says AX88179.
    static let usb: [UInt32: Entry] = [
        0x0BDA_8152: Entry(bitsPerSecond: 100 * megabit, nameMustContain: nil),     // Realtek RTL8152
        0x0BDA_8153: Entry(bitsPerSecond: gigabit, nameMustContain: nil),           // Realtek RTL8153
        0x0BDA_8156: Entry(bitsPerSecond: 2_500 * megabit, nameMustContain: nil),   // Realtek RTL8156
        0x0BDA_8157: Entry(bitsPerSecond: 5 * gigabit, nameMustContain: nil),       // Realtek RTL8157
        0x0BDA_815A: Entry(bitsPerSecond: 10 * gigabit, nameMustContain: nil),      // Realtek 10G: corpus, named "USB 10/100/1G/2.5G/5G/10G LAN"
        0x0B95_1790: Entry(bitsPerSecond: gigabit, nameMustContain: "AX88179"),     // ASIX AX88179A/B
    ]

    /// PCI vendor:device, for Ethernet inside a Thunderbolt dock.
    static let pci: [UInt32: Entry] = [
        0x8086_1533: Entry(bitsPerSecond: gigabit, name: "Intel I210", nameMustContain: nil),         // igb I210_COPPER
        0x8086_5502: Entry(bitsPerSecond: 2_500 * megabit, name: "Intel I225", nameMustContain: nil), // igc I225_LMVP
        0x1D6A_04C0: Entry(bitsPerSecond: 10 * gigabit, name: "Aquantia AQC113", nameMustContain: nil),
    ]

    /// The adapter's top speed: its chip first, then its product name.
    public static func topSpeed(of reading: NetworkAdapterReading) -> TopSpeed? {
        let name = reading.usb?.productName ?? ""
        if let usb = reading.usb,
           let entry = Self.usb[UInt32(truncatingIfNeeded: usb.vendorID) << 16 | UInt32(truncatingIfNeeded: usb.productID) & 0xFFFF],
           entry.nameMustContain.map({ name.localizedCaseInsensitiveContains($0) }) ?? true {
            return TopSpeed(bitsPerSecond: entry.bitsPerSecond, source: .chip)
        }
        if let pci = reading.pci, let entry = Self.pci[UInt32(pci.vendorID) << 16 | UInt32(pci.deviceID)] {
            return TopSpeed(bitsPerSecond: entry.bitsPerSecond, source: .chip)
        }
        return productNameSpeed(name).map { TopSpeed(bitsPerSecond: $0, source: .productName) }
    }

    /// The chip's name, for a PCI controller (a USB adapter names itself).
    public static func chipName(of reading: NetworkAdapterReading) -> String? {
        reading.pci.flatMap { pci[UInt32($0.vendorID) << 16 | UInt32($0.deviceID)]?.name }
    }

    /// The fastest speed a name spells out after "10/100": "USB 10/100/1G/2.5G
    /// LAN" is 2.5 Gb/s, "USB 10/100/1000 LAN" 1 Gb/s, "USB 10/100 LAN" 100
    /// Mb/s. The registry's `USB Product Name` writes "/" as "_", so
    /// "10_100_1G_2_5G" is read with "_2_5G" as 2.5G, never as "2" and "5G".
    public static func productNameSpeed(_ name: String) -> UInt64? {
        // Matched on the name as read: the registry writes "/" as "_", so a
        // list's separator is "/" or "_", the same one throughout (\1), and
        // "2_5G" is 2.5G. The name is never rewritten first, so an "_"
        // between words stays a word break ("USB3_10_100_1000_LAN").
        // Left: "10" must be a whole number (no letter or digit before it,
        // and no digit plus "/" or "."). Right: no letter or digit after the
        // list, and no separator plus digit, so a list in a style we don't
        // know ("10/100M/1000M", "10/100/1000/2500") gives nothing rather
        // than being read short. Every item starts with a digit, so any
        // shorter match would end at a separator plus digit, which the
        // right rule rejects.
        // Known: "1_10_100_1000" reads 1 Gb/s while "1/10/100/1000" gives
        // nothing ("1_10" can't be told from "USB3_10"). Harmless: what is
        // left of the list never changes its largest speed.
        guard let range = name.range(
            of: #"(?<![\p{L}\p{N}])(?<![\p{N}][./])10([/_])100(?:\1(?:1000|1G|2[._]5G|5G|10G))*(?![\p{L}\p{N}]|[./_]\p{N})"#,
            options: .regularExpression) else {
            return nil
        }
        let speeds: [String: UInt64] = [
            "10": 10 * megabit, "100": 100 * megabit, "1000": gigabit, "1G": gigabit,
            "2.5G": 2_500 * megabit, "5G": 5 * gigabit, "10G": 10 * gigabit,
        ]
        // "2_5G" is the only item holding a separator; it must be joined
        // before the split. A new such item in the pattern needs the same.
        let list = name[range].replacingOccurrences(of: "2_5G", with: "2.5G")
        return list.split(whereSeparator: { $0 == "/" || $0 == "_" }).compactMap { speeds[String($0)] }.max()
    }
}
