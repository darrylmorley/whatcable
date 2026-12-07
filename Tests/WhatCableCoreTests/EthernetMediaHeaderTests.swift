import Foundation
import Testing
@testable import WhatCableCore

/// Checks `EthernetMedia.rates` against the SDK's own `<net/if_media.h>`, a
/// second source for a table that is typed by hand. Each Ethernet subtype the
/// header defines (between `IFM_ETHER` and `IFM_TOKEN`) has its rate worked
/// out from its name alone (`IFM_2500_T` is 2500 Mb/s, `IFM_25G_CR` 25 Gb/s).
/// Every subtype in the table must be in the header with the same rate. A
/// subtype a newer SDK adds that the table lacks does not fail: it decodes to
/// nothing and the speed falls back to `IOLinkSpeed`, so it is listed only.
/// Needs Xcode or the Command Line Tools for the header; without them the
/// test is skipped, never passed on nothing.
@Suite("Ethernet media table vs the SDK header")
struct EthernetMediaHeaderTests {

    static let header: String? = {
        let xcrun = Process()
        xcrun.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        xcrun.arguments = ["--show-sdk-path"]
        let pipe = Pipe()
        xcrun.standardOutput = pipe
        xcrun.standardError = FileHandle.nullDevice
        guard (try? xcrun.run()) != nil else { return nil }
        xcrun.waitUntilExit()
        guard xcrun.terminationStatus == 0,
              let sdk = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        return try? String(contentsOfFile: sdk + "/usr/include/net/if_media.h", encoding: .utf8)
    }()

    /// subtype -> rate in bit/s, for every Ethernet subtype whose name starts
    /// with a rate. Names without one (HPNA_1, OTHER) are left out, as the
    /// table leaves them out.
    static func headerRates(_ text: String) -> [Int: UInt64] {
        guard let start = text.range(of: #"#define\s+IFM_ETHER\s"#, options: .regularExpression),
              let end = text.range(of: "#define IFM_TOKEN", range: start.upperBound..<text.endIndex) else { return [:] }
        let section = text[start.upperBound..<end.lowerBound]
        let line = try! NSRegularExpression(pattern: #"^#define\s+IFM_([0-9]+)(G?)_[A-Z0-9_]+\s+(?:IFM_X\(([0-9]+)\)|([0-9]+))\s"#,
                                            options: .anchorsMatchLines)
        let s = String(section)
        var out: [Int: UInt64] = [:]
        for m in line.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            func group(_ i: Int) -> String? {
                guard let r = Range(m.range(at: i), in: s) else { return nil }
                return String(s[r])
            }
            guard let number = group(1).flatMap(UInt64.init),
                  let subtype = (group(3) ?? group(4)).flatMap(Int.init) else { continue }
            out[subtype] = number * (group(2) == "G" ? 1_000_000_000 : 1_000_000)
        }
        return out
    }

    @Test("Every rate in the table is in the header, with the same rate",
          .enabled(if: header != nil, "no SDK header: install Xcode or the Command Line Tools"))
    func tableMatchesHeader() throws {
        let expected = Self.headerRates(try #require(Self.header))
        #expect(expected.count > 90, "parsed only \(expected.count) Ethernet subtypes from the header")
        // A table subtype the header does not define fails on purpose: the
        // table is checked against Apple's definitions, so an entry Apple
        // never made (or removed) is a typo until shown otherwise.
        for (subtype, rate) in EthernetMedia.rates.sorted(by: { $0.key < $1.key }) {
            #expect(expected[subtype] == rate, "subtype \(subtype): table \(rate), header \(expected[subtype].map(String.init) ?? "not defined")")
        }
        let newInHeader = Set(expected.keys).subtracting(EthernetMedia.rates.keys).sorted()
        // Shown in the test results as a warning, not a failure: the table
        // should gain them, but nothing decodes wrongly meanwhile.
        if !newInHeader.isEmpty {
            Issue.record("Ethernet subtypes in this SDK the table does not name yet: \(newInHeader)", severity: .warning)
        }
    }
}
