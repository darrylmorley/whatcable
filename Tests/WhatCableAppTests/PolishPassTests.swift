import Foundation
import Testing
@testable import WhatCable
import WhatCableAppKit
import WhatCableCore

/// The polish pass: the step chain, the DSC tint, the empty-ports grouping,
/// the sidebar's short port names, the header divider and the motion rules.
@Suite("Polish pass")
struct PolishPassTests {

    // MARK: - Charging chain

    @Test("A cable limit gives a two-step chain: the cable, tinted, then the charger")
    func cableLimitChain() {
        let chain = PortChain.charging(.cableLimit(cableW: 60, chargerW: 96))
        #expect(chain == PortChain(steps: [
            .init(label: PortChain.Labels.cable, value: "60W", isLimiting: true),
            .init(label: PortChain.Labels.charger, value: "96W", isLimiting: false),
        ]))
    }

    @Test("No other charging verdict names a limiting step, so none gets a chain",
          arguments: [
            ChargingDiagnostic.Bottleneck.noCharger,
            .chargerLimit(chargerW: 96),
            .possibleCableLimit(offeredW: 60, chargerRatedW: 96, negotiatedW: 60),
            .macLimit(negotiatedW: 30, chargerW: 96, cableW: 100),
            .fine(negotiatedW: 96),
            .standbyCharger(chargerW: 96),
          ])
    func otherVerdictsHaveNoChain(_ bottleneck: ChargingDiagnostic.Bottleneck) {
        #expect(PortChain.charging(bottleneck) == nil)
    }

    @Test("No charging diagnostic, no chain")
    func noDiagnosticNoChain() {
        #expect(PortChain.charging(nil) == nil)
    }

    // MARK: - DSC tint

    @Test("Compression (DSC) takes the blue info role, not the green positive one")
    func dscIsInfo() {
        #expect(DisplayBanner.role(for: .compressionActive) == .info)
        #expect(DisplayBanner.role(for: .fine) == .positive)
        #expect(DisplayBanner.role(for: .belowMonitorMax) == .warning)
        #expect(DisplayBanner.role(for: .adapterLimit) == .warning)
        #expect(DisplayBanner.role(for: .unknownMode) == .neutral)
    }

    // MARK: - Empty ports grouping

    @Test("Only an ended, not-live port with no fault becomes a single line")
    func idleRowRule() {
        #expect(EmptyPortGrouping.isIdleRow(visibility: .ended, isLive: false, hasConnectionFault: false, isSidebarPick: false))
        // Still live, settling, in the charger grace window, or carrying a
        // fault banner: keeps its full card.
        #expect(!EmptyPortGrouping.isIdleRow(visibility: .ended, isLive: true, hasConnectionFault: false, isSidebarPick: false))
        #expect(!EmptyPortGrouping.isIdleRow(visibility: .live, isLive: false, hasConnectionFault: false, isSidebarPick: false))
        #expect(!EmptyPortGrouping.isIdleRow(visibility: .transientFadingGrace, isLive: false, hasConnectionFault: false, isSidebarPick: false))
        #expect(!EmptyPortGrouping.isIdleRow(visibility: .ended, isLive: false, hasConnectionFault: true, isSidebarPick: false))
        // Picked in the window's sidebar: always the full card.
        #expect(!EmptyPortGrouping.isIdleRow(visibility: .ended, isLive: false, hasConnectionFault: false, isSidebarPick: true))
    }

    @Test("Liveness is worked out once per port and never traps on a repeated port")
    func livenessTable() {
        // `twin` repeats a's id but would answer differently, so the table
        // shows which answer wins.
        let a = port("Port-USB-C@1", type: "USB-C", number: 1, id: 10)
        let twin = port("Port-USB-C@3", type: "USB-C", number: 3, id: 10)
        let b = port("Port-USB-C@2", type: "USB-C", number: 2, id: 20)
        var calls = 0
        let table = EmptyPortGrouping.livenessByID([a, twin, b]) { p in
            calls += 1
            return p.portNumber != 1
        }
        #expect(table[10] == false)   // first answer kept
        #expect(table[20] == true)
        #expect(table.count == 2)
        #expect(calls == 3)
    }

    // MARK: - Sidebar short names

    /// `id` defaults to the port number (or 0), so fixtures never collide
    /// by chance.
    private func port(_ service: String, type: String?, number: Int?, description: String? = nil,
                      id: UInt64? = nil) -> AppleHPMInterface {
        AppleHPMInterface(
            id: id ?? UInt64(number ?? 0),
            serviceName: service,
            className: "AppleHPMInterfaceType10",
            portDescription: description,
            portTypeDescription: type,
            portNumber: number,
            connectionActive: false,
            activeCable: nil, opticalCable: nil, usbActive: nil, superSpeedActive: nil,
            usbModeType: nil, usbConnectString: nil,
            transportsSupported: [], transportsActive: [], transportsProvisioned: [],
            plugOrientation: nil, plugEventCount: nil, connectionCount: nil, overcurrentCount: nil,
            pinConfiguration: [:], powerCurrentLimits: [],
            firmwareVersion: nil, bootFlagsHex: nil, rawProperties: [:]
        )
    }

    @Test("USB-C ports read as type and number")
    func usbCShortName() {
        let p = port("Port-USB-C@2", type: "USB-C", number: 2, description: "Port-USB-C@2")
        #expect(MainWindowView.shortName(for: p, among: [p]) == "USB-C 2")
    }

    @Test("MagSafe 3 reads as its type alone, never \"MagSafe 3 1\"")
    func magSafeShortName() {
        let p = port("Port-MagSafe 3@1", type: "MagSafe 3", number: 1, description: "Port-MagSafe 3@1")
        #expect(MainWindowView.shortName(for: p, among: [p]) == "MagSafe 3")
    }

    @Test("Only MagSafe drops its number; another type ending in a digit keeps it")
    func trailingDigitTypeKeepsNumber() {
        let p = port("Port-USB4@2", type: "USB4", number: 2)
        #expect(MainWindowView.shortName(for: p, among: [p]) == "USB4 2")
    }

    @Test("A missing type or number falls back to the usual name")
    func missingPartFallsBack() {
        let noType = port("Port-USB-C@1", type: nil, number: 1, description: "Port-USB-C@1")
        let noNumber = port("Port-USB-C@4", type: "USB-C", number: nil, description: nil)
        #expect(MainWindowView.shortName(for: noType, among: [noType]) == "Port-USB-C@1")
        #expect(MainWindowView.shortName(for: noNumber, among: [noNumber]) == "Port-USB-C@4")
    }

    @Test("Two ports that would share a short name both keep their usual names")
    func clashFallsBack() {
        let a = port("Port-MagSafe 3@1", type: "MagSafe 3", number: 1, description: "Port-MagSafe 3@1")
        let b = port("Port-MagSafe 3@2", type: "MagSafe 3", number: 2, description: "Port-MagSafe 3@2")
        #expect(MainWindowView.shortName(for: a, among: [a, b]) == "Port-MagSafe 3@1")
        #expect(MainWindowView.shortName(for: b, among: [a, b]) == "Port-MagSafe 3@2")
    }

    // MARK: - Motion

    @Test("Pressed rows scale to 0.98, never under Reduce Motion")
    func pressScale() {
        #expect(WXMetrics.pressScale(isPressed: true, reduceMotion: false) == 0.98)
        #expect(WXMetrics.pressScale(isPressed: false, reduceMotion: false) == 1)
        #expect(WXMetrics.pressScale(isPressed: true, reduceMotion: true) == 1)
    }

    @Test("Hover fills fade over 0.18 s, and not at all under Reduce Motion")
    func hoverFade() {
        #expect(WXMetrics.hoverFade == 0.18)
        #expect(WXMetrics.hoverAnimation(reduceMotion: false) != nil)
        #expect(WXMetrics.hoverAnimation(reduceMotion: true) == nil)
    }

    // MARK: - Header capsule

    @Test("The header capsule puts the tool buttons, then a divider, then Refresh and Settings")
    func headerOrder() throws {
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/WhatCable/Views/ContentView.swift"), encoding: .utf8)
        let header = try #require(source.range(of: "private var header: some View {"))
        let footer = try #require(source.range(of: "private var footer: some View {"))
        let body = String(source[header.upperBound..<footer.lowerBound])
        let tools = try #require(body.range(of: "ForEach(Array(toolButtons.enumerated())"))
        let divider = try #require(body.range(of: "WXCapsuleDivider()"))
        let refresh = try #require(body.range(of: "refresh.bump()"))
        let settings = try #require(body.range(of: "refresh.showSettings = true"))
        #expect(tools.lowerBound < divider.lowerBound)
        #expect(divider.lowerBound < refresh.lowerBound)
        #expect(refresh.lowerBound < settings.lowerBound)
        // Only when there are tool buttons to divide off.
        let guardRange = try #require(body.range(of: "if !toolButtons.isEmpty {"))
        #expect(guardRange.upperBound <= divider.lowerBound)
        #expect(!body[guardRange.upperBound..<divider.lowerBound].contains("}"))
    }
}

/// The data chain: built only from a verdict that names the limit and the
/// faster parties that verdict already computed.
@Suite("Polish pass: data chain")
struct DataChainTests {
    private typealias L = PortChain.Labels

    @Test("Host limit, cable and device faster: this Mac tinted, then one merged step")
    func hostLimitTwoParties() {
        let chain = PortChain.data(.hostLimit(hostGbps: 40, capableGbps: 80), fasterParties: [.cable, .device])
        #expect(chain == PortChain(steps: [
            .init(label: L.thisMac, value: "40 Gbps", isLimiting: true),
            .init(label: "\(L.cable) · \(L.device)", value: "80 Gbps", isLimiting: false),
        ]))
    }

    @Test("Host limit, only the device faster: the cable is never named")
    func hostLimitDeviceOnly() {
        let chain = PortChain.data(.hostLimit(hostGbps: 5, capableGbps: 20), fasterParties: [.device])
        #expect(chain == PortChain(steps: [
            .init(label: L.thisMac, value: "5 Gbps", isLimiting: true),
            .init(label: L.device, value: "20 Gbps", isLimiting: false),
        ]))
    }

    @Test("Cable limit, only the Mac faster: the Mac sits before the cable, the device is never named")
    func cableLimitHostOnly() {
        let chain = PortChain.data(.cableLimit(cableGbps: 5, capableGbps: 20), fasterParties: [.host])
        #expect(chain == PortChain(steps: [
            .init(label: L.thisMac, value: "20 Gbps", isLimiting: false),
            .init(label: L.cable, value: "5 Gbps", isLimiting: true),
        ]))
    }

    @Test("Cable limit, Mac and device faster: the cable tinted, then one merged step")
    func cableLimitTwoParties() {
        let chain = PortChain.data(.cableLimit(cableGbps: 5, capableGbps: 20), fasterParties: [.host, .device])
        #expect(chain == PortChain(steps: [
            .init(label: L.cable, value: "5 Gbps", isLimiting: true),
            .init(label: "\(L.thisMac) · \(L.device)", value: "20 Gbps", isLimiting: false),
        ]))
    }

    @Test("A step's label only ever names parties in the faster set",
          arguments: [
            Set<DataLinkDiagnostic.Party>([.device]), [.cable], [.host], [.cable, .device], [.host, .device],
          ])
    func neverNamesPartiesOutsideTheSet(_ set: Set<DataLinkDiagnostic.Party>) {
        for bottleneck in [DataLinkDiagnostic.Bottleneck.hostLimit(hostGbps: 5, capableGbps: 20),
                           .cableLimit(cableGbps: 5, capableGbps: 20)] {
            let limiting: DataLinkDiagnostic.Party = if case .hostLimit = bottleneck { .host } else { .cable }
            let chain = PortChain.data(bottleneck, fasterParties: set)
            // A chain exactly when the set names a part besides the limit.
            guard !set.subtracting([limiting]).isEmpty else {
                #expect(chain == nil)
                continue
            }
            guard let chain else {
                Issue.record("expected a chain for \(bottleneck) with \(set)")
                continue
            }
            let other = chain.steps.first { !$0.isLimiting }!
            let named = Set(other.label.components(separatedBy: " · "))
            let allowed = Set(set.map(PortChain.label(for:)))
            #expect(named.isSubset(of: allowed), "\(other.label) names a party outside \(set)")
        }
    }

    @Test("One chain at most: the data chain wins, the charging chain shows only without one")
    func chainPrecedence() {
        let data = PortChain.data(.hostLimit(hostGbps: 5, capableGbps: 20), fasterParties: [.device])
        let charging = PortChain.charging(.cableLimit(cableW: 60, chargerW: 96))
        #expect(data != nil && charging != nil)
        let both = PortChain.pick(data: data, charging: charging)
        #expect(both.data == data && both.charging == nil)
        let chargingOnly = PortChain.pick(data: nil, charging: charging)
        #expect(chargingOnly.data == nil && chargingOnly.charging == charging)
        let neither = PortChain.pick(data: nil, charging: nil)
        #expect(neither.data == nil && neither.charging == nil)
    }

    @Test("No faster party in the set, or only the limiting one: no chain")
    func emptySetNoChain() {
        #expect(PortChain.data(.hostLimit(hostGbps: 5, capableGbps: 20), fasterParties: []) == nil)
        #expect(PortChain.data(.hostLimit(hostGbps: 5, capableGbps: 20), fasterParties: [.host]) == nil)
        #expect(PortChain.data(.cableLimit(cableGbps: 5, capableGbps: 20), fasterParties: [.cable]) == nil)
    }

    @Test("Other data verdicts get no data chain",
          arguments: [
            DataLinkDiagnostic.Bottleneck.fine(activeGbps: 40),
            .deviceLimit(deviceGbps: 10),
            .degraded(activeGbps: 10, expectedGbps: 40),
            .unknownCable(activeGbps: 40),
            .cableContradictsActive(cableGbps: 10, activeGbps: 40),
            .blockedBySecurity(signaledGbps: 40),
          ])
    func otherVerdictsNoChain(_ bottleneck: DataLinkDiagnostic.Bottleneck) {
        #expect(PortChain.data(bottleneck, fasterParties: [.host, .cable, .device]) == nil)
    }
}
