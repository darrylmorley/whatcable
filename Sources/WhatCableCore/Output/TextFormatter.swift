import Foundation

/// Renders WhatCable diagnostics as human-readable, terminal-safe text.
public enum TextFormatter {
    /// Builds a complete report for the supplied ports and connected hardware.
    public static func render(
        ports: [AppleHPMInterface],
        sources: [PowerSource],
        identities: [USBPDSOP],
        showRaw: Bool,
        adapter: AdapterInfo? = nil,
        thunderboltSwitches: [IOThunderboltSwitch] = [],
        isDesktopMac: Bool = false,
        batteryFullyCharged: Bool? = nil,
        batteryIsCharging: Bool? = nil,
        batteryChargeState: BatteryChargeState? = nil,
        chargerHeldOffSignal: Bool? = nil,
        federatedIdentities: [FederatedIdentity] = [],
        usb3Transports: [USB3Transport] = [],
        trmTransports: [TRMTransport] = [],
        cioCapabilities: [CIOCableCapability] = [],
        accessoryIdentities: [AppleAccessoryIdentity] = [],
        usbDevices: [USBDevice] = [],
        displayPorts: [IOPortTransportStateDisplayPort] = [],
        builtInDisplayPorts: [BuiltInDisplayPort] = []
    ) -> String {
        if ports.isEmpty && builtInDisplayPorts.isEmpty {
            return String(localized: "No USB-C / MagSafe ports were found on this Mac.", bundle: _coreLocalizedBundle) + "\n"
        }

        var out = ""
        if isDesktopMac {
            out += ANSI.wrap(ANSI.dim, "Desktop Mac: charger identity (FedDetails) is not available (no battery controller).") + "\n\n"
        }
        // One shared per-port assembly for every renderer. The
        // loose parameters above are this function's public signature; they
        // describe a CableSnapshot, so rebuild it and let the Core builder
        // do the canonical joins, the charger-wattage resolution, the
        // cross-port charging flag (#264) and the device attribution.
        let context = CableSnapshotContext(snapshot: CableSnapshot(
            ports: ports,
            powerSources: sources,
            identities: identities,
            usbDevices: usbDevices,
            adapter: adapter,
            thunderboltSwitches: thunderboltSwitches,
            isDesktopMac: isDesktopMac,
            federatedIdentities: federatedIdentities,
            usb3Transports: usb3Transports,
            trmTransports: trmTransports,
            cioCapabilities: cioCapabilities,
            accessoryIdentities: accessoryIdentities,
            displayPorts: displayPorts,
            batteryFullyCharged: batteryFullyCharged,
            batteryIsCharging: batteryIsCharging,
            batteryChargeState: batteryChargeState,
            chargerHeldOffSignal: chargerHeldOffSignal
        ))
        // Devices behind a Thunderbolt dock or display match no physical port
        // (issue #274). Two paths, not one:
        //
        // - Structural: a device whose `tunnelRootName` names THIS port's own
        //   `apciecN` root joins that port's tree directly (the builder's
        //   `structurallyScopedTunnelledDevices`, passed to renderPort
        //   below), nested under its chain device exactly like a native
        //   device.
        // - Fallback: `TunnelledDeviceGrouping.group`, unchanged in its own
        //   logic, but told which devices the structural path already claimed
        //   (`structurallyScoped`) so it never renders them again. This is
        //   still the ONLY path for a device with no structural root data at
        //   all. Grouping stays a formatter concern; the builder is
        //   deliberately per-port only.
        var structurallyScopedIDs: Set<UInt64> = []
        for portContext in context.portContexts {
            structurallyScopedIDs.formUnion(portContext.structurallyScopedTunnelledDevices.map(\.id))
        }
        let tunnelled = TunnelledDeviceGrouping.group(
            devices: usbDevices,
            ports: ports,
            thunderboltSwitches: thunderboltSwitches,
            isDesktopMac: isDesktopMac,
            structurallyScoped: structurallyScopedIDs
        )
        for (i, portContext) in context.portContexts.enumerated() {
            if i > 0 { out += "\n" }
            out += renderPort(
                portContext.port,
                sources: portContext.portSources,
                identities: portContext.portIdentities,
                showRaw: showRaw,
                adapter: context.adapter,
                thunderboltSwitches: context.thunderboltSwitches,
                federatedIdentities: context.federatedIdentities,
                usb3Transports: portContext.portUSB3,
                trmTransports: portContext.portTRM,
                cioCapability: portContext.portCIO,
                accessoryIdentity: portContext.portAccessory,
                chargerWattageSource: portContext.chargerWattageSource,
                batteryFullyCharged: context.batteryFullyCharged,
                batteryIsCharging: context.batteryIsCharging,
                batteryChargeState: context.batteryChargeState,
                chargerHeldOffSignal: context.chargerHeldOffSignal,
                usbDevices: portContext.matchedDevices,
                structuralTunnelledDevices: portContext.structurallyScopedTunnelledDevices,
                displayPorts: portContext.portDisplayPorts,
                anotherPortActivelyCharging: portContext.anotherPortActivelyCharging,
                macPublishesUSBCNodes: context.macPublishesUSBCNodes,
                cableEmarker: portContext.cableEmarker
            )
            if portContext.port.serviceName == tunnelled.hostPortServiceName {
                out += renderTunnelledDevices(tunnelled.devices, nested: true)
            }
        }
        if tunnelled.hostPortServiceName == nil, !tunnelled.devices.isEmpty {
            out += renderTunnelledDevices(tunnelled.devices, nested: false)
        }
        // Front-port / internal-hub devices (issue #348). Rendered as a
        // separate block from the TB-tunnelled set above so each gets its own
        // explanatory footer. The set is already desktop-gated by group(), so
        // it is empty on a laptop and this block renders nothing there.
        if !tunnelled.internalHubDevices.isEmpty {
            out += renderInternalHubDevices(tunnelled.internalHubDevices)
        }
        // Native video sockets (today: the built-in HDMI port) come after the
        // USB-C / MagSafe group. They render only when something is plugged
        // in (the IOKit transport node has no idle representation), and they
        // carry only the display verdict: no PD, no transports, no e-marker.
        // Issue #352.
        for hdmiPort in builtInDisplayPorts {
            out += "\n" + renderBuiltInDisplayPort(hdmiPort)
        }
        return out
    }

    /// One section per native video port. Header mirrors the USB-C port header
    /// shape so terminal output stays scannable, then a Display block per
    /// attached monitor.
    private static func renderBuiltInDisplayPort(_ port: BuiltInDisplayPort) -> String {
        let label = terminalField(port.serviceName)
        let portType = terminalField(port.portType)
        let header = "=== \(label) (\(portType)) ==="
        var out = ANSI.wrap(ANSI.bold + ANSI.cyan, header) + "\n"
        // `BuiltInDisplayPort.group` filters inactive DP nodes, so the entity
        // here always carries at least one display; the empty case is
        // unreachable and intentionally absent.
        let headline = port.displays.count == 1
            ? String(localized: "Display connected", bundle: _coreLocalizedBundle)
            : String(localized: "\(port.displays.count) displays connected", bundle: _coreLocalizedBundle)
        out += ANSI.wrap(ANSI.bold, headline) + "\n"
        out += ANSI.wrap(ANSI.dim, terminalField(String(localized: "Built-in \(port.portType) port \(port.portNumber)", bundle: _coreLocalizedBundle))) + "\n"
        for displayPort in port.displays {
            guard let diag = DisplayDiagnostic(dp: displayPort, cable: nil) else { continue }
            let displayColor = diag.isWarning ? ANSI.yellow : ANSI.green
            out += "\n" + ANSI.wrap(ANSI.bold, "Display: ") + ANSI.wrap(displayColor, terminalField(diag.summary)) + "\n"
            out += "  " + ANSI.wrap(ANSI.dim, terminalField(diag.detail)) + "\n"
            for line in diag.statementReceipts() {
                out += "  " + ANSI.wrap(ANSI.dim, terminalField(line)) + "\n"
            }
        }
        return out
    }

    /// Render the Thunderbolt-tunnelled devices block (issue #274). When
    /// `nested`, the whole block hangs under the one connected Thunderbolt port;
    /// otherwise it is a top-level section. Either way the devices inside render
    /// as a hub tree (children indented under their hub). Empty when there are none.
    private static func renderTunnelledDevices(_ devices: [USBDevice], nested: Bool) -> String {
        guard !devices.isEmpty else { return "" }
        var out = "\n"
        let title = nested
            ? String(localized: "Connected over Thunderbolt", bundle: _coreLocalizedBundle)
            : String(localized: "Other USB devices", bundle: _coreLocalizedBundle)
        out += ANSI.wrap(ANSI.bold, title + ":") + "\n"
        // A dock fans its devices out across several USB controllers; the
        // grouping shows which ones share a bus. Nil when there is only one
        // bus, in which case the tree renders flat exactly as before.
        if let groups = USBDeviceNode.groupedByBus(from: devices) {
            for group in groups {
                out += "  " + ANSI.wrap(ANSI.gray, "\u{2022}") + " "
                    + ANSI.wrap(ANSI.dim, USBDeviceNode.busLabel(group.bus)) + "\n"
                for node in USBDeviceNode.flatten(group.roots) {
                    out += renderTunnelledRow(node, extraIndent: 1)
                }
            }
        } else {
            for node in USBDeviceNode.flatten(USBDeviceNode.buildTree(from: devices)) {
                out += renderTunnelledRow(node, extraIndent: 0)
            }
        }
        out += "  " + ANSI.wrap(ANSI.dim, String(localized: "Reached through a Thunderbolt dock or display, so there's no cable, power, or Thunderbolt data for them.", bundle: _coreLocalizedBundle)) + "\n"
        return out
    }

    /// One device row in the tunnelled block. `extraIndent` shifts the row
    /// under a bus header when the devices are grouped by controller.
    private static func renderTunnelledRow(_ node: USBDeviceNode, extraIndent: Int) -> String {
        let indent = String(repeating: "  ", count: node.depth + 1 + extraIndent)
        // displayName folds in the device-reported vendor name, so it is
        // device-supplied text and still has to go through terminalField.
        let name = terminalField(node.device.displayName)
        let prefix = node.depth > 0 ? "\u{21B3}" : ANSI.wrap(ANSI.gray, "\u{2022}")
        return "\(indent)\(prefix) \(name) - \(node.device.speedLabel)\n"
    }

    /// Render the internal-hub devices block (issue #348). These are devices
    /// on the front-panel ports of a Mac mini / Studio / Pro: plain USB ports
    /// hanging off the internal Apple hub, with no port-controller silicon.
    /// Always a top-level section (never nested under a port), but the devices
    /// inside render as a hub tree. Empty string when there are none.
    private static func renderInternalHubDevices(_ devices: [USBDevice]) -> String {
        guard !devices.isEmpty else { return "" }
        var out = "\n"
        // Group by physical port node (Port-USB-A@1, ...) so each port gets
        // its own tree and the connector type is explicit (issue #490). When
        // every device is on a USB-A node the title says so too.
        let groups = BuiltInPortGrouping.groups(from: devices)
        let title = BuiltInPortGrouping.allOnUSBA(groups)
            ? String(localized: "Built-in USB-A ports", bundle: _coreLocalizedBundle)
            : String(localized: "Built-in USB ports", bundle: _coreLocalizedBundle)
        out += ANSI.wrap(ANSI.bold, title + ":") + "\n"
        for group in groups {
            // With a port header, the devices nest one level under it; the
            // unnamed macOS 15 fallback keeps the pre-#490 indentation.
            var extraDepth = 0
            if let connector = group.connector, let number = group.portNumber {
                // Same key the built-in display port card uses, so
                // "Built-in USB-A port 1" is already translated.
                out += "  " + ANSI.wrap(ANSI.dim, String(localized: "Built-in \(connector) port \(number)", bundle: _coreLocalizedBundle)) + "\n"
                extraDepth = 1
            }
            let tree = USBDeviceNode.flatten(USBDeviceNode.buildTree(from: group.devices))
            for node in tree {
                let indent = String(repeating: "  ", count: node.depth + 1 + extraDepth)
                // Same as the tunnelled block: displayName carries device-supplied
                // vendor text, so it stays wrapped in terminalField.
                let name = terminalField(node.device.displayName)
                let prefix = node.depth > 0 ? "\u{21B3}" : ANSI.wrap(ANSI.gray, "\u{2022}")
                out += "\(indent)\(prefix) \(name) - \(node.device.speedLabel)\n"
            }
        }
        out += "  " + ANSI.wrap(ANSI.dim, String(localized: "Plain USB ports behind the Mac's internal hub, so there's no cable, power, or Thunderbolt data for them.", bundle: _coreLocalizedBundle)
        + " " + String(localized: "Move these devices to a Thunderbolt port to see more about them.", bundle: _coreLocalizedBundle)) + "\n"
        return out
    }

    /// Renders one physical port and its diagnostics, devices, and trust signals.
    private static func renderPort(
        _ port: AppleHPMInterface,
        sources: [PowerSource],
        identities: [USBPDSOP],
        showRaw: Bool,
        adapter: AdapterInfo?,
        thunderboltSwitches: [IOThunderboltSwitch],
        federatedIdentities: [FederatedIdentity] = [],
        usb3Transports: [USB3Transport] = [],
        trmTransports: [TRMTransport] = [],
        cioCapability: CIOCableCapability? = nil,
        accessoryIdentity: AppleAccessoryIdentity? = nil,
        chargerWattageSource: ChargerWattageSource = .unknown,
        batteryFullyCharged: Bool? = nil,
        batteryIsCharging: Bool? = nil,
        batteryChargeState: BatteryChargeState? = nil,
        chargerHeldOffSignal: Bool? = nil,
        usbDevices: [USBDevice] = [],
        // Tunnelled devices structurally scoped to THIS port (the
        // follow-up): merged into the SAME "Connected devices" tree as
        // `usbDevices` via `ConnectedDeviceTree.rows`, not rendered as a
        // separate section. See `TunnelledDeviceGrouping
        // .structurallyScopedTunnelledDevices`.
        structuralTunnelledDevices: [USBDevice] = [],
        displayPorts: [IOPortTransportStateDisplayPort] = [],
        anotherPortActivelyCharging: Bool = false,
        macPublishesUSBCNodes: Bool = false,
        // The one shared e-marker selection.
        cableEmarker: USBPDSOP?
    ) -> String {
        let summary = PortSummary(
            port: port,
            sources: sources,
            identities: identities,
            devices: usbDevices,
            thunderboltSwitches: thunderboltSwitches,
            federatedIdentities: federatedIdentities,
            usb3Transports: usb3Transports,
            trmTransports: trmTransports,
            cioCapability: cioCapability,
            accessoryIdentity: accessoryIdentity,
            chargerWattageSource: chargerWattageSource,
            batteryFullyCharged: batteryFullyCharged,
            batteryIsCharging: batteryIsCharging,
            batteryChargeState: batteryChargeState,
            adapter: adapter,
            chargerHeldOffSignal: chargerHeldOffSignal,
            anotherPortActivelyCharging: anotherPortActivelyCharging,
            macPublishesUSBCNodes: macPublishesUSBCNodes
        )
        let label = terminalField(port.portDescription ?? port.serviceName)
        let typeSuffix = port.portTypeDescription.map { " (\(terminalField($0)))" } ?? ""

        let header = "=== \(label)\(typeSuffix) ==="
        var out = ANSI.wrap(ANSI.bold + ANSI.cyan, header) + "\n"

        let headlineColor = color(for: summary.status)
        out += ANSI.wrap(ANSI.bold + headlineColor, terminalField(summary.headline)) + "\n"
        if !summary.subtitle.isEmpty {
            out += ANSI.wrap(ANSI.dim, terminalField(summary.subtitle)) + "\n"
        }

        // Grouped by where each fact came from, so a claim by the cable or the
        // charger never reads as a measurement. A group's subtitle is its
        // state ("not read on this connection"), printed under the heading
        // rather than as one of the facts.
        for group in summary.groups {
            out += "\n" + ANSI.wrap(ANSI.bold, "  \(terminalField(group.header))") + "\n"
            if let subtitle = group.subtitle, !subtitle.isEmpty {
                out += "    " + ANSI.wrap(ANSI.dim, terminalField(subtitle)) + "\n"
            }
            for line in group.lines {
                out += "    " + ANSI.wrap(ANSI.gray, "•") + " \(terminalField(line))\n"
            }
        }

        if let diag = ChargingDiagnostic(port: port, sources: sources, identities: identities, adapter: adapter, wattageSource: chargerWattageSource, batteryFullyCharged: batteryFullyCharged, batteryIsCharging: batteryIsCharging, batteryChargeState: batteryChargeState, anotherPortActivelyCharging: anotherPortActivelyCharging, federatedIdentities: federatedIdentities, macPublishesUSBCNodes: macPublishesUSBCNodes, accessoryIdentity: accessoryIdentity) {
            let diagColor = diag.isWarning ? ANSI.yellow : ANSI.green
            out += "\n" + ANSI.wrap(ANSI.bold, String(localized: "Charging: ", bundle: _coreLocalizedBundle)) + ANSI.wrap(diagColor, terminalField(diag.summary)) + "\n"
            out += "  " + ANSI.wrap(ANSI.dim, terminalField(diag.detail)) + "\n"
        }

        if let dataDiag = DataLinkDiagnostic(
            port: port,
            identities: identities,
            devices: usbDevices,
            usb3Transports: usb3Transports,
            cio: cioCapability,
            thunderboltSwitches: thunderboltSwitches
        ) {
            let dataColor = dataDiag.isWarning ? ANSI.yellow : ANSI.green
            out += "\n" + ANSI.wrap(ANSI.bold, "Data: ") + ANSI.wrap(dataColor, terminalField(dataDiag.summary)) + "\n"
            out += "  " + ANSI.wrap(ANSI.dim, terminalField(dataDiag.detail)) + "\n"
        }

        // Display verdict, one block per connected monitor (a dock can drive
        // several through one port, issue #271). The cable e-marker is passed
        // only so the verdict can exonerate (not convict) the cable on an
        // active-cable check.
        let displayCable = cableEmarker
        for displayPort in displayPorts {
            guard let displayDiag = DisplayDiagnostic(dp: displayPort, cable: displayCable, port: port) else { continue }
            let displayColor = displayDiag.isWarning ? ANSI.yellow : ANSI.green
            out += "\n" + ANSI.wrap(ANSI.bold, "Display: ") + ANSI.wrap(displayColor, terminalField(displayDiag.summary)) + "\n"
            out += "  " + ANSI.wrap(ANSI.dim, terminalField(displayDiag.detail)) + "\n"
            for line in displayDiag.statementReceipts() {
                out += "  " + ANSI.wrap(ANSI.dim, terminalField(line)) + "\n"
            }
        }

        // Name only, no diagnosis (a Billboard device is often benign). The
        // Alt-Mode inference is reserved for the Pro Display screen. Show the
        // device's own name when it adds information, else the generic phrase.
        if let billboard = port.billboardDevice(among: usbDevices) {
            let label = terminalField(billboard.billboardPresenceLabel(bundle: _coreLocalizedBundle))
            out += "  " + ANSI.wrap(ANSI.gray, "\u{2022}") + " " + label + "\n"
        }

        // Thunderbolt fabric tree: every downstream switch reachable from
        // this port's host root, following all branches (issue #280). Mirrors
        // the "Connected devices" USB tree below it: depth indent + ↳ prefix,
        // each row showing the device name and the link by which it connects.
        if let socketID = ThunderboltTopology.socketID(for: port),
           let root = ThunderboltTopology.hostRoot(forSocketID: socketID, in: thunderboltSwitches) {
            let fabric = ThunderboltTopology.flatten(
                ThunderboltTopology.tree(from: root, in: thunderboltSwitches)
            )
            if !fabric.isEmpty {
                out += "\n" + ANSI.wrap(ANSI.bold, String(localized: "Thunderbolt fabric:", bundle: _coreLocalizedBundle)) + "\n"
                for node in fabric {
                    let indent = String(repeating: "  ", count: node.depth + 1)
                    let prefix = node.depth > 0 ? "\u{21B3}" : ANSI.wrap(ANSI.gray, "\u{2022}")
                    let name = terminalField(ThunderboltLabels.deviceName(for: node.sw))
                    let link = ThunderboltTopology.connectionLanePort(node.sw, in: thunderboltSwitches)
                        .flatMap { ThunderboltLabels.linkLabel(for: $0, on: node.sw) }
                    let suffix = link.map { " - \(terminalField($0))" } ?? ""
                    out += "\(indent)\(prefix) \(name)\(suffix)\n"
                }
            }

            // Active tunnels: the cross-cable DisplayPort/USB/PCIe tunnels
            // multiplexed over this fabric (Phase B of the TB link tree root
            // project). Shares ActiveTunnelPresentation with the app's
            // technical details view so both surfaces render identical text.
            let tunnels = ThunderboltTopology.tunnels(from: root, in: thunderboltSwitches)
            let tunnelLines = ActiveTunnelPresentation.lines(tunnels: tunnels, switches: thunderboltSwitches, bundle: _coreLocalizedBundle)
            if !tunnelLines.isEmpty {
                out += "\n" + ANSI.wrap(ANSI.bold, String(localized: "Active tunnels:", bundle: _coreLocalizedBundle)) + "\n"
                for line in tunnelLines {
                    out += "  " + ANSI.wrap(ANSI.gray, "•") + " \(terminalField(line))\n"
                }
            }
        }

        // Rows come from ConnectedDeviceTree so the CLI and the menu bar app
        // render the identical tree: when a Thunderbolt device is downstream
        // it becomes the root row (with its live link speed) and monitors +
        // USB devices indent under it; otherwise the plain USB tree renders
        // exactly as before.
        let connectedRows = ConnectedDeviceTree.rows(
            devices: usbDevices,
            tunnelledDevices: structuralTunnelledDevices,
            port: port,
            thunderboltSwitches: thunderboltSwitches,
            displayPorts: displayPorts,
            cioCapability: cioCapability
        )
        if !connectedRows.isEmpty {
            out += "\n" + ANSI.wrap(ANSI.bold, String(localized: "Connected devices:", bundle: _coreLocalizedBundle)) + "\n"
            for row in connectedRows {
                let indent = String(repeating: "  ", count: row.depth + 1)
                let prefix = row.depth > 0 ? "\u{21B3}" : ANSI.wrap(ANSI.gray, "\u{2022}")
                out += "\(indent)\(prefix) \(terminalField(row.label))\n"
            }
        }

        // Cable trust signals: hedged flags raised against the e-marker.
        // Match the popover's behaviour: only render when at least one flag
        // fires, and use the same titles + details so wording stays
        // consistent across surfaces.
        if let cable = cableEmarker {
            let partner = identities.first(where: { $0.endpoint == .sop })
            let trust = CableTrustReport(identity: cable, partner: partner)
            if !trust.isEmpty {
                // A block with any real warning reads as a warning (yellow
                // header). A notes-only block reads calm (gray header), so a
                // softened false-positive doesn't look like an alarm.
                let hasWarning = trust.flags.contains { $0.severity == .warning }
                let header = hasWarning
                    ? ANSI.wrap(ANSI.bold + ANSI.yellow, String(localized: "Cable trust signals:", bundle: _coreLocalizedBundle))
                    : ANSI.wrap(ANSI.bold + ANSI.gray, String(localized: "Cable note:", bundle: _coreLocalizedBundle))
                out += "\n" + header + "\n"
                for flag in trust.flags {
                    // Neutral notes read calmly (gray dot); warnings keep the
                    // yellow alarm marker.
                    let marker = flag.severity == .warning
                        ? ANSI.wrap(ANSI.yellow, "⚠")
                        : ANSI.wrap(ANSI.gray, "•")
                    out += "  " + marker + " " + ANSI.wrap(ANSI.bold, terminalField(flag.title)) + "\n"
                    out += "    " + ANSI.wrap(ANSI.dim, terminalField(flag.detail)) + "\n"
                }
            }
        }

        if showRaw {
            if let cable = cableEmarker, let v2 = cable.activeCableVDO2 {
                out += "\n" + ANSI.wrap(ANSI.bold, String(localized: "Active cable (VDO 2):", bundle: _coreLocalizedBundle)) + "\n"
                out += rawRow("Physical Connection", v2.physicalConnection.label)
                out += rawRow("Active Element", v2.activeElement.label)
                out += rawRow("Optically Isolated", yesNo(v2.opticallyIsolated))
                out += rawRow("USB Lanes", v2.twoLanesSupported ? "Two" : "One")
                out += rawRow("USB Gen", v2.usbGen2OrHigher ? "Gen 2 or Higher" : "Gen 1")
                out += rawRow("USB4 Supported", yesNo(v2.usb4Supported))
                out += rawRow("USB 3.2 Supported", yesNo(v2.usb32Supported))
                out += rawRow("USB 2.0 Supported", yesNo(v2.usb2Supported))
                out += rawRow("USB 2.0 Hub Hops", String(v2.usb2HubHopsConsumed))
                out += rawRow("USB4 Asymmetric", yesNo(v2.usb4AsymmetricMode))
                out += rawRow("U3 to U0 Transition", v2.u3ToU0TransitionThroughU3S ? "Through U3S" : "Direct")
                out += rawRow("Idle Power (U3/CLd)", v2.u3CLdPower.label)
                out += rawRow("Max Operating Temp", tempLabel(v2.maxOperatingTempC))
                out += rawRow("Shutdown Temp", tempLabel(v2.shutdownTempC))
            }

            out += "\n" + ANSI.wrap(ANSI.bold, String(localized: "Raw IOKit properties:", bundle: _coreLocalizedBundle)) + "\n"
            if let registryName = port.registryPortName {
                // The raw keys below are macOS's own; say why the card's name
                // differs from them (issue #627).
                out += "  " + ANSI.wrap(ANSI.dim, terminalField(String(localized: "macOS names this port \(registryName); corrected for this Mac model", bundle: _coreLocalizedBundle))) + "\n"
            }
            for key in port.redactedRawProperties.keys.sorted() {
                let value = port.redactedRawProperties[key] ?? ""
                out += "  " + ANSI.wrap(ANSI.gray, terminalField(key)) + " = \(terminalField(value))\n"
            }
        }

        return out
    }

    /// Formats one raw key-value field after applying terminal-field encoding.
    private static func rawRow(_ key: String, _ value: String) -> String {
        "  " + ANSI.wrap(ANSI.gray, terminalField(key)) + " = \(terminalField(value))\n"
    }

    /// Encodes one external field without changing formatter-owned separators.
    private static func terminalField(_ value: String) -> String {
        TerminalFieldEncoder.encode(value)
    }

    /// Converts a Boolean diagnostic value to the CLI's stable text form.
    private static func yesNo(_ v: Bool) -> String { v ? "Yes" : "No" }

    /// 0 in the temperature fields means "not specified" per the spec.
    private static func tempLabel(_ v: Int) -> String {
        v == 0 ? "—" : "\(v)°C"
    }

    /// Selects the ANSI color associated with a port's diagnostic status.
    private static func color(for status: PortSummary.Status) -> String {
        switch status {
        case .empty: return ANSI.gray
        case .charging: return ANSI.yellow
        case .batteryFull: return ANSI.green
        case .dataDevice: return ANSI.blue
        case .thunderboltCable: return ANSI.magenta
        case .displayCable: return ANSI.cyan
        case .unknown: return ANSI.yellow
        }
    }

}
