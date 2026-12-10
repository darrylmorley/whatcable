import Foundation

/// Which USB-C port each network adapter is on.
///
/// A USB adapter belongs to the port whose attributed USB devices include its
/// USB device (`CableSnapshotContext.PortContext.attributedDevices`, the list
/// the port cards show, hubs and Thunderbolt docks included). Joined by
/// registry entry ID. No port, or more than one claiming the same device,
/// gives no port: the join never guesses.
///
/// Thunderbolt networking belongs to the port whose host Thunderbolt switch
/// sits under the same `acioN` controller root (`ThunderboltTopology
/// .hostRoot(forSocketID:in:)`, the join the port cards use for docks).
///
/// Ethernet on PCIe inside a Thunderbolt dock has no USB device: its
/// controller sits under the `apciecN` PCIe tunnel root, whose digit names
/// the same Thunderbolt controller as `acioN`
/// (`ThunderboltTopology.apciecRootName(fromAcioRootName:)`, the join the
/// port cards use for a dock's PCIe USB controllers), so it joins the port
/// that owns that `acioN`.
///
/// Not joined: Ethernet built into the Mac. Build the claims and read the
/// adapters on the same refresh: the USB join is by registry entry ID, which
/// changes when a device is replugged.
public enum NetworkAdapterPortJoin {
    /// One port, the registry entry IDs of the USB devices on it, and the
    /// `acioN` root of its host Thunderbolt switch.
    public struct Claim: Equatable, Sendable {
        public let portID: UInt64
        public let deviceIDs: Set<UInt64>
        public let thunderboltRootName: String?
        public init(portID: UInt64, deviceIDs: Set<UInt64>, thunderboltRootName: String? = nil) {
            self.portID = portID
            self.deviceIDs = deviceIDs
            self.thunderboltRootName = thunderboltRootName
        }
    }

    /// The claims the port cards already make, one per port.
    public static func claims(from context: CableSnapshotContext) -> [Claim] {
        context.portContexts.map {
            claim(port: $0.port, attributed: $0.attributedDevices, thunderboltSwitches: context.thunderboltSwitches)
        }
    }

    /// The same claims from the live watchers' values, for a screen that has
    /// no snapshot. `attributedDevices` is the list `CableSnapshotContext`
    /// stores, so both builders agree.
    public static func claims(ports: [AppleHPMInterface], devices: [USBDevice],
                              thunderboltSwitches: [IOThunderboltSwitch]) -> [Claim] {
        ports.map { port in
            claim(port: port,
                  attributed: TunnelledDeviceGrouping.attributedDevices(
                      for: port, in: devices, thunderboltSwitches: thunderboltSwitches),
                  thunderboltSwitches: thunderboltSwitches)
        }
    }

    private static func claim(port: AppleHPMInterface, attributed: [USBDevice],
                              thunderboltSwitches: [IOThunderboltSwitch]) -> Claim {
        let root = ThunderboltTopology.socketID(for: port)
            .flatMap { ThunderboltTopology.hostRoot(forSocketID: $0, in: thunderboltSwitches) }?
            .acioRootName
        return Claim(portID: port.id, deviceIDs: Set(attributed.map(\.id)), thunderboltRootName: root)
    }

    /// The port (`AppleHPMInterface.id`) the adapter is on, or nil.
    public static func portID(for adapter: NetworkAdapter, claims: [Claim]) -> UInt64? {
        let owners: [Claim]
        if adapter.kind == .thunderboltNetworking {
            guard let root = adapter.reading.thunderboltRootName else { return nil }
            owners = claims.filter { $0.thunderboltRootName == root }
        } else if let device = adapter.reading.usb?.registryEntryID {
            owners = claims.filter { $0.deviceIDs.contains(device) }
        } else if adapter.reading.usb == nil, let tunnel = adapter.reading.pcieTunnelRootName {
            // Never for an adapter on USB: a USB adapter on a dock's PCIe USB
            // controller is placed by its device, or not at all.
            owners = claims.filter {
                $0.thunderboltRootName.flatMap(ThunderboltTopology.apciecRootName(fromAcioRootName:)) == tunnel
            }
        } else {
            return nil
        }
        return owners.count == 1 ? owners[0].portID : nil
    }
}
