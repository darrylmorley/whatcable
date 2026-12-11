import Foundation
import Testing
@testable import WhatCableCore

/// `emarkerActionHint`: set only when the e-marker state line says the
/// cable's details are missing and what would get them read. Every other
/// state line is context, so the popover leaves it behind Details.
@Suite("E-marker action hint")
struct PortSummaryActionHintTests {

    private func port(active: [String], supported: [String]) -> USBCPort {
        USBCPort(
            id: 1, serviceName: "Port-USB-C@1", className: "AppleHPMInterfaceType10",
            portDescription: "Port-USB-C@1", portTypeDescription: "USB-C", portNumber: 1,
            connectionActive: true, activeCable: nil, opticalCable: nil,
            usbActive: nil, superSpeedActive: nil, usbModeType: nil, usbConnectString: nil,
            transportsSupported: supported, transportsActive: active, transportsProvisioned: [],
            plugOrientation: nil, plugEventCount: nil, connectionCount: nil, overcurrentCount: nil,
            pinConfiguration: [:], powerCurrentLimits: [], firmwareVersion: nil,
            bootFlagsHex: nil, rawProperties: [:]
        )
    }

    private func cable(vdos: [UInt32]) -> USBPDSOP {
        USBPDSOP(
            id: 99, endpoint: .sopPrime, parentPortType: 2, parentPortNumber: 1,
            vendorID: 0x2B1D, productID: 0x1901, bcdDevice: 0x97, vdos: vdos, specRevision: 3
        )
    }

    private func state(_ s: PortSummary) -> String? {
        s.groups.first { $0.kind == .emarker }?.subtitle
    }

    private let tb = (active: ["CIO", "USB3"], supported: ["CC", "CIO", "USB3"])

    @Test("Present but not read: the hint is the state line")
    func presentNotRead() {
        let s = PortSummary(port: port(active: tb.active, supported: tb.supported), identities: [cable(vdos: [])])
        #expect(state(s)?.contains("not read on this connection") == true, "\(String(describing: state(s)))")
        #expect(s.emarkerActionHint == state(s))
    }

    @Test("No e-marker response over Thunderbolt: the hint is the state line")
    func noResponse() {
        let s = PortSummary(port: port(active: tb.active, supported: tb.supported))
        #expect(state(s)?.hasPrefix("No e-marker response") == true, "\(String(describing: state(s)))")
        #expect(s.emarkerActionHint == state(s))
    }

    @Test("No e-marker read below 3A without Thunderbolt: the hint is the state line")
    func noRead() {
        let s = PortSummary(port: port(active: ["USB3"], supported: ["CC", "USB3"]))
        #expect(state(s)?.hasPrefix("No e-marker read") == true, "\(String(describing: state(s)))")
        #expect(s.emarkerActionHint == state(s))
    }

    @Test("Still reading: a state line, but no hint")
    func reading() {
        let s = PortSummary(port: port(active: tb.active, supported: tb.supported), connectionAge: 1)
        #expect(state(s)?.hasPrefix("Reading cable details") == true, "\(String(describing: state(s)))")
        #expect(s.emarkerActionHint == nil)
    }

    @Test("USB-only port: a state line, but no hint")
    func usbOnlyPort() {
        let s = PortSummary(port: port(active: ["USB3"], supported: ["USB3"]))
        #expect(state(s)?.contains("USB-only") == true, "\(String(describing: state(s)))")
        #expect(s.emarkerActionHint == nil)
    }

    @Test("A read e-marker: no state line, no hint")
    func readEmarker() {
        let s = PortSummary(
            port: port(active: tb.active, supported: tb.supported),
            identities: [cable(vdos: [0x1C002B1D, 0x00000000, 0x19010097, 0x32084842])]
        )
        #expect(s.emarkerActionHint == nil)
    }
}
