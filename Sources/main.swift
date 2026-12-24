// Super Notch — biến tai thỏ MacBook thành khu tiện ích nhỏ.
// Bản 1: hiệu ứng bung từ tai thỏ, kệ file, bộ nhớ tạm, ghi chú nhanh (lưu vào Apple Notes),
// báo tai nghe kết nối, báo cắm sạc, sóng âm khi có app đang ghi âm, phím tắt ẩn ⌥⌘N.

import AppKit
import SwiftUI
import Combine
import AVFoundation
import CoreAudio
import IOKit.ps
import Carbon.HIToolbox
import ServiceManagement
import UniformTypeIdentifiers
import QuickLookThumbnailing
import CryptoKit
import Security

// MARK: - Hình học tai thỏ

struct NotchGeometry {
    let screenFrame: CGRect
    /// Vẽ theo kiểu tai thỏ (dính mép trên, hai tai cong). Có thể là tai thỏ thật hoặc kiểu "Liền mép trên".
    let hasNotch: Bool
    let width: CGFloat
    let height: CGFloat
    /// Màn hình có tai thỏ thật (MacBook có notch). false = màn hình rời, iPad, MacBook đời cũ…
    var physical: Bool = true
    /// Viên thuốc nổi: khoảng cách tới mép trên màn hình (tai thỏ thật / Liền mép trên = 0).
    var topInset: CGFloat = 0
    /// Cỡ vẽ lúc rảnh (khớp với tai thỏ vật lý hoặc viên thuốc nổi). 0 = bằng width / height.
    var idleWidth: CGFloat = 0
    var idleHeight: CGFloat = 0
    var idleTopRadius: CGFloat = 6
    var idleBottomRadius: CGFloat = 10
    var expandedWidth: CGFloat = 700

    /// Màn hình mặc định: màn hình có tai thỏ, không có thì màn hình chính.
    static func current() -> NotchGeometry {
        let screens = NSScreen.screens
        return of(screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main ?? screens.first)
    }

    static func of(_ screen: NSScreen?) -> NotchGeometry {
        guard let s = screen else {
            return NotchGeometry(screenFrame: .zero, hasNotch: false, width: 120, height: 24, physical: false)
        }
        let expandedW = min(NotchController.expandedWidth, max(480, s.frame.width - 48))
        let top = s.safeAreaInsets.top
        if top > 0, let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea {
            // auxiliaryTopLeftArea & auxiliaryTopRightArea đánh dấu chính xác hai cạnh tai thỏ thật trên mọi
            // dòng MacBook 13"/14"/15"/16" và mọi mức thu phóng HiDPI.
            let auxGap = max(r.minX - l.maxX, s.frame.width - l.width - r.width)
            let idleTopR = max(5, min(8, (top * 0.17).rounded()))
            let idleBotR = max(8, min(13, (top * 0.28).rounded()))
            let idleBodyW = max(auxGap - 2 * idleTopR, 120)
            return NotchGeometry(
                screenFrame: s.frame,
                hasNotch: true,
                width: max(auxGap, 120),
                height: top,
                physical: true,
                topInset: 0,
                idleWidth: idleBodyW,
                idleHeight: top,
                idleTopRadius: idleTopR,
                idleBottomRadius: idleBotR,
                expandedWidth: expandedW
            )
        }
        // Thanh menu ẩn (app toàn màn hình, tự ẩn thanh menu) thì lấy 24.
        let menuH = s.frame.maxY - s.visibleFrame.maxY
        let bar = (menuH >= 20 && menuH <= 60) ? menuH : 24
        let small = Prefs.islandSize == .small
        if Prefs.islandStyle == .attached {
            // "Liền mép trên": khối đen dính sát mép màn hình, giống tai thỏ MacBook Air/Pro trên màn hình rời.
            let h = max(bar, 26)
            let w: CGFloat = small ? 156 : 196
            let topR = max(5, min(7, (h * 0.18).rounded()))
            let botR = max(8, min(11, (h * 0.30).rounded()))
            return NotchGeometry(
                screenFrame: s.frame,
                hasNotch: true,
                width: w,
                height: h,
                physical: false,
                topInset: 0,
                idleWidth: w,
                idleHeight: h,
                idleTopRadius: topR,
                idleBottomRadius: botR,
                expandedWidth: expandedW
            )
        }
        // "Viên thuốc nổi": Dynamic Island giữa thanh menu cho màn hình không có tai thỏ thật.
        let gap = max(3, (bar * 0.14).rounded())
        let idleH = max(18, min(28, bar - 2 * gap))
        let idleW = small ? max(96, (idleH * 4.6).rounded()) : max(124, (idleH * 5.8).rounded())
        let activeH = max(bar - gap, idleH + 2)
        return NotchGeometry(
            screenFrame: s.frame,
            hasNotch: false,
            width: idleW,
            height: activeH,
            physical: false,
            topInset: gap,
            idleWidth: idleW,
            idleHeight: idleH,
            idleTopRadius: 0,
            idleBottomRadius: idleH / 2,
            expandedWidth: expandedW
        )
    }
}

/// Kiểu tai thỏ trên màn hình không có tai thỏ thật.
enum IslandStyle: String, CaseIterable {
    case pill, attached
    var title: String {
        switch self {
        case .pill: return L("Viên thuốc nổi", "Floating pill")
        case .attached: return L("Liền mép trên", "Attached to top")
        }
    }
}

enum IslandSize: String, CaseIterable {
    case small, medium
    var title: String {
        switch self {
        case .small: return L("Nhỏ", "Small")
        case .medium: return L("Vừa", "Medium")
        }
    }
}

// MARK: - Dữ liệu

enum Tab: String, CaseIterable, Identifiable {
    case media, shelf, clipboard, capture, notes, translate, timer, windows, display, system, cleaner
    var id: String { rawValue }
    /// 10 mục cố định luôn hiển thị: ⌃⇧1 → ⌃⇧0 mở thẳng từng mục, hoặc bấm số 1–9, 0 khi tai thỏ đang mở.
    static let permanentTabs: [Tab] = [.shelf, .clipboard, .capture, .notes, .translate, .timer, .windows, .display, .system, .cleaner]
    var isDynamic: Bool { self == .media }
    var number: Int { (Tab.permanentTabs.firstIndex(of: self) ?? -1) + 1 }
    var title: String {
        switch self {
        case .media: return L("Nhạc", "Music")
        case .shelf: return L("Kệ file", "Shelf")
        case .clipboard: return L("Bộ nhớ tạm", "Clipboard")
        case .capture: return L("Chụp & Quay", "Capture")
        case .notes: return L("Ghi chú & Lịch", "Notes & Calendar")
        case .translate: return L("Dịch nhanh", "Translate")
        case .timer: return L("Tập trung", "Focus")
        case .windows: return L("Cửa sổ", "Windows")
        case .display: return L("Màn hình", "Display")
        case .system: return L("Hệ thống", "System")
        case .cleaner: return L("Dọn dẹp", "Cleaner")
        }
    }
    /// Một màu nhấn tương tác duy nhất theo Apple HIG macOS (`Color.accentColor`),
    /// màu trạng thái chỉ dùng đúng 3 mức Positive / Warning / Destructive.
    var tint: Color { NotchPalette.accent }
    var symbol: String {
        switch self {
        case .media: return "music.note"
        case .shelf: return "tray.full"
        case .clipboard: return "doc.on.clipboard"
        case .capture: return "camera.viewfinder"
        case .notes: return "square.and.pencil"
        case .translate: return "character.bubble"
        case .timer: return "timer"
        case .windows: return "macwindow.on.rectangle"
        case .display: return "display.2"
        case .system: return "cpu"
        case .cleaner: return "sparkles"
        }
    }

    static func migrated(rawValue: String) -> Tab? {
        switch rawValue {
        case "tools": return .cleaner
        default: return Tab(rawValue: rawValue)
        }
    }
}

enum NotesHubSubTab: String, CaseIterable, NotchSubTabItem {
    case notes
    case schedule
    var id: String { rawValue }
    var title: String {
        switch self {
        case .notes: return L("Ghi chú", "Notes")
        case .schedule: return L("Lịch & Việc", "Calendar & Tasks")
        }
    }
    var symbol: String {
        switch self {
        case .notes: return "square.and.pencil"
        case .schedule: return "calendar"
        }
    }
}

enum TranslateHubSubTab: String, CaseIterable, NotchSubTabItem {
    case translate
    case dictionary
    case currency
    var id: String { rawValue }
    var title: String {
        switch self {
        case .translate: return L("Dịch", "Translate")
        case .dictionary: return L("Từ điển", "Dictionary")
        case .currency: return L("Tiền tệ", "Currency")
        }
    }
    var symbol: String {
        switch self {
        case .translate: return "translate"
        case .dictionary: return "character.book.closed"
        case .currency: return "dollarsign.arrow.circlepath"
        }
    }
}

enum TimerHubSubTab: String, CaseIterable, NotchSubTabItem {
    case timer
    case pomodoro
    case eyeBreak
    case keepAwake
    var id: String { rawValue }
    var title: String {
        switch self {
        case .timer: return L("Hẹn giờ", "Timer")
        case .pomodoro: return "Pomodoro"
        case .eyeBreak: return L("Nghỉ mắt", "Eye Break")
        case .keepAwake: return L("Giữ thức", "Keep Awake")
        }
    }
    var symbol: String {
        switch self {
        case .timer: return "timer"
        case .pomodoro: return "flame.fill"
        case .eyeBreak: return "eye.fill"
        case .keepAwake: return "cup.and.saucer.fill"
        }
    }
}

enum Transient: Equatable {
    case bluetooth(BluetoothDeviceBattery)
    case charging(percent: Int, watts: Double? = nil, adapterWatts: Int? = nil, limit: Int? = nil)
    case unplugged(percent: Int)
    case powerAlert(ActiveAlertPresentation)
    case copied(ClipItem, stackIndex: Int?)
    case fileCut(count: Int, firstName: String?)
    case handoffSyncing(deviceName: String?, deviceKind: HandoffDeviceKind)
    case handoffDevice(HandoffDeviceEvent)
    case handoffActivity(HandoffAppActivity)
    case screenshot(CapturedScreenshot)
    case recording(RecordedVideo)
    case permissionRequired(PermissionKind)
    case appLeftovers(AppLeftoverNotification)
    case timerDone(minutes: Int)
    case meetingAlert(CalendarEventItem)
    case eyeBreak
    case offline
    case online
    case colorPicked(hex: String)
    case displayOSD(symbol: String, title: String, valueText: String, fraction: Double, tintHex: String)
    case updateAvailable(Updater.Release)
    case message(symbol: String, title: String, detail: String)

    /// Các thông báo có nút thao tác rõ ràng giữ nguyên cho đến khi người dùng bấm nút hoặc đóng (✕).
    var requiresUserAction: Bool {
        switch self {
        case .screenshot, .recording, .permissionRequired, .appLeftovers, .handoffActivity, .updateAvailable, .meetingAlert, .eyeBreak:
            return true
        default:
            return false
        }
    }

    /// Khối sinh ra thông báo này: khối đang tắt thì không hiện. nil = lõi (pin, mạng, quyền, cập nhật, Handoff…).
    /// Mục chép qua Handoff chỉ theo công tắc Handoff (spec §6.4: Handoff không phụ thuộc khối nào).
    var feature: Feature? {
        switch self {
        case .copied(let item, _): return item.isHandoff ? nil : .clipboard
        case .fileCut: return .shelf
        case .screenshot, .recording, .colorPicked: return .capture
        case .appLeftovers: return .cleaner
        case .timerDone, .eyeBreak: return .timer
        case .meetingAlert: return .notes
        case .displayOSD: return .display
        case .bluetooth, .charging, .unplugged, .powerAlert, .handoffSyncing, .handoffDevice, .handoffActivity,
             .permissionRequired, .offline, .online, .updateAvailable, .message:
            return nil
        }
    }
}

/// Thứ hiện ở dạng gọn hai bên tai thỏ, theo đúng thứ tự ưu tiên (thứ đứng trước thắng).
/// Một nguồn duy nhất cho `IslandView.phase`, hai cánh dạng gọn, `NotchController.compactShowing` và thứ tự mở của `expand()`.
enum CompactItem: CaseIterable {
    case scrollCapture, captureCountdown, recordCountdown, screenRecording, pasteStack, micRecording,
         timer, eyeBreak, pomodoro, meeting, downloads, music, keepAwake

    /// Khối cần bật để hiện. nil = lõi (chấm ghi âm micro không thuộc khối nào).
    var feature: Feature? {
        switch self {
        case .scrollCapture, .captureCountdown, .recordCountdown, .screenRecording: return .capture
        case .pasteStack: return .clipboard
        case .micRecording: return nil
        case .timer, .eyeBreak, .pomodoro, .keepAwake: return .timer
        case .meeting: return .notes
        case .downloads: return .shelf
        case .music: return .media
        }
    }

    /// Hàm thuần: giữ các thứ đang chạy mà khối của chúng đang bật, theo thứ tự ưu tiên.
    static func resolve(active: Set<CompactItem>, features: Set<Feature>) -> [CompactItem] {
        allCases.filter { item in
            guard active.contains(item) else { return false }
            guard let f = item.feature else { return true }
            return features.contains(f)
        }
    }
}

struct NowPlaying: Equatable {
    var title: String
    var artist: String
    var album: String
    var duration: Double
    var elapsed: Double
    var timestamp: Date
    var rate: Double
    var playing: Bool
    var pid: Int32

    func position(at now: Date) -> Double {
        guard duration > 0 else { return 0 }
        let r = playing ? (rate > 0 ? rate : 1) : 0
        return min(max(elapsed + now.timeIntervalSince(timestamp) * r, 0), duration)
    }
    var appName: String { NSRunningApplication(processIdentifier: pid)?.localizedName ?? "" }
}

enum TimerMode: String { case stopwatch, countdown }

struct TimerState: Equatable {
    var mode: TimerMode = .stopwatch
    var running = false
    var startedAt: Date?
    var accumulated: TimeInterval = 0
    var countdownTotal: TimeInterval = 5 * 60

    var active: Bool { running || accumulated > 0 }
    func elapsed(at now: Date) -> TimeInterval {
        accumulated + (startedAt.map { now.timeIntervalSince($0) } ?? 0)
    }
    func display(at now: Date) -> TimeInterval {
        mode == .stopwatch ? elapsed(at: now) : max(countdownTotal - elapsed(at: now), 0)
    }
}

func formatClock(_ t: TimeInterval, alwaysHours: Bool = false) -> String {
    let s = max(0, Int(t.rounded(.down)))
    if alwaysHours || s >= 3600 {
        return String(format: "%02d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
    }
    return String(format: "%02d:%02d", s / 60, s % 60)
}

struct RecordingInfo: Equatable {
    var appName: String
    var bundleID: String?
    var pid: pid_t
    /// Thời gian đã ghi của các đoạn trước (cộng dồn qua các lần tạm dừng).
    var accumulated: TimeInterval = 0
    /// Lúc bắt đầu đoạn đang ghi; nil = đang tạm dừng.
    var segmentStart: Date?
    var pausedAt: Date?

    var paused: Bool { segmentStart == nil }
    func elapsed(at now: Date) -> TimeInterval {
        accumulated + (segmentStart.map { now.timeIntervalSince($0) } ?? 0)
    }
}

@MainActor
final class NotchModel: ObservableObject {
    @Published var expanded = false
    var lastPermanentTab: Tab = .shelf
    @Published var tab: Tab = .shelf {
        didSet {
            if tab != oldValue {
                clipMulti = []
                if let cached = tabHeights[tab] {
                    expandedHeight = cached
                }
            }
            if !tab.isDynamic { lastPermanentTab = tab }
        }
    }
    @Published var transient: Transient?
    @Published var recording: RecordingInfo?
    @Published var hidden = false
    @Published var hasNotch = true
    /// Màn hình đang hiện có tai thỏ thật không (kiểu "Liền mép trên" vẽ như tai thỏ nhưng vẫn là false).
    @Published var physicalNotch = true
    /// App phía trước đang toàn màn hình (luôn cập nhật dù tắt ẩn tai thỏ, dùng cho Nghỉ mắt thông minh).
    @Published var isFrontAppFullscreen = false
    /// App phía trước đang toàn màn hình trên màn hình không tai thỏ: ẩn lúc rảnh và dạng gọn để khỏi che nội dung.
    @Published var fullscreenHidden = false
    @Published var notchWidth: CGFloat = 190
    @Published var notchHeight: CGFloat = 32
    /// Cỡ vẽ lúc rảnh và khoảng cách mép trên (khớp tai thỏ thật hoặc viên thuốc nổi).
    @Published var idleSize: CGSize = .zero
    @Published var idleTopRadius: CGFloat = 6
    @Published var idleBottomRadius: CGFloat = 10
    @Published var expandedWidth: CGFloat = 640
    @Published var topInset: CGFloat = 0
    @Published var shelf: [URL] = []
    @Published var shelfSelection: Set<URL> = []
    var shelfAnchor: URL?
    var marqueeActive = false
    @Published var clips: [ClipItem] = []
    @Published var pins: [ClipItem] = []
    @Published var clipFilter: ClipFilter = .recent {
        // Đổi Gần đây / Ghim / Riêng tư là đổi cả kho thẻ: bỏ vùng chọn cũ.
        didSet { if clipFilter != oldValue { clipMulti = []; clipAnchor = nil } }
    }
    @Published var clipBoardID: String? = nil
    @Published var clipCategory: ClipCategory?
    @Published var clipApp: String?
    @Published var shelfKind: ShelfKind?
    @Published var shelfHover: URL?
    @Published var libraryTab: LibraryTab = .clipboard {
        didSet { if libraryTab != oldValue { clipMulti = [] } }
    }
    @Published var clipSearch = ""
    @Published var clipSelection: UUID?
    /// Các thẻ Bộ nhớ tạm đang chọn nhiều (kéo khung ở chỗ trống, ⌘ hoặc ⇧ bấm thẻ, ⌘A).
    @Published var clipMulti: Set<UUID> = []
    var clipAnchor: UUID?
    @Published var clipFlash: UUID?
    @Published var shelfStatus: String?
    @Published var shelfBusy = false
    @Published var keyboardLockUntil: Date?
    @Published var lockEscCount = 0
    @Published var lastColor: String?
    @Published var notes: [NoteItem] = []
    @Published var noteDraft = ""
    @Published var noteStatus: String?
    @Published var noteNeedsAutomation = false
    @Published var editingNoteID: UUID? = nil
    @Published var notesSyncing = false
    @Published var notesSyncFolder: String = Prefs.notesSyncFolder
    @Published var availableNoteFolders: [String] = [NotesSyncManager.defaultFolderName]
    @Published var noteSearch = ""
    @Published var notesSubTab: NotesHubSubTab = .notes
    @Published var translateSubTab: TranslateHubSubTab = .translate
    @Published var dropTargeted = false
    @Published var micDenied = false
    @Published var nowPlaying: NowPlaying?
    @Published var artwork: NSImage?
    @Published var timer = TimerState()
    @Published var timerSubTab: TimerHubSubTab = .timer
    /// Copy liên tục: nil = đang tắt; các mục đã copy theo thứ tự.
    @Published var stack: [ClipItem]?
    @Published var stackPasted = 0
    /// File đang tải trong thư mục Tải về (nil = không có).
    @Published var downloads: DownloadSummary?
    /// Từng file đang tải (thẻ ở đầu Kệ file).
    @Published var downloadItems: [DownloadItem] = []
    /// Bộ nhớ tạm riêng tư: chỉ có dữ liệu khi đã mở khoá.
    @Published var privateClips: [ClipItem] = []
    @Published var privateUnlocked = false
    @Published var privateCount = 0
    @Published var privateStatus: String?
    @Published var privateFlash = false
    /// Keep Awake + Banner hợp nhất + Cập nhật.
    @Published var keepAwakeActive = false
    @Published var keepAwakeEndsAt: Date?
    @Published var bannerHover = false
    @Published var transientPersistent = false
    @Published var copyPinTick = 0
    @Published var updateAvailableVersion: String?
    @Published var pendingUpdateNotification: Updater.Release?

    /// Kích thước động ôm sát nội dung cho từng trạng thái của Tai thỏ.
    @Published var expandedHeight: CGFloat = 190
    @Published var bannerHeight: CGFloat = 94
    @Published var compactWingWidth: CGFloat = 32
    private var tabHeights: [Tab: CGFloat] = [:]

    /// Phần trên cùng dành cho dải hai cánh (NotchHeader): có tai thỏ thật = cao bằng tai thỏ + 1, còn không = chỗ cũ (8/10) + dải 30 pt.
    /// Chặn chiều cao 96…296 tính từ mốc này, nên hàng viên thuốc + nội dung vẫn nằm trong khoảng cũ.
    var expandedTopInset: CGFloat { wingStripTop + wingStripHeight + 1 }
    var bannerTopInset: CGFloat { physicalNotch ? notchHeight + 2 : 10 }
    var compactCenterGap: CGFloat { hasNotch ? notchWidth + 12 : 24 }
    var maxCompactWingWidth: CGFloat { min(200, max(28, floor((expandedWidth - compactCenterGap - 28) / 2))) }
    var resolvedCompactWidth: CGFloat { compactCenterGap + 2 * (compactWingWidth + 14) }
    var resolvedBannerHeight: CGFloat { max(bannerTopInset + 44, min(bannerTopInset + 116, bannerHeight)) }
    var resolvedExpandedHeight: CGFloat { max(expandedTopInset + 96, min(expandedTopInset + 296, expandedHeight)) }

    func clearCachedHeights() {
        tabHeights.removeAll()
        bannerHeight = bannerTopInset + 56
        expandedHeight = expandedTopInset + 190
        compactWingWidth = min(compactWingWidth, maxCompactWingWidth)
    }

    func setMeasuredExpandedHeight(_ raw: CGFloat, for tab: Tab) {
        let clamped = max(expandedTopInset + 96, min(expandedTopInset + 296, ceil(raw)))
        tabHeights[tab] = clamped
        if tab == self.tab && abs(clamped - expandedHeight) >= 1 {
            expandedHeight = clamped
        }
    }

    func setMeasuredBannerHeight(_ raw: CGFloat) {
        let clamped = max(bannerTopInset + 44, min(bannerTopInset + 116, ceil(raw)))
        if abs(clamped - bannerHeight) >= 1 {
            bannerHeight = clamped
        }
    }

    /// Thu hẹp tai thỏ gọn có độ trễ: số đang chạy (tốc độ, %, đồng hồ) dao động vài pt thì không co giãn liên tục.
    private var compactShrinkWork: DispatchWorkItem?
    private var compactShrinkImmediate = true

    /// Gọi khi dạng gọn vừa xuất hiện: lần đo đầu tiên được áp ngay (kể cả nhỏ hơn bề ngang cũ).
    func beginCompactMeasurement() {
        compactShrinkImmediate = true
    }

    func setMeasuredCompactWingWidth(_ raw: CGFloat) {
        let clamped = max(24, min(maxCompactWingWidth, ceil(raw) + 2))
        let delta = clamped - compactWingWidth
        // Nở ra: áp ngay để nội dung không bị cắt.
        // Thu lại nhiều (đổi hẳn loại nội dung) hoặc lần đo đầu: áp ngay.
        if delta >= 1 || delta <= -24 || (compactShrinkImmediate && delta <= -1) {
            compactShrinkWork?.cancel()
            compactShrinkWork = nil
            compactShrinkImmediate = false
            compactWingWidth = clamped
            return
        }
        compactShrinkImmediate = false
        guard delta <= -1 else {
            compactShrinkWork?.cancel()
            compactShrinkWork = nil
            return
        }
        // Thu lại ít: chờ giá trị ổn định 1,5 giây rồi mới thu.
        compactShrinkWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.compactShrinkWork = nil
                if clamped < self.compactWingWidth { self.compactWingWidth = clamped }
            }
        }
        compactShrinkWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    var musicCompact: Bool { Prefs.showMusic && nowPlaying?.playing == true && !(nowPlaying?.title.isEmpty ?? true) }
    /// Đang thực sự phát âm thanh / video (không rỗng tiêu đề).
    var hasPlayingMedia: Bool { nowPlaying?.playing == true && !(nowPlaying?.title.isEmpty ?? true) }
    /// Tab Nhạc chỉ hiện khi đang phát, hoặc người dùng đang mở tab Nhạc và vừa tạm dừng (chưa đóng/chuyển tab).
    var showsMediaTab: Bool { hasPlayingMedia || (expanded && tab == .media && !(nowPlaying?.title.isEmpty ?? true)) }
    var timerCompact: Bool { Prefs.showTimer && timer.running }
    var keepAwakeCompact: Bool { keepAwakeActive }

    /// Các thứ đang chạy cần dạng gọn (chưa lọc theo khối bật).
    var activeCompactItems: Set<CompactItem> {
        var s: Set<CompactItem> = []
        if ScrollingCaptureController.shared.isActive { s.insert(.scrollCapture) }
        if CaptureEngine.shared.countdownRemaining > 0 { s.insert(.captureCountdown) }
        let recorder = ScreenRecorderEngine.shared
        if recorder.countdownRemaining > 0 { s.insert(.recordCountdown) }
        if recorder.isActive { s.insert(.screenRecording) }
        if stack != nil { s.insert(.pasteStack) }
        if recording != nil { s.insert(.micRecording) }
        if timerCompact { s.insert(.timer) }
        if EyeBreakEngine.shared.isBreakActive { s.insert(.eyeBreak) }
        if Prefs.showTimer && PomodoroEngine.shared.isCompactVisible { s.insert(.pomodoro) }
        if Prefs.showCalendarCompact && CalendarReminderStore.shared.compactMeetingEvent != nil { s.insert(.meeting) }
        if downloads != nil { s.insert(.downloads) }
        if musicCompact { s.insert(.music) }
        if keepAwakeCompact { s.insert(.keepAwake) }
        return s
    }

    /// Các thứ dạng gọn được hiện với bộ khối `features`, theo thứ tự ưu tiên.
    func compactItems(features: Set<Feature>) -> [CompactItem] {
        CompactItem.resolve(active: activeCompactItems, features: features)
    }

    /// Thứ đang chiếm dạng gọn (nil = không có gì, tai thỏ rảnh).
    func compactItem(features: Set<Feature>) -> CompactItem? { compactItems(features: features).first }

    /// Mở tai thỏ khi đang có dạng gọn: vào thẳng mục của thứ đó. Đang tải file thì Kệ file đi trước,
    /// còn lại theo thứ tự ưu tiên của dạng gọn. Trả về false nếu không có thứ nào có mục để mở.
    @discardableResult
    func applyCompactPriority(features: Set<Feature>) -> Bool {
        let items = compactItems(features: features)
        if items.contains(.downloads) { tab = .shelf; return true }
        for item in items {
            switch item {
            case .timer: timerSubTab = .timer; tab = .timer
            case .eyeBreak: timerSubTab = .eyeBreak; tab = .timer
            case .pomodoro: timerSubTab = .pomodoro; tab = .timer
            case .meeting: notesSubTab = .schedule; tab = .notes
            case .music: tab = .media
            case .keepAwake: timerSubTab = .keepAwake; tab = .timer
            default: continue
            }
            return true
        }
        return false
    }

    /// Mục dự phòng khi mục mong muốn không mở được (khối tắt, hoặc Nhạc không còn phát).
    func fallbackTab(preferred: Tab? = nil, enabled: Set<Feature>) -> Tab {
        FeatureRules.fallbackTab(preferred: preferred, last: lastPermanentTab, enabled: enabled)
    }

    /// Mục đang mở thuộc khối vừa tắt: chuyển ngay sang mục dự phòng, không để thân tai thỏ trống.
    func ensureVisibleTab() { ensureVisibleTab(enabled: FeatureCenter.shared.enabled) }

    /// Bản nhận bộ khối trực tiếp: dùng trong `sink` của `$enabled` (phát trước khi gán) và trong kiểm thử.
    func ensureVisibleTab(enabled: Set<Feature>) {
        guard !enabled.contains(Feature(tab: tab)) else { return }
        tab = fallbackTab(enabled: enabled)
    }

    var draggingOut = false
    private var transientTimer: Timer?
    private var shelfStatusWork: DispatchWorkItem?

    /// Dòng báo ngắn trong mục Cửa sổ (chỉnh cửa sổ không được, thiếu quyền…).
    @Published var toolStatus: String?
    private var toolStatusWork: DispatchWorkItem?
    func flashToolStatus(_ text: String) {
        toolStatus = text
        toolStatusWork?.cancel()
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.toolStatus = nil } }
        toolStatusWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: w)
    }

    func flashShelfStatus(_ text: String) {
        shelfStatus = text
        shelfStatusWork?.cancel()
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.shelfStatus = nil } }
        shelfStatusWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 7, execute: w)
    }

    init() {
        let d = UserDefaults.standard
        if let paths = d.stringArray(forKey: "shelf") {
            let loaded = paths.map { URL(fileURLWithPath: $0) }
            if !d.bool(forKey: "shelfNewestFirstMigrated") {
                shelf = loaded.reversed()
                d.set(shelf.map(\.path), forKey: "shelf")
                d.set(true, forKey: "shelfNewestFirstMigrated")
            } else {
                shelf = loaded
            }
        } else {
            d.set(true, forKey: "shelfNewestFirstMigrated")
        }
        if let data = d.data(forKey: "notes"), let list = try? JSONDecoder().decode([NoteItem].self, from: data) {
            notes = list
        }
    }

    func showTransient(_ t: Transient, seconds: Double = 3, persistent: Bool = false, bypassFilter: Bool = false) {
        if !bypassFilter && PresentationModeController.shared.isActive { return }
        if !bypassFilter && !Prefs.isNotificationAllowed(for: t) { return }
        let interactive: Bool = {
            switch t {
            case .copied, .handoffActivity, .screenshot, .recording, .permissionRequired, .appLeftovers, .powerAlert, .updateAvailable, .meetingAlert, .eyeBreak:
                return true
            default:
                return false
            }
        }()
        if !interactive || transient == nil {
            bannerHover = false
        }
        let resolvedPersistent: Bool = {
            if persistent { return true }
            if t.requiresUserAction { return Prefs.keepActionableNotifications }
            return false
        }()
        let resolvedDuration: Double = {
            if case .displayOSD = t { return min(seconds, 1.8) }
            if t.requiresUserAction { return Prefs.actionableNotificationDuration }
            return Prefs.standardNotificationDuration
        }()
        transient = t
        transientPersistent = resolvedPersistent
        transientTimer?.invalidate()
        transientTimer = nil
        if !resolvedPersistent && !(bannerHover && Prefs.pauseBannerOnHover) {
            transientTimer = Timer.scheduledTimer(withTimeInterval: resolvedDuration, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.dismissTransient()
                }
            }
        }
        AppDelegate.shared?.controller.transientChanged()
    }

    func showUpdateBanner(_ rel: Updater.Release, bypassFilter: Bool = false) {
        if expanded {
            pendingUpdateNotification = rel
            return
        }
        guard !hidden, keyboardLockUntil == nil else { return }
        pendingUpdateNotification = nil
        showTransient(.updateAvailable(rel), persistent: false, bypassFilter: bypassFilter)
    }

    func updateChargingTransient(percent: Int, watts: Double?, adapterWatts: Int?, limit: Int?) {
        guard case .charging(_, let oldW, let oldA, let oldL) = transient else { return }
        let resolvedAdapter = (adapterWatts ?? 0) > 0 ? adapterWatts : oldA
        let resolvedWatts = watts ?? oldW
        let updated = Transient.charging(percent: percent, watts: resolvedWatts, adapterWatts: resolvedAdapter, limit: limit ?? oldL)
        guard updated != transient else { return }
        transient = updated
        if (oldA ?? 0) != (resolvedAdapter ?? 0), (resolvedAdapter ?? 0) > 0, !transientPersistent, !(bannerHover && Prefs.pauseBannerOnHover) {
            transientTimer?.invalidate()
            transientTimer = Timer.scheduledTimer(withTimeInterval: Prefs.standardNotificationDuration, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.dismissTransient() }
            }
        }
    }

    func showCopiedToast(_ item: ClipItem) {
        let allowToast = item.isHandoff ? (Prefs.showCopyToast && Prefs.handoffNotifications) : Prefs.showCopyToast
        guard Prefs.notchNotificationsEnabled, allowToast, !hidden, !fullscreenHidden, !expanded, keyboardLockUntil == nil else { return }
        if transientPersistent { return }
        switch transient {
        case .screenshot, .recording, .permissionRequired, .appLeftovers, .updateAvailable, .meetingAlert, .eyeBreak: return
        default: break
        }
        bannerHover = false
        showTransient(.copied(item, stackIndex: stack?.count), seconds: item.isHandoff ? 3.2 : 2.6, persistent: false)
    }

    func showFileCutToast(urls: [URL]) {
        guard Prefs.notchNotificationsEnabled, Prefs.showCopyToast, !hidden, !fullscreenHidden, !expanded, keyboardLockUntil == nil else { return }
        if transientPersistent { return }
        switch transient {
        case .screenshot, .recording, .permissionRequired, .appLeftovers, .updateAvailable, .meetingAlert, .eyeBreak: return
        default: break
        }
        bannerHover = false
        showTransient(.fileCut(count: urls.count, firstName: urls.first?.lastPathComponent), seconds: 2.2, persistent: false)
    }

    func showHandoffSyncingToast(deviceName: String?, deviceKind: HandoffDeviceKind) {
        guard Prefs.notchNotificationsEnabled, Prefs.showCopyToast, Prefs.handoffNotifications, !hidden, !fullscreenHidden, !expanded, keyboardLockUntil == nil else { return }
        if transientPersistent { return }
        switch transient {
        case .screenshot, .recording, .permissionRequired, .copied, .appLeftovers, .updateAvailable, .meetingAlert, .eyeBreak: return
        default: break
        }
        bannerHover = false
        showTransient(.handoffSyncing(deviceName: deviceName, deviceKind: deviceKind), seconds: 4.5, persistent: false)
    }

    func hideHandoffSyncingTransient() {
        if case .handoffSyncing = transient { dismissTransient() }
    }

    func hideHandoffActivityTransient() {
        if case .handoffActivity = transient { dismissTransient() }
    }

    func showHandoffDeviceToast(_ event: HandoffDeviceEvent) {
        guard Prefs.notchNotificationsEnabled, Prefs.handoffNotifications, !hidden, !fullscreenHidden, !expanded, keyboardLockUntil == nil else { return }
        if transientPersistent { return }
        switch transient {
        case .screenshot, .recording, .permissionRequired, .appLeftovers, .updateAvailable, .meetingAlert, .eyeBreak: return
        default: break
        }
        bannerHover = false
        showTransient(.handoffDevice(event), seconds: 3.6, persistent: false)
    }

    func showHandoffActivityToast(_ activity: HandoffAppActivity) {
        guard Prefs.notchNotificationsEnabled, Prefs.handoffNotifications, !hidden, !fullscreenHidden, !expanded, keyboardLockUntil == nil else { return }
        if transientPersistent { return }
        switch transient {
        case .screenshot, .recording, .permissionRequired, .copied, .appLeftovers, .updateAvailable, .meetingAlert, .eyeBreak: return
        default: break
        }
        bannerHover = false
        showTransient(.handoffActivity(activity), seconds: 4.5, persistent: false)
    }

    func hideCopiedTransient() {
        if case .copied = transient { dismissTransient() }
    }

    func dismissTransient() {
        let wasAlert: Bool = {
            if case .powerAlert = transient { return true }
            return false
        }()
        transientTimer?.invalidate()
        transientTimer = nil
        transientPersistent = false
        bannerHover = false
        transient = nil
        if wasAlert {
            SystemSoundPlayer.shared.stop()
            BorderGlowController.shared.hide()
        }
        AppDelegate.shared?.controller.transientChanged()
    }

    func showsTransientAsCompact(_ t: Transient) -> Bool {
        guard Prefs.prefersCompactStyle(for: t) else { return false }
        if case .copied = t, bannerHover {
            return false
        }
        // Chữ tự do (tên thiết bị, tiêu đề) dài hơn cánh tai thỏ gọn: hiện dạng banner cho đủ chữ thay vì cắt "…".
        return compactLabelFits(t)
    }

    /// Ước bề ngang cánh trái của dạng gọn (icon ~17pt + khe 5pt + chữ 11.5pt semibold) so với cánh tối đa.
    private func compactLabelFits(_ t: Transient) -> Bool {
        let label: String?
        switch t {
        case .bluetooth(let dev): label = dev.name
        case .displayOSD(_, let title, _, _, _): label = title
        case .handoffSyncing(let deviceName, _): label = deviceName
        case .handoffDevice(let event): label = event.title
        case .message(_, let title, _): label = title
        default: label = nil
        }
        guard let label, !label.isEmpty else { return true }
        let font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        let textWidth = ceil((label as NSString).size(withAttributes: [.font: font]).width)
        return textWidth + 22 <= maxCompactWingWidth - 2
    }

    func setBannerHover(_ inside: Bool) {
        guard bannerHover != inside else { return }
        let isHoverExpandableCopy: Bool = {
            if case .copied = transient, Prefs.compactNotifCopy { return true }
            return false
        }()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
            bannerHover = inside
        }
        if Prefs.pauseBannerOnHover || isHoverExpandableCopy {
            if inside {
                transientTimer?.invalidate()
                transientTimer = nil
            } else if transient != nil && !transientPersistent {
                let base = (transient?.requiresUserAction == true) ? Prefs.actionableNotificationDuration : Prefs.standardNotificationDuration
                let delay = min(1.6, max(0.9, base * 0.35))
                transientTimer?.invalidate()
                transientTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated { self?.dismissTransient() }
                }
            }
        }
        AppDelegate.shared?.controller.transientChanged()
    }

    func pinCopied(_ item: ClipItem) {
        ClipboardWatcher.shared?.togglePin(item)
        copyPinTick += 1
    }

    func translateCopied(_ item: ClipItem) {
        guard let text = item.text else { return }
        dismissTransient()
        TranslateModel.shared.start(text: text)
    }

    func deleteCopied(_ item: ClipItem) {
        ClipboardWatcher.shared?.remove(item)
        dismissTransient()
    }


    // Kệ file (mới nhất đứng đầu)
    func addToShelf(_ urls: [URL]) {
        var seen = Set<URL>()
        let incoming = urls.filter { seen.insert($0).inserted }
        guard !incoming.isEmpty else { return }
        shelf.removeAll { seen.contains($0) }
        shelf.insert(contentsOf: incoming, at: 0)
        saveShelf()
    }
    /// File tải xong tự lên kệ: kệ quá 60 file thì bớt file cũ nhất (file không còn trước, rồi file trong Tải về).
    /// Chỉ bỏ khỏi kệ, file vẫn nằm nguyên trong máy.
    func trimShelfAfterDownload(limit: Int = 60) {
        guard shelf.count > limit else { return }
        var list = shelf
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0].standardizedFileURL.path
        // Lượt 1: file không còn. Lượt 2: file trong Tải về. Đi từ cũ nhất (cuối danh sách).
        for pass in 0..<2 {
            var i = list.count - 1
            while list.count > limit, i >= 0 {
                let u = list[i]
                let drop = pass == 0 ? !FileManager.default.fileExists(atPath: u.path)
                                     : u.standardizedFileURL.path.hasPrefix(downloads + "/")
                if drop { list.remove(at: i) }
                i -= 1
            }
        }
        guard list.count != shelf.count else { return }
        shelfSelection.formIntersection(list)
        shelf = list
        saveShelf()
    }
    func removeFromShelf(_ url: URL) { removeFromShelf([url]) }
    func removeFromShelf(_ urls: [URL]) {
        let drop = Set(urls)
        shelf.removeAll { drop.contains($0) }
        shelfSelection.subtract(drop)
        saveShelf()
    }
    func clearShelf() {
        shelf.removeAll()
        shelfSelection = []
        shelfAnchor = nil
        saveShelf()
    }
    /// File đang chọn, theo đúng thứ tự trên kệ.
    var selectedShelf: [URL] { shelf.filter { shelfSelection.contains($0) } }
    func saveShelfNow() { saveShelf() }
    private func saveShelf() {
        UserDefaults.standard.set(shelf.map(\.path), forKey: "shelf")
    }

    // Ghi chú
    func saveNotes() {
        // Không cắt danh sách trong bộ nhớ; khi lưu giữ hết ghi chú chưa đồng bộ + tối đa 200 ghi chú đã đồng bộ.
        let keep = NotesSyncManager.shared.notesForPersistence(notes)
        if let data = try? JSONEncoder().encode(keep) {
            UserDefaults.standard.set(data, forKey: "notes")
        }
    }
}

// MARK: - Hình tai thỏ

struct NotchShape: Shape {
    var bottomRadius: CGFloat
    var topRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(bottomRadius, topRadius) }
        set { bottomRadius = newValue.first; topRadius = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        let t = max(0, min(topRadius, r.width / 4, r.height / 2))
        let b = max(0, min(bottomRadius, r.height - t, (r.width - 2 * t) / 2))
        // Đường cong liên tục kiểu Apple để khớp tai thỏ cong mượt trên MacBook.
        let c: CGFloat = 0.58
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        if t > 0 {
            p.addCurve(
                to: CGPoint(x: r.minX + t, y: r.minY + t),
                control1: CGPoint(x: r.minX + t * c, y: r.minY),
                control2: CGPoint(x: r.minX + t, y: r.minY + t * (1 - c))
            )
        }
        p.addLine(to: CGPoint(x: r.minX + t, y: r.maxY - b))
        if b > 0 {
            p.addCurve(
                to: CGPoint(x: r.minX + t + b, y: r.maxY),
                control1: CGPoint(x: r.minX + t, y: r.maxY - b * (1 - c)),
                control2: CGPoint(x: r.minX + t + b * (1 - c), y: r.maxY)
            )
        }
        p.addLine(to: CGPoint(x: r.maxX - t - b, y: r.maxY))
        if b > 0 {
            p.addCurve(
                to: CGPoint(x: r.maxX - t, y: r.maxY - b),
                control1: CGPoint(x: r.maxX - t - b * (1 - c), y: r.maxY),
                control2: CGPoint(x: r.maxX - t, y: r.maxY - b * (1 - c))
            )
        }
        p.addLine(to: CGPoint(x: r.maxX - t, y: r.minY + t))
        if t > 0 {
            p.addCurve(
                to: CGPoint(x: r.maxX, y: r.minY),
                control1: CGPoint(x: r.maxX - t, y: r.minY + t * (1 - c)),
                control2: CGPoint(x: r.maxX - t * c, y: r.minY)
            )
        }
        p.closeSubpath()
        return p
    }
}

/// Khung tai thỏ: có tai thỏ thì vẽ NotchShape, không thì hình chữ nhật bo góc (viên thuốc). Một kiểu hình
/// duy nhất để bán kính bo vẫn chạy mượt khi đổi trạng thái.
struct IslandShape: Shape {
    var pill: Bool
    var bottomRadius: CGFloat
    var topRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(bottomRadius, topRadius) }
        set { bottomRadius = newValue.first; topRadius = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        if pill {
            return Path(roundedRect: r, cornerRadius: min(bottomRadius, r.height / 2, r.width / 2), style: .continuous)
        }
        return NotchShape(bottomRadius: bottomRadius, topRadius: topRadius).path(in: r)
    }
}

// MARK: - Giao diện

private struct ExpandedHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct BannerHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct CompactLeadingWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct CompactTrailingWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct IslandView: View {
    @ObservedObject var m: NotchModel
    @ObservedObject private var capture = CaptureEngine.shared
    @ObservedObject private var scroller = ScrollingCaptureController.shared
    @ObservedObject private var recorder = ScreenRecorderEngine.shared
    @ObservedObject private var pomodoro = PomodoroEngine.shared
    @ObservedObject private var eyeBreak = EyeBreakEngine.shared
    @ObservedObject private var calendarStore = CalendarReminderStore.shared
    /// Khối tắt thì dạng gọn của nó biến mất ngay.
    @ObservedObject private var features = FeatureCenter.shared

    enum Phase: Equatable { case idle, compact, banner, expanded }

    private struct MorphMetrics: Equatable {
        var width: CGFloat
        var height: CGFloat
        var topRadius: CGFloat
        var bottomRadius: CGFloat
        var yOffset: CGFloat
        var opacity: Double
    }

    var phase: Phase {
        if m.keyboardLockUntil != nil { return .banner }
        if m.expanded { return .expanded }
        if let t = m.transient {
            return m.showsTransientAsCompact(t) ? .compact : .banner
        }
        if m.compactItem(features: features.enabled) != nil { return .compact }
        return .idle
    }

    static func bannerWidth(transient: Transient?, keyboardLock: Bool, persistent: Bool, notchWidth: CGFloat, expandedWidth: CGFloat) -> CGFloat {
        let raw: CGFloat = {
            switch transient {
            case .recording: return 610
            case .permissionRequired, .appLeftovers, .updateAvailable: return 560
            case .meetingAlert: return 540
            case .screenshot, .copied, .handoffActivity: return 530
            case .eyeBreak: return 500
            case .powerAlert: return 460
            case .handoffSyncing, .handoffDevice: return 440
            case .displayOSD: return 360
            default:
                return (keyboardLock || persistent) ? 460 : 380
            }
        }()
        return min(expandedWidth, max(notchWidth + 140, raw))
    }

    var size: CGSize {
        switch phase {
        case .idle:
            if m.idleSize.width > 0 { return m.idleSize }
            return CGSize(width: m.notchWidth, height: m.notchHeight)
        case .compact:
            return CGSize(width: m.resolvedCompactWidth, height: m.notchHeight)
        case .banner:
            let w = Self.bannerWidth(
                transient: m.transient,
                keyboardLock: m.keyboardLockUntil != nil,
                persistent: m.transientPersistent,
                notchWidth: m.notchWidth,
                expandedWidth: m.expandedWidth
            )
            return CGSize(width: w, height: m.resolvedBannerHeight)
        case .expanded:
            return CGSize(width: m.expandedWidth, height: m.resolvedExpandedHeight)
        }
    }

    var bottomRadius: CGFloat {
        if !m.hasNotch {
            switch phase {
            case .idle: return m.idleSize.height > 0 ? m.idleSize.height / 2 : 100
            case .compact: return m.notchHeight / 2
            case .banner: return 24
            case .expanded: return 26
            }
        }
        switch phase {
        case .idle: return m.idleBottomRadius
        case .compact: return max(m.idleBottomRadius + 2, 13)
        case .banner: return 24
        case .expanded: return 26
        }
    }

    var topRadius: CGFloat {
        guard m.hasNotch else { return 0 }
        switch phase {
        case .idle: return m.idleTopRadius
        case .compact: return max(m.idleTopRadius + 1, 7)
        case .banner: return 8
        case .expanded: return 10
        }
    }

    /// Viên thuốc / tai thỏ giả lúc rảnh trên màn hình không tai thỏ (tắt được trong Cài đặt).
    @AppStorage("showIdlePill") private var showIdlePill = true
    var idleHidden: Bool { phase == .idle && !m.physicalNotch && !showIdlePill }
    /// App toàn màn hình trên màn hình không tai thỏ: chỉ còn thông báo thả xuống và bảng bung (mở bằng phím tắt).
    var fullscreenHidden: Bool { m.fullscreenHidden && m.transient == nil && (phase == .idle || phase == .compact) }

    private var targetMetrics: MorphMetrics {
        let s = size
        let collapsedAway = idleHidden || fullscreenHidden
        let slideUp = collapsedAway && !m.physicalNotch
        return MorphMetrics(
            width: s.width,
            height: s.height,
            topRadius: topRadius,
            bottomRadius: bottomRadius,
            yOffset: slideUp ? -(s.height + m.topInset + 8) : 0,
            opacity: (m.hidden || collapsedAway) ? 0 : 1
        )
    }

    @State private var metrics: MorphMetrics?
    @State private var lastPhase: Phase = .idle

    var body: some View {
        let s = size
        let target = targetMetrics
        let cur = metrics ?? target
        let curShape = IslandShape(pill: !m.hasNotch, bottomRadius: cur.bottomRadius, topRadius: cur.topRadius)

        ZStack(alignment: .top) {
            // Bóng đổ tách riêng ở lớp nền để nội dung bên trong đổi liên tục không phải tính lại shadow.
            curShape
                .fill(Color.black)
                .shadow(
                    color: .black.opacity(phase == .idle ? (m.hasNotch ? 0 : 0.24) : 0.46),
                    radius: phase == .idle ? (m.hasNotch ? 0 : 4) : 18,
                    x: 0,
                    y: phase == .idle ? (m.hasNotch ? 0 : 1) : 8
                )

            curShape
                .fill(Color.black)
                .overlay(alignment: .top) {
                    phaseContent(targetSize: s)
                        .frame(width: s.width + 2 * topRadius, height: s.height, alignment: .top)
                }
                .clipShape(curShape)
                .overlay {
                    if !m.hasNotch {
                        curShape.stroke(Color.white.opacity(0.16), lineWidth: 1)
                    }
                }
        }
        .frame(width: cur.width + 2 * cur.topRadius, height: cur.height, alignment: .top)
        .contentShape(curShape)
        .offset(y: cur.yOffset)
        .opacity(cur.opacity)
        .padding(.top, m.topInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .onAppear {
            metrics = target
            lastPhase = phase
        }
        .onChange(of: target) { old, new in
            applyMorph(from: old, to: new)
        }
        .onPreferenceChange(BannerHeightKey.self) { h in
            if phase == .banner && h > 10 {
                m.setMeasuredBannerHeight(h)
            }
        }
        .onPreferenceChange(ExpandedHeightKey.self) { h in
            if phase == .expanded && h > 10 {
                m.setMeasuredExpandedHeight(h, for: m.tab)
            }
        }
    }

    @ViewBuilder
    private func phaseContent(targetSize s: CGSize) -> some View {
        Group {
            switch phase {
            case .idle:
                Color.clear
            case .compact:
                CompactView(m: m)
                    .frame(height: m.notchHeight)
                    .padding(.horizontal, topRadius)
            case .banner:
                BannerView(m: m)
                    .padding(.horizontal, topRadius)
                    .fixedSize(horizontal: false, vertical: true)
                    .background(GeometryReader { g in
                        Color.clear.preference(key: BannerHeightKey.self, value: g.size.height)
                    })
            case .expanded:
                ExpandedView(m: m)
                    .padding(.horizontal, topRadius)
                    .fixedSize(horizontal: false, vertical: true)
                    .background(GeometryReader { g in
                        Color.clear.preference(key: ExpandedHeightKey.self, value: g.size.height)
                    })
            }
        }
        .transition(.asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 0.965, anchor: .top))
                .animation(.easeOut(duration: 0.22).delay(0.05)),
            removal: .opacity.animation(.easeIn(duration: 0.08))
        ))
        .animation(.easeOut(duration: 0.14), value: phase)
        .animation(.easeOut(duration: 0.14), value: m.transient)
    }

    /// Một chuyển động lò xo thống nhất bung/thu trực tiếp từ đúng kích thước thật của tai thỏ
    /// (không chia 2 nhịp trễ hay thu nhỏ vào 1 điểm bên trong).
    private func applyMorph(from old: MorphMetrics, to new: MorphMetrics) {
        let sameIdleState = (phase == .idle && lastPhase == .idle && old.opacity == new.opacity)
        lastPhase = phase
        if metrics == nil || sameIdleState {
            metrics = new
            return
        }
        let expanding = new.height > old.height + 1 || new.width > old.width + 40 || (old.opacity < 0.1 && new.opacity > 0.9)
        let collapsing = new.height < old.height - 1 || new.width < old.width - 40 || (old.opacity > 0.9 && new.opacity < 0.1)
        let anim: Animation
        if expanding {
            anim = .spring(response: 0.38, dampingFraction: 0.82)
        } else if collapsing {
            anim = .spring(response: 0.21, dampingFraction: 0.92)
        } else {
            anim = .spring(response: 0.28, dampingFraction: 0.86)
        }
        withAnimation(anim) {
            metrics = new
        }
    }
}

// MARK: Dạng gọn (ôm hai bên tai thỏ)

private struct CompactWingSlot: Layout {
    let targetWidth: CGFloat
    let maxMeasureWidth: CGFloat
    let alignment: HorizontalAlignment

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: targetWidth, height: proposal.height ?? 32)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let sub = subviews.first else { return }
        let measured = sub.sizeThatFits(ProposedViewSize(width: maxMeasureWidth, height: bounds.height))
        let w = min(measured.width, maxMeasureWidth)
        if alignment == .leading {
            sub.place(
                at: CGPoint(x: bounds.minX, y: bounds.midY),
                anchor: .leading,
                proposal: ProposedViewSize(width: w, height: bounds.height)
            )
        } else {
            sub.place(
                at: CGPoint(x: bounds.maxX, y: bounds.midY),
                anchor: .trailing,
                proposal: ProposedViewSize(width: w, height: bounds.height)
            )
        }
    }
}

struct CompactView: View {
    @ObservedObject var m: NotchModel
    @ObservedObject private var capture = CaptureEngine.shared
    @ObservedObject private var scroller = ScrollingCaptureController.shared
    @ObservedObject private var recorder = ScreenRecorderEngine.shared
    @ObservedObject private var pomodoro = PomodoroEngine.shared
    @ObservedObject private var eyeBreak = EyeBreakEngine.shared
    @ObservedObject private var calendarStore = CalendarReminderStore.shared
    /// Chọn thứ hiện ở hai cánh cùng một nguồn với `IslandView.phase` (bỏ qua khối đang tắt).
    @ObservedObject private var features = FeatureCenter.shared
    @State private var leadingW: CGFloat = 24
    @State private var trailingW: CGFloat = 24

    var body: some View {
        HStack(spacing: 0) {
            CompactWingSlot(targetWidth: m.compactWingWidth, maxMeasureWidth: m.maxCompactWingWidth, alignment: .leading) {
                leading
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .background(GeometryReader { g in
                        Color.clear.preference(key: CompactLeadingWidthKey.self, value: g.size.width)
                    })
            }
            .clipped()
            Color.clear.frame(width: m.compactCenterGap)
            CompactWingSlot(targetWidth: m.compactWingWidth, maxMeasureWidth: m.maxCompactWingWidth, alignment: .trailing) {
                trailing
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .background(GeometryReader { g in
                        Color.clear.preference(key: CompactTrailingWidthKey.self, value: g.size.width)
                    })
            }
            .clipped()
        }
        .padding(.horizontal, 14)
        .foregroundStyle(.white)
        .onAppear { m.beginCompactMeasurement() }
        .onPreferenceChange(CompactLeadingWidthKey.self) { w in
            leadingW = w
            m.setMeasuredCompactWingWidth(max(leadingW, trailingW))
        }
        .onPreferenceChange(CompactTrailingWidthKey.self) { w in
            trailingW = w
            m.setMeasuredCompactWingWidth(max(leadingW, trailingW))
        }
    }

    @ViewBuilder var leading: some View {
        let item = m.compactItem(features: features.enabled)
        if let t = m.transient, m.showsTransientAsCompact(t) {
            compactTransientLeading(t)
        } else if item == .scrollCapture {
            HStack(spacing: 5) {
                Image(systemName: "arrow.up.and.down.text.horizontal")
                Text(L("Chụp cuộn", "Scrolling"))
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(NotchPalette.textPrimary)
        } else if item == .captureCountdown {
            HStack(spacing: 5) {
                Image(systemName: "camera.viewfinder")
                Text(L("Chụp ảnh", "Capture"))
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(NotchPalette.textPrimary)
        } else if item == .recordCountdown {
            HStack(spacing: 5) {
                Image(systemName: "record.circle")
                Text(L("Quay hình", "Record"))
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(NotchPalette.destructive)
        } else if item == .screenRecording {
            HStack(spacing: 6) {
                Image(systemName: recorder.isPaused ? "pause.circle.fill" : "record.circle.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(recorder.isPaused ? NotchPalette.warning : NotchPalette.destructive)
                Text(formatClock(recorder.elapsedSeconds))
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(recorder.isPaused ? NotchPalette.warning : NotchPalette.textPrimary)
            }
        } else if item == .pasteStack {
            HStack(spacing: 5) {
                Image(systemName: "square.stack.3d.up.fill")
                Text(L("Copy liên tục", "Paste Stack"))
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(NotchPalette.warning)
        } else if item == .micRecording, let r = m.recording {
            RecordingBadge(info: r)
        } else if item == .timer {
            HStack(spacing: 5) {
                Image(systemName: m.timer.mode == .countdown ? "timer" : "stopwatch")
                    .foregroundStyle(NotchPalette.warning)
                TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                    Text(formatClock(m.timer.display(at: ctx.date)))
                        .monospacedDigit()
                        .foregroundStyle(NotchPalette.warning)
                }
            }
            .font(.system(size: 12, weight: .semibold))
        } else if item == .eyeBreak {
            HStack(spacing: 5) {
                Image(systemName: "eye.fill")
                    .foregroundStyle(NotchPalette.positive)
                Text(L("Nghỉ mắt", "Eye Break"))
                    .foregroundStyle(NotchPalette.positive)
            }
            .font(.system(size: 12, weight: .semibold))
        } else if item == .pomodoro {
            HStack(spacing: 5) {
                Image(systemName: pomodoro.phase.symbol)
                    .foregroundStyle(pomodoro.phase.tint)
                TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                    Text(formatClock(pomodoro.remaining(at: ctx.date)))
                        .monospacedDigit()
                        .foregroundStyle(pomodoro.phase.tint)
                }
            }
            .font(.system(size: 12, weight: .semibold))
        } else if item == .meeting, let ev = calendarStore.compactMeetingEvent {
            HStack(spacing: 5) {
                Image(systemName: ev.meetingURL != nil ? "video.fill" : "calendar")
                    .foregroundStyle(NotchPalette.accent)
                Text(ev.title)
                    .foregroundStyle(NotchPalette.textPrimary)
                    .lineLimit(1)
            }
            .font(.system(size: 11.5, weight: .semibold))
        } else if item == .downloads, let d = m.downloads {
            HStack(spacing: 5) {
                Image(systemName: d.copying ? "doc.on.doc.fill" : "arrow.down.circle.fill")
                    .foregroundStyle(NotchPalette.info)
                if let f = d.fraction {
                    // Giữ chỗ bằng "100%" để 9% → 10% → 100% không làm tai thỏ co giãn.
                    NumericReadout(text: "\(Int(f * 100))%", template: NumericReadout.percentTemplate, alignment: .leading)
                } else {
                    Text(d.count > 1 ? L("\(d.count) file", "\(d.count) files") : L("Đang tải", "Downloading"))
                        .monospacedDigit()
                }
            }
            .font(.system(size: 12, weight: .semibold))
            .help(d.name)
        } else if item == .music {
            ArtworkView(image: m.artwork, size: 20, radius: 5)
        } else if item == .keepAwake {
            HStack(spacing: 5) {
                Image(systemName: "cup.and.saucer.fill")
                    .foregroundStyle(NotchPalette.warning)
                Text(L("Thức", "Awake"))
                    .foregroundStyle(NotchPalette.warning)
            }
            .font(.system(size: 12, weight: .semibold))
        }
    }

    @ViewBuilder var trailing: some View {
        let item = m.compactItem(features: features.enabled)
        if let t = m.transient, m.showsTransientAsCompact(t) {
            compactTransientTrailing(t)
        } else if item == .scrollCapture {
            NumericReadout(text: "\(scroller.stitchedHeightPx)px", template: "88888px")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(NotchPalette.textPrimary)
                .contentTransition(.numericText())
        } else if item == .captureCountdown {
            Text("\(capture.countdownRemaining)s")
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(NotchPalette.textPrimary)
                .contentTransition(.numericText())
        } else if item == .recordCountdown {
            Text("\(recorder.countdownRemaining)s")
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(NotchPalette.destructive)
                .contentTransition(.numericText())
        } else if item == .screenRecording {
            HStack(spacing: 5) {
                NotchMiniIconButton(
                    symbol: recorder.isPaused ? "play.fill" : "pause.fill",
                    size: 22,
                    iconSize: 9.5,
                    foreground: recorder.isPaused ? NotchPalette.positive : NotchPalette.textPrimary,
                    tint: recorder.isPaused ? NotchPalette.positive : nil,
                    fillOpacity: 0.16,
                    help: recorder.isPaused ? L("Tiếp tục quay", "Resume recording") : L("Tạm dừng quay", "Pause recording")
                ) {
                    recorder.togglePause()
                }

                NotchMiniIconButton(
                    symbol: "stop.fill",
                    size: 22,
                    iconSize: 9.5,
                    foreground: .white,
                    tint: NotchPalette.destructive,
                    prominent: true,
                    help: L("Dừng quay (⌃⇧R)", "Stop recording (⌃⇧R)")
                ) {
                    recorder.stopRecording()
                }
            }
        } else if item == .pasteStack, let s = m.stack {
            Text(s.isEmpty ? "0" : "\(m.stackPasted)/\(s.count)")
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(NotchPalette.warning)
                .contentTransition(.numericText())
                .animation(.spring(response: 0.3), value: m.stackPasted)
                .animation(.spring(response: 0.3), value: s.count)
        } else if item == .micRecording {
            LiveWaveform()
        } else if item == .timer {
            if m.timer.mode == .countdown {
                TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                    let total = max(m.timer.countdownTotal, 1)
                    ZStack {
                        Circle().stroke(Color.white.opacity(0.18), lineWidth: 2.5)
                        Circle()
                            .trim(from: 0, to: CGFloat(m.timer.display(at: ctx.date) / total))
                            .stroke(NotchPalette.warning, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: 16, height: 16)
                }
            } else {
                Text(L("Bấm giờ", "Stopwatch")).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
            }
        } else if item == .eyeBreak {
            Text("\(eyeBreak.breakRemainingSeconds)s")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(NotchPalette.positive)
        } else if item == .pomodoro {
            TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                ZStack {
                    Circle().stroke(Color.white.opacity(0.18), lineWidth: 2.5)
                    Circle()
                        .trim(from: 0, to: CGFloat(1.0 - pomodoro.progress(at: ctx.date)))
                        .stroke(pomodoro.phase.tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 16, height: 16)
            }
        } else if item == .meeting, let ev = calendarStore.compactMeetingEvent {
            TimelineView(.periodic(from: .now, by: 15)) { ctx in
                let mins = ev.minutesUntilStart(from: ctx.date)
                Text(mins <= 0 ? L("Ngay bây giờ", "Now") : L("\(mins)p", "\(mins)m"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(NotchPalette.accent)
            }
        } else if item == .downloads, let d = m.downloads {
            HStack(spacing: 6) {
                // Luôn giữ chỗ cho tốc độ (kể cả lúc chưa đo / tạm đứng) để tai thỏ không co giãn theo từng chữ số.
                NumericReadout(
                    text: d.bytesPerSecond > 0 ? DownloadWatcher.speedText(d.bytesPerSecond) : "—",
                    template: NumericReadout.speedTemplate
                )
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(d.bytesPerSecond > 0 ? 0.6 : 0.35))
                ProgressRing(fraction: d.fraction)
            }
        } else if item == .music {
            HStack(spacing: 6) {
                if m.compactItems(features: features.enabled).contains(.keepAwake) {
                    Image(systemName: "cup.and.saucer.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(NotchPalette.warning)
                }
                MusicBars().frame(width: 18, height: 18)
            }
        } else if item == .keepAwake {
            if let endsAt = m.keepAwakeEndsAt {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text(formatClock(endsAt.timeIntervalSince(ctx.date)))
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(NotchPalette.warning)
                }
            } else {
                Text("∞")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(NotchPalette.warning)
            }
        }
    }

    @ViewBuilder
    private func compactTransientLeading(_ t: Transient) -> some View {
        switch t {
        case .copied(let item, let stackIndex):
            let accent: Color = stackIndex != nil ? NotchPalette.warning : (item.isHandoff ? NotchPalette.info : NotchPalette.textPrimary)
            let labelText: String = {
                if let stackIndex { return L("Copy #\(stackIndex)", "Stack #\(stackIndex)") }
                if item.isHandoff { return "Handoff" }
                return L("Đã chép", "Copied")
            }()
            HStack(spacing: 5) {
                compactCopyThumb(item: item, accent: accent)
                Text(labelText)
                    .font(.system(size: 11.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(accent)
            }
        case .fileCut(let count, _):
            HStack(spacing: 5) {
                Image(systemName: "scissors")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(NotchPalette.textPrimary)
                Text(count == 1 ? L("Đã cắt", "Cut") : L("Đã cắt \(count) mục", "Cut \(count)"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(NotchPalette.textPrimary)
            }
        case .charging(_, _, let adapterWatts, _):
            HStack(spacing: 4) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(NotchPalette.positive)
                Text(adapterWatts.flatMap { $0 > 0 ? L("Sạc \($0)W", "\($0)W") : nil } ?? L("Đang sạc", "Charging"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(NotchPalette.positive)
            }
        case .unplugged:
            HStack(spacing: 4) {
                Image(systemName: "battery.50percent")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                Text(L("Rút sạc", "Unplugged"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
            }
        case .bluetooth(let dev):
            HStack(spacing: 5) {
                Image(systemName: dev.resolvedSymbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(NotchPalette.textPrimary)
                Text(dev.name)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(NotchPalette.textPrimary)
            }
        case .displayOSD(let symbol, let title, _, _, _):
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(NotchPalette.textPrimary)
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
            }
        case .colorPicked(let hex):
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color(nsColor: ClipParse.color(hex) ?? .gray))
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color.white.opacity(0.45), lineWidth: 1))
                    .frame(width: 15, height: 15)
                Text(hex)
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
            }
        case .offline:
            HStack(spacing: 5) {
                Image(systemName: "wifi.slash")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(NotchPalette.destructive)
                Text("Wi-Fi")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
            }
        case .online:
            HStack(spacing: 5) {
                Image(systemName: "wifi")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(NotchPalette.positive)
                Text("Wi-Fi")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
            }
        case .handoffSyncing(let deviceName, let deviceKind):
            HStack(spacing: 5) {
                Image(systemName: deviceKind.copySymbol)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(NotchPalette.info)
                Text(deviceName ?? "Handoff")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
            }
        case .handoffDevice(let event):
            HStack(spacing: 5) {
                Image(systemName: event.symbol)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(NotchPalette.info)
                Text(event.title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
            }
        case .timerDone:
            HStack(spacing: 5) {
                Image(systemName: "bell.and.waves.left.and.right.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(NotchPalette.warning)
                Text(L("Hết giờ", "Time's up"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(NotchPalette.warning)
            }
        case .message(let symbol, let title, _):
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
            }
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private func compactTransientTrailing(_ t: Transient) -> some View {
        switch t {
        case .copied(let item, let stackIndex):
            let badgeColor: Color = stackIndex != nil ? NotchPalette.warning : (item.isHandoff ? NotchPalette.info : NotchPalette.positive)
            HStack(spacing: 5) {
                Text(compactCopyPreview(item))
                    .font(.system(size: 11, weight: .medium, design: item.category == .code || item.category == .color ? .monospaced : .default))
                    .foregroundStyle(NotchPalette.textSecondary)
                Image(systemName: stackIndex != nil ? "square.stack.3d.up.fill" : (item.isHandoff ? item.handoffDeviceSymbol : "checkmark.circle.fill"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(badgeColor)
            }
        case .fileCut(let count, let firstName):
            if count == 1, let firstName, !firstName.isEmpty {
                HStack(spacing: 5) {
                    Text(firstName)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(NotchPalette.textSecondary)
                        .truncationMode(.middle)
                    Text("⌘V")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(NotchPalette.textPrimary)
                }
            } else {
                Text(L("⌘V để chuyển", "⌘V to move"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(NotchPalette.textSecondary)
            }
        case .charging(let percent, _, _, _):
            HStack(spacing: 4) {
                Text("\(percent)%")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(NotchPalette.positive)
                Image(systemName: "battery.100percent.bolt")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(NotchPalette.positive)
            }
        case .unplugged(let percent):
            Text("\(percent)%")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(NotchPalette.batteryColor(percent: percent, onNotch: true))
        case .bluetooth(let dev):
            if let pct = dev.displayPercentage {
                let batColor = NotchPalette.batteryColor(percent: pct, onNotch: true)
                HStack(spacing: 4) {
                    Image(systemName: pct <= 20 ? "battery.25percent" : (pct <= 60 ? "battery.50percent" : "battery.100percent"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(batColor)
                    Text("\(pct)%")
                        .font(.system(size: 11.5, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(batColor)
                }
            } else {
                HStack(spacing: 4) {
                    Circle().fill(NotchPalette.positive).frame(width: 6, height: 6)
                    Text(L("Kết nối", "Connected"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(NotchPalette.positive)
                }
            }
        case .displayOSD(_, _, let valueText, let fraction, _):
            HStack(spacing: 5) {
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.18))
                    Capsule().fill(NotchPalette.textPrimary)
                        .frame(width: max(4, 44 * CGFloat(min(max(fraction, 0), 1))))
                }
                .frame(width: 44, height: 5)
                Text(valueText)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(NotchPalette.textPrimary)
            }
        case .colorPicked:
            HStack(spacing: 4) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(NotchPalette.positive)
                Text(L("Đã chép", "Copied"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.78))
            }
        case .offline:
            Text(L("Mất mạng", "Offline"))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(NotchPalette.destructive)
        case .online:
            Text(L("Có mạng", "Online"))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(NotchPalette.positive)
        case .handoffSyncing:
            HStack(spacing: 5) {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.75)
                    .tint(NotchPalette.info)
                Text(L("Đồng bộ", "Syncing"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(NotchPalette.info)
            }
        case .handoffDevice:
            HStack(spacing: 4) {
                Circle().fill(NotchPalette.info).frame(width: 6, height: 6)
                Text("Handoff")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(NotchPalette.info)
            }
        case .timerDone(let minutes):
            Text(minutes > 0 ? L("\(minutes) phút", "\(minutes)m") : L("Xong", "Done"))
                .font(.system(size: 11.5, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(NotchPalette.warning)
        case .message(_, _, let detail):
            Text(detail.isEmpty ? "✓" : detail)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.68))
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private func compactCopyThumb(item: ClipItem, accent: Color) -> some View {
        switch item.kind {
        case .image(let img):
            Image(nsImage: img.thumb)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 18, height: 18)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        case .files:
            Image(systemName: "doc.fill")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(NotchPalette.textPrimary)
        case .text(let s):
            if item.category == .color, let c = ClipParse.color(s) {
                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                    .fill(Color(nsColor: c))
                    .overlay(RoundedRectangle(cornerRadius: 3.5, style: .continuous).strokeBorder(Color.white.opacity(0.45), lineWidth: 1))
                    .frame(width: 15, height: 15)
            } else if item.isHandoff {
                Image(systemName: item.handoffSymbol)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(accent)
            } else if let icon = AppIcons.icon(item.sourceID) {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 15, height: 15)
            } else {
                Image(systemName: item.symbol)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(accent)
            }
        }
    }

    private func compactCopyPreview(_ item: ClipItem) -> String {
        switch item.kind {
        case .image:
            return item.preview
        case .files(let urls):
            if urls.count == 1 { return urls[0].lastPathComponent }
            return L("\(urls.count) file", "\(urls.count) files")
        case .text(let s):
            if item.category == .color {
                return s.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if item.category == .link {
                return item.linkTitle ?? ClipParse.link(s)?.host ?? item.preview
            }
            return item.preview
        }
    }
}

/// Bốn thanh nhạc nhảy. Vẽ bằng Core Animation: hoạt ảnh chạy trong tiến trình vẽ của macOS,
/// Super Notch không phải tính lại từng khung hình suốt lúc nghe nhạc (bản SwiftUI cũ tốn CPU liên tục).
struct MusicBars: NSViewRepresentable {
    func makeNSView(context: Context) -> MusicBarsView { MusicBarsView() }
    func updateNSView(_ nsView: MusicBarsView, context: Context) {}
}

final class MusicBarsView: NSView {
    private static let low: [CGFloat] = [6, 14, 7, 13]
    private static let high: [CGFloat] = [14, 8, 16, 10]
    private static let durations: [Double] = [0.45, 0.38, 0.5, 0.42]

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 18, height: 18))
        wantsLayer = true
        for i in 0..<4 {
            let bar = CALayer()
            bar.backgroundColor = NSColor.white.withAlphaComponent(0.9).cgColor
            bar.cornerRadius = 1.5
            bar.bounds = CGRect(x: 0, y: 0, width: 3, height: Self.low[i])
            bar.position = CGPoint(x: 1.5 + CGFloat(i) * 5, y: 9)
            let a = CABasicAnimation(keyPath: "bounds.size.height")
            a.fromValue = Self.low[i]
            a.toValue = Self.high[i]
            a.duration = Self.durations[i]
            a.autoreverses = true
            a.repeatCount = .infinity
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            a.isRemovedOnCompletion = false
            bar.add(a, forKey: "bounce")
            layer?.addSublayer(bar)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: 18, height: 18) }
}

struct ArtworkView: View {
    let image: NSImage?
    var size: CGFloat
    var radius: CGFloat
    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    LinearGradient(colors: [Color.white.opacity(0.14), Color.white.opacity(0.06)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note").font(.system(size: size * 0.45, weight: .semibold)).foregroundStyle(.white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius))
        .contentShape(Rectangle())
    }
}

/// Thông báo thả xuống từ tai thỏ (tai nghe kết nối): hiện đủ tên thiết bị.
struct BannerView: View {
    @ObservedObject var m: NotchModel
    /// Nút "Kệ" trên thông báo ảnh chụp / bản quay ẩn ngay khi Kệ file vừa tắt (thông báo đang hiện cũng cập nhật).
    @ObservedObject private var features = FeatureCenter.shared

    var body: some View {
        VStack(spacing: 0) {
            if let until = m.keyboardLockUntil {
                lockRow(until: until)
            } else {
                transientRow
            }
        }
        .padding(.top, m.bannerTopInset)
        .padding(.bottom, 10)
        .foregroundStyle(.white)
    }

    func lockRow(until: Date) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "keyboard.badge.ellipsis")
                .font(.system(size: 26))
                .foregroundStyle(Color.orange)
                .frame(width: 46)
            VStack(alignment: .leading, spacing: 3) {
                Text(L("Đang khoá bàn phím để lau", "Keyboard locked for cleaning")).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.orange)
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text(m.lockEscCount > 0 ? L("Esc \(m.lockEscCount)/5 · tự mở sau \(formatClock(until.timeIntervalSince(ctx.date)))", "Esc \(m.lockEscCount)/5 · unlocks in \(formatClock(until.timeIntervalSince(ctx.date)))")
                                            : L("Bấm Esc 5 lần để mở · tự mở sau \(formatClock(until.timeIntervalSince(ctx.date)))", "Press Esc 5 times to unlock · unlocks in \(formatClock(until.timeIntervalSince(ctx.date)))"))
                        .font(.system(size: 12)).monospacedDigit().foregroundStyle(.white.opacity(0.6))
                }
            }
            Spacer(minLength: 0)
            Button(L("Mở khoá", "Unlock")) { KeyboardLock.shared.unlock() }.buttonStyle(PillButton(prominent: true))
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 4)
        .frame(minHeight: 46)
    }

    func simpleRow(symbol: String, tint: Color, title: String, detail: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 26))
                .foregroundStyle(tint)
                .frame(width: 46)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(tint)
                Text(detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 4)
        .frame(minHeight: 44)
    }

    @ViewBuilder var transientRow: some View {
            switch m.transient {
            case .offline:
                simpleRow(symbol: "wifi.slash", tint: .red, title: L("Mất kết nối mạng", "No internet connection"), detail: L("Kiểm tra Wi-Fi hoặc dây mạng", "Check Wi-Fi or the network cable"))
            case .online:
                simpleRow(symbol: "wifi", tint: .green, title: L("Đã có mạng lại", "Back online"), detail: L("Kết nối internet đã trở lại", "Your internet connection is back"))
            case .message(let symbol, let title, let detail):
                simpleRow(symbol: symbol, tint: .white, title: title, detail: detail)
            case .colorPicked(let hex):
                HStack(spacing: 14) {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color(nsColor: ClipParse.color(hex) ?? .gray))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.white.opacity(0.35), lineWidth: 1.5))
                        .frame(width: 40, height: 40)
                        .padding(.horizontal, 3)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(hex).font(.system(size: 16, weight: .semibold, design: .monospaced))
                        Text(L("Đã chép mã màu · chuột phải trong Bộ nhớ tạm để lấy dạng RGB, HSL", "Color code copied · right-click in Clipboard for RGB, HSL"))
                            .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 4)
                .frame(minHeight: 46)
            case .charging(let p, let watts, let adapterWatts, let limit):
                chargeRow(percent: p, charging: true, watts: watts, adapterWatts: adapterWatts, limit: limit)
            case .unplugged(let p):
                chargeRow(percent: p, charging: false, watts: nil, adapterWatts: nil, limit: nil)
            case .powerAlert(let alert):
                powerAlertRow(alert)
            case .copied(let item, let stackIndex):
                copiedRow(item: item, stackIndex: stackIndex)
            case .fileCut(let count, let firstName):
                let cutTitle = (count == 1 && !(firstName ?? "").isEmpty)
                    ? L("Đã cắt: \(firstName!)", "Cut: \(firstName!)")
                    : L("Đã cắt \(count) mục", "Cut \(count) item(s)")
                simpleRow(symbol: "scissors", tint: NotchPalette.textPrimary, title: cutTitle, detail: L("Bấm ⌘V ở thư mục đích để di chuyển", "Press ⌘V in destination folder to move"))
            case .handoffSyncing(let deviceName, let deviceKind):
                handoffSyncingRow(deviceName: deviceName, deviceKind: deviceKind)
            case .handoffDevice(let event):
                handoffDeviceRow(event)
            case .handoffActivity(let activity):
                handoffActivityRow(activity)
            case .screenshot(let shot):
                screenshotRow(shot)
            case .recording(let video):
                recordingRow(video)
            case .permissionRequired(let kind):
                permissionRow(kind)
            case .appLeftovers(let note):
                appLeftoversRow(note)
            case .displayOSD(let symbol, let title, let valueText, let fraction, let tintHex):
                displayOSDRow(symbol: symbol, title: title, valueText: valueText, fraction: fraction, tintHex: tintHex)
            case .updateAvailable(let rel):
                updateAvailableRow(rel)
            case .timerDone(let minutes):
                HStack(spacing: 14) {
                    Image(systemName: "bell.and.waves.left.and.right.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(Color.orange)
                        .frame(width: 46)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L("Hết giờ", "Time\'s up")).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.orange)
                        Text(minutes > 0 ? L("Đã đếm ngược \(minutes) phút", "\(minutes)-minute countdown finished") : L("Đã đếm ngược xong", "Countdown finished"))
                            .font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 4)
                .frame(minHeight: 44)
            case .meetingAlert(let event):
                meetingAlertRow(event)
            case .eyeBreak:
                eyeBreakBannerRow()
            case .bluetooth(let dev):
                HStack(spacing: 14) {
                    Image(systemName: dev.resolvedSymbol)
                        .font(.system(size: 30, weight: .regular))
                        .frame(width: 46, height: 46)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(dev.name)
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if dev.hasAnyBattery {
                            HStack(spacing: 10) {
                                if let v = dev.batteryPercentage { BatteryChip(label: nil, value: v) }
                                if let v = dev.leftBattery { BatteryChip(label: L("T", "L"), value: v) }
                                if let v = dev.rightBattery { BatteryChip(label: L("P", "R"), value: v) }
                                if let v = dev.caseBattery { BatteryChip(label: L("Hộp", "Case"), value: v) }
                            }
                        } else {
                            HStack(spacing: 5) {
                                Circle().fill(Color.green).frame(width: 6, height: 6)
                                Text(L("Đã kết nối", "Connected")).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.green)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 4)
                .frame(minHeight: 48)
            case .none:
                EmptyView()
            }
    }

    func meetingAlertRow(_ event: CalendarEventItem) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(NotchPalette.accent.opacity(0.22)).frame(width: 40, height: 40)
                Image(systemName: event.meetingProvider?.symbol ?? "calendar")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(NotchPalette.accent)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                TimelineView(.periodic(from: .now, by: 15)) { ctx in
                    let mins = event.minutesUntilStart(from: ctx.date)
                    let timeHint = mins <= 0
                        ? L("Cuộc họp đang bắt đầu", "Meeting starting now")
                        : L("Bắt đầu sau \(mins) phút", "Starts in \(mins) min")
                    HStack(spacing: 5) {
                        Text(timeHint).monospacedDigit()
                        if let p = event.meetingProvider {
                            Text("· \(p.title)")
                        }
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            HStack(spacing: 6) {
                if event.meetingURL != nil {
                    Button(L("Tham gia", "Join")) {
                        m.dismissTransient()
                        CalendarReminderStore.shared.joinMeeting(event)
                    }
                    .buttonStyle(NotchButtonStyle(.primary, size: .compact))
                }
                Button(L("+5p", "+5m")) {
                    m.dismissTransient()
                    CalendarReminderStore.shared.snoozeMeeting(event, minutes: 5)
                }
                .buttonStyle(NotchButtonStyle(.secondary, size: .compact))
                NotchMiniIconButton(symbol: "xmark", size: 24, iconSize: 10, help: L("Bỏ qua", "Dismiss")) {
                    CalendarReminderStore.shared.dismissMeeting(event)
                    m.dismissTransient()
                }
            }
            .layoutPriority(1)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 6)
        .frame(minHeight: 54)
    }

    func eyeBreakBannerRow() -> some View {
        EyeBreakBannerContent {
            m.dismissTransient()
        }
    }

    func powerAlertRow(_ alert: ActiveAlertPresentation) -> some View {
        let tint = Color(hex: alert.accentHex)
        return HStack(spacing: 14) {
            ZStack {
                Circle().fill(tint.opacity(0.18)).frame(width: 42, height: 42)
                Image(systemName: alert.systemImage)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(tint)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(alert.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint)
                    .lineLimit(1)
                Text(alert.message)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.68))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if let pct = alert.percentage {
                Text("\(pct)%")
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(tint)
            }
            if alert.isPersistent {
                Button(L("Đóng", "Dismiss")) { m.dismissTransient() }
                    .buttonStyle(PillButton(prominent: true))
            } else {
                NotchMiniIconButton(
                    symbol: "xmark",
                    size: 22,
                    iconSize: 10,
                    foreground: .white.opacity(0.7),
                    fillOpacity: 0.12,
                    help: L("Đóng thông báo", "Dismiss alert")
                ) {
                    m.dismissTransient()
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 4)
        .frame(minHeight: 46)
    }

    func copiedRow(item: ClipItem, stackIndex: Int?) -> some View {
        let headerAccent: Color = stackIndex != nil ? NotchPalette.warning : (item.isHandoff ? NotchPalette.info : NotchPalette.textSecondary)
        let badgeAccent: Color = stackIndex != nil ? NotchPalette.warning : (item.isHandoff ? NotchPalette.info : NotchPalette.positive)
        let _ = m.copyPinTick
        let pinned = ClipboardWatcher.shared?.isPinned(item) ?? false
        let headerTitle: String = {
            if let stackIndex {
                return item.isHandoff
                    ? L("Handoff · Copy liên tục #\(stackIndex)", "Handoff · Paste Stack #\(stackIndex)")
                    : L("Copy liên tục #\(stackIndex)", "Paste Stack #\(stackIndex)")
            }
            if item.isHandoff {
                let source = item.handoffDeviceName ?? item.handoffDeviceKind?.displayLabel ?? L("thiết bị iCloud", "iCloud device")
                return L("Handoff · Đã chép từ \(source)", "Handoff · Copied from \(source)")
            }
            return L("Đã chép vào bộ nhớ tạm", "Copied to clipboard")
        }()
        let linkURL: URL? = (item.category == .link) ? item.text.flatMap { ClipParse.link($0) } : nil
        // Mục chép qua Handoff vẫn báo khi Bộ nhớ tạm tắt: khi đó không có Ghim / Xoá (không có lịch sử),
        // và chỉ có Dịch khi khối Dịch nhanh bật.
        let canPin = FeatureCenter.shared.isEnabled(.clipboard)
        let canTranslate = linkURL == nil && item.text != nil && FeatureCenter.shared.isEnabled(.translate)
        let hasActions = linkURL != nil || canPin || canTranslate

        return HStack(spacing: 12) {
            copiedPreviewThumb(item: item)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if item.isHandoff {
                        Image(systemName: item.handoffSymbol)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(headerAccent)
                    } else if let icon = AppIcons.icon(item.sourceID) {
                        Image(nsImage: icon).resizable().frame(width: 14, height: 14)
                    }
                    Text(headerTitle)
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(headerAccent)
                        .lineLimit(1)
                }
                copiedPreviewText(item: item)
            }
            Spacer(minLength: 4)
            if m.bannerHover && hasActions {
                HStack(spacing: 6) {
                    if let linkURL {
                        bannerAction("safari", L("Mở", "Open")) {
                            m.dismissTransient()
                            NSWorkspace.shared.open(linkURL)
                        }
                    }
                    if canPin {
                        bannerAction(pinned ? "pin.slash" : "pin", pinned ? L("Bỏ ghim", "Unpin") : L("Ghim", "Pin")) {
                            m.pinCopied(item)
                        }
                    }
                    if canTranslate {
                        bannerAction("character.bubble", L("Dịch", "Translate")) {
                            m.translateCopied(item)
                        }
                    }
                    if canPin {
                        bannerAction("trash", L("Xoá", "Delete"), tier: .destructive) {
                            m.deleteCopied(item)
                        }
                    }
                }
                .layoutPriority(1)
                .transition(.opacity.combined(with: .scale(scale: 0.88, anchor: .trailing)))
            } else if item.isHandoff && stackIndex == nil {
                Image(systemName: item.handoffDeviceSymbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(badgeAccent)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(badgeAccent.opacity(0.18)))
            } else {
                Image(systemName: stackIndex != nil ? "square.stack.3d.up.fill" : "checkmark.circle.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(badgeAccent)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 4)
        .frame(minHeight: 46)
    }

    func handoffSyncingRow(deviceName: String?, deviceKind: HandoffDeviceKind) -> some View {
        let tint = NotchPalette.info
        let detail = deviceName.map {
            L("Đang đồng bộ bộ nhớ tạm từ \($0)", "Syncing clipboard from \($0)")
        } ?? L("Đang đồng bộ từ \(deviceKind.displayLabel)", "Syncing from \(deviceKind.displayLabel)")
        return HStack(spacing: 12) {
            ZStack {
                Circle().fill(tint.opacity(0.18)).frame(width: 40, height: 40)
                Image(systemName: deviceKind.copySymbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(tint)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(L("Đang nhận qua Handoff…", "Receiving via Handoff…"))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(tint)
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            ProgressView()
                .controlSize(.small)
                .tint(tint)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 4)
        .frame(minHeight: 44)
    }

    func handoffDeviceRow(_ event: HandoffDeviceEvent) -> some View {
        let tint = NotchPalette.info
        return HStack(spacing: 12) {
            ZStack {
                Circle().fill(tint.opacity(0.18)).frame(width: 40, height: 40)
                Image(systemName: event.symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(tint)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(event.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(tint)
                    .lineLimit(1)
                Text(event.detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.68))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 4)
        .frame(minHeight: 44)
    }

    func handoffActivityRow(_ activity: HandoffAppActivity) -> some View {
        let tint = NotchPalette.info
        let detail = activity.deviceName.map {
            L("Đang mở trên \($0)", "Active on \($0)")
        } ?? L("Đang mở trên \(activity.deviceKind.displayLabel)", "Active on \(activity.deviceKind.displayLabel)")
        return HStack(spacing: 12) {
            if let icon = AppIcons.icon(activity.bundleID) {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 38, height: 38)
            } else {
                ZStack {
                    Circle().fill(tint.opacity(0.18)).frame(width: 38, height: 38)
                    Image(systemName: activity.deviceKind.symbol)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(tint)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Handoff · \(activity.appName)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.68))
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            HStack(spacing: 6) {
                Button(L("Tiếp tục", "Continue")) {
                    m.dismissTransient()
                    HandoffCenter.shared.openActiveHandoffApp()
                }
                .buttonStyle(PillButton(prominent: true, tint: tint, compact: true))
                bannerDismissButton()
            }
            .layoutPriority(1)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 4)
        .frame(minHeight: 44)
    }

    @ViewBuilder
    private func copiedPreviewThumb(item: ClipItem) -> some View {
        switch item.kind {
        case .image(let img):
            Image(nsImage: img.thumb).resizable().aspectRatio(contentMode: .fill)
                .frame(width: 40, height: 40).clipShape(RoundedRectangle(cornerRadius: 8))
        case .files:
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.10)).frame(width: 40, height: 40)
                Image(systemName: "doc.fill").font(.system(size: 18)).foregroundStyle(.white.opacity(0.9))
            }
        case .text(let s):
            if item.category == .color, let c = ClipParse.color(s) {
                RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: c))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.white.opacity(0.35), lineWidth: 1.5))
                    .frame(width: 40, height: 40)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.1)).frame(width: 40, height: 40)
                    Image(systemName: item.symbol).font(.system(size: 17)).foregroundStyle(.white.opacity(0.85))
                }
            }
        }
    }

    @ViewBuilder
    private func copiedPreviewText(item: ClipItem) -> some View {
        switch item.kind {
        case .image:
            Text(item.preview).font(.system(size: 13, weight: .medium)).lineLimit(1)
        case .files(let urls):
            Text(urls.count == 1 ? urls[0].lastPathComponent : L("\(urls.count) file: \(urls[0].lastPathComponent)", "\(urls.count) files: \(urls[0].lastPathComponent)"))
                .font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
        case .text(let s):
            Text(item.category == .link ? (item.linkTitle ?? ClipParse.link(s)?.host ?? item.preview) : item.preview)
                .font(.system(size: 13, weight: .medium, design: item.category == .code ? .monospaced : .default))
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    func screenshotRow(_ shot: CapturedScreenshot) -> some View {
        HStack(spacing: 10) {
            Image(nsImage: shot.image)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 48, height: 36)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.white.opacity(0.25), lineWidth: 1))

            VStack(alignment: .leading, spacing: 2) {
                Text(L("Đã chụp ảnh", "Captured"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(NotchPalette.textPrimary)
                    .lineLimit(1)
                Text("\(Int(shot.pixelSize.width)) × \(Int(shot.pixelSize.height))")
                    .font(.system(size: 10.5))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            HStack(spacing: 5) {
                bannerAction("pencil", L("Sửa", "Edit")) {
                    m.dismissTransient()
                    ScreenshotEditorManager.shared.open(shot)
                }
                bannerAction("doc.on.doc", L("Chép", "Copy")) {
                    CaptureEngine.shared.copyToClipboard(shot)
                    m.dismissTransient()
                }
                bannerAction("pin", L("Ghim", "Pin")) {
                    PinnedScreenshotManager.shared.pin(shot)
                    m.dismissTransient()
                }
                // Kệ file tắt thì không có nút đưa lên Kệ.
                if features.isEnabled(.shelf) {
                    bannerAction("tray.and.arrow.down", L("Kệ", "Shelf")) {
                        CaptureEngine.shared.addToShelf(shot)
                        m.dismissTransient()
                    }
                }
                bannerDismissButton()
            }
            .layoutPriority(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .frame(minHeight: 44)
    }

    func recordingRow(_ video: RecordedVideo) -> some View {
        HStack(spacing: 10) {
            ZStack {
                if let thumb = video.thumbnail {
                    Image(nsImage: thumb)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Color.white.opacity(0.08)
                    Image(systemName: "film")
                        .font(.system(size: 16))
                        .foregroundStyle(.white.opacity(0.6))
                }
                Image(systemName: "play.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(5)
                    .background(Circle().fill(Color.black.opacity(0.65)))
            }
            .frame(width: 48, height: 36)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.white.opacity(0.25), lineWidth: 1))

            VStack(alignment: .leading, spacing: 2) {
                Text(L("Đã quay xong", "Recorded"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(NotchPalette.textPrimary)
                    .lineLimit(1)
                Text("\(video.formattedDuration) · \(Int(video.pixelSize.width))×\(Int(video.pixelSize.height)) · \(video.formattedFileSize)")
                    .font(.system(size: 10.5))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            HStack(spacing: 5) {
                bannerAction("scissors", L("Cắt / GIF", "Trim / GIF")) {
                    m.dismissTransient()
                    RecordingEditorManager.shared.open(video)
                }
                bannerAction("doc.on.doc", L("Chép", "Copy")) {
                    ScreenRecorderEngine.shared.copyVideoToClipboard(video)
                    m.dismissTransient()
                }
                if features.isEnabled(.shelf) {
                    bannerAction("tray.and.arrow.down", L("Kệ", "Shelf")) {
                        ScreenRecorderEngine.shared.addToShelf(video)
                        m.dismissTransient()
                    }
                }
                bannerAction("folder", "Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([video.url])
                    m.dismissTransient()
                }
                bannerDismissButton()
            }
            .layoutPriority(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .frame(minHeight: 44)
    }

    func permissionRow(_ kind: PermissionKind) -> some View {
        let supportsReset = (kind == .screenRecording || kind == .accessibility)
        return HStack(spacing: 10) {
            Image(systemName: kind.symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.orange)
                .frame(width: 34, height: 34)
                .background(Circle().fill(Color.orange.opacity(0.18)))

            VStack(alignment: .leading, spacing: 2) {
                Text(L("Cần quyền \(kind.title)", "\(kind.title) Required"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
                Text(supportsReset
                     ? L("Nếu công tắc trong Cài đặt đã bật sẵn, hãy bấm \"Đặt lại & cấp\"",
                         "If already enabled in Settings, click \"Reset & Grant\"")
                     : L("Bấm để mở Cài đặt hệ thống và bật Super Notch",
                         "Click to open System Settings and enable Super Notch"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(2)
            }

            Spacer(minLength: 4)

            HStack(spacing: 5) {
                if supportsReset {
                    Button(L("Đặt lại & cấp", "Reset & Grant")) {
                        m.dismissTransient()
                        if kind == .screenRecording {
                            PermissionCenter.shared.resetScreenRecordingAndPrompt()
                        } else {
                            PermissionCenter.shared.resetAccessibilityAndPrompt()
                        }
                    }
                    .buttonStyle(PillButton(prominent: true, tint: .orange))

                    Button(L("Mở Cài đặt", "Settings")) {
                        m.dismissTransient()
                        PermissionCenter.shared.openSettings(for: kind)
                    }
                    .buttonStyle(PillButton())
                } else {
                    Button(L("Mở Cài đặt", "Open Settings")) {
                        m.dismissTransient()
                        PermissionCenter.shared.openSettings(for: kind)
                    }
                    .buttonStyle(PillButton(prominent: true, tint: .orange))
                }
                bannerDismissButton()
            }
            .layoutPriority(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .frame(minHeight: 46)
    }

    func appLeftoversRow(_ note: AppLeftoverNotification) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "shippingbox.and.arrow.backward.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(NotchPalette.textPrimary)
                .frame(width: 34, height: 34)
                .background(Circle().fill(Color.white.opacity(0.12)))

            VStack(alignment: .leading, spacing: 2) {
                Text(L("Đã xoá \(note.appName)", "App Moved to Trash: \(note.appName)"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(L("Còn \(note.leftovers.count) tệp thừa (\(CleanerFormat.bytes(note.totalBytes))) trong ~/Library",
                       "\(note.leftovers.count) leftover(s) (\(CleanerFormat.bytes(note.totalBytes))) remain in ~/Library"))
                    .font(.system(size: 10.5))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            HStack(spacing: 5) {
                Button(L("Xem", "Inspect")) {
                    m.dismissTransient()
                    NSWorkspace.shared.activateFileViewerSelecting(Array(note.leftovers.prefix(8).map(\.url)))
                }
                .buttonStyle(PillButton(compact: true))

                Button(L("Dọn thừa", "Clean")) {
                    CleanerManager.shared.cleanAppLeftoverNotification(note)
                }
                .buttonStyle(PillButton(prominent: true, compact: true))

                bannerDismissButton()
            }
            .layoutPriority(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .frame(minHeight: 44)
    }

    func updateAvailableRow(_ rel: Updater.Release) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(NotchPalette.info)
                .frame(width: 34, height: 34)
                .background(Circle().fill(NotchPalette.info.opacity(0.18)))

            VStack(alignment: .leading, spacing: 2) {
                Text(L("Có bản cập nhật mới v\(rel.version)", "Super Notch v\(rel.version) Available"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(L("Hiện tại v\(AppInfo.version) → v\(rel.version) · Bấm để xem hoặc cài",
                       "Current v\(AppInfo.version) → v\(rel.version) · Click to view or install"))
                    .font(.system(size: 10.5))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            HStack(spacing: 5) {
                Button(L("Chi tiết", "Details")) {
                    m.dismissTransient()
                    AppDelegate.shared?.showUpdateWindowOnly()
                }
                .buttonStyle(PillButton(compact: true))

                if rel.canAutoInstall {
                    Button(L("Cập nhật", "Update")) {
                        m.dismissTransient()
                        AppDelegate.shared?.updatePanel.show(attention: true)
                        AppDelegate.shared?.updater.install(rel)
                    }
                    .buttonStyle(PillButton(prominent: true, tint: NotchPalette.info, compact: true))
                } else {
                    Button(L("Tải về", "Download")) {
                        m.dismissTransient()
                        NSWorkspace.shared.open(rel.directDownloadURL)
                    }
                    .buttonStyle(PillButton(prominent: true, tint: NotchPalette.info, compact: true))
                }

                bannerDismissButton()
            }
            .layoutPriority(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .frame(minHeight: 46)
    }

    private func bannerDismissButton() -> some View {
        NotchMiniIconButton(
            symbol: "xmark",
            size: 24,
            iconSize: 10,
            foreground: .white.opacity(0.75),
            fillOpacity: 0.14,
            help: L("Đóng thông báo", "Dismiss alert")
        ) {
            m.dismissTransient()
        }
    }

    private func bannerAction(_ symbol: String, _ title: String, tier: NotchButtonTier = .secondary, tint: Color? = nil, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
                Text(title)
            }
        }
        .buttonStyle(NotchButtonStyle(tier, tint: tint, size: .compact))
    }

    private func displayOSDRow(symbol: String, title: String, valueText: String, fraction: Double, tintHex: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(NotchPalette.textPrimary)
                .frame(width: 34, height: 34)
                .background(Circle().fill(Color.white.opacity(0.12)))

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(valueText)
                        .font(.system(size: 12.5, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(NotchPalette.textPrimary)
                        .lineLimit(1)
                        .fixedSize()
                }
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.16))
                        Capsule().fill(NotchPalette.textPrimary)
                            .frame(width: max(4, g.size.width * CGFloat(min(max(fraction, 0), 1))))
                    }
                }
                .frame(height: 6)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 4)
        .frame(minHeight: 42)
    }

    func chargeRow(percent: Int, charging: Bool, watts: Double?, adapterWatts: Int?, limit: Int?) -> some View {
        HStack(spacing: 14) {
            BigBattery(percent: percent, charging: charging)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(charging ? L("Đang sạc", "Charging") : L("Đã ngắt sạc", "Charger disconnected"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(charging ? Color.green : Color.white)
                    if charging, let adapterWatts, adapterWatts > 0 {
                        HStack(spacing: 3) {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 9.5, weight: .bold))
                            Text("\(adapterWatts)W")
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .contentTransition(.numericText())
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.green.opacity(0.22)))
                        .foregroundStyle(Color.green)
                    }
                }
                Text(chargeSubtitle(charging: charging, watts: watts, adapterWatts: adapterWatts, limit: limit))
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Text("\(percent)%")
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(charging ? Color.green : Color.white)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 4)
        .frame(minHeight: 46)
    }

    private func chargeSubtitle(charging: Bool, watts: Double?, adapterWatts: Int?, limit: Int?) -> String {
        guard charging else { return L("Đang dùng pin", "On battery power") }
        var parts: [String] = []
        if let adapterWatts, adapterWatts > 0 {
            if let watts, abs(watts) >= 0.5 {
                let w = String(format: "%.1fW", abs(watts))
                parts.append(L("Vào pin \(w)", "Charging \(w)"))
            }
            if let limit, limit < 100 {
                parts.append(L("Giới hạn \(limit)%", "Limit \(limit)%"))
            }
            if parts.count < 2 {
                parts.insert(L("Bộ sạc \(adapterWatts)W", "\(adapterWatts)W Charger"), at: 0)
            }
        } else {
            if let watts, abs(watts) >= 0.5 {
                let w = String(format: "%.1fW", abs(watts))
                parts.append(L("Đang nạp \(w)", "Charging \(w)"))
            } else {
                parts.append(L("Đang nhận công suất sạc…", "Detecting charger wattage…"))
            }
            if let limit, limit < 100 {
                parts.append(L("Giới hạn \(limit)%", "Limit \(limit)%"))
            }
        }
        return parts.joined(separator: " · ")
    }
}

struct BatteryChip: View {
    let label: String?
    let value: Int
    var body: some View {
        HStack(spacing: 4) {
            if let label { Text(label).foregroundStyle(.white.opacity(0.55)) }
            Image(systemName: value <= 20 ? "battery.25percent" : (value <= 60 ? "battery.50percent" : "battery.100percent"))
                .foregroundStyle(NotchPalette.batteryColor(percent: value, onNotch: true))
            Text("\(value)%").monospacedDigit()
        }
        .font(.system(size: 11, weight: .semibold))
    }
}

/// Pin cỡ lớn cho thông báo sạc: thanh pin chạy đầy tới % hiện tại, có tia sét khi đang sạc.
struct BigBattery: View {
    let percent: Int
    let charging: Bool
    @State private var fill: CGFloat = 0

    var body: some View {
        let batColor = NotchPalette.batteryColor(percent: percent, charging: charging, onNotch: true)
        HStack(spacing: 2) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.white.opacity(0.5), lineWidth: 2)
                    .frame(width: 58, height: 28)
                RoundedRectangle(cornerRadius: 5)
                    .fill(charging || percent <= 20 ? batColor : Color.white.opacity(0.92))
                    .frame(width: max(4, 50 * fill), height: 20)
                    .padding(.leading, 4)
                if charging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.5), radius: 1)
                        .frame(width: 58, height: 28)
                }
            }
            RoundedRectangle(cornerRadius: 1.5).fill(Color.white.opacity(0.5)).frame(width: 3.5, height: 10)
        }
        .onAppear {
            withAnimation(.spring(response: 1.0, dampingFraction: 0.85).delay(0.25)) {
                fill = CGFloat(min(max(percent, 0), 100)) / 100
            }
        }
    }
}

/// Dấu hiệu ghi âm: icon app đang dùng micro, chấm đỏ, thời gian cộng dồn qua các lần tạm dừng.
/// Thời gian là thời gian micro được dùng: khớp với app ghi âm khi app đó nhả micro lúc tạm dừng.
struct RecordingBadge: View {
    let info: RecordingInfo
    var showName = false
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 6) {
            if let icon = Self.icon(info.pid) {
                Image(nsImage: icon).resizable().frame(width: 18, height: 18)
            }
            if info.paused {
                Image(systemName: "pause.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white.opacity(0.7))
            } else {
                Circle()
                    .fill(Color.red)
                    .frame(width: 8, height: 8)
                    .opacity(pulse ? 0.3 : 1)
                    .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: pulse)
                    .onAppear { pulse = true }
            }
            TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                Text(Self.format(info.elapsed(at: ctx.date)))
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(info.paused ? Color.white.opacity(0.65) : Color(red: 1, green: 0.55, blue: 0.5))
            }
            if showName {
                Text(info.paused ? L("· \(info.appName) tạm dừng", "· \(info.appName) paused") : "· \(info.appName)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
        }
        .help(info.paused ? L("\(info.appName) đang tạm dừng", "\(info.appName) is paused") : L("\(info.appName) đang dùng micro", "\(info.appName) is using the mic"))
    }

    /// Icon app đang ghi, nhớ theo pid (khỏi hỏi hệ thống mỗi lần vẽ lại).
    private static var icons: [pid_t: NSImage] = [:]
    private static func icon(_ pid: pid_t) -> NSImage? {
        if let i = icons[pid] { return i }
        guard let i = NSRunningApplication(processIdentifier: pid)?.icon else { return nil }
        if icons.count > 20 { icons.removeAll() }
        icons[pid] = i
        return i
    }

    static func format(_ t: TimeInterval) -> String {
        let s = max(0, Int(t))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Mức âm micro, tách khỏi NotchModel: cập nhật nhiều lần mỗi giây nên chỉ sóng âm theo dõi nó,
/// không làm cả tai thỏ (thẻ Bộ nhớ tạm, Kệ file…) vẽ lại theo.
@MainActor
final class LevelMeter: ObservableObject {
    static let shared = LevelMeter()
    static let idle: [CGFloat] = Array(repeating: 0.08, count: 14)
    @Published private(set) var levels: [CGFloat] = LevelMeter.idle

    func push(_ v: CGFloat) {
        var l = levels
        l.removeFirst()
        l.append(v)
        levels = l
    }

    func reset() { if levels != Self.idle { levels = Self.idle } }
}

struct LiveWaveform: View {
    @ObservedObject private var meter = LevelMeter.shared
    var body: some View { Waveform(levels: meter.levels) }
}

struct Waveform: View {
    let levels: [CGFloat]
    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(levels.enumerated()), id: \.offset) { _, v in
                Capsule()
                    .fill(Color(red: 1, green: 0.42, blue: 0.37))
                    .frame(width: 3, height: 3 + v * 17)
            }
        }
        .frame(height: 20)
        .animation(.easeOut(duration: 0.08), value: levels)
    }
}

// MARK: Dạng bung

struct ExpandedView: View {
    @ObservedObject var m: NotchModel
    /// Kệ file tắt thì tai thỏ không nhận file thả vào.
    @ObservedObject private var features = FeatureCenter.shared

    var body: some View {
        VStack(spacing: 8) {
            // Hai cánh đen hai bên tai thỏ + hàng nổi bật. Nhãn nổi dưới mục đang rê chuột vẽ đè lên nội dung bên dưới.
            NotchHeader(m: m)
                .zIndex(1)
            Group {
                switch m.tab {
                case .media: MediaView(m: m)
                case .shelf: ShelfView(m: m)
                case .clipboard: ClipboardView(m: m)
                case .capture: CaptureHubView(m: m)
                case .notes: NotesView(m: m)
                case .translate: TranslateView(m: m)
                case .timer: TimerView(m: m)
                case .windows: WindowsView(m: m)
                case .display: DisplayHubView()
                case .system: PowerSystemHubView()
                case .cleaner: CleanerHubView()
                }
            }
            .frame(maxWidth: .infinity, alignment: .top)
            .animation(HoverAnim.layout, value: m.tab)
        }
        .padding(.top, m.wingStripTop)
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .foregroundStyle(.white)
        .onDrop(of: features.isEnabled(.shelf) ? [UTType.fileURL] : [], isTargeted: $m.dropTargeted) { providers in
            guard FeatureCenter.shared.isEnabled(.shelf) else { return false }
            m.tab = .shelf
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in m.addToShelf([url]) }
                }
            }
            return true
        }
    }

}

// MARK: Nhạc / video

/// Hàng nổi bật của mục Nhạc: icon + tên app đang phát, và các nút nhỏ (yêu thích, lời bài hát, trình phát nổi).
struct MediaHeaderAccessory: View {
    @ObservedObject var m: NotchModel
    @ObservedObject private var lyrics = LyricsService.shared
    @ObservedObject private var extras = MediaExtrasService.shared
    @ObservedObject private var floatingPlayer = FloatingPlayerController.shared
    @AppStorage("mediaInlineLyrics") private var showInlineLyrics = false

    var body: some View {
        if let np = m.nowPlaying, !np.title.isEmpty {
            HStack(spacing: 6) {
                if let icon = NSRunningApplication(processIdentifier: np.pid)?.icon {
                    Image(nsImage: icon).resizable().frame(width: 16, height: 16)
                }
                Text(np.appName).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if extras.isAppleMusicTrack {
                    let fav = extras.isFavorited == true
                    NotchMiniIconButton(
                        symbol: fav ? "heart.fill" : "heart",
                        size: 24,
                        iconSize: 11,
                        tint: fav ? Color(red: 1.0, green: 0.28, blue: 0.48) : nil,
                        help: fav ? L("Bỏ yêu thích", "Unfavorite") : L("Yêu thích bài này", "Favorite track")
                    ) {
                        extras.toggleFavorite()
                    }
                }
                NotchMiniIconButton(
                    symbol: showInlineLyrics ? "quote.bubble.fill" : "quote.bubble",
                    size: 24,
                    iconSize: 11,
                    tint: showInlineLyrics ? Tab.media.tint : nil,
                    help: L("Hiện / ẩn lời bài hát đồng bộ", "Toggle synced lyrics")
                ) {
                    withAnimation(HoverAnim.layout) {
                        showInlineLyrics.toggle()
                    }
                    if showInlineLyrics {
                        lyrics.loadIfNeeded(for: np)
                    }
                }
                NotchMiniIconButton(
                    symbol: floatingPlayer.isOpen ? "pip.exit" : "pip.enter",
                    size: 24,
                    iconSize: 11,
                    tint: floatingPlayer.isOpen ? Tab.media.tint : nil,
                    help: L("Mở trình phát nhạc nổi (Lời & Up Next)", "Open Floating Music Player (Lyrics & Up Next)")
                ) {
                    FloatingPlayerController.shared.toggle(model: m)
                }
            }
        } else {
            Color.clear.frame(height: 1)
        }
    }
}

struct MediaView: View {
    @ObservedObject var m: NotchModel
    @ObservedObject private var lyrics = LyricsService.shared
    @ObservedObject private var extras = MediaExtrasService.shared
    @ObservedObject private var floatingPlayer = FloatingPlayerController.shared
    @AppStorage("mediaInlineLyrics") private var showInlineLyrics = false

    var body: some View {
        if let np = m.nowPlaying, !np.title.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 16) {
                    ArtworkView(image: m.artwork, size: showInlineLyrics ? 96 : 112, radius: 16)
                        .shadow(color: .black.opacity(0.5), radius: 10, y: 4)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(np.title).font(.system(size: 15.5, weight: .semibold)).lineLimit(1)
                        Text(np.artist.isEmpty ? np.album : np.artist)
                            .font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                        if np.duration > 0 {
                            TimelineView(.periodic(from: .now, by: np.playing ? (showInlineLyrics ? 0.25 : 0.5) : 3600)) { ctx in
                                let pos = np.position(at: ctx.date)
                                let remaining = max(0, np.duration - pos)
                                VStack(spacing: 4) {
                                    GeometryReader { g in
                                        ZStack(alignment: .leading) {
                                            Capsule().fill(Color.white.opacity(0.18))
                                            Capsule().fill(Color.white).frame(width: g.size.width * CGFloat(pos / np.duration))
                                        }
                                        .contentShape(Rectangle())
                                        .onTapGesture { loc in
                                            guard g.size.width > 0 else { return }
                                            let frac = min(max(Double(loc.x / g.size.width), 0), 1)
                                            MediaHub.shared?.command("seek \(frac * np.duration)")
                                        }
                                    }
                                    .frame(height: 5)
                                    HStack {
                                        Text(formatClock(pos)).monospacedDigit()
                                        Spacer()
                                        if extras.showUpNextPreview, let next = extras.upNext.first, remaining > 0.5 && remaining <= 10.0 {
                                            Button {
                                                extras.playUpNext(next)
                                            } label: {
                                                HStack(spacing: 4) {
                                                    Image(systemName: "forward.end.fill").font(.system(size: 8.5))
                                                    Text(L("Tiếp: ", "Up next: ") + next.title).lineLimit(1)
                                                }
                                                .font(.system(size: 9.5, weight: .semibold))
                                                .foregroundStyle(Tab.media.tint)
                                            }
                                            .buttonStyle(HoverPlain())
                                            .help(L("Chuyển nhanh sang bài kế tiếp", "Skip to next track"))
                                        }
                                        Text("-" + formatClock(remaining)).monospacedDigit()
                                    }
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.5))

                                    if showInlineLyrics {
                                        inlineLyricsStrip(at: pos, np: np)
                                    }
                                }
                            }
                        } else if showInlineLyrics {
                            inlineLyricsStrip(at: 0, np: np)
                        }
                        HStack(spacing: 22) {
                            mediaButton("backward.fill", size: 17, help: L("Bài trước", "Previous track")) { MediaHub.shared?.command("prev") }
                            mediaButton(np.playing ? "pause.fill" : "play.fill", size: 24, help: np.playing ? L("Tạm dừng", "Pause") : L("Phát", "Play")) { MediaHub.shared?.command("toggle") }
                            mediaButton("forward.fill", size: 17, help: L("Bài tiếp theo", "Next track")) { MediaHub.shared?.command("next") }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        } else {
            VStack(spacing: 6) {
                Image(systemName: "music.note").font(.system(size: 22))
                Text(L("Chưa có gì đang phát", "Nothing playing")).font(.system(size: 12, weight: .semibold))
                Text(MediaWatcher.shared?.statusText ?? L("Mở nhạc hoặc video, tên bài sẽ hiện ở đây", "Play music or a video and the title will show here"))
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(.white.opacity(0.8))
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private func inlineLyricsStrip(at pos: TimeInterval, np: NowPlaying) -> some View {
        Button {
            FloatingPlayerController.shared.show(model: m, initialMode: .lyrics)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "music.quarternote.3")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Tab.media.tint)
                if lyrics.isLoading {
                    Text(L("Đang tải lời bài hát…", "Loading lyrics…"))
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.55))
                } else if let payload = lyrics.payload, payload.hasSynced {
                    let idx = LRCParser.activeLineIndex(in: payload.synced, at: pos)
                    let currentLine = idx.map { payload.synced[$0].text } ?? (payload.synced.first?.text ?? "♪")
                    Text(currentLine)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.95))
                        .lineLimit(1)
                } else if lyrics.payload?.instrumental == true {
                    Text(L("Nhạc không lời", "Instrumental"))
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.6))
                } else if let plain = lyrics.payload?.plainText, let first = plain.components(separatedBy: .newlines).first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                    Text(first)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1)
                } else {
                    Text(L("Chưa tìm thấy lời — bấm để mở trình phát nổi", "No lyrics found — click to open Floating Player"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 9))
                    .foregroundStyle(.white.opacity(0.4))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        }
        .buttonStyle(NotchRowButtonStyle())
        .help(L("Mở trình phát nổi để xem toàn bộ lời đồng bộ", "Open Floating Player for full synced lyrics"))
    }

    func mediaButton(_ symbol: String, size: CGFloat, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .frame(width: 44, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(HoverPlain())
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: Hẹn giờ & Giữ máy thức

/// Hàng nổi bật của mục Hẹn giờ: 4 mục con + đồng hồ của những bộ đếm đang chạy ở mục con khác.
/// Không đủ chỗ thì các đồng hồ bỏ icon, chỉ còn số.
struct TimerHeaderAccessory: View {
    @ObservedObject var m: NotchModel
    @ObservedObject private var power = PowerManager.shared
    @ObservedObject private var pomodoro = PomodoroEngine.shared

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(icons: true)
            row(icons: false)
        }
    }

    private func row(icons: Bool) -> some View {
        HStack(spacing: 6) {
            NotchSubTabBar(items: TimerHubSubTab.allCases, selection: $m.timerSubTab, tint: Tab.timer.tint)
            Spacer(minLength: 0)
            if pomodoro.isRunning && m.timerSubTab != .pomodoro {
                TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                    badge(pomodoro.phase.symbol, formatClock(pomodoro.remaining(at: ctx.date)), pomodoro.phase.tint, icons)
                }
            }
            if m.timer.running && m.timerSubTab != .timer {
                TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                    badge(m.timer.mode == .countdown ? "timer" : "stopwatch", formatClock(m.timer.display(at: ctx.date)), Color.orange, icons)
                }
            }
            if power.isKeepAwakeActive {
                TimelineView(.periodic(from: .now, by: power.keepAwakeEndsAt != nil ? 1.0 : 3600.0)) { ctx in
                    badge("cup.and.saucer.fill", power.keepAwakeFormattedRemaining(at: ctx.date), Color.orange, icons)
                }
            }
        }
    }

    private func badge(_ symbol: String, _ text: String, _ tint: Color, _ icons: Bool) -> some View {
        HStack(spacing: 4) {
            if icons { Image(systemName: symbol) }
            Text(text).monospacedDigit()
        }
        .font(.system(size: 10.5, weight: .semibold))
        .foregroundStyle(tint)
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(tint.opacity(0.18)))
    }
}

struct TimerView: View {
    @ObservedObject var m: NotchModel
    @ObservedObject private var power = PowerManager.shared
    @ObservedObject private var settings = PowerSettings.shared
    @ObservedObject private var pomodoro = PomodoroEngine.shared
    private let presets = [1, 3, 5, 10, 15, 25, 30, 45, 60]
    private let awakePresets: [Int] = [15, 30, 45, 60, 90, 120, 180, 240, 360, 480, 720, 0]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                switch m.timerSubTab {
                case .timer: timerContent
                case .pomodoro: PomodoroNotchView()
                case .eyeBreak: EyeBreakNotchView()
                case .keepAwake: keepAwakeContent
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private var timerContent: some View {
        HStack(spacing: 22) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    modeButton(.stopwatch, L("Bấm giờ", "Stopwatch"), "stopwatch")
                    modeButton(.countdown, L("Đếm ngược", "Countdown"), "timer")
                }
                if m.timer.mode == .stopwatch {
                    // Bấm giờ có phần trăm giây: vẽ lại theo khung hình chỉ khi đang chạy và mục này đang mở.
                    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !m.timer.running)) { ctx in
                        let t = m.timer.display(at: ctx.date)
                        HStack(alignment: .firstTextBaseline, spacing: 0) {
                            Text(formatClock(t, alwaysHours: true))
                                .font(.system(size: 36, weight: .semibold, design: .rounded))
                            Text(String(format: ",%02d", Int((t - t.rounded(.down)) * 100)))
                                .font(.system(size: 21, weight: .semibold, design: .rounded))
                                .foregroundStyle((m.timer.running ? Color.orange : Color.white).opacity(0.7))
                        }
                        .monospacedDigit()
                        .foregroundStyle(m.timer.running ? Color.orange : Color.white)
                    }
                } else {
                    // Đếm ngược đang dừng thì số không đổi: khỏi vẽ lại 4 lần mỗi giây.
                    TimelineView(.periodic(from: .now, by: m.timer.running ? 0.25 : 3600)) { ctx in
                        Text(formatClock(m.timer.display(at: ctx.date), alwaysHours: true))
                            .font(.system(size: 36, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(m.timer.running ? Color.orange : Color.white)
                    }
                }
                HStack(spacing: 8) {
                    Button(m.timer.running ? L("Tạm dừng", "Pause") : (m.timer.accumulated > 0 ? L("Tiếp tục", "Resume") : L("Bắt đầu", "Start"))) {
                        TimerEngine.shared?.toggle()
                    }
                    .buttonStyle(PillButton(prominent: true))
                    Button(L("Đặt lại", "Reset")) { TimerEngine.shared?.reset() }
                        .buttonStyle(PillButton())
                        .disabled(!m.timer.active)
                }
            }
            if m.timer.mode == .countdown {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("Đếm ngược", "Countdown")).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(64), spacing: 6), count: 3), spacing: 5) {
                        ForEach(presets, id: \.self) { min in
                            Button {
                                TimerEngine.shared?.setCountdown(minutes: min)
                            } label: {
                                Text(min == 60 ? L("1 giờ", "1 hour") : L("\(min) phút", "\(min) min"))
                            }
                            .buttonStyle(NotchChipStyle(
                                selected: Int(m.timer.countdownTotal) == min * 60,
                                tint: NotchPalette.accent,
                                size: .compact,
                                fixedWidth: 64
                            ))
                            .disabled(m.timer.running)
                        }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("Bấm giờ tới phần trăm giây", "Stopwatch to the hundredth of a second")).font(.system(size: 12, weight: .semibold))
                    Text(L("Đang chạy thì tai thỏ hiện giờ ở hai bên, rê chuột vào để dừng hoặc đặt lại.", "While running, the notch shows the time on both sides; hover to pause or reset."))
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: 210)
            }
            Spacer(minLength: 0)
        }
    }

    private var keepAwakeContent: some View {
        let active = power.isKeepAwakeActive
        let stateTint: Color = active ? NotchPalette.warning : NotchPalette.neutral
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: active ? "cup.and.saucer.fill" : "cup.and.saucer")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(stateTint)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(active ? NotchPalette.warning.opacity(0.18) : Color.white.opacity(0.10)))
                    VStack(alignment: .leading, spacing: 2) {
                        TimelineView(.periodic(from: .now, by: (active && power.keepAwakeEndsAt != nil) ? 1.0 : 3600.0)) { ctx in
                            let kaText = power.keepAwakeFormattedRemaining(at: ctx.date)
                            Text(active
                                 ? L("Đang giữ máy thức · \(kaText)", "Keep Awake On · \(kaText)")
                                 : L("Giữ máy thức", "Keep Awake"))
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(stateTint)
                                .monospacedDigit()
                        }
                        Text(L("Ngăn Mac tự ngủ · tự tắt khi pin < 10% hoặc ngủ máy", "Prevents Mac sleep · auto-stops below 10% battery or on sleep"))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    Button {
                        power.toggleKeepAwake()
                    } label: {
                        Text(active ? L("Dừng", "Stop") : L("Bật ngay (\(settings.keepAwakeDuration.shortBadge))", "Start (\(settings.keepAwakeDuration.shortBadge))"))
                    }
                    .buttonStyle(NotchButtonStyle(active ? .destructivePrimary : .primary))
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.07)))
            .hoverCard(tint: stateTint)

            VStack(alignment: .leading, spacing: 6) {
                Text(L("Chọn thời lượng", "Duration"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(62), spacing: 6), count: 4), spacing: 6) {
                    ForEach(awakePresets, id: \.self) { mins in
                        let dur: KeepAwakeDuration = mins == 0 ? .indefinite : .minutes(mins)
                        let selected = settings.keepAwakeDuration == dur
                        Button {
                            settings.keepAwakeDuration = dur
                            if power.isKeepAwakeActive {
                                power.startKeepAwake(duration: dur)
                            }
                        } label: {
                            Text(dur.shortBadge)
                        }
                        .buttonStyle(NotchChipStyle(selected: selected, tint: active ? NotchPalette.warning : NotchPalette.accent, size: .compact, fixedWidth: 62))
                    }
                }
            }
            .padding(10)
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.07)))
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    func modeButton(_ mode: TimerMode, _ title: String, _ symbol: String) -> some View {
        Button {
            TimerEngine.shared?.setMode(mode)
        } label: {
            Label(title, systemImage: symbol)
        }
        .buttonStyle(NotchChipStyle(selected: m.timer.mode == mode, tint: NotchPalette.accent, size: .compact))
        .disabled(m.timer.running)
    }
}

@MainActor
final class TimerEngine {
    static var shared: TimerEngine?
    private let m: NotchModel
    /// Chỉ có khi đang đếm ngược: hẹn đúng lúc hết giờ, không chạy thường trực.
    private var doneTimer: Timer?

    init(model: NotchModel) {
        m = model
    }

    private func reschedule() {
        doneTimer?.invalidate()
        doneTimer = nil
        let t = m.timer
        guard t.running, t.mode == .countdown else { return }
        let left = max(t.countdownTotal - t.elapsed(at: Date()), 0)
        let timer = Timer(timeInterval: left + 0.05, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        doneTimer = timer
    }

    func toggle() {
        var t = m.timer
        if t.running {
            t.accumulated = t.elapsed(at: Date())
            t.startedAt = nil
            t.running = false
        } else {
            // Khối Tập trung tắt: không bắt đầu hẹn giờ (khi tắt khối, hẹn giờ đã được `reset()`).
            guard FeatureCenter.shared.isEnabled(.timer) else { return }
            if t.mode == .countdown && t.elapsed(at: Date()) >= t.countdownTotal { t.accumulated = 0 }
            t.startedAt = Date()
            t.running = true
        }
        m.timer = t
        reschedule()
    }

    /// Về 0 và huỷ hẹn giờ hết giờ: không còn thông báo "hết giờ" nào về sau (khối Tập trung tắt cũng gọi hàm này).
    func reset() {
        var t = m.timer
        t.running = false
        t.startedAt = nil
        t.accumulated = 0
        m.timer = t
        reschedule()
    }

    func setMode(_ mode: TimerMode) {
        guard !m.timer.running else { return }
        var t = m.timer
        t.mode = mode
        t.accumulated = 0
        t.startedAt = nil
        m.timer = t
        reschedule()
    }

    func setCountdown(minutes: Int) {
        guard !m.timer.running else { return }
        var t = m.timer
        t.countdownTotal = TimeInterval(minutes * 60)
        t.accumulated = 0
        m.timer = t
        reschedule()
    }

    private func check() {
        let t = m.timer
        guard t.running, t.mode == .countdown else { return }
        guard t.elapsed(at: Date()) >= t.countdownTotal else { reschedule(); return }
        var done = t
        done.running = false
        done.startedAt = nil
        done.accumulated = 0
        m.timer = done
        m.showTransient(.timerDone(minutes: Int(t.countdownTotal / 60)), seconds: 8)
        for i in 0..<3 {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 1.2) {
                NSSound(named: NSSound.Name("Glass"))?.play()
            }
        }
    }
}

// MARK: Hệ thống

@MainActor
final class SystemMonitor: ObservableObject {
    /// Cổng host lấy một lần: mỗi lần gọi mach_host_self() lại thêm một tham chiếu cổng mà không trả.
    nonisolated static let host: mach_port_t = mach_host_self()
    @Published var cpu: Double = 0
    @Published var cpuHistory: [Double] = Array(repeating: 0, count: 30)
    @Published var ramUsed: Double = 0
    @Published var ramTotal: Double = Double(ProcessInfo.processInfo.physicalMemory)
    @Published var down: Double = 0
    @Published var up: Double = 0
    @Published var thermal: ProcessInfo.ThermalState = .nominal
    @Published var battery: Int?

    private var timer: Timer?
    private var lastTicks: (busy: UInt64, total: UInt64)?
    private var lastNet: (rx: UInt64, tx: UInt64, at: Date)?

    /// Đo luôn một lần lúc tạo để khung hình đầu tiên đã có số thật (RAM, pin, nhiệt).
    init() { sample() }

    func start() {
        guard timer == nil else { return }
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        lastTicks = nil
        lastNet = nil
    }

    private func sample() {
        // CPU
        var size = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        var info = host_cpu_load_info()
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                host_statistics(SystemMonitor.host, HOST_CPU_LOAD_INFO, $0, &size)
            }
        }
        if kr == KERN_SUCCESS {
            let user = UInt64(info.cpu_ticks.0), sys = UInt64(info.cpu_ticks.1)
            let idle = UInt64(info.cpu_ticks.2), nice = UInt64(info.cpu_ticks.3)
            let busy = user + sys + nice, total = busy + idle
            if let l = lastTicks, total > l.total {
                cpu = Double(busy - l.busy) / Double(total - l.total) * 100
                cpuHistory.removeFirst()
                cpuHistory.append(cpu)
            }
            lastTicks = (busy, total)
        }
        // RAM (cách tính gần giống Activity Monitor: bộ nhớ app + wired + nén)
        var vm = vm_statistics64()
        var c = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr2 = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(c)) {
                host_statistics64(SystemMonitor.host, HOST_VM_INFO64, $0, &c)
            }
        }
        if kr2 == KERN_SUCCESS {
            let page = Double(vm_kernel_page_size)
            let app = Double(vm.internal_page_count) - Double(vm.purgeable_count)
            ramUsed = (app + Double(vm.wire_count) + Double(vm.compressor_page_count)) * page
        }
        // Mạng
        var rx: UInt64 = 0, tx: UInt64 = 0
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&ifaddr) == 0, let first = ifaddr {
            var p: UnsafeMutablePointer<ifaddrs>? = first
            while let cur = p {
                let ifa = cur.pointee
                if let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK), let data = ifa.ifa_data {
                    let name = String(cString: ifa.ifa_name)
                    if !name.hasPrefix("lo") {
                        let d = data.assumingMemoryBound(to: if_data.self).pointee
                        rx += UInt64(d.ifi_ibytes)
                        tx += UInt64(d.ifi_obytes)
                    }
                }
                p = ifa.ifa_next
            }
            freeifaddrs(first)
        }
        let now = Date()
        if let l = lastNet {
            let dt = max(now.timeIntervalSince(l.at), 0.2)
            down = rx >= l.rx ? Double(rx - l.rx) / dt : down
            up = tx >= l.tx ? Double(tx - l.tx) / dt : up
        }
        lastNet = (rx, tx, now)
        thermal = ProcessInfo.processInfo.thermalState
        let b = PowerManager.shared.battery
        battery = b.hasBattery ? b.percentage : nil
    }

    static func speed(_ bps: Double) -> String {
        if bps >= 1_000_000 { return String(format: "%.1f MB/s", bps / 1_000_000) }
        return String(format: "%.0f KB/s", bps / 1_000)
    }
    static func gb(_ b: Double) -> String { String(format: "%.1f", b / 1_073_741_824) }
}

/// Vòng tròn kiểu đồng hồ đo: số ở giữa, tên và ghi chú bên dưới.
struct RingTile: View {
    let title: String
    let value: Double
    let text: String
    let detail: String
    let colors: [Color]
    var small = false
    /// Lúc vừa mở mục Hệ thống: vẽ đúng số ngay, không cho vòng chạy từ 0 hay nhảy qua lại.
    @State private var settled = false

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.1), lineWidth: 7)
                Circle()
                    .trim(from: 0, to: CGFloat(min(max(value, 0.02), 1)))
                    .stroke(AngularGradient(colors: colors + [colors[0]], center: .center),
                            style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .shadow(color: colors.last!.opacity(0.5), radius: 4)
                Text(text)
                    .font(.system(size: small ? 11 : 15, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, 8)
            }
            .frame(width: 66, height: 66)
            .animation(settled ? .spring(response: 0.6, dampingFraction: 0.85) : nil, value: value)
            .transaction { if !settled { $0.animation = nil } }
            .onAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { settled = true }
            }
            VStack(spacing: 1) {
                Text(title).font(.system(size: 11, weight: .semibold))
                Text(detail).font(.system(size: 9.5)).foregroundStyle(.white.opacity(0.45)).lineLimit(1)
            }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.07)))
        .hoverCard(tint: colors.first ?? .white)
    }
}

struct Sparkline: Shape {
    var values: [Double]
    var maxValue: Double
    func path(in r: CGRect) -> Path {
        var p = Path()
        guard values.count > 1 else { return p }
        let step = r.width / CGFloat(values.count - 1)
        for (i, v) in values.enumerated() {
            let pt = CGPoint(x: CGFloat(i) * step, y: r.maxY - r.height * CGFloat(min(v / maxValue, 1)))
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        return p
    }
}

// MARK: Kệ file

struct ShelfView: View {
    @ObservedObject var m: NotchModel
    @ObservedObject private var perms = PermissionCenter.shared
    @AppStorage("finderCutMove") private var finderCutMove = true
    /// Chừa chỗ quanh hàng thẻ để thẻ phóng lên khi rê chuột không bị cắt.
    static let rowPad: CGFloat = 6
    /// Khung chọn dùng chung: kéo từ chỗ trống ở hàng nút lọc xuống hàng thẻ cũng được.
    // Giữ khung chọn mà không theo dõi nó: kéo khung chỉ vẽ lại phần khung, không vẽ lại cả hàng thẻ.
    @State private var marquee = MarqueeState()

    var body: some View {
        Group {
        if m.shelf.isEmpty && m.downloadItems.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "tray.and.arrow.down").font(.system(size: 22))
                Text(L("Kéo file thả vào tai thỏ", "Drop files onto the notch")).font(.system(size: 12, weight: .semibold))
                Text(L("Kéo ra = sao chép · giữ ⌘ khi kéo = chuyển file · ⌘X / ⌘V di chuyển", "Drag out = copy · hold ⌘ = move · ⌘X / ⌘V to move"))
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                if !perms.accessibilityTrusted {
                    accessibilityGrantControl(
                        title: L("Cấp quyền Trợ năng ⌘X / ⌘V", "Grant Accessibility for ⌘X / ⌘V"),
                        prominent: true
                    )
                    .padding(.top, 2)
                } else {
                    Button {
                        finderCutMove.toggle()
                        FileCutMove.shared.refresh()
                    } label: {
                        Label(finderCutMove ? L("⌘X / ⌘V Finder: Đang bật", "Finder ⌘X / ⌘V: On") : L("⌘X / ⌘V Finder: Đang tắt", "Finder ⌘X / ⌘V: Off"), systemImage: "scissors")
                    }
                    .buttonStyle(PillButton(prominent: finderCutMove))
                    .padding(.top, 2)
                }
            }
            .foregroundStyle(.white.opacity(0.8))
            .padding(.vertical, 16)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(m.dropTargeted ? 0.08 : 0)))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .foregroundStyle(Color.white.opacity(m.dropTargeted ? 0.85 : 0.3))
            )
        } else {
            let sel = m.selectedShelf
            let list = m.visibleShelf
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 6) {
                GeometryReader { geo in
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            // Lazy: kệ nhiều file thì chỉ dựng thẻ đang thấy (ảnh xem trước, thông tin file).
                            LazyHStack(spacing: 10) {
                                // File đang tải đứng đầu hàng; tải xong tự thành file trên kệ (tắt được trong Cài đặt).
                                ForEach(m.downloadItems) { d in
                                    DownloadCard(item: d)
                                        .id(d.id)
                                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                                }
                                ForEach(list, id: \.self) { url in
                                    ShelfItem(url: url, m: m, selected: m.shelfSelection.contains(url), space: "shelfArea")
                                        .id(url)
                                }
                            }
                            .animation(.spring(response: 0.35, dampingFraction: 0.85), value: m.downloadItems.map(\.id))
                            .padding(Self.rowPad)
                            .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .topLeading)
                            // Kéo khung ở chỗ trống để chọn nhiều, bấm chỗ trống để bỏ chọn.
                            .modifier(ShelfMarquee(m: m, space: "shelfArea", state: marquee, root: false))
                        }
                        .onChange(of: m.shelf.first) { _, newFirst in
                            if let first = newFirst, m.visibleShelf.first == first {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                    proxy.scrollTo(first, anchor: .leading)
                                }
                            }
                        }
                        .onChange(of: m.downloadItems.first?.id) { _, newID in
                            if let firstID = newID {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                    proxy.scrollTo(firstID, anchor: .leading)
                                }
                            }
                        }
                    }
                }
                .frame(height: ShelfItem.height + Self.rowPad * 2)
                .animation(.spring(response: 0.32, dampingFraction: 0.85), value: list)
                }
                HStack(spacing: 8) {
                    if m.shelfBusy {
                        ProgressView().controlSize(.mini)
                    }
                    Text(m.shelfStatus ?? (sel.isEmpty ? L("Kéo chuột để chọn nhiều · kéo ra = sao chép · giữ ⌘ = chuyển", "Drag to select several · drag out = copy · hold ⌘ = move")
                                     : L("Đã chọn \(sel.count) file · kéo ra là đi cả nhóm", "\(sel.count) files selected · drag out to move them together")))
                        .font(.system(size: 11)).foregroundStyle(m.shelfStatus != nil ? Color.green.opacity(0.9) : .white.opacity(0.55))
                        .lineLimit(1)
                        // Dòng chữ không nhận chuột để kéo khung bắt đầu được từ đây.
                        .allowsHitTesting(false)
                    Spacer(minLength: 4)
                    let targets = sel.isEmpty ? list : sel
                    Button("AirDrop") { Actions.airDrop(targets) }.buttonStyle(PillButton(prominent: true)).disabled(targets.isEmpty)
                    Button(L("Sao chép", "Copy")) { Actions.copyFiles(targets) }.buttonStyle(PillButton()).disabled(targets.isEmpty)
                    NotchPillMenu(title: L("Xử lý", "Process")) {
                        ForEach(ShelfTools.ops(for: targets), id: \.self) { op in
                            Button(op.title) { ShelfTools.run(op, on: targets, m: m) }
                        }
                    }
                    .disabled(m.shelfBusy || targets.isEmpty)
                    .help(L("Đổi định dạng, nén, thu nhỏ, xoá nền ảnh · gộp PDF · nén ZIP", "Convert, compress, resize, remove image backgrounds · combine PDF · ZIP"))
                    if sel.isEmpty {
                        Button(L("Xoá kệ", "Clear Shelf")) { m.clearShelf() }.buttonStyle(PillButton())
                    } else {
                        Button(L("Bỏ khỏi kệ", "Remove from Shelf")) { m.removeFromShelf(sel) }.buttonStyle(PillButton())
                    }
                }
            }
            // Kéo khung chọn nhiều bắt đầu được ở MỌI chỗ trống của mục Kệ file: hàng nút lọc, khe giữa các hàng,
            // dải chữ dưới cùng, và cả lề trái / phải / dưới của tai thỏ.
            .modifier(ShelfMarquee(m: m, space: "shelfArea", state: marquee,
                                   outset: EdgeInsets(top: 0, leading: 18, bottom: 16, trailing: 18)))
        }
        }
    }

    private func accessibilityGrantControl(title: String, prominent: Bool) -> some View {
        ShelfAccessGrantMenu(title: title, prominent: prominent)
    }
}

/// Nút cấp quyền Trợ năng cho ⌘X / ⌘V (dùng ở thẻ trống của Kệ file và ở hàng nổi bật khi kệ có file).
struct ShelfAccessGrantMenu: View {
    let title: String
    let prominent: Bool

    var body: some View {
        NotchPillMenu(title: title, symbol: "lock.open", prominent: prominent) {
            Button(L("Đặt lại quyền cũ & cấp lại…", "Reset & Re-grant…")) {
                Access.resetAndGrant()
            }
            Button(L("Mở Cài đặt Trợ năng…", "Open Accessibility Settings…")) {
                Access.grant()
            }
            Button(L("Hiện app trong Finder", "Show App in Finder")) {
                Access.revealAppInFinder()
            }
        }
    }
}

/// Hàng nổi bật của Kệ file (chỉ khi kệ có file): nút lọc loại file, bật/tắt ⌘X/⌘V Finder, mở Bảng lớn.
struct ShelfHeaderAccessory: View {
    @ObservedObject var m: NotchModel
    @ObservedObject private var perms = PermissionCenter.shared
    @AppStorage("finderCutMove") private var finderCutMove = true

    var body: some View {
        if !(m.shelf.isEmpty && m.downloadItems.isEmpty) {
            HStack(spacing: 6) {
                // Đủ chỗ thì để hàng nút lọc bình thường; nhiều loại file quá thì mới cho cuộn ngang.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 5) {
                        ShelfChips(m: m)
                        Spacer(minLength: 0)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) { ShelfChips(m: m) }
                            // Chừa chỗ cho chip phóng to & viền khi rê chuột, không bị ScrollView cắt mép.
                            .padding(.vertical, 2)
                            .padding(.horizontal, 3)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !perms.accessibilityTrusted {
                    ShelfAccessGrantMenu(title: L("Cấp quyền ⌘X/⌘V", "Grant ⌘X/⌘V"), prominent: false)
                        .help(L("Mở Cài đặt Trợ năng để bật ⌘X / ⌘V di chuyển file trong Finder", "Open Accessibility Settings to enable ⌘X / ⌘V file moves in Finder"))
                } else {
                    Button {
                        finderCutMove.toggle()
                        FileCutMove.shared.refresh()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "scissors").font(.system(size: 10, weight: .semibold))
                            Text("⌘X/⌘V")
                        }
                    }
                    .buttonStyle(PillButton(prominent: finderCutMove))
                    .help(L("Bật / tắt cắt và di chuyển file bằng ⌘X → ⌘V trong Finder", "Toggle ⌘X → ⌘V file move in Finder"))
                }
                NotchMiniIconButton(
                    symbol: "arrow.up.left.and.arrow.down.right",
                    size: 26,
                    iconSize: 11,
                    help: L("Mở bảng lớn (\(HotkeyCenter.combo(.library)?.display ?? "⌃⇧L"))", "Open Big Board (\(HotkeyCenter.combo(.library)?.display ?? "⌃⇧L"))")
                ) {
                    AppDelegate.shared?.showLibrary(.shelf)
                }
            }
        } else {
            Color.clear.frame(height: 1)
        }
    }
}

struct ShelfItem: View {
    static let width: CGFloat = 138
    static let height: CGFloat = 104

    let url: URL
    @ObservedObject var m: NotchModel
    var selected = false
    var w: CGFloat = ShelfItem.width
    var h: CGFloat = ShelfItem.height
    /// Vùng toạ độ của khung chọn (để báo vị trí thẻ cho việc kéo khung chọn nhiều).
    var space: String? = nil

    var body: some View {
        card.background {
            if let space {
                GeometryReader { g in
                    Color.clear.preference(key: ShelfFrameKey.self, value: [url: g.frame(in: .named(space))])
                }
            }
        }
    }

    @ViewBuilder private var card: some View {
        let info = FileInfo.info(url)
        let exists = info.exists
        let kind = info.kind
        ZStack(alignment: .bottom) {
            FileCardThumb(url: url, size: CGSize(width: w, height: h))
            HStack(spacing: 5) {
                Image(systemName: kind.symbol).font(.system(size: 9, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                VStack(alignment: .leading, spacing: 0) {
                    Text(exists ? url.lastPathComponent : L("File không còn", "File is gone"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(info.size).font(.system(size: 9)).foregroundStyle(.white.opacity(0.5))
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(Color(white: 0.1).opacity(0.82))
            .environment(\.colorScheme, .dark)
        }
        .frame(width: w, height: h)
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(selected ? Color.accentColor : Color.white.opacity(m.shelfHover == url ? 0.28 : 0.1), lineWidth: selected ? 2 : 1)
        )
        // Vòng chọn góc trái: bấm vào là thêm / bớt file đó khỏi vùng chọn (khỏi cần giữ ⌘).
        .overlay(alignment: .topLeading) {
            if selected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 17))
                    .foregroundStyle(.white, Color.accentColor)
                    .shadow(color: .black.opacity(0.4), radius: 2)
                    .padding(6)
                    .transition(.scale.combined(with: .opacity))
            } else if m.shelfHover == url || !m.shelfSelection.isEmpty {
                Circle()
                    .fill(Color.black.opacity(0.35))
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.85), lineWidth: 1.5))
                    .frame(width: 17, height: 17)
                    .padding(6)
                    .transition(.opacity)
            }
        }
        .scaleEffect(m.shelfHover == url ? 1.015 : 1)
        .shadow(color: .black.opacity(m.shelfHover == url ? 0.28 : 0), radius: m.shelfHover == url ? 6 : 0, y: m.shelfHover == url ? 2 : 0)
        .animation(.spring(response: 0.25, dampingFraction: 0.8), value: selected)
        .animation(.spring(response: 0.25, dampingFraction: 0.8), value: m.shelfHover == url)
        .opacity(exists ? 1 : 0.45)
        .overlay(FileDragArea(url: url, m: m))
        .help(url.path)
    }
}

/// Vùng kéo file ra khỏi kệ: kéo thường = sao chép, giữ ⌘ khi kéo = chuyển file.
/// Bấm để chọn, ⌘/⇧ + bấm để chọn thêm, bấm đúp để mở, chuột phải để xem thêm.
struct FileDragArea: NSViewRepresentable {
    let url: URL
    let m: NotchModel

    func makeNSView(context: Context) -> FileDragNSView {
        let v = FileDragNSView()
        v.url = url
        v.model = m
        return v
    }

    func updateNSView(_ v: FileDragNSView, context: Context) {
        v.url = url
        v.model = m
    }
}

final class FileDragNSView: NSView, NSDraggingSource {
    var url = URL(fileURLWithPath: "/")
    weak var model: NotchModel?
    private var downEvent: NSEvent?
    private var dragged: [URL] = []

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // Rê chuột lên thẻ: báo cho SwiftUI để thẻ nổi lên giống thẻ Bộ nhớ tạm.
    private var tracking: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }
    override func mouseEntered(with event: NSEvent) { model?.shelfHover = url }
    override func mouseExited(with event: NSEvent) { if model?.shelfHover == url { model?.shelfHover = nil } }

    /// Các file sẽ tác động: cả vùng chọn nếu file này nằm trong đó, không thì chỉ file này.
    private var targets: [URL] {
        guard let m = model, m.shelfSelection.contains(url) else { return [url] }
        let sel = m.selectedShelf
        return sel.isEmpty ? [url] : sel
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            for u in targets where FileManager.default.fileExists(atPath: u.path) { NSWorkspace.shared.open(u) }
            downEvent = nil
            return
        }
        downEvent = event
    }

    override func mouseUp(with event: NSEvent) {
        // Bấm rồi thả, không kéo: chọn file.
        guard downEvent != nil, let m = model else { downEvent = nil; return }
        downEvent = nil
        let p = convert(event.locationInWindow, from: nil)
        let inCircle = isFlipped ? (p.x < 32 && p.y < 32) : (p.x < 32 && p.y > bounds.height - 32)
        if inCircle {
            if m.shelfSelection.contains(url) { m.shelfSelection.remove(url) } else { m.shelfSelection.insert(url) }
            m.shelfAnchor = url
            return
        }
        let mods = event.modifierFlags
        let list = m.visibleShelf
        if mods.contains(.shift), let anchor = m.shelfAnchor,
           let a = list.firstIndex(of: anchor), let b = list.firstIndex(of: url) {
            m.shelfSelection.formUnion(list[min(a, b)...max(a, b)])
        } else if mods.contains(.command) || mods.contains(.shift) {
            if m.shelfSelection.contains(url) { m.shelfSelection.remove(url) } else { m.shelfSelection.insert(url) }
            m.shelfAnchor = url
        } else {
            m.shelfSelection = [url]
            m.shelfAnchor = url
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let down = downEvent else { return }
        let dx = event.locationInWindow.x - down.locationInWindow.x
        let dy = event.locationInWindow.y - down.locationInWindow.y
        guard dx * dx + dy * dy > 16 else { return }
        downEvent = nil
        // Kéo file chưa được chọn thì chỉ kéo riêng file đó (giống Finder).
        if let m = model, !m.shelfSelection.contains(url) {
            m.shelfSelection = [url]
            m.shelfAnchor = url
        }
        let urls = targets.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !urls.isEmpty else { return }
        dragged = urls
        let p = convert(down.locationInWindow, from: nil)
        let items: [NSDraggingItem] = urls.enumerated().map { i, u in
            let item = NSDraggingItem(pasteboardWriter: u as NSURL)
            let icon = NSWorkspace.shared.icon(forFile: u.path)
            icon.size = NSSize(width: 56, height: 56)
            let shift = CGFloat(min(i, 4)) * 5
            item.setDraggingFrame(NSRect(x: p.x - 28 + shift, y: p.y - 28 - shift, width: 56, height: 56), contents: icon)
            return item
        }
        model?.draggingOut = true
        let session = beginDraggingSession(with: items, event: down, source: self)
        session.draggingFormation = .pile
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        if context == .withinApplication { return [] }
        // Mặc định sao chép; giữ ⌘ thì cho phép chuyển (Finder sẽ dời file đi).
        return NSEvent.modifierFlags.contains(.command) ? [.move, .generic] : .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        model?.draggingOut = false
        let moved = operation.contains(.move) || operation.contains(.generic)
        // Chỉ coi là đã chuyển khi file gốc thật sự không còn ở chỗ cũ.
        let files = dragged
        dragged = []
        guard moved else { return }
        let removeGone: () -> Void = { [weak self] in
            let gone = files.filter { !FileManager.default.fileExists(atPath: $0.path) }
            guard !gone.isEmpty, let m = self?.model else { return }
            m.removeFromShelf(gone)
            Diag.log("Đã chuyển \(gone.count) file ra khỏi kệ")
        }
        removeGone()
        // Chuyển sang ổ đĩa khác thì Finder chép xong mới xoá file gốc: kiểm lại sau 2 giây.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { MainActor.assumeIsolated { removeGone() } }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let m = model else { return nil }
        if !m.shelfSelection.contains(url) {
            m.shelfSelection = [url]
            m.shelfAnchor = url
        }
        let us = targets
        let n = us.count
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem(n > 1 ? L("Mở \(n) file", "Open \(n) files") : L("Mở", "Open")) { for u in us { NSWorkspace.shared.open(u) } })
        menu.addItem(ClosureMenuItem(n > 1 ? L("Gửi AirDrop \(n) file", "AirDrop \(n) files") : L("Gửi AirDrop", "AirDrop")) { Actions.airDrop(us) })
        menu.addItem(ClosureMenuItem(n > 1 ? L("Sao chép \(n) file", "Copy \(n) files") : L("Sao chép", "Copy")) { Actions.copyFiles(us) })
        menu.addItem(ClosureMenuItem(n > 1 ? L("Cắt \(n) file để di chuyển (⌘X)", "Cut \(n) files to move (⌘X)") : L("Cắt để di chuyển (⌘X)", "Cut to move (⌘X)")) { [weak m] in
            if let m { FileCutMove.shared.cutFromShelf(us, model: m) }
        })
        menu.addItem(ClosureMenuItem(L("Hiện trong Finder", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting(us) })
        if n == 1, let u = us.first, FileManager.default.fileExists(atPath: u.path) {
            menu.addItem(ClosureMenuItem(L("Đổi tên file…", "Rename file…")) { [weak m] in if let m { ShelfRename.run(u, m: m) } })
        }
        let tools = NSMenuItem(title: L("Xử lý", "Process"), action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for op in ShelfTools.ops(for: us) {
            sub.addItem(ClosureMenuItem(op.title) { [weak m] in if let m { ShelfTools.run(op, on: us, m: m) } })
        }
        tools.submenu = sub
        tools.isEnabled = !m.shelfBusy
        menu.addItem(tools)
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(L("Chọn tất cả", "Select all")) { [weak m] in m?.shelfSelection = Set(m?.visibleShelf ?? []) })
        menu.addItem(ClosureMenuItem(n > 1 ? L("Bỏ \(n) file khỏi kệ", "Remove \(n) files from Shelf") : L("Bỏ khỏi kệ", "Remove from Shelf")) { [weak m] in m?.removeFromShelf(us) })
        return menu
    }
}

final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void
    init(_ title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func run() { handler() }
}

/// Ảnh xem trước của file (ảnh, video, PDF…) qua QuickLook; chưa có thì dùng icon file.
struct FileThumb: View {
    let url: URL
    @State private var thumb: NSImage?

    var body: some View {
        Group {
            if let thumb {
                Image(nsImage: thumb)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
            } else {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            }
        }
        .task(id: url) {
            let scale = NSScreen.main?.backingScaleFactor ?? 2
            let req = QLThumbnailGenerator.Request(
                fileAt: url, size: CGSize(width: 64, height: 50), scale: scale, representationTypes: .thumbnail
            )
            if let rep = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: req) {
                thumb = rep.nsImage
            }
        }
    }
}

// MARK: - Hành động chung

enum Actions {
    @MainActor
    static func airDrop(_ urls: [URL]) {
        let items = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !items.isEmpty, let svc = NSSharingService(named: .sendViaAirDrop) else { return }
        svc.perform(withItems: items)
    }

    @MainActor
    static func copyFiles(_ urls: [URL]) {
        let items = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !items.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(items as [NSURL])
        ClipboardWatcher.shared?.ignore(pb.changeCount)
    }
}

// MARK: - Âm thanh: tai nghe và ghi âm

enum CA {
    static func addr(_ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    /// Các tiến trình (không phải Super Notch) đang dùng micro. Cần macOS 14+.
    /// Các thiết bị có đường thu (micro trong máy, AirPods, micro rời…).
    static func inputDevices() -> [AudioObjectID] {
        var a = addr(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        let sys = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(sys, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(sys, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.filter { id in
            var s = addr(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput)
            var n: UInt32 = 0
            return AudioObjectGetPropertyDataSize(id, &s, 0, nil, &n) == noErr && n > 0
        }
    }

    static func isRunningSomewhere(_ id: AudioObjectID) -> Bool {
        var a = addr(kAudioDevicePropertyDeviceIsRunningSomewhere)
        var v: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr && v != 0
    }

    static func micUsers() -> [pid_t] {
        var a = addr(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        let sys = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(sys, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(sys, &a, 0, nil, &size, &ids) == noErr else { return [] }
        let me = getpid()
        var result: [pid_t] = []
        for id in ids {
            var ra = addr(kAudioProcessPropertyIsRunningInput)
            var running: UInt32 = 0
            var rs = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(id, &ra, 0, nil, &rs, &running) == noErr, running != 0 else { continue }
            var pa = addr(kAudioProcessPropertyPID)
            var pid: pid_t = 0
            var ps = UInt32(MemoryLayout<pid_t>.size)
            if AudioObjectGetPropertyData(id, &pa, 0, nil, &ps, &pid) == noErr, pid != me {
                result.append(pid)
            }
        }
        return result
    }
}

@MainActor
final class RecordingWatcher {
    static var shared: RecordingWatcher?
    private let m: NotchModel
    private var timer: Timer?
    private var engine: AVAudioEngine?
    private var meterRetryAfter: Date?
    private var lastPush = Date.distantPast
    private var requesting = false

    /// macOS báo khi có micro bắt đầu / thôi được dùng. Micro rảnh thì không liệt kê tiến trình âm thanh nào,
    /// chỉ xem lại trạng thái thiết bị thu mỗi 30 giây (phòng khi không nhận được báo).
    private var micActive = false
    private var inputs: [AudioObjectID] = []
    private var interval: TimeInterval = 0
    private lazy var runningListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        MainActor.assumeIsolated { self?.inputsChanged() }
    }
    private lazy var devicesListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        MainActor.assumeIsolated { self?.watchInputs() }
    }

    /// Đang nghe CoreAudio (thiết bị thu / micro chạy). Tắt "Chấm ghi âm" thì false.
    private(set) var isListening = false
    /// Có hẹn giờ xem lại micro. Tắt "Chấm ghi âm" thì false.
    var isTicking: Bool { timer != nil }

    init(model: NotchModel) {
        m = model
        refresh()
    }

    /// Theo tuỳ chọn "Chấm ghi âm" (`showRecording`): bật thì nghe CoreAudio + hẹn giờ, tắt thì gỡ hết.
    /// Gọi lại nhiều lần vẫn an toàn (FeatureLifecycle gọi mỗi khi UserDefaults đổi).
    func refresh() {
        if Prefs.showRecording { start() } else { stop() }
    }

    private func start() {
        guard !isListening else { return }
        isListening = true
        var a = CA.addr(kAudioHardwarePropertyDevices)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, DispatchQueue.main, devicesListener)
        watchInputs()
    }

    /// Tắt "Chấm ghi âm": huỷ hẹn giờ, gỡ mọi listener CoreAudio, tắt đo micro, bỏ phiên đang hiện.
    private func stop() {
        timer?.invalidate()
        timer = nil
        interval = 0
        stopMeter()
        session = nil
        micActive = false
        if m.recording != nil { m.recording = nil }
        guard isListening else { return }
        isListening = false
        var a = CA.addr(kAudioHardwarePropertyDevices)
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, DispatchQueue.main, devicesListener)
        var r = CA.addr(kAudioDevicePropertyDeviceIsRunningSomewhere)
        for d in inputs { AudioObjectRemovePropertyListenerBlock(d, &r, DispatchQueue.main, runningListener) }
        inputs = []
    }

    private func watchInputs() {
        // Báo muộn của CoreAudio sau khi đã gỡ listener: không gắn lại.
        guard isListening else { return }
        var a = CA.addr(kAudioDevicePropertyDeviceIsRunningSomewhere)
        for d in inputs { AudioObjectRemovePropertyListenerBlock(d, &a, DispatchQueue.main, runningListener) }
        inputs = CA.inputDevices()
        for d in inputs { AudioObjectAddPropertyListenerBlock(d, &a, DispatchQueue.main, runningListener) }
        inputsChanged()
    }

    private func inputsChanged() {
        // tick() tự đọc lại trạng thái micro; ở đây chỉ cần đánh thức nó ngay khi có thay đổi.
        tick()
    }

    private func tick() {
        // Tắt "Chấm ghi âm" thì dừng hẳn (không còn nhịp 5 giây); bật lại thì `refresh()` nghe lại từ đầu.
        guard Prefs.showRecording else {
            stop()
            return
        }
        guard isListening else { return }
        // Hỏi trạng thái chạy của vài thiết bị thu rất rẻ, còn liệt kê mọi tiến trình âm thanh thì tốn. Đọc lại ở mỗi
        // nhịp để không phụ thuộc hoàn toàn vào thông báo; micro không chạy ở đâu thì chắc chắn không app nào đang ghi.
        micActive = inputs.contains { CA.isRunningSomewhere($0) }
        let recording = session.map { !$0.paused } ?? false
        // recording mà micro đã tắt: hỏi thêm một lần để ghi nhận app vừa nhả micro.
        let query = micActive || recording
        check(query: query)
        // Micro rảnh và không có phiên (hoặc phiên đã tạm dừng quá lâu, không còn hiện trên tai thỏ): thông báo của
        // CoreAudio lo việc đánh thức, nhịp 30 giây chỉ để phòng hờ. Nhịp 1 giây chỉ khi đang ghi hoặc vừa tạm dừng.
        let now = Date()
        let fresh = session.map { !$0.paused || now.timeIntervalSince($0.pausedAt ?? now) < pausedVisible } ?? false
        let next: TimeInterval = micActive ? 0.5 : (fresh ? 1 : 30)
        guard next != interval || timer == nil else { return }
        interval = next
        timer?.invalidate()
        let t = Timer(timeInterval: next, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        t.tolerance = next * 0.2
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Phiên ghi âm giữ lại tối đa 15 phút sau khi tạm dừng để ghi tiếp thì cộng dồn thời gian.
    private var session: RecordingInfo?
    private let pausedVisible: TimeInterval = 8
    private let sessionKeep: TimeInterval = 15 * 60

    private func check(query: Bool) {
        let now = Date()
        let apps = (query ? CA.micUsers() : [])
            .compactMap { NSRunningApplication(processIdentifier: $0) }
            .filter { $0.activationPolicy == .regular }
        if let app = apps.first {
            if var s = session, s.bundleID == app.bundleIdentifier, s.pid == app.processIdentifier {
                if s.paused {
                    s.segmentStart = now
                    s.pausedAt = nil
                    session = s
                    Diag.log("Ghi tiếp, đã có \(Int(s.accumulated)) giây")
                }
            } else {
                session = RecordingInfo(
                    appName: app.localizedName ?? L("Ứng dụng", "App"),
                    bundleID: app.bundleIdentifier,
                    pid: app.processIdentifier,
                    segmentStart: now
                )
                Diag.log("Micro đang được dùng bởi \(app.localizedName ?? "?") (\(app.bundleIdentifier ?? "?"))")
            }
            // Đổi micro giữa chừng (vd vừa kết nối AirPods) thì engine tự dừng: tắt hẳn để mở lại.
            if let e = engine, !e.isRunning { stopMeter() }
            // Tắt "App đang ghi âm" trong Cài đặt thì Super Notch không mở micro.
            if Prefs.showRecording { startMeter() } else { stopMeter() }
        } else if var s = session {
            if !s.paused {
                s.accumulated += now.timeIntervalSince(s.segmentStart ?? now)
                s.segmentStart = nil
                s.pausedAt = now
                session = s
                stopMeter()
                Diag.log("Micro được nhả (tạm dừng hoặc xong), đã ghi \(Int(s.accumulated)) giây")
            }
            let pausedFor = now.timeIntervalSince(s.pausedAt ?? now)
            let appGone = NSRunningApplication(processIdentifier: s.pid)?.isTerminated ?? true
            if appGone || pausedFor > sessionKeep {
                session = nil
            }
        }
        // Chỉ hiện trên tai thỏ khi đang ghi, hoặc vừa tạm dừng trong vài giây.
        var visible: RecordingInfo?
        if Prefs.showRecording, let s = session, !s.paused || now.timeIntervalSince(s.pausedAt ?? now) < pausedVisible {
            visible = s
        }
        if m.recording != visible { m.recording = visible }
    }

    func refreshMicPermission() {
        meterRetryAfter = nil
        if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
            m.micDenied = false
            if Prefs.showRecording, let s = session, !s.paused {
                startMeter()
            }
        }
    }

    private func startMeter() {
        guard engine == nil, !requesting else { return }
        // Mở micro lỗi thì đợi 30 giây mới thử lại, khỏi tạo engine mỗi 0,5 giây và tràn nhật ký.
        if let t = meterRetryAfter, Date() < t { return }
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        switch status {
        case .authorized:
            m.micDenied = false
        case .notDetermined:
            requesting = true
            Diag.log("Xin quyền micro…")
            AVCaptureDevice.requestAccess(for: .audio) { ok in
                Task { @MainActor in
                    self.requesting = false
                    Diag.log(ok ? "Đã được cấp quyền micro" : "Bị từ chối quyền micro")
                    self.m.micDenied = !ok
                    if ok, let s = self.session, !s.paused { self.startMeter() }
                }
            }
            return
        default:
            if !m.micDenied { Diag.log("Không có quyền micro (trạng thái \(status.rawValue))") }
            m.micDenied = true
            return
        }
        let e = AVAudioEngine()
        let input = e.inputNode
        let fmt = input.outputFormat(forBus: 0)
        Diag.log("Định dạng micro: \(fmt.channelCount) kênh, \(Int(fmt.sampleRate)) Hz")
        guard fmt.channelCount > 0, fmt.sampleRate > 0 else {
            Diag.log("Micro không có kênh nào, bỏ qua")
            meterRetryAfter = Date().addingTimeInterval(30)
            return
        }
        input.installTap(onBus: 0, bufferSize: 4096, format: fmt, block: RecordingWatcher.makeTap(self))
        do {
            try e.start()
            engine = e
            Diag.log("Bắt đầu đo sóng âm")
        } catch {
            input.removeTap(onBus: 0)
            meterRetryAfter = Date().addingTimeInterval(30)
            Diag.log("Không mở được micro: \(error.localizedDescription)")
        }
    }

    /// Tạo block chạy trên luồng âm thanh (không gắn với luồng chính).
    nonisolated static func makeTap(_ owner: RecordingWatcher) -> AVAudioNodeTapBlock {
        // Lọc ngay trên luồng âm thanh: tối đa ~15 lần/giây mới nhảy sang luồng chính.
        final class Gate: @unchecked Sendable { var last: UInt64 = 0 }
        let gate = Gate()
        return { [weak owner] buf, _ in
            let now = DispatchTime.now().uptimeNanoseconds
            guard now &- gate.last > 66_000_000 else { return }
            gate.last = now
            guard let ch = buf.floatChannelData else { return }
            let n = Int(buf.frameLength)
            guard n > 0 else { return }
            var sum: Float = 0
            let c = ch[0]
            for i in 0..<n {
                let v = c[i]
                sum += v * v
            }
            let rms = sqrt(sum / Float(n))
            let db = 20 * log10(max(rms, 0.000_001))
            // -60 dB (im lặng) → 0, -12 dB (nói to) → 1
            let level = CGFloat(min(max((db + 60) / 48, 0.04), 1))
            DispatchQueue.main.async { MainActor.assumeIsolated { owner?.push(level) } }
        }
    }

    private func push(_ v: CGFloat) {
        let now = Date()
        guard now.timeIntervalSince(lastPush) > 0.05 else { return }
        lastPush = now
        // Sóng âm chỉ hiện khi tai thỏ thu gọn: đang bung thì khỏi cập nhật.
        guard !m.expanded else { return }
        LevelMeter.shared.push(v)
    }

    private func stopMeter() {
        guard engine != nil else { return }
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        LevelMeter.shared.reset()
    }
}

/// Nhật ký chẩn đoán 80 dòng gần nhất (chỉ trong bộ nhớ). Menu → Sao chép nhật ký.
@MainActor
enum Diag {
    static var lines: [String] = []
    private static let time: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()
    static func log(_ s: String) {
        lines.append("\(time.string(from: Date()))  \(s)")
        if lines.count > 80 { lines.removeFirst(lines.count - 80) }
    }
}

// MARK: - Nhạc / video đang phát

/// Chạy trình đọc "Đang phát" (perl + libsupermedia.dylib) và nhận thông tin qua từng dòng JSON.
@MainActor
final class MediaWatcher {
    static var shared: MediaWatcher?
    private let m: NotchModel
    private var proc: Process?
    private var input: FileHandle?
    private var outPipe: Pipe?
    private var errPipe: Pipe?
    private var buffer = Data()
    private var restarts = 0
    private var startedAt: Date?
    private var restartWork: DispatchWorkItem?
    private(set) var statusText: String?
    /// Đang bật (đã `start()`, chưa `stop()`). Khối Nhạc tắt thì false: không có tiến trình perl, không tự chạy lại.
    private(set) var isRunning = false
    private var screenSub: AnyCancellable?

    init(model: NotchModel) {
        m = model
        // Khối Nhạc đang tắt lúc mở app thì không chạy trình đọc, dù chỉ một chút.
        if FeatureCenter.shared.isEnabled(.media) { start() }
        // Tắt màn hình / khoá máy thì dừng trình đọc cho khỏi thức dậy vô ích; mở lại thì chạy lại nếu khối Nhạc bật.
        screenSub = ScreenActivity.shared.$isAwake.removeDuplicates().dropFirst().sink { [weak self] awake in
            MainActor.assumeIsolated {
                guard let self else { return }
                if !awake { self.stop() } else if FeatureCenter.shared.isEnabled(.media) { self.start() }
            }
        }
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        restarts = 0
        statusText = nil
        launch()
    }

    private func launch() {
        guard isRunning, proc == nil, let res = Bundle.main.resourceURL else { return }
        let script = res.appendingPathComponent("supermedia.pl")
        let lib = res.appendingPathComponent("libsupermedia.dylib")
        guard FileManager.default.fileExists(atPath: script.path), FileManager.default.fileExists(atPath: lib.path) else {
            statusText = L("Thiếu trình đọc nhạc trong app", "The music reader is missing from the app")
            Diag.log("Thiếu supermedia.pl hoặc libsupermedia.dylib")
            return
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = [script.path, lib.path]
        let out = Pipe(), inp = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardInput = inp
        p.standardError = err
        // Hết dữ liệu (trình đọc đã thoát) thì gỡ handler, nếu không handler chạy liên tục tốn CPU.
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard !d.isEmpty else { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.receive(d) } }
        }
        err.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            guard !d.isEmpty else { h.readabilityHandler = nil; return }
            guard let t = String(data: d, encoding: .utf8) else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated {
                Diag.log("Trình đọc nhạc báo lỗi: \(t.trimmingCharacters(in: .whitespacesAndNewlines))")
            } }
        }
        p.terminationHandler = { [weak self] pr in
            let code = pr.terminationStatus
            let pid = pr.processIdentifier
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.died(code, pid: pid) } }
        }
        do {
            try p.run()
            proc = p
            outPipe = out
            errPipe = err
            input = inp.fileHandleForWriting
            startedAt = Date()
            Diag.log("Đã chạy trình đọc nhạc")
        } catch {
            out.fileHandleForReading.readabilityHandler = nil
            err.fileHandleForReading.readabilityHandler = nil
            try? out.fileHandleForReading.close()
            try? err.fileHandleForReading.close()
            try? inp.fileHandleForWriting.close()
            statusText = L("Không chạy được trình đọc nhạc", "Couldn\'t start the music reader")
            Diag.log("Không chạy được perl: \(error.localizedDescription)")
        }
    }

    private func cleanupPipes() {
        outPipe?.fileHandleForReading.readabilityHandler = nil
        errPipe?.fileHandleForReading.readabilityHandler = nil
        try? outPipe?.fileHandleForReading.close()
        try? errPipe?.fileHandleForReading.close()
        try? input?.close()
        outPipe = nil
        errPipe = nil
        input = nil
    }

    func send(_ cmd: String) {
        guard let input, let data = (cmd + "\n").data(using: .utf8) else { return }
        try? input.write(contentsOf: data)
    }

    func stop() {
        isRunning = false
        restartWork?.cancel()
        restartWork = nil
        proc?.terminationHandler = nil
        proc?.terminate()
        proc = nil
        cleanupPipes()
        buffer.removeAll()
        startedAt = nil
    }

    private func died(_ code: Int32, pid: Int32) {
        // Báo muộn của tiến trình cũ (đã tắt rồi bật lại khối Nhạc): không đụng vào tiến trình mới.
        guard proc?.processIdentifier == pid else { return }
        proc = nil
        cleanupPipes()
        // Chạy ổn hơn 2 phút rồi mới dừng thì coi như lần dừng mới, không cộng dồn vào số lần lỗi.
        if let t = startedAt, Date().timeIntervalSince(t) > 120 { restarts = 0 }
        startedAt = nil
        Diag.log("Trình đọc nhạc dừng (mã \(code))")
        guard isRunning else { return }
        guard restarts < 5 else {
            statusText = L("Trình đọc nhạc dừng nhiều lần, có thể macOS đã chặn cách này", "The music reader stopped several times; macOS may have blocked this method")
            return
        }
        restarts += 1
        // Khối Nhạc tắt trong 3 giây chờ thì `stop()` huỷ lượt chạy lại này.
        let w = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.launch() }
        }
        restartWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: w)
    }

    private func receive(_ d: Data) {
        // Dữ liệu còn đang trên đường về sau khi đã tắt thì bỏ.
        guard isRunning else { return }
        buffer.append(d)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = buffer.subdata(in: buffer.startIndex..<nl)
            buffer.removeSubrange(buffer.startIndex...nl)
            if !line.isEmpty { parse(line) }
        }
        if buffer.count > 8_000_000 { buffer.removeAll() }
    }

    private func parse(_ line: Data) {
        guard let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
        if let e = o["error"] as? String {
            statusText = e
            Diag.log("Trình đọc nhạc: \(e)")
            return
        }
        if o["ready"] != nil { return }
        if let cmd = o["command"] as? String {
            Diag.log("Lệnh \(cmd): \((o["ok"] as? Bool) == true ? "ok" : "không được")")
            return
        }
        let title = o["title"] as? String ?? ""
        guard !title.isEmpty else {
            MediaHub.shared?.setSystem(nil, artwork: nil, artworkChanged: true)
            return
        }
        let num: (String) -> Double = { (o[$0] as? NSNumber)?.doubleValue ?? 0 }
        let np = NowPlaying(
            title: title,
            artist: o["artist"] as? String ?? "",
            album: o["album"] as? String ?? "",
            duration: num("duration"),
            elapsed: num("elapsed"),
            timestamp: Date(timeIntervalSince1970: num("timestamp")),
            rate: num("rate"),
            playing: (o["playing"] as? Bool) ?? (num("rate") > 0),
            pid: Int32(num("pid"))
        )
        var art: NSImage?
        if let b64 = o["artwork"] as? String, let data = Data(base64Encoded: b64) { art = NSImage(data: data) }
        MediaHub.shared?.setSystem(np, artwork: art, artworkChanged: art != nil)
    }
}

// MARK: - Gộp nguồn nhạc

/// macOS chỉ chọn một app "Đang phát". Khi app đó đang dừng mà Apple Music / Spotify vẫn chạy,
/// Super Notch hiện và điều khiển Music / Spotify (hỏi trực tiếp qua AppleScript).
@MainActor
final class MediaHub {
    static var shared: MediaHub?
    private let m: NotchModel
    private var system: NowPlaying?
    private var systemArt: NSImage?
    private var app: NowPlaying?
    private var appArt: NSImage?
    private(set) var appBundle: String?
    private var usingApp = false
    /// Khối Nhạc tắt thì false: bỏ mọi dữ liệu còn về muộn từ trình đọc / Music / Spotify.
    private(set) var isActive: Bool

    init(model: NotchModel) {
        m = model
        isActive = FeatureCenter.shared.isEnabled(.media)
    }

    /// Bật / tắt theo khối Nhạc. Tắt thì xoá bài đang phát (tai thỏ thôi hiện nhạc, không tải lời bài hát).
    func setActive(_ on: Bool) {
        guard on != isActive else { return }
        isActive = on
        guard !on else { return }
        system = nil
        systemArt = nil
        app = nil
        appArt = nil
        appBundle = nil
        usingApp = false
        recompute()
    }

    func setSystem(_ np: NowPlaying?, artwork: NSImage?, artworkChanged: Bool) {
        guard isActive else { return }
        if let old = system, let np, old.title != np.title || old.artist != np.artist { systemArt = nil }
        if np == nil { systemArt = nil }
        if artworkChanged, let artwork { systemArt = artwork }
        let wasPlaying = systemIsPlaying
        system = np
        recompute()
        if wasPlaying != systemIsPlaying { AppMusicBridge.shared?.pollSoon() }
    }

    func setApp(_ np: NowPlaying?, bundle: String?, artwork: NSImage?) {
        guard isActive else { return }
        if let old = app, let np, old.title != np.title || old.artist != np.artist { appArt = nil }
        if np == nil { appArt = nil }
        if let artwork { appArt = artwork }
        app = np
        appBundle = np == nil ? nil : bundle
        recompute()
    }

    func setAppArtwork(_ img: NSImage) {
        guard isActive else { return }
        appArt = img
        recompute()
    }

    var systemIsPlaying: Bool { system?.playing == true }
    var systemPID: Int32? { system?.pid }
    var showingApp: Bool { usingApp }

    private func recompute() {
        let useApp: Bool
        if let a = app, a.playing, system?.playing != true { useApp = true }
        else if usingApp, let a = app, system?.playing != true, !a.title.isEmpty { useApp = true }
        else { useApp = false }
        usingApp = useApp
        let np = useApp ? app : system
        let art = useApp ? appArt : systemArt
        if m.nowPlaying != np && !Self.sameMoment(m.nowPlaying, np) { m.nowPlaying = np }
        if m.artwork !== art { m.artwork = art }
        MediaExtrasService.shared.onTrackChanged(np)
        if !m.showsMediaTab && m.tab == .media { m.tab = m.fallbackTab(enabled: FeatureCenter.shared.enabled) }
    }

    /// Cùng bài, cùng trạng thái, vị trí đang phát lệch dưới 1,5 giây: chỉ khác mốc thời gian (trình đọc hỏi lại
    /// mỗi 3 giây, app không gửi mốc thì lấy giờ hiện tại). Bỏ qua để cả tai thỏ khỏi vẽ lại mỗi 3 giây.
    private static func sameMoment(_ a: NowPlaying?, _ b: NowPlaying?) -> Bool {
        guard let a, let b, a.title == b.title, a.artist == b.artist, a.album == b.album, a.duration == b.duration,
              a.rate == b.rate, a.playing == b.playing, a.pid == b.pid else { return false }
        let now = Date()
        return abs(a.position(at: now) - b.position(at: now)) < 1.5
    }

    func command(_ cmd: String) {
        if usingApp, let b = appBundle {
            AppMusicBridge.shared?.command(cmd, bundle: b)
        } else {
            MediaWatcher.shared?.send(cmd)
        }
    }
}

/// Hỏi Apple Music và Spotify đang phát gì (chỉ khi app đó đang mở sẵn, không tự bật app).
@MainActor
final class AppMusicBridge {
    static var shared: AppMusicBridge?
    private var timer: Timer?
    private var busy = false
    private var denied: Set<String> = []
    private var lastKey: String?

    static let apps: [(bundle: String, name: String)] = [("com.apple.Music", "Music"), ("com.spotify.client", "Spotify")]

    private var soonWork: DispatchWorkItem?
    private var dncObservers: [NSObjectProtocol] = []
    private var wsObservers: [NSObjectProtocol] = []
    /// Đang bật (đã `start()`, chưa `stop()`). Khối Nhạc tắt thì false: không observer, không hẹn giờ, không osascript.
    private(set) var isRunning = false
    /// Tăng mỗi lần `stop()`: kết quả AppleScript của lượt hỏi cũ về muộn thì bỏ.
    private var generation = 0

    /// Music và Spotify tự báo (DistributedNotificationCenter) khi đổi bài, phát, dừng; mở / tắt app thì NSWorkspace báo.
    /// Có báo mới hỏi bằng AppleScript. Hỏi định kỳ chỉ để dự phòng: 5 giây khi đang hiện bài của app, 20 giây lúc rảnh
    /// (bản cũ chạy osascript mỗi 1,5 giây suốt lúc Music/Spotify mở mà đang dừng).
    init() {
        // Khối Nhạc đang tắt lúc mở app thì không gắn gì cả.
        if FeatureCenter.shared.isEnabled(.media) { start() }
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        let dnc = DistributedNotificationCenter.default()
        for name in ["com.apple.Music.playerInfo", "com.spotify.client.PlaybackStateChanged"] {
            dncObservers.append(dnc.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.pollSoon() }
            })
        }
        let ws = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            wsObservers.append(ws.addObserver(forName: n, object: nil, queue: .main) { [weak self] note in
                let bundle = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
                MainActor.assumeIsolated {
                    guard let bundle, Self.apps.contains(where: { $0.bundle == bundle }) else { return }
                    self?.pollSoon()
                }
            })
        }
        pollSoon()
    }

    /// Gỡ observer, huỷ hẹn giờ 5 giây / 20 giây và lượt hỏi đang chờ.
    func stop() {
        guard isRunning else { return }
        isRunning = false
        generation += 1
        let dnc = DistributedNotificationCenter.default()
        dncObservers.forEach { dnc.removeObserver($0) }
        dncObservers.removeAll()
        let ws = NSWorkspace.shared.notificationCenter
        wsObservers.forEach { ws.removeObserver($0) }
        wsObservers.removeAll()
        soonWork?.cancel()
        soonWork = nil
        timer?.invalidate()
        timer = nil
        busy = false
        lastKey = nil
    }

    func clearDenied() {
        MediaExtrasService.shared.clearDenied()
        guard !denied.isEmpty else { return }
        denied.removeAll()
        pollSoon()
    }

    func pollSoon() {
        guard isRunning else { return }
        soonWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.poll() }
        }
        soonWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
    }

    private func scheduleFallback() {
        timer?.invalidate()
        let next: TimeInterval = MediaHub.shared?.showingApp == true ? 5 : 20
        let t = Timer(timeInterval: next, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        t.tolerance = next * 0.2
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func running(_ bundle: String) -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first
    }

    private func poll() {
        guard isRunning else { return }
        scheduleFallback()
        guard !busy, let hub = MediaHub.shared else { return }
        // Chỉ cần hỏi khi app macOS chọn đang dừng, hoặc đang hiện Music/Spotify.
        guard !hub.systemIsPlaying || hub.showingApp else {
            if hub.showingApp == false { hub.setApp(nil, bundle: nil, artwork: nil) }
            return
        }
        let candidates = Self.apps.filter { running($0.bundle) != nil && !denied.contains($0.bundle) }
        // Nếu chính Music/Spotify là app macOS đang chọn thì không cần hỏi thêm.
        let filtered = candidates.filter { running($0.bundle)?.processIdentifier != hub.systemPID }
        guard !filtered.isEmpty else {
            hub.setApp(nil, bundle: nil, artwork: nil)
            return
        }
        busy = true
        query(filtered, index: 0, best: nil)
    }

    private func query(_ list: [(bundle: String, name: String)], index: Int, best: (NowPlaying, String)?) {
        guard isRunning else { return }
        guard index < list.count else {
            busy = false
            finish(best)
            return
        }
        let item = list[index]
        let isSpotify = item.bundle == "com.spotify.client"
        let script = [
            "tell application \"\(item.name)\"",
            "if player state is playing then",
            "set st to \"playing\"",
            "else if player state is paused then",
            "set st to \"paused\"",
            "else",
            "return \"stopped\"",
            "end if",
            "set t to current track",
            "return st & tab & (name of t) & tab & (artist of t) & tab & (album of t) & tab & (duration of t) & tab & player position",
            "end tell",
        ]
        let gen = generation
        Self.osa(script) { [weak self] out, err in
            Task { @MainActor in
                guard let self, self.generation == gen else { return }
                if let err, err.contains("-1743") {
                    self.denied.insert(item.bundle)
                    Diag.log("Chưa có quyền điều khiển \(item.name) (Cài đặt → Quyền riêng tư & Bảo mật → Tự động hoá)")
                }
                var best = best
                if let out {
                    let f = out.components(separatedBy: "\t")
                    if f.count >= 6, f[0] == "playing" || f[0] == "paused" {
                        let numv: (String) -> Double = { Double($0.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0 }
                        var dur = numv(f[4])
                        if isSpotify { dur /= 1000 }
                        let np = NowPlaying(
                            title: f[1], artist: f[2], album: f[3], duration: dur, elapsed: numv(f[5]),
                            timestamp: Date(), rate: f[0] == "playing" ? 1 : 0, playing: f[0] == "playing",
                            pid: self.running(item.bundle)?.processIdentifier ?? 0
                        )
                        if best == nil || (np.playing && best?.0.playing != true) { best = (np, item.bundle) }
                    }
                }
                self.query(list, index: index + 1, best: best)
            }
        }
    }

    private func finish(_ best: (NowPlaying, String)?) {
        guard let hub = MediaHub.shared else { return }
        guard let (np, bundle) = best else {
            hub.setApp(nil, bundle: nil, artwork: nil)
            return
        }
        let key = "\(bundle)|\(np.title)|\(np.artist)"
        hub.setApp(np, bundle: bundle, artwork: nil)
        if key != lastKey {
            lastKey = key
            fetchArtwork(bundle: bundle, key: key)
        }
    }

    /// Ảnh bìa: Music trả dữ liệu ảnh, Spotify trả đường link ảnh trên máy chủ của Spotify.
    private func fetchArtwork(bundle: String, key: String) {
        let apply: @Sendable (NSImage?) -> Void = { img in
            guard let img else { return }
            Task { @MainActor in
                if self.lastKey == key { MediaHub.shared?.setAppArtwork(img) }
            }
        }
        if bundle == "com.apple.Music" {
            Self.osa(["tell application \"Music\" to get data of artwork 1 of current track"]) { out, _ in
                apply(out.flatMap { Self.imageFromAppleScriptData($0) })
            }
        } else if bundle == "com.spotify.client" {
            Self.osa(["tell application \"Spotify\" to get artwork url of current track"]) { out, _ in
                // Chỉ tải ảnh bìa từ máy chủ ảnh của Spotify (đúng như README ghi).
                guard let out, let url = URL(string: out), url.scheme == "https",
                      let host = url.host?.lowercased(),
                      host == "scdn.co" || host.hasSuffix(".scdn.co") || host.hasSuffix(".spotifycdn.com") else { return }
                URLSession.shared.dataTask(with: url) { data, _, _ in
                    apply(data.flatMap { NSImage(data: $0) })
                }.resume()
            }
        }
    }

    nonisolated static func imageFromAppleScriptData(_ s: String) -> NSImage? {
        // osascript in ra dạng «data XXXXhexhex…»
        guard let start = s.range(of: "«data "), let end = s.range(of: "»", options: .backwards) else { return nil }
        let body = s[start.upperBound..<end.lowerBound]
        guard body.count > 8 else { return nil }
        func nibble(_ b: UInt8) -> UInt8? {
            switch b {
            case 48...57: return b - 48
            case 97...102: return b - 87
            case 65...70: return b - 55
            default: return nil
            }
        }
        let hex = body.dropFirst(4).utf8
        var data = Data(capacity: hex.count / 2)
        var it = hex.makeIterator()
        while let a = it.next(), let b = it.next() {
            guard let hi = nibble(a), let lo = nibble(b) else { return nil }
            data.append((hi << 4) | lo)
        }
        return NSImage(data: data)
    }

    func command(_ cmd: String, bundle: String) {
        guard let app = Self.apps.first(where: { $0.bundle == bundle }) else { return }
        let action: String
        switch cmd {
        case "toggle": action = "playpause"
        case "next": action = "next track"
        case "prev": action = "previous track"
        case "play": action = "play"
        case "pause": action = "pause"
        default:
            if cmd.hasPrefix("seek "), let v = Double(cmd.dropFirst(5)) {
                action = "set player position to \(String(format: "%.1f", v))"
            } else { return }
        }
        Self.osa(["tell application \"\(app.name)\" to \(action)"]) { _, _ in
            Task { @MainActor in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    MainActor.assumeIsolated { self.poll() }
                }
            }
        }
    }

    nonisolated static func osa(_ lines: [String], completion: @escaping @Sendable (String?, String?) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = lines.flatMap { ["-e", $0] }
            let out = Pipe(), err = Pipe()
            p.standardOutput = out
            p.standardError = err
            do { try p.run() } catch {
                completion(nil, error.localizedDescription)
                return
            }
            // Đọc hết trước khi chờ thoát, tránh kẹt khi kết quả lớn (ảnh bìa).
            let od = out.fileHandleForReading.readDataToEndOfFile()
            let ed = err.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let o = String(data: od, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let e = String(data: ed, encoding: .utf8)
            completion(o?.isEmpty == true ? nil : o, e?.isEmpty == true ? nil : e)
        }
    }
}

// MARK: - Cửa sổ tai thỏ

final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@MainActor
final class NotchController {
    nonisolated static let expandedWidth: CGFloat = 700
    nonisolated static let expandedHeight: CGFloat = 246
    let model: NotchModel
    let panel: NotchPanel
    private var geo = NotchGeometry.current()
    private var collapseWork: DispatchWorkItem?
    private var dragCountAtDown = NSPasteboard(name: .drag).changeCount
    private var monitors: [Any] = []
    private var menuObservers: [NSObjectProtocol] = []
    private var activeMenuCount = 0
    private var menuCloseGraceUntil: Date = .distantPast
    private var panelSize = CGSize(width: 760, height: 340)
    private var expectedPanelFrame: CGRect = .zero
    private var pinningFrame = false
    private var idleHideWork: DispatchWorkItem?
    private var visibilityCancellables: Set<AnyCancellable> = []
    private var skyLightSpace: SkyLightNotchSpace?
    /// Mở bằng phím tắt: không tự thu khi chuột chưa từng vào tai thỏ.
    private var keyboardOpen = false
    private var mouseVisited = false
    /// Màn hình tai thỏ đang nằm (nil = màn hình mặc định). Đổi khi chuột sang màn hình khác.
    private var activeFrame: CGRect?
    var geometry: NotchGeometry { geo }

    init(model: NotchModel) {
        self.model = model
        skyLightSpace = SkyLightNotchSpace()
        panel = NotchPanel(
            contentRect: CGRect(origin: .zero, size: panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = skyLightSpace != nil
            ? [.stationary, .ignoresCycle]
            : [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.ignoresMouseEvents = true
        panel.acceptsMouseMovedEvents = true
        panel.sharingType = Prefs.notchCaptureVisibility.shouldHideFromCapture(expanded: false, hasActiveContent: false) ? .none : .readOnly
        let host = NSHostingView(rootView: IslandView(m: model))
        host.sizingOptions = []
        host.safeAreaRegions = []
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = host
        layout()
        fullscreen = FullscreenWatcher(model: model) { [weak self] in self?.geo }
        fullscreen?.checkSoon()
        skyLightSpace?.pin(panel)
        syncPanelVisibility(immediateHide: true)

        observeVisibilityChanges()

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.layout() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.collapse(restoreFocus: false)
                self.pinPanelFrame()
                self.skyLightSpace?.ensureShown()
                self.skyLightSpace?.pin(self.panel)
                self.syncPanelVisibility(immediateHide: true)
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pinPanelFrame()
                self.skyLightSpace?.ensureShown()
                self.skyLightSpace?.pin(self.panel)
                self.syncPanelVisibility(immediateHide: true)
            }
        }
        NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: panel, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleCollapse(force: false) }
        }
        NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification, object: panel, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.pinPanelFrame() }
        }
        NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification, object: panel, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.pinPanelFrame() }
        }

        let beginObs = NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil
        ) { [weak self] _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated { self?.handleMenuBegin() }
            } else {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.handleMenuBegin() }
                }
            }
        }
        let endObs = NotificationCenter.default.addObserver(
            forName: NSMenu.didEndTrackingNotification, object: nil, queue: nil
        ) { [weak self] _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated { self?.handleMenuEnd() }
            } else {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.handleMenuEnd() }
                }
            }
        }
        menuObservers = [beginObs, endObs]

        let moved: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: moved, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseMoved() }
        }) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: moved, handler: { [weak self] e in
            MainActor.assumeIsolated { self?.mouseMoved() }
            return e
        }) { monitors.append(l) }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseDown() }
        }) { monitors.append(g) }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseUp() }
        }) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp], handler: { [weak self] e in
            MainActor.assumeIsolated { self?.mouseUp() }
            return e
        }) { monitors.append(l) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.keyDown], handler: { [weak self] e in
            let handled = MainActor.assumeIsolated { self?.keyDown(e) ?? false }
            return handled ? nil : e
        }) { monitors.append(l) }
    }

    func layout() {
        let screens = NSScreen.screens
        let target = activeFrame.flatMap { f in screens.first { $0.frame == f } }
        if target == nil { activeFrame = nil }
        geo = target.map { NotchGeometry.of($0) } ?? NotchGeometry.current()
        model.hasNotch = geo.hasNotch
        model.physicalNotch = geo.physical
        model.topInset = geo.topInset
        model.idleSize = geo.idleWidth > 0 ? CGSize(width: geo.idleWidth, height: geo.idleHeight) : .zero
        model.idleTopRadius = geo.idleTopRadius
        model.idleBottomRadius = geo.idleBottomRadius
        model.expandedWidth = geo.expandedWidth
        model.notchWidth = geo.width
        model.notchHeight = geo.height
        model.clearCachedHeights()
        panelSize = CGSize(
            width: max(760, geo.expandedWidth + 80),
            height: max(380, geo.topInset + geo.height + 300 + 48)
        )
        let f = geo.screenFrame
        expectedPanelFrame = CGRect(
            x: f.midX - panelSize.width / 2,
            y: f.maxY - panelSize.height,
            width: panelSize.width,
            height: panelSize.height
        )
        pinningFrame = true
        panel.setFrame(expectedPanelFrame, display: true)
        pinningFrame = false
        fullscreen?.checkSoon()
        skyLightSpace?.ensureShown()
        skyLightSpace?.pin(panel)
        syncPanelVisibility(immediateHide: true)
    }

    private func pinPanelFrame() {
        guard !pinningFrame, expectedPanelFrame.width > 0 else { return }
        let cur = panel.frame
        if abs(cur.minX - expectedPanelFrame.minX) > 0.5
            || abs(cur.minY - expectedPanelFrame.minY) > 0.5
            || abs(cur.width - expectedPanelFrame.width) > 0.5
            || abs(cur.height - expectedPanelFrame.height) > 0.5 {
            pinningFrame = true
            panel.setFrame(expectedPanelFrame, display: false)
            pinningFrame = false
        }
    }

    /// Ẩn hẳn cửa sổ `NotchPanel` khỏi WindowServer khi rảnh dưới tai thỏ thật (hoặc khi ẩn lúc rảnh / toàn màn hình)
    /// để macOS không kéo một cửa sổ `.canJoinAllSpaces` màu đen trượt ngang theo Space khi vuốt chuyển màn hình.
    private var shouldHidePanelWhenIdle: Bool {
        if model.expanded || model.transient != nil || model.keyboardLockUntil != nil { return false }
        if compactShowing {
            return model.fullscreenHidden
        }
        return geo.physical || !Prefs.showIdlePill || model.fullscreenHidden
    }

    private func observeVisibilityChanges() {
        let scheduleSync: () -> Void = { [weak self] in
            self?.syncPanelVisibility(immediateHide: false)
        }
        model.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { _ in scheduleSync() }
            .store(in: &visibilityCancellables)
        CaptureEngine.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { _ in scheduleSync() }
            .store(in: &visibilityCancellables)
        ScrollingCaptureController.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { _ in scheduleSync() }
            .store(in: &visibilityCancellables)
        ScreenRecorderEngine.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { _ in scheduleSync() }
            .store(in: &visibilityCancellables)
        PomodoroEngine.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { _ in scheduleSync() }
            .store(in: &visibilityCancellables)
        EyeBreakEngine.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { _ in scheduleSync() }
            .store(in: &visibilityCancellables)
        CalendarReminderStore.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { _ in scheduleSync() }
            .store(in: &visibilityCancellables)
        // Bật / tắt khối: áp dụng ngay, không cần mở lại app. `$enabled` phát TRƯỚC khi gán nên dùng giá trị nhận được.
        FeatureCenter.shared.$enabled
            .dropFirst()
            .sink { [weak self] enabled in
                MainActor.assumeIsolated { self?.featuresChanged(enabled) }
            }
            .store(in: &visibilityCancellables)
    }

    /// Mục đang mở thuộc khối vừa tắt thì chuyển ngay sang mục dự phòng (không để thân trống), thông báo đang hiện
    /// của khối đó tắt đi, khoá bàn phím (thuộc Dọn dẹp) được mở. Dạng gọn và cửa sổ tai thỏ cập nhật ở nhịp sau,
    /// khi `FeatureCenter.enabled` đã mang giá trị mới.
    private func featuresChanged(_ enabled: Set<Feature>) {
        model.ensureVisibleTab(enabled: enabled)
        if let f = model.transient?.feature, !enabled.contains(f) { model.dismissTransient() }
        if !enabled.contains(.cleaner), model.keyboardLockUntil != nil { KeyboardLock.shared.unlock() }
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.transientChanged() }
        }
    }

    func ensurePanelVisible() {
        idleHideWork?.cancel()
        idleHideWork = nil
        guard !model.hidden else { return }
        pinPanelFrame()
        if panel.isVisible && panel.alphaValue >= 1 { return }
        skyLightSpace?.ensureShown()
        skyLightSpace?.pin(panel)
        if panel.alphaValue < 1 { panel.alphaValue = 1 }
        if !panel.isVisible {
            panel.orderFrontRegardless()
            skyLightSpace?.pin(panel)
        }
    }

    private func handleMenuBegin() {
        activeMenuCount += 1
        collapseWork?.cancel()
        collapseWork = nil
    }

    private func handleMenuEnd() {
        activeMenuCount = max(0, activeMenuCount - 1)
        menuCloseGraceUntil = Date().addingTimeInterval(0.25)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.model.expanded, !self.isMenuTracking else { return }
                if !self.expandedRect.contains(NSEvent.mouseLocation) {
                    if !self.keyboardOpen || self.mouseVisited {
                        self.scheduleCollapse(force: false)
                    }
                }
            }
        }
    }

    private var isMenuTracking: Bool {
        if activeMenuCount > 0 || Date() < menuCloseGraceUntil { return true }
        if RunLoop.current.currentMode == .eventTracking { return true }
        if let children = panel.childWindows, children.contains(where: { $0.isVisible }) { return true }
        return NSApp.windows.contains { win in
            guard win !== panel, win.isVisible else { return false }
            let cls = NSStringFromClass(type(of: win))
            return cls.contains("MenuWindow") || cls.contains("ContextMenu") || cls.contains("NSCarbonMenu")
        }
    }

    func tearDown() {
        idleHideWork?.cancel()
        idleHideWork = nil
        menuObservers.forEach { NotificationCenter.default.removeObserver($0) }
        menuObservers.removeAll()
        WindowDragSnapController.shared.tearDown()
        panel.orderOut(nil)
        skyLightSpace?.tearDown()
    }

    private var hasActiveNotchContent: Bool {
        model.transient != nil || model.keyboardLockUntil != nil || compactShowing
    }

    func syncSharingType() {
        let hideNotch = Prefs.notchCaptureVisibility.shouldHideFromCapture(
            expanded: model.expanded,
            hasActiveContent: hasActiveNotchContent
        )
        let target: NSWindow.SharingType = hideNotch ? .none : .readOnly
        if panel.sharingType != target {
            panel.sharingType = target
        }
        LibraryWindow.shared.syncSharingType()
        PinnedScreenshotManager.shared.syncSharingType()
        FloatingClipboardPanelController.shared.syncSharingType()
        FloatingPlayerController.shared.syncSharingType()
    }

    func syncPanelVisibility(immediateHide: Bool = false) {
        let hideNotch = Prefs.notchCaptureVisibility.shouldHideFromCapture(
            expanded: model.expanded,
            hasActiveContent: hasActiveNotchContent
        )
        let targetSharing: NSWindow.SharingType = hideNotch ? .none : .readOnly
        if panel.sharingType != targetSharing {
            panel.sharingType = targetSharing
        }
        if model.hidden {
            idleHideWork?.cancel()
            idleHideWork = nil
            panel.alphaValue = 0
            if panel.isVisible { panel.orderOut(nil) }
            return
        }
        if !shouldHidePanelWhenIdle {
            ensurePanelVisible()
            return
        }
        guard panel.isVisible else {
            idleHideWork?.cancel()
            idleHideWork = nil
            panel.alphaValue = 0
            return
        }
        if immediateHide {
            idleHideWork?.cancel()
            idleHideWork = nil
            panel.alphaValue = 0
            panel.orderOut(nil)
            return
        }
        guard idleHideWork == nil else { return }
        // Đợi nhịp lò xo thu về tai thỏ kết thúc rồi mới orderOut để không cắt ngang hiệu ứng.
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.idleHideWork = nil
                guard self.model.hidden || self.shouldHidePanelWhenIdle else { return }
                self.panel.alphaValue = 0
                self.panel.orderOut(nil)
            }
        }
        idleHideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.38, execute: work)
    }

    func bringToFront() {
        syncPanelVisibility(immediateHide: true)
        if !model.hidden && !shouldHidePanelWhenIdle {
            panel.orderFrontRegardless()
        }
    }

    /// Dò app toàn màn hình (chỉ có tác dụng trên màn hình không tai thỏ).
    private var fullscreen: FullscreenWatcher?

    /// Có nhiều màn hình (màn hình rời, iPad làm màn hình phụ): tai thỏ / viên thuốc đi theo màn hình có chuột.
    private func followMouse(_ p: NSPoint) {
        // So khung màn hình hiện tại trước (rẻ nhất): chuột còn trong màn hình này thì thôi, không đọc gì thêm.
        guard !geo.screenFrame.contains(p), !model.expanded, model.transient == nil, model.keyboardLockUntil == nil,
              Prefs.followMouseScreen, NSScreen.screens.count > 1 else { return }
        let screens = NSScreen.screens
        guard let s = screens.first(where: { $0.frame.contains(p) })
                ?? screens.first(where: { $0.frame.insetBy(dx: 0, dy: -2).contains(p) }),
              s.frame != geo.screenFrame else { return }
        activeFrame = s.frame
        layout()
    }

    /// Vùng rê chuột để mở. Chừa thêm 2 điểm phía trên mép màn hình: chuột dí sát mép trên thì toạ độ bằng đúng
    /// mép (CGRect.contains không tính cạnh trên), nếu không chừa thì dí chuột lên tận cùng lại thành "ra ngoài".
    private var notchRect: CGRect {
        let f = geo.screenFrame
        // Viên thuốc nổi lúc rảnh (giống Dynamic Island): nhận đúng vùng viên thuốc (hoặc dải giữa mép trên nếu đã ẩn lúc rảnh)
        // để các icon thanh menu hai bên vẫn bấm được bình thường.
        if !model.physicalNotch, model.idleSize.width > 0, !compactShowing {
            let baseW = Prefs.showIdlePill ? model.idleSize.width : max(model.idleSize.width, 140)
            let w: CGFloat = baseW + 16
            let h: CGFloat = geo.topInset + model.idleSize.height + 4
            return CGRect(x: f.midX - w / 2, y: f.maxY - h, width: w, height: h + 2)
        }
        let h = geo.height + geo.topInset
        return CGRect(x: f.midX - geo.width / 2 - 8, y: f.maxY - h - 6, width: geo.width + 16, height: h + 8)
    }

    /// Đang hiện dạng gọn hai bên (nhạc, hẹn giờ, ghi âm, giữ thức, hoặc thông báo dạng gọn…): giống điều kiện phase .compact của IslandView.
    private var compactShowing: Bool {
        if let t = model.transient, model.showsTransientAsCompact(t) { return true }
        return model.compactItem(features: FeatureCenter.shared.enabled) != nil
    }

    private var compactRect: CGRect {
        let f = geo.screenFrame
        let w = model.resolvedCompactWidth + 16
        let h = geo.height + geo.topInset + 10
        return CGRect(x: f.midX - w / 2, y: f.maxY - h, width: w, height: h + 6)
    }

    private var transientSupportsMouse: Bool {
        switch model.transient {
        case .copied, .handoffActivity, .powerAlert, .screenshot, .recording, .permissionRequired, .appLeftovers, .updateAvailable, .meetingAlert, .eyeBreak: return true
        default: return false
        }
    }

    private var bannerRect: CGRect {
        let f = geo.screenFrame
        let w = IslandView.bannerWidth(
            transient: model.transient,
            keyboardLock: model.keyboardLockUntil != nil,
            persistent: model.transientPersistent,
            notchWidth: geo.width,
            expandedWidth: geo.expandedWidth
        ) + 12
        let h = model.resolvedBannerHeight + 8
        return CGRect(x: f.midX - w / 2, y: f.maxY - geo.topInset - h, width: w, height: h + geo.topInset + 8)
    }

    func transientChanged() {
        let p = NSEvent.mouseLocation
        let showingBanner = model.transient.map { !model.showsTransientAsCompact($0) } ?? false
        let bannerInteractive = showingBanner && transientSupportsMouse && bannerRect.contains(p)
        panel.ignoresMouseEvents = !(model.expanded || model.keyboardLockUntil != nil || bannerInteractive)
        syncPanelVisibility(immediateHide: false)
    }

    private var expandedRect: CGRect {
        let f = geo.screenFrame
        let w: CGFloat = geo.expandedWidth + 20
        let h = geo.topInset + model.resolvedExpandedHeight + 10
        // Chừa thêm phía trên mép màn hình (giống notchRect): chuột dí sát cạnh trên (y == f.maxY) vẫn là ở trong.
        return CGRect(x: f.midX - w / 2, y: f.maxY - h, width: w, height: h + 6)
    }

    /// Phím bấm khi tai thỏ đang được gõ: Esc thu lại, số 1–8 chuyển mục, ↑ ↓ ↩ chọn trong Bộ nhớ tạm.
    private func keyDown(_ e: NSEvent) -> Bool {
        guard model.expanded, e.window === panel else { return false }
        if e.keyCode == UInt16(kVK_Escape) {
            // Đang chọn nhiều thẻ thì Esc bỏ chọn trước, bấm lần nữa mới thu lại.
            if model.tab == .clipboard && !model.clipMulti.isEmpty {
                model.clipMulti = []
                return true
            }
            collapse()
            return true
        }
        let mods = e.modifierFlags.intersection([.command, .control, .option, .shift])
        let typing = panel.firstResponder is NSTextView
        if mods == .command, e.charactersIgnoringModifiers?.lowercased() == "a", model.tab == .shelf, !typing {
            model.shelfSelection = Set(model.visibleShelf)
            return true
        }
        if mods == .command, e.charactersIgnoringModifiers?.lowercased() == "x", model.tab == .shelf, !typing {
            let targets = model.selectedShelf.isEmpty ? model.visibleShelf : model.selectedShelf
            if !targets.isEmpty {
                FileCutMove.shared.cutFromShelf(targets, model: model)
                return true
            }
        }
        if mods == .command, e.charactersIgnoringModifiers?.lowercased() == "c", model.tab == .shelf, !typing {
            let targets = model.selectedShelf
            if !targets.isEmpty {
                Actions.copyFiles(targets)
                model.flashShelfStatus(L("Đã sao chép \(targets.count) file", "Copied \(targets.count) file(s)"))
                return true
            }
        }
        if mods == .command, e.charactersIgnoringModifiers?.lowercased() == "v", model.tab == .shelf, !typing {
            if let urls = NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
                model.addToShelf(urls)
                return true
            }
        }
        if mods == .command, e.charactersIgnoringModifiers?.lowercased() == "a", model.tab == .clipboard, !typing {
            model.clipMulti = Set(model.visibleClips.map(\.id))
            return true
        }
        guard mods.isEmpty else { return false }
        // Đang gõ chữ (ghi chú, ô tìm, ô dịch) thì số để tới ô chữ; riêng ô tìm của Bộ nhớ tạm vẫn dùng được ↑ ↓ ↩.
        if !typing, let ch = e.charactersIgnoringModifiers {
            // Số theo vị trí cố định của mục (1–9, 0 = mục thứ 10); mục của khối đang tắt thì nuốt phím, không làm gì.
            if ch == "0", Tab.permanentTabs.count >= 10 {
                let t = Tab.permanentTabs[9]
                if FeatureCenter.shared.isEnabled(tab: t) { model.tab = t }
                return true
            }
            if let n = Int(ch), n >= 1, n <= min(9, Tab.permanentTabs.count) {
                let t = Tab.permanentTabs[n - 1]
                if FeatureCenter.shared.isEnabled(tab: t) { model.tab = t }
                return true
            }
        }
        if typing && model.tab != .clipboard { return false }
        if model.tab == .clipboard {
            let items = model.visibleClips
            guard !items.isEmpty else { return false }
            let i = items.firstIndex { $0.id == model.clipSelection }
            switch Int(e.keyCode) {
            case kVK_DownArrow, kVK_RightArrow:
                model.clipSelection = items[min((i ?? -1) + 1, items.count - 1)].id
                return true
            case kVK_UpArrow, kVK_LeftArrow:
                model.clipSelection = items[max((i ?? items.count) - 1, 0)].id
                return true
            case kVK_Return, kVK_ANSI_KeypadEnter:
                let item = i.map { items[$0] } ?? items[0]
                if model.clipFilter == .vault { PrivateVault.shared.copy(item) } else { ClipboardWatcher.shared?.restore(item) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                    MainActor.assumeIsolated { self?.collapse() }
                }
                return true
            default: break
            }
        }
        return false
    }

    private func mouseMoved() {
        guard !model.hidden, model.keyboardLockUntil == nil else {
            WindowDragSnapController.shared.cancel()
            return
        }
        let p = NSEvent.mouseLocation
        let leftDown = (NSEvent.pressedMouseButtons & 1) != 0
        let draggingFile = leftDown && (NSPasteboard(name: .drag).changeCount != dragCountAtDown)
        if leftDown && !draggingFile && !model.expanded {
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(p) })
                ?? NSScreen.screens.first(where: { $0.frame.insetBy(dx: 0, dy: -2).contains(p) })
                ?? NSScreen.main {
                WindowDragSnapController.shared.handleMouseDragged(at: p, notchRect: notchRect, screen: screen, model: model)
            }
        } else if WindowDragSnapController.shared.isShowingTray {
            WindowDragSnapController.shared.cancel()
        }
        followMouse(p)
        if !model.expanded {
            if let t = model.transient {
                if model.showsTransientAsCompact(t) {
                    let inCompact = compactRect.contains(p) || notchRect.contains(p)
                    if case .copied = t {
                        if inCompact && !draggingFile {
                            model.setBannerHover(true)
                            panel.ignoresMouseEvents = !bannerRect.contains(p)
                            dwellWork?.cancel()
                            dwellWork = nil
                            return
                        } else {
                            model.setBannerHover(false)
                            panel.ignoresMouseEvents = true
                        }
                    } else {
                        model.setBannerHover(inCompact)
                        panel.ignoresMouseEvents = true
                    }
                } else if transientSupportsMouse {
                    let inBanner = bannerRect.contains(p)
                    let inNotch = notchRect.contains(p)
                    let keepBanner = inBanner || inNotch
                    model.setBannerHover(keepBanner)
                    panel.ignoresMouseEvents = !inBanner
                    if keepBanner && !draggingFile {
                        dwellWork?.cancel()
                        dwellWork = nil
                        return
                    }
                } else {
                    model.setBannerHover(bannerRect.contains(p))
                    panel.ignoresMouseEvents = true
                }
            } else if ScreenRecorderEngine.shared.isActive {
                model.setBannerHover(false)
                panel.ignoresMouseEvents = !compactRect.contains(p)
                dwellWork?.cancel()
                dwellWork = nil
                return
            } else {
                model.setBannerHover(false)
                panel.ignoresMouseEvents = true
            }
            hover(p)
        } else if isMenuTracking {
            collapseWork?.cancel()
            return
        } else if keyboardOpen {
            // Mở bằng phím: chuột vào rồi ra mới tự thu, chuột chưa vào thì giữ nguyên.
            if expandedRect.contains(p) {
                mouseVisited = true
                collapseWork?.cancel()
            } else if mouseVisited {
                scheduleCollapse(force: false)
            }
        } else {
            if expandedRect.contains(p) {
                collapseWork?.cancel()
            } else {
                scheduleCollapse(force: false)
            }
        }
    }

    /// Rê chuột lên tai thỏ (chưa bung). Kéo file lên thì mở Kệ file ngay (cách mở nào cũng được).
    /// App toàn màn hình (tai thỏ đang ẩn): rê chuột phải dừng ở giữa mép trên một chút mới mở,
    /// để rê lướt lên hiện thanh menu của app không bị bung nhầm. Bình thường thì mở ngay.
    private var dwellWork: DispatchWorkItem?
    private var dwellSuppressed = false
    /// Đang ở chế độ phải dừng chuột mới mở.
    private var dwellZone: Bool { model.fullscreenHidden || !model.physicalNotch }
    private func hover(_ p: NSPoint) {
        guard notchRect.contains(p) else {
            dwellWork?.cancel()
            dwellWork = nil
            dwellSuppressed = false
            return
        }
        if NSEvent.pressedMouseButtons & 1 != 0 {
            dwellWork?.cancel()
            dwellWork = nil
            // Kệ file tắt: kéo file lên tai thỏ không tự mở gì cả.
            if NSPasteboard(name: .drag).changeCount != dragCountAtDown, FeatureCenter.shared.isEnabled(.shelf) {
                expand(tab: .shelf)
            }
            return
        }
        if dwellSuppressed { return }
        guard Prefs.openMode != .hotkey, dwellWork == nil else { return }
        // Mở ngay: màn hình có tai thỏ thật (vùng tai thỏ không có icon thanh menu nào).
        // Dừng một chút: app toàn màn hình (rê lên để hiện thanh menu của app) và màn hình không tai thỏ
        // (viên thuốc nằm giữa thanh menu, icon hai bên phải bấm được; bấm chuột trong lúc chờ là huỷ).
        var delay: Double = 0
        if model.fullscreenHidden {
            delay = 0.4
        } else if !model.physicalNotch {
            delay = 0.3
        }
        if delay == 0 {
            expand(tab: nil)
            return
        }
        let w = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.dwellWork = nil
                if !self.model.expanded, !self.model.hidden, self.notchRect.contains(NSEvent.mouseLocation),
                   NSEvent.pressedMouseButtons & 1 == 0 {
                    self.expand(tab: nil)
                }
            }
        }
        dwellWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    private func mouseDown() {
        dragCountAtDown = NSPasteboard(name: .drag).changeCount
        if !model.hidden && model.keyboardLockUntil == nil {
            WindowDragSnapController.shared.handleMouseDown(at: NSEvent.mouseLocation)
        }
        // Bấm vào icon thanh menu nằm cạnh viên thuốc trong lúc đang chờ mở: người ta muốn bấm icon, không mở tai thỏ.
        dwellWork?.cancel()
        dwellWork = nil
        // Bấm ngay trên vùng viên thuốc (icon thanh menu bị che một phần): chuột chưa ra khỏi vùng thì không tự mở nữa.
        if !model.expanded, dwellZone, notchRect.contains(NSEvent.mouseLocation) { dwellSuppressed = true }
        if model.expanded && !isMenuTracking && !expandedRect.contains(NSEvent.mouseLocation) {
            collapse()
        }
    }

    private func mouseUp() {
        WindowDragSnapController.shared.handleMouseUp(at: NSEvent.mouseLocation, model: model)
        // Phòng khi thao tác kéo khung bị huỷ mà SwiftUI không báo kết thúc.
        model.marqueeActive = false
        if model.draggingOut {
            model.draggingOut = false
            if !expandedRect.contains(NSEvent.mouseLocation) { scheduleCollapse(force: false) }
        }
    }

    func expand(tab: Tab?, byKeyboard: Bool = false) {
        guard model.keyboardLockUntil == nil else { return }
        ensurePanelVisible()
        collapseWork?.cancel()
        // Mục của khối đang tắt không bao giờ được mở: thay bằng mục dự phòng (mục lần trước → mục bật đầu tiên).
        let enabled = FeatureCenter.shared.enabled
        if let tab {
            let blocked = (tab == .media && !model.showsMediaTab) || !enabled.contains(Feature(tab: tab))
            model.tab = blocked ? model.fallbackTab(enabled: enabled) : tab
        } else if !model.expanded && model.transient == nil && model.recording == nil {
            // Đang hiện dạng gọn (tải file, hẹn giờ, nhạc…) thì mở thẳng mục đó, không thì theo Cài đặt.
            if !model.applyCompactPriority(features: enabled) {
                if let t = Tab.migrated(rawValue: Prefs.defaultTab) {
                    model.tab = (t == .media && !model.hasPlayingMedia)
                        ? model.fallbackTab(enabled: enabled)
                        : model.fallbackTab(preferred: t, enabled: enabled)
                } else if model.tab == .media && !model.hasPlayingMedia {
                    model.tab = model.fallbackTab(enabled: enabled)
                }
            }
        } else if !model.expanded && model.tab == .media && !model.hasPlayingMedia {
            model.tab = model.fallbackTab(enabled: enabled)
        }
        model.ensureVisibleTab(enabled: enabled)
        if byKeyboard {
            if !model.expanded || !keyboardOpen { mouseVisited = expandedRect.contains(NSEvent.mouseLocation) }
            keyboardOpen = true
            model.clipSelection = nil
            // Nhận phím ngay (gõ ghi chú, số chuyển mục) mà không giành focus của app đang dùng.
            panel.makeKey()
            // SwiftUI có thể tự đặt con trỏ vào ô chữ đầu tiên (ô tìm): bỏ ra để bấm số chuyển mục được.
            if model.tab != .notes {
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, self.model.tab != .notes, self.panel.firstResponder is NSTextView else { return }
                        _ = self.panel.makeFirstResponder(nil)
                    }
                }
            }
        }
        guard !model.expanded else { return }
        model.dismissTransient()
        model.expanded = true
        panel.ignoresMouseEvents = false
    }

    /// Tắt "đi theo chuột": đưa tai thỏ về màn hình mặc định.
    func resetScreen() {
        activeFrame = nil
        layout()
    }

    /// Khoá / mở khoá bàn phím: banner cần nhận chuột để bấm Mở khoá.
    func lockChanged() {
        transientChanged()
    }

    func scheduleCollapse(force: Bool) {
        guard model.expanded else { return }
        if !force {
            if isMenuTracking || model.draggingOut || model.marqueeActive { return }
            // Đang gõ chữ thì không tự thu lại, bấm ra ngoài hoặc Esc mới thu.
            let typing = panel.isKeyWindow && panel.firstResponder is NSTextView
            if typing && expandedRect.contains(NSEvent.mouseLocation) { return }
            if panel.isKeyWindow && model.tab == .notes && (!model.noteDraft.isEmpty || model.editingNoteID != nil) { return }
        }
        // Rê chuột bên ngoài thì sự kiện tới liên tục: đã hẹn thu lại rồi thì thôi, khỏi tạo hẹn mới mỗi lần.
        if !force, let pending = collapseWork, !pending.isCancelled { return }
        collapseWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.collapseWork = nil
                if !force && (self.isMenuTracking || self.expandedRect.contains(NSEvent.mouseLocation)) { return }
                self.collapse()
            }
        }
        collapseWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: w)
    }

    func collapse(restoreFocus: Bool = true) {
        collapseWork?.cancel()
        keyboardOpen = false
        mouseVisited = false
        guard model.expanded else { return }
        model.expanded = false
        if !model.hasPlayingMedia && model.tab == .media {
            model.tab = model.fallbackTab(enabled: FeatureCenter.shared.enabled)
        }
        model.ensureVisibleTab()
        model.dropTargeted = false
        model.clipSelection = nil
        model.clipMulti = []
        model.clipAnchor = nil
        model.shelfSelection = []
        model.shelfAnchor = nil
        model.marqueeActive = false
        transientChanged()
        if panel.isKeyWindow {
            _ = panel.makeFirstResponder(nil)
            if restoreFocus {
                // Trả phím về app đang dùng: ẩn rồi hiện lại panel là cách chắc chắn để panel thôi nhận phím
                // (gọi activate() cho app đang đứng trước có thể bị macOS bỏ qua).
                panel.orderOut(nil)
                if !model.hidden {
                    panel.orderFrontRegardless()
                    skyLightSpace?.pin(panel)
                }
                NSWorkspace.shared.frontmostApplication?.activate()
            }
        }
        syncPanelVisibility(immediateHide: false)
        if let rel = model.pendingUpdateNotification {
            model.pendingUpdateNotification = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                MainActor.assumeIsolated {
                    self?.model.showUpdateBanner(rel)
                }
            }
        }
    }

    func setHidden(_ hidden: Bool) {
        model.hidden = hidden
        if hidden {
            collapse(restoreFocus: false)
        }
        syncPanelVisibility(immediateHide: hidden)
    }
}

// MARK: - Ngôn ngữ (theo ngôn ngữ của máy)

/// Ngôn ngữ máy, đọc một lần lúc mở app (đổi ngôn ngữ máy thì macOS cũng bắt mở lại app).
/// Từ 1.5 chữ trên tai thỏ cũng đi qua đây nên L() được gọi rất nhiều lần mỗi lần vẽ: không đọc lại mỗi lần.
/// Thử giao diện ngôn ngữ khác mà không đổi ngôn ngữ máy (Terminal, xong thoát rồi mở lại Super Notch):
/// `defaults write com.hungnguyen719.supernotch appLanguage en` (hoặc `vi`); bỏ: `defaults delete com.hungnguyen719.supernotch appLanguage`.
let appIsVietnamese: Bool = {
    if let forced = UserDefaults.standard.string(forKey: "appLanguage") { return forced.hasPrefix("vi") }
    return (Locale.preferredLanguages.first ?? "en").hasPrefix("vi")
}()

func L(_ vi: String, _ en: String) -> String {
    appIsVietnamese ? vi : en
}

// MARK: - Cài đặt

enum UpdateFrequency: String, CaseIterable {
    case daily, weekly, off
    var title: String {
        switch self {
        case .daily: return L("Mỗi ngày", "Daily")
        case .weekly: return L("Mỗi tuần", "Weekly")
        case .off: return L("Tắt", "Off")
        }
    }
    var interval: TimeInterval? {
        switch self {
        case .daily: return 20 * 3600
        case .weekly: return 6.5 * 24 * 3600
        case .off: return nil
        }
    }
}

enum UpdateMode: String, CaseIterable {
    case auto, ask, notify
    var shortTitle: String {
        switch self {
        case .auto: return L("Tự cập nhật", "Auto")
        case .ask: return L("Hỏi trước", "Ask")
        case .notify: return L("Chỉ báo", "Notify")
        }
    }
}

enum OpenMode: String, CaseIterable {
    case hover, hotkey, both
    var title: String {
        switch self {
        case .hover: return L("Rê chuột", "Hover")
        case .hotkey: return L("Phím tắt", "Shortcut")
        case .both: return L("Cả hai", "Both")
        }
    }
}

enum Prefs {
    private static let d = UserDefaults.standard
    private static func bool(_ k: String) -> Bool { d.object(forKey: k) as? Bool ?? true }
    private static func bool(_ k: String, default def: Bool) -> Bool { d.object(forKey: k) as? Bool ?? def }

    static var openMode: OpenMode { OpenMode(rawValue: d.string(forKey: "openMode") ?? "") ?? .both }
    static var windowHotkeysEnabled: Bool { bool("windowHotkeysEnabled") }
    static var notchNotificationsEnabled: Bool { bool("notchNotificationsEnabled") }
    static var standardNotificationDuration: Double {
        let v = d.object(forKey: "standardNotificationDuration") as? Double ?? 4.0
        return min(max(v, 1.5), 15.0)
    }
    static var keepActionableNotifications: Bool { bool("keepActionableNotifications") }
    static var actionableNotificationDuration: Double {
        let v = d.object(forKey: "actionableNotificationDuration") as? Double ?? 10.0
        return min(max(v, 3.0), 60.0)
    }
    static var pauseBannerOnHover: Bool { bool("pauseBannerOnHover") }
    static var showCaptureNotifications: Bool { bool("showCaptureNotifications") }
    static var showTimerNotifications: Bool { bool("showTimerNotifications") }
    static var showDisplayOSDNotifications: Bool { bool("showDisplayOSDNotifications") }
    static var showColorNotifications: Bool { bool("showColorNotifications") }
    static var showUtilityNotifications: Bool { bool("showUtilityNotifications") }
    static var showPermissionNotifications: Bool { bool("showPermissionNotifications") }
    static var showUpdateNotifications: Bool { bool("showUpdateNotifications") }

    // Chế độ hiển thị gọn 2 bên tai thỏ cho các thông báo không bắt buộc tương tác.
    static var compactNotifCopy: Bool { bool("compactNotif.copy", default: true) }
    static var compactNotifPower: Bool { bool("compactNotif.power", default: false) }
    static var compactNotifBluetooth: Bool { bool("compactNotif.bluetooth", default: false) }
    static var compactNotifDisplayOSD: Bool { bool("compactNotif.displayOSD", default: true) }
    static var compactNotifColor: Bool { bool("compactNotif.color", default: true) }
    static var compactNotifNetwork: Bool { bool("compactNotif.network", default: true) }
    static var compactNotifHandoff: Bool { bool("compactNotif.handoff", default: false) }
    static var compactNotifTimer: Bool { bool("compactNotif.timer", default: false) }
    static var compactNotifUtility: Bool { bool("compactNotif.utility", default: false) }

    static func prefersCompactStyle(for t: Transient) -> Bool {
        switch t {
        case .copied, .fileCut: return compactNotifCopy
        case .charging, .unplugged: return compactNotifPower
        case .bluetooth: return compactNotifBluetooth
        case .displayOSD: return compactNotifDisplayOSD
        case .colorPicked: return compactNotifColor
        case .offline, .online: return compactNotifNetwork
        case .handoffSyncing, .handoffDevice: return compactNotifHandoff
        case .timerDone: return compactNotifTimer
        case .message: return compactNotifUtility
        case .powerAlert, .handoffActivity, .screenshot, .recording, .permissionRequired, .appLeftovers, .updateAvailable, .meetingAlert, .eyeBreak:
            return false
        }
    }

    @MainActor
    static func isNotificationAllowed(for t: Transient) -> Bool {
        guard notchNotificationsEnabled else { return false }
        // Khối đang tắt thì thôi mọi thông báo của nó.
        if let f = t.feature, !FeatureCenter.shared.isEnabled(f) { return false }
        // Handoff tắt (công tắc tổng) thì thôi mọi thông báo đến từ máy khác.
        switch t {
        case .handoffSyncing, .handoffDevice, .handoffActivity:
            if !handoffEnabled { return false }
        case .copied(let item, _) where item.isHandoff:
            if !handoffEnabled { return false }
        default: break
        }
        switch t {
        case .bluetooth: return showHeadphones
        case .offline, .online: return showNetwork
        case .copied(let item, _): return item.isHandoff ? (showCopyToast && handoffNotifications) : showCopyToast
        case .fileCut: return showCopyToast
        case .handoffSyncing: return showCopyToast && handoffNotifications
        case .handoffDevice: return handoffNotifications && handoffDeviceAlerts
        case .handoffActivity: return handoffNotifications && handoffAppActivity
        case .screenshot, .recording: return showCaptureNotifications
        case .appLeftovers: return CleanerSettings.shared.watchAppTrashLeftovers
        case .timerDone: return showTimerNotifications
        case .meetingAlert: return showCalendarNotifications
        case .eyeBreak: return showEyeBreakNotifications
        case .displayOSD: return showDisplayOSDNotifications
        case .permissionRequired: return showPermissionNotifications
        case .updateAvailable: return showUpdateNotifications
        case .colorPicked: return showColorNotifications
        case .message: return showUtilityNotifications
        case .charging, .unplugged, .powerAlert: return true
        }
    }

    static var showNetwork: Bool { bool("showNetwork") }
    static var showCopyToast: Bool { bool("showCopyToast") }
    /// Công tắc tổng của Handoff (mặc định bật): tắt thì dừng hẳn việc theo dõi các máy khác; 4 khoá `handoff*` bên dưới giữ nguyên.
    static var handoffEnabled: Bool { bool("handoffEnabled") }
    static var handoffClipboard: Bool { bool("handoffClipboard") }
    static var handoffNotifications: Bool { bool("handoffNotifications") }
    static var handoffDeviceAlerts: Bool { bool("handoffDeviceAlerts") }
    static var handoffAppActivity: Bool { bool("handoffAppActivity") }
    static var showDownloads: Bool { bool("showDownloads") }
    static var downloadsToShelf: Bool { bool("downloadsToShelf") }
    static var stackDoubleControl: Bool { bool("stackDoubleControl") }
    static var finderCutMove: Bool { bool("finderCutMove") }
    static var followMouseScreen: Bool { bool("followMouseScreen") }
    static var islandStyle: IslandStyle { IslandStyle(rawValue: d.string(forKey: "islandStyle") ?? "") ?? .pill }
    static var islandSize: IslandSize { IslandSize(rawValue: d.string(forKey: "islandSize") ?? "") ?? .medium }
    static var showIdlePill: Bool { bool("showIdlePill") }
    static var hideInFullscreen: Bool { bool("hideInFullscreen") }
    static var clipLimit: Int { max(d.object(forKey: "clipLimit") as? Int ?? 50, 10) }
    /// Xem trước liên kết phải hỏi trang web: mặc định tắt, ai cần thì bật.
    static var linkPreview: Bool { d.object(forKey: "linkPreview") as? Bool ?? false }
    static var clipExcluded: [String] {
        get { d.stringArray(forKey: "clipExcluded") ?? [] }
        set { d.set(newValue, forKey: "clipExcluded") }
    }

    static var showMusic: Bool { bool("showMusic") }
    static var showTimer: Bool { bool("showTimer") }
    static var showCalendarCompact: Bool { bool("showCalendarCompact") }
    static var showCalendarNotifications: Bool { bool("showCalendarNotifications") }
    static var showEyeBreakNotifications: Bool { bool("showEyeBreakNotifications") }
    static var showRecording: Bool { bool("showRecording") }
    static var showHeadphones: Bool { bool("showHeadphones") }
    /// "last" = mục dùng gần nhất, hoặc tên một mục (Tab.rawValue).
    static var defaultTab: String { d.string(forKey: "defaultTab") ?? "last" }

    static var updateFrequency: UpdateFrequency {
        get { UpdateFrequency(rawValue: d.string(forKey: "updateFrequency") ?? "") ?? .daily }
        set { d.set(newValue.rawValue, forKey: "updateFrequency") }
    }
    static var updateMode: UpdateMode {
        get { UpdateMode(rawValue: d.string(forKey: "updateMode") ?? "") ?? .ask }
        set { d.set(newValue.rawValue, forKey: "updateMode") }
    }
    static var lastUpdateCheck: Date? {
        get { d.object(forKey: "lastUpdateCheck") as? Date }
        set { d.set(newValue, forKey: "lastUpdateCheck") }
    }
    static var justUpdatedFrom: String? {
        get { d.string(forKey: "justUpdatedFrom") }
        set { d.set(newValue, forKey: "justUpdatedFrom") }
    }
    static var notesSyncFolder: String {
        get { d.string(forKey: "notesSyncFolder") ?? NotesAppleBridge.defaultFolderName }
        set { d.set(newValue, forKey: "notesSyncFolder") }
    }
    static var notesSyncAuthorizedOnce: Bool {
        get { d.bool(forKey: "notesSyncAuthorizedOnce") }
        set { d.set(newValue, forKey: "notesSyncAuthorizedOnce") }
    }
    static var notchCaptureVisibility: NotchCaptureVisibility {
        NotchCaptureVisibility(rawValue: d.string(forKey: "notchCaptureVisibility") ?? "") ?? .visible
    }
    static var hideFloatingFromScreenSharing: Bool {
        d.object(forKey: "hideFloatingFromScreenSharing") as? Bool ?? false
    }
    static var dragToNotchSnap: Bool {
        d.object(forKey: "dragToNotchSnap") as? Bool ?? true
    }
    static var clipboardDirectPaste: Bool {
        d.object(forKey: "clipboardDirectPaste") as? Bool ?? true
    }
    static var clipboardImageOCR: Bool {
        d.object(forKey: "clipboardImageOCR") as? Bool ?? true
    }
}

// MARK: - Thông tin app

enum AppInfo {
    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?" }
    static var build: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?" }
    static let repoURL = URL(string: "https://github.com/khuglog/super-notch")!
    static let apiLatestRelease = URL(string: "https://api.github.com/repos/khuglog/super-notch/releases/latest")!
    static let apiReleases = URL(string: "https://api.github.com/repos/khuglog/super-notch/releases?per_page=1")!
    static let authorName = "Hưng Nguyễn 719"
    static let phone = "0793334555"
    static let email = "hungnq719@gmail.com"

    static var macOS: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    static var chip: String {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        guard size > 0 else { return "?" }
        var buf = [CChar](repeating: 0, count: size)
        sysctlbyname("machdep.cpu.brand_string", &buf, &size, nil, 0)
        return String(cString: buf)
    }

    static func permission(_ s: AVAuthorizationStatus) -> String {
        switch s {
        case .authorized: return L("có", "yes")
        case .denied, .restricted: return L("bị từ chối", "denied")
        default: return L("chưa hỏi", "not asked")
        }
    }

    /// Thông tin gửi kèm khi báo lỗi. Không có gì cá nhân.
    @MainActor
    static var diagnostics: String {
        let ax = PermissionCenter.shared.accessibilityTrusted ? L("có", "yes") : L("không", "no")
        let sc = PermissionCenter.shared.screenRecordingGranted ? L("có", "yes") : L("không", "no")
        return "Super Notch \(version) (\(build)) · \(macOS) · \(chip)\n"
            + L("Trợ năng", "Accessibility") + ": " + ax
            + " · " + L("Quyền micro", "Microphone") + ": " + permission(AVCaptureDevice.authorizationStatus(for: .audio))
            + " · " + L("Ghi màn hình", "Screen Recording") + ": " + sc
            + " · " + L("Ký bằng chứng chỉ", "Certificate signed") + ": " + (UpdateSecurity.currentIsAdHoc ? L("không", "no") : L("có", "yes"))
    }
}

// MARK: - Giao diện dùng chung (cửa sổ phụ)

extension View {
    func panelStyle(width: CGFloat = 340) -> some View {
        self.padding(.horizontal, 26).padding(.top, 40).padding(.bottom, 26).frame(width: width)
    }

    func softCard(cornerRadius: CGFloat = 18) -> some View {
        self
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(Color.primary.opacity(0.05))
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            }
    }

    func noteText() -> some View {
        self.font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 10
    @ViewBuilder var content: Content

    @ViewBuilder
    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

struct AppIconView: View {
    var size: CGFloat = 88
    @ViewBuilder
    var body: some View {
        if let icon = NSImage(named: NSImage.applicationIconName) {
            Image(nsImage: icon).resizable().frame(width: size, height: size)
                .shadow(color: Color.black.opacity(0.25), radius: 14, y: 6)
        }
    }
}

@MainActor
final class Panel {
    private var window: NSWindow?
    private var resignObserver: NSObjectProtocol?
    private var closeObserver: NSObjectProtocol?
    private let title: String
    private let resizable: Bool
    private let minSize: NSSize?
    private let defaultSize: NSSize?
    private let autosaveName: String?
    /// Cửa sổ cỡ cố định vẽ cả dưới dải tiêu đề trong suốt: không cộng vùng an toàn (~32 pt) vào cỡ cửa sổ.
    private let ignoresTitlebarSafeArea: Bool
    private let content: () -> AnyView

    init(
        title: String = "Super Notch",
        resizable: Bool = true,
        minSize: NSSize? = nil,
        defaultSize: NSSize? = nil,
        autosaveName: String? = nil,
        ignoresTitlebarSafeArea: Bool = false,
        _ content: @escaping () -> AnyView
    ) {
        self.title = title
        self.resizable = resizable
        self.minSize = minSize
        self.defaultSize = defaultSize
        self.autosaveName = autosaveName
        self.ignoresTitlebarSafeArea = ignoresTitlebarSafeArea
        self.content = content
    }

    func lowerLevel() {
        window?.level = .normal
    }

    func close() {
        window?.close()
    }

    private func teardownAfterClose() {
        guard let w = window else { return }
        [resignObserver, closeObserver].compactMap { $0 }.forEach(NotificationCenter.default.removeObserver)
        resignObserver = nil
        closeObserver = nil
        window = nil
        // Lưu vị trí trước khi nhả tên tự lưu, để cửa sổ dựng lại nhận đúng tên đó và mở về chỗ cũ.
        if autosaveName != nil {
            w.saveFrame(usingName: w.frameAutosaveName)
            w.setFrameAutosaveName("")
        }
        // Gỡ giao diện sau khi AppKit đóng xong, để onDisappear của SwiftUI chạy và mọi theo dõi được tắt.
        DispatchQueue.main.async {
            MainActor.assumeIsolated { w.contentViewController = nil }
        }
    }

    /// attention = app tự mở (có bản mới, vừa cập nhật, mẹo lần đầu): từ macOS 14, app trên thanh menu
    /// không được tự giành quyền lên trước nên cửa sổ dễ bị kẹt sau app đang dùng. Lúc đó cho cửa sổ nổi
    /// trên cùng trong khoảnh khắc đầu rồi hạ ngay về mức thường, tránh che khuất Cài đặt hệ thống.
    func show(attention: Bool = false) {
        if let w = window {
            w.title = title
        } else {
            let controller = NSHostingController(rootView: content())
            if !resizable {
                controller.sizingOptions = .preferredContentSize
            }
            // `.fullSizeContentView` + `.preferredContentSize` cộng vùng an toàn của thanh tiêu đề vào cỡ cửa sổ
            // (540 thành 572, lệch khỏi chỗ `center()` vừa canh). `.ignoresSafeArea()` trong SwiftUI không đổi được điều này.
            if ignoresTitlebarSafeArea {
                controller.safeAreaRegions = []
            }
            let w = NSWindow(contentViewController: controller)
            w.title = title
            w.styleMask = resizable
                ? [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
                : [.titled, .closable, .miniaturizable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            if !resizable {
                w.standardWindowButton(.zoomButton)?.isHidden = true
            }
            if let minSize { w.minSize = minSize }
            if let defaultSize { w.setContentSize(defaultSize) }
            w.collectionBehavior.insert(.moveToActiveSpace)
            let hadSavedFrame = autosaveName.map { w.setFrameAutosaveName($0) } ?? false
            if !hadSavedFrame { w.center() }
            resignObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification, object: w, queue: .main) { [weak w] _ in
                MainActor.assumeIsolated { w?.level = .normal }
            }
            // Đóng cửa sổ là bỏ hẳn giao diện bên trong: cửa sổ chỉ ẩn thì SwiftUI vẫn vẽ lại theo mọi thay đổi
            // (pin, Bluetooth, quyền…) và việc dò quyền vẫn chạy, hao pin dù không ai nhìn. Mở lại sẽ dựng mới.
            closeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.teardownAfterClose() }
            }
            window = w
        }
        guard let w = window else { return }
        w.level = attention ? .floating : .normal
        NSApp.activate()
        w.makeKeyAndOrderFront(nil)
        w.orderFrontRegardless()
        if attention {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak w] in
                MainActor.assumeIsolated { w?.level = .normal }
            }
        }
    }
}

// MARK: - Mẹo dùng

enum TipTopic: String, CaseIterable, Identifiable {
    case start, media, shelf, clipboard, capture, notes, translate, timer, windows, display, system, cleaner, alerts
    var id: String { rawValue }

    var title: String {
        switch self {
        case .start: return L("Bắt đầu", "Basics")
        case .media: return L("Nhạc", "Music")
        case .shelf: return L("Kệ file", "File shelf")
        case .clipboard: return L("Bộ nhớ tạm", "Clipboard")
        case .capture: return L("Chụp & Quay", "Capture")
        case .notes: return Tab.notes.title
        case .translate: return L("Dịch", "Translate")
        case .timer: return Tab.timer.title
        case .windows: return L("Cửa sổ", "Windows")
        case .display: return L("Màn hình", "Display")
        case .system: return L("Hệ thống", "System")
        case .cleaner: return L("Dọn dẹp", "Cleaner")
        case .alerts: return L("Thông báo", "Alerts")
        }
    }

    var symbol: String {
        switch self {
        case .start: return "sparkles"
        case .media: return Tab.media.symbol
        case .shelf: return Tab.shelf.symbol
        case .clipboard: return Tab.clipboard.symbol
        case .capture: return Tab.capture.symbol
        case .notes: return Tab.notes.symbol
        case .translate: return Tab.translate.symbol
        case .timer: return Tab.timer.symbol
        case .windows: return Tab.windows.symbol
        case .display: return Tab.display.symbol
        case .system: return Tab.system.symbol
        case .cleaner: return Tab.cleaner.symbol
        case .alerts: return "bell.badge"
        }
    }

    init(tab: Tab) {
        switch tab {
        case .media: self = .media
        case .shelf: self = .shelf
        case .clipboard: self = .clipboard
        case .capture: self = .capture
        case .notes: self = .notes
        case .translate: self = .translate
        case .timer: self = .timer
        case .windows: self = .windows
        case .display: self = .display
        case .system: self = .system
        case .cleaner: self = .cleaner
        }
    }

    /// Khối chức năng của chủ đề (raw value trùng `Feature`). "Bắt đầu" và "Thông báo" không thuộc khối nào.
    var feature: Feature? { Feature(rawValue: rawValue) }

    /// Khối của chủ đề nếu khối đó đang tắt (tiêu đề mẹo hiện "· Đang tắt" + nút Bật), ngược lại nil. Hàm thuần.
    func offFeature(enabled: Set<Feature>) -> Feature? {
        guard let f = feature, !enabled.contains(f) else { return nil }
        return f
    }

    /// Mỗi mẹo: biểu tượng + một hai câu ngắn, dùng chữ thường ngày (không thuật ngữ).
    var tips: [(String, String)] {
        switch self {
        case .start: return [
            ("cursorarrow.rays", L("Rê chuột lên tai thỏ để mở. Rê ra ngoài là tự đóng. Mac không có tai thỏ thì rê lên giữa mép trên màn hình.",
                                  "Hover over the notch to open it. Move away and it closes. On a Mac without a notch, hover the middle of the top edge.")),
            ("rectangle.topthird.inset.filled", L("Các mục nằm hai bên tai thỏ. Bấm một mục, icon của nó sáng lên và tên mục rơi xuống hàng dưới.",
                                                  "The sections sit on both sides of the notch. Click one: its icon lights up and its name drops into the row below.")),
            ("tray.and.arrow.down", L("Kéo file thả lên tai thỏ để mở Kệ file.",
                                     "Drop a file on the notch to open the Shelf.")),
            ("keyboard", L("⌃⇧1 đến ⌃⇧0 mở thẳng từng mục. Bấm lại phím đó để đóng. Thứ tự: \(Self.shortcutList).",
                          "⌃⇧1 to ⌃⇧0 open each section. Press the same key again to close. In order: \(Self.shortcutList).")),
            ("music.note", L("Mục Nhạc chỉ hiện khi máy đang phát nhạc hoặc video. ⌃⇧L mở bảng lớn.",
                           "The Music section only shows while music or video is playing. ⌃⇧L opens the big board.")),
            ("hand.point.up.left", L("Cài đặt → Cách mở tai thỏ: chọn Rê chuột, Phím tắt hoặc Cả hai. Phím tắt nào cũng đổi được ở đó.",
                                    "Settings → How to open: choose Hover, Shortcut or Both. You can change each shortcut there too.")),
            ("display.2", L("Màn hình không có tai thỏ: Super Notch hiện một viên thuốc giữa thanh menu. Đổi kiểu trong Cài đặt. Có nhiều màn hình thì nó đi theo con trỏ chuột.",
                           "Screens without a notch get a small pill in the middle of the menu bar. Change the look in Settings. With several screens, it follows your pointer.")),
            ("arrow.up.left.and.arrow.down.right", L("App đang toàn màn hình thì tai thỏ ẩn đi. Đặt con trỏ lên mép trên và chờ một chút là nó mở lại.",
                                                    "When an app is full screen, the notch hides. Rest the pointer on the top edge for a moment to bring it back.")),
            ("eye.slash", L("⌥⌘N ẩn hoặc hiện Super Notch. Esc thu tai thỏ lại.",
                           "⌥⌘N hides or shows Super Notch. Esc closes the notch.")),
            ("menubar.rectangle", L("Cài đặt → Thanh Menu: gom bớt icon trên thanh menu và bật Chế độ Thuyết trình chỉ một cú bấm.",
                                   "Settings → Menu Bar: tidy your menu bar icons and switch on Presentation Mode in one click.")),
            ("ellipsis.circle", L("Nút ⋯ trên tai thỏ có Bảng lớn, Biểu đồ pin 14 ngày, Kiểm tra cập nhật, Báo lỗi và Thoát.",
                                  "The ⋯ button in the notch has the big board, 14-day battery charts, Check for Updates, Report a Bug and Quit.")),
            ("questionmark.circle", L("Bánh răng trên tai thỏ mở Cài đặt. Mục đầu tiên trong nút ⋯ mở mẹo của mục đang xem.",
                                     "The gear in the notch opens Settings. The first item in the ⋯ button opens tips for the section you are in.")),
            ("square.grid.2x2", L("Không dùng mục nào? Tắt nó ở Cài đặt → Chức năng để tai thỏ gọn hơn và đỡ tốn pin.",
                                  "Not using a section? Turn it off in Settings → Features to keep the notch tidy and save battery.")),
        ]
        case .media: return [
            ("play.circle", L("Mục Nhạc chỉ hiện khi máy đang phát nhạc hoặc video (Apple Music, Spotify, trình duyệt…). Lúc không nghe gì, thanh mục gọn hơn.",
                             "The Music section only shows while music or video is playing (Apple Music, Spotify, your browser…). The rest of the time the bar stays tidy.")),
            ("forward.end", L("Bấm để phát hoặc dừng, qua bài trước hay bài sau. Bấm vào thanh thời gian để tua tới chỗ đó.",
                             "Play, pause, skip back or forward. Click the time bar to jump to that point.")),
            ("rectangle.split.3x1", L("Đang phát nhạc thì tai thỏ hiện gọn hai bên, không cần mở ra. Tắt trong Cài đặt nếu không thích.",
                                     "While music plays, the notch shows a small view on both sides. Turn it off in Settings.")),
            ("arrow.triangle.2.circlepath", L("macOS chỉ chọn một app là \"Đang phát\". App đó dừng mà Music hoặc Spotify đang phát thì Super Notch tự chuyển sang.",
                                             "macOS picks one app as \"Now Playing\". If it pauses while Music or Spotify plays, Super Notch switches over.")),
            ("quote.bubble", L("Lời bài hát chạy theo nhạc, nút Yêu thích cho Apple Music, xem trước bài kế tiếp và Trình phát nổi kéo đi đâu cũng được.",
                              "Lyrics scroll along with the song, a Favorite heart for Apple Music, a peek at the next song, and a floating player you can drag anywhere.")),
            ("lock.shield", L("Lần đầu, macOS có thể hỏi cho Super Notch điều khiển Music hoặc Spotify. Bấm Cho phép.",
                             "The first time, macOS may ask to let Super Notch control Music or Spotify. Click Allow.")),
        ]
        case .shelf: return [
            ("tray.and.arrow.down", L("Thả file lên tai thỏ để giữ tạm. App chỉ nhớ chỗ để file, không tạo thêm bản sao.",
                                     "Drop files on the notch to keep them handy. Only the location is saved, no extra copy is made.")),
            ("doc.on.doc", L("Kéo file ra là sao chép. Giữ ⌘ rồi mới kéo là chuyển file, chuyển xong file tự rời khỏi kệ.",
                            "Drag a file out to copy it. Hold ⌘ before dragging to move it; moved files leave the shelf.")),
            ("scissors", L("⌘X để cắt file trên kệ hoặc trong Finder, rồi sang thư mục đích bấm ⌘V để chuyển file.",
                          "Press ⌘X to cut files on the shelf or in Finder, then ⌘V in the destination folder to move them.")),
            ("rectangle.dashed", L("Kéo chuột trên chỗ trống để chọn nhiều file, rồi kéo cả nhóm ra cùng lúc.",
                                  "Drag a box over empty space to select several files, then drag them out together.")),
            ("command", L("⌘ + bấm để chọn thêm hoặc bỏ một file, ⇧ + bấm để chọn liền một dãy. Bấm chỗ trống để bỏ chọn.",
                         "⌘-click adds or removes a file, ⇧-click selects a range. Click empty space to deselect.")),
            ("cursorarrow.click.2", L("Bấm đúp để mở. Chuột phải có Mở, AirDrop, Sao chép, Hiện trong Finder, Chọn tất cả và Bỏ khỏi kệ.",
                                     "Double-click to open. Right-click for Open, AirDrop, Copy, Show in Finder, Select All and Remove.")),
            ("square.and.arrow.up", L("Nút AirDrop, Sao chép và Xử lý làm trên file đang chọn. Chưa chọn file nào thì làm cho cả kệ.",
                                     "AirDrop, Copy and Process use the selected files, or the whole shelf when nothing is selected.")),
            ("square.grid.2x2", L("File hiện thành thẻ có ảnh xem trước. Lọc theo Ảnh, Video, PDF, Tài liệu, Thư mục ở hàng trên. Nút ⤢ (hoặc ⌃⇧L) mở bảng lớn.",
                                 "Files show as cards with a preview. Filter by Images, Videos, PDFs, Documents or Folders on top. The ⤢ button (or ⌃⇧L) opens the big board.")),
            ("pencil", L("Chuột phải một file rồi chọn Đổi tên file… để đổi tên ngay. File gốc trong Finder cũng đổi theo.",
                        "Right-click a file and choose Rename File… The original in Finder is renamed too.")),
            ("wand.and.stars", L("Nút Xử lý: đổi ảnh sang JPG, PNG hoặc HEIC, nén ảnh, thu nhỏ, xoá nền, gộp thành một PDF hoặc nén ZIP. File mới nằm cạnh file gốc, file gốc giữ nguyên.",
                                "The Process button converts images to JPG, PNG or HEIC, compresses, resizes, removes the background, merges into one PDF or makes a ZIP. New files sit next to the originals.")),
        ]
        case .clipboard: return [
            ("doc.on.clipboard", L("Mọi thứ bạn copy hiện thành thẻ: ảnh, mã màu, code, link. Bấm một thẻ để copy lại. Mở bằng ⌃⇧2 thì dùng ← → và ↩.",
                                  "Everything you copy shows as a card: images, colors, code, links. Click a card to copy it again. Opened with ⌃⇧2, use ← → and ↩.")),
            ("checkmark.circle", L("Mỗi lần copy, viên \"Đã chép\" hiện dưới tai thỏ. Rê chuột vào để Ghim, Dịch hoặc Xoá ngay. Tắt trong Cài đặt nếu thấy rối.",
                                  "Each copy shows a \"Copied\" pill below the notch. Hover it to Pin, Translate or Delete. Turn it off in Settings if it is too much.")),
            ("iphone.and.arrow.forward", L("Copy trên iPhone hoặc iPad cùng tài khoản iCloud thì tai thỏ báo và lưu vào Bộ nhớ tạm. Chuột phải một link để gửi sang iPhone hoặc iPad.",
                                           "Copy on an iPhone or iPad on the same iCloud account and the notch tells you and saves it to Clipboard. Right-click a link to send it to your iPhone or iPad.")),
            ("magnifyingglass", L("Gõ để tìm, không cần gõ dấu. Hàng nút phía trên lọc theo loại (Link, Code, Ảnh, Màu…) và theo app đã copy. Gõ @safari cũng lọc theo app.",
                                 "Type to search. The buttons on top filter by type (Link, Code, Image, Color…) and by the app you copied from. Typing @safari works too.")),
            ("arrow.up.left.and.arrow.down.right", L("Nút ⤢ hoặc ⌃⇧L mở bảng lớn: một cửa sổ chứa hết Bộ nhớ tạm và Kệ file, kéo to nhỏ tuỳ ý.",
                                                    "The ⤢ button or ⌃⇧L opens the big board: a resizable window with your whole clipboard and shelf.")),
            ("tag", L("Chuột phải rồi chọn Đặt tên để đặt tên cho một mục. Tên hiện dưới thẻ và tìm được.",
                     "Right-click and choose Name to label an item. The name shows on the card and can be searched.")),
            ("pin", L("Bấm ghim để giữ lại lâu dài và xếp vào các nhóm ghim riêng. ⌃⇧V mở bảng nổi cạnh con trỏ để chọn và dán thẳng. Mã xác thực được nhận ra sẵn, chữ trong ảnh cũng tìm được.",
                     "Pin an item to keep it for good and sort pins into your own groups. ⌃⇧V opens a floating panel next to your pointer to pick and paste at once. Verification codes are spotted for you, and text inside images is searchable.")),
            ("contextualmenu.and.cursorarrow", L("Chuột phải: sửa nhanh chữ (viết hoa, bỏ dấu, bỏ dòng trống…), copy mã màu HEX / RGB / HSL, mở link, dịch.",
                                                "Right-click: quick text fixes (case, remove accents, blank lines…), copy colors as HEX / RGB / HSL, open links, translate.")),
            ("square.stack.3d.up", L("Copy liên tục: nhấn ⌃ hai lần (hoặc nút chồng giấy), copy nhiều thứ, rồi mỗi lần ⌘V dán một thứ theo đúng thứ tự. Nhấn ⌃ hai lần nữa để tắt. Dán hết là tự tắt.",
                                    "Paste Stack: press ⌃ twice (or the stack button), copy several things, then each ⌘V pastes the next one in order. Press ⌃ twice again to stop. It stops by itself after the last one.")),
            ("lock.fill", L("Riêng tư: kéo thẻ thả vào nút Riêng tư (hoặc chuột phải rồi chọn Chuyển vào Riêng tư). Muốn xem thì mở khoá bằng vân tay hoặc mật khẩu máy. Nó tự khoá lại sau 3 phút, khi máy ngủ hoặc khoá màn hình.",
                           "Private: drag a card onto the Private button (or right-click and choose Move to Private). Unlock with Touch ID or your Mac password to see it. It locks again after 3 minutes, on sleep or screen lock.")),
            ("rectangle.dashed", L("Chọn nhiều thẻ: kéo khung ở chỗ trống, ⌘ bấm để thêm hay bớt, ⇧ bấm để chọn một dãy, ⌘A chọn hết. Rồi copy gộp, Copy liên tục, ghim, cất vào Riêng tư hoặc xoá cả nhóm. Esc để bỏ chọn.",
                                  "Select several cards: drag a box in empty space, ⌘-click to add or remove, ⇧-click for a range, ⌘A for all. Then copy them together, Paste Stack them, pin, move to Private or delete at once. Esc clears.")),
            ("lock", L("Mật khẩu copy từ app quản lý mật khẩu không bao giờ được lưu. Có thể thêm app khác không muốn ghi trong Cài đặt.",
                      "Passwords from password managers are never saved. You can add other apps to ignore in Settings.")),
        ]
        case .capture: return [
            ("crop", L("Chụp vùng (⌃⇧A): kéo để chọn vùng, có kính lúp phóng to 8 lần. Bấm Space để chọn cả một cửa sổ. Bấm Tab hoặc phím 1–4 để đổi chế độ ngay lúc đang kéo: chụp ảnh, chụp chữ, dịch, chú thích.",
                       "Region capture (⌃⇧A): drag to pick an area, with an 8× magnifier. Press Space to pick a whole window. Press Tab or 1–4 to change mode while dragging: capture, copy text, translate, annotate.")),
            ("arrow.up.and.down.text.horizontal", L("Chụp cuộn trang (⌃⇧S): khoanh một trang web hay tài liệu dài rồi cuộn xuống, hoặc bấm Tự cuộn. Ảnh được ghép liền, phần đầu và cuối lặp lại được bỏ đi.",
                                                    "Scrolling capture (⌃⇧S): select a long web page or document and scroll down, or click Auto-Scroll. The pieces are joined into one image and repeated headers and footers are removed.")),
            ("macwindow.badge.plus", L("Chụp cửa sổ (⌃⇧W) hoặc toàn màn hình, có thể hẹn 3 hoặc 5 giây. Tai thỏ không bị chụp vào ảnh.",
                                       "Window capture (⌃⇧W) or full screen, with a 3 or 5 second timer. Super Notch never appears in your captures.")),
            ("pencil.and.outline", L("Trình chỉnh sửa có mũi tên, khung, số thứ tự, làm mờ (ô vuông, mờ mịn hoặc che đen), nhấn sáng một vùng, cắt ảnh và thêm nền đẹp. Nút Tự che tự tìm và che email, số điện thoại, số thẻ, khoá API, số căn cước.",
                                     "The editor has arrows, shapes, numbered steps, blur (pixelate, smooth or blackout), a spotlight, crop and pretty backgrounds. The Smart Redact button finds and hides emails, phone numbers, card numbers, API keys and ID numbers for you.")),
            ("ruler", L("Đo kích thước trên màn hình: bấm nút Đo trong mục Chụp & Quay rồi rê chuột để đo khoảng cách giữa các thành phần theo pixel. Cuộn để chỉnh độ nhạy, phím mũi tên dịch từng pixel, bấm hoặc nhấn C để copy chiều rộng × chiều cao.",
                      "Measure on screen: click Measure in the Capture section, then move the pointer to measure the gap between things in pixels. Scroll to tune sensitivity, arrow keys nudge by one pixel, click or press C to copy width × height.")),
            ("text.viewfinder", L("Chụp chữ (⌃⇧O): khoanh một vùng, chữ tiếng Việt hoặc tiếng Anh trong đó được copy vào Bộ nhớ tạm.",
                                  "Copy text (⌃⇧O): select an area and the Vietnamese or English text inside it is copied to Clipboard.")),
            ("eyedropper.halffull", L("Lấy màu: bấm một điểm bất kỳ trên màn hình, mã màu HEX được copy ngay vào Bộ nhớ tạm.",
                                     "Color picker: click any point on screen and its HEX code is copied to Clipboard.")),
            ("record.circle", L("Quay màn hình (⌃⇧R): quay toàn màn hình, một vùng hoặc một cửa sổ, kèm tiếng của máy và micro.",
                                "Screen recording (⌃⇧R): record the full screen, an area or a window, with your Mac's sound and microphone.")),
            ("person.crop.circle", L("Hình webcam nổi kéo đi đâu cũng được, có hiệu ứng khi bấm chuột và hiện phím đang bấm. Tạm dừng hoặc Dừng ngay trên hai bên tai thỏ.",
                                     "A floating webcam bubble you can drag anywhere, a ripple on every click and the keys you press. Pause or Stop right on the notch.")),
            ("scissors", L("Quay xong: cắt đầu cuối, bật tự phóng to theo chỗ bạn bấm, thêm nền đẹp rồi xuất MP4 hoặc ảnh GIF động.",
                           "After recording: trim the start and end, turn on auto-zoom that follows your clicks, add a pretty backdrop, then export MP4 or an animated GIF.")),
        ]
        case .notes: return [
            ("arrow.triangle.2.circlepath", L("Ghi chú tự đồng bộ hai chiều với app Notes: tạo, sửa hay xoá ở đâu thì cả hai nơi đều cập nhật.",
                                              "Notes sync both ways with the Notes app: create, edit or delete in either place and both stay up to date.")),
            ("pencil.line", L("Bấm vào một ghi chú trong mục Gần đây để sửa ngay. Bấm nút thùng rác (hoặc chuột phải) để xoá, ở Notes cũng xoá theo.",
                              "Click a note under Recent to edit it. Click the trash icon (or right-click) to delete it, and it is deleted in Notes too.")),
            ("folder", L("Chọn thư mục đồng bộ: Super Notch (mặc định), Tất cả thư mục hoặc một thư mục bất kỳ trong Notes.",
                         "Choose which Notes folder to sync: Super Notch (default), All Folders or any folder you pick.")),
            ("command", L("Enter để xuống dòng. ⌘ Enter hoặc ⌘ S để lưu ngay. Nút ⤢ mở trình sửa lớn có ô tìm kiếm.",
                          "Enter adds a new line. ⌘ Enter or ⌘ S saves. The ⤢ button opens a large editor with search.")),
            ("calendar", L("Mục con Lịch & Việc đồng bộ với app Lịch và Lời nhắc của Mac. Xem lịch hôm nay và ngày mai, được báo trước giờ họp kèm nút Vào họp (Zoom, Meet, Teams). Thêm việc nhanh bằng câu thường ngày như \"gọi khách 14h30 ngày mai !!\".",
                          "The Calendar & Tasks tab syncs with your Mac's Calendar and Reminders. See today and tomorrow, and get a heads-up before a meeting with a Join button (Zoom, Meet, Teams). Add tasks in plain words like \"call client 2:30pm tomorrow !!\".")),
            ("lock.shield", L("Ghi chú khoá mật khẩu hoặc có ảnh, tệp đính kèm chỉ xem được để không mất dữ liệu. Bấm Mở trong Notes để sửa.",
                              "Locked notes, or notes with pictures or attachments, are view-only so nothing gets lost. Click Open in Notes to edit them.")),
        ]
        case .translate: return [
            ("character.cursor.ibeam", L("Bôi đen chữ ở app bất kỳ rồi bấm ⌃⇧5: tai thỏ hiện bản dịch. Chữ Việt dịch sang Anh, chữ khác dịch sang Việt.",
                                        "Select text in any app and press ⌃⇧5. Vietnamese goes to English, everything else to Vietnamese.")),
            ("arrow.left.arrow.right", L("Thay chỗ chọn: đưa bản dịch vào đúng chỗ vừa bôi đen. Sao chép: copy bản dịch.",
                                        "Replace puts the translation where your selection was. Copy copies it.")),
            ("hand.raised", L("Đọc chữ đang bôi đen cần quyền Trợ năng: Cài đặt hệ thống → Quyền riêng tư & Bảo mật → Trợ năng → Super Notch.",
                             "Reading the selection needs Accessibility: System Settings → Privacy & Security → Accessibility → Super Notch.")),
            ("book.closed", L("Mục con Từ điển và Tiền tệ: tra từ bằng Từ điển có sẵn của Mac, nghe đọc to, đổi hơn 160 loại tiền (VNĐ, USD, EUR, JPY…). Bật Trợ lý nổi cạnh chữ bôi đen trong Cài đặt.",
                             "The Dictionary and Currency tabs: look up words in the Mac's own dictionary, hear them read aloud, and convert 160+ currencies (VND, USD, EUR, JPY…). Turn on the floating helper next to selected text in Settings.")),
            ("globe", L("Dịch ngay trên máy bằng bộ dịch có sẵn của Mac (cần macOS 15 trở lên). Lần đầu có thể cần tải gói ngôn ngữ: Cài đặt → Chung → Ngôn ngữ & Vùng → Ngôn ngữ dịch.",
                       "Translation runs on your Mac with its built-in translator (needs macOS 15 or later). The first time you may need to download languages: Settings → General → Language & Region → Translation Languages.")),
        ]
        case .timer: return [
            ("stopwatch", L("Mục Tập trung có bấm giờ, đếm ngược, Pomodoro (làm 25 phút, nghỉ 5 hoặc 15 phút, gắn với việc cần làm) và nhắc nghỉ mắt 20-20-20. Nhắc nghỉ mắt tự hoãn khi bạn đang họp, xem video toàn màn hình hoặc đang gõ.",
                           "The Focus section has a stopwatch, a countdown, Pomodoro (25 minutes of work, 5 or 15 off, tied to a task) and 20-20-20 eye-break reminders. Eye breaks wait while you are in a call, watching full-screen video or typing.")),
            ("cup.and.saucer.fill", L("Giữ thức: chọn từ 15 phút đến 12 giờ, hoặc không giới hạn, để Mac không tự ngủ. Tự dừng khi pin dưới 10% hoặc khi bạn cho Mac ngủ.",
                                      "Keep Awake: pick 15 minutes to 12 hours, or no limit, so your Mac does not fall asleep. It stops by itself below 10% battery or when you put the Mac to sleep.")),
            ("rectangle.split.3x1", L("Đang chạy thì thời gian hẹn giờ hoặc giữ thức hiện gọn hai bên tai thỏ.",
                                     "While running, the timer or Keep Awake time shows beside the notch.")),
            ("bell", L("Hết giờ đếm ngược thì có thông báo thả xuống kèm tiếng chuông.",
                      "When a countdown ends, an alert drops down with a chime.")),
        ]
        case .windows: return [
            ("macwindow.on.rectangle", L("Xếp cửa sổ (⌃⇧7): kéo một cửa sổ chạm vào tai thỏ và giữ khoảng một phần tư giây, khay 16 kiểu xếp sẽ hiện ra (có cả Sang màn hình kế bên). Thả vào ô muốn xếp. Thả ra ngoài ô thì cửa sổ ở nguyên chỗ bạn thả.",
                                         "Windows (⌃⇧7): drag a window onto the notch and hold for a moment and a tray of 16 layouts appears (including Next Display). Drop it on the layout you want. Drop outside a layout and the window stays where you left it.")),
            ("square.grid.2x2", L("Hoặc dùng hai hàng nút bên trái và bên phải để xếp một hay nhiều cửa sổ cùng lúc.",
                                 "Or use the left and right button grids to arrange one or several windows at once.")),
            ("arrow.uturn.backward", L("Trả lại: đưa các cửa sổ vừa chỉnh về đúng chỗ cũ. Thu nhỏ: cất cửa sổ đang dùng xuống Dock.",
                                      "Restore puts the windows you just moved back. Minimize sends the current window to the Dock.")),
            ("hand.raised", L("Chỉnh cửa sổ cần quyền Trợ năng (Cài đặt hệ thống → Quyền riêng tư & Bảo mật → Trợ năng).",
                             "Window controls need Accessibility access (System Settings → Privacy & Security → Accessibility).")),
        ]
        case .display: return [
            ("sun.max", L("Màn hình (⌃⇧8): chỉnh độ sáng màn hình Mac. Với màn hình rời (USB-C, HDMI, DisplayPort) chỉnh được cả độ sáng, loa, độ tương phản và cổng vào. Phím chỉnh sáng trên bàn phím cũng điều khiển được màn hình rời.",
                         "Display (⌃⇧8): adjust your Mac's brightness. External monitors (USB-C, HDMI, DisplayPort) also get brightness, volume, contrast and input. The brightness keys on your keyboard work on external monitors too.")),
            ("moon.stars.fill", L("Bảo vệ mắt: giảm sáng sâu hơn mức thấp nhất của macOS, bật Night Shift, True Tone hoặc lớp màu ấm. Các lớp này không lọt vào ảnh chụp hay video quay màn hình.",
                                  "Eye care: dim below the lowest macOS level, turn on Night Shift, True Tone or a warm tint. These never show up in screenshots or recordings.")),
            ("sparkles.tv", L("Độ phân giải và tần số quét: đổi nhanh độ phân giải, tần số quét (120Hz, 60Hz…), xoay màn hình 0° đến 270° và bật tắt chiếu gương.",
                              "Resolution and refresh rate: switch resolution and refresh rate (120Hz, 60Hz…), rotate from 0° to 270° and turn mirroring on or off.")),
            ("pip.fill", L("Màn hình ảo: tạo màn hình ảo (1080p, 1440p, 4K, 16:10, 21:9). Cửa sổ xem trước: mở một cửa sổ nổi xem trực tiếp bất kỳ màn hình nào.",
                           "Virtual displays: create one (1080p, 1440p, 4K, 16:10, 21:9). Preview window: open a floating window that shows any screen live.")),
        ]
        case .system: return [
            ("gauge.with.dots.needle.33percent", L("Xem pin Mac chi tiết (công suất, nhiệt độ, sức khoẻ pin, số lần sạc), CPU, RAM và tốc độ mạng.",
                                                  "See detailed Mac battery info (watts, temperature, health, charge cycles), CPU, memory and network speed.")),
            ("airpodspro", L("Theo dõi % pin các thiết bị Bluetooth đang kết nối và các app đang tốn nhiều điện.",
                            "Track battery levels of connected Bluetooth devices and the apps using the most power.")),
            ("bolt.shield", L("Bật Chế độ nguồn điện thấp, đặt giới hạn sạc từ 80% đến 100% và xem biểu đồ pin 14 ngày.",
                              "Turn on Low Power Mode, set a charge limit from 80% to 100% and view 14-day battery charts.")),
        ]
        case .cleaner: return [
            ("sparkles", L("Rác hệ thống (⌃⇧0): quét bộ nhớ đệm an toàn, bỏ qua app đang mở và không đụng vào dữ liệu cá nhân. Mặc định chỉ đưa vào Thùng rác, chưa xoá hẳn.",
                           "System junk (⌃⇧0): safely scans caches, skips running apps and leaves your personal data alone. By default items only go to the Trash, they are not deleted for good.")),
            ("shippingbox", L("Gỡ sạch và Đặt lại app: Đặt lại thì giữ app, Gỡ sạch thì xoá cả file thừa. Kéo app vào Thùng rác trong Finder, tai thỏ cũng báo nếu còn file thừa.",
                              "Uninstall and Reset: Reset keeps the app, Uninstall also removes leftover files. If you drag an app to the Trash in Finder, the notch warns you about leftovers.")),
            ("doc.text.magnifyingglass", L("File lớn và cũ: lọc Video, Bộ cài, File nén và xem nhanh trước khi xoá. Mục khởi động: tìm mục bị bỏ quên. Có thêm 6 việc bảo trì an toàn.",
                                           "Large and old files: filter Videos, Installers and Archives and preview before deleting. Startup items: find forgotten ones. Plus 6 safe maintenance tasks.")),
            ("keyboard", L("Lau bàn phím: khoá mọi phím trong 2 phút (bấm Esc 5 lần để mở sớm; nút nguồn và Touch ID không bị khoá). Cần quyền Trợ năng.",
                          "Clean Keyboard: locks every key for 2 minutes (press Esc 5 times to unlock early; the power button and Touch ID stay on). Needs Accessibility.")),
        ]
        case .alerts: return [
            ("airpodspro", L("Kết nối Bluetooth: tự nhận ra AirPods, Beats, chuột, bàn phím và hiện % pin ngay trên tai thỏ.",
                            "Bluetooth connected: spots AirPods, Beats, mice and keyboards and shows their battery on the notch.")),
            ("bolt.fill", L("Mọi thông báo (đã copy ⌘C, cắt hoặc dán file ⌘X / ⌘V, cắm hoặc rút sạc, pin yếu, đạt mức sạc) đều hiện cùng một kiểu dưới tai thỏ.",
                           "All alerts (⌘C copied, ⌘X / ⌘V file move, plug or unplug, low battery, charge level reached) share one look under the notch.")),
            ("iphone.and.arrow.forward", L("Copy từ iPhone hoặc iPad, dùng Camera iPhone, Sidecar, Phản chiếu iPhone hay chuyển việc Handoff trên Dock đều hiện thông báo trên tai thỏ.",
                                           "Copying from an iPhone or iPad, Continuity Camera, Sidecar, iPhone Mirroring and Handoff in the Dock all show a banner on the notch.")),
            ("sparkles", L("Tuỳ chỉnh mức cảnh báo, âm thanh, viền sáng cạnh màn hình và tự đóng thông báo pin mặc định của macOS ở Cài đặt → Cảnh báo.",
                          "Customize alert levels, sounds, the screen edge glow and auto-closing of macOS battery alerts in Settings → Alerts.")),
            ("wifi.slash", L("Mất mạng hơn vài giây thì báo, có mạng lại cũng báo. Wi-Fi chập chờn chốc lát thì không báo.",
                            "Losing the internet for more than a few seconds drops an alert, and so does getting it back. A brief Wi-Fi blip does not.")),
            ("waveform", L("App đang ghi âm (Ghi âm, QuickTime…) thì tai thỏ hiện sóng âm và thời gian. Sóng âm cần quyền micro.",
                          "When an app records audio (Voice Memos, QuickTime…), the notch shows a sound wave and the time. The wave needs microphone access.")),
            ("arrow.down.circle", L("Đang tải file bằng Safari, Chrome hoặc nhận AirDrop vào thư mục Tải về thì hai bên tai thỏ hiện % và tốc độ.",
                                   "Downloading with Safari or Chrome, or receiving AirDrop into Downloads, shows % and speed beside the notch.")),
            ("switch.2", L("Bật hoặc tắt từng loại trong Cài đặt.", "Turn each one on or off in Settings.")),
        ]
        }
    }

    /// "1 Kệ file, 2 Bộ nhớ tạm, …, 0 Dọn dẹp": lấy thẳng từ tên mục nên không bao giờ lệch khi đổi tên.
    private static var shortcutList: String {
        Tab.permanentTabs.enumerated()
            .map { "\($0.offset == 9 ? 0 : $0.offset + 1) \($0.element.title)" }
            .joined(separator: ", ")
    }
}

@MainActor
final class TipsRouter: ObservableObject {
    static let shared = TipsRouter()
    @Published var topic: TipTopic = .start
}

struct TipsView: View {
    @ObservedObject private var router = TipsRouter.shared
    @ObservedObject private var perms = PermissionCenter.shared
    /// Theo dõi để tiêu đề "· Đang tắt" + nút Bật tự cập nhật khi bật / tắt khối.
    @ObservedObject private var features = FeatureCenter.shared

    var body: some View {
        VStack(spacing: 14) {
            Text(L("Mẹo dùng Super Notch", "Super Notch Tips")).font(.system(size: 22, weight: .bold, design: .rounded))

            if !perms.accessibilityTrusted {
                HStack(spacing: 10) {
                    Image(systemName: "hand.raised.fill").foregroundStyle(.orange)
                    Text(L("Cấp quyền Trợ năng để dùng ⌘X/⌘V di chuyển file, Dịch nhanh, Xếp cửa sổ và Paste Stack: Cài đặt hệ thống → Quyền riêng tư & Bảo mật → Trợ năng → Super Notch.",
                           "Grant Accessibility for ⌘X/⌘V file moves, Quick Translate, Windows & Paste Stack: System Settings → Privacy & Security → Accessibility → Super Notch."))
                        .font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button {
                        Access.grant(collapseNotch: false)
                    } label: {
                        Label(L("Mở Cài đặt Trợ năng", "Open Accessibility"), systemImage: "lock.open")
                    }
                    .glassButton(prominent: true)
                }
                .padding(12)
                .softCard(cornerRadius: 14)
            }

            VStack(spacing: 6) {
                let firstRow = Array(TipTopic.allCases.prefix(7))
                let secondRow = Array(TipTopic.allCases.dropFirst(7))
                ForEach([firstRow, secondRow], id: \.first) { row in
                    HStack(spacing: 6) {
                        ForEach(row) { t in
                            let selected = router.topic == t
                            let topicOff = t.offFeature(enabled: features.enabled) != nil
                            Button {
                                router.topic = t
                            } label: {
                                VStack(spacing: 3) {
                                    Image(systemName: t.symbol).font(.system(size: 14, weight: .semibold))
                                    Text(t.title).font(.system(size: 10.5, weight: .medium)).lineLimit(1).fixedSize()
                                }
                                .padding(.horizontal, 9)
                                .frame(minWidth: 70)
                                .frame(height: 44)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(selected ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.05)))
                                .foregroundStyle(selected ? Color.accentColor : Color.primary.opacity(topicOff ? 0.4 : 0.75))
                                .contentShape(RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(HoverPlain())
                            .accessibilityLabel(t.title)
                            // Chip mờ đi khi khối tắt: VoiceOver đọc thêm "Đang tắt".
                            .accessibilityValue(topicOff ? L("Đang tắt", "Off") : "")
                        }
                    }
                }
            }

            VStack(spacing: 0) {
                topicHeader
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(router.topic.tips.enumerated()), id: \.offset) { _, tip in
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: tip.0)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Color.accentColor)
                                    .frame(width: 22)
                                Text(tip.1)
                                    .font(.system(size: 13))
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                        }
                    }
                    .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 16)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 220, maxHeight: .infinity, alignment: .topLeading)
            .softCard()

            HStack(spacing: 12) {
                Text(L("Mở lại bất cứ lúc nào: nút ⋯ trên tai thỏ → Mẹo dùng mục này, hoặc Cài đặt → Thông tin & Cập nhật → Mẹo dùng.",
                       "Open again anytime: the ⋯ button in the notch → Tips for this tab, or Settings → About & Updates → Tips."))
                    .noteText().multilineTextAlignment(.leading)
                Button {
                    AppDelegate.shared?.showWelcome()
                } label: {
                    Label(L("Xem lại màn chào", "Show welcome again"), systemImage: "hand.wave")
                }
                .glassButton()
            }
        }
        .padding(.horizontal, 26).padding(.top, 40).padding(.bottom, 22)
        .frame(minWidth: 660, maxWidth: .infinity, minHeight: 460, maxHeight: .infinity)
        .onAppear { perms.setInteractiveMonitoring(true) }
        .onDisappear { perms.setInteractiveMonitoring(false) }
    }

    /// Tiêu đề phần mẹo. Khối của chủ đề đang tắt thì thêm "· Đang tắt" và nút Bật (bật ngay, không mở Cài đặt).
    private var topicHeader: some View {
        let t = router.topic
        let off = t.offFeature(enabled: features.enabled)
        return HStack(spacing: 8) {
            Image(systemName: t.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(off == nil ? Color.accentColor : Color.secondary)
            Text(t.title)
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1).fixedSize()
            if off != nil {
                Text(L("· Đang tắt", "· Off"))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1).fixedSize()
            }
            Spacer(minLength: 8)
            if let f = off {
                Button(L("Bật", "Turn on")) {
                    // Tiêu đề đã tự chuyển động (`.animation(HoverAnim.micro, value: off != nil)` bên dưới).
                    FeatureCenter.shared.set(f, enabled: true)
                }
                .glassButton()
                .lineLimit(1).fixedSize()
                .help(L("Bật lại \(f.title)", "Turn \(f.title) back on"))
            }
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 8)
        .animation(HoverAnim.micro, value: off != nil)
    }
}

// MARK: - Giới thiệu

struct AboutView: View {
    var body: some View {
        VStack(spacing: 12) {
            AppIconView(size: 96)
            Text("Super Notch").font(.system(size: 26, weight: .bold, design: .rounded))
            Text(L("Phiên bản", "Version") + " \(AppInfo.version)")
                .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            Text(L("Biến tai thỏ MacBook thành trung tâm tiện ích: nhạc, kệ file, bộ nhớ tạm, chụp & quay màn hình, dịch nhanh, ghi chú, hẹn giờ, xếp cửa sổ, điều chỉnh màn hình, pin và dọn dẹp hệ thống.",
                   "Turns your MacBook notch into a complete hub: music, file shelf, clipboard, screenshot & screen recording, quick translate, notes, timer, window snapping, display control, battery and system cleaner."))
                .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 10) {
                Text(L("Tác giả: \(AppInfo.authorName)", "Author: \(AppInfo.authorName)"))
                    .font(.system(size: 13, weight: .semibold))
                GlassGroup(spacing: 10) {
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            link(AppInfo.phone, "phone.fill", URL(string: "tel:\(AppInfo.phone)")!)
                            link("GitHub", "chevron.left.forwardslash.chevron.right", AppInfo.repoURL)
                        }
                        link(AppInfo.email, "envelope.fill", URL(string: "mailto:\(AppInfo.email)")!)
                    }
                }
            }
            .padding(16).frame(maxWidth: .infinity).softCard().padding(.top, 6)

            Text(L("Miễn phí · Mã nguồn mở (MIT)", "Free · Open source (MIT)")).noteText().padding(.top, 2)
        }
        .panelStyle()
    }

    private func link(_ title: String, _ symbol: String, _ url: URL) -> some View {
        Button {
            NSWorkspace.shared.open(url)
        } label: {
            Label(title, systemImage: symbol).font(.system(size: 12, weight: .medium))
        }
        .glassButton(fullWidth: true).controlSize(.large)
    }
}

// MARK: - Báo lỗi

enum BugReport {
    @MainActor
    static var log: String { Diag.lines.isEmpty ? L("(chưa có nhật ký)", "(no log yet)") : Diag.lines.joined(separator: "\n") }

    @MainActor
    static var template: String {
        L("Mô tả lỗi:", "What happened:") + "\n\n\n"
            + L("Các bước để gặp lỗi:", "Steps to reproduce:") + "\n1. \n2. \n\n"
            + "---\n" + AppInfo.diagnostics + "\n\n" + L("Nhật ký:", "Log:") + "\n" + log
    }

    @MainActor
    static var emailURL: URL? {
        var c = URLComponents()
        c.scheme = "mailto"
        c.path = AppInfo.email
        c.queryItems = [
            URLQueryItem(name: "subject", value: "[Super Notch \(AppInfo.version)] " + L("Báo lỗi", "Bug report")),
            URLQueryItem(name: "body", value: template),
        ]
        return c.url
    }

    @MainActor
    static var githubURL: URL? {
        var c = URLComponents(string: "\(AppInfo.repoURL.absoluteString)/issues/new")
        c?.queryItems = [
            URLQueryItem(name: "title", value: L("Báo lỗi: ", "Bug: ")),
            URLQueryItem(name: "body", value: template),
        ]
        return c?.url
    }
}

struct BugReportView: View {
    private var info: String { AppInfo.diagnostics }
    @State private var copied = false

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "ladybug.fill").font(.system(size: 32, weight: .semibold)).foregroundStyle(.orange)
            Text(L("Báo lỗi", "Report a bug")).font(.system(size: 22, weight: .bold, design: .rounded))
            Text(L("Gặp lỗi hay có gì chưa ổn? Bạn mô tả giúp mình nha, mình sẽ sửa ở bản sau.",
                   "Found a bug or something off? Tell me what happened and I'll fix it in the next version."))
                .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 6) {
                Text(L("Thông tin gửi kèm", "Info included")).font(.system(size: 11, weight: .semibold))
                Text(info).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Text(L("Gồm phiên bản app, macOS, loại chip, quyền micro và nhật ký chẩn đoán gần nhất (tên app đang phát nhạc hoặc ghi âm, tên tai nghe). Không có thông tin cá nhân nào khác.",
                       "App version, macOS, chip, microphone permission and the recent diagnostic log (names of apps playing or recording, headphone name). No other personal information."))
                    .noteText().padding(.top, 2)
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).softCard(cornerRadius: 16)

            GlassGroup(spacing: 10) {
                VStack(spacing: 10) {
                    Button {
                        if let url = BugReport.emailURL { NSWorkspace.shared.open(url) }
                    } label: {
                        Label(L("Gửi qua email", "Send by email"), systemImage: "envelope.fill")
                            .font(.system(size: 13, weight: .semibold)).padding(.vertical, 4)
                    }
                    .glassButton(prominent: true, fullWidth: true).controlSize(.large)

                    HStack(spacing: 10) {
                        Button {
                            if let url = BugReport.githubURL { NSWorkspace.shared.open(url) }
                        } label: {
                            Text(L("Báo trên GitHub", "Report on GitHub"))
                        }
                        .glassButton(fullWidth: true)

                        Button {
                            let pb = NSPasteboard.general
                            pb.clearContents()
                            pb.setString(info + "\n\n" + BugReport.log, forType: .string)
                            ClipboardWatcher.shared?.ignore(pb.changeCount)
                            copied = true
                        } label: {
                            Text(copied ? L("Đã sao chép", "Copied") : L("Sao chép kèm nhật ký", "Copy with log"))
                        }
                        .glassButton(fullWidth: true)
                    }
                    .font(.system(size: 12)).controlSize(.large)
                }
            }
        }
        .padding(.horizontal, 26).padding(.top, 40).padding(.bottom, 22)
        .frame(minWidth: 500, maxWidth: .infinity, minHeight: 400, maxHeight: .infinity)
        .onAppear { copied = false }
    }
}

// MARK: - Cập nhật

/// Kiểm tra chữ ký gói cập nhật. Khoá bí mật tương ứng nằm trong secret SUPERNOTCH_SIGNING.
enum UpdateSecurity {
    /// Khoá công khai ed25519 của gói cập nhật. Khoá bí mật nằm trong secret SUPERNOTCH_SIGNING của GitHub
    /// (bản sao ở Keychain: "Super Notch release signing (SUPERNOTCH_SIGNING)"). Đổi khoá là bản cũ không tự cài được bản mới.
    static let publicKeyBase64 = "k5uehSWPHdeB115NpmtoGB3xrnx/UD7rowHWVvKKYbM="

    static func verify(_ data: Data, signature: Data) -> Bool {
        guard !publicKeyBase64.isEmpty,
              let raw = Data(base64Encoded: publicKeyBase64),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else { return false }
        return key.isValidSignature(signature, for: data)
    }

    static func currentRequirement() -> SecRequirement? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var req: SecRequirement?
        guard SecCodeCopyDesignatedRequirement(staticCode, [], &req) == errSecSuccess else { return nil }
        return req
    }

    static let currentIsAdHoc: Bool = {
        guard let req = currentRequirement() else { return true }
        var text: CFString?
        SecRequirementCopyString(req, [], &text)
        return (text as String?)?.contains("cdhash") ?? true
    }()

    static let developerIDRequirement: SecRequirement? = {
        let text = "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists "
            + "and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
        var req: SecRequirement?
        guard SecRequirementCreateWithString(text as CFString, [], &req) == errSecSuccess else { return nil }
        return req
    }()

    static func newAppIsTrusted(_ url: URL) -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        if currentIsAdHoc { return SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess }
        if let same = currentRequirement(), SecStaticCodeCheckValidity(code, flags, same) == errSecSuccess { return true }
        if let devID = developerIDRequirement, SecStaticCodeCheckValidity(code, flags, devID) == errSecSuccess { return true }
        return false
    }
}

enum UpdateError: Error {
    case missingPackage, badSignature, badApp, notWritable, failed(String)

    var message: String {
        switch self {
        case .missingPackage:
            return L("Bản này chưa có gói tự cập nhật. Bạn tải thủ công giúp mình nha.",
                     "This version has no auto-update package. Please download it manually.")
        case .badSignature:
            return L("Gói tải về không đúng chữ ký hợp lệ nên Super Notch không cài.",
                     "The downloaded package doesn't have a valid signature, so Super Notch won't install it.")
        case .badApp:
            return L("App trong gói cập nhật không hợp lệ nên Super Notch không cài.",
                     "The app inside the update package isn't valid, so Super Notch won't install it.")
        case .notWritable:
            return L("Super Notch chỉ tự cập nhật được khi nằm trong thư mục Applications. Bạn kéo Super Notch vào Applications rồi thử lại nha.",
                     "Super Notch can only update itself from the Applications folder. Move it there and try again.")
        case .failed(let detail):
            return L("Có lỗi khi cập nhật: ", "Update failed: ") + detail
        }
    }
}

@MainActor
final class Updater: ObservableObject {
    struct Asset: Decodable, Equatable {
        let name: String
        let browser_download_url: URL
    }

    struct Release: Decodable, Equatable {
        let tag_name: String
        let html_url: URL
        let body: String?
        let assets: [Asset]

        var version: String { tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV ")) }
        var notes: String { body ?? "" }
        var zipURL: URL? { assets.first { $0.name.hasSuffix(".zip") }?.browser_download_url }
        var sigURL: URL? { assets.first { $0.name.hasSuffix(".zip.sig") }?.browser_download_url }
        /// Ưu tiên gói mang số phiên bản (SuperNotch-X.Y.Z.dmg). Các bản đến 1.2.3 còn kèm SuperNotch.dmg cùng tên:
        /// Downloads còn SuperNotch.dmg cũ (nhất là khi đang mở) thì Safari tải xong mà không ghi được
        /// (NSURLErrorCannotMoveFile), người dùng mở ra lại là bản cũ.
        var dmgURL: URL? {
            let dmgs = assets.filter { $0.name.lowercased().hasSuffix(".dmg") }
            return (dmgs.first { $0.name.caseInsensitiveCompare("SuperNotch-\(version).dmg") == .orderedSame }
                ?? dmgs.first { $0.name.caseInsensitiveCompare("SuperNotch.dmg") != .orderedSame }
                ?? dmgs.first)?.browser_download_url
        }
        /// Chưa có .dmg (vừa phát hành, gói đang gắn) thì mở trang Release.
        var directDownloadURL: URL { dmgURL ?? html_url }
        var dmgFileName: String { dmgURL?.lastPathComponent ?? "SuperNotch-\(version).dmg" }
        var canAutoInstall: Bool { zipURL != nil && sigURL != nil && !UpdateSecurity.publicKeyBase64.isEmpty }
    }

    enum State: Equatable {
        case idle, checking, upToDate, failed
        case available(Release)
        case downloading(Release)
        case installing(Release)
        case installFailed(Release, String)
        case updated(from: String)
    }

    @Published private(set) var state: State = .idle
    var onChange: (@MainActor () -> Void)?
    var onFoundInBackground: (@MainActor (Release) -> Void)?

    var available: Release? {
        switch state {
        case let .available(r), let .installFailed(r, _): return r
        default: return nil
        }
    }

    var isBusy: Bool {
        switch state {
        case .checking, .downloading, .installing: return true
        default: return false
        }
    }

    func noteJustUpdated() -> Bool {
        guard let from = Prefs.justUpdatedFrom else { return false }
        Prefs.justUpdatedFrom = nil
        guard from != AppInfo.version else { return false }
        state = .updated(from: from)
        return true
    }

    func checkIfDue() {
        guard let interval = Prefs.updateFrequency.interval else { return }
        if let last = Prefs.lastUpdateCheck, Date().timeIntervalSince(last) < interval { return }
        check(background: true)
    }

    private var retryWork: DispatchWorkItem?
    private var retryCount = 0
    private var retryVersion = ""
    /// Bản mới tìm thấy gần nhất: lần hỏi lại bị lỗi mạng thì vẫn giữ để người dùng cài được.
    private var lastFound: Release?

    /// Hỏi lại sau 3 phút khi bản mới chưa có đủ gói cài (tối đa 6 lần cho mỗi bản, khỏi tốn lượt hỏi GitHub).
    /// Trả về false khi đã hết lượt chờ.
    @discardableResult
    private func scheduleRetry(for version: String) -> Bool {
        guard !version.isEmpty else { return false }
        if version != retryVersion { retryVersion = version; retryCount = 0 }
        guard retryCount < 6 else { return false }
        retryCount += 1
        retryWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.check(background: true) }
        }
        retryWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 180, execute: w)
        return true
    }

    func check(background: Bool = false) {
        if isBusy { return }
        if !background { state = .checking }
        Task { await run(background: background) }
    }

    private func fetchLatestRelease() async throws -> Release? {
        func request(_ url: URL) async throws -> (Data, HTTPURLResponse) {
            var req = URLRequest(url: url, timeoutInterval: 15)
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            req.setValue("SuperNotch/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            return (data, http)
        }
        let (data, http) = try await request(AppInfo.apiLatestRelease)
        if http.statusCode == 200 {
            return try JSONDecoder().decode(Release.self, from: data)
        }
        // Repo mới chưa có Release (hoặc chỉ có prerelease): /releases/latest trả 404.
        // Hỏi thêm /releases?per_page=1 để phân biệt "chưa có bản phát hành" với lỗi mạng / lỗi repo.
        if http.statusCode == 404 {
            let (listData, listHttp) = try await request(AppInfo.apiReleases)
            guard listHttp.statusCode == 200 else { throw URLError(.badServerResponse) }
            let list = try JSONDecoder().decode([Release].self, from: listData)
            return list.first
        }
        throw URLError(.badServerResponse)
    }

    private func run(background: Bool) async {
        do {
            if let rel = try await fetchLatestRelease(), Updater.isNewer(rel.version, than: AppInfo.version) {
                // Vừa bấm phát hành thì GitHub đã coi là bản mới nhất nhưng gói cài phải ~5 phút sau mới gắn vào.
                // Lúc đó chưa báo (kiểm tra nền) và hẹn hỏi lại, để không kẹt ở nút tải thủ công.
                // Hết lượt chờ mà vẫn thiếu gói (bản phát hành lỗi) thì vẫn báo, người dùng tải thủ công.
                // CI gắn .sig trước .zip, nên đã có .zip mà không có .sig là bản không ký: báo luôn, khỏi chờ.
                let waitingForAssets = rel.dmgURL == nil && rel.zipURL == nil
                if waitingForAssets {
                    if scheduleRetry(for: rel.version), background { return }
                } else {
                    Prefs.lastUpdateCheck = Date()
                }
                lastFound = rel
                // Chỉ bỏ qua khi đang báo đúng bản này; cài lỗi (.installFailed) thì lần kiểm tra sau thử lại.
                if background, case let .available(a) = state, a.version == rel.version, a.canAutoInstall == rel.canAutoInstall { return }
                state = .available(rel)
                onChange?()
                if background { onFoundInBackground?(rel) }
                return
            }
            Prefs.lastUpdateCheck = Date()
            lastFound = nil
            if !background { state = .upToDate }
        } catch {
            Diag.log("Kiểm tra cập nhật lỗi: \(error.localizedDescription)")
            if !background {
                // Đã biết có bản mới mà lần hỏi lại lỗi (mạng, giới hạn GitHub) thì giữ bản đó, không xoá dấu báo.
                if let r = lastFound { state = .available(r) } else { state = .failed }
            }
        }
        onChange?()
    }

    func install(_ rel: Release) {
        switch state {
        case .downloading, .installing: return
        default: break
        }
        // Đặt trạng thái ngay tại đây, không đợi Task: hai lần gọi liền nhau (vd chế độ tự cập nhật + bấm nút)
        // sẽ không chạy hai lượt cài song song, tranh nhau thay app.
        state = .downloading(rel)
        onChange?()
        Task { await performInstall(rel) }
    }

    private func performInstall(_ rel: Release) async {
        var unpackedTempRoot: URL?
        do {
            guard let zipURL = rel.zipURL, let sigURL = rel.sigURL else { throw UpdateError.missingPackage }
            let (zipData, zipResp) = try await URLSession.shared.data(from: zipURL)
            let (sigData, sigResp) = try await URLSession.shared.data(from: sigURL)
            guard (zipResp as? HTTPURLResponse)?.statusCode == 200,
                  (sigResp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let sigText = String(decoding: sigData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let signature = Data(base64Encoded: sigText),
                  UpdateSecurity.verify(zipData, signature: signature) else { throw UpdateError.badSignature }
            state = .installing(rel)
            let expectedBundleID = Bundle.main.bundleIdentifier
            let wantVersion = rel.version, runningVersion = AppInfo.version
            let (newApp, tempRoot, trusted) = try await Task.detached { () throws -> (URL, URL, Bool) in
                let (app, root) = try Installer.unpackWithRoot(zipData)
                let idOK = Installer.bundleID(of: app) == expectedBundleID
                // Chữ ký gói không gắn số phiên bản: bắt app trong gói đúng bản đang cài và mới hơn bản đang chạy,
                // để không cài lại được một gói cũ đã ký (hạ cấp).
                let version = Bundle(url: app)?.infoDictionary?["CFBundleShortVersionString"] as? String
                let versionOK = version == wantVersion && Updater.isNewer(wantVersion, than: runningVersion)
                let sigOK = idOK && versionOK && UpdateSecurity.newAppIsTrusted(app)
                return (app, root, sigOK)
            }.value
            unpackedTempRoot = tempRoot
            guard trusted else { throw UpdateError.badApp }
            try Installer.replaceAndRelaunch(with: newApp, tempRoot: tempRoot)
        } catch let e as UpdateError {
            if let unpackedTempRoot { try? FileManager.default.removeItem(at: unpackedTempRoot) }
            state = .installFailed(rel, e.message)
        } catch {
            if let unpackedTempRoot { try? FileManager.default.removeItem(at: unpackedTempRoot) }
            state = .installFailed(rel, UpdateError.failed(error.localizedDescription).message)
        }
        onChange?()
    }

    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}

enum Installer {
    static func unpackWithRoot(_ zipData: Data) throws -> (app: URL, root: URL) {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("SuperNotchUpdate-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        do {
            let zip = dir.appendingPathComponent("update.zip")
            try zipData.write(to: zip)
            let out = dir.appendingPathComponent("unpacked")
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            p.arguments = ["-x", "-k", zip.path, out.path]
            try p.run()
            p.waitUntilExit()
            guard p.terminationStatus == 0 else { throw UpdateError.failed("ditto \(p.terminationStatus)") }
            let app = out.appendingPathComponent("SuperNotch.app")
            guard fm.fileExists(atPath: app.path) else { throw UpdateError.badApp }
            return (app, dir)
        } catch {
            try? fm.removeItem(at: dir)
            throw error
        }
    }

    static func bundleID(of app: URL) -> String? { Bundle(url: app)?.bundleIdentifier }

    @MainActor
    static func replaceAndRelaunch(with newApp: URL, tempRoot: URL) throws {
        let fm = FileManager.default
        let current = Bundle.main.bundleURL
        let parent = current.deletingLastPathComponent()
        guard !current.path.contains("/AppTranslocation/"),
              fm.isWritableFile(atPath: parent.path),
              fm.isWritableFile(atPath: current.path) else { throw UpdateError.notWritable }
        Prefs.justUpdatedFrom = AppInfo.version
        let pid = ProcessInfo.processInfo.processIdentifier
        let script = """
        while /bin/kill -0 \(pid) 2>/dev/null; do /bin/sleep 0.2; done
        /bin/rm -rf "$1.old"
        if /bin/mv "$1" "$1.old"; then
          if /bin/mv "$2" "$1"; then /bin/rm -rf "$1.old" "$3"; else /bin/mv "$1.old" "$1"; fi
        fi
        /usr/bin/xattr -dr com.apple.quarantine "$1" 2>/dev/null
        /usr/bin/open "$1"
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script, "supernotch-update", current.path, newApp.path, tempRoot.path]
        do {
            try p.run()
        } catch {
            Prefs.justUpdatedFrom = nil
            throw UpdateError.failed(error.localizedDescription)
        }
        NSApp.terminate(nil)
    }
}

struct UpdateView: View {
    @ObservedObject var updater: Updater
    @AppStorage("updateFrequency") private var frequency: UpdateFrequency = .daily
    @AppStorage("updateMode") private var mode: UpdateMode = .ask

    var body: some View {
        VStack(spacing: 14) {
            AppIconView(size: 76)
            switch updater.state {
            case .idle:
                title(L("Kiểm tra cập nhật", "Check for updates"))
                Text("Super Notch \(AppInfo.version)").font(.system(size: 12)).foregroundStyle(.secondary)
                Button(L("Kiểm tra ngay", "Check now")) { updater.check() }.glassButton(prominent: true)
            case .checking:
                ProgressView().controlSize(.small)
                Text(L("Đang kiểm tra bản mới…", "Checking for updates…")).font(.system(size: 13)).foregroundStyle(.secondary)
            case .upToDate:
                Image(systemName: "checkmark.circle.fill").font(.system(size: 26, weight: .semibold)).foregroundStyle(.green)
                title(L("Bạn đang dùng bản mới nhất", "You're on the latest version"))
                Text("Super Notch \(AppInfo.version)").font(.system(size: 12)).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button(L("Kiểm tra lại", "Check again")) { updater.check() }.glassButton()
                    Button(L("Mở GitHub Releases", "Open GitHub Releases")) {
                        NSWorkspace.shared.open(AppInfo.repoURL.appendingPathComponent("releases"))
                    }.glassButton()
                }
            case .failed:
                title(L("Chưa kiểm tra được", "Couldn't check"))
                Text(L("Bạn kiểm tra kết nối mạng rồi thử lại nha.", "Check your internet connection and try again."))
                    .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button(L("Thử lại", "Try again")) { updater.check() }.glassButton().controlSize(.large)
            case let .available(rel):
                title(L("Có bản mới Super Notch \(rel.version)", "Super Notch \(rel.version) is available"))
                Text(L("Bạn đang dùng bản \(AppInfo.version)", "You're on version \(AppInfo.version)"))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                notesBox(rel.notes)
                actions(for: rel)
            case let .downloading(rel):
                ProgressView().controlSize(.small)
                title(L("Đang tải Super Notch \(rel.version)…", "Downloading Super Notch \(rel.version)…"))
            case let .installing(rel):
                ProgressView().controlSize(.small)
                title(L("Đang cài Super Notch \(rel.version)…", "Installing Super Notch \(rel.version)…"))
                Text(L("Super Notch sẽ tự đóng và mở lại trong vài giây.", "Super Notch will quit and reopen in a few seconds."))
                    .noteText().multilineTextAlignment(.center)
            case let .installFailed(rel, reason):
                title(L("Chưa cập nhật được", "Couldn't update"))
                Text(reason).font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                actions(for: rel)
            case let .updated(from):
                Image(systemName: "checkmark.seal.fill").font(.system(size: 26, weight: .semibold)).foregroundStyle(.green)
                title(L("Đã cập nhật lên Super Notch \(AppInfo.version)", "Updated to Super Notch \(AppInfo.version)"))
                Text(L("Từ bản \(from)", "From version \(from)")).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            settings
        }
        .panelStyle(width: 360)
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.system(size: 19, weight: .bold, design: .rounded))
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func notesBox(_ notes: String) -> some View {
        if !notes.isEmpty {
            ScrollView {
                Text(notes).font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            }
            .frame(maxHeight: 140).padding(14).softCard(cornerRadius: 16)
        }
    }

    @ViewBuilder
    private func actions(for rel: Updater.Release) -> some View {
        GlassGroup(spacing: 10) {
            VStack(spacing: 10) {
                if rel.canAutoInstall {
                    Button {
                        updater.install(rel)
                    } label: {
                        Label(L("Cập nhật ngay", "Update now"), systemImage: "arrow.down.circle.fill")
                            .font(.system(size: 13, weight: .semibold)).padding(.vertical, 4)
                    }
                    .glassButton(prominent: true, fullWidth: true).controlSize(.large)
                    Button {
                        NSWorkspace.shared.open(rel.directDownloadURL)
                    } label: {
                        Text(L("Tải \(rel.dmgFileName)", "Download \(rel.dmgFileName)"))
                            .font(.system(size: 12)).monospacedDigit()
                    }
                    .glassButton(fullWidth: true).controlSize(.large)
                } else {
                    Button {
                        NSWorkspace.shared.open(rel.directDownloadURL)
                    } label: {
                        Label(L("Tải \(rel.dmgFileName)", "Download \(rel.dmgFileName)"), systemImage: "arrow.down.circle.fill")
                            .font(.system(size: 13, weight: .semibold)).monospacedDigit().padding(.vertical, 4)
                    }
                    .glassButton(prominent: true, fullWidth: true).controlSize(.large)
                    Button {
                        NSWorkspace.shared.open(rel.html_url)
                    } label: {
                        Text(L("Xem trên GitHub Releases", "View on GitHub Releases")).font(.system(size: 12))
                    }
                    .glassButton(fullWidth: true)
                }
            }
        }
        if UpdateSecurity.currentIsAdHoc && rel.canAutoInstall {
            Text(L("Lần cập nhật này macOS có thể hỏi lại quyền micro, Notes, Music một lần. Từ bản sau thì không cần nữa.",
                   "After this update macOS may ask again for microphone, Notes and Music access once. Future updates won't."))
                .noteText().multilineTextAlignment(.center)
        }
    }

    private var settings: some View {
        VStack(spacing: 10) {
            VStack(spacing: 6) {
                Text(L("Tự kiểm tra cập nhật", "Check for updates")).font(.system(size: 12, weight: .semibold))
                Picker("", selection: $frequency) {
                    ForEach(UpdateFrequency.allCases, id: \.self) { f in Text(f.title).tag(f) }
                }
                .pickerStyle(.segmented).labelsHidden()
                .onChange(of: frequency) { updater.checkIfDue() }
            }
            VStack(spacing: 6) {
                Text(L("Khi có bản mới", "When an update is available")).font(.system(size: 12, weight: .semibold))
                Picker("", selection: $mode) {
                    ForEach(UpdateMode.allCases, id: \.self) { m in Text(m.shortTitle).tag(m) }
                }
                .pickerStyle(.segmented).labelsHidden().disabled(frequency == .off)
            }
            Text(L("Chỉ hỏi GitHub có bản mới không, không gửi thông tin gì của bạn.",
                   "It only asks GitHub for new versions; nothing about you is sent."))
                .noteText().multilineTextAlignment(.center)
        }
        .padding(14).frame(maxWidth: .infinity).softCard(cornerRadius: 16).padding(.top, 4)
    }
}

// MARK: - App

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static var shared: AppDelegate?

    let model = NotchModel()
    let updater = Updater()
    var controller: NotchController!
    var powerMenuBar: PowerMenuBarController?
    var recording: RecordingWatcher?
    private var updateTimer: Timer?
    /// Máy mới cài: lần mở đầu hiện màn chào thay cho cửa sổ Mẹo dùng.
    private var showWelcomeOnLaunch = false

    lazy var settingsPanel = Panel(
        title: L("Super Notch · Cài đặt", "Super Notch · Settings"),
        resizable: true,
        minSize: NSSize(width: 780, height: 540),
        defaultSize: NSSize(width: 860, height: 650),
        autosaveName: "SuperNotchSettings"
    ) { AnyView(SettingsView()) }
    lazy var aboutPanel = Panel(
        title: L("Super Notch · Giới thiệu", "Super Notch · About"),
        resizable: false
    ) { AnyView(AboutView()) }
    lazy var tipsPanel = Panel(
        title: L("Super Notch · Mẹo dùng", "Super Notch · Tips"),
        resizable: true,
        minSize: NSSize(width: 660, height: 480),
        defaultSize: NSSize(width: 720, height: 560),
        autosaveName: "SuperNotchTips"
    ) { AnyView(TipsView()) }
    /// Màn chào 4 bước cỡ cố định 720 × 540 (kể cả dải tiêu đề): đặt sẵn cỡ để `center()` canh giữa đúng ngay lần mở đầu.
    lazy var welcomePanel = Panel(
        title: WelcomeFlow.windowTitle,
        resizable: false,
        defaultSize: NSSize(width: WelcomeView.size.width, height: WelcomeView.size.height),
        ignoresTitlebarSafeArea: true
    ) { AnyView(WelcomeView()) }
    lazy var bugPanel = Panel(
        title: L("Super Notch · Báo lỗi", "Super Notch · Bug Report"),
        resizable: true,
        minSize: NSSize(width: 520, height: 420),
        defaultSize: NSSize(width: 560, height: 480)
    ) { AnyView(BugReportView()) }
    lazy var updatePanel = Panel(
        title: L("Super Notch · Cập nhật", "Super Notch · Updates"),
        resizable: false
    ) { [unowned self] in AnyView(UpdateView(updater: self.updater)) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Ghi lệnh vào trình đọc nhạc đúng lúc nó vừa thoát sẽ gây SIGPIPE và làm sập app: bỏ qua tín hiệu này.
        signal(SIGPIPE, SIG_IGN)
        // Máy mới cài hay không phải đọc TRƯỚC khi app ghi bất kỳ khoá nào (kệ, ghi chú, lần kiểm tra cập nhật…).
        showWelcomeOnLaunch = WelcomeFlow.claimFirstRun()
        AppDelegate.shared = self
        controller = NotchController(model: model)
        ClipboardWatcher.shared = ClipboardWatcher(model: model)
        HandoffCenter.shared.setup(model: model)
        setupPowerManager()
        recording = RecordingWatcher(model: model)
        RecordingWatcher.shared = recording
        TimerEngine.shared = TimerEngine(model: model)
        MediaHub.shared = MediaHub(model: model)
        MediaWatcher.shared = MediaWatcher(model: model)
        AppMusicBridge.shared = AppMusicBridge()
        NetworkWatcher.shared = NetworkWatcher(model: model)
        KeyboardLock.shared.model = model
        PasteStack.shared.setup(model: model)
        FileCutMove.shared.setup(model: model)
        SmoothScrollManager.shared.setup()
        PrivateVault.shared.setup(model: model)
        DirectPasteController.shared.setup()
        NotesSyncManager.shared.setup(model: model)
        MenuBarHiderController.shared.setup()
        SelectionAssistController.shared.setup()
        setupWellnessAndCalendar()
        // Mở cùng máy bật sẵn cho người cài mới. Người đang dùng bản cũ đã tự chọn bật / tắt
        // trong Cài đặt thì giữ nguyên. Đăng ký không được (ví dụ đang chạy thẳng từ .dmg) thì lần mở sau thử lại.
        let d = UserDefaults.standard
        if d.object(forKey: "loginDefaultPending") == nil {
            d.set(WelcomeFlow.isFreshInstall(d), forKey: "loginDefaultPending")
        }
        if d.bool(forKey: "loginDefaultPending") {
            if SMAppService.mainApp.status == .enabled {
                d.set(false, forKey: "loginDefaultPending")
            } else {
                do {
                    try SMAppService.mainApp.register()
                    d.set(false, forKey: "loginDefaultPending")
                } catch {
                    Diag.log("Mở cùng máy: \(error.localizedDescription)")
                }
            }
        }
        DownloadWatcher.shared.setup(model: model)
        SystemScreenshotWatcher.shared.start()
        AppTrashLeftoverWatcher.shared.start()
        DisplayManager.shared.start()
        EditMenu.install()
        HotkeyCenter.registerAll()
        setupUpdater()
        PermissionCenter.shared.refresh()
        // Khối tắt thì dừng việc ngầm, bật lại thì chạy lại (các dịch vụ trên đã tự bỏ qua khối đang tắt lúc mở app).
        FeatureLifecycle.install()
    }

    func lowerAllPanels() {
        settingsPanel.lowerLevel()
        tipsPanel.lowerLevel()
        welcomePanel.lowerLevel()
        aboutPanel.lowerLevel()
        bugPanel.lowerLevel()
        updatePanel.lowerLevel()
        BatteryHistoryWindow.shared.lowerLevel()
        CleanerDetailWindow.shared.lowerLevel()
        LibraryWindow.shared.lowerLevel()
        FloatingClipboardPanelController.shared.lowerLevel()
        FloatingPlayerController.shared.lowerLevel()
    }

    func applicationWillTerminate(_ notification: Notification) {
        PrivateVault.shared.lock()
        ScreenRecorderEngine.shared.tearDownForTermination()
        ScrollingCaptureController.shared.cancel()
        ScreenMeasureOverlay.shared.close()
        SystemScreenshotWatcher.shared.stop()
        PinnedScreenshotManager.shared.closeAll()
        WebcamOverlayController.shared.hide()
        InputOverlayController.shared.stop()
        RegionBorderOverlay.shared.hide()
        controller?.tearDown()
        AppTrashLeftoverWatcher.shared.stop()
        DisplayManager.shared.tearDown()
        powerMenuBar?.tearDown()
        PowerManager.shared.stop()
        HandoffCenter.shared.stop()
        NotesSyncManager.shared.stop()
        MenuBarHiderController.shared.stop()
        PresentationModeController.shared.stop()
        PomodoroEngine.shared.stop()
        EyeBreakEngine.shared.stop()
        CalendarReminderStore.shared.stop()
        DirectPasteController.shared.stop()
        FloatingClipboardPanelController.shared.stop()
        FloatingPlayerController.shared.stop()
        SelectionAssistController.shared.stop()
        SpeechService.shared.stop()
        MediaWatcher.shared?.stop()
        KeyboardLock.shared.unlock()
        PasteStack.shared.stop(.quit)
        SmoothScrollManager.shared.tearDown()
    }

    private func setupPowerManager() {
        let pm = PowerManager.shared
        pm.onPowerStateAlert = { [weak self] pluggedIn, info, _ in
            guard let self else { return }
            let activeLimit = pm.effectiveChargeLimit
            if pluggedIn {
                self.model.showTransient(
                    .charging(percent: info.percentage, watts: info.wattageWatts, adapterWatts: info.adapterWatts, limit: activeLimit),
                    seconds: 4.0
                )
            } else {
                self.model.showTransient(.unplugged(percent: info.percentage), seconds: 3.0)
            }
        }
        pm.onBatteryUpdated = { [weak self] info in
            guard let self, info.isPluggedIn else { return }
            let activeLimit = pm.effectiveChargeLimit
            self.model.updateChargingTransient(
                percent: info.percentage,
                watts: info.wattageWatts,
                adapterWatts: info.adapterWatts,
                limit: activeLimit
            )
        }
        pm.onAlertBanner = { [weak self] alert in
            self?.model.showTransient(.powerAlert(alert), seconds: alert.isPersistent ? 0 : 5.0, persistent: alert.isPersistent)
        }
        pm.onAlertDismissed = { [weak self] in
            guard let self else { return }
            if case .powerAlert = self.model.transient {
                self.model.dismissTransient()
            }
        }
        pm.onBluetoothConnected = { [weak self] device in
            self?.model.showTransient(.bluetooth(device), seconds: 5.0)
        }
        pm.onKeepAwakeChanged = { [weak self] active, endsAt in
            guard let self else { return }
            self.model.keepAwakeActive = active
            self.model.keepAwakeEndsAt = endsAt
        }
        pm.start()
        powerMenuBar = PowerMenuBarController(power: pm, settings: pm.settings)
    }

    private func setupWellnessAndCalendar() {
        let pomo = PomodoroEngine.shared
        pomo.onPhaseCompleted = { [weak self] finished, next in
            guard let self else { return }
            let title = finished == .work
                ? L("Hoàn thành phiên Pomodoro!", "Pomodoro work session complete!")
                : L("Hết giờ nghỉ Pomodoro", "Pomodoro break finished")
            let detail = L("Kế tiếp: \(next.title)", "Next: \(next.title)")
            self.model.showTransient(.message(symbol: next.symbol, title: title, detail: detail), seconds: 5.5)
        }
        pomo.onTwoMinuteWarning = { [weak self] current in
            guard let self else { return }
            self.model.showTransient(
                .message(
                    symbol: current.symbol,
                    title: L("Pomodoro còn 2 phút", "2 minutes left in Pomodoro"),
                    detail: current.title
                ),
                seconds: 4.0
            )
        }

        let eye = EyeBreakEngine.shared
        eye.onBreakDue = { [weak self] in
            self?.model.showTransient(.eyeBreak, seconds: 15.0)
        }
        eye.onBreakDismissed = { [weak self] in
            guard let self else { return }
            if case .eyeBreak = self.model.transient {
                self.model.dismissTransient()
            }
        }
        eye.onBreakFinished = { [weak self] in
            guard let self else { return }
            if case .eyeBreak = self.model.transient {
                self.model.dismissTransient()
            }
            let count = EyeBreakEngine.shared.breaksCompletedToday
            self.model.showTransient(
                .message(
                    symbol: "eye.fill",
                    title: L("Nghỉ mắt xong ✓", "Eye break complete ✓"),
                    detail: L("Hôm nay đã nghỉ \(count) lần", "\(count) break(s) completed today")
                ),
                seconds: 3.0
            )
        }
        eye.setup()

        let cal = CalendarReminderStore.shared
        cal.onMeetingAlert = { [weak self] event in
            self?.model.showTransient(.meetingAlert(event), seconds: 20.0)
        }
        cal.setup()
    }

    /// Phím tắt toàn hệ thống vừa được bấm.
    func perform(_ a: HotAction) {
        // Phím của khối đã tắt đã bị bỏ đăng ký; kiểm lại phòng khi phím bấm tới đúng lúc khối vừa tắt.
        guard HotkeyCenter.isEnabled(a) else { return }
        if let layout = a.windowLayout {
            WindowSnap.apply(layout, model: model)
            return
        }
        if let multi = a.multiLayout {
            WindowSnap.arrange(multi, model: model)
            return
        }
        switch a {
        case .winRestore:
            WindowSnap.restore(model: model)
        case .winMinimize:
            WindowSnap.minimize(model: model)
        case .toggleHidden:
            toggleHidden()
        case .translate:
            TranslateModel.shared.startFromHotkey()
        case .library:
            if LibraryWindow.shared.isFrontmost { LibraryWindow.shared.close() } else { showLibrary(model.libraryTab) }
        case .captureRegion:
            CaptureEngine.shared.startCapture(.region)
        case .captureScroll:
            CaptureEngine.shared.startCapture(.scroll)
        case .captureWindow:
            CaptureEngine.shared.startCapture(.window)
        case .captureOCR:
            CaptureEngine.shared.startCapture(.ocr)
        case .captureMeasure:
            ScreenMeasureOverlay.shared.start()
        case .recordToggle:
            ScreenRecorderEngine.shared.toggleQuickRecord()
        case .toggleMenuBarHider:
            MenuBarHiderController.shared.toggleCollapsed()
        case .togglePresentationMode:
            PresentationModeController.shared.toggle(model: model)
        case .calendarSchedule:
            if model.hidden { toggleHidden() }
            if model.expanded && model.tab == .notes && model.notesSubTab == .schedule {
                controller.collapse()
            } else {
                model.notesSubTab = .schedule
                controller.expand(tab: .notes, byKeyboard: true)
            }
        case .togglePomodoro:
            PomodoroEngine.shared.toggle()
        case .eyeBreakNow:
            EyeBreakEngine.shared.startBreakNow()
        case .floatingClipboard:
            FloatingClipboardPanelController.shared.toggle(model: model)
        case .toggleFloatingPlayer:
            FloatingPlayerController.shared.toggle(model: model)
        default:
            guard let t = a.tab else { return }
            if model.hidden { toggleHidden() }
            if model.expanded && model.tab == t {
                controller.collapse()
            } else {
                controller.expand(tab: t, byKeyboard: true)
            }
        }
    }

    // MARK: Cập nhật

    private func setupUpdater() {
        updater.onChange = { [weak self] in
            self?.model.updateAvailableVersion = self?.updater.available?.version
        }
        updater.onFoundInBackground = { [weak self] rel in
            guard let self else { return }
            self.model.updateAvailableVersion = rel.version
            switch Prefs.updateMode {
            case .auto:
                if Prefs.showUpdateNotifications {
                    self.model.showTransient(
                        .message(
                            symbol: "arrow.down.circle.fill",
                            title: L("Đang cập nhật Super Notch v\(rel.version)…", "Updating to Super Notch v\(rel.version)…"),
                            detail: L("Ứng dụng sẽ tự khởi động lại sau khi tải xong", "Super Notch will relaunch automatically once installed")
                        ),
                        seconds: 4.0
                    )
                }
                self.updater.install(rel)
            case .ask:
                self.model.showUpdateBanner(rel)
                self.updatePanel.show(attention: true)
            case .notify:
                self.model.showUpdateBanner(rel)
            }
        }
        let justUpdated = updater.noteJustUpdated()
        // Máy mới cài thì mở màn chào; người vừa lên bản có Mẹo dùng thì mở Mẹo dùng một lần.
        // Lúc đó không mở thêm cửa sổ Cập nhật.
        if !UserDefaults.standard.bool(forKey: "tipsShown") {
            UserDefaults.standard.set(true, forKey: "tipsShown")
            let welcome = showWelcomeOnLaunch
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                MainActor.assumeIsolated {
                    if welcome { self?.showWelcome(attention: true) } else { self?.showTips(.start, attention: true) }
                }
            }
        } else if justUpdated {
            updatePanel.show(attention: true)
            if Prefs.showUpdateNotifications {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                    MainActor.assumeIsolated {
                        self?.model.showTransient(
                            .message(
                                symbol: "checkmark.seal.fill",
                                title: L("Đã cập nhật lên Super Notch v\(AppInfo.version)", "Updated to Super Notch v\(AppInfo.version)"),
                                detail: L("Mọi tính năng đã sẵn sàng", "All features are ready")
                            ),
                            seconds: 4.0
                        )
                    }
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            MainActor.assumeIsolated { self?.updater.checkIfDue() }
        }
        updateTimer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updater.checkIfDue() }
        }
        updateTimer?.tolerance = 600
    }

    func toggleHidden() {
        if PresentationModeController.shared.isActive && model.hidden {
            PresentationModeController.shared.setActive(false, model: model)
            return
        }
        controller.setHidden(!model.hidden)
    }

    @objc func showSettings() { showSettings(section: nil) }
    func showSettings(section: SettingsSection?) {
        controller.collapse(restoreFocus: false)
        if let section {
            SettingsRouter.shared.section = section
        }
        settingsPanel.show(attention: true)
    }

    /// Bảng lớn: cửa sổ chứa hết Bộ nhớ tạm và Kệ file.
    func showLibrary(_ tab: LibraryTab) {
        // Chỉ mở ở thẻ của khối đang bật; không còn khối nào thì không mở.
        guard let tab = LibraryTab.resolve(tab, enabled: FeatureCenter.shared.enabled) else { return }
        controller.collapse(restoreFocus: false)
        model.libraryTab = tab
        LibraryWindow.shared.show(model)
    }
    @objc func showAbout() {
        controller.collapse(restoreFocus: false)
        aboutPanel.show()
    }
    func showTips(_ topic: TipTopic, attention: Bool = false) {
        controller.collapse(restoreFocus: false)
        TipsRouter.shared.topic = topic
        tipsPanel.show(attention: attention)
    }
    @objc func showBug() {
        controller.collapse(restoreFocus: false)
        bugPanel.show()
    }
    @objc func showUpdate() {
        controller.collapse(restoreFocus: false)
        // Luôn hỏi lại GitHub: bản tìm thấy lần trước có thể đã cũ.
        if !updater.isBusy { updater.check() }
        updatePanel.show()
    }

    func showUpdateWindowOnly() {
        controller.collapse(restoreFocus: false)
        updatePanel.show(attention: true)
    }

    @objc func copyDiag() {
        let text = AppInfo.diagnostics + "\n\n" + BugReport.log
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        ClipboardWatcher.shared?.ignore(pb.changeCount)
    }
}

@main
struct SuperNotchApp {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}
