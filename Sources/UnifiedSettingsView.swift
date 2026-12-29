import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

/// Các trang trong Cài đặt, xếp theo nhóm ở thanh bên (raw value cũ giữ nguyên; `tools` cũ nay là `shortcuts`).
enum SettingsSection: String, CaseIterable, Identifiable {
    // Chung (`features` phải đứng đầu: trang bật / tắt từng khối chức năng)
    case features
    case notch
    case menuBar
    case alerts
    case shortcuts
    case permissions
    // Công cụ
    case clipboard
    case capture
    case planner
    case translate
    case music
    // Máy Mac
    case battery
    case devices
    case mouse
    case display
    case cleaner
    // Ứng dụng
    case app

    var id: String { rawValue }

    /// Chỗ gọi cũ vẫn viết `.tools` (mở trang phím tắt): giữ làm tên khác của `.shortcuts`.
    static var tools: SettingsSection { .shortcuts }

    /// Đọc trang đã lưu / truyền vào dạng chữ; `tools` (bản cũ) đổi sang `shortcuts`.
    static func resolve(_ raw: String?) -> SettingsSection? {
        guard let raw else { return nil }
        return raw == "tools" ? .shortcuts : SettingsSection(rawValue: raw)
    }

    var group: SettingsGroup {
        switch self {
        case .features, .notch, .menuBar, .alerts, .shortcuts, .permissions: return .general
        case .clipboard, .capture, .planner, .translate, .music: return .tools
        case .battery, .devices, .mouse, .display, .cleaner: return .mac
        case .app: return .app
        }
    }

    var titleVI: String {
        switch self {
        case .features: return "Chức năng"
        case .notch: return "Tai thỏ & Giao diện"
        case .menuBar: return "Thanh Menu"
        case .alerts: return "Thông báo & Cảnh báo"
        case .shortcuts: return "Phím tắt"
        case .permissions: return "Quyền hệ thống"
        case .clipboard: return "Bộ nhớ tạm & File"
        case .capture: return "Chụp & Quay"
        case .planner: return "Ghi chú, Lịch & Tập trung"
        case .translate: return "Dịch & Tra cứu"
        case .music: return "Nhạc"
        case .battery: return "Pin & Sạc"
        case .devices: return "Thiết bị"
        case .mouse: return "Chuột & Cuộn"
        case .display: return "Màn hình"
        case .cleaner: return "Dọn dẹp"
        case .app: return "Thông tin & Cập nhật"
        }
    }

    var titleEN: String {
        switch self {
        case .features: return "Features"
        case .notch: return "Notch & Appearance"
        case .menuBar: return "Menu Bar"
        case .alerts: return "Notifications & Alerts"
        case .shortcuts: return "Shortcuts"
        case .permissions: return "Permissions"
        case .clipboard: return "Clipboard & Files"
        case .capture: return "Capture"
        case .planner: return "Notes, Calendar & Focus"
        case .translate: return "Translate & Look up"
        case .music: return "Music"
        case .battery: return "Battery & Charging"
        case .devices: return "Devices"
        case .mouse: return "Mouse & Scrolling"
        case .display: return "Displays"
        case .cleaner: return "Cleaner"
        case .app: return "About & Updates"
        }
    }

    var title: String { L(titleVI, titleEN) }

    var symbol: String {
        switch self {
        case .features: return "square.grid.2x2"
        case .notch: return "macbook"
        case .menuBar: return "menubar.rectangle"
        case .alerts: return "bell.badge.fill"
        case .shortcuts: return "keyboard"
        case .permissions: return "lock.shield.fill"
        case .clipboard: return "doc.on.clipboard.fill"
        case .capture: return "camera.viewfinder"
        case .planner: return "calendar.badge.clock"
        case .translate: return "character.bubble.fill"
        case .music: return "music.note"
        case .battery: return "battery.100.bolt"
        case .devices: return "airpodspro"
        case .mouse: return "computermouse.fill"
        case .display: return "display"
        case .cleaner: return "sparkles"
        case .app: return "info.circle.fill"
        }
    }

    var tint: Color { .accentColor }

    /// Khối chức năng sở hữu trang này: khối đang tắt thì đầu trang hiện dải "Chức năng này đang tắt" + nút Bật.
    /// Trang không thuộc riêng khối nào (Pin, Chuột, Phím tắt…) trả về nil.
    var feature: Feature? {
        switch self {
        case .clipboard: return .clipboard
        case .capture: return .capture
        case .planner: return .notes
        case .translate: return .translate
        case .music: return .media
        case .display: return .display
        case .cleaner: return .cleaner
        default: return nil
        }
    }

    /// Trang có tuỳ chọn cần quyền Trợ năng thì hiện thẻ nhắc cấp quyền ở đầu trang.
    var showsAccessibilityBanner: Bool {
        switch self {
        case .notch, .alerts, .shortcuts, .clipboard, .capture, .translate, .display: return true
        default: return false
        }
    }
}

/// Nhóm trang ở thanh bên.
enum SettingsGroup: String, CaseIterable, Identifiable {
    case general, tools, mac, app

    var id: String { rawValue }

    var title: String? {
        switch self {
        case .general: return L("Chung", "General")
        case .tools: return L("Công cụ", "Tools")
        case .mac: return L("Máy Mac", "This Mac")
        case .app: return nil
        }
    }

    var sections: [SettingsSection] { SettingsSection.allCases.filter { $0.group == self } }
}

/// Nhãn chuẩn của một hàng Cài đặt: tên, mô tả phụ và dòng ghi chú ⓘ (đều tuỳ chọn trừ tên).
@MainActor
func settingLabel(_ title: String, subtitle: String? = nil, note: String? = nil) -> some View {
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
        if let note, !note.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: "info.circle")
                    .font(.system(size: 9.5, weight: .semibold))
                Text(note)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 11))
            .foregroundStyle(.tertiary)
            .padding(.top, 1)
        }
    }
}

/// Tên hiển thị của app theo mã gói (không có đuôi .app); không tìm thấy thì trả lại chính mã gói.
func appDisplayName(_ id: String) -> String {
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return id }
    return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
}

/// Hộp chọn nhiều app trong /Applications; trả về mã gói của các app đã chọn (bấm Huỷ thì rỗng).
@MainActor
func chooseAppBundleIDs(prompt: String? = nil) -> [String] {
    let p = NSOpenPanel()
    p.directoryURL = URL(fileURLWithPath: "/Applications")
    p.allowedContentTypes = [.application]
    p.allowsMultipleSelection = true
    if let prompt { p.prompt = prompt }
    guard p.runModal() == .OK else { return [] }
    return p.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
}

/// Hàng công tắc chuẩn của Cài đặt: tên, mô tả phụ và dòng ghi chú ⓘ (đều tuỳ chọn), rồi công tắc nhỏ ở cuối hàng.
/// Dùng chung cho mọi trang Cài đặt và thẻ Tính năng chạy nền (`BackgroundFeaturesCard`).
@MainActor
func settingToggleRow(
    _ title: String,
    subtitle: String? = nil,
    note: String? = nil,
    isOn: Binding<Bool>,
    disabled: Bool = false
) -> some View {
    HStack(spacing: 12) {
        settingLabel(title, subtitle: subtitle, note: note)
        Spacer(minLength: 12)
        // Nhãn ẩn nhưng VoiceOver vẫn đọc được tên công tắc.
        Toggle(title, isOn: isOn)
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .disabled(disabled)
    }
    .opacity(disabled ? 0.55 : 1.0)
}

/// Yêu cầu "mở trang rồi cuộn tới thẻ này": `token` đổi mỗi lần để cùng một thẻ vẫn kích hoạt lại.
/// `feature` khác nil: cuộn tới và làm nổi thẻ của khối đó trong lưới Cài đặt → Chức năng.
struct SettingsFocus: Equatable {
    let card: SettingsCard
    var feature: Feature? = nil
    let token: UUID
}

@MainActor
final class SettingsRouter: ObservableObject {
    static let shared = SettingsRouter()
    @Published var section: SettingsSection = .notch
    @Published var focus: SettingsFocus?

    /// Mở trang chứa thẻ; `SettingsView` tự cuộn tới thẻ và làm nổi nó một lúc.
    func open(_ card: SettingsCard) {
        section = card.page
        focus = SettingsFocus(card: card, token: UUID())
    }

    /// Mở Cài đặt → Chức năng và làm nổi thẻ của một khối (vd kết quả tìm kiếm có thẻ bị ẩn vì khối đang tắt).
    func openFeature(_ f: Feature) {
        section = SettingsCard.features.page
        focus = SettingsFocus(card: .features, feature: f, token: UUID())
    }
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
    @ObservedObject private var menuBarHider = MenuBarHiderController.shared
    @ObservedObject private var presentationMode = PresentationModeController.shared
    @ObservedObject private var calendarStore = CalendarReminderStore.shared
    @ObservedObject private var pomodoro = PomodoroEngine.shared
    @ObservedObject private var eyeBreak = EyeBreakEngine.shared
    @ObservedObject private var clipBoards = ClipBoardManager.shared
    @ObservedObject private var selectionAssist = SelectionAssistController.shared
    @ObservedObject private var exchangeRates = ExchangeRateStore.shared
    @ObservedObject private var lyricsService = LyricsService.shared
    @ObservedObject private var mediaExtras = MediaExtrasService.shared
    @ObservedObject private var floatingPlayer = FloatingPlayerController.shared
    @ObservedObject private var features = FeatureCenter.shared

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
    @AppStorage("showCalendarCompact") private var showCalendarCompact = true
    @AppStorage("showCalendarNotifications") private var showCalendarNotifications = true
    @AppStorage("showEyeBreakNotifications") private var showEyeBreakNotifications = true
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
    @AppStorage("notchCaptureVisibility") private var notchCaptureVisibilityRaw = NotchCaptureVisibility.visible.rawValue
    @AppStorage("hideFloatingFromScreenSharing") private var hideFloatingFromScreenSharing = false
    @AppStorage("dragToNotchSnap") private var dragToNotchSnap = true
    @AppStorage("defaultTab") private var defaultTab = "last"
    @AppStorage("openMode") private var openMode = OpenMode.both.rawValue
    @AppStorage("clipLimit") private var clipLimit = 50
    @AppStorage("clipboardDirectPaste") private var clipboardDirectPaste = true
    @AppStorage("clipboardImageOCR") private var clipboardImageOCR = true
    @AppStorage("linkPreview") private var linkPreview = false
    @AppStorage("updateFrequency") private var updateFreqRaw = UpdateFrequency.daily.rawValue
    @AppStorage("updateMode") private var updateModeRaw = UpdateMode.ask.rawValue

    @State private var excluded = Prefs.clipExcluded
    @State private var backupNote: String?
    @State private var copiedField: String?
    @State private var showSingleWindowShortcuts = true
    @State private var showMultiWindowShortcuts = true

    // Tìm kiếm trong Cài đặt
    @State private var query: String
    @State private var searchSelection = 0
    @FocusState private var searchFocused: Bool
    @State private var highlightedCard: SettingsCard?
    /// Thẻ khối đang được làm nổi trong lưới Chức năng (mở từ kết quả tìm kiếm có thẻ bị ẩn).
    @State private var highlightedFeature: Feature?

    init(initialQuery: String = "") {
        _query = State(initialValue: initialQuery)
    }

    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 14) {
                        if isSearching {
                            searchResultsView(proxy)
                        } else {
                            sectionHeader.id(Self.pageTopID)
                            if let f = router.section.feature, !features.isEnabled(f) {
                                FeatureOffBanner(feature: f)
                            }
                            if !perms.accessibilityTrusted && router.section.showsAccessibilityBanner {
                                accessibilityBanner
                            }
                            sectionContent
                        }
                    }
                    .padding(.top, 24)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 22)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    // Bật / tắt khối (nút Bật trên dải, trong kết quả tìm kiếm, thẻ ẩn hiện) chuyển động ngay tại trang này,
                    // thay vì `withAnimation` quanh `set` làm mọi view khác theo dõi `FeatureCenter` cũng chuyển động.
                    .animation(HoverAnim.micro, value: features.enabled)
                }
                // Đổi trang là bắt đầu từ đầu trang, không giữ vị trí cuộn của trang trước.
                .id(isSearching ? "search" : router.section.rawValue)
                .onChange(of: router.focus) { _, request in
                    if let request { jump(to: request, proxy: proxy) }
                }
                // Cửa sổ vừa mở lần đầu mà đã có yêu cầu tới thẻ (bánh răng trên tai thỏ) thì vẫn cuộn tới.
                .onAppear {
                    if let request = router.focus { jump(to: request, proxy: proxy) }
                }
                .onChange(of: query) { searchSelection = 0 }
                // Mở trang khác từ ngoài (tai thỏ, Thanh Menu) thì bỏ ô tìm kiếm cũ để thấy ngay trang đó.
                .onChange(of: router.section) { if isSearching { query = "" } }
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
            highlightedCard = nil
            highlightedFeature = nil
        }
    }

    private static let pageTopID = "settings.pageTop"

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
            .padding(.bottom, 6)

            searchField
                .padding(.bottom, 4)

            ScrollViewReader { sidebarProxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(SettingsGroup.allCases) { group in
                        if let heading = group.title {
                            Text(heading)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.top, 9)
                                .padding(.bottom, 2)
                        } else {
                            Color.clear.frame(height: 6)
                        }
                        ForEach(group.sections) { item in
                            sidebarRow(item).id(item)
                        }
                    }
                }
            }
            // Trang đang chọn nằm dưới mép cuộn (cửa sổ thấp) thì cuộn thanh bên tới nó.
            .onChange(of: router.section) { _, new in
                withAnimation(HoverAnim.layout) { sidebarProxy.scrollTo(new) }
            }
            .onAppear { sidebarProxy.scrollTo(router.section) }
            }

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
        .padding(.horizontal, 10)
        .padding(.bottom, 12)
        .frame(width: 228)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.primary.opacity(0.035))
        .ignoresSafeArea(.container, edges: .top)
    }

    private func sidebarRow(_ item: SettingsSection) -> some View {
        let selected = router.section == item && !isSearching
        return Button {
            query = ""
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
                    .minimumScaleFactor(0.9)
                Spacer(minLength: 0)
                if item == .permissions && hasMissingPermission {
                    Circle()
                        .fill(NotchPalette.warning)
                        .frame(width: 7, height: 7)
                        .help(L("Còn thiếu quyền cần cho một số tính năng", "A permission some features need is missing"))
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 4.5)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.18) : Color.clear))
            .contentShape(RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(WindowRowButtonStyle(cornerRadius: 9))
    }

    /// Quyền cần mà đang thiếu: Trợ năng và Ghi màn hình luôn cần; Bluetooth / Micro / Camera / Lịch / Tự động hoá
    /// chỉ tính khi người dùng đã từ chối rõ ràng (chưa hỏi thì chưa tính là thiếu).
    private var hasMissingPermission: Bool {
        if !perms.accessibilityTrusted || !perms.screenRecordingGranted { return true }
        if perms.state(for: .bluetooth) == .denied || perms.state(for: .automation) == .denied { return true }
        if recordingSettings.captureMicrophone && perms.state(for: .microphone) == .denied { return true }
        if recordingSettings.showWebcam && perms.state(for: .camera) == .denied { return true }
        if calendarStore.meetingAlertsEnabled && perms.state(for: .calendar) == .denied { return true }
        return false
    }

    // MARK: - Tìm kiếm

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)
            TextField(L("Tìm trong Cài đặt", "Search settings"), text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .focused($searchFocused)
                .onSubmit { openSelectedResult() }
                .onExitCommand { query = "" }
                .onKeyPress(.downArrow) { moveSearchSelection(1); return .handled }
                .onKeyPress(.upArrow) { moveSearchSelection(-1); return .handled }
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(WindowIconButtonStyle(size: 18, cornerRadius: 9))
                .help(L("Xoá ô tìm kiếm (Esc)", "Clear search (Esc)"))
            } else {
                Text("⌘F")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(searchFocused ? 0.09 : 0.06)))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(searchFocused ? Color.accentColor.opacity(0.7) : Color.primary.opacity(0.1), lineWidth: searchFocused ? 1.5 : 1)
        )
        .animation(HoverAnim.micro, value: searchFocused)
        .background {
            // ⌘F đưa con trỏ vào ô tìm kiếm.
            Button("") { searchFocused = true }
                .keyboardShortcut("f", modifiers: .command)
                .opacity(0)
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func moveSearchSelection(_ delta: Int) {
        let count = min(searchResults.count, Self.maxSearchResults)
        guard count > 0 else { return }
        searchSelection = max(0, min(count - 1, searchSelection + delta))
    }

    private func openSelectedResult() {
        let found = searchResults
        guard !found.isEmpty else { return }
        open(found[max(0, min(found.count - 1, searchSelection))])
    }

    private func open(_ entry: SettingsSearchEntry) {
        query = ""
        searchFocused = false
        // Thẻ bị ẩn vì khối tắt (vd Giữ thức khi Tập trung tắt): tới thẻ của khối ở trang Chức năng.
        if let f = entry.card.hiddenBy(enabled: features.enabled) {
            router.openFeature(f)
        } else {
            router.open(entry.card)
        }
    }

    private static let maxSearchResults = 40

    private var searchResults: [SettingsSearchEntry] { SettingsSearch.search(query) }

    @ViewBuilder
    private func searchResultsView(_ proxy: ScrollViewProxy) -> some View {
        let found = Array(searchResults.prefix(Self.maxSearchResults))
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.08))
                .frame(width: 30, height: 30)
                .overlay {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14, weight: .semibold))
                }
            Text(L("Kết quả tìm kiếm", "Search results"))
                .font(.system(size: 18, weight: .bold, design: .rounded))
            Spacer()
            if !found.isEmpty {
                Text("\(found.count)")
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.bottom, 2)

        if found.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(.tertiary)
                Text(L("Không thấy mục nào khớp", "No matching setting"))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(L("Thử gõ ngắn hơn, ví dụ \"sạc\", \"phím tắt\" hoặc \"màn hình\".", "Try something shorter, like \"charge\", \"shortcut\" or \"display\"."))
                    .noteText()
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
        } else {
            VStack(spacing: 0) {
                ForEach(Array(found.enumerated()), id: \.element.id) { index, entry in
                    searchResultRow(entry, selected: index == searchSelection)
                        .id(entry.id)
                    if index < found.count - 1 { Divider().padding(.leading, 46) }
                }
            }
            .padding(4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .softCard(cornerRadius: 14)
            .onChange(of: searchSelection) { _, newValue in
                if newValue < found.count { proxy.scrollTo(found[newValue].id) }
            }
        }
    }

    /// Một kết quả tìm kiếm. Thẻ thuộc khối đang tắt vẫn tìm thấy, kèm nhãn "Đang tắt" và nút Bật (spec §6.3).
    private func searchResultRow(_ entry: SettingsSearchEntry, selected: Bool) -> some View {
        let off = entry.card.offFeature(enabled: features.enabled)
        return HStack(spacing: 8) {
            Button {
                open(entry)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: entry.page.symbol)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.08)))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.title)
                            .font(.system(size: 13, weight: entry.isCard ? .semibold : .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(entry.isCard || entry.card.titleVI == entry.page.titleVI ? entry.page.title : "\(entry.page.title) › \(entry.card.title)")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if off != nil {
                        FeatureOffTag()
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.leading, 8)
                .padding(.trailing, off == nil ? 8 : 2)
                .padding(.vertical, 6)
                .contentShape(RoundedRectangle(cornerRadius: 9))
            }
            .buttonStyle(WindowRowButtonStyle(cornerRadius: 9))

            if let off {
                Button(L("Bật", "Turn on")) {
                    // Không bọc `withAnimation`: trang tự chuyển động theo `features.enabled` (xem `body`).
                    features.set(off, enabled: true)
                }
                .buttonStyle(WindowChipStyle(selected: true, compact: true))
                .help(L("Bật lại \(off.title)", "Turn \(off.title) back on"))
                .padding(.trailing, 8)
            }
        }
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(selected ? Color.accentColor.opacity(0.16) : Color.clear))
    }

    /// Mở thẻ: cuộn tới và làm nổi thẻ một lúc để người dùng thấy ngay. Yêu cầu có `feature` thì làm nổi
    /// thẻ của khối đó trong lưới Chức năng thay vì cả lưới.
    private func jump(to request: SettingsFocus, proxy: ScrollViewProxy) {
        let card = request.card
        // Thẻ chỉ hiện khi bật chỉ báo pin: nếu đang tắt thì dừng ở thẻ công tắc chính.
        let target: SettingsCard = (!settings.showMenuBarBattery && [.menuBarStyle, .menuBarPreview, .menuBarPinned].contains(card)) ? .menuBarBattery : card
        let isFirstOfPage = SettingsCard.cards(on: target.page).first == target
        let feature = request.feature
        Task { @MainActor in
            // Đã xử lý yêu cầu này: xoá để lần mở cửa sổ sau không cuộn lại.
            if router.focus == request { router.focus = nil }
            // Đợi trang mới dựng xong rồi mới cuộn.
            try? await Task.sleep(nanoseconds: 90_000_000)
            withAnimation(HoverAnim.layout) {
                if let feature {
                    proxy.scrollTo(FeatureToggleGrid.cardID(feature), anchor: .center)
                } else if isFirstOfPage {
                    proxy.scrollTo(Self.pageTopID, anchor: .top)
                } else {
                    proxy.scrollTo(target, anchor: .top)
                }
            }
            withAnimation(HoverAnim.micro) {
                if let feature { highlightedFeature = feature } else { highlightedCard = target }
            }
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if let feature {
                if highlightedFeature == feature {
                    withAnimation(HoverAnim.micro) { highlightedFeature = nil }
                }
            } else if highlightedCard == target {
                withAnimation(HoverAnim.micro) { highlightedCard = nil }
            }
        }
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
            if router.section == .features {
                FeatureCountBadge(on: features.enabledCount, total: Feature.allCases.count)
            }
        }
        .padding(.bottom, 2)
    }

    // MARK: - Main Content Switch

    @ViewBuilder
    private var sectionContent: some View {
        switch router.section {
        case .features: featuresSection
        case .notch: notchAndUISection
        case .menuBar: menuBarSection
        case .alerts: alertsSection
        case .shortcuts: shortcutsSection
        case .permissions: permissionsDashboardCard
        case .clipboard: clipboardSection
        case .capture:
            captureSettingsCard
            recordingSettingsCard
        case .planner: calendarAndWellnessSettingsCard
        case .translate: languageAndCurrencySettingsCard
        case .music: musicAndLyricsSettingsCard
        case .battery: batterySection
        case .devices: devicesSection
        case .mouse:
            MouseScrollSettingsView()
                .id(SettingsCard.mouse)
                .overlay { highlightOverlay(.mouse) }
        case .display: displaySettingsCard
        case .cleaner: cleanerSettingsCard
        case .app: updatesAndAppSection
        }
    }

    // MARK: Accessibility Helper

    private var accessibilityBanner: some View {
        cardBody(title: L("Quyền Trợ năng (⌘X/⌘V, Cửa sổ, Tự đóng cảnh báo pin macOS)", "Accessibility Access (⌘X/⌘V, Windows, Auto-dismiss macOS battery alerts)")) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).padding(.top, 2)
                Text(perms.lastGrantHint ?? L("Đường dẫn: Cài đặt hệ thống → Quyền riêng tư & Bảo mật → Trợ năng → bật Super Notch. Nếu đã có trong danh sách mà chưa chạy, hãy dùng Đặt lại & cấp lại.",
                       "Path: System Settings → Privacy & Security → Accessibility → turn on Super Notch. If already listed, use Reset & re-grant."))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            WrapRow(spacing: 10) {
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

    // MARK: 0. Chức năng

    @ViewBuilder
    private var featuresSection: some View {
        Text(L("Tắt bớt những gì bạn không dùng: tai thỏ gọn hơn, Mac đỡ tốn pin.",
               "Turn off what you don't use: a tidier notch and better battery life."))
            .font(.system(size: 12.5))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, -6)

        FeatureToggleGrid(highlighted: highlightedFeature)
            .overlay { highlightOverlay(.features) }
            .id(SettingsCard.features)

        // Tiêu đề thẻ theo kiểu chung của Cài đặt (`sectionCard`), không dùng nhãn chữ hoa riêng.
        sectionCard(.backgroundFeatures) {
            BackgroundFeaturesCard()
        }
    }

    /// Bộ chọn "Rê chuột lên tai thỏ thì mở" chỉ liệt kê mục đang bật. Mục đã lưu mà khối đang tắt thì hiện là
    /// "Mục dùng gần nhất" (đúng cách tai thỏ xử lý lúc mở), nhưng không ghi đè giá trị đã lưu: bật lại khối là về như cũ.
    private var defaultTabChoice: Binding<String> {
        Binding(
            get: {
                // Cùng cách đọc với `expand()`: giá trị cũ (vd. "tools") được đổi sang mục mới trước khi so.
                guard let t = Tab.migrated(rawValue: defaultTab), t != .media else { return "last" }
                return features.isEnabled(tab: t) ? t.rawValue : "last"
            },
            set: { defaultTab = $0 }
        )
    }

    // MARK: 1. Tai thỏ & Giao diện

    @ViewBuilder
    private var notchAndUISection: some View {
        sectionCard(.appearance) {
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
                .fixedSize()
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

        sectionCard(.openMode) {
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
                    Picker("", selection: defaultTabChoice) {
                        Text(L("Mục dùng gần nhất", "Last used")).tag("last")
                        ForEach(Tab.permanentTabs.filter { features.isEnabled(tab: $0) }) { t in Text(t.title).tag(t.rawValue) }
                    }
                    .labelsHidden()
                    .frame(width: 185)
                }
            }
        }

        sectionCard(.besideNotch) {
            settingToggleRow(L("Nhạc / video đang phát", "Now playing"), isOn: $showMusic)
            Divider()
            settingToggleRow(L("Hẹn giờ / Pomodoro đang chạy", "Running timer / Pomodoro"), isOn: $showTimer)
                .onChange(of: showTimer) {
                    AppDelegate.shared?.model.objectWillChange.send()
                    AppDelegate.shared?.controller.syncPanelVisibility()
                }
            Divider()
            settingToggleRow(L("Đếm ngược cuộc họp sắp tới (≤ 15 phút)", "Upcoming meeting countdown (≤ 15 min)"), isOn: $showCalendarCompact)
                .onChange(of: showCalendarCompact) {
                    AppDelegate.shared?.model.objectWillChange.send()
                    AppDelegate.shared?.controller.syncPanelVisibility()
                }
            Divider()
            settingToggleRow(L("App đang ghi âm (sóng âm)", "Apps recording audio"), isOn: $showRecording)
            Divider()
            settingToggleRow(L("Tiến trình tải về (Safari, Chrome, AirDrop…)", "Download progress (Safari, Chrome, AirDrop…)"), isOn: $showDownloads)
                .onChange(of: showDownloads) { DownloadWatcher.shared.refresh() }
            Divider()
            settingToggleRow(L("Tải xong tự thêm file vào Kệ file", "Add finished downloads to the Shelf"), isOn: $downloadsToShelf, disabled: !showDownloads)
        }

        sectionCard(.notchScreens) {
            settingToggleRow(L("Đi theo màn hình có chuột", "Follow display with pointer"), isOn: $followMouseScreen)
                .onChange(of: followMouseScreen) { AppDelegate.shared?.controller.resetScreen() }
            Divider()
            settingControlRow(L("Kiểu", "Style")) {
                Picker("", selection: $islandStyle) {
                    ForEach(IslandStyle.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .onChange(of: islandStyle) { AppDelegate.shared?.controller.layout() }
            }
            Divider()
            settingControlRow(L("Cỡ", "Size")) {
                Picker("", selection: $islandSize) {
                    ForEach(IslandSize.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .onChange(of: islandSize) { AppDelegate.shared?.controller.layout() }
            }
            Text(L("Chỉ áp dụng cho màn hình rời hoặc Mac không có tai thỏ: Viên thuốc nổi (giống Dynamic Island trên iPhone) hoặc Liền mép trên (trông như tai thỏ MacBook).",
                   "Only for external screens or Macs without a notch: Floating pill (like the iPhone's Dynamic Island) or Attached to top (looks like a MacBook notch)."))
                .noteText()
            Divider()
            settingToggleRow(L("Hiện lúc rảnh", "Show when idle"), isOn: $showIdlePill)
                .onChange(of: showIdlePill) { AppDelegate.shared?.controller.syncPanelVisibility(immediateHide: true) }
            Divider()
            settingToggleRow(L("Tự ẩn tai thỏ khi app toàn màn hình", "Hide notch in full screen apps"), isOn: $hideInFullscreen)
                .onChange(of: hideInFullscreen) { AppDelegate.shared?.controller.layout() }
        }

        sectionCard(.sharing) {
            settingToggleRow(
                L("Kéo cửa sổ lên tai thỏ để chia bố cục", "Drag windows to the notch to arrange them"),
                subtitle: L("Kéo thanh tiêu đề cửa sổ bất kỳ lên vùng tai thỏ để thả vào các ô chia nửa / chia ba / toàn màn hình (cần quyền Trợ năng).",
                            "Drag any window title bar up to the notch to drop into halves, thirds, or full screen (requires Accessibility)."),
                isOn: $dragToNotchSnap
            )
            Divider()
            settingControlRow(L("Ẩn tai thỏ khi quay / chụp", "Hide notch in capture")) {
                Picker("", selection: $notchCaptureVisibilityRaw) {
                    ForEach(NotchCaptureVisibility.allCases) { mode in
                        Text(mode.title).tag(mode.rawValue)
                    }
                }
                .labelsHidden()
                .frame(width: 210)
                .onChange(of: notchCaptureVisibilityRaw) {
                    AppDelegate.shared?.controller.syncSharingType()
                }
            }
            Divider()
            settingToggleRow(
                L("Ẩn Bảng lớn & Ảnh ghim khi chụp cửa sổ", "Hide Big Board & Pinned Shots from capture"),
                isOn: $hideFloatingFromScreenSharing
            )
            .onChange(of: hideFloatingFromScreenSharing) {
                AppDelegate.shared?.controller.syncSharingType()
            }
            Divider()
            settingControlRow(
                L("Chế độ Thuyết trình", "Presentation Mode"),
                subtitle: L("Ẩn hoàn toàn tai thỏ, tắt thông báo và giữ máy thức khi bạn chia sẻ toàn màn hình trên Zoom / Meet. Từ macOS 15, phải ẩn hẳn cửa sổ thì nó mới không lọt vào hình chia sẻ.",
                            "Hides the notch completely, silences alerts and keeps the Mac awake while you share your whole screen on Zoom / Meet. From macOS 15 the window has to be fully hidden, or it shows up in the shared picture.")
            ) {
                Button(presentationMode.isActive ? L("Đang bật — Tắt", "Active — Turn Off") : L("Bật ngay", "Turn On")) {
                    if let m = AppDelegate.shared?.model {
                        presentationMode.toggle(model: m)
                    }
                }
                .glassButton(prominent: presentationMode.isActive)
            }
        }
    }

    // MARK: 2. Thanh Menu (Ẩn icon & Chỉ báo pin)

    @ViewBuilder
    private var menuBarSection: some View {
        sectionCard(.menuBarHider) {
            settingToggleRow(
                L("Bật nút thu gọn icon thanh menu", "Enable menu bar collapse button"),
                subtitle: L("Thêm nút thu gọn lên thanh menu. Giữ ⌘ kéo các icon ít dùng sang bên trái nút để ẩn gọn.",
                            "Adds a collapse button to the menu bar. Hold ⌘ and drag icons to its left to collapse them."),
                isOn: $menuBarHider.enabled
            )
            if menuBarHider.enabled {
                if menuBarHider.orderWarning {
                    Divider()
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(NotchPalette.warning)
                        Text(L("Vạch phân cách | đang nằm bên phải nút thu gọn. Hãy giữ ⌘ và kéo vạch | sang bên trái nút thu gọn.",
                               "The | divider is to the right of the toggle button. Hold ⌘ and drag | to the left of the toggle."))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Divider()
                settingControlRow(L("Kiểu biểu tượng", "Toggle icon style")) {
                    Picker("", selection: $menuBarHider.iconStyle) {
                        ForEach(MenuBarHiderIconStyle.allCases) { style in
                            Text(style.title).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                Divider()
                settingToggleRow(
                    L("Rê chuột vào nút để tự bung icon ẩn", "Expand hidden icons on hover"),
                    isOn: $menuBarHider.hoverToExpand
                )
                Divider()
                settingToggleRow(
                    L("Tự động thu gọn lại sau một lúc", "Auto-collapse after delay"),
                    isOn: $menuBarHider.autoHideEnabled
                )
                if menuBarHider.autoHideEnabled {
                    Divider()
                    settingControlRow(L("Thời gian tự thu gọn", "Auto-collapse delay")) {
                        Picker("", selection: $menuBarHider.autoHideSeconds) {
                            Text(L("5 giây", "5 sec")).tag(5.0)
                            Text(L("8 giây", "8 sec")).tag(8.0)
                            Text(L("15 giây", "15 sec")).tag(15.0)
                            Text(L("30 giây", "30 sec")).tag(30.0)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                }
            }
            Divider()
            settingControlRow(
                L("Chế độ Thuyết trình", "Presentation Mode"),
                subtitle: L("Ẩn hoàn toàn tai thỏ, tắt thông báo và giữ máy thức khi chia sẻ màn hình (cũng có trong Popover pin và nút ⋯).",
                            "Hides the notch, silences alerts and keeps Mac awake while sharing your screen (also in the battery popover and ⋯ menu).")
            ) {
                Button(presentationMode.isActive ? L("Đang bật — Tắt", "Active — Turn Off") : L("Bật ngay", "Turn On")) {
                    if let m = AppDelegate.shared?.model {
                        presentationMode.toggle(model: m)
                    }
                }
                .glassButton(prominent: presentationMode.isActive)
            }
        }

        sectionCard(.menuBarBattery) {
            settingToggleRow(
                L("Hiện chỉ báo pin trên thanh menu", "Show battery indicator in the menu bar"),
                subtitle: L("Bấm vào biểu tượng pin để mở bảng nhanh: pin, Giữ máy thức và các thiết bị.", "Click the battery icon to open a quick panel with battery, Keep Awake and your devices."),
                isOn: $settings.showMenuBarBattery
            )
        }

        if settings.showMenuBarBattery {
            sectionCard(.menuBarStyle) {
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
        return sectionCard(.menuBarPreview) {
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

        return sectionCard(.menuBarPinned) {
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
        sectionCard(.chargeLimit) {
            if power.chargeLimitStatus.isSupported {
                settingToggleRow(
                    L("Bật giới hạn mức sạc tối đa", "Enable charge limit"),
                    subtitle: L("Mac ngừng sạc khi pin chạm mức bạn chọn, giúp pin chai chậm hơn khi cắm sạc lâu.",
                                "Your Mac stops charging at the level you pick, so the battery wears more slowly when it stays plugged in."),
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

                settingControlRow(L("Khi nào quay lại mức giới hạn", "When to go back to the limit"),
                    subtitle: L("Sau khi bạn chọn sạc đầy 100% một lần.", "After you choose to charge to 100% once.")) {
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
                           "Charge to 100% once, switch Low Power Mode and see live battery status from the menu bar battery icon or Notch → System."))
                        .noteText()
                }
            } else {
                Text(L("Máy Mac hoặc bản macOS này chưa hỗ trợ giới hạn mức sạc. Bạn vẫn có thể đặt cảnh báo khi pin đạt 80% / 100% ở trang Thông báo & Cảnh báo.",
                       "This Mac or macOS version does not support a charge limit. You can still set an alert for when the battery reaches 80% / 100% on the Notifications & Alerts page."))
                    .noteText()
            }
        }

        sectionCard(.powerPrefs) {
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

        // Giữ thức thuộc khối Tập trung: khối tắt thì ẩn thẻ này (Chế độ Thuyết trình là lõi, vẫn hiện ở mục của nó).
        if features.enabled.contains(.timer) {
            sectionCard(.keepAwake) {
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
                Text(L("Bật/tắt nhanh Giữ máy thức ở mục \(Tab.timer.title) trên Tai thỏ hoặc biểu tượng pin trên Thanh Menu.",
                       "Start or stop Keep Awake quickly from Notch → \(Tab.timer.title) or the Menu Bar battery icon."))
                    .noteText()
            }
        }
    }

    // MARK: 4. Thông báo & Cảnh báo (Hợp nhất trên Tai thỏ)

    @ViewBuilder
    private var alertsSection: some View {
        sectionCard(.alertBehavior) {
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
                subtitle: L("Ảnh vừa chụp, video vừa quay, tệp thừa sau khi xoá app, việc đang làm dở trên iPhone / iPad, nhắc cấp quyền và bản cập nhật mới.",
                          "Screenshots, recordings, app leftovers, what you were doing on your iPhone / iPad, permission prompts, and app updates."),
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

            WrapRow(spacing: 8) {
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
            }
        }

        sectionCard(.alertCategories) {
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
                L("Thanh độ sáng / âm lượng khi chỉnh màn hình rời", "Brightness / volume bar when adjusting an external display"),
                isOn: $showDisplayOSDNotifications,
                compactStyle: $compactNotifDisplayOSD,
                disabled: !notchNotificationsEnabled
            )
            Divider()
            notificationCategoryRow(
                L("Đã lấy mã màu", "Color code copied"),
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
                L("Thông báo từ iPhone / iPad (Handoff)", "Notifications from iPhone / iPad (Handoff)"),
                isOn: $handoffNotifications,
                compactStyle: $compactNotifHandoff,
                disabled: !notchNotificationsEnabled
            )
            Divider()
            settingToggleRow(L("Báo khi bạn copy trên iPhone / iPad (Bộ nhớ tạm chung)", "Alert when you copy on iPhone / iPad (Universal Clipboard)"), isOn: $handoffClipboard, disabled: !notchNotificationsEnabled)
            Divider()
            settingToggleRow(
                L("iPhone / iPad làm camera, màn hình phụ hoặc phản chiếu", "iPhone / iPad used as a camera, second display or mirror"),
                isOn: $handoffDeviceAlerts,
                disabled: !notchNotificationsEnabled || !handoffNotifications
            )
            Divider()
            settingToggleRow(
                L("App đang mở dở trên iPhone / iPad để làm tiếp trên Mac (cần Trợ năng)", "App open on your iPhone / iPad that you can continue on this Mac (needs Accessibility)"),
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
                L("Tiện ích khác (Tải về, Copy liên tục, Di chuyển file, Dọn dẹp)", "Other tools (Downloads, Paste Stack, moving files, Cleaner)"),
                isOn: $showUtilityNotifications,
                compactStyle: $compactNotifUtility,
                disabled: !notchNotificationsEnabled
            )
            Divider()
            settingToggleRow(L("Nhắc cuộc họp sắp bắt đầu", "Upcoming meeting alerts"), isOn: $showCalendarNotifications, disabled: !notchNotificationsEnabled)
            Divider()
            settingToggleRow(L("Nhắc nghỉ mắt 20-20-20", "Eye break 20-20-20 alerts"), isOn: $showEyeBreakNotifications, disabled: !notchNotificationsEnabled)
            Divider()
            settingToggleRow(L("Bản cập nhật phần mềm mới", "New software update available"), isOn: $showUpdateNotifications, disabled: !notchNotificationsEnabled)
            Divider()
            settingToggleRow(L("Ảnh vừa chụp & Video vừa quay", "Screenshots & finished recordings"), isOn: $showCaptureNotifications, disabled: !notchNotificationsEnabled)
            Divider()
            settingToggleRow(L("Tệp thừa khi xoá ứng dụng", "App trash leftover notifications"), isOn: $cleanerSettings.watchAppTrashLeftovers, disabled: !notchNotificationsEnabled)
            Divider()
            settingToggleRow(L("Nhắc cấp quyền hệ thống khi thiếu", "Missing system permission prompts"), isOn: $showPermissionNotifications, disabled: !notchNotificationsEnabled)
        }

        sectionCard(.batteryAlerts) {
            settingToggleRow(L("Bật hệ thống cảnh báo pin & nguồn", "Enable battery & power alerts"), isOn: $settings.alertsEnabled)
            Divider()
            settingControlRow(L("Cường độ viền sáng cạnh màn hình", "Screen border glow intensity")) {
                Picker("", selection: $settings.screenEdgeGlowIntensity) {
                    ForEach(ScreenEdgeGlowIntensity.allCases) { i in Text(i.title).tag(i) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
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

        sectionCard(.powerSource) {
            powerSourceRow(title: L("Khi cắm sạc", "When charger plugged in"), config: $settings.pluggedInAlertConfig)
            Divider()
            powerSourceRow(title: L("Khi rút sạc", "When charger unplugged"), config: $settings.unpluggedAlertConfig)
        }

        sectionCard(.alertRules) {
            ForEach($settings.alertRules) { $rule in
                VStack(alignment: .leading, spacing: 10) {
                    // Row 1: Enable + Name + Kind + Threshold
                    HStack(spacing: 8) {
                        Toggle("", isOn: $rule.isEnabled)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)

                        TextField(L("Tên quy tắc", "Rule name"), text: $rule.name)
                            .textFieldStyle(.roundedBorder)
                            .frame(minWidth: 100)

                        Picker("", selection: $rule.kind) {
                            ForEach(AlertKind.allCases) { k in Text(k.title).tag(k) }
                        }
                        .labelsHidden()
                        .frame(width: 144)

                        Stepper("\(rule.threshold)%", value: $rule.threshold, in: 5...100, step: 5)
                            .monospacedDigit()
                            .fixedSize()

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
                    HStack(spacing: 8) {
                        Text(L("Màu:", "Color:")).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                        HStack(spacing: 4) {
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

                        Text(L("Âm thanh:", "Sound:")).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                        Picker("", selection: $rule.sound) {
                            ForEach(AlertSoundOption.allCases) { s in Text(s.title).tag(s) }
                        }
                        .labelsHidden()
                        .frame(width: 150)

                        Button {
                            power.previewSound(rule.sound)
                        } label: {
                            Image(systemName: "speaker.wave.2.fill")
                        }
                        .buttonStyle(WindowIconButtonStyle(size: 24))
                        .help(L("Nghe thử âm thanh", "Preview sound"))
                    }

                    // Row 3: 3 cleanly spaced behavior checkboxes
                    HStack(spacing: 12) {
                        Toggle(L("Banner Tai thỏ", "Notch Banner"), isOn: $rule.showNotchAlert).toggleStyle(.checkbox)
                        Toggle(L("Viền sáng màn hình", "Screen glow"), isOn: $rule.showScreenGlow).toggleStyle(.checkbox)
                        Toggle(L("Giữ tới khi đóng", "Stay until closed"), isOn: $rule.isPersistent).toggleStyle(.checkbox).lineLimit(1).fixedSize()
                        Spacer(minLength: 4)

                        Button(L("Thử", "Test")) {
                            power.testAlertRule(rule)
                        }
                        .glassButton()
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
        sectionCard(.bluetoothDevices) {
            settingToggleRow(
                L("Hiện thiết bị Bluetooth trong bảng pin ở Thanh Menu", "Show Bluetooth devices in the menu bar battery panel"),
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

        sectionCard(.continuity) {
            HStack(spacing: 8) {
                Text(L("Tự nhận iPhone / iPad dùng chung tài khoản iCloud khi bạn copy bên đó, hoặc khi dùng iPhone làm camera, iPad làm màn hình phụ, hay phản chiếu iPhone.",
                       "Detects an iPhone / iPad on the same iCloud account when you copy there, or when you use an iPhone as a camera, an iPad as a second display, or mirror an iPhone."))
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
                    Text(L("Chưa thấy iPhone / iPad nào đang làm camera hoặc màn hình phụ.", "No iPhone / iPad is acting as a camera or second display right now."))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(L("Copy trên iPhone / iPad rồi dán trên Mac vẫn tự hoạt động, miễn hai máy dùng chung iCloud và bật Wi-Fi, Bluetooth.",
                           "Copying on your iPhone / iPad and pasting on this Mac still works on its own, as long as both share the same iCloud account and have Wi-Fi and Bluetooth on."))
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
                                if dev.isSidecar { handoffBadge(L("Màn hình phụ", "Second display"), active: true) }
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

    // MARK: 7. Bộ nhớ tạm & File

    @ViewBuilder
    private var clipboardSection: some View {
        sectionCard(.clipboard) {
            settingToggleRow(
                L("Dán thẳng vào app khi bấm một mục", "Paste straight into the app when you click an item"),
                subtitle: L("Bấm thẻ trên Tai thỏ hoặc nhấn Return ở bảng nổi sẽ dán thẳng vào app đang dùng (cần quyền Trợ năng; nếu chưa cấp sẽ chỉ sao chép).",
                            "Clicking a clip or pressing Return in the floating panel pastes straight into your active app (requires Accessibility; falls back to copy)."),
                isOn: $clipboardDirectPaste
            )
            Divider()
            settingToggleRow(
                L("Tự đọc chữ trong ảnh đã copy", "Read the text inside copied images"),
                subtitle: L("Cho phép tìm kiếm theo chữ nằm bên trong ảnh chụp màn hình trong Bộ nhớ tạm.",
                            "Lets you search for text inside copied screenshots directly from Clipboard search."),
                isOn: $clipboardImageOCR
            )
            Divider()
            settingToggleRow(
                L("Nhấn ⌃ hai lần để bật / tắt Copy liên tục", "Press ⌃ twice to turn Paste Stack on / off"),
                subtitle: L("Copy liên tục cho bạn copy nhiều thứ liền nhau rồi dán lần lượt, đúng thứ tự đã copy.",
                            "Paste Stack lets you copy several things in a row, then paste them one by one in the same order."),
                isOn: $stackDoubleControl
            )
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
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(L("Các bảng ghim", "Pin boards"))
                    Spacer()
                    Button(L("Tạo bảng…", "New Board…")) {
                        if let name = Prompt.text(
                            title: L("Tạo bảng ghim mới", "Create Pin Board"),
                            message: L("Đặt tên cho bảng ghim mới.", "Name your new pin board."),
                            value: "",
                            ok: L("Tạo", "Create")
                        ) {
                            clipBoards.addBoard(name: name)
                        }
                    }
                    .glassButton()
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(clipBoards.boards) { board in
                            HStack(spacing: 5) {
                                Image(systemName: board.symbol).font(.system(size: 10.5))
                                Text(board.name).font(.system(size: 11.5, weight: .semibold))
                                if board.id != ClipBoard.defaultID {
                                    Button {
                                        if let m = AppDelegate.shared?.model {
                                            clipBoards.deleteBoard(id: board.id, model: m)
                                        }
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 8.5, weight: .bold))
                                    }
                                    .buttonStyle(WindowIconButtonStyle(size: 16, cornerRadius: 4, destructive: true))
                                    .help(L("Xoá bảng (mục bên trong chuyển về Ghim)", "Delete board (items move back to Pinned)"))
                                }
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.primary.opacity(0.07)))
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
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
                        Text(appDisplayName(id)).font(.system(size: 12))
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

        sectionCard(.moveFiles) {
            settingToggleRow(
                L("Bật ⌘X rồi ⌘V để di chuyển file trong Finder", "Use ⌘X then ⌘V to move files in Finder"),
                subtitle: L("Chọn file trong Finder rồi bấm ⌘X để cắt, sang thư mục khác bấm ⌘V để di chuyển.", "Select files in Finder, press ⌘X to cut, then ⌘V in another folder to move."),
                isOn: $finderCutMove
            )
            .onChange(of: finderCutMove) { FileCutMove.shared.refresh() }
        }

    }

    // MARK: Phím tắt

    @ViewBuilder
    private var shortcutsSection: some View {
        sectionCard(.shortcutsGeneral) {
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

        sectionCard(.shortcutsWindows) {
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
    }

    @ViewBuilder
    private var captureSettingsCard: some View {
        sectionCard(.screenshots) {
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
            settingToggleRow(L("Tự lưu và thêm vào Kệ file", "Auto-save and add to Shelf"),
                             subtitle: features.isEnabled(.shelf) ? nil
                                 : L("Kệ file đang tắt: chỉ tự lưu, không thêm vào Kệ", "Shelf is off: saves only, not added to Shelf"),
                             isOn: $captureSettings.autoAddToShelf)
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
        sectionCard(.recording) {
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

            settingControlRow(
                L("Kiểu nén video", "Video compression"),
                subtitle: L("H.264 mở được ở mọi nơi. HEVC cho file nhỏ hơn nhưng một số app và máy cũ không mở được.",
                            "H.264 plays everywhere. HEVC makes smaller files, but some apps and older devices can't open them.")
            ) {
                Picker("", selection: $recordingSettings.codec) {
                    ForEach(RecordingCodec.allCases) { c in Text(c.title).tag(c) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 210)
            }

            Divider()

            settingControlRow(L("Số khung hình mỗi giây", "Frames per second")) {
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

            settingToggleRow(L("Thu cả âm thanh phát ra từ máy", "Record the sound your Mac plays"), isOn: $recordingSettings.captureSystemAudio)
            Divider()
            settingToggleRow(L("Thu âm từ Micro", "Capture microphone"), isOn: $recordingSettings.captureMicrophone)
            Divider()
            settingToggleRow(L("Hiển thị con trỏ chuột", "Show mouse cursor"), isOn: $recordingSettings.showCursor)
            Divider()
            settingToggleRow(L("Hiện khung Webcam nổi khi quay", "Show a floating webcam while recording"), isOn: $recordingSettings.showWebcam)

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
            settingToggleRow(L("Hiện vòng tròn tại chỗ bạn click chuột", "Show a circle where you click"), isOn: $recordingSettings.showClickHighlight)
            Divider()
            settingToggleRow(
                L("Hiện phím bạn đang bấm", "Show the keys you press"),
                subtitle: L("Chỉ hiện các tổ hợp phím (như ⌘C) & phím chức năng, cần quyền Trợ năng.", "Only shows shortcuts (like ⌘C) and special keys; needs Accessibility."),
                isOn: $recordingSettings.showKeystrokes
            )
            Divider()
            // Video quay xong luôn được lưu; công tắc này chỉ thêm vào Kệ nên Kệ file tắt thì nói rõ.
            settingToggleRow(L("Tự thêm video mới vào Kệ file", "Auto-add finished recordings to Shelf"),
                             subtitle: features.isEnabled(.shelf) ? nil
                                 : L("Kệ file đang tắt: video vẫn được lưu, không thêm vào Kệ", "Shelf is off: recordings are still saved, not added to Shelf"),
                             isOn: $recordingSettings.autoAddToShelf)
            Divider()
            settingToggleRow(L("Mở thẳng trình cắt & xuất GIF sau khi dừng", "Open Trim & GIF editor after stopping"), isOn: $recordingSettings.openEditorAfterStop)
        }
    }

    @ViewBuilder
    var displaySettingsCard: some View {
        sectionCard(.displays) {
            settingToggleRow(
                L("Chỉnh độ sáng & loa màn hình rời ngay từ Mac", "Adjust an external display's brightness & speaker from your Mac"),
                subtitle: L("Đổi độ sáng, âm lượng, độ tương phản và cổng nhập qua cáp USB-C / HDMI / DisplayPort. Màn hình cần hỗ trợ tính năng này (thường ghi là DDC⁠/⁠CI).",
                          "Change brightness, volume, contrast and input over the USB-C / HDMI / DisplayPort cable. The display has to support it (usually listed as DDC⁠/⁠CI)."),
                isOn: $displaySettings.enableDDC
            )

            Divider()

            settingToggleRow(
                L("Phím sáng bàn phím chỉnh màn hình rời đang có chuột", "Keyboard brightness keys adjust the external display under the pointer"),
                subtitle: perms.accessibilityTrusted
                    ? L("Khi con trỏ chuột đang ở màn hình rời, phím sáng F1/F2 chỉnh trực tiếp màn hình đó.",
                        "When the cursor is on an external monitor, brightness keys adjust that display.")
                    : L("Yêu cầu quyền Trợ năng để bắt phím sáng phần cứng.",
                        "Requires Accessibility access to intercept hardware brightness keys."),
                isOn: $displaySettings.syncBrightnessKeysToExternal
            )

            Divider()

            settingToggleRow(
                L("Chỉ hiện độ phân giải sắc nét (HiDPI)", "Show only sharp resolutions (HiDPI) by default"),
                subtitle: L("Độ phân giải sắc nét vẽ chữ và hình mịn hơn trên màn hình có mật độ điểm ảnh cao (Retina).",
                            "Sharp resolutions draw text and images more smoothly on high-density (Retina) displays."),
                isOn: $displaySettings.preferHiDPIOnly
            )

            Divider()

            settingControlRow(
                L("Mức tối đa của Giảm sáng thêm", "Maximum extra dimming"),
                subtitle: L("Làm màn hình tối hơn cả mức sáng thấp nhất của phần cứng. Lớp làm tối này không lọt vào ảnh chụp & video quay màn hình.",
                          "Makes the screen darker than its lowest hardware brightness. The dimming never appears in screenshots or screen recordings.")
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

            WrapRow(spacing: 8) {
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
                        Text(L("Đóng cửa sổ màn hình nổi & màn hình ảo", "Close floating screens & virtual displays"))
                    }
                    .glassButton()
                }
            }
        }
    }

    @ViewBuilder
    var cleanerSettingsCard: some View {
        sectionCard(.cleaner) {
            settingToggleRow(
                L("Chuyển tệp dọn dẹp vào Thùng rác (Khuyên dùng)", "Move cleaned files to Trash by default (Recommended)"),
                subtitle: L("Khi tắt tuỳ chọn này, hệ thống sẽ xoá trực tiếp tệp rác sau khi hỏi xác nhận.",
                          "When disabled, junk items are deleted permanently after confirmation."),
                isOn: $cleanerSettings.moveToTrashByDefault
            )

            Divider()

            settingToggleRow(
                L("Quét cả bộ nhớ đệm của công cụ lập trình", "Include programming tool caches"),
                subtitle: L("Dành cho người lập trình: Xcode, Homebrew, npm, CocoaPods, pip, Cargo, Gradle…",
                          "For developers: Xcode, Homebrew, npm, CocoaPods, pip, Cargo, Gradle…"),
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
                subtitle: L("Khi bạn kéo một app vào Thùng rác, Super Notch gợi ý xoá luôn các file thừa mà app đó để lại.",
                          "When you drag an app to the Trash, Super Notch offers to delete the leftover files it left behind."),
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
                .fixedSize()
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
                .fixedSize()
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
                    Label(L("Quyền truy cập ổ đĩa đầy đủ…", "Full Disk Access…"), systemImage: "lock.shield")
                }
                .glassButton()
            }
        }
    }

    @ViewBuilder
    private var permissionsDashboardCard: some View {
        sectionCard(.permissions) {
            HStack {
                Text(L("Kiểm tra trạng thái quyền thực tế từ macOS và mở đúng mục Cài đặt khi cần.",
                       "See which permissions macOS has really granted, and jump straight to the right System Settings page."))
                    .noteText()
                Spacer()
                Button {
                    perms.refresh(forceAutomation: true)
                } label: {
                    Label(L("Kiểm tra lại", "Refresh"), systemImage: "arrow.clockwise")
                }
                .glassButton()
            }

            if perms.isAdHocSigned {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "signature").foregroundStyle(.orange).padding(.top, 2)
                    Text(L("Bản này chưa có chữ ký nhà phát triển, nên mỗi lần cài lại macOS có thể coi là app mới: công tắc Trợ năng / Ghi màn hình vẫn bật nhưng không còn tác dụng. Nếu gặp vậy, bấm Đặt lại rồi cấp quyền lại. Dành cho người lập trình: chạy scripts/setup_dev_cert.sh một lần.",
                           "This copy has no developer signature, so each reinstall may look like a new app to macOS: the Accessibility / Screen Recording switches stay on but stop working. If that happens, press Reset and grant the permission again. For developers: run scripts/setup_dev_cert.sh once."))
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
        sectionCard(.appInfo) {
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

        sectionCard(.updates) {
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

        sectionCard(.support) {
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
                    ClipboardWatcher.writeQuietly(string: value)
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

    // MARK: Lịch, Lời nhắc, Pomodoro & Nghỉ mắt

    @ViewBuilder
    private var calendarAndWellnessSettingsCard: some View {
        sectionCard(.calendar) {
            settingToggleRow(
                L("Bật nhắc lịch họp trước khi bắt đầu", "Alert before meetings start"),
                subtitle: L("Hiện thẻ Tham gia nhanh cho Google Meet, Zoom, Teams, Webex, Whereby và Jitsi.",
                            "Shows a quick Join banner for Google Meet, Zoom, Teams, Webex, Whereby, and Jitsi."),
                isOn: $calendarStore.meetingAlertsEnabled
            )
            if calendarStore.meetingAlertsEnabled {
                Divider()
                settingControlRow(L("Nhắc trước", "Alert lead time")) {
                    Picker("", selection: $calendarStore.meetingAlertLeadMinutes) {
                        Text(L("1 phút", "1 min")).tag(1)
                        Text(L("3 phút", "3 min")).tag(3)
                        Text(L("5 phút", "5 min")).tag(5)
                        Text(L("10 phút", "10 min")).tag(10)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }
            Divider()
            settingToggleRow(L("Ẩn sự kiện cả ngày", "Hide all-day events"), isOn: $calendarStore.hideAllDayEvents)
            let eventCalendars = calendarStore.calendars.filter { !$0.isReminderList }
            if !eventCalendars.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("Chọn lịch hiển thị", "Visible calendars"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(eventCalendars) { cal in
                                let included = !calendarStore.excludedCalendarIDs.contains(cal.id)
                                Button(cal.title) {
                                    calendarStore.toggleCalendarExcluded(cal.id)
                                }
                                .buttonStyle(WindowChipStyle(selected: included, compact: true))
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }

        // Trang này theo khối Ghi chú & Lịch; thẻ Pomodoro & Nghỉ mắt thuộc Tập trung nên có dải "Đang tắt" + Bật riêng.
        if !features.isEnabled(.timer) {
            FeatureOffBanner(feature: .timer, scoped: true)
        }
        sectionCard(.focus) {
            settingToggleRow(
                L("Bật nhắc Nghỉ mắt 20-20-20", "Enable 20-20-20 Eye Break"),
                subtitle: L("Cứ 20 phút nhìn vật cách xa 6 m trong 20 giây cho đỡ mỏi mắt. Chỉ tính lúc bạn dùng máy thật; tự hoãn khi gọi điện, mở camera / mic, toàn màn hình hoặc đang gõ.",
                            "Every 20 minutes, look at something 20 feet (6 m) away for 20 seconds to rest your eyes. Only counts time you actually use the Mac; waits during calls, active mic / camera, full screen or typing."),
                isOn: $eyeBreak.enabled
            )
            if eyeBreak.enabled {
                Divider()
                settingControlRow(L("Chu kỳ nhắc nghỉ mắt", "Eye break interval")) {
                    Picker("", selection: $eyeBreak.workIntervalMinutes) {
                        Text(L("15 phút", "15m")).tag(15)
                        Text(L("20 phút", "20m")).tag(20)
                        Text(L("30 phút", "30m")).tag(30)
                        Text(L("45 phút", "45m")).tag(45)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                Divider()
                settingToggleRow(L("Hoãn khi đang họp / dùng mic & camera", "Wait during calls (mic / camera in use)"), isOn: $eyeBreak.pauseDuringCalls)
                Divider()
                settingToggleRow(L("Hoãn khi toàn màn hình / xem video / quay màn hình", "Wait during full screen / video / screen recording"), isOn: $eyeBreak.pauseDuringFullscreen)
                Divider()
                settingToggleRow(L("Hoãn nhẹ khi đang gõ phím", "Wait for a short pause while you type"), isOn: $eyeBreak.pauseWhileTyping)
                Divider()
                settingToggleRow(L("Làm dịu màn hình trong 20 giây nghỉ", "Gently dim the screen during the 20-second break"), isOn: $eyeBreak.showDimOverlay)
            }
            Divider()
            settingToggleRow(L("Pomodoro: Tự chạy phiên tiếp theo", "Pomodoro: Auto-start next phase"), isOn: $pomodoro.autoStartNext)
            Divider()
            settingToggleRow(L("Pomodoro: Báo nhẹ trước 2 phút", "Pomodoro: 2-minute remaining heads-up"), isOn: $pomodoro.warnTwoMinutesBefore)
        }
    }

    @ViewBuilder
    private var languageAndCurrencySettingsCard: some View {
        sectionCard(.translate) {
            settingToggleRow(
                L("Hiện nút trợ lý nổi cạnh chữ vừa bôi đen", "Show floating assist pill near selected text"),
                subtitle: L("Tự hiện nút Dịch / Từ điển / Đọc khi bôi đen chữ trên trình duyệt, Notes, PDF, trình soạn thảo… hoặc quy đổi VNĐ ngay khi bôi đen giá tiền ($19.99, ¥3,500…). Tự bỏ qua Terminal & trình quản lý mật khẩu.",
                            "Shows a compact Translate / Define / Speak pill on selection across browsers, Notes, PDFs & editors, or instant currency conversion for highlighted prices. Skips Terminals & password managers."),
                isOn: $selectionAssist.enabled
            )
            if selectionAssist.enabled && !perms.accessibilityTrusted {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(L("Cần quyền Trợ năng để nhận chữ vừa bôi đen.", "Needs Accessibility permission to detect selected text."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.orange)
                    Spacer()
                    Button(L("Cấp quyền", "Grant")) { Access.grant() }
                        .glassButton(prominent: true)
                }
                .padding(.top, 2)
            }
            Divider()
            settingControlRow(L("Đơn vị tiền tệ đích mặc định", "Default target currency")) {
                Picker("", selection: $exchangeRates.targetCurrency) {
                    ForEach(CurrencyFormat.supportedQuickTargets, id: \.self) { code in
                        Text(code).tag(code)
                    }
                }
                .labelsHidden()
                .frame(width: 110)
            }
            Divider()
            settingToggleRow(
                L("Tự cập nhật tỷ giá mỗi ngày", "Update exchange rates every day"),
                subtitle: L("Chỉ tải tối đa 1 lần mỗi ngày và nhớ lại để dùng khi không có mạng. Tắt đi thì dùng tỷ giá tham khảo có sẵn trong app và không cần mạng.",
                            "Downloads at most once a day and remembers the rates for when you're offline. Turn off to use the built-in reference rates and never go online."),
                isOn: $exchangeRates.onlineRatesEnabled
            )
        }
    }

    @ViewBuilder
    private var musicAndLyricsSettingsCard: some View {
        sectionCard(.music) {
            settingToggleRow(
                L("Tìm lời bài hát chạy theo nhạc trên mạng", "Look up synced lyrics online"),
                subtitle: L("Chỉ gửi tên bài, ca sĩ, album và thời lượng tới trang lrclib.net, rồi nhớ lại trên máy để dùng khi không có mạng. Khi tắt chỉ dùng lời có sẵn trong Apple Music.",
                            "Only the song title, artist, album and length are sent to lrclib.net, then remembered on this Mac for offline use. When off, only the lyrics already inside Apple Music are used."),
                isOn: $lyricsService.onlineLookupEnabled
            )
            Divider()
            settingToggleRow(
                L("Hiện trước tên bài kế tiếp", "Show the next song coming up"),
                subtitle: L("Hiện tên bài sắp phát trong 10 giây cuối khi nghe Apple Music.",
                            "Shows the name of the next song during the last 10 seconds in Apple Music."),
                isOn: $mediaExtras.showUpNextPreview
            )
            Divider()
            settingControlRow(
                L("Trình phát nhạc nổi", "Floating music player"),
                subtitle: L("Cửa sổ nhỏ kéo đặt ở góc nào cũng được, lời bài hát tự cuộn theo nhạc và có danh sách bài kế tiếp.",
                            "A small window you can drag anywhere, with lyrics that scroll along with the music and the list of what plays next.")
            ) {
                Button(floatingPlayer.isOpen ? L("Đóng trình phát", "Close Player") : L("Mở trình phát nổi", "Open Floating Player")) {
                    if let m = AppDelegate.shared?.model {
                        FloatingPlayerController.shared.toggle(model: m)
                    }
                }
                .glassButton()
            }
        }
    }

    // MARK: Reusable Layout Helpers

    /// Thẻ có id cố định: tìm kiếm cuộn tới đúng thẻ và làm nổi nó. Trang chỉ có một thẻ trùng tên trang thì bỏ tiêu đề thẻ.
    @ViewBuilder
    private func sectionCard<Content: View>(_ card: SettingsCard, @ViewBuilder content: () -> Content) -> some View {
        cardBody(title: card.titleVI == card.page.titleVI ? nil : card.title, content: content)
            .overlay { highlightOverlay(card) }
            .id(card)
    }

    @ViewBuilder
    private func cardBody<Content: View>(title: String?, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                Text(title).font(.system(size: 12.5, weight: .semibold))
            }
            content()
        }
        .font(.system(size: 13))
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard(cornerRadius: 14)
    }

    /// Viền + nền nhấn nhẹ quanh thẻ vừa được tìm thấy.
    private func highlightOverlay(_ card: SettingsCard) -> some View {
        let on = highlightedCard == card
        return RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(Color.accentColor.opacity(on ? 0.85 : 0), lineWidth: 2)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.accentColor.opacity(on ? 0.07 : 0)))
            .allowsHitTesting(false)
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
            settingLabel(title, subtitle: subtitle)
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
                Toggle(title, isOn: isOn)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(disabled)
            }
        }
        .opacity(disabled ? 0.55 : 1.0)
    }

    private func settingControlRow<Control: View>(
        _ title: String,
        subtitle: String? = nil,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(spacing: 12) {
            settingLabel(title, subtitle: subtitle)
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

    private func addExcluded() {
        let ids = chooseAppBundleIDs()
        guard !ids.isEmpty else { return }
        for id in ids where !excluded.contains(id) { excluded.append(id) }
        Prefs.clipExcluded = excluded
    }

    private func relaunchApp() {
        PermissionCenter.relaunchApp()
    }
}

/// Hàng nút tự xuống dòng khi hết chỗ, để một hàng nút dài không làm cả trang rộng hơn cửa sổ Cài đặt.
private struct WrapRow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, usedWidth: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                y += rowHeight + spacing
                x = 0
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            usedWidth = max(usedWidth, x - spacing)
        }
        return CGSize(width: usedWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                y += rowHeight + spacing
                x = bounds.minX
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
