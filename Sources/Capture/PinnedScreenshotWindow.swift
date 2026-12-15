// Super Notch — Cửa sổ Ghim ảnh nổi (Pin Screenshot) luôn trên cùng, thu phóng & chỉnh độ mờ bằng cuộn chuột.

import AppKit
import Carbon.HIToolbox
import SwiftUI

private final class PinnedImagePanel: NSPanel {
    var onEscape: (() -> Void)?
    var onScrollZoom: ((CGFloat, Bool) -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if Int(event.keyCode) == kVK_Escape {
            onEscape?()
            return
        }
        super.keyDown(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        let delta = event.scrollingDeltaY
        guard abs(delta) > 0.01 else {
            super.scrollWheel(with: event)
            return
        }
        let isOption = event.modifierFlags.contains(.option)
        let norm = event.hasPreciseScrollingDeltas ? delta * 0.004 : delta * 0.04
        onScrollZoom?(norm, isOption)
    }
}

@MainActor
private final class PinnedPanelState: ObservableObject {
    @Published var shot: CapturedScreenshot
    @Published var scale: CGFloat = 1.0
    @Published var opacity: Double = 1.0
    @Published var hovered = false

    init(shot: CapturedScreenshot) {
        self.shot = shot
    }
}

@MainActor
private final class PinnedPanelController {
    let id: UUID
    let panel: PinnedImagePanel
    let state: PinnedPanelState
    private var baseLogicalSize: CGSize

    private static func logicalSize(for shot: CapturedScreenshot) -> CGSize {
        let rawSize = shot.image.size.width > 10 && shot.image.size.height > 10
            ? shot.image.size
            : CGSize(width: max(40, shot.pixelSize.width / 2), height: max(40, shot.pixelSize.height / 2))

        // Giới hạn kích thước khởi tạo gọn gàng theo đúng tỉ lệ ảnh (tối đa 520x420)
        let maxW: CGFloat = 520
        let maxH: CGFloat = 420
        let fit = min(1.0, min(maxW / max(rawSize.width, 1), maxH / max(rawSize.height, 1)))
        let w = (rawSize.width * fit).rounded()
        let h = (rawSize.height * fit).rounded()
        let minDim = min(w, h)
        if minDim > 0 && minDim < 90 {
            let up = min(90 / minDim, min(maxW / max(w, 1), maxH / max(h, 1)))
            return CGSize(width: max(40, (w * up).rounded()), height: max(40, (h * up).rounded()))
        }
        return CGSize(width: max(40, w), height: max(40, h))
    }

    init(shot: CapturedScreenshot, onClose: @escaping @MainActor (UUID) -> Void) {
        self.id = shot.id
        self.state = PinnedPanelState(shot: shot)
        self.baseLogicalSize = Self.logicalSize(for: shot)

        let mouse = NSEvent.mouseLocation
        let screenFrame = NSScreen.screens.first(where: { $0.frame.contains(mouse) })?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? CGRect(x: 100, y: 100, width: 1200, height: 800)
        let origin = CGPoint(
            x: screenFrame.midX - baseLogicalSize.width / 2,
            y: screenFrame.midY - baseLogicalSize.height / 2
        )

        let p = PinnedImagePanel(
            contentRect: CGRect(origin: origin, size: baseLogicalSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.isMovableByWindowBackground = true
        p.hidesOnDeactivate = false
        p.sharingType = Prefs.hideFloatingFromScreenSharing ? .none : .readOnly
        self.panel = p

        let root = PinnedScreenshotView(state: state, onEdit: { [weak self] in
            guard let self else { return }
            ScreenshotEditorManager.shared.open(self.state.shot)
        }, onCopy: { [weak self] in
            guard let self else { return }
            CaptureEngine.shared.copyToClipboard(self.state.shot)
        }, onClose: { [weak self] in
            guard let self else { return }
            onClose(self.id)
        })

        let hosting = NSHostingView(rootView: root)
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        p.contentView = hosting

        p.onEscape = { [weak self] in
            guard let self else { return }
            onClose(self.id)
        }
        p.onScrollZoom = { [weak self] delta, isOpacity in
            self?.handleScroll(delta: delta, isOpacity: isOpacity)
        }

        p.orderFrontRegardless()
    }

    func update(shot: CapturedScreenshot) {
        let newBase = Self.logicalSize(for: shot)
        state.shot = shot
        if abs(newBase.width - baseLogicalSize.width) > 0.5 || abs(newBase.height - baseLogicalSize.height) > 0.5 {
            baseLogicalSize = newBase
            let cur = panel.frame
            let newW = (newBase.width * state.scale).rounded()
            let newH = (newBase.height * state.scale).rounded()
            panel.setFrame(CGRect(x: cur.midX - newW / 2, y: cur.midY - newH / 2, width: newW, height: newH), display: true)
        }
    }

    func close() {
        panel.orderOut(nil)
        panel.close()
    }

    private func handleScroll(delta: CGFloat, isOpacity: Bool) {
        if isOpacity {
            state.opacity = min(1.0, max(0.25, state.opacity + Double(delta)))
            return
        }
        let nextScale = min(2.5, max(0.35, state.scale * (1.0 + delta)))
        guard abs(nextScale - state.scale) > 0.002 else { return }
        state.scale = nextScale
        let cur = panel.frame
        let newW = max(56, (baseLogicalSize.width * nextScale).rounded())
        let newH = max(56, (baseLogicalSize.height * nextScale).rounded())
        let nextFrame = CGRect(
            x: cur.midX - newW / 2,
            y: cur.midY - newH / 2,
            width: newW,
            height: newH
        )
        panel.setFrame(nextFrame, display: true)
    }
}

private struct PinnedScreenshotView: View {
    @ObservedObject var state: PinnedPanelState
    let onEdit: () -> Void
    let onCopy: () -> Void
    let onClose: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Image(nsImage: state.shot.image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(state.hovered ? 0.45 : 0.2), lineWidth: 1)
                )
                .opacity(state.opacity)

            if state.hovered {
                HStack(spacing: 4) {
                    Text("\(Int((state.scale * 100).rounded()))%" + (state.opacity < 0.99 ? " · \(Int((state.opacity * 100).rounded()))%" : ""))
                        .font(.system(size: 10, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.black.opacity(0.65)))

                    Spacer(minLength: 4)

                    miniButton("pencil", help: L("Chỉnh sửa", "Edit"), action: onEdit)
                    miniButton("doc.on.doc", help: L("Sao chép", "Copy"), action: onCopy)
                    miniButton("xmark", tint: .red, help: L("Đóng (Esc)", "Close (Esc)"), action: onClose)
                }
                .padding(8)
                .transition(.opacity)
            }
        }
        .onHover { inside in
            withAnimation(HoverAnim.micro) {
                state.hovered = inside
            }
        }
        .onDisappear { state.hovered = false }
        .help(L("Kéo để di chuyển · Cuộn chuột để phóng to/thu nhỏ · ⌥ + cuộn để chỉnh độ mờ",
                "Drag to move · Scroll to zoom · ⌥ + Scroll to adjust opacity"))
    }

    private func miniButton(_ symbol: String, tint: Color = .white, help: String, action: @escaping () -> Void) -> some View {
        NotchMiniIconButton(
            symbol: symbol,
            size: 24,
            iconSize: 10.5,
            foreground: tint,
            tint: tint == .white ? nil : tint,
            overlay: true,
            help: help,
            action: action
        )
    }
}

@MainActor
final class PinnedScreenshotManager {
    static let shared = PinnedScreenshotManager()
    private var panels: [UUID: PinnedPanelController] = [:]

    func pin(_ shot: CapturedScreenshot) {
        if let existing = panels[shot.id] {
            existing.update(shot: shot)
            existing.panel.orderFrontRegardless()
            return
        }
        let ctrl = PinnedPanelController(shot: shot) { [weak self] id in
            self?.unpin(id: id)
        }
        panels[shot.id] = ctrl
    }

    func updateIfPinned(_ shot: CapturedScreenshot) {
        panels[shot.id]?.update(shot: shot)
    }

    func unpin(id: UUID) {
        panels[id]?.close()
        panels.removeValue(forKey: id)
    }

    func closeAll() {
        for ctrl in panels.values { ctrl.close() }
        panels.removeAll()
    }

    func syncSharingType() {
        let type: NSWindow.SharingType = Prefs.hideFloatingFromScreenSharing ? .none : .readOnly
        for ctrl in panels.values {
            ctrl.panel.sharingType = type
        }
    }
}
