import Foundation
import Testing
@testable import WhatCable
import WhatCableCore

/// The popover's Details row: the fact groups start hidden in the popover,
/// open and close on demand, start open when a fact line warns, and are
/// always shown in the window.
@Suite("Popover Details row")
struct FactsDisclosureTests {

    private func makePort(emarker: Bool?) -> USBCPort {
        USBCPort(
            id: 1, serviceName: "Port-USB-C@1", className: "AppleHPMInterfaceType10",
            portDescription: "Port-USB-C@1", portTypeDescription: "USB-C", portNumber: 1,
            connectionActive: true, activeCable: emarker, opticalCable: nil,
            usbActive: nil, superSpeedActive: nil, usbModeType: nil, usbConnectString: nil,
            transportsSupported: ["CC", "CIO", "USB3"], transportsActive: ["CIO", "USB3"],
            transportsProvisioned: [], plugOrientation: nil, plugEventCount: nil,
            connectionCount: nil, overcurrentCount: nil, pinConfiguration: [:],
            powerCurrentLimits: [], firmwareVersion: nil, bootFlagsHex: nil, rawProperties: [:]
        )
    }

    /// Issue #111's CalDigit cable: passive ID Header. `bitThree` set is the
    /// layout contradiction on its own.
    private func caldigit(bitThree: Bool) -> USBPDSOP {
        USBPDSOP(
            id: 99, endpoint: .sopPrime, parentPortType: 2, parentPortNumber: 1,
            vendorID: 0x2B1D, productID: 0x1901, bcdDevice: 0x97,
            vdos: [0x1C002B1D, 0x00000000, 0x19010097, bitThree ? 0x3208485A : 0x32084842],
            specRevision: 3
        )
    }

    private static let warningLines = [
        "the port controller detects an active cable",
        "carries active-cable structure",
    ]

    private func startsExpanded(port: USBCPort, cable: USBPDSOP) -> Bool {
        FactsDisclosure.startsExpanded(classification: CableClassification.resolve(identity: cable, port: port))
    }

    private func hasWarningLine(port: USBCPort, cable: USBPDSOP) -> Bool {
        PortSummary(port: port, identities: [cable]).groups
            .flatMap(\.lines)
            .contains { line in Self.warningLines.contains { line.contains($0) } }
    }

    @Test("In the popover the facts start collapsed")
    func collapsedByDefault() {
        #expect(!FactsDisclosure.startsExpanded(classification: nil))
        let plain = startsExpanded(port: makePort(emarker: false), cable: caldigit(bitThree: false))
        #expect(!plain)
        #expect(!FactsDisclosure.showsFacts(isWindowSurface: false, expanded: plain))
        #expect(FactsDisclosure.showsToggle(isWindowSurface: false, present: [.factGroups]))
    }

    @Test("The Details row opens and closes the facts")
    func expandsAndCollapses() {
        #expect(FactsDisclosure.showsFacts(isWindowSurface: false, expanded: true))
        #expect(!FactsDisclosure.showsFacts(isWindowSurface: false, expanded: false))
        #expect(!FactsDisclosure.showsToggle(isWindowSurface: false, present: []))
    }

    @Test("A warning fact line is never hidden: the facts start open",
          arguments: [(true, false), (true, true), (nil as Bool?, true)])
    func warningsNeverHidden(emarker: Bool?, bitThree: Bool) {
        let port = makePort(emarker: emarker)
        let cable = caldigit(bitThree: bitThree)
        #expect(hasWarningLine(port: port, cable: cable), "fixture must carry a warning line")
        #expect(startsExpanded(port: port, cable: cable))
    }

    /// Guard: the flag and the wording must agree. If PortSummary gains or
    /// drops a warning line without the flag following, this fails.
    @Test("The open-by-default flag matches the warning lines exactly",
          arguments: [true, false, nil as Bool?], [true, false])
    func flagMatchesWarningLines(emarker: Bool?, bitThree: Bool) {
        let port = makePort(emarker: emarker)
        let cable = caldigit(bitThree: bitThree)
        #expect(startsExpanded(port: port, cable: cable) == hasWarningLine(port: port, cable: cable))
    }

    @Test("The window always shows the facts and has no Details row")
    func windowUnaffected() {
        for expanded in [true, false] {
            #expect(FactsDisclosure.showsFacts(isWindowSurface: true, expanded: expanded))
        }
        #expect(!FactsDisclosure.showsToggle(isWindowSurface: true, present: Set(FactsDisclosure.Section.allCases)))
        for section in FactsDisclosure.Section.allCases {
            #expect(FactsDisclosure.shows(section, isWindowSurface: true, expanded: false), "\(section)")
        }
    }

    // MARK: - Which sections the row hides

    /// The approved popover card: verdict, chain, callouts, then the Details
    /// row with the action buttons. Everything else is behind the row.
    @Test("Exactly the reference sections sit behind Details")
    func hiddenSet() {
        let hidden = Set(FactsDisclosure.Section.allCases.filter(FactsDisclosure.isBehindDetails))
        #expect(hidden == [.factGroups, .connectedDevices, .tunnelledDevices, .powerProfiles, .reportCable])
    }

    @Test("Verdict, chain, callouts, billboard and action buttons are never hidden",
          arguments: [FactsDisclosure.Section.headline, .chain, .callouts, .billboard, .actions, .technicalDetails])
    func alwaysVisible(section: FactsDisclosure.Section) {
        #expect(FactsDisclosure.shows(section, isWindowSurface: false, expanded: false))
    }

    @Test("Each hidden section is collapsed in the popover and opens with the row",
          arguments: [FactsDisclosure.Section.factGroups, .connectedDevices, .tunnelledDevices, .powerProfiles, .reportCable])
    func hiddenSectionsToggle(section: FactsDisclosure.Section) {
        #expect(!FactsDisclosure.shows(section, isWindowSurface: false, expanded: false))
        #expect(FactsDisclosure.shows(section, isWindowSurface: false, expanded: true))
        // Any one of them alone is enough to show the row.
        #expect(FactsDisclosure.showsToggle(isWindowSurface: false, present: [section]))
    }

    // MARK: - Hints that stay outside Details

    /// An e-marker that is present but returned nothing carries the
    /// "Present, but not read…" action hint, shown while the facts are hidden.
    @Test("The cable's action hint stays visible while the facts are hidden")
    func actionHintVisible() {
        let unread = USBPDSOP(
            id: 99, endpoint: .sopPrime, parentPortType: 2, parentPortNumber: 1,
            vendorID: 0x2B1D, productID: 0x1901, bcdDevice: 0x97, vdos: [], specRevision: 3
        )
        let summary = PortSummary(port: makePort(emarker: nil), identities: [unread])
        #expect(summary.emarkerActionHint != nil, "fixture must carry the hint")
        #expect(FactsDisclosure.visibleHint(summary, isWindowSurface: false, expanded: false) == summary.emarkerActionHint)
    }

    /// Other state lines and lines stay behind the row: only the action
    /// hint is ever returned.
    @Test("A state line that is not an action hint stays behind Details")
    func otherStateStaysHidden() {
        let reading = PortSummary(port: makePort(emarker: nil), connectionAge: 1)
        #expect(reading.groups.first { $0.kind == .emarker }?.subtitle != nil, "fixture must carry a state line")
        #expect(FactsDisclosure.visibleHint(reading, isWindowSurface: false, expanded: false) == nil)
    }

    @Test("No separate hint when the e-marker card shows it: expanded, or the window")
    func noDuplicateHint() {
        let unread = USBPDSOP(
            id: 99, endpoint: .sopPrime, parentPortType: 2, parentPortNumber: 1,
            vendorID: 0x2B1D, productID: 0x1901, bcdDevice: 0x97, vdos: [], specRevision: 3
        )
        let summary = PortSummary(port: makePort(emarker: nil), identities: [unread])
        #expect(summary.emarkerActionHint != nil, "fixture must carry the hint")
        #expect(FactsDisclosure.visibleHint(summary, isWindowSurface: false, expanded: true) == nil)
        #expect(FactsDisclosure.visibleHint(summary, isWindowSurface: true, expanded: false) == nil)
    }

    @Test("Only always-visible sections: no Details row")
    func noRowWithoutHiddenContent() {
        #expect(!FactsDisclosure.showsToggle(isWindowSurface: false, present: [.headline, .chain, .callouts, .billboard, .actions]))
    }
}
