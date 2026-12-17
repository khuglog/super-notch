// Super Notch — Bật / tắt từng khối chức năng của tai thỏ.
//
// - `Feature`: 11 khối, raw value trùng `Tab` để đổi qua lại không cần bảng ánh xạ.
// - `FeatureRules`: các hàm thuần (không đụng UserDefaults, không đụng UI) quyết định tab hiển thị,
//   tab dự phòng, quyền cần xin và điều kiện được phép tắt. Dễ kiểm thử.
// - `FeatureCenter`: nguồn sự thật duy nhất, lưu UserDefaults khoá `feature.<raw>.enabled` (mặc định bật).
//   Các dịch vụ chạy ngầm theo dõi `$enabled` để tự start()/stop(), nên bật/tắt có hiệu lực ngay, không cần mở lại app.

import Combine
import Foundation

// MARK: - Khối chức năng

enum Feature: String, CaseIterable, Identifiable {
    case media, shelf, clipboard, capture, notes, translate, timer, windows, display, system, cleaner

    var id: String { rawValue }

    /// Raw value của `Feature` và `Tab` luôn trùng nhau (kiểm thử cục bộ, harness ngoài repo, canh điều này).
    init(tab: Tab) {
        guard let f = Feature(rawValue: tab.rawValue) else {
            preconditionFailure("Tab \(tab.rawValue) chưa có Feature tương ứng")
        }
        self = f
    }

    var tab: Tab {
        guard let t = Tab(rawValue: rawValue) else {
            preconditionFailure("Feature \(rawValue) chưa có Tab tương ứng")
        }
        return t
    }

    var title: String { tab.title }
    var symbol: String { tab.symbol }

    /// Một dòng: khối này làm gì.
    var blurb: String {
        switch self {
        case .media: return L("Điều khiển bài đang phát, xem lời bài hát", "Control what's playing, with lyrics")
        case .shelf: return L("Kệ tạm để thả file rồi kéo đi khi cần", "A temporary shelf: drop files, drag them out later")
        case .clipboard: return L("Lịch sử sao chép, dán nhanh, két riêng tư", "Copy history, quick paste and a private vault")
        case .capture: return L("Chụp, quay màn hình, lấy chữ và màu", "Screenshots, screen recording, text and color picking")
        case .notes: return L("Ghi chú nhanh đồng bộ Apple Notes, lịch họp", "Quick notes synced with Apple Notes, plus meetings")
        case .translate: return L("Dịch chữ, tra từ điển, đọc to", "Translate text, look up words, read aloud")
        case .timer: return L("Hẹn giờ, Pomodoro, nghỉ mắt, giữ máy thức", "Timers, Pomodoro, eye breaks and keep-awake")
        case .windows: return L("Xếp cửa sổ bằng phím tắt hoặc kéo lên tai thỏ", "Arrange windows with shortcuts or by dragging to the notch")
        case .display: return L("Độ sáng, làm mờ, màn hình ảo", "Brightness, dimming and virtual displays")
        case .system: return L("Xem CPU, bộ nhớ, ổ đĩa và mạng", "Live CPU, memory, disk and network")
        case .cleaner: return L("Gỡ app sạch sẽ, dọn rác và file thừa", "Uninstall apps cleanly, clear junk and leftovers")
        }
    }

    /// Một dòng: khi bật thì chạy ngầm việc gì (để người dùng hiểu vì sao tắt sẽ đỡ pin). Theo spec §6.1.
    /// Giữ ngắn (≤ 60 ký tự) để thẻ ở Cài đặt → Chức năng không quá hai dòng.
    var backgroundNote: String {
        switch self {
        case .media: return L("Theo dõi bài đang phát", "Watches what's playing")
        case .shelf: return L("Theo dõi thư mục Tải về và Cắt/Dán file trong Finder", "Watches Downloads and Finder cut & paste")
        case .clipboard: return L("Ghi lịch sử mỗi khi bạn sao chép", "Keeps history of everything you copy")
        case .capture: return L("Theo dõi ảnh chụp màn hình của macOS", "Watches for macOS screenshots")
        case .notes: return L("Đồng bộ ghi chú và nhắc họp sắp tới", "Syncs notes and reminds you of upcoming meetings")
        case .translate: return L("Hiện nút dịch khi bạn bôi đen chữ", "Shows a translate button when you select text")
        case .timer: return L("Chạy hẹn giờ, Pomodoro, nhắc nghỉ mắt và Giữ thức", "Runs timers, Pomodoro, eye breaks and keep-awake")
        case .windows: return L("Lắng nghe phím tắt và thao tác kéo cửa sổ", "Listens for window shortcuts and drags")
        case .display: return L("Bắt phím độ sáng, chạy lớp làm mờ và màn hình ảo", "Catches brightness keys, runs dimming and virtual displays")
        case .system: return L("Không chạy ngầm, chỉ đo khi bạn mở mục này", "Nothing in the background, measures only while open")
        case .cleaner: return L("Theo dõi Thùng rác để tìm file thừa của app", "Watches the Trash for leftovers of removed apps")
        }
    }

    /// Bộ chọn nhẹ ở màn chào: bốn khối ít chạy ngầm nhất mà vẫn hữu ích.
    static let lightPreset: Set<Feature> = [.shelf, .clipboard, .capture, .timer]

    /// Mọi khối trừ Nhạc, theo thứ tự `Tab.permanentTabs`.
    static var permanent: [Feature] { Tab.permanentTabs.map { Feature(tab: $0) } }
}

// MARK: - Quy tắc thuần

enum FeatureRules {
    /// Luôn phải còn ít nhất một khối cố định (khác Nhạc) bật. Nhạc chỉ hiện khi đang phát nên không tính và luôn tắt được.
    static func canDisable(_ f: Feature, enabled: Set<Feature>) -> Bool {
        if f == .media { return true }
        return enabled.subtracting([f]).contains { $0 != .media }
    }

    /// Không còn khối cố định nào thì thêm Kệ file để tai thỏ không bao giờ trống.
    static func normalized(_ s: Set<Feature>) -> Set<Feature> {
        s.contains { $0 != .media } ? s : s.union([.shelf])
    }

    /// Nhạc (nếu đang phát và khối Nhạc bật) đứng đầu, sau đó các khối cố định đang bật theo thứ tự gốc.
    static func visibleTabs(enabled: Set<Feature>, mediaShowing: Bool) -> [Tab] {
        let media: [Tab] = (mediaShowing && enabled.contains(.media)) ? [.media] : []
        return media + Tab.permanentTabs.filter { enabled.contains(Feature(tab: $0)) }
    }

    /// Mục để mở khi mục mong muốn / mục lần trước đã tắt: `preferred` → `last` → khối cố định bật đầu tiên.
    /// Nhạc chỉ được chọn khi là `preferred` và đang bật (nó không phải mục cố định nên không làm mục dự phòng).
    static func fallbackTab(preferred: Tab?, last: Tab, enabled: Set<Feature>) -> Tab {
        if let p = preferred, enabled.contains(Feature(tab: p)) { return p }
        if last != .media, enabled.contains(Feature(tab: last)) { return last }
        return Tab.permanentTabs.first { enabled.contains(Feature(tab: $0)) } ?? .shelf
    }

    /// Quyền hệ thống các khối đang bật cần, theo thứ tự hiển thị.
    static func requiredPermissions(_ s: Set<Feature>) -> [PermissionKind] {
        var out: [PermissionKind] = []
        if !s.isDisjoint(with: [.translate, .windows, .shelf, .clipboard]) { out.append(.accessibility) }
        if s.contains(.capture) { out.append(.screenRecording) }
        if s.contains(.notes) { out.append(.calendar) }
        return out
    }
}

// MARK: - Trung tâm trạng thái

@MainActor
final class FeatureCenter: ObservableObject {
    static let shared = FeatureCenter(defaults: .standard)

    /// Lưu ý: publisher của `@Published` phát TRƯỚC khi gán. Trong `sink` hãy dùng giá trị nhận được, đừng đọc lại `enabled`.
    @Published private(set) var enabled: Set<Feature>

    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        let on = Set(Feature.allCases.filter { defaults.object(forKey: FeatureCenter.key($0)) as? Bool ?? true })
        self.enabled = FeatureRules.normalized(on)
    }

    private static func key(_ f: Feature) -> String { "feature.\(f.rawValue).enabled" }

    func isEnabled(_ f: Feature) -> Bool { enabled.contains(f) }
    func isEnabled(tab: Tab) -> Bool { enabled.contains(Feature(tab: tab)) }

    /// Tắt khối cố định cuối cùng thì bỏ qua. Dữ liệu và cài đặt riêng của khối không bao giờ bị xoá.
    func set(_ f: Feature, enabled on: Bool) {
        guard on != enabled.contains(f) else { return }
        if !on && !FeatureRules.canDisable(f, enabled: enabled) { return }
        defaults.set(on, forKey: FeatureCenter.key(f))
        var s = enabled
        if on { s.insert(f) } else { s.remove(f) }
        enabled = s
    }

    /// Đặt cả bộ một lượt (màn chào, bộ chọn nhanh). Ghi đủ 11 khoá rồi mới phát thay đổi để dịch vụ đọc được giá trị mới.
    func apply(_ s: Set<Feature>) {
        let n = FeatureRules.normalized(s)
        for f in Feature.allCases { defaults.set(n.contains(f), forKey: FeatureCenter.key(f)) }
        if n != enabled { enabled = n }
    }

    var enabledCount: Int { enabled.count }
    var permanentEnabledCount: Int { enabled.filter { $0 != .media }.count }
}
