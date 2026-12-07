import Foundation

/// One Ethernet media word from the network stack (`<net/if_media.h>`),
/// decoded: the line rate and duplex it names.
///
/// The words come from `SIOCGIFXMEDIA` (test-kit probe 56, and the live
/// reader): `ifm_active` is the negotiated media, the `ifm_ulist` words are
/// what the adapter offers. The common Realtek gigabit adapters run on
/// Apple's DriverKit ECM driver, which leaves the registry's `IOLinkSpeed` at
/// 0, so this word is the only place their negotiated speed is published
/// (measured on the M5 MacBook, 2026-12-07).
///
/// Word layout, from the header: bits 0-4 the media variant, 5-7 the network
/// type (`IFM_ETHER` = 0x20), 16-19 extended variant bits (subtypes past 31),
/// 20-27 shared options (`IFM_FDX` 0x00100000, `IFM_HDX` 0x00200000).
public struct EthernetMedia: Equatable, Sendable {
    public enum Duplex: Equatable, Sendable { case full, half, unknown }

    public let bitsPerSecond: UInt64
    public let duplex: Duplex

    public init(bitsPerSecond: UInt64, duplex: Duplex) {
        self.bitsPerSecond = bitsPerSecond
        self.duplex = duplex
    }

    static let networkTypeMask: UInt32 = 0x0000_00E0      // IFM_NMASK
    static let ethernet: UInt32 = 0x0000_0020             // IFM_ETHER
    static let compatSubtypeMask: UInt32 = 0x0000_001F    // IFM_TMASK_COMPAT
    static let extendedSubtypeMask: UInt32 = 0x000F_0000  // IFM_TMASK_EXT
    static let extendedShift: UInt32 = 11                 // IFM_TMASK_EXT_SHIFT
    static let fullDuplex: UInt32 = 0x0010_0000           // IFM_FDX
    static let halfDuplex: UInt32 = 0x0020_0000           // IFM_HDX
    static let statusValid: UInt32 = 0x1                  // IFM_AVALID
    static let statusActive: UInt32 = 0x2                 // IFM_ACTIVE

    /// The media subtype number, extended bits included: the inverse of the
    /// header's `IFM_X_SUBTYPE`.
    public static func subtype(of word: UInt32) -> Int {
        Int((word & compatSubtypeMask) | ((word & extendedSubtypeMask) >> extendedShift))
    }

    /// The speed and duplex an Ethernet word names, or nil for another
    /// network type (Wi-Fi is 0x80), autoselect, none, or a subtype this
    /// table does not name.
    public static func decode(_ word: UInt32) -> EthernetMedia? {
        guard word & networkTypeMask == ethernet,
              let rate = rates[subtype(of: word)] else { return nil }
        let duplex: Duplex = word & fullDuplex != 0 ? .full : (word & halfDuplex != 0 ? .half : .unknown)
        return EthernetMedia(bitsPerSecond: rate, duplex: duplex)
    }

    /// Whether the media status word (`ifm_status`) says the link is up:
    /// nil when its valid bit is clear, because then it says nothing.
    public static func linkActive(status: UInt32) -> Bool? {
        guard status & statusValid != 0 else { return nil }
        return status & statusActive != 0
    }

    /// Line rate per Ethernet subtype, every one the SDK header names that has
    /// a single rate. HomePNA (17) and "other" (31) have none and are left out.
    static let rates: [Int: UInt64] = {
        let m: UInt64 = 1_000_000
        var table: [Int: UInt64] = [:]
        func set(_ subtypes: [Int], _ rate: UInt64) { for s in subtypes { table[s] = rate } }
        set([3, 4, 5, 12, 13], 10 * m)                                   // 10BaseT, 10Base2, 10Base5, STP, FL
        set([6, 7, 8, 9, 10, 52, 62], 100 * m)                           // 100BaseTX, FX, T4, VG, T2, 100BaseT, 100 SGMII
        set([11, 14, 15, 16, 24, 25, 41], 1_000 * m)                     // 1000BaseSX, LX, CX, T, CX-SGMII, KX, SGMII
        set([22, 32, 36, 63], 2_500 * m)                                 // 2500BaseT, SX, KX, X
        set([23, 64, 69, 70], 5_000 * m)                                 // 5000BaseT, 5GBase-KR variants
        set([18, 19, 20, 21, 26, 27, 28, 29, 33, 34, 35, 42, 59], 10_000 * m)  // 10G
        set([30], 20_000 * m)                                            // 20GBase-KR2
        set([40, 53, 54, 55, 58, 60, 61, 65, 66, 67, 68, 71, 86], 25_000 * m)  // 25G
        set([37, 38, 43, 44, 45, 72, 73, 74], 40_000 * m)                // 40G
        set([39, 56, 57, 75, 76, 77, 78, 79, 80, 81, 82, 83, 84, 85, 87, 88], 50_000 * m)  // 50G
        set([51], 56_000 * m)                                            // 56GBase-R4
        set([47, 48, 49, 50, 89, 90, 91, 92, 93, 94, 95, 96, 97, 98, 99, 100, 101, 102], 100_000 * m)  // 100G
        set(Array(103...112), 200_000 * m)                               // 200G
        set(Array(113...117), 400_000 * m)                               // 400G
        return table
    }()
}
