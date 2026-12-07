// Super Notch — Engine Cuộn mượt: event tap + bộ diễn hoạt chạy trên một luồng riêng có run loop riêng.
//
// Luồng xử lý:
// 1. Tap ở mức HID (.cghidEventTap) chỉ nhận con lăn rời (không liên tục, không có phase / momentum).
//    Trackpad, Magic Mouse và mọi sự kiện có phase đi qua nguyên vẹn.
// 2. Nuốt sự kiện gốc, đổi thành quãng px nguyên rồi giao cho `SmoothScrollAxis` (xem SmoothScrollAnimator.swift).
// 3. CVDisplayLink của màn hình có con trỏ báo từng khung hình (120 / 144 Hz…); engine gửi sự kiện cuộn px
//    liên tục ở mức phiên (.cgSessionEventTap), nên tap HID không bao giờ thấy lại sự kiện của chính mình.
//    Thêm một lớp an toàn: mọi sự kiện tự gửi đều mang `eventSourceUserData` = `eventMagic` và được cho qua.
// 4. ⌘ / ⌃ (phóng to) đi qua nguyên vẹn; ⇧ đổi trục và bị gỡ khỏi sự kiện gửi đi; ⌥ = cuộn chính xác.
// Luồng chính có bị khựng thì tap và chuyển động vẫn chạy; cài đặt được đọc qua bản chụp có khoá.

import AppKit
import CoreVideo
import os

final class SmoothScrollEngine: @unchecked Sendable {
    /// Dấu đóng lên sự kiện do engine tự gửi ("SNSCRL").
    static let eventMagic: Int64 = 0x534E_5343_524C
    /// Quãng còn lại tối đa mỗi trục, tránh trôi quá xa khi con lăn quay tự do.
    private static let maxRemaining = 20_000
    /// Hết chuyển động chừng này giây thì dừng CVDisplayLink cho khỏi tốn pin.
    private static let idleStopDelay = 0.35
    /// Hai nấc cách nhau quá chừng này thì coi như một lượt cuộn mới (tìm lại cửa sổ dưới con trỏ).
    private static let burstGap = 0.35

    // MARK: Điều khiển — chỉ gọi từ luồng chính

    private var thread: Thread?
    private var controlRunLoop: CFRunLoop?
    private var exitSignal: DispatchSemaphore?

    var isRunning: Bool { thread != nil }

    /// Tạo tap trên luồng riêng. Trả về false nếu macOS không cho tạo (thiếu hoặc kẹt quyền Trợ năng).
    func start() -> Bool {
        dispatchPrecondition(condition: .onQueue(.main))
        guard thread == nil else { return true }
        let ready = DispatchSemaphore(value: 0)
        let exited = DispatchSemaphore(value: 0)
        // 0 = đang chờ, 1 = đã chạy, 2 = luồng chính bỏ cuộc (quá thời gian) → luồng engine tự dọn.
        let handshake = OSAllocatedUnfairLock(initialState: 0)
        let t = Thread { [self] in
            self.threadMain(ready: ready, handshake: handshake)
            exited.signal()
        }
        t.name = "SuperNotch.SmoothScroll"
        t.qualityOfService = .userInteractive
        t.start()
        _ = ready.wait(timeout: .now() + 2)
        let started = handshake.withLock { state -> Bool in
            if state == 1 { return true }
            state = 2
            return false
        }
        guard started, let rl = runLoop else {
            _ = exited.wait(timeout: .now() + 0.5)
            return false
        }
        thread = t
        controlRunLoop = rl
        exitSignal = exited
        return true
    }

    /// Dừng hẳn: khép pha cuộn đang mở, tắt tap, dừng luồng. Chờ tối đa 1 giây cho sạch sẽ khi thoát app.
    func stop() {
        dispatchPrecondition(condition: .onQueue(.main))
        guard thread != nil else { return }
        if let rl = controlRunLoop {
            CFRunLoopPerformBlock(rl, CFRunLoopMode.commonModes.rawValue) {
                CFRunLoopStop(CFRunLoopGetCurrent())
            }
            CFRunLoopWakeUp(rl)
        }
        _ = exitSignal?.wait(timeout: .now() + 1)
        thread = nil
        controlRunLoop = nil
        exitSignal = nil
    }

    // MARK: Trạng thái của luồng engine (chỉ đụng tới trên luồng engine)

    private var runLoop: CFRunLoop?
    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var frameSource: CFRunLoopSource?
    private var displayLink: CVDisplayLink?
    private var linkDisplay: CGDirectDisplayID = 0
    private var fallbackTimer: CFRunLoopTimer?
    private var eventSource: CGEventSource?

    private var axisY = SmoothScrollAxis()
    private var axisX = SmoothScrollAxis()
    private var linesY = SmoothScrollLineAccumulator()
    private var linesX = SmoothScrollLineAccumulator()
    /// Thời điểm (giây, đồng hồ đơn điệu systemUptime) và chiều của nấc trước trên mỗi trục: [dọc, ngang].
    private var lastTickTime: [Double] = [0, 0]
    private var lastTickSign: [Int] = [0, 0]
    private var burstFlags: CGEventFlags = []
    private var burstUsesPhases = false
    private var phaseActive = false
    private var idleSince: Double?
    private var lastWheelTime: Double = -1
    private var cachedTargetPID: pid_t = 0
    private var cachedTargetTime: Double = -1

    private var isAnimating: Bool { !axisX.isIdle || !axisY.isIdle }

    private func threadMain(ready: DispatchSemaphore, handshake: OSAllocatedUnfairLock<Int>) {
        guard let rl = CFRunLoopGetCurrent() else { ready.signal(); return }
        let types: [CGEventType] = [.scrollWheel, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: smoothScrollTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            ready.signal()
            return
        }
        runLoop = rl
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(rl, source, .commonModes)
        tapSource = source

        // Nguồn "khung hình" do CVDisplayLink đánh thức (không cấp phát gì mỗi khung, tự gộp nếu luồng đang bận).
        var ctx = CFRunLoopSourceContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil, equal: nil, hash: nil,
            schedule: nil, cancel: nil,
            perform: { info in
                guard let info else { return }
                let engine = Unmanaged<SmoothScrollEngine>.fromOpaque(info).takeUnretainedValue()
                autoreleasepool { engine.onFrame() }
            }
        )
        let frames = CFRunLoopSourceCreate(nil, 0, &ctx)
        CFRunLoopAddSource(rl, frames, .commonModes)
        frameSource = frames

        let src = CGEventSource(stateID: .privateState)
        src?.userData = Self.eventMagic
        eventSource = src

        CGEvent.tapEnable(tap: tap, enable: true)
        let keepRunning = handshake.withLock { state -> Bool in
            guard state == 0 else { return false }
            state = 1
            return true
        }
        ready.signal()
        if keepRunning { CFRunLoopRun() }
        teardown()
    }

    private func teardown() {
        endPhaseIfNeeded()
        axisX.cancel()
        axisY.cancel()
        stopFrameDriver(release: true)
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let rl = runLoop {
            if let tapSource { CFRunLoopRemoveSource(rl, tapSource, .commonModes) }
            if let frameSource { CFRunLoopRemoveSource(rl, frameSource, .commonModes) }
        }
        if let frameSource { CFRunLoopSourceInvalidate(frameSource) }
        tap = nil
        tapSource = nil
        frameSource = nil
        eventSource = nil
        runLoop = nil
    }

    // MARK: Sự kiện vào

    /// true = nuốt sự kiện.
    fileprivate func handle(type: CGEventType, event: CGEvent) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            if type == .tapDisabledByTimeout {
                DispatchQueue.main.async { Diag.log("Cuộn mượt: macOS tắt tap vì chờ lâu, đã bật lại") }
            }
            return false
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            interrupt()
            return false
        case .scrollWheel:
            return handleWheel(event)
        default:
            return false
        }
    }

    private func handleWheel(_ event: CGEvent) -> Bool {
        if event.getIntegerValueField(.eventSourceUserData) == Self.eventMagic { return false }
        // Chỉ con lăn rời: trackpad / Magic Mouse (liên tục) và mọi sự kiện có phase / momentum giữ nguyên.
        if event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
            || event.getIntegerValueField(.scrollWheelEventScrollPhase) != 0
            || event.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0 {
            return false
        }

        let shared = SmoothScrollShared.state.withLock { $0 }
        let cfg = shared.config
        var flags = event.flags

        // ⌘ / ⌃ + cuộn: app phóng to theo từng sự kiện, Thu phóng hệ thống cũng vậy → để nguyên sự kiện gốc.
        if !flags.intersection([.maskCommand, .maskControl]).isEmpty {
            interrupt()
            return false
        }
        let shift = flags.contains(.maskShift)
        if shift && !cfg.shiftHorizontal {
            interrupt()
            return false
        }

        let now = ProcessInfo.processInfo.systemUptime
        let newBurst = lastWheelTime < 0 || now - lastWheelTime > Self.burstGap
        lastWheelTime = now
        if cfg.hasExclusions && isExcluded(at: event.location, now: now, newBurst: newBurst, shared: shared) {
            interrupt()
            return false
        }

        var v = SmoothScrollMath.notches(
            lines: event.getIntegerValueField(.scrollWheelEventDeltaAxis1),
            fixed: event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1),
            point: event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
        )
        var h = SmoothScrollMath.notches(
            lines: event.getIntegerValueField(.scrollWheelEventDeltaAxis2),
            fixed: event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2),
            point: event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2)
        )
        guard v != 0 || h != 0 else { return false }
        if cfg.invertVertical { v = -v }
        if cfg.invertHorizontal { h = -h }
        if shift {
            // macOS có khi đã tự đổi ⇧ + con lăn sang trục ngang; nếu chưa thì tự đổi. ⇧ không gửi kèm nữa.
            if h == 0 { h = v; v = 0 }
            flags.remove(.maskShift)
        }
        let precise = cfg.optionPrecise && flags.contains(.maskAlternate)
        if precise { flags.remove(.maskAlternate) }

        var step = cfg.stepPx
        var duration = cfg.duration
        var strength = cfg.acceleration
        if precise {
            step *= SmoothScrollMath.preciseStepFactor
            duration *= SmoothScrollMath.preciseDurationFactor
            strength = 0
        }
        let curve = SmoothScrollCurve(duration: max(0.05, duration))
        // Khoảng cách giữa các nấc đo bằng đồng hồ đơn điệu lúc nhận sự kiện (không dùng CGEvent.timestamp:
        // đơn vị của trường đó khác nhau giữa chip Apple và Intel). Độ trễ của tap chỉ dưới 1 ms.
        let stamp = now

        if !isAnimating {
            // Lượt cuộn mới: chọn kiểu phase một lần cho cả lượt để chuỗi began → ended luôn khép đúng.
            burstUsesPhases = cfg.usePhases
        }
        burstFlags = flags
        if v != 0 { addImpulse(vertical: true, notches: v, step: step, strength: strength, stamp: stamp, now: now, curve: curve) }
        if h != 0 { addImpulse(vertical: false, notches: h, step: step * cfg.horizontalSpeed, strength: strength, stamp: stamp, now: now, curve: curve) }
        startFrameDriver(at: event.location)
        return true
    }

    private func addImpulse(vertical: Bool, notches: Double, step: Double, strength: Double, stamp: Double, now: Double, curve: SmoothScrollCurve) {
        let i = vertical ? 0 : 1
        let sign = notches > 0 ? 1 : -1
        let interval: Double? = (lastTickSign[i] == sign && lastTickTime[i] > 0 && stamp > lastTickTime[i])
            ? stamp - lastTickTime[i] : nil
        lastTickTime[i] = stamp
        lastTickSign[i] = sign
        let mult = SmoothScrollAcceleration.multiplier(interval: interval, strength: strength)
        var px = SmoothScrollMath.pixels(notches: notches, stepPx: step, multiplier: mult)

        let remaining = vertical ? axisY.remaining : axisX.remaining
        if remaining != 0 && (remaining > 0) == (px > 0) {
            let room = Self.maxRemaining - abs(remaining)
            guard room > 0 else { return }
            px = px > 0 ? min(px, room) : max(px, -room)
        }
        if vertical {
            if axisY.add(px, at: now, curve: curve) { linesY.reset() }
        } else {
            if axisX.add(px, at: now, curve: curve) { linesX.reset() }
        }
    }

    /// Dừng chuyển động ngay (bấm chuột, chuyển sang ⌘ / ⌃, vào app bị bỏ qua).
    private func interrupt() {
        lastTickSign = [0, 0]
        guard isAnimating || phaseActive else { return }
        axisX.cancel()
        axisY.cancel()
        linesX.reset()
        linesY.reset()
        endPhaseIfNeeded()
    }

    // MARK: App bị bỏ qua

    private func isExcluded(at point: CGPoint, now: Double, newBurst: Bool, shared: SmoothScrollSharedState) -> Bool {
        // Chỉ hỏi WindowServer đầu mỗi lượt cuộn (và làm mới mỗi giây khi cuộn liền), không phải mỗi nấc.
        if newBurst || cachedTargetTime < 0 || now - cachedTargetTime > 1.0 {
            cachedTargetPID = Self.windowOwnerPID(at: point) ?? shared.frontmostPID
            cachedTargetTime = now
        }
        return shared.excludedPIDs.contains(cachedTargetPID)
    }

    /// App sở hữu cửa sổ trên cùng dưới con trỏ (toạ độ toàn cục gốc trên-trái, cùng hệ với CGEvent.location).
    private static func windowOwnerPID(at point: CGPoint) -> pid_t? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        let me = getpid()
        for info in list {
            guard let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value else { continue }
            // Bỏ menu, thanh trạng thái và lớp phủ toàn màn hình (thường ở lớp cao, không nhận cuộn).
            let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            guard layer >= 0, layer < 25 else { continue }
            // Của chính Super Notch: chỉ tính cửa sổ thường (Cài đặt, Bảng lớn), bỏ qua tai thỏ và lớp phủ trong suốt.
            if pid == me && layer != 0 { continue }
            if let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue, alpha < 0.01 { continue }
            guard let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: dict as CFDictionary),
                  rect.contains(point) else { continue }
            return pid
        }
        return nil
    }

    // MARK: Khung hình

    fileprivate func signalFrame() {
        guard let frameSource, let runLoop else { return }
        CFRunLoopSourceSignal(frameSource)
        CFRunLoopWakeUp(runLoop)
    }

    fileprivate func onFrame() {
        let now = ProcessInfo.processInfo.systemUptime
        let dy = axisY.emit(at: now)
        let dx = axisX.emit(at: now)
        if dx != 0 || dy != 0 {
            var phase: CGScrollPhase?
            if burstUsesPhases {
                phase = phaseActive ? .changed : .began
                phaseActive = true
            }
            post(dx: dx, dy: dy, phase: phase)
            idleSince = nil
        }
        guard !isAnimating else { return }
        endPhaseIfNeeded()
        linesX.reset()
        linesY.reset()
        if let since = idleSince {
            if now - since > Self.idleStopDelay { stopFrameDriver(release: false) }
        } else {
            idleSince = now
        }
    }

    private func startFrameDriver(at point: CGPoint) {
        idleSince = nil
        if displayLink == nil { createDisplayLink() }
        if let link = displayLink {
            var id: CGDirectDisplayID = 0
            var count: UInt32 = 0
            if CGGetDisplaysWithPoint(point, 1, &id, &count) == .success, count > 0, id != linkDisplay {
                if CVDisplayLinkSetCurrentCGDisplay(link, id) == kCVReturnSuccess {
                    linkDisplay = id
                } else {
                    // Màn hình mới cắm sau khi tạo link: tạo lại link theo danh sách màn hình hiện tại.
                    stopFrameDriver(release: true)
                    createDisplayLink()
                    if let fresh = displayLink, CVDisplayLinkSetCurrentCGDisplay(fresh, id) == kCVReturnSuccess {
                        linkDisplay = id
                    }
                }
            }
            if let link = displayLink, !CVDisplayLinkIsRunning(link) {
                CVDisplayLinkStart(link)
            }
            return
        }
        // Không tạo được CVDisplayLink (hiếm): dùng hẹn giờ 120 Hz, chuyển động vẫn tính theo thời gian thực.
        guard fallbackTimer == nil, let rl = runLoop else { return }
        let timer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent(), 1.0 / 120, 0, 0) { [weak self] _ in
            autoreleasepool { self?.onFrame() }
        }
        CFRunLoopAddTimer(rl, timer, .commonModes)
        fallbackTimer = timer
    }

    private func createDisplayLink() {
        var link: CVDisplayLink?
        guard CVDisplayLinkCreateWithActiveCGDisplays(&link) == kCVReturnSuccess, let link else { return }
        CVDisplayLinkSetOutputCallback(link, smoothScrollDisplayLinkCallback, Unmanaged.passUnretained(self).toOpaque())
        displayLink = link
        linkDisplay = 0
    }

    private func stopFrameDriver(release: Bool) {
        if let link = displayLink, CVDisplayLinkIsRunning(link) {
            CVDisplayLinkStop(link)
        }
        if release {
            displayLink = nil
            linkDisplay = 0
        }
        if let timer = fallbackTimer {
            CFRunLoopTimerInvalidate(timer)
            fallbackTimer = nil
        }
        idleSince = nil
    }

    // MARK: Sự kiện ra

    private func endPhaseIfNeeded() {
        guard phaseActive else { return }
        phaseActive = false
        post(dx: 0, dy: 0, phase: .ended)
    }

    private func post(dx: Int, dy: Int, phase: CGScrollPhase?) {
        guard let ev = CGEvent(
            scrollWheelEvent2Source: eventSource,
            units: .pixel,
            wheelCount: 2,
            wheel1: Int32(clamping: dy),
            wheel2: Int32(clamping: dx),
            wheel3: 0
        ) else { return }
        ev.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        // Thứ tự quan trọng: ghi trường dòng (DeltaAxis) làm CoreGraphics tính lại FixedPt / PointDelta,
        // nên ghi dòng trước, rồi FixedPt (= px / 10 theo quy ước của CoreGraphics), cuối cùng PointDelta (px).
        ev.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: Int64(linesY.lines(for: dy)))
        ev.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: Int64(linesX.lines(for: dx)))
        ev.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: Double(dy) / SmoothScrollMath.pixelsPerLine)
        ev.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: Double(dx) / SmoothScrollMath.pixelsPerLine)
        ev.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(dy))
        ev.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(dx))
        ev.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase?.rawValue ?? 0))
        ev.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 0)
        ev.setIntegerValueField(.eventSourceUserData, value: Self.eventMagic)
        ev.flags = burstFlags
        if let location = CGEvent(source: nil)?.location { ev.location = location }
        ev.post(tap: .cgSessionEventTap)
    }
}

private func smoothScrollTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let engine = Unmanaged<SmoothScrollEngine>.fromOpaque(refcon).takeUnretainedValue()
    // Run loop của luồng phụ không tự dọn autorelease pool: bọc lại để không rò bộ nhớ khi cuộn lâu.
    let swallow = autoreleasepool { engine.handle(type: type, event: event) }
    return swallow ? nil : Unmanaged.passUnretained(event)
}

/// Chạy trên luồng của CVDisplayLink: chỉ đánh thức luồng engine, mọi tính toán nằm ở luồng engine.
private func smoothScrollDisplayLinkCallback(
    _ link: CVDisplayLink,
    _ now: UnsafePointer<CVTimeStamp>,
    _ output: UnsafePointer<CVTimeStamp>,
    _ flagsIn: CVOptionFlags,
    _ flagsOut: UnsafeMutablePointer<CVOptionFlags>,
    _ context: UnsafeMutableRawPointer?
) -> CVReturn {
    guard let context else { return kCVReturnSuccess }
    Unmanaged<SmoothScrollEngine>.fromOpaque(context).takeUnretainedValue().signalFrame()
    return kCVReturnSuccess
}
