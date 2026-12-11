import SwiftUI
import WhatCableCore
import WhatCableAppKit

extension PortSummary {
    var icon: String {
        switch status {
        case .empty: return "powerplug"
        case .charging: return "bolt.fill"
        case .batteryFull: return "battery.100"
        case .dataDevice: return "cable.connector"
        case .thunderboltCable: return "bolt.horizontal.fill"
        case .displayCable: return "display"
        case .unknown: return "questionmark.circle"
        }
    }

    var iconColor: Color {
        switch status {
        case .empty: return .wxText2
        case .charging: return .yellow
        case .batteryFull: return .wxGreen
        case .dataDevice: return .wxBlue
        case .thunderboltCable: return .wxPurple
        case .displayCable: return .teal
        case .unknown: return .wxOrange
        }
    }

    /// Palette tint behind the port icon tile. Nil (charging yellow, display
    /// teal, empty) falls back to the icon colour at 16%.
    var iconFill: Color? {
        switch status {
        case .batteryFull: return .wxGreenTint
        case .dataDevice: return .wxBlueTint
        case .thunderboltCable: return .wxPurpleTint
        case .unknown: return .wxOrangeTint
        case .empty, .charging, .displayCable: return nil
        }
    }
}

extension ChargingDiagnostic {
    var icon: String {
        switch bottleneck {
        case .noCharger: return "battery.0"
        // chargerLimit is informational now (negotiation pending / adapter
        // fallback), not a warning, so it gets the info glyph, not the alarm.
        case .chargerLimit: return "info.circle"
        case .cableLimit, .possibleCableLimit: return "exclamationmark.triangle.fill"
        case .macLimit: return "questionmark.circle"
        case .fine: return "checkmark.seal.fill"
        case .standbyCharger: return "powerplug.fill"
        }
    }
}

extension DataLinkDiagnostic {
    var icon: String {
        switch bottleneck {
        case .cableLimit: return "exclamationmark.triangle.fill"
        case .hostLimit: return "exclamationmark.triangle.fill"
        case .degraded: return "exclamationmark.triangle.fill"
        case .cableContradictsActive: return "exclamationmark.triangle.fill"
        case .blockedBySecurity: return "lock.fill"
        case .deviceLimit: return "info.circle"
        case .unknownCable: return "questionmark.circle"
        case .fine: return "checkmark.seal.fill"
        }
    }
}

