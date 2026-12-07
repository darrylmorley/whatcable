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
/// Not joined: Ethernet on PCIe inside a Thunderbolt dock. It has no USB
/// device, and its controller sits under the `apciecN` tunnel root, not
/// `acioN`. Build the claims and read the adapters on the same refresh: the
/// USB join is by registry entry ID, which changes when a device is replugged.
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
        context.portContexts.map { portContext in
            let root = ThunderboltTopology.socketID(for: portContext.port)
                .flatMap { ThunderboltTopology.hostRoot(forSocketID: $0, in: context.thunderboltSwitches) }?
                .acioRootName
            return Claim(portID: portContext.port.id, deviceIDs: Set(portContext.attributedDevices.map(\.id)),
                         thunderboltRootName: root)
        }
    }

    /// The port (`AppleHPMInterface.id`) the adapter is on, or nil.
    public static func portID(for adapter: NetworkAdapter, claims: [Claim]) -> UInt64? {
        let owners: [Claim]
        if adapter.kind == .thunderboltNetworking {
            guard let root = adapter.reading.thunderboltRootName else { return nil }
            owners = claims.filter { $0.thunderboltRootName == root }
        } else {
            guard let device = adapter.reading.usb?.registryEntryID else { return nil }
            owners = claims.filter { $0.deviceIDs.contains(device) }
        }
        return owners.count == 1 ? owners[0].portID : nil
    }
}
