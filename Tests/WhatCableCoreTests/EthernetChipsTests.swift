import Foundation
import Testing
@testable import WhatCableCore

@Suite("Ethernet chips: top speed")
struct EthernetChipsTests {
    static func usb(_ vendor: Int, _ product: Int, _ name: String? = nil) -> NetworkAdapterReading {
        NetworkAdapterReading(bsdName: "en12", controllerClass: "IOSkywalkLegacyEthernet",
                              usb: .init(vendorID: vendor, productID: product, productName: name))
    }

    static func pci(_ vendor: UInt16, _ device: UInt16) -> NetworkAdapterReading {
        NetworkAdapterReading(bsdName: "en8", controllerClass: "IOSkywalkLegacyEthernet",
                              pcieTunnelRootName: "apciec0", pci: .init(vendorID: vendor, deviceID: device))
    }

    @Test("Each chip in the corpus gets its top speed from its ID")
    func table() {
        let cases: [(NetworkAdapterReading, UInt64)] = [
            (Self.usb(0x0BDA, 0x8152), 100_000_000),
            (Self.usb(0x0BDA, 0x8153), 1_000_000_000),
            (Self.usb(0x0BDA, 0x8156), 2_500_000_000),
            (Self.usb(0x0BDA, 0x8157), 5_000_000_000),
            (Self.usb(0x0BDA, 0x815A), 10_000_000_000),
            (Self.usb(0x0B95, 0x1790, "AX88179A"), 1_000_000_000),
            (Self.pci(0x8086, 0x1533), 1_000_000_000),
            (Self.pci(0x8086, 0x5502), 2_500_000_000),
            (Self.pci(0x1D6A, 0x04C0), 10_000_000_000),
        ]
        for (reading, speed) in cases {
            #expect(EthernetChips.topSpeed(of: reading) == .init(bitsPerSecond: speed, source: .chip),
                     "\(String(describing: reading.usb)) \(String(describing: reading.pci))")
        }
    }

    @Test("The shared ASIX ID counts only when the name says AX88179")
    func sharedASIXID() {
        #expect(EthernetChips.topSpeed(of: Self.usb(0x0B95, 0x1790, "DockCaseAxUSBToLAN")) == nil)
        #expect(EthernetChips.topSpeed(of: Self.usb(0x0B95, 0x1790)) == nil)
    }

    @Test("An unknown chip falls back to the speeds its name spells out")
    func nameFallback() {
        #expect(EthernetChips.topSpeed(of: Self.usb(0x1A86, 0x5394, "USB 10/100 LAN"))
                == .init(bitsPerSecond: 100_000_000, source: .productName))
        #expect(EthernetChips.topSpeed(of: Self.usb(0x17EF, 0x3069, "ThinkPad TBT3 LAN")) == nil)
        #expect(EthernetChips.topSpeed(of: Self.pci(0x8086, 0x9999)) == nil)
    }

    @Test("Names: slashes, the registry's underscores, and 2.5G never read as 2 and 5G")
    func names() {
        #expect(EthernetChips.productNameSpeed("USB 10/100/1000 LAN") == 1_000_000_000)
        #expect(EthernetChips.productNameSpeed("USB 10/100/1G/2.5G LAN") == 2_500_000_000)
        #expect(EthernetChips.productNameSpeed("USB 10/100/1G/2.5G/5G LAN") == 5_000_000_000)
        #expect(EthernetChips.productNameSpeed("USB 10/100/1G/2.5G/5G/10G LAN") == 10_000_000_000)
        #expect(EthernetChips.productNameSpeed("USB 10/100 LAN") == 100_000_000)
        #expect(EthernetChips.productNameSpeed("USB 10_100_1000 LAN") == 1_000_000_000)
        #expect(EthernetChips.productNameSpeed("USB 10_100_1G_2_5G LAN") == 2_500_000_000)
        #expect(EthernetChips.productNameSpeed("Belkin USB-C LAN") == nil)
        #expect(EthernetChips.productNameSpeed("AX88179A") == nil)
        // A unit style the list does not know: nothing, never "100 Mb/s".
        #expect(EthernetChips.productNameSpeed("USB 10/100M/1000M LAN") == nil)
        #expect(EthernetChips.productNameSpeed("USB 10/100/1000M LAN") == nil)
        #expect(EthernetChips.productNameSpeed("10/100/1000") == 1_000_000_000)
        // "/" and "." may border the list; a digit after them may not.
        #expect(EthernetChips.productNameSpeed("USB_10_100_1G_2_5G_LAN") == 2_500_000_000)
        #expect(EthernetChips.productNameSpeed("Gigabit LAN 10/100/1000.") == 1_000_000_000)
        #expect(EthernetChips.productNameSpeed("10/100/1000/GbE") == 1_000_000_000)
        #expect(EthernetChips.productNameSpeed("10/100/1000/2500") == nil)
        #expect(EthernetChips.productNameSpeed("X10/100/1000") == nil)
        // The same rule on the leading side, and letters in any script.
        #expect(EthernetChips.productNameSpeed("1/10/100/1000") == nil)
        #expect(EthernetChips.productNameSpeed("v1.10/100/1000") == nil)
        #expect(EthernetChips.productNameSpeed("Adapter.10/100/1000 LAN") == 1_000_000_000)
        #expect(EthernetChips.productNameSpeed("10/100/1000.5") == nil)
        #expect(EthernetChips.productNameSpeed("10/100/1000.LAN") == 1_000_000_000)
        #expect(EthernetChips.productNameSpeed("Ü10/100/1000") == nil)
        #expect(EthernetChips.productNameSpeed("10/100/1000é") == nil)
        // Underscores: matched as read, never rewritten to "/".
        #expect(EthernetChips.productNameSpeed("USB3_10_100_1G_2_5G_LAN") == 2_500_000_000)
        #expect(EthernetChips.productNameSpeed("USB3_10/100/1000_LAN") == 1_000_000_000)
        #expect(EthernetChips.productNameSpeed("USB3/10/100/1000") == nil)
        #expect(EthernetChips.productNameSpeed("USB 10_100M_1000M LAN") == nil)
        #expect(EthernetChips.productNameSpeed("USB 10_100_1000M LAN") == nil)
        #expect(EthernetChips.productNameSpeed("10_100_1000_2500") == nil)
        #expect(EthernetChips.productNameSpeed("USB 10/100_1000 LAN") == nil)
        #expect(EthernetChips.productNameSpeed("USB 10_100/1000 LAN") == nil)
        #expect(EthernetChips.productNameSpeed("USB 10_100_1G_2_5GBASE LAN") == nil)
        #expect(EthernetChips.productNameSpeed("USB 10_100_1G_2_5 LAN") == nil)
        #expect(EthernetChips.productNameSpeed("USB 10/100/1G/2.5 LAN") == nil)
        #expect(EthernetChips.productNameSpeed("USB 10/100/1000Mbps LAN") == nil)
        #expect(EthernetChips.productNameSpeed("USB 100/1000 LAN") == nil)
        #expect(EthernetChips.productNameSpeed("") == nil)
        #expect(EthernetChips.productNameSpeed("USB3_10_100_1000_LAN") == 1_000_000_000)
        #expect(EthernetChips.productNameSpeed("10_100_1G_2_5G_5G_10G") == 10_000_000_000)
        #expect(EthernetChips.productNameSpeed("10_100") == 100_000_000)
        #expect(EthernetChips.productNameSpeed("10_100_1000_2_5G") == 2_500_000_000)
        #expect(EthernetChips.productNameSpeed("USB 10/100/1G/2.5G/5G/10G_LAN") == 10_000_000_000)
        // Accepted: 2.5G in either spelling under either separator (the
        // speed read is the same).
        #expect(EthernetChips.productNameSpeed("USB 10/100/1000/2_5G LAN") == 2_500_000_000)
        #expect(EthernetChips.productNameSpeed("USB 10_100_1G_2.5G LAN") == 2_500_000_000)
        // Known, harmless: "1_10" can't be told from "USB3_10".
        #expect(EthernetChips.productNameSpeed("1_10_100_1000") == 1_000_000_000)
    }

    @Test("PCI IDs: 4 bytes of little-endian data only")
    func pciWords() {
        #expect(NetworkAdapterReading.pciWord(Data([0x86, 0x80, 0x00, 0x00])) == 0x8086)
        #expect(NetworkAdapterReading.pciWord(Data([0x00, 0x00, 0x02, 0x00])) == 0x02_0000)
        #expect(NetworkAdapterReading.pciWord("USI") == nil)
        #expect(NetworkAdapterReading.pciWord(Data([0x86, 0x80])) == nil)
        #expect(NetworkAdapterReading.pciWord(NSNumber(value: 0x8086)) == nil)
    }
}

@Suite("Network activity: live use and drops")
struct NetworkActivityTests {
    static func reading(in bytesIn: UInt64, out bytesOut: UInt64, at time: Double?, entry: UInt64 = 7,
                        name: String = "en12") -> NetworkAdapterReading {
        NetworkAdapterReading(bsdName: name, controllerClass: "IOSkywalkLegacyEthernet",
                              counters: .init(bytesIn: bytesIn, bytesOut: bytesOut),
                              registryEntryID: entry, readAt: time)
    }

    @Test("Rates use the real time between reads")
    func rates() {
        // 5,000,000 bytes in over 2.5 s = 16 Mb/s; 250,000 out = 0.8 Mb/s.
        let rates = NetworkActivity.rates(from: Self.reading(in: 1_000_000, out: 500_000, at: 100),
                                          to: Self.reading(in: 6_000_000, out: 750_000, at: 102.5))
        #expect(rates == .init(inBitsPerSecond: 16_000_000, outBitsPerSecond: 800_000))
    }

    @Test("An idle link reads 0")
    func idle() {
        let rates = NetworkActivity.rates(from: Self.reading(in: 9, out: 9, at: 10), to: Self.reading(in: 9, out: 9, at: 12))
        #expect(rates == .init(inBitsPerSecond: 0, outBitsPerSecond: 0))
    }

    @Test("No rate across a reset, a replug, a rename, or without a time that moves forward")
    func noRate() {
        let before = Self.reading(in: 1_000, out: 1_000, at: 10)
        #expect(NetworkActivity.rates(from: before, to: Self.reading(in: 10, out: 2_000, at: 12)) == nil)
        #expect(NetworkActivity.rates(from: before, to: Self.reading(in: 2_000, out: 2_000, at: 12, entry: 8)) == nil)
        #expect(NetworkActivity.rates(from: before, to: Self.reading(in: 2_000, out: 2_000, at: 12, name: "en13")) == nil)
        #expect(NetworkActivity.rates(from: before, to: Self.reading(in: 2_000, out: 2_000, at: 10)) == nil)
        #expect(NetworkActivity.rates(from: before, to: Self.reading(in: 2_000, out: 2_000, at: nil)) == nil)
    }

    @Test("The tracker waits a second for its baseline, and keeps the last good rate")
    func tracker() {
        var tracker = NetworkActivity.RateTracker()
        tracker.observe([Self.reading(in: 0, out: 0, at: 100)])
        #expect(tracker.rates.isEmpty)
        // 20 ms later, one 1500-byte packet: not a rate (it would read 600 kb/s).
        tracker.observe([Self.reading(in: 1_500, out: 0, at: 100.02)])
        #expect(tracker.rates.isEmpty)
        // 2 s after the baseline: 2,000,000 bytes = 8 Mb/s.
        tracker.observe([Self.reading(in: 2_000_000, out: 0, at: 102)])
        #expect(tracker.rates["en12"] == .init(inBitsPerSecond: 8_000_000, outBitsPerSecond: 0))
        // A counter reset gives no new rate: the last good one stays.
        tracker.observe([Self.reading(in: 10, out: 0, at: 104)])
        #expect(tracker.rates["en12"] == .init(inBitsPerSecond: 8_000_000, outBitsPerSecond: 0))
        // A replug (new entry ID) starts again; the adapter gone clears it.
        tracker.observe([Self.reading(in: 10, out: 0, at: 106, entry: 8)])
        #expect(tracker.rates["en12"] == nil)
        tracker.observe([])
        #expect(tracker.rates.isEmpty)
    }

    static func adapter(up: Bool?, entry: UInt64 = 7) -> NetworkAdapter {
        let status: UInt32? = switch up { case true?: 3; case false?: 1; case nil: nil }
        return NetworkAdapter(NetworkAdapterReading(bsdName: "en12", controllerClass: "IOSkywalkLegacyEthernet",
                                                    registryLinkStatus: status, registryEntryID: entry))
    }

    @Test("A drop is up then down; unknown states and a replug don't count")
    func drops() {
        var counter = NetworkActivity.DropCounter()
        counter.observe([Self.adapter(up: true)])
        counter.observe([Self.adapter(up: false)])      // 1
        counter.observe([Self.adapter(up: false)])
        counter.observe([Self.adapter(up: true)])
        counter.observe([Self.adapter(up: nil)])
        counter.observe([Self.adapter(up: false)])      // 2: up, unknown, down
        #expect(counter.drops("en12") == 2)
        counter.observe([Self.adapter(up: false, entry: 8)])
        #expect(counter.drops("en12") == 0)
        #expect(counter.drops("en99") == 0)
    }
}

@Suite("Network adapters: dock PCIe Ethernet port join")
struct NetworkAdapterPCIeJoinTests {
    static func dock(_ root: String?, usb: Bool = false) -> NetworkAdapter {
        NetworkAdapter(NetworkAdapterReading(
            bsdName: "en8", controllerClass: "IOSkywalkLegacyEthernet", registryLinkStatus: 3,
            usb: usb ? .init(vendorID: 0x0BDA, productID: 0x8153) : nil,
            pcieTunnelRootName: root, pci: .init(vendorID: 0x8086, deviceID: 0x1533)))
    }

    @Test("Dock PCIe Ethernet joins the port whose host switch sits under the matching acioN")
    func joins() {
        let claims = [NetworkAdapterPortJoin.Claim(portID: 10, deviceIDs: [], thunderboltRootName: "acio0"),
                      NetworkAdapterPortJoin.Claim(portID: 20, deviceIDs: [], thunderboltRootName: "acio2")]
        #expect(NetworkAdapterPortJoin.portID(for: Self.dock("apciec2"), claims: claims) == 20)
        #expect(NetworkAdapterPortJoin.portID(for: Self.dock("apciec0"), claims: claims) == 10)
    }

    @Test("No root, no matching port, two ports, or an adapter on USB: no port")
    func noPort() {
        let claims = [NetworkAdapterPortJoin.Claim(portID: 10, deviceIDs: [], thunderboltRootName: "acio0")]
        #expect(NetworkAdapterPortJoin.portID(for: Self.dock(nil), claims: claims) == nil)
        #expect(NetworkAdapterPortJoin.portID(for: Self.dock("apciec1"), claims: claims) == nil)
        let two = claims + [NetworkAdapterPortJoin.Claim(portID: 20, deviceIDs: [], thunderboltRootName: "acio0")]
        #expect(NetworkAdapterPortJoin.portID(for: Self.dock("apciec0"), claims: two) == nil)
        #expect(NetworkAdapterPortJoin.portID(for: Self.dock("apciec0", usb: true), claims: claims) == nil)
    }
}
