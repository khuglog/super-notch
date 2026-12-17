// Super Notch — Tìm kiếm trong Cài đặt: danh sách thẻ (card) cố định + chỉ mục tìm kiếm thuần mã (không đụng UI).
// Mỗi thẻ có một id cố định (SettingsCard). Trang chứa thẻ, tên thẻ và mục tìm kiếm đều lấy từ đây,
// nên một mục tìm kiếm không thể trỏ tới thẻ không tồn tại.

import Foundation

// MARK: - Các thẻ trong Cài đặt

enum SettingsCard: String, CaseIterable, Hashable {
    // Chức năng
    case features, backgroundFeatures
    // Tai thỏ & Giao diện
    case appearance, openMode, besideNotch, notchScreens, sharing
    // Thanh Menu
    case menuBarHider, menuBarBattery, menuBarStyle, menuBarPreview, menuBarPinned
    // Thông báo & Cảnh báo
    case alertBehavior, alertCategories, batteryAlerts, powerSource, alertRules
    // Phím tắt, Quyền
    case shortcutsGeneral, shortcutsWindows, permissions
    // Công cụ
    case clipboard, moveFiles, screenshots, recording, calendar, focus, translate, music
    // Máy Mac
    case chargeLimit, powerPrefs, keepAwake, bluetoothDevices, continuity, mouse, displays, cleaner
    // Ứng dụng
    case appInfo, updates, support

    /// Trang chứa thẻ này.
    var page: SettingsSection {
        switch self {
        case .features, .backgroundFeatures: return .features
        case .appearance, .openMode, .besideNotch, .notchScreens, .sharing: return .notch
        case .menuBarHider, .menuBarBattery, .menuBarStyle, .menuBarPreview, .menuBarPinned: return .menuBar
        case .alertBehavior, .alertCategories, .batteryAlerts, .powerSource, .alertRules: return .alerts
        case .shortcutsGeneral, .shortcutsWindows: return .shortcuts
        case .permissions: return .permissions
        case .clipboard, .moveFiles: return .clipboard
        case .screenshots, .recording: return .capture
        case .calendar, .focus: return .planner
        case .translate: return .translate
        case .music: return .music
        case .chargeLimit, .powerPrefs, .keepAwake: return .battery
        case .bluetoothDevices, .continuity: return .devices
        case .mouse: return .mouse
        case .displays: return .display
        case .cleaner: return .cleaner
        case .appInfo, .updates, .support: return .app
        }
    }

    /// Thứ tự thẻ trong một trang = thứ tự khai báo ở trên.
    static func cards(on page: SettingsSection) -> [SettingsCard] {
        allCases.filter { $0.page == page }
    }

    /// Khối chức năng sở hữu thẻ: thường theo trang. Vài thẻ nằm ở trang khác khối của nó:
    /// Giữ thức (trang Pin) và Pomodoro & Nghỉ mắt (trang Ghi chú) thuộc Tập trung, Cắt/Dán file thuộc Kệ file,
    /// phím tắt cửa sổ thuộc Cửa sổ.
    var feature: Feature? {
        switch self {
        case .keepAwake, .focus: return .timer
        case .moveFiles: return .shelf
        case .shortcutsWindows: return .windows
        default: return page.feature
        }
    }

    /// Khối của thẻ nếu khối đó đang tắt (kết quả tìm kiếm hiện nhãn "Đang tắt" + nút Bật), ngược lại nil.
    func offFeature(enabled: Set<Feature>) -> Feature? {
        guard let f = feature, !enabled.contains(f) else { return nil }
        return f
    }

    /// Thẻ bị ẩn hẳn khi khối của nó tắt (các thẻ khác vẫn hiện, dưới dải "Chức năng này đang tắt"):
    /// Giữ thức ở trang Pin thuộc Tập trung.
    var hidesWhenOff: Bool { self == .keepAwake }

    /// Khối đang tắt làm thẻ này bị ẩn: mở kết quả tìm kiếm thì tới thẻ của khối ở trang Chức năng thay vì một thẻ không có.
    func hiddenBy(enabled: Set<Feature>) -> Feature? {
        hidesWhenOff ? offFeature(enabled: enabled) : nil
    }

    var titleVI: String {
        switch self {
        case .features: return "Bật / tắt chức năng"
        case .backgroundFeatures: return "Tính năng chạy nền"
        case .appearance: return "Giao diện & Hệ thống"
        case .openMode: return "Cách mở tai thỏ"
        case .besideNotch: return "Hiện ở hai bên tai thỏ"
        case .notchScreens: return "Nhiều màn hình & Toàn màn hình"
        case .sharing: return "Chia sẻ màn hình, Thuyết trình & Kéo cửa sổ"
        case .menuBarHider: return "Ẩn bớt icon trên Thanh Menu"
        case .menuBarBattery: return "Hiện pin trên Thanh Menu"
        case .menuBarStyle: return "Kiểu & Cách hiển thị"
        case .menuBarPreview: return "Xem trước trên Thanh Menu"
        case .menuBarPinned: return "Thiết bị ghim lên Thanh Menu"
        case .alertBehavior: return "Cách thông báo hiện trên tai thỏ"
        case .alertCategories: return "Chọn thông báo nào hiện & hiện kiểu gì"
        case .batteryAlerts: return "Cảnh báo pin & nguồn"
        case .powerSource: return "Cắm sạc & Rút sạc"
        case .alertRules: return "Quy tắc cảnh báo mức pin (%)"
        case .shortcutsGeneral: return "Phím tắt chung & Chụp / Quay"
        case .shortcutsWindows: return "Phím tắt sắp xếp cửa sổ"
        case .permissions: return "Quyền hệ thống"
        case .clipboard: return "Bộ nhớ tạm"
        case .moveFiles: return "Di chuyển file (⌘X → ⌘V)"
        case .screenshots: return "Chụp màn hình"
        case .recording: return "Quay màn hình"
        case .calendar: return "Lịch & Nhắc họp"
        case .focus: return "Pomodoro & Nghỉ mắt (20-20-20)"
        case .translate: return "Dịch nhanh, Từ điển & Tiền tệ"
        case .music: return "Nhạc, Lời bài hát & Trình phát nổi"
        case .chargeLimit: return "Giới hạn mức sạc (bảo vệ pin)"
        case .powerPrefs: return "Tùy chọn nguồn & hiển thị"
        case .keepAwake: return "Giữ máy thức"
        case .bluetoothDevices: return "Thiết bị Bluetooth & Phụ kiện"
        case .continuity: return "iPhone / iPad dùng chung iCloud (Handoff)"
        case .mouse: return "Cuộn mượt cho chuột rời"
        case .displays: return "Màn hình rời & Độ sáng"
        case .cleaner: return "Dọn dẹp & Gỡ ứng dụng"
        case .appInfo: return "Thông tin ứng dụng & Tác giả"
        case .updates: return "Cập nhật phần mềm"
        case .support: return "Hỗ trợ & Báo lỗi"
        }
    }

    var titleEN: String {
        switch self {
        case .features: return "Turn features on or off"
        case .backgroundFeatures: return "Background features"
        case .appearance: return "Appearance & General"
        case .openMode: return "How to open the notch"
        case .besideNotch: return "Show beside the notch"
        case .notchScreens: return "Multiple Screens & Full Screen"
        case .sharing: return "Screen Sharing, Presenting & Window Layouts"
        case .menuBarHider: return "Hide menu bar icons"
        case .menuBarBattery: return "Battery in the menu bar"
        case .menuBarStyle: return "Style & Display"
        case .menuBarPreview: return "Menu Bar Preview"
        case .menuBarPinned: return "Devices pinned to the menu bar"
        case .alertBehavior: return "How notifications appear on the notch"
        case .alertCategories: return "Choose which notifications show, and how"
        case .batteryAlerts: return "Battery & power alerts"
        case .powerSource: return "Plugged In & Unplugged"
        case .alertRules: return "Battery level alert rules (%)"
        case .shortcutsGeneral: return "General & Capture Shortcuts"
        case .shortcutsWindows: return "Window Layout Shortcuts"
        case .permissions: return "Permissions"
        case .clipboard: return "Clipboard"
        case .moveFiles: return "Move files (⌘X → ⌘V)"
        case .screenshots: return "Screenshots"
        case .recording: return "Screen Recording"
        case .calendar: return "Calendar & Meeting Alerts"
        case .focus: return "Pomodoro & Eye Breaks (20-20-20)"
        case .translate: return "Quick Translate, Dictionary & Currency"
        case .music: return "Music, Lyrics & Floating Player"
        case .chargeLimit: return "Charge limit (protect the battery)"
        case .powerPrefs: return "Power & Display Preferences"
        case .keepAwake: return "Keep Awake"
        case .bluetoothDevices: return "Bluetooth Devices & Accessories"
        case .continuity: return "iPhone / iPad on your iCloud (Handoff)"
        case .mouse: return "Smooth scrolling for mouse wheels"
        case .displays: return "External Displays & Brightness"
        case .cleaner: return "Cleaner & App Uninstaller"
        case .appInfo: return "App & Author Information"
        case .updates: return "Software Updates"
        case .support: return "Help & Bug Reports"
        }
    }

    var title: String { L(titleVI, titleEN) }

    /// Từ khoá thêm cho mục "cả thẻ" (cả hai thứ tiếng, có dấu hay không đều được).
    fileprivate var keywords: String {
        switch self {
        case .features: return "tat chuc nang bat chuc nang features modules khoi tai tho gon nhe an muc tiet kiem pin battery"
        case .backgroundFeatures: return "chay nen background handoff ghi am mat mang cuon muot thanh menu"
        case .appearance: return "giao dien ngon ngu language theme dark light khoi dong login startup"
        case .openMode: return "mo tai tho hover hotkey re chuot phim tat trigger open"
        case .besideNotch: return "compact hai ben nhac hen gio tai ve live activity"
        case .notchScreens: return "man hinh ngoai external monitor multi display dynamic island notch ao fullscreen"
        case .sharing: return "zoom meet presentation thuyet trinh snap zones chia ban cuoc hop screen share"
        case .menuBarHider: return "menu bar icon hider collapse separator thu gon bartender"
        case .menuBarBattery: return "pin thanh menu battery status bar indicator percent phan tram"
        case .menuBarStyle: return "kieu icon mau sac kich thuoc monochrome don sac size color"
        case .menuBarPreview: return "xem truoc preview"
        case .menuBarPinned: return "airpods chuot ban phim trackpad pin thiet bi ghim pinned"
        case .alertBehavior: return "banner notification toast thoi gian duration hover tam dung thu thong bao"
        case .alertCategories: return "banner gon compact loai thong bao categories"
        case .batteryAlerts: return "pin yeu low battery vien sang edge glow bluetooth"
        case .powerSource: return "cam sac rut sac plug unplug charger am bao sound"
        case .alertRules: return "muc pin threshold 80 90 100 pin day charged rule quy tac"
        case .shortcutsGeneral: return "phim tat hotkey shortcut keyboard ban phim chup quay screenshot record"
        case .shortcutsWindows: return "phim tat hotkey shortcut cua so window layout snap chia doi nua man hinh tile"
        case .permissions: return "quyen tro nang accessibility ghi man hinh screen recording micro camera bluetooth lich calendar reminders loi nhac automation full disk privacy bao mat"
        case .clipboard: return "bo nho tam copy paste dan clipboard history lich su ghim pin"
        case .moveFiles: return "cat dan file finder cut move di chuyen"
        case .screenshots: return "chup anh screenshot capture hinh anh ⌘⇧3 ⌘⇧4 ⌘⇧5"
        case .recording: return "ghi man hinh quay video record screen gif webcam audio"
        case .calendar: return "lich hop meeting calendar zoom meet teams nhac hop"
        case .focus: return "pomodoro nghi mat eye break tap trung focus 20 20 20 hen gio timer"
        case .translate: return "dich translate tu dien dictionary tra cuu tien te currency doi tien ty gia exchange doc to speak"
        case .music: return "nhac music loi bai hat lyrics karaoke player trinh phat apple music spotify"
        case .chargeLimit: return "sac 80 80% 100% gioi han sac bao ve pin tuoi tho battery health charge limit optimized"
        case .powerPrefs: return "nhiet do fahrenheit nang luong energy low power lich su pin history"
        case .keepAwake: return "giu may thuc caffeinate khong ngu sleep man hinh luon sang"
        case .bluetoothDevices: return "bluetooth airpods tai nghe headphones chuot ban phim phu kien accessories"
        case .continuity: return "handoff continuity icloud iphone ipad sidecar camera universal clipboard"
        case .mouse: return "chuot cuon scroll smooth mouse wheel con lan trackpad dao chieu reverse"
        case .displays: return "man hinh display do sang brightness ddc hidpi do phan giai resolution giam sang dim mau am tint monitor pip"
        case .cleaner: return "don dep cleaner dung luong storage rac junk go ung dung uninstall cache tep lon large file thung rac trash"
        case .appInfo: return "thong tin phien ban version tac gia author github email license giay phep"
        case .updates: return "cap nhat update phien ban moi version tu dong auto"
        case .support: return "ho tro support bao loi bug report meo tips nhat ky log chan doan diagnostics"
        }
    }

    fileprivate var searchBoost: Int {
        switch self {
        case .chargeLimit, .recording, .mouse, .shortcutsGeneral: return 5
        default: return 0
        }
    }
}

// MARK: - Mục tìm kiếm

/// Chữ đã bỏ dấu + tách từ sẵn, để mỗi lần gõ phím chỉ phải so sánh.
struct SettingsSearchField {
    let text: String
    let words: [String]

    init(_ raw: String) {
        text = SettingsSearch.fold(raw)
        words = SettingsSearch.words(text).map(String.init)
    }
}

struct SettingsSearchEntry: Identifiable, Equatable {
    let id: String
    let card: SettingsCard
    let vi: String
    let en: String
    /// true = mục đại diện cho cả thẻ (tên thẻ), false = một tuỳ chọn trong thẻ.
    let isCard: Bool
    fileprivate let boost: Int
    fileprivate let fieldVI: SettingsSearchField
    fileprivate let fieldEN: SettingsSearchField
    fileprivate let fieldKeywords: SettingsSearchField
    fileprivate let fieldContext: SettingsSearchField

    var page: SettingsSection { card.page }
    /// Tên hiện cho người dùng, theo ngôn ngữ của app.
    var title: String { L(vi, en) }

    init(card: SettingsCard, vi: String, en: String, keywords: String, isCard: Bool = false, boost: Int = 0, index: Int) {
        self.id = "\(card.rawValue)#\(index)"
        self.card = card
        self.vi = vi
        self.en = en
        self.isCard = isCard
        self.boost = boost
        self.fieldVI = SettingsSearchField(vi)
        self.fieldEN = SettingsSearchField(en)
        self.fieldKeywords = SettingsSearchField(keywords)
        let page = card.page
        self.fieldContext = SettingsSearchField("\(page.titleVI) \(page.titleEN) \(card.titleVI) \(card.titleEN)")
    }

    static func == (a: SettingsSearchEntry, b: SettingsSearchEntry) -> Bool { a.id == b.id }
}

// MARK: - Tìm kiếm

enum SettingsSearch {
    /// Bỏ dấu + chữ thường (đ → d), để "phim tat", "Phím tắt" và "PHÍM TẮT" cùng khớp.
    nonisolated static func fold(_ s: String) -> String {
        s.lowercased()
            .replacingOccurrences(of: "đ", with: "d")
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US"))
    }

    nonisolated static func words(_ folded: String) -> [Substring] {
        folded.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
    }

    /// Khớp đầu từ = điểm `prefix`; khớp giữa chữ (token ≥ 3 ký tự) = điểm `sub`; không khớp = 0.
    private nonisolated static func fieldScore(_ token: String, _ field: SettingsSearchField, prefix: Int, sub: Int) -> Int {
        if field.words.contains(where: { $0.hasPrefix(token) }) { return prefix }
        if token.count >= 3 && field.text.contains(token) { return sub }
        return 0
    }

    private nonisolated static func score(_ e: SettingsSearchEntry, tokens: [String], phrase: String) -> Int? {
        var total = e.boost + (e.isCard ? 15 : 0)
        for t in tokens {
            let inTitle = max(fieldScore(t, e.fieldVI, prefix: 100, sub: 50), fieldScore(t, e.fieldEN, prefix: 100, sub: 50))
            let inKeywords = fieldScore(t, e.fieldKeywords, prefix: 60, sub: 30)
            let inContext = fieldScore(t, e.fieldContext, prefix: 25, sub: 10)
            let best = max(inTitle, inKeywords, inContext)
            if best == 0 { return nil }
            total += best
            // Gõ đúng tên trang ("pin", "chuot") thì mục thuộc trang đó lên trước.
            if inContext >= 25 { total += 30 }
        }
        // Cụm gõ vào nằm nguyên trong tên: càng gần đầu tên càng cao.
        for title in [e.fieldVI.text, e.fieldEN.text] where title.contains(phrase) {
            total += title.hasPrefix(phrase) ? 100 : 60
            break
        }
        return total
    }

    /// Tìm trong chỉ mục tĩnh (cả tiếng Việt lẫn tiếng Anh, không phân biệt dấu / hoa thường).
    /// Rỗng khi không gõ gì hoặc không khớp. Kết quả xếp theo điểm giảm dần, bằng điểm thì giữ thứ tự chỉ mục.
    nonisolated static func search(_ query: String) -> [SettingsSearchEntry] {
        let folded = fold(query)
        let tokens = words(folded).map(String.init)
        guard !tokens.isEmpty else { return [] }
        let phrase = tokens.joined(separator: " ")
        var scored: [(entry: SettingsSearchEntry, score: Int, order: Int)] = []
        for (i, e) in entries.enumerated() {
            if let s = score(e, tokens: tokens, phrase: phrase) { scored.append((e, s, i)) }
        }
        scored.sort { $0.score != $1.score ? $0.score > $1.score : $0.order < $1.order }
        return scored.map(\.entry)
    }

    // MARK: Chỉ mục

    /// Mọi thẻ đều có đúng một mục "cả thẻ"; các tuỳ chọn hay tìm thêm bên dưới.
    nonisolated static let entries: [SettingsSearchEntry] = {
        var list: [SettingsSearchEntry] = []
        func add(_ card: SettingsCard, _ vi: String, _ en: String, _ kw: String = "", boost: Int = 0) {
            list.append(SettingsSearchEntry(card: card, vi: vi, en: en, keywords: kw, boost: boost, index: list.count))
        }
        for card in SettingsCard.allCases {
            list.append(SettingsSearchEntry(card: card, vi: card.titleVI, en: card.titleEN, keywords: card.keywords, isCard: true, boost: card.searchBoost, index: list.count))
        }

        // Chức năng
        add(.features, "Tắt chức năng không dùng", "Turn off features you don't use", "tat bat chuc nang disable modules an muc")
        add(.features, "Bật lại chức năng đã tắt", "Turn a feature back on", "bat chuc nang enable modules hien muc")
        add(.features, "Tiết kiệm pin: tắt bớt chức năng", "Save battery: turn off some features", "pin battery tiet kiem nang luong energy")
        add(.features, "Chức năng hiện trên tai thỏ", "Features shown on the notch", "features modules muc tai tho nhac ke file bo nho tam chup quay ghi chu dich tap trung cua so man hinh he thong don dep")
        add(.backgroundFeatures, "Handoff (iPhone / iPad)", "Handoff (iPhone / iPad)", "handoff continuity iphone ipad icloud chep copy")
        add(.backgroundFeatures, "Chấm ghi âm bên tai thỏ", "Recording dot beside the notch", "ghi am mic micro song am recording")
        add(.backgroundFeatures, "Báo mất mạng", "Internet lost alerts", "mat mang wifi offline network internet")
        add(.backgroundFeatures, "Cuộn mượt cho chuột", "Smooth scrolling for the mouse", "cuon muot smooth scroll chuot mouse")
        add(.backgroundFeatures, "Thu gọn Thanh Menu", "Collapse the menu bar", "thanh menu menu bar hider an icon gon")

        // Tai thỏ & Giao diện
        add(.appearance, "Giao diện sáng / tối", "Light or dark appearance", "dark mode light mode theme che do toi sang")
        add(.appearance, "Ngôn ngữ", "Language", "tieng viet english vietnamese ngon ngu")
        add(.appearance, "Mở cùng máy", "Open at login", "khoi dong cung may startup login item tu mo khi bat may")
        add(.openMode, "Mở tai thỏ bằng rê chuột hay phím tắt", "Open the notch by hover or shortcut", "hover re chuot trigger hotkey phim tat")
        add(.openMode, "Rê chuột thì mở mục nào", "Which tab opens on hover", "default tab muc mac dinh gan nhat last used")
        add(.besideNotch, "Hiện nhạc đang phát bên tai thỏ", "Show now playing beside the notch", "music compact bai hat nhac")
        add(.besideNotch, "Hiện hẹn giờ / Pomodoro đang chạy", "Show running timer / Pomodoro", "timer compact dem nguoc")
        add(.besideNotch, "Đếm ngược cuộc họp sắp tới", "Upcoming meeting countdown", "calendar lich hop meeting")
        add(.besideNotch, "Hiện app đang ghi âm", "Show apps recording audio", "mic micro song am waveform")
        add(.besideNotch, "Hiện tiến trình tải về", "Show download progress", "downloads safari chrome airdrop tai ve")
        add(.besideNotch, "Tải xong tự thêm file vào Kệ file", "Add finished downloads to the Shelf", "shelf ke file")
        add(.notchScreens, "Đi theo màn hình có chuột", "Follow the screen with the pointer", "multi display nhieu man hinh pointer")
        add(.notchScreens, "Kiểu tai thỏ trên màn hình không có tai thỏ", "Notch style on screens without a notch", "dynamic island pill vien thuoc external man hinh ngoai floating")
        add(.notchScreens, "Cỡ tai thỏ", "Notch size", "size to nho lon")
        add(.notchScreens, "Hiện tai thỏ lúc rảnh", "Show the notch when idle", "idle pill luon hien")
        add(.notchScreens, "Tự ẩn tai thỏ khi app toàn màn hình", "Hide the notch in full-screen apps", "fullscreen xem phim")
        add(.sharing, "Kéo cửa sổ lên tai thỏ để chia bố cục", "Drag windows to the notch to arrange them", "snap zones chia doi nua man hinh keo cua so")
        add(.sharing, "Ẩn tai thỏ khi quay / chụp màn hình", "Hide the notch in screenshots & recordings", "capture an khi chia se screen share")
        add(.sharing, "Ẩn Bảng lớn & Ảnh ghim khi chụp cửa sổ", "Hide Big Board & Pinned Shots from captures", "big board pinned screenshot anh ghim")
        add(.sharing, "Chế độ Thuyết trình", "Presentation Mode", "zoom meet present slide khong lam phien do not disturb")

        // Thanh Menu
        add(.menuBarHider, "Thu gọn icon thanh menu", "Collapse menu bar icons", "separator vach phan cach an icon gon")
        add(.menuBarHider, "Tự thu gọn icon sau một lúc", "Auto-collapse icons after a delay", "auto hide tu dong an")
        add(.menuBarHider, "Rê chuột vào nút để bung icon ẩn", "Expand hidden icons on hover", "hover re chuot")
        add(.menuBarBattery, "Hiện chỉ báo pin trên thanh menu", "Show the battery indicator in the menu bar", "popover bang dieu khien nhanh quick panel")
        add(.menuBarStyle, "Kiểu icon pin trên thanh menu", "Battery icon style in the menu bar", "icon style kieu")
        add(.menuBarStyle, "Màu & kích thước icon pin", "Battery icon color & size", "monochrome don sac status colors mau trang thai")
        add(.menuBarPinned, "Hiện % pin AirPods / chuột cạnh pin Mac", "Show AirPods / mouse battery beside the Mac battery", "ghim thiet bi pin pinned")

        // Thông báo & Cảnh báo
        add(.alertBehavior, "Bật thông báo trên tai thỏ", "Turn on notch notifications", "banner notification enable tat thong bao")
        add(.alertBehavior, "Thông báo hiện bao lâu", "How long notifications stay", "duration thoi gian 2s 4s 6s")
        add(.alertBehavior, "Giữ thông báo cần thao tác tới khi bấm", "Keep actionable notifications until clicked", "actionable persistent anh vua chup")
        add(.alertBehavior, "Tạm dừng đếm ngược khi rê chuột vào thông báo", "Pause the countdown while hovering a notification", "pause hover rê chuột")
        add(.alertBehavior, "Thử thông báo", "Test a notification", "sample test thu thong bao mau")
        add(.alertCategories, "Kiểu Banner hay Gọn cho từng thông báo", "Banner or Compact style per notification", "compact preset tat ca banner thong minh smart")
        add(.alertCategories, "Thông báo Đã chép / Đã cắt (⌘C / ⌘X)", "Copied / Cut notification (⌘C / ⌘X)", "copy toast da chep")
        add(.alertCategories, "Thông báo tai nghe / Bluetooth vừa kết nối", "Headphones / Bluetooth connected notification", "airpods headphones")
        add(.alertCategories, "Thông báo độ sáng / âm lượng màn hình rời", "External display brightness / volume notification", "osd man hinh ngoai")
        add(.alertCategories, "Thông báo lấy mã màu", "Color code copied notification", "color picker eyedropper")
        add(.alertCategories, "Thông báo mất mạng / có mạng lại", "Internet lost / back notification", "wifi network internet offline online")
        add(.alertCategories, "Thông báo từ iPhone / iPad (Handoff)", "iPhone / iPad notifications (Handoff)", "continuity universal clipboard camera sidecar")
        add(.alertCategories, "Thông báo hết giờ đếm ngược", "Countdown finished notification", "timer dem nguoc het gio")
        add(.alertCategories, "Nhắc cuộc họp sắp bắt đầu", "Upcoming meeting alerts", "meeting lich hop calendar")
        add(.alertCategories, "Nhắc nghỉ mắt", "Eye break alerts", "20-20-20 nghi mat")
        add(.alertCategories, "Thông báo có bản cập nhật mới", "New update available notification", "update cap nhat")
        add(.alertCategories, "Thông báo ảnh vừa chụp & video vừa quay", "Screenshot & recording finished notification", "capture chup quay")
        add(.alertCategories, "Báo tệp thừa khi xoá ứng dụng", "Leftover files after deleting an app", "leftovers app trash go app")
        add(.alertCategories, "Nhắc cấp quyền hệ thống khi thiếu", "Prompt when a permission is missing", "quyen permission")
        add(.batteryAlerts, "Bật cảnh báo pin & nguồn", "Turn on battery & power alerts", "alerts enable")
        add(.batteryAlerts, "Viền sáng quanh màn hình khi cảnh báo", "Screen border glow for alerts", "edge glow vien sang cuong do intensity")
        add(.batteryAlerts, "Cảnh báo khi phụ kiện Bluetooth sắp hết pin", "Alert when a Bluetooth accessory battery is low", "airpods chuot ban phim low battery pin yeu")
        add(.batteryAlerts, "Tự đóng thông báo pin mặc định của macOS", "Auto-dismiss the default macOS battery alerts", "dismiss notification center")
        add(.powerSource, "Âm báo khi cắm / rút sạc", "Sound when charger plugged / unplugged", "plug unplug chime sound am thanh")
        add(.alertRules, "Cảnh báo khi pin đạt một mức (ví dụ 80%, 90%)", "Alert when the battery reaches a level (e.g. 80%, 90%)", "sac 80 90 100 threshold ngưỡng pin day")
        add(.alertRules, "Thêm quy tắc cảnh báo pin", "Add a battery alert rule", "add rule them quy tac")

        // Phím tắt, Quyền
        add(.shortcutsGeneral, "Phím mở từng mục của tai thỏ", "Shortcuts that open each notch tab", "hotkey open tai tho muc")
        add(.shortcutsGeneral, "Phím chụp / quay màn hình", "Screenshot / recording shortcuts", "screenshot record chup quay")
        add(.shortcutsGeneral, "Đổi hoặc tắt một phím tắt", "Change or disable a shortcut", "record shortcut doi phim xoa")
        add(.shortcutsWindows, "Bật phím tắt sắp xếp cửa sổ", "Turn on window layout shortcuts", "window management snap")
        add(.shortcutsWindows, "Đặt lại phím tắt cửa sổ về mặc định", "Reset window shortcuts to default", "reset defaults mac dinh")
        add(.shortcutsWindows, "Chia cửa sổ nửa màn hình / một phần ba / góc", "Snap a window to halves / thirds / corners", "tile layout chia doi nua goc")
        add(.permissions, "Quyền Trợ năng", "Accessibility permission", "accessibility phim tat cua so dan")
        add(.permissions, "Quyền Ghi màn hình", "Screen Recording permission", "screen recording chup quay")
        add(.permissions, "Quyền Micro & Camera", "Microphone & Camera permission", "mic webcam")
        add(.permissions, "Quyền Lịch & Lời nhắc", "Calendar & Reminders permission", "calendar reminders lich nhac")
        add(.permissions, "Quyền Bluetooth", "Bluetooth permission", "airpods")
        add(.permissions, "Quyền Truy cập ổ đĩa đầy đủ", "Full Disk Access permission", "full disk don dep cleaner")
        add(.permissions, "Quyền Tự động hoá (Notes / Music)", "Automation permission (Notes / Music)", "apple events notes music spotify")

        // Công cụ
        add(.clipboard, "Dán thẳng vào app khi bấm một mục", "Paste straight into the app on click", "direct paste dan ngay")
        add(.clipboard, "Tự đọc chữ trong ảnh đã copy (OCR)", "Read text inside copied images (OCR)", "ocr nhan dang chu text in screenshots")
        add(.clipboard, "Nhấn ⌃ hai lần để bật Copy liên tục", "Press ⌃ twice to turn on Paste Stack", "paste stack control double copy lien tuc")
        add(.clipboard, "Số mục Bộ nhớ tạm giữ lại", "How many clipboard items to keep", "limit history 20 50 100 200 lich su")
        add(.clipboard, "Xem trước tên trang của liên kết", "Show link titles", "link preview url")
        add(.clipboard, "Bảng ghim", "Pin boards", "board ghim pinned")
        add(.clipboard, "Không ghi khi copy từ app (ví dụ app mật khẩu)", "Ignore copies from some apps (e.g. password managers)", "excluded loai tru ignore mat khau password")
        add(.clipboard, "Sao lưu & nhập lại Bộ nhớ tạm", "Back up & restore the clipboard", "backup export import xuat nhap")
        add(.moveFiles, "Cắt & dán file trong Finder (⌘X rồi ⌘V)", "Cut & paste files in Finder (⌘X then ⌘V)", "move cut finder di chuyen file")
        add(.screenshots, "Đồng bộ với chụp màn hình của macOS", "Sync with macOS screenshots", "⌘⇧3 ⌘⇧4 ⌘⇧5 system screenshot")
        add(.screenshots, "Thư mục lưu ảnh chụp", "Where screenshots are saved", "folder save location thu muc")
        add(.screenshots, "Định dạng ảnh (PNG, JPG…)", "Image format (PNG, JPG…)", "format png jpg heic")
        add(.screenshots, "Hẹn giờ chụp màn hình", "Screenshot timer", "delay timer 3s 5s")
        add(.screenshots, "Tự sao chép ảnh chụp vào Bộ nhớ tạm", "Copy screenshots to the clipboard automatically", "auto copy clipboard")
        add(.screenshots, "Mở thẳng trình chỉnh sửa sau khi chụp", "Open the editor right after capturing", "editor annotate chu thich")
        add(.screenshots, "Chụp kèm bóng đổ cửa sổ / con trỏ chuột", "Include window shadow / mouse cursor", "shadow cursor bong do")
        add(.screenshots, "Âm thanh khi chụp", "Shutter sound", "shutter tieng chup")
        add(.recording, "Ghi màn hình (quay video)", "Record the screen (video)", "record screen recording quay phim")
        add(.recording, "Thư mục lưu video", "Where recordings are saved", "folder save location thu muc")
        add(.recording, "Kiểu nén video (H.264 / HEVC)", "Video format (H.264 / HEVC)", "codec dung luong file size chat luong quality")
        add(.recording, "Số khung hình mỗi giây", "Frames per second", "fps frame rate 30 60")
        add(.recording, "Đếm ngược trước khi quay", "Countdown before recording", "countdown 3s 5s")
        add(.recording, "Thu âm thanh của máy / micro", "Record computer sound / microphone", "audio system audio microphone mic tieng")
        add(.recording, "Hiện khung Webcam nổi khi quay", "Show a floating webcam while recording", "camera webcam")
        add(.recording, "Hiện vòng tròn khi click chuột", "Show a circle when you click", "click ripple highlight")
        add(.recording, "Hiện phím đang bấm khi quay", "Show the keys you press while recording", "keystroke keys hud phim")
        add(.recording, "Mở trình cắt & xuất GIF sau khi quay", "Open the trim & GIF editor after recording", "trim gif cat video")
        add(.calendar, "Nhắc lịch họp trước khi bắt đầu", "Alert before meetings start", "meeting join zoom meet teams webex")
        add(.calendar, "Nhắc trước bao nhiêu phút", "How many minutes before to alert", "lead time 1 3 5 10")
        add(.calendar, "Ẩn sự kiện cả ngày", "Hide all-day events", "all day")
        add(.calendar, "Chọn lịch nào được hiện", "Choose which calendars show", "visible calendars icloud google")
        add(.focus, "Nhắc nghỉ mắt 20-20-20", "20-20-20 eye break reminder", "nghi mat eye break rest eyes")
        add(.focus, "Chu kỳ nhắc nghỉ mắt", "Eye break interval", "15 20 30 45 phut")
        add(.focus, "Pomodoro tự chạy phiên tiếp theo", "Pomodoro starts the next round by itself", "auto start next phase")
        add(.focus, "Pomodoro báo trước 2 phút", "Pomodoro 2-minute heads-up", "warn two minutes")
        add(.focus, "Làm dịu màn hình khi nghỉ mắt", "Dim the screen during an eye break", "dim overlay lam toi")
        add(.translate, "Nút trợ lý nổi khi bôi đen chữ (Dịch, Từ điển, Đọc)", "Floating helper when you select text (Translate, Define, Speak)", "selection assist dich tra tu dien doc to speak define")
        add(.translate, "Tiền tệ quy đổi mặc định", "Default currency to convert to", "currency tien te vnd usd gia tien quy doi")
        add(.translate, "Tự cập nhật tỷ giá mỗi ngày", "Update exchange rates daily", "exchange rate ty gia online offline")
        add(.music, "Tìm lời bài hát trực tuyến", "Look up song lyrics online", "lyrics lrclib karaoke")
        add(.music, "Xem trước bài kế tiếp", "Preview the next song", "up next")
        add(.music, "Trình phát nhạc nổi", "Floating music player", "floating player mini window")

        // Máy Mac
        add(.chargeLimit, "Giới hạn mức sạc", "Charge limit", "sac 80 80% 100% bao ve pin battery health tuoi tho")
        add(.chargeLimit, "Mức giới hạn sạc (80%, 85%, 90%…)", "Target charge level (80%, 85%, 90%…)", "sac 80 85 90 95 target", boost: 10)
        add(.chargeLimit, "Sạc đầy 100% một lần", "Charge to 100% once", "override top up tam thoi")
        add(.powerPrefs, "Hiện nhiệt độ theo °F", "Show temperature in °F", "fahrenheit celsius")
        add(.powerPrefs, "Theo dõi app tốn pin", "Track apps that use the most energy", "energy nang luong top apps")
        add(.powerPrefs, "Biểu đồ lịch sử pin 14 ngày", "14-day battery history charts", "history chart bieu do nhiet do")
        add(.powerPrefs, "Khôi phục độ sáng khi tắt Nguồn điện thấp", "Restore brightness when Low Power Mode ends", "low power mode")
        add(.keepAwake, "Thời lượng giữ máy thức mặc định", "Default Keep Awake length", "caffeinate khong ngu duration")
        add(.keepAwake, "Tự dừng giữ máy thức khi pin dưới 10%", "Stop Keep Awake when battery is under 10%", "low battery")
        add(.keepAwake, "Cho phép trình bảo vệ màn hình chạy", "Allow the screen saver", "screen saver")
        add(.bluetoothDevices, "Hiện thiết bị Bluetooth trong bảng Thanh Menu", "Show Bluetooth devices in the menu bar panel", "popover")
        add(.bluetoothDevices, "Ghim thiết bị lên Thanh Menu", "Pin a device to the menu bar", "pin ghim")
        add(.bluetoothDevices, "Báo pin yếu cho từng thiết bị", "Low battery alert per device", "nguong threshold airpods")
        add(.bluetoothDevices, "Ẩn thiết bị khỏi danh sách", "Hide a device from the list", "hide an")
        add(.mouse, "Bật cuộn mượt cho chuột", "Turn on smooth scrolling", "smooth scroll con lan mouse wheel")
        add(.mouse, "Đảo chiều cuộn của chuột", "Reverse the mouse scroll direction", "reverse direction natural scroll")
        add(.mouse, "Tốc độ & độ mượt khi cuộn", "Scroll speed & smoothness", "speed acceleration gia toc curve")
        add(.mouse, "App không dùng cuộn mượt", "Apps that skip smooth scrolling", "exceptions exclusions loai tru game")
        add(.displays, "Chỉnh độ sáng & loa màn hình rời từ Mac", "Control an external display's brightness & speaker from your Mac", "ddc ci brightness volume contrast monitor")
        add(.displays, "Phím sáng bàn phím chỉnh màn hình rời", "Brightness keys control the external display", "f1 f2 keys phim sang")
        add(.displays, "Độ phân giải sắc nét (HiDPI)", "Sharp resolutions (HiDPI)", "resolution hidpi retina do phan giai")
        add(.displays, "Giảm sáng thêm dưới mức thấp nhất", "Dim below the lowest brightness", "extra dim giam sang sau")
        add(.displays, "Quét lại màn hình", "Rescan displays", "refresh detect")
        add(.displays, "Tắt Giảm sáng & Màu ấm", "Reset dimming & warm tint", "night shift tint mau am")
        add(.displays, "Đóng cửa sổ màn hình nổi & màn hình ảo", "Close floating display windows & virtual displays", "pip virtual display")
        add(.cleaner, "Chuyển tệp dọn dẹp vào Thùng rác", "Move cleaned files to the Trash", "trash an toan")
        add(.cleaner, "Quét cả bộ nhớ đệm của công cụ lập trình", "Include developer tool caches", "xcode derived data homebrew npm cache dev")
        add(.cleaner, "Tự quét khi mở mục Dọn dẹp", "Scan automatically when Cleaner opens", "auto scan")
        add(.cleaner, "Báo tệp thừa khi xoá ứng dụng", "Offer to remove leftovers when an app is deleted", "leftovers app trash")
        add(.cleaner, "Tệp lớn từ bao nhiêu MB", "Large file size threshold", "large file 50 100 250 500 mb")
        add(.cleaner, "Tệp cũ sau bao nhiêu ngày", "Mark files as old after", "old files 30 90 180 ngay")
        add(.cleaner, "Quyền Truy cập ổ đĩa đầy đủ cho Dọn dẹp", "Full Disk Access for Cleaner", "full disk")

        // Ứng dụng
        add(.appInfo, "Phiên bản & tác giả", "Version & author", "version author email github license giay phep lien he")
        add(.updates, "Tự kiểm tra cập nhật bao lâu một lần", "How often to check for updates", "daily weekly moi ngay moi tuan")
        add(.updates, "Khi có bản mới thì làm gì", "What to do when an update is available", "auto update tu dong cai dat")
        add(.updates, "Kiểm tra cập nhật ngay", "Check for updates now", "update version moi")
        add(.support, "Báo lỗi & chép nhật ký", "Report a bug & copy the log", "bug report log diagnostics chan doan")
        add(.support, "Mẹo dùng", "Tips", "tips huong dan help")
        return list
    }()
}
