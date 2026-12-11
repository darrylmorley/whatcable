import SwiftUI
import WhatCableCore
import WhatCableDarwinBackend
import WhatCableAppKit

/// The main window: a sidebar ("This Mac" ports, then Pro "Tools") beside the
/// existing content. The detail is always `ContentView`, the same view the
/// popover shows, so every card, banner, Pro screen and Settings behaves as it
/// does there. The sidebar only chooses what that view lists or opens:
///
/// - "All ports" and a port row set `ContentView`'s port filter and leave any
///   Pro screen.
/// - A tool row calls the plugin's `open` closure, which goes through
///   `openProScreenOrOverview`, so a locked row lands on the Pro overview
///   exactly as the header buttons do.
///
/// Navigation state is `RefreshSignal.shared`, shared with the popover
/// (owner decision, 2026-12-02).
struct MainWindowView: View {
    @ObservedObject private var refresh = RefreshSignal.shared
    @ObservedObject private var proStatus = PluginRegistry.shared.proStatus
    @ObservedObject private var portWatcher = WatcherHub.shared.portWatcher
    @ObservedObject private var deviceWatcher = WatcherHub.shared.deviceWatcher
    @ObservedObject private var powerWatcher = WatcherHub.shared.powerWatcher
    @ObservedObject private var pdWatcher = WatcherHub.shared.pdWatcher
    @ObservedObject private var tbWatcher = WatcherHub.shared.tbWatcher
    @ObservedObject private var usb3Watcher = WatcherHub.shared.usb3Watcher
    @ObservedObject private var trmWatcher = WatcherHub.shared.trmWatcher
    @ObservedObject private var uvdmWatcher = WatcherHub.shared.uvdmWatcher

    /// What the ports part of the sidebar last showed, restored when a Pro
    /// screen is left with its Back button.
    @State private var portSelection: SidebarItem = .allPorts
    @State private var selection: SidebarItem = .allPorts
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    enum SidebarItem: Hashable {
        case allPorts
        case port(String)
        case tool(String)
    }

    private var tools: [SidebarTool] { PluginRegistry.shared.sidebarTools }

    // MARK: - Sizing

    /// The sidebar column's minimum, as WhatBattery's.
    static let sidebarMinWidth: CGFloat = 190
    /// The sidebar's opening width: the longest English tool name
    /// ("Negotiation Diagnostics", 145 pt at 13 pt) beside a PRO badge
    /// (42 pt with its spacing), plus the row's icon, insets and padding
    /// (71 pt, measured on screen), plus 8 pt of room. Longer translations
    /// and larger text sizes wrap the name to a second line.
    static let sidebarIdealWidth: CGFloat = 266
    static let sidebarMaxWidth: CGFloat = 320
    /// ContentView's own minimum width (the widest Pro screen's).
    static let detailMinWidth: CGFloat = 560
    /// The split view's divider between the two columns.
    static let dividerWidth: CGFloat = 1
    /// The window cannot be narrower than the widest sidebar plus divider
    /// plus detail. The split view never squeezes the sidebar to fit a
    /// narrower window: it opens at its ideal width and can be dragged to its
    /// maximum, and content wider than the window was centred with both
    /// edges cut off. Measured in MainWindowFitTests.
    static let minWidth: CGFloat = sidebarMaxWidth + dividerWidth + detailMinWidth
    static let defaultContentSize = NSSize(width: 980, height: 640)

    /// A content size restored from an older, narrower window, widened to
    /// the minimum. Height is left alone: each screen sets its own floor
    /// (issue #600) and the window applies it on layout.
    static func widenedToMinimum(_ size: NSSize) -> NSSize {
        NSSize(width: max(size.width, minWidth), height: size.height)
    }

    /// The display a frame is mostly on: the one with the largest overlap.
    /// Nil when it overlaps none (then the frame is left where it is).
    static func displayIndex(for frame: NSRect, among displays: [NSRect]) -> Int? {
        let areas = displays.map { d -> CGFloat in
            let i = d.intersection(frame)
            return i.isNull ? 0 : i.width * i.height
        }
        guard let best = areas.indices.max(by: { areas[$0] < areas[$1] }), areas[best] > 0 else { return nil }
        return best
    }

    /// A frame grown to the right, shifted left so its right edge stays
    /// inside the display it was on (`visible`); a frame wider than the
    /// display is pinned to its left edge. Right edge only: it is for the
    /// width-only widening on open, not general clamping.
    static func keptOnScreen(_ frame: NSRect, in visible: NSRect) -> NSRect {
        guard frame.maxX > visible.maxX else { return frame }
        var shifted = frame
        shifted.origin.x = max(visible.minX, visible.maxX - frame.width)
        return shifted
    }

    /// The sidebar's short port name, e.g. "USB-C 2" or "MagSafe 3", built
    /// from the port's type and number. Falls back to the name every other
    /// surface uses when a part is missing or two ports would share a name.
    static func shortName(for port: AppleHPMInterface, among ports: [AppleHPMInterface]) -> String {
        let fallback = port.portDescription ?? port.serviceName
        guard let name = shortName(typeDescription: port.portTypeDescription, number: port.portNumber) else {
            return fallback
        }
        let clashes = ports.filter {
            $0.serviceName != port.serviceName
                && shortName(typeDescription: $0.portTypeDescription, number: $0.portNumber) == name
        }
        return clashes.isEmpty ? name : fallback
    }

    /// "USB-C" + 2 is "USB-C 2". A MagSafe type ("MagSafe 3": the 3 is the
    /// connector's generation, and every Mac has at most one, always @1) is
    /// used on its own, so it never reads "MagSafe 3 1". Nil when a part is
    /// missing.
    static func shortName(typeDescription: String?, number: Int?) -> String? {
        guard let type = typeDescription?.trimmingCharacters(in: .whitespaces), !type.isEmpty,
              let number else { return nil }
        if type.hasPrefix("MagSafe") { return type }
        return "\(type) \(number)"
    }

    var body: some View {
        // With the toggle removed, a sidebar closed by a drag, View > Hide
        // Sidebar or Ctrl-Cmd-S would have no way back: reopen it.
        NavigationSplitView(columnVisibility: $columnVisibility) {
            // Order matters: `.toolbar(removing:)` after the column width
            // reset the sidebar to AppKit's default (140 min, opening at 144).
            sidebar
                .toolbar(removing: .sidebarToggle)
                .navigationSplitViewColumnWidth(min: Self.sidebarMinWidth, ideal: Self.sidebarIdealWidth, max: Self.sidebarMaxWidth)
        } detail: {
            ContentView(portFilter: portFilter)
                .environment(\.isWindowSurface, true)
        }
        // Width only: the height floor stays with each screen (#600).
        .frame(minWidth: Self.minWidth)
        .onChange(of: columnVisibility) { _, visibility in
            if visibility == .detailOnly { columnVisibility = .all }
        }
        .onChange(of: refresh.activeProScreen?.id) { _, id in
            syncSelection(toProScreen: id)
        }
        // The window can open onto a Pro screen the popover left up.
        .onAppear { syncSelection(toProScreen: refresh.activeProScreen?.id) }
    }

    private var portFilter: String? {
        // A selection naming a port that is no longer listed shows all ports
        // rather than an empty single-port view.
        if case .port(let name) = portSelection,
           portWatcher.ports.contains(where: { $0.serviceName == name }) {
            return name
        }
        return nil
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        List(selection: selectionBinding) {
            Section(String(localized: "This Mac", bundle: _coreLocalizedBundle)) {
                Label {
                    Text(String(localized: "All ports", bundle: _coreLocalizedBundle)).wxFont(.body)
                } icon: {
                    WXSidebarIcon(systemName: "rectangle.stack")
                }
                    .tag(SidebarItem.allPorts)
                let chargerAttached = (powerWatcher.adapter?.watts ?? 0) > 0
                ForEach(portWatcher.ports) { port in
                    portRow(port, chargerAttached: chargerAttached)
                        .tag(SidebarItem.port(port.serviceName))
                }
            }
            if !tools.isEmpty {
                Section(String(localized: "Tools", bundle: _coreLocalizedBundle)) {
                    ForEach(tools) { tool in
                        HStack(spacing: 6) {
                            Label {
                                // Wraps onto more lines at larger sizes
                                // rather than cutting the name off.
                                Text(tool.title).wxFont(.body)
                                    .fixedSize(horizontal: false, vertical: true)
                            } icon: {
                                WXSidebarIcon(systemName: tool.systemImage)
                            }
                            Spacer(minLength: 4)
                            if !proStatus.isUnlocked {
                                ProBadge()
                            }
                        }
                        .tag(SidebarItem.tool(tool.id))
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .monospacedDigit()
        // Quit and the version at the foot of the sidebar; the content's
        // footer leaves them out in the window.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Tight side padding so "Quit WhatCable" fits on one line beside
            // the version at the sidebar's default width.
            HStack(spacing: 6) {
                QuitAppButton()
                AppVersionButton()
            }
            .wxRow()
            .padding(.horizontal, 2)
            .padding(.bottom, 8)
        }
    }

    /// `List` selection is optional; clicking empty space keeps the current
    /// row rather than clearing it.
    private var selectionBinding: Binding<SidebarItem?> {
        Binding(
            get: { selection },
            set: { newValue in
                // A click on the highlighted row still runs: it is how you
                // leave Settings or a port's Cable Diagnostics.
                guard let newValue else { return }
                select(newValue)
            }
        )
    }

    private func select(_ item: SidebarItem) {
        selection = item
        // Settings sits above everything in ContentView; any sidebar choice
        // leaves it.
        refresh.showSettings = false
        switch item {
        case .allPorts, .port:
            portSelection = item
            refresh.activeProScreen = nil
        case .tool(let id):
            tools.first { $0.id == id }?.open()
        }
    }

    /// Keeps the highlight honest when the Pro screen changes from inside the
    /// content (its Back button, a header button, a port card button).
    private func syncSelection(toProScreen id: String?) {
        guard let id else {
            if case .tool = selection { selection = portSelection }
            return
        }
        if tools.contains(where: { $0.id == id }) {
            selection = .tool(id)
        }
        // Other screens (the Pro overview a locked row lands on, a port's
        // Cable Diagnostics) keep whichever row opened them.
    }

    private func portRow(_ port: AppleHPMInterface, chargerAttached: Bool) -> some View {
        let summary = summary(for: port, chargerAttached: chargerAttached)
        return HStack(spacing: 8) {
            // An empty port is a grey ring, as in the grouped empty card.
            Group {
                if summary.status == .empty {
                    Circle().strokeBorder(Color.wxText2, lineWidth: 1.5)
                } else {
                    Circle().fill(summary.iconColor)
                }
            }
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            // A short name ("USB-C 2"). It keeps its full width; the status
            // text gives way.
            Text(verbatim: Self.shortName(for: port, among: portWatcher.ports)).wxFont(.body)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)
            Spacer(minLength: 4)
            if Self.showsStatusText(summary.status) {
                Text(summary.headline)
                    .wxFont(.small)
                    .foregroundStyle(Color.wxText2)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        // VoiceOver reads the name and the status for every row, including
        // the empty ones that draw no status text.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: Self.shortName(for: port, among: portWatcher.ports)))
        .accessibilityValue(Text(verbatim: summary.headline))
    }

    /// Empty ports show no status text beside the name: the hollow ring
    /// already says nothing is connected, and the text only ever fitted
    /// truncated.
    static func showsStatusText(_ status: PortSummary.Status) -> Bool {
        status != .empty
    }

    /// The port's summary for the status dot and short value, built from the
    /// same watcher inputs ContentView hands the port card (minus the charger
    /// and battery context, which only shape charging wording). Liveness uses
    /// the same Core rule, without the card's #536 fade smoothing.
    private func summary(for port: AppleHPMInterface, chargerAttached: Bool) -> PortSummary {
        let sources = powerWatcher.sources(for: port)
        let identities = pdWatcher.identities(for: port)
        let devices = port.matchingDevices(from: deviceWatcher.devices)
        let scoped = TunnelledDeviceGrouping.structurallyScopedTunnelledDevices(
            for: port, in: deviceWatcher.devices, thunderboltSwitches: tbWatcher.switches
        )
        let live = WhatCableCore.isPortLive(
            port: port,
            powerSources: sources,
            identities: identities,
            matchingDevices: devices,
            chargerAttached: chargerAttached,
            hasStructurallyScopedTunnelledDevices: !scoped.isEmpty
        )
        return PortSummary(
            port: port,
            sources: sources,
            identities: identities,
            devices: devices,
            thunderboltSwitches: tbWatcher.switches,
            usb3Transports: usb3Watcher.transports(for: port),
            trmTransports: trmWatcher.transports.filter { $0.canonicallyMatches(port: port) },
            cioCapability: trmWatcher.cioCapabilities.first { $0.canonicallyMatches(port: port) },
            accessoryIdentity: uvdmWatcher.identities.first { $0.canonicallyMatches(port: port) },
            isConnectedOverride: live
        )
    }
}
