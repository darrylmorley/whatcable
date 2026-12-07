import Foundation
import Testing
@testable import WhatCableCore

@Suite("Network adapters: what is on a cable")
struct NetworkAdapterCableTests {
    @Test("Only Ethernet, Thunderbolt networking and Apple devices are on a cable")
    func kinds() {
        let on: [NetworkAdapter.Kind] = [.ethernet, .thunderboltNetworking, .appleDevice]
        let off: [NetworkAdapter.Kind] = [.internalLink, .virtualMachine, .wifi]
        for kind in on { #expect(kind.isOnCable, "\(kind)") }
        for kind in off { #expect(!kind.isOnCable, "\(kind)") }
    }

    /// The catch-all for an unknown driver is Ethernet, so a wireless adapter
    /// on a driver the list does not name (a third-party USB Wi-Fi dongle)
    /// is caught by its media word: network type 0x80 is IEEE 802.11.
    @Test("An unknown driver with a Wi-Fi media word is Wi-Fi, not Ethernet")
    func wifiByMedia() {
        let dongle = NetworkAdapterReading(bsdName: "en20", controllerClass: "SomeVendorWLANDriver",
                                           mediaActive: 0x0000_0080, usb: .init(vendorID: 0x0BDA, productID: 0xC811))
        #expect(NetworkAdapter.kind(of: dongle) == .wifi)
        let ethernet = NetworkAdapterReading(bsdName: "en21", controllerClass: "SomeVendorEthernetDriver",
                                             mediaActive: 0x0010_0030)
        #expect(NetworkAdapter.kind(of: ethernet) == .ethernet)
    }
}
