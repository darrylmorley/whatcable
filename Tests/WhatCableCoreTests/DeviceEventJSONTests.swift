import Foundation
import Testing
@testable import WhatCableCore

@Suite struct DeviceEventJSONTests {
    let t = Date(timeIntervalSince1970: 1_797_243_723) // 2026-12-14T10:22:03Z

    @Test func goldenEveryField() {
        let e = DeviceEvent(event: .connected, kind: .device, name: "Samsung T7", vendorID: "04e8", productID: "4001",
                            serial: "S6XYZ", port: "USB-C 2", portKey: "2/2", speed: "10G", watts: nil, timestamp: t)
        #expect(e.jsonString == #"{"event":"connected","kind":"device","maxWatts":null,"name":"Samsung T7","port":"USB-C 2","portKey":"2/2","productID":"4001","serial":"S6XYZ","speed":"10G","timestamp":"2026-12-14T10:22:03Z","vendorID":"04e8","version":1,"watts":null}"#)
    }

    @Test func goldenEveryNull() {
        let e = DeviceEvent(event: .disconnected, kind: .charger, name: nil, vendorID: nil, productID: nil,
                            serial: nil, port: nil, portKey: nil, speed: nil, watts: nil, timestamp: t)
        #expect(e.jsonString == #"{"event":"disconnected","kind":"charger","maxWatts":null,"name":null,"port":null,"portKey":null,"productID":null,"serial":null,"speed":null,"timestamp":"2026-12-14T10:22:03Z","vendorID":null,"version":1,"watts":null}"#)
    }

    @Test func roundTripRandom() throws {
        func maybe(_ s: String) -> String? { Bool.random() ? s : nil }
        for i in 0..<300 {
            let e = DeviceEvent(
                event: Bool.random() ? .connected : .disconnected, kind: Bool.random() ? .device : .charger,
                name: maybe("Name \(i) \u{00E9}\"/"), vendorID: maybe(String(format: "%04x", i)), productID: maybe("abcd"),
                serial: maybe("SER\(i)"), port: maybe("USB-C \(i % 4)"), portKey: maybe("2/\(i % 4)"),
                speed: maybe("40G"), watts: Bool.random() ? i : nil,
                timestamp: Date(timeIntervalSince1970: TimeInterval(1_700_000_000 + i * 37))
            )
            let back = try DeviceEvent.makeDecoder().decode(DeviceEvent.self, from: e.jsonData())
            #expect(back == e)
        }
    }

    @Test func everyKeyPresent() throws {
        let e = DeviceEvent(event: .connected, kind: .device, name: nil, vendorID: nil, productID: nil,
                            serial: nil, port: nil, portKey: nil, speed: nil, watts: nil, timestamp: t)
        let obj = try JSONSerialization.jsonObject(with: e.jsonData()) as! [String: Any]
        #expect(Set(obj.keys) == ["version", "event", "kind", "name", "vendorID", "productID", "serial", "port", "portKey", "speed", "watts", "maxWatts", "timestamp"])
    }
}
