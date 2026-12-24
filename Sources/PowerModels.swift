import AppKit
import Foundation
import SwiftUI

// MARK: - Pin & Nhiệt độ Mac

enum BatteryHealthStatus: String, Codable, Sendable {
    case good
    case fair
    case poor
    case unknown

    var title: String {
        switch self {
        case .good: return L("Tốt", "Good")
        case .fair: return L("Bình thường", "Fair")
        case .poor: return L("Kém", "Poor")
        case .unknown: return L("Không rõ", "Unknown")
        }
    }

    var color: Color {
        switch self {
        case .good: return .green
        case .fair: return .orange
        case .poor: return .red
        case .unknown: return .secondary
        }
    }
}

enum TemperatureStatus: String, Codable, Sendable {
    case cool
    case normal
    case warm
    case hot
    case unknown

    var title: String {
        switch self {
        case .cool: return L("Mát", "Cool")
        case .normal: return L("Bình thường", "Normal")
        case .warm: return L("Hơi ấm", "Warm")
        case .hot: return L("Nóng", "Hot")
        case .unknown: return L("Không rõ", "Unknown")
        }
    }

    var color: Color {
        switch self {
        case .cool: return .cyan
        case .normal: return .green
        case .warm: return .orange
        case .hot: return .red
        case .unknown: return .secondary
        }
    }
}

enum ChargingState: Equatable, Sendable {
    case charging
    case discharging
    case charged
    case pluggedNotCharging
    case pausedChargeLimit(limit: Int)
    /// macOS tạm bỏ qua giới hạn để sạc đầy, hiệu chỉnh lại bộ đo pin (PowerUI "ChargingUpForGauging").
    case calibratingBattery(limit: Int)
    case unknown

    var title: String {
        switch self {
        case .charging: return L("Đang sạc", "Charging")
        case .discharging: return L("Đang dùng pin", "On Battery")
        case .charged: return L("Đã sạc đầy", "Fully Charged")
        case .pluggedNotCharging: return L("Đã cắm sạc (không sạc)", "Plugged In (Not Charging)")
        case .pausedChargeLimit(let limit):
            return L("Tạm dừng ở giới hạn \(limit)%", "Paused at \(limit)% Limit")
        case .calibratingBattery:
            return L("Đang hiệu chỉnh pin", "Calibrating Battery")
        case .unknown: return L("Không rõ", "Unknown")
        }
    }
}

struct BatteryInfo: Equatable, Sendable {
    var percentage: Int
    var isCharging: Bool
    var isPluggedIn: Bool
    var isFullyCharged: Bool
    var timeRemainingMinutes: Int?
    var cycleCount: Int
    var ratedCycleCount: Int?
    var designCapacityMah: Int
    var maxCapacityMah: Int
    var temperatureCelsius: Double?
    var voltageMv: Int?
    var amperageMa: Int?
    var batteryPowerMw: Int?
    var adapterWatts: Int?
    var hasBattery: Bool
    var lastUpdated: Date

    static let empty = BatteryInfo(
        percentage: 0,
        isCharging: false,
        isPluggedIn: false,
        isFullyCharged: false,
        timeRemainingMinutes: nil,
        cycleCount: 0,
        ratedCycleCount: nil,
        designCapacityMah: 0,
        maxCapacityMah: 0,
        temperatureCelsius: nil,
        voltageMv: nil,
        amperageMa: nil,
        batteryPowerMw: nil,
        adapterWatts: nil,
        hasBattery: false,
        lastUpdated: .distantPast
    )

    var healthPercentage: Double? {
        guard designCapacityMah > 0, maxCapacityMah > 0 else { return nil }
        return min(100.0, (Double(maxCapacityMah) / Double(designCapacityMah)) * 100.0)
    }

    var healthStatus: BatteryHealthStatus {
        guard let h = healthPercentage else { return .unknown }
        if h >= 80 { return .good }
        if h >= 65 { return .fair }
        return .poor
    }

    var temperatureStatus: TemperatureStatus {
        guard let temp = temperatureCelsius else { return .unknown }
        if temp < 30 { return .cool }
        if temp <= 38 { return .normal }
        if temp <= 44 { return .warm }
        return .hot
    }

    var wattageWatts: Double? {
        if let mw = batteryPowerMw {
            return Double(mw) / 1000.0
        }
        guard let v = voltageMv, let a = amperageMa else { return nil }
        return Double(v * a) / 1_000_000.0
    }

    var systemPowerWattsText: String {
        guard let w = wattageWatts else { return "--" }
        return String(format: "%.1f W", abs(w))
    }

    func temperatureText(useFahrenheit: Bool = false) -> String {
        guard let c = temperatureCelsius else { return "--" }
        if useFahrenheit {
            let f = c * 9.0 / 5.0 + 32.0
            return String(format: "%.1f°F", f)
        }
        return String(format: "%.1f°C", c)
    }

    var formattedTimeRemaining: String? {
        guard let mins = timeRemainingMinutes, mins > 0, mins < 60 * 48 else { return nil }
        let h = mins / 60
        let m = mins % 60
        if h > 0 {
            return L("\(h) giờ \(m) phút", "\(h)h \(m)m")
        }
        return L("\(m) phút", "\(m)m")
    }

    /// `calibratingLimit`: mức giới hạn người dùng đặt, khi macOS đang tạm bỏ qua nó để hiệu chỉnh pin.
    func resolvedChargingState(chargeLimit: Int?, calibratingLimit: Int? = nil) -> ChargingState {
        guard hasBattery else { return .unknown }
        if !isPluggedIn { return .discharging }
        if let limit = calibratingLimit { return .calibratingBattery(limit: limit) }
        if isFullyCharged || percentage >= 100 { return .charged }
        if isCharging { return .charging }
        if let limit = chargeLimit, limit < 100, abs(percentage - limit) <= 2 || percentage >= limit {
            return .pausedChargeLimit(limit: limit)
        }
        return .pluggedNotCharging
    }
}

enum BatterySnapshotParser {
    static func parse(
        smartBatteryProps: [String: Any],
        smartBatteryPackProps: [String: Any]? = nil,
        powerSourceDesc: [String: Any]? = nil,
        adapterDetails: [String: Any]? = nil,
        now: Date = Date()
    ) -> BatteryInfo {
        let smartBatteryData = smartBatteryProps["BatteryData"] as? [String: Any]
        let packBatteryData = smartBatteryPackProps?["BatteryData"] as? [String: Any]
        let chargerData = smartBatteryProps["ChargerData"] as? [String: Any]
        let dicts: [[String: Any]?] = [smartBatteryProps, smartBatteryData, packBatteryData, smartBatteryPackProps, powerSourceDesc]

        let rawMaxCap = firstInt(forKeys: ["AppleRawMaxCapacity", "FullChargeCapacity", "NominalChargeCapacity", "MaxCapacity"], in: dicts) ?? 0
        let designCap = firstInt(forKeys: ["DesignCapacity"], in: dicts) ?? 0

        let explicitRawCurrent = firstInt(forKeys: ["AppleRawCurrentCapacity", "RemainingCapacity"], in: dicts)
        let currentCapRaw = explicitRawCurrent
            ?? firstInt(forKeys: ["CurrentCapacity"], in: [smartBatteryData, packBatteryData, smartBatteryProps])
            ?? 0
        let maxCapRaw = validRawCapacityFallback(rawMaxCap)
            ?? firstInt(forKeys: ["MaxCapacity"], in: [smartBatteryData, packBatteryData, smartBatteryProps])
            ?? 0
        let designCapRaw = validRawCapacityFallback(designCap) ?? designCap

        let iopsCurrent = intValue(powerSourceDesc?["Current Capacity"])
        let iopsMax = intValue(powerSourceDesc?["Max Capacity"])
        let stateOfCharge = firstInt(forKeys: ["StateOfCharge"], in: [smartBatteryData, packBatteryData, smartBatteryProps])

        let percentage: Int
        if let ic = iopsCurrent, let im = iopsMax, im > 0 {
            percentage = max(0, min(100, Int((Double(ic) / Double(im) * 100.0).rounded())))
        } else if let soc = stateOfCharge, (0...100).contains(soc) {
            percentage = soc
        } else if maxCapRaw > 0 {
            percentage = max(0, min(100, Int((Double(currentCapRaw) / Double(maxCapRaw) * 100.0).rounded())))
        } else {
            percentage = max(0, min(100, firstInt(forKeys: ["CurrentCapacity"], in: dicts) ?? 0))
        }

        let isCharging = boolValue(smartBatteryProps["IsCharging"])
            ?? boolValue(chargerData?["IsCharging"])
            ?? boolValue(firstValue(forKeys: ["IsCharging"], in: dicts))
            ?? false
        let externalConnected = boolValue(smartBatteryProps["ExternalConnected"])
            ?? boolValue(firstValue(forKeys: ["ExternalConnected"], in: dicts))
            ?? ((powerSourceDesc?["Power Source State"] as? String) == "AC Power")
        let isFullyCharged = boolValue(smartBatteryProps["FullyCharged"])
            ?? boolValue(firstValue(forKeys: ["FullyCharged", "IsCharged"], in: dicts))
            ?? (externalConnected && !isCharging && percentage >= 100)

        let timeRemainingMinutes: Int?
        if isCharging {
            timeRemainingMinutes = firstValidMinutes(forKeys: ["AvgTimeToFull", "Time to Full Charge"], in: dicts)
        } else if externalConnected {
            timeRemainingMinutes = nil
        } else {
            let iopsTime = intValue(powerSourceDesc?["Time to Empty"]).flatMap { ($0 > 0 && $0 < 65_535) ? $0 : nil }
            timeRemainingMinutes = iopsTime ?? firstValidMinutes(forKeys: ["AvgTimeToEmpty", "TimeRemaining"], in: dicts)
        }

        let cycleCount = firstInt(forKeys: ["CycleCount"], in: dicts) ?? 0
        let designCycleCount = firstInt(forKeys: ["DesignCycleCount9C", "DesignCycleCount"], in: dicts)
        let tempRaw = firstValue(forKeys: ["Temperature", "VirtualTemperature"], in: [smartBatteryProps, smartBatteryData, packBatteryData, smartBatteryPackProps])
        let temperatureCelsius = parseTemperatureCelsius(tempRaw)

        let voltageMv = firstInt(forKeys: ["Voltage", "AppleRawBatteryVoltage"], in: dicts)
        let amperageMa = firstInt(forKeys: ["InstantAmperage", "Amperage"], in: dicts)
        let batteryPowerMw = firstInt(forKeys: ["BatteryPower"], in: dicts)

        let adapterDicts: [[String: Any]?] = [
            smartBatteryProps["AdapterDetails"] as? [String: Any],
            adapterDetails,
            (smartBatteryProps["AppleRawAdapterDetails"] as? [[String: Any]])?.first,
            smartBatteryPackProps?["AdapterDetails"] as? [String: Any]
        ]
        let rawAdapterWatts = adapterDicts.compactMap { intValue($0?["Watts"]) }.first { $0 > 0 }
        let adapterWatts: Int? = rawAdapterWatts ?? {
            for dict in adapterDicts {
                if let v = intValue(dict?["AdapterVoltage"]), v > 0,
                   let c = intValue(dict?["Current"]), c > 0 {
                    let w = Int((Double(v) * Double(c) / 1_000_000.0).rounded())
                    if w > 0 { return w }
                }
            }
            if externalConnected,
               let pd = smartBatteryProps["PowerDistribution"] as? [String: Any],
               let ipdMw = intValue(pd["IPDInputPower"]), ipdMw > 0 {
                let w = Int((Double(ipdMw) / 1000.0).rounded())
                if w > 0 { return w }
            }
            return nil
        }()
        let batteryInstalled = boolValue(smartBatteryProps["BatteryInstalled"]) ?? true
        let computedPowerMw: Int?
        if let batteryPowerMw, batteryPowerMw != 0 {
            computedPowerMw = batteryPowerMw
        } else if let v = voltageMv, let a = amperageMa {
            computedPowerMw = Int((Double(v) * Double(a) / 1000.0).rounded())
        } else {
            computedPowerMw = nil
        }

        return BatteryInfo(
            percentage: percentage,
            isCharging: isCharging,
            isPluggedIn: externalConnected,
            isFullyCharged: isFullyCharged,
            timeRemainingMinutes: timeRemainingMinutes,
            cycleCount: cycleCount,
            ratedCycleCount: designCycleCount,
            designCapacityMah: designCapRaw,
            maxCapacityMah: maxCapRaw,
            temperatureCelsius: temperatureCelsius,
            voltageMv: voltageMv,
            amperageMa: amperageMa,
            batteryPowerMw: computedPowerMw,
            adapterWatts: adapterWatts,
            hasBattery: batteryInstalled,
            lastUpdated: now
        )
    }

    /// Converts AppleSmartBattery `Temperature` (centi-Kelvin > 10,000; centi-Celsius 500...9,999; deci-Celsius 150...499) to Celsius.
    static func parseTemperatureCelsius(_ value: Any?) -> Double? {
        guard let raw = intValue(value), raw > 0 else { return nil }
        let celsius: Double
        if raw > 10_000 {
            celsius = (Double(raw) / 100.0) - 273.15
        } else if raw >= 500 {
            celsius = Double(raw) / 100.0
        } else if raw >= 150 {
            celsius = Double(raw) / 10.0
        } else {
            celsius = Double(raw)
        }
        guard celsius > -20 && celsius < 120 else { return nil }
        return (celsius * 10.0).rounded() / 10.0
    }

    private static func firstValidMinutes(forKeys keys: [String], in dictionaries: [[String: Any]?]) -> Int? {
        for key in keys {
            for dict in dictionaries {
                if let val = intValue(dict?[key]), val > 0, val < 65_535 {
                    return val
                }
            }
        }
        return nil
    }

    private static func firstInt(forKeys keys: [String], in dictionaries: [[String: Any]?]) -> Int? {
        for key in keys {
            for dict in dictionaries {
                if let val = intValue(dict?[key]) { return val }
            }
        }
        return nil
    }

    private static func firstValue(forKeys keys: [String], in dictionaries: [[String: Any]?]) -> Any? {
        for key in keys {
            for dict in dictionaries {
                if let val = dict?[key] { return val }
            }
        }
        return nil
    }

    private static func validRawCapacityFallback(_ num: Int?) -> Int? {
        guard let num, num > 200 else { return nil }
        return num
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let intVal = value as? Int { return intVal }
        if let num = value as? NSNumber { return Int(truncatingIfNeeded: num.int64Value) }
        return nil
    }

    private static func boolValue(_ value: Any?) -> Bool? {
        if let boolVal = value as? Bool { return boolVal }
        if let num = value as? NSNumber { return num.boolValue }
        return nil
    }
}

// MARK: - Bluetooth Devices

enum DeviceCategory: String, Codable, CaseIterable, Sendable {
    case earbuds
    case headphones
    case mouse
    case keyboard
    case trackpad
    case phone
    case tablet
    case gamepad
    case other

    var systemImageName: String {
        switch self {
        case .earbuds: return "airpodspro"
        case .headphones: return "headphones"
        case .mouse: return "computermouse.fill"
        case .keyboard: return "keyboard.fill"
        case .trackpad: return "rectangle.and.hand.point.up.left.filled"
        case .phone: return "iphone"
        case .tablet: return "ipad"
        case .gamepad: return "gamecontroller.fill"
        case .other: return "wave.3.right"
        }
    }

    static func infer(fromMinorType minorType: String?, name: String) -> DeviceCategory {
        let lowerMinor = (minorType ?? "").lowercased()
        let lowerName = name.lowercased()

        if lowerName.contains("airpods") || lowerName.contains("buds") || lowerName.contains("beats") {
            return .earbuds
        }
        if lowerMinor.contains("headphone") || lowerMinor.contains("headset") || lowerName.contains("headphone") {
            return .headphones
        }
        if lowerMinor.contains("mouse") || lowerName.contains("mouse") {
            return .mouse
        }
        if lowerMinor.contains("keyboard") || lowerName.contains("keyboard") {
            return .keyboard
        }
        if lowerMinor.contains("trackpad") || lowerName.contains("trackpad") {
            return .trackpad
        }
        if lowerMinor.contains("phone") || lowerName.contains("iphone") {
            return .phone
        }
        if lowerName.contains("ipad") {
            return .tablet
        }
        if lowerMinor.contains("gamepad") || lowerMinor.contains("joystick") || lowerName.contains("controller") || lowerName.contains("dualsense") || lowerName.contains("xbox") {
            return .gamepad
        }
        return .other
    }
}

struct BluetoothDeviceBattery: Identifiable, Equatable, Codable, Sendable {
    let id: String
    var name: String
    var category: DeviceCategory
    var batteryPercentage: Int?
    var leftBattery: Int?
    var rightBattery: Int?
    var caseBattery: Int?
    var productID: String?
    var isApproximate: Bool
    var isConnected: Bool
    var lastUpdated: Date

    var displayPercentage: Int? {
        if let batteryPercentage { return batteryPercentage }
        let buds = [leftBattery, rightBattery].compactMap { $0 }
        return buds.min()
    }

    var formattedPercentage: String {
        guard let pct = displayPercentage else { return "--" }
        return isApproximate ? "~\(pct)%" : "\(pct)%"
    }

    var hasAnyBattery: Bool {
        batteryPercentage != nil || leftBattery != nil || rightBattery != nil || caseBattery != nil
    }

    var subBatterySummary: String? {
        var parts: [String] = []
        if let leftBattery { parts.append("L \(leftBattery)%") }
        if let rightBattery { parts.append("R \(rightBattery)%") }
        if let caseBattery { parts.append(L("Hộp \(caseBattery)%", "Case \(caseBattery)%")) }
        return parts.isEmpty ? nil : parts.joined(separator: " • ")
    }

    var resolvedSymbol: String {
        if let pid = productID, let exact = Self.symbol(forProductID: pid) {
            return exact
        }
        if category == .earbuds || category == .headphones {
            return Self.symbol(forName: name)
        }
        return category.systemImageName
    }

    static let productSymbols: [String: [String]] = [
        "0x2002": ["airpods"], "0x200f": ["airpods"],
        "0x2013": ["airpods.gen3", "airpods"],
        "0x2019": ["airpods.gen4", "airpods.gen3", "airpods"], "0x201b": ["airpods.gen4", "airpods.gen3", "airpods"],
        "0x200e": ["airpodspro", "airpods.pro"], "0x2014": ["airpodspro", "airpods.pro"], "0x2024": ["airpodspro", "airpods.pro"],
        "0x200a": ["airpodsmax", "airpods.max"], "0x201f": ["airpodsmax", "airpods.max"], "0x202d": ["airpodsmax", "airpods.max"],
        "0x200b": ["beats.powerbeatspro", "beats.earphones"], "0x2003": ["beats.earphones"], "0x200d": ["beats.earphones"],
        "0x2005": ["beats.earphones"], "0x2010": ["beats.earphones"],
        "0x2006": ["beats.headphones"], "0x2009": ["beats.headphones"], "0x200c": ["beats.headphones"],
        "0x2017": ["beats.headphones"], "0x2025": ["beats.headphones"],
        "0x2011": ["beats.studiobuds", "beats.earphones"], "0x2016": ["beats.studiobuds", "beats.earphones"],
        "0x2012": ["beats.fitpro", "beats.earphones"], "0x2026": ["beats.solobuds", "beats.earphones"],
        "0x201a": ["beats.pill", "hifispeaker"], "0x2600": ["beats.pill", "hifispeaker"]
    ]

    private static let symbolCacheLock = NSLock()
    private static var resolvedSymbolCache: [String: Bool] = [:]

    private static func isSymbolAvailable(_ name: String) -> Bool {
        symbolCacheLock.lock()
        if let cached = resolvedSymbolCache[name] {
            symbolCacheLock.unlock()
            return cached
        }
        symbolCacheLock.unlock()
        let ok = NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
        symbolCacheLock.lock()
        resolvedSymbolCache[name] = ok
        symbolCacheLock.unlock()
        return ok
    }

    static func symbol(forProductID pid: String) -> String? {
        guard let list = productSymbols[pid.lowercased()] else { return nil }
        return list.first { isSymbolAvailable($0) }
    }

    static func symbol(forName name: String) -> String {
        let n = name.lowercased()
        var candidates: [String] = []
        if n.contains("airpods max") { candidates.append("airpodsmax") }
        else if n.contains("airpods pro") { candidates.append("airpodspro") }
        else if n.contains("airpods") { candidates.append(contentsOf: ["airpods.gen3", "airpods"]) }
        else if n.contains("beats") || n.contains("powerbeats") { candidates.append("beats.headphones") }
        candidates.append("headphones")
        return candidates.first { isSymbolAvailable($0) } ?? "headphones"
    }
}

struct DeviceUserPreference: Codable, Equatable, Sendable {
    var deviceID: String
    var lowBatteryAlertEnabled: Bool = true
    var lowBatteryThreshold: Int? = nil
    var isHidden: Bool = false
    var isPinnedToMenuBar: Bool = false
    var pinOrder: Int = 0

    enum CodingKeys: String, CodingKey {
        case deviceID, lowBatteryAlertEnabled, lowBatteryThreshold, isHidden, isPinnedToMenuBar, pinOrder
    }

    init(
        deviceID: String,
        lowBatteryAlertEnabled: Bool = true,
        lowBatteryThreshold: Int? = nil,
        isHidden: Bool = false,
        isPinnedToMenuBar: Bool = false,
        pinOrder: Int = 0
    ) {
        self.deviceID = deviceID
        self.lowBatteryAlertEnabled = lowBatteryAlertEnabled
        self.lowBatteryThreshold = lowBatteryThreshold
        self.isHidden = isHidden
        self.isPinnedToMenuBar = isPinnedToMenuBar
        self.pinOrder = pinOrder
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        deviceID = try c.decode(String.self, forKey: .deviceID)
        lowBatteryAlertEnabled = try c.decodeIfPresent(Bool.self, forKey: .lowBatteryAlertEnabled) ?? true
        lowBatteryThreshold = try c.decodeIfPresent(Int.self, forKey: .lowBatteryThreshold)
        isHidden = try c.decodeIfPresent(Bool.self, forKey: .isHidden) ?? false
        isPinnedToMenuBar = try c.decodeIfPresent(Bool.self, forKey: .isPinnedToMenuBar) ?? false
        pinOrder = try c.decodeIfPresent(Int.self, forKey: .pinOrder) ?? 0
    }
}

struct AppEnergyUsage: Identifiable, Equatable, Sendable {
    let id: String
    let pid: pid_t
    let name: String
    let bundleIdentifier: String?
    /// Công suất trung bình (W) trong cửa sổ đo, gồm cả các tiến trình con / tiến trình làm hộ của app.
    let averageWatts: Double

    /// 0.9995 W trở lên làm tròn thành "1.0 W", tránh hiện "1000 mW".
    var wattsText: String {
        averageWatts >= 0.9995 ? String(format: "%.1f W", averageWatts) : String(format: "%.0f mW", averageWatts * 1000)
    }
}

/// Danh sách app tiêu tốn năng lượng, đo bằng điện năng thật trong cửa sổ tối đa 60 phút.
struct EnergyConsumersReport: Equatable, Sendable {
    var apps: [AppEnergyUsage] = []
    /// Độ dài thật của cửa sổ đo (giây); 0 khi chưa có lần chụp nào để so.
    var windowSeconds: TimeInterval = 0
    /// false khi macOS không báo điện năng theo tiến trình (ví dụ Mac Intel).
    var isMeasurable = true

    /// Cửa sổ dưới 2 phút (vừa mở app) thì số liệu còn non.
    var isCollecting: Bool { windowSeconds < 120 }
    var windowMinutes: Int { max(1, Int((windowSeconds / 60).rounded())) }

    var caption: String {
        isCollecting ? L("Đang thu thập số liệu…", "Collecting data…")
            : L("Trung bình \(windowMinutes) phút qua", "Average over the last \(windowMinutes) min")
    }

    var emptyText: String {
        if !isMeasurable { return L("Máy Mac này không báo điện năng theo từng app.", "This Mac does not report energy per app.") }
        if isCollecting { return L("Đang thu thập số liệu…", "Collecting data…") }
        return L("Không có app tiêu tốn nhiều năng lượng.", "No apps using significant energy.")
    }
}

// MARK: - Charge Limit & Override

struct ChargeLimitStatus: Equatable, Sendable {
    var isSupported: Bool
    var isEnabled: Bool
    var limitPercentage: Int
    var availableLimits: [Int]
    var lastError: String?
    /// macOS đang sạc đầy để hiệu chỉnh bộ đo pin, nên tạm bỏ qua giới hạn (chỉ có nghĩa khi `isEnabled`).
    var isCalibrating: Bool = false

    static let unsupported = ChargeLimitStatus(
        isSupported: false,
        isEnabled: false,
        limitPercentage: 100,
        availableLimits: [80, 85, 90, 95, 100],
        lastError: nil
    )
}

enum ChargeLimitOverrideEndCondition: String, Codable, CaseIterable, Identifiable, Sendable {
    case onUnplug
    case onFirstFullCharge

    var id: String { rawValue }

    var title: String {
        switch self {
        case .onUnplug: return L("Khi rút sạc", "When charger unplugged")
        case .onFirstFullCharge: return L("Sau khi sạc đầy 100%", "After reaching 100%")
        }
    }
}

struct TemporaryChargeOverrideState: Codable, Equatable, Sendable {
    var isActive: Bool
    var previousLimitEnabled: Bool
    var previousLimitPercentage: Int
    var startedAt: Date
    var endCondition: ChargeLimitOverrideEndCondition
}

enum ChargeLimitHelpers {
    static let defaultLimits: [Int] = [80, 85, 90, 95, 100]

    static func snapToSupportedLimit(_ value: Int, availableLimits: [Int] = defaultLimits) -> Int {
        let sorted = availableLimits.isEmpty ? defaultLimits : availableLimits.sorted()
        return sorted.min(by: { abs($0 - value) < abs($1 - value) }) ?? 80
    }
}

// MARK: - Battery History & Analytics

enum HistoryTimeframe: String, CaseIterable, Identifiable, Sendable {
    case sixHours = "6h"
    case twentyFourHours = "24h"
    case sevenDays = "7d"
    case fourteenDays = "14d"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sixHours: return L("6 giờ", "6 Hours")
        case .twentyFourHours: return L("24 giờ", "24 Hours")
        case .sevenDays: return L("7 ngày", "7 Days")
        case .fourteenDays: return L("14 ngày", "14 Days")
        }
    }

    var shortTitle: String {
        switch self {
        case .sixHours: return L("6 giờ", "6h")
        case .twentyFourHours: return L("24 giờ", "24h")
        case .sevenDays: return L("7 ngày", "7d")
        case .fourteenDays: return L("14 ngày", "14d")
        }
    }

    var duration: TimeInterval {
        switch self {
        case .sixHours: return 6 * 3600
        case .twentyFourHours: return 24 * 3600
        case .sevenDays: return 7 * 86_400
        case .fourteenDays: return 14 * 86_400
        }
    }
}

struct BatteryHistorySample: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let timestamp: Date
    let percentage: Int
    let isCharging: Bool
    let isPluggedIn: Bool
    let powerWatts: Double?
    let temperatureCelsius: Double?

    init(
        id: UUID = UUID(),
        timestamp: Date,
        percentage: Int,
        isCharging: Bool,
        isPluggedIn: Bool,
        powerWatts: Double? = nil,
        temperatureCelsius: Double? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.percentage = percentage
        self.isCharging = isCharging
        self.isPluggedIn = isPluggedIn
        self.powerWatts = powerWatts
        self.temperatureCelsius = temperatureCelsius
    }
}

struct DailyBatteryUsage: Identifiable, Equatable, Sendable {
    var id: Date { date }
    let date: Date
    let chargingMinutes: Double
    let batteryMinutes: Double

    private static let dayFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "dd/MM"
        return fmt
    }()

    var formattedDate: String {
        Self.dayFormatter.string(from: date)
    }
}

enum BatteryHistoryAnalytics {
    static let maxRetainedDays: TimeInterval = 14 * 86_400
    static let maxSampleGapSeconds: TimeInterval = 15 * 60

    static func filter(samples: [BatteryHistorySample], timeframe: HistoryTimeframe, now: Date = Date()) -> [BatteryHistorySample] {
        let cutoff = now.addingTimeInterval(-timeframe.duration)
        return samples.filter { $0.timestamp >= cutoff }.sorted { $0.timestamp < $1.timestamp }
    }

    static func dailyBreakdown(from samples: [BatteryHistorySample], days: Int = 7, calendar: Calendar = .current) -> [DailyBatteryUsage] {
        let sorted = samples.sorted { $0.timestamp < $1.timestamp }
        var dayBuckets: [Date: (chargingSec: TimeInterval, batterySec: TimeInterval)] = [:]

        for i in 0..<sorted.count {
            let cur = sorted[i]
            let day = calendar.startOfDay(for: cur.timestamp)
            var bucket = dayBuckets[day] ?? (0, 0)
            if i + 1 < sorted.count {
                let next = sorted[i + 1]
                let dt = next.timestamp.timeIntervalSince(cur.timestamp)
                if dt > 0 && dt <= maxSampleGapSeconds {
                    if cur.isPluggedIn { bucket.chargingSec += dt }
                    else { bucket.batterySec += dt }
                }
            }
            dayBuckets[day] = bucket
        }

        let today = calendar.startOfDay(for: Date())
        return (0..<days).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let bucket = dayBuckets[day]
            return DailyBatteryUsage(
                date: day,
                chargingMinutes: (bucket?.chargingSec ?? 0) / 60.0,
                batteryMinutes: (bucket?.batterySec ?? 0) / 60.0
            )
        }
    }

    static func prune(_ samples: [BatteryHistorySample], now: Date = Date()) -> [BatteryHistorySample] {
        let cutoff = now.addingTimeInterval(-maxRetainedDays)
        return samples.filter { $0.timestamp >= cutoff }.sorted { $0.timestamp < $1.timestamp }
    }
}

// MARK: - Alerts

enum AlertKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case lowBattery
    case chargedBattery

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lowBattery: return L("Pin yếu", "Low Battery")
        case .chargedBattery: return L("Đã đạt mức sạc", "Charged Target")
        }
    }
}

enum AlertSoundOption: String, Codable, CaseIterable, Identifiable, Sendable {
    case none
    case lowBatteryPulse
    case criticalTripleBeep
    case chargedChime
    case powerConnect
    case powerDisconnect
    case radarPulse
    case softBell
    case hero
    case glass
    case ping
    case basso
    case funk
    case submarine

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return L("Không âm thanh", "None")
        case .lowBatteryPulse: return L("Nhịp pin yếu", "Low Battery Pulse")
        case .criticalTripleBeep: return L("Báo động khẩn (3 nhịp)", "Critical Triple Beep")
        case .chargedChime: return L("Chuông báo sạc đầy", "Charged Chime")
        case .powerConnect: return L("Cắm sạc", "Power Connect")
        case .powerDisconnect: return L("Rút sạc", "Power Disconnect")
        case .radarPulse: return "Radar Pulse"
        case .softBell: return L("Chuông nhẹ", "Soft Bell")
        case .hero: return "Hero"
        case .glass: return "Glass"
        case .ping: return "Ping"
        case .basso: return "Basso"
        case .funk: return "Funk"
        case .submarine: return "Submarine"
        }
    }

    var systemSoundName: String? {
        switch self {
        case .hero: return "Hero"
        case .glass: return "Glass"
        case .ping: return "Ping"
        case .basso: return "Basso"
        case .funk: return "Funk"
        case .submarine: return "Submarine"
        default: return nil
        }
    }

    var isSynthesized: Bool {
        switch self {
        case .lowBatteryPulse, .criticalTripleBeep, .chargedChime, .powerConnect, .powerDisconnect, .radarPulse, .softBell:
            return true
        default:
            return false
        }
    }
}

enum AlertColorPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case red
    case orange
    case yellow
    case green
    case teal
    case blue
    case purple

    var id: String { rawValue }

    var hex: String {
        switch self {
        case .red: return "#FF453A"
        case .orange: return "#FF9F0A"
        case .yellow: return "#FFD60A"
        case .green: return "#30D158"
        case .teal: return "#64D2FF"
        case .blue: return "#0A84FF"
        case .purple: return "#BF5AF2"
        }
    }

    var color: Color { Color(hex: hex) }

    var title: String {
        switch self {
        case .red: return L("Đỏ", "Red")
        case .orange: return L("Cam", "Orange")
        case .yellow: return L("Vàng", "Yellow")
        case .green: return L("Xanh lá", "Green")
        case .teal: return L("Xanh ngọc", "Teal")
        case .blue: return L("Xanh dương", "Blue")
        case .purple: return L("Tím", "Purple")
        }
    }
}

struct AlertRule: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var name: String
    var kind: AlertKind
    var threshold: Int
    var isEnabled: Bool
    var showNotchAlert: Bool
    var showScreenGlow: Bool
    var isPersistent: Bool
    var sound: AlertSoundOption
    var colorPreset: AlertColorPreset

    static let defaultRules: [AlertRule] = [
        AlertRule(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111101") ?? UUID(),
            name: L("Pin yếu 20%", "Low Battery 20%"),
            kind: .lowBattery,
            threshold: 20,
            isEnabled: true,
            showNotchAlert: true,
            showScreenGlow: true,
            isPersistent: false,
            sound: .lowBatteryPulse,
            colorPreset: .orange
        ),
        AlertRule(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111102") ?? UUID(),
            name: L("Pin khẩn cấp 10%", "Critical Battery 10%"),
            kind: .lowBattery,
            threshold: 10,
            isEnabled: true,
            showNotchAlert: true,
            showScreenGlow: true,
            isPersistent: true,
            sound: .criticalTripleBeep,
            colorPreset: .red
        ),
        AlertRule(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111103") ?? UUID(),
            name: L("Đã sạc 80%", "Charged 80%"),
            kind: .chargedBattery,
            threshold: 80,
            isEnabled: true,
            showNotchAlert: true,
            showScreenGlow: false,
            isPersistent: false,
            sound: .softBell,
            colorPreset: .teal
        ),
        AlertRule(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111104") ?? UUID(),
            name: L("Sạc đầy 100%", "Full Charge 100%"),
            kind: .chargedBattery,
            threshold: 100,
            isEnabled: true,
            showNotchAlert: true,
            showScreenGlow: true,
            isPersistent: false,
            sound: .chargedChime,
            colorPreset: .green
        )
    ]
}

struct PowerSourceAlertConfig: Codable, Equatable, Sendable {
    var isEnabled: Bool
    var showNotchAlert: Bool
    var sound: AlertSoundOption
    var colorPreset: AlertColorPreset

    static let defaultPluggedIn = PowerSourceAlertConfig(
        isEnabled: true,
        showNotchAlert: true,
        sound: .powerConnect,
        colorPreset: .green
    )

    static let defaultUnplugged = PowerSourceAlertConfig(
        isEnabled: true,
        showNotchAlert: true,
        sound: .powerDisconnect,
        colorPreset: .orange
    )
}

struct ActiveAlertPresentation: Identifiable, Equatable, Sendable {
    let id: UUID
    let title: String
    let message: String
    let percentage: Int?
    let systemImage: String
    let accentHex: String
    let isPersistent: Bool
    let showBorderGlow: Bool
}

extension Color {
    /// Mã "#RRGGBB" đọc bằng `ClipParse.color`; mã sai thì ra xanh hệ thống #0A84FF.
    init(hex: String) {
        self.init(nsColor: ClipParse.color(hex) ?? NSColor(srgbRed: 10 / 255, green: 132 / 255, blue: 1, alpha: 1))
    }
}

// MARK: - Menu Bar Battery Display Options

enum MenuBarIconStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case batteryIndicator
    case minimal
    case boltLogo

    var id: String { rawValue }

    var title: String {
        switch self {
        case .batteryIndicator: return L("Biểu tượng Pin", "Battery Indicator")
        case .minimal: return L("Tối giản", "Minimal")
        case .boltLogo: return L("Biểu tượng Sét", "Bolt Icon")
        }
    }

    var subtitle: String {
        switch self {
        case .batteryIndicator: return L("Biểu tượng pin có viền rõ nét kèm số % nằm bên trong", "Crisp outlined battery icon with percentage inside")
        case .minimal: return L("Kiểu viên pin nhỏ gọn kèm số % bên trong như iPhone", "Compact iPhone-style battery pill with inner %")
        case .boltLogo: return L("Biểu tượng tia sét gọn nhẹ kèm trạng thái sạc", "Compact bolt icon indicator")
        }
    }
}

enum MenuBarDisplayMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case iconAndPercentage
    case percentage
    case timeRemaining
    case iconOnly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .iconAndPercentage: return L("Icon & Phần trăm", "Icon & Percentage")
        case .percentage: return L("Chỉ phần trăm", "Percentage")
        case .timeRemaining: return L("Thời gian còn lại", "Time Remaining")
        case .iconOnly: return L("Chỉ icon", "Icon Only")
        }
    }
}

enum MenuBarColorMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto
    case monochrome
    case white
    case black

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return L("Tự động", "Auto")
        case .monochrome: return L("Đơn sắc", "Monochrome")
        case .white: return L("Trắng", "White")
        case .black: return L("Đen", "Black")
        }
    }
}

enum MenuBarSize: String, Codable, CaseIterable, Identifiable, Sendable {
    case `default`
    case large

    var id: String { rawValue }

    var title: String {
        switch self {
        case .default: return L("Mặc định", "Default")
        case .large: return L("Lớn", "Large")
        }
    }
}

// MARK: - Power Settings

enum AppAppearanceOption: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return L("Tự động", "Auto")
        case .light: return L("Sáng", "Light")
        case .dark: return L("Tối", "Dark")
        }
    }
}

enum AppLanguageChoice: String, Codable, CaseIterable, Identifiable, Sendable {
    case system
    case vietnamese = "vi"
    case english = "en"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return L("Theo macOS", "System Default")
        case .vietnamese: return "Tiếng Việt"
        case .english: return "English"
        }
    }
}

enum ScreenEdgeGlowIntensity: String, Codable, CaseIterable, Identifiable, Sendable {
    case subtle
    case normal
    case vivid

    var id: String { rawValue }

    var title: String {
        switch self {
        case .subtle: return L("Nhẹ", "Subtle")
        case .normal: return L("Vừa", "Normal")
        case .vivid: return L("Rõ", "Vivid")
        }
    }

    var opacity: Double {
        switch self {
        case .subtle: return 0.45
        case .normal: return 0.72
        case .vivid: return 0.95
        }
    }

    var lineWidth: CGFloat {
        switch self {
        case .subtle: return 6
        case .normal: return 10
        case .vivid: return 14
        }
    }
}

enum KeepAwakeDuration: Codable, Equatable, Hashable, Sendable {
    case indefinite
    case minutes(Int)

    var title: String {
        switch self {
        case .indefinite: return L("Vô thời hạn ∞", "Indefinitely ∞")
        case .minutes(let m):
            if m >= 60 {
                let h = m / 60
                let rem = m % 60
                return rem == 0 ? L("\(h) giờ", "\(h)h") : L("\(h)g \(rem)p", "\(h)h \(rem)m")
            }
            return L("\(m) phút", "\(m)m")
        }
    }

    var shortBadge: String {
        switch self {
        case .indefinite: return "∞"
        case .minutes(let m):
            if m >= 60 {
                let h = m / 60
                let rem = m % 60
                return rem == 0 ? "\(h)h" : "\(h)h\(rem)m"
            }
            return "\(m)m"
        }
    }

    var totalSeconds: TimeInterval? {
        switch self {
        case .indefinite: return nil
        case .minutes(let m): return TimeInterval(m * 60)
        }
    }
}

@MainActor
final class PowerSettings: ObservableObject {
    static let shared = PowerSettings()
    private let defaults = UserDefaults.standard
    private var isBootstrapping = true

    @Published var appearanceOption: AppAppearanceOption { didSet { save("pm.appearance", appearanceOption.rawValue) } }
    @Published var useFahrenheit: Bool { didSet { save("pm.useFahrenheit", useFahrenheit) } }
    @Published var dismissMacOSBatteryNotifications: Bool { didSet { save("pm.dismissMacOSBattery", dismissMacOSBatteryNotifications) } }

    @Published var chargeLimitEnabled: Bool { didSet { save("pm.chargeLimitEnabled", chargeLimitEnabled) } }
    @Published var chargeLimitPercentage: Int { didSet { save("pm.chargeLimitPercentage", chargeLimitPercentage) } }
    @Published var chargeLimitOverrideEndCondition: ChargeLimitOverrideEndCondition { didSet { save("pm.overrideEndCondition", chargeLimitOverrideEndCondition.rawValue) } }
    @Published var restoreBrightnessOnLowPowerDisable: Bool { didSet { save("pm.restoreBrightnessLPM", restoreBrightnessOnLowPowerDisable) } }

    @Published var alertsEnabled: Bool { didSet { save("pm.alertsEnabled", alertsEnabled) } }
    @Published var screenEdgeGlowIntensity: ScreenEdgeGlowIntensity { didSet { save("pm.glowIntensity", screenEdgeGlowIntensity.rawValue) } }
    @Published var showBluetoothAlertNotifications: Bool { didSet { save("pm.showBTAlerts", showBluetoothAlertNotifications) } }
    @Published var alertRules: [AlertRule] { didSet { saveCodable("pm.alertRules", alertRules) } }
    @Published var pluggedInAlertConfig: PowerSourceAlertConfig { didSet { saveCodable("pm.pluggedAlert", pluggedInAlertConfig) } }
    @Published var unpluggedAlertConfig: PowerSourceAlertConfig { didSet { saveCodable("pm.unpluggedAlert", unpluggedAlertConfig) } }
    @Published var bluetoothDevicePreferences: [String: DeviceUserPreference] { didSet { saveCodable("pm.btPrefs", bluetoothDevicePreferences) } }

    @Published var keepAwakeDurationMinutes: Int { didSet { save("pm.keepAwakeMinutes", keepAwakeDurationMinutes) } } // 0 = indefinite
    @Published var keepAwakeStopOnLowBattery: Bool { didSet { save("pm.keepAwakeStopLow", keepAwakeStopOnLowBattery) } }
    @Published var keepAwakeStopOnSleepOrShutdown: Bool { didSet { save("pm.keepAwakeStopSleep", keepAwakeStopOnSleepOrShutdown) } }
    @Published var keepAwakeAllowScreenSaver: Bool { didSet { save("pm.keepAwakeScreenSaver", keepAwakeAllowScreenSaver) } }

    @Published var showEnergyConsumers: Bool { didSet { save("pm.showEnergyConsumers", showEnergyConsumers) } }

    @Published var showMenuBarBattery: Bool { didSet { save("pm.showMenuBarBattery", showMenuBarBattery) } }
    @Published var menuBarIconStyle: MenuBarIconStyle { didSet { save("pm.mbStyle", menuBarIconStyle.rawValue) } }
    @Published var menuBarDisplayMode: MenuBarDisplayMode { didSet { save("pm.mbDisplay", menuBarDisplayMode.rawValue) } }
    @Published var menuBarColorMode: MenuBarColorMode { didSet { save("pm.mbColor", menuBarColorMode.rawValue) } }
    @Published var menuBarSize: MenuBarSize { didSet { save("pm.mbSize", menuBarSize.rawValue) } }
    @Published var statusColorsEnabled: Bool { didSet { save("pm.mbStatusColors", statusColorsEnabled) } }
    @Published var showBluetoothInPopover: Bool { didSet { save("pm.mbShowBT", showBluetoothInPopover) } }

    var keepAwakeDuration: KeepAwakeDuration {
        get { keepAwakeDurationMinutes <= 0 ? .indefinite : .minutes(keepAwakeDurationMinutes) }
        set {
            switch newValue {
            case .indefinite: keepAwakeDurationMinutes = 0
            case .minutes(let m): keepAwakeDurationMinutes = max(15, min(720, m))
            }
        }
    }

    init() {
        let d = UserDefaults.standard
        appearanceOption = AppAppearanceOption(rawValue: d.string(forKey: "pm.appearance") ?? "") ?? .auto
        useFahrenheit = d.object(forKey: "pm.useFahrenheit") as? Bool ?? false
        dismissMacOSBatteryNotifications = d.object(forKey: "pm.dismissMacOSBattery") as? Bool ?? false

        chargeLimitEnabled = d.object(forKey: "pm.chargeLimitEnabled") as? Bool ?? false
        chargeLimitPercentage = d.object(forKey: "pm.chargeLimitPercentage") as? Int ?? 80
        chargeLimitOverrideEndCondition = ChargeLimitOverrideEndCondition(rawValue: d.string(forKey: "pm.overrideEndCondition") ?? "") ?? .onUnplug
        restoreBrightnessOnLowPowerDisable = d.object(forKey: "pm.restoreBrightnessLPM") as? Bool ?? true

        alertsEnabled = d.object(forKey: "pm.alertsEnabled") as? Bool ?? true
        screenEdgeGlowIntensity = ScreenEdgeGlowIntensity(rawValue: d.string(forKey: "pm.glowIntensity") ?? "") ?? .normal
        showBluetoothAlertNotifications = d.object(forKey: "pm.showBTAlerts") as? Bool ?? true

        if let data = d.data(forKey: "pm.alertRules"), let decoded = try? JSONDecoder().decode([AlertRule].self, from: data), !decoded.isEmpty {
            alertRules = decoded
        } else {
            alertRules = AlertRule.defaultRules
        }
        if let data = d.data(forKey: "pm.pluggedAlert"), let decoded = try? JSONDecoder().decode(PowerSourceAlertConfig.self, from: data) {
            pluggedInAlertConfig = decoded
        } else {
            pluggedInAlertConfig = .defaultPluggedIn
        }
        if let data = d.data(forKey: "pm.unpluggedAlert"), let decoded = try? JSONDecoder().decode(PowerSourceAlertConfig.self, from: data) {
            unpluggedAlertConfig = decoded
        } else {
            unpluggedAlertConfig = .defaultUnplugged
        }
        if let data = d.data(forKey: "pm.btPrefs"), let decoded = try? JSONDecoder().decode([String: DeviceUserPreference].self, from: data) {
            bluetoothDevicePreferences = decoded
        } else {
            bluetoothDevicePreferences = [:]
        }

        keepAwakeDurationMinutes = d.object(forKey: "pm.keepAwakeMinutes") as? Int ?? 60
        keepAwakeStopOnLowBattery = d.object(forKey: "pm.keepAwakeStopLow") as? Bool ?? true
        keepAwakeStopOnSleepOrShutdown = d.object(forKey: "pm.keepAwakeStopSleep") as? Bool ?? true
        keepAwakeAllowScreenSaver = d.object(forKey: "pm.keepAwakeScreenSaver") as? Bool ?? true
        showEnergyConsumers = d.object(forKey: "pm.showEnergyConsumers") as? Bool ?? true

        showMenuBarBattery = d.object(forKey: "pm.showMenuBarBattery") as? Bool ?? true
        menuBarIconStyle = MenuBarIconStyle(rawValue: d.string(forKey: "pm.mbStyle") ?? "") ?? .batteryIndicator
        menuBarDisplayMode = MenuBarDisplayMode(rawValue: d.string(forKey: "pm.mbDisplay") ?? "") ?? .iconAndPercentage
        menuBarColorMode = MenuBarColorMode(rawValue: d.string(forKey: "pm.mbColor") ?? "") ?? .auto
        menuBarSize = MenuBarSize(rawValue: d.string(forKey: "pm.mbSize") ?? "") ?? .default
        statusColorsEnabled = d.object(forKey: "pm.mbStatusColors") as? Bool ?? true
        showBluetoothInPopover = d.object(forKey: "pm.mbShowBT") as? Bool ?? true

        isBootstrapping = false
    }

    func preference(for deviceID: String) -> DeviceUserPreference {
        bluetoothDevicePreferences[deviceID] ?? DeviceUserPreference(deviceID: deviceID)
    }

    func updatePreference(_ pref: DeviceUserPreference) {
        bluetoothDevicePreferences[pref.deviceID] = pref
    }

    func togglePinDevice(_ deviceID: String) {
        var pref = preference(for: deviceID)
        pref.isPinnedToMenuBar.toggle()
        if pref.isPinnedToMenuBar {
            let maxOrder = bluetoothDevicePreferences.values.filter(\.isPinnedToMenuBar).map(\.pinOrder).max() ?? -1
            pref.pinOrder = maxOrder + 1
        }
        bluetoothDevicePreferences[deviceID] = pref
    }

    func movePinnedDevice(id: String, direction: Int, allDevices: [BluetoothDeviceBattery]) {
        let pinned = orderedPinnedDevices(from: allDevices)
        guard let index = pinned.firstIndex(where: { $0.id == id }) else { return }
        let targetIndex = index + direction
        guard pinned.indices.contains(targetIndex) else { return }

        var reordered = pinned.map(\.id)
        reordered.swapAt(index, targetIndex)
        for (order, devID) in reordered.enumerated() {
            var pref = preference(for: devID)
            pref.pinOrder = order
            bluetoothDevicePreferences[devID] = pref
        }
    }

    func orderedPinnedDevices(from devices: [BluetoothDeviceBattery]) -> [BluetoothDeviceBattery] {
        devices
            .filter { preference(for: $0.id).isPinnedToMenuBar }
            .sorted { lhs, rhs in
                let lOrder = preference(for: lhs.id).pinOrder
                let rOrder = preference(for: rhs.id).pinOrder
                if lOrder != rOrder { return lOrder < rOrder }
                return lhs.name < rhs.name
            }
    }

    private func save(_ key: String, _ value: Any) {
        guard !isBootstrapping else { return }
        defaults.set(value, forKey: key)
    }

    private func saveCodable<T: Encodable>(_ key: String, _ value: T) {
        guard !isBootstrapping else { return }
        if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        }
    }
}
