import AppKit
import Charts
import Foundation
import SwiftUI

// MARK: - Sub-tabs bên trong mục Hệ thống & Pin trên Tai thỏ

enum SystemHubSubTab: String, CaseIterable, Identifiable {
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

struct PowerSystemHubView: View {
    @StateObject private var mon = SystemMonitor()
    @ObservedObject private var power = PowerManager.shared
    @ObservedObject private var settings = PowerSettings.shared
    @State private var subTab: SystemHubSubTab = .overview
    @State private var timeframe: HistoryTimeframe = .twentyFourHours
    @State private var chartMode: NotchChartMode = .level

    var body: some View {
        VStack(spacing: 8) {
            subTabBar
            Group {
                switch subTab {
                case .overview: overviewContent
                case .devices: devicesAndEnergyContent
                case .history: historyContent
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .onAppear {
            mon.start()
            power.refreshEnergyConsumers()
        }
        .onDisappear { mon.stop() }
    }

    private var subTabBar: some View {
        HStack(spacing: 6) {
            ForEach(SystemHubSubTab.allCases) { tab in
                let selected = subTab == tab
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        subTab = tab
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(tab.title)
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(selected ? Color.cyan.opacity(0.24) : Color.white.opacity(0.07)))
                    .overlay(Capsule().strokeBorder(selected ? Color.cyan.opacity(0.45) : Color.clear, lineWidth: 1))
                    .foregroundStyle(selected ? Color.cyan : .white.opacity(0.75))
                }
                .buttonStyle(HoverPlain())
            }
            Spacer(minLength: 0)
            if power.isKeepAwakeActive {
                HStack(spacing: 4) {
                    Image(systemName: "cup.and.saucer.fill")
                    Text(power.keepAwakeFormattedRemaining).monospacedDigit()
                }
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.orange)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.orange.opacity(0.18)))
            }
            if power.isLowPowerModeEnabled {
                HStack(spacing: 3) {
                    Image(systemName: "leaf.fill")
                    Text(L("Tiết kiệm", "LPM"))
                }
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.yellow)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.yellow.opacity(0.16)))
            }
        }
    }

    // MARK: 1. Tổng quan (Live)

    private var overviewContent: some View {
        HStack(spacing: 10) {
            batteryOverviewCard
                .frame(width: 288)
            systemPerfGrid
        }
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
                    if let rem = b.formattedTimeRemaining {
                        Text(b.isCharging ? L("Đầy sau \(rem)", "Full in \(rem)") : L("Còn \(rem)", "\(rem) left"))
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.6))
                    } else if let aw = b.adapterWatts, b.isPluggedIn {
                        Text(L("Sạc \(aw)W", "\(aw)W Adapter"))
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.6))
                    }
                }
                Spacer(minLength: 0)
                if power.chargeLimitStatus.isSupported && (power.chargeLimitStatus.isEnabled || power.chargeOverride?.isActive == true) {
                    Button {
                        if power.chargeOverride?.isActive == true {
                            power.cancelTemporaryChargeOverride()
                        } else {
                            power.activateTemporaryChargeOverride()
                        }
                    } label: {
                        Text(power.chargeOverride?.isActive == true ? L("Khôi phục", "Restore") : L("Sạc 100%", "Top Up"))
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.orange.opacity(0.24)))
                            .foregroundStyle(.orange)
                    }
                    .buttonStyle(HoverPlain())
                    .help(L("Tạm vượt giới hạn sạc lên 100% lần này", "Temporarily override charge limit to 100%"))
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
        return HStack(spacing: 8) {
            RingTile(
                title: "CPU",
                value: mon.cpu / 100,
                text: String(format: "%.0f%%", mon.cpu),
                detail: L("đang dùng", "used"),
                colors: [Color.cyan, Color.blue]
            )
            RingTile(
                title: "RAM",
                value: mon.ramUsed / max(mon.ramTotal, 1),
                text: SystemMonitor.gb(mon.ramUsed),
                detail: "/ \(SystemMonitor.gb(mon.ramTotal))G",
                colors: [Color.purple, Color.pink]
            )
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(L("Mạng & Nhiệt", "Net & Therm")).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.white.opacity(0.55))
                    Spacer()
                    Text(therm.0)
                        .font(.system(size: 9.5, weight: .semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(therm.1.opacity(0.2)))
                        .foregroundStyle(therm.1)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Label(SystemMonitor.speed(mon.down), systemImage: "arrow.down.circle.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.green)
                        .lineLimit(1)
                    Label(SystemMonitor.speed(mon.up), systemImage: "arrow.up.circle.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.blue)
                        .lineLimit(1)
                }
                .monospacedDigit()
                Sparkline(values: mon.cpuHistory, maxValue: 100)
                    .stroke(Color.cyan.opacity(0.7), lineWidth: 1.3)
                    .frame(height: 24)
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.07)))
            .hoverCard(tint: .blue)
        }
    }

    private var thermalInfo: (String, Color) {
        switch mon.thermal {
        case .nominal: return (L("Mát", "Normal"), .green)
        case .fair: return (L("Ấm", "Warm"), .yellow)
        case .serious: return (L("Nóng", "Hot"), .orange)
        case .critical: return (L("Quá nóng", "Critical"), .red)
        @unknown default: return ("--", .gray)
        }
    }

    // MARK: 2. Thiết bị Bluetooth & App tiêu tốn năng lượng

    private var devicesAndEnergyContent: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(L("Thiết bị Bluetooth", "Bluetooth Devices"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                    Spacer()
                    Button { power.refreshBluetooth() } label: {
                        Image(systemName: "arrow.clockwise").font(.system(size: 10.5))
                    }
                    .buttonStyle(HoverPlain())
                }
                ScrollView(.vertical, showsIndicators: true) {
                    if power.sortedBluetoothDevices.isEmpty {
                        Text(L("Chưa tìm thấy thiết bị Bluetooth", "No Bluetooth devices found"))
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.45))
                            .padding(.top, 16)
                    } else {
                        VStack(spacing: 5) {
                            ForEach(power.sortedBluetoothDevices) { dev in
                                HStack(spacing: 8) {
                                    Image(systemName: dev.resolvedSymbol)
                                        .font(.system(size: 13))
                                        .foregroundStyle(dev.isConnected ? .cyan : .white.opacity(0.4))
                                        .frame(width: 18)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(dev.name).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                                        if dev.leftBattery != nil || dev.rightBattery != nil || dev.caseBattery != nil {
                                            Text([
                                                dev.leftBattery.map { "L \($0)%" },
                                                dev.rightBattery.map { "R \($0)%" },
                                                dev.caseBattery.map { L("Hộp \($0)%", "Case \($0)%") }
                                            ].compactMap { $0 }.joined(separator: " · "))
                                            .font(.system(size: 9.5))
                                            .foregroundStyle(.white.opacity(0.55))
                                        }
                                    }
                                    Spacer(minLength: 0)
                                    if let pct = dev.displayPercentage {
                                        Text("\(pct)%")
                                            .font(.system(size: 11, weight: .bold))
                                            .monospacedDigit()
                                            .foregroundStyle(pct <= 20 ? .red : (pct <= 40 ? .orange : .green))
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
                    Button { power.refreshEnergyConsumers() } label: {
                        Image(systemName: "arrow.clockwise").font(.system(size: 10.5))
                    }
                    .buttonStyle(HoverPlain())
                }
                ScrollView(.vertical, showsIndicators: true) {
                    if power.topEnergyApps.isEmpty {
                        Text(L("Đang đo mức CPU của các app…", "Sampling app energy impact…"))
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.45))
                            .padding(.top, 16)
                    } else {
                        VStack(spacing: 5) {
                            ForEach(power.topEnergyApps) { app in
                                HStack(spacing: 8) {
                                    if let bid = app.bundleIdentifier, let icon = AppIcons.icon(bid) {
                                        Image(nsImage: icon).resizable().frame(width: 16, height: 16)
                                    } else {
                                        Image(systemName: "app.fill").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                                    }
                                    Text(app.name).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                                    Spacer(minLength: 0)
                                    Text(String(format: "%.0f%%", app.cpuPercent))
                                        .font(.system(size: 11, weight: .bold))
                                        .monospacedDigit()
                                        .foregroundStyle(app.cpuPercent >= 50 ? .red : (app.cpuPercent >= 20 ? .orange : .cyan))
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.05)))
                            }
                        }
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.07)))
        }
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
                        ForEach(HistoryTimeframe.allCases) { tf in Text(tf.rawValue).tag(tf) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 185)
                }

                Spacer(minLength: 0)

                Button {
                    AppDelegate.shared?.controller.collapse()
                    BatteryHistoryWindow.shared.show()
                } label: {
                    Label(L("Biểu đồ lớn", "Expand"), systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.cyan.opacity(0.22)))
                        .foregroundStyle(.cyan)
                }
                .buttonStyle(HoverPlain())
            }

            notchChartCanvas
                .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                        .foregroundStyle(LinearGradient(colors: [.green.opacity(0.35), .green.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("T", s.timestamp), y: .value("%", s.percentage))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                        .foregroundStyle(.green)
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
                        BarMark(x: .value("Day", d.formattedDate), y: .value("Min", d.batteryMinutes / 60.0))
                            .foregroundStyle(.cyan)
                        BarMark(x: .value("Day", d.formattedDate), y: .value("Min", d.chargingMinutes / 60.0))
                            .foregroundStyle(.green)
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
                Chart(tempSamples) { s in
                    LineMark(x: .value("T", s.timestamp), y: .value("Temp", s.temperatureCelsius ?? 30))
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(.orange)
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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func batteryAccentColor(percentage: Int, state: ChargingState) -> Color {
        if case .pausedChargeLimit = state { return .orange }
        if state == .charging || state == .charged { return .green }
        if percentage <= 10 { return .red }
        if percentage <= 20 { return .orange }
        return .green
    }
}

// MARK: - Cửa sổ Biểu đồ & Phân tích Pin chi tiết

@MainActor
final class BatteryHistoryWindow {
    static let shared = BatteryHistoryWindow()
    private var panel: Panel?

    func show() {
        if panel == nil {
            panel = Panel { AnyView(BatteryHistoryDetailView()) }
        }
        panel?.show(attention: false)
    }
}

struct BatteryHistoryDetailView: View {
    @ObservedObject private var power = PowerManager.shared
    @ObservedObject private var settings = PowerSettings.shared
    @State private var timeframe: HistoryTimeframe = .twentyFourHours
    @State private var showClearConfirm = false

    var body: some View {
        let filtered = power.filteredHistory(timeframe: timeframe)
        let daily = power.dailyUsage(days: 7)
        let avgTemp = filtered.compactMap(\.temperatureCelsius)
        let avgTempVal = avgTemp.isEmpty ? nil : avgTemp.reduce(0, +) / Double(avgTemp.count)
        let minPct = filtered.map(\.percentage).min()
        let maxPct = filtered.map(\.percentage).max()

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Lịch sử & Phân tích Pin", "Battery History & Analytics"))
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                    Text(L("Lưu trữ tối đa 14 ngày · loại bỏ khoảng ngủ máy > 15 phút", "Retains up to 14 days · excludes sleep gaps > 15 min"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Picker("", selection: $timeframe) {
                    ForEach(HistoryTimeframe.allCases) { tf in Text(tf.title).tag(tf) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 280)

                Button(role: .destructive) {
                    showClearConfirm = true
                } label: {
                    Label(L("Xoá lịch sử", "Clear"), systemImage: "trash")
                }
                .glassButton()
            }

            HStack(spacing: 10) {
                kpiBox(L("Mức pin hiện tại", "Current"), "\(power.battery.percentage)%", .green)
                kpiBox(L("Thấp / Cao nhất", "Min / Max"), (minPct != nil && maxPct != nil) ? "\(minPct!)% – \(maxPct!)%" : "--", .blue)
                kpiBox(L("Nhiệt độ TB", "Avg Temp"), avgTempVal.map { String(format: "%.1f°C", $0) } ?? "--", .orange)
                kpiBox(L("Số mẫu đã ghi", "Samples"), "\(filtered.count)", .purple)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(L("Diễn biến mức pin (%)", "Battery Level Over Time (%)")).font(.system(size: 13, weight: .semibold))
                if filtered.count < 2 {
                    Text(L("Chưa đủ điểm dữ liệu cho khung thời gian này.", "Not enough data points for this timeframe."))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 140)
                } else {
                    Chart(filtered) { s in
                        AreaMark(x: .value("Time", s.timestamp), y: .value("Level", s.percentage))
                            .interpolationMethod(.monotone)
                            .foregroundStyle(LinearGradient(colors: [.green.opacity(0.32), .clear], startPoint: .top, endPoint: .bottom))
                        LineMark(x: .value("Time", s.timestamp), y: .value("Level", s.percentage))
                            .interpolationMethod(.monotone)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                            .foregroundStyle(.green)
                    }
                    .chartYScale(domain: 0...100)
                    .frame(height: 150)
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
                        L("Dùng pin", "Battery"): Color.blue,
                        L("Cắm sạc", "Plugged"): Color.green
                    ])
                    .frame(height: 130)
                }
                .padding(12)
                .softCard(cornerRadius: 14)

                VStack(alignment: .leading, spacing: 6) {
                    Text(L("Nhiệt độ pin (°C)", "Battery Temperature (°C)")).font(.system(size: 12.5, weight: .semibold))
                    let tempData = filtered.filter { $0.temperatureCelsius != nil }
                    if tempData.count < 2 {
                        Text(L("Chưa đủ mẫu nhiệt độ", "Not enough temperature samples"))
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 130)
                    } else {
                        Chart(tempData) { s in
                            LineMark(x: .value("Time", s.timestamp), y: .value("°C", s.temperatureCelsius ?? 30))
                                .interpolationMethod(.catmullRom)
                                .foregroundStyle(.orange)
                        }
                        .frame(height: 130)
                    }
                }
                .padding(12)
                .softCard(cornerRadius: 14)
            }
        }
        .padding(18)
        .frame(width: 760, height: 550)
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
