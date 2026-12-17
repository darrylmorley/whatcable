import Testing
@testable import WhatCableNotifications

@Suite("Plug-in glance lines in notification content")
struct NotificationPlugInGlanceContentTests {
    typealias Group = USBDeviceChangeGrouper.ChangeGroup
    let prefix = ["Fast data link", "≈1.3 min per 100 GB at this link speed"]
    let drive = Group(rootID: 1, rootName: "Samsung T7", rootLocationID: 0x0110_0000, memberNames: [])
    let hub = Group(rootID: 2, rootName: "USB3 Hub", rootLocationID: 0x0120_0000, memberNames: ["Keyboard"])

    @Test("Reconnect takes the lines; title and subtitle are byte-identical to today")
    func reconnect() {
        let today = NotificationDecision.deviceNotificationContents(
            removedGroups: [drive], addedGroups: [drive], addedCableLabel: "Desk cable",
            singleDeviceBody: { _ in "Super Speed (5 Gbps)" })
        let glance = NotificationDecision.deviceNotificationContents(
            removedGroups: [drive], addedGroups: [drive], addedCableLabel: "Desk cable",
            addedBodyPrefix: prefix, singleDeviceBody: { _ in "Super Speed (5 Gbps)" })
        #expect(glance.count == 1)
        #expect(glance[0].title == today[0].title)
        #expect(glance[0].subtitle == today[0].subtitle)
        #expect(glance[0].body == (prefix + ["Super Speed (5 Gbps)"]).joined(separator: "\n"))
    }

    @Test("A merged dock batch on one port takes the lines before its device names")
    func merged() {
        let c = NotificationDecision.deviceNotificationContents(
            removedGroups: [], addedGroups: [drive, hub], addedBodyPrefix: prefix, singleDeviceBody: { _ in nil })
        let today = NotificationDecision.deviceNotificationContents(
            removedGroups: [], addedGroups: [drive, hub], singleDeviceBody: { _ in nil })
        #expect(c.map(\.title) == today.map(\.title))
        #expect(c.map(\.subtitle) == today.map(\.subtitle))
        #expect(c[0].body == (prefix + ["Samsung T7", "USB3 Hub", "Keyboard"]).joined(separator: "\n"))
    }

    @Test("Removed content never takes the lines")
    func removedUntouched() {
        let c = NotificationDecision.deviceNotificationContents(
            removedGroups: [hub], addedGroups: [drive], addedBodyPrefix: prefix, singleDeviceBody: { _ in nil })
        #expect(c.count == 2)
        #expect(c[0].body == "Keyboard")
        #expect(c[1].body == prefix.joined(separator: "\n"))
    }
}
