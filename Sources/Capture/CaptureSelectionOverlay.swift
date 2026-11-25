// Super Notch — Overlay chọn vùng (kính lúp 8× + thước pixel) & chọn cửa sổ dùng chung cho Chụp và Quay.

import AppKit
import Carbon.HIToolbox
import CoreGraphics

struct OverlayWindowCandidate {
    let id: CGWindowID
    let frame: CGRect       // Toạ độ AppKit (bottom-left global)
    let title: String
    let appName: String
}

private final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class CaptureSelectionOverlay {
    private static var active: CaptureSelectionOverlay?

    fileprivate var isWindowMode: Bool
    fileprivate let frozenSnapshots: [CGDirectDisplayID: CGImage]?
    fileprivate let windows: [OverlayWindowCandidate]
    fileprivate var globalMouse: NSPoint = NSEvent.mouseLocation
    private var panels: [OverlayPanel] = []
    private var canvases: [SelectionCanvasView] = []
    private var monitors: [Any] = []
    private var completion: (@MainActor (CaptureSelectionResult) -> Void)?
    private var finished = false

    static func present(
        initialWindowMode: Bool,
        frozenSnapshots: [CGDirectDisplayID: CGImage]?,
        windows: [OverlayWindowCandidate],
        completion: @escaping @MainActor (CaptureSelectionResult) -> Void
    ) {
        active?.finish(.cancelled)
        let overlay = CaptureSelectionOverlay(
            initialWindowMode: initialWindowMode,
            frozenSnapshots: frozenSnapshots,
            windows: windows,
            completion: completion
        )
        active = overlay
        overlay.show()
    }

    private init(
        initialWindowMode: Bool,
        frozenSnapshots: [CGDirectDisplayID: CGImage]?,
        windows: [OverlayWindowCandidate],
        completion: @escaping @MainActor (CaptureSelectionResult) -> Void
    ) {
        self.isWindowMode = initialWindowMode
        self.frozenSnapshots = frozenSnapshots
        self.windows = windows
        self.completion = completion
    }

    private func show() {
        let mouse = NSEvent.mouseLocation
        globalMouse = mouse
        var keyPanel: OverlayPanel?

        for screen in NSScreen.screens {
            let displayID = CaptureCoords.displayID(for: screen) ?? CGMainDisplayID()
            let panel = OverlayPanel(
                contentRect: screen.frame,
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

            let root = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
            root.wantsLayer = true
            root.autoresizingMask = [.width, .height]
            if let cg = frozenSnapshots?[displayID] {
                root.layer?.contents = cg
                root.layer?.contentsGravity = .resize
            }

            let canvas = SelectionCanvasView(
                frame: CGRect(origin: .zero, size: screen.frame.size),
                screen: screen,
                displayID: displayID,
                snapshot: frozenSnapshots?[displayID],
                coordinator: self
            )
            canvas.autoresizingMask = [.width, .height]
            root.addSubview(canvas)
            panel.contentView = root
            panel.setFrame(screen.frame, display: true)
            panel.orderFrontRegardless()
            panels.append(panel)
            canvases.append(canvas)

            if screen.frame.contains(mouse) {
                keyPanel = panel
            }
        }

        NSApp.activate()
        (keyPanel ?? panels.first)?.makeKeyAndOrderFront(nil)
        updateCursor()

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
    }

    private func handleKey(_ e: NSEvent) -> Bool {
        if Int(e.keyCode) == kVK_Escape {
            finish(.cancelled)
            return true
        }
        if Int(e.keyCode) == kVK_Space {
            isWindowMode.toggle()
            for c in canvases {
                c.clearDrag()
                c.window?.invalidateCursorRects(for: c)
            }
            updateCursor()
            redrawAll()
            return true
        }
        return false
    }

    fileprivate func updateCursor() {
        if isWindowMode {
            NSCursor.pointingHand.set()
        } else {
            NSCursor.crosshair.set()
        }
    }

    fileprivate func redrawAll() {
        for c in canvases { c.needsDisplay = true }
    }

    fileprivate func hoveredWindow(at point: NSPoint) -> OverlayWindowCandidate? {
        windows.first { $0.frame.contains(point) }
    }

    fileprivate func finish(_ result: CaptureSelectionResult) {
        guard !finished else { return }
        finished = true
        teardown()
        let cb = completion
        completion = nil
        if CaptureSelectionOverlay.active === self {
            CaptureSelectionOverlay.active = nil
        }
        cb?(result)
    }

    private func teardown() {
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors.removeAll()
        NSCursor.arrow.set()
        for p in panels {
            p.orderOut(nil)
            p.close()
        }
        panels.removeAll()
        canvases.removeAll()
    }
}

private final class SelectionCanvasView: NSView {
    private let screen: NSScreen
    private let displayID: CGDirectDisplayID
    private let snapshot: CGImage?
    private weak var coordinator: CaptureSelectionOverlay?

    private var dragStart: NSPoint?
    private var dragCurrent: NSPoint?

    fileprivate func clearDrag() {
        dragStart = nil
        dragCurrent = nil
    }

    init(
        frame: NSRect,
        screen: NSScreen,
        displayID: CGDirectDisplayID,
        snapshot: CGImage?,
        coordinator: CaptureSelectionOverlay
    ) {
        self.screen = screen
        self.displayID = displayID
        self.snapshot = snapshot
        self.coordinator = coordinator
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }

    override func resetCursorRects() {
        let cursor = (coordinator?.isWindowMode == true) ? NSCursor.pointingHand : NSCursor.crosshair
        addCursorRect(bounds, cursor: cursor)
    }

    override func mouseMoved(with event: NSEvent) {
        coordinator?.globalMouse = NSEvent.mouseLocation
        coordinator?.redrawAll()
    }

    override func rightMouseDown(with event: NSEvent) {
        coordinator?.finish(.cancelled)
    }

    override func mouseDown(with event: NSEvent) {
        guard let coord = coordinator else { return }
        if coord.isWindowMode {
            let pt = NSEvent.mouseLocation
            if let w = coord.hoveredWindow(at: pt) {
                coord.finish(.window(windowID: w.id, frame: w.frame, scale: screen.backingScaleFactor))
            }
            return
        }
        let local = convert(event.locationInWindow, from: nil)
        dragStart = clamp(local)
        dragCurrent = clamp(local)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard coordinator?.isWindowMode == false, dragStart != nil else { return }
        let local = convert(event.locationInWindow, from: nil)
        dragCurrent = clamp(local)
        coordinator?.globalMouse = NSEvent.mouseLocation
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let coord = coordinator, !coord.isWindowMode,
              let s = dragStart, let e = dragCurrent else { return }
        let rect = normalizedRect(s, e)
        dragStart = nil
        dragCurrent = nil
        guard rect.width >= 4, rect.height >= 4 else {
            needsDisplay = true
            return
        }
        let globalRect = CGRect(
            x: screen.frame.minX + rect.minX,
            y: screen.frame.minY + rect.minY,
            width: rect.width,
            height: rect.height
        )
        coord.finish(.region(displayID: displayID, appKitRect: globalRect, scale: screen.backingScaleFactor))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, let coord = coordinator else { return }

        if coord.isWindowMode {
            drawWindowMode(ctx: ctx, coord: coord)
        } else {
            drawRegionMode(ctx: ctx, coord: coord)
        }
    }

    private func drawRegionMode(ctx: CGContext, coord: CaptureSelectionOverlay) {
        let sel = dragStart.flatMap { s in dragCurrent.map { normalizedRect(s, $0) } }
        let scrimAlpha: CGFloat = snapshot != nil ? 0.36 : 0.28

        ctx.saveGState()
        ctx.setFillColor(NSColor.black.withAlphaComponent(scrimAlpha).cgColor)
        if let sel, sel.width >= 2, sel.height >= 2 {
            let path = CGMutablePath()
            path.addRect(bounds)
            path.addRect(sel)
            ctx.addPath(path)
            ctx.fillPath(using: .evenOdd)
        } else {
            ctx.fill(bounds)
        }
        ctx.restoreGState()

        if let sel, sel.width >= 2, sel.height >= 2 {
            ctx.saveGState()
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.55).cgColor)
            ctx.setLineWidth(3.0)
            ctx.stroke(sel)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(1.5)
            ctx.stroke(sel)
            ctx.restoreGState()

            let scale = screen.backingScaleFactor
            let pxW = Int((sel.width * scale).rounded())
            let pxH = Int((sel.height * scale).rounded())
            let badgeText = "\(pxW) × \(pxH)"
            let badgeY = sel.minY > 34 ? sel.minY - 26 : sel.maxY + 8
            drawPill(text: badgeText, origin: CGPoint(x: sel.minX, y: min(bounds.height - 28, max(8, badgeY))), in: bounds)
        }

        // Vẽ đường ngắm + kính lúp trên màn hình chứa chuột
        if screen.frame.contains(coord.globalMouse) {
            let localMouse = NSPoint(x: coord.globalMouse.x - screen.frame.minX, y: coord.globalMouse.y - screen.frame.minY)
            if sel == nil {
                ctx.saveGState()
                ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.28).cgColor)
                ctx.setLineWidth(1)
                ctx.setLineDash(phase: 0, lengths: [4, 4])
                ctx.move(to: CGPoint(x: localMouse.x, y: 0))
                ctx.addLine(to: CGPoint(x: localMouse.x, y: bounds.height))
                ctx.move(to: CGPoint(x: 0, y: localMouse.y))
                ctx.addLine(to: CGPoint(x: bounds.width, y: localMouse.y))
                ctx.strokePath()
                ctx.restoreGState()

                drawHintBar(
                    L("Kéo để chọn vùng · Space: Chọn cửa sổ · Esc: Huỷ", "Drag to select area · Space: Window mode · Esc: Cancel"),
                    atTopOf: bounds
                )
            }
            if let cg = snapshot {
                drawMagnifier(ctx: ctx, localPoint: localMouse, snapshot: cg)
            }
        }
    }

    private func drawWindowMode(ctx: CGContext, coord: CaptureSelectionOverlay) {
        let hovered = coord.hoveredWindow(at: coord.globalMouse)
        let localFrame: CGRect? = hovered.flatMap { w in
            let r = CGRect(
                x: w.frame.minX - screen.frame.minX,
                y: w.frame.minY - screen.frame.minY,
                width: w.frame.width,
                height: w.frame.height
            ).intersection(bounds)
            return r.isNull || r.isEmpty ? nil : r
        }

        ctx.saveGState()
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.32).cgColor)
        if let localFrame {
            let path = CGMutablePath()
            path.addRect(bounds)
            path.addRoundedRect(in: localFrame, cornerWidth: 8, cornerHeight: 8)
            ctx.addPath(path)
            ctx.fillPath(using: .evenOdd)
        } else {
            ctx.fill(bounds)
        }
        ctx.restoreGState()

        if let localFrame, let w = hovered {
            ctx.saveGState()
            let strokePath = CGPath(roundedRect: localFrame.insetBy(dx: 1, dy: 1), cornerWidth: 8, cornerHeight: 8, transform: nil)
            ctx.addPath(strokePath)
            ctx.setStrokeColor(NSColor.systemCyan.cgColor)
            ctx.setLineWidth(3)
            ctx.strokePath()
            ctx.restoreGState()

            let scale = screen.backingScaleFactor
            let pxW = Int((w.frame.width * scale).rounded())
            let pxH = Int((w.frame.height * scale).rounded())
            let name = w.appName.isEmpty ? L("Cửa sổ", "Window") : w.appName
            let label = w.title.isEmpty ? "\(name) · \(pxW)×\(pxH)" : "\(name) — \(w.title.prefix(32)) · \(pxW)×\(pxH)"
            drawCenteredPill(text: label, center: CGPoint(x: localFrame.midX, y: localFrame.midY))
        }

        if screen.frame.contains(coord.globalMouse) {
            drawHintBar(
                L("Bấm để chọn cửa sổ · Space: Khoanh vùng · Esc: Huỷ", "Click to capture window · Space: Region mode · Esc: Cancel"),
                atTopOf: bounds
            )
        }
    }

    private func drawMagnifier(ctx: CGContext, localPoint: NSPoint, snapshot cg: CGImage) {
        let loupeSize: CGFloat = 112
        let sampleGrid = 14 // 14x14 pixels -> 8x zoom
        let scale = screen.backingScaleFactor
        let pxX = max(0, min(cg.width - 1, Int((localPoint.x * scale).rounded())))
        let pxYTopDown = max(0, min(cg.height - 1, cg.height - 1 - Int((localPoint.y * scale).rounded())))

        let cropX = max(0, min(cg.width - sampleGrid, pxX - sampleGrid / 2))
        let cropY = max(0, min(cg.height - sampleGrid, pxYTopDown - sampleGrid / 2))
        let cropRect = CGRect(x: cropX, y: cropY, width: sampleGrid, height: sampleGrid)

        // Đặt kính lúp lệch góc con trỏ, tự lật khi gần mép màn hình
        let margin: CGFloat = 18
        let rightSpace = bounds.width - localPoint.x > loupeSize + 36
        let bottomSpace = localPoint.y > loupeSize + 52
        let lx = rightSpace ? localPoint.x + margin : localPoint.x - loupeSize - margin
        let ly = bottomSpace ? localPoint.y - loupeSize - margin : localPoint.y + margin
        let loupeRect = CGRect(x: lx, y: ly, width: loupeSize, height: loupeSize)

        let hexStr = sampleHex(cg: cg, x: pxX, yTopDown: pxYTopDown)

        ctx.saveGState()
        let clipPath = CGPath(roundedRect: loupeRect, cornerWidth: 14, cornerHeight: 14, transform: nil)
        ctx.addPath(clipPath)
        ctx.clip()

        if let sub = cg.cropping(to: cropRect) {
            ctx.interpolationQuality = .none
            ctx.draw(sub, in: loupeRect)
        } else {
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fill(loupeRect)
        }

        // Lưới pixel nhẹ
        let step = loupeSize / CGFloat(sampleGrid)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.12).cgColor)
        ctx.setLineWidth(0.5)
        for i in 1..<sampleGrid {
            let offset = CGFloat(i) * step
            ctx.move(to: CGPoint(x: loupeRect.minX + offset, y: loupeRect.minY))
            ctx.addLine(to: CGPoint(x: loupeRect.minX + offset, y: loupeRect.maxY))
            ctx.move(to: CGPoint(x: loupeRect.minX, y: loupeRect.minY + offset))
            ctx.addLine(to: CGPoint(x: loupeRect.maxX, y: loupeRect.minY + offset))
        }
        ctx.strokePath()

        // Ô điểm ảnh chính giữa
        let centerCol = pxX - cropX
        let centerRowFromBottom = (sampleGrid - 1) - (pxYTopDown - cropY)
        let focusRect = CGRect(
            x: loupeRect.minX + CGFloat(centerCol) * step,
            y: loupeRect.minY + CGFloat(centerRowFromBottom) * step,
            width: step,
            height: step
        )
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1.5)
        ctx.stroke(focusRect)
        ctx.restoreGState()

        // Viền ngoài kính lúp
        ctx.saveGState()
        ctx.addPath(clipPath)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.85).cgColor)
        ctx.setLineWidth(1.5)
        ctx.strokePath()
        ctx.restoreGState()

        // Nhãn toạ độ + mã màu ngay dưới kính lúp
        let info = "\(Int(localPoint.x))×\(Int(screen.frame.height - localPoint.y)) · \(hexStr)"
        drawPill(text: info, origin: CGPoint(x: lx, y: max(6, ly - 22)), in: bounds, fontSize: 10)
    }

    private func sampleHex(cg: CGImage, x: Int, yTopDown: Int) -> String {
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return "#000000" }
        ctx.interpolationQuality = .none
        ctx.draw(cg, in: CGRect(x: -x, y: -(cg.height - 1 - yTopDown), width: cg.width, height: cg.height))
        guard let raw = ctx.data else { return "#000000" }
        let px = raw.assumingMemoryBound(to: UInt8.self)
        return String(format: "#%02X%02X%02X", px[0], px[1], px[2])
    }

    private func drawHintBar(_ text: String, atTopOf bounds: CGRect) {
        drawCenteredPill(text: text, center: CGPoint(x: bounds.midX, y: bounds.height - 56))
    }

    private func drawPill(text: String, origin: CGPoint, in bounds: CGRect, fontSize: CGFloat = 11.5) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let sz = (text as NSString).size(withAttributes: attrs)
        let padX: CGFloat = 9
        let padY: CGFloat = 4
        let pillW = sz.width + padX * 2
        let pillH = sz.height + padY * 2
        let clampedX = min(max(6, origin.x), max(6, bounds.width - pillW - 6))
        let clampedY = min(max(6, origin.y), max(6, bounds.height - pillH - 6))
        let box = CGRect(x: clampedX, y: clampedY, width: pillW, height: pillH)
        let path = NSBezierPath(roundedRect: box, xRadius: pillH / 2, yRadius: pillH / 2)
        NSColor.black.withAlphaComponent(0.78).setFill()
        path.fill()
        NSColor.white.withAlphaComponent(0.2).setStroke()
        path.lineWidth = 1
        path.stroke()
        (text as NSString).draw(at: CGPoint(x: box.minX + padX, y: box.minY + padY), withAttributes: attrs)
    }

    private func drawCenteredPill(text: String, center: CGPoint) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let sz = (text as NSString).size(withAttributes: attrs)
        let box = CGRect(x: center.x - sz.width / 2 - 12, y: center.y - sz.height / 2 - 6, width: sz.width + 24, height: sz.height + 12)
        let path = NSBezierPath(roundedRect: box, xRadius: box.height / 2, yRadius: box.height / 2)
        NSColor.black.withAlphaComponent(0.78).setFill()
        path.fill()
        NSColor.white.withAlphaComponent(0.22).setStroke()
        path.lineWidth = 1
        path.stroke()
        (text as NSString).draw(at: CGPoint(x: box.minX + 12, y: box.minY + 6), withAttributes: attrs)
    }

    private func clamp(_ p: NSPoint) -> NSPoint {
        NSPoint(x: min(max(0, p.x), bounds.width), y: min(max(0, p.y), bounds.height))
    }

    private func normalizedRect(_ a: NSPoint, _ b: NSPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }
}
