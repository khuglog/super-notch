import AppKit
import Combine
import SwiftUI

// MARK: - Menu Bar Controller (Powerman Battery Indicator & Popover)

@MainActor
final class PowerMenuBarController: NSObject, NSPopoverDelegate {
    private struct PinnedDeviceSignature: Equatable {
        let id: String
        let formattedPercentage: String
        let resolvedSymbol: String
    }

    private struct RenderSignature: Equatable {
        let percentage: Int
        let isCharging: Bool
        let isPluggedIn: Bool
        let isFullyCharged: Bool
        let adapterWatts: Int?
        let timeRemainingMinutes: Int?
        let pinnedDevices: [PinnedDeviceSignature]
        let style: MenuBarIconStyle
        let displayMode: MenuBarDisplayMode
        let colorMode: MenuBarColorMode
        let size: MenuBarSize
        let statusColorsEnabled: Bool
        let isKeepAwakeActive: Bool
        let isDarkMenuBar: Bool
        let useTemplate: Bool
        let scale: CGFloat
    }

    private nonisolated static let statusAutosaveName = "SuperNotch.PowerBattery"

    private let power: PowerManager
    private let settings: PowerSettings
    private var statusItem: NSStatusItem?
    private let popover: NSPopover
    private var eventMonitor: Any?
    private var appearanceObservation: NSKeyValueObservation?
    private var themeObserver: NSObjectProtocol?
    private var spaceObserver: NSObjectProtocol?
    private var cancellables: Set<AnyCancellable> = []
    private var lastRenderSignature: RenderSignature?

    init(power: PowerManager? = nil, settings: PowerSettings? = nil) {
        self.power = power ?? .shared
        self.settings = settings ?? .shared
        self.popover = NSPopover()
        super.init()

        setupPopover()
        observeSystemAndState()
        syncStatusItemVisibility()
    }

    func tearDown() {
        removeEventMonitor()
        cancellables.removeAll()
        if let themeObserver {
            DistributedNotificationCenter.default().removeObserver(themeObserver)
            self.themeObserver = nil
        }
        if let spaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver)
            self.spaceObserver = nil
        }
        // Thoát app: không gỡ biểu tượng để macOS giữ vị trí người dùng đã kéo.
        teardownStatusItem(removeItem: false)
    }

    private func setupPopover() {
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        let root = PowerMenuBarPopoverView(onDismiss: { [weak self] in
            self?.closePopover(nil)
        })
        let hosting = NSHostingController(rootView: root)
        hosting.sizingOptions = .preferredContentSize
        popover.contentViewController = hosting
    }

    private func ensureStatusItem() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = Self.statusAutosaveName
        statusItem = item
        if let button = item.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            appearanceObservation = button.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    self?.updateStatusItemIcon()
                }
            }
        }
        lastRenderSignature = nil
        updateStatusItemIcon()
    }

    private func teardownStatusItem(removeItem: Bool = true) {
        closePopover(nil)
        appearanceObservation?.invalidate()
        appearanceObservation = nil
        if removeItem, let item = statusItem {
            StatusItemPositionKeeper.remove(item, autosaveName: Self.statusAutosaveName)
            statusItem = nil
        }
        lastRenderSignature = nil
    }

    func syncStatusItemVisibility() {
        if settings.showMenuBarBattery {
            ensureStatusItem()
            updateStatusItemIcon()
        } else {
            teardownStatusItem()
        }
    }

    private func observeSystemAndState() {
        power.onMenuBarUpdate = { [weak self] in
            self?.updateStatusItemIcon()
        }

        settings.$showMenuBarBattery
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.syncStatusItemVisibility()
            }
            .store(in: &cancellables)

        Publishers.Merge(
            power.objectWillChange.map { _ in () },
            settings.objectWillChange.map { _ in () }
        )
        .debounce(for: .milliseconds(40), scheduler: DispatchQueue.main)
        .sink { [weak self] _ in
            self?.updateStatusItemIcon()
        }
        .store(in: &cancellables)

        themeObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateStatusItemIcon()
            }
        }

        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 150_000_000)
                self?.updateStatusItemIcon()
            }
        }
    }

    @objc private func togglePopover(_ sender: Any?) {
        if popover.isShown {
            closePopover(sender)
        } else {
            showPopover()
        }
    }

    private func showPopover() {
        guard let button = statusItem?.button else { return }
        power.refreshBattery()
        power.refreshChargeLimitStatus()
        power.refreshBluetooth()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate()

        removeEventMonitor()
        eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                self?.closePopover(nil)
            }
        }
    }

    private func closePopover(_ sender: Any?) {
        if popover.isShown {
            popover.performClose(sender)
        }
        removeEventMonitor()
    }

    private func removeEventMonitor() {
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
    }

    func popoverDidClose(_ notification: Notification) {
        removeEventMonitor()
    }

    func updateStatusItemIcon() {
        guard settings.showMenuBarBattery, let button = statusItem?.button else { return }

        let isDarkMenuBar = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let useTemplate = (settings.menuBarColorMode == .monochrome)
        let effectiveDark: Bool
        switch settings.menuBarColorMode {
        case .white: effectiveDark = true
        case .black: effectiveDark = false
        case .auto, .monochrome: effectiveDark = isDarkMenuBar
        }

        let battery = power.battery
        let pinned = power.pinnedMenuBarDevices
        let backingScale = button.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0

        let signature = RenderSignature(
            percentage: battery.percentage,
            isCharging: battery.isCharging,
            isPluggedIn: battery.isPluggedIn,
            isFullyCharged: battery.isFullyCharged,
            adapterWatts: battery.adapterWatts,
            timeRemainingMinutes: battery.timeRemainingMinutes,
            pinnedDevices: pinned.map {
                PinnedDeviceSignature(
                    id: $0.id,
                    formattedPercentage: $0.formattedPercentage,
                    resolvedSymbol: $0.resolvedSymbol
                )
            },
            style: settings.menuBarIconStyle,
            displayMode: settings.menuBarDisplayMode,
            colorMode: settings.menuBarColorMode,
            size: settings.menuBarSize,
            statusColorsEnabled: settings.statusColorsEnabled,
            isKeepAwakeActive: power.isKeepAwakeActive,
            isDarkMenuBar: effectiveDark,
            useTemplate: useTemplate,
            scale: backingScale
        )
        guard signature != lastRenderSignature else { return }
        lastRenderSignature = signature

        let iconView = PowerMenuBarIconView(
            battery: battery,
            pinnedDevices: pinned,
            style: settings.menuBarIconStyle,
            displayMode: settings.menuBarDisplayMode,
            colorMode: settings.menuBarColorMode,
            size: settings.menuBarSize,
            statusColorsEnabled: settings.statusColorsEnabled,
            isKeepAwakeActive: power.isKeepAwakeActive,
            isDarkMenuBar: effectiveDark,
            isTemplateMode: useTemplate
        )
        .fixedSize()
        .environment(\.colorScheme, effectiveDark ? .dark : .light)

        let renderer = ImageRenderer(content: iconView)
        renderer.scale = backingScale

        if let nsImage = renderer.nsImage {
            nsImage.isTemplate = useTemplate
            button.image = nsImage
            button.title = ""
        } else {
            button.title = "\(battery.percentage)%"
        }
    }
}

// MARK: - Menu Bar Battery Icon View

struct PowerMenuBarIconView: View {
    let battery: BatteryInfo
    var pinnedDevices: [BluetoothDeviceBattery] = []
    let style: MenuBarIconStyle
    let displayMode: MenuBarDisplayMode
    let colorMode: MenuBarColorMode
    let size: MenuBarSize
    let statusColorsEnabled: Bool
    var isKeepAwakeActive: Bool = false
    var isDarkMenuBar: Bool = false
    var isTemplateMode: Bool = false

    private var isChargingOrConnected: Bool {
        battery.isCharging || battery.isPluggedIn
    }

    private var scaleFactor: CGFloat {
        size == .large ? 1.18 : 1.0
    }

    private var baseForeground: Color {
        switch colorMode {
        case .monochrome:
            return isTemplateMode ? .black : (isDarkMenuBar ? .white : .black)
        case .white:
            return .white
        case .black:
            return .black
        case .auto:
            return isDarkMenuBar ? .white : .black
        }
    }

    private var isStatusColored: Bool {
        guard colorMode != .monochrome, !isTemplateMode else { return false }
        if statusColorsEnabled {
            return isChargingOrConnected || battery.isFullyCharged || battery.percentage <= 20
        }
        return battery.percentage <= 10
    }

    private var fillColor: Color {
        if colorMode == .monochrome || isTemplateMode {
            return baseForeground
        }
        if statusColorsEnabled {
            if isChargingOrConnected || battery.isFullyCharged { return .green }
            if battery.percentage <= 10 { return .red }
            if battery.percentage <= 20 { return .orange }
        } else if battery.percentage <= 10 {
            return .red
        }
        return baseForeground
    }

    private var keepAwakeIconColor: Color {
        if colorMode == .monochrome || isTemplateMode { return baseForeground }
        return statusColorsEnabled ? .orange : baseForeground
    }

    private var timeRemainingText: String {
        battery.formattedTimeRemaining ?? (battery.isFullyCharged ? L("Đầy", "Full") : "--")
    }

    var body: some View {
        HStack(spacing: 6 * scaleFactor) {
            if !pinnedDevices.isEmpty {
                HStack(spacing: 6 * scaleFactor) {
                    ForEach(pinnedDevices) { device in
                        HStack(spacing: 2.5 * scaleFactor) {
                            Image(systemName: device.resolvedSymbol)
                                .font(.system(size: 10.5 * scaleFactor, weight: .semibold))
                                .foregroundStyle(baseForeground.opacity(0.9))
                            NumericReadout(text: device.formattedPercentage, template: NumericReadout.digitTemplate(device.formattedPercentage))
                                .font(.system(size: 11 * scaleFactor, weight: .semibold, design: .rounded))
                                .foregroundStyle(baseForeground)
                        }
                    }
                }
            }

            if isKeepAwakeActive {
                Image(systemName: "cup.and.saucer.fill")
                    .font(.system(size: 11 * scaleFactor, weight: .semibold))
                    .foregroundStyle(keepAwakeIconColor)
            }

            HStack(spacing: 4 * scaleFactor) {
                if displayMode != .percentage {
                    iconGraphic
                }

                if displayMode == .percentage || (displayMode == .iconAndPercentage && style == .boltLogo) {
                    // Giữ chỗ theo số chữ số để thanh menu không xô các icon khác mỗi lần % / phút đổi.
                    NumericReadout(text: "\(battery.percentage)%", template: NumericReadout.digitTemplate("\(battery.percentage)%"))
                        .font(.system(size: 11.5 * scaleFactor, weight: .semibold, design: .rounded))
                        .foregroundStyle(baseForeground)
                } else if displayMode == .timeRemaining {
                    NumericReadout(text: timeRemainingText, template: NumericReadout.digitTemplate(timeRemainingText))
                        .font(.system(size: 11.5 * scaleFactor, weight: .medium, design: .rounded))
                        .foregroundStyle(baseForeground)
                }
            }
        }
        .padding(.horizontal, 3)
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var iconGraphic: some View {
        let digitsInside = (displayMode == .iconAndPercentage)
        switch style {
        case .batteryIndicator:
            batteryShellIndicator(showDigitsInside: digitsInside, showTerminalNub: true)
        case .minimal:
            batteryShellIndicator(showDigitsInside: digitsInside, showTerminalNub: false)
        case .boltLogo:
            Image(systemName: isChargingOrConnected ? "bolt.shield.fill" : "bolt.circle.fill")
                .font(.system(size: 13.5 * scaleFactor, weight: .semibold))
                .foregroundStyle(fillColor)
        }
    }

    private func batteryShellIndicator(showDigitsInside: Bool, showTerminalNub: Bool) -> some View {
        let pillWidth = (showDigitsInside ? 27.0 : 24.0) * scaleFactor
        let pillHeight = 13.5 * scaleFactor
        let corner = (showTerminalNub ? 3.5 : 4.2) * scaleFactor
        let progressWidth = max(showDigitsInside ? 0 : 2, pillWidth * CGFloat(battery.percentage) / 100.0)
        let fontSize = (battery.percentage >= 100 ? 8.2 : 9.2) * scaleFactor

        return HStack(spacing: 2 * scaleFactor) {
            HStack(spacing: 1.5 * scaleFactor) {
                ZStack {
                    if isStatusColored {
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: corner, style: .continuous)
                                .fill(Color.black.opacity(isDarkMenuBar ? 0.45 : 0.62))
                                .frame(width: pillWidth, height: pillHeight)
                            RoundedRectangle(cornerRadius: max(corner - 0.5, 2), style: .continuous)
                                .fill(fillColor)
                                .frame(width: progressWidth, height: pillHeight)
                        }
                        .frame(width: pillWidth, height: pillHeight)
                        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: corner, style: .continuous)
                                .strokeBorder(baseForeground.opacity(showTerminalNub ? 0.55 : 0.42), lineWidth: 1.0)
                        )

                        if showDigitsInside {
                            innerPercentLabel(fontSize: fontSize)
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.45), radius: 0.6, x: 0, y: 0.5)
                        } else if isChargingOrConnected {
                            centeredBoltIcon
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.45), radius: 0.6, x: 0, y: 0.5)
                        }
                    } else if isTemplateMode {
                        ZStack {
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: corner, style: .continuous)
                                    .fill(baseForeground.opacity(0.28))
                                    .frame(width: pillWidth, height: pillHeight)
                                RoundedRectangle(cornerRadius: max(corner - 0.5, 2), style: .continuous)
                                    .fill(baseForeground)
                                    .frame(width: progressWidth, height: pillHeight)
                            }
                            .frame(width: pillWidth, height: pillHeight)
                            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: corner, style: .continuous)
                                    .strokeBorder(baseForeground.opacity(0.75), lineWidth: 1.0)
                            )

                            if showDigitsInside {
                                innerPercentLabel(fontSize: fontSize)
                                    .foregroundStyle(.black)
                                    .blendMode(.destinationOut)
                            } else if isChargingOrConnected {
                                centeredBoltIcon
                                    .foregroundStyle(.black)
                                    .blendMode(.destinationOut)
                            }
                        }
                        .compositingGroup()
                    } else {
                        let inverseForeground: Color = (colorMode == .white || (colorMode != .black && isDarkMenuBar)) ? .black : .white
                        ZStack {
                            RoundedRectangle(cornerRadius: corner, style: .continuous)
                                .fill(baseForeground.opacity(0.18))
                                .frame(width: pillWidth, height: pillHeight)

                            if showDigitsInside {
                                innerPercentLabel(fontSize: fontSize)
                                    .foregroundStyle(baseForeground)
                            } else if isChargingOrConnected {
                                centeredBoltIcon
                                    .foregroundStyle(baseForeground)
                            }

                            ZStack {
                                RoundedRectangle(cornerRadius: corner, style: .continuous)
                                    .fill(baseForeground)
                                    .frame(width: pillWidth, height: pillHeight)

                                if showDigitsInside {
                                    innerPercentLabel(fontSize: fontSize)
                                        .foregroundStyle(inverseForeground)
                                } else if isChargingOrConnected {
                                    centeredBoltIcon
                                        .foregroundStyle(inverseForeground)
                                }
                            }
                            .frame(width: pillWidth, height: pillHeight)
                            .mask(alignment: .leading) {
                                Rectangle().frame(width: progressWidth, height: pillHeight)
                            }
                        }
                        .frame(width: pillWidth, height: pillHeight)
                        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: corner, style: .continuous)
                                .strokeBorder(baseForeground.opacity(showTerminalNub ? 0.8 : 0.65), lineWidth: 1.0)
                        )
                    }
                }

                if showTerminalNub {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(baseForeground.opacity(0.6))
                        .frame(width: 1.8 * scaleFactor, height: 4.5 * scaleFactor)
                }
            }

            if showDigitsInside && isChargingOrConnected {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 8.5 * scaleFactor, weight: .bold))
                    .foregroundStyle(isStatusColored ? fillColor : baseForeground)
            }
        }
    }

    private func innerPercentLabel(fontSize: CGFloat) -> some View {
        Text("\(battery.percentage)")
            .font(.system(size: fontSize, weight: .bold, design: .rounded))
            .monospacedDigit()
            .minimumScaleFactor(0.85)
            .lineLimit(1)
    }

    private var centeredBoltIcon: some View {
        Image(systemName: "bolt.fill")
            .font(.system(size: 7.5 * scaleFactor, weight: .bold))
    }
}

// MARK: - Menu Bar Popover View

struct PowerMenuBarPopoverView: View {
    var onDismiss: (() -> Void)? = nil

    @ObservedObject private var power = PowerManager.shared
    @ObservedObject private var settings = PowerSettings.shared
    @ObservedObject private var features = FeatureCenter.shared
    @ObservedObject private var presentation = PresentationModeController.shared

    @State private var isBatteryInfoExpanded = false
    @State private var isEnergyAppsExpanded = false
    @State private var isDevicesExpanded = true
    @State private var sliderIndex: Double = 3
    @State private var isDraggingSlider = false

    private let awakePresets: [Int] = [15, 30, 45, 60, 90, 120, 180, 240, 360, 480, 720, 0]

    private var battery: BatteryInfo { power.battery }

    private var accentStatusColor: Color {
        NotchPalette.batteryColor(
            percent: battery.percentage,
            charging: battery.isCharging || battery.isPluggedIn || battery.isFullyCharged,
            pausedLimit: power.isPausedAtChargeLimit,
            onNotch: false
        )
    }

    private var statusIconName: String {
        if power.isPausedAtChargeLimit { return "pause.circle.fill" }
        if power.calibratingChargeLimit != nil && battery.isPluggedIn { return "gauge.with.dots.needle.67percent" }
        if battery.isCharging || battery.isPluggedIn { return "bolt.fill" }
        return "battery.100"
    }

    var body: some View {
        VStack(spacing: 10) {
            batteryHeaderCard
            expandableBatteryInfoCard
            if settings.showEnergyConsumers {
                expandableEnergyAppsCard
            }
            connectedDevicesCard
            // Giữ thức thuộc khối Tập trung: khối tắt thì ẩn thẻ (Chế độ Thuyết trình vẫn tự giữ thức).
            if features.enabled.contains(.timer) {
                keepAwakeCard
            }
            actionMenuCard
        }
        .padding(12)
        .frame(width: 328)
        .background(.regularMaterial)
        .onAppear {
            sliderIndex = Double(awakePresets.firstIndex(of: settings.keepAwakeDurationMinutes) ?? 3)
        }
        .onChange(of: settings.keepAwakeDurationMinutes) { _, mins in
            if !isDraggingSlider {
                sliderIndex = Double(awakePresets.firstIndex(of: mins) ?? 3)
            }
        }
    }

    private var batteryHeaderCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text("\(battery.percentage)")
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .foregroundStyle(accentStatusColor)
                        .monospacedDigit()
                    Text("%")
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                        .foregroundStyle(accentStatusColor.opacity(0.8))
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text(battery.isCharging ? L("THỜI GIAN ĐẦY", "TIME TO FULL") : L("THỜI GIAN CÒN", "TIME LEFT"))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(battery.formattedTimeRemaining ?? (battery.isFullyCharged ? L("Đầy", "Full") : "--"))
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                }
            }

            HStack(spacing: 6) {
                Image(systemName: statusIconName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accentStatusColor)
                Text(power.batteryStatusLabel)
                    .font(.system(size: 13, weight: .medium))
            }

            SegmentedBatteryProgressBar(percentage: battery.percentage, tint: accentStatusColor)

            if let limit = power.calibratingChargeLimit, battery.isPluggedIn {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "info.circle.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    Text(L("macOS đang sạc đầy để hiệu chỉnh pin. Giới hạn \(limit)% sẽ tự bật lại sau đó.",
                           "macOS is charging to full to calibrate the battery. The \(limit)% limit resumes afterward."))
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.06)))
            }

            if power.canActivateTemporaryChargeOverride {
                Button {
                    power.activateTemporaryChargeOverride()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "bolt.badge.checkmark").font(.system(size: 11.5, weight: .semibold))
                        Text(L("Vượt giới hạn sạc lần này", "Override Charge Limit Once"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .fixedSize(horizontal: false, vertical: true)
                            .layoutPriority(1)
                        Spacer(minLength: 4)
                        Text("\(power.chargeLimitStatus.limitPercentage)% → 100%")
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .foregroundStyle(.green)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(WindowRowButtonStyle(cornerRadius: 7))
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.green.opacity(0.12)))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            } else if let ov = power.chargeOverride, ov.isActive {
                HStack(spacing: 6) {
                    Image(systemName: "bolt.circle.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(.orange)
                    Text(L("Đang tạm vượt giới hạn \(ov.previousLimitPercentage)%", "Temporarily overriding \(ov.previousLimitPercentage)% limit"))
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button(L("Khôi phục", "Restore")) {
                        power.cancelTemporaryChargeOverride()
                    }
                    .glassButton()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.orange.opacity(0.12)))
            }

            if power.chargeLimitStatus.isSupported && power.calibratingChargeLimit == nil && !(power.chargeOverride?.isActive == true) {
                HStack(spacing: 6) {
                    Image(systemName: "bolt.shield.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(power.chargeLimitStatus.isEnabled ? .orange : .secondary)
                    Text(L("Giới hạn sạc", "Charge Limit"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    HStack(spacing: 4) {
                        Button(L("Tắt", "Off")) {
                            power.setChargeLimitEnabled(false)
                        }
                        .buttonStyle(WindowChipStyle(selected: !power.chargeLimitStatus.isEnabled, compact: true))
                        ForEach(power.chargeLimitStatus.availableLimits.filter { $0 < 100 }.prefix(3), id: \.self) { pct in
                            Button("\(pct)%") {
                                power.setChargeLimitPercentage(pct)
                            }
                            .buttonStyle(WindowChipStyle(selected: power.chargeLimitStatus.isEnabled && power.chargeLimitStatus.limitPercentage == pct, tint: .orange, compact: true))
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(12)
        .background(cardBackground)
    }

    private var expandableBatteryInfoCard: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) { isBatteryInfoExpanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill").foregroundStyle(.secondary)
                    Text(L("Thông tin Pin", "Battery Information")).font(.system(size: 13, weight: .medium))
                    Spacer()
                    Image(systemName: isBatteryInfoExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(WindowRowButtonStyle(cornerRadius: 0))

            if isBatteryInfoExpanded {
                Divider().padding(.horizontal, 12)
                VStack(spacing: 6) {
                    let healthPct = battery.healthPercentage.map { String(format: "%.0f%%", $0) } ?? "--"
                    infoRow(L("Sức khỏe", "Health"), value: "\(healthPct) (\(battery.healthStatus.title))")
                    infoRow(L("Dung lượng", "Capacity"), value: "\(battery.maxCapacityMah) / \(battery.designCapacityMah) mAh")
                    let rated = battery.ratedCycleCount.map { "/ \($0)" } ?? ""
                    infoRow(L("Chu kỳ sạc", "Cycle Count"), value: "\(battery.cycleCount) \(rated)")
                    infoRow(L("Nhiệt độ", "Temperature"), value: "\(battery.temperatureText(useFahrenheit: settings.useFahrenheit)) (\(battery.temperatureStatus.title))")
                    infoRow(L("Công suất", "Power Draw"), value: battery.systemPowerWattsText)
                    if let aw = battery.adapterWatts {
                        infoRow(L("Bộ sạc", "Adapter"), value: "\(aw) W")
                    }
                }
                .padding(12)
            }
        }
        .background(cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var expandableEnergyAppsCard: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    isEnergyAppsExpanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "bolt.circle").foregroundStyle(.secondary)
                    Text(L("App tiêu tốn năng lượng", "Apps Using Significant Energy")).font(.system(size: 13, weight: .medium))
                    Spacer()
                    Image(systemName: isEnergyAppsExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(WindowRowButtonStyle(cornerRadius: 0))

            if isEnergyAppsExpanded {
                Divider().padding(.horizontal, 12)
                if power.energyReport.apps.isEmpty {
                    Text(power.energyReport.emptyText)
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                } else {
                    VStack(spacing: 8) {
                        ForEach(power.energyReport.apps) { app in
                            HStack(spacing: 8) {
                                if let nsIcon = NSRunningApplication(processIdentifier: app.pid)?.icon {
                                    Image(nsImage: nsIcon).resizable().frame(width: 16, height: 16)
                                } else {
                                    Image(systemName: "app.fill").font(.system(size: 13)).foregroundStyle(.secondary).frame(width: 16, height: 16)
                                }
                                Text(app.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                                Spacer()
                                Text(app.wattsText)
                                    .font(.caption.weight(.semibold)).monospacedDigit()
                                    .foregroundStyle(app.averageWatts >= 5 ? .red : (app.averageWatts >= 1.5 ? .orange : .secondary))
                            }
                        }
                        Text(power.energyReport.caption)
                            .font(.caption2).monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(12)
                }
            }
        }
        .background(cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        // Làm mới mỗi 30 giây chỉ khi danh sách đang mở và popover đang hiện.
        .onAppear { if isEnergyAppsExpanded { power.setEnergyConsumersVisible(true) } }
        .onDisappear { if isEnergyAppsExpanded { power.setEnergyConsumersVisible(false) } }
        .onChange(of: isEnergyAppsExpanded) { _, expanded in power.setEnergyConsumersVisible(expanded) }
    }

    private var connectedDevicesCard: some View {
        let devices = power.visiblePopoverDevices
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { isDevicesExpanded.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "airpodspro").foregroundStyle(.secondary)
                        Text(L("Thiết bị đã kết nối", "Connected Devices")).font(.system(size: 13, weight: .medium))
                        Spacer()
                        Image(systemName: isDevicesExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    }
                    .padding(.leading, 12)
                    .padding(.trailing, 6)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(WindowRowButtonStyle(cornerRadius: 0))
                .help(isDevicesExpanded ? L("Thu gọn danh sách thiết bị", "Collapse devices") : L("Mở rộng danh sách thiết bị", "Expand devices"))

                Button { power.refreshBluetooth() } label: {
                    Image(systemName: "arrow.clockwise").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .buttonStyle(WindowIconButtonStyle(size: 22))
                .help(L("Làm mới thiết bị Bluetooth", "Refresh Bluetooth devices"))
                .padding(.trailing, 8)
            }

            if isDevicesExpanded {
                Divider().padding(.horizontal, 12)
                if !settings.showBluetoothInPopover {
                    HStack {
                        Text(L("Đã ẩn thiết bị trong Cài đặt.", "Bluetooth devices hidden in Settings."))
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button(L("Bật", "Enable")) {
                            settings.showBluetoothInPopover = true
                            power.refreshBluetooth()
                        }
                        .glassButton()
                    }
                    .padding(12)
                } else if devices.isEmpty {
                    HStack {
                        Text(L("Chưa phát hiện thiết bị Bluetooth có pin.", "No connected Bluetooth battery devices detected."))
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button(L("Quản lý", "Manage")) {
                            onDismiss?()
                            AppDelegate.shared?.showSettings(section: .devices)
                        }
                        .glassButton()
                    }
                    .padding(12)
                } else {
                    VStack(spacing: 10) {
                        ForEach(devices) { device in deviceRow(device) }
                    }
                    .padding(12)
                }
            }
        }
        .background(cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func deviceRow(_ device: BluetoothDeviceBattery) -> some View {
        let pct = device.displayPercentage ?? 0
        let barColor: Color = pct <= 15 ? .red : (pct <= 25 ? .orange : .primary)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Image(systemName: device.resolvedSymbol).font(.system(size: 13)).foregroundStyle(.secondary).frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(device.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                    if let sub = device.subBatterySummary {
                        Text(sub).font(.system(size: 10)).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Text(device.formattedPercentage)
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(pct <= 15 ? .red : .primary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.1))
                    Capsule().fill(barColor.opacity(0.85)).frame(width: max(4, geo.size.width * CGFloat(pct) / 100.0))
                }
            }
            .frame(height: 4)
        }
    }

    private var selectedDuration: KeepAwakeDuration {
        let idx = max(0, min(awakePresets.count - 1, Int(sliderIndex.rounded())))
        let m = awakePresets[idx]
        return m == 0 ? .indefinite : .minutes(m)
    }

    private var keepAwakeCard: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: power.isKeepAwakeActive ? "cup.and.saucer.fill" : "cup.and.saucer")
                    .foregroundStyle(power.isKeepAwakeActive ? .orange : .primary.opacity(0.75))
                    .frame(width: 18)
                Text(L("Giữ máy thức", "Keep Awake")).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Spacer(minLength: 4)
                keepAwakeBadge
                Button {
                    if !power.isKeepAwakeActive {
                        settings.keepAwakeDuration = selectedDuration
                    }
                    power.toggleKeepAwake()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: power.isKeepAwakeActive ? "stop.fill" : "play.fill").font(.system(size: 8.5, weight: .bold))
                        Text(power.isKeepAwakeActive ? L("Dừng", "Stop") : L("Bắt đầu", "Start"))
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                    }
                    .fixedSize()
                }
                .glassButton()
            }

            HStack(spacing: 8) {
                Text(L("15p", "15m")).font(.system(size: 10, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(.secondary)
                Slider(value: $sliderIndex, in: 0...Double(awakePresets.count - 1), step: 1) { editing in
                    isDraggingSlider = editing
                    if !editing {
                        settings.keepAwakeDuration = selectedDuration
                        if power.isKeepAwakeActive { power.startKeepAwake(duration: selectedDuration) }
                    }
                }
                .tint(power.isKeepAwakeActive ? .orange : .accentColor)
                .controlSize(.small)
                Text("∞").font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(cardBackground)
    }

    @ViewBuilder
    private var keepAwakeBadge: some View {
        if isDraggingSlider {
            badgePill(selectedDuration.title, tint: power.isKeepAwakeActive ? .orange : .primary, active: power.isKeepAwakeActive)
        } else if power.isKeepAwakeActive {
            if let endsAt = power.keepAwakeEndsAt {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    badgePill(formatClock(endsAt.timeIntervalSince(ctx.date)), tint: .orange, active: true)
                }
            } else {
                badgePill(L("Vô thời hạn", "Indefinite"), tint: .orange, active: true)
            }
        } else {
            badgePill(selectedDuration.title, tint: .secondary, active: false)
        }
    }

    private func badgePill(_ text: String, tint: Color, active: Bool) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .foregroundStyle(tint)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(active ? Color.orange.opacity(0.14) : Color.primary.opacity(0.07)))
    }

    private var actionMenuCard: some View {
        VStack(spacing: 0) {
            actionRow(icon: "rectangle.topthird.inset.filled", title: (AppDelegate.shared?.model.hidden == true) ? L("Hiện Tai thỏ", "Show Super Notch") : L("Mở Tai thỏ", "Open Super Notch"), showChevron: false) {
                onDismiss?()
                if let app = AppDelegate.shared {
                    if app.model.hidden { app.toggleHidden() }
                    app.controller.expand(tab: .system)
                }
            }
            Divider().padding(.leading, 36)
            HStack(spacing: 10) {
                Image(systemName: "play.rectangle.on.rectangle.fill")
                    .foregroundStyle(presentation.isActive ? Color.accentColor : Color.primary.opacity(0.75))
                    .frame(width: 18)
                Text(L("Chế độ Thuyết trình", "Presentation Mode")).font(.system(size: 13, weight: .medium))
                Spacer()
                Toggle("", isOn: Binding(
                    get: { presentation.isActive },
                    set: { on in
                        guard let app = AppDelegate.shared else { return }
                        onDismiss?()
                        PresentationModeController.shared.setActive(on, model: app.model)
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Divider().padding(.leading, 36)
            actionRow(icon: "bolt.shield.fill", title: L("Cài đặt Pin & Giới hạn sạc…", "Battery & Charge Limit Settings…"), showChevron: true) {
                onDismiss?()
                AppDelegate.shared?.showSettings(section: .battery)
            }
            Divider().padding(.leading, 36)
            actionRow(icon: "bell.badge.fill", title: L("Quy tắc cảnh báo % Pin…", "Battery % Alert Rules…"), showChevron: true) {
                onDismiss?()
                AppDelegate.shared?.showSettings(section: .alerts)
                SettingsRouter.shared.open(.alertRules)
            }
            Divider().padding(.leading, 36)
            actionRow(icon: "gearshape.fill", title: L("Tuỳ chỉnh Icon Thanh Menu…", "Menu Bar Icon Settings…"), showChevron: true) {
                onDismiss?()
                AppDelegate.shared?.showSettings(section: .menuBar)
            }
            Divider().padding(.leading, 36)
            actionRow(icon: "chart.xyaxis.line", title: L("Biểu đồ Pin 14 ngày…", "14-Day Battery Charts…"), showChevron: true) {
                onDismiss?()
                BatteryHistoryWindow.shared.show()
            }
            Divider().padding(.leading, 36)
            actionRow(icon: "battery.100", title: L("Cài đặt Pin hệ thống…", "System Battery Settings…"), showChevron: true) {
                onDismiss?()
                if let url = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension") {
                    NSWorkspace.shared.open(url)
                }
            }
            Divider().padding(.leading, 36)
            HStack(spacing: 10) {
                Image(systemName: "leaf.fill").foregroundStyle(power.isLowPowerModeEnabled ? .orange : .primary.opacity(0.75)).frame(width: 18)
                Text(L("Chế độ nguồn điện thấp", "Low Power Mode")).font(.system(size: 13, weight: .medium))
                Spacer()
                if power.isUpdatingLowPowerMode {
                    ProgressView().controlSize(.small)
                } else {
                    Toggle("", isOn: Binding(
                        get: { power.isLowPowerModeEnabled },
                        set: { power.setLowPowerMode($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Divider().padding(.leading, 36)
            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "power").foregroundStyle(.red).frame(width: 18)
                    Text(L("Thoát Super Notch", "Quit Super Notch")).font(.system(size: 13, weight: .medium))
                    Spacer()
                    Text("v\(AppInfo.version)").font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
            }
            .buttonStyle(WindowRowButtonStyle(cornerRadius: 0))
        }
        .background(cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func actionRow(icon: String, title: String, showChevron: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).foregroundStyle(.primary.opacity(0.75)).frame(width: 18)
                Text(title).font(.system(size: 13, weight: .medium))
                Spacer()
                if showChevron {
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
                }
            }
            .contentShape(Rectangle())
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
        .buttonStyle(WindowRowButtonStyle(cornerRadius: 0))
    }

    private func infoRow(_ label: String, value: String) -> some View {
        HStack {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.caption.weight(.medium)).monospacedDigit()
        }
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor).opacity(0.75))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.primary.opacity(0.06), lineWidth: 1))
    }
}

private struct SegmentedBatteryProgressBar: View {
    let percentage: Int
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.primary.opacity(0.08))
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(tint)
                    .frame(width: max(0, geo.size.width * CGFloat(percentage) / 100.0))
                HStack(spacing: 0) {
                    ForEach(0..<4, id: \.self) { _ in
                        Spacer()
                        Rectangle().fill(Color(nsColor: .windowBackgroundColor).opacity(0.6)).frame(width: 1)
                    }
                    Spacer()
                }
            }
        }
        .frame(height: 8)
    }
}
