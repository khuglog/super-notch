// Super Notch — Mục "Chuột & Cuộn" trong cửa sổ Cài đặt (bề mặt cửa sổ macOS chuẩn).

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct MouseScrollSettingsView: View {
    @ObservedObject private var settings = SmoothScrollSettings.shared
    @ObservedObject private var manager = SmoothScrollManager.shared
    @ObservedObject private var perms = PermissionCenter.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            masterCard
            curveCard
            modifiersCard
            directionCard
            exclusionsCard
            advancedCard
            HStack {
                Text(L("Khôi phục đưa tốc độ, độ mượt, gia tốc, phím bổ trợ, hướng cuộn và pha cuộn về mặc định. Công tắc bật và danh sách app bỏ qua giữ nguyên.",
                       "Restores speed, smoothness, acceleration, modifier keys, direction and phases. The on/off switch and app exceptions are kept."))
                    .noteText()
                Spacer(minLength: 12)
                Button {
                    settings.restoreDefaults()
                } label: {
                    Label(L("Khôi phục mặc định", "Restore Defaults"), systemImage: "arrow.counterclockwise")
                }
                .glassButton()
                .disabled(settings.isDefaultTuning)
            }
            .padding(.horizontal, 4)
        }
        .onAppear {
            manager.refreshRunningApps()
            manager.sync()
        }
    }

    // MARK: Công tắc chính

    private var masterCard: some View {
        card(L("Cuộn mượt cho chuột rời", "Smooth scrolling for mouse wheels")) {
            toggleRow(
                L("Bật cuộn mượt", "Enable smooth scrolling"),
                subtitle: L("Mỗi nấc con lăn trượt êm như trackpad. Trackpad và Magic Mouse giữ nguyên.",
                            "Each wheel notch glides like a trackpad. Trackpads and Magic Mouse are left untouched."),
                isOn: $settings.enabled
            )
            Divider()
            statusRow
            if !manager.conflictingApps.isEmpty {
                conflictWarning
            }
        }
    }

    @ViewBuilder
    private var statusRow: some View {
        let axState = perms.state(for: .accessibility)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: statusSymbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(statusColor)
                    .frame(width: 18)
                    .padding(.top, 1)
                Text(statusText)
                    .font(.system(size: 12.5))
                    .foregroundStyle(manager.status == .off ? .secondary : .primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                badge(L("Trợ năng: \(axState.badgeText)", "Accessibility: \(axState.badgeText)"),
                      color: axState.isGranted ? NotchPalette.positive : NotchPalette.warning)
            }
            if manager.status == .needsAccessibility || manager.status == .failed {
                HStack(spacing: 8) {
                    Button {
                        Access.grant(collapseNotch: false)
                    } label: {
                        Label(L("Mở Cài đặt Trợ năng", "Open Accessibility"), systemImage: "lock.open")
                    }
                    .glassButton(prominent: true)
                    Button {
                        Access.resetAndGrant(collapseNotch: false)
                    } label: {
                        Label(perms.isResettingAccessibility ? L("Đang đặt lại…", "Resetting…") : L("Đặt lại & cấp lại", "Reset & re-grant"),
                              systemImage: "arrow.clockwise")
                    }
                    .glassButton()
                    .disabled(perms.isResettingAccessibility)
                }
                .padding(.leading, 28)
            }
        }
    }

    private var statusSymbol: String {
        switch manager.status {
        case .off: return "pause.circle"
        case .running: return "checkmark.circle.fill"
        case .needsAccessibility, .failed: return "exclamationmark.triangle.fill"
        }
    }

    private var statusColor: Color {
        switch manager.status {
        case .off: return .secondary
        case .running: return NotchPalette.positive
        case .needsAccessibility, .failed: return NotchPalette.warning
        }
    }

    private var statusText: String {
        switch manager.status {
        case .off:
            return L("Đang tắt. Con lăn chuột chạy như mặc định của macOS.",
                     "Off. The mouse wheel behaves as macOS normally does.")
        case .running:
            return L("Đang chạy, đồng bộ theo tần số quét của màn hình có con trỏ (60 / 120 / 144 Hz).",
                     "Running, synced to the refresh rate of the display under the pointer (60 / 120 / 144 Hz).")
        case .needsAccessibility:
            return L("Cần quyền Trợ năng để đọc con lăn chuột. Cấp quyền xong, cuộn mượt tự chạy.",
                     "Needs Accessibility access to read the mouse wheel. It starts on its own once granted.")
        case .failed:
            return L("macOS chưa cho đọc con lăn dù đã có quyền. Nếu Super Notch đã bật sẵn trong Trợ năng, hãy Đặt lại & cấp lại.",
                     "macOS refused the wheel listener even though access looks granted. If Super Notch is already on in Accessibility, use Reset & re-grant.")
        }
    }

    private var conflictWarning: some View {
        let names = manager.conflictingApps.joined(separator: ", ")
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(NotchPalette.warning)
                .padding(.top, 1)
            Text(L("\(names) đang chạy. Hai app cùng làm mượt sẽ cuộn hai lần (giật hoặc quá đà): hãy tắt cuộn mượt ở một bên.",
                   "\(names) is running. Two smoothing apps scroll twice (stutter or overshoot): turn smooth scrolling off in one of them."))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(NotchPalette.warning.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(NotchPalette.warning.opacity(0.30), lineWidth: 1))
    }

    // MARK: Đường cong & thanh trượt

    private var curveCard: some View {
        let single = SmoothScrollPreview.single(stepPx: settings.config.stepPx, duration: settings.config.duration)
        let burst = SmoothScrollPreview.burst(stepPx: settings.config.stepPx, duration: settings.config.duration, acceleration: settings.acceleration)
        return card(L("Đường cong cuộn", "Scroll curve")) {
            SmoothScrollCurveChart(single: single, burst: burst)
                .frame(height: 132)
            HStack(spacing: 16) {
                legendItem(dashed: false, text: L("1 nấc · \(single.total) px · \(Int(settings.durationMs.rounded())) ms",
                                                  "1 notch · \(single.total) px · \(Int(settings.durationMs.rounded())) ms"))
                legendItem(dashed: true, text: L("Lăn nhanh 3 nấc · \(burst.total) px", "Fast spin, 3 notches · \(burst.total) px"))
                Spacer(minLength: 0)
            }
            Divider()
            sliderRow(
                L("Tốc độ", "Speed"),
                subtitle: L("Quãng đi của mỗi nấc", "Distance per notch"),
                value: $settings.speed,
                range: SmoothScrollSettings.speedRange,
                step: 0.05,
                readout: String(format: "%.2f×", settings.speed),
                template: "8.88×"
            )
            Divider()
            sliderRow(
                L("Độ mượt", "Smoothness"),
                subtitle: L("Thời gian trượt tới khi dừng", "Glide time until it stops"),
                value: $settings.durationMs,
                range: SmoothScrollSettings.durationRange,
                step: 10,
                readout: "\(Int(settings.durationMs.rounded())) ms",
                template: "888 ms"
            )
            Divider()
            sliderRow(
                L("Gia tốc", "Acceleration"),
                subtitle: L("Lăn nhanh thì đi xa hơn", "Fast spins travel farther"),
                value: $settings.acceleration,
                range: SmoothScrollSettings.accelerationRange,
                step: 0.1,
                readout: settings.acceleration < 0.05 ? L("Tắt", "Off") : String(format: "%.1f", settings.acceleration),
                template: "8.8"
            )
            Divider()
            sliderRow(
                L("Tốc độ cuộn ngang", "Horizontal speed"),
                subtitle: L("Con lăn ngang và ⇧ + cuộn", "Tilt wheel and ⇧ + scroll"),
                value: $settings.horizontalSpeed,
                range: SmoothScrollSettings.horizontalSpeedRange,
                step: 0.05,
                readout: String(format: "%.2f×", settings.horizontalSpeed),
                template: "8.88×"
            )
        }
    }

    private func sliderRow(
        _ title: String,
        subtitle: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double,
        readout: String,
        template: String
    ) -> some View {
        // Thanh trượt liên tục (không vẽ vạch chia), giá trị được làm tròn theo bước khi kéo.
        let snapped = Binding<Double>(
            get: { value.wrappedValue },
            set: { raw in
                let v = min(max((raw / step).rounded() * step, range.lowerBound), range.upperBound)
                if abs(v - value.wrappedValue) > step / 1000 { value.wrappedValue = v }
            }
        )
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13))
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 200, alignment: .leading)
            Slider(value: snapped, in: range)
                .controlSize(.small)
                .labelsHidden()
            NumericReadout(text: readout, template: template)
                .font(.system(size: 12, weight: .semibold))
                .frame(minWidth: 58, alignment: .trailing)
        }
    }

    private func legendItem(dashed: Bool, text: String) -> some View {
        HStack(spacing: 6) {
            Path { p in
                p.move(to: CGPoint(x: 0, y: 1.5))
                p.addLine(to: CGPoint(x: 16, y: 1.5))
            }
            .stroke(Color.accentColor.opacity(dashed ? 0.6 : 1),
                    style: StrokeStyle(lineWidth: dashed ? 1.5 : 2, lineCap: .round, dash: dashed ? [3, 3] : []))
            .frame(width: 16, height: 3)
            Text(text)
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    // MARK: Phím bổ trợ & hướng

    private var modifiersCard: some View {
        card(L("Phím bổ trợ", "Modifier keys")) {
            toggleRow(
                L("⇧ Shift + cuộn: cuộn ngang", "⇧ Shift + scroll: scroll horizontally"),
                subtitle: L("Tắt thì để macOS và từng app tự xử lý ⇧ như cũ.", "When off, macOS and apps handle ⇧ as usual."),
                isOn: $settings.shiftHorizontal
            )
            Divider()
            toggleRow(
                L("⌥ Option + cuộn: cuộn chậm, chính xác", "⌥ Option + scroll: slow, precise scrolling"),
                subtitle: L("Quãng ngắn hơn, dừng nhanh hơn, không tăng tốc.", "Shorter steps, quicker stop, no acceleration."),
                isOn: $settings.optionPrecise
            )
            Divider()
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("⌘ Command / ⌃ Control + cuộn", "⌘ Command / ⌃ Control + scroll")).font(.system(size: 13))
                    Text(L("Luôn để nguyên sự kiện gốc để phóng to trong app và Thu phóng của hệ thống chạy đúng.",
                           "Always passed through unchanged so app zoom and system Zoom keep working."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                badge(L("Giữ nguyên", "Unchanged"), color: .secondary)
            }
        }
    }

    private var directionCard: some View {
        card(L("Hướng cuộn", "Direction")) {
            toggleRow(L("Đảo chiều con lăn dọc", "Reverse vertical wheel"), isOn: $settings.invertVertical)
            Divider()
            toggleRow(L("Đảo chiều con lăn ngang", "Reverse horizontal wheel"), isOn: $settings.invertHorizontal)
            Text(L("Chỉ đổi chiều con lăn chuột rời. Trackpad vẫn theo Cuộn tự nhiên trong Cài đặt hệ thống.",
                   "Only affects the mouse wheel. Trackpads keep following Natural scrolling in System Settings."))
                .noteText()
        }
    }

    // MARK: App bỏ qua

    private var exclusionsCard: some View {
        card(L("Bỏ qua trong app", "App exceptions")) {
            HStack(spacing: 8) {
                Text(L("Không làm mượt khi con trỏ nằm trên cửa sổ của các app dưới đây (ví dụ game, app vẽ).",
                       "Leave the wheel untouched while the pointer is over these apps' windows (games, drawing apps…)."))
                    .noteText()
                Spacer(minLength: 8)
                addRunningAppMenu
                Button {
                    pickApps()
                } label: {
                    Label(L("Chọn app…", "Choose App…"), systemImage: "folder")
                }
                .glassButton()
            }
            if settings.excludedApps.isEmpty {
                Text(L("Chưa có app nào.", "No apps yet."))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 2)
            } else {
                ForEach(settings.excludedApps, id: \.self) { id in
                    HStack(spacing: 10) {
                        if let icon = AppIcons.icon(id) {
                            Image(nsImage: icon).resizable().frame(width: 20, height: 20)
                        } else {
                            Image(systemName: "app.dashed").font(.system(size: 15)).foregroundStyle(.secondary).frame(width: 20, height: 20)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(appName(id)).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                            Text(id).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Button {
                            settings.removeExcluded(id)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(WindowIconButtonStyle(size: 24, destructive: true))
                        .help(L("Xoá khỏi danh sách bỏ qua", "Remove from exceptions"))
                    }
                }
            }
        }
    }

    /// Menu chọn nhanh app đang chạy, cùng kiểu nút kính `glassButton` (AdaptiveButtonStyle) với các nút bên cạnh.
    private var addRunningAppMenu: some View {
        let candidates = manager.runningApps.filter { !settings.excludedApps.contains($0.id) }
        return Menu {
            if candidates.isEmpty {
                Text(L("Không còn app đang chạy nào để thêm", "No other running apps to add"))
            } else {
                ForEach(candidates) { app in
                    Button {
                        settings.addExcluded(app.id)
                    } label: {
                        if let icon = Self.menuIcon(app.id) {
                            Label { Text(app.name) } icon: { Image(nsImage: icon) }
                        } else {
                            Text(app.name)
                        }
                    }
                }
            }
        } label: {
            Label(L("Thêm app đang chạy", "Add Running App"), systemImage: "plus")
        }
        .menuStyle(.button)
        .buttonStyle(AdaptiveButtonStyle(prominent: false))
        .menuIndicator(.hidden)
        .fixedSize()
    }

    // MARK: Nâng cao

    private var advancedCard: some View {
        card(L("Nâng cao", "Advanced")) {
            toggleRow(
                L("Gửi pha cuộn kiểu trackpad (co giãn ở mép trang)", "Send trackpad-style scroll phases (rubber-band at edges)"),
                subtitle: L("Safari, Finder… kéo giãn rồi bật lại khi chạm đầu / cuối trang. App cũ có thể phản ứng lạ; tắt nếu thấy cuộn kẹt.",
                            "Safari, Finder… stretch and bounce back at the top / bottom. Some older apps may misbehave; turn off if scrolling sticks."),
                isOn: $settings.usePhases
            )
        }
    }

    // MARK: Khung dùng chung (cùng kiểu với sectionCard / settingToggleRow của SettingsView)

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 12.5, weight: .semibold))
            content()
        }
        .font(.system(size: 13))
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard(cornerRadius: 14)
    }

    private func toggleRow(_ title: String, subtitle: String? = nil, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13))
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.14)))
            .foregroundStyle(color)
    }

    // MARK: Trợ giúp

    private func appName(_ id: String) -> String {
        if let running = manager.runningApps.first(where: { $0.id == id }) { return running.name }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return id }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    private func pickApps() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.prompt = L("Bỏ qua", "Exclude")
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            if let id = Bundle(url: url)?.bundleIdentifier { settings.addExcluded(id) }
        }
    }

    /// Icon 16 pt cho menu (icon gốc của NSWorkspace là 32 pt, quá to trong menu).
    @MainActor private static var menuIconCache: [String: NSImage] = [:]
    private static func menuIcon(_ id: String) -> NSImage? {
        if let cached = menuIconCache[id] { return cached }
        guard let base = AppIcons.icon(id), let copy = base.copy() as? NSImage else { return nil }
        copy.size = NSSize(width: 16, height: 16)
        menuIconCache[id] = copy
        return copy
    }
}

/// Biểu đồ quãng đường theo thời gian (giống biểu đồ của BetterMouse), vẽ lại ngay khi kéo thanh trượt.
struct SmoothScrollCurveChart: View {
    let single: SmoothScrollPreview.Series
    let burst: SmoothScrollPreview.Series

    var body: some View {
        Canvas { ctx, size in
            let labelH: CGFloat = 14
            let plot = CGRect(x: 6, y: 8, width: max(1, size.width - 12), height: max(1, size.height - labelH - 14))
            let maxT = max(single.end, burst.end, 0.001)
            let maxY = Double(max(single.total, burst.total, 1))
            func pt(_ p: CGPoint) -> CGPoint {
                CGPoint(x: plot.minX + plot.width * p.x / maxT,
                        y: plot.maxY - plot.height * p.y / maxY)
            }

            // Lưới ngang 4 phần
            for i in 0...4 {
                let y = plot.minY + plot.height * CGFloat(i) / 4
                var line = Path()
                line.move(to: CGPoint(x: plot.minX, y: y))
                line.addLine(to: CGPoint(x: plot.maxX, y: y))
                ctx.stroke(line, with: .color(Color.primary.opacity(i == 4 ? 0.16 : 0.07)), lineWidth: 1)
            }

            // Mốc "dừng hẳn" của một nấc
            let endX = plot.minX + plot.width * single.end / maxT
            var endLine = Path()
            endLine.move(to: CGPoint(x: endX, y: plot.minY))
            endLine.addLine(to: CGPoint(x: endX, y: plot.maxY))
            ctx.stroke(endLine, with: .color(Color.primary.opacity(0.18)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))

            // Lăn nhanh 3 nấc (nét đứt)
            if let first = burst.points.first {
                var path = Path()
                path.move(to: pt(first))
                for p in burst.points.dropFirst() { path.addLine(to: pt(p)) }
                ctx.stroke(path, with: .color(Color.accentColor.opacity(0.6)),
                           style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round, dash: [4, 3]))
            }

            // Một nấc (nét liền + vùng tô)
            if let first = single.points.first {
                var line = Path()
                line.move(to: pt(first))
                for p in single.points.dropFirst() { line.addLine(to: pt(p)) }
                var area = line
                area.addLine(to: CGPoint(x: plot.minX + plot.width * single.end / maxT, y: plot.maxY))
                area.addLine(to: CGPoint(x: plot.minX, y: plot.maxY))
                area.closeSubpath()
                ctx.fill(area, with: .linearGradient(
                    Gradient(colors: [Color.accentColor.opacity(0.22), Color.accentColor.opacity(0.02)]),
                    startPoint: CGPoint(x: 0, y: plot.minY),
                    endPoint: CGPoint(x: 0, y: plot.maxY)
                ))
                ctx.stroke(line, with: .color(Color.accentColor), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }

            // Nhãn trục
            let labelY = size.height - labelH / 2 - 1
            ctx.draw(axisLabel("0"), at: CGPoint(x: plot.minX, y: labelY), anchor: .leading)
            ctx.draw(axisLabel("\(Int((single.end * 1000).rounded())) ms"), at: CGPoint(x: endX, y: labelY), anchor: .center)
            if burst.end - single.end > maxT * 0.12 {
                ctx.draw(axisLabel("\(Int((maxT * 1000).rounded())) ms"), at: CGPoint(x: plot.maxX, y: labelY), anchor: .trailing)
            }
            ctx.draw(axisLabel("\(Int(maxY)) px"), at: CGPoint(x: plot.minX + 2, y: plot.minY + 7), anchor: .leading)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.035)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.06), lineWidth: 1))
        .accessibilityElement()
        .accessibilityLabel(L("Biểu đồ quãng cuộn theo thời gian", "Scroll distance over time chart"))
    }

    private func axisLabel(_ s: String) -> Text {
        Text(s).font(.system(size: 9.5, weight: .medium)).monospacedDigit().foregroundStyle(.secondary)
    }
}
