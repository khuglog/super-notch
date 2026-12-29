// Super Notch — mục Cửa sổ (trong tab Màn hình ⌃⇧8): chỉnh nhanh cửa sổ của app đang dùng (nửa, góc, ⅓, ⅔, phóng to, giữa,
// sang màn hình kế bên) và xếp nhiều app cùng lúc (2 app, 3 app, 3 cột, 4 góc, xếp hết), giống menu
// "Lấp đầy & sắp xếp" ở nút xanh của macOS nhưng bấm một lần là xong, chạy cả trên macOS 14.
//
// Cách làm: quyền Trợ năng (AXUIElement) để đọc / đặt vị trí và cỡ cửa sổ. Thứ tự cửa sổ trước sau lấy từ
// CGWindowList (chỉ đọc chủ cửa sổ và khung, không đọc tên cửa sổ nên không cần quyền Ghi màn hình).
// Không gán phím cho từng kiểu: macOS 15 trở lên đã có Fn + ⌃ + mũi tên để xếp cửa sổ, tránh trùng.

import AppKit
import SwiftUI

// MARK: - Kiểu xếp

/// Chỉnh một cửa sổ (của app đang dùng).
enum WindowLayout: String, CaseIterable, Identifiable {
    case left, right, top, bottom, topLeft, topRight, bottomLeft, bottomRight
    case leftThird, centerThird, rightThird, leftTwoThirds, rightTwoThirds, maximize, center, nextScreen
    var id: String { rawValue }

    var title: String {
        switch self {
        case .left: return L("Nửa trái", "Left half")
        case .right: return L("Nửa phải", "Right half")
        case .top: return L("Nửa trên", "Top half")
        case .bottom: return L("Nửa dưới", "Bottom half")
        case .topLeft: return L("Góc trên trái", "Top left")
        case .topRight: return L("Góc trên phải", "Top right")
        case .bottomLeft: return L("Góc dưới trái", "Bottom left")
        case .bottomRight: return L("Góc dưới phải", "Bottom right")
        case .leftThird: return L("⅓ trái", "Left ⅓")
        case .centerThird: return L("⅓ giữa", "Center ⅓")
        case .rightThird: return L("⅓ phải", "Right ⅓")
        case .leftTwoThirds: return L("⅔ trái", "Left ⅔")
        case .rightTwoThirds: return L("⅔ phải", "Right ⅔")
        case .maximize: return L("Phóng to", "Maximize")
        case .center: return L("Giữa màn hình", "Center")
        case .nextScreen: return L("Sang màn hình kế bên", "Next display")
        }
    }

    /// Nhãn ngắn gọn vừa khít 1 dòng trên khay kéo-thả 2×8 dưới Tai thỏ.
    var shortDropTitle: String {
        switch self {
        case .left: return L("Trái", "Left")
        case .right: return L("Phải", "Right")
        case .top: return L("Trên", "Top")
        case .bottom: return L("Dưới", "Bottom")
        case .topLeft: return L("Trên trái", "Top L")
        case .topRight: return L("Trên phải", "Top R")
        case .bottomLeft: return L("Dưới trái", "Bot L")
        case .bottomRight: return L("Dưới phải", "Bot R")
        case .leftThird: return L("⅓ trái", "Left ⅓")
        case .centerThird: return L("⅓ giữa", "Mid ⅓")
        case .rightThird: return L("⅓ phải", "Right ⅓")
        case .leftTwoThirds: return L("⅔ trái", "Left ⅔")
        case .rightTwoThirds: return L("⅔ phải", "Right ⅔")
        case .maximize: return L("Phóng to", "Max")
        case .center: return L("Ở giữa", "Center")
        case .nextScreen: return L("Màn kế", "Next")
        }
    }

    /// Vùng trên màn hình, gốc ở góc trên bên trái, đơn vị 0…1.
    var unit: CGRect? {
        let t: CGFloat = 1.0 / 3
        switch self {
        case .left: return CGRect(x: 0, y: 0, width: 0.5, height: 1)
        case .right: return CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        case .top: return CGRect(x: 0, y: 0, width: 1, height: 0.5)
        case .bottom: return CGRect(x: 0, y: 0.5, width: 1, height: 0.5)
        case .topLeft: return CGRect(x: 0, y: 0, width: 0.5, height: 0.5)
        case .topRight: return CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)
        case .bottomLeft: return CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5)
        case .bottomRight: return CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
        case .leftThird: return CGRect(x: 0, y: 0, width: t, height: 1)
        case .centerThird: return CGRect(x: t, y: 0, width: t, height: 1)
        case .rightThird: return CGRect(x: 2 * t, y: 0, width: t, height: 1)
        case .leftTwoThirds: return CGRect(x: 0, y: 0, width: 2 * t, height: 1)
        case .rightTwoThirds: return CGRect(x: t, y: 0, width: 2 * t, height: 1)
        case .maximize: return CGRect(x: 0, y: 0, width: 1, height: 1)
        case .center: return CGRect(x: 0.15, y: 0.1, width: 0.7, height: 0.8)
        case .nextScreen: return nil
        }
    }

    static let rows: [[WindowLayout]] = [
        [.left, .right, .top, .bottom, .topLeft, .topRight, .bottomLeft, .bottomRight],
        [.leftThird, .centerThird, .rightThird, .leftTwoThirds, .rightTwoThirds, .maximize, .center, .nextScreen],
    ]

    var hotAction: HotAction {
        switch self {
        case .left: return .winLeft
        case .right: return .winRight
        case .top: return .winTop
        case .bottom: return .winBottom
        case .topLeft: return .winTopLeft
        case .topRight: return .winTopRight
        case .bottomLeft: return .winBottomLeft
        case .bottomRight: return .winBottomRight
        case .leftThird: return .winLeftThird
        case .centerThird: return .winCenterThird
        case .rightThird: return .winRightThird
        case .leftTwoThirds: return .winLeftTwoThirds
        case .rightTwoThirds: return .winRightTwoThirds
        case .maximize: return .winMaximize
        case .center: return .winCenter
        case .nextScreen: return .winNextScreen
        }
    }
}

/// Xếp chồng (cascade): mọi cửa sổ cùng cỡ với "Ở giữa" (⌘⌥C), dịch đều nhau từ góc trên-trái tới góc dưới-phải
/// để trải hết khoảng trống của màn hình. Ô 0 (cửa sổ dùng gần nhất) nằm dưới-phải, trên cùng, hiện trọn;
/// các cửa sổ cũ hơn ló thanh tiêu đề ở phía trên-trái để bấm chọn.
enum CascadeMath {
    static func slots(_ n: Int, size: CGSize) -> [CGRect] {
        guard n > 0 else { return [] }
        let freeX = max(0, 1 - size.width), freeY = max(0, 1 - size.height)
        guard n > 1 else { return [CGRect(x: freeX / 2, y: freeY / 2, width: size.width, height: size.height)] }
        let sx = freeX / CGFloat(n - 1), sy = freeY / CGFloat(n - 1)
        return (0..<n).map { k in
            let p = CGFloat(n - 1 - k)
            return CGRect(x: p * sx, y: p * sy, width: size.width, height: size.height)
        }
    }
}

/// Xếp nhiều cửa sổ cùng lúc (tính theo cửa sổ, 2 cửa sổ Finder là 2). Cửa sổ dùng gần nhất vào ô đầu (trái / trên).
enum MultiLayout: String, CaseIterable, Identifiable {
    case twoSide, twoStack, threeMain, threeColumns, threeRows, fourGrid, all, cascade
    var id: String { rawValue }

    var title: String {
        switch self {
        case .twoSide: return L("2 cạnh nhau", "2 side by side")
        case .twoStack: return L("2 trên dưới", "2 stacked")
        case .threeMain: return L("1 lớn 2 nhỏ", "1 large 2 small")
        case .threeColumns: return L("3 cột dọc", "3 columns")
        case .threeRows: return L("3 hàng ngang", "3 rows")
        case .fourGrid: return L("4 góc", "4 corners")
        case .all: return L("Xếp hết", "Tile all")
        case .cascade: return L("Xếp chồng", "Cascade")
        }
    }

    /// Số cửa sổ cần; nil = mọi cửa sổ đang mở trên màn hình (tối đa 9).
    var count: Int? {
        switch self {
        case .twoSide, .twoStack: return 2
        case .threeMain, .threeColumns, .threeRows: return 3
        case .fourGrid: return 4
        case .all, .cascade: return nil
        }
    }

    /// Kiểu đè lên nhau (chỉ Xếp chồng): hình minh hoạ cần viền để tách từng cửa sổ.
    var overlaps: Bool { self == .cascade }

    func slots(_ n: Int) -> [CGRect] {
        let t: CGFloat = 1.0 / 3
        switch self {
        case .twoSide: return [CGRect(x: 0, y: 0, width: 0.5, height: 1), CGRect(x: 0.5, y: 0, width: 0.5, height: 1)]
        case .twoStack: return [CGRect(x: 0, y: 0, width: 1, height: 0.5), CGRect(x: 0, y: 0.5, width: 1, height: 0.5)]
        case .threeMain: return [CGRect(x: 0, y: 0, width: 0.5, height: 1), CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5),
                                 CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)]
        case .threeColumns: return [CGRect(x: 0, y: 0, width: t, height: 1), CGRect(x: t, y: 0, width: t, height: 1),
                                    CGRect(x: 2 * t, y: 0, width: t, height: 1)]
        case .threeRows: return [CGRect(x: 0, y: 0, width: 1, height: t), CGRect(x: 0, y: t, width: 1, height: t),
                                 CGRect(x: 0, y: 2 * t, width: 1, height: t)]
        case .fourGrid: return [CGRect(x: 0, y: 0, width: 0.5, height: 0.5), CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5),
                                CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5), CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)]
        case .all: return Self.grid(n)
        case .cascade: return CascadeMath.slots(n, size: WindowLayout.center.unit?.size ?? CGSize(width: 0.7, height: 0.8))
        }
    }

    /// Lưới cho n cửa sổ: số cột ≈ căn bậc hai, hàng cuối thiếu thì các ô kéo rộng ra cho kín.
    static func grid(_ n: Int) -> [CGRect] {
        guard n > 0 else { return [] }
        let cols = Int(ceil(sqrt(Double(n))))
        let rows = Int(ceil(Double(n) / Double(cols)))
        var out: [CGRect] = []
        for r in 0..<rows {
            let inRow = r == rows - 1 ? n - cols * (rows - 1) : cols
            for c in 0..<inRow {
                out.append(CGRect(x: CGFloat(c) / CGFloat(inRow), y: CGFloat(r) / CGFloat(rows),
                                  width: 1 / CGFloat(inRow), height: 1 / CGFloat(rows)))
            }
        }
        return out
    }

    /// Hình minh hoạ (Xếp hết vẽ 6 ô, Xếp chồng vẽ 3 cửa sổ).
    var glyphSlots: [CGRect] {
        switch self {
        case .all: return slots(6)
        case .cascade: return slots(3)
        default: return slots(count ?? 6)
        }
    }

    var hotAction: HotAction {
        switch self {
        case .twoSide: return .winMultiTwoSide
        case .twoStack: return .winMultiTwoStack
        case .threeMain: return .winMultiThreeMain
        case .threeColumns: return .winMultiThreeColumns
        case .threeRows: return .winMultiThreeRows
        case .fourGrid: return .winMultiFourGrid
        case .all: return .winMultiAll
        case .cascade: return .winMultiCascade
        }
    }
}

// MARK: - Chỉnh cửa sổ

@MainActor
enum WindowSnap {
    /// Khung cũ của các cửa sổ vừa chỉnh (nút Trả lại). Bấm nhiều kiểu liên tiếp thì vẫn giữ khung gốc ban đầu.
    private static var undo: [(window: AXUIElement, frame: CGRect)] = []
    /// Khung Super Notch vừa đặt: cửa sổ còn đúng khung này nghĩa là người dùng chưa tự kéo lại.
    private static var applied: [(window: AXUIElement, frame: CGRect)] = []

    private struct Move {
        let window: AXUIElement
        let current: CGRect
        let target: CGRect
    }

    /// Đặt thời gian chờ chung cho mọi lệnh Trợ năng của Super Notch (cả cửa sổ con), một lần.
    private static let timeoutOnce: Void = {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.5)
    }()

    private static var didPromptThisRun = false

    private static func reportStatus(_ text: String, model m: NotchModel, isPermission: Bool = false) {
        m.flashToolStatus(text)
        if !m.expanded {
            if isPermission {
                m.showTransient(.permissionRequired(.accessibility), seconds: 8.0)
            } else {
                m.showTransient(
                    .message(symbol: "macwindow", title: L("Sắp xếp cửa sổ", "Window Snap"), detail: text),
                    seconds: 3.0
                )
            }
        }
    }

    private static func ensureTrusted(_ m: NotchModel) -> Bool {
        _ = timeoutOnce
        guard Access.trusted else {
            if !didPromptThisRun {
                didPromptThisRun = true
                PermissionCenter.shared.promptAccessibilityOnly(collapseNotch: true)
            }
            reportStatus(
                L("Cần quyền Trợ năng (nếu đã bật, bấm Đặt lại quyền) · Cài đặt → Quyền riêng tư & Bảo mật → Trợ năng",
                  "Needs Accessibility (if already on, click Reset access) · Settings → Privacy & Security → Accessibility"),
                model: m,
                isPermission: true
            )
            return false
        }
        return true
    }

    /// Cửa sổ đang dùng (của app đang được chọn, không phải Super Notch).
    private static func frontWindow(_ m: NotchModel) -> AXUIElement? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid(),
              let win = focusedWindow(app.processIdentifier) else {
            reportStatus(L("Không thấy cửa sổ nào của app đang dùng", "No window found for the current app"), model: m)
            return nil
        }
        if bool(win, "AXFullScreen") {
            reportStatus(L("Cửa sổ đang toàn màn hình, thoát toàn màn hình trước nha", "The window is full screen, exit full screen first"), model: m)
            return nil
        }
        return win
    }

    static func apply(_ layout: WindowLayout, model m: NotchModel) {
        guard ensureTrusted(m), let win = frontWindow(m), let current = frame(of: win) else { return }
        var target: CGRect
        if layout == .nextScreen {
            let screens = NSScreen.screens
            guard screens.count > 1, let from = screen(for: current), let i = screens.firstIndex(of: from) else {
                reportStatus(L("Chỉ có một màn hình", "There is only one display"), model: m)
                return
            }
            let a = axVisible(from), b = axVisible(screens[(i + 1) % screens.count])
            guard a.width > 0, a.height > 0, b.width > 0, b.height > 0 else { return }
            // Giữ tỉ lệ vị trí và cỡ so với màn hình cũ, kẹp gọn trong màn hình đích.
            let rx = (current.minX - a.minX) / a.width, ry = (current.minY - a.minY) / a.height
            let w = min(current.width / a.width, 1) * b.width
            let h = min(current.height / a.height, 1) * b.height
            let x = min(max(b.minX + rx * b.width, b.minX), max(b.minX, b.maxX - w))
            let y = min(max(b.minY + ry * b.height, b.minY), max(b.minY, b.maxY - h))
            target = CGRect(x: x, y: y, width: w, height: h).integral
        } else {
            guard let unit = layout.unit, let s = screen(for: current) else { return }
            target = place(unit, in: axVisible(s))
        }
        commit([Move(window: win, current: current, target: target)])
        Diag.log("Cửa sổ: \(layout.rawValue) · \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "")")
    }

    /// Khung mục tiêu theo toạ độ Cocoa (gốc dưới-trái) để vẽ lớp xem trước khi kéo cửa sổ lên Tai thỏ.
    static func cocoaRect(for layout: WindowLayout, on screen: NSScreen) -> CGRect? {
        let h = primaryHeight
        if layout == .nextScreen {
            let screens = NSScreen.screens
            guard screens.count > 1, let idx = screens.firstIndex(where: { $0.frame == screen.frame }) else { return nil }
            let targetScreen = screens[(idx + 1) % screens.count]
            let axTarget = axVisible(targetScreen)
            return CGRect(x: axTarget.minX, y: h - axTarget.maxY, width: axTarget.width, height: axTarget.height)
        }
        guard let unit = layout.unit else { return nil }
        let axTarget = place(unit, in: axVisible(screen))
        return CGRect(x: axTarget.minX, y: h - axTarget.maxY, width: axTarget.width, height: axTarget.height)
    }

    /// Xếp một cửa sổ cụ thể (theo PID & khung gần khớp) vào bố cục `layout` trên màn hình `screen`.
    static func apply(_ layout: WindowLayout, toPID pid: pid_t, matchingBounds quartzBounds: CGRect?, on screen: NSScreen, model m: NotchModel) {
        guard ensureTrusted(m) else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        var targetWin: AXUIElement?
        if let qb = quartzBounds {
            var bestDist: CGFloat = 120
            for w in axWindows(for: pid) {
                guard isStandard(w), !bool(w, "AXFullScreen"), let f = frame(of: w) else { continue }
                let dist = hypot(f.minX - qb.minX, f.minY - qb.minY) + hypot(f.width - qb.width, f.height - qb.height)
                if dist < bestDist {
                    bestDist = dist
                    targetWin = w
                }
            }
        }
        if targetWin == nil {
            targetWin = focusedWindow(pid)
        }
        guard let win = targetWin, !bool(win, "AXFullScreen"), let current = frame(of: win) else { return }

        let target: CGRect
        if layout == .nextScreen {
            let screens = NSScreen.screens
            guard screens.count > 1,
                  let idx = screens.firstIndex(where: { $0.frame == screen.frame }) ?? screens.firstIndex(where: { $0 == Self.screen(for: current) }) else {
                reportStatus(L("Chỉ có một màn hình", "There is only one display"), model: m)
                return
            }
            let a = axVisible(screens[idx]), b = axVisible(screens[(idx + 1) % screens.count])
            guard a.width > 0, a.height > 0, b.width > 0, b.height > 0 else { return }
            let rx = (current.minX - a.minX) / a.width, ry = (current.minY - a.minY) / a.height
            let w = min(current.width / a.width, 1) * b.width
            let h = min(current.height / a.height, 1) * b.height
            let x = min(max(b.minX + rx * b.width, b.minX), max(b.minX, b.maxX - w))
            let y = min(max(b.minY + ry * b.height, b.minY), max(b.minY, b.maxY - h))
            target = CGRect(x: x, y: y, width: w, height: h).integral
        } else {
            guard let unit = layout.unit else { return }
            target = place(unit, in: axVisible(screen))
        }
        commit([Move(window: win, current: current, target: target)])
        Diag.log("Kéo-thả cửa sổ: \(layout.rawValue) · pid \(pid)")
    }

    static func arrange(_ layout: MultiLayout, model m: NotchModel) {
        guard ensureTrusted(m) else { return }
        let all = visibleWindows()
        guard let first = all.first, let s = screen(for: first.bounds) else {
            reportStatus(L("Không thấy cửa sổ nào đang mở", "No open windows found"), model: m)
            return
        }
        let limit = layout.count ?? 9
        var picked: [(AXUIElement, CGRect)] = []
        var axCache: [pid_t: [AXUIElement]] = [:]
        for c in all where screen(for: c.bounds) == s {
            let list = axCache[c.pid] ?? {
                let fetched = axWindows(for: c.pid)
                axCache[c.pid] = fetched
                return fetched
            }()
            // Tính theo cửa sổ, không theo app: 2 cửa sổ Finder là 2 ô. Cửa sổ trên cùng (dùng gần nhất) xếp trước.
            guard let ax = axWindow(pid: c.pid, bounds: c.bounds, cached: list), isStandard(ax), !bool(ax, "AXFullScreen") else { continue }
            // Hai cửa sổ chồng khít nhau có thể trỏ về cùng một cửa sổ: bỏ bản trùng.
            if picked.contains(where: { CFEqual($0.0, ax) }) { continue }
            picked.append((ax, c.bounds))
            if picked.count == limit { break }
        }
        if let need = layout.count, picked.count < need {
            reportStatus(L("Cần \(need) cửa sổ đang mở trên màn hình này, đang thấy \(picked.count)", "Needs \(need) open windows on this display, found \(picked.count)"), model: m)
            return
        }
        guard picked.count >= (layout.count == nil ? 2 : 1) else {
            reportStatus(L("Cần ít nhất 2 cửa sổ đang mở", "Needs at least 2 open windows"), model: m)
            return
        }
        let v = axVisible(s)
        let slots = layout.slots(picked.count)
        let moves = zip(picked, slots).map { Move(window: $0.0, current: $0.1, target: place($1, in: v)) }
        commit(moves)
        // Đưa các cửa sổ vừa xếp lên trên cửa sổ khác (không đổi app đang dùng); app gần nhất lên trên cùng.
        for mv in moves.reversed() { AXUIElementPerformAction(mv.window, kAXRaiseAction as CFString) }
        Diag.log("Cửa sổ: xếp \(layout.rawValue) · \(moves.count) cửa sổ")
    }

    static func restore(model m: NotchModel) {
        guard ensureTrusted(m) else { return }
        guard !undo.isEmpty else {
            reportStatus(L("Chưa chỉnh cửa sổ nào nên không có chỗ cũ để trả", "No window has been moved yet, nothing to restore"), model: m)
            return
        }
        for (w, f) in undo { set(w, f) }
        undo = []
        applied = []
    }

    static func minimize(model m: NotchModel) {
        guard ensureTrusted(m), let win = frontWindow(m) else { return }
        AXUIElementSetAttributeValue(win, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
    }

    private static func commit(_ moves: [Move]) {
        // Trả lại đưa về khung GỐC: cửa sổ nào còn đúng khung Super Notch vừa đặt (chưa bị kéo tay) thì giữ khung gốc
        // đã nhớ; cửa sổ mới hoặc đã bị kéo thì nhớ khung hiện tại. Cửa sổ của lần trước còn nguyên thì vẫn giữ.
        func untouched(_ w: AXUIElement, _ current: CGRect) -> Bool {
            applied.contains { CFEqual($0.window, w) && near($0.frame, current) }
        }
        var newUndo: [(window: AXUIElement, frame: CGRect)] = []
        for mv in moves {
            if untouched(mv.window, mv.current), let old = undo.first(where: { CFEqual($0.window, mv.window) }) {
                newUndo.append(old)
            } else {
                newUndo.append((mv.window, mv.current))
            }
        }
        for old in undo where !moves.contains(where: { CFEqual($0.window, old.window) }) {
            if let cur = frame(of: old.window), untouched(old.window, cur) { newUndo.append(old) }
        }
        undo = newUndo
        applied.removeAll { a in !undo.contains { CFEqual($0.window, a.window) } }
        for mv in moves {
            set(mv.window, mv.target)
            applied.removeAll { CFEqual($0.window, mv.window) }
            if let real = frame(of: mv.window) { applied.append((mv.window, real)) }
        }
    }

    private static func place(_ unit: CGRect, in v: CGRect) -> CGRect {
        CGRect(x: v.minX + unit.minX * v.width, y: v.minY + unit.minY * v.height,
               width: unit.width * v.width, height: unit.height * v.height).integral
    }

    private static func near(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) + abs(a.minY - b.minY) + abs(a.width - b.width) + abs(a.height - b.height) < 6
    }

    // MARK: Danh sách cửa sổ

    private struct OnScreen {
        let pid: pid_t
        let bounds: CGRect
    }

    /// Cửa sổ thường đang hiện, từ trên xuống dưới (cửa sổ đang dùng đứng đầu).
    private static func visibleWindows() -> [OnScreen] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        let me = getpid()
        var out: [OnScreen] = []
        for w in list {
            guard (w[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let pid = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, pid != me,
                  let bd = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: bd as CFDictionary),
                  r.width >= 120, r.height >= 80 else { continue }
            if let a = (w[kCGWindowAlpha as String] as? NSNumber)?.doubleValue, a < 0.05 { continue }
            out.append(OnScreen(pid: pid, bounds: r))
        }
        return out
    }

    /// Đọc danh sách cửa sổ Trợ năng của một PID.
    private static func axWindows(for pid: pid_t) -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        // App đang treo thì đừng để Super Notch chờ theo (mặc định chờ tới 6 giây).
        AXUIElementSetMessagingTimeout(app, 0.5)
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &v) == .success,
              let list = v as? [AXUIElement] else { return [] }
        return list
    }

    /// Tìm cửa sổ Trợ năng khớp khung với cửa sổ trong danh sách.
    private static func axWindow(pid: pid_t, bounds: CGRect, cached: [AXUIElement]? = nil) -> AXUIElement? {
        let list = cached ?? axWindows(for: pid)
        var best: AXUIElement?
        var bestD = CGFloat.infinity
        for w in list {
            guard let f = frame(of: w) else { continue }
            let d = abs(f.minX - bounds.minX) + abs(f.minY - bounds.minY) + abs(f.width - bounds.width) + abs(f.height - bounds.height)
            if d < bestD { bestD = d; best = w }
        }
        return bestD < 10 ? best : nil
    }

    private static func isStandard(_ w: AXUIElement) -> Bool {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(w, kAXSubroleAttribute as CFString, &v) == .success, let s = v as? String else { return true }
        return s == (kAXStandardWindowSubrole as String)
    }

    // MARK: AX

    private static func focusedWindow(_ pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        // App đang treo thì đừng để Super Notch chờ theo (mặc định chờ tới 6 giây).
        AXUIElementSetMessagingTimeout(app, 0.5)
        for attr in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            var v: CFTypeRef?
            if AXUIElementCopyAttributeValue(app, attr as CFString, &v) == .success, let v,
               CFGetTypeID(v) == AXUIElementGetTypeID() {
                return (v as! AXUIElement)
            }
        }
        return nil
    }

    private static func bool(_ el: AXUIElement, _ attr: String) -> Bool {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success else { return false }
        return (v as? Bool) ?? false
    }

    /// Khung cửa sổ theo toạ độ Trợ năng (gốc góc trên trái màn hình chính, y đi xuống).
    private static func frame(of el: AXUIElement) -> CGRect? {
        var p: CFTypeRef?, s: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &p) == .success,
              AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &s) == .success,
              let p, let s, CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &point)
        AXValueGetValue(s as! AXValue, .cgSize, &size)
        return CGRect(origin: point, size: size)
    }

    private static func set(_ el: AXUIElement, _ r: CGRect) {
        var origin = r.origin, size = r.size
        guard let pv = AXValueCreate(.cgPoint, &origin), let sv = AXValueCreate(.cgSize, &size) else { return }

        // Trên Safari / Chrome / Electron, nếu AXEnhancedUserInterface đang bật = true,
        // macOS bật animation nội bộ và hay bỏ qua lệnh đặt kAXSizeAttribute (chỉ dời vị trí mà không đổi cỡ).
        // Tạm tắt AXEnhancedUserInterface trước khi đặt vị trí & kích thước.
        var pid: pid_t = 0
        var appEl: AXUIElement?
        var hadEnhancedUI = false
        if AXUIElementGetPid(el, &pid) == .success, pid != 0 {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.4)
            appEl = app
            var enhRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(app, "AXEnhancedUserInterface" as CFString, &enhRef) == .success,
               let b = enhRef as? Bool, b {
                hadEnhancedUI = true
                AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse)
            }
        }

        // Đặt cỡ -> vị trí -> cỡ -> vị trí để xử lý cả trường hợp thu nhỏ từ cửa sổ lớn lẫn mở rộng trên màn hình đích.
        AXUIElementSetAttributeValue(el, kAXSizeAttribute as CFString, sv)
        AXUIElementSetAttributeValue(el, kAXPositionAttribute as CFString, pv)
        AXUIElementSetAttributeValue(el, kAXSizeAttribute as CFString, sv)
        AXUIElementSetAttributeValue(el, kAXPositionAttribute as CFString, pv)

        // Nếu sau cú thả kéo chuột app (đặc biệt Safari) vẫn chưa khớp kích thước, nhắc lại 1 lần sau 70ms.
        let needRetry: Bool = {
            guard let actual = frame(of: el) else { return false }
            return abs(actual.width - r.width) > 4 || abs(actual.height - r.height) > 4
                || abs(actual.minX - r.minX) > 4 || abs(actual.minY - r.minY) > 4
        }()
        if needRetry {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) {
                MainActor.assumeIsolated {
                    if let app = appEl {
                        AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse)
                    }
                    AXUIElementSetAttributeValue(el, kAXPositionAttribute as CFString, pv)
                    AXUIElementSetAttributeValue(el, kAXSizeAttribute as CFString, sv)
                    AXUIElementSetAttributeValue(el, kAXPositionAttribute as CFString, pv)
                    if hadEnhancedUI, let app = appEl, NSWorkspace.shared.isVoiceOverEnabled {
                        AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
                    }
                }
            }
        } else if hadEnhancedUI, let app = appEl, NSWorkspace.shared.isVoiceOverEnabled {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                MainActor.assumeIsolated {
                    _ = AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
                }
            }
        }
    }

    // MARK: Màn hình

    private static var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    /// Vùng dùng được của màn hình (trừ thanh menu và Dock), theo toạ độ Trợ năng.
    private static func axVisible(_ s: NSScreen) -> CGRect {
        let v = s.visibleFrame
        return CGRect(x: v.minX, y: primaryHeight - v.maxY, width: v.width, height: v.height)
    }

    /// Màn hình chứa phần lớn cửa sổ.
    private static func screen(for axFrame: CGRect) -> NSScreen? {
        let cocoa = CGRect(x: axFrame.minX, y: primaryHeight - axFrame.maxY, width: axFrame.width, height: axFrame.height)
        return NSScreen.screens.max { a, b in
            a.frame.intersection(cocoa).area < b.frame.intersection(cocoa).area
        } ?? NSScreen.main
    }
}

private extension CGRect {
    var area: CGFloat { isNull ? 0 : width * height }
}

// MARK: - Giao diện

/// Hình nhỏ: khung màn hình, các ô sáng là chỗ cửa sổ sẽ nằm (ô đầu sáng nhất).
struct TilesGlyph: View {
    let slots: [CGRect]
    var width: CGFloat = 22
    var height: CGFloat = 15
    var tint: Color = .white
    var outlined = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 3).strokeBorder(Color.white.opacity(0.5), lineWidth: 1.2)
            // Vẽ ô 0 (cửa sổ chính) sau cùng để nó nằm trên khi các ô đè nhau (Xếp chồng).
            ForEach(Array(slots.enumerated()).reversed(), id: \.offset) { i, u in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(tint.opacity(i == 0 ? 0.95 : (outlined ? 0.7 : 0.5)))
                    .overlay {
                        if outlined {
                            RoundedRectangle(cornerRadius: 1.5).strokeBorder(Color.black.opacity(0.55), lineWidth: 0.8)
                        }
                    }
                    .frame(width: max(u.width * (width - 4) - 1, 2), height: max(u.height * (height - 4) - 1, 2))
                    .offset(x: 2 + u.minX * (width - 4) + 0.5, y: 2 + u.minY * (height - 4) + 0.5)
            }
        }
        .frame(width: width, height: height)
    }
}

/// Ô bấm có hiệu ứng rê chuột; nhãn tên nổi phía trên.
struct SnapTile<Label: View>: View {
    let name: String?
    let width: CGFloat
    var tagAlignment: Alignment = .top
    let action: () -> Void
    @ViewBuilder var label: () -> Label
    @State private var hovered = false

    private var scaleAnchor: UnitPoint {
        switch tagAlignment {
        case .topLeading: return .bottomLeading
        case .topTrailing: return .bottomTrailing
        default: return .bottom
        }
    }

    var body: some View {
        Button(action: action) {
            label()
                .frame(width: width, height: 36)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(hovered ? 0.18 : 0.07)))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Tab.windows.tint.opacity(hovered ? 0.6 : 0), lineWidth: 1))
                .scaleEffect(hovered ? 1.02 : 1)
                .contentShape(RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(HoverPlain(scale: 1))
        .overlay(alignment: tagAlignment) {
            if hovered, let name {
                HoverTag(text: name)
                    .offset(y: -28)
                    .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: scaleAnchor)))
                    .allowsHitTesting(false)
            }
        }
        .zIndex(hovered ? 2 : 0)
        .onHover { inside in withAnimation(HoverAnim.chrome) { hovered = inside } }
        .onDisappear { hovered = false }
        .accessibilityLabel(name ?? "")
    }
}

/// Hàng nổi bật của Cửa sổ: app đang được chỉnh (hoặc thông báo), nút cấp quyền, Thu nhỏ, Trả lại, tuỳ chỉnh phím tắt.
struct WindowsHeaderAccessory: View {
    @ObservedObject var m: NotchModel
    @ObservedObject private var perms = PermissionCenter.shared
    @AppStorage("dragToNotchSnap") private var dragToNotchSnap = true
    @State private var front = NSWorkspace.shared.frontmostApplication
    @State private var hotkeyTick = 0

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(showReset: true, showDragToggle: true)
            row(showReset: false, showDragToggle: true)
            row(showReset: false, showDragToggle: false)
        }
        .onAppear {
            front = NSWorkspace.shared.frontmostApplication
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)) { _ in
            front = NSWorkspace.shared.frontmostApplication
        }
        .onReceive(NotificationCenter.default.publisher(for: .rinHotkeysChanged)) { _ in
            hotkeyTick += 1
        }
    }

    private func row(showReset: Bool, showDragToggle: Bool) -> some View {
        HStack(spacing: 6) {
            if let icon = front?.icon, front?.processIdentifier != getpid() {
                Image(nsImage: icon).resizable().frame(width: 18, height: 18)
            }
            Text(statusText)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(m.toolStatus != nil ? Color.orange : .white.opacity(0.8))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 6)
            if !perms.accessibilityTrusted {
                Button(L("Cấp quyền", "Grant")) {
                    Access.grant()
                }
                .buttonStyle(PillButton(prominent: true))
                if showReset {
                    Button(L("Đặt lại quyền", "Reset access")) {
                        Access.resetAndGrant()
                    }
                    .buttonStyle(PillButton())
                    .disabled(perms.isResettingAccessibility)
                    .help(L("Dùng khi bạn đã bật Super Notch trong Trợ năng nhưng app vẫn báo thiếu quyền (do cài bản mới)",
                            "Use if Super Notch is already enabled in Accessibility but still asks for permission after an update"))
                }
            }
            if showDragToggle {
                Button {
                    dragToNotchSnap.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "rectangle.topthird.inset.filled").font(.system(size: 9.5, weight: .semibold))
                        Text(L("Kéo lên Tai thỏ", "Drag-to-Notch"))
                    }
                }
                .buttonStyle(NotchChipStyle(selected: dragToNotchSnap, size: .compact))
                .help(L("Bật/tắt kéo cửa sổ chạm lên Tai thỏ để bung khay 16 kiểu xếp", "Toggle dragging windows onto the notch to reveal 16 snap layouts"))
            }
            Button { WindowSnap.minimize(model: m) } label: {
                HStack(spacing: 4) { Image(systemName: "minus.rectangle"); Text(L("Thu nhỏ", "Minimize")) }
            }
            .buttonStyle(PillButton(compact: true))
            .help(actionHelp(L("Cất cửa sổ đang dùng xuống Dock", "Minimize the current window to the Dock"), action: .winMinimize))
            Button { WindowSnap.restore(model: m) } label: {
                HStack(spacing: 4) { Image(systemName: "arrow.uturn.backward"); Text(L("Trả lại", "Restore")) }
            }
            .buttonStyle(PillButton(compact: true))
            .help(actionHelp(L("Đưa các cửa sổ vừa chỉnh về chỗ cũ", "Put the windows you just moved back"), action: .winRestore))
            NotchMiniIconButton(
                symbol: "keyboard",
                size: 24,
                iconSize: 10.5,
                fillOpacity: 0.08,
                help: L("Tuỳ chỉnh phím tắt sắp xếp cửa sổ", "Customize window shortcuts")
            ) {
                AppDelegate.shared?.showSettings(section: .shortcuts)
            }
        }
    }

    private func actionHelp(_ base: String, action: HotAction) -> String {
        _ = hotkeyTick
        guard HotkeyCenter.isEnabled(action), let c = HotkeyCenter.combo(action) else {
            return base
        }
        return "\(base) (\(c.display))"
    }

    private var statusText: String {
        if let s = m.toolStatus { return s }
        guard perms.accessibilityTrusted else { return L("Cần quyền Trợ năng để chỉnh cửa sổ", "Needs Accessibility access to move windows") }
        guard let f = front, f.processIdentifier != getpid() else { return L("Bấm vào app muốn chỉnh trước", "Click the app you want to adjust first") }
        return L("Đang chỉnh: \(f.localizedName ?? "")", "Adjusting: \(f.localizedName ?? "")")
    }
}

struct WindowsView: View {
    @ObservedObject var m: NotchModel
    @State private var hotkeyTick = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    caption(L("Cửa sổ đang dùng", "Current window"))
                    ForEach(Array(WindowLayout.rows.enumerated()), id: \.offset) { _, row in
                        HStack(spacing: 5) {
                            ForEach(Array(row.enumerated()), id: \.element.id) { col, l in
                                let align: Alignment = col <= 1 ? .topLeading : (col == row.count - 1 ? .topTrailing : .top)
                                SnapTile(name: tileTag(l.title, action: l.hotAction), width: 30, tagAlignment: align, action: { WindowSnap.apply(l, model: m) }) {
                                    if let u = l.unit {
                                        TilesGlyph(slots: [u], tint: Tab.windows.tint)
                                    } else {
                                        Image(systemName: "rectangle.portrait.and.arrow.right").font(.system(size: 12, weight: .semibold))
                                    }
                                }
                            }
                        }
                        .zIndex(1)
                    }
                }
                Rectangle().fill(Color.white.opacity(0.1)).frame(width: 1, height: 94)
                VStack(alignment: .leading, spacing: 6) {
                    caption(L("Xếp nhiều cửa sổ", "Arrange several windows"))
                    ForEach([Array(MultiLayout.allCases.prefix(4)), Array(MultiLayout.allCases.dropFirst(4))], id: \.first) { row in
                        HStack(spacing: 5) {
                            ForEach(Array(row.enumerated()), id: \.element.id) { col, l in
                                let align: Alignment = (col == row.count - 1 && row.count >= 4) ? .topTrailing : .top
                                SnapTile(name: tileTag(l.title, action: l.hotAction), width: 76, tagAlignment: align, action: { WindowSnap.arrange(l, model: m) }) {
                                    VStack(spacing: 3) {
                                        TilesGlyph(slots: l.glyphSlots, width: 26, height: 17, tint: Tab.windows.tint, outlined: l.overlaps)
                                        Text(l.title).font(.system(size: 9.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                                            .foregroundStyle(.white.opacity(0.8))
                                    }
                                    .padding(.horizontal, 4)
                                }
                            }
                        }
                        .zIndex(1)
                    }
                }
            }
        }
        // Không còn hàng trạng thái ở đầu thân: hai lưới tự canh giữa thay vì dính mép trái.
        .frame(maxWidth: .infinity)
        .onReceive(NotificationCenter.default.publisher(for: .rinHotkeysChanged)) { _ in
            hotkeyTick += 1
        }
    }

    private func tileTag(_ title: String, action: HotAction) -> String {
        _ = hotkeyTick
        guard HotkeyCenter.isEnabled(action), let c = HotkeyCenter.combo(action) else {
            return title
        }
        return "\(title)  \(c.display)"
    }

    private func caption(_ s: String) -> some View {
        Text(s.uppercased())
            .font(.system(size: 9.5, weight: .bold))
            .tracking(0.6)
            .foregroundStyle(.white.opacity(0.4))
    }
}
