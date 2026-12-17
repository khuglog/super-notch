// Super Notch — hạ tầng công cụ: quyền Trợ năng, hộp nhập chữ, menu Sửa, lấy mã màu, khoá bàn phím để lau, báo mất mạng.

import AppKit
import SwiftUI
import Network
import Carbon.HIToolbox

// MARK: - Quyền Trợ năng (đọc chữ đang bôi đen, khoá bàn phím)

enum Access {
    static var trusted: Bool { AXIsProcessTrusted() }

    @MainActor
    static func grant(collapseNotch: Bool = true) {
        PermissionCenter.shared.requestAccessibility(collapseNotch: collapseNotch)
    }

    @MainActor
    static func resetAndGrant(collapseNotch: Bool = true) {
        PermissionCenter.shared.resetAccessibilityAndPrompt(collapseNotch: collapseNotch)
    }

    @MainActor
    static func revealAppInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }
}

// MARK: - Hộp nhập chữ (đặt tên, đổi tên)

@MainActor
enum Prompt {
    static func text(title: String, message: String, value: String, ok: String, selectBaseName: Bool = false) -> String? {
        if let ctrl = AppDelegate.shared?.controller, ctrl.model.expanded {
            ctrl.collapse(restoreFocus: false)
        }
        let a = NSAlert()
        a.messageText = title
        a.informativeText = message
        a.addButton(withTitle: ok)
        a.addButton(withTitle: L("Huỷ", "Cancel"))
        let tf = NSTextField(string: value)
        tf.frame = NSRect(x: 0, y: 0, width: 300, height: 24)
        a.accessoryView = tf
        a.window.initialFirstResponder = tf
        NSApp.activate()
        a.window.level = .modalPanel
        DispatchQueue.main.async {
            // Đổi tên file: chọn sẵn phần tên, chừa đuôi file.
            if selectBaseName, let editor = tf.currentEditor() {
                let ns = value as NSString
                let base = ns.deletingPathExtension as NSString
                editor.selectedRange = NSRange(location: 0, length: base.length)
            }
        }
        return a.runModal() == .alertFirstButtonReturn ? tf.stringValue : nil
    }
}

// MARK: - Menu Sửa (để ⌘C ⌘V ⌘X ⌘A ⌘Z chạy trong ô chữ)

@MainActor
enum EditMenu {
    /// App chạy trên thanh menu không có menu chính, nên ô chữ không nhận ⌘V… Gắn một menu chính ẩn có mục Sửa.
    static func install() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        // Không gán ⌘Q: tai thỏ đang nhận phím mà lỡ bấm ⌘Q (định thoát app khác) thì Super Notch tắt mất.
        appMenu.addItem(withTitle: L("Thoát Super Notch", "Quit Super Notch"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: L("Sửa", "Edit"))
        edit.addItem(withTitle: L("Hoàn tác", "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: L("Làm lại", "Redo"), action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: L("Cắt", "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: L("Sao chép", "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: L("Dán", "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        let plain = edit.addItem(withTitle: L("Dán và khớp kiểu", "Paste and Match Style"), action: #selector(NSTextView.pasteAsPlainText(_:)), keyEquivalent: "v")
        plain.keyEquivalentModifierMask = [.command, .option, .shift]
        edit.addItem(withTitle: L("Chọn tất cả", "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let win = NSMenu(title: L("Cửa sổ", "Window"))
        win.addItem(withTitle: L("Đóng", "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        win.addItem(withTitle: L("Thu nhỏ", "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = win
        main.addItem(windowItem)
        NSApp.mainMenu = main
    }
}

// MARK: - Khoá bàn phím để lau

@MainActor
final class KeyboardLock {
    static let shared = KeyboardLock()
    weak var model: NotchModel?
    fileprivate var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var autoTimer: Timer?
    private var escTimes: [Date] = []

    static let minutes: Double = 2

    var locked: Bool { tap != nil }

    /// Trả về false khi chưa có quyền Trợ năng (thu gọn tai thỏ và mở Cài đặt Trợ năng).
    @discardableResult
    func lock() -> Bool {
        guard !locked else { return true }
        guard Access.trusted else {
            PermissionCenter.shared.requestAccessibility(collapseNotch: true)
            return false
        }
        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged]
        var mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        mask |= CGEventMask(1) << 14   // NX_SYSDEFINED: phím âm lượng, độ sáng, phát nhạc
        guard let t = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: mask, callback: keyboardLockCallback, userInfo: nil) else { return false }
        tap = t
        source = CFMachPortCreateRunLoopSource(nil, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        escTimes = []
        model?.lockEscCount = 0
        AppDelegate.shared?.controller.collapse()
        model?.keyboardLockUntil = Date().addingTimeInterval(Self.minutes * 60)
        AppDelegate.shared?.controller.lockChanged()
        let timer = Timer(timeInterval: Self.minutes * 60, repeats: false) { _ in
            MainActor.assumeIsolated { KeyboardLock.shared.unlock() }
        }
        RunLoop.main.add(timer, forMode: .common)
        autoTimer = timer
        Diag.log("Khoá bàn phím để lau")
        return true
    }

    func unlock() {
        autoTimer?.invalidate()
        autoTimer = nil
        if let t = tap {
            CGEvent.tapEnable(tap: t, enable: false)
            CFMachPortInvalidate(t)
        }
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        tap = nil
        source = nil
        escTimes = []
        model?.lockEscCount = 0
        guard model?.keyboardLockUntil != nil else { return }
        model?.keyboardLockUntil = nil
        AppDelegate.shared?.controller.lockChanged()
        model?.showTransient(.message(symbol: "keyboard", title: L("Đã mở khoá bàn phím", "Keyboard unlocked"), detail: L("Gõ phím như bình thường", "You can type as usual")), seconds: 2.5)
    }

    /// true = nuốt phím (không cho tới app nào).
    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if type == .tapDisabledByTimeout { Diag.log("Lau bàn phím: macOS tắt bộ chặn phím vì chờ lâu, đã bật lại") }
            if let t = tap { CGEvent.tapEnable(tap: t, enable: true) }
            return false
        }
        // Sự kiện hệ thống: chỉ chặn phím âm lượng / độ sáng / nhạc (subtype 8), nút chuột phụ thì cho qua.
        if type.rawValue == 14 {
            return NSEvent(cgEvent: event)?.subtype.rawValue == 8
        }
        if type == .keyDown, event.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_Escape),
           event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
            let now = Date()
            escTimes = escTimes.filter { now.timeIntervalSince($0) < 3 } + [now]
            model?.lockEscCount = escTimes.count
            if escTimes.count >= 5 {
                DispatchQueue.main.async { MainActor.assumeIsolated { KeyboardLock.shared.unlock() } }
            }
        }
        return true
    }
}

private func keyboardLockCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                                  refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    let swallow = MainActor.assumeIsolated { KeyboardLock.shared.handle(type, event) }
    return swallow ? nil : Unmanaged.passUnretained(event)
}

// MARK: - Lấy mã màu

@MainActor
enum ColorPick {
    static func start(_ m: NotchModel) {
        AppDelegate.shared?.controller.collapse()
        // Chờ tai thỏ thu lại cho khỏi che mép trên màn hình.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            // Khối Chụp & Quay vừa tắt trong lúc chờ: không mở ống hút màu.
            guard FeatureCenter.shared.isEnabled(.capture) else { return }
            NSColorSampler().show { color in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        // `NSColorSampler` không có cách đóng từ code: khối tắt giữa chừng thì bỏ màu đã chọn.
                        guard FeatureCenter.shared.isEnabled(.capture),
                              let c = color?.usingColorSpace(.sRGB) else { return }
                        let hex = ClipParse.hex(c)
                        m.lastColor = hex
                        ClipboardWatcher.shared?.copyText(hex, source: L("Super Notch · Lấy mã màu", "Super Notch · Color Picker"))
                        m.showTransient(.colorPicked(hex: hex), seconds: 3)
                    }
                }
            }
        }
    }
}

// MARK: - Báo mất mạng

@MainActor
final class NetworkWatcher {
    static var shared: NetworkWatcher?
    private let m: NotchModel
    private let monitor = NWPathMonitor()
    private var online: Bool?
    private var shownOffline = false
    private var pending: DispatchWorkItem?
    private var lastWake = Date.distantPast
    private var wakeObserver: NSObjectProtocol?
    private var sleepObserver: NSObjectProtocol?

    init(model: NotchModel) {
        m = model
        monitor.pathUpdateHandler = { path in
            let ok = path.status == .satisfied
            DispatchQueue.main.async {
                MainActor.assumeIsolated { NetworkWatcher.shared?.update(ok) }
            }
        }
        monitor.start(queue: DispatchQueue(label: "com.hungnguyen719.supernotch.network"))
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { NetworkWatcher.shared?.lastWake = Date() }
        }
        // Máy ngủ thì huỷ báo đang chờ: đồng hồ dừng lúc ngủ nên báo sẽ bật ngay khi mở máy, lúc Wi-Fi chưa kịp nối.
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { NetworkWatcher.shared?.pending?.cancel() }
        }
    }

    private func recheckLater() {
        let w = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.online == false else { return }
                self.shownOffline = true
                Diag.log("Mất kết nối mạng")
                if Prefs.showNetwork { self.m.showTransient(.offline, seconds: 5) }
            }
        }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: w)
    }

    private func update(_ ok: Bool) {
        let was = online
        online = ok
        guard let was, was != ok else { return }
        if !ok {
            // Đợi vài giây cho khỏi báo lúc Wi-Fi chập chờn; vừa mở máy dậy thì Wi-Fi cần thời gian kết nối lại.
            pending?.cancel()
            let delay = Date().timeIntervalSince(lastWake) < 20 ? 15.0 : 4.0
            let w = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.online == false else { return }
                    guard Date().timeIntervalSince(self.lastWake) >= 20 else {
                        // Vừa mở máy: đợi Wi-Fi thêm rồi mới xét.
                        self.recheckLater()
                        return
                    }
                    self.shownOffline = true
                    Diag.log("Mất kết nối mạng")
                    if Prefs.showNetwork { self.m.showTransient(.offline, seconds: 5) }
                }
            }
            pending = w
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
        } else {
            pending?.cancel()
            if shownOffline {
                shownOffline = false
                Diag.log("Có mạng lại")
                if Prefs.showNetwork { m.showTransient(.online, seconds: 2.5) }
            }
        }
    }
}
