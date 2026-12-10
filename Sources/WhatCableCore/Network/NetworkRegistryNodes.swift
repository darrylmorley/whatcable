import Foundation

/// The registry nodes around one network interface, as plain property
/// dictionaries: what the live reader copies out of IOKit, and what the tests
/// rebuild from a recorded snapshot. Turning them into a reading is shared, so
/// the replay tests run the same parsing the app does.
public struct NetworkRegistryNodes {
    /// The controller: the interface's IOService parent, which publishes
    /// `IOLinkSpeed`, `IOLinkStatus` and `IOActiveMedium`. Its class is the
    /// name IOKit reports (`IOObjectCopyClass`), which honours
    /// `IOClassNameOverride`: Apple silicon Wi-Fi is `IO80211Controller` here,
    /// though `ioreg` shows its `IOSkywalkLegacyEthernet` class.
    public var controllerClass: String
    public var controller: [String: Any]
    /// The interface node: `BSD Name`.
    public var interfaceClass: String?
    public var interface: [String: Any]
    /// The nearest node above the controller that publishes `UsbLinkSpeed`
    /// (the USB device), if the adapter is on USB.
    public var usbDevice: [String: Any]?
    /// That USB device's registry entry ID.
    public var usbDeviceEntryID: UInt64?
    /// The `acioN` Thunderbolt controller root above the controller, if any.
    public var thunderboltRootName: String?
    /// The `apciecN` PCIe tunnel root above the controller, if any.
    public var pcieTunnelRootName: String?
    /// The controller's IOService parent: a DriverKit controller's driver
    /// (`IOUserClass`) publishes there (AppleUserECM above the
    /// IOSkywalkLegacyEthernet controller).
    public var driver: [String: Any]?
    /// The nearest PCI device above the controller whose class code is
    /// Ethernet (0x020000): `vendor-id`, `device-id`.
    public var pciDevice: [String: Any]?
    /// The controller's registry entry ID.
    public var controllerEntryID: UInt64?

    public init(controllerClass: String, controller: [String: Any],
                interfaceClass: String? = nil, interface: [String: Any] = [:], usbDevice: [String: Any]? = nil,
                usbDeviceEntryID: UInt64? = nil, thunderboltRootName: String? = nil,
                pcieTunnelRootName: String? = nil, driver: [String: Any]? = nil, pciDevice: [String: Any]? = nil,
                controllerEntryID: UInt64? = nil) {
        self.usbDeviceEntryID = usbDeviceEntryID
        self.pcieTunnelRootName = pcieTunnelRootName; self.driver = driver; self.pciDevice = pciDevice
        self.controllerEntryID = controllerEntryID
        self.thunderboltRootName = thunderboltRootName
        self.controllerClass = controllerClass; self.controller = controller
        self.interfaceClass = interfaceClass; self.interface = interface; self.usbDevice = usbDevice
    }
}

extension NetworkRegistryNodes {
    /// The registry keys the parser reads, named here only: the live reader
    /// copies exactly these.
    public static let linkSpeedKey = "IOLinkSpeed"
    public static let linkStatusKey = "IOLinkStatus"
    public static let activeMediumKey = "IOActiveMedium"
    public static let bsdNameKey = "BSD Name"
    public static let builtInKey = "IOBuiltin"
    public static let userClassKey = "IOUserClass"
    /// The product name with its slashes ("USB 10/100/1000 LAN"); `USB
    /// Product Name` writes them as underscores.
    public static let productStringKey = "kUSBProductString"
    public static let productNameKey = "USB Product Name"
    public static let pciVendorKey = "vendor-id"
    public static let pciDeviceKey = "device-id"
    public static let pciClassKey = "class-code"
    /// PCI base class 0x02 (network), subclass 0x00 (Ethernet).
    public static let pciEthernetClass: UInt32 = 0x02_0000
    public static let controllerKeys = [linkSpeedKey, linkStatusKey, activeMediumKey, userClassKey]
    public static let interfaceKeys = [bsdNameKey, builtInKey]
    public static let driverKeys = [userClassKey]
    public static let usbDeviceKeys = ["idVendor", "idProduct", productNameKey, productStringKey, "UsbLinkSpeed"]
    public static let pciDeviceKeys = [pciVendorKey, pciDeviceKey]
}

extension NetworkAdapterReading {
    /// The registry half of a reading; the network-stack fields (media words,
    /// counters) are left for the caller. Nil when the interface has no BSD
    /// name: a controller without one is not an adapter anyone can use. A
    /// value of the wrong type is left out, never guessed.
    public init?(registry nodes: NetworkRegistryNodes) {
        guard let name = nodes.interface[NetworkRegistryNodes.bsdNameKey] as? String, !name.isEmpty else { return nil }
        var usb: USBLink?
        if let device = nodes.usbDevice, let vendor = Self.unsigned(device["idVendor"]) {
            usb = USBLink(vendorID: Int(vendor), productID: Int(Self.unsigned(device["idProduct"]) ?? 0),
                          productName: (device[NetworkRegistryNodes.productStringKey] as? String)
                              ?? device[NetworkRegistryNodes.productNameKey] as? String,
                          linkBitsPerSecond: Self.unsigned(device["UsbLinkSpeed"]),
                          registryEntryID: nodes.usbDeviceEntryID)
        }
        var word: UInt32?
        if let text = nodes.controller[NetworkRegistryNodes.activeMediumKey] as? String, !text.isEmpty { word = UInt32(text, radix: 16) }
        self.init(bsdName: name, controllerClass: nodes.controllerClass,
                  interfaceClass: nodes.interfaceClass,
                  registryLinkSpeed: Self.unsigned(nodes.controller[NetworkRegistryNodes.linkSpeedKey]),
                  registryLinkStatus: Self.flags(nodes.controller[NetworkRegistryNodes.linkStatusKey]),
                  mediaActive: word, usb: usb, thunderboltRootName: nodes.thunderboltRootName,
                  pcieTunnelRootName: nodes.pcieTunnelRootName,
                  pci: Self.pciDevice(nodes.pciDevice),
                  driverName: (nodes.controller[NetworkRegistryNodes.userClassKey] as? String)
                      ?? nodes.driver?[NetworkRegistryNodes.userClassKey] as? String,
                  isBuiltIn: (nodes.interface[NetworkRegistryNodes.builtInKey] as? NSNumber)?.boolValue,
                  registryEntryID: nodes.controllerEntryID)
    }

    /// A PCI ID property: 4 bytes of data, little-endian, the ID in the low
    /// 16 bits. Anything else (`vendor-id` is a string on some other nodes)
    /// is left out.
    static func pciID(_ value: Any?) -> UInt16? {
        pciWord(value).map { UInt16(truncatingIfNeeded: $0) }
    }

    /// A 4-byte little-endian PCI property word (`class-code`, the IDs).
    public static func pciWord(_ value: Any?) -> UInt32? {
        guard let data = value as? Data, data.count == 4 else { return nil }
        return data.enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) }
    }

    static func pciDevice(_ properties: [String: Any]?) -> PCIDevice? {
        guard let properties,
              let vendor = pciID(properties[NetworkRegistryNodes.pciVendorKey]),
              let device = pciID(properties[NetworkRegistryNodes.pciDeviceKey]) else { return nil }
        return PCIDevice(vendorID: vendor, deviceID: device)
    }

    /// A 32-bit flag word: its bits as stored, whatever the number's sign.
    static func flags(_ value: Any?) -> UInt32? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFNumberGetTypeID() else { return nil }
        return UInt32(truncatingIfNeeded: number.int64Value)
    }

    /// A registry number. IOKit hands numbers over as `NSNumber`; a string,
    /// a boolean or a negative number is not a count or a rate here.
    static func unsigned(_ value: Any?) -> UInt64? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFNumberGetTypeID(),
              number.int64Value >= 0 else { return nil }  // CFNumbers are signed; no rate nears 2^63
        return number.uint64Value
    }
}
