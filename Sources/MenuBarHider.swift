// Super Notch — Ẩn biểu tượng thanh menu & Chế độ Thuyết trình / Kiểm soát hiển thị khi quay màn hình.

import AppKit
import Combine
import Foundation

// MARK: - Kiểu biểu tượng nút thu gọn thanh menu

enum MenuBarHiderIconStyle: String, CaseIterable, Identifiable, Sendable {
    case chevron
    case dots
    case eye

    var id: String { rawValue }

    var title: String {
        switch self {
        case .chevron: return L("Mũi tên", "Chevron")
        case .dots: return L("Dấu chấm", "Dots")
        case .eye: return L("Con mắt", "Eye")
        }
    }

    func symbol(collapsed: Bool) -> String {
        switch self {
        case .chevron: return collapsed ? "chevron.left" : "chevron.right"
        case .dots: return collapsed ? "ellipsis.circle" : "ellipsis.circle.fill"
        case .eye: return collapsed ? "eye.slash" : "eye"
        }
    }
}

// MARK: - Chính sách hiển thị Tai thỏ khi chụp / quay / chia sẻ màn hình

enum NotchCaptureVisibility: String, CaseIterable, Identifiable, Sendable {
    case visible
    case hideAlways
    case hideWhenClosed
    case hideWhenIdle

    var id: String { rawValue }

    var title: String {
        switch self {
        case .visible: return L("Luôn hiển thị", "Always visible")
        case .hideAlways: return L("Luôn ẩn khi quay & chụp", "Always hide from capture")
        case .hideWhenClosed: return L("Ẩn khi thu gọn", "Hide when closed")
        case .hideWhenIdle: return L("Ẩn khi rảnh", "Hide when idle")
        }
    }

    func shouldHideFromCapture(expanded: Bool, hasActiveContent: Bool) -> Bool {
        switch self {
        case .visible: return false
        case .hideAlways: return true
        case .hideWhenClosed: return !expanded
        case .hideWhenIdle: return !expanded && !hasActiveContent
        }
    }
}

// MARK: - Giữ vị trí biểu tượng thanh menu

/// `NSStatusBar.removeStatusItem` xoá luôn khoá `NSStatusItem Preferred Position <tên>` nên người dùng mất chỗ đã kéo.
/// Quy tắc: lúc thoát app KHÔNG gỡ biểu tượng (macOS tự dọn khi tiến trình kết thúc); khi đang chạy mà phải gỡ
/// thì đi qua `remove` để lưu khoá này trước và trả lại sau.
enum StatusItemPositionKeeper {
    nonisolated static func defaultsKeys(for autosaveName: String) -> [String] {
        ["NSStatusItem Preferred Position \(autosaveName)", "NSStatusItem Visible \(autosaveName)"]
    }

    nonisolated static func snapshot(autosaveName: String, defaults: UserDefaults = .standard) -> [String: NSNumber] {
        var saved: [String: NSNumber] = [:]
        for key in defaultsKeys(for: autosaveName) {
            if let value = defaults.object(forKey: key) as? NSNumber { saved[key] = value }
        }
        return saved
    }

    nonisolated static func restore(_ saved: [String: NSNumber], defaults: UserDefaults = .standard) {
        for (key, value) in saved { defaults.set(value, forKey: key) }
    }

    /// Gỡ biểu tượng khi app vẫn đang chạy (tắt tính năng) mà vẫn giữ vị trí cũ cho lần bật lại.
    @MainActor static func remove(_ item: NSStatusItem, autosaveName: String) {
        let saved = snapshot(autosaveName: autosaveName)
        NSStatusBar.system.removeStatusItem(item)
        restore(saved)
        // AppKit có thể xoá khoá trễ (lúc item được giải phóng), nên ghi lại thêm vài lần sau đó.
        DispatchQueue.main.async { restore(saved) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { restore(saved) }
    }
}

// MARK: - Bộ ẩn biểu tượng thanh menu

@MainActor
final class MenuBarHiderController: NSObject, ObservableObject, NSMenuDelegate {
    static let shared = MenuBarHiderController()

    private enum Keys {
        static let enabled = "menuBarHiderEnabled"
        static let autoHide = "menuBarHiderAutoHide"
        static let autoHideSeconds = "menuBarHiderAutoHideSec"
        static let hoverExpand = "menuBarHiderHoverExpand"
        static let iconStyle = "menuBarHiderIconStyle"
    }

    nonisolated private static let toggleAutosaveName = "SuperNotch.MenuBarHider.Toggle"
    nonisolated private static let separatorAutosaveName = "SuperNotch.MenuBarHider.Separator"
    private static let toggleLength: CGFloat = 22
    nonisolated private static let separatorExpandedLength: CGFloat = 14
    private static let hoverDwellDelay: TimeInterval = 0.18
    private static let autoHideDeferDelay: TimeInterval = 2.0

    @Published var enabled: Bool {
        didSet {
            guard enabled != oldValue else { return }
            UserDefaults.standard.set(enabled, forKey: Keys.enabled)
            if enabled {
                installIfNeeded()
            } else {
                teardownRuntime(removeItems: true)
            }
        }
    }

    @Published var collapsed: Bool = false {
        didSet {
            guard !isUpdatingCollapseState, collapsed != oldValue else { return }
            if collapsed {
                collapse(userInitiated: true)
            } else {
                expand()
            }
        }
    }

    @Published var autoHideEnabled: Bool {
        didSet {
            guard autoHideEnabled != oldValue else { return }
            UserDefaults.standard.set(autoHideEnabled, forKey: Keys.autoHide)
            if enabled && !collapsed {
                if autoHideEnabled && autoHideSeconds > 0 {
                    scheduleAutoHide()
                } else {
                    cancelAutoHide()
                }
            }
        }
    }

    @Published var autoHideSeconds: Double {
        didSet {
            guard autoHideSeconds != oldValue else { return }
            UserDefaults.standard.set(autoHideSeconds, forKey: Keys.autoHideSeconds)
            if enabled && !collapsed {
                if autoHideEnabled && autoHideSeconds > 0 {
                    scheduleAutoHide()
                } else {
                    cancelAutoHide()
                }
            }
        }
    }

    @Published var hoverToExpand: Bool {
        didSet {
            guard hoverToExpand != oldValue else { return }
            UserDefaults.standard.set(hoverToExpand, forKey: Keys.hoverExpand)
            syncHoverMonitor()
        }
    }

    @Published var iconStyle: MenuBarHiderIconStyle {
        didSet {
            guard iconStyle != oldValue else { return }
            UserDefaults.standard.set(iconStyle.rawValue, forKey: Keys.iconStyle)
            updateToggleAppearance()
        }
    }

    @Published var orderWarning: Bool = false

    private var toggleItem: NSStatusItem?
    private var separatorItem: NSStatusItem?
    private var autoHideWork: DispatchWorkItem?
    private var hoverDwellWork: DispatchWorkItem?
    private var globalHoverMonitor: Any?
    private var localHoverMonitor: Any?
    private var screenObserver: NSObjectProtocol?
    private var isUpdatingCollapseState = false
    private var isContextMenuOpen = false
    private var suppressHoverUntilExit = false
    /// Giới hạn thanh menu đang giữ trên macOS 27 (xem `NativeMenuBarVisibility`); nil = không ẩn gì.
    private var nativeAssertion: NSObject?
    /// Tăng mỗi lần thu gọn / mở rộng để bỏ kết quả của lần thu gọn cũ còn đang chạy nền.
    private var nativeGeneration = 0
    private var didPromptAccessibility = false

    /// macOS 27+: không cần vạch ngăn, nút thu gọn là ranh giới. Bản cũ hơn dùng vạch ngăn giãn rộng.
    private var usesNativeHiding: Bool { NativeMenuBarVisibility.isAvailable }

    private lazy var separatorImage: NSImage = Self.makeSeparatorImage()

    private override init() {
        let d = UserDefaults.standard
        self.enabled = d.object(forKey: Keys.enabled) as? Bool ?? false
        self.autoHideEnabled = d.object(forKey: Keys.autoHide) as? Bool ?? true
        self.autoHideSeconds = d.object(forKey: Keys.autoHideSeconds) as? Double ?? 8.0
        self.hoverToExpand = d.object(forKey: Keys.hoverExpand) as? Bool ?? false
        self.iconStyle = MenuBarHiderIconStyle(rawValue: d.string(forKey: Keys.iconStyle) ?? "") ?? .chevron
        super.init()
    }

    // MARK: - Vòng đời

    func setup() {
        if enabled {
            installIfNeeded()
        }
    }

    /// Gọi lúc thoát app: không gỡ biểu tượng (để macOS giữ vị trí), chỉ trả vạch ngăn về độ rộng thường
    /// để các biểu tượng đang bị ẩn hiện lại ngay.
    func stop() {
        teardownRuntime(removeItems: false)
    }

    // MARK: - Điều khiển thu gọn / mở rộng

    func toggleCollapsed() {
        guard enabled else { return }
        if collapsed {
            expand()
        } else {
            collapse(userInitiated: true)
        }
    }

    func collapse() {
        collapse(userInitiated: true)
    }

    func expand() {
        guard enabled else { return }
        releaseNativeAssertion()
        cancelHoverDwell()
        suppressHoverUntilExit = false
        setCollapsedFlag(false)
        separatorItem?.length = Self.separatorExpandedLength
        updateSeparatorAppearance()
        updateToggleAppearance()
        if autoHideEnabled && autoHideSeconds > 0 {
            scheduleAutoHide()
        } else {
            cancelAutoHide()
        }
    }

    private func collapse(userInitiated: Bool) {
        guard enabled else {
            setCollapsedFlag(false)
            return
        }
        cancelAutoHide()
        cancelHoverDwell()

        if usesNativeHiding {
            collapseNatively(userInitiated: userInitiated)
            return
        }

        if isOrderInverted() {
            let wasWarning = orderWarning
            orderWarning = true
            setCollapsedFlag(false)
            separatorItem?.length = Self.separatorExpandedLength
            updateSeparatorAppearance()
            updateToggleAppearance()
            if userInitiated || !wasWarning {
                AppDelegate.shared?.model.showTransient(
                    .message(
                        symbol: "menubar.rectangle",
                        title: L("Thứ tự thanh menu bị ngược", "Menu bar separator inverted"),
                        detail: L("Giữ ⌘ và kéo vạch | sang bên trái nút thu gọn", "Hold ⌘ and drag the | divider to the left of the toggle button")
                    ),
                    seconds: 4.5,
                    bypassFilter: true
                )
            }
            return
        }

        orderWarning = false
        setCollapsedFlag(true)
        separatorItem?.length = computeCollapseLength()
        updateSeparatorAppearance()
        updateToggleAppearance()

        if let frame = toggleItem?.button?.window?.frame,
           frame.insetBy(dx: -4, dy: -4).contains(NSEvent.mouseLocation) {
            suppressHoverUntilExit = true
        }
    }

    /// macOS 27: đọc app nào có icon bên phải nút (Trợ năng), rồi nhờ macOS chỉ giữ icon của các app đó.
    private func collapseNatively(userInitiated: Bool) {
        guard AXIsProcessTrusted() else {
            setCollapsedFlag(false)
            updateToggleAppearance()
            if userInitiated {
                if !didPromptAccessibility {
                    didPromptAccessibility = true
                    let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                    _ = AXIsProcessTrustedWithOptions(options)
                }
                AppDelegate.shared?.model.showTransient(
                    .message(
                        symbol: "menubar.rectangle",
                        title: L("Cần quyền Trợ năng", "Accessibility needed"),
                        detail: L("Bật Super Notch trong Cài đặt hệ thống › Quyền riêng tư & Bảo mật › Trợ năng để thu gọn icon",
                                  "Turn on Super Notch in System Settings › Privacy & Security › Accessibility to collapse icons")
                    ),
                    seconds: 4.5,
                    bypassFilter: true
                )
            }
            return
        }
        guard let toggleFrame = toggleItem?.button?.window?.frame, toggleFrame.width > 0 else {
            setCollapsedFlag(false)
            updateToggleAppearance()
            return
        }

        nativeGeneration += 1
        let generation = nativeGeneration
        orderWarning = false
        setCollapsedFlag(true)
        updateToggleAppearance()
        if toggleFrame.insetBy(dx: -4, dy: -4).contains(NSEvent.mouseLocation) {
            suppressHoverUntilExit = true
        }

        MenuBarStatusItemInventory.allowedBundleIdentifiers(rightOf: toggleFrame.maxX) { [weak self] allowed in
            guard let self, generation == self.nativeGeneration, self.collapsed else { return }
            NativeMenuBarVisibility.activate(allowedBundleIdentifiers: allowed) { [weak self] assertion in
                guard let self, generation == self.nativeGeneration, self.collapsed else {
                    if let assertion { NativeMenuBarVisibility.invalidate(assertion) }
                    return
                }
                guard let assertion else {
                    self.setCollapsedFlag(false)
                    self.updateToggleAppearance()
                    if userInitiated {
                        AppDelegate.shared?.model.showTransient(
                            .message(
                                symbol: "menubar.rectangle",
                                title: L("Không thu gọn được", "Couldn't collapse"),
                                detail: L("macOS từ chối ẩn icon thanh menu lúc này", "macOS refused to hide menu bar icons right now")
                            ),
                            seconds: 3.5,
                            bypassFilter: true
                        )
                    }
                    return
                }
                if let old = self.nativeAssertion { NativeMenuBarVisibility.invalidate(old) }
                self.nativeAssertion = assertion
            }
        }
    }

    private func releaseNativeAssertion() {
        nativeGeneration += 1
        if let assertion = nativeAssertion {
            NativeMenuBarVisibility.invalidate(assertion)
            nativeAssertion = nil
        }
    }

    private func setCollapsedFlag(_ value: Bool) {
        guard collapsed != value else { return }
        isUpdatingCollapseState = true
        collapsed = value
        isUpdatingCollapseState = false
    }

    // MARK: - Khởi tạo & dọn dẹp Status Items

    private func installIfNeeded() {
        if toggleItem == nil {
            let toggle = NSStatusBar.system.statusItem(withLength: Self.toggleLength)
            toggle.autosaveName = Self.toggleAutosaveName
            if let button = toggle.button {
                button.target = self
                button.action = #selector(handleToggleClick(_:))
                button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            }
            toggleItem = toggle
        }

        // Tạo separator SAU toggle để macOS đặt vạch | bên trái nút thu gọn theo mặc định.
        // macOS 27 không cần vạch: nút thu gọn là ranh giới.
        if separatorItem == nil && !usesNativeHiding {
            let separator = NSStatusBar.system.statusItem(withLength: Self.separatorExpandedLength)
            separator.autosaveName = Self.separatorAutosaveName
            if let button = separator.button {
                button.imagePosition = .imageOnly
                (button.cell as? NSButtonCell)?.highlightsBy = []
            }
            separatorItem = separator
        }

        if screenObserver == nil {
            screenObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleScreenParametersChanged()
                }
            }
        }

        setCollapsedFlag(false)
        orderWarning = false
        separatorItem?.length = Self.separatorExpandedLength
        updateSeparatorAppearance()
        updateToggleAppearance()
        syncHoverMonitor()

        if autoHideEnabled && autoHideSeconds > 0 {
            scheduleAutoHide()
        }
    }

    /// `removeItems == false` (thoát app): giữ nguyên hai biểu tượng cho tới khi tiến trình kết thúc.
    private func teardownRuntime(removeItems: Bool) {
        releaseNativeAssertion()
        cancelAutoHide()
        cancelHoverDwell()
        removeHoverMonitors()

        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }

        if removeItems {
            if let toggle = toggleItem {
                toggle.menu = nil
                StatusItemPositionKeeper.remove(toggle, autosaveName: Self.toggleAutosaveName)
                toggleItem = nil
            }
            if let separator = separatorItem {
                StatusItemPositionKeeper.remove(separator, autosaveName: Self.separatorAutosaveName)
                separatorItem = nil
            }
        } else {
            toggleItem?.menu = nil
            separatorItem?.length = Self.separatorExpandedLength
        }

        isContextMenuOpen = false
        suppressHoverUntilExit = false
        orderWarning = false
        setCollapsedFlag(false)
    }

    // MARK: - Bảo vệ thứ tự & tính độ rộng động

    private func isOrderInverted() -> Bool {
        guard let sepWin = separatorItem?.button?.window,
              let togWin = toggleItem?.button?.window,
              let sepScreen = sepWin.screen,
              let togScreen = togWin.screen,
              sepScreen == togScreen,
              sepWin.frame.width > 0,
              togWin.frame.width > 0 else {
            return false
        }
        return sepWin.frame.minX >= togWin.frame.minX
    }

    private func computeCollapseLength() -> CGFloat {
        let screen = toggleItem?.button?.window?.screen ?? NSScreen.main ?? NSScreen.screens.first
        return Self.collapseLength(
            screenWidth: screen?.frame.width ?? 1600,
            auxiliaryTopRightWidth: screen?.auxiliaryTopRightArea?.width
        )
    }

    /// macOS bỏ qua status item có cửa sổ (độ dài + ~16pt lề) rộng hơn nửa màn hình, nên vạch dài bằng cả màn hình
    /// (màn không tai thỏ) không đẩy được gì. Đo trên màn 1920pt: 940 ẩn được, 955 bị bỏ qua.
    nonisolated static func collapseLength(screenWidth: CGFloat, auxiliaryTopRightWidth: CGFloat?) -> CGFloat {
        let desired: CGFloat
        if let aux = auxiliaryTopRightWidth, aux > 0 {
            desired = ceil(aux) + 80
        } else {
            desired = ceil(screenWidth)
        }
        let systemCap = floor(screenWidth / 2) - 40
        return max(separatorExpandedLength, min(desired, systemCap))
    }

    private func handleScreenParametersChanged() {
        guard enabled, collapsed else { return }
        separatorItem?.length = computeCollapseLength()
    }

    // MARK: - Giao diện nút & vạch ngăn

    private func updateToggleAppearance() {
        guard let button = toggleItem?.button else { return }
        let symbolName = iconStyle.symbol(collapsed: collapsed)
        let desc = collapsed
            ? L("Hiện biểu tượng thanh menu", "Expand menu bar icons")
            : L("Thu gọn biểu tượng thanh menu", "Collapse menu bar icons")
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: desc)?
            .withSymbolConfiguration(config)
        image?.isTemplate = true
        button.image = image
        button.imagePosition = .imageOnly
        button.toolTip = collapsed
            ? L("Bấm để hiện biểu tượng thanh menu · Chuột phải để tuỳ chọn", "Click to expand menu bar icons · Right-click for options")
            : L("Bấm để thu gọn biểu tượng thanh menu · Chuột phải để tuỳ chọn", "Click to collapse menu bar icons · Right-click for options")
    }

    private func updateSeparatorAppearance() {
        guard let button = separatorItem?.button else { return }
        if collapsed {
            button.image = nil
            button.toolTip = nil
        } else {
            button.image = separatorImage
            button.imagePosition = .imageOnly
            button.toolTip = L(
                "Giữ ⌘ và kéo vạch | — các biểu tượng bên trái vạch này sẽ được thu gọn",
                "Hold ⌘ and drag the | divider — icons to its left will be hidden"
            )
        }
    }

    private static func makeSeparatorImage() -> NSImage {
        let size = NSSize(width: 6, height: 14)
        let image = NSImage(size: size, flipped: false) { _ in
            let rect = NSRect(x: 2.25, y: 1.0, width: 1.5, height: 12.0)
            NSColor.black.withAlphaComponent(0.55).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 0.75, yRadius: 0.75).fill()
            return true
        }
        image.isTemplate = true
        return image
    }

    // MARK: - Tự thu gọn lại (Auto-rehide)

    private func scheduleAutoHide(after delay: TimeInterval? = nil) {
        cancelAutoHide()
        guard enabled, !collapsed, autoHideEnabled, autoHideSeconds > 0 else { return }
        let wait = delay ?? autoHideSeconds
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.attemptAutoHide()
            }
        }
        autoHideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }

    private func cancelAutoHide() {
        autoHideWork?.cancel()
        autoHideWork = nil
    }

    private func attemptAutoHide() {
        autoHideWork = nil
        guard enabled, !collapsed, autoHideEnabled, autoHideSeconds > 0 else { return }

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: {
            mouse.x >= $0.frame.minX && mouse.x <= $0.frame.maxX
                && mouse.y >= $0.frame.minY && mouse.y <= $0.frame.maxY
        }) ?? toggleItem?.button?.window?.screen ?? NSScreen.main ?? NSScreen.screens.first

        let inMenuBarStrip = screen.map { mouse.y >= $0.frame.maxY - 36 } ?? false
        let isEventTracking = RunLoop.current.currentMode == .eventTracking || isContextMenuOpen

        if inMenuBarStrip || isEventTracking {
            scheduleAutoHide(after: Self.autoHideDeferDelay)
            return
        }

        collapse(userInitiated: false)
    }

    // MARK: - Rê chuột để mở rộng (Hover to Expand)

    private func syncHoverMonitor() {
        if enabled && hoverToExpand {
            installHoverMonitors()
        } else {
            removeHoverMonitors()
            cancelHoverDwell()
            suppressHoverUntilExit = false
        }
    }

    private func installHoverMonitors() {
        if globalHoverMonitor == nil {
            globalHoverMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleHoverMouseMoved()
                }
            }
        }
        if localHoverMonitor == nil {
            localHoverMonitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
                MainActor.assumeIsolated {
                    self?.handleHoverMouseMoved()
                }
                return event
            }
        }
    }

    private func removeHoverMonitors() {
        if let globalHoverMonitor {
            NSEvent.removeMonitor(globalHoverMonitor)
            self.globalHoverMonitor = nil
        }
        if let localHoverMonitor {
            NSEvent.removeMonitor(localHoverMonitor)
            self.localHoverMonitor = nil
        }
    }

    private func cancelHoverDwell() {
        hoverDwellWork?.cancel()
        hoverDwellWork = nil
    }

    private func handleHoverMouseMoved() {
        guard enabled, hoverToExpand, collapsed else {
            cancelHoverDwell()
            suppressHoverUntilExit = false
            return
        }
        guard let frame = toggleItem?.button?.window?.frame else {
            cancelHoverDwell()
            return
        }

        let hitRect = frame.insetBy(dx: -4, dy: -4)
        if hitRect.contains(NSEvent.mouseLocation) {
            guard !suppressHoverUntilExit, hoverDwellWork == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.hoverDwellWork = nil
                    guard self.enabled, self.hoverToExpand, self.collapsed,
                          !self.suppressHoverUntilExit,
                          let currentFrame = self.toggleItem?.button?.window?.frame,
                          currentFrame.insetBy(dx: -4, dy: -4).contains(NSEvent.mouseLocation) else {
                        return
                    }
                    self.expand()
                }
            }
            hoverDwellWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.hoverDwellDelay, execute: work)
        } else {
            suppressHoverUntilExit = false
            cancelHoverDwell()
        }
    }

    // MARK: - Nhấn chuột & Menu ngữ cảnh

    @objc private func handleToggleClick(_ sender: Any?) {
        guard let event = NSApp.currentEvent else {
            toggleCollapsed()
            return
        }
        let isRightClick = event.type == .rightMouseUp
            || (event.type == .leftMouseUp && event.modifierFlags.contains(.control))
        if isRightClick {
            showContextMenu()
        } else {
            toggleCollapsed()
        }
    }

    private func showContextMenu() {
        guard let toggleItem, let button = toggleItem.button else { return }
        let menu = buildContextMenu()
        menu.delegate = self
        toggleItem.menu = menu
        button.performClick(nil)
    }

    private func buildContextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        if orderWarning {
            let warningItem = NSMenuItem(
                title: L("Giữ ⌘ và kéo vạch | sang trái nút này", "Hold ⌘ and drag | left of this button"),
                action: nil,
                keyEquivalent: ""
            )
            warningItem.isEnabled = false
            warningItem.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
            menu.addItem(warningItem)
            menu.addItem(.separator())
        }

        let toggleTitle = collapsed
            ? L("Hiện biểu tượng thanh menu", "Expand Menu Bar Icons")
            : L("Thu gọn biểu tượng thanh menu", "Collapse Menu Bar Icons")
        let toggleMenuItem = NSMenuItem(title: toggleTitle, action: #selector(menuToggleCollapsed(_:)), keyEquivalent: "")
        toggleMenuItem.target = self
        toggleMenuItem.image = NSImage(systemSymbolName: iconStyle.symbol(collapsed: collapsed), accessibilityDescription: nil)
        menu.addItem(toggleMenuItem)

        menu.addItem(.separator())

        let autoHideTitle: String
        if autoHideSeconds > 0 {
            let secText = autoHideSeconds.rounded() == autoHideSeconds
                ? "\(Int(autoHideSeconds))s"
                : String(format: "%.1fs", autoHideSeconds)
            autoHideTitle = L("Tự thu gọn lại (\(secText))", "Auto-rehide (\(secText))")
        } else {
            autoHideTitle = L("Tự thu gọn lại", "Auto-rehide")
        }
        let autoHideItem = NSMenuItem(title: autoHideTitle, action: #selector(menuToggleAutoHide(_:)), keyEquivalent: "")
        autoHideItem.target = self
        autoHideItem.state = autoHideEnabled ? .on : .off
        menu.addItem(autoHideItem)

        let settingsItem = NSMenuItem(
            title: L("Mở Cài đặt thanh menu…", "Open Menu Bar Settings…"),
            action: #selector(menuOpenSettings(_:)),
            keyEquivalent: ""
        )
        settingsItem.target = self
        settingsItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let disableItem = NSMenuItem(
            title: L("Tắt ẩn biểu tượng thanh menu", "Disable Menu Bar Hider"),
            action: #selector(menuDisableHider(_:)),
            keyEquivalent: ""
        )
        disableItem.target = self
        menu.addItem(disableItem)

        return menu
    }

    @objc private func menuToggleCollapsed(_ sender: Any?) {
        toggleCollapsed()
    }

    @objc private func menuToggleAutoHide(_ sender: Any?) {
        autoHideEnabled.toggle()
    }

    @objc private func menuOpenSettings(_ sender: Any?) {
        AppDelegate.shared?.showSettings(section: .menuBar)
    }

    @objc private func menuDisableHider(_ sender: Any?) {
        enabled = false
    }

    func menuWillOpen(_ menu: NSMenu) {
        isContextMenuOpen = true
    }

    func menuDidClose(_ menu: NSMenu) {
        isContextMenuOpen = false
        toggleItem?.menu = nil
    }
}

// MARK: - Chế độ Thuyết trình (Ẩn toàn bộ Tai thỏ & giữ máy thức)

@MainActor
final class PresentationModeController: NSObject, ObservableObject {
    static let shared = PresentationModeController()

    nonisolated private static let statusAutosaveName = "SuperNotch.PresentationMode"

    @Published private(set) var isActive: Bool = false

    private var previousKeepAwakeActive = false
    private var previousKeepAwakeDuration: KeepAwakeDuration = .indefinite
    private var previousHidden = false
    private var statusItem: NSStatusItem?
    private weak var activeModel: NotchModel?

    private override init() {
        super.init()
    }

    func toggle(model: NotchModel) {
        setActive(!isActive, model: model)
    }

    /// Khối Tập trung (chủ của Giữ thức) tắt giữa lúc thuyết trình: thuyết trình nhận luôn phần giữ thức,
    /// giữ thức vô thời hạn cho tới khi thoát thuyết trình rồi tắt (như thể thuyết trình đã tự bật nó).
    func adoptKeepAwake() {
        guard isActive else { return }
        previousKeepAwakeActive = false
        let power = PowerManager.shared
        if !power.isKeepAwakeActive || power.keepAwakeEndsAt != nil {
            power.startKeepAwake(duration: .indefinite)
        }
    }

    func setActive(_ on: Bool, model: NotchModel) {
        if on {
            guard !isActive else { return }
            previousHidden = model.hidden
            // Giữ thức hẹn giờ có thể hết giữa buổi thuyết trình: coi như chưa bật, thuyết trình bật vô thời hạn rồi tắt khi thoát.
            previousKeepAwakeActive = PowerManager.shared.isKeepAwakeActive && PowerManager.shared.keepAwakeEndsAt == nil
            previousKeepAwakeDuration = PowerSettings.shared.keepAwakeDuration
            activeModel = model
            isActive = true

            model.dismissTransient()
            BorderGlowController.shared.hide()
            model.hidden = true
            if let controller = AppDelegate.shared?.controller {
                controller.collapse(restoreFocus: false)
                controller.syncPanelVisibility(immediateHide: true)
            }

            if !previousKeepAwakeActive {
                PowerManager.shared.startKeepAwake(duration: .indefinite)
            }

            installStatusItem()
        } else {
            guard isActive else { return }
            isActive = false
            removeStatusItem()
            activeModel = nil

            model.hidden = previousHidden
            if !previousKeepAwakeActive {
                PowerManager.shared.stopKeepAwake()
                PowerSettings.shared.keepAwakeDuration = previousKeepAwakeDuration
            }

            AppDelegate.shared?.controller?.syncPanelVisibility()

            if !model.hidden {
                model.showTransient(
                    .message(
                        symbol: "play.rectangle.on.rectangle",
                        title: L("Đã tắt Chế độ Thuyết trình", "Presentation Mode off"),
                        detail: L("Tai thỏ đã hiển thị trở lại", "Notch visibility restored")
                    ),
                    seconds: 2.5,
                    bypassFilter: true
                )
            }
        }
    }

    /// Gọi lúc thoát app: không gỡ biểu tượng (để macOS giữ vị trí), tiến trình kết thúc là nó tự biến mất.
    func stop() {
        if isActive && !previousKeepAwakeActive {
            PowerSettings.shared.keepAwakeDuration = previousKeepAwakeDuration
        }
        isActive = false
        activeModel = nil
    }

    private func installStatusItem() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = Self.statusAutosaveName
        if let button = item.button {
            let desc = L("Chế độ Thuyết trình đang bật — bấm để tắt", "Presentation Mode active — click to exit")
            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            let image = NSImage(systemSymbolName: "play.rectangle.on.rectangle.fill", accessibilityDescription: desc)?
                .withSymbolConfiguration(config)
            image?.isTemplate = true
            button.image = image
            button.imagePosition = .imageOnly
            button.toolTip = L("Chế độ Thuyết trình đang bật · Bấm để tắt", "Presentation Mode active · Click to exit")
            button.target = self
            button.action = #selector(handleStatusItemClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item
    }

    private func removeStatusItem() {
        if let item = statusItem {
            StatusItemPositionKeeper.remove(item, autosaveName: Self.statusAutosaveName)
            statusItem = nil
        }
    }

    @objc private func handleStatusItemClick(_ sender: Any?) {
        guard let model = activeModel ?? AppDelegate.shared?.model else {
            removeStatusItem()
            stop()
            return
        }
        setActive(false, model: model)
    }
}
