import Foundation

/// How long 100 GB (decimal, 8×10^11 bits) takes at a link tier's nominal
/// rate. A translation of the badge for non-experts, not a measurement: no
/// efficiency factor, and the wording always says "at this link speed".
public enum CopyTime {
    static let bits100GB: Double = 8e11

    public static func bitsPerSecond(_ tier: LinkSpeed.Tier) -> Double {
        switch tier {
        case .usb2: 480e6
        case .usb5g: 5e9
        case .usb10g: 10e9
        case .usb20g: 20e9
        case .tb40: 40e9
        case .tb80: 80e9
        }
    }

    public static func seconds(per100GBAt tier: LinkSpeed.Tier) -> Double {
        bits100GB / bitsPerSecond(tier)
    }

    /// "≈28 min", "≈2.7 min", "≈40 s" ...
    public static func per100GB(_ tier: LinkSpeed.Tier, locale: Locale = .current) -> String {
        format(seconds: seconds(per100GBAt: tier), locale: locale)
    }

    /// Spec rules, rounding half-up: under 59.5 s whole seconds; otherwise
    /// minutes, one decimal while the 1-dp value is under 10.0, else whole.
    public static func format(seconds t: Double, locale: Locale = .current) -> String {
        if t < 59.5 {
            let s = Int(halfUp(t))
            return String(localized: "≈\(s) s", bundle: _coreLocalizedBundle, comment: "Copy time in whole seconds, e.g. ≈40 s")
        }
        let m = t / 60
        let m1 = halfUp(m * 10) / 10
        if m1 < 10 {
            let text = m1.formatted(.number.precision(.fractionLength(1)).locale(locale))
            return String(localized: "≈\(text) min", bundle: _coreLocalizedBundle, comment: "Copy time in minutes, e.g. ≈1.3 min or ≈28 min")
        }
        let whole = halfUp(m).formatted(.number.precision(.fractionLength(0)).locale(locale))
        return String(localized: "≈\(whole) min", bundle: _coreLocalizedBundle, comment: "Copy time in minutes, e.g. ≈1.3 min or ≈28 min")
    }

    /// "≈1.3 min per 100 GB at this link speed"
    public static func line(_ tier: LinkSpeed.Tier, locale: Locale = .current) -> String {
        let time = per100GB(tier, locale: locale)
        return String(localized: "\(time) per 100 GB at this link speed", bundle: _coreLocalizedBundle, comment: "Plug-in glance copy-time line. %@ is a copy time like ≈1.3 min")
    }

    /// Half-up with a small epsilon so 9.95 × 10 (99.49999…) still rounds up.
    static func halfUp(_ x: Double) -> Double { (x + 1e-9).rounded(.toNearestOrAwayFromZero) }
}
