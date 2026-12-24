// Super Notch — Nút trợ lý nổi cạnh vùng chữ bôi đen (Dịch nhanh / Tra từ điển / Phát âm / Quy đổi tiền tệ tự động).

import AppKit
import ApplicationServices
import SwiftUI

private final class SelectionAssistPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Bấm lần đầu vào cửa sổ chưa là cửa sổ chính vẫn ăn luôn (Trợ lý nổi, Bảng nổi Bộ nhớ tạm khi ghim).
final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class SelectionAssistController: ObservableObject {
    static let shared = SelectionAssistController()

    @Published var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "selectionAssistEnabled")
            // Khối Dịch nhanh tắt: chỉ lưu tuỳ chọn, không gắn monitor (bật lại khối thì `setup()` đọc lại tuỳ chọn).
            if enabled && FeatureCenter.shared.isEnabled(.translate) {
                installMonitors()
            } else {
                teardownMonitors()
                hide()
            }
        }
    }

    fileprivate enum PillPayload: Equatable {
        case currency(CurrencyConversionResult)
        case text(String, isShortTerm: Bool)
    }

    @Published private var payload: PillPayload? = nil

    private var panel: SelectionAssistPanel?
    private var globalMouseDownMonitor: Any?
    private var globalMouseUpMonitor: Any?
    private var globalKeyScrollMonitor: Any?
    private var globalDragMonitor: Any?
    private var mouseDownPoint: NSPoint = .zero
    /// Khung cửa sổ trước lúc kéo, chỉ đọc ở sự kiện kéo đầu tiên: bấm thường không phải hỏi danh sách cửa sổ.
    private var mouseDownWindowBounds: CGRect? = nil
    private var needsDragBounds = false
    private var lastMouseUpTime: TimeInterval = 0
    private var manualAXPIDs: Set<pid_t> = []
    /// Số thứ tự lượt đọc: hàng đợi nền hỏi được xem lượt của mình còn mới không.
    private let generationBox = SelectionGenerationBox()
    private var evalGeneration: Int {
        get { generationBox.value }
        set { generationBox.value = newValue }
    }
    private var evaluateWork: DispatchWorkItem?
    private var autoHideWork: DispatchWorkItem?

    /// Danh sách app bỏ qua nút nổi (chỉ bỏ qua Terminal & trình quản lý mật khẩu).
    private static let defaultIgnoredBundleIDs: Set<String> = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "com.mitchellh.ghostty",
        "dev.warp.Warp-Stable",
        "com.agilebits.onepassword7",
        "com.1password.1password",
        "com.bitwarden.desktop",
        "org.keepassxc.keepassxc",
        "com.apple.Passwords",
        "com.apple.keychainaccess"
    ]

    /// Chỉ các app này được dùng ⌘C dự phòng (mượn bộ nhớ tạm) khi không đọc được chữ bôi đen qua Trợ năng.
    /// So khớp ĐÚNG mã bundle, không so khớp chuỗi con. Finder, app thiết kế, bảng tính, Terminal, Xcode, trình quản lý mật khẩu: không bao giờ.
    nonisolated static let copyFallbackBundleIDs: Set<String> = [
        // Trình duyệt
        "com.apple.Safari",
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.dev", "com.google.Chrome.canary",
        "com.microsoft.edgemac",
        "com.brave.Browser",
        "company.thebrowser.Browser",          // Arc
        "org.mozilla.firefox",
        "com.vivaldi.Vivaldi",
        "com.operasoftware.Opera",
        "com.coccoc.Coccoc",
        // Nhắn tin, họp
        "com.tinyspeck.slackmacgap",           // Slack
        "com.hnc.Discord",
        "com.microsoft.teams2", "com.microsoft.teams",
        "net.whatsapp.WhatsApp",
        "ru.keepcoder.Telegram",
        "com.vng.zalo",
        // Ghi chú, soạn mã
        "notion.id",
        "md.obsidian",
        "com.microsoft.VSCode",
        "com.todesktop.230313mzl4w4u92",       // Cursor
        "com.google.antigravity",
        // Đọc tài liệu
        "com.apple.Preview",
        "com.adobe.Reader", "com.adobe.Acrobat.Pro",
        "net.sourceforge.skim-app.skim",
        "com.amazon.Kindle"
    ]

    /// App Chromium / Electron cần bật AXManualAccessibility thì mới lộ cây Trợ năng (KHÔNG dùng AXEnhancedUserInterface).
    nonisolated static let manualAXBundleIDs: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.dev", "com.google.Chrome.canary",
        "com.microsoft.edgemac", "com.brave.Browser", "company.thebrowser.Browser", "com.vivaldi.Vivaldi",
        "com.operasoftware.Opera", "com.coccoc.Coccoc",
        "com.tinyspeck.slackmacgap", "com.hnc.Discord", "com.microsoft.teams2", "com.vng.zalo",
        "notion.id", "md.obsidian", "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.google.antigravity"
    ]

    nonisolated static func isCopyFallbackEligible(bundleID: String) -> Bool {
        copyFallbackBundleIDs.contains(bundleID)
    }

    private init() {
        self.enabled = UserDefaults.standard.object(forKey: "selectionAssistEnabled") as? Bool ?? false
    }

    /// Gắn monitor theo tuỳ chọn `selectionAssistEnabled`. Khối Dịch nhanh đang tắt thì không gắn gì cả.
    func setup() {
        if enabled && FeatureCenter.shared.isEnabled(.translate) { installMonitors() }
    }

    func stop() {
        teardownMonitors()
        hide()
        panel?.close()
        panel = nil
    }

    func hide() {
        evalGeneration += 1
        evaluateWork?.cancel()
        evaluateWork = nil
        autoHideWork?.cancel()
        autoHideWork = nil
        payload = nil
        panel?.orderOut(nil)
    }

    private func installMonitors() {
        guard globalMouseDownMonitor == nil else { return }
        globalMouseDownMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            let clicks = event.clickCount
            MainActor.assumeIsolated {
                guard let self else { return }
                let loc = NSEvent.mouseLocation
                if let p = self.panel, p.isVisible, !p.frame.contains(loc) {
                    self.hide()
                }
                self.mouseDownPoint = loc
                // Bấm đúp thanh tiêu đề sẽ phóng to cửa sổ: cần khung lúc đầu để nhận ra và không hiện nút.
                self.mouseDownWindowBounds = clicks >= 2 ? Self.frontWindowBounds() : nil
                self.needsDragBounds = self.mouseDownWindowBounds == nil
            }
        }
        globalDragMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.needsDragBounds else { return }
                self.needsDragBounds = false
                self.mouseDownWindowBounds = Self.frontWindowBounds()
            }
        }
        globalMouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
            let clicks = event.clickCount
            let mods = event.modifierFlags.intersection([.command, .control, .option])
            MainActor.assumeIsolated {
                self?.handleGlobalMouseUp(clickCount: clicks, hasShortcutModifiers: !mods.isEmpty)
            }
        }
        globalKeyScrollMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .scrollWheel, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.panel?.isVisible == true else { return }
                self.hide()
            }
        }
    }

    private func teardownMonitors() {
        if let m = globalMouseDownMonitor { NSEvent.removeMonitor(m); globalMouseDownMonitor = nil }
        if let m = globalMouseUpMonitor { NSEvent.removeMonitor(m); globalMouseUpMonitor = nil }
        if let m = globalDragMonitor { NSEvent.removeMonitor(m); globalDragMonitor = nil }
        if let m = globalKeyScrollMonitor { NSEvent.removeMonitor(m); globalKeyScrollMonitor = nil }
    }

    private func handleGlobalMouseUp(clickCount: Int, hasShortcutModifiers: Bool) {
        guard enabled, Access.trusted, !hasShortcutModifiers else { return }
        guard !PresentationModeController.shared.isActive,
              !WindowDragSnapController.shared.isShowingTray,
              AppDelegate.shared?.model.keyboardLockUntil == nil,
              !ScreenRecorderEngine.shared.isActive else { return }
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != getpid() else { return }
        if let bid = front.bundleIdentifier, Self.defaultIgnoredBundleIDs.contains(bid) { return }

        let upPoint = NSEvent.mouseLocation
        let dx = upPoint.x - mouseDownPoint.x
        let dy = upPoint.y - mouseDownPoint.y
        let dragged = hypot(dx, dy) >= 10
        let isMultiClick = clickCount >= 2
        let now = ProcessInfo.processInfo.systemUptime
        let quickDouble = (now - lastMouseUpTime) < 0.38
        lastMouseUpTime = now

        guard dragged || isMultiClick || quickDouble else { return }

        // Kiểm tra rẻ ở trên trước, rồi mới hỏi danh sách cửa sổ.
        // Bỏ qua nếu người dùng vừa kéo di chuyển / phóng to thu nhỏ cửa sổ (khung cửa sổ đã đổi).
        // Chỉ có khung lúc đầu khi đã kéo hoặc bấm đúp; bấm một lần không kéo thì cửa sổ không thể xê dịch.
        if let startBounds = mouseDownWindowBounds, let nowBounds = Self.frontWindowBounds() {
            if abs(startBounds.minX - nowBounds.minX) > 2 || abs(startBounds.minY - nowBounds.minY) > 2
                || abs(startBounds.width - nowBounds.width) > 2 || abs(startBounds.height - nowBounds.height) > 2 {
                return
            }
        }

        let pid = front.processIdentifier
        let bundleID = front.bundleIdentifier ?? ""
        evalGeneration += 1
        let gen = evalGeneration

        evaluateWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.evaluateSelection(
                    anchorMouse: upPoint,
                    pid: pid,
                    bundleID: bundleID,
                    generation: gen
                )
            }
        }
        evaluateWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    private func evaluateSelection(
        anchorMouse: NSPoint,
        pid: pid_t,
        bundleID: String,
        generation: Int
    ) {
        guard generation == evalGeneration else { return }
        // Mọi việc chạm vào app đích (đọc Trợ năng, lục menu Copy) chạy trên hàng đợi nền: app đích treo thì tai thỏ không đứng hình.
        let enableManualAX = Self.manualAXBundleIDs.contains(bundleID) && manualAXPIDs.insert(pid).inserted
        let eligible = Self.isCopyFallbackEligible(bundleID: bundleID)
        let box = generationBox
        SelectionAXWorker.shared.read(
            pid: pid,
            mouse: anchorMouse,
            primaryMaxY: NSScreen.screens.first?.frame.maxY,
            enableManualAX: enableManualAX,
            wantCopyMenu: eligible,
            isStale: { box.value != generation }
        ) { [weak self] result in
            guard let self, generation == self.evalGeneration else { return }
            // Tầng 1: đọc trực tiếp qua Trợ năng (nhanh, không chạm bộ nhớ tạm)
            if let text = result.text {
                self.presentIfValid(rawText: text, selectionRect: result.rect, anchorMouse: anchorMouse)
                return
            }
            // Tầng 2: ⌘C dự phòng, chỉ cho app trong danh sách và khi mục Copy đang bật (tránh tiếng bíp khi không bôi đen gì).
            guard eligible, result.copyMenuEnabled != false else { return }
            Selection.copyFallbackQuick { [weak self] text in
                guard let self, self.evalGeneration == generation, let text else { return }
                self.presentIfValid(rawText: text, selectionRect: nil, anchorMouse: anchorMouse)
            }
        }
    }

    private func presentIfValid(rawText: String, selectionRect: CGRect?, anchorMouse: NSPoint) {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 2 && text.count <= 600 else { return }

        let newPayload: PillPayload
        if let parsed = CurrencyParser.parse(text), let conv = ExchangeRateStore.shared.convert(parsed) {
            ExchangeRateStore.shared.refreshIfNeeded()
            newPayload = .currency(conv)
        } else {
            let wordCount = text.split(whereSeparator: { $0.isWhitespace }).count
            newPayload = .text(text, isShortTerm: wordCount <= 3 && text.count <= 42)
        }

        show(payload: newPayload, selectionRect: selectionRect, fallbackMouse: anchorMouse)
    }

    private static func frontWindowBounds() -> CGRect? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        for info in list {
            guard (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                  (info[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let bd = info[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: bd as CFDictionary),
                  r.width >= 100, r.height >= 60 else { continue }
            return r
        }
        return nil
    }

    private func show(payload: PillPayload, selectionRect: CGRect?, fallbackMouse: NSPoint) {
        self.payload = payload

        let contentView = SelectionAssistPillView(
            payload: payload,
            onCopyCurrency: { [weak self] conv in
                ClipboardWatcher.shared?.copyText(conv.formattedTarget, source: L("Super Notch · Quy đổi tiền", "Super Notch · Currency"))
                self?.hide()
            },
            onTranslate: { [weak self] text in
                self?.hide()
                if let m = AppDelegate.shared?.model {
                    m.translateSubTab = .translate
                }
                TranslateModel.shared.start(text: text)
            },
            onDefine: { [weak self] text in
                self?.hide()
                if let m = AppDelegate.shared?.model {
                    m.translateSubTab = .dictionary
                }
                DictionaryModel.shared.lookup(text)
                AppDelegate.shared?.controller.expand(tab: .translate)
            },
            onSpeak: { [weak self] text in
                SpeechService.shared.speak(text, languageCode: nil, tag: "selection-pill")
                self?.hide()
            }
        )

        let host = FirstClickHostingView(rootView: contentView)
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        host.layoutSubtreeIfNeeded()
        let rawSize = host.fittingSize
        let size = CGSize(width: max(rawSize.width, 96), height: max(rawSize.height, 44))

        let p: SelectionAssistPanel
        if let existing = panel {
            p = existing
        } else {
            let created = SelectionAssistPanel(
                contentRect: CGRect(origin: .zero, size: size),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            created.isOpaque = false
            created.backgroundColor = .clear
            // Tắt shadow cửa sổ AppKit để không tạo viền hộp chữ nhật xấu xung quanh viên thuốc.
            created.hasShadow = false
            created.level = .popUpMenu
            created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            created.hidesOnDeactivate = false
            created.sharingType = .none
            panel = created
            p = created
        }

        host.frame = CGRect(origin: .zero, size: size)
        p.contentView = host

        let refPoint = selectionRect.map { CGPoint(x: $0.midX, y: $0.maxY) } ?? fallbackMouse
        let screen = NSScreen.screens.first(where: { $0.frame.contains(refPoint) }) ?? NSScreen.main
        let vis = (screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)).insetBy(dx: 8, dy: 8)
        let x = min(max(refPoint.x - size.width / 2, vis.minX), max(vis.minX, vis.maxX - size.width))
        var y = (selectionRect?.maxY ?? fallbackMouse.y) + 4
        if y + size.height > vis.maxY {
            y = (selectionRect?.minY ?? fallbackMouse.y) - size.height - 4
        }
        y = min(max(y, vis.minY), max(vis.minY, vis.maxY - size.height))

        p.setFrame(CGRect(origin: CGPoint(x: x.rounded(), y: y.rounded()), size: size), display: true)
        p.orderFrontRegardless()

        autoHideWork?.cancel()
        let hideWork = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.hide() }
        }
        autoHideWork = hideWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 6.5, execute: hideWork)
    }
}

// MARK: - Đọc Trợ năng trên hàng đợi nền

/// Bộ đếm lượt đọc: chỉ luồng chính tăng, hàng đợi nền chỉ hỏi xem lượt của mình còn mới không.
private final class SelectionGenerationBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = 0
    var value: Int {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

private struct SelectionAXResult: Sendable {
    var text: String?
    /// Khung chữ bôi đen theo toạ độ Cocoa (nếu app trả được).
    var rect: CGRect?
    /// Mục Edit → Copy đang bật? `nil` = không đọc được menu.
    var copyMenuEnabled: Bool?
}

/// Một hàng đợi nối tiếp duy nhất cho mọi lời gọi Trợ năng vào app đích (đọc chữ bôi đen, lục menu Copy).
/// Mỗi phần tử có thời hạn chờ ≤ 0,25 s; kết quả trả về luồng chính, lượt cũ bị bỏ qua.
private final class SelectionAXWorker: @unchecked Sendable {
    static let shared = SelectionAXWorker()

    private let queue = DispatchQueue(label: "com.hungnguyen719.supernotch.selection-ax", qos: .userInitiated)
    /// Mục Copy đã tìm thấy theo từng app. Chỉ chạm trên `queue`.
    private var copyItems: [pid_t: AXUIElement] = [:]
    private var quitObserver: NSObjectProtocol?

    private init() {
        // App thoát thì bỏ mục Copy đã nhớ (phần tử không còn dùng được).
        quitObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: nil
        ) { [weak self] note in
            guard let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier else { return }
            self?.queue.async { self?.copyItems[pid] = nil }
        }
    }

    func read(
        pid: pid_t,
        mouse: NSPoint,
        primaryMaxY: CGFloat?,
        enableManualAX: Bool,
        wantCopyMenu: Bool,
        isStale: @escaping @Sendable () -> Bool,
        deliver: @escaping @MainActor @Sendable (SelectionAXResult) -> Void
    ) {
        queue.async { [self] in
            let app = Self.limited(AXUIElementCreateApplication(pid))
            // Bật một lần cho mỗi app, kể cả khi lượt này đã cũ (nơi gọi đã đánh dấu app là xong).
            if enableManualAX {
                AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            }
            if isStale() { return }
            var result = SelectionAXResult()
            if let (text, el) = readSelectedText(app: app, mouse: mouse, primaryMaxY: primaryMaxY, isStale: isStale) {
                result.text = text
                result.rect = selectionBoundsCocoa(for: el, primaryMaxY: primaryMaxY)
            } else if wantCopyMenu, !isStale() {
                result.copyMenuEnabled = copyMenuEnabled(pid: pid, app: app, isStale: isStale)
            }
            if isStale() { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { deliver(result) } }
        }
    }

    // MARK: Tiện ích

    private static let timeout: Float = 0.25

    private static func limited(_ el: AXUIElement) -> AXUIElement {
        AXUIElementSetMessagingTimeout(el, timeout)
        return el
    }

    private static func attribute(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        var ref: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, name as CFString, &ref) == .success ? ref : nil
    }

    private static func element(_ ref: CFTypeRef?) -> AXUIElement? {
        guard let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        return limited(ref as! AXUIElement)
    }

    // MARK: Đọc chữ bôi đen (nhiều chiến lược)

    private func readSelectedText(app: AXUIElement, mouse: NSPoint, primaryMaxY: CGFloat?,
                                  isStale: () -> Bool) -> (String, AXUIElement)? {
        var candidates: [AXUIElement] = []
        func add(_ el: AXUIElement?) {
            guard let el, !candidates.contains(where: { CFEqual($0, el) }) else { return }
            candidates.append(el)
        }

        add(Self.element(Self.attribute(Self.limited(AXUIElementCreateSystemWide()), kAXFocusedUIElementAttribute)))
        if isStale() { return nil }
        add(Self.element(Self.attribute(app, kAXFocusedUIElementAttribute)))
        if isStale() { return nil }

        if let primaryMaxY {
            var hit: AXUIElement?
            if AXUIElementCopyElementAtPosition(app, Float(mouse.x), Float(primaryMaxY - mouse.y), &hit) == .success {
                add(hit.map(Self.limited))
            }
        }

        for el in candidates {
            if isStale() { return nil }
            if let text = extractSelection(from: el) { return (text, el) }
            // Thử phần tử cha (hữu ích trên WebView / nút chữ con)
            if let parent = Self.element(Self.attribute(el, kAXParentAttribute)),
               let text = extractSelection(from: parent) {
                return (text, parent)
            }
        }
        return nil
    }

    private func extractSelection(from el: AXUIElement) -> String? {
        if let str = Self.attribute(el, kAXSelectedTextAttribute) as? String,
           !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return str
        }
        guard let rangeRef = Self.attribute(el, kAXSelectedTextRangeAttribute),
              CFGetTypeID(rangeRef) == AXValueGetTypeID() else { return nil }
        var cfRange = CFRange(location: 0, length: 0)
        guard AXValueGetValue(rangeRef as! AXValue, .cfRange, &cfRange), cfRange.length > 0, cfRange.length <= 2000 else { return nil }
        var textRef: CFTypeRef?
        if AXUIElementCopyParameterizedAttributeValue(el, kAXStringForRangeParameterizedAttribute as CFString, rangeRef, &textRef) == .success,
           let str = textRef as? String,
           !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return str
        }
        return nil
    }

    private func selectionBoundsCocoa(for el: AXUIElement, primaryMaxY: CGFloat?) -> CGRect? {
        guard let primaryMaxY,
              let rangeRef = Self.attribute(el, kAXSelectedTextRangeAttribute),
              CFGetTypeID(rangeRef) == AXValueGetTypeID() else { return nil }
        var cfRange = CFRange(location: 0, length: 0)
        guard AXValueGetValue(rangeRef as! AXValue, .cfRange, &cfRange), cfRange.length > 0, cfRange.length <= 4000 else { return nil }

        var boundsRef: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(el, kAXBoundsForRangeParameterizedAttribute as CFString, rangeRef, &boundsRef) == .success,
              let boundsRef, CFGetTypeID(boundsRef) == AXValueGetTypeID() else { return nil }
        var axRect = CGRect.zero
        guard AXValueGetValue(boundsRef as! AXValue, .cgRect, &axRect), axRect.width > 0, axRect.height > 0 else { return nil }
        return CGRect(x: axRect.minX, y: primaryMaxY - axRect.maxY, width: axRect.width, height: axRect.height)
    }

    // MARK: Mục Edit → Copy (có nhớ theo app)

    private func copyMenuEnabled(pid: pid_t, app: AXUIElement, isStale: () -> Bool) -> Bool? {
        if let cached = copyItems[pid] {
            if let enabled = Self.isEnabled(cached) { return enabled }
            copyItems[pid] = nil // phần tử hỏng (menu đã đổi): tìm lại một lần
        }
        guard let item = findCopyItem(app: app, isStale: isStale), let enabled = Self.isEnabled(item) else { return nil }
        copyItems[pid] = item
        return enabled
    }

    private static func isEnabled(_ item: AXUIElement) -> Bool? {
        attribute(item, kAXEnabledAttribute) as? Bool
    }

    /// Tìm mục có phím tắt ⌘C trong thanh menu của app (thường nằm ở menu Edit, vị trí 2–4).
    private func findCopyItem(app: AXUIElement, isStale: () -> Bool) -> AXUIElement? {
        guard let menuBar = Self.element(Self.attribute(app, kAXMenuBarAttribute)),
              let topItems = Self.attribute(menuBar, kAXChildrenAttribute) as? [AXUIElement] else { return nil }
        for topItem in topItems.prefix(6) {
            if isStale() { return nil }
            guard let menu = (Self.attribute(Self.limited(topItem), kAXChildrenAttribute) as? [AXUIElement])?.first,
                  let items = Self.attribute(Self.limited(menu), kAXChildrenAttribute) as? [AXUIElement] else { continue }
            for item in items {
                guard let ch = Self.attribute(Self.limited(item), kAXMenuItemCmdCharAttribute) as? String, ch.uppercased() == "C" else { continue }
                // 0 = chỉ có ⌘ (không kèm ⇧ ⌥ ⌃)
                let mods = (Self.attribute(item, kAXMenuItemCmdModifiersAttribute) as? NSNumber)?.intValue ?? 0
                guard mods == 0 else { continue }
                return item
            }
        }
        return nil
    }
}

private struct SelectionAssistPillView: View {
    let payload: SelectionAssistController.PillPayload
    let onCopyCurrency: (CurrencyConversionResult) -> Void
    let onTranslate: (String) -> Void
    let onDefine: (String) -> Void
    let onSpeak: (String) -> Void

    var body: some View {
        HStack(spacing: 5) {
            switch payload {
            case .currency(let conv):
                Image(systemName: "dollarsign.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(NotchPalette.positive)
                Text(conv.compactSummary)
                    .font(.system(size: 11.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .fixedSize()
                Button(L("Chép", "Copy")) { onCopyCurrency(conv) }
                    .buttonStyle(NotchButtonStyle(.tinted, tint: NotchPalette.positive, size: .micro))

            case .text(let text, let isShortTerm):
                Button {
                    onTranslate(text)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "translate").font(.system(size: 10, weight: .semibold))
                        Text(L("Dịch", "Translate"))
                    }
                }
                .buttonStyle(NotchButtonStyle(.primary, size: .micro))

                if isShortTerm {
                    NotchMiniIconButton(
                        symbol: "character.book.closed",
                        size: 22,
                        iconSize: 10,
                        help: L("Tra từ điển", "Define")
                    ) {
                        onDefine(text)
                    }
                }

                NotchMiniIconButton(
                    symbol: "speaker.wave.2",
                    size: 22,
                    iconSize: 10,
                    help: L("Đọc văn bản", "Speak text")
                ) {
                    onSpeak(text)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Capsule().fill(Color(white: 0.08).opacity(0.95)))
        .shadow(color: .black.opacity(0.28), radius: 8, y: 3)
        .environment(\.colorScheme, .dark)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}
