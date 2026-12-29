import AppKit
import CoreAudio
import Foundation
import SwiftUI

@MainActor
final class PowerManager: ObservableObject {
    static let shared = PowerManager()

    let settings: PowerSettings
    private let batteryService: IOKitBatteryService
    private let bluetoothService: BluetoothBatteryService
    private let energyService: ProcessEnergyConsumerService
    private let historyStore: JSONBatteryHistoryStore
    private let chargeLimitService: NativeChargeLimitService
    private let sleepService: IOKitSleepPreventionService
    private let systemService: MacSystemIntegrationService
    private let alertEngine: AlertEngine

    @Published private(set) var battery: BatteryInfo = .empty
    @Published private(set) var bluetoothDevices: [BluetoothDeviceBattery] = []
    @Published private(set) var energyReport = EnergyConsumersReport()
    @Published private(set) var historySamples: [BatteryHistorySample] = []

    @Published private(set) var chargeLimitStatus: ChargeLimitStatus = .unsupported
    @Published var chargeOverride: TemporaryChargeOverrideState? {
        didSet { persistChargeOverride() }
    }

    @Published private(set) var isLowPowerModeEnabled: Bool = false
    @Published private(set) var isUpdatingLowPowerMode: Bool = false

    @Published private(set) var isKeepAwakeActive: Bool = false
    @Published private(set) var keepAwakeEndsAt: Date?

    /// Callbacks bound to NotchModel / AppDelegate once UI is ready.
    var onPowerStateAlert: (@MainActor (_ pluggedIn: Bool, _ battery: BatteryInfo, _ config: PowerSourceAlertConfig) -> Void)?
    var onBatteryUpdated: (@MainActor (_ battery: BatteryInfo) -> Void)?
    var onAlertBanner: (@MainActor (_ alert: ActiveAlertPresentation) -> Void)?
    var onAlertDismissed: (@MainActor () -> Void)?
    var onBluetoothConnected: (@MainActor (_ device: BluetoothDeviceBattery) -> Void)?
    var onKeepAwakeChanged: (@MainActor (_ active: Bool, _ endsAt: Date?) -> Void)?
    var onMenuBarUpdate: (@MainActor () -> Void)?

    private var lastRecordedSampleAt: Date = .distantPast
    private var lastRecordedPercent: Int?
    private var lastRecordedCharging: Bool?
    private var lastRecordedPlugged: Bool?

    private var keepAwakeTimer: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var alertedLowBTDeviceIDs: Set<String> = []
    private var knownConnectedBTIDs: Set<String> = []
    private var initializedBTDevices = false
    private var lastDefaultAudioDevice: AudioDeviceID = 0
    private var audioListenerBlock: AudioObjectPropertyListenerBlock?
    private var started = false
    private var energyViewers = 0

    private let chargeOverrideDefaultsKey = "pm.chargeOverrideState"

    init(settings: PowerSettings? = nil) {
        self.settings = settings ?? .shared
        self.batteryService = IOKitBatteryService()
        self.bluetoothService = BluetoothBatteryService()
        self.energyService = ProcessEnergyConsumerService()
        self.historyStore = JSONBatteryHistoryStore()
        self.chargeLimitService = NativeChargeLimitService()
        self.sleepService = IOKitSleepPreventionService()
        self.systemService = MacSystemIntegrationService()
        self.alertEngine = AlertEngine()

        if let data = UserDefaults.standard.data(forKey: chargeOverrideDefaultsKey),
           let decoded = try? JSONDecoder().decode(TemporaryChargeOverrideState.self, from: data),
           decoded.isActive {
            self.chargeOverride = decoded
        }
    }

    func start() {
        guard !started else { return }
        started = true

        systemService.applyAppearance(settings.appearanceOption)
        historySamples = historyStore.loadSamples()
        isLowPowerModeEnabled = systemService.isLowPowerModeEnabled

        refreshChargeLimitStatus()

        batteryService.startMonitoring { [weak self] info in
            self?.handleBatteryUpdate(info)
        }

        bluetoothService.startMonitoring { [weak self] devices in
            self?.handleBluetoothUpdate(devices)
        }

        syncEnergyMonitoring()

        systemService.startLowPowerObserver { [weak self] enabled in
            self?.isLowPowerModeEnabled = enabled
        }

        if settings.dismissMacOSBatteryNotifications {
            systemService.startNotificationDismisser()
        }

        observeWorkspacePowerEvents()
        observeAudioOutputChanges()
    }

    func stop() {
        started = false
        batteryService.stopMonitoring()
        bluetoothService.stopMonitoring()
        energyService.stopRecording()
        systemService.stopLowPowerObserver()
        systemService.stopNotificationDismisser()
        SystemSoundPlayer.shared.stop()
        BorderGlowController.shared.hide()
        stopKeepAwake()
        if let block = audioListenerBlock {
            var addr = Self.defaultOutputDeviceAddress
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, DispatchQueue.main, block)
            audioListenerBlock = nil
        }
        for obs in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        workspaceObservers.removeAll()
    }

    // MARK: - Computed Properties

    /// Mức giới hạn macOS đang thực sự áp dụng; nil khi tắt giới hạn hoặc macOS đang hiệu chỉnh pin.
    var effectiveChargeLimit: Int? {
        guard chargeLimitStatus.isSupported, chargeLimitStatus.isEnabled, !chargeLimitStatus.isCalibrating else { return nil }
        return chargeLimitStatus.limitPercentage
    }

    /// Mức giới hạn người dùng đặt khi macOS đang tạm bỏ qua nó để hiệu chỉnh pin.
    var calibratingChargeLimit: Int? {
        guard chargeLimitStatus.isSupported, chargeLimitStatus.isEnabled, chargeLimitStatus.isCalibrating else { return nil }
        return chargeLimitStatus.limitPercentage
    }

    var currentChargingState: ChargingState {
        battery.resolvedChargingState(chargeLimit: effectiveChargeLimit, calibratingLimit: calibratingChargeLimit)
    }

    var isPausedAtChargeLimit: Bool {
        if case .pausedChargeLimit = currentChargingState { return true }
        return false
    }

    var canActivateTemporaryChargeOverride: Bool {
        chargeLimitStatus.isSupported
            && chargeLimitStatus.isEnabled
            && !chargeLimitStatus.isCalibrating
            && chargeOverride?.isActive != true
            && battery.isPluggedIn
            && !battery.isFullyCharged
            && battery.percentage < 100
    }

    var batteryStatusLabel: String {
        currentChargingState.title
    }

    var sortedBluetoothDevices: [BluetoothDeviceBattery] {
        bluetoothDevices.filter { dev in
            !settings.preference(for: dev.id).isHidden
        }
    }

    var visiblePopoverDevices: [BluetoothDeviceBattery] {
        bluetoothDevices.filter { dev in
            dev.isConnected && !settings.preference(for: dev.id).isHidden && dev.hasAnyBattery
        }
    }

    var pinnedMenuBarDevices: [BluetoothDeviceBattery] {
        settings.orderedPinnedDevices(from: bluetoothDevices).filter { $0.isConnected }
    }

    func keepAwakeFormattedRemaining(at date: Date = Date()) -> String {
        guard isKeepAwakeActive else { return "" }
        guard let endsAt = keepAwakeEndsAt else { return "∞" }
        return formatClock(max(0, endsAt.timeIntervalSince(date)))
    }

    var keepAwakeFormattedRemaining: String {
        keepAwakeFormattedRemaining(at: Date())
    }

    // MARK: - Appearance & System Dismisser

    func applyAppearance(_ option: AppAppearanceOption) {
        settings.appearanceOption = option
        systemService.applyAppearance(option)
    }

    func setNotificationDismisserEnabled(_ enabled: Bool) {
        settings.dismissMacOSBatteryNotifications = enabled
        if enabled {
            systemService.startNotificationDismisser()
        } else {
            systemService.stopNotificationDismisser()
        }
    }

    func setEnergyConsumersEnabled(_ enabled: Bool) {
        settings.showEnergyConsumers = enabled
        if !enabled { energyReport = EnergyConsumersReport() }
        syncEnergyMonitoring()
    }

    /// Danh sách app tiêu tốn năng lượng hiện / ẩn (popover Thanh Menu, thẻ Pin trên tai thỏ).
    /// Đang hiện thì làm mới mỗi 30 giây.
    func setEnergyConsumersVisible(_ visible: Bool) {
        energyViewers = max(0, energyViewers + (visible ? 1 : -1))
        syncEnergyMonitoring()
    }

    /// Chụp điện năng 10 phút/lần chỉ khi bật cài đặt và dịch vụ Pin đang chạy.
    private func syncEnergyMonitoring() {
        guard started && settings.showEnergyConsumers else {
            energyService.stopRecording()
            return
        }
        energyService.startRecording()
        if energyViewers > 0 {
            energyService.startViewing { [weak self] report in
                self?.energyReport = report
            }
        } else {
            energyService.stopViewing()
        }
    }

    // MARK: - Battery Handling & History

    func refreshBattery() {
        _ = batteryService.refreshNow()
    }

    private func handleBatteryUpdate(_ info: BatteryInfo) {
        refreshCalibrationState(info)
        battery = info
        appendHistoryIfNeeded(info)
        evaluateChargeOverrideEnd(info)
        evaluateAlerts(info)
        evaluateKeepAwakeLowBatteryGuard(info)
        onBatteryUpdated?(info)
        onMenuBarUpdate?()
    }

    private func appendHistoryIfNeeded(_ info: BatteryInfo) {
        guard info.hasBattery else { return }
        let now = Date()
        let timeDelta = now.timeIntervalSince(lastRecordedSampleAt)
        let changed = (lastRecordedPercent != info.percentage)
            || (lastRecordedCharging != info.isCharging)
            || (lastRecordedPlugged != info.isPluggedIn)

        if lastRecordedSampleAt == .distantPast || timeDelta >= 300 || (changed && timeDelta >= 15) {
            let sample = BatteryHistorySample(
                timestamp: now,
                percentage: info.percentage,
                isCharging: info.isCharging,
                isPluggedIn: info.isPluggedIn,
                powerWatts: info.wattageWatts,
                temperatureCelsius: info.temperatureCelsius
            )
            historySamples = historyStore.append(sample, existing: historySamples)
            lastRecordedSampleAt = now
            lastRecordedPercent = info.percentage
            lastRecordedCharging = info.isCharging
            lastRecordedPlugged = info.isPluggedIn
        }
    }

    func filteredHistory(timeframe: HistoryTimeframe) -> [BatteryHistorySample] {
        BatteryHistoryAnalytics.filter(samples: historySamples, timeframe: timeframe)
    }

    func dailyUsage(days: Int = 7) -> [DailyBatteryUsage] {
        BatteryHistoryAnalytics.dailyBreakdown(from: historySamples, days: days)
    }

    func clearHistory() {
        historySamples = historyStore.clear()
        lastRecordedSampleAt = .distantPast
    }

    // MARK: - Alerts

    private func evaluateAlerts(_ info: BatteryInfo) {
        let result = alertEngine.evaluate(
            battery: info,
            rules: settings.alertRules,
            alertsEnabled: settings.alertsEnabled
        )

        if let pluggedIn = result.pluggedStateChanged {
            let cfg = pluggedIn ? settings.pluggedInAlertConfig : settings.unpluggedAlertConfig
            if settings.alertsEnabled && cfg.isEnabled {
                SystemSoundPlayer.shared.play(cfg.sound)
                if cfg.showNotchAlert {
                    onPowerStateAlert?(pluggedIn, info, cfg)
                }
            }
        }

        if let rule = result.triggeredRule {
            triggerAlertRule(rule, percentage: info.percentage)
        }
    }

    func triggerAlertRule(_ rule: AlertRule, percentage: Int? = nil) {
        let pct = percentage ?? battery.percentage
        let symbol = rule.kind == .lowBattery ? "battery.25" : "battery.100.bolt"
        let msg = rule.kind == .lowBattery
            ? L("Pin Mac còn \(pct)%", "Mac battery at \(pct)%")
            : L("Pin Mac đã đạt \(pct)%", "Mac battery reached \(pct)%")

        let presentation = ActiveAlertPresentation(
            id: UUID(),
            title: rule.name,
            message: msg,
            percentage: pct,
            systemImage: symbol,
            accentHex: rule.colorPreset.hex,
            isPersistent: rule.isPersistent,
            showBorderGlow: rule.showScreenGlow
        )
        presentAlert(presentation, sound: rule.sound, showNotch: rule.showNotchAlert)
    }

    func testAlertRule(_ rule: AlertRule) {
        triggerAlertRule(rule, percentage: rule.threshold)
    }

    func previewSound(_ option: AlertSoundOption) {
        SystemSoundPlayer.shared.play(option)
    }

    private func presentAlert(_ presentation: ActiveAlertPresentation, sound: AlertSoundOption, showNotch: Bool) {
        // Chế độ Thuyết trình: im lặng toàn bộ cảnh báo & không bật viền sáng (tránh kẹt viền sáng không có nút tắt).
        if PresentationModeController.shared.isActive { return }

        SystemSoundPlayer.shared.play(sound)

        let bannerWillShow = showNotch && Prefs.notchNotificationsEnabled
        if presentation.showBorderGlow {
            BorderGlowController.shared.show(
                color: Color(hex: presentation.accentHex),
                intensity: settings.screenEdgeGlowIntensity,
                persistent: presentation.isPersistent && bannerWillShow
            )
        }

        if showNotch {
            onAlertBanner?(presentation)
        }
    }

    // MARK: - Bluetooth Devices

    func refreshBluetooth() {
        bluetoothService.refreshNow()
    }

    private func handleBluetoothUpdate(_ devices: [BluetoothDeviceBattery]) {
        bluetoothDevices = devices
        onMenuBarUpdate?()
        let currentConnectedIDs = Set(devices.filter(\.isConnected).map(\.id))

        if !initializedBTDevices {
            knownConnectedBTIDs.formUnion(currentConnectedIDs)
            if bluetoothService.hasCompletedInitialFullScan {
                initializedBTDevices = true
            }
        } else {
            let newlyConnected = devices.filter { $0.isConnected && !knownConnectedBTIDs.contains($0.id) }
            knownConnectedBTIDs = currentConnectedIDs

            if Prefs.showHeadphones, let audioOrAccessory = newlyConnected.first(where: { $0.category == .earbuds || $0.category == .headphones }) ?? newlyConnected.first {
                onBluetoothConnected?(audioOrAccessory)
            }
        }

        guard settings.alertsEnabled && settings.showBluetoothAlertNotifications else { return }

        for device in devices where device.isConnected {
            let pref = settings.preference(for: device.id)
            guard !pref.isHidden, pref.lowBatteryAlertEnabled, let pct = device.displayPercentage else {
                alertedLowBTDeviceIDs.remove(device.id)
                continue
            }
            let threshold = pref.lowBatteryThreshold ?? 20
            if pct <= threshold && !alertedLowBTDeviceIDs.contains(device.id) {
                alertedLowBTDeviceIDs.insert(device.id)
                let presentation = ActiveAlertPresentation(
                    id: UUID(),
                    title: L("\(device.name) pin yếu", "\(device.name) Low Battery"),
                    message: L("Còn \(pct)% — nên sạc sớm", "Remaining \(pct)% — charge soon"),
                    percentage: pct,
                    systemImage: device.resolvedSymbol,
                    accentHex: AlertColorPreset.orange.hex,
                    isPersistent: false,
                    showBorderGlow: false
                )
                presentAlert(presentation, sound: .softBell, showNotch: true)
            } else if pct >= threshold + 5 {
                alertedLowBTDeviceIDs.remove(device.id)
            }
        }
    }

    // MARK: - Charge Limit & Temporary Override

    func refreshChargeLimitStatus() {
        let status = chargeLimitService.fetchStatus()
        chargeLimitStatus = status
        if status.isSupported {
            settings.chargeLimitEnabled = status.isEnabled
            if status.isEnabled && status.limitPercentage < 100 {
                settings.chargeLimitPercentage = status.limitPercentage
            }
        }
        onMenuBarUpdate?()
    }

    /// macOS có thể bắt đầu/kết thúc hiệu chỉnh pin bất cứ lúc nào, nên hỏi lại khi đang cắm sạc.
    private func refreshCalibrationState(_ info: BatteryInfo) {
        guard info.hasBattery, info.isPluggedIn,
              chargeLimitStatus.isSupported, chargeLimitStatus.isEnabled else { return }
        let calibrating = chargeLimitService.fetchIsCalibrating()
        if calibrating != chargeLimitStatus.isCalibrating {
            chargeLimitStatus.isCalibrating = calibrating
        }
    }

    func setChargeLimitEnabled(_ enabled: Bool) {
        settings.chargeLimitEnabled = enabled
        chargeOverride = nil
        let target = settings.chargeLimitPercentage < 100 ? settings.chargeLimitPercentage : 80
        chargeLimitStatus = chargeLimitService.setEnabled(enabled, targetLimit: target)
        onMenuBarUpdate?()
        _ = batteryService.refreshNow()
    }

    func setChargeLimitPercentage(_ percentage: Int) {
        let snapped = ChargeLimitHelpers.snapToSupportedLimit(percentage, availableLimits: chargeLimitStatus.availableLimits)
        if snapped >= 100 {
            setChargeLimitEnabled(false)
            return
        }
        settings.chargeLimitPercentage = snapped
        settings.chargeLimitEnabled = true
        chargeOverride = nil
        chargeLimitStatus = chargeLimitService.setEnabled(true, targetLimit: snapped)
        onMenuBarUpdate?()
        _ = batteryService.refreshNow()
    }

    func activateTemporaryChargeOverride() {
        guard canActivateTemporaryChargeOverride else { return }
        let prevEnabled = chargeLimitStatus.isEnabled
        let prevPct = chargeLimitStatus.limitPercentage

        chargeOverride = TemporaryChargeOverrideState(
            isActive: true,
            previousLimitEnabled: prevEnabled,
            previousLimitPercentage: prevPct,
            startedAt: Date(),
            endCondition: settings.chargeLimitOverrideEndCondition
        )
        chargeLimitStatus = chargeLimitService.setEnabled(false, targetLimit: 100)
        onMenuBarUpdate?()
        _ = batteryService.refreshNow()
    }

    func cancelTemporaryChargeOverride() {
        guard let existing = chargeOverride else { return }
        chargeOverride = nil
        if existing.previousLimitEnabled {
            settings.chargeLimitEnabled = true
            settings.chargeLimitPercentage = existing.previousLimitPercentage
            chargeLimitStatus = chargeLimitService.setEnabled(true, targetLimit: existing.previousLimitPercentage)
        } else {
            refreshChargeLimitStatus()
        }
        onMenuBarUpdate?()
        _ = batteryService.refreshNow()
    }

    private func evaluateChargeOverrideEnd(_ info: BatteryInfo) {
        guard let existing = chargeOverride, existing.isActive else { return }
        switch existing.endCondition {
        case .onUnplug:
            if !info.isPluggedIn {
                cancelTemporaryChargeOverride()
            }
        case .onFirstFullCharge:
            if info.isFullyCharged || info.percentage >= 100 {
                cancelTemporaryChargeOverride()
            }
        }
    }

    private func persistChargeOverride() {
        if let chargeOverride {
            if let data = try? JSONEncoder().encode(chargeOverride) {
                UserDefaults.standard.set(data, forKey: chargeOverrideDefaultsKey)
            }
        } else {
            UserDefaults.standard.removeObject(forKey: chargeOverrideDefaultsKey)
        }
    }

    // MARK: - Low Power Mode

    func setLowPowerMode(_ enabled: Bool) {
        guard !isUpdatingLowPowerMode else { return }
        isUpdatingLowPowerMode = true
        let restore = settings.restoreBrightnessOnLowPowerDisable

        Task { @MainActor [weak self] in
            guard let self else { return }
            let ok = await self.systemService.setLowPowerMode(enabled, restoreBrightness: restore)
            self.isLowPowerModeEnabled = ok ? enabled : self.systemService.isLowPowerModeEnabled
            self.isUpdatingLowPowerMode = false
        }
    }

    // MARK: - Keep Awake

    func startKeepAwake(duration: KeepAwakeDuration? = nil) {
        let target = duration ?? settings.keepAwakeDuration
        settings.keepAwakeDuration = target

        let ok = sleepService.activate(
            allowScreenSaver: settings.keepAwakeAllowScreenSaver,
            reason: "Super Notch Keep Awake"
        )
        guard ok else { return }

        let now = Date()
        isKeepAwakeActive = true
        if let secs = target.totalSeconds {
            keepAwakeEndsAt = now.addingTimeInterval(secs)
        } else {
            keepAwakeEndsAt = nil
        }

        startKeepAwakeTimer()
        onKeepAwakeChanged?(true, keepAwakeEndsAt)
        onMenuBarUpdate?()
    }

    func stopKeepAwake() {
        keepAwakeTimer?.invalidate()
        keepAwakeTimer = nil
        sleepService.deactivate()
        if isKeepAwakeActive {
            isKeepAwakeActive = false
            keepAwakeEndsAt = nil
            onKeepAwakeChanged?(false, nil)
            onMenuBarUpdate?()
        }
    }

    func toggleKeepAwake() {
        if isKeepAwakeActive {
            stopKeepAwake()
        } else {
            startKeepAwake()
        }
    }

    func restartKeepAwakeAssertionIfActive() {
        guard isKeepAwakeActive else { return }
        _ = sleepService.activate(
            allowScreenSaver: settings.keepAwakeAllowScreenSaver,
            reason: "Super Notch Keep Awake"
        )
    }

    private func startKeepAwakeTimer() {
        keepAwakeTimer?.invalidate()
        keepAwakeTimer = nil
        guard let endsAt = keepAwakeEndsAt else { return }
        let remaining = max(0.1, endsAt.timeIntervalSinceNow)
        keepAwakeTimer = Timer.scheduledTimer(withTimeInterval: remaining, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.stopKeepAwake()
            }
        }
    }

    private func evaluateKeepAwakeLowBatteryGuard(_ info: BatteryInfo) {
        guard isKeepAwakeActive, settings.keepAwakeStopOnLowBattery else { return }
        if info.hasBattery && !info.isPluggedIn && info.percentage <= 10 {
            stopKeepAwake()
        }
    }

    private func observeWorkspacePowerEvents() {
        let nc = NSWorkspace.shared.notificationCenter
        let sleepObs = nc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.settings.keepAwakeStopOnSleepOrShutdown else { return }
                self.stopKeepAwake()
            }
        }
        let offObs = nc.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.settings.keepAwakeStopOnSleepOrShutdown else { return }
                self.stopKeepAwake()
            }
        }
        workspaceObservers.append(contentsOf: [sleepObs, offObs])
    }

    private static var defaultOutputDeviceAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    private func observeAudioOutputChanges() {
        var dev: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = Self.defaultOutputDeviceAddress
        if AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev) == noErr {
            lastDefaultAudioDevice = dev
        }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated {
                self?.handleDefaultAudioDeviceChanged()
            }
        }
        audioListenerBlock = block
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, DispatchQueue.main, block)
    }

    private func handleDefaultAudioDeviceChanged() {
        var dev: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = Self.defaultOutputDeviceAddress
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev) == noErr,
              dev != lastDefaultAudioDevice else { return }
        lastDefaultAudioDevice = dev

        var transport: UInt32 = 0
        var tSize = UInt32(MemoryLayout<UInt32>.size)
        var tAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(dev, &tAddr, 0, nil, &tSize, &transport) == noErr,
              transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE else { return }

        bluetoothService.refreshNow()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            MainActor.assumeIsolated { self?.bluetoothService.refreshNow() }
        }
    }

    // MARK: - Top Energy Apps

    func refreshEnergyConsumers() {
        energyService.refreshNow { [weak self] report in
            self?.energyReport = report
        }
    }
}
