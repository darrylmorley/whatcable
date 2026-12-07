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

    public init(controllerClass: String, controller: [String: Any],
                interfaceClass: String? = nil, interface: [String: Any] = [:], usbDevice: [String: Any]? = nil,
                usbDeviceEntryID: UInt64? = nil, thunderboltRootName: String? = nil) {
        self.usbDeviceEntryID = usbDeviceEntryID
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
    public static let controllerKeys = [linkSpeedKey, linkStatusKey, activeMediumKey]
    public static let interfaceKeys = [bsdNameKey]
    public static let usbDeviceKeys = ["idVendor", "idProduct", "USB Product Name", "UsbLinkSpeed"]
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
                          productName: device["USB Product Name"] as? String,
                          linkBitsPerSecond: Self.unsigned(device["UsbLinkSpeed"]),
                          registryEntryID: nodes.usbDeviceEntryID)
        }
        var word: UInt32?
        if let text = nodes.controller[NetworkRegistryNodes.activeMediumKey] as? String, !text.isEmpty { word = UInt32(text, radix: 16) }
        self.init(bsdName: name, controllerClass: nodes.controllerClass,
                  interfaceClass: nodes.interfaceClass,
                  registryLinkSpeed: Self.unsigned(nodes.controller[NetworkRegistryNodes.linkSpeedKey]),
                  registryLinkStatus: Self.flags(nodes.controller[NetworkRegistryNodes.linkStatusKey]),
                  mediaActive: word, usb: usb, thunderboltRootName: nodes.thunderboltRootName)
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
