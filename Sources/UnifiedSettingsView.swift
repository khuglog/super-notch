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
    case mouse
    case tools
    case app

    var id: String { rawValue }

    var title: String {
        switch self {
        case .notch: return L("Tai thỏ & Giao diện", "Notch & Appearance")
        case .menuBar: return L("Thanh Menu Pin", "Menu Bar")
        case .battery: return L("Pin & Sạc", "Battery & Charging")
        case .alerts: return L("Thông báo & Cảnh báo", "Notifications & Alerts")
        case .devices: return L("Thiết bị", "Devices")
        case .mouse: return L("Chuột & Cuộn", "Mouse & Scrolling")
        case .tools: return L("Tiện ích & Phím tắt", "Utilities & Shortcuts")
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
        case .mouse: return "computermouse.fill"
        case .tools: return "keyboard"
        case .app: return "info.circle.fill"
        }
    }

    var tint: Color { .accentColor }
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
    @ObservedObject private var perms = PermissionCenter.shared
    @ObservedObject private var captureSettings = CaptureSettings.shared
    @ObservedObject private var recordingSettings = RecordingSettings.shared
    @ObservedObject private var displaySettings = DisplaySettings.shared
    @ObservedObject private var displayManager = DisplayManager.shared
    @ObservedObject private var cleanerSettings = CleanerSettings.shared
    @ObservedObject private var handoff = HandoffCenter.shared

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
    @AppStorage("handoffClipboard") private var handoffClipboard = true
    @AppStorage("handoffNotifications") private var handoffNotifications = true
    @AppStorage("handoffDeviceAlerts") private var handoffDeviceAlerts = true
    @AppStorage("handoffAppActivity") private var handoffAppActivity = true
    @AppStorage("notchNotificationsEnabled") private var notchNotificationsEnabled = true
    @AppStorage("standardNotificationDuration") private var standardNotificationDuration = 4.0
    @AppStorage("keepActionableNotifications") private var keepActionableNotifications = true
    @AppStorage("actionableNotificationDuration") private var actionableNotificationDuration = 10.0
    @AppStorage("pauseBannerOnHover") private var pauseBannerOnHover = true
    @AppStorage("showCaptureNotifications") private var showCaptureNotifications = true
    @AppStorage("showTimerNotifications") private var showTimerNotifications = true
    @AppStorage("showDisplayOSDNotifications") private var showDisplayOSDNotifications = true
    @AppStorage("showColorNotifications") private var showColorNotifications = true
    @AppStorage("showUtilityNotifications") private var showUtilityNotifications = true
    @AppStorage("showPermissionNotifications") private var showPermissionNotifications = true
    @AppStorage("showUpdateNotifications") private var showUpdateNotifications = true
    @AppStorage("compactNotif.copy") private var compactNotifCopy = true
    @AppStorage("compactNotif.power") private var compactNotifPower = false
    @AppStorage("compactNotif.bluetooth") private var compactNotifBluetooth = false
    @AppStorage("compactNotif.displayOSD") private var compactNotifDisplayOSD = true
    @AppStorage("compactNotif.color") private var compactNotifColor = true
    @AppStorage("compactNotif.network") private var compactNotifNetwork = true
    @AppStorage("compactNotif.handoff") private var compactNotifHandoff = false
    @AppStorage("compactNotif.timer") private var compactNotifTimer = false
    @AppStorage("compactNotif.utility") private var compactNotifUtility = false
    @AppStorage("windowHotkeysEnabled") private var windowHotkeysEnabled = true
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
    @State private var showSingleWindowShortcuts = true
    @State private var showMultiWindowShortcuts = true

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 14) {
                    sectionHeader
                    if !perms.accessibilityTrusted && (router.section == .notch || router.section == .alerts || router.section == .tools) {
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
        .frame(minWidth: 780, maxWidth: .infinity, minHeight: 540, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            if defaultTab == "media" {
                defaultTab = "last"
            } else if let migrated = Tab.migrated(rawValue: defaultTab), migrated.rawValue != defaultTab {
                defaultTab = migrated.rawValue
            }
            perms.setInteractiveMonitoring(true)
        }
        .onDisappear {
            perms.setInteractiveMonitoring(false)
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
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 40)
            .padding(.bottom, 10)

            ForEach(SettingsSection.allCases) { item in
                let selected = router.section == item
                Button {
                    router.section = item
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(selected ? .white : .secondary)
                            .frame(width: 22, height: 22)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(selected ? Color.accentColor : Color.primary.opacity(0.08)))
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
                .buttonStyle(WindowRowButtonStyle(cornerRadius: 9))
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
            .buttonStyle(WindowRowButtonStyle(cornerRadius: 9))
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .frame(width: 224)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.primary.opacity(0.035))
        .ignoresSafeArea(.container, edges: .top)
    }

    private var sectionHeader: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.08))
                .frame(width: 30, height: 30)
                .overlay {
                    Image(systemName: router.section.symbol)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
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
        case .mouse: MouseScrollSettingsView()
        case .tools: toolsAndShortcutsSection
        case .app: updatesAndAppSection
        }
    }

    // MARK: Accessibility Helper

    private var accessibilityBanner: some View {
        sectionCard(L("Quyền Trợ năng (⌘X/⌘V, Cửa sổ, Tự đóng cảnh báo pin macOS)", "Accessibility Access (⌘X/⌘V, Windows, Auto-dismiss macOS battery alerts)")) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).padding(.top, 2)
                Text(perms.lastGrantHint ?? L("Đường dẫn: Cài đặt hệ thống → Quyền riêng tư & Bảo mật → Trợ năng → bật Super Notch. Nếu đã có trong danh sách mà chưa chạy, hãy dùng Đặt lại & cấp lại.",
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
                    Label(perms.isResettingAccessibility ? L("Đang đặt lại…", "Resetting…") : L("Đặt lại & cấp lại", "Reset & re-grant"), systemImage: "arrow.clockwise")
                }
                .glassButton()
                .disabled(perms.isResettingAccessibility)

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
                        ForEach(Tab.permanentTabs) { t in Text(t.title).tag(t.rawValue) }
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
                .onChange(of: showIdlePill) { AppDelegate.shared?.controller.syncPanelVisibility(immediateHide: true) }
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
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(WindowRowButtonStyle(cornerRadius: 8))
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
                            colors: [Color(white: 0.14), Color(white: 0.08)],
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
                        Image(systemName: dev.resolvedSymbol).foregroundStyle(dev.isConnected ? .primary : .secondary).frame(width: 20)
                        Text(dev.name).font(.system(size: 13, weight: .medium))
                        Text(dev.isConnected ? dev.formattedPercentage : L("Ngắt kết nối", "Offline"))
                            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            settings.movePinnedDevice(id: dev.id, direction: -1, allDevices: power.bluetoothDevices)
                        } label: { Image(systemName: "arrow.up") }
                        .buttonStyle(WindowIconButtonStyle(size: 24))
                        .help(L("Đưa thiết bị lên trên", "Move device up"))
                        .disabled(index == 0)

                        Button {
                            settings.movePinnedDevice(id: dev.id, direction: 1, allDevices: power.bluetoothDevices)
                        } label: { Image(systemName: "arrow.down") }
                        .buttonStyle(WindowIconButtonStyle(size: 24))
                        .help(L("Đưa thiết bị xuống dưới", "Move device down"))
                        .disabled(index == pinned.count - 1)

                        Button {
                            settings.togglePinDevice(dev.id)
                        } label: {
                            Image(systemName: "pin.slash.fill")
                        }
                        .buttonStyle(WindowIconButtonStyle(size: 24, destructive: true))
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
                            }
                            .buttonStyle(WindowChipStyle(selected: selected, tint: .green))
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
                } else if let limit = power.calibratingChargeLimit {
                    Divider()
                    Label {
                        Text(L("macOS đang tạm sạc đầy 100% để hiệu chỉnh lại bộ đo pin. Giới hạn \(limit)% sẽ tự bật lại khi hiệu chỉnh xong, không cần làm gì thêm.",
                               "macOS is temporarily charging to 100% to recalibrate the battery gauge. The \(limit)% limit resumes on its own once it finishes; no action needed."))
                            .monospacedDigit()
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "gauge.with.dots.needle.67percent")
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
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
            Text(L("Bật/tắt nhanh Giữ máy thức ở tab Hẹn giờ trên Tai thỏ hoặc biểu tượng pin trên Thanh Menu.",
                   "Start or stop Keep Awake quickly from Notch → Timer or the Menu Bar battery icon."))
                .noteText()
        }
    }

    // MARK: 4. Thông báo & Cảnh báo (Hợp nhất trên Tai thỏ)

    @ViewBuilder
    private var alertsSection: some View {
        sectionCard(L("Hiển thị & Thời gian thông báo trên Tai thỏ", "Notch Notification Behavior & Timing")) {
            settingToggleRow(
                L("Bật thông báo trên Tai thỏ", "Enable Notch notifications"),
                subtitle: L("Tắt tuỳ chọn này sẽ tạm ẩn toàn bộ banner thông báo thả xuống từ Tai thỏ.",
                          "Turning this off silences all notification banners dropping from the Notch."),
                isOn: $notchNotificationsEnabled
            )

            Divider()

            settingControlRow(
                L("Thời gian hiển thị thông báo thường", "Standard notification duration"),
                subtitle: L("Áp dụng cho thông báo đã chép, kết nối Bluetooth, mạng, sạc pin, tải về…",
                          "Applies to copy toasts, Bluetooth, network, charging, downloads, etc.")
            ) {
                HStack(spacing: 6) {
                    ForEach([2.0, 4.0, 6.0, 10.0], id: \.self) { sec in
                        Button {
                            standardNotificationDuration = sec
                        } label: {
                            Text("\(Int(sec))s").monospacedDigit()
                        }
                        .buttonStyle(WindowChipStyle(selected: abs(standardNotificationDuration - sec) < 0.05, tint: .orange, compact: true))
                    }
                    Stepper(value: $standardNotificationDuration, in: 1.5...15.0, step: 0.5) {
                        Text(String(format: "%.1fs", standardNotificationDuration))
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .frame(width: 40, alignment: .trailing)
                    }
                }
            }
            .disabled(!notchNotificationsEnabled)
            .opacity(notchNotificationsEnabled ? 1 : 0.48)

            Divider()

            settingToggleRow(
                L("Giữ thông báo cần thao tác cho đến khi bấm hoặc đóng", "Keep actionable notifications until clicked or dismissed"),
                subtitle: L("Ảnh vừa chụp, video vừa quay, tệp thừa sau khi xoá app, Handoff, nhắc cấp quyền và bản cập nhật mới.",
                          "Screenshots, recordings, app leftovers, Handoff activity, permission prompts, and app updates."),
                isOn: $keepActionableNotifications,
                disabled: !notchNotificationsEnabled
            )

            if !keepActionableNotifications {
                Divider()
                settingControlRow(
                    L("Thời gian hiển thị thông báo cần thao tác", "Actionable notification duration"),
                    subtitle: L("Tự đóng sau thời gian này nếu bạn không tương tác.",
                              "Auto-dismisses after this duration when not interacted with.")
                ) {
                    HStack(spacing: 6) {
                        ForEach([6.0, 10.0, 15.0, 30.0], id: \.self) { sec in
                            Button {
                                actionableNotificationDuration = sec
                            } label: {
                                Text("\(Int(sec))s").monospacedDigit()
                            }
                            .buttonStyle(WindowChipStyle(selected: abs(actionableNotificationDuration - sec) < 0.05, tint: .orange, compact: true))
                        }
                        Stepper(value: $actionableNotificationDuration, in: 3.0...60.0, step: 1.0) {
                            Text("\(Int(actionableNotificationDuration))s")
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .frame(width: 38, alignment: .trailing)
                        }
                    }
                }
                .disabled(!notchNotificationsEnabled)
                .opacity(notchNotificationsEnabled ? 1 : 0.48)
            }

            Divider()

            settingToggleRow(
                L("Giữ thông báo khi đang rê chuột vào", "Pause auto-dismiss while hovering"),
                subtitle: L("Tạm dừng đếm ngược đóng thông báo khi con trỏ nằm trên banner.",
                          "Pauses the dismiss timer whenever the pointer hovers over the banner."),
                isOn: $pauseBannerOnHover,
                disabled: !notchNotificationsEnabled
            )

            Divider()

            HStack(spacing: 8) {
                Button {
                    AppDelegate.shared?.model.showTransient(
                        .message(
                            symbol: "bell.badge.fill",
                            title: L("Thông báo thử nghiệm", "Sample Notification"),
                            detail: L("Tự ẩn sau \(String(format: "%.1f", standardNotificationDuration)) giây",
                                      "Auto-dismisses in \(String(format: "%.1f", standardNotificationDuration))s")
                        ),
                        bypassFilter: true
                    )
                } label: {
                    Label(L("Thử thông báo thường", "Test Standard"), systemImage: "bell.fill")
                }
                .glassButton()

                Button {
                    let previewRel = AppDelegate.shared?.updater.available
                        ?? Updater.Release(tag_name: "v\(AppInfo.version)", html_url: AppInfo.repoURL, body: nil, assets: [])
                    AppDelegate.shared?.model.showUpdateBanner(previewRel, bypassFilter: true)
                } label: {
                    Label(L("Thử thông báo thao tác", "Test Actionable"), systemImage: "hand.tap.fill")
                }
                .glassButton()

                Button {
                    let sample = ClipItem(
                        kind: .text(L("Nội dung mẫu · Rê chuột lên tai thỏ để mở rộng", "Sample copied text · Hover notch to expand")),
                        sourceID: Bundle.main.bundleIdentifier,
                        sourceName: "Super Notch"
                    )
                    AppDelegate.shared?.model.showTransient(.copied(sample, stackIndex: nil), bypassFilter: true)
                } label: {
                    Label(L("Thử Copy", "Test Copy"), systemImage: "doc.on.clipboard.fill")
                }
                .glassButton()

                Spacer(minLength: 0)
            }
        }

        sectionCard(L("Bật / Tắt & Kiểu hiển thị từng loại thông báo", "Notification Categories & Display Style")) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Kiểu hiển thị nhanh", "Quick display preset"))
                        .font(.system(size: 13, weight: .semibold))
                    Text(L("Dạng Gọn chỉ kéo dài hai bên tai thỏ như trình phát nhạc. Rê chuột vào thông báo Đã chép dạng gọn sẽ tự mở rộng nút thao tác.",
                           "Compact extends horizontally beside the notch like Now Playing. Hovering a compact Copied pill expands full quick actions."))
                        .noteText()
                }
                Spacer(minLength: 8)
                HStack(spacing: 5) {
                    let allBanner = !compactNotifCopy && !compactNotifPower && !compactNotifBluetooth && !compactNotifDisplayOSD && !compactNotifColor && !compactNotifNetwork && !compactNotifHandoff && !compactNotifTimer && !compactNotifUtility
                    let smartDefault = compactNotifCopy && !compactNotifPower && !compactNotifBluetooth && compactNotifDisplayOSD && compactNotifColor && compactNotifNetwork && !compactNotifHandoff && !compactNotifTimer && !compactNotifUtility
                    let maxCompact = compactNotifCopy && compactNotifPower && compactNotifBluetooth && compactNotifDisplayOSD && compactNotifColor && compactNotifNetwork && compactNotifHandoff && compactNotifTimer && compactNotifUtility
                    Button(L("Tất cả Banner", "All Banner")) {
                        applyCompactPreset(all: false)
                    }
                    .buttonStyle(WindowChipStyle(selected: allBanner, compact: true))

                    Button(L("Thông minh", "Smart Default")) {
                        compactNotifCopy = true
                        compactNotifPower = false
                        compactNotifBluetooth = false
                        compactNotifDisplayOSD = true
                        compactNotifColor = true
                        compactNotifNetwork = true
                        compactNotifHandoff = false
                        compactNotifTimer = false
                        compactNotifUtility = false
                    }
                    .buttonStyle(WindowChipStyle(selected: smartDefault, compact: true))

                    Button(L("Tối đa Gọn", "Max Compact")) {
                        applyCompactPreset(all: true)
                    }
                    .buttonStyle(WindowChipStyle(selected: maxCompact, compact: true))
                }
            }
            .disabled(!notchNotificationsEnabled)
            .opacity(notchNotificationsEnabled ? 1 : 0.48)

            Divider()

            notificationCategoryRow(
                L("\"Đã chép / Đã cắt\" (⌘C / ⌘X)", "\"Copied / Cut\" (⌘C / ⌘X)"),
                subtitle: L("Dạng gọn ôm hai bên tai thỏ. Rê chuột vào Đã chép để bung nút Ghim, Dịch, Xoá.", "Compact extends beside the notch. Hover Copied pill to expand Pin, Translate & Delete."),
                isOn: $showCopyToast,
                compactStyle: $compactNotifCopy,
                disabled: !notchNotificationsEnabled
            )
            Divider()
            notificationCategoryRow(
                L("Cắm sạc & Rút sạc", "Charger plugged in & unplugged"),
                subtitle: L("Bật/tắt riêng ở mục Cắm sạc & Rút sạc bên dưới.", "Toggle individually in Plugged In & Unplugged below."),
                isOn: nil,
                compactStyle: $compactNotifPower,
                disabled: !notchNotificationsEnabled
            )
            Divider()
            notificationCategoryRow(
                L("Tai nghe / Thiết bị Bluetooth vừa kết nối", "Headphones / Bluetooth connected"),
                isOn: $showHeadphones,
                compactStyle: $compactNotifBluetooth,
                disabled: !notchNotificationsEnabled
            )
            Divider()
            notificationCategoryRow(
                L("Thanh độ sáng / loa màn hình rời (OSD)", "External display brightness / volume OSD"),
                isOn: $showDisplayOSDNotifications,
                compactStyle: $compactNotifDisplayOSD,
                disabled: !notchNotificationsEnabled
            )
            Divider()
            notificationCategoryRow(
                L("Lấy mã màu (Color Picker)", "Color Picker code copied"),
                isOn: $showColorNotifications,
                compactStyle: $compactNotifColor,
                disabled: !notchNotificationsEnabled
            )
            Divider()
            notificationCategoryRow(
                L("Mất mạng và có mạng lại", "Internet lost / back"),
                isOn: $showNetwork,
                compactStyle: $compactNotifNetwork,
                disabled: !notchNotificationsEnabled
            )
            Divider()
            notificationCategoryRow(
                L("Thông báo Handoff trên Tai thỏ", "Handoff notifications on Notch"),
                isOn: $handoffNotifications,
                compactStyle: $compactNotifHandoff,
                disabled: !notchNotificationsEnabled
            )
            Divider()
            settingToggleRow(L("Handoff & Bộ nhớ tạm chung (copy từ iPhone / iPad)", "Handoff & Universal Clipboard (copy from iPhone / iPad)"), isOn: $handoffClipboard, disabled: !notchNotificationsEnabled)
            Divider()
            settingToggleRow(
                L("Thiết bị Continuity (Camera iPhone, Sidecar, Phản chiếu)", "Continuity devices (iPhone Camera, Sidecar, Mirroring)"),
                isOn: $handoffDeviceAlerts,
                disabled: !notchNotificationsEnabled || !handoffNotifications
            )
            Divider()
            settingToggleRow(
                L("Ứng dụng Handoff đang mở trên iPhone / iPad (cần Trợ năng)", "Active Handoff app on iPhone / iPad (needs Accessibility)"),
                isOn: $handoffAppActivity,
                disabled: !notchNotificationsEnabled || !handoffNotifications
            )
            .onChange(of: handoffNotifications) { HandoffCenter.shared.refreshObservers() }
            .onChange(of: handoffAppActivity) { HandoffCenter.shared.refreshObservers() }
            Divider()
            notificationCategoryRow(
                L("Hết giờ đếm ngược", "Countdown timer finished"),
                isOn: $showTimerNotifications,
                compactStyle: $compactNotifTimer,
                disabled: !notchNotificationsEnabled
            )
            Divider()
            notificationCategoryRow(
                L("Tiện ích khác (Tải về, Copy liên tục, Di chuyển file, Dọn dẹp)", "Utilities (Downloads, Paste Stack, File Move, Cleaner)"),
                isOn: $showUtilityNotifications,
                compactStyle: $compactNotifUtility,
                disabled: !notchNotificationsEnabled
            )
            Divider()
            settingToggleRow(L("Bản cập nhật phần mềm mới", "New software update available"), isOn: $showUpdateNotifications, disabled: !notchNotificationsEnabled)
            Divider()
            settingToggleRow(L("Ảnh vừa chụp & Video vừa quay", "Screenshots & finished recordings"), isOn: $showCaptureNotifications, disabled: !notchNotificationsEnabled)
            Divider()
            settingToggleRow(L("Tệp thừa khi xoá ứng dụng", "App trash leftover notifications"), isOn: $cleanerSettings.watchAppTrashLeftovers, disabled: !notchNotificationsEnabled)
            Divider()
            settingToggleRow(L("Nhắc cấp quyền hệ thống khi thiếu", "Missing system permission prompts"), isOn: $showPermissionNotifications, disabled: !notchNotificationsEnabled)
        }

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
                            Image(systemName: "trash")
                        }
                        .buttonStyle(WindowIconButtonStyle(size: 24, destructive: true))
                        .help(L("Xoá quy tắc cảnh báo", "Delete alert rule"))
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
                                .buttonStyle(HoverPlain(scale: 1.06))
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
                        .buttonStyle(WindowIconButtonStyle(size: 24))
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
                    .buttonStyle(WindowIconButtonStyle(size: 24))
                    .help(L("Nghe thử âm thanh cảnh báo", "Preview alert sound"))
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
                                .foregroundStyle(dev.isConnected ? .primary : .secondary)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(dev.name).font(.system(size: 13, weight: .semibold))
                                HStack(spacing: 6) {
                                    Text(dev.isConnected ? L("Đang kết nối", "Connected") : L("Chưa kết nối", "Disconnected"))
                                        .foregroundStyle(dev.isConnected ? .green : .secondary)
                                    if let sub = dev.subBatterySummary {
                                        Text("· \(sub)").monospacedDigit().foregroundStyle(.secondary)
                                    }
                                }
                                .font(.system(size: 11))
                            }
                            Spacer()
                            if let pct = dev.displayPercentage {
                                Text("\(pct)%")
                                    .font(.system(size: 14, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(NotchPalette.batteryColor(percent: pct, onNotch: false))
                            }
                            Button {
                                settings.togglePinDevice(dev.id)
                            } label: {
                                Label(
                                    pref.isPinnedToMenuBar ? L("Đã ghim", "Pinned") : L("Ghim", "Pin"),
                                    systemImage: pref.isPinnedToMenuBar ? "pin.fill" : "pin"
                                )
                            }
                            .buttonStyle(WindowChipStyle(selected: pref.isPinnedToMenuBar, compact: true))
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

        sectionCard(L("Thiết bị Handoff & Continuity (iCloud)", "Handoff & Continuity Devices (iCloud)")) {
            HStack(spacing: 8) {
                Text(L("Tự nhận iPhone / iPad cùng tài khoản iCloud khi copy (Universal Clipboard), dùng Camera Continuity, Sidecar hoặc Phản chiếu iPhone.",
                       "Detects iPhone / iPad on the same iCloud account for Universal Clipboard, Continuity Camera, Sidecar, and iPhone Mirroring."))
                    .noteText()
                Spacer(minLength: 8)
                Button {
                    HandoffCenter.openSystemHandoffSettings()
                } label: {
                    Label(L("Cài đặt Handoff…", "Handoff Settings…"), systemImage: "gearshape")
                }
                .glassButton()
                Button {
                    handoff.refreshDevices()
                } label: {
                    Label(L("Làm mới", "Refresh"), systemImage: "arrow.clockwise")
                }
                .glassButton()
            }

            if handoff.nearbyDevices.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Chưa phát hiện thiết bị Continuity Camera / Sidecar đang hoạt động.", "No active Continuity Camera / Sidecar devices detected right now."))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(L("Universal Clipboard (copy từ iPhone / iPad) vẫn tự động hoạt động miễn hai máy dùng chung iCloud, bật Wi-Fi và Bluetooth.",
                           "Universal Clipboard (copy from iPhone / iPad) still works automatically whenever devices share the same iCloud account with Wi-Fi and Bluetooth on."))
                        .noteText()
                }
                .padding(.vertical, 8)
            } else {
                ForEach(handoff.nearbyDevices) { dev in
                    HStack(spacing: 10) {
                        Image(systemName: dev.kind.symbol)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(HandoffCenter.accentColor)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(HandoffCenter.accentColor.opacity(0.14)))
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(dev.name).font(.system(size: 13, weight: .semibold))
                                Text(dev.kind.displayLabel)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Color.primary.opacity(0.08)))
                                    .foregroundStyle(.secondary)
                            }
                            HStack(spacing: 6) {
                                if dev.hasCamera { handoffBadge(L("Camera", "Camera"), active: dev.isCameraInUse) }
                                if dev.hasMicrophone { handoffBadge(L("Micro", "Mic"), active: false) }
                                if dev.isSidecar { handoffBadge("Sidecar", active: true) }
                                if dev.isWired { handoffBadge(L("Có dây", "Wired"), active: false) }
                            }
                        }
                        Spacer()
                        if dev.isCameraInUse {
                            Text(L("Đang dùng", "In Use"))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.green)
                        } else {
                            Text(L("Sẵn sàng", "Ready"))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(11)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
                }
            }
        }
    }

    private func handoffBadge(_ text: String, active: Bool) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(active ? HandoffCenter.accentColor.opacity(0.2) : Color.primary.opacity(0.07)))
            .foregroundStyle(active ? HandoffCenter.accentColor : .secondary)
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
                        } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(WindowIconButtonStyle(size: 24, destructive: true))
                        .help(L("Xoá khỏi danh sách bỏ qua", "Remove from ignore list"))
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
                if let backupNote { Text(backupNote).font(.system(size: 11)).monospacedDigit().foregroundStyle(.green) }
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

        captureSettingsCard

        recordingSettingsCard

        displaySettingsCard

        cleanerSettingsCard

        sectionCard(L("Phím tắt chung & Chụp / Quay", "General & Capture Shortcuts")) {
            ForEach(HotAction.generalActions) { a in
                HStack(alignment: .center) {
                    Text(a.title).font(.system(size: 13))
                    Spacer()
                    KeyRecorder(action: a)
                }
                if a != HotAction.generalActions.last { Divider() }
            }
            Text(L("Bấm vào ô rồi nhấn tổ hợp mới. ⌫ để tắt phím đó, Esc để huỷ.", "Click a box, then press new keys. ⌫ disables, Esc cancels."))
                .noteText()
        }

        sectionCard(L("Phím tắt sắp xếp cửa sổ", "Window Management Shortcuts")) {
            HStack(spacing: 10) {
                Toggle(isOn: $windowHotkeysEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Bật phím tắt sắp xếp cửa sổ toàn hệ thống", "Enable global window management shortcuts"))
                            .font(.system(size: 13))
                        Text(L("Yêu cầu quyền Trợ năng. Mặc định dùng tổ hợp ⌃⌥ + phím mũi tên / chữ / số.",
                               "Requires Accessibility permission. Uses ⌃⌥ + arrows / letters / numbers by default."))
                            .noteText()
                    }
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .onChange(of: windowHotkeysEnabled) { HotkeyCenter.registerAll() }

                Spacer(minLength: 8)

                Button(L("Đặt lại mặc định", "Reset Defaults")) {
                    HotkeyCenter.resetWindowActions()
                }
                .glassButton()
            }

            Divider()

            DisclosureGroup(isExpanded: $showSingleWindowShortcuts) {
                VStack(spacing: 8) {
                    ForEach(HotAction.singleWindowActions) { a in
                        HStack(alignment: .center) {
                            Text(a.title).font(.system(size: 12.5))
                            Spacer()
                            KeyRecorder(action: a)
                        }
                        if a != HotAction.singleWindowActions.last { Divider() }
                    }
                }
                .padding(.top, 8)
            } label: {
                Text(L("Cửa sổ đang dùng (\(HotAction.singleWindowActions.count))",
                       "Current Window (\(HotAction.singleWindowActions.count))"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .monospacedDigit()
            }

            Divider()

            DisclosureGroup(isExpanded: $showMultiWindowShortcuts) {
                VStack(spacing: 8) {
                    ForEach(HotAction.multiWindowActions) { a in
                        HStack(alignment: .center) {
                            Text(a.title).font(.system(size: 12.5))
                            Spacer()
                            KeyRecorder(action: a)
                        }
                        if a != HotAction.multiWindowActions.last { Divider() }
                    }
                }
                .padding(.top, 8)
            } label: {
                Text(L("Xếp nhiều cửa sổ (\(HotAction.multiWindowActions.count))",
                       "Arrange Multiple Windows (\(HotAction.multiWindowActions.count))"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .monospacedDigit()
            }
        }

        permissionsDashboardCard
    }

    @ViewBuilder
    private var captureSettingsCard: some View {
        sectionCard(L("Chụp màn hình", "Screenshot Capture")) {
            settingToggleRow(
                L("Đồng bộ với Chụp màn hình hệ thống (⌘⇧3 / ⌘⇧4 / ⌘⇧5)", "Sync with macOS System Screenshots (⌘⇧3 / ⌘⇧4 / ⌘⇧5)"),
                subtitle: L("Tự nhận ảnh chụp macOS lên thanh công cụ Tai thỏ (Sửa / Ghim / Kệ) và đồng bộ thư mục lưu, định dạng, bóng đổ.",
                          "Automatically shows macOS screenshots on the Notch toolbar (Edit / Pin / Shelf) and syncs folder, format & shadow."),
                isOn: $captureSettings.syncWithSystemScreenshots
            )

            Divider()

            settingControlRow(
                L("Thư mục lưu ảnh", "Save location"),
                subtitle: captureSettings.saveDirectoryURL.path
            ) {
                HStack(spacing: 6) {
                    Button(L("Chọn…", "Choose…")) {
                        let p = NSOpenPanel()
                        p.canChooseFiles = false
                        p.canChooseDirectories = true
                        p.canCreateDirectories = true
                        p.directoryURL = captureSettings.saveDirectoryURL
                        if p.runModal() == .OK, let u = p.url {
                            captureSettings.saveDirectoryPath = u.path
                        }
                    }
                    .glassButton()

                    Button(L("Mở", "Open")) {
                        NSWorkspace.shared.open(captureSettings.saveDirectoryURL)
                    }
                    .glassButton()
                }
            }

            Divider()

            settingControlRow(L("Định dạng file ảnh", "Image format")) {
                Picker("", selection: $captureSettings.imageFormat) {
                    ForEach(CaptureFormat.allCases) { f in Text(f.title).tag(f) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 190)
            }

            Divider()

            settingControlRow(L("Hẹn giờ mặc định (Toàn màn hình)", "Default timer (Full screen)")) {
                Picker("", selection: $captureSettings.delaySeconds) {
                    Text(L("Tắt", "Off")).tag(0)
                    Text("3s").tag(3)
                    Text("5s").tag(5)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 190)
            }

            Divider()

            settingToggleRow(L("Tự sao chép vào Bộ nhớ tạm", "Auto-copy to Clipboard"), isOn: $captureSettings.autoCopyToClipboard)
            Divider()
            settingToggleRow(L("Tự lưu và thêm vào Kệ file", "Auto-save and add to Shelf"), isOn: $captureSettings.autoAddToShelf)
            Divider()
            settingToggleRow(L("Mở thẳng Trình chỉnh sửa sau khi chụp", "Open Editor immediately after capture"), isOn: $captureSettings.openEditorDirectly)
            Divider()
            settingToggleRow(L("Chụp kèm bóng đổ cửa sổ", "Include window shadow"), isOn: $captureSettings.windowShadow)
            Divider()
            settingToggleRow(L("Chụp kèm con trỏ chuột", "Include mouse cursor"), isOn: $captureSettings.includeCursor)
            Divider()
            settingToggleRow(L("Phát âm thanh khi chụp", "Play shutter sound"), isOn: $captureSettings.playShutterSound)
        }
        .onAppear { captureSettings.syncFromSystemPreferences() }
    }

    @ViewBuilder
    private var recordingSettingsCard: some View {
        sectionCard(L("Quay màn hình", "Screen Recording")) {
            settingControlRow(
                L("Thư mục lưu video", "Save location"),
                subtitle: recordingSettings.saveDirectoryURL.path
            ) {
                HStack(spacing: 6) {
                    Button(L("Chọn…", "Choose…")) {
                        let p = NSOpenPanel()
                        p.canChooseFiles = false
                        p.canChooseDirectories = true
                        p.canCreateDirectories = true
                        p.directoryURL = recordingSettings.saveDirectoryURL
                        if p.runModal() == .OK, let u = p.url {
                            recordingSettings.saveDirectoryPath = u.path
                        }
                    }
                    .glassButton()

                    Button(L("Mở", "Open")) {
                        NSWorkspace.shared.open(recordingSettings.saveDirectoryURL)
                    }
                    .glassButton()
                }
            }

            Divider()

            settingControlRow(L("Bộ mã hoá phần cứng", "Hardware codec")) {
                Picker("", selection: $recordingSettings.codec) {
                    ForEach(RecordingCodec.allCases) { c in Text(c.title).tag(c) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 210)
            }

            Divider()

            settingControlRow(L("Tần số khung hình", "Frame rate")) {
                Picker("", selection: $recordingSettings.fps) {
                    ForEach(RecordingFPS.allCases) { f in Text(f.title).tag(f) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 190)
            }

            Divider()

            settingControlRow(L("Đếm ngược (Toàn màn hình)", "Countdown (Full screen)")) {
                Picker("", selection: $recordingSettings.countdownSeconds) {
                    Text(L("Tắt", "Off")).tag(0)
                    Text("3s").tag(3)
                    Text("5s").tag(5)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 190)
            }

            Divider()

            settingToggleRow(L("Thu âm thanh hệ thống (ScreenCaptureKit)", "Capture system audio (ScreenCaptureKit)"), isOn: $recordingSettings.captureSystemAudio)
            Divider()
            settingToggleRow(L("Thu âm từ Micro", "Capture microphone"), isOn: $recordingSettings.captureMicrophone)
            Divider()
            settingToggleRow(L("Hiển thị con trỏ chuột", "Show mouse cursor"), isOn: $recordingSettings.showCursor)
            Divider()
            settingToggleRow(L("Hiện khung Webcam nổi khi quay", "Show floating Webcam overlay"), isOn: $recordingSettings.showWebcam)

            if recordingSettings.showWebcam {
                Divider()
                settingControlRow(L("Kích thước & khung Webcam", "Webcam size & shape")) {
                    HStack(spacing: 8) {
                        Picker("", selection: $recordingSettings.webcamSize) {
                            ForEach(WebcamSize.allCases) { s in Text(s.title).tag(s) }
                        }
                        .labelsHidden()
                        .frame(width: 96)

                        Picker("", selection: $recordingSettings.webcamShape) {
                            ForEach(WebcamShape.allCases) { sh in Text(sh.title).tag(sh) }
                        }
                        .labelsHidden()
                        .frame(width: 108)
                    }
                }
            }

            Divider()
            settingToggleRow(L("Hiệu ứng vòng tròn khi click chuột", "Click ripple highlight"), isOn: $recordingSettings.showClickHighlight)
            Divider()
            settingToggleRow(
                L("Hiển thị phím tắt đang bấm (Keystroke HUD)", "Keystroke HUD overlay"),
                subtitle: L("Chỉ hiện các tổ hợp phím & phím chức năng, cần quyền Trợ năng.", "Displays modifier shortcuts & special keys only; needs Accessibility."),
                isOn: $recordingSettings.showKeystrokes
            )
            Divider()
            settingToggleRow(L("Tự thêm video mới vào Kệ file", "Auto-add finished recordings to Shelf"), isOn: $recordingSettings.autoAddToShelf)
            Divider()
            settingToggleRow(L("Mở thẳng trình cắt & xuất GIF sau khi dừng", "Open Trim & GIF editor after stopping"), isOn: $recordingSettings.openEditorAfterStop)
        }
    }

    @ViewBuilder
    var displaySettingsCard: some View {
        sectionCard(L("Màn hình & Hiển thị (BetterDisplay)", "Displays & BetterDisplay Controls")) {
            settingToggleRow(
                L("Điều khiển phần cứng màn hình rời qua DDC/CI", "Hardware DDC/CI control for external monitors"),
                subtitle: L("Cho phép chỉnh độ sáng, loa, độ tương phản và ngõ vào qua cáp USB-C / HDMI / DisplayPort.",
                          "Enables brightness, volume, contrast and input switching over USB-C / HDMI / DisplayPort."),
                isOn: $displaySettings.enableDDC
            )

            Divider()

            settingToggleRow(
                L("Đồng bộ phím sáng bàn phím cho màn hình rời dưới con trỏ", "Sync brightness keys to external display under pointer"),
                subtitle: perms.accessibilityTrusted
                    ? L("Khi con trỏ chuột đang ở màn hình rời, phím sáng F1/F2 chỉnh trực tiếp màn hình đó.",
                        "When the cursor is on an external monitor, brightness keys adjust that display.")
                    : L("Yêu cầu quyền Trợ năng để bắt phím sáng phần cứng.",
                        "Requires Accessibility access to intercept hardware brightness keys."),
                isOn: $displaySettings.syncBrightnessKeysToExternal
            )

            Divider()

            settingToggleRow(
                L("Mặc định chỉ hiển thị độ phân giải HiDPI", "Filter to HiDPI resolutions by default"),
                isOn: $displaySettings.preferHiDPIOnly
            )

            Divider()

            settingControlRow(
                L("Giới hạn Giảm sáng sâu tối đa", "Max Extra Dim depth"),
                subtitle: L("Lớp phủ chỉ làm tối hiển thị, tự loại khỏi ảnh chụp & video.",
                          "Software dim overlay is automatically excluded from captures & recordings.")
            ) {
                Picker("", selection: $displaySettings.maxExtraDim) {
                    Text("60%").tag(0.60)
                    Text("75%").tag(0.75)
                    Text("85%").tag(0.85)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 190)
            }

            Divider()

            HiDPIOverrideSettingsSection()

            Divider()

            HStack(spacing: 8) {
                Button {
                    displayManager.refreshDisplays(probeDDC: true)
                } label: {
                    Label(L("Quét lại màn hình", "Rescan Displays"), systemImage: "arrow.clockwise")
                }
                .glassButton()

                Button {
                    displayManager.resetAllOverlays()
                } label: {
                    Label(L("Tắt Giảm sáng & Màu ấm", "Reset Dim & Tint"), systemImage: "sun.max")
                }
                .glassButton()

                if !VirtualDisplayManager.shared.virtualDisplays.isEmpty || !DisplayPiPManager.shared.activeDisplayIDs.isEmpty {
                    Button(role: .destructive) {
                        DisplayPiPManager.shared.closeAll()
                        VirtualDisplayManager.shared.destroyAll()
                        displayManager.refreshDisplays()
                    } label: {
                        Text(L("Đóng PiP & Màn hình ảo", "Close PiP & Virtual"))
                    }
                    .glassButton()
                }
            }
        }
    }

    @ViewBuilder
    var cleanerSettingsCard: some View {
        sectionCard(L("Dọn dẹp & Gỡ ứng dụng (CleanMyMac)", "Cleaner & Uninstaller (CleanMyMac)")) {
            settingToggleRow(
                L("Chuyển tệp dọn dẹp vào Thùng rác (Khuyên dùng)", "Move cleaned files to Trash by default (Recommended)"),
                subtitle: L("Khi tắt tuỳ chọn này, hệ thống sẽ xoá trực tiếp tệp rác sau khi hỏi xác nhận.",
                          "When disabled, junk items are deleted permanently after confirmation."),
                isOn: $cleanerSettings.moveToTrashByDefault
            )

            Divider()

            settingToggleRow(
                L("Quét cả bộ nhớ đệm Xcode & công cụ lập trình", "Include Xcode & developer tool caches"),
                subtitle: L("DerivedData, Simulator, SwiftPM, Homebrew, npm/pnpm/yarn, CocoaPods, pip, Cargo, Gradle.",
                          "DerivedData, Simulator, SwiftPM, Homebrew, npm/pnpm/yarn, CocoaPods, pip, Cargo, Gradle."),
                isOn: $cleanerSettings.includeDeveloperCaches
            )
            .onChange(of: cleanerSettings.includeDeveloperCaches) { _, newValue in
                CleanerManager.shared.handleDeveloperCachesSettingChanged(enabled: newValue)
            }

            Divider()

            settingToggleRow(
                L("Tự động quét khi mở mục Dọn dẹp", "Auto-scan when opening Cleaner tab"),
                isOn: $cleanerSettings.autoScanOnOpen
            )

            Divider()

            settingToggleRow(
                L("Cảnh báo tệp thừa khi xoá ứng dụng ngoài app", "Alert for leftovers when an app is moved to Trash"),
                subtitle: L("Theo dõi /Applications và ~/Applications, gợi ý dọn file thừa trong ~/Library.",
                          "Watches Applications folders and offers one-click cleanup for orphaned ~/Library files."),
                isOn: $cleanerSettings.watchAppTrashLeftovers
            )

            Divider()

            settingControlRow(
                L("Ngưỡng tệp lớn tối thiểu", "Large file minimum size")
            ) {
                Picker("", selection: $cleanerSettings.largeFileMinMB) {
                    Text("50 MB").tag(50)
                    Text("100 MB").tag(100)
                    Text("250 MB").tag(250)
                    Text("500 MB").tag(500)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 240)
                .onChange(of: cleanerSettings.largeFileMinMB) { _, _ in
                    CleanerManager.shared.handleLargeFileSettingsChanged()
                }
            }

            Divider()

            settingControlRow(
                L("Đánh dấu là tệp cũ sau", "Mark file as old after")
            ) {
                Picker("", selection: $cleanerSettings.oldFileDays) {
                    Text(L("30 ngày", "30d")).tag(30)
                    Text(L("90 ngày", "90d")).tag(90)
                    Text(L("180 ngày", "180d")).tag(180)
                    Text(L("1 năm", "1y")).tag(365)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 240)
                .onChange(of: cleanerSettings.oldFileDays) { _, _ in
                    CleanerManager.shared.handleLargeFileSettingsChanged()
                }
            }

            Divider()

            HStack(spacing: 8) {
                Button {
                    CleanerDetailWindow.shared.show()
                } label: {
                    Label(L("Mở cửa sổ Dọn dẹp", "Open Cleaner Window"), systemImage: "sparkles")
                }
                .glassButton(prominent: true)

                Button {
                    CleanerManager.shared.openFullDiskAccessSettings()
                } label: {
                    Label(L("Quyền Toàn ổ đĩa…", "Full Disk Access…"), systemImage: "lock.shield")
                }
                .glassButton()
            }
        }
    }

    @ViewBuilder
    private var permissionsDashboardCard: some View {
        sectionCard(L("Quyền hệ thống", "System Permissions")) {
            HStack {
                Text(L("Kiểm tra trạng thái quyền thực tế từ macOS và mở đúng mục Cài đặt khi cần.",
                       "Live macOS TCC permission status and direct links to each System Settings pane."))
                    .noteText()
                Spacer()
                Button {
                    perms.refresh()
                } label: {
                    Label(L("Kiểm tra lại", "Refresh"), systemImage: "arrow.clockwise")
                }
                .glassButton()
            }

            if perms.isAdHocSigned {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "signature").foregroundStyle(.orange).padding(.top, 2)
                    Text(L("Bản hiện tại đang ký ad-hoc: mỗi lần build lại, macOS xem như chữ ký mới nên công tắc Trợ năng/Ghi màn hình cũ có thể hiển thị bật nhưng không còn hiệu lực. Chạy scripts/setup_dev_cert.sh một lần để giữ quyền ổn định qua các lần build.",
                           "Current build is ad-hoc signed: each rebuild changes the signature, so previously enabled toggles may look on while macOS rejects them. Run scripts/setup_dev_cert.sh once to keep permissions across rebuilds."))
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.orange.opacity(0.1)))
            }

            ForEach(PermissionKind.allCases) { kind in
                let st = perms.state(for: kind)
                HStack(spacing: 10) {
                    Image(systemName: kind.symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(st.isGranted ? .green : .accentColor)
                        .frame(width: 24, height: 24)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill((st.isGranted ? Color.green : Color.accentColor).opacity(0.14)))

                    VStack(alignment: .leading, spacing: 1) {
                        Text(kind.title).font(.system(size: 13, weight: .medium))
                        Text(kind.detail)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 8)

                    Text(st.badgeText)
                        .font(.system(size: 10.5, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(st.tint.opacity(0.16)))
                        .foregroundStyle(st.tint)

                    HStack(spacing: 6) {
                        if st == .granted {
                            Button(L("Mở", "Open")) {
                                perms.openSettings(for: kind, collapseNotch: false)
                            }
                            .glassButton()
                        } else if case .perTarget = st {
                            Button(L("Mở Cài đặt", "Open Settings")) {
                                perms.openSettings(for: kind, collapseNotch: false)
                            }
                            .glassButton()
                        } else {
                            if kind == .accessibility || kind == .screenRecording {
                                Button(L("Đặt lại", "Reset")) {
                                    if kind == .accessibility {
                                        perms.resetAccessibilityAndPrompt(collapseNotch: false)
                                    } else {
                                        perms.resetScreenRecordingAndPrompt(collapseNotch: false)
                                    }
                                }
                                .glassButton()
                            }
                            if kind == .screenRecording || kind == .fullDiskAccess {
                                Button(L("Khởi động lại", "Relaunch")) {
                                    PermissionCenter.relaunchApp()
                                }
                                .glassButton()
                                .help(L("macOS chỉ áp dụng quyền Ghi màn hình / Ổ đĩa đầy đủ sau khi mở lại app",
                                        "macOS only applies Screen Recording / Full Disk Access after relaunching"))
                            }
                            if st == .notAsked {
                                Button(L("Yêu cầu", "Request")) {
                                    perms.request(kind: kind, collapseNotch: false)
                                }
                                .glassButton(prominent: false)
                            } else {
                                Button(L("Cấp quyền", "Grant")) {
                                    perms.request(kind: kind, collapseNotch: false)
                                }
                                .glassButton(prominent: true)
                            }
                        }
                    }
                    .layoutPriority(1)
                }
                if kind != PermissionKind.allCases.last { Divider() }
            }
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
                tint: .primary,
                label: L("Tác giả", "Author"),
                value: AppInfo.authorName
            )
            Divider()
            contactInfoRow(
                icon: "phone.fill",
                tint: .primary,
                label: L("Số điện thoại", "Phone"),
                value: AppInfo.phone,
                copyID: "phone"
            )
            Divider()
            contactInfoRow(
                icon: "envelope.fill",
                tint: .primary,
                label: "Email",
                value: AppInfo.email,
                openURL: URL(string: "mailto:\(AppInfo.email)"),
                copyID: "email"
            )
            Divider()
            contactInfoRow(
                icon: "chevron.left.forwardslash.chevron.right",
                tint: .primary,
                label: "GitHub",
                value: "github.com/khuglog/super-notch",
                openURL: AppInfo.repoURL
            )
            Divider()
            contactInfoRow(
                icon: "doc.text.fill",
                tint: .primary,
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
            settingToggleRow(
                L("Hiện thông báo trên Tai thỏ khi có bản mới", "Show Notch notification banner when an update is available"),
                isOn: $showUpdateNotifications
            )
            Divider()
            HStack(spacing: 8) {
                Button {
                    AppDelegate.shared?.showUpdate()
                } label: {
                    Label(L("Kiểm tra cập nhật ngay…", "Check for Updates Now…"), systemImage: "arrow.triangle.2.circlepath")
                }
                .glassButton(prominent: true)

                if let ver = AppDelegate.shared?.model.updateAvailableVersion {
                    Text(L("Có bản v\(ver)", "v\(ver) available"))
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                }
            }
        }

        sectionCard(L("Hỗ trợ & Chẩn đoán", "Support & Diagnostics")) {
            HStack(spacing: 8) {
                Button { AppDelegate.shared?.showTips(.start) } label: {
                    Label(L("Mẹo dùng", "Tips"), systemImage: "questionmark.circle")
                }.glassButton()

                Button { AppDelegate.shared?.showAbout() } label: {
                    Label(L("Giới thiệu", "About"), systemImage: "info.circle")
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
                .buttonStyle(WindowIconButtonStyle(size: 24))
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
                .buttonStyle(WindowIconButtonStyle(size: 24))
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

    private func applyCompactPreset(all: Bool) {
        compactNotifCopy = all
        compactNotifPower = all
        compactNotifBluetooth = all
        compactNotifDisplayOSD = all
        compactNotifColor = all
        compactNotifNetwork = all
        compactNotifHandoff = all
        compactNotifTimer = all
        compactNotifUtility = all
    }

    private func notificationCategoryRow(
        _ title: String,
        subtitle: String? = nil,
        isOn: Binding<Bool>? = nil,
        compactStyle: Binding<Bool>? = nil,
        disabled: Bool = false
    ) -> some View {
        let styleDisabled = disabled || (isOn?.wrappedValue == false)
        return HStack(spacing: 10) {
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
            Spacer(minLength: 8)
            if let compactStyle {
                HStack(spacing: 4) {
                    Button(L("Banner", "Banner")) {
                        compactStyle.wrappedValue = false
                    }
                    .buttonStyle(WindowChipStyle(selected: !compactStyle.wrappedValue, compact: true))

                    Button(L("Gọn", "Compact")) {
                        compactStyle.wrappedValue = true
                    }
                    .buttonStyle(WindowChipStyle(selected: compactStyle.wrappedValue, compact: true))
                }
                .disabled(styleDisabled)
                .opacity(styleDisabled ? 0.45 : 1.0)
            }
            if let isOn {
                Toggle("", isOn: isOn)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(disabled)
            }
        }
        .opacity(disabled ? 0.55 : 1.0)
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
        PermissionCenter.relaunchApp()
    }
}
