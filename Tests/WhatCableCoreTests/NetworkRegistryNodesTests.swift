import Foundation
import Testing
@testable import WhatCableCore

/// The shared registry parsing (`NetworkAdapterReading.init(registry:)`). Dictionaries are shaped as IOKit hands them over:
/// numbers as `NSNumber`, `IOActiveMedium` as a hex string. Values are the
/// M5 MacBook's own, read with `ioreg` on 2026-12-07.
@Suite("Network adapters: registry parsing")
struct NetworkRegistryNodesTests {

    /// The Realtek 8153 adapter on Apple's DriverKit driver: `IOLinkSpeed` 0
    /// and an empty `IOActiveMedium`, under a USB 5 Gb/s device.
    static let realtek = NetworkRegistryNodes(
        controllerClass: "IOSkywalkLegacyEthernet",
        controller: ["IOLinkSpeed": NSNumber(value: 0), "IOLinkStatus": NSNumber(value: 3), "IOActiveMedium": ""],
        interfaceClass: "IOSkywalkLegacyEthernetInterface",
        interface: ["BSD Name": "en12", "IOInterfaceType": NSNumber(value: 6)],
        usbDevice: ["idVendor": NSNumber(value: 0x0BDA), "idProduct": NSNumber(value: 0x8153),
                    "USB Product Name": "USB 10/100/1000 LAN", "UsbLinkSpeed": NSNumber(value: UInt64(5_000_000_000))])

    @Test("Every registry value lands in its field")
    func realtekParses() throws {
        let r = try #require(NetworkAdapterReading(registry: Self.realtek))
        #expect(r.bsdName == "en12")
        #expect(r.controllerClass == "IOSkywalkLegacyEthernet")
        #expect(r.interfaceClass == "IOSkywalkLegacyEthernetInterface")
        #expect(r.registryLinkSpeed == 0)
        #expect(r.registryLinkStatus == 3)
        #expect(r.mediaActive == nil, "an empty IOActiveMedium is no word")
        #expect(r.usb == .init(vendorID: 0x0BDA, productID: 0x8153, productName: "USB 10/100/1000 LAN",
                               linkBitsPerSecond: 5_000_000_000))
    }

    @Test("IOActiveMedium is read as a hex word", arguments: [
        ("00100030", UInt32?(0x0010_0030)), ("00100020", 0x0010_0020), ("", nil), ("zz", nil),
    ])
    func activeMedium(text: String, word: UInt32?) throws {
        var nodes = Self.realtek
        nodes.controller["IOActiveMedium"] = text
        #expect(try #require(NetworkAdapterReading(registry: nodes)).mediaActive == word)
    }

    @Test("Values of the wrong type are ignored, never guessed")
    func wrongTypes() throws {
        var nodes = Self.realtek
        nodes.controller = ["IOLinkSpeed": "1000", "IOLinkStatus": "3", "IOActiveMedium": NSNumber(value: 0x0010_0030)]
        nodes.usbDevice = ["idVendor": "0BDA", "UsbLinkSpeed": NSNumber(value: 480_000_000)]
        let r = try #require(NetworkAdapterReading(registry: nodes))
        #expect(r.registryLinkSpeed == nil)
        #expect(r.registryLinkStatus == nil)
        #expect(r.mediaActive == nil)
        #expect(r.usb == nil, "a USB device without a numeric vendor ID is not reported")
    }

    @Test("No BSD name, no reading: a controller without an interface is not an adapter")
    func needsBSDName() {
        var nodes = Self.realtek
        nodes.interface = [:]
        #expect(NetworkAdapterReading(registry: nodes) == nil)
        nodes.interface = ["BSD Name": ""]
        #expect(NetworkAdapterReading(registry: nodes) == nil)
    }

    @Test("No USB device above: no USB link")
    func notOnUSB() throws {
        var nodes = Self.realtek
        nodes.usbDevice = nil
        #expect(try #require(NetworkAdapterReading(registry: nodes)).usb == nil)
    }
}

@Suite("Network adapters: implausible registry numbers")
struct NetworkRegistryPlausibilityTests {
    @Test("A negative registry number is no number")
    func negative() throws {
        var nodes = NetworkRegistryNodesTests.realtek
        nodes.controller["IOLinkSpeed"] = NSNumber(value: -1)
        nodes.usbDevice?["UsbLinkSpeed"] = NSNumber(value: Int64(-480_000_000))
        let r = try #require(NetworkAdapterReading(registry: nodes))
        #expect(r.registryLinkSpeed == nil)
        #expect(r.usb?.linkBitsPerSecond == nil)
    }

    /// The Mac's internal links write `IOLinkSpeed` in Mb/s (100 for a
    /// 100 Mb/s link). Below 10 Mb/s, the slowest Ethernet, the registry
    /// value is not taken as bits per second.
    @Test("A registry speed below 10 Mb/s is not a speed")
    func belowTenMegabits() {
        #expect(NetworkLinkSpeed.resolve(mediaActive: nil, registryLinkSpeed: 1_000) == nil)
        #expect(NetworkLinkSpeed.resolve(mediaActive: nil, registryLinkSpeed: 9_999_999) == nil)
        #expect(NetworkLinkSpeed.resolve(mediaActive: nil, registryLinkSpeed: 10_000_000)?.bitsPerSecond == 10_000_000)
    }
}

@Suite("Network adapters: link status flag word")
struct NetworkRegistryLinkStatusTests {
    /// `IOLinkStatus` is a flag word, not a count: a driver that stores it
    /// as a signed 32-bit number with the high bit set still means its bits.
    @Test("A link status stored as a negative signed number keeps its bits")
    func signedFlagWord() throws {
        var nodes = NetworkRegistryNodesTests.realtek
        nodes.controller["IOLinkStatus"] = NSNumber(value: Int32(bitPattern: 0x8000_0003))
        #expect(try #require(NetworkAdapterReading(registry: nodes)).registryLinkStatus == 0x8000_0003)
    }
}
