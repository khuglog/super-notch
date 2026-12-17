// Super Notch — Handoff & Continuity (Universal Clipboard, Continuity Camera/Mic, Sidecar, Dock Handoff, Gửi Handoff).

import AppKit
import AVFoundation
import CoreAudio
import ApplicationServices
import SwiftUI
import Combine

enum HandoffDeviceKind: String, Codable, Equatable, Sendable {
    case iphone
    case ipad
    case mac
    case unknown

    var symbol: String {
        switch self {
        case .iphone: return "iphone"
        case .ipad: return "ipad"
        case .mac: return "laptopcomputer"
        case .unknown: return "iphone.and.arrow.forward"
        }
    }

    var copySymbol: String {
        switch self {
        case .iphone: return "iphone.and.arrow.forward"
        case .ipad: return "ipad.and.arrow.forward"
        case .mac: return "laptopcomputer.and.arrow.down"
        case .unknown: return "iphone.and.arrow.forward"
        }
    }

    var displayLabel: String {
        switch self {
        case .iphone: return "iPhone"
        case .ipad: return "iPad"
        case .mac: return "Mac"
        case .unknown: return L("Thiết bị iCloud", "iCloud Device")
        }
    }

    static func infer(modelID: String?, name: String?) -> HandoffDeviceKind {
        let joined = [modelID ?? "", name ?? ""].joined(separator: " ").lowercased()
        if joined.contains("iphone") { return .iphone }
        if joined.contains("ipad") || joined.contains("sidecar") { return .ipad }
        if joined.contains("macbook") || joined.contains("imac") || joined.contains("mac ") || joined.hasPrefix("mac") {
            return .mac
        }
        return .unknown
    }
}

struct HandoffDevice: Identifiable, Equatable, Sendable {
    let id: String
    var name: String
    var kind: HandoffDeviceKind
    var modelID: String?
    var hasCamera: Bool
    var hasMicrophone: Bool
    var isCameraInUse: Bool
    var isWired: Bool
    var isSidecar: Bool
}

struct HandoffDeviceEvent: Equatable, Sendable {
    let symbol: String
    let title: String
    let detail: String
    let tintHex: String
}

struct HandoffAppActivity: Equatable, Sendable {
    let id: String
    let appName: String
    let deviceName: String?
    let deviceKind: HandoffDeviceKind
    let bundleID: String?
}

@MainActor
final class HandoffCenter: ObservableObject {
    static let shared = HandoffCenter()
    static let accentColor = NotchPalette.info
    static let accentHex = "#47A3FF"

    @Published private(set) var nearbyDevices: [HandoffDevice] = []
    @Published private(set) var activeHandoffApp: HandoffAppActivity? = nil
    @Published private(set) var activeOutboundURL: URL? = nil

    weak var model: NotchModel?

    private var started = false
    private var didFinishInitialScan = false
    private var knownDeviceIDs: Set<String> = []
    private var knownScreenNames: Set<String> = []
    private var lastDeviceToastAt: [String: Date] = [:]
    private var lastInUseByUID: [String: Bool] = [:]

    private var avObservers: [NSObjectProtocol] = []
    private var appObservers: [NSObjectProtocol] = []
    private var wsObservers: [NSObjectProtocol] = []
    private var cameraUsageKVO: [NSKeyValueObservation] = []

    private var dockTimer: Timer?
    private let dockQueue = DispatchQueue(label: "com.hungnguyen719.supernotch.handoff-dock", qos: .utility)
    private var lastAnnouncedActivityID: String?
    private var dockCheckInFlight = false

    private var outboundActivity: NSUserActivity?
    private var outboundExpireTimer: Timer?
    private var screenSub: AnyCancellable?

    private init() {}

    /// Đang chạy (đã `start()`, chưa `stop()`). Công tắc tổng `Prefs.handoffEnabled` tắt thì false.
    var isRunning: Bool { started }

    func setup(model: NotchModel) {
        self.model = model
        // Công tắc tổng Handoff đang tắt lúc mở app thì không theo dõi gì cả.
        if Prefs.handoffEnabled { start() }
    }

    func start() {
        guard !started else {
            refreshDevices()
            refreshObservers()
            return
        }
        started = true
        knownScreenNames = Set(NSScreen.screens.map(\.localizedName))
        screenSub = ScreenActivity.shared.$isAwake.dropFirst().removeDuplicates().sink { [weak self] _ in
            // $isAwake báo trước khi giá trị đổi: đợi một nhịp để refreshObservers đọc giá trị mới.
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.refreshObservers() } }
        }
        registerObservers()
        refreshDevices()
        didFinishInitialScan = true
        refreshObservers()
    }

    func stop() {
        started = false
        screenSub = nil
        didFinishInitialScan = false
        dockTimer?.invalidate()
        dockTimer = nil
        outboundExpireTimer?.invalidate()
        outboundExpireTimer = nil
        outboundActivity?.invalidate()
        outboundActivity = nil
        activeOutboundURL = nil
        cameraUsageKVO.forEach { $0.invalidate() }
        cameraUsageKVO.removeAll()
        let nc = NotificationCenter.default
        avObservers.forEach { nc.removeObserver($0) }
        appObservers.forEach { nc.removeObserver($0) }
        avObservers.removeAll()
        appObservers.removeAll()
        let wsnc = NSWorkspace.shared.notificationCenter
        wsObservers.forEach { wsnc.removeObserver($0) }
        wsObservers.removeAll()
        // Đã thôi theo dõi thì đừng để lại thiết bị / app Handoff cũ trên giao diện.
        nearbyDevices = []
        activeHandoffApp = nil
        lastAnnouncedActivityID = nil
    }

    func refreshObservers() {
        guard started else { return }
        // Màn hình tắt / khoá máy thì không ai thấy thông báo Handoff: thôi hỏi Dock qua Accessibility mỗi 2,5 giây.
        let wantsDock = Prefs.handoffNotifications && Prefs.handoffAppActivity && PermissionCenter.shared.accessibilityTrusted
            && ScreenActivity.shared.isAwake
        if wantsDock {
            if dockTimer == nil {
                let t = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.pollDockHandoff() }
                }
                t.tolerance = 0.5
                dockTimer = t
                pollDockHandoff()
            }
        } else {
            dockTimer?.invalidate()
            dockTimer = nil
            activeHandoffApp = nil
            lastAnnouncedActivityID = nil
        }
    }

    func refreshDevices() {
        let videoSession = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.continuityCamera, .external],
            mediaType: .video,
            position: .unspecified
        )
        let audioSession = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external],
            mediaType: .audio,
            position: .unspecified
        )

        var merged: [String: HandoffDevice] = [:]
        var continuityVideos: [AVCaptureDevice] = []
        let wiredType = Int32(kAudioDeviceTransportTypeContinuityCaptureWired)
        let wirelessType = Int32(kAudioDeviceTransportTypeContinuityCaptureWireless)

        for dev in videoSession.devices where dev.isConnected {
            let isContinuity = dev.deviceType == .continuityCamera
                || dev.modelID.lowercased().hasPrefix("iphone")
                || dev.modelID.lowercased().hasPrefix("ipad")
                || dev.localizedName.localizedCaseInsensitiveContains("desk view")
            guard isContinuity else { continue }
            continuityVideos.append(dev)

            let cleanName = Self.cleanDeviceName(dev.localizedName)
            let kind = HandoffDeviceKind.infer(modelID: dev.modelID, name: cleanName)
            let id = Self.normalizedDeviceID(name: cleanName, kind: kind)
            var entry = merged[id] ?? HandoffDevice(
                id: id,
                name: cleanName,
                kind: kind,
                modelID: dev.modelID,
                hasCamera: false,
                hasMicrophone: false,
                isCameraInUse: false,
                isWired: false,
                isSidecar: false
            )
            entry.hasCamera = true
            entry.isCameraInUse = entry.isCameraInUse || dev.isInUseByAnotherApplication
            if entry.modelID == nil || entry.modelID?.isEmpty == true {
                entry.modelID = dev.modelID
            }
            merged[id] = entry
        }

        for dev in audioSession.devices where dev.isConnected {
            let transport = dev.transportType
            let isContinuityAudio = transport == wiredType
                || transport == wirelessType
                || dev.modelID.lowercased().contains("iphone")
                || dev.modelID.lowercased().contains("ipad")
            guard isContinuityAudio else { continue }

            let cleanName = Self.cleanDeviceName(dev.localizedName)
            let kind = HandoffDeviceKind.infer(modelID: dev.modelID, name: cleanName)
            let id = Self.normalizedDeviceID(name: cleanName, kind: kind)
            var entry = merged[id] ?? HandoffDevice(
                id: id,
                name: cleanName,
                kind: kind,
                modelID: dev.modelID,
                hasCamera: false,
                hasMicrophone: false,
                isCameraInUse: false,
                isWired: false,
                isSidecar: false
            )
            entry.hasMicrophone = true
            if transport == wiredType { entry.isWired = true }
            if entry.modelID == nil || entry.modelID?.isEmpty == true {
                entry.modelID = dev.modelID
            }
            merged[id] = entry
        }

        for screen in NSScreen.screens {
            let sName = screen.localizedName
            let lower = sName.lowercased()
            guard lower.contains("ipad") || lower.contains("sidecar") else { continue }
            let cleanName = Self.cleanDeviceName(sName)
            let id = Self.normalizedDeviceID(name: cleanName, kind: .ipad)
            var entry = merged[id] ?? HandoffDevice(
                id: id,
                name: cleanName,
                kind: .ipad,
                modelID: nil,
                hasCamera: false,
                hasMicrophone: false,
                isCameraInUse: false,
                isWired: false,
                isSidecar: true
            )
            entry.isSidecar = true
            merged[id] = entry
        }

        let sorted = merged.values.sorted {
            if $0.isCameraInUse != $1.isCameraInUse { return $0.isCameraInUse }
            if $0.kind.rawValue != $1.kind.rawValue { return $0.kind.rawValue < $1.kind.rawValue }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }

        let newlyConnected: [HandoffDevice]
        if didFinishInitialScan {
            newlyConnected = sorted.filter { !knownDeviceIDs.contains($0.id) }
        } else {
            newlyConnected = []
        }

        knownDeviceIDs = Set(sorted.map(\.id))
        nearbyDevices = sorted
        rebuildCameraUsageObservers(for: continuityVideos)

        if didFinishInitialScan, Prefs.handoffNotifications, Prefs.handoffDeviceAlerts, let first = newlyConnected.first {
            let now = Date()
            if now.timeIntervalSince(lastDeviceToastAt[first.id] ?? .distantPast) >= 10 {
                lastDeviceToastAt[first.id] = now
                let detail = first.isSidecar
                    ? L("Sidecar · Đã kết nối \(first.name)", "Sidecar · Connected \(first.name)")
                    : L("Đã kết nối thiết bị iCloud", "iCloud device connected")
                model?.showHandoffDeviceToast(HandoffDeviceEvent(
                    symbol: first.kind.symbol,
                    title: "Continuity · \(first.name)",
                    detail: detail,
                    tintHex: Self.accentHex
                ))
            }
        }
    }

    func bestRemoteDeviceHint() -> (name: String?, kind: HandoffDeviceKind) {
        if let app = activeHandoffApp, let name = app.deviceName, !name.isEmpty {
            return (name, app.deviceKind)
        }
        if nearbyDevices.count == 1 {
            return (nearbyDevices[0].name, nearbyDevices[0].kind)
        }
        let kinds = Set(nearbyDevices.map(\.kind))
        if kinds.count == 1, let onlyKind = kinds.first {
            return (nil, onlyKind)
        }
        return (nil, .unknown)
    }

    func handoffWebURL(_ url: URL, title: String? = nil) {
        outboundExpireTimer?.invalidate()
        outboundExpireTimer = nil
        outboundActivity?.invalidate()

        let activity = NSUserActivity(activityType: NSUserActivityTypeBrowsingWeb)
        activity.webpageURL = url
        activity.title = title ?? url.host ?? url.absoluteString
        activity.isEligibleForHandoff = true
        activity.becomeCurrent()

        outboundActivity = activity
        activeOutboundURL = url

        outboundExpireTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.outboundActivity?.invalidate()
                self?.outboundActivity = nil
                self?.activeOutboundURL = nil
            }
        }

        let hostText = url.host ?? url.absoluteString
        model?.showHandoffDeviceToast(HandoffDeviceEvent(
            symbol: "iphone.and.arrow.forward",
            title: L("Đã gửi sang Handoff", "Sent to Handoff"),
            detail: L("Mở Safari trên iPhone / iPad để tiếp tục · \(hostText)", "Open Safari on iPhone / iPad to continue · \(hostText)"),
            tintHex: Self.accentHex
        ))
    }

    func openActiveHandoffApp() {
        guard let target = activeHandoffApp else { return }
        dockQueue.async {
            guard let match = Self.findDockHandoffItem() else { return }
            if match.activity.appName == target.appName {
                AXUIElementPerformAction(match.element, kAXPressAction as CFString)
            }
        }
    }

    static func openSystemHandoffSettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.AirDrop-Handoff-Settings.extension",
            "x-apple.systempreferences:com.apple.preferences.sharing",
        ]
        for raw in candidates {
            if let url = URL(string: raw), NSWorkspace.shared.open(url) {
                return
            }
        }
    }

    // MARK: - Observers

    private func registerObservers() {
        let nc = NotificationCenter.default
        avObservers.append(nc.addObserver(forName: .AVCaptureDeviceWasConnected, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshDevices() }
        })
        avObservers.append(nc.addObserver(forName: .AVCaptureDeviceWasDisconnected, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshDevices() }
        })
        appObservers.append(nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleScreenParametersChanged() }
        })

        let wsnc = NSWorkspace.shared.notificationCenter
        wsObservers.append(wsnc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let bundleID = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated {
                guard let self, bundleID == "com.apple.ScreenContinuity" else { return }
                if self.didFinishInitialScan, Prefs.handoffNotifications, Prefs.handoffDeviceAlerts {
                    self.model?.showHandoffDeviceToast(HandoffDeviceEvent(
                        symbol: "iphone.gen3.radiowaves.left.and.right",
                        title: L("Phản chiếu iPhone", "iPhone Mirroring"),
                        detail: L("Đang kết nối với iPhone qua Handoff", "Connecting to iPhone via Handoff"),
                        tintHex: Self.accentHex
                    ))
                }
            }
        })
    }

    private func handleScreenParametersChanged() {
        let currentNames = Set(NSScreen.screens.map(\.localizedName))
        let added = currentNames.subtracting(knownScreenNames)
        knownScreenNames = currentNames
        refreshDevices()

        if didFinishInitialScan, Prefs.handoffNotifications, Prefs.handoffDeviceAlerts {
            for screenName in added {
                let lower = screenName.lowercased()
                if lower.contains("ipad") || lower.contains("sidecar") {
                    model?.showHandoffDeviceToast(HandoffDeviceEvent(
                        symbol: "ipad.landscape",
                        title: "Sidecar",
                        detail: L("Đã kết nối \(screenName) làm màn hình phụ", "Connected \(screenName) as secondary display"),
                        tintHex: Self.accentHex
                    ))
                    break
                }
            }
        }
    }

    private func rebuildCameraUsageObservers(for devices: [AVCaptureDevice]) {
        cameraUsageKVO.forEach { $0.invalidate() }
        cameraUsageKVO.removeAll()
        var nextInUse: [String: Bool] = [:]

        for dev in devices {
            let uid = dev.uniqueID
            let name = Self.cleanDeviceName(dev.localizedName)
            let initial = dev.isInUseByAnotherApplication
            nextInUse[uid] = lastInUseByUID[uid] ?? initial

            let obs = dev.observe(\.isInUseByAnotherApplication, options: [.new]) { [weak self] observedDev, _ in
                let inUse = observedDev.isInUseByAnotherApplication
                let deviceUID = observedDev.uniqueID
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let previous = self.lastInUseByUID[deviceUID] ?? false
                    self.lastInUseByUID[deviceUID] = inUse
                    self.refreshDevicesStateOnly(uidName: name, inUse: inUse)
                    if self.didFinishInitialScan, !previous, inUse, Prefs.handoffNotifications, Prefs.handoffDeviceAlerts {
                        self.model?.showHandoffDeviceToast(HandoffDeviceEvent(
                            symbol: "iphone.rear.camera",
                            title: "Continuity Camera",
                            detail: L("\(name) đang dùng làm webcam", "\(name) is active as webcam"),
                            tintHex: Self.accentHex
                        ))
                    }
                }
            }
            cameraUsageKVO.append(obs)
        }
        lastInUseByUID = nextInUse
    }

    private func refreshDevicesStateOnly(uidName: String, inUse: Bool) {
        if let idx = nearbyDevices.firstIndex(where: { $0.name == uidName }) {
            nearbyDevices[idx].isCameraInUse = inUse
        }
    }

    // MARK: - Dock Handoff App Activity

    private func pollDockHandoff() {
        guard started,
              Prefs.handoffNotifications,
              Prefs.handoffAppActivity,
              PermissionCenter.shared.accessibilityTrusted,
              !dockCheckInFlight else { return }
        dockCheckInFlight = true
        dockQueue.async { [weak self] in
            let found = Self.findDockHandoffItem()?.activity
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.dockCheckInFlight = false
                    // Handoff vừa tắt trong lúc đang hỏi Dock: bỏ kết quả.
                    guard self.started else { return }
                    self.activeHandoffApp = found
                    guard let found else {
                        if self.lastAnnouncedActivityID != nil {
                            self.model?.hideHandoffActivityTransient()
                        }
                        self.lastAnnouncedActivityID = nil
                        return
                    }
                    if found.id != self.lastAnnouncedActivityID {
                        self.lastAnnouncedActivityID = found.id
                        self.model?.showHandoffActivityToast(found)
                    }
                }
            }
        }
    }

    private nonisolated static func findDockHandoffItem() -> (element: AXUIElement, activity: HandoffAppActivity)? {
        guard let dockApp = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.apple.dock" }) else {
            return nil
        }
        let appEl = AXUIElementCreateApplication(dockApp.processIdentifier)
        AXUIElementSetMessagingTimeout(appEl, 0.12)

        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let lists = childrenRef as? [AXUIElement] else { return nil }

        for list in lists {
            AXUIElementSetMessagingTimeout(list, 0.12)
            var subRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(list, kAXChildrenAttribute as CFString, &subRef) == .success,
                  let items = subRef as? [AXUIElement] else { continue }

            for item in items {
                AXUIElementSetMessagingTimeout(item, 0.12)
                var subroleRef: CFTypeRef?
                AXUIElementCopyAttributeValue(item, kAXSubroleAttribute as CFString, &subroleRef)
                let subrole = (subroleRef as? String) ?? ""
                let subLower = subrole.lowercased()

                guard subLower.contains("handoff") || subLower.contains("extra") else { continue }

                var titleRef: CFTypeRef?
                var descRef: CFTypeRef?
                AXUIElementCopyAttributeValue(item, kAXTitleAttribute as CFString, &titleRef)
                AXUIElementCopyAttributeValue(item, kAXDescriptionAttribute as CFString, &descRef)
                let title = (titleRef as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let desc = (descRef as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let combined = [title, desc].filter { !$0.isEmpty }.joined(separator: " ")
                guard !combined.isEmpty else { continue }

                let looksHandoff = subLower.contains("handoff")
                    || combined.localizedCaseInsensitiveContains("iphone")
                    || combined.localizedCaseInsensitiveContains("ipad")
                    || combined.localizedCaseInsensitiveContains("handoff")
                    || combined.localizedCaseInsensitiveContains("from ")
                    || combined.localizedCaseInsensitiveContains("từ ")
                guard looksHandoff else { continue }

                let parsed = parseHandoffDockTitle(title: title, desc: desc)
                let activityID = "\(parsed.appName)|\(parsed.deviceName ?? "")|\(parsed.deviceKind.rawValue)"
                let activity = HandoffAppActivity(
                    id: activityID,
                    appName: parsed.appName,
                    deviceName: parsed.deviceName,
                    deviceKind: parsed.deviceKind,
                    bundleID: resolveBundleID(forAppName: parsed.appName)
                )
                return (item, activity)
            }
        }
        return nil
    }

    private nonisolated static func parseHandoffDockTitle(title: String, desc: String) -> (appName: String, deviceName: String?, deviceKind: HandoffDeviceKind) {
        let source = !desc.isEmpty ? desc : title
        var appName = title.isEmpty ? source : title
        var deviceName: String?

        let separators = [" — from ", " - from ", " from ", " — từ ", " - từ ", " từ "]
        for sep in separators {
            if let range = source.range(of: sep, options: [.caseInsensitive]) {
                let left = String(source[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                let right = String(source[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !left.isEmpty { appName = left }
                if !right.isEmpty { deviceName = right }
                break
            }
        }

        let kind = HandoffDeviceKind.infer(modelID: nil, name: deviceName ?? source)
        return (appName, deviceName, kind)
    }

    private nonisolated static func resolveBundleID(forAppName name: String) -> String? {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        if let running = NSWorkspace.shared.runningApplications.first(where: {
            $0.localizedName?.localizedCaseInsensitiveCompare(clean) == .orderedSame
        }) {
            return running.bundleIdentifier
        }
        let paths = [
            "/Applications/\(clean).app",
            "/System/Applications/\(clean).app",
            "/System/Applications/Utilities/\(clean).app",
        ]
        for path in paths {
            if let bundle = Bundle(path: path), let id = bundle.bundleIdentifier {
                return id
            }
        }
        return nil
    }

    // MARK: - Helpers

    private static func cleanDeviceName(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffixes = [" Desk View Camera", " Camera", " Microphone", " Mic"]
        for suffix in suffixes {
            if s.localizedCaseInsensitiveContains(suffix), s.lowercased().hasSuffix(suffix.lowercased()) {
                s = String(s.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
        }
        return s.isEmpty ? raw : s
    }

    private static func normalizedDeviceID(name: String, kind: HandoffDeviceKind) -> String {
        "\(kind.rawValue):\(name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil))"
    }
}
