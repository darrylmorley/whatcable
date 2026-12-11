import SwiftUI
import Testing
import WhatCableAppKit

/// Pins the WhatX family type scale (owner-approved 2026-12-04). The same
/// ten tokens, sizes and weights are in every WhatX app, so a change here is
/// a family decision, not a local tweak.
struct WXTypeScaleTests {
    @Test("Ten tokens, in scale order")
    func tokens() {
        #expect(WXType.allCases == [.hero, .largeTitle, .title, .value, .body, .heading, .detail, .small, .caption, .badge])
    }

    @Test("Each token's size on screen at text scale 1.0")
    func sizes() {
        let sizes = WXType.allCases.map(\.size)
        #expect(sizes == [44, 17, 15, 14, 13, 13, 12, 11, 10.5, 9.5])
    }

    @Test("Each token's weight")
    func weights() {
        let weights = WXType.allCases.map(\.weight)
        #expect(weights == [.bold, .semibold, .semibold, .semibold, .regular, .semibold, .regular, .regular, .semibold, .bold])
    }

    @Test("Only the caption is uppercase; values keep digit widths")
    func caseAndDigits() {
        #expect(WXType.allCases.filter(\.isUppercase) == [.caption])
        #expect(WXType.allCases.filter(\.monospacedDigit) == [.hero, .value])
    }

    @Test("Each token's letter spacing, in em")
    func tracking() {
        let tracking = WXType.allCases.map(\.tracking)
        #expect(tracking == [-0.01, -0.01, -0.01, -0.01, 0, 0, 0, 0, 0.04, 0.04])
    }
}
