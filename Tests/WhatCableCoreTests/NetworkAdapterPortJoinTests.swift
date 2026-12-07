import Foundation
import Testing
@testable import WhatCableCore

@Suite("Network adapters: port join")
struct NetworkAdapterPortJoinTests {

    static func adapter(usbEntryID: UInt64?) -> NetworkAdapter {
        NetworkAdapter(NetworkAdapterReading(
            bsdName: "en12", controllerClass: "IOSkywalkLegacyEthernet", registryLinkStatus: 3,
            usb: usbEntryID.map { .init(vendorID: 0x0BDA, productID: 0x8153, registryEntryID: $0) }))
    }

    @Test("The port whose devices include the adapter's USB device")
    func onePort() {
        let claims = [NetworkAdapterPortJoin.Claim(portID: 10, deviceIDs: [1, 2]),
                      NetworkAdapterPortJoin.Claim(portID: 20, deviceIDs: [3, 0x1000_C654_F])]
        #expect(NetworkAdapterPortJoin.portID(for: Self.adapter(usbEntryID: 0x1000_C654_F), claims: claims) == 20)
        #expect(NetworkAdapterPortJoin.portID(for: Self.adapter(usbEntryID: 1), claims: claims) == 10)
    }

    @Test("No port claims it: no port")
    func noPort() {
        let claims = [NetworkAdapterPortJoin.Claim(portID: 10, deviceIDs: [1, 2])]
        #expect(NetworkAdapterPortJoin.portID(for: Self.adapter(usbEntryID: 99), claims: claims) == nil)
    }

    @Test("Two ports claim it: no port, never a guess")
    func twoClaimants() {
        let claims = [NetworkAdapterPortJoin.Claim(portID: 10, deviceIDs: [5]),
                      NetworkAdapterPortJoin.Claim(portID: 20, deviceIDs: [5])]
        #expect(NetworkAdapterPortJoin.portID(for: Self.adapter(usbEntryID: 5), claims: claims) == nil)
    }

    @Test("An adapter not on USB, or with no device ID, has no port here")
    func notUSB() {
        let claims = [NetworkAdapterPortJoin.Claim(portID: 10, deviceIDs: [0])]
        #expect(NetworkAdapterPortJoin.portID(for: Self.adapter(usbEntryID: nil), claims: claims) == nil)
        let tb = NetworkAdapter(NetworkAdapterReading(bsdName: "en2", controllerClass: "AppleThunderboltIPPort"))
        #expect(NetworkAdapterPortJoin.portID(for: tb, claims: claims) == nil)
    }
}

@Suite("Network adapters: Thunderbolt networking port join")
struct NetworkAdapterThunderboltJoinTests {
    static func tb(_ root: String?) -> NetworkAdapter {
        NetworkAdapter(NetworkAdapterReading(bsdName: "en2", controllerClass: "AppleThunderboltIPPort",
                                             registryLinkStatus: 3, thunderboltRootName: root))
    }

    @Test("Thunderbolt networking joins the port whose host switch shares its acioN")
    func sameRoot() {
        let claims = [NetworkAdapterPortJoin.Claim(portID: 10, deviceIDs: [], thunderboltRootName: "acio0"),
                      NetworkAdapterPortJoin.Claim(portID: 20, deviceIDs: [], thunderboltRootName: "acio1")]
        #expect(NetworkAdapterPortJoin.portID(for: Self.tb("acio1"), claims: claims) == 20)
    }

    @Test("No root, no match, or two ports on one root: no port")
    func noTBPort() {
        let one = [NetworkAdapterPortJoin.Claim(portID: 10, deviceIDs: [], thunderboltRootName: "acio0")]
        #expect(NetworkAdapterPortJoin.portID(for: Self.tb(nil), claims: one) == nil)
        #expect(NetworkAdapterPortJoin.portID(for: Self.tb("acio3"), claims: one) == nil)
        let two = one + [NetworkAdapterPortJoin.Claim(portID: 20, deviceIDs: [], thunderboltRootName: "acio0")]
        #expect(NetworkAdapterPortJoin.portID(for: Self.tb("acio0"), claims: two) == nil)
    }

    /// The acio join is for Thunderbolt networking only: a USB adapter in a
    /// dock is placed by its USB device, never by the root above it.
    @Test("A USB adapter is not placed by its Thunderbolt root")
    func usbIgnoresRoot() {
        let usb = NetworkAdapter(NetworkAdapterReading(
            bsdName: "en12", controllerClass: "IOSkywalkLegacyEthernet", registryLinkStatus: 3,
            usb: .init(vendorID: 0x0BDA, productID: 0x8153, registryEntryID: 7), thunderboltRootName: "acio0"))
        let claims = [NetworkAdapterPortJoin.Claim(portID: 10, deviceIDs: [], thunderboltRootName: "acio0")]
        #expect(NetworkAdapterPortJoin.portID(for: usb, claims: claims) == nil)
    }
}
