// Super Notch — Kéo cửa sổ lên Tai thỏ để thả vào vùng xếp nhanh (Drag-to-Notch Window Snap Zones).
//
// Tái sử dụng hoàn toàn WindowLayout, WindowSnap.apply(_:toPID:matchingBounds:on:model:),
// WindowSnap.cocoaRect(for:on:) và TilesGlyph từ Sources/Windows.swift cùng DesignSystem.swift.
// Không tạo thêm global mouse monitor trùng lặp — nhận sự kiện trực tiếp từ NotchController.

import AppKit
import Combine
import QuartzCore
import SwiftUI

// MARK: - Bộ điều khiển kéo-thả cửa sổ lên Tai thỏ

@MainActor
final class WindowDragSnapController: ObservableObject {
    static let shared = WindowDragSnapController()

    nonisolated static let defaultsKey = "dragToNotchSnap"

    /// Toàn bộ 16 kiểu xếp cửa sổ đồng bộ 1:1 với tab Cửa sổ trên Tai thỏ (`WindowLayout.rows`, 2 hàng × 8 cột).
    nonisolated static var zoneRows: [[WindowLayout]] { WindowLayout.rows }

    // MARK: Thông số hình học khay thả (Single Source of Truth cho cả UI và hit-test)

    nonisolated static let columnsPerRow: Int = 8
    nonisolated static let rowCount: Int = 2
    nonisolated static let slotWidth: CGFloat = 66
    nonisolated static let slotHeight: CGFloat = 46
    nonisolated static let slotSpacing: CGFloat = 6
    nonisolated static let rowSpacing: CGFloat = 6
    nonisolated static let trayPaddingH: CGFloat = 10
    nonisolated static let trayPaddingV: CGFloat = 9

    nonisolated static let trayWidth: CGFloat =
        CGFloat(columnsPerRow) * slotWidth
        + CGFloat(max(0, columnsPerRow - 1)) * slotSpacing
        + 2 * trayPaddingH

    nonisolated static let trayHeight: CGFloat =
        CGFloat(rowCount) * slotHeight
        + CGFloat(max(0, rowCount - 1)) * rowSpacing
        + 2 * trayPaddingV

    /// Lề trong suốt xung quanh khay bên trong NSPanel để đổ bóng & scale 1.04× không bị cắt mép.
    nonisolated static let panelPadH: CGFloat = 24
    nonisolated static let panelPadTop: CGFloat = 14
    nonisolated static let panelPadBottom: CGFloat = 28

    /// Bật/tắt tính năng kéo cửa sổ lên Tai thỏ (đọc từ `Prefs.dragToNotchSnap`).
    /// Khối Cửa sổ tắt thì luôn false (tuỳ chọn giữ nguyên): mỗi lần bấm chuột không hỏi danh sách cửa sổ
    /// (`CGWindowListCopyWindowInfo`), không theo dõi kéo, không mở khay.
    var isEnabled: Bool {
        get { Prefs.dragToNotchSnap && FeatureCenter.shared.isEnabled(.windows) }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.defaultsKey)
            if !newValue { cancel() }
        }
    }

    @Published private(set) var isShowingTray: Bool = false
    @Published private(set) var hoveredZone: WindowLayout? = nil

    // MARK: Trạng thái theo dõi kéo cửa sổ

    private var trackedWindowID: CGWindowID = 0
    private var trackedPID: pid_t = 0
    private var startBounds: CGRect = .zero
    private var latestBounds: CGRect? = nil
    private var mouseDownLoc: NSPoint = .zero
    /// Đã bấm chuột, chưa kéo đủ xa để dò cửa sổ.
    private var pendingLookup = false
    private var confirmedWindowDrag: Bool = false
    private var lastCheckTime: TimeInterval = 0
    /// Lúc con trỏ bắt đầu chạm vùng tai thỏ (kéo cửa sổ). Đủ `SnapTrayRules.notchDwell` giây mới mở khay.
    private var notchEnteredAt: TimeInterval?
    private var dwellWork: DispatchWorkItem?

    private var activeScreen: NSScreen? = nil
    private var trayCardRect: CGRect = .zero
    private var previewScreenFrame: CGRect = .zero
    private var pendingApplyTask: Task<Void, Never>? = nil

    // MARK: Cửa sổ nổi không chiếm focus

    private var trayPanel: SnapOverlayPanel?
    private var previewPanel: SnapOverlayPanel?
    private let previewState = SnapPreviewState()
    private var trayAnimToken: Int = 0
    private var previewAnimToken: Int = 0

    private init() {}

    // MARK: Hook sự kiện chuột từ NotchController

    func handleMouseDown(at mouseLoc: NSPoint) {
        resetTrackingState()
        hideTray(immediate: true)

        guard isEnabled, Access.trusted else { return }
        // Mỗi cú bấm chỉ ghi chỗ bấm; danh sách cửa sổ chỉ hỏi khi chuột thật sự kéo đi (xem `lookUpWindow`).
        mouseDownLoc = mouseLoc
        pendingLookup = true
    }

    /// Tìm cửa sổ dưới con trỏ lúc vừa kéo quá ngưỡng. Kéo cửa sổ thì cửa sổ đi theo con trỏ nên dò ở chỗ con trỏ hiện tại
    /// (chỗ bấm có thể đã nằm ngoài cửa sổ), và lấy chỗ này làm mốc so độ dịch chuyển cho khớp với vị trí cửa sổ vừa đọc.
    private func lookUpWindow(at mouseLoc: NSPoint) {
        let primaryMaxY = NSScreen.screens.first?.frame.maxY ?? 0
        let quartzPt = CGPoint(x: mouseLoc.x, y: primaryMaxY - mouseLoc.y)

        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return }

        let myPID = getpid()
        for info in list {
            guard (info[kCGWindowLayer as String] as? NSNumber)?.intValue == 0 else { continue }
            let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0
            guard alpha > 0 else { continue }
            guard let bd = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: bd as CFDictionary),
                  bounds.width >= 120,
                  bounds.height >= 80,
                  bounds.contains(quartzPt) else { continue }
            guard let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value else { continue }
            // Bấm trúng cửa sổ thường của chính Super Notch (Cài đặt, Trình sửa ảnh…): không theo dõi cửa sổ phía sau.
            if pid == myPID { return }
            guard let windowNumber = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  windowNumber != 0 else { continue }

            trackedWindowID = windowNumber
            trackedPID = pid
            startBounds = bounds
            latestBounds = bounds
            mouseDownLoc = mouseLoc
            return
        }
    }

    func handleMouseDragged(at mouseLoc: NSPoint, notchRect: CGRect, screen: NSScreen, model: NotchModel) {
        guard isEnabled, !model.expanded else {
            if trackedWindowID != 0 || pendingLookup || isShowingTray { cancel() }
            return
        }
        if pendingLookup {
            guard hypot(mouseLoc.x - mouseDownLoc.x, mouseLoc.y - mouseDownLoc.y) >= 6 else { return }
            pendingLookup = false
            lookUpWindow(at: mouseLoc)
        }
        guard trackedWindowID != 0 else { return }
        guard (NSEvent.pressedMouseButtons & 1) != 0 else {
            cancel()
            return
        }

        if !confirmedWindowDrag {
            let mouseDX = mouseLoc.x - mouseDownLoc.x
            let mouseDY = -(mouseLoc.y - mouseDownLoc.y) // Toạ độ Quartz: Y đi xuống
            guard hypot(mouseDX, mouseDY) >= 6 else { return }

            let now = ProcessInfo.processInfo.systemUptime
            guard now - lastCheckTime >= 0.03 else { return }
            lastCheckTime = now

            guard let cur = windowBounds(for: trackedWindowID) else { return }
            // Chỉ xác nhận là kéo cửa sổ thật khi đủ 3 điều kiện (loại bỏ hoàn toàn kéo bôi đen chữ, thanh cuộn, slider và resize):
            // 1. Gốc cửa sổ thực sự dịch chuyển >= 4pt
            let originMoved = abs(cur.minX - startBounds.minX) >= 4 || abs(cur.minY - startBounds.minY) >= 4
            // 2. Kích thước không đổi (không phải đang kéo giãn cạnh/góc cửa sổ)
            let sizeUnchanged = abs(cur.width - startBounds.width) < 2 && abs(cur.height - startBounds.height) < 2
            // 3. Cửa sổ di chuyển bám theo con trỏ chuột
            let trackError = hypot((cur.minX - startBounds.minX) - mouseDX, (cur.minY - startBounds.minY) - mouseDY)
            guard originMoved && sizeUnchanged && trackError < 34 else { return }

            confirmedWindowDrag = true
            latestBounds = cur
        }

        let screenFrame = screen.frame

        if !isShowingTray {
            // Chỉ mở khay khi con trỏ thật sự chạm tai thỏ và giữ ở đó một chút: kéo cửa sổ qua mép trên
            // rồi thả (rất hay gặp) thì không được hiện khay, càng không được tự xếp cửa sổ.
            guard SnapTrayRules.pointerOnNotch(mouseLoc, notchRect: notchRect, screenFrame: screenFrame) else {
                clearDwell()
                return
            }
            let now = ProcessInfo.processInfo.systemUptime
            if notchEnteredAt == nil {
                notchEnteredAt = now
                scheduleDwellCheck(on: screen, notchRect: notchRect)
            }
            guard SnapTrayRules.dwellReached(since: notchEnteredAt, now: now) else { return }
            clearDwell()
            showTray(on: screen, notchRect: notchRect)
        } else {
            let expectedCard = computedTrayCardRect(on: screen, notchRect: notchRect)
            if !SnapTrayRules.keepsTrayOpen(mouseLoc, trayRect: expectedCard, screenFrame: screenFrame) {
                hideTray(immediate: false)
                return
            }
            if activeScreen?.frame != screen.frame || trayCardRect != expectedCard {
                showTray(on: screen, notchRect: notchRect)
            }
        }

        let nextZone: WindowLayout? = hitTestZone(at: mouseLoc)
        updateHoveredZone(nextZone, on: screen)
    }

    func handleMouseUp(at mouseLoc: NSPoint, model: NotchModel) {
        guard trackedWindowID != 0 || isShowingTray else { return }

        // Chỉ xếp khi con trỏ nằm trong một ô lúc thả. Thả ra ngoài ô thì cửa sổ ở nguyên chỗ người dùng đặt.
        var capture: (pid: pid_t, layout: WindowLayout, screen: NSScreen, bounds: CGRect?)?
        if isShowingTray, let layout = hitTestZone(at: mouseLoc), let screen = activeScreen, trackedPID != 0 {
            let freshBounds = (trackedWindowID != 0 ? windowBounds(for: trackedWindowID) : nil) ?? latestBounds
            capture = (trackedPID, layout, screen, freshBounds)
        }

        cancel()

        guard let snap = capture else { return }
        pendingApplyTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 75_000_000)
            guard !Task.isCancelled else { return }
            self?.pendingApplyTask = nil
            WindowSnap.apply(
                snap.layout,
                toPID: snap.pid,
                matchingBounds: snap.bounds,
                on: snap.screen,
                model: model
            )
        }
    }

    func cancel() {
        pendingApplyTask?.cancel()
        pendingApplyTask = nil
        resetTrackingState()
        hideTray(immediate: true)
    }

    /// Giải phóng toàn bộ cửa sổ nổi khi thoát app.
    func tearDown() {
        cancel()
        trayPanel?.close()
        trayPanel = nil
        previewPanel?.close()
        previewPanel = nil
    }

    // MARK: Tính toán hình học & Hit-test

    private func resetTrackingState() {
        trackedWindowID = 0
        trackedPID = 0
        startBounds = .zero
        latestBounds = nil
        mouseDownLoc = .zero
        pendingLookup = false
        confirmedWindowDrag = false
        lastCheckTime = 0
        clearDwell()
    }

    private func clearDwell() {
        dwellWork?.cancel()
        dwellWork = nil
        notchEnteredAt = nil
    }

    /// Chuột đứng yên trên tai thỏ thì không có thêm sự kiện kéo nào: hẹn giờ để mở khay đúng lúc đủ thời gian giữ.
    private func scheduleDwellCheck(on screen: NSScreen, notchRect: CGRect) {
        dwellWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.dwellElapsed(on: screen, notchRect: notchRect) }
        }
        dwellWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + SnapTrayRules.notchDwell + 0.02, execute: work)
    }

    private func dwellElapsed(on screen: NSScreen, notchRect: CGRect) {
        dwellWork = nil
        guard isEnabled, trackedWindowID != 0, confirmedWindowDrag, !isShowingTray,
              (NSEvent.pressedMouseButtons & 1) != 0,
              AppDelegate.shared?.model.expanded != true else { clearDwell(); return }
        let mouse = NSEvent.mouseLocation
        guard SnapTrayRules.pointerOnNotch(mouse, notchRect: notchRect, screenFrame: screen.frame),
              SnapTrayRules.dwellReached(since: notchEnteredAt, now: ProcessInfo.processInfo.systemUptime) else {
            clearDwell()
            return
        }
        clearDwell()
        showTray(on: screen, notchRect: notchRect)
    }

    private func windowBounds(for windowID: CGWindowID) -> CGRect? {
        guard let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], windowID) as? [[String: Any]],
              let first = list.first,
              let bd = first[kCGWindowBounds as String] as? NSDictionary,
              let rect = CGRect(dictionaryRepresentation: bd as CFDictionary) else {
            return nil
        }
        return rect
    }

    /// Khung thẻ khay thả theo toạ độ Cocoa: căn giữa ngang màn hình, nằm ngay dưới Tai thỏ / thanh menu
    /// của chính `screen` (đúng trên mọi màn hình rời / MacBook tai thỏ), tránh tranh chấp `y == maxY` của macOS Sequoia.
    private func computedTrayCardRect(on screen: NSScreen, notchRect: CGRect) -> CGRect {
        let menuBarH = max(screen.frame.maxY - screen.visibleFrame.maxY, 0)
        let topBar = max(screen.safeAreaInsets.top, menuBarH, 32)
        let topY = screen.frame.maxY - topBar - 8
        return CGRect(
            x: (screen.frame.midX - Self.trayWidth / 2).rounded(),
            y: (topY - Self.trayHeight).rounded(),
            width: Self.trayWidth,
            height: Self.trayHeight
        )
    }

    /// Ô thả đang nằm dưới con trỏ (nil nếu con trỏ ở ngoài mọi ô, kể cả phần đệm quanh khay).
    private func hitTestZone(at point: NSPoint) -> WindowLayout? {
        guard !trayCardRect.isEmpty,
              let cell = SnapTrayRules.cell(at: point, trayRect: trayCardRect) else { return nil }
        let rows = Self.zoneRows
        guard rows.indices.contains(cell.row), rows[cell.row].indices.contains(cell.column) else { return nil }
        return rows[cell.row][cell.column]
    }

    // MARK: Hiển thị khay thả & lớp xem trước

    private func ensureTrayPanel(frame: CGRect) -> SnapOverlayPanel {
        if let existing = trayPanel { return existing }
        let panel = SnapOverlayPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.sharingType = .none
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 4)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let hosting = NSHostingView(rootView: SnapZonesTrayView(controller: self))
        hosting.sizingOptions = []
        hosting.autoresizingMask = [.width, .height]
        hosting.frame = CGRect(origin: .zero, size: frame.size)
        panel.contentView = hosting
        trayPanel = panel
        return panel
    }

    private func ensurePreviewPanel(frame: CGRect) -> SnapOverlayPanel {
        if let existing = previewPanel { return existing }
        let panel = SnapOverlayPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.sharingType = .none
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let hosting = NSHostingView(rootView: SnapDropPreviewView(state: previewState))
        hosting.sizingOptions = []
        hosting.autoresizingMask = [.width, .height]
        hosting.frame = CGRect(origin: .zero, size: frame.size)
        panel.contentView = hosting
        previewPanel = panel
        return panel
    }

    private func showTray(on screen: NSScreen, notchRect: CGRect) {
        trayAnimToken += 1
        activeScreen = screen
        trayCardRect = computedTrayCardRect(on: screen, notchRect: notchRect)

        let panelFrame = CGRect(
            x: trayCardRect.minX - Self.panelPadH,
            y: trayCardRect.minY - Self.panelPadBottom,
            width: trayCardRect.width + 2 * Self.panelPadH,
            height: trayCardRect.height + Self.panelPadTop + Self.panelPadBottom
        )
        let panel = ensureTrayPanel(frame: panelFrame)
        if panel.frame != panelFrame {
            panel.setFrame(panelFrame, display: true)
        }

        if !isShowingTray {
            isShowingTray = true
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        } else if panel.alphaValue < 1 {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        }
    }

    private func hideTray(immediate: Bool) {
        // Khay chưa hiện thì khỏi làm gì: mỗi cú bấm chuột (và `cancel()` lúc tai thỏ ẩn) đều gọi tới đây.
        guard isShowingTray || trayPanel?.isVisible == true else { return }
        trayAnimToken += 1
        let token = trayAnimToken

        if isShowingTray {
            isShowingTray = false
        }
        if hoveredZone != nil {
            withAnimation(HoverAnim.interactive) {
                hoveredZone = nil
            }
        }
        activeScreen = nil
        trayCardRect = .zero
        hidePreview(immediate: immediate)

        guard let panel = trayPanel else { return }
        if immediate {
            panel.alphaValue = 0
            panel.orderOut(nil)
        } else if panel.isVisible {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.14
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self, self.trayAnimToken == token else { return }
                    self.trayPanel?.orderOut(nil)
                }
            })
        }
    }

    private func updateHoveredZone(_ next: WindowLayout?, on screen: NSScreen) {
        let sameZone = (hoveredZone == next)
        let sameScreen = (previewScreenFrame == screen.frame)
        guard !sameZone || (next != nil && !sameScreen) else { return }

        if !sameZone {
            withAnimation(HoverAnim.interactive) {
                hoveredZone = next
            }
        }

        if let layout = next {
            showPreview(for: layout, on: screen)
        } else {
            hidePreview(immediate: false)
        }
    }

    private func showPreview(for layout: WindowLayout, on screen: NSScreen) {
        guard let targetRect = WindowSnap.cocoaRect(for: layout, on: screen) else {
            hidePreview(immediate: true)
            return
        }

        previewAnimToken += 1
        previewScreenFrame = screen.frame
        previewState.layout = layout

        let panel = ensurePreviewPanel(frame: targetRect)
        let wasVisible = panel.isVisible && panel.alphaValue >= 0.05

        if !wasVisible {
            panel.setFrame(targetRect, display: true)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        } else {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
                panel.animator().setFrame(targetRect, display: true)
            }
        }
    }

    private func hidePreview(immediate: Bool) {
        previewAnimToken += 1
        let token = previewAnimToken
        previewScreenFrame = .zero

        guard let panel = previewPanel else { return }
        if immediate {
            panel.alphaValue = 0
            panel.orderOut(nil)
        } else if panel.isVisible {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.12
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self, self.previewAnimToken == token else { return }
                    self.previewPanel?.orderOut(nil)
                }
            })
        }
    }
}

// MARK: - Luật mở khay & chọn ô (hàm thuần, có kiểm thử)

enum SnapTrayRules {
    /// Vùng chạm rộng thêm hai bên so với vùng rê chuột của tai thỏ.
    nonisolated static let notchSideMargin: CGFloat = 24
    /// Giữ con trỏ trên tai thỏ ít nhất chừng này giây thì khay mới mở.
    nonisolated static let notchDwell: TimeInterval = 0.25
    /// Con trỏ ra xa khay quá chừng này thì khay đóng.
    nonisolated static let keepMargin: CGFloat = 30
    /// Chừa ít điểm phía trên mép màn hình: dí chuột sát mép thì toạ độ có thể bằng hoặc hơn mép trên một chút.
    nonisolated static let topSlack: CGFloat = 4

    /// Vùng con trỏ phải chạm để mở khay (toạ độ Cocoa, tính trên `screenFrame`).
    /// `notchRect` là vùng rê chuột của tai thỏ (đã chừa 6 pt phía dưới): cạnh dưới của nó cách mép trên màn hình đúng
    /// "chiều cao tai thỏ + 6 pt", rộng ra hai bên thêm `notchSideMargin`. Căn theo giữa màn hình nên dùng được cho màn hình khác.
    nonisolated static func notchTouchRect(notchRect: CGRect, screenFrame: CGRect) -> CGRect {
        let depth = max(notchRect.height - 2, 0) // vùng rê chuột cao hơn mép màn hình 2 pt
        return CGRect(
            x: screenFrame.midX - notchRect.width / 2 - notchSideMargin,
            y: screenFrame.maxY - depth,
            width: notchRect.width + 2 * notchSideMargin,
            height: depth + topSlack
        )
    }

    nonisolated static func pointerOnNotch(_ p: CGPoint, notchRect: CGRect, screenFrame: CGRect) -> Bool {
        let r = notchTouchRect(notchRect: notchRect, screenFrame: screenFrame)
        return p.x >= r.minX && p.x <= r.maxX && p.y >= r.minY && p.y <= r.maxY
    }

    nonisolated static func dwellReached(since start: TimeInterval?, now: TimeInterval) -> Bool {
        guard let start else { return false }
        return now - start >= notchDwell
    }

    /// Khay còn mở khi con trỏ trong khay + `keepMargin`. Vùng kéo lên tận mép trên: con trỏ vẫn đang ở tai thỏ thì không đóng.
    nonisolated static func keepsTrayOpen(_ p: CGPoint, trayRect: CGRect, screenFrame: CGRect) -> Bool {
        p.x >= trayRect.minX - keepMargin && p.x <= trayRect.maxX + keepMargin
            && p.y >= trayRect.minY - keepMargin && p.y <= screenFrame.maxY + topSlack
    }

    /// Ô (hàng 0 ở trên, cột 0 bên trái) chứa con trỏ. Các ô liền nhau chia đôi khe giữa chúng; phần đệm quanh khay không thuộc ô nào.
    nonisolated static func cell(at p: CGPoint, trayRect: CGRect) -> (row: Int, column: Int)? {
        typealias G = WindowDragSnapController
        let cols = G.columnsPerRow, rows = G.rowCount
        let gridMinX = trayRect.minX + G.trayPaddingH
        let gridMaxX = gridMinX + CGFloat(cols) * G.slotWidth + CGFloat(cols - 1) * G.slotSpacing
        let gridMaxY = trayRect.maxY - G.trayPaddingV
        let gridMinY = gridMaxY - CGFloat(rows) * G.slotHeight - CGFloat(rows - 1) * G.rowSpacing
        guard p.x >= gridMinX, p.x <= gridMaxX, p.y >= gridMinY, p.y <= gridMaxY else { return nil }
        let column = Int(((p.x - gridMinX + G.slotSpacing / 2) / (G.slotWidth + G.slotSpacing)).rounded(.down))
        let row = Int(((gridMaxY - p.y + G.rowSpacing / 2) / (G.slotHeight + G.rowSpacing)).rounded(.down))
        return (min(max(row, 0), rows - 1), min(max(column, 0), cols - 1))
    }
}

// MARK: - Cửa sổ nổi không chiếm tiêu điểm

private final class SnapOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
private final class SnapPreviewState: ObservableObject {
    @Published var layout: WindowLayout = .maximize
}

// MARK: - Giao diện khay 16 vùng xếp đồng bộ tab Cửa sổ

private struct SnapZonesTrayView: View {
    @ObservedObject var controller: WindowDragSnapController

    var body: some View {
        VStack(spacing: WindowDragSnapController.rowSpacing) {
            ForEach(Array(WindowDragSnapController.zoneRows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: WindowDragSnapController.slotSpacing) {
                    ForEach(row) { layout in
                        SnapZoneSlotView(
                            layout: layout,
                            isHovered: controller.hoveredZone == layout
                        )
                    }
                }
            }
        }
        .padding(.horizontal, WindowDragSnapController.trayPaddingH)
        .padding(.vertical, WindowDragSnapController.trayPaddingV)
        .frame(
            width: WindowDragSnapController.trayWidth,
            height: WindowDragSnapController.trayHeight
        )
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.black.opacity(0.92))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.45), radius: 14, x: 0, y: 6)
        .padding(.top, WindowDragSnapController.panelPadTop)
        .padding(.bottom, WindowDragSnapController.panelPadBottom)
        .padding(.horizontal, WindowDragSnapController.panelPadH)
    }
}

private struct SnapZoneSlotView: View {
    let layout: WindowLayout
    let isHovered: Bool

    var body: some View {
        VStack(spacing: 4) {
            if let unit = layout.unit {
                TilesGlyph(
                    slots: [unit],
                    width: 26,
                    height: 17,
                    tint: isHovered ? .white : Tab.windows.tint
                )
            } else {
                Image(systemName: "rectangle.portrait.and.arrow.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isHovered ? .white : Tab.windows.tint)
                    .frame(width: 26, height: 17)
            }
            Text(layout.shortDropTitle)
                .font(.system(size: 9.5, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(isHovered ? NotchPalette.textPrimary : NotchPalette.textSecondary)
        }
        .frame(
            width: WindowDragSnapController.slotWidth,
            height: WindowDragSnapController.slotHeight
        )
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(isHovered ? Tab.windows.tint.opacity(0.28) : Color.white.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(
                    isHovered ? Tab.windows.tint.opacity(0.8) : Color.white.opacity(0.08),
                    lineWidth: 1
                )
        )
        .shadow(
            color: isHovered ? Tab.windows.tint.opacity(0.28) : .clear,
            radius: isHovered ? 8 : 0,
            y: isHovered ? 1 : 0
        )
        .scaleEffect(isHovered ? 1.04 : 1.0)
        .animation(HoverAnim.interactive, value: isHovered)
    }
}

// MARK: - Giao diện lớp xem trước vùng thả

private struct SnapDropPreviewView: View {
    @ObservedObject var state: SnapPreviewState

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Tab.windows.tint.opacity(0.16))
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(.ultraThinMaterial.opacity(0.45))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Tab.windows.tint.opacity(0.75), lineWidth: 2)
                )
                .shadow(color: Color.black.opacity(0.22), radius: 14, y: 4)

            HStack(spacing: 8) {
                if let unit = state.layout.unit {
                    TilesGlyph(slots: [unit], width: 24, height: 16, tint: .white)
                } else {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                }
                Text(state.layout.title)
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundStyle(NotchPalette.textPrimary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.black.opacity(0.84))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Tab.windows.tint.opacity(0.58), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.4), radius: 10, y: 3)
        }
        .padding(6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
