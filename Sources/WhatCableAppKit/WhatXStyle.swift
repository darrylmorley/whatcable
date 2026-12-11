import AppKit
import SwiftUI

// MARK: - WhatX shared visual style
//
// One place for the look shared by the WhatX apps: rounded glass-friendly
// cards, coloured icon tiles, round icon buttons in a capsule toolbar, and
// tinted callouts. Taken from the WhatCable mockup canvas (2026-10-14,
// boards A1/A2). Purely visual: nothing here reads state or changes what a
// view shows, only how it is drawn.
//
// Lives in WhatCableAppKit so the app and the Pro plugins share it. Self-
// contained (AppKit + SwiftUI only) so a sibling WhatX app can copy the file.

public enum WXMetrics {
    /// Corner radius of a top-level card (port card, Pro screen section).
    public static let cardRadius: CGFloat = 16
    /// Corner radius of a callout or nested panel inside a card.
    public static let calloutRadius: CGFloat = 11
    /// Icon tile edge and corner radius.
    public static let tileSize: CGFloat = 36
    public static let tileRadius: CGFloat = 10
    /// Round icon button edge.
    public static let iconButtonSize: CGFloat = 28
    /// Letter spacing for titles and values, in em (-0.01 em).
    public static let titleTracking: Double = -0.01
    /// How long a hover fill takes to fade in or out.
    public static let hoverFade: Double = 0.18
    /// Scale of a row or card button while it is held down.
    public static let pressedScale: CGFloat = 0.98
}

extension WXMetrics {
    /// The hover-fill animation, or none under Reduce Motion.
    public static func hoverAnimation(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeOut(duration: hoverFade)
    }

    /// The scale a pressable row shows: 0.98 while pressed, 1 otherwise, and
    /// always 1 under Reduce Motion.
    public static func pressScale(isPressed: Bool, reduceMotion: Bool) -> CGFloat {
        isPressed && !reduceMotion ? pressedScale : 1
    }
}

extension Color {
    /// Builds a colour that follows the system light/dark appearance.
    static func wxDynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .vibrantDark, .accessibilityHighContrastDarkAqua]) != nil ? dark : light
        })
    }

    /// Card fill: a light frosted white on light, a faint lift on dark.
    public static let wxCardFill = wxDynamic(
        light: NSColor(white: 1, alpha: 0.72),
        dark: NSColor(white: 1, alpha: 0.06)
    )
    /// Hairline edge drawn inside a card.
    public static let wxCardEdge = wxDynamic(
        light: NSColor(white: 0, alpha: 0.05),
        dark: NSColor(white: 1, alpha: 0.06)
    )
    // MARK: Palette (WhatX family, sRGB). Each status colour has a text/glyph
    // colour and a matching tint for the fill behind it.

    static func wxRGB(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: alpha)
    }

    /// Primary text, set explicitly: SwiftUI's default primary style drew
    /// about #434343 in the popover.
    public static let wxText = wxDynamic(light: wxRGB(0x1D1D1F), dark: wxRGB(0xF5F5F7))
    /// Secondary text.
    public static let wxText2 = wxDynamic(light: wxRGB(0x5C5C63), dark: wxRGB(0xA8A8B0))
    public static let wxGreen = wxDynamic(light: wxRGB(0x1C7D36), dark: wxRGB(0x3DDC63))
    public static let wxGreenTint = wxDynamic(light: wxRGB(0x34C759, 0.16), dark: wxRGB(0x30D158, 0.18))
    public static let wxOrange = wxDynamic(light: wxRGB(0xB55A00), dark: wxRGB(0xFFA53A))
    public static let wxOrangeTint = wxDynamic(light: wxRGB(0xFF9500, 0.18), dark: wxRGB(0xFF9F0A, 0.20))
    public static let wxBlue = wxDynamic(light: wxRGB(0x0A63C9), dark: wxRGB(0x5AA9FF))
    public static let wxBlueTint = wxDynamic(light: wxRGB(0x007AFF, 0.13), dark: wxRGB(0x0A84FF, 0.22))
    public static let wxPurple = wxDynamic(light: wxRGB(0x7A3DB8), dark: wxRGB(0xCF86F5))
    public static let wxPurpleTint = wxDynamic(light: wxRGB(0xAF52DE, 0.14), dark: wxRGB(0xBF5AF2, 0.20))
    public static let wxRed = wxDynamic(light: wxRGB(0xC4251B), dark: wxRGB(0xFF6961))
    public static let wxRedTint = wxDynamic(light: wxRGB(0xFF3B30, 0.14), dark: wxRGB(0xFF453A, 0.20))
    /// Label or glyph colour on a SOLID palette fill (wxGreen, wxOrange,
    /// wxBlue, wxPurple, wxRed). White on the dark-mode palette shades is
    /// low contrast, so dark mode uses near-black.
    public static let wxOnFill = wxDynamic(light: wxRGB(0xFFFFFF), dark: wxRGB(0x1D1D1F))
    public static let wxSeparator = wxDynamic(light: NSColor(white: 0, alpha: 0.08), dark: NSColor(white: 1, alpha: 0.10))

    /// The popover surface laid edge to edge over the system popover
    /// material, so it reads as the design's bright glass (rgba(246,246,249,
    /// .74); dark rgba(36,36,40,.72)) rather than the material's grey.
    /// Light is set from an on-screen region capture of the real popover
    /// (#f6f6f9 at .96 measured #f6f6f9 there: the material behind it is
    /// near-white, not grey), so it lands about #f2, inside the #f0 to #f3
    /// range the other WhatX apps landed on. Dark aims for about #1f.
    public static let wxPopoverSurface = wxDynamic(light: wxRGB(0xF2F2F5, 0.96), dark: wxRGB(0x1F1F22, 0.95))
    /// The window's content background; cards sit on it as lighter fills.
    public static let wxWindowBackground = wxDynamic(light: wxRGB(0xF6F6F8), dark: wxRGB(0x1E1E22))
    /// A card's fill in the window: opaque white on light, a faint lift on
    /// dark, so cards separate from the background mainly by fill (their
    /// 0.5 pt edge is barely visible).
    public static let wxWindowCardFill = wxDynamic(light: wxRGB(0xFFFFFF), dark: NSColor(white: 1, alpha: 0.05))

    /// Neutral control fill (icon button hover, toolbar capsule, nested panel).
    public static let wxFill = wxDynamic(
        light: NSColor(red: 120 / 255, green: 120 / 255, blue: 128 / 255, alpha: 0.12),
        dark: NSColor(red: 118 / 255, green: 118 / 255, blue: 128 / 255, alpha: 0.26)
    )
}

extension View {
    /// A top-level card: rounded, frosted fill, hairline edge.
    public func wxCard(padding: CGFloat = 14) -> some View {
        self
            .padding(padding)
            .wxCardBackground()
    }

    /// The card shape only, for callers that already set their own padding.
    /// The fill follows the surface: frosted over the popover glass, opaque
    /// over the window's background.
    public func wxCardBackground() -> some View {
        modifier(WXCardBackground())
    }

    /// A nested panel inside a card: neutral fill, smaller radius.
    public func wxPanel() -> some View {
        self.background(Color.wxFill.opacity(0.6), in: RoundedRectangle(cornerRadius: WXMetrics.calloutRadius, style: .continuous))
    }

    /// A tinted callout panel keyed to an accent colour. Pass the palette
    /// tint as `fill` when the accent is a palette colour.
    public func wxTinted(_ accent: Color, fill: Color? = nil) -> some View {
        self.background(fill ?? accent.opacity(0.12), in: RoundedRectangle(cornerRadius: WXMetrics.calloutRadius, style: .continuous))
    }

    /// Wraps a row of icon buttons in the capsule toolbar from the mockup.
    public func wxToolbarCapsule() -> some View {
        self
            .padding(3)
            .background(Color.wxFill, in: Capsule())
    }
}

/// A footer or sidebar row's leading icon: a 13 pt glyph in a 16 pt slot,
/// secondary text colour.
public struct WXRowIcon: View {
    let systemName: String
    public init(systemName: String) { self.systemName = systemName }
    public var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 13))
            .foregroundStyle(Color.wxText2)
            .frame(width: 16, height: 16)
            .accessibilityHidden(true)
    }
}

/// A sidebar row's icon: one-colour line glyph in a 16 pt box. No colour of
/// its own: the sidebar tints it with the accent colour and turns it white
/// on the selected row.
public struct WXSidebarIcon: View {
    let systemName: String
    public init(systemName: String) { self.systemName = systemName }
    public var body: some View {
        Image(systemName: systemName)
            .symbolRenderingMode(.monochrome)
            .symbolVariant(.none)
            .font(.system(size: 13))
            .frame(width: 16, height: 16)
            .accessibilityHidden(true)
    }
}

/// The card fill and its 0.5 pt edge (5% black, 6% white on dark).
public struct WXCardBackground: ViewModifier {
    @Environment(\.isWindowSurface) private var isWindowSurface

    public func body(content: Content) -> some View {
        content
            .background(isWindowSurface ? Color.wxWindowCardFill : Color.wxCardFill,
                        in: RoundedRectangle(cornerRadius: WXMetrics.cardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: WXMetrics.cardRadius, style: .continuous)
                    .strokeBorder(Color.wxCardEdge, lineWidth: 0.5)
            )
    }
}

/// A footer row: 34 tall, 10 side padding, radius 9, wxFill fading in on
/// hover.
public struct WXRowHover: ViewModifier {
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public func body(content: Content) -> some View {
        content
            .padding(.horizontal, 10)
            .frame(minHeight: 34)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(hovering ? Color.wxFill : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .animation(WXMetrics.hoverAnimation(reduceMotion: reduceMotion), value: hovering)
            .onHover { hovering = $0 }
    }
}

/// A plain button that scales to 0.98 while held (rows and row cards).
/// Draws no chrome of its own; pair it with `wxRow()` for the hover fill.
public struct WXPressableButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        PressableBody(configuration: configuration)
    }

    private struct PressableBody: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .scaleEffect(WXMetrics.pressScale(isPressed: configuration.isPressed, reduceMotion: reduceMotion))
                .animation(WXMetrics.hoverAnimation(reduceMotion: reduceMotion), value: configuration.isPressed)
        }
    }
}

extension ButtonStyle where Self == WXPressableButtonStyle {
    public static var wxPressable: WXPressableButtonStyle { WXPressableButtonStyle() }
}

extension View {
    public func wxRow() -> some View { modifier(WXRowHover()) }

    /// The 0.5 pt separator line, inset 14 each side.
    public func wxSeparatorAbove() -> some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(Color.wxSeparator)
                .frame(height: 0.5)
                .padding(.horizontal, 14)
            self
        }
    }
}

/// The thin upright divider between groups of buttons in a toolbar capsule.
public struct WXCapsuleDivider: View {
    public init() {}

    public var body: some View {
        Rectangle()
            .fill(Color.wxSeparator)
            .frame(width: 0.5, height: 16)
            .padding(.horizontal, 3)
            .accessibilityHidden(true)
    }
}

/// The shared app icon tile in the popover header: 32 pt, dark gradient,
/// white glyph, hairline inner edge. Same in light and dark.
public struct WXAppIconTile: View {
    let systemName: String

    public init(systemName: String) { self.systemName = systemName }

    public var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: 32, height: 32)
            .background(
                LinearGradient(
                    colors: [
                        Color(nsColor: Color.wxRGB(0x3A3A40)),
                        Color(nsColor: Color.wxRGB(0x1C1C20)),
                    ],
                    startPoint: .top, endPoint: .bottom
                ),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.25), lineWidth: 0.5)
            )
            .accessibilityHidden(true)
    }
}

/// A coloured rounded tile holding a glyph (the port icon in the mockup).
public struct WXIconTile<Glyph: View>: View {
    let tint: Color
    let fill: Color?
    let glyph: Glyph

    /// `fill` is the palette tint behind the glyph; nil falls back to the
    /// glyph colour at 16%.
    public init(tint: Color, fill: Color? = nil, @ViewBuilder glyph: () -> Glyph) {
        self.tint = tint
        self.fill = fill
        self.glyph = glyph()
    }

    public var body: some View {
        glyph
            .foregroundStyle(tint)
            .frame(width: WXMetrics.tileSize, height: WXMetrics.tileSize)
            .background(fill ?? tint.opacity(0.16), in: RoundedRectangle(cornerRadius: WXMetrics.tileRadius, style: .continuous))
    }
}

/// Round icon-only button: no chrome at rest, a soft fill on hover.
public struct WXIconButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        WXIconButtonBody(configuration: configuration)
    }

    private struct WXIconButtonBody: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .frame(width: WXMetrics.iconButtonSize, height: WXMetrics.iconButtonSize)
                .contentShape(Circle())
                .background(
                    Circle().fill(Color.wxFill.opacity(configuration.isPressed ? 1.6 : (hovering ? 1 : 0)))
                )
                .opacity(isEnabled ? 1 : 0.4)
                .animation(WXMetrics.hoverAnimation(reduceMotion: reduceMotion), value: hovering)
                .onHover { hovering = $0 }
        }
    }
}

/// Small capsule text button with a neutral fill (Details, Report cable).
public struct WXCapsuleButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Color.wxFill.opacity(configuration.isPressed ? 1.6 : 1), in: Capsule())
            .contentShape(Capsule())
    }
}

extension ButtonStyle where Self == WXIconButtonStyle {
    public static var wxIcon: WXIconButtonStyle { WXIconButtonStyle() }
}

extension ButtonStyle where Self == WXCapsuleButtonStyle {
    public static var wxCapsule: WXCapsuleButtonStyle { WXCapsuleButtonStyle() }
}

/// The PRO badge on locked Pro entries: 9.5 bold, blue on blue tint,
/// radius 5. "PRO" is a product name, so it is not translated.
public struct ProBadge: View {
    public init() {}

    public var body: some View {
        Text(verbatim: "PRO")
            .wxFont(.badge)
            .foregroundStyle(Color.wxBlue)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Color.wxBlueTint, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

// MARK: - Surface kind

/// True when the view is hosted in a resizable window rather than the
/// menu-bar popover. ContentView picks its popover-only behaviour (height
/// cap, width cap, pin and detach buttons) from this, not from the "Run as"
/// setting, because a window can now open from menu-bar mode too.
public struct IsWindowSurfaceKey: EnvironmentKey {
    public static let defaultValue = false
}

extension EnvironmentValues {
    public var isWindowSurface: Bool {
        get { self[IsWindowSurfaceKey.self] }
        set { self[IsWindowSurfaceKey.self] = newValue }
    }
}
