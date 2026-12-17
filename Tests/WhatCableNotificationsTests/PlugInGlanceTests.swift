import Foundation
import Testing
@testable import WhatCableNotifications
@testable import WhatCableCore

@Suite("Plug-in glance notification lines")
struct PlugInGlanceTests {
    typealias Group = USBDeviceChangeGrouper.ChangeGroup
    static func group(_ id: UInt64, _ name: String = "Drive") -> Group {
        Group(rootID: id, rootName: name, rootLocationID: UInt32(id), memberNames: [])
    }
    static let en = Locale(identifier: "en_GB")
    static let v10 = PlugInGlance.PortVerdict(verdict: "Fast data link", copyTime: "≈1.3 min per 100 GB at this link speed")

    @Test("Settle window matches the e-marker read window")
    func windowMatches() {
        #expect(PlugInGlance.settleWindow == PortSummary.emarkerReadWindow)
        #expect(PlugInGlance.attachWindow > PlugInGlance.settleWindow)
    }

    @Test("One port for every group gives that port")
    func onePort() {
        let port = PlugInGlance.portForBatch([Self.group(1), Self.group(2)]) { _ in "A" }
        #expect(port == "A")
    }

    @Test("Two ports gives no port, so no lines")
    func twoPorts() {
        let port = PlugInGlance.portForBatch([Self.group(1), Self.group(2)]) { $0 == 1 ? "A" : "B" }
        #expect(port == nil)
    }

    @Test("Any unmappable group gives no port")
    func unmappable() {
        let port = PlugInGlance.portForBatch([Self.group(1), Self.group(2)]) { $0 == 1 ? "A" : nil }
        #expect(port == nil)
        #expect(PlugInGlance.portForBatch([]) { _ in "A" } == nil)
    }

    @Test("Inside the settle window: wait the remainder, never past 6.0 s after plug-in")
    func waitRemainder() {
        #expect(PlugInGlance.lookup(portKey: "A", connectionAge: 2, occupied: true) { Self.v10 } == .wait(.seconds(4)))
        #expect(PlugInGlance.lookup(portKey: "A", connectionAge: 0, occupied: true) { Self.v10 } == .wait(.seconds(6)))
    }

    @Test("Past the settle window: no added delay, lines added")
    func pastWindow() {
        #expect(PlugInGlance.lookup(portKey: "A", connectionAge: 6.0, occupied: true) { Self.v10 } == .ready(Self.v10))
        #expect(PlugInGlance.lookup(portKey: "A", connectionAge: 7, occupied: true) { Self.v10 } == .ready(Self.v10))
    }

    @Test("Port emptied, unknown port, unknown age, or an old connection (behind a dock): no lines")
    func exclusions() {
        #expect(PlugInGlance.lookup(portKey: "A", connectionAge: 7, occupied: false) { Self.v10 } == .none)
        #expect(PlugInGlance.lookup(portKey: nil, connectionAge: 2, occupied: true) { Self.v10 } == .none)
        #expect(PlugInGlance.lookup(portKey: "A", connectionAge: nil, occupied: true) { Self.v10 } == .none)
        #expect(PlugInGlance.lookup(portKey: "A", connectionAge: PlugInGlance.attachWindow + 1, occupied: true) { Self.v10 } == .none)
        #expect(PlugInGlance.lookup(portKey: "A", connectionAge: 7, occupied: true) { nil } == .none)
    }

    @Test("Verdict with a link speed carries the copy-time line")
    func verdictWithSpeed() {
        let v = PlugInGlance.verdict(headline: "Fast data link", linkSpeed: LinkSpeed(tier: .usb10g, badge: "10G"), locale: Self.en)
        #expect(v == Self.v10)
    }

    @Test("No link speed: verdict line only")
    func noLinkSpeed() {
        let v = PlugInGlance.verdict(headline: "Charging", linkSpeed: nil, locale: Self.en)
        #expect(PlugInGlance.bodyPrefix(v) == ["Charging"])
    }

    @Test("Lines come first, then today's body unchanged")
    func prefixOrder() {
        #expect(PlugInGlance.bodyPrefix(Self.v10) == ["Fast data link", "≈1.3 min per 100 GB at this link speed"])
        #expect(PlugInGlance.prefixed(body: "Samsung T7", with: PlugInGlance.bodyPrefix(Self.v10))
                == "Fast data link\n≈1.3 min per 100 GB at this link speed\nSamsung T7")
        #expect(PlugInGlance.prefixed(body: "", with: ["Charging"]) == "Charging")
        #expect(PlugInGlance.prefixed(body: "Samsung T7", with: []) == "Samsung T7")
    }
}
