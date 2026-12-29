import AppKit
import Charts
import Foundation
import SwiftUI

// MARK: - Sub-tabs bên trong mục Hệ thống & Pin trên Tai thỏ

enum SystemHubSubTab: String, CaseIterable, NotchSubTabItem {
    case overview
    case devices
    case history

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return L("Tổng quan", "Live")
        case .devices: return L("Thiết bị & App", "Devices & Apps")
        case .history: return L("Biểu đồ", "History")
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.33percent"
        case .devices: return "airpodspro"
        case .history: return "chart.xyaxis.line"
        }
    }
}

enum NotchChartMode: String, CaseIterable, Identifiable {
    case level
    case daily
    case temp

    var id: String { rawValue }

    var title: String {
        switch self {
        case .level: return L("Pin %", "Battery %")
        case .daily: return L("Hằng ngày", "Daily")
        case .temp: return L("Nhiệt", "Temp")
        }
    }
}

/// Hàng nổi bật của Hệ thống: 3 mục con (Tổng quan / Thiết bị & App / Biểu đồ) và huy hiệu Giữ thức / Tiết kiệm pin.
struct SystemHeaderAccessory: View {
    @ObservedObject private var power = PowerManager.shared
    @AppStorage("systemHubSubTab") private var subTabRaw = SystemHubSubTab.overview.rawValue

    private var subTab: Binding<SystemHubSubTab> {
        Binding(
            get: { SystemHubSubTab(rawValue: subTabRaw) ?? .overview },
            set: { subTabRaw = $0.rawValue }
        )
    }

    var body: some View {
        HStack(spacing: 6) {
            NotchSubTabBar(items: SystemHubSubTab.allCases, selection: subTab, tint: NotchPalette.accent)
            Spacer(minLength: 0)
            if power.isKeepAwakeActive {
                TimelineView(.periodic(from: .now, by: power.keepAwakeEndsAt != nil ? 1.0 : 3600.0)) { ctx in
                    HStack(spacing: 4) {
                        Image(systemName: "cup.and.saucer.fill")
                        Text(power.keepAwakeFormattedRemaining(at: ctx.date)).monospacedDigit()
                    }
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(NotchPalette.warning)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(NotchPalette.warning.opacity(0.18)))
                }
            }
            Button {
                power.setLowPowerMode(!power.isLowPowerModeEnabled)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "leaf.fill").font(.system(size: 9.5, weight: .semibold))
                    Text(L("Tiết kiệm", "LPM"))
                }
            }
            .buttonStyle(NotchChipStyle(selected: power.isLowPowerModeEnabled, tint: NotchPalette.warning, size: .compact))
            .disabled(power.isUpdatingLowPowerMode)
            .help(L("Bật / tắt Chế độ nguồn điện thấp (Low Power Mode)", "Toggle Low Power Mode"))
        }
    }
}

struct PowerSystemHubView: View {
    @StateObject private var mon = SystemMonitor()
    @ObservedObject private var power = PowerManager.shared
    @ObservedObject private var settings = PowerSettings.shared
    @ObservedObject private var smoothScroll = SmoothScrollSettings.shared
    @ObservedObject private var smoothScrollManager = SmoothScrollManager.shared
    // Mục con dùng chung với hàng nổi bật (SystemHeaderAccessory) nên nằm ở UserDefaults.
    @AppStorage("systemHubSubTab") private var subTabRaw = SystemHubSubTab.overview.rawValue
    @State private var timeframe: HistoryTimeframe = .twentyFourHours
    @State private var chartMode: NotchChartMode = .level

    private var subTab: SystemHubSubTab {
        SystemHubSubTab(rawValue: subTabRaw) ?? .overview
    }

    var body: some View {
        VStack(spacing: 8) {
            Group {
                switch subTab {
                case .overview: overviewContent
                case .devices: devicesAndEnergyContent
                case .history: historyContent
                }
            }
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .onAppear { mon.start() }
        .onDisappear { mon.stop() }
    }

    // MARK: 1. Tổng quan (Live)

    private var overviewContent: some View {
        HStack(spacing: 10) {
            batteryOverviewCard
                .frame(width: 256)
            systemPerfGrid
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var batteryOverviewCard: some View {
        let b = power.battery
        let state = power.currentChargingState
        let barColor = batteryAccentColor(percentage: b.percentage, state: state)

        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                if b.hasBattery {
                    Text("\(b.percentage)%")
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(barColor)
                } else {
                    Text("AC")
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundStyle(.green)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(state.title)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if case .calibratingBattery(let limit) = state {
                        Text(L("Giới hạn \(limit)% tạm hoãn", "\(limit)% limit on hold"))
                            .font(.system(size: 10))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.6))
                            .help(L("macOS đang sạc đầy để hiệu chỉnh lại bộ đo pin, rồi sẽ tự quay về giới hạn \(limit)%.",
                                    "macOS is charging to full to recalibrate the battery gauge, then returns to the \(limit)% limit."))
                    } else if let rem = b.formattedTimeRemaining {
                        Text(b.isCharging ? L("Đầy sau \(rem)", "Full in \(rem)") : L("Còn \(rem)", "\(rem) left"))
                            .font(.system(size: 10))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.6))
                    } else if let aw = b.adapterWatts, b.isPluggedIn {
                        Text(L("Sạc \(aw)W", "\(aw)W Adapter"))
                            .font(.system(size: 10))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.6))
                    }
                }
                Spacer(minLength: 0)
                if power.chargeOverride?.isActive == true {
                    Button(L("Khôi phục", "Restore")) {
                        power.cancelTemporaryChargeOverride()
                    }
                    .buttonStyle(NotchButtonStyle(.tinted, tint: .orange, size: .micro))
                    .help(L("Quay lại giới hạn sạc đã đặt", "Return to configured charge limit"))
                } else if power.canActivateTemporaryChargeOverride {
                    Button(L("Sạc 100%", "Top Up")) {
                        power.activateTemporaryChargeOverride()
                    }
                    .buttonStyle(NotchButtonStyle(.tinted, tint: .orange, size: .micro))
                    .help(L("Tạm vượt giới hạn sạc lên 100% lần này", "Temporarily override charge limit to 100%"))
                } else if power.chargeLimitStatus.isSupported && !power.chargeLimitStatus.isCalibrating {
                    let limitLabel = power.chargeLimitStatus.isEnabled ? "\(power.chargeLimitStatus.limitPercentage)%" : L("Sạc tối đa", "No limit")
                    NotchPillMenu(
                        title: limitLabel,
                        symbol: "bolt.shield",
                        compact: true,
                        tint: power.chargeLimitStatus.isEnabled ? NotchPalette.warning : NotchPalette.accent,
                        tier: power.chargeLimitStatus.isEnabled ? .tinted : .secondary
                    ) {
                        Button(L("Tắt giới hạn (100%)", "Off (100%)")) {
                            power.setChargeLimitEnabled(false)
                        }
                        Divider()
                        ForEach(power.chargeLimitStatus.availableLimits.filter { $0 < 100 }, id: \.self) { pct in
                            Button(L("Giới hạn \(pct)%", "Limit to \(pct)%")) {
                                power.setChargeLimitPercentage(pct)
                            }
                        }
                    }
                    .help(L("Chọn nhanh giới hạn mức sạc pin", "Quickly set battery charge limit"))
                }
            }

            if b.hasBattery {
                fiveSegmentBar(percentage: b.percentage, color: barColor)
            }

            HStack(spacing: 8) {
                statChip(L("Công suất", "Power"), b.systemPowerWattsText)
                statChip(L("Nhiệt độ", "Temp"), b.temperatureText(useFahrenheit: settings.useFahrenheit))
                statChip(L("Sức khỏe", "Health"), b.healthPercentage.map { String(format: "%.0f%%", $0) } ?? "--")
                statChip(L("Chu kỳ", "Cycles"), b.hasBattery ? "\(b.cycleCount)" : "--")
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.07)))
        .hoverCard(tint: barColor)
    }

    private func fiveSegmentBar(percentage: Int, color: Color) -> some View {
        HStack(spacing: 3) {
            ForEach(0..<5, id: \.self) { idx in
                let segStart = Double(idx * 20)
                let fill = max(0, min(1, (Double(percentage) - segStart) / 20.0))
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 2.5).fill(Color.white.opacity(0.14))
                        RoundedRectangle(cornerRadius: 2.5)
                            .fill(color)
                            .frame(width: geo.size.width * fill)
                    }
                }
                .frame(height: 6)
            }
        }
    }

    private func statChip(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.system(size: 9)).foregroundStyle(.white.opacity(0.45)).lineLimit(1)
            Text(value).font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(.white.opacity(0.92)).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var systemPerfGrid: some View {
        let therm = thermalInfo
        let cpuColor = NotchPalette.loadColor(fraction: mon.cpu / 100)
        let ramFrac = mon.ramUsed / max(mon.ramTotal, 1)
        let ramColor = NotchPalette.loadColor(fraction: ramFrac)
        return HStack(spacing: 8) {
            RingTile(
                title: "CPU",
                value: mon.cpu / 100,
                text: String(format: "%.0f%%", mon.cpu),
                detail: L("đang dùng", "used"),
                colors: [cpuColor, cpuColor.opacity(0.68)]
            )
            RingTile(
                title: "RAM",
                value: ramFrac,
                text: SystemMonitor.gb(mon.ramUsed),
                detail: "/ \(SystemMonitor.gb(mon.ramTotal))G",
                colors: [ramColor, ramColor.opacity(0.68)]
            )
            VStack(alignment: .leading, spacing: 6) {
                // Tiêu đề một mình một hàng (không còn chen với nhãn nhiệt nên không bị thu nhỏ chữ);
                // nhãn nhiệt xuống hàng riêng có chữ "Nhiệt" đi kèm.
                Text(L("Mạng & Nhiệt", "Net & Thermal"))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
                VStack(alignment: .leading, spacing: 3) {
                    Label(DownloadWatcher.speedText(mon.down), systemImage: "arrow.down.circle.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.88))
                        .lineLimit(1)
                    Label(DownloadWatcher.speedText(mon.up), systemImage: "arrow.up.circle.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(NotchPalette.textSecondary)
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        Label(L("Nhiệt", "Thermal"), systemImage: "thermometer.medium")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(NotchPalette.textSecondary)
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        Text(therm.0)
                            .font(.system(size: 9.5, weight: .semibold))
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(therm.2))
                            .foregroundStyle(therm.1)
                    }
                }
                .monospacedDigit()
                Sparkline(values: mon.cpuHistory, maxValue: 100)
                    .stroke(NotchPalette.accent.opacity(0.80), lineWidth: 1.3)
                    .frame(height: 24)
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.07)))
            .hoverCard()
        }
    }

    private var thermalInfo: (String, Color, Color) {
        switch mon.thermal {
        case .nominal: return (L("Mát", "Normal"), NotchPalette.positive, NotchPalette.positive.opacity(0.18))
        case .fair: return (L("Ấm", "Warm"), NotchPalette.warning, NotchPalette.warning.opacity(0.20))
        case .serious: return (L("Nóng", "Hot"), NotchPalette.warning, NotchPalette.warning.opacity(0.24))
        case .critical: return (L("Quá nóng", "Critical"), NotchPalette.destructive, NotchPalette.destructive.opacity(0.24))
        @unknown default: return ("--", NotchPalette.textSecondary, Color.white.opacity(0.10))
        }
    }

    // MARK: 2. Thiết bị Bluetooth, App tiêu tốn năng lượng & Cuộn mượt chuột rời

    private var devicesAndEnergyContent: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(L("Thiết bị Bluetooth", "Bluetooth Devices"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.6))
                        Spacer()
                        NotchMiniIconButton(
                            symbol: "arrow.clockwise",
                            size: 22,
                            iconSize: 10,
                            foreground: .white.opacity(0.8),
                            help: L("Làm mới thiết bị Bluetooth", "Refresh Bluetooth devices")
                        ) {
                            power.refreshBluetooth()
                        }
                    }
                    ScrollView(.vertical, showsIndicators: true) {
                        if power.sortedBluetoothDevices.isEmpty {
                            Text(L("Chưa tìm thấy thiết bị Bluetooth", "No Bluetooth devices found"))
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.45))
                                .padding(.top, 12)
                        } else {
                            VStack(spacing: 5) {
                                ForEach(power.sortedBluetoothDevices) { dev in
                                    HStack(spacing: 8) {
                                        Image(systemName: dev.resolvedSymbol)
                                            .font(.system(size: 13))
                                            .foregroundStyle(dev.isConnected ? NotchPalette.textPrimary : .white.opacity(0.38))
                                            .frame(width: 18)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(dev.name).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                                            if let sub = dev.subBatterySummary {
                                                Text(sub)
                                                    .font(.system(size: 9.5))
                                                    .monospacedDigit()
                                                    .foregroundStyle(.white.opacity(0.55))
                                            }
                                        }
                                        Spacer(minLength: 0)
                                        if let pct = dev.displayPercentage {
                                            Text("\(pct)%")
                                                .font(.system(size: 11, weight: .bold))
                                                .monospacedDigit()
                                                .foregroundStyle(NotchPalette.batteryColor(percent: pct, onNotch: true))
                                        } else {
                                            Text(dev.isConnected ? L("Kết nối", "On") : L("Ngắt", "Off"))
                                                .font(.system(size: 10))
                                                .foregroundStyle(.white.opacity(0.45))
                                        }
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.05)))
                                }
                            }
                        }
                    }
                    .frame(height: 82)
                }
                .padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.07)))

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(L("App tiêu tốn năng lượng", "Top Energy Consumers"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.6))
                        Spacer()
                        NotchMiniIconButton(
                            symbol: "arrow.clockwise",
                            size: 22,
                            iconSize: 10,
                            foreground: .white.opacity(0.8),
                            help: L("Làm mới danh sách app tiêu tốn năng lượng", "Refresh top energy consumers")
                        ) {
                            power.refreshEnergyConsumers()
                        }
                    }
                    ScrollView(.vertical, showsIndicators: true) {
                        if power.energyReport.apps.isEmpty || !settings.showEnergyConsumers {
                            Text(settings.showEnergyConsumers ? power.energyReport.emptyText : L("Đã tắt theo dõi trong Cài đặt.", "Monitoring is off in Settings."))
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.45))
                                .padding(.top, 12)
                        } else {
                            VStack(spacing: 5) {
                                ForEach(power.energyReport.apps) { app in
                                    HStack(spacing: 8) {
                                        if let bid = app.bundleIdentifier, let icon = AppIcons.icon(bid) {
                                            Image(nsImage: icon).resizable().frame(width: 16, height: 16)
                                        } else {
                                            Image(systemName: "app.fill").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                                        }
                                        Text(app.name).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                                        Spacer(minLength: 0)
                                        Text(app.wattsText)
                                            .font(.system(size: 11, weight: .bold))
                                            .monospacedDigit()
                                            .foregroundStyle(app.averageWatts >= 5 ? NotchPalette.destructive : (app.averageWatts >= 1.5 ? NotchPalette.warning : Color.white.opacity(0.82)))
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.05)))
                                }
                            }
                        }
                    }
                    .frame(height: 68)
                    if settings.showEnergyConsumers && !power.energyReport.apps.isEmpty {
                        Text(power.energyReport.caption)
                            .font(.system(size: 9.5))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1)
                            .frame(height: 11)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.07)))
                // Danh sách đang hiện thì làm mới mỗi 30 giây.
                .onAppear { power.setEnergyConsumersVisible(true) }
                .onDisappear { power.setEnergyConsumersVisible(false) }
            }
            .fixedSize(horizontal: false, vertical: true)

            smoothScrollQuickCard
        }
    }

    /// Thẻ riêng tách biệt khỏi Bluetooth cho Cuộn mượt chuột rời (dùng cả cho chuột có dây, USB & Bluetooth).
    private var smoothScrollQuickCard: some View {
        let on = smoothScroll.enabled
        let needsAccess = on && (smoothScrollManager.status == .needsAccessibility || smoothScrollManager.status == .failed)
        return HStack(spacing: 8) {
            Image(systemName: needsAccess ? "exclamationmark.triangle.fill" : "computermouse.fill")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(needsAccess ? NotchPalette.warning : (on ? NotchPalette.accent : .white.opacity(0.7)))
            Text(L("Cuộn mượt chuột rời", "External Mouse Smooth Scroll"))
                .font(.system(size: 11.5, weight: .semibold))
                .lineLimit(1)
            Text(needsAccess
                 ? L("· Cần quyền Trợ năng", "· Needs Accessibility")
                 : L("· Cuộn mượt như Trackpad (chuột dây / USB / Bluetooth)", "· Trackpad-like glide (wired / USB / Bluetooth)"))
                .font(.system(size: 10.5))
                .foregroundStyle(needsAccess ? NotchPalette.warning : .white.opacity(0.52))
                .lineLimit(1)
            Spacer(minLength: 4)
            Button(on ? L("Đang bật", "On") : L("Bật", "Off")) {
                SmoothScrollManager.shared.toggleFromNotch()
            }
            .buttonStyle(NotchChipStyle(selected: on, tint: needsAccess ? NotchPalette.warning : NotchPalette.accent, size: .micro))
            Button(L("Tuỳ chỉnh", "Tune")) {
                AppDelegate.shared?.showSettings(section: .mouse)
            }
            .buttonStyle(NotchButtonStyle(.secondary, size: .micro))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.07)))
        .hoverCard()
    }

    // MARK: 4. Lịch sử & Biểu đồ (Swift Charts)

    private var historyContent: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Picker("", selection: $chartMode) {
                    ForEach(NotchChartMode.allCases) { m in Text(m.title).tag(m) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 210)

                if chartMode != .daily {
                    Picker("", selection: $timeframe) {
                        ForEach(HistoryTimeframe.allCases) { tf in Text(tf.shortTitle).tag(tf) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 210)
                }

                Spacer(minLength: 0)

                Button {
                    AppDelegate.shared?.controller.collapse(restoreFocus: false)
                    BatteryHistoryWindow.shared.show()
                } label: {
                    Label(L("Biểu đồ lớn", "Expand"), systemImage: "arrow.up.left.and.arrow.down.right")
                }
                .buttonStyle(NotchButtonStyle(.tinted, tint: NotchPalette.accent, size: .compact))
            }

            notchChartCanvas
                .frame(maxWidth: .infinity)
                .frame(height: 124)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.06)))
        }
    }

    @ViewBuilder
    private var notchChartCanvas: some View {
        let samples = power.filteredHistory(timeframe: timeframe)
        switch chartMode {
        case .level:
            if samples.count < 2 {
                chartEmptyPlaceholder
            } else {
                Chart(samples) { s in
                    AreaMark(x: .value("T", s.timestamp), y: .value("%", s.percentage))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(LinearGradient(colors: [NotchPalette.positive.opacity(0.30), NotchPalette.positive.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("T", s.timestamp), y: .value("%", s.percentage))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                        .foregroundStyle(NotchPalette.positive)
                }
                .chartYScale(domain: 0...100)
                .chartXAxis(.automatic)
                .chartYAxis {
                    AxisMarks(values: [0, 50, 100]) { val in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3])).foregroundStyle(Color.white.opacity(0.15))
                        AxisValueLabel().font(.system(size: 9)).foregroundStyle(Color.white.opacity(0.55))
                    }
                }
            }
        case .daily:
            let days = power.dailyUsage(days: 7)
            if days.allSatisfy({ $0.chargingMinutes == 0 && $0.batteryMinutes == 0 }) {
                chartEmptyPlaceholder
            } else {
                Chart {
                    ForEach(days) { d in
                        BarMark(x: .value("Day", d.formattedDate), y: .value("Hours", d.batteryMinutes / 60.0))
                            .foregroundStyle(NotchPalette.accent)
                        BarMark(x: .value("Day", d.formattedDate), y: .value("Hours", d.chargingMinutes / 60.0))
                            .foregroundStyle(NotchPalette.positive)
                    }
                }
                .chartYAxis {
                    AxisMarks { _ in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3])).foregroundStyle(Color.white.opacity(0.15))
                        AxisValueLabel().font(.system(size: 9)).foregroundStyle(Color.white.opacity(0.55))
                    }
                }
            }
        case .temp:
            let tempSamples = samples.filter { $0.temperatureCelsius != nil }
            if tempSamples.count < 2 {
                chartEmptyPlaceholder
            } else {
                let unit = settings.useFahrenheit ? "°F" : "°C"
                Chart(tempSamples) { s in
                    let c = s.temperatureCelsius ?? 30
                    let tempVal = settings.useFahrenheit ? (c * 9.0 / 5.0 + 32.0) : c
                    LineMark(x: .value("T", s.timestamp), y: .value(unit, tempVal))
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(NotchPalette.warning)
                }
                .chartYAxis {
                    AxisMarks { _ in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3])).foregroundStyle(Color.white.opacity(0.15))
                        AxisValueLabel().font(.system(size: 9)).foregroundStyle(Color.white.opacity(0.55))
                    }
                }
            }
        }
    }

    private var chartEmptyPlaceholder: some View {
        VStack(spacing: 4) {
            Image(systemName: "chart.xyaxis.line").font(.system(size: 20)).foregroundStyle(.white.opacity(0.35))
            Text(L("Chưa đủ dữ liệu lịch sử (đang ghi nhận tự động…)", "Collecting battery history samples…"))
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity, minHeight: 112)
    }

    private func batteryAccentColor(percentage: Int, state: ChargingState) -> Color {
        let pausedLimit: Bool = {
            if case .pausedChargeLimit = state { return true }
            return false
        }()
        return NotchPalette.batteryColor(
            percent: percentage,
            charging: {
                switch state {
                case .charging, .charged, .calibratingBattery: return true
                default: return false
                }
            }(),
            pausedLimit: pausedLimit,
            onNotch: true
        )
    }
}

// MARK: - Cửa sổ Biểu đồ & Phân tích Pin chi tiết

@MainActor
final class BatteryHistoryWindow {
    static let shared = BatteryHistoryWindow()
    private var panel: Panel?

    func show() {
        if panel == nil {
            panel = Panel(
                title: L("Super Notch · Biểu đồ Pin 14 ngày", "Super Notch · 14-Day Battery History"),
                resizable: true,
                minSize: NSSize(width: 680, height: 480),
                defaultSize: NSSize(width: 780, height: 560),
                autosaveName: "SuperNotchBatteryHistory"
            ) { AnyView(BatteryHistoryDetailView()) }
        }
        panel?.show(attention: false)
    }

    func lowerLevel() {
        panel?.lowerLevel()
    }
}

struct BatteryHistoryDetailView: View {
    @ObservedObject private var power = PowerManager.shared
    @ObservedObject private var settings = PowerSettings.shared
    @State private var timeframe: HistoryTimeframe = .twentyFourHours
    @State private var showClearConfirm = false

    private func displayTemp(_ celsius: Double) -> Double {
        settings.useFahrenheit ? (celsius * 9.0 / 5.0 + 32.0) : celsius
    }

    private func formatTemp(_ celsius: Double) -> String {
        let unit = settings.useFahrenheit ? "°F" : "°C"
        return String(format: "%.1f%@", displayTemp(celsius), unit)
    }

    var body: some View {
        let filtered = power.filteredHistory(timeframe: timeframe)
        let daily = power.dailyUsage(days: 7)
        let avgTemp = filtered.compactMap(\.temperatureCelsius)
        let avgTempVal = avgTemp.isEmpty ? nil : avgTemp.reduce(0, +) / Double(avgTemp.count)
        let minPct = filtered.map(\.percentage).min()
        let maxPct = filtered.map(\.percentage).max()
        let tempUnit = settings.useFahrenheit ? "°F" : "°C"

        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Lịch sử & Phân tích Pin", "Battery History & Analytics"))
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text(L("Lưu trữ tối đa 14 ngày · loại bỏ khoảng ngủ máy > 15 phút", "Retains up to 14 days · excludes sleep gaps > 15 min"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 10) {
                    Picker("", selection: $timeframe) {
                        ForEach(HistoryTimeframe.allCases) { tf in Text(tf.title).tag(tf) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()

                    Button(role: .destructive) {
                        showClearConfirm = true
                    } label: {
                        Label(L("Xoá lịch sử", "Clear"), systemImage: "trash")
                    }
                    .glassButton()
                }
                .layoutPriority(1)
            }

            let curBatColor = NotchPalette.batteryColor(
                percent: power.battery.percentage,
                charging: power.battery.isCharging || power.battery.isPluggedIn || power.battery.isFullyCharged,
                pausedLimit: power.isPausedAtChargeLimit,
                onNotch: false
            )
            let tempKpiColor: Color = (avgTempVal ?? 0) >= 38 ? NotchPalette.warning : .primary

            HStack(spacing: 10) {
                kpiBox(L("Mức pin hiện tại", "Current"), "\(power.battery.percentage)%", curBatColor)
                kpiBox(L("Thấp / Cao nhất", "Min / Max"), (minPct != nil && maxPct != nil) ? "\(minPct!)% – \(maxPct!)%" : "--", .primary)
                kpiBox(L("Nhiệt độ TB", "Avg Temp"), avgTempVal.map { formatTemp($0) } ?? "--", tempKpiColor)
                kpiBox(L("Số mẫu đã ghi", "Samples"), "\(filtered.count)", .primary)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(L("Diễn biến mức pin (%)", "Battery Level Over Time (%)")).font(.system(size: 13, weight: .semibold))
                if filtered.count < 2 {
                    Text(L("Chưa đủ điểm dữ liệu cho khung thời gian này.", "Not enough data points for this timeframe."))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 140, maxHeight: .infinity)
                } else {
                    Chart(filtered) { s in
                        AreaMark(x: .value("Time", s.timestamp), y: .value("Level", s.percentage))
                            .interpolationMethod(.monotone)
                            .foregroundStyle(LinearGradient(colors: [NotchPalette.positive.opacity(0.28), .clear], startPoint: .top, endPoint: .bottom))
                        LineMark(x: .value("Time", s.timestamp), y: .value("Level", s.percentage))
                            .interpolationMethod(.monotone)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                            .foregroundStyle(NotchPalette.positive)
                    }
                    .chartYScale(domain: 0...100)
                    .frame(minHeight: 140, maxHeight: .infinity)
                }
            }
            .padding(12)
            .softCard(cornerRadius: 14)

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("Thời gian sạc & dùng pin (7 ngày)", "Charging vs Battery Hours (7d)")).font(.system(size: 12.5, weight: .semibold))
                    Chart {
                        ForEach(daily) { d in
                            BarMark(x: .value("Day", d.formattedDate), y: .value("Hours", d.batteryMinutes / 60.0))
                                .foregroundStyle(by: .value("Mode", L("Dùng pin", "Battery")))
                            BarMark(x: .value("Day", d.formattedDate), y: .value("Hours", d.chargingMinutes / 60.0))
                                .foregroundStyle(by: .value("Mode", L("Cắm sạc", "Plugged")))
                        }
                    }
                    .chartForegroundStyleScale([
                        L("Dùng pin", "Battery"): NotchPalette.accent,
                        L("Cắm sạc", "Plugged"): NotchPalette.positive
                    ])
                    .frame(minHeight: 125, maxHeight: .infinity)
                }
                .padding(12)
                .softCard(cornerRadius: 14)

                VStack(alignment: .leading, spacing: 6) {
                    Text(L("Nhiệt độ pin (\(tempUnit))", "Battery Temperature (\(tempUnit))")).font(.system(size: 12.5, weight: .semibold))
                    let tempData = filtered.filter { $0.temperatureCelsius != nil }
                    if tempData.count < 2 {
                        Text(L("Chưa đủ mẫu nhiệt độ", "Not enough temperature samples"))
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 125, maxHeight: .infinity)
                    } else {
                        Chart(tempData) { s in
                            LineMark(x: .value("Time", s.timestamp), y: .value(tempUnit, displayTemp(s.temperatureCelsius ?? 30)))
                                .interpolationMethod(.catmullRom)
                                .foregroundStyle(.orange)
                        }
                        .frame(minHeight: 125, maxHeight: .infinity)
                    }
                }
                .padding(12)
                .softCard(cornerRadius: 14)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 38)
        .padding(.bottom, 18)
        .frame(minWidth: 680, maxWidth: .infinity, minHeight: 480, maxHeight: .infinity)
        .alert(L("Xoá toàn bộ lịch sử pin?", "Clear all battery history?"), isPresented: $showClearConfirm) {
            Button(L("Xoá", "Clear"), role: .destructive) { power.clearHistory() }
            Button(L("Huỷ", "Cancel"), role: .cancel) {}
        }
    }

    private func kpiBox(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 18, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(color)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard(cornerRadius: 12)
    }
}
