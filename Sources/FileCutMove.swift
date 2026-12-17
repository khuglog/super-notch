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
    private var activeObserver: NSObjectProtocol?

    private var cutChangeCount: Int?
    private var cutURLs: [URL] = []
    private var cutFromShelf = false
    private var cutSeq = 0
    private var lastTrusted = Access.trusted

    var isListening: Bool { tap != nil }
    /// Đang theo dõi (đã `start()`, chưa `stop()`): có 2 observer quyền Trợ năng / đổi app. Khối Kệ file tắt thì false.
    var isRunning: Bool { trustObserver != nil }

    func setup(model: NotchModel) {
        self.model = model
        // Khối Kệ file đang tắt lúc mở app thì không gắn gì cả.
        if FeatureCenter.shared.isEnabled(.shelf) { start() }
    }

    /// Gắn 2 observer rồi gắn tap nếu tuỳ chọn và quyền cho phép. Gọi lại khi đang chạy thì chỉ làm mới tap.
    func start() {
        refresh()
        guard trustObserver == nil else { return }
        trustObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.accessibility.api"), object: nil, queue: .main
        ) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                MainActor.assumeIsolated { FileCutMove.shared.syncTrust() }
            }
        }
        // Dự phòng khi macOS không phát thông báo com.apple.accessibility.api sau khi bật quyền trong Cài đặt hệ thống.
        activeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { FileCutMove.shared.syncTrust() }
        }
    }

    /// Khối Kệ file tắt: gỡ cả 2 observer lẫn tap (và quên file đang cắt dở).
    func stop() {
        if let o = trustObserver { DistributedNotificationCenter.default().removeObserver(o) }
        if let o = activeObserver { NSWorkspace.shared.notificationCenter.removeObserver(o) }
        trustObserver = nil
        activeObserver = nil
        removeTap()
    }

    func syncTrust() {
        let now = Access.trusted
        if now != lastTrusted {
            lastTrusted = now
            refresh()
            PasteStack.shared.refresh()
        } else if Prefs.finderCutMove && now && tap == nil {
            refresh()
        }
    }

    func refresh() {
        if Prefs.finderCutMove && Access.trusted && FeatureCenter.shared.isEnabled(.shelf) {
            installTap()
        } else {
            removeTap()
        }
    }

    /// Cắt file đang chọn trên Kệ file để dán (di chuyển) vào Finder bằng ⌘V.
    func cutFromShelf(_ urls: [URL], model: NotchModel) {
        let items = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !items.isEmpty else { return }
        guard isListening else {
            Actions.copyFiles(items)
            model.flashShelfStatus(
                L("Đã sao chép (bật Di chuyển ⌘X/⌘V & quyền Trợ năng để cắt)",
                  "Copied (enable ⌘X/⌘V Move & Accessibility permission to cut)")
            )
            return
        }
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

    /// Trợ lý nổi vừa mượn bộ nhớ tạm rồi trả lại đúng nội dung cũ: file đang cắt vẫn còn hiệu lực.
    func clipboardRestored(from old: Int, to new: Int) {
        if cutChangeCount == old { cutChangeCount = new }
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
    private static func isEditingText(finderPID: pid_t) -> Bool {
        let appEl = AXUIElementCreateApplication(finderPID)
        AXUIElementSetMessagingTimeout(appEl, 0.15)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let el = focused, CFGetTypeID(el) == AXUIElementGetTypeID() else { return false }
        var roleRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el as! AXUIElement, kAXRoleAttribute as CFString, &roleRef) == .success,
              let role = roleRef as? String else { return false }
        return role == "AXTextField" || role == "AXTextArea" || role == "AXSearchField" || role == "AXComboBox"
    }

    private static func postCommandKey(_ key: Int) {
        let src = CGEventSource(stateID: .privateState)
        let down = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(key), keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(key), keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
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
        let useChars = chars?.first?.isASCII == true
        let isX = useChars ? (chars == "x") : (code == Int64(kVK_ANSI_X))
        let isV = useChars ? (chars == "v") : (code == Int64(kVK_ANSI_V))
        guard isX || isV else { return true }

        guard let front = NSWorkspace.shared.frontmostApplication,
              front.bundleIdentifier == "com.apple.finder" else {
            return true
        }
        guard !Self.isEditingText(finderPID: front.processIdentifier) else { return true }

        if isX {
            let pb = NSPasteboard.general
            let before = pb.changeCount
            clearCut()
            cutSeq += 1
            let seq = cutSeq
            DispatchQueue.main.async {
                Self.postCommandKey(kVK_ANSI_C)
                FileCutMove.shared.pollCut(before: before, seq: seq, tries: 12)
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

    private func pollCut(before: Int, seq: Int, tries: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
            MainActor.assumeIsolated {
                guard self.cutSeq == seq else { return }
                let pb = NSPasteboard.general
                if pb.changeCount != before {
                    guard let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
                          !urls.isEmpty else {
                        self.clearCut()
                        return
                    }
                    ClipboardWatcher.shared?.ignore(pb.changeCount)
                    self.cutChangeCount = pb.changeCount
                    self.cutURLs = urls
                    self.cutFromShelf = false
                    Diag.log("Đã cắt \(urls.count) file trong Finder")
                    self.model?.showFileCutToast(urls: urls)
                } else if tries > 0 {
                    self.pollCut(before: before, seq: seq, tries: tries - 1)
                } else {
                    self.clearCut()
                }
            }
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
