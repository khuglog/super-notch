// Super Notch — Toán học của Cuộn mượt cho chuột rời.
//
// File này chỉ dùng Foundation (không AppKit, không trạng thái chung) để kiểm thử độc lập được:
//   xcrun swiftc test.swift Sources/Mouse/SmoothScrollAnimator.swift
//
// Mô hình chuyển động:
// - Mỗi nấc con lăn cộng một quãng nguyên (px) vào "đích" của trục đó.
// - Vị trí đi từ điểm xuất phát tới đích theo đường cong ease-out hàm mũ ĐÃ CHUẨN HOÁ,
//   nên luôn tới đích đúng sau `duration` giây kể từ nấc cuối (không có đuôi kéo dài vô hạn).
// - Vị trí chỉ phụ thuộc thời gian thực (không đếm khung hình) nên 60 / 120 / 144 Hz cho cùng quỹ đạo.
// - Số px gửi đi mỗi khung = round(vị trí) − đã gửi, nên tổng số nguyên luôn bằng đúng tổng quãng yêu cầu.

import Foundation

/// Đường cong ease-out: p(u) = (1 − e^(−k·u)) / (1 − e^(−k)), u = t / duration.
/// k lớn thì đi nhanh lúc đầu rồi phanh dài; k → 0 thì thành tuyến tính. p(0) = 0, p(1) = 1, luôn tăng.
struct SmoothScrollCurve: Equatable, Sendable {
    var duration: Double
    var sharpness: Double = SmoothScrollCurve.defaultSharpness

    static let defaultSharpness = 3.5

    func progress(at elapsed: Double) -> Double {
        guard duration > 0, elapsed < duration else { return 1 }
        guard elapsed > 0 else { return 0 }
        let u = elapsed / duration
        guard sharpness > 1e-6 else { return u }
        return expm1(-sharpness * u) / expm1(-sharpness)
    }
}

/// Chuyển động trên một trục (dọc hoặc ngang). Mọi giá trị px là số nguyên tuyệt đối (cộng dồn từ lúc bắt đầu).
struct SmoothScrollAxis: Sendable {
    private(set) var target: Int = 0
    private(set) var emitted: Int = 0
    private var origin: Double = 0
    private var startTime: Double = 0
    private var curve = SmoothScrollCurve(duration: 0.3)

    var isIdle: Bool { emitted == target }
    /// Quãng còn phải gửi (có dấu).
    var remaining: Int { target - emitted }
    /// Thời điểm đường cong hiện tại chạm đích.
    var endTime: Double { startTime + curve.duration }

    /// Vị trí chính xác (số thực) tại thời điểm `t`.
    func position(at t: Double) -> Double {
        let p = curve.progress(at: t - startTime)
        if p >= 1 { return Double(target) }
        return origin + (Double(target) - origin) * p
    }

    /// Thêm một nấc (`px` khác 0) tại thời điểm `t`. Cùng chiều: nối tiếp từ vị trí hiện tại, đường cong chạy lại từ đầu.
    /// Ngược chiều: bỏ quãng còn lại rồi đi theo chiều mới. Trả về true nếu vừa đổi chiều.
    @discardableResult
    mutating func add(_ px: Int, at t: Double, curve newCurve: SmoothScrollCurve) -> Bool {
        guard px != 0 else { return false }
        var reversed = false
        if isIdle {
            origin = Double(emitted)
        } else if (remaining > 0) != (px > 0) {
            target = emitted
            origin = Double(emitted)
            reversed = true
        } else {
            origin = position(at: t)
        }
        target += px
        startTime = t
        curve = newCurve
        return reversed
    }

    /// Số px nguyên cần gửi ở khung hình tại thời điểm `t` (0 nếu chưa đủ 1 px). Không bao giờ vượt đích hay đi lùi.
    mutating func emit(at t: Double) -> Int {
        guard !isIdle else { return 0 }
        let rounded = Int(position(at: t).rounded())
        let next = target > emitted
            ? min(max(rounded, emitted), target)
            : max(min(rounded, emitted), target)
        let delta = next - emitted
        emitted = next
        return delta
    }

    /// Dừng ngay tại chỗ đã gửi (bấm chuột, đổi sang ⌘ / ⌃…).
    mutating func cancel() {
        target = emitted
        origin = Double(emitted)
    }
}

/// Gia tốc: các nấc tới dồn dập (cách nhau dưới `window`) được nhân quãng, càng nhanh nhân càng nhiều.
enum SmoothScrollAcceleration {
    /// Hai nấc cách nhau từ chừng này trở lên thì coi như cuộn chậm (không tăng tốc).
    static let window = 0.08
    /// Nhịp nhanh nhất thực tế của tay quay con lăn; từ đây trở xuống nhân tối đa.
    static let fastest = 0.012

    /// `interval`: thời gian từ nấc trước cùng chiều (nil = nấc đầu). `strength` 0…2 (0 = tắt).
    /// Kết quả 1 … (1 + 2·strength), tăng mượt theo bình phương để cuộn vừa phải gần như không đổi.
    static func multiplier(interval: Double?, strength: Double) -> Double {
        guard let interval, strength > 0, interval < window else { return 1 }
        let x = min(1, max(0, (window - interval) / (window - fastest)))
        return 1 + 2 * strength * x * x
    }
}

enum SmoothScrollMath {
    /// Một nấc ở tốc độ 1× đi chừng này px.
    static let pixelsPerNotch = 100.0
    /// Quy ước của CoreGraphics cho sự kiện cuộn theo px: 1 dòng = 10 px (FixedPtDelta = px / 10).
    static let pixelsPerLine = 10.0
    /// Cuộn chính xác (giữ ⌥): quãng nhỏ hơn, dừng nhanh hơn, không tăng tốc.
    static let preciseStepFactor = 0.3
    static let preciseDurationFactor = 0.6

    /// Quãng nguyên của một nấc (ít nhất 1 px nếu có cuộn).
    static func pixels(notches: Double, stepPx: Double, multiplier: Double) -> Int {
        let raw = notches * stepPx * multiplier
        let px = Int(raw.rounded())
        if px == 0 && raw != 0 { return raw > 0 ? 1 : -1 }
        return px
    }

    /// Đổi các trường của sự kiện con lăn gốc thành số nấc (±1, hoặc phân số với con lăn độ phân giải cao).
    /// Gia tốc riêng của macOS (nhiều dòng mỗi sự kiện) được bỏ qua vì Super Notch tự tính gia tốc.
    static func notches(lines: Int64, fixed: Double, point: Int64) -> Double {
        if lines != 0 { return lines > 0 ? 1 : -1 }
        if fixed != 0 { return max(-1, min(1, fixed)) }
        if point != 0 { return max(-1, min(1, Double(point) / pixelsPerLine)) }
        return 0
    }
}

/// Cộng dồn phần lẻ dòng để trường DeltaAxis (đơn vị dòng) cho app đời cũ cũng khớp tổng px.
struct SmoothScrollLineAccumulator: Sendable {
    private var remainder = 0.0

    mutating func lines(for px: Int) -> Int {
        remainder += Double(px) / SmoothScrollMath.pixelsPerLine
        let whole = remainder.rounded(.towardZero)
        remainder -= whole
        return Int(whole)
    }

    mutating func reset() { remainder = 0 }
}

/// Dữ liệu cho biểu đồ xem trước trong Cài đặt, tính bằng chính các struct ở trên.
enum SmoothScrollPreview {
    struct Series: Sendable {
        var points: [CGPoint]   // x = giây, y = px
        var total: Int
        var end: Double
    }

    /// Một nấc đơn lẻ.
    static func single(stepPx: Double, duration: Double, sharpness: Double = SmoothScrollCurve.defaultSharpness) -> Series {
        burst(stepPx: stepPx, duration: duration, acceleration: 0, notches: 1, interval: 0, sharpness: sharpness)
    }

    /// `notches` nấc cách nhau `interval` giây (mô phỏng lăn nhanh để thấy tác dụng của gia tốc).
    static func burst(
        stepPx: Double,
        duration: Double,
        acceleration: Double,
        notches: Int = 3,
        interval: Double = 0.03,
        sharpness: Double = SmoothScrollCurve.defaultSharpness,
        sampleRate: Double = 240
    ) -> Series {
        let curve = SmoothScrollCurve(duration: duration, sharpness: sharpness)
        var axis = SmoothScrollAxis()
        let impulses: [(Double, Int)] = (0..<max(1, notches)).map { i in
            let mult = SmoothScrollAcceleration.multiplier(interval: i == 0 ? nil : interval, strength: acceleration)
            return (Double(i) * interval, SmoothScrollMath.pixels(notches: 1, stepPx: stepPx, multiplier: mult))
        }
        let end = (impulses.last?.0 ?? 0) + duration
        var points: [CGPoint] = []
        var next = 0
        let steps = Int((end * sampleRate).rounded(.up))
        for i in 0...max(1, steps) {
            let t = min(end, Double(i) / sampleRate)
            while next < impulses.count && impulses[next].0 <= t {
                axis.add(impulses[next].1, at: impulses[next].0, curve: curve)
                next += 1
            }
            points.append(CGPoint(x: t, y: axis.position(at: t)))
        }
        return Series(points: points, total: axis.target, end: end)
    }
}
