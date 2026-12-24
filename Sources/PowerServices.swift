import AppKit
import ApplicationServices
import AVFoundation
import Combine
import CoreBluetooth
import Darwin
import Foundation
import IOBluetooth
import IOKit
import IOKit.ps
import IOKit.pwr_mgt
import ObjectiveC
import ServiceManagement
import SwiftUI

// MARK: - Battery Service (IOKit + Instant Plug/Unplug Notifications)

@MainActor
final class IOKitBatteryService {
    private var lastBattery: BatteryInfo = .empty

    private var notifyPort: IONotificationPortRef?
    private var iokitRunLoopSource: CFRunLoopSource?
    private var interestNotifiers: [io_object_t] = []
    private var iopsRunLoopSource: CFRunLoopSource?
    private var pollingTimer: Timer?
    private var interestDebounceWork: DispatchWorkItem?
    private var transitionConfirmTask: Task<Void, Never>?
    private var updateHandler: (@MainActor (BatteryInfo) -> Void)?

    deinit {
        if let source = iopsRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        if let iokitSource = iokitRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), iokitSource, .commonModes)
        }
        for notifier in interestNotifiers where notifier != IO_OBJECT_NULL {
            IOObjectRelease(notifier)
        }
        if let notifyPort {
            IONotificationPortDestroy(notifyPort)
        }
    }

    func startMonitoring(onUpdate: @escaping @MainActor (BatteryInfo) -> Void) {
        updateHandler = onUpdate
        stopMonitoring()

        setupIOKitNotifications()
        setupIOPSNotifications()

        pollingTimer = Timer.scheduledTimer(withTimeInterval: 15.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                _ = self?.refreshNow()
            }
        }
        _ = refreshNow()
    }

    func stopMonitoring() {
        pollingTimer?.invalidate()
        pollingTimer = nil
        interestDebounceWork?.cancel()
        interestDebounceWork = nil
        transitionConfirmTask?.cancel()
        transitionConfirmTask = nil

        if let source = iopsRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            iopsRunLoopSource = nil
        }

        if let iokitSource = iokitRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), iokitSource, .commonModes)
            iokitRunLoopSource = nil
        }

        for notifier in interestNotifiers where notifier != IO_OBJECT_NULL {
            IOObjectRelease(notifier)
        }
        interestNotifiers.removeAll()

        if let notifyPort {
            IONotificationPortDestroy(notifyPort)
            self.notifyPort = nil
        }
    }

    @discardableResult
    func refreshNow() -> BatteryInfo {
        let previous = lastBattery
        let info = Self.readCurrentBattery()
        lastBattery = info
        if previous.lastUpdated != .distantPast && info.isPluggedIn != previous.isPluggedIn {
            scheduleTransitionConfirmation()
        }
        updateHandler?(info)
        return info
    }

    private func scheduleInterestRefresh() {
        interestDebounceWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { _ = self?.refreshNow() }
        }
        interestDebounceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    private func scheduleTransitionConfirmation() {
        transitionConfirmTask?.cancel()
        transitionConfirmTask = Task { @MainActor [weak self] in
            let delays: [UInt64] = [
                250_000_000,
                350_000_000,
                500_000_000,
                700_000_000,
                1_000_000_000,
                1_200_000_000
            ]
            for (index, delayNs) in delays.enumerated() {
                try? await Task.sleep(nanoseconds: delayNs)
                guard !Task.isCancelled, let self else { return }
                let info = Self.readCurrentBattery()
                self.lastBattery = info
                self.updateHandler?(info)
                if !info.isPluggedIn || (index >= 3 && (info.adapterWatts ?? 0) > 0 && (info.isCharging || info.isFullyCharged)) {
                    return
                }
            }
        }
    }

    private func setupIOKitNotifications() {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        notifyPort = port

        let runLoopSource = IONotificationPortGetRunLoopSource(port).takeUnretainedValue()
        iokitRunLoopSource = runLoopSource
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOServiceInterestCallback = { refcon, _, _, _ in
            guard let refcon else { return }
            let box = Unmanaged<IOKitBatteryService>.fromOpaque(refcon).takeUnretainedValue()
            Task { @MainActor in
                box.scheduleInterestRefresh()
            }
        }

        for serviceName in ["AppleSmartBattery", "AppleSmartBatteryPack"] {
            let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(serviceName))
            guard service != IO_OBJECT_NULL else { continue }
            defer { IOObjectRelease(service) }

            var notifier: io_object_t = IO_OBJECT_NULL
            let kr = IOServiceAddInterestNotification(port, service, kIOGeneralInterest, callback, refcon, &notifier)
            if kr == KERN_SUCCESS && notifier != IO_OBJECT_NULL {
                interestNotifiers.append(notifier)
            }
        }
    }

    private func setupIOPSNotifications() {
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOPowerSourceCallbackType = { context in
            guard let context else { return }
            let service = Unmanaged<IOKitBatteryService>.fromOpaque(context).takeUnretainedValue()
            Task { @MainActor in
                _ = service.refreshNow()
            }
        }

        if let source = IOPSNotificationCreateRunLoopSource(callback, refcon)?.takeRetainedValue() {
            iopsRunLoopSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
    }

    static func readCurrentBattery() -> BatteryInfo {
        let smartProps = readIORegistryService(named: "AppleSmartBattery") ?? [:]
        let packProps = readIORegistryService(named: "AppleSmartBatteryPack")
        let powerSource = readInternalPowerSourceDescription()
        let adapterDetails = readExternalAdapterDetails()

        if smartProps.isEmpty && packProps == nil && powerSource == nil {
            return BatteryInfo(
                percentage: 100,
                isCharging: false,
                isPluggedIn: true,
                isFullyCharged: true,
                timeRemainingMinutes: nil,
                cycleCount: 0,
                ratedCycleCount: nil,
                designCapacityMah: 0,
                maxCapacityMah: 0,
                temperatureCelsius: nil,
                voltageMv: nil,
                amperageMa: nil,
                batteryPowerMw: nil,
                adapterWatts: adapterDetails?["Watts"] as? Int,
                hasBattery: false,
                lastUpdated: Date()
            )
        }

        return BatterySnapshotParser.parse(
            smartBatteryProps: smartProps,
            smartBatteryPackProps: packProps,
            powerSourceDesc: powerSource,
            adapterDetails: adapterDetails
        )
    }

    private static func readIORegistryService(named serviceName: String) -> [String: Any]? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(serviceName))
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }

        var propsRef: Unmanaged<CFMutableDictionary>?
        let kr = IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0)
        guard kr == KERN_SUCCESS, let props = propsRef?.takeRetainedValue() as? [String: Any] else {
            return nil
        }
        return props
    }

    private static func readInternalPowerSourceDescription() -> [String: Any]? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else {
            return nil
        }

        for ps in list {
            if let desc = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any],
               (desc[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType {
                return desc
            }
        }
        return nil
    }

    private static func readExternalAdapterDetails() -> [String: Any]? {
        IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any]
    }
}

// MARK: - Battery History Store (14 Days)

@MainActor
final class JSONBatteryHistoryStore {
    private let fileURL: URL
    private let queue = DispatchQueue(label: "com.hungnguyen719.supernotch.batteryHistory", qos: .utility)

    init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            let folder = appSupport.appendingPathComponent("SuperNotch", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            self.fileURL = folder.appendingPathComponent("battery_history.json")
        }
    }

    func loadSamples() -> [BatteryHistorySample] {
        guard let data = try? Data(contentsOf: fileURL),
              let samples = try? JSONDecoder().decode([BatteryHistorySample].self, from: data) else {
            return []
        }
        return BatteryHistoryAnalytics.prune(samples)
    }

    func append(_ sample: BatteryHistorySample, existing: [BatteryHistorySample]) -> [BatteryHistorySample] {
        let updated = BatteryHistoryAnalytics.prune(existing + [sample])
        saveAsync(updated)
        return updated
    }

    func clear() -> [BatteryHistorySample] {
        let url = fileURL
        queue.async {
            try? FileManager.default.removeItem(at: url)
        }
        return []
    }

    private func saveAsync(_ samples: [BatteryHistorySample]) {
        let url = fileURL
        queue.async {
            guard let data = try? JSONEncoder().encode(samples) else { return }
            try? data.write(to: url, options: [.atomic])
        }
    }
}

// MARK: - Top Energy Consuming Apps

/// Một lần chụp điện năng đã dùng (cộng dồn từ lúc khởi động) của mọi tiến trình đọc được.
struct EnergySnapshot: Sendable {
    struct Process: Sendable, Equatable {
        /// Điện năng ròng (nJ): CPU của chính nó + phần tiến trình khác làm hộ nó − phần nó làm hộ tiến trình khác.
        let nanojoules: Int64
        /// Mốc khởi động (`ri_proc_start_abstime`), để PID bị dùng lại không bị coi là cùng tiến trình.
        let startAbsTime: UInt64
    }

    let timestamp: Date
    /// `mach_absolute_time()` lúc bắt đầu chụp, cùng thang với `startAbsTime`.
    let machTime: UInt64
    let processes: [pid_t: Process]
}

/// Đo điện năng thật (`proc_pid_rusage`) trong cửa sổ dài tới 60 phút, để việc mở danh sách ra xem
/// (lúc Super Notch đang vẽ) không làm lệch kết quả.
@MainActor
final class ProcessEnergyConsumerService {
    typealias AppTable = [pid_t: (name: String, bundleID: String?)]

    nonisolated static let ringInterval: TimeInterval = 600
    nonisolated static let windowLength: TimeInterval = 3600
    /// Bộ hẹn giờ được trễ tới 60 giây, nên lần chụp 60 phút trước vẫn được giữ.
    nonisolated static let windowSlack: TimeInterval = 90
    private static let maxSnapshots = 7
    private static let viewRefreshInterval: TimeInterval = 30

    private var ring: [EnergySnapshot] = []
    private var ringTimer: Timer?
    private var viewTimer: Timer?
    private var awakeObserver: AnyCancellable?
    private var refreshTask: Task<Void, Never>?
    private var isRecording = false

    /// Chụp mỗi 10 phút khi bật cài đặt và dịch vụ Pin đang chạy; dừng khi màn hình ngủ / khoá.
    func startRecording() {
        guard !isRecording else { return }
        isRecording = true
        awakeObserver = ScreenActivity.shared.$isAwake
            .removeDuplicates()
            .sink { [weak self] awake in
                MainActor.assumeIsolated { self?.setScreenAwake(awake) }
            }
    }

    func stopRecording() {
        stopViewing()
        isRecording = false
        awakeObserver = nil
        ringTimer?.invalidate()
        ringTimer = nil
        refreshTask?.cancel()
        refreshTask = nil
        ring.removeAll()
    }

    /// Danh sách đang hiện: làm mới ngay rồi mỗi 30 giây (một lần chụp, vài ms).
    func startViewing(onUpdate: @escaping @MainActor (EnergyConsumersReport) -> Void) {
        guard isRecording, viewTimer == nil else { return }
        refreshNow(completion: onUpdate)
        let timer = Timer(timeInterval: Self.viewRefreshInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard ScreenActivity.shared.isAwake else { return }
                self?.refreshNow(completion: onUpdate)
            }
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        viewTimer = timer
    }

    func stopViewing() {
        viewTimer?.invalidate()
        viewTimer = nil
    }

    /// So một lần chụp mới với lần chụp CŨ NHẤT còn trong cửa sổ 60 phút.
    func refreshNow(completion: @escaping @MainActor (EnergyConsumersReport) -> Void) {
        guard isRecording else { return }
        let ring = self.ring
        let apps = Self.runningApps()
        refreshTask?.cancel()
        refreshTask = Task { @MainActor [weak self] in
            let (current, report) = await Task.detached(priority: .utility) { () -> (EnergySnapshot, EnergyConsumersReport?) in
                let current = Self.captureSnapshot()
                let oldest = ring.first { current.timestamp.timeIntervalSince($0.timestamp) <= Self.windowLength + Self.windowSlack }
                guard let oldest else { return (current, nil) }
                return (current, Self.makeReport(from: oldest, to: current, appPIDs: apps) { Self.appOwner(of: $0, appPIDs: apps) })
            }.value
            guard let self, !Task.isCancelled else { return }
            // Chưa có lần chụp nào trong cửa sổ: lần này làm mốc cho lần sau.
            if report == nil { self.append(current) }
            completion(report ?? EnergyConsumersReport())
        }
    }

    private func setScreenAwake(_ awake: Bool) {
        ringTimer?.invalidate()
        ringTimer = nil
        guard awake else { return }
        // Vừa thức: chụp ngay. Khoảng ngủ vẫn tính theo giờ thực, chia đều vào công suất trung bình.
        recordSnapshot()
        let timer = Timer(timeInterval: Self.ringInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.recordSnapshot() }
        }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        ringTimer = timer
    }

    private func recordSnapshot() {
        Task { @MainActor [weak self] in
            let snapshot = await Task.detached(priority: .utility) { Self.captureSnapshot() }.value
            self?.append(snapshot)
        }
    }

    private func append(_ snapshot: EnergySnapshot) {
        guard isRecording else { return }
        ring.append(snapshot)
        ring.sort { $0.timestamp < $1.timestamp }
        let newest = ring[ring.count - 1].timestamp
        ring.removeAll { newest.timeIntervalSince($0.timestamp) > Self.windowLength + Self.windowSlack }
        // Lần chụp lúc thức dậy có thể làm vượt 7: bỏ lần ở giữa, giữ lần cũ nhất làm mốc cửa sổ.
        while ring.count > Self.maxSnapshots { ring.remove(at: 1) }
    }

    static func runningApps() -> AppTable {
        var table: AppTable = [:]
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy != .prohibited {
            table[app.processIdentifier] = (app.localizedName ?? app.bundleIdentifier ?? "App", app.bundleIdentifier)
        }
        return table
    }

    // MARK: Phép tính (thuần, có kiểm thử)

    /// Điện năng mỗi tiến trình dùng trong khoảng [old, new] (nJ).
    nonisolated static func energyDeltas(from old: EnergySnapshot, to new: EnergySnapshot) -> [pid_t: Int64] {
        var deltas: [pid_t: Int64] = [:]
        for (pid, current) in new.processes {
            if let previous = old.processes[pid], previous.startAbsTime == current.startAbsTime {
                deltas[pid] = max(0, current.nanojoules - previous.nanojoules)
            } else if current.startAbsTime >= old.machTime {
                // Khởi động sau lần chụp cũ (kể cả PID bị dùng lại): tính từ lúc nó khởi động.
                deltas[pid] = max(0, current.nanojoules)
            }
            // Còn lại: chạy từ trước nhưng lần chụp cũ không đọc được, không có mốc nên bỏ qua.
        }
        return deltas
    }

    /// App chịu trách nhiệm cho tiến trình: đi từ tiến trình "chịu trách nhiệm" (như Activity Monitor),
    /// không được thì lần theo tiến trình cha, tối đa 5 bậc.
    nonisolated static func owner(
        of pid: pid_t,
        responsible: pid_t?,
        parentOf: (pid_t) -> pid_t?,
        isApp: (pid_t) -> Bool
    ) -> pid_t? {
        func walk(from start: pid_t) -> pid_t? {
            var cursor = start
            var depth = 0
            while !isApp(cursor) && depth < 5 {
                guard let parent = parentOf(cursor), parent > 1, parent != cursor else { break }
                cursor = parent
                depth += 1
            }
            return isApp(cursor) ? cursor : nil
        }
        if let responsible, responsible > 0, responsible != pid, let app = walk(from: responsible) { return app }
        return walk(from: pid)
    }

    nonisolated static func makeReport(
        from old: EnergySnapshot,
        to new: EnergySnapshot,
        appPIDs: AppTable,
        ownerOf: (pid_t) -> pid_t?
    ) -> EnergyConsumersReport {
        let seconds = new.timestamp.timeIntervalSince(old.timestamp)
        guard seconds >= 1 else { return EnergyConsumersReport() }

        var total: Int64 = 0
        var byApp: [pid_t: Int64] = [:]
        for (pid, nanojoules) in energyDeltas(from: old, to: new) where nanojoules > 0 {
            total += nanojoules
            if let app = ownerOf(pid) { byApp[app, default: 0] += nanojoules }
        }

        let apps = byApp
            .compactMap { pid, nanojoules -> AppEnergyUsage? in
                let watts = Double(nanojoules) / 1_000_000_000 / seconds
                guard watts >= 0.05, let meta = appPIDs[pid] else { return nil }
                return AppEnergyUsage(id: "\(pid)", pid: pid, name: meta.name, bundleIdentifier: meta.bundleID, averageWatts: watts)
            }
            .sorted { $0.averageWatts > $1.averageWatts }
            .prefix(5)
        return EnergyConsumersReport(apps: Array(apps), windowSeconds: seconds, isMeasurable: total > 0)
    }

    // MARK: Đọc từ hệ thống

    private typealias ResponsiblePIDFunction = @convention(c) (pid_t) -> pid_t

    /// API riêng của macOS (Activity Monitor dùng): WebKit.WebContent → Safari, Chrome Helper → Chrome…
    private nonisolated static let responsiblePIDFunction: ResponsiblePIDFunction? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(symbol, to: ResponsiblePIDFunction.self)
    }()

    nonisolated static func appOwner(of pid: pid_t, appPIDs: AppTable) -> pid_t? {
        owner(of: pid, responsible: responsiblePIDFunction?(pid), parentOf: parentPID, isApp: { appPIDs[$0] != nil })
    }

    nonisolated static func captureSnapshot() -> EnergySnapshot {
        // Lấy mốc trước khi duyệt: tiến trình khởi động giữa chừng có start ≥ machTime nên lần sau tính từ 0.
        let timestamp = Date()
        let machTime = mach_absolute_time()
        let bufferCount = proc_listallpids(nil, 0)
        guard bufferCount > 0 else { return EnergySnapshot(timestamp: timestamp, machTime: machTime, processes: [:]) }

        var pids = [pid_t](repeating: 0, count: Int(bufferCount) + 32)
        // Khác proc_listpids: proc_listallpids trả về SỐ PID chứ không phải số byte.
        let pidCount = pids.withUnsafeMutableBytes { rawBuffer in
            proc_listallpids(rawBuffer.baseAddress, Int32(rawBuffer.count))
        }
        guard pidCount > 0 else { return EnergySnapshot(timestamp: timestamp, machTime: machTime, processes: [:]) }

        let count = min(Int(pidCount), pids.count)
        var processes: [pid_t: EnergySnapshot.Process] = [:]
        processes.reserveCapacity(count)
        for pid in pids.prefix(count) where pid > 1 {
            var info = rusage_info_v6()
            let result = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) }
            }
            // EPERM: tiến trình của root / người dùng khác, không phải app của người dùng.
            guard result == 0 else { continue }
            let net = Int64(clamping: info.ri_energy_nj) + Int64(clamping: info.ri_billed_energy) - Int64(clamping: info.ri_serviced_energy)
            processes[pid] = .init(nanojoules: net, startAbsTime: info.ri_proc_start_abstime)
        }
        return EnergySnapshot(timestamp: timestamp, machTime: machTime, processes: processes)
    }

    private nonisolated static func parentPID(_ pid: pid_t) -> pid_t? {
        var bsd = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, size) == size ? pid_t(bsd.pbi_ppid) : nil
    }
}

// MARK: - Bluetooth Battery Service

enum BluetoothBatteryParser {
    static func parseSystemProfilerJSON(_ data: Data, now: Date = Date()) -> [BluetoothDeviceBattery] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = root["SPBluetoothDataType"] as? [[String: Any]] else {
            return []
        }

        var results: [BluetoothDeviceBattery] = []
        for entry in entries {
            if let connected = entry["device_connected"] as? [[String: Any]] {
                for item in connected {
                    if let parsed = parseSystemProfilerDeviceItem(item, isConnected: true, now: now) {
                        results.append(parsed)
                    }
                }
            }
            if let disconnected = entry["device_not_connected"] as? [[String: Any]] {
                for item in disconnected {
                    if let parsed = parseSystemProfilerDeviceItem(item, isConnected: false, now: now) {
                        results.append(parsed)
                    }
                }
            }
        }
        return results
    }

    private static func parseSystemProfilerDeviceItem(_ item: [String: Any], isConnected: Bool, now: Date) -> BluetoothDeviceBattery? {
        guard let (name, detailsAny) = item.first, let details = detailsAny as? [String: Any] else { return nil }

        let address = details["device_address"] as? String
        let id = normalizedID(address: address, fallbackName: name)
        let minorType = details["device_minorType"] as? String
        let category = DeviceCategory.infer(fromMinorType: minorType, name: name)
        let productID = (details["device_productID"] as? String)?.lowercased()

        let mainPct = parsePercentage(details["device_batteryLevelMain"]) ?? parsePercentage(details["device_batteryLevel"])
        let leftPct = parsePercentage(details["device_batteryLevelLeft"])
        let rightPct = parsePercentage(details["device_batteryLevelRight"])
        let casePct = parsePercentage(details["device_batteryLevelCase"])

        return BluetoothDeviceBattery(
            id: id,
            name: name,
            category: category,
            batteryPercentage: mainPct,
            leftBattery: leftPct,
            rightBattery: rightPct,
            caseBattery: casePct,
            productID: productID,
            isApproximate: false,
            isConnected: isConnected,
            lastUpdated: now
        )
    }

    static func parseIORegistryHID(_ propertiesList: [[String: Any]], now: Date = Date()) -> [BluetoothDeviceBattery] {
        var results: [BluetoothDeviceBattery] = []
        for props in propertiesList {
            guard let pct = parsePercentage(props["BatteryPercent"]) else { continue }
            let name = (props["Product"] as? String) ?? (props["DeviceName"] as? String) ?? L("Thiết bị Bluetooth", "Bluetooth Device")
            let transport = (props["Transport"] as? String ?? "").lowercased()
            if !transport.isEmpty && !transport.contains("bluetooth") && !transport.contains("wireless") { continue }

            let address = (props["DeviceAddress"] as? String) ?? (props["SerialNumber"] as? String)
            let id = normalizedID(address: address, fallbackName: name)
            let category = DeviceCategory.infer(fromMinorType: nil, name: name)

            results.append(
                BluetoothDeviceBattery(
                    id: id,
                    name: name,
                    category: category,
                    batteryPercentage: pct,
                    leftBattery: nil,
                    rightBattery: nil,
                    caseBattery: nil,
                    productID: nil,
                    isApproximate: false,
                    isConnected: true,
                    lastUpdated: now
                )
            )
        }
        return results
    }

    static func parseIOPSAccessories(_ descriptions: [[String: Any]], now: Date = Date()) -> [BluetoothDeviceBattery] {
        var results: [BluetoothDeviceBattery] = []
        for desc in descriptions {
            let type = desc[kIOPSTypeKey] as? String
            if type == kIOPSInternalBatteryType { continue }

            guard let name = desc[kIOPSNameKey] as? String else { continue }
            guard let current = parseRawInt(desc[kIOPSCurrentCapacityKey]),
                  current >= 0,
                  let maxVal = parseRawInt(desc[kIOPSMaxCapacityKey]),
                  maxVal > 0 else { continue }

            let pct = min(max(Int(((Double(current) / Double(maxVal)) * 100.0).rounded()), 0), 100)
            let address = desc["Accessory Identifier"] as? String
            let id = normalizedID(address: address, fallbackName: name)
            let category = DeviceCategory.infer(fromMinorType: desc["Accessory Category"] as? String, name: name)

            results.append(
                BluetoothDeviceBattery(
                    id: id,
                    name: name,
                    category: category,
                    batteryPercentage: pct,
                    leftBattery: nil,
                    rightBattery: nil,
                    caseBattery: nil,
                    productID: nil,
                    isApproximate: false,
                    isConnected: true,
                    lastUpdated: now
                )
            )
        }
        return results
    }

    static func mergeAndSort(_ devices: [BluetoothDeviceBattery], bleDevices: [BluetoothDeviceBattery] = []) -> [BluetoothDeviceBattery] {
        var merged: [String: BluetoothDeviceBattery] = [:]
        func mergeEntry(_ device: BluetoothDeviceBattery, into key: String) {
            if let existing = merged[key] {
                merged[key] = BluetoothDeviceBattery(
                    id: existing.id,
                    name: existing.name.isEmpty ? device.name : existing.name,
                    category: existing.category == .other ? device.category : existing.category,
                    batteryPercentage: device.batteryPercentage ?? existing.batteryPercentage,
                    leftBattery: device.leftBattery ?? existing.leftBattery,
                    rightBattery: device.rightBattery ?? existing.rightBattery,
                    caseBattery: device.caseBattery ?? existing.caseBattery,
                    productID: device.productID ?? existing.productID,
                    isApproximate: existing.isApproximate && device.isApproximate,
                    isConnected: existing.isConnected || device.isConnected,
                    lastUpdated: max(existing.lastUpdated, device.lastUpdated)
                )
            } else {
                merged[key] = device
            }
        }

        for device in devices {
            mergeEntry(device, into: device.id)
        }
        for bleDevice in bleDevices {
            let normName = bleDevice.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !normName.isEmpty,
               let matchKey = merged.first(where: {
                   $0.value.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normName
               })?.key {
                mergeEntry(bleDevice, into: matchKey)
            } else {
                mergeEntry(bleDevice, into: bleDevice.id)
            }
        }

        return merged.values.sorted { lhs, rhs in
            if lhs.isConnected != rhs.isConnected {
                return lhs.isConnected && !rhs.isConnected
            }
            switch (lhs.displayPercentage, rhs.displayPercentage) {
            case let (l?, r?):
                if l != r { return l < r }
            case (.some, .none):
                return true
            case (.none, .some):
                return false
            case (.none, .none):
                break
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    static func normalizedID(address: String?, fallbackName: String) -> String {
        if let address {
            let cleaned = address.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().replacingOccurrences(of: "-", with: ":")
            if !cleaned.isEmpty { return cleaned }
        }
        return fallbackName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func parsePercentage(_ value: Any?) -> Int? {
        if let n = value as? Int {
            return n >= 0 ? min(n, 100) : nil
        }
        if let num = value as? NSNumber {
            let d = num.doubleValue
            return d >= 0 ? min(Int(d.rounded()), 100) : nil
        }
        if let str = value as? String {
            let cleaned = str.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "%", with: "")
            if let d = Double(cleaned) {
                return d >= 0 ? min(Int(d.rounded()), 100) : nil
            }
        }
        return nil
    }

    private static func parseRawInt(_ value: Any?) -> Int? {
        if let n = value as? Int { return n }
        if let num = value as? NSNumber { return num.intValue }
        if let str = value as? String,
           let d = Double(str.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return Int(d.rounded())
        }
        return nil
    }
}

@MainActor
final class BluetoothBatteryService: NSObject {
    nonisolated private static let batteryServiceUUID = CBUUID(string: "180F")
    nonisolated private static let batteryLevelCharacteristicUUID = CBUUID(string: "2A19")

    private(set) var devices: [BluetoothDeviceBattery] = []
    private(set) var hasCompletedInitialFullScan = false

    private var timer: Timer?
    private var updateHandler: (@MainActor ([BluetoothDeviceBattery]) -> Void)?
    private var centralManager: CBCentralManager?
    private var blePeripherals: [UUID: CBPeripheral] = [:]
    private var bleBatteryLevels: [String: BluetoothDeviceBattery] = [:]
    private var isRefreshing = false
    private var pendingFullRefresh = false
    /// Kết quả system_profiler lần gần nhất: lệnh này chạy cả một tiến trình riêng nên chỉ gọi khi mở bảng pin,
    /// khi thiết bị kết nối / ngắt, hoặc khi kết quả đã cũ quá 10 phút. Các lần quét định kỳ dùng lại bản này.
    private var profilerCache: [BluetoothDeviceBattery] = []
    private var profilerCacheDate: Date?
    private static let profilerMaxAge: TimeInterval = 10 * 60
    /// Quét định kỳ thưa: kết nối / ngắt đã có thông báo riêng, phần trăm pin thiết bị đổi chậm.
    private static let routineInterval: TimeInterval = 120
    private var connectNotification: IOBluetoothUserNotification?
    private var disconnectNotifications: [IOBluetoothUserNotification] = []
    private var eventRefreshWork: DispatchWorkItem?

    func startMonitoring(onUpdate: @escaping @MainActor ([BluetoothDeviceBattery]) -> Void) {
        updateHandler = onUpdate
        stopMonitoring()

        centralManager = CBCentralManager(delegate: self, queue: nil, options: [CBCentralManagerOptionShowPowerAlertKey: false])
        connectNotification = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(deviceConnected(_:device:)))

        let t = Timer(timeInterval: Self.routineInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshNow(full: false) }
        }
        t.tolerance = Self.routineInterval * 0.25
        RunLoop.main.add(t, forMode: .common)
        timer = t
        refreshNow()
    }

    func stopMonitoring() {
        timer?.invalidate()
        timer = nil
        connectNotification?.unregister()
        connectNotification = nil
        disconnectNotifications.forEach { $0.unregister() }
        disconnectNotifications.removeAll()
        eventRefreshWork?.cancel()
        eventRefreshWork = nil
        profilerCache = []
        profilerCacheDate = nil
        centralManager?.delegate = nil
        centralManager = nil
        for p in blePeripherals.values {
            p.delegate = nil
        }
        blePeripherals.removeAll()
        bleBatteryLevels.removeAll()
        hasCompletedInitialFullScan = false
    }

    /// full = true (mặc định, dùng khi người dùng mở bảng pin hay bấm làm mới): chạy cả system_profiler.
    /// full = false: chỉ đọc IORegistry / IOPS / IOBluetooth, dùng lại kết quả system_profiler đã lưu nếu còn mới.
    func refreshNow(full: Bool = true) {
        guard !isRefreshing else {
            if full { pendingFullRefresh = true }
            return
        }
        isRefreshing = true

        queryConnectedBLEBatteries()
        let ble = Array(bleBatteryLevels.values)
        let cacheStale = profilerCacheDate.map { Date().timeIntervalSince($0) > Self.profilerMaxAge } ?? true
        let runProfiler = full || cacheStale
        let cached = profilerCache

        DispatchQueue.global(qos: .utility).async { [weak self] in
            let ioReg = Self.readIORegistryHIDDevices()
            let iops = Self.readIOPSAccessoryDevices()
            let ioBt = Self.readIOBluetoothPairedDevices()
            let sp = runProfiler ? Self.runSystemProfilerBluetooth() : cached
            let sorted = BluetoothBatteryParser.mergeAndSort(sp + ioReg + iops + ioBt, bleDevices: ble)

            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if runProfiler {
                        self.profilerCache = sp
                        self.profilerCacheDate = Date()
                    }
                    self.devices = sorted
                    self.hasCompletedInitialFullScan = true
                    self.isRefreshing = false
                    self.updateHandler?(sorted)
                    if self.pendingFullRefresh {
                        self.pendingFullRefresh = false
                        self.refreshNow()
                    }
                }
            }
        }
    }

    @objc private func deviceConnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        if let n = device.register(forDisconnectNotification: self, selector: #selector(deviceDisconnected(_:device:))) {
            disconnectNotifications.append(n)
        }
        scheduleEventRefresh()
    }

    @objc private func deviceDisconnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        note.unregister()
        disconnectNotifications.removeAll { $0 === note }
        scheduleEventRefresh()
    }

    /// Thiết bị vừa kết nối thường chưa kịp báo phần trăm pin: đợi một chút rồi quét đầy đủ một lần,
    /// gộp nhiều sự kiện liền nhau (AirPods bật cả hai bên) thành một lần quét.
    private func scheduleEventRefresh() {
        eventRefreshWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.refreshNow() }
        }
        eventRefreshWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    private func queryConnectedBLEBatteries() {
        guard let centralManager, centralManager.state == .poweredOn else { return }
        let connected = centralManager.retrieveConnectedPeripherals(withServices: [Self.batteryServiceUUID])
        let connectedIDs = Set(connected.map(\.identifier))
        blePeripherals = blePeripherals.filter { connectedIDs.contains($0.key) }
        bleBatteryLevels = bleBatteryLevels.filter { entry in
            guard let uuid = UUID(uuidString: entry.key) else { return false }
            return connectedIDs.contains(uuid)
        }
        for peripheral in connected {
            blePeripherals[peripheral.identifier] = peripheral
            peripheral.delegate = self
            let hasChar = peripheral.services?.contains(where: {
                $0.uuid == Self.batteryServiceUUID
                    && ($0.characteristics?.contains(where: { $0.uuid == Self.batteryLevelCharacteristicUUID }) == true)
            }) == true
            if !hasChar {
                peripheral.discoverServices([Self.batteryServiceUUID])
            }
        }
    }

    private nonisolated static func readIORegistryHIDDevices() -> [BluetoothDeviceBattery] {
        var propsList: [[String: Any]] = []
        for className in ["AppleDeviceManagementHIDEventService", "IOHIDDevice"] {
            var iterator: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &iterator) == KERN_SUCCESS else {
                continue
            }
            defer { IOObjectRelease(iterator) }
            var service = IOIteratorNext(iterator)
            while service != 0 {
                defer {
                    IOObjectRelease(service)
                    service = IOIteratorNext(iterator)
                }
                var propsRef: Unmanaged<CFMutableDictionary>?
                if IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                   let props = propsRef?.takeRetainedValue() as? [String: Any] {
                    propsList.append(props)
                }
            }
        }
        return BluetoothBatteryParser.parseIORegistryHID(propsList)
    }

    private nonisolated static func readIOPSAccessoryDevices() -> [BluetoothDeviceBattery] {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else {
            return []
        }
        var descriptions: [[String: Any]] = []
        for source in list {
            if let desc = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any] {
                descriptions.append(desc)
            }
        }
        return BluetoothBatteryParser.parseIOPSAccessories(descriptions)
    }

    private nonisolated static func readIOBluetoothPairedDevices() -> [BluetoothDeviceBattery] {
        guard let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else { return [] }
        let now = Date()
        return paired.compactMap { dev in
            guard let name = dev.name, !name.isEmpty else { return nil }
            let id = BluetoothBatteryParser.normalizedID(address: dev.addressString, fallbackName: name)
            let category = inferCategory(device: dev, name: name)
            return BluetoothDeviceBattery(
                id: id,
                name: name,
                category: category,
                batteryPercentage: nil,
                leftBattery: nil,
                rightBattery: nil,
                caseBattery: nil,
                productID: nil,
                isApproximate: false,
                isConnected: dev.isConnected(),
                lastUpdated: now
            )
        }
    }

    private nonisolated static func inferCategory(device: IOBluetoothDevice, name: String) -> DeviceCategory {
        let inferred = DeviceCategory.infer(fromMinorType: nil, name: name)
        if inferred != .other { return inferred }
        if device.deviceClassMajor == UInt32(kBluetoothDeviceClassMajorPhone) { return .phone }
        if device.deviceClassMajor == UInt32(kBluetoothDeviceClassMajorAudio) { return .headphones }
        if device.deviceClassMajor == UInt32(kBluetoothDeviceClassMajorPeripheral) {
            let minor = device.deviceClassMinor
            if minor == UInt32(kBluetoothDeviceClassMinorPeripheral1Pointing) { return .mouse }
            if minor == UInt32(kBluetoothDeviceClassMinorPeripheral1Keyboard) { return .keyboard }
        }
        return .other
    }

    private nonisolated static func runSystemProfilerBluetooth() -> [BluetoothDeviceBattery] {
        guard let result = try? ProcessRunner.run(
            executable: "/usr/sbin/system_profiler",
            arguments: ["SPBluetoothDataType", "-json"],
            timeout: 20
        ), result.status == 0, !result.timedOut else { return [] }
        return BluetoothBatteryParser.parseSystemProfilerJSON(result.stdout)
    }
}

extension BluetoothBatteryService: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let isPoweredOn = (central.state == .poweredOn)
        Task { @MainActor [weak self] in
            PermissionCenter.shared.refresh()
            guard let self, isPoweredOn else { return }
            self.queryConnectedBLEBatteries()
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([Self.batteryServiceUUID])
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        let pid = peripheral.identifier
        let uuidStr = pid.uuidString
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.blePeripherals.removeValue(forKey: pid)
            self.bleBatteryLevels.removeValue(forKey: uuidStr)
            let updated = self.devices.filter { $0.id != uuidStr }
            self.devices = updated
            self.updateHandler?(updated)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard error == nil, let services = peripheral.services else { return }
        for service in services where service.uuid == Self.batteryServiceUUID {
            peripheral.discoverCharacteristics([Self.batteryLevelCharacteristicUUID], for: service)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard error == nil, let characteristics = service.characteristics else { return }
        for char in characteristics where char.uuid == Self.batteryLevelCharacteristicUUID {
            peripheral.readValue(for: char)
            peripheral.setNotifyValue(true, for: char)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil,
              characteristic.uuid == Self.batteryLevelCharacteristicUUID,
              let data = characteristic.value,
              let byte = data.first else { return }

        let level = min(max(Int(byte), 0), 100)
        let name = peripheral.name ?? L("Thiết bị BLE", "BLE Device")
        let uuidStr = peripheral.identifier.uuidString

        Task { @MainActor [weak self] in
            guard let self else { return }
            let device = BluetoothDeviceBattery(
                id: uuidStr,
                name: name,
                category: DeviceCategory.infer(fromMinorType: nil, name: name),
                batteryPercentage: level,
                leftBattery: nil,
                rightBattery: nil,
                caseBattery: nil,
                productID: nil,
                isApproximate: false,
                isConnected: true,
                lastUpdated: Date()
            )
            self.bleBatteryLevels[uuidStr] = device
            self.devices = BluetoothBatteryParser.mergeAndSort(self.devices, bleDevices: [device])
            self.updateHandler?(self.devices)
        }
    }
}

// MARK: - Native Charge Limit (PowerUI.framework)

@MainActor
final class NativeChargeLimitService {
    private static let frameworkPath = "/System/Library/PrivateFrameworks/PowerUI.framework/PowerUI"
    private let client: NSObject?

    init() {
        guard dlopen(Self.frameworkPath, RTLD_LAZY) != nil,
              let cls = NSClassFromString("PowerUISmartChargeClient") as? NSObject.Type else {
            self.client = nil
            return
        }

        let allocSel = NSSelectorFromString("alloc")
        let initSel = NSSelectorFromString("initWithClientName:")
        guard let meta = object_getClass(cls),
              class_respondsToSelector(meta, allocSel),
              cls.instancesRespond(to: initSel),
              let allocIMP = class_getMethodImplementation(meta, allocSel),
              let initIMP = class_getMethodImplementation(cls, initSel) else {
            self.client = nil
            return
        }

        typealias AllocFn = @convention(c) (AnyClass, Selector) -> Unmanaged<AnyObject>?
        typealias InitFn = @convention(c) (UnsafeMutableRawPointer, Selector, NSString) -> Unmanaged<AnyObject>?
        let allocFn = unsafeBitCast(allocIMP, to: AllocFn.self)
        guard let raw = allocFn(cls, allocSel)?.toOpaque() else {
            self.client = nil
            return
        }
        let initFn = unsafeBitCast(initIMP, to: InitFn.self)
        self.client = initFn(raw, initSel, "com.hungnguyen719.supernotch" as NSString)?.takeRetainedValue() as? NSObject
    }

    func fetchStatus() -> ChargeLimitStatus {
        guard let client, isMCLSupported(client) else { return .unsupported }

        var error: NSError?
        let enabledRaw = readMCLEnabled(client, error: &error)
        let firstError = error?.localizedDescription

        error = nil
        let available = readAvailableLimits(client, error: &error)
        let limits = available.isEmpty ? ChargeLimitHelpers.defaultLimits : available

        error = nil
        let limitRaw = readMCLLimit(client, error: &error)
        let snappedLimit = ChargeLimitHelpers.snapToSupportedLimit(limitRaw > 0 ? limitRaw : 80, availableLimits: limits)

        return ChargeLimitStatus(
            isSupported: true,
            isEnabled: enabledRaw != 0,
            limitPercentage: snappedLimit,
            availableLimits: limits,
            lastError: firstError ?? error?.localizedDescription,
            isCalibrating: enabledRaw != 0 && isCalibratingBattery(client)
        )
    }

    /// Hỏi lại riêng cờ hiệu chỉnh pin (nhẹ, gọi mỗi lần pin cập nhật khi đang cắm sạc).
    func fetchIsCalibrating() -> Bool {
        guard let client, isMCLSupported(client) else { return false }
        return isCalibratingBattery(client)
    }

    func setEnabled(_ enabled: Bool, targetLimit: Int) -> ChargeLimitStatus {
        guard let client, isMCLSupported(client) else { return .unsupported }

        var enableErr: NSError?
        var availErr: NSError?
        var limitErr: NSError?
        let ok: Bool
        if enabled {
            let enableOk = callBoolErrorMethod(client, selectorName: "enableMCL:", error: &enableErr)
            let available = readAvailableLimits(client, error: &availErr)
            let activeLimits = available.filter { $0 < 100 }
            let safeTarget = targetLimit < 100 ? targetLimit : 80
            let snapped = ChargeLimitHelpers.snapToSupportedLimit(
                safeTarget,
                availableLimits: activeLimits.isEmpty ? [80, 85, 90, 95] : activeLimits
            )
            let limitOk = setMCLLimit(client, limit: UInt8(snapped), error: &limitErr)
            ok = enableOk && limitOk
        } else {
            ok = callBoolErrorMethod(client, selectorName: "disableMCL:", error: &enableErr)
        }

        var status = fetchStatus()
        if !ok && status.lastError == nil {
            status.lastError = (enableErr ?? limitErr ?? availErr)?.localizedDescription
                ?? L("Không thể cập nhật giới hạn sạc macOS.", "Unable to update macOS Charge Limit.")
        }
        return status
    }

    private func isMCLSupported(_ client: NSObject) -> Bool {
        let sel = NSSelectorFromString("isMCLSupported")
        guard client.responds(to: sel) else { return false }
        typealias Fn = @convention(c) (AnyObject, Selector) -> ObjCBool
        let imp = unsafeBitCast(client.method(for: sel), to: Fn.self)
        return imp(client, sel).boolValue
    }

    /// PowerUI `smartChargingUIState`: 18 = "ChargingUpForGauging" (theo
    /// `+[PowerUISmartChargeUtilities stringForSmartChargingUIState:]`). Lúc này macOS bỏ qua giới hạn
    /// và sạc tới 100% để hiệu chỉnh bộ đo pin; log PowerUIAgent ghi "MCL will be ignored".
    private static let uiStateChargingUpForGauging: UInt64 = 18

    private func isCalibratingBattery(_ client: NSObject) -> Bool {
        let sel = NSSelectorFromString("smartChargingUIState:chargeLimit:chargingOverrideAllowed:withError:")
        guard client.responds(to: sel) else { return false }
        typealias Fn = @convention(c) (
            AnyObject, Selector,
            UnsafeMutablePointer<UInt64>, UnsafeMutablePointer<UInt64>, UnsafeMutablePointer<ObjCBool>, NSErrorPointer
        ) -> ObjCBool
        let imp = unsafeBitCast(client.method(for: sel), to: Fn.self)
        var state: UInt64 = 0
        var limit: UInt64 = 0
        var overrideAllowed = ObjCBool(false)
        var error: NSError?
        guard imp(client, sel, &state, &limit, &overrideAllowed, &error).boolValue else { return false }
        return state == Self.uiStateChargingUpForGauging
    }

    private func readMCLEnabled(_ client: NSObject, error: inout NSError?) -> UInt64 {
        let sel = NSSelectorFromString("isMCLCurrentlyEnabled:")
        guard client.responds(to: sel) else { return 0 }
        typealias Fn = @convention(c) (AnyObject, Selector, NSErrorPointer) -> UInt64
        let imp = unsafeBitCast(client.method(for: sel), to: Fn.self)
        return imp(client, sel, &error)
    }

    private func readAvailableLimits(_ client: NSObject, error: inout NSError?) -> [Int] {
        let sel = NSSelectorFromString("availableChargeLimitsWithError:")
        guard client.responds(to: sel) else { return ChargeLimitHelpers.defaultLimits }
        typealias Fn = @convention(c) (AnyObject, Selector, NSErrorPointer) -> NSArray?
        let imp = unsafeBitCast(client.method(for: sel), to: Fn.self)
        guard let arr = imp(client, sel, &error) as? [NSNumber] else { return ChargeLimitHelpers.defaultLimits }
        let parsed = arr.map(\.intValue).sorted()
        return parsed.isEmpty ? ChargeLimitHelpers.defaultLimits : parsed
    }

    private func readMCLLimit(_ client: NSObject, error: inout NSError?) -> Int {
        let sel = NSSelectorFromString("getMCLLimitWithError:")
        guard client.responds(to: sel) else { return 80 }
        typealias Fn = @convention(c) (AnyObject, Selector, NSErrorPointer) -> UInt8
        let imp = unsafeBitCast(client.method(for: sel), to: Fn.self)
        return Int(imp(client, sel, &error))
    }

    private func setMCLLimit(_ client: NSObject, limit: UInt8, error: inout NSError?) -> Bool {
        let sel = NSSelectorFromString("setMCLLimit:error:")
        guard client.responds(to: sel) else { return false }
        typealias Fn = @convention(c) (AnyObject, Selector, UInt8, NSErrorPointer) -> ObjCBool
        let imp = unsafeBitCast(client.method(for: sel), to: Fn.self)
        return imp(client, sel, limit, &error).boolValue
    }

    private func callBoolErrorMethod(_ client: NSObject, selectorName: String, error: inout NSError?) -> Bool {
        let sel = NSSelectorFromString(selectorName)
        guard client.responds(to: sel) else { return false }
        typealias Fn = @convention(c) (AnyObject, Selector, NSErrorPointer) -> ObjCBool
        let imp = unsafeBitCast(client.method(for: sel), to: Fn.self)
        return imp(client, sel, &error).boolValue
    }
}

// MARK: - Alert Engine (3% Hysteresis)

struct AlertEvaluationResult: Equatable, Sendable {
    var triggeredRule: AlertRule?
    var pluggedStateChanged: Bool?
}

final class AlertEngine {
    private let hysteresisMargin: Int = 3
    private var triggeredRuleIDs: Set<UUID> = []
    private var lastKnownPluggedIn: Bool?
    private var initialized = false

    func evaluate(battery: BatteryInfo, rules: [AlertRule], alertsEnabled: Bool) -> AlertEvaluationResult {
        guard battery.hasBattery else { return AlertEvaluationResult() }

        var pluggedChange: Bool?
        if initialized, let lastKnownPluggedIn, lastKnownPluggedIn != battery.isPluggedIn {
            pluggedChange = battery.isPluggedIn
        }
        lastKnownPluggedIn = battery.isPluggedIn

        if !initialized {
            initialized = true
            for rule in rules {
                switch rule.kind {
                case .lowBattery where !battery.isPluggedIn && battery.percentage <= rule.threshold:
                    triggeredRuleIDs.insert(rule.id)
                case .chargedBattery where battery.isPluggedIn && battery.percentage >= rule.threshold:
                    triggeredRuleIDs.insert(rule.id)
                default: break
                }
            }
            return AlertEvaluationResult(triggeredRule: nil, pluggedStateChanged: nil)
        }

        // Reset opposite-direction alerts upon hysteresis recovery
        for rule in rules where triggeredRuleIDs.contains(rule.id) {
            switch rule.kind {
            case .lowBattery:
                if battery.isPluggedIn || battery.percentage >= rule.threshold + hysteresisMargin {
                    triggeredRuleIDs.remove(rule.id)
                }
            case .chargedBattery:
                if !battery.isPluggedIn || battery.percentage <= rule.threshold - hysteresisMargin {
                    triggeredRuleIDs.remove(rule.id)
                }
            }
        }

        guard alertsEnabled else {
            return AlertEvaluationResult(triggeredRule: nil, pluggedStateChanged: pluggedChange)
        }

        if pluggedChange != nil {
            // Suppress threshold alert on the exact plug/unplug transition tick while recording already-met rules.
            for rule in rules where rule.isEnabled {
                switch rule.kind {
                case .lowBattery where !battery.isPluggedIn && battery.percentage <= rule.threshold:
                    triggeredRuleIDs.insert(rule.id)
                case .chargedBattery where battery.isPluggedIn && battery.percentage >= rule.threshold:
                    triggeredRuleIDs.insert(rule.id)
                default: break
                }
            }
            return AlertEvaluationResult(triggeredRule: nil, pluggedStateChanged: pluggedChange)
        }

        var matchedRule: AlertRule?
        if !battery.isPluggedIn {
            let candidates = rules
                .filter { $0.isEnabled && $0.kind == .lowBattery && battery.percentage <= $0.threshold && !triggeredRuleIDs.contains($0.id) }
                .sorted { $0.threshold < $1.threshold }
            if let first = candidates.first {
                for cand in candidates { triggeredRuleIDs.insert(cand.id) }
                matchedRule = first
            }
        } else {
            let candidates = rules
                .filter { $0.isEnabled && $0.kind == .chargedBattery && battery.percentage >= $0.threshold && !triggeredRuleIDs.contains($0.id) }
                .sorted { $0.threshold > $1.threshold }
            if let first = candidates.first {
                for cand in candidates { triggeredRuleIDs.insert(cand.id) }
                matchedRule = first
            }
        }

        return AlertEvaluationResult(triggeredRule: matchedRule, pluggedStateChanged: pluggedChange)
    }
}

// MARK: - Sound Player & Synthesized Tones

@MainActor
final class SystemSoundPlayer {
    static let shared = SystemSoundPlayer()
    private var audioPlayer: AVAudioPlayer?

    func play(_ option: AlertSoundOption) {
        stop()
        guard option != .none else { return }

        if option.isSynthesized, let wavData = SynthesizedSoundGenerator.wavData(for: option) {
            do {
                let player = try AVAudioPlayer(data: wavData)
                player.prepareToPlay()
                player.play()
                audioPlayer = player
                return
            } catch {
                Diag.log("Lỗi phát âm thanh tổng hợp: \(error.localizedDescription)")
            }
        }

        if let name = option.systemSoundName, let sound = NSSound(named: NSSound.Name(name)) {
            sound.play()
        } else {
            NSSound.beep()
        }
    }

    func stop() {
        audioPlayer?.stop()
        audioPlayer = nil
    }
}

enum SynthesizedSoundGenerator {
    private struct ToneSegment {
        let startTime: Double
        let duration: Double
        let frequency: Double
        let endFrequency: Double?
        let amplitude: Double
        let harmonicMix: Double
    }

    static func wavData(for option: AlertSoundOption) -> Data? {
        let segments: [ToneSegment]
        let totalDuration: Double

        switch option {
        case .lowBatteryPulse:
            segments = [
                ToneSegment(startTime: 0.00, duration: 0.24, frequency: 680, endFrequency: 420, amplitude: 0.36, harmonicMix: 0.18),
                ToneSegment(startTime: 0.32, duration: 0.26, frequency: 620, endFrequency: 360, amplitude: 0.36, harmonicMix: 0.18)
            ]
            totalDuration = 0.65
        case .criticalTripleBeep:
            segments = [
                ToneSegment(startTime: 0.00, duration: 0.16, frequency: 880, endFrequency: nil, amplitude: 0.40, harmonicMix: 0.24),
                ToneSegment(startTime: 0.22, duration: 0.16, frequency: 880, endFrequency: nil, amplitude: 0.40, harmonicMix: 0.24),
                ToneSegment(startTime: 0.44, duration: 0.28, frequency: 1046.5, endFrequency: nil, amplitude: 0.42, harmonicMix: 0.28)
            ]
            totalDuration = 0.78
        case .chargedChime:
            segments = [
                ToneSegment(startTime: 0.00, duration: 0.22, frequency: 523.25, endFrequency: nil, amplitude: 0.28, harmonicMix: 0.22),
                ToneSegment(startTime: 0.10, duration: 0.24, frequency: 659.25, endFrequency: nil, amplitude: 0.28, harmonicMix: 0.22),
                ToneSegment(startTime: 0.20, duration: 0.28, frequency: 783.99, endFrequency: nil, amplitude: 0.30, harmonicMix: 0.22),
                ToneSegment(startTime: 0.30, duration: 0.50, frequency: 1046.50, endFrequency: nil, amplitude: 0.32, harmonicMix: 0.24)
            ]
            totalDuration = 0.85
        case .powerConnect:
            segments = [
                ToneSegment(startTime: 0.00, duration: 0.18, frequency: 440.0, endFrequency: nil, amplitude: 0.32, harmonicMix: 0.20),
                ToneSegment(startTime: 0.11, duration: 0.40, frequency: 659.25, endFrequency: nil, amplitude: 0.36, harmonicMix: 0.24)
            ]
            totalDuration = 0.56
        case .powerDisconnect:
            segments = [
                ToneSegment(startTime: 0.00, duration: 0.14, frequency: 523.25, endFrequency: nil, amplitude: 0.28, harmonicMix: 0.14),
                ToneSegment(startTime: 0.12, duration: 0.26, frequency: 392.00, endFrequency: nil, amplitude: 0.26, harmonicMix: 0.12)
            ]
            totalDuration = 0.42
        case .radarPulse:
            segments = [
                ToneSegment(startTime: 0.00, duration: 0.45, frequency: 987.77, endFrequency: nil, amplitude: 0.38, harmonicMix: 0.28)
            ]
            totalDuration = 0.50
        case .softBell:
            segments = [
                ToneSegment(startTime: 0.00, duration: 0.65, frequency: 880.0, endFrequency: nil, amplitude: 0.32, harmonicMix: 0.26)
            ]
            totalDuration = 0.70
        default:
            return nil
        }

        return renderWAV(segments: segments, totalDuration: totalDuration)
    }

    private static func renderWAV(segments: [ToneSegment], totalDuration: Double) -> Data {
        let sampleRate = 44_100
        let sampleCount = max(1, Int(totalDuration * Double(sampleRate)))
        var pcmSamples = [Int16](repeating: 0, count: sampleCount)

        for i in 0..<sampleCount {
            let t = Double(i) / Double(sampleRate)
            var mixedSample = 0.0

            for seg in segments {
                let localT = t - seg.startTime
                guard localT >= 0 && localT <= seg.duration else { continue }

                let progress = localT / seg.duration
                let attack = min(1.0, localT / 0.012)
                let decay = pow(max(0.0, 1.0 - progress), 1.45)
                let envelope = attack * decay

                let freq: Double
                if let endFreq = seg.endFrequency {
                    freq = seg.frequency + (endFreq - seg.frequency) * progress
                } else {
                    freq = seg.frequency
                }

                let fundamental = sin(2.0 * .pi * freq * localT)
                let overtone = sin(2.0 * .pi * (freq * 2.0) * localT) * seg.harmonicMix
                let thirdOvertone = sin(2.0 * .pi * (freq * 3.0) * localT) * (seg.harmonicMix * 0.35)
                mixedSample += (fundamental + overtone + thirdOvertone) * seg.amplitude * envelope
            }

            let clamped = max(-0.95, min(0.95, mixedSample))
            pcmSamples[i] = Int16(clamped * Double(Int16.max))
        }

        let dataByteCount = UInt32(pcmSamples.count * MemoryLayout<Int16>.size)
        let riffChunkSize = UInt32(36) + dataByteCount
        var data = Data()
        data.reserveCapacity(44 + Int(dataByteCount))

        data.append(contentsOf: [0x52, 0x49, 0x46, 0x46])
        appendLE(riffChunkSize, to: &data)
        data.append(contentsOf: [0x57, 0x41, 0x56, 0x45])
        data.append(contentsOf: [0x66, 0x6D, 0x74, 0x20])
        appendLE(UInt32(16), to: &data)
        appendLE(UInt16(1), to: &data)
        appendLE(UInt16(1), to: &data)
        appendLE(UInt32(sampleRate), to: &data)
        appendLE(UInt32(sampleRate * 2), to: &data)
        appendLE(UInt16(2), to: &data)
        appendLE(UInt16(16), to: &data)
        data.append(contentsOf: [0x64, 0x61, 0x74, 0x61])
        appendLE(dataByteCount, to: &data)

        pcmSamples.withUnsafeBufferPointer { buffer in
            if let base = buffer.baseAddress {
                data.append(UnsafeBufferPointer(start: UnsafeRawPointer(base).assumingMemoryBound(to: UInt8.self), count: Int(dataByteCount)))
            }
        }
        return data
    }

    private static func appendLE<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
}

// MARK: - Sleep Prevention (IOKit IOPMAssertion)

@MainActor
final class IOKitSleepPreventionService {
    private var assertionID: IOPMAssertionID = 0
    private(set) var isActive: Bool = false

    deinit {
        if assertionID != 0 {
            IOPMAssertionRelease(assertionID)
        }
    }

    @discardableResult
    func activate(allowScreenSaver: Bool, reason: String) -> Bool {
        deactivate()
        let type: CFString = allowScreenSaver
            ? (kIOPMAssertionTypePreventUserIdleSystemSleep as CFString)
            : (kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString)

        var newID: IOPMAssertionID = 0
        let kr = IOPMAssertionCreateWithName(type, IOPMAssertionLevel(kIOPMAssertionLevelOn), reason as CFString, &newID)
        if kr == kIOReturnSuccess {
            assertionID = newID
            isActive = true
            return true
        }
        assertionID = 0
        isActive = false
        return false
    }

    func deactivate() {
        if assertionID != 0 {
            IOPMAssertionRelease(assertionID)
            assertionID = 0
        }
        isActive = false
    }
}

// MARK: - System Integration (Low Power Mode, Display Brightness, AX Battery Banner Dismisser)

@MainActor
final class MacSystemIntegrationService {
    private var powerObserver: NSObjectProtocol?
    private var dismisserTimer: Timer?
    private var savedBrightnessBeforeLowPower: Float?

    var isLowPowerModeEnabled: Bool {
        ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    func applyAppearance(_ appearance: AppAppearanceOption) {
        switch appearance {
        case .auto: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    func startLowPowerObserver(onChange: @escaping @MainActor @Sendable (Bool) -> Void) {
        stopLowPowerObserver()
        powerObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name.NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                onChange(ProcessInfo.processInfo.isLowPowerModeEnabled)
            }
        }
    }

    func stopLowPowerObserver() {
        if let powerObserver {
            NotificationCenter.default.removeObserver(powerObserver)
            self.powerObserver = nil
        }
    }

    func setLowPowerMode(_ enabled: Bool, restoreBrightness: Bool) async -> Bool {
        if enabled && restoreBrightness {
            savedBrightnessBeforeLowPower = Self.readMainDisplayBrightness()
        }

        let targetValue = enabled ? 1 : 0
        let succeeded = await Task.detached(priority: .userInitiated) {
            Self.runPrivilegedPmsetLowPowerMode(targetValue)
        }.value

        if succeeded && !enabled && restoreBrightness, let saved = savedBrightnessBeforeLowPower {
            Self.setMainDisplayBrightness(saved)
            savedBrightnessBeforeLowPower = nil
        }
        return succeeded
    }

    func startNotificationDismisser() {
        stopNotificationDismisser()
        dismisserTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.dismissBatteryNotificationsIfPresent()
            }
        }
    }

    func stopNotificationDismisser() {
        dismisserTimer?.invalidate()
        dismisserTimer = nil
    }

    private var isCheckingNotifications = false

    private func dismissBatteryNotificationsIfPresent() {
        guard !isCheckingNotifications, AXIsProcessTrusted() else { return }
        guard let ncApp = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == "com.apple.notificationcenterui"
        }) else { return }
        let ncPID = ncApp.processIdentifier
        isCheckingNotifications = true

        Task { @MainActor [weak self] in
            await Task.detached(priority: .utility) {
                Self.closeBatteryNotificationsInProcess(pid: ncPID)
            }.value
            self?.isCheckingNotifications = false
        }
    }

    private nonisolated static func closeBatteryNotificationsInProcess(pid: pid_t) {
        let appElement = AXUIElementCreateApplication(pid)
        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let windows = windowsRef as? [AXUIElement] else { return }

        for window in windows {
            let texts = collectStaticTexts(in: window, maxDepth: 6)
            let isBatteryWarning = texts.contains { text in
                let lower = text.lowercased()
                return lower.contains("low battery")
                    || lower.contains("your mac will sleep soon")
                    || lower.contains("pin yếu")
                    || lower.contains("reserve battery power")
            }
            if isBatteryWarning {
                _ = pressCloseButton(in: window, maxDepth: 6)
            }
        }
    }

    private nonisolated static func collectStaticTexts(in element: AXUIElement, maxDepth: Int) -> [String] {
        guard maxDepth > 0 else { return [] }
        var results: [String] = []
        var valueRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &valueRef) == .success,
           let str = valueRef as? String, !str.isEmpty { results.append(str) }
        var titleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &titleRef) == .success,
           let str = titleRef as? String, !str.isEmpty { results.append(str) }
        var childrenRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
           let children = childrenRef as? [AXUIElement] {
            for child in children {
                results.append(contentsOf: collectStaticTexts(in: child, maxDepth: maxDepth - 1))
            }
        }
        return results
    }

    private nonisolated static func pressCloseButton(in element: AXUIElement, maxDepth: Int) -> Bool {
        guard maxDepth > 0 else { return false }
        var actionsRef: CFArray?
        if AXUIElementCopyActionNames(element, &actionsRef) == .success,
           let actions = actionsRef as? [String],
           actions.contains(kAXPressAction as String) {
            var descRef: CFTypeRef?
            var titleRef: CFTypeRef?
            _ = AXUIElementCopyAttributeValue(element, kAXDescriptionAttribute as CFString, &descRef)
            _ = AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &titleRef)
            let label = ((descRef as? String) ?? (titleRef as? String) ?? "").lowercased()
            if label.contains("close") || label.contains("dismiss") || label.contains("đóng") {
                return AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
            }
        }
        var ref: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &ref) == .success,
           let children = ref as? [AXUIElement] {
            for child in children {
                if pressCloseButton(in: child, maxDepth: maxDepth - 1) { return true }
            }
        }
        return false
    }

    private nonisolated static func runPrivilegedPmsetLowPowerMode(_ value: Int) -> Bool {
        let prompt = L("Super Notch cần quyền quản trị để đổi Chế độ nguồn điện thấp.", "Super Notch needs administrator access to change Low Power Mode.")
        return HiDPIPrivileged.run(shell: "/usr/bin/pmset -a lowpowermode \(value)", prompt: prompt) == .success
    }

    private static let displayServicesHandle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    private static let displayServicesGetBrightnessFn: (@convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32)? = {
        guard let h = displayServicesHandle, let sym = dlsym(h, "DisplayServicesGetBrightness") else { return nil }
        return unsafeBitCast(sym, to: (@convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32).self)
    }()
    private static let displayServicesSetBrightnessFn: (@convention(c) (CGDirectDisplayID, Float) -> Int32)? = {
        guard let h = displayServicesHandle, let sym = dlsym(h, "DisplayServicesSetBrightness") else { return nil }
        return unsafeBitCast(sym, to: (@convention(c) (CGDirectDisplayID, Float) -> Int32).self)
    }()

    static func readMainDisplayBrightness(displayID: CGDirectDisplayID = CGMainDisplayID()) -> Float? {
        guard let fn = displayServicesGetBrightnessFn else { return nil }
        var brightness: Float = 0
        return fn(displayID, &brightness) == 0 ? brightness : nil
    }

    static func setMainDisplayBrightness(_ value: Float, displayID: CGDirectDisplayID = CGMainDisplayID()) {
        guard let fn = displayServicesSetBrightnessFn else { return }
        _ = fn(displayID, min(max(value, 0.05), 1.0))
    }
}

// MARK: - Optional Screen Edge Glow Overlay

struct ScreenBorderGlowView: View {
    let color: Color
    let intensity: ScreenEdgeGlowIntensity

    @State private var pulse = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(
                    color.opacity(pulse ? intensity.opacity : intensity.opacity * 0.4),
                    lineWidth: intensity.lineWidth
                )
                .blur(radius: intensity.lineWidth * 0.9)
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(
                    color.opacity(pulse ? intensity.opacity * 0.9 : intensity.opacity * 0.35),
                    lineWidth: max(2, intensity.lineWidth * 0.28)
                )
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.95).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }
}

@MainActor
final class BorderGlowController {
    static let shared = BorderGlowController()
    private var windows: [NSPanel] = []
    private var autoHideWork: DispatchWorkItem?

    func show(color: Color, intensity: ScreenEdgeGlowIntensity, persistent: Bool) {
        hide()
        for screen in NSScreen.screens {
            let panel = NSPanel(
                contentRect: screen.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            // Đặt ngay dưới cửa sổ Tai thỏ (mainMenu + 3) nhưng trên mọi app & thanh menu để Tai thỏ luôn đè lên viền sáng.
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            panel.sharingType = .none
            panel.contentView = NSHostingView(rootView: ScreenBorderGlowView(color: color, intensity: intensity))
            panel.orderFrontRegardless()
            windows.append(panel)
        }
        AppDelegate.shared?.controller.bringToFront()
        if !persistent {
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated { self?.hide() }
            }
            autoHideWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 5.0, execute: work)
        }
    }

    func hide() {
        autoHideWork?.cancel()
        autoHideWork = nil
        for w in windows {
            w.orderOut(nil)
        }
        windows.removeAll()
    }
}
