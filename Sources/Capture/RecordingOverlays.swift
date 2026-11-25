// Super Notch — Overlay quay màn hình: Webcam nổi, hiệu ứng click chuột, phím bấm HUD & khung viền vùng quay.

import AppKit
@preconcurrency import AVFoundation
import Carbon.HIToolbox
import Combine
import QuartzCore
import SwiftUI

// MARK: - 1. Khung Webcam nổi

private final class WebcamPreviewNSView: NSView {
    private let previewLayer: AVCaptureVideoPreviewLayer

    init(session: AVCaptureSession) {
        self.previewLayer = AVCaptureVideoPreviewLayer(session: session)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        previewLayer.videoGravity = .resizeAspectFill
        if let conn = previewLayer.connection, conn.isVideoMirroringSupported {
            conn.automaticallyAdjustsVideoMirroring = false
            conn.isVideoMirrored = true
        }
        layer?.addSublayer(previewLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        previewLayer.frame = bounds
        if let conn = previewLayer.connection, conn.isVideoMirroringSupported {
            conn.automaticallyAdjustsVideoMirroring = false
            conn.isVideoMirrored = true
        }
    }
}

private struct WebcamPreviewRepresentable: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> WebcamPreviewNSView {
        WebcamPreviewNSView(session: session)
    }

    func updateNSView(_ nsView: WebcamPreviewNSView, context: Context) {}
}

private struct WebcamOverlayView: View {
    let session: AVCaptureSession
    @ObservedObject var settings = RecordingSettings.shared
    @State private var hovered = false

    var body: some View {
        let dim = settings.webcamSize.diameter
        let isCircle = settings.webcamShape == .circle
        let shape = AnyShapeCompat(isCircle: isCircle)

        ZStack {
            WebcamPreviewRepresentable(session: session)
                .frame(width: dim, height: dim)
                .clipShape(shape)
                .overlay(
                    shape.strokeBorder(Color.white.opacity(hovered ? 0.55 : 0.28), lineWidth: 2)
                )
                .shadow(color: .black.opacity(0.45), radius: 14, y: 6)

            if hovered {
                VStack {
                    Spacer()
                    HStack(spacing: 6) {
                        miniBtn(isCircle ? "squircle" : "circle", help: L("Đổi khung tròn/bo góc", "Toggle shape")) {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                settings.webcamShape = settings.webcamShape.toggled
                            }
                        }
                        miniBtn("arrow.up.left.and.arrow.down.right", help: L("Đổi kích thước", "Cycle size")) {
                            settings.webcamSize = settings.webcamSize.next
                        }
                        miniBtn("xmark", tint: .red, help: L("Tắt Webcam", "Close Webcam")) {
                            settings.showWebcam = false
                            WebcamOverlayController.shared.hide()
                        }
                    }
                    .padding(.bottom, 10)
                }
                .transition(.opacity)
            }
        }
        .frame(width: dim, height: dim)
        .onHover { inside in
            withAnimation(.easeInOut(duration: 0.15)) { hovered = inside }
        }
        .onDisappear { hovered = false }
    }

    private func miniBtn(_ symbol: String, tint: Color = .white, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.black.opacity(0.72)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.24), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(HoverPlain(scale: 1.06))
        .help(help)
    }
}

private struct AnyShapeCompat: InsettableShape {
    let isCircle: Bool
    var insetAmount: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: insetAmount, dy: insetAmount)
        if isCircle {
            return Circle().path(in: r)
        }
        return RoundedRectangle(cornerRadius: 24, style: .continuous).path(in: r)
    }

    func inset(by amount: CGFloat) -> AnyShapeCompat {
        var copy = self
        copy.insetAmount += amount
        return copy
    }
}

private final class NonActivatingOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class WebcamOverlayController {
    static let shared = WebcamOverlayController()

    private var panel: NonActivatingOverlayPanel?
    private var session: AVCaptureSession?
    private let sessionQueue = DispatchQueue(label: "com.supernotch.webcam.session", qos: .userInitiated)
    private var lastOrigin: CGPoint?
    private var sizeObs: AnyCancellable?

    var windowNumber: Int? { panel?.windowNumber }

    private init() {}

    func showIfAuthorized() {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        switch status {
        case .authorized:
            presentPanel()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                Task { @MainActor in
                    PermissionCenter.shared.refresh()
                    if granted && RecordingSettings.shared.showWebcam {
                        WebcamOverlayController.shared.presentPanel()
                    } else if !granted {
                        RecordingSettings.shared.showWebcam = false
                        AppDelegate.shared?.model.showTransient(.permissionRequired(.camera), seconds: 6.0)
                    }
                }
            }
        case .denied, .restricted:
            RecordingSettings.shared.showWebcam = false
            PermissionCenter.shared.refresh()
            AppDelegate.shared?.model.showTransient(.permissionRequired(.camera), seconds: 6.0)
        @unknown default:
            break
        }
    }

    func hide() {
        sizeObs?.cancel()
        sizeObs = nil
        if let p = panel {
            lastOrigin = p.frame.origin
            p.orderOut(nil)
            panel = nil
        }
        if let s = session {
            session = nil
            sessionQueue.async {
                if s.isRunning { s.stopRunning() }
            }
        }
    }

    func applySize(_ size: WebcamSize) {
        guard let p = panel else { return }
        let d = size.diameter
        let center = NSPoint(x: p.frame.midX, y: p.frame.midY)
        let newOrigin = NSPoint(x: center.x - d / 2, y: center.y - d / 2)
        p.setFrame(NSRect(origin: newOrigin, size: NSSize(width: d, height: d)), display: true, animate: true)
    }

    private func presentPanel() {
        if let existing = panel {
            existing.orderFrontRegardless()
            return
        }
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device) else {
            Diag.log("Không tìm thấy thiết bị Camera")
            return
        }

        let cap = AVCaptureSession()
        cap.beginConfiguration()
        cap.sessionPreset = .medium
        if cap.canAddInput(input) {
            cap.addInput(input)
        }
        cap.commitConfiguration()
        session = cap

        sessionQueue.async {
            if !cap.isRunning { cap.startRunning() }
        }

        let dim = RecordingSettings.shared.webcamSize.diameter
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main ?? NSScreen.screens.first
        let vf = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let fallbackOrigin = NSPoint(x: vf.minX + 28, y: vf.minY + 28)
        let origin: NSPoint
        if let saved = lastOrigin {
            let candidate = NSRect(origin: saved, size: NSSize(width: dim, height: dim))
            if let visibleTarget = NSScreen.screens.first(where: { $0.visibleFrame.intersects(candidate) })?.visibleFrame {
                origin = NSPoint(
                    x: min(max(saved.x, visibleTarget.minX + 8), visibleTarget.maxX - dim - 8),
                    y: min(max(saved.y, visibleTarget.minY + 8), visibleTarget.maxY - dim - 8)
                )
            } else {
                origin = fallbackOrigin
            }
        } else {
            origin = fallbackOrigin
        }
        let rect = NSRect(origin: origin, size: NSSize(width: dim, height: dim))

        let p = NonActivatingOverlayPanel(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.isMovableByWindowBackground = true
        p.hidesOnDeactivate = false
        p.contentView = NSHostingView(rootView: WebcamOverlayView(session: cap))
        p.orderFrontRegardless()
        panel = p

        sizeObs = RecordingSettings.shared.$webcamSize
            .dropFirst()
            .sink { [weak self] newSize in
                self?.applySize(newSize)
            }
    }
}

// MARK: - 2. Hiệu ứng Click chuột & Phím bấm HUD

private final class InputHUDCanvasView: NSView {
    private let pillLayer = CALayer()
    private let pillText = NSTextField(labelWithString: "")
    private var hideWork: DispatchWorkItem?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        pillLayer.backgroundColor = NSColor.black.withAlphaComponent(0.78).cgColor
        pillLayer.cornerRadius = 14
        pillLayer.borderWidth = 1
        pillLayer.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
        pillLayer.shadowColor = NSColor.black.cgColor
        pillLayer.shadowOpacity = 0.45
        pillLayer.shadowRadius = 10
        pillLayer.shadowOffset = CGSize(width: 0, height: -2)
        pillLayer.opacity = 0

        pillText.font = NSFont.systemFont(ofSize: 18, weight: .semibold)
        pillText.textColor = .white
        pillText.alignment = .center
        pillText.isBezeled = false
        pillText.drawsBackground = false

        layer?.insertSublayer(pillLayer, at: 0)
        addSubview(pillText)
        pillText.alphaValue = 0
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func spawnRipple(at localPoint: NSPoint, isRightClick: Bool) {
        guard let root = layer else { return }
        let color = (isRightClick ? NSColor.systemOrange : NSColor.systemBlue).cgColor
        let baseSize: CGFloat = 18
        let ring = CAShapeLayer()
        ring.frame = CGRect(x: localPoint.x - baseSize / 2, y: localPoint.y - baseSize / 2, width: baseSize, height: baseSize)
        ring.path = CGPath(ellipseIn: CGRect(origin: .zero, size: CGSize(width: baseSize, height: baseSize)), transform: nil)
        ring.fillColor = color.copy(alpha: 0.18)
        ring.strokeColor = color
        ring.lineWidth = 2.5

        root.addSublayer(ring)

        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 0.65
        scale.toValue = 2.8

        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = 0.95
        opacity.toValue = 0.0

        let group = CAAnimationGroup()
        group.animations = [scale, opacity]
        group.duration = 0.42
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        group.fillMode = .forwards
        group.isRemovedOnCompletion = false

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak ring] in
            ring?.removeFromSuperlayer()
        }
        ring.add(group, forKey: "ripple")
        CATransaction.commit()
    }

    func showKeystroke(_ text: String) {
        hideWork?.cancel()
        pillText.stringValue = text
        pillText.sizeToFit()
        let padX: CGFloat = 18
        let padY: CGFloat = 9
        let w = max(56, pillText.frame.width + padX * 2)
        let h = max(38, pillText.frame.height + padY * 2)
        let x = (bounds.width - w) / 2
        let y: CGFloat = 48

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pillLayer.frame = CGRect(x: x, y: y, width: w, height: h)
        pillLayer.opacity = 1
        CATransaction.commit()

        pillText.frame = CGRect(
            x: x + padX,
            y: y + (h - pillText.frame.height) / 2,
            width: w - padX * 2,
            height: pillText.frame.height
        )
        pillText.alphaValue = 1

        let wItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.24
                    self.pillText.animator().alphaValue = 0
                    self.pillLayer.opacity = 0
                }
            }
        }
        hideWork = wItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: wItem)
    }
}

@MainActor
final class InputOverlayController {
    static let shared = InputOverlayController()

    private var panels: [(screen: NSScreen, panel: NonActivatingOverlayPanel, canvas: InputHUDCanvasView)] = []
    private var monitors: [Any] = []
    private var showClicks = false
    private var showKeys = false

    var windowNumbers: Set<Int> {
        Set(panels.map { $0.panel.windowNumber })
    }

    private init() {}

    func start(showClicks: Bool, showKeys: Bool) {
        stop()
        self.showClicks = showClicks
        self.showKeys = showKeys && AXIsProcessTrusted()
        guard self.showClicks || self.showKeys else { return }

        for screen in NSScreen.screens {
            let p = NonActivatingOverlayPanel(
                contentRect: screen.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.ignoresMouseEvents = true
            p.level = .statusBar
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            p.hidesOnDeactivate = false

            let canvas = InputHUDCanvasView(frame: CGRect(origin: .zero, size: screen.frame.size))
            p.contentView = canvas
            p.setFrame(screen.frame, display: false)
            p.orderFrontRegardless()
            panels.append((screen, p, canvas))
        }

        if self.showClicks {
            let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
            if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in
                let pt = NSEvent.mouseLocation
                let isRight = (e.type == .rightMouseDown)
                MainActor.assumeIsolated { self?.emitRipple(globalPoint: pt, isRight: isRight) }
            }) { monitors.append(m) }
            if let m = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in
                let pt = NSEvent.mouseLocation
                let isRight = (e.type == .rightMouseDown)
                MainActor.assumeIsolated { self?.emitRipple(globalPoint: pt, isRight: isRight) }
                return e
            }) { monitors.append(m) }
        }

        if self.showKeys {
            if let m = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown], handler: { [weak self] e in
                guard let label = Self.formatKeystroke(e) else { return }
                let pt = NSEvent.mouseLocation
                MainActor.assumeIsolated { self?.emitKeystroke(label, globalPoint: pt) }
            }) { monitors.append(m) }
        }
    }

    func stop() {
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors.removeAll()
        for entry in panels { entry.panel.orderOut(nil) }
        panels.removeAll()
        showClicks = false
        showKeys = false
    }

    private func emitRipple(globalPoint: NSPoint, isRight: Bool) {
        guard showClicks else { return }
        guard let entry = panels.first(where: { $0.screen.frame.contains(globalPoint) }) ?? panels.first else { return }
        let local = NSPoint(x: globalPoint.x - entry.screen.frame.minX, y: globalPoint.y - entry.screen.frame.minY)
        entry.canvas.spawnRipple(at: local, isRightClick: isRight)
    }

    private func emitKeystroke(_ label: String, globalPoint: NSPoint) {
        guard showKeys else { return }
        guard let entry = panels.first(where: { $0.screen.frame.contains(globalPoint) }) ?? panels.first else { return }
        entry.canvas.showKeystroke(label)
    }

    private nonisolated static func formatKeystroke(_ event: NSEvent) -> String? {
        if event.isARepeat { return nil }
        let flags = event.modifierFlags.intersection([.control, .option, .shift, .command])
        var parts: [String] = []
        if flags.contains(.control) { parts.append("⌃") }
        if flags.contains(.option) { parts.append("⌥") }
        if flags.contains(.shift) { parts.append("⇧") }
        if flags.contains(.command) { parts.append("⌘") }

        let keyName: String
        switch Int(event.keyCode) {
        case kVK_Space: keyName = "Space"
        case kVK_Return, kVK_ANSI_KeypadEnter: keyName = "⏎"
        case kVK_Delete: keyName = "⌫"
        case kVK_ForwardDelete: keyName = "⌦"
        case kVK_Escape: keyName = "Esc"
        case kVK_Tab: keyName = "⇥"
        case kVK_UpArrow: keyName = "↑"
        case kVK_DownArrow: keyName = "↓"
        case kVK_LeftArrow: keyName = "←"
        case kVK_RightArrow: keyName = "→"
        case kVK_F1: keyName = "F1"
        case kVK_F2: keyName = "F2"
        case kVK_F3: keyName = "F3"
        case kVK_F4: keyName = "F4"
        case kVK_F5: keyName = "F5"
        case kVK_F6: keyName = "F6"
        case kVK_F7: keyName = "F7"
        case kVK_F8: keyName = "F8"
        case kVK_F9: keyName = "F9"
        case kVK_F10: keyName = "F10"
        case kVK_F11: keyName = "F11"
        case kVK_F12: keyName = "F12"
        default:
            let ch = (event.charactersIgnoringModifiers ?? "").trimmingCharacters(in: .controlCharacters)
            guard !ch.isEmpty else { return nil }
            if flags.isEmpty && ch.count == 1 {
                // Chỉ hiện tổ hợp có phím tắt hoặc phím đặc biệt để tránh lộ thao tác gõ mật khẩu/văn bản thường.
                return nil
            }
            keyName = ch.uppercased()
        }
        parts.append(keyName)
        return parts.joined(separator: " ")
    }
}

// MARK: - 3. Khung viền đánh dấu vùng đang quay

@MainActor
final class RegionBorderOverlay {
    static let shared = RegionBorderOverlay()

    private var panel: NonActivatingOverlayPanel?

    private init() {}

    func show(appKitRect: CGRect) {
        hide()
        let pad: CGFloat = 4
        let frame = appKitRect.insetBy(dx: -pad, dy: -pad)
        let p = NonActivatingOverlayPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.level = .screenSaver
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.hidesOnDeactivate = false

        let host = NSView(frame: CGRect(origin: .zero, size: frame.size))
        host.wantsLayer = true
        let border = CAShapeLayer()
        let inner = CGRect(origin: .zero, size: frame.size).insetBy(dx: 1.5, dy: 1.5)
        border.path = CGPath(roundedRect: inner, cornerWidth: 6, cornerHeight: 6, transform: nil)
        border.fillColor = NSColor.clear.cgColor
        border.strokeColor = NSColor.systemRed.withAlphaComponent(0.88).cgColor
        border.lineWidth = 2
        border.lineDashPattern = [6, 4]
        host.layer?.addSublayer(border)

        p.contentView = host
        p.setFrame(frame, display: true)
        p.orderFrontRegardless()
        panel = p
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}
