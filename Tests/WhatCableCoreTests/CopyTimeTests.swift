import Foundation
import Testing
@testable import WhatCableCore

@Suite("Copy time per 100 GB")
struct CopyTimeTests {
    static let en = Locale(identifier: "en_GB")

    @Test("Every tier gives the spec's expected string", arguments: [
        (LinkSpeed.Tier.usb2, "≈28 min"),
        (.usb5g, "≈2.7 min"),
        (.usb10g, "≈1.3 min"),
        (.usb20g, "≈40 s"),
        (.tb40, "≈20 s"),
        (.tb80, "≈10 s"),
    ])
    func everyTier(tier: LinkSpeed.Tier, expected: String) {
        #expect(CopyTime.per100GB(tier, locale: Self.en) == expected)
    }

    @Test("59.5 s boundary: below stays seconds, at it becomes minutes")
    func secondsBoundary() {
        #expect(CopyTime.format(seconds: 59.49, locale: Self.en) == "≈59 s")
        #expect(CopyTime.format(seconds: 59.5, locale: Self.en) == "≈1.0 min")
    }

    @Test("9.95 min boundary: below keeps one decimal, at it drops to whole minutes")
    func minutesBoundary() {
        #expect(CopyTime.format(seconds: 9.94 * 60, locale: Self.en) == "≈9.9 min")
        #expect(CopyTime.format(seconds: 9.95 * 60, locale: Self.en) == "≈10 min")
    }

    @Test("Half-up rounding, not banker's rounding")
    func halfUp() {
        #expect(CopyTime.format(seconds: 40.5, locale: Self.en) == "≈41 s")
        #expect(CopyTime.format(seconds: 2.25 * 60, locale: Self.en) == "≈2.3 min")
    }

    @Test("Property: a faster tier never takes longer than a slower one")
    func monotonic() {
        let tiers = LinkSpeed.Tier.allCases
        for (i, slow) in tiers.enumerated() {
            for fast in tiers[i...] {
                #expect(CopyTime.seconds(per100GBAt: fast) <= CopyTime.seconds(per100GBAt: slow))
                #expect(CopyTime.seconds(per100GBAt: fast) > 0)
            }
        }
    }

    @Test("The line keeps the hedge 'at this link speed'")
    func lineWording() {
        #expect(CopyTime.line(.usb10g, locale: Self.en) == "≈1.3 min per 100 GB at this link speed")
    }
}
