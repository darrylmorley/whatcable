import Foundation
import Testing
@testable import WhatCableCore

/// The network adapter model behind the Network screen: media word
/// decoding, speed resolution, sorting adapters by kind, and the bottleneck
/// verdict. Media words are the ones measured on the M5 MacBook and the mini
/// with probe 56 (2026-12-07); the subtype numbers are from the SDK's
/// `<net/if_media.h>`.
@Suite("Network adapters")
struct NetworkAdapterTests {
    private static let realtek = 0x0BDA
    private static let apple = 0x05AC
    private static let gig: UInt64 = 1_000_000_000

    // MARK: - Media words

    @Test("Media words decode to speed and duplex", arguments: [
        // Measured on the MacBook: en12 (Realtek 8153, 1 Gb/s) and en16's list.
        (UInt32(0x0010_0030), UInt64(1_000_000_000), EthernetMedia.Duplex.full),
        (0x0010_0036, 2_500_000_000, .full),
        (0x0010_0037, 5_000_000_000, .full),
        (0x0010_0035, 10_000_000_000, .full),
        (0x0010_0026, 100_000_000, .full),
        (0x0010_0023, 10_000_000, .full),
        // Measured on the mini: built-in en0, full duplex plus flow control.
        (0x0050_0026, 100_000_000, .full),
        // Built from the header: half duplex, and no duplex flag at all.
        (0x0020_0030, 1_000_000_000, .half),
        (0x0000_0030, 1_000_000_000, .unknown),
        // Extended subtypes: IFM_X(63) = 2500BaseX, IFM_X(52) = 100BaseT,
        // IFM_X(65) = 25GBase-T. Their low five bits alone would read as other
        // media (31, 20 = 10GbaseCX4, 1), so the extended bits must count.
        (0x0011_003F, 2_500_000_000, .full),
        (0x0011_0034, 100_000_000, .full),
        (0x0012_0021, 25_000_000_000, .full),
    ])
    func decodes(word: UInt32, bitsPerSecond: UInt64, duplex: EthernetMedia.Duplex) {
        #expect(EthernetMedia.decode(word) == EthernetMedia(bitsPerSecond: bitsPerSecond, duplex: duplex))
    }

    @Test("Extended subtype numbers include bits 16 to 19")
    func subtypes() {
        #expect(EthernetMedia.subtype(of: 0x0010_0030) == 16)
        #expect(EthernetMedia.subtype(of: 0x0011_003F) == 63)
        #expect(EthernetMedia.subtype(of: 0x0011_0034) == 52)
        #expect(EthernetMedia.subtype(of: 0x0013_0036) == 118)
    }

    @Test("Words that name no Ethernet speed decode to nothing", arguments: [
        UInt32(0x0000_0020),  // autoselect (measured: TB networking, vmenet)
        0x0000_0022,          // none (measured: an idle adapter)
        0x0010_0020,          // autoselect, full duplex (measured: Thunderbolt networking)
        0x0000_0080,          // Wi-Fi network type (measured: en0 on the MacBook)
        0x0013_0036,          // IFM_X(118): past the subtypes this table names
        0,
    ])
    func noSpeed(word: UInt32) {
        #expect(EthernetMedia.decode(word) == nil)
    }

    @Test("The media status word says whether the link is up")
    func linkActive() {
        #expect(EthernetMedia.linkActive(status: 0x3) == true)
        #expect(EthernetMedia.linkActive(status: 0x1) == false)
        #expect(EthernetMedia.linkActive(status: 0x0) == nil)  // not valid: unknown
    }

    // MARK: - Speed

    @Test("The network stack's speed wins, even where the registry says 0")
    func stackSpeedWins() {
        // en12 on the MacBook: DriverKit ECM, IOLinkSpeed 0, media 1000baseT.
        #expect(NetworkLinkSpeed.resolve(mediaActive: 0x0010_0030, registryLinkSpeed: 0)
                == NetworkLinkSpeed(bitsPerSecond: Self.gig, duplex: .full, source: .networkStack))
        #expect(NetworkLinkSpeed.resolve(mediaActive: 0x0010_0030, registryLinkSpeed: 2_500_000_000)?.bitsPerSecond == Self.gig)
    }

    @Test("The registry's speed is used when the stack has none, never when it is 0")
    func registryFallback() {
        #expect(NetworkLinkSpeed.resolve(mediaActive: nil, registryLinkSpeed: 2_500_000_000)
                == NetworkLinkSpeed(bitsPerSecond: 2_500_000_000, duplex: .unknown, source: .registry))
        #expect(NetworkLinkSpeed.resolve(mediaActive: 0x0010_0020, registryLinkSpeed: 100_000_000)?.source == .registry)
        #expect(NetworkLinkSpeed.resolve(mediaActive: nil, registryLinkSpeed: 0) == nil)
        #expect(NetworkLinkSpeed.resolve(mediaActive: 0x0010_0020, registryLinkSpeed: nil) == nil)
    }

    // MARK: - Kind

    private static func reading(_ controller: String, interface: String? = nil, name: String = "en9",
                                usbVendor: Int? = nil, usbProduct: Int = 0) -> NetworkAdapterReading {
        NetworkAdapterReading(bsdName: name, controllerClass: controller, interfaceClass: interface,
                              usb: usbVendor.map { .init(vendorID: $0, productID: usbProduct) })
    }

    @Test("Adapters are sorted by driver and USB maker")
    func kinds() {
        typealias K = NetworkAdapter.Kind
        let cases: [(NetworkAdapterReading, K)] = [
            (Self.reading("AppleUSBNCMData", usbVendor: Self.realtek, usbProduct: 0x8156), .ethernet),
            (Self.reading("IOSkywalkLegacyEthernet", usbVendor: Self.realtek, usbProduct: 0x8153), .ethernet),
            (Self.reading("AppleUSBNCMData", usbVendor: 0x0B95, usbProduct: 0x1790), .ethernet),
            (Self.reading("AppleEthernetAquantiaAqtion113"), .ethernet),
            (Self.reading("BCM5701Enet"), .ethernet),
            // Apple's own USB Ethernet Adapter is Ethernet, not an Apple device.
            (Self.reading("AppleUSBEthernet", usbVendor: Self.apple, usbProduct: 0x1402), .ethernet),
            (Self.reading("AppleUSBNCM11Data", usbVendor: Self.apple, usbProduct: 0x12A8), .appleDevice),
            (Self.reading("AppleUSBEthernetHostAQM", usbVendor: Self.apple, usbProduct: 0x12A8), .appleDevice),
            (Self.reading("AppleUSBNCMData", interface: "AppleUSBHostNCMRestrictedEthernetInterface",
                          name: "anri0", usbVendor: Self.apple, usbProduct: 0x1114), .appleDevice),
            (Self.reading("AppleUSBNCMData", interface: "AppleUSBHostNCMRestrictedEthernetInterface", name: "anri3"), .appleDevice),
            // The T2 "iBridge" link on Intel Macs: Apple vendor, NCM driver.
            (Self.reading("AppleUSBNCMData", usbVendor: Self.apple, usbProduct: 0x8233), .appleDevice),
            // An Apple-made adapter on an Ethernet driver, whatever its product ID.
            (Self.reading("AppleUSBEthernet", usbVendor: Self.apple, usbProduct: 0x9999), .ethernet),
            (Self.reading("AppleUSBDeviceNCM11Data", interface: "IOEthernetInterface", name: "en4"), .internalLink),
            (Self.reading("AppleUSBDeviceNCMData", interface: "AppleUSBDeviceNCMPrivateEthernetInterface", name: "anpi0"), .internalLink),
            (Self.reading("IOUserEthernetController", name: "vmenet0"), .virtualMachine),
            (Self.reading("IO80211Controller", name: "en0"), .wifi),
            (Self.reading("AppleBCMWLANCore", name: "en0"), .wifi),
            (Self.reading("AppleThunderboltIPPort", interface: "IOEthernetInterface", name: "en2"), .thunderboltNetworking),
        ]
        for (reading, kind) in cases {
            #expect(NetworkAdapter.kind(of: reading) == kind, "\(reading.controllerClass) \(reading.bsdName)")
        }
    }

    // MARK: - Adapter

    @Test("Link state comes from the stack, then the registry")
    func linkUp() {
        var r = Self.reading("AppleUSBNCMData", usbVendor: Self.realtek)
        #expect(NetworkAdapter(r).linkUp == nil)
        r.registryLinkStatus = 3
        #expect(NetworkAdapter(r).linkUp == true)
        r.registryLinkStatus = 1
        #expect(NetworkAdapter(r).linkUp == false)
        r.mediaStatus = 0x3  // the stack outranks the registry
        #expect(NetworkAdapter(r).linkUp == true)
    }

    @Test("Supported speeds are the distinct decodable ones, slowest first")
    func supported() {
        // en12 on the MacBook, as probe 56 wrote it.
        var r = Self.reading("IOSkywalkLegacyEthernet", usbVendor: Self.realtek)
        r.mediaSupported = [0x22, 0x20, 0x0010_0023, 0x0010_0026, 0x0010_0030, 0x0010_0036, 0x0010_0037, 0x0000_0030]
        #expect(NetworkAdapter(r).supportedSpeeds == [10_000_000, 100_000_000, Self.gig, 2_500_000_000, 5_000_000_000])
    }

    @Test("Thunderbolt networking has no speed: its figures are nominal")
    func thunderboltHasNoSpeed() {
        // en2 on the MacBook: IOLinkSpeed 80 Gb/s, media autoselect, baudrate 0xFFFFFFFF.
        var r = Self.reading("AppleThunderboltIPPort", interface: "IOEthernetInterface", name: "en2")
        r.registryLinkSpeed = 80_000_000_000
        r.registryLinkStatus = 3
        r.mediaActive = 0x0010_0020
        r.mediaStatus = 0x3
        r.thunderboltPeerModel = "Mac16,11"
        let adapter = NetworkAdapter(r)
        #expect(adapter.kind == .thunderboltNetworking)
        #expect(adapter.linkUp == true)
        #expect(adapter.speed == nil)
    }

    // MARK: - Verdict

    private static func ethernet(usbLink: UInt64?, active: UInt32?, status: UInt32 = 0x3,
                                 registrySpeed: UInt64? = 0, product: UInt16 = 0x8156,
                                 name: String? = nil) -> NetworkAdapter {
        NetworkAdapter(NetworkAdapterReading(
            bsdName: "en9", controllerClass: "AppleUSBNCMData", registryLinkSpeed: registrySpeed,
            mediaActive: active, mediaStatus: status,
            usb: .init(vendorID: realtek, productID: Int(product), productName: name, linkBitsPerSecond: usbLink)))
    }

    @Test("A gigabit link over USB 2 is limited by the USB link")
    func usbTwo() {
        // The corpus case: Realtek 8153 on a 480 Mb/s USB link, link up.
        let adapter = Self.ethernet(usbLink: 480_000_000, active: 0x0010_0030, product: 0x8153)
        #expect(NetworkVerdict.evaluate(adapter) == .usbLinkLimits(usbBitsPerSecond: 480_000_000, ethernetBitsPerSecond: Self.gig))
    }

    @Test("A 2.5 Gb/s chip running at 1 Gb/s is below its top speed")
    func belowTop() {
        let adapter = Self.ethernet(usbLink: 5_000_000_000, active: 0x0010_0030)
        #expect(NetworkVerdict.evaluate(adapter) == .belowTopSpeed(ethernetBitsPerSecond: Self.gig, topBitsPerSecond: 2_500_000_000))
    }

    @Test("A gigabit chip at 1 Gb/s is at its top speed, whatever the driver lists")
    func atTop() {
        // en12: RTL8153 on AppleUserECM, which lists 2500Base-T and 5000Base-T.
        var reading = Self.ethernet(usbLink: 5_000_000_000, active: 0x0010_0030, product: 0x8153).reading
        reading.mediaSupported = [0x0010_0030, 0x0010_0036, 0x0010_0037]
        #expect(NetworkVerdict.evaluate(NetworkAdapter(reading)) == .atTopSpeed(bitsPerSecond: Self.gig))
    }

    @Test("A USB link equal to the Ethernet speed limits it: USB's rate is before encoding")
    func usbEqual() {
        // 5 Gb/s Ethernet on a 5 Gb/s USB link (8b/10b: at most 4 Gb/s of data).
        let adapter = Self.ethernet(usbLink: 5_000_000_000, active: 0x0010_0037, product: 0x8157)
        #expect(NetworkVerdict.evaluate(adapter) == .usbLinkLimits(usbBitsPerSecond: 5_000_000_000, ethernetBitsPerSecond: 5_000_000_000))
    }

    @Test("Speed only for a link known to be up")
    func speedNeedsLiveLink() {
        // A media word with no status from either source: no speed.
        let unknown = NetworkAdapter(NetworkAdapterReading(
            bsdName: "en9", controllerClass: "AppleUSBNCMData", mediaActive: 0x0010_0030,
            usb: .init(vendorID: Self.realtek, productID: 0x8153)))
        #expect(unknown.linkUp == nil)
        #expect(unknown.speed == nil)
        #expect(Self.ethernet(usbLink: nil, active: 0x0010_0030, status: 0x1).speed == nil)
        #expect(Self.ethernet(usbLink: nil, active: 0x0010_0030, status: 0x3).speed?.bitsPerSecond == Self.gig)
    }

    @Test("The order: no link, then half duplex, then a slow USB link, then the chip's top speed")
    func order() {
        // Down beats everything.
        #expect(NetworkVerdict.evaluate(Self.ethernet(usbLink: 480_000_000, active: 0x0010_0030, status: 0x1)) == .noLink)
        // Half duplex on USB 2 (0x0020_0030: 1000baseT half): half duplex first.
        #expect(NetworkVerdict.evaluate(Self.ethernet(usbLink: 480_000_000, active: 0x0020_0030))
                == .halfDuplex(ethernetBitsPerSecond: Self.gig))
        // A slow USB link beats a below-top-speed link.
        #expect(NetworkVerdict.evaluate(Self.ethernet(usbLink: 480_000_000, active: 0x0010_0030))
                == .usbLinkLimits(usbBitsPerSecond: 480_000_000, ethernetBitsPerSecond: Self.gig))
    }

    @Test("No verdict without a live link's speed, an Ethernet adapter, or a known chip")
    func noVerdict() {
        // A USB link faster than the Ethernet link, chip unknown (Realtek 0x9999, no speeds in its name).
        #expect(NetworkVerdict.evaluate(Self.ethernet(usbLink: 10_000_000_000, active: 0x0010_0030, product: 0x9999)) == nil)
        // Speed unknown: DriverKit ECM with no stack reading.
        #expect(NetworkVerdict.evaluate(Self.ethernet(usbLink: 480_000_000, active: nil, status: 0x3, registrySpeed: 0)) == nil)
        // Not Ethernet: an iPhone on USB 2 at 100 Mb/s.
        let phone = NetworkAdapter(NetworkAdapterReading(
            bsdName: "en7", controllerClass: "AppleUSBNCM11Data", registryLinkSpeed: 100_000_000, registryLinkStatus: 3,
            usb: .init(vendorID: Self.apple, productID: 0x12A8, linkBitsPerSecond: 480_000_000)))
        #expect(NetworkVerdict.evaluate(phone) == nil)
        // Link state unknown.
        let unknown = NetworkAdapter(NetworkAdapterReading(
            bsdName: "en9", controllerClass: "AppleUSBNCMData", usb: .init(vendorID: Self.realtek, productID: 0x8153)))
        #expect(NetworkVerdict.evaluate(unknown) == nil)
    }
}
