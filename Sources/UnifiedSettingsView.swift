import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

enum SettingsSection: String, CaseIterable, Identifiable {
    case notch
    case menuBar
    case battery
    case alerts
    case devices
    case tools
    case app

    var id: String { rawValue }

    var title: String {
        switch self {
        case .notch: return L("Tai thỏ & Giao diện", "Notch & Appearance")
        case .menuBar: return L("Thanh Menu Pin", "Menu Bar")
        case .battery: return L("Pin & Sạc", "Battery & Charging")
        case .alerts: return L("Cảnh báo", "Alerts")
        case .devices: return L("Thiết bị", "Devices")
        case .tools: return L("Công cụ & Phím tắt", "Tools & Shortcuts")
        case .app: return L("Thông tin & Cập nhật", "About & Updates")
        }
    }

    var symbol: String {
        switch self {
        case .notch: return "macbook"
        case .menuBar: return "menubar.rectangle"
        case .battery: return "battery.100.bolt"
        case .alerts: return "bell.badge.fill"
        case .devices: return "airpodspro"
        case .tools: return "keyboard"
        case .app: return "info.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .notch: return .blue
        case .menuBar: return .teal
        case .battery: return .green
        case .alerts: return .orange
        case .devices: return .cyan
        case .tools: return .purple
        case .app: return .gray
        }
    }
}

@MainActor
final class SettingsRouter: ObservableObject {
    static let shared = SettingsRouter()
    @Published var section: SettingsSection = .notch
}

struct SettingsView: View {
    @ObservedObject private var power = PowerManager.shared
    @ObservedObject private var settings = PowerSettings.shared
    @ObservedObject private var router = SettingsRouter.shared

    @State private var axTrusted = Access.trusted
    @State private var login = SMAppService.mainApp.status == .enabled
    @State private var languageChoice: AppLanguageChoice = {
        let cur = UserDefaults.standard.string(forKey: "appLanguage")
        if cur == "vi" { return .vietnamese }
        if cur == "en" { return .english }
        return .system
    }()
    @State private var needsRelaunchForLanguage = false

    // Super Notch AppStorage prefs
    @AppStorage("showMusic") private var showMusic = true
    @AppStorage("showTimer") private var showTimer = true
    @AppStorage("showRecording") private var showRecording = true
    @AppStorage("showHeadphones") private var showHeadphones = true
    @AppStorage("showNetwork") private var showNetwork = true
    @AppStorage("showCopyToast") private var showCopyToast = true
    @AppStorage("showDownloads") private var showDownloads = true
    @AppStorage("downloadsToShelf") private var downloadsToShelf = true
    @AppStorage("stackDoubleControl") private var stackDoubleControl = true
    @AppStorage("finderCutMove") private var finderCutMove = true
    @AppStorage("showIdlePill") private var showIdlePill = true
    @AppStorage("followMouseScreen") private var followMouseScreen = true
    @AppStorage("islandStyle") private var islandStyle = IslandStyle.pill.rawValue
    @AppStorage("islandSize") private var islandSize = IslandSize.medium.rawValue
    @AppStorage("hideInFullscreen") private var hideInFullscreen = true
    @AppStorage("defaultTab") private var defaultTab = "last"
    @AppStorage("openMode") private var openMode = OpenMode.both.rawValue
    @AppStorage("clipLimit") private var clipLimit = 50
    @AppStorage("linkPreview") private var linkPreview = false
    @AppStorage("updateFrequency") private var updateFreqRaw = UpdateFrequency.daily.rawValue
    @AppStorage("updateMode") private var updateModeRaw = UpdateMode.ask.rawValue

    @State private var excluded = Prefs.clipExcluded
    @State private var backupNote: String?
    @State private var copiedField: String?

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 14) {
                    sectionHeader
                    if !axTrusted && (router.section == .notch || router.section == .alerts || router.section == .tools) {
                        accessibilityBanner
                    }
                    sectionContent
                }
                .padding(.top, 24)
                .padding(.horizontal, 20)
                .padding(.bottom, 22)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .frame(width: 840, height: 640)
        .background(Color(nsColor: .windowBackgroundColor))
        .onReceive(Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()) { _ in
            let now = Access.trusted
            if now != axTrusted {
                axTrusted = now
                FileCutMove.shared.refresh()
                PasteStack.shared.refresh()
            }
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                AppIconView(size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Super Notch")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                    Text("v\(AppInfo.version)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 20)
            .padding(.bottom, 10)

            ForEach(SettingsSection.allCases) { item in
                let selected = router.section == item
                Button {
                    router.section = item
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(selected ? .white : item.tint)
                            .frame(width: 22, height: 22)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(selected ? item.tint : item.tint.opacity(0.15)))
                        Text(item.title)
                            .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(selected ? Color.accentColor.opacity(0.18) : Color.clear))
                    .contentShape(RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(HoverPlain())
            }

            Spacer(minLength: 0)
            Divider().padding(.vertical, 4)

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Label(L("Thoát Super Notch", "Quit Super Notch"), systemImage: "power")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
            }
            .buttonStyle(HoverPlain())
        }
        .padding(12)
        .frame(width: 224)
        .background(Color.primary.opacity(0.035))
    }

    private var sectionHeader: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(router.section.tint.opacity(0.18))
                .frame(width: 30, height: 30)
                .overlay {
                    Image(systemName: router.section.symbol)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(router.section.tint)
                }
            Text(router.section.title)
                .font(.system(size: 18, weight: .bold, design: .rounded))
            Spacer()
        }
        .padding(.bottom, 2)
    }

    // MARK: - Main Content Switch

    @ViewBuilder
    private var sectionContent: some View {
        switch router.section {
        case .notch: notchAndUISection
        case .menuBar: menuBarSection
        case .battery: batterySection
        case .alerts: alertsSection
        case .devices: devicesSection
        case .tools: toolsAndShortcutsSection
        case .app: updatesAndAppSection
        }
    }

    // MARK: Accessibility Helper

    private var accessibilityBanner: some View {
        sectionCard(L("Quyền Trợ năng (⌘X/⌘V, Cửa sổ, Tự đóng cảnh báo pin macOS)", "Accessibility Access (⌘X/⌘V, Windows, Auto-dismiss macOS battery alerts)")) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).padding(.top, 2)
                Text(L("Đường dẫn: Cài đặt hệ thống → Quyền riêng tư & Bảo mật → Trợ năng → bật Super Notch. Nếu đã có trong danh sách mà chưa chạy, hãy dùng Đặt lại & cấp lại.",
                       "Path: System Settings → Privacy & Security → Accessibility → turn on Super Notch. If already listed, use Reset & re-grant."))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Button {
                    Access.grant(collapseNotch: false)
                } label: {
                    Label(L("Mở Cài đặt Trợ năng", "Open Accessibility"), systemImage: "lock.open")
                }
                .glassButton(prominent: true)

                Button {
                    Access.resetAndGrant(collapseNotch: false)
                } label: {
                    Label(L("Đặt lại & cấp lại", "Reset & re-grant"), systemImage: "arrow.clockwise")
                }
                .glassButton()

                Button {
                    Access.revealAppInFinder()
                } label: {
                    Label(L("Hiện app", "Reveal app"), systemImage: "folder")
                }
                .glassButton()
            }
        }
    }

    // MARK: 1. Tai thỏ & Giao diện

    @ViewBuilder
    private var notchAndUISection: some View {
        sectionCard(L("Giao diện & Hệ thống", "Appearance & General")) {
            settingControlRow(L("Giao diện ứng dụng", "Appearance")) {
                Picker("", selection: Binding(
                    get: { settings.appearanceOption },
                    set: { power.applyAppearance($0) }
                )) {
                    ForEach(AppAppearanceOption.allCases) { opt in
                        Text(opt.title).tag(opt)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 240)
            }

            Divider()

            settingControlRow(L("Ngôn ngữ", "Language")) {
                Picker("", selection: $languageChoice) {
                    ForEach(AppLanguageChoice.allCases) { lang in
                        Text(lang.title).tag(lang)
                    }
                }
                .labelsHidden()
                .frame(width: 170)
                .onChange(of: languageChoice) { _, choice in
                    if choice == .system {
                        UserDefaults.standard.removeObject(forKey: "appLanguage")
                    } else {
                        UserDefaults.standard.set(choice.rawValue, forKey: "appLanguage")
                    }
                    needsRelaunchForLanguage = true
                }
            }

            if needsRelaunchForLanguage {
                HStack {
                    Text(L("Khởi động lại Super Notch để áp dụng ngôn ngữ mới.", "Relaunch Super Notch to apply the new language."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.orange)
                    Spacer()
                    Button(L("Khởi động lại ngay", "Relaunch Now")) {
                        relaunchApp()
                    }
                    .glassButton(prominent: true)
                }
            }

            Divider()

            settingToggleRow(L("Mở cùng máy", "Open at login"), isOn: $login)
                .onChange(of: login) { _, on in
                    UserDefaults.standard.set(false, forKey: "loginDefaultPending")
                    do {
                        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    } catch {
                        login = SMAppService.mainApp.status == .enabled
                    }
                }
        }

        sectionCard(L("Cách mở tai thỏ", "How to open the notch")) {
            Picker("", selection: $openMode) {
                ForEach(OpenMode.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .onChange(of: openMode) { HotkeyCenter.registerAll() }
            Text(openModeNote).noteText()
            if openMode != OpenMode.hotkey.rawValue {
                Divider()
                settingControlRow(L("Rê chuột lên tai thỏ thì mở", "On hover, open")) {
                    Picker("", selection: $defaultTab) {
                        Text(L("Mục dùng gần nhất", "Last used")).tag("last")
                        ForEach(Tab.allCases) { t in Text(t.title).tag(t.rawValue) }
                    }
                    .labelsHidden()
                    .frame(width: 185)
                }
            }
        }

        sectionCard(L("Hiện ở hai bên tai thỏ", "Show beside the notch")) {
            settingToggleRow(L("Nhạc / video đang phát", "Now playing"), isOn: $showMusic)
            Divider()
            settingToggleRow(L("Hẹn giờ đang chạy", "Running timer"), isOn: $showTimer)
            Divider()
            settingToggleRow(L("App đang ghi âm (sóng âm)", "Apps recording audio"), isOn: $showRecording)
            Divider()
            settingToggleRow(L("Tiến trình tải về (Safari, Chrome, AirDrop…)", "Download progress (Safari, Chrome, AirDrop…)"), isOn: $showDownloads)
                .onChange(of: showDownloads) { DownloadWatcher.shared.refresh() }
            Divider()
            settingToggleRow(L("Tải xong tự thêm file vào Kệ file", "Add finished downloads to the Shelf"), isOn: $downloadsToShelf, disabled: !showDownloads)
        }

        sectionCard(L("Nhiều màn hình, màn hình không tai thỏ & Toàn màn hình", "Displays & Full Screen")) {
            settingToggleRow(L("Đi theo màn hình có chuột", "Follow display with pointer"), isOn: $followMouseScreen)
                .onChange(of: followMouseScreen) { AppDelegate.shared?.controller.resetScreen() }
            Divider()
            settingControlRow(L("Kiểu", "Style")) {
                Picker("", selection: $islandStyle) {
                    ForEach(IslandStyle.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 240)
                .onChange(of: islandStyle) { AppDelegate.shared?.controller.layout() }
            }
            Divider()
            settingControlRow(L("Cỡ", "Size")) {
                Picker("", selection: $islandSize) {
                    ForEach(IslandSize.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 240)
                .onChange(of: islandSize) { AppDelegate.shared?.controller.layout() }
            }
            Text(L("Áp dụng cho màn hình rời hoặc Mac không tai thỏ: Viên thuốc nổi (Dynamic Island) hoặc Liền mép trên (giống tai thỏ MacBook).",
                   "For external displays or non-notch Macs: Floating pill (Dynamic Island) or Attached to top (virtual notch)."))
                .noteText()
            Divider()
            settingToggleRow(L("Hiện lúc rảnh", "Show when idle"), isOn: $showIdlePill)
            Divider()
            settingToggleRow(L("Tự ẩn tai thỏ khi app toàn màn hình", "Hide notch in full screen apps"), isOn: $hideInFullscreen)
                .onChange(of: hideInFullscreen) { AppDelegate.shared?.controller.layout() }
        }
    }

    // MARK: 2. Thanh Menu Pin (Powerman Menu Bar Battery Indicator)

    @ViewBuilder
    private var menuBarSection: some View {
        sectionCard(L("Hiển thị pin trên Thanh Menu", "Menu Bar Battery Indicator")) {
            settingToggleRow(
                L("Hiện chỉ báo pin trên thanh menu", "Show battery indicator in the menu bar"),
                subtitle: L("Bấm vào biểu tượng pin để mở bảng điều khiển nhanh Pin, Keep Awake & Thiết bị.", "Click the battery item to open the live Power & Keep Awake popover."),
                isOn: $settings.showMenuBarBattery
            )
        }

        if settings.showMenuBarBattery {
            sectionCard(L("Kiểu & Chế độ hiển thị", "Icon Style & Display")) {
                ForEach(MenuBarIconStyle.allCases) { style in
                    let selected = settings.menuBarIconStyle == style
                    Button {
                        settings.menuBarIconStyle = style
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(style.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.primary)
                                Text(style.subtitle).font(.system(size: 11.5)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 17))
                                .foregroundStyle(selected ? Color.green : Color.secondary.opacity(0.4))
                        }
                        .contentShape(Rectangle())
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                    if style != MenuBarIconStyle.allCases.last { Divider() }
                }

                Divider()
                settingControlRow(L("Hiển thị", "Display"), subtitle: L("Nội dung xuất hiện bên cạnh icon pin", "Information shown next to the battery icon")) {
                    Picker("", selection: $settings.menuBarDisplayMode) {
                        ForEach(MenuBarDisplayMode.allCases) { m in Text(m.title).tag(m) }
                    }
                    .labelsHidden()
                    .frame(width: 175)
                }

                Divider()
                settingControlRow(L("Màu sắc", "Color"), subtitle: L("Phù hợp với thanh menu Sáng hoặc Tối", "Match light or dark menu bar")) {
                    Picker("", selection: $settings.menuBarColorMode) {
                        ForEach(MenuBarColorMode.allCases) { c in Text(c.title).tag(c) }
                    }
                    .labelsHidden()
                    .frame(width: 175)
                }

                Divider()
                settingControlRow(L("Kích thước", "Size"), subtitle: L("Phóng to nhẹ để dễ đọc hơn", "Slightly larger icon and percentage")) {
                    Picker("", selection: $settings.menuBarSize) {
                        ForEach(MenuBarSize.allCases) { s in Text(s.title).tag(s) }
                    }
                    .labelsHidden()
                    .frame(width: 175)
                }

                Divider()
                settingToggleRow(
                    L("Màu trạng thái (xanh khi sạc, cam/đỏ khi yếu)", "Status colors (green charging, orange/red low)"),
                    subtitle: settings.menuBarColorMode == .monochrome
                        ? L("Đang tắt khi chọn màu Đơn sắc.", "Disabled while Color is set to Monochrome.")
                        : L("Tắt sẽ giữ icon trung tính, chỉ báo đỏ khi dưới 10%.", "Off keeps icon neutral and only turns red below 10%."),
                    isOn: $settings.statusColorsEnabled,
                    disabled: settings.menuBarColorMode == .monochrome
                )
            }

            menuBarPreviewCard
            menuBarPinnedDevicesCard
        }
    }

    private var menuBarPreviewCard: some View {
        let previewIsLightBar = (settings.menuBarColorMode == .black)
        return sectionCard(L("Xem trước trên Thanh Menu", "Menu Bar Preview")) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.05, green: 0.16, blue: 0.12), Color(red: 0.03, green: 0.08, blue: 0.07)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(height: 112)

                VStack(spacing: 0) {
                    HStack {
                        Image(systemName: "apple.logo")
                            .font(.system(size: 11))
                            .foregroundStyle(previewIsLightBar ? Color.black.opacity(0.85) : Color.white.opacity(0.9))
                        Text("Finder   File   Edit")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(previewIsLightBar ? Color.black.opacity(0.75) : Color.white.opacity(0.8))
                        Spacer()
                        PowerMenuBarIconView(
                            battery: power.battery,
                            pinnedDevices: power.pinnedMenuBarDevices,
                            style: settings.menuBarIconStyle,
                            displayMode: settings.menuBarDisplayMode,
                            colorMode: settings.menuBarColorMode,
                            size: settings.menuBarSize,
                            statusColorsEnabled: settings.statusColorsEnabled,
                            isKeepAwakeActive: power.isKeepAwakeActive,
                            isDarkMenuBar: !previewIsLightBar
                        )
                        .fixedSize()
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 4).fill(previewIsLightBar ? Color.black.opacity(0.08) : Color.white.opacity(0.14)))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(previewIsLightBar ? Color.white.opacity(0.88) : Color.black.opacity(0.38))

                    Spacer()

                    HStack {
                        Text(L("Gợi ý: Bạn có thể ẩn icon pin mặc định của macOS trong Cài đặt hệ thống → Trung tâm điều khiển.",
                               "Tip: You can hide macOS's default battery icon in System Settings → Control Center."))
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.8))
                        Spacer()
                    }
                    .padding(10)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private var menuBarPinnedDevicesCard: some View {
        let pinned = settings.orderedPinnedDevices(from: power.bluetoothDevices)
        let availableToPin = power.bluetoothDevices.filter { !settings.preference(for: $0.id).isPinnedToMenuBar }

        return sectionCard(L("Thiết bị ghim lên Thanh Menu", "Pinned Devices in Menu Bar")) {
            settingControlRow(
                L("Hiện % pin thiết bị cạnh pin Mac", "Show device battery beside Mac battery"),
                subtitle: L("Hỗ trợ AirPods, chuột, bàn phím, trackpad đang kết nối.", "Supports connected AirPods, mouse, keyboard & trackpad.")
            ) {
                Menu(L("Thêm thiết bị", "Add Device")) {
                    if availableToPin.isEmpty {
                        Text(L("Không còn thiết bị nào chưa ghim", "No unpinned Bluetooth devices"))
                    } else {
                        ForEach(availableToPin) { dev in
                            Button {
                                settings.togglePinDevice(dev.id)
                            } label: {
                                Label("\(dev.name) (\(dev.formattedPercentage))", systemImage: dev.resolvedSymbol)
                            }
                        }
                    }
                }
                .frame(width: 145)
            }

            if !pinned.isEmpty {
                ForEach(Array(pinned.enumerated()), id: \.element.id) { index, dev in
                    Divider()
                    HStack(spacing: 10) {
                        Image(systemName: dev.resolvedSymbol).foregroundStyle(.cyan).frame(width: 20)
                        Text(dev.name).font(.system(size: 13, weight: .medium))
                        Text(dev.isConnected ? dev.formattedPercentage : L("Ngắt kết nối", "Offline"))
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            settings.movePinnedDevice(id: dev.id, direction: -1, allDevices: power.bluetoothDevices)
                        } label: { Image(systemName: "arrow.up") }
                        .buttonStyle(.borderless)
                        .disabled(index == 0)

                        Button {
                            settings.movePinnedDevice(id: dev.id, direction: 1, allDevices: power.bluetoothDevices)
                        } label: { Image(systemName: "arrow.down") }
                        .buttonStyle(.borderless)
                        .disabled(index == pinned.count - 1)

                        Button {
                            settings.togglePinDevice(dev.id)
                        } label: {
                            Image(systemName: "pin.slash.fill").foregroundStyle(.red)
                        }
                        .buttonStyle(.borderless)
                        .help(L("Bỏ ghim", "Unpin"))
                    }
                }
            }
        }
    }

    // MARK: 3. Pin & Sạc (Cấu hình chuyên sâu)

    @ViewBuilder
    private var batterySection: some View {
        sectionCard(L("Giới hạn sạc phần cứng (macOS PowerUI)", "Hardware Charge Limit (macOS PowerUI)")) {
            if power.chargeLimitStatus.isSupported {
                settingToggleRow(
                    L("Bật giới hạn mức sạc tối đa", "Enable charge limit"),
                    isOn: Binding(
                        get: { power.chargeLimitStatus.isEnabled },
                        set: { power.setChargeLimitEnabled($0) }
                    )
                )

                Divider()

                settingControlRow(L("Mức giới hạn", "Target limit")) {
                    HStack(spacing: 6) {
                        ForEach(power.chargeLimitStatus.availableLimits, id: \.self) { limit in
                            let selected = limit == 100
                                ? !power.chargeLimitStatus.isEnabled
                                : (power.chargeLimitStatus.isEnabled && power.chargeLimitStatus.limitPercentage == limit)
                            Button {
                                power.setChargeLimitPercentage(limit)
                            } label: {
                                Text(limit == 100 ? L("Tắt", "Off") : "\(limit)%")
                                    .font(.system(size: 12, weight: .semibold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Capsule().fill(selected ? Color.green.opacity(0.24) : Color.primary.opacity(0.08)))
                                    .foregroundStyle(selected ? Color.green : Color.primary)
                            }
                            .buttonStyle(HoverPlain())
                        }
                    }
                }

                Divider()

                settingControlRow(L("Kết thúc vượt giới hạn tạm thời", "End temporary 100% override")) {
                    Picker("", selection: $settings.chargeLimitOverrideEndCondition) {
                        ForEach(ChargeLimitOverrideEndCondition.allCases) { cond in
                            Text(cond.title).tag(cond)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 215)
                }

                if power.chargeOverride?.isActive == true {
                    Divider()
                    HStack {
                        Text(L("Đang tạm vượt giới hạn để sạc đầy 100%.", "Temporarily charging past limit to 100%."))
                            .font(.system(size: 12))
                            .foregroundStyle(.orange)
                        Spacer()
                        Button(L("Khôi phục giới hạn", "Restore Limit")) {
                            power.cancelTemporaryChargeOverride()
                        }
                        .glassButton()
                    }
                } else {
                    Text(L("Bật/tắt nhanh Sạc 100% lần này, Chế độ nguồn điện thấp và xem pin trực tiếp ở biểu tượng pin Thanh Menu hoặc Tai thỏ → Hệ thống.",
                           "Quick toggles for 100% Top Up, Low Power Mode, and live battery status live in the Menu Bar battery popover and Notch → System."))
                        .noteText()
                }
            } else {
                Text(L("Máy Mac hoặc phiên bản macOS hiện tại chưa hỗ trợ API giới hạn sạc của PowerUI. Bạn vẫn có thể đặt cảnh báo mức pin 80% / 100% ở mục Cảnh báo.",
                       "This Mac or macOS version does not expose the PowerUI hardware charge limit API. You can still use custom 80% / 100% charge alerts in Alerts."))
                    .noteText()
            }
        }

        sectionCard(L("Tùy chọn nguồn & hiển thị", "Power & Display Preferences")) {
            settingToggleRow(L("Khôi phục độ sáng màn hình khi tắt Nguồn điện thấp", "Restore display brightness when disabling Low Power Mode"), isOn: $settings.restoreBrightnessOnLowPowerDisable)
            Divider()
            settingToggleRow(L("Hiển thị nhiệt độ theo độ °F (Fahrenheit)", "Show temperature in Fahrenheit (°F)"), isOn: $settings.useFahrenheit)
            Divider()
            settingToggleRow(
                L("Theo dõi ứng dụng tiêu tốn nhiều năng lượng", "Monitor top energy-consuming apps"),
                isOn: Binding(
                    get: { settings.showEnergyConsumers },
                    set: { power.setEnergyConsumersEnabled($0) }
                )
            )
            Divider()
            settingControlRow(L("Biểu đồ lịch sử pin 14 ngày", "14-Day Battery History Charts"), subtitle: L("Xem mức pin, nhiệt độ và thời gian dùng pin theo ngày.", "Inspect battery level, temperature, and daily usage trends.")) {
                Button {
                    BatteryHistoryWindow.shared.show()
                } label: {
                    Label(L("Mở biểu đồ", "Open Charts"), systemImage: "chart.xyaxis.line")
                }
                .glassButton()
            }
        }

        sectionCard(L("Bảo vệ an toàn · Giữ máy thức (Keep Awake)", "Keep Awake Preferences")) {
            let presets: [Int] = [15, 30, 45, 60, 90, 120, 180, 240, 360, 480, 720, 0]
            settingControlRow(L("Thời lượng mặc định", "Default duration"), subtitle: L("Áp dụng khi bấm Bắt đầu ở Tai thỏ hoặc Thanh Menu.", "Used when starting Keep Awake from the Notch or Menu Bar.")) {
                Picker("", selection: Binding(
                    get: { settings.keepAwakeDurationMinutes },
                    set: { mins in
                        let dur: KeepAwakeDuration = mins == 0 ? .indefinite : .minutes(mins)
                        settings.keepAwakeDuration = dur
                        if power.isKeepAwakeActive {
                            power.startKeepAwake(duration: dur)
                        }
                    }
                )) {
                    ForEach(presets, id: \.self) { mins in
                        let dur: KeepAwakeDuration = mins == 0 ? .indefinite : .minutes(mins)
                        Text(dur.title).tag(mins)
                    }
                }
                .labelsHidden()
                .frame(width: 175)
            }
            Divider()
            settingToggleRow(L("Tự dừng khi pin xuống dưới 10% (khi đang dùng pin)", "Stop automatically when battery drops below 10%"), isOn: $settings.keepAwakeStopOnLowBattery)
            Divider()
            settingToggleRow(L("Tự dừng khi máy ngủ hoặc tắt máy", "Stop when Mac goes to sleep or shuts down"), isOn: $settings.keepAwakeStopOnSleepOrShutdown)
            Divider()
            settingToggleRow(L("Cho phép trình bảo vệ màn hình chạy (chỉ ngăn máy ngủ)", "Allow screen saver (prevent system sleep only)"), isOn: $settings.keepAwakeAllowScreenSaver)
                .onChange(of: settings.keepAwakeAllowScreenSaver) {
                    power.restartKeepAwakeAssertionIfActive()
                }
            Text(L("Bật/tắt nhanh Giữ máy thức ở tab Công cụ trên Tai thỏ hoặc biểu tượng pin trên Thanh Menu.",
                   "Start or stop Keep Awake quickly from Notch → Tools or the Menu Bar battery icon."))
                .noteText()
        }
    }

    // MARK: 4. Cảnh báo (Hợp nhất trên Tai thỏ)

    @ViewBuilder
    private var alertsSection: some View {
        sectionCard(L("Cảnh báo Pin & Nguồn (hiển thị trên Tai thỏ)", "Battery & Power Alerts (Notch Banner)")) {
            settingToggleRow(L("Bật hệ thống cảnh báo pin & nguồn", "Enable battery & power alerts"), isOn: $settings.alertsEnabled)
            Divider()
            settingControlRow(L("Cường độ viền sáng cạnh màn hình", "Screen border glow intensity")) {
                Picker("", selection: $settings.screenEdgeGlowIntensity) {
                    ForEach(ScreenEdgeGlowIntensity.allCases) { i in Text(i.title).tag(i) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 220)
            }
            Divider()
            settingToggleRow(L("Cảnh báo khi thiết bị Bluetooth sắp hết pin", "Alert when Bluetooth accessory battery is low"), isOn: $settings.showBluetoothAlertNotifications)
            Divider()
            settingToggleRow(
                L("Tự động đóng thông báo pin mặc định của macOS", "Auto-dismiss default macOS battery alerts"),
                subtitle: L("Yêu cầu quyền Trợ năng.", "Requires Accessibility permission."),
                isOn: Binding(
                    get: { settings.dismissMacOSBatteryNotifications },
                    set: { power.setNotificationDismisserEnabled($0) }
                )
            )
        }

        sectionCard(L("Cắm sạc & Rút sạc", "Plugged In & Unplugged")) {
            powerSourceRow(title: L("Khi cắm sạc", "When charger plugged in"), config: $settings.pluggedInAlertConfig)
            Divider()
            powerSourceRow(title: L("Khi rút sạc", "When charger unplugged"), config: $settings.unpluggedAlertConfig)
        }

        sectionCard(L("Quy tắc cảnh báo mức Pin (%)", "Battery Level Alert Rules")) {
            ForEach($settings.alertRules) { $rule in
                VStack(alignment: .leading, spacing: 10) {
                    // Row 1: Enable + Name + Kind + Threshold + Test + Delete
                    HStack(spacing: 8) {
                        Toggle("", isOn: $rule.isEnabled)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)

                        TextField(L("Tên quy tắc", "Rule name"), text: $rule.name)
                            .textFieldStyle(.roundedBorder)
                            .frame(minWidth: 115, maxWidth: 165)

                        Picker("", selection: $rule.kind) {
                            ForEach(AlertKind.allCases) { k in Text(k.title).tag(k) }
                        }
                        .labelsHidden()
                        .frame(width: 138)

                        Stepper("\(rule.threshold)%", value: $rule.threshold, in: 5...100, step: 5)
                            .monospacedDigit()
                            .fixedSize()

                        Spacer(minLength: 4)

                        Button(L("Thử", "Test")) {
                            power.testAlertRule(rule)
                        }
                        .glassButton()

                        Button(role: .destructive) {
                            let id = rule.id
                            settings.alertRules.removeAll { $0.id == id }
                        } label: {
                            Image(systemName: "trash").foregroundStyle(.red)
                        }
                        .buttonStyle(.borderless)
                    }

                    // Row 2: Color presets + Sound picker + Sound preview
                    HStack(spacing: 10) {
                        Text(L("Màu:", "Color:")).font(.system(size: 11.5)).foregroundStyle(.secondary)
                        HStack(spacing: 5) {
                            ForEach(AlertColorPreset.allCases) { preset in
                                Button {
                                    rule.colorPreset = preset
                                } label: {
                                    Circle()
                                        .fill(preset.color)
                                        .frame(width: 15, height: 15)
                                        .overlay(Circle().strokeBorder(.white, lineWidth: rule.colorPreset == preset ? 2 : 0))
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        Spacer()

                        Text(L("Âm thanh:", "Sound:")).font(.system(size: 11.5)).foregroundStyle(.secondary)
                        Picker("", selection: $rule.sound) {
                            ForEach(AlertSoundOption.allCases) { s in Text(s.title).tag(s) }
                        }
                        .labelsHidden()
                        .frame(width: 165)

                        Button {
                            power.previewSound(rule.sound)
                        } label: {
                            Image(systemName: "speaker.wave.2.fill")
                        }
                        .buttonStyle(.borderless)
                        .help(L("Nghe thử âm thanh", "Preview sound"))
                    }

                    // Row 3: 3 cleanly spaced behavior checkboxes
                    HStack(spacing: 18) {
                        Toggle(L("Banner Tai thỏ", "Notch Banner"), isOn: $rule.showNotchAlert).toggleStyle(.checkbox)
                        Toggle(L("Viền sáng màn hình", "Edge Glow"), isOn: $rule.showScreenGlow).toggleStyle(.checkbox)
                        Toggle(L("Giữ tới khi đóng", "Persistent"), isOn: $rule.isPersistent).toggleStyle(.checkbox)
                        Spacer()
                    }
                    .font(.system(size: 12))
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.primary.opacity(0.045)))
            }

            Button {
                settings.alertRules.append(
                    AlertRule(
                        id: UUID(),
                        name: L("Mức pin 90%", "Battery 90%"),
                        kind: .chargedBattery,
                        threshold: 90,
                        isEnabled: true,
                        showNotchAlert: true,
                        showScreenGlow: false,
                        isPersistent: false,
                        sound: .softBell,
                        colorPreset: .green
                    )
                )
            } label: {
                Label(L("Thêm quy tắc cảnh báo", "Add Alert Rule"), systemImage: "plus.circle")
            }
            .glassButton()
        }

        sectionCard(L("Thông báo khác trên Tai thỏ", "Other Notch Notifications")) {
            settingToggleRow(L("Tai nghe / Thiết bị Bluetooth vừa kết nối", "Headphones / Bluetooth connected"), isOn: $showHeadphones)
            Divider()
            settingToggleRow(L("Mất mạng và có mạng lại", "Internet lost / back"), isOn: $showNetwork)
            Divider()
            settingToggleRow(L("\"Đã chép\" trên tai thỏ mỗi lần copy", "\"Copied\" banner on every copy"), isOn: $showCopyToast)
        }
    }

    private func powerSourceRow(title: String, config: Binding<PowerSourceAlertConfig>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            settingToggleRow(title, isOn: config.isEnabled)
            if config.wrappedValue.isEnabled {
                HStack(spacing: 12) {
                    Toggle(L("Banner Tai thỏ", "Notch Banner"), isOn: config.showNotchAlert)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 12))
                    Spacer()
                    Picker("", selection: config.sound) {
                        ForEach(AlertSoundOption.allCases) { s in Text(s.title).tag(s) }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                    Button {
                        power.previewSound(config.wrappedValue.sound)
                    } label: {
                        Image(systemName: "speaker.wave.2.fill")
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
    }

    // MARK: 4. Thiết bị Bluetooth

    @ViewBuilder
    private var devicesSection: some View {
        sectionCard(L("Thiết bị Bluetooth & Phụ kiện", "Bluetooth Devices & Accessories")) {
            settingToggleRow(
                L("Hiện thiết bị Bluetooth trong Popover Thanh Menu", "Show Bluetooth devices in Menu Bar Popover"),
                isOn: $settings.showBluetoothInPopover
            )
            Divider()
            HStack {
                Text(L("Sắp xếp ưu tiên thiết bị đang kết nối và pin thấp lên trước.", "Connected devices are sorted with lowest battery first."))
                    .noteText()
                Spacer()
                Button {
                    power.refreshBluetooth()
                } label: {
                    Label(L("Làm mới", "Refresh"), systemImage: "arrow.clockwise")
                }
                .glassButton()
            }

            if power.bluetoothDevices.isEmpty {
                Text(L("Chưa phát hiện thiết bị Bluetooth nào.", "No Bluetooth devices detected yet."))
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 12)
            } else {
                ForEach(power.bluetoothDevices) { dev in
                    let pref = settings.preference(for: dev.id)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Image(systemName: dev.resolvedSymbol)
                                .font(.system(size: 16))
                                .foregroundStyle(dev.isConnected ? .cyan : .secondary)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(dev.name).font(.system(size: 13, weight: .semibold))
                                HStack(spacing: 6) {
                                    Text(dev.isConnected ? L("Đang kết nối", "Connected") : L("Chưa kết nối", "Disconnected"))
                                        .foregroundStyle(dev.isConnected ? .green : .secondary)
                                    if let sub = dev.subBatterySummary {
                                        Text("· \(sub)").foregroundStyle(.secondary)
                                    }
                                }
                                .font(.system(size: 11))
                            }
                            Spacer()
                            if let pct = dev.displayPercentage {
                                Text("\(pct)%")
                                    .font(.system(size: 14, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(pct <= 20 ? .red : .green)
                            }
                            Button {
                                settings.togglePinDevice(dev.id)
                            } label: {
                                Label(
                                    pref.isPinnedToMenuBar ? L("Đã ghim", "Pinned") : L("Ghim", "Pin"),
                                    systemImage: pref.isPinnedToMenuBar ? "pin.fill" : "pin"
                                )
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(pref.isPinnedToMenuBar ? Color.teal : Color.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(pref.isPinnedToMenuBar ? Color.teal.opacity(0.16) : Color.primary.opacity(0.06)))
                            }
                            .buttonStyle(.plain)
                        }

                        HStack(spacing: 16) {
                            Toggle(L("Ẩn khỏi danh sách", "Hide"), isOn: Binding(
                                get: { pref.isHidden },
                                set: { var p = pref; p.isHidden = $0; settings.updatePreference(p) }
                            ))
                            .toggleStyle(.checkbox)

                            Toggle(L("Báo pin yếu", "Low alert"), isOn: Binding(
                                get: { pref.lowBatteryAlertEnabled },
                                set: { var p = pref; p.lowBatteryAlertEnabled = $0; settings.updatePreference(p) }
                            ))
                            .toggleStyle(.checkbox)

                            Spacer()

                            Stepper(L("Ngưỡng: \(pref.lowBatteryThreshold ?? 20)%", "Threshold: \(pref.lowBatteryThreshold ?? 20)%"), value: Binding(
                                get: { pref.lowBatteryThreshold ?? 20 },
                                set: { var p = pref; p.lowBatteryThreshold = $0; settings.updatePreference(p) }
                            ), in: 5...50, step: 5)
                            .monospacedDigit()
                        }
                        .font(.system(size: 11.5))
                    }
                    .padding(11)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
                }
            }
        }
    }

    // MARK: 7. Công cụ & Phím tắt

    @ViewBuilder
    private var toolsAndShortcutsSection: some View {
        sectionCard(L("Bộ nhớ tạm", "Clipboard")) {
            settingToggleRow(L("Nhấn ⌃ hai lần để bật / tắt Copy liên tục", "Press ⌃ twice to toggle Paste Stack"), isOn: $stackDoubleControl)
                .onChange(of: stackDoubleControl) { PasteStack.shared.refresh() }
            Divider()
            settingControlRow(L("Giữ lại", "Keep")) {
                Picker("", selection: $clipLimit) {
                    ForEach([20, 50, 100, 200], id: \.self) { n in Text(L("\(n) mục gần nhất", "Last \(n) items")).tag(n) }
                }
                .labelsHidden()
                .frame(width: 170)
                .onChange(of: clipLimit) { _, n in
                    guard let m = AppDelegate.shared?.model, m.clips.count > n else { return }
                    m.clips.removeLast(m.clips.count - n)
                }
            }
            Divider()
            settingToggleRow(L("Xem trước tên trang của liên kết", "Show link titles"), isOn: $linkPreview)
            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(L("Không ghi khi copy từ app", "Ignore copies from"))
                    Spacer()
                    Button(L("Thêm app…", "Add app…")) { addExcluded() }.glassButton()
                }
                ForEach(excluded, id: \.self) { id in
                    HStack(spacing: 8) {
                        if let icon = AppIcons.icon(id) { Image(nsImage: icon).resizable().frame(width: 18, height: 18) }
                        Text(appName(id)).font(.system(size: 12))
                        Spacer()
                        Button {
                            excluded.removeAll { $0 == id }
                            Prefs.clipExcluded = excluded
                        } label: { Image(systemName: "minus.circle").foregroundStyle(.red) }
                        .buttonStyle(.borderless)
                    }
                }
            }

            Divider()

            HStack(spacing: 10) {
                Button(L("Xuất bản sao lưu…", "Export backup…")) {
                    if let m = AppDelegate.shared?.model { ClipStore.exportBackup(m) }
                }
                .glassButton()
                Button(L("Nhập…", "Import…")) {
                    if let m = AppDelegate.shared?.model {
                        if let n = ClipStore.importBackup(m) { backupNote = L("Đã thêm \(n) mục", "Added \(n) items") }
                        else { backupNote = nil }
                    }
                }
                .glassButton()
                if let backupNote { Text(backupNote).font(.system(size: 11)).foregroundStyle(.green) }
            }
        }

        sectionCard(L("Di chuyển file (⌘X → ⌘V)", "Move files (⌘X → ⌘V)")) {
            settingToggleRow(
                L("Bật ⌘X rồi ⌘V để di chuyển file trong Finder", "Use ⌘X then ⌘V to move files in Finder"),
                subtitle: L("Chọn file trong Finder rồi bấm ⌘X để cắt, sang thư mục khác bấm ⌘V để di chuyển.", "Select files in Finder, press ⌘X to cut, then ⌘V in another folder to move."),
                isOn: $finderCutMove
            )
            .onChange(of: finderCutMove) { FileCutMove.shared.refresh() }
        }

        sectionCard(L("Phím tắt", "Shortcuts")) {
            ForEach(HotAction.allCases) { a in
                HStack(alignment: .center) {
                    Text(a.title).font(.system(size: 13))
                    Spacer()
                    KeyRecorder(action: a)
                }
                if a != HotAction.allCases.last { Divider() }
            }
            Text(L("Bấm vào ô rồi nhấn tổ hợp mới. ⌫ để tắt phím đó, Esc để huỷ.", "Click a box, then press new keys. ⌫ disables, Esc cancels."))
                .noteText()
        }
    }

    // MARK: 7. Thông tin app, Tác giả & Cập nhật

    @ViewBuilder
    private var updatesAndAppSection: some View {
        sectionCard(L("Thông tin ứng dụng & Tác giả", "App & Author Information")) {
            HStack(spacing: 14) {
                AppIconView(size: 52)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("Super Notch")
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                        Text("v\(AppInfo.version) (\(AppInfo.build))")
                            .font(.system(size: 11, weight: .semibold))
                            .monospacedDigit()
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                            .foregroundStyle(Color.accentColor)
                    }
                    Text(L("Biến tai thỏ MacBook thành trung tâm tiện ích, quản lý pin & thông báo đồng bộ.",
                           "Turns the MacBook notch into a compact hub for utilities, battery control & unified alerts."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(AppInfo.macOS) · \(AppInfo.chip)")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }

            Divider()

            contactInfoRow(
                icon: "person.fill",
                tint: .blue,
                label: L("Tác giả", "Author"),
                value: AppInfo.authorName
            )
            Divider()
            contactInfoRow(
                icon: "phone.fill",
                tint: .green,
                label: L("Số điện thoại", "Phone"),
                value: AppInfo.phone,
                copyID: "phone"
            )
            Divider()
            contactInfoRow(
                icon: "envelope.fill",
                tint: .orange,
                label: "Email",
                value: AppInfo.email,
                openURL: URL(string: "mailto:\(AppInfo.email)"),
                copyID: "email"
            )
            Divider()
            contactInfoRow(
                icon: "chevron.left.forwardslash.chevron.right",
                tint: .purple,
                label: "GitHub",
                value: "github.com/khuglog/super-notch",
                openURL: AppInfo.repoURL
            )
            Divider()
            contactInfoRow(
                icon: "doc.text.fill",
                tint: .teal,
                label: L("Giấy phép", "License"),
                value: L("Miễn phí · Mã nguồn mở (MIT)", "Free · Open source (MIT)")
            )
        }

        sectionCard(L("Cập nhật phần mềm", "Software Updates")) {
            settingControlRow(L("Tần suất tự kiểm tra", "Check automatically")) {
                Picker("", selection: $updateFreqRaw) {
                    ForEach(UpdateFrequency.allCases, id: \.rawValue) { f in Text(f.title).tag(f.rawValue) }
                }
                .labelsHidden()
                .frame(width: 155)
            }
            Divider()
            settingControlRow(L("Khi có bản mới", "When available")) {
                Picker("", selection: $updateModeRaw) {
                    ForEach(UpdateMode.allCases, id: \.rawValue) { m in Text(m.shortTitle).tag(m.rawValue) }
                }
                .labelsHidden()
                .frame(width: 155)
            }
            Divider()
            Button {
                AppDelegate.shared?.showUpdate()
            } label: {
                Label(L("Kiểm tra cập nhật ngay…", "Check for Updates Now…"), systemImage: "arrow.triangle.2.circlepath")
            }
            .glassButton(prominent: true)
        }

        sectionCard(L("Hỗ trợ & Chẩn đoán", "Support & Diagnostics")) {
            HStack(spacing: 10) {
                Button { AppDelegate.shared?.showTips(.start) } label: {
                    Label(L("Mẹo dùng", "Tips"), systemImage: "questionmark.circle")
                }.glassButton()

                Button { AppDelegate.shared?.showAbout() } label: {
                    Label(L("Cửa sổ Giới thiệu", "About Window"), systemImage: "info.circle")
                }.glassButton()

                Button { AppDelegate.shared?.showBug() } label: {
                    Label(L("Báo lỗi", "Report Bug"), systemImage: "ladybug")
                }.glassButton()

                Button { AppDelegate.shared?.copyDiag() } label: {
                    Label(L("Chép nhật ký", "Copy Log"), systemImage: "doc.on.doc")
                }.glassButton()
            }
        }
    }

    private func contactInfoRow(
        icon: String,
        tint: Color,
        label: String,
        value: String,
        openURL: URL? = nil,
        copyID: String? = nil
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(tint.opacity(0.14)))
            Text(label)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 12.5, weight: .medium))
                .textSelection(.enabled)
            if let openURL {
                Button {
                    NSWorkspace.shared.open(openURL)
                } label: {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.borderless)
                .help(L("Mở liên kết", "Open"))
            }
            if let copyID {
                let isCopied = copiedField == copyID
                Button {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(value, forType: .string)
                    ClipboardWatcher.shared?.ignore(pb.changeCount)
                    copiedField = copyID
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        if copiedField == copyID { copiedField = nil }
                    }
                } label: {
                    Image(systemName: isCopied ? "checkmark.circle.fill" : "doc.on.doc")
                        .font(.system(size: 12))
                        .foregroundStyle(isCopied ? Color.green : .secondary)
                }
                .buttonStyle(.borderless)
                .help(L("Sao chép", "Copy"))
            }
        }
    }

    // MARK: Reusable Layout Helpers

    @ViewBuilder
    private func sectionCard<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 12.5, weight: .semibold))
            content()
        }
        .font(.system(size: 13))
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard(cornerRadius: 14)
    }

    private func settingToggleRow(
        _ title: String,
        subtitle: String? = nil,
        isOn: Binding<Bool>,
        disabled: Bool = false
    ) -> some View {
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
                .disabled(disabled)
        }
        .opacity(disabled ? 0.55 : 1.0)
    }

    private func settingControlRow<Control: View>(
        _ title: String,
        subtitle: String? = nil,
        @ViewBuilder control: () -> Control
    ) -> some View {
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
            control()
        }
    }

    private var openModeNote: String {
        switch OpenMode(rawValue: openMode) ?? .both {
        case .hover: return L("Rê chuột lên tai thỏ là mở. Phím mở từng mục đang tắt.", "Hover opens the notch. Section shortcuts are off.")
        case .hotkey: return L("Chỉ mở bằng phím tắt. Kéo file thả lên tai thỏ vẫn mở Kệ file.", "Only shortcuts open the notch. File drop still opens Shelf.")
        case .both: return L("Rê chuột hay bấm phím tắt đều mở được.", "Hover or shortcuts both open the notch.")
        }
    }

    private func appName(_ id: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return id }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    private func addExcluded() {
        let p = NSOpenPanel()
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.allowedContentTypes = [.application]
        p.allowsMultipleSelection = true
        guard p.runModal() == .OK else { return }
        for u in p.urls {
            if let id = Bundle(url: u)?.bundleIdentifier, !excluded.contains(id) { excluded.append(id) }
        }
        Prefs.clipExcluded = excluded
    }

    private func relaunchApp() {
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
