import Testing
import SwiftUI
import WhatCableAppKit

/// The main window's header leaves out the buttons for tools its sidebar
/// already lists. The popover header shows every button.
@MainActor
struct HeaderButtonFilterTests {
    private func button(_ toolID: String?) -> PluginRegistry.HeaderButton {
        PluginRegistry.HeaderButton(toolID: toolID, build: { AnyView(EmptyView()) })
    }

    private let tools = [
        SidebarTool(id: "pro.power-monitor", title: "Power Monitor", systemImage: "bolt") {},
        SidebarTool(id: "pro.display", title: "Display", systemImage: "display") {},
    ]

    @Test("Popover keeps every header button")
    func popoverKeepsAll() {
        let all = [button("pro.power-monitor"), button(nil), button("pro.display")]
        let shown = PluginRegistry.headerButtons(all, sidebarTools: tools, isWindowSurface: false)
        #expect(shown.map(\.toolID) == ["pro.power-monitor", nil, "pro.display"])
    }

    @Test("Window drops buttons for listed tools, keeps the rest")
    func windowDropsListedTools() {
        let all = [button("pro.power-monitor"), button(nil), button("pro.display"), button("pro.unlisted")]
        let shown = PluginRegistry.headerButtons(all, sidebarTools: tools, isWindowSurface: true)
        #expect(shown.map(\.toolID) == [nil, "pro.unlisted"])
    }
}
