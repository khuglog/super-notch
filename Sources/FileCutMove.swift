// Super Notch — Di chuyển file bằng ⌘X rồi ⌘V trong Finder và từ Kệ file sang Finder.
//
// Cách hoạt động:
// - Khi người dùng đang ở Finder (và không gõ trong ô chữ như đổi tên file / ô tìm kiếm),
//   bấm ⌘X sẽ giả lập ⌘C để đưa file vào bộ nhớ tạm và đánh dấu trạng thái "đang cắt".
// - Khi sang thư mục đích bấm ⌘V (trong lúc bộ nhớ tạm vẫn giữ đúng file vừa cắt),
//   Super Notch chèn thêm phím ⌥ thành ⌘⌥V để Finder tự thực hiện lệnh "Di chuyển mục tới đây"
//   (giữ nguyên hộp thoại xung đột tên, thanh tiến trình, hỗ trợ ⌘Z hoàn tác của macOS).

import AppKit
import Carbon.HIToolbox

@MainActor
final class FileCutMove {
    static let shared = FileCutMove()
    weak var model: NotchModel?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var trustObserver: NSObjectProtocol?

    private var cutChangeCount: Int?
    private var cutURLs: [URL] = []
    private var cutFromShelf = false

    func setup(model: NotchModel) {
        self.model = model
        refresh()
        trustObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.accessibility.api"), object: nil, queue: .main
        ) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                MainActor.assumeIsolated { FileCutMove.shared.refresh() }
            }
        }
    }

    func refresh() {
        if Prefs.finderCutMove && Access.trusted {
            installTap()
        } else {
            removeTap()
        }
    }

    /// Cắt file đang chọn trên Kệ file để dán (di chuyển) vào Finder bằng ⌘V.
    func cutFromShelf(_ urls: [URL], model: NotchModel) {
        let items = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !items.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(items as [NSURL])
        ClipboardWatcher.shared?.ignore(pb.changeCount)
        cutChangeCount = pb.changeCount
        cutURLs = items
        cutFromShelf = true
        model.flashShelfStatus(
            L("Đã cắt \(items.count) file · bấm ⌘V trong Finder để di chuyển",
              "Cut \(items.count) file(s) · press ⌘V in Finder to move")
        )
        Diag.log("Cắt \(items.count) file từ Kệ để di chuyển")
    }

    // MARK: - Event tap

    private func installTap() {
        guard tap == nil else { return }
        let mask = CGEventMask(1) << CGEventType.keyDown.rawValue
        guard let t = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: fileCutMoveCallback,
            userInfo: nil
        ) else {
            Diag.log("Di chuyển file ⌘X/⌘V: không tạo được event tap")
            return
        }
        tap = t
        source = CFMachPortCreateRunLoopSource(nil, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
    }

    private func removeTap() {
        if let t = tap {
            CGEvent.tapEnable(tap: t, enable: false)
            CFMachPortInvalidate(t)
        }
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        tap = nil
        source = nil
        clearCut()
    }

    private func clearCut() {
        cutChangeCount = nil
        cutURLs = []
        cutFromShelf = false
    }

    /// Kiểm tra Finder có đang đặt con trỏ trong ô nhập chữ (đổi tên file, tìm kiếm, Go to Folder…) không.
    private static func isEditingText() -> Bool {
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.15)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(sys, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let el = focused, CFGetTypeID(el) == AXUIElementGetTypeID() else { return false }
        var roleRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el as! AXUIElement, kAXRoleAttribute as CFString, &roleRef) == .success,
              let role = roleRef as? String else { return false }
        return role == "AXTextField" || role == "AXTextArea" || role == "AXSearchField" || role == "AXComboBox"
    }

    /// Trả về false nếu sự kiện cần bị nuốt (đã thay bằng ⌘C).
    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let t = tap { CGEvent.tapEnable(tap: t, enable: true) }
            return true
        }
        guard type == .keyDown,
              event.getIntegerValueField(.keyboardEventAutorepeat) == 0,
              event.getIntegerValueField(.eventSourceUnixProcessID) != Int64(getpid()),
              !PasteStack.shared.active else { return true }

        let f = event.flags
        guard f.contains(.maskCommand),
              f.intersection([.maskShift, .maskAlternate, .maskControl]).isEmpty else { return true }

        let code = event.getIntegerValueField(.keyboardEventKeycode)
        let chars = NSEvent(cgEvent: event)?.charactersIgnoringModifiers?.lowercased()
        let isX = code == Int64(kVK_ANSI_X) || chars == "x"
        let isV = code == Int64(kVK_ANSI_V) || chars == "v"
        guard isX || isV else { return true }

        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder" else {
            return true
        }
        guard !Self.isEditingText() else { return true }

        if isX {
            let pb = NSPasteboard.general
            let before = pb.changeCount
            clearCut()
            DispatchQueue.main.async {
                Selection.postKey(kVK_ANSI_C, flags: .maskCommand)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    MainActor.assumeIsolated {
                        FileCutMove.shared.finishCut(before: before)
                    }
                }
            }
            return false
        }

        // ⌘V: chỉ đổi sang ⌘⌥V (Di chuyển) khi bộ nhớ tạm vẫn giữ đúng các file vừa cắt.
        let pb = NSPasteboard.general
        if let expected = cutChangeCount, pb.changeCount == expected, !cutURLs.isEmpty {
            let urls = cutURLs
            let fromShelf = cutFromShelf
            clearCut()
            event.flags.insert(.maskAlternate)
            Diag.log("Di chuyển \(urls.count) file bằng ⌘X → ⌘V")
            if fromShelf {
                let prune: @MainActor () -> Void = { [weak self] in
                    let gone = urls.filter { !FileManager.default.fileExists(atPath: $0.path) }
                    if !gone.isEmpty { self?.model?.removeFromShelf(gone) }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated { prune() } }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { MainActor.assumeIsolated { prune() } }
            }
        } else {
            clearCut()
        }
        return true
    }

    private func finishCut(before: Int) {
        let pb = NSPasteboard.general
        guard pb.changeCount != before,
              let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              !urls.isEmpty else {
            clearCut()
            return
        }
        ClipboardWatcher.shared?.ignore(pb.changeCount)
        cutChangeCount = pb.changeCount
        cutURLs = urls
        cutFromShelf = false
        Diag.log("Đã cắt \(urls.count) file trong Finder")
        if let m = model, !m.expanded, m.transient == nil, m.keyboardLockUntil == nil {
            m.showTransient(
                .message(
                    symbol: "scissors",
                    title: L("Đã cắt \(urls.count) mục", "Cut \(urls.count) item(s)"),
                    detail: L("Bấm ⌘V ở thư mục đích để di chuyển", "Press ⌘V in destination folder to move")
                ),
                seconds: 2.0
            )
        }
    }
}

private func fileCutMoveCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    let pass = MainActor.assumeIsolated { FileCutMove.shared.handle(type, event) }
    return pass ? Unmanaged.passUnretained(event) : nil
}
