// Super Notch — Cài đặt Cuộn mượt cho chuột rời (lưu trong UserDefaults) và bản chụp an toàn luồng cho engine.

import AppKit
import os

/// Bản chụp cài đặt mà luồng engine đọc (qua khoá, không đụng tới MainActor).
struct SmoothScrollConfig: Sendable, Equatable {
    var speed = 1.0
    var durationMs = 320.0
    var acceleration = 1.0
    var horizontalSpeed = 1.0
    var shiftHorizontal = true
    var optionPrecise = true
    var invertVertical = false
    var invertHorizontal = false
    var usePhases = false
    var hasExclusions = false

    static let defaults = SmoothScrollConfig()

    var stepPx: Double { SmoothScrollMath.pixelsPerNotch * speed }
    var duration: Double { durationMs / 1000 }
}

/// Trạng thái dùng chung giữa luồng chính (ghi) và luồng engine (đọc ở mỗi nấc con lăn).
struct SmoothScrollSharedState: Sendable {
    var config = SmoothScrollConfig()
    /// PID của các app đang chạy nằm trong danh sách bỏ qua (luồng chính cập nhật khi app mở / thoát).
    var excludedPIDs: Set<pid_t> = []
    /// App đang ở phía trước, dùng khi không tìm được cửa sổ dưới con trỏ.
    var frontmostPID: pid_t = 0
}

enum SmoothScrollShared {
    static let state = OSAllocatedUnfairLock(initialState: SmoothScrollSharedState())
}

@MainActor
final class SmoothScrollSettings: ObservableObject {
    static let shared = SmoothScrollSettings()

    static let speedRange: ClosedRange<Double> = 0.3...3.0
    static let durationRange: ClosedRange<Double> = 120...700
    static let accelerationRange: ClosedRange<Double> = 0...2
    static let horizontalSpeedRange: ClosedRange<Double> = 0.3...3.0

    private enum Key {
        static let enabled = "smoothScroll.enabled"
        static let speed = "smoothScroll.speed"
        static let durationMs = "smoothScroll.durationMs"
        static let acceleration = "smoothScroll.acceleration"
        static let horizontalSpeed = "smoothScroll.horizontalSpeed"
        static let shiftHorizontal = "smoothScroll.shiftHorizontal"
        static let optionPrecise = "smoothScroll.optionPrecise"
        static let invertVertical = "smoothScroll.invertVertical"
        static let invertHorizontal = "smoothScroll.invertHorizontal"
        static let usePhases = "smoothScroll.usePhases"
        static let excludedApps = "smoothScroll.excludedApps"
    }

    /// Mặc định TẮT: tính năng chặn và thay sự kiện con lăn nên chỉ chạy khi người dùng tự bật.
    @Published var enabled: Bool {
        didSet {
            guard enabled != oldValue else { return }
            store(enabled, Key.enabled)
            Diag.log(enabled ? "Cuộn mượt: bật" : "Cuộn mượt: tắt")
            SmoothScrollManager.shared.sync()
        }
    }
    @Published var speed: Double { didSet { store(speed, Key.speed) } }
    @Published var durationMs: Double { didSet { store(durationMs, Key.durationMs) } }
    @Published var acceleration: Double { didSet { store(acceleration, Key.acceleration) } }
    @Published var horizontalSpeed: Double { didSet { store(horizontalSpeed, Key.horizontalSpeed) } }
    @Published var shiftHorizontal: Bool { didSet { store(shiftHorizontal, Key.shiftHorizontal) } }
    @Published var optionPrecise: Bool { didSet { store(optionPrecise, Key.optionPrecise) } }
    @Published var invertVertical: Bool { didSet { store(invertVertical, Key.invertVertical) } }
    @Published var invertHorizontal: Bool { didSet { store(invertHorizontal, Key.invertHorizontal) } }
    @Published var usePhases: Bool { didSet { store(usePhases, Key.usePhases) } }
    @Published private(set) var excludedApps: [String] {
        didSet {
            store(excludedApps, Key.excludedApps)
            SmoothScrollManager.shared.refreshRunningApps()
        }
    }

    private init() {
        let d = UserDefaults.standard
        let def = SmoothScrollConfig.defaults
        func double(_ key: String, _ fallback: Double, _ range: ClosedRange<Double>) -> Double {
            let v = d.object(forKey: key) as? Double ?? fallback
            return v.isFinite ? min(max(v, range.lowerBound), range.upperBound) : fallback
        }
        enabled = d.object(forKey: Key.enabled) as? Bool ?? false
        speed = double(Key.speed, def.speed, Self.speedRange)
        durationMs = double(Key.durationMs, def.durationMs, Self.durationRange)
        acceleration = double(Key.acceleration, def.acceleration, Self.accelerationRange)
        horizontalSpeed = double(Key.horizontalSpeed, def.horizontalSpeed, Self.horizontalSpeedRange)
        shiftHorizontal = d.object(forKey: Key.shiftHorizontal) as? Bool ?? def.shiftHorizontal
        optionPrecise = d.object(forKey: Key.optionPrecise) as? Bool ?? def.optionPrecise
        invertVertical = d.object(forKey: Key.invertVertical) as? Bool ?? def.invertVertical
        invertHorizontal = d.object(forKey: Key.invertHorizontal) as? Bool ?? def.invertHorizontal
        usePhases = d.object(forKey: Key.usePhases) as? Bool ?? def.usePhases
        excludedApps = d.stringArray(forKey: Key.excludedApps) ?? []
        push()
    }

    var config: SmoothScrollConfig {
        SmoothScrollConfig(
            speed: speed,
            durationMs: durationMs,
            acceleration: acceleration,
            horizontalSpeed: horizontalSpeed,
            shiftHorizontal: shiftHorizontal,
            optionPrecise: optionPrecise,
            invertVertical: invertVertical,
            invertHorizontal: invertHorizontal,
            usePhases: usePhases,
            hasExclusions: !excludedApps.isEmpty
        )
    }

    /// Đẩy bản chụp mới cho luồng engine (có hiệu lực từ nấc con lăn kế tiếp).
    func push() {
        let snapshot = config
        SmoothScrollShared.state.withLock { $0.config = snapshot }
    }

    func addExcluded(_ bundleID: String) {
        guard !bundleID.isEmpty, !excludedApps.contains(bundleID) else { return }
        excludedApps.append(bundleID)
    }

    func removeExcluded(_ bundleID: String) {
        excludedApps.removeAll { $0 == bundleID }
    }

    /// Đưa các thông số cuộn về mặc định. Giữ nguyên công tắc bật / tắt và danh sách app bỏ qua.
    func restoreDefaults() {
        let def = SmoothScrollConfig.defaults
        speed = def.speed
        durationMs = def.durationMs
        acceleration = def.acceleration
        horizontalSpeed = def.horizontalSpeed
        shiftHorizontal = def.shiftHorizontal
        optionPrecise = def.optionPrecise
        invertVertical = def.invertVertical
        invertHorizontal = def.invertHorizontal
        usePhases = def.usePhases
    }

    var isDefaultTuning: Bool {
        var current = config
        current.hasExclusions = false
        return current == SmoothScrollConfig.defaults
    }

    private func store(_ value: Any, _ key: String) {
        UserDefaults.standard.set(value, forKey: key)
        push()
    }
}
