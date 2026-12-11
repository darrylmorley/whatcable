import Foundation
import Testing
@testable import WhatCable
import WhatCableCore

/// The window sidebar's port rows: an empty port draws no status text (the
/// hollow ring says it), but VoiceOver still hears that nothing is connected.
@Suite("Sidebar empty ports")
struct SidebarEmptyPortTests {

    @Test("Empty ports draw no status text; every other status does")
    func statusTextOnlyForConnected() {
        #expect(!MainWindowView.showsStatusText(.empty))
        let others: [PortSummary.Status] = [.charging, .batteryFull, .dataDevice, .thunderboltCable, .displayCable, .unknown]
        for status in others {
            #expect(MainWindowView.showsStatusText(status), "\(status)")
        }
    }

    /// The row's accessibility value is the summary headline, so the empty
    /// port's must still say nothing is connected.
    @Test("An empty port's headline, read by VoiceOver, says nothing is connected")
    func emptyHeadlineSaysNothingConnected() {
        let port = USBCPort(
            id: 1, serviceName: "Port-USB-C@1", className: "AppleHPMInterfaceType10",
            portDescription: "Port-USB-C@1", portTypeDescription: "USB-C", portNumber: 1,
            connectionActive: false, activeCable: nil, opticalCable: nil,
            usbActive: nil, superSpeedActive: nil, usbModeType: nil, usbConnectString: nil,
            transportsSupported: [], transportsActive: [], transportsProvisioned: [],
            plugOrientation: nil, plugEventCount: nil, connectionCount: nil, overcurrentCount: nil,
            pinConfiguration: [:], powerCurrentLimits: [], firmwareVersion: nil,
            bootFlagsHex: nil, rawProperties: [:]
        )
        let summary = PortSummary(port: port)
        #expect(summary.status == .empty)
        #expect(summary.headline == String(localized: "Nothing connected", bundle: _coreLocalizedBundle))
    }
}
