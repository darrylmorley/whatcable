import Foundation

/// The raw values one network interface publishes: the registry side
/// (driver class, `IOLinkSpeed`, `IOLinkStatus`, the USB device above it)
/// and the network stack's media words. Built by the live reader, or from a
/// recorded snapshot in tests: nothing here reads hardware.
public struct NetworkAdapterReading: Equatable, Sendable {
    public struct USBLink: Equatable, Sendable {
        public var vendorID: Int
        public var productID: Int
        public var productName: String?
        public var linkBitsPerSecond: UInt64?
        /// The USB device's registry entry ID: the same `USBDevice.id` the
        /// port cards list, so the adapter joins to its port through it.
        public var registryEntryID: UInt64?
        public init(vendorID: Int, productID: Int, productName: String? = nil, linkBitsPerSecond: UInt64? = nil,
                    registryEntryID: UInt64? = nil) {
            self.vendorID = vendorID; self.productID = productID
            self.productName = productName; self.linkBitsPerSecond = linkBitsPerSecond
            self.registryEntryID = registryEntryID
        }
    }
    public struct Counters: Equatable, Sendable {
        public var packetsIn: UInt64, packetsOut: UInt64, bytesIn: UInt64, bytesOut: UInt64
        public var errorsIn: UInt64, errorsOut: UInt64, collisions: UInt64
        public init(packetsIn: UInt64 = 0, packetsOut: UInt64 = 0, bytesIn: UInt64 = 0, bytesOut: UInt64 = 0,
                    errorsIn: UInt64 = 0, errorsOut: UInt64 = 0, collisions: UInt64 = 0) {
            self.packetsIn = packetsIn; self.packetsOut = packetsOut; self.bytesIn = bytesIn
            self.bytesOut = bytesOut; self.errorsIn = errorsIn; self.errorsOut = errorsOut; self.collisions = collisions
        }
    }
    /// A PCI Ethernet controller's IDs: Ethernet inside a Thunderbolt dock.
    public struct PCIDevice: Equatable, Sendable {
        public var vendorID: UInt16
        public var deviceID: UInt16
        public init(vendorID: UInt16, deviceID: UInt16) { self.vendorID = vendorID; self.deviceID = deviceID }
    }
    public var bsdName: String
    public var controllerClass: String
    public var interfaceClass: String?
    public var registryLinkSpeed: UInt64?
    public var registryLinkStatus: UInt32?
    public var mediaActive: UInt32?
    public var mediaStatus: UInt32?
    public var mediaSupported: [UInt32]
    public var usb: USBLink?
    public var thunderboltPeerModel: String?
    /// The `acioN` Thunderbolt controller root the interface hangs from:
    /// for Thunderbolt networking, the one controller per USB-C port.
    public var thunderboltRootName: String?
    public var counters: Counters?
    /// The `apciecN` PCIe tunnel root above a PCI controller: Ethernet in a
    /// Thunderbolt dock. Its digit names the same controller as `acioN`.
    public var pcieTunnelRootName: String?
    public var pci: PCIDevice?
    /// The DriverKit driver's own name (`IOUserClass`, e.g. AppleUserECM),
    /// when the controller is a DriverKit one.
    public var driverName: String?
    /// The interface's `IOBuiltin`: Ethernet built into the Mac.
    public var isBuiltIn: Bool?
    /// The controller's registry entry ID: a replug gives a new one.
    public var registryEntryID: UInt64?
    /// When the counters were read, in seconds on a monotonic clock.
    public var readAt: Double?

    public init(bsdName: String, controllerClass: String, interfaceClass: String? = nil,
                registryLinkSpeed: UInt64? = nil, registryLinkStatus: UInt32? = nil,
                mediaActive: UInt32? = nil, mediaStatus: UInt32? = nil, mediaSupported: [UInt32] = [],
                usb: USBLink? = nil, thunderboltPeerModel: String? = nil, thunderboltRootName: String? = nil,
                counters: Counters? = nil, pcieTunnelRootName: String? = nil, pci: PCIDevice? = nil,
                driverName: String? = nil, isBuiltIn: Bool? = nil, registryEntryID: UInt64? = nil,
                readAt: Double? = nil) {
        self.thunderboltRootName = thunderboltRootName
        self.pcieTunnelRootName = pcieTunnelRootName; self.pci = pci; self.driverName = driverName
        self.isBuiltIn = isBuiltIn; self.registryEntryID = registryEntryID; self.readAt = readAt
        self.bsdName = bsdName; self.controllerClass = controllerClass; self.interfaceClass = interfaceClass
        self.registryLinkSpeed = registryLinkSpeed; self.registryLinkStatus = registryLinkStatus
        self.mediaActive = mediaActive; self.mediaStatus = mediaStatus; self.mediaSupported = mediaSupported
        self.usb = usb; self.thunderboltPeerModel = thunderboltPeerModel; self.counters = counters
    }
}

/// One network interface, sorted by kind, with its link state and speed
/// worked out.
public struct NetworkAdapter: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// A wired Ethernet adapter: USB, Thunderbolt dock, PCIe or built in.
        case ethernet
        /// A Thunderbolt link to another computer (Thunderbolt Bridge).
        case thunderboltNetworking
        /// An iPhone, iPad, Studio Display or T2 "iBridge" sharing a network link.
        case appleDevice
        /// The Mac's own internal USB device links (`anpi`, `en4`-`en6` on the M5).
        case internalLink
        /// A virtual machine's interface (`vmenet`).
        case virtualMachine
        case wifi

        /// Reached over a cable: what WhatCable shows. Wi-Fi, virtual
        /// machines and the Mac's internal links are not.
        public var isOnCable: Bool {
            switch self {
            case .ethernet, .thunderboltNetworking, .appleDevice: true
            case .internalLink, .virtualMachine, .wifi: false
            }
        }
    }

    public let reading: NetworkAdapterReading
    public let kind: Kind
    /// Up, down, or nil when neither source says.
    public let linkUp: Bool?
    /// Only for a link known to be up: nil when the link is down or its state
    /// unknown (a media word left from an earlier link is not a speed), and
    /// always nil for Thunderbolt networking, whose figures are nominal
    /// (80 Gb/s, baudrate 0xFFFFFFFF).
    public let speed: NetworkLinkSpeed?
    /// The distinct speeds the adapter offers, slowest first.
    public let supportedSpeeds: [UInt64]

    public init(_ reading: NetworkAdapterReading) {
        self.reading = reading
        kind = Self.kind(of: reading)
        if let status = reading.mediaStatus, let up = EthernetMedia.linkActive(status: status) {
            linkUp = up
        } else if let status = reading.registryLinkStatus, status & 0x1 != 0 {
            linkUp = status & 0x2 != 0  // kIONetworkLinkValid, kIONetworkLinkActive
        } else {
            linkUp = nil
        }
        speed = (kind == .thunderboltNetworking || linkUp != true)
            ? nil
            : NetworkLinkSpeed.resolve(mediaActive: reading.mediaActive, registryLinkSpeed: reading.registryLinkSpeed)
        supportedSpeeds = Array(Set(reading.mediaSupported.compactMap { EthernetMedia.decode($0)?.bitsPerSecond })).sorted()
    }

    static let appleVendorID = 0x05AC
    static let ieee80211: UInt32 = 0x0000_0080  // IFM_IEEE80211

    /// Sorted by driver and USB maker, the measured classes first (150
    /// format 1 snapshots and the corpus, 2026-12-07).
    public static func kind(of reading: NetworkAdapterReading) -> Kind {
        let controller = reading.controllerClass
        let interface = reading.interfaceClass ?? ""
        if controller == "AppleThunderboltIPPort" { return .thunderboltNetworking }
        if controller.hasPrefix("IO80211") || controller.hasPrefix("AppleBCMWLAN") || interface == "IOUserNetworkWLAN" {
            return .wifi
        }
        // Any driver whose media word says IEEE 802.11 (network type 0x80):
        // the catch-all below is Ethernet, so an unnamed wireless driver (a
        // third-party USB Wi-Fi dongle) must not reach it.
        if let word = reading.mediaActive, word & EthernetMedia.networkTypeMask == ieee80211 { return .wifi }
        if controller == "IOUserEthernetController" || reading.bsdName.hasPrefix("vmenet") { return .virtualMachine }
        // The Mac's side of its internal USB device links (anpi, en4-en6).
        if controller.hasPrefix("AppleUSBDeviceNCM") || interface.hasPrefix("AppleUSBDeviceNCM") { return .internalLink }
        if interface.hasPrefix("AppleUSBHostNCMRestricted") { return .appleDevice }
        // An Apple device shares its network over the drivers Apple's own
        // devices use (NCM, the iPhone's AQM). Apple-made Ethernet adapters
        // (the MC704 USB Ethernet Adapter, 05AC:1402) use an Ethernet driver
        // and stay Ethernet.
        if let usb = reading.usb, usb.vendorID == appleVendorID,
           controller.hasPrefix("AppleUSBNCM") || controller.hasPrefix("AppleUSBEthernetHost") {
            return .appleDevice
        }
        return .ethernet
    }
}
