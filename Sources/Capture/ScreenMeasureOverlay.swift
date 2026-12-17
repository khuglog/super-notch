// Super Notch — Công cụ Đo kích thước UI trên màn hình (Screen Measure) bằng raycast biên màu < 0.05ms.

import AppKit
import Carbon.HIToolbox
import CoreGraphics
@preconcurrency import ScreenCaptureKit

private final class MeasureOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private struct MeasureScreenBuffer {
    let displayID: CGDirectDisplayID
    let screen: NSScreen
    let cgImage: CGImage
    let width: Int          // logical points width
    let height: Int         // logical points height
    let scale: CGFloat
    let rgba: [UInt8]       // width * height * 4 (top-down RGBA8)

    func measure(atPoint localTopDown: CGPoint, threshold: Int) -> MeasureResult {
        let cx = min(max(0, Int(localTopDown.x.rounded())), max(0, width - 1))
        let cy = min(max(0, Int(localTopDown.y.rounded())), max(0, height - 1))
        let thresholdSq = threshold * threshold * 3

        let baseIdx = (cy * width + cx) * 4
        guard baseIdx + 2 < rgba.count else {
            return MeasureResult(centerX: cx, centerY: cy, left: cx, right: cx, top: cy, bottom: cy, scale: scale)
        }
        let r0 = Int(rgba[baseIdx])
        let g0 = Int(rgba[baseIdx + 1])
        let b0 = Int(rgba[baseIdx + 2])

        @inline(__always)
        func isEdge(_ x: Int, _ y: Int) -> Bool {
            let i = (y * width + x) * 4
            let dr = Int(rgba[i]) - r0
            let dg = Int(rgba[i + 1]) - g0
            let db = Int(rgba[i + 2]) - b0
            return (dr * dr + dg * dg + db * db) > thresholdSq
        }

        var left = cx
        while left > 0 {
            if isEdge(left - 1, cy) { break }
            left -= 1
        }
        var right = cx
        while right < width - 1 {
            if isEdge(right + 1, cy) { break }
            right += 1
        }
        var top = cy
        while top > 0 {
            if isEdge(cx, top - 1) { break }
            top -= 1
        }
        var bottom = cy
        while bottom < height - 1 {
            if isEdge(cx, bottom + 1) { break }
            bottom += 1
        }

        return MeasureResult(
            centerX: cx,
            centerY: cy,
            left: left,
            right: right,
            top: top,
            bottom: bottom,
            scale: scale
        )
    }
}

private struct MeasureResult {
    let centerX: Int
    let centerY: Int
    let left: Int
    let right: Int
    let top: Int
    let bottom: Int
    let scale: CGFloat

    var widthPt: Int { max(1, right - left + 1) }
    var heightPt: Int { max(1, bottom - top + 1) }
    var widthPx: Int { Int((CGFloat(widthPt) * scale).rounded()) }
    var heightPx: Int { Int((CGFloat(heightPt) * scale).rounded()) }
    var distLeft: Int { max(0, centerX - left) }
    var distRight: Int { max(0, right - centerX) }
    var distTop: Int { max(0, centerY - top) }
    var distBottom: Int { max(0, bottom - centerY) }
}

@MainActor
final class ScreenMeasureOverlay {
    static let shared = ScreenMeasureOverlay()

    private var isActive = false
    /// Mỗi lần mở / đóng tăng số này; tác vụ chụp màn hình chỉ được mở thước đo nếu số của nó vẫn là số mới nhất
    /// (đóng rồi mở lại nhanh khi lần trước còn đang tải thì tác vụ cũ bỏ đi, không mở thêm panel / monitor).
    private var loadGeneration = 0
    private var panels: [MeasureOverlayPanel] = []
    private var canvases: [MeasureCanvasView] = []
    private var monitors: [Any] = []
    fileprivate var globalMouse: NSPoint = NSEvent.mouseLocation
    fileprivate var threshold: Int = 18
    fileprivate var lastCopyToast: String?
    private var toastClearWork: DispatchWorkItem?

    private init() {}

    func start() {
        if isActive {
            close()
            return
        }
        isActive = true
        loadGeneration &+= 1
        let generation = loadGeneration
        AppDelegate.shared?.controller.collapse(restoreFocus: false)

        Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: 140_000_000)
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                let myPID = ProcessInfo.processInfo.processIdentifier
                let myBundle = Bundle.main.bundleIdentifier
                let selfApps = content.applications.filter {
                    (myBundle != nil && $0.bundleIdentifier == myBundle) || $0.processID == myPID
                }

                var buffers: [MeasureScreenBuffer] = []
                for screen in NSScreen.screens {
                    guard let did = CaptureCoords.displayID(for: screen),
                          let scDisplay = content.displays.first(where: { $0.displayID == did }) else { continue }
                    let filter = SCContentFilter(display: scDisplay, excludingApplications: selfApps, exceptingWindows: [])
                    let cfg = SCStreamConfiguration()
                    let scale = screen.backingScaleFactor
                    cfg.width = max(1, Int((CGFloat(scDisplay.width) * scale).rounded()))
                    cfg.height = max(1, Int((CGFloat(scDisplay.height) * scale).rounded()))
                    cfg.showsCursor = false
                    cfg.captureResolution = .best
                    let cg = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
                    let ptW = max(1, Int(screen.frame.width.rounded()))
                    let ptH = max(1, Int(screen.frame.height.rounded()))
                    if let rgba = Self.rasterizeTopDownRGBA(cg: cg, width: ptW, height: ptH) {
                        buffers.append(MeasureScreenBuffer(
                            displayID: did,
                            screen: screen,
                            cgImage: cg,
                            width: ptW,
                            height: ptH,
                            scale: scale,
                            rgba: rgba
                        ))
                    }
                }

                // Lần tải cũ (đã đóng rồi mở lại): bỏ, để lần mới tự mở; không đụng isActive của lần mới.
                guard generation == self.loadGeneration else { return }
                // Đã đóng, hoặc khối Chụp & Quay vừa tắt trong lúc chụp màn hình: không mở thước đo.
                guard !buffers.isEmpty, self.isActive, FeatureCenter.shared.isEnabled(.capture) else {
                    self.isActive = false
                    return
                }
                PermissionCenter.shared.markScreenRecordingGranted()
                self.present(buffers: buffers)
            } catch {
                guard generation == self.loadGeneration else { return }
                self.isActive = false
                AppDelegate.shared?.model.showTransient(
                    .message(
                        symbol: "ruler",
                        title: L("Không khởi động được thước đo", "Could not start Screen Measure"),
                        detail: L("Cần quyền Ghi màn hình trong Cài đặt hệ thống", "Requires Screen Recording permission in System Settings")
                    ),
                    seconds: 3.5
                )
            }
        }
    }

    func close() {
        toastClearWork?.cancel()
        toastClearWork = nil
        lastCopyToast = nil
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors.removeAll()
        NSCursor.arrow.set()
        for p in panels {
            p.orderOut(nil)
            p.close()
        }
        panels.removeAll()
        canvases.removeAll()
        isActive = false
        loadGeneration &+= 1
    }

    private func present(buffers: [MeasureScreenBuffer]) {
        globalMouse = NSEvent.mouseLocation
        var keyPanel: MeasureOverlayPanel?

        for buf in buffers {
            let panel = MeasureOverlayPanel(
                contentRect: buf.screen.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            panel.acceptsMouseMovedEvents = true
            panel.hidesOnDeactivate = false

            let root = NSView(frame: CGRect(origin: .zero, size: buf.screen.frame.size))
            root.wantsLayer = true
            root.autoresizingMask = [.width, .height]
            root.layer?.contents = buf.cgImage
            root.layer?.contentsGravity = .resize

            let canvas = MeasureCanvasView(frame: root.bounds, buffer: buf, coordinator: self)
            canvas.autoresizingMask = [.width, .height]
            root.addSubview(canvas)
            panel.contentView = root
            panel.setFrame(buf.screen.frame, display: true)
            panel.orderFrontRegardless()
            panels.append(panel)
            canvases.append(canvas)

            if buf.screen.frame.contains(globalMouse) {
                keyPanel = panel
            }
        }

        NSApp.activate()
        (keyPanel ?? panels.first)?.makeKeyAndOrderFront(nil)
        NSCursor.crosshair.set()

        if let m = NSEvent.addLocalMonitorForEvents(matching: [.keyDown], handler: { [weak self] e in
            let handled = MainActor.assumeIsolated { self?.handleKey(e) ?? false }
            return handled ? nil : e
        }) { monitors.append(m) }

        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown], handler: { [weak self] e in
            MainActor.assumeIsolated { _ = self?.handleKey(e) }
        }) { monitors.append(m) }

        if let m = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { [weak self] e in
            MainActor.assumeIsolated {
                self?.globalMouse = NSEvent.mouseLocation
                self?.redrawAll()
            }
            return e
        }) { monitors.append(m) }

        if let m = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel], handler: { [weak self] e in
            MainActor.assumeIsolated {
                guard let self else { return }
                let delta = e.scrollingDeltaY
                if abs(delta) > 0.2 {
                    let step = delta > 0 ? 2 : -2
                    self.threshold = min(max(6, self.threshold + step), 64)
                    self.redrawAll()
                }
            }
            return nil
        }) { monitors.append(m) }

        if let m = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
            return nil
        }) { monitors.append(m) }

        if let m = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.copyCurrentMeasurement() }
            return nil
        }) { monitors.append(m) }
    }

    private func handleKey(_ e: NSEvent) -> Bool {
        let step: CGFloat = e.modifierFlags.contains(.shift) ? 10 : 1
        switch Int(e.keyCode) {
        case kVK_Escape:
            close()
            return true
        case kVK_LeftArrow:
            nudgeCursor(dx: -step, dy: 0)
            return true
        case kVK_RightArrow:
            nudgeCursor(dx: step, dy: 0)
            return true
        case kVK_UpArrow:
            nudgeCursor(dx: 0, dy: step)
            return true
        case kVK_DownArrow:
            nudgeCursor(dx: 0, dy: -step)
            return true
        case kVK_ANSI_C:
            copyCurrentMeasurement()
            return true
        case kVK_ANSI_Equal, kVK_ANSI_KeypadPlus:
            threshold = min(64, threshold + 3)
            redrawAll()
            return true
        case kVK_ANSI_Minus, kVK_ANSI_KeypadMinus:
            threshold = max(6, threshold - 3)
            redrawAll()
            return true
        default:
            return false
        }
    }

    private func nudgeCursor(dx: CGFloat, dy: CGFloat) {
        globalMouse = NSPoint(x: globalMouse.x + dx, y: globalMouse.y + dy)
        let primaryH = CaptureCoords.primaryDisplayHeight
        let qz = CGPoint(x: globalMouse.x, y: primaryH - globalMouse.y)
        CGWarpMouseCursorPosition(qz)
        redrawAll()
    }

    private func copyCurrentMeasurement() {
        guard let canvas = canvases.first(where: { $0.buffer.screen.frame.contains(globalMouse) }) ?? canvases.first,
              let res = canvas.currentMeasurement() else { return }
        let text = "\(res.widthPt) × \(res.heightPt)"
        ClipboardWatcher.shared?.copyText(text, source: L("Super Notch · Đo kích thước", "Super Notch · Measure"))
        lastCopyToast = L("Đã chép \(text) pt ✓", "Copied \(text) pt ✓")
        redrawAll()
        toastClearWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.lastCopyToast = nil
                self?.redrawAll()
            }
        }
        toastClearWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: w)
    }

    private func redrawAll() {
        for c in canvases { c.needsDisplay = true }
    }

    private nonisolated static func rasterizeTopDownRGBA(cg: CGImage, width: Int, height: Int) -> [UInt8]? {
        guard width > 0, height > 0, let cs = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let ok = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let ptr = raw.baseAddress,
                  let ctx = CGContext(
                    data: ptr,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width * 4,
                    space: cs,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return false }
            ctx.interpolationQuality = .low
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return ok ? bytes : nil
    }
}

private final class MeasureCanvasView: NSView {
    let buffer: MeasureScreenBuffer
    private weak var coordinator: ScreenMeasureOverlay?

    init(frame: NSRect, buffer: MeasureScreenBuffer, coordinator: ScreenMeasureOverlay) {
        self.buffer = buffer
        self.coordinator = coordinator
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    func currentMeasurement() -> MeasureResult? {
        guard let coord = coordinator else { return nil }
        let g = coord.globalMouse
        guard buffer.screen.frame.contains(g) else { return nil }
        let localX = g.x - buffer.screen.frame.minX
        let localYAppKit = g.y - buffer.screen.frame.minY
        let localYTopDown = buffer.screen.frame.height - localYAppKit
        return buffer.measure(atPoint: CGPoint(x: localX, y: localYTopDown), threshold: coord.threshold)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, let coord = coordinator else { return }
        ctx.clear(bounds)

        let g = coord.globalMouse
        let isActiveScreen = buffer.screen.frame.contains(g)
        guard isActiveScreen, let res = currentMeasurement() else {
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.18).cgColor)
            ctx.fill(bounds)
            return
        }

        let h = bounds.height
        let box = CGRect(
            x: CGFloat(res.left),
            y: h - CGFloat(res.bottom) - 1,
            width: CGFloat(res.widthPt),
            height: CGFloat(res.heightPt)
        )
        let cx = CGFloat(res.centerX) + 0.5
        let cy = h - CGFloat(res.centerY) - 0.5

        // Làm tối nhẹ phần bên ngoài khung đo
        let dimPath = CGMutablePath()
        dimPath.addRect(bounds)
        dimPath.addRect(box)
        ctx.saveGState()
        ctx.addPath(dimPath)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.24).cgColor)
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()

        // Viền vùng đo
        let accent = NSColor(srgbRed: 1.0, green: 0.24, blue: 0.52, alpha: 0.95)
        ctx.saveGState()
        ctx.setStrokeColor(accent.cgColor)
        ctx.setLineWidth(1.5)
        ctx.stroke(box.insetBy(dx: 0.5, dy: 0.5))

        // 4 tia đo từ con trỏ ra 4 cạnh
        ctx.setStrokeColor(NSColor(srgbRed: 0.18, green: 0.85, blue: 1.0, alpha: 0.95).cgColor)
        ctx.setLineWidth(1.25)
        ctx.move(to: CGPoint(x: box.minX, y: cy))
        ctx.addLine(to: CGPoint(x: box.maxX, y: cy))
        ctx.move(to: CGPoint(x: cx, y: box.minY))
        ctx.addLine(to: CGPoint(x: cx, y: box.maxY))
        ctx.strokePath()

        // Điểm tâm
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fillEllipse(in: CGRect(x: cx - 2.5, y: cy - 2.5, width: 5, height: 5))
        ctx.restoreGState()

        // Nhãn khoảng cách 4 hướng (chỉ vẽ khi đủ chỗ)
        if res.distLeft >= 24 {
            drawBadge("\(res.distLeft)", center: CGPoint(x: (box.minX + cx) / 2, y: cy + 12), fontSize: 10)
        }
        if res.distRight >= 24 {
            drawBadge("\(res.distRight)", center: CGPoint(x: (cx + box.maxX) / 2, y: cy + 12), fontSize: 10)
        }
        if res.distTop >= 24 {
            drawBadge("\(res.distTop)", center: CGPoint(x: cx + 18, y: (cy + box.maxY) / 2), fontSize: 10)
        }
        if res.distBottom >= 24 {
            drawBadge("\(res.distBottom)", center: CGPoint(x: cx + 18, y: (box.minY + cy) / 2), fontSize: 10)
        }

        // Nhãn kích thước tổng ngay trên cạnh khung
        let sizeLabel = res.scale > 1.05
            ? "\(res.widthPt) × \(res.heightPt) pt  (\(res.widthPx)×\(res.heightPx) px)"
            : "\(res.widthPt) × \(res.heightPt) px"
        let labelY = box.maxY + 18 < bounds.height - 84 ? box.maxY + 18 : max(24, box.minY - 18)
        drawBadge(sizeLabel, center: CGPoint(x: box.midX, y: labelY), fontSize: 11.5, accentFill: true)

        // Thanh hướng dẫn trên đỉnh màn hình
        let hint: String
        if let toast = coord.lastCopyToast {
            hint = toast
        } else {
            hint = L(
                "Đo kích thước (độ nhạy \(coord.threshold)) · Bấm hoặc C để chép · Cuộn chỉnh độ nhạy · ←↑↓→ dịch 1px · Esc thoát",
                "Measure (sens \(coord.threshold)) · Click or C copy · Scroll sensitivity · Arrows nudge 1px · Esc exit"
            )
        }
        drawBadge(hint, center: CGPoint(x: bounds.midX, y: bounds.height - 54), fontSize: 11.5)
    }

    private func drawBadge(_ text: String, center: CGPoint, fontSize: CGFloat, accentFill: Bool = false) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let sz = (text as NSString).size(withAttributes: attrs)
        let padX: CGFloat = 9
        let padY: CGFloat = 4
        let w = sz.width + padX * 2
        let h = sz.height + padY * 2
        let x = min(max(8, center.x - w / 2), max(8, bounds.width - w - 8))
        let y = min(max(8, center.y - h / 2), max(8, bounds.height - h - 8))
        let rect = CGRect(x: x, y: y, width: w, height: h)
        let path = NSBezierPath(roundedRect: rect, xRadius: h / 2, yRadius: h / 2)
        if accentFill {
            NSColor(srgbRed: 0.92, green: 0.18, blue: 0.44, alpha: 0.92).setFill()
        } else {
            NSColor.black.withAlphaComponent(0.8).setFill()
        }
        path.fill()
        NSColor.white.withAlphaComponent(0.22).setStroke()
        path.lineWidth = 1
        path.stroke()
        (text as NSString).draw(at: CGPoint(x: rect.minX + padX, y: rect.minY + padY), withAttributes: attrs)
    }
}
