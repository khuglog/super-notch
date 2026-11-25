// Super Notch — Cửa sổ PiP (Picture-in-Picture) trực tiếp cho màn hình thật & màn hình ảo (ScreenCaptureKit + AVSampleBufferDisplayLayer).

import AppKit
@preconcurrency import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
@preconcurrency import ScreenCaptureKit
import SwiftUI

private final class PiPLayerView: NSView {
    let displayLayer = AVSampleBufferDisplayLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        displayLayer.videoGravity = .resizeAspect
        layer?.addSublayer(displayLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        displayLayer.frame = bounds
        CATransaction.commit()
    }
}

private struct PiPVideoRepresentable: NSViewRepresentable {
    let view: PiPLayerView
    func makeNSView(context: Context) -> PiPLayerView { view }
    func updateNSView(_ nsView: PiPLayerView, context: Context) {}
}

private final class PiPStreamOutput: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private weak var displayLayer: AVSampleBufferDisplayLayer?
    var onError: (@Sendable (Error) -> Void)?

    init(displayLayer: AVSampleBufferDisplayLayer) {
        self.displayLayer = displayLayer
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen,
              CMSampleBufferIsValid(sampleBuffer),
              CMSampleBufferGetImageBuffer(sampleBuffer) != nil,
              let layer = displayLayer else { return }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
           let first = attachments.first,
           let statusRaw = first[.status] as? Int,
           let status = SCFrameStatus(rawValue: statusRaw),
           status != .complete {
            return
        }

        if let cfArr = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: true),
           CFArrayGetCount(cfArr) > 0,
           let rawDict = CFArrayGetValueAtIndex(cfArr, 0) {
            let dict = unsafeBitCast(rawDict, to: CFMutableDictionary.self)
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
        }

        let renderer = layer.sampleBufferRenderer
        if renderer.status == .failed {
            renderer.flush()
        }
        renderer.enqueue(sampleBuffer)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onError?(error)
    }
}

private struct PiPWindowContentView: View {
    let title: String
    let videoView: PiPLayerView
    @Binding var opacity: Double
    let onCycleOpacity: () -> Void
    let onCycleSize: () -> Void
    let onClose: () -> Void
    @State private var hovered = false

    var body: some View {
        ZStack(alignment: .top) {
            PiPVideoRepresentable(view: videoView)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            if hovered {
                HStack(spacing: 6) {
                    HStack(spacing: 4) {
                        Circle().fill(Color.cyan).frame(width: 6, height: 6)
                        Text(title)
                            .font(.system(size: 10.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.black.opacity(0.72)))

                    Spacer(minLength: 4)

                    miniBtn("circle.lefthalf.filled", help: L("Đổi độ mờ (\(Int((opacity * 100).rounded()))%)", "Cycle opacity (\(Int((opacity * 100).rounded()))%)"), action: onCycleOpacity)
                    miniBtn("arrow.up.left.and.arrow.down.right", help: L("Đổi kích thước cửa sổ PiP", "Cycle PiP window size"), action: onCycleSize)
                    miniBtn("xmark", tint: .red, help: L("Đóng PiP", "Close PiP"), action: onClose)
                }
                .padding(8)
                .foregroundStyle(.white)
                .transition(.opacity)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(hovered ? 0.45 : 0.18), lineWidth: 1)
        )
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

@MainActor
private final class PiPPanelSession: NSObject, NSWindowDelegate {
    let displayID: CGDirectDisplayID
    let panel: NSPanel
    let layerView: PiPLayerView
    let outputQueue = DispatchQueue(label: "com.hungnguyen719.supernotch.pip.video", qos: .userInteractive)
    var stream: SCStream?
    var output: PiPStreamOutput?
    var aspectRatio: CGFloat = 16.0 / 9.0
    private var currentOpacity: Double = 1.0
    private var sizeStep = 1
    private var isClosed = false
    private var captureTask: Task<Void, Never>?
    private let onClosed: (PiPPanelSession) -> Void

    init(displayID: CGDirectDisplayID, name: String, aspect: CGFloat, onClosed: @escaping (PiPPanelSession) -> Void) {
        self.displayID = displayID
        self.aspectRatio = max(0.5, min(aspect, 3.6))
        self.onClosed = onClosed
        self.layerView = PiPLayerView(frame: .zero)

        let initW: CGFloat = 420
        let initH = max(180, (initW / self.aspectRatio).rounded())
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 100, y: 100, width: 1440, height: 900)
        let origin = NSPoint(x: visible.maxX - initW - 24, y: visible.minY + 24)

        let p = NSPanel(
            contentRect: NSRect(origin: origin, size: NSSize(width: initW, height: initH)),
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false
        )
        p.isFloatingPanel = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        p.isMovableByWindowBackground = true
        p.aspectRatio = NSSize(width: self.aspectRatio * 100, height: 100)
        p.minSize = NSSize(width: 240, height: 140)
        p.maxSize = NSSize(width: 1100, height: 800)
        self.panel = p

        super.init()
        p.delegate = self
        rebuildRootView(title: name)
        p.orderFrontRegardless()
    }

    private func rebuildRootView(title: String) {
        let opacityBinding = Binding<Double>(
            get: { [weak self] in self?.currentOpacity ?? 1.0 },
            set: { [weak self] val in self?.currentOpacity = val }
        )
        let root = PiPWindowContentView(
            title: title,
            videoView: layerView,
            opacity: opacityBinding,
            onCycleOpacity: { [weak self] in
                guard let self else { return }
                let steps = [1.0, 0.82, 0.58]
                let idx = steps.firstIndex(where: { abs($0 - self.currentOpacity) < 0.05 }) ?? 0
                self.currentOpacity = steps[(idx + 1) % steps.count]
                self.panel.alphaValue = self.currentOpacity
            },
            onCycleSize: { [weak self] in
                self?.cycleSize()
            },
            onClose: { [weak self] in
                self?.close()
            }
        )
        panel.contentView = NSHostingView(rootView: root)
    }

    private func cycleSize() {
        let widths: [CGFloat] = [320, 460, 640]
        sizeStep = (sizeStep + 1) % widths.count
        let newW = widths[sizeStep]
        let newH = max(140, (newW / aspectRatio).rounded())
        var frame = panel.frame
        let maxX = frame.maxX
        let minY = frame.minY
        frame.size = NSSize(width: newW, height: newH)
        frame.origin.x = maxX - newW
        frame.origin.y = minY
        panel.setFrame(frame, display: true, animate: true)
    }

    func startCapture() {
        guard !isClosed else { return }
        captureTask?.cancel()
        captureTask = Task { [weak self] in
            guard let self, !Task.isCancelled, !self.isClosed else { return }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                guard !Task.isCancelled, !self.isClosed else { return }
                guard let scDisplay = content.displays.first(where: { $0.displayID == self.displayID }) else {
                    self.close()
                    return
                }
                let wn = self.panel.windowNumber
                let exclude = wn > 0 ? content.windows.filter { $0.windowID == CGWindowID(wn) } : []
                let filter = SCContentFilter(display: scDisplay, excludingWindows: exclude)
                let cfg = SCStreamConfiguration()
                let targetW = min(1920, max(640, scDisplay.width))
                let ratio = Double(max(1, scDisplay.height)) / Double(max(1, scDisplay.width))
                cfg.width = targetW & ~1
                cfg.height = max(2, Int((Double(targetW) * ratio).rounded()) & ~1)
                cfg.minimumFrameInterval = CMTime(value: 1, timescale: 30)
                cfg.showsCursor = true
                cfg.queueDepth = 3

                let out = PiPStreamOutput(displayLayer: self.layerView.displayLayer)
                out.onError = { [weak self] _ in
                    Task { @MainActor in self?.close() }
                }
                let scStream = SCStream(filter: filter, configuration: cfg, delegate: out)
                try scStream.addStreamOutput(out, type: .screen, sampleHandlerQueue: self.outputQueue)
                try await scStream.startCapture()
                guard !Task.isCancelled, !self.isClosed else {
                    try? await scStream.stopCapture()
                    return
                }
                self.output = out
                self.stream = scStream
            } catch {
                guard !Task.isCancelled, !self.isClosed else { return }
                PermissionCenter.shared.refresh()
                if !PermissionCenter.shared.screenRecordingGranted {
                    AppDelegate.shared?.model.showTransient(.permissionRequired(.screenRecording), seconds: 6.0)
                }
                self.close()
            }
        }
    }

    func stopCapture() {
        captureTask?.cancel()
        captureTask = nil
        let sc = stream
        stream = nil
        output = nil
        if let sc {
            Task { try? await sc.stopCapture() }
        }
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        stopCapture()
        panel.delegate = nil
        panel.orderOut(nil)
        panel.close()
        onClosed(self)
    }

    func windowWillClose(_ notification: Notification) {
        guard !isClosed else { return }
        isClosed = true
        stopCapture()
        panel.delegate = nil
        onClosed(self)
    }
}

@MainActor
final class DisplayPiPManager: ObservableObject {
    static let shared = DisplayPiPManager()

    @Published private(set) var activeDisplayIDs: Set<CGDirectDisplayID> = []
    private var sessions: [CGDirectDisplayID: PiPPanelSession] = [:]

    private init() {}

    func togglePiP(for displayID: CGDirectDisplayID, name: String) {
        if sessions[displayID] != nil {
            closePiP(for: displayID)
        } else {
            openPiP(for: displayID, name: name)
        }
    }

    func openPiP(for displayID: CGDirectDisplayID, name: String) {
        if let existing = sessions[displayID] {
            existing.panel.orderFrontRegardless()
            return
        }
        let bounds = CGDisplayBounds(displayID)
        let aspect = bounds.height > 0 ? bounds.width / bounds.height : (16.0 / 9.0)
        let session = PiPPanelSession(displayID: displayID, name: name, aspect: aspect) { [weak self] closedSession in
            guard let self else { return }
            if self.sessions[closedSession.displayID] === closedSession {
                self.sessions.removeValue(forKey: closedSession.displayID)
                self.activeDisplayIDs = Set(self.sessions.keys)
            }
        }
        sessions[displayID] = session
        activeDisplayIDs = Set(sessions.keys)
        session.startCapture()
    }

    func retainOnly(displayIDs activeIDs: Set<CGDirectDisplayID>) {
        let staleIDs = sessions.keys.filter { !activeIDs.contains($0) }
        for did in staleIDs {
            closePiP(for: did)
        }
    }

    func closePiP(for displayID: CGDirectDisplayID) {
        guard let session = sessions.removeValue(forKey: displayID) else { return }
        session.close()
        activeDisplayIDs = Set(sessions.keys)
    }

    func closeAll() {
        let all = Array(sessions.values)
        sessions.removeAll()
        activeDisplayIDs = []
        for s in all { s.close() }
    }
}
