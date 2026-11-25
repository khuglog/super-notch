// Super Notch — Mô hình dữ liệu & Cài đặt cho Giai đoạn 4 (Điều khiển màn hình BetterDisplay).

import AppKit
import CoreGraphics
import Foundation
import SwiftUI

enum DisplayHubSubTab: String, CaseIterable, NotchSubTabItem {
    case brightness
    case resolution
    case virtualPiP

    var id: String { rawValue }

    var title: String {
        switch self {
        case .brightness: return L("Độ sáng & Màu", "Brightness & Color")
        case .resolution: return L("Phân giải & Hz", "HiDPI & Refresh")
        case .virtualPiP: return L("PiP & Màn hình ảo", "PiP & Virtual")
        }
    }

    var symbol: String {
        switch self {
        case .brightness: return "sun.max.fill"
        case .resolution: return "sparkles.tv"
        case .virtualPiP: return "pip.fill"
        }
    }
}

enum DisplayTintPreset: String, CaseIterable, Identifiable {
    case none
    case warm
    case amber
    case sepia

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return L("Tắt", "Off")
        case .warm: return L("Ấm", "Warm")
        case .amber: return L("Hổ phách", "Amber")
        case .sepia: return L("Nâu dịu", "Sepia")
        }
    }

    var tintColor: NSColor? {
        switch self {
        case .none: return nil
        case .warm: return NSColor(calibratedRed: 1.0, green: 0.72, blue: 0.42, alpha: 1.0)
        case .amber: return NSColor(calibratedRed: 1.0, green: 0.52, blue: 0.16, alpha: 1.0)
        case .sepia: return NSColor(calibratedRed: 0.86, green: 0.68, blue: 0.46, alpha: 1.0)
        }
    }

    var swatchColor: Color {
        switch self {
        case .none: return Color.white.opacity(0.65)
        case .warm: return Color(red: 1.0, green: 0.75, blue: 0.44)
        case .amber: return Color(red: 1.0, green: 0.55, blue: 0.20)
        case .sepia: return Color(red: 0.88, green: 0.70, blue: 0.48)
        }
    }
}

enum DDCInputSource: UInt16, CaseIterable, Identifiable {
    case displayPort1 = 0x0F
    case displayPort2 = 0x10
    case hdmi1 = 0x11
    case hdmi2 = 0x12
    case usbC = 0x1B

    var id: UInt16 { rawValue }

    var title: String {
        switch self {
        case .displayPort1: return "DisplayPort 1"
        case .displayPort2: return "DisplayPort 2"
        case .hdmi1: return "HDMI 1"
        case .hdmi2: return "HDMI 2"
        case .usbC: return "USB-C"
        }
    }
}

enum VirtualDisplayPreset: String, CaseIterable, Identifiable {
    case hd1080
    case qhd1440
    case uhd4k
    case mac1610
    case ultrawide

    var id: String { rawValue }

    var shortTitle: String {
        switch self {
        case .hd1080: return "1080p"
        case .qhd1440: return "1440p"
        case .uhd4k: return "4K"
        case .mac1610: return "16:10"
        case .ultrawide: return "21:9"
        }
    }

    var title: String {
        switch self {
        case .hd1080: return "1080p 16:9 (HiDPI)"
        case .qhd1440: return "1440p 16:9 (HiDPI)"
        case .uhd4k: return "4K UHD 16:9"
        case .mac1610: return "16:10 Mac (HiDPI)"
        case .ultrawide: return "21:9 Wide (HiDPI)"
        }
    }

    var maxPixelSize: (width: UInt32, height: UInt32) {
        switch self {
        case .hd1080: return (3840, 2160)
        case .qhd1440: return (5120, 2880)
        case .uhd4k: return (3840, 2160)
        case .mac1610: return (3456, 2234)
        case .ultrawide: return (5120, 2160)
        }
    }

    var isHiDPI: Bool {
        switch self {
        case .uhd4k: return false
        default: return true
        }
    }

    /// Các mức độ phân giải được công bố cho màn hình ảo (pixel thật).
    var pixelModes: [(width: UInt32, height: UInt32, hz: Double)] {
        switch self {
        case .hd1080:
            return [(3840, 2160, 60), (3200, 1800, 60), (2560, 1440, 60), (1920, 1080, 60)]
        case .qhd1440:
            return [(5120, 2880, 60), (3840, 2160, 60), (3200, 1800, 60), (2560, 1440, 60)]
        case .uhd4k:
            return [(3840, 2160, 60), (2560, 1440, 60), (1920, 1080, 60)]
        case .mac1610:
            return [(3456, 2234, 60), (3024, 1964, 60), (2560, 1600, 60), (1728, 1117, 60)]
        case .ultrawide:
            return [(5120, 2160, 60), (3840, 1620, 60), (2560, 1080, 60)]
        }
    }

    var physicalSizeMm: CGSize {
        switch self {
        case .ultrawide: return CGSize(width: 797, height: 333)
        case .mac1610: return CGSize(width: 344, height: 222)
        default: return CGSize(width: 597, height: 336)
        }
    }
}

struct DisplayModeOption: Identifiable, Hashable {
    var id: String { "\(logicalWidth)x\(logicalHeight)-\(isHiDPI ? 2 : 1)" }
    let logicalWidth: Int
    let logicalHeight: Int
    let pixelWidth: Int
    let pixelHeight: Int
    let isHiDPI: Bool
    let isCurrent: Bool
}

enum DisplayBrightnessMethod: Equatable {
    case native
    case ddc
    case software

    var badgeText: String {
        switch self {
        case .native: return "Native"
        case .ddc: return "DDC/CI"
        case .software: return L("Mềm", "Soft")
        }
    }

    var tint: Color {
        switch self {
        case .native: return .yellow
        case .ddc: return .cyan
        case .software: return .purple
        }
    }
}

struct ManagedDisplay: Identifiable {
    let id: CGDirectDisplayID
    let name: String
    let isBuiltin: Bool
    let isVirtual: Bool
    let isMain: Bool
    let isMirrored: Bool
    let mirrorMasterID: CGDirectDisplayID?
    let logicalWidth: Int
    let logicalHeight: Int
    let refreshHz: Int
    let isHiDPI: Bool
    let rotation: Int
    let canRotate: Bool
    var brightnessMethod: DisplayBrightnessMethod
    var supportsDDC: Bool
    var brightness: Double
    var contrast: Double
    var volume: Double
    var extraDim: Double
    var tintPreset: DisplayTintPreset
    var tintStrength: Double
    let modes: [DisplayModeOption]
    let currentRefreshRates: [Int]

    var shortResolution: String {
        "\(logicalWidth)×\(logicalHeight)" + (refreshHz > 0 ? " · \(refreshHz)Hz" : "")
    }
}

@MainActor
final class DisplaySettings: ObservableObject {
    static let shared = DisplaySettings()

    private enum Keys {
        static let enableDDC = "displayEnableDDC"
        static let syncKeys = "displaySyncBrightnessKeys"
        static let preferHiDPI = "displayPreferHiDPIOnly"
        static let maxExtraDim = "displayMaxExtraDim"
        static let lastVirtualPreset = "displayLastVirtualPreset"
    }

    @Published var enableDDC: Bool {
        didSet {
            UserDefaults.standard.set(enableDDC, forKey: Keys.enableDDC)
            DisplayManager.shared.handleSettingsChanged()
        }
    }

    @Published var syncBrightnessKeysToExternal: Bool {
        didSet {
            UserDefaults.standard.set(syncBrightnessKeysToExternal, forKey: Keys.syncKeys)
            DisplayManager.shared.updateBrightnessKeySync()
        }
    }

    @Published var preferHiDPIOnly: Bool {
        didSet {
            UserDefaults.standard.set(preferHiDPIOnly, forKey: Keys.preferHiDPI)
        }
    }

    @Published var maxExtraDim: Double {
        didSet {
            UserDefaults.standard.set(maxExtraDim, forKey: Keys.maxExtraDim)
            DisplayManager.shared.clampExtraDimToLimit()
        }
    }

    @Published var lastVirtualPreset: VirtualDisplayPreset {
        didSet {
            UserDefaults.standard.set(lastVirtualPreset.rawValue, forKey: Keys.lastVirtualPreset)
        }
    }

    private init() {
        let d = UserDefaults.standard
        enableDDC = d.object(forKey: Keys.enableDDC) as? Bool ?? true
        syncBrightnessKeysToExternal = d.object(forKey: Keys.syncKeys) as? Bool ?? true
        preferHiDPIOnly = d.object(forKey: Keys.preferHiDPI) as? Bool ?? true
        let rawMax = d.double(forKey: Keys.maxExtraDim)
        maxExtraDim = rawMax >= 0.4 ? min(max(rawMax, 0.4), 0.9) : 0.75
        if let rawPreset = d.string(forKey: Keys.lastVirtualPreset),
           let preset = VirtualDisplayPreset(rawValue: rawPreset) {
            lastVirtualPreset = preset
        } else {
            lastVirtualPreset = .hd1080
        }
    }
}
