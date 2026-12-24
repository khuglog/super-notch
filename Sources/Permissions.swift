// Super Notch — Trung tâm quản lý & đồng bộ quyền hệ thống (TCC) theo chuẩn macOS 14+.

import AppKit
import ApplicationServices
import AVFoundation
import CoreBluetooth
import CoreGraphics
import Darwin
import EventKit
import SwiftUI

enum PermissionKind: String, CaseIterable, Identifiable {
    case accessibility
    case microphone
    case bluetooth
    case screenRecording
    case camera
    case calendar
    case reminders
    case automation
    case fullDiskAccess

    var id: String { rawValue }

    var title: String {
        switch self {
        case .accessibility: return L("Trợ năng (Accessibility)", "Accessibility")
        case .microphone: return L("Micro", "Microphone")
        case .bluetooth: return L("Bluetooth", "Bluetooth")
        case .screenRecording: return L("Ghi màn hình", "Screen Recording")
        case .camera: return L("Camera", "Camera")
        case .calendar: return L("Lịch (Calendar)", "Calendar")
        case .reminders: return L("Lời nhắc (Reminders)", "Reminders")
        case .automation: return L("Tự động hoá (Notes / Music)", "Automation (Notes / Music)")
        case .fullDiskAccess: return L("Truy cập ổ đĩa đầy đủ", "Full Disk Access")
        }
    }

    var detail: String {
        switch self {
        case .accessibility:
            return L("Dịch nhanh, xếp cửa sổ, ⌘X/⌘V Finder, Paste Stack và lau bàn phím.",
                     "Quick Translate, Window layouts, Finder ⌘X/⌘V, Paste Stack & Clean Keyboard.")
        case .microphone:
            return L("Vẽ sóng âm khi có app ghi âm và thu giọng nói lúc quay màn hình.",
                     "Live waveform during audio recording and mic capture while screen recording.")
        case .bluetooth:
            return L("Đọc phần trăm pin AirPods và phụ kiện Bluetooth kết nối.",
                     "Read battery percentages for connected AirPods and Bluetooth accessories.")
        case .screenRecording:
            return L("Chụp ảnh nâng cao, quay màn hình và thu âm thanh hệ thống.",
                     "Advanced screenshots, screen recording & system audio capture.")
        case .camera:
            return L("Hiển thị khung webcam nổi tuỳ chọn khi quay màn hình.",
                     "Optional floating webcam overlay while recording screen.")
        case .calendar:
            return L("Xem sự kiện trong ngày, nhắc lịch họp và nút tham gia nhanh trên tai thỏ.",
                     "View today's schedule, meeting alerts, and one-click Join on the notch.")
        case .reminders:
            return L("Đồng bộ danh sách việc cần làm và tạo lời nhắc nhanh trên tai thỏ.",
                     "Sync to-do items and create quick natural-language reminders from the notch.")
        case .automation:
            return L("Lưu ghi chú vào app Notes và đọc nhạc từ Apple Music / Spotify.",
                     "Save notes to Apple Notes and read playback from Apple Music / Spotify.")
        case .fullDiskAccess:
            return L("Quét sâu rác hệ thống, gỡ app sạch file thừa và dò file lớn.",
                     "Deep system junk scan, full app uninstaller & large file finder.")
        }
    }

    var symbol: String {
        switch self {
        case .accessibility: return "hand.raised.fill"
        case .microphone: return "mic.fill"
        case .bluetooth: return "airpodspro"
        case .screenRecording: return "rectangle.dashed.badge.record"
        case .camera: return "video.fill"
        case .calendar: return "calendar"
        case .reminders: return "checklist"
        case .automation: return "gearshape.2.fill"
        case .fullDiskAccess: return "internaldrive.fill"
        }
    }

    var settingsURL: URL? {
        let anchor: String
        switch self {
        case .accessibility: anchor = "Privacy_Accessibility"
        case .microphone: anchor = "Privacy_Microphone"
        case .bluetooth: anchor = "Privacy_Bluetooth"
        case .screenRecording: anchor = "Privacy_ScreenCapture"
        case .camera: anchor = "Privacy_Camera"
        case .calendar: anchor = "Privacy_Calendars"
        case .reminders: anchor = "Privacy_Reminders"
        case .automation: anchor = "Privacy_Automation"
        case .fullDiskAccess: anchor = "Privacy_AllFiles"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")
    }
}

enum PermissionState: Equatable {
    case granted
    case denied
    case notAsked
    case perTarget(String)

    var isGranted: Bool { self == .granted }

    var badgeText: String {
        switch self {
        case .granted: return L("Đã cấp", "Granted")
        case .denied: return L("Chưa cấp", "Not Granted")
        case .notAsked: return L("Chưa hỏi", "Not Asked")
        case .perTarget(let text): return text
        }
    }

    var tint: Color {
        switch self {
        case .granted: return .green
        case .denied: return .orange
        case .notAsked, .perTarget: return .secondary
        }
    }
}

@MainActor
final class PermissionCenter: ObservableObject {
    static let shared = PermissionCenter()

    @Published private(set) var accessibilityTrusted: Bool
    @Published private(set) var microphoneStatus: AVAuthorizationStatus
    @Published private(set) var cameraStatus: AVAuthorizationStatus
    @Published private(set) var calendarStatus: EKAuthorizationStatus
    @Published private(set) var remindersStatus: EKAuthorizationStatus
    @Published private(set) var screenRecordingGranted: Bool
    @Published private(set) var bluetoothStatus: CBManagerAuthorization
    @Published private(set) var fullDiskAccessGranted: Bool
    @Published private(set) var isAdHocSigned: Bool
    @Published private(set) var isResettingAccessibility = false
    @Published private(set) var isResettingScreenRecording = false
    @Published private(set) var lastGrantHint: String?
    @Published private(set) var cachedAutomationState: PermissionState = .perTarget(L("Theo từng app", "Per app"))

    private var observers: [NSObjectProtocol] = []
    private var distObservers: [NSObjectProtocol] = []
    private var pollTimer: Timer?
    private var awaitingDeadline: Date?
    private var awaitingKind: PermissionKind?
    private var automationCheckGen = 0
    private var lastAutomationCheck: Date?
    private var verifiedScreenRecordingThisSession = false
    /// App đang ở trước gần nhất: chỉ làm mới quyền khi chuyển vào / ra Cài đặt hệ thống.
    private var lastActiveBundleID: String?

    private init() {
        accessibilityTrusted = AXIsProcessTrusted()
        microphoneStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        cameraStatus = AVCaptureDevice.authorizationStatus(for: .video)
        calendarStatus = EKEventStore.authorizationStatus(for: .event)
        remindersStatus = EKEventStore.authorizationStatus(for: .reminder)
        screenRecordingGranted = CGPreflightScreenCaptureAccess() || Self.hasWindowTitleScreenRecordingAccess()
        bluetoothStatus = CBManager.authorization
        fullDiskAccessGranted = Self.checkFullDiskAccess()
        isAdHocSigned = UpdateSecurity.currentIsAdHoc
        installObservers()
        refreshAutomationStateAsync()
    }

    private func installObservers() {
        let ax = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.accessibility.api"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                MainActor.assumeIsolated { self?.refresh() }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
        distObservers.append(ax)

        let ws = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let bundleID = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated {
                guard let self else { return }
                let settingsID = "com.apple.systempreferences"
                let previous = self.lastActiveBundleID
                self.lastActiveBundleID = bundleID
                // Quyền chỉ đổi trong Cài đặt hệ thống: khỏi dò lại mọi quyền mỗi lần chuyển app.
                if bundleID == settingsID || previous == settingsID { self.refresh() }
                if bundleID == settingsID {
                    AppMusicBridge.shared?.clearDenied()
                }
            }
        }
        observers.append(ws)

        let appActive = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refresh()
                AppMusicBridge.shared?.clearDenied()
            }
        }
        observers.append(appActive)
    }

    private nonisolated static func checkFullDiskAccess() -> Bool {
        let fm = FileManager.default
        let fileProbes = [
            "/Library/Application Support/com.apple.TCC/TCC.db",
            NSHomeDirectory() + "/Library/Safari/Bookmarks.plist",
            NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db",
            NSHomeDirectory() + "/Library/Safari/CloudTabs.db",
        ]
        for path in fileProbes where fm.fileExists(atPath: path) {
            let fd = Darwin.open(path, O_RDONLY)
            if fd >= 0 {
                Darwin.close(fd)
                return true
            }
            return false
        }
        let mailDir = NSHomeDirectory() + "/Library/Mail"
        if fm.fileExists(atPath: mailDir) {
            return (try? fm.contentsOfDirectory(atPath: mailDir)) != nil
        }
        return false
    }

    private nonisolated static func hasWindowTitleScreenRecordingAccess() -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        let myPID = Int(ProcessInfo.processInfo.processIdentifier)
        let ignoredOwners: Set<String> = ["WindowServer", "Dock", "ControlCenter", "SystemUIServer", "NotificationCenter", "Spotlight", "Wallpaper"]
        for info in list {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? Int, pid != myPID,
                  let owner = info[kCGWindowOwnerName as String] as? String, !ignoredOwners.contains(owner) else {
                continue
            }
            if let title = info[kCGWindowName as String] as? String, !title.isEmpty {
                return true
            }
        }
        return false
    }

    // MARK: - Theo dõi thông minh

    /// Cửa sổ có danh sách quyền đang mở: làm mới một lần lúc mở. Không dò liên tục nữa — quay lại app
    /// (sau khi bật quyền trong Cài đặt hệ thống) đã tự làm mới qua thông báo kích hoạt app, còn lúc vừa
    /// bấm "Mở Cài đặt" thì beginAwaitingGrant dò mỗi giây trong tối đa 90 giây.
    func setInteractiveMonitoring(_ active: Bool) {
        if active { refresh(forceAutomation: true) }
    }

    func beginAwaitingGrant(kind: PermissionKind? = nil, seconds: TimeInterval = 90) {
        awaitingKind = kind
        awaitingDeadline = Date().addingTimeInterval(seconds)
        syncTimer()
    }

    private func syncTimer() {
        let now = Date()
        let awaiting = awaitingDeadline.map { now < $0 } ?? false
        if !awaiting {
            awaitingDeadline = nil
            awaitingKind = nil
        }
        let needsTimer = awaiting

        if needsTimer {
            if pollTimer == nil {
                let t = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.refresh()
                        self.syncTimer()
                    }
                }
                t.tolerance = 0.2
                RunLoop.main.add(t, forMode: .common)
                pollTimer = t
            }
        } else {
            pollTimer?.invalidate()
            pollTimer = nil
        }
    }

    // MARK: - Làm mới trạng thái

    func refresh(forceAutomation: Bool = false) {
        let newAX = AXIsProcessTrusted()
        let newMic = AVCaptureDevice.authorizationStatus(for: .audio)
        let newCam = AVCaptureDevice.authorizationStatus(for: .video)
        let newCal = EKEventStore.authorizationStatus(for: .event)
        let newRem = EKEventStore.authorizationStatus(for: .reminder)
        let newSC = CGPreflightScreenCaptureAccess() || verifiedScreenRecordingThisSession || Self.hasWindowTitleScreenRecordingAccess()
        let newBT = CBManager.authorization
        let newFDA = Self.checkFullDiskAccess()
        let newAdHoc = UpdateSecurity.currentIsAdHoc

        let axChanged = (newAX != accessibilityTrusted)
        if axChanged { accessibilityTrusted = newAX }
        if newMic != microphoneStatus { microphoneStatus = newMic }
        if newCam != cameraStatus { cameraStatus = newCam }
        if newCal != calendarStatus {
            calendarStatus = newCal
            CalendarReminderStore.shared.refresh()
        }
        if newRem != remindersStatus {
            remindersStatus = newRem
            CalendarReminderStore.shared.refresh()
        }
        if newSC != screenRecordingGranted { screenRecordingGranted = newSC }
        if newBT != bluetoothStatus { bluetoothStatus = newBT }
        if newFDA != fullDiskAccessGranted { fullDiskAccessGranted = newFDA }
        if newAdHoc != isAdHocSigned { isAdHocSigned = newAdHoc }

        if axChanged || newAX {
            FileCutMove.shared.syncTrust()
            PasteStack.shared.refresh()
            if axChanged {
                DisplayManager.shared.updateBrightnessKeySync()
                // Cấp Trợ năng sau khi mở app thì Handoff bật luôn phần dò app đang mở trên thiết bị khác.
                HandoffCenter.shared.refreshObservers()
            }
        }
        if newAX {
            TranslateModel.shared.needsPermission = false
            lastGrantHint = nil
        }
        if newMic == .authorized {
            AppDelegate.shared?.model.micDenied = false
            AppDelegate.shared?.recording?.refreshMicPermission()
        }
        refreshAutomationStateAsync(force: forceAutomation || awaitingKind == .automation)

        let awaitedGranted: Bool = {
            switch awaitingKind {
            case .accessibility, nil: return newAX
            case .screenRecording: return newSC
            case .microphone: return newMic == .authorized
            case .camera: return newCam == .authorized
            case .calendar: return newCal == .fullAccess
            case .reminders: return newRem == .fullAccess
            case .bluetooth: return newBT == .allowedAlways
            case .fullDiskAccess: return newFDA
            case .automation: return cachedAutomationState == .granted
            }
        }()
        if awaitedGranted && awaitingDeadline != nil {
            awaitingDeadline = nil
            awaitingKind = nil
            syncTimer()
        }
    }

    // MARK: - Đánh giá trạng thái từng quyền

    func state(for kind: PermissionKind) -> PermissionState {
        switch kind {
        case .accessibility:
            return accessibilityTrusted ? .granted : .denied
        case .microphone:
            return avState(microphoneStatus)
        case .camera:
            return avState(cameraStatus)
        case .calendar:
            return ekState(calendarStatus)
        case .reminders:
            return ekState(remindersStatus)
        case .screenRecording:
            return screenRecordingGranted ? .granted : .denied
        case .bluetooth:
            switch bluetoothStatus {
            case .allowedAlways: return .granted
            case .denied, .restricted: return .denied
            case .notDetermined: return .notAsked
            @unknown default: return .notAsked
            }
        case .automation:
            return cachedAutomationState
        case .fullDiskAccess:
            return fullDiskAccessGranted ? .granted : .denied
        }
    }

    private func avState(_ s: AVAuthorizationStatus) -> PermissionState {
        switch s {
        case .authorized: return .granted
        case .denied, .restricted: return .denied
        case .notDetermined: return .notAsked
        @unknown default: return .notAsked
        }
    }

    private func ekState(_ s: EKAuthorizationStatus) -> PermissionState {
        switch s {
        case .fullAccess: return .granted
        case .denied, .restricted: return .denied
        case .notDetermined, .writeOnly: return .notAsked
        @unknown default: return .notAsked
        }
    }

    /// Hỏi quyền Automation phải nhờ tiến trình hệ thống trả lời, khá tốn: mỗi lần gọi cách nhau ít nhất 10 giây,
    /// trừ khi đang chờ người dùng cấp đúng quyền này hoặc vừa mở danh sách quyền.
    private func refreshAutomationStateAsync(force: Bool = false) {
        let now = Date()
        if !force, let last = lastAutomationCheck, now.timeIntervalSince(last) < 10 { return }
        lastAutomationCheck = now
        let targets: [(String, String)] = [
            ("Notes", "com.apple.Notes"),
            ("Music", "com.apple.Music"),
            ("Spotify", "com.spotify.client")
        ]
        let running = targets.filter { !NSRunningApplication.runningApplications(withBundleIdentifier: $0.1).isEmpty }
        automationCheckGen += 1
        let gen = automationCheckGen
        Task.detached(priority: .utility) {
            let computed = Self.computeAutomationState(targets: running)
            await MainActor.run {
                let center = PermissionCenter.shared
                guard center.automationCheckGen == gen else { return }
                if center.cachedAutomationState != computed {
                    center.cachedAutomationState = computed
                }
            }
        }
    }

    private nonisolated static func computeAutomationState(targets: [(String, String)]) -> PermissionState {
        var deniedCount = 0
        var grantedCount = 0
        for (_, bid) in targets {
            let target = NSAppleEventDescriptor(bundleIdentifier: bid)
            guard let ptr = target.aeDesc else { continue }
            let status = AEDeterminePermissionToAutomateTarget(ptr, AEEventClass(typeWildCard), AEEventID(typeWildCard), false)
            if status == -1743 { deniedCount += 1 }
            else if status == noErr { grantedCount += 1 }
        }
        if deniedCount > 0 { return .denied }
        if grantedCount > 0 { return .granted }
        return .perTarget(L("Theo từng app", "Per app"))
    }

    // MARK: - Điều phối cửa sổ & Yêu cầu cấp quyền chuẩn

    private func prepareForSystemUI(collapseNotch: Bool) {
        if collapseNotch {
            AppDelegate.shared?.controller.collapse(restoreFocus: false)
        }
        AppDelegate.shared?.lowerAllPanels()
    }

    func openSettings(for kind: PermissionKind, collapseNotch: Bool = true) {
        prepareForSystemUI(collapseNotch: collapseNotch)
        beginAwaitingGrant(kind: kind)
        guard let url = kind.settingsURL else { return }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.open(url, configuration: cfg) { _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                MainActor.assumeIsolated {
                    _ = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").first?.activate()
                }
            }
        }
    }

    func requestAccessibility(collapseNotch: Bool = true) {
        refresh()
        guard !accessibilityTrusted else { return }
        if isAdHocSigned {
            lastGrantHint = L("Bản thử đang ký ad-hoc nên chữ ký thay đổi sau mỗi lần build lại. Nếu thấy Super Notch đã bật sẵn trong Trợ năng mà vẫn báo thiếu, hãy bấm (−) xoá mục cũ rồi (+) thêm lại hoặc dùng \"Đặt lại & cấp lại\".",
                              "This ad-hoc build changes signature on every rebuild. If Super Notch is already toggled on in Accessibility, remove the old entry (−) and re-add (+), or click \"Reset & re-grant\".")
        }
        openSettings(for: .accessibility, collapseNotch: collapseNotch)
    }

    func promptAccessibilityOnly(collapseNotch: Bool = true) {
        refresh()
        guard !accessibilityTrusted else { return }
        prepareForSystemUI(collapseNotch: collapseNotch)
        beginAwaitingGrant(kind: .accessibility)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            MainActor.assumeIsolated {
                NSApp.activate()
                let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
            }
        }
    }

    func markScreenRecordingGranted() {
        verifiedScreenRecordingThisSession = true
        if !screenRecordingGranted {
            screenRecordingGranted = true
        }
    }

    func resetAccessibilityAndPrompt(collapseNotch: Bool = true) {
        guard !isResettingAccessibility else { return }
        isResettingAccessibility = true
        prepareForSystemUI(collapseNotch: collapseNotch)
        resetTCCService("Accessibility") {
            let center = PermissionCenter.shared
            center.isResettingAccessibility = false
            center.lastGrantHint = nil
            center.refresh()
            center.beginAwaitingGrant(kind: .accessibility)
            center.promptAccessibilityOnly(collapseNotch: false)
        }
    }

    func resetScreenRecordingAndPrompt(collapseNotch: Bool = true) {
        guard !isResettingScreenRecording else { return }
        isResettingScreenRecording = true
        verifiedScreenRecordingThisSession = false
        prepareForSystemUI(collapseNotch: collapseNotch)
        resetTCCService("ScreenCapture") {
            let center = PermissionCenter.shared
            center.isResettingScreenRecording = false
            center.verifiedScreenRecordingThisSession = false
            center.refresh()
            center.beginAwaitingGrant(kind: .screenRecording)
            NSApp.activate()
            _ = CGRequestScreenCaptureAccess()
        }
    }

    private func resetTCCService(_ service: String, completion: @escaping @MainActor () -> Void) {
        let bundleID = Bundle.main.bundleIdentifier
        Task.detached(priority: .userInitiated) {
            if let id = bundleID {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
                p.arguments = ["reset", service, id]
                p.standardOutput = FileHandle.nullDevice
                p.standardError = FileHandle.nullDevice
                try? p.run()
                p.waitUntilExit()
            }
            await MainActor.run {
                completion()
            }
        }
    }

    func requestMicrophone(collapseNotch: Bool = true, onGranted: (@MainActor () -> Void)? = nil) {
        refresh()
        switch microphoneStatus {
        case .authorized:
            onGranted?()
            return
        case .notDetermined:
            prepareForSystemUI(collapseNotch: collapseNotch)
            beginAwaitingGrant(kind: .microphone)
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                Task { @MainActor in
                    PermissionCenter.shared.refresh()
                    if granted { onGranted?() }
                }
            }
        case .denied, .restricted:
            openSettings(for: .microphone, collapseNotch: collapseNotch)
        @unknown default:
            openSettings(for: .microphone, collapseNotch: collapseNotch)
        }
    }

    func requestCamera(collapseNotch: Bool = true) {
        refresh()
        switch cameraStatus {
        case .authorized:
            return
        case .notDetermined:
            prepareForSystemUI(collapseNotch: collapseNotch)
            beginAwaitingGrant(kind: .camera)
            AVCaptureDevice.requestAccess(for: .video) { _ in
                Task { @MainActor in
                    PermissionCenter.shared.refresh()
                }
            }
        case .denied, .restricted:
            openSettings(for: .camera, collapseNotch: collapseNotch)
        @unknown default:
            openSettings(for: .camera, collapseNotch: collapseNotch)
        }
    }

    func requestScreenRecording(collapseNotch: Bool = true) {
        refresh()
        guard !screenRecordingGranted else { return }
        openSettings(for: .screenRecording, collapseNotch: collapseNotch)
    }

    func request(kind: PermissionKind, collapseNotch: Bool = true) {
        switch kind {
        case .accessibility: requestAccessibility(collapseNotch: collapseNotch)
        case .microphone: requestMicrophone(collapseNotch: collapseNotch)
        case .camera: requestCamera(collapseNotch: collapseNotch)
        case .calendar:
            refresh()
            if calendarStatus == .notDetermined {
                prepareForSystemUI(collapseNotch: collapseNotch)
                beginAwaitingGrant(kind: .calendar)
                CalendarReminderStore.shared.requestCalendarAccess()
            } else if calendarStatus != .fullAccess {
                openSettings(for: .calendar, collapseNotch: collapseNotch)
            }
        case .reminders:
            refresh()
            if remindersStatus == .notDetermined {
                prepareForSystemUI(collapseNotch: collapseNotch)
                beginAwaitingGrant(kind: .reminders)
                CalendarReminderStore.shared.requestRemindersAccess()
            } else if remindersStatus != .fullAccess {
                openSettings(for: .reminders, collapseNotch: collapseNotch)
            }
        case .screenRecording: requestScreenRecording(collapseNotch: collapseNotch)
        case .bluetooth:
            if bluetoothStatus == .notDetermined {
                PowerManager.shared.refreshBluetooth()
                refresh()
                guard bluetoothStatus != .allowedAlways else { return }
            }
            openSettings(for: .bluetooth, collapseNotch: collapseNotch)
        case .automation, .fullDiskAccess:
            openSettings(for: kind, collapseNotch: collapseNotch)
        }
    }

    static func relaunchApp() {
        let appURL = Bundle.main.bundleURL
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: appURL, configuration: cfg) { _, _ in
            Task { @MainActor in
                NSApplication.shared.terminate(nil)
            }
        }
    }
}
