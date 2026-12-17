import SwiftUI
import AppKit
import Combine
import WhatCableNotifications
import WhatCableCore

@MainActor
public final class PluginRegistry {
    public static let shared = PluginRegistry()
    private init() {}

    public private(set) var launchHooks: [() async -> Void] = []
    public func register(launchHook: @escaping () async -> Void) {
        launchHooks.append(launchHook)
    }

    public private(set) var menuItems: [MenuPlacement: [PluginMenuItem]] = [:]
    public func register(menuItem: PluginMenuItem, at placement: MenuPlacement) {
        menuItems[placement, default: []].append(menuItem)
    }

    public private(set) var nsMenuItemBuilders: [MenuPlacement: [() -> NSMenuItem]] = [:]
    public func register(nsMenuItemBuilder: @escaping () -> NSMenuItem, at placement: MenuPlacement) {
        nsMenuItemBuilders[placement, default: []].append(nsMenuItemBuilder)
    }

    /// A header button. `toolID` names the sidebar tool it duplicates, if
    /// any: the main window's sidebar already lists that tool, so the window
    /// header leaves the button out. The popover shows every button.
    public struct HeaderButton {
        public let toolID: String?
        public let build: () -> AnyView

        public init(toolID: String?, build: @escaping () -> AnyView) {
            self.toolID = toolID
            self.build = build
        }
    }

    public private(set) var headerButtons: [HeaderButton] = []
    public func register(headerButton: @escaping () -> AnyView, toolID: String? = nil) {
        headerButtons.append(HeaderButton(toolID: toolID, build: headerButton))
    }

    /// The header buttons a surface shows. In the window, a button whose
    /// tool is registered in the sidebar is dropped; buttons with no tool, or
    /// a tool the sidebar does not list, stay.
    public static func headerButtons(
        _ buttons: [HeaderButton],
        sidebarTools: [SidebarTool],
        isWindowSurface: Bool
    ) -> [HeaderButton] {
        guard isWindowSurface else { return buttons }
        let listed = Set(sidebarTools.map(\.id))
        return buttons.filter { button in
            guard let id = button.toolID else { return true }
            return !listed.contains(id)
        }
    }

    public private(set) var footerButtonBuilders: [() -> AnyView] = []
    public func register(footerButton: @escaping () -> AnyView) {
        footerButtonBuilders.append(footerButton)
    }

    public private(set) var portCardTrailingBuilders: [(PortCardContext) -> AnyView?] = []
    public func register(portCardTrailing: @escaping (PortCardContext) -> AnyView?) {
        portCardTrailingBuilders.append(portCardTrailing)
    }

    public private(set) var widgetDataContributors: [any WidgetDataContributor] = []
    public func register(widgetDataContributor: any WidgetDataContributor) {
        widgetDataContributors.append(widgetDataContributor)
    }

    public private(set) var cliCommands: [CLICommand] = []
    public func register(cliCommand: CLICommand) {
        cliCommands.append(cliCommand)
    }

    /// Contributors that append a footer line to one-shot CLI text output.
    /// Each returns nil when it has nothing to say (e.g. when the user has
    /// already unlocked Pro). The CLI calls these only for plain text mode,
    /// not for --json / --watch / --report, where extra lines would break
    /// scripts or re-render every tick.
    public private(set) var cliOutputFooterContributors: [() -> String?] = []
    public func register(cliOutputFooter: @escaping () -> String?) {
        cliOutputFooterContributors.append(cliOutputFooter)
    }

    /// Snapshot providers for the saved-cable feed: which saved cables are
    /// CURRENTLY attached and uniquely attributed, plus whether the user
    /// has any saved cable at all. `DeviceDiffSequencer` (via the app-side
    /// shim) reads this on every PD identity publish to decide whether a
    /// labelled cable connecting or disconnecting should be named in a
    /// notification title (issue #570 part B). Mirrors
    /// `cliOutputFooterContributors`: a plain snapshot-returning closure, no
    /// async, called fresh at read time (no caching here). At most one Pro
    /// provider registers; the public-mirror stub registers none, so the
    /// shim's fold over an empty array yields `nil` there (feature
    /// unavailable), same as the free build with Pro locked.
    ///
    /// `CableLabelFeed?`, not a bare `[String: String]?` (post-review fix):
    /// `nil` means "the feature is unavailable right now" (Pro locked, or
    /// nothing registered), unchanged. But whether the attached map being
    /// EMPTY means "nothing saved anywhere" vs "something's saved, just not
    /// attached right now" can no longer be inferred from the map alone
    /// (that inference broke the feature's own flagship case: a user with
    /// exactly one saved cable, currently unplugged, has an empty attached
    /// map right up until that cable's e-marker resolves). `hasSavedCables`
    /// is the provider's own, separate answer to that question. See
    /// `WhatCableNotifications.NotificationDecision.CableLabelFeed`'s doc
    /// comment for the full story.
    public private(set) var notificationCableLabelProviders: [() -> NotificationDecision.CableLabelFeed?] = []
    public func register(notificationCableLabelProvider: @escaping () -> NotificationDecision.CableLabelFeed?) {
        notificationCableLabelProviders.append(notificationCableLabelProvider)
    }

    /// Fires whenever a registered notification cable-label provider's
    /// underlying gate state changes IN-APP (fix 4: `LicenceManager.activate`,
    /// `deactivate`, and `clearLicence`, wired by `bootstrapPlugins`), so
    /// the app-side notification shim can re-push the folded feed
    /// immediately rather than waiting for the next unrelated `WatcherHub`
    /// tick or PD identity publish. Mirrors `widgetDataContributors`'s
    /// registry shape (a plain array, appended at registration time, read
    /// once by the shim when it wires its subscriptions in
    /// `NotificationManager.start()` -- same ordering requirement as
    /// `widgetDataContributors`: registration must happen before whatever
    /// reads the array). `AnyPublisher<Void, Never>`, not the concrete
    /// `PassthroughSubject` type, so this seam carries no `WhatCablePlugins`
    /// / `LicenceManager` symbol into `WhatCableAppKit`, which both the app
    /// target and the public-mirror stub build depend on. The public-mirror
    /// stub's `bootstrapPlugins` registers nothing, so this array stays
    /// empty there and the shim's subscription loop over it is a no-op.
    public private(set) var notificationCableLabelChangeSignals: [AnyPublisher<Void, Never>] = []
    public func register(notificationCableLabelChangeSignal: AnyPublisher<Void, Never>) {
        notificationCableLabelChangeSignals.append(notificationCableLabelChangeSignal)
    }

    /// Handlers for device and charger connect/disconnect events (device
    /// triggers). Called on the main actor; a handler must hand off to its
    /// own queue at once. The public-mirror stub registers none.
    public private(set) var deviceEventHandlers: [(DeviceEvent) -> Void] = []
    public func register(deviceEvent: @escaping (DeviceEvent) -> Void) {
        deviceEventHandlers.append(deviceEvent)
    }

    // MARK: Plug-in glance

    /// Controls at the top-right of a port card's header, given the USB
    /// devices on that port. Return nil for nothing.
    /// (`portCardTrailing` is the card's bottom action row; this is the header.)
    public typealias PortCardHeaderTrailingBuilder = ([USBDevice]) -> AnyView?
    public private(set) var portCardHeaderTrailingBuilders: [PortCardHeaderTrailingBuilder] = []
    public func register(portCardHeaderTrailing: @escaping PortCardHeaderTrailingBuilder) {
        portCardHeaderTrailingBuilders.append(portCardHeaderTrailing)
    }

    public private(set) var settingsProSectionBuilders: [() -> AnyView] = []
    public func register(settingsProSection: @escaping () -> AnyView) {
        settingsProSectionBuilders.append(settingsProSection)
    }

    /// Full-surface Pro screens, keyed by id. Rendered in place of the
    /// main content (a drill-down, like Settings), not in a separate
    /// window. The optional `PortCardContext` is supplied for screens
    /// scoped to one port (Cable Diagnostics); global screens ignore it.
    public typealias ProScreenBuilder = (PortCardContext?) -> AnyView
    public private(set) var proScreenBuilders: [String: ProScreenBuilder] = [:]
    public func register(proScreen id: String, builder: @escaping ProScreenBuilder) {
        if proScreenBuilders[id] != nil {
            assertionFailure("PluginRegistry: pro screen '\(id)' is already registered")
        }
        proScreenBuilders[id] = builder
    }
    public func proScreen(id: String, portCard: PortCardContext?) -> AnyView? {
        proScreenBuilders[id].map { $0(portCard) }
    }

    /// Rows in the main window's "Tools" sidebar section, in registration
    /// order. Each names a registered Pro screen. The Pro plugin registers
    /// them; the public-mirror stub registers none, so the public build's
    /// sidebar has no Tools section.
    public private(set) var sidebarTools: [SidebarTool] = []
    public func register(sidebarTool: SidebarTool) {
        sidebarTools.append(sidebarTool)
    }

    /// Whether Pro is unlocked, for drawing only (the PRO badge on locked
    /// sidebar rows). Routing never reads this: it goes through the plugin's
    /// own licence check. The Pro plugin keeps it in step with its licence
    /// state; the stub leaves it false.
    public let proStatus = ProStatus()
}

/// One "Tools" row in the main window sidebar.
public struct SidebarTool: Identifiable {
    /// The Pro screen id this row opens (see `register(proScreen:)`).
    public let id: String
    public let title: String
    public let systemImage: String
    /// Opens the screen. The plugin supplies this so locked users land on
    /// the Pro overview through the plugin's own routing.
    public let open: @MainActor () -> Void

    public init(id: String, title: String, systemImage: String, open: @escaping @MainActor () -> Void) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.open = open
    }
}

/// Observable mirror of the Pro licence state, for drawing badges.
public final class ProStatus: ObservableObject {
    @Published public var isUnlocked: Bool = false
    public init() {}
}

