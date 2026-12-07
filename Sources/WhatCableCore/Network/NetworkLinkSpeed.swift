import Foundation

/// An interface's Ethernet speed and where it came from.
public struct NetworkLinkSpeed: Equatable, Sendable {
    public enum Source: Equatable, Sendable {
        /// The negotiated media word (`SIOCGIFXMEDIA` `ifm_active`).
        case networkStack
        /// The driver's `IOLinkSpeed`, used only when the stack names no speed.
        case registry
    }

    public let bitsPerSecond: UInt64
    public let duplex: EthernetMedia.Duplex
    public let source: Source

    public init(bitsPerSecond: UInt64, duplex: EthernetMedia.Duplex, source: Source) {
        self.bitsPerSecond = bitsPerSecond
        self.duplex = duplex
        self.source = source
    }

    /// 10 Mb/s, the slowest Ethernet. A smaller `IOLinkSpeed` is a driver
    /// writing another unit (the Mac's internal links write Mb/s), not a speed.
    static let minimumRegistryBitsPerSecond: UInt64 = 10_000_000

    /// The stack's negotiated media first; the registry's `IOLinkSpeed` only
    /// when that names no speed. `IOLinkSpeed` 0 means "not reported" (the
    /// DriverKit ECM driver writes 0 with a live gigabit link), never a speed.
    public static func resolve(mediaActive: UInt32?, registryLinkSpeed: UInt64?) -> NetworkLinkSpeed? {
        if let word = mediaActive, let media = EthernetMedia.decode(word) {
            return NetworkLinkSpeed(bitsPerSecond: media.bitsPerSecond, duplex: media.duplex, source: .networkStack)
        }
        if let registry = registryLinkSpeed, registry >= minimumRegistryBitsPerSecond {
            return NetworkLinkSpeed(bitsPerSecond: registry, duplex: .unknown, source: .registry)
        }
        return nil
    }
}
