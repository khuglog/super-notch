// Super Notch — Điều phối Cuộn mượt trên luồng chính: bật / tắt engine theo công tắc và quyền Trợ năng,
// theo dõi app đang chạy (danh sách bỏ qua, app cuộn khác gây làm mượt hai lần).

import AppKit
import Combine

@MainActor
final class SmoothScrollManager: ObservableObject {
    static let shared = SmoothScrollManager()

    enum Status: Equatable {
        case off
        case needsAccessibility
        case running
        case failed
    }

    struct RunningApp: Identifiable, Equatable {
        let id: String      // bundle ID
        let name: String
    }

    @Published private(set) var status: Status = .off
    /// Tên các app cuộn mượt khác đang chạy (Mos, Mac Mouse Fix, LinearMouse…), dò theo bundle ID / tên.
    @Published private(set) var conflictingApps: [String] = []
    /// App thường đang chạy (có Dock), để thêm nhanh vào danh sách bỏ qua.
    @Published private(set) var runningApps: [RunningApp] = []

    private let engine = SmoothScrollEngine()
    private var observers: [NSObjectProtocol] = []
    private var trustCancellable: AnyCancellable?
    private var isSetUp = false

    private init() {}

    /// Gọi một lần từ applicationDidFinishLaunching.
    func setup() {
        guard !isSetUp else { return }
        isSetUp = true
        SmoothScrollSettings.shared.push()
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
        SmoothScrollShared.state.withLock { $0.frontmostPID = frontPID }

        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { SmoothScrollManager.shared.refreshRunningApps() }
            })
        }
        observers.append(nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier ?? 0
            SmoothScrollShared.state.withLock { $0.frontmostPID = pid }
            MainActor.assumeIsolated { SmoothScrollManager.shared.retryIfFailed() }
        })
        // Quyền Trợ năng đổi (người dùng vừa bật trong Cài đặt hệ thống, hoặc bị gỡ) → bật / tắt engine theo.
        trustCancellable = PermissionCenter.shared.$accessibilityTrusted
            .removeDuplicates()
            .sink { _ in
                MainActor.assumeIsolated { SmoothScrollManager.shared.sync() }
            }
        refreshRunningApps()
        sync()
    }

    /// Đồng bộ engine với công tắc + quyền Trợ năng. Gọi lại bao nhiêu lần cũng được.
    func sync() {
        guard isSetUp else { return }
        guard SmoothScrollSettings.shared.enabled else {
            engine.stop()
            setStatus(.off)
            return
        }
        guard AXIsProcessTrusted() else {
            engine.stop()
            setStatus(.needsAccessibility)
            return
        }
        if engine.isRunning {
            setStatus(.running)
            return
        }
        if engine.start() {
            setStatus(.running)
            Diag.log("Cuộn mượt: đã chạy event tap")
        } else {
            setStatus(.failed)
            Diag.log("Cuộn mượt: không tạo được event tap (quyền Trợ năng chưa nhận)")
        }
    }

    /// Bật từ tai thỏ: thiếu quyền thì mở luôn Cài đặt Trợ năng (không có chỗ giải thích trên tai thỏ).
    func toggleFromNotch() {
        let settings = SmoothScrollSettings.shared
        if settings.enabled && (status == .needsAccessibility || status == .failed) {
            PermissionCenter.shared.requestAccessibility()
            return
        }
        settings.enabled.toggle()
        if settings.enabled && !AXIsProcessTrusted() {
            PermissionCenter.shared.requestAccessibility()
        }
    }

    func tearDown() {
        engine.stop()
        let nc = NSWorkspace.shared.notificationCenter
        observers.forEach { nc.removeObserver($0) }
        observers.removeAll()
        trustCancellable = nil
    }

    private func retryIfFailed() {
        if status == .failed || status == .needsAccessibility { sync() }
    }

    private func setStatus(_ s: Status) {
        if status != s { status = s }
    }

    // MARK: App đang chạy

    func refreshRunningApps() {
        let me = Bundle.main.bundleIdentifier
        let excluded = Set(SmoothScrollSettings.shared.excludedApps)
        var pids = Set<pid_t>()
        var conflicts: [String] = []
        var regular: [String: RunningApp] = [:]
        for app in NSWorkspace.shared.runningApplications {
            guard let id = app.bundleIdentifier, id != me else { continue }
            if excluded.contains(id) { pids.insert(app.processIdentifier) }
            if let name = Self.conflictName(bundleID: id, name: app.localizedName), !conflicts.contains(name) {
                conflicts.append(name)
            }
            if app.activationPolicy == .regular, regular[id] == nil {
                regular[id] = RunningApp(id: id, name: app.localizedName ?? id)
            }
        }
        let excludedPIDs = pids
        SmoothScrollShared.state.withLock { $0.excludedPIDs = excludedPIDs }
        conflicts.sort()
        if conflicts != conflictingApps { conflictingApps = conflicts }
        let apps = regular.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        if apps != runningApps { runningApps = apps }
    }

    /// Các app làm mượt con lăn phổ biến (dò tốt nhất có thể, chỉ để cảnh báo).
    private static let conflictBundleIDs: [String: String] = [
        "com.caldis.Mos": "Mos",
        "com.nuebling.mac-mouse-fix": "Mac Mouse Fix",
        "com.nuebling.mac-mouse-fix.helper": "Mac Mouse Fix",
        "com.lujjjh.LinearMouse": "LinearMouse",
        "com.naotanhaocan.BetterMouse": "BetterMouse",
        "com.galambalazs.SmoothScroll": "SmoothScroll",
        "com.smoothscroll.SmoothScroll": "SmoothScroll",
        "jp.plentycom.boa.SteerMouse": "SteerMouse",
    ]
    private static let conflictNames: [String: String] = [
        "mos": "Mos",
        "mac mouse fix": "Mac Mouse Fix",
        "mac mouse fix helper": "Mac Mouse Fix",
        "linearmouse": "LinearMouse",
        "bettermouse": "BetterMouse",
        "smoothscroll": "SmoothScroll",
        "smooze": "Smooze",
        "smooze pro": "Smooze",
        "steermouse": "SteerMouse",
    ]

    private static func conflictName(bundleID: String, name: String?) -> String? {
        if let n = conflictBundleIDs[bundleID] { return n }
        if let name, let n = conflictNames[name.lowercased()] { return n }
        let lower = bundleID.lowercased()
        if lower.contains("smoothscroll") { return "SmoothScroll" }
        if lower.contains("mac-mouse-fix") { return "Mac Mouse Fix" }
        return nil
    }
}
