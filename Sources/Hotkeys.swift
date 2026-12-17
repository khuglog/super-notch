// Super Notch — phím tắt toàn hệ thống (đổi được trong Cài đặt).
// Mặc định: ⌥⌘N ẩn / hiện, ⌃⇧1 → ⌃⇧0 mở thẳng 10 mục (1 Kệ file, 2 Bộ nhớ tạm, 3 Chụp & Quay, 4 Ghi chú & Lịch, 5 Dịch nhanh, 6 Tập trung, 7 Cửa sổ, 8 Màn hình, 9 Hệ thống, 0 Dọn dẹp), ⌃⇧L mở Bảng lớn.
// Chọn ⌃⇧ + số: Final Cut Pro đã dùng ⌥ + số, ⌃⌥ + số, ⇧⌥ + số, ⌃⌥⌘ + số;
// Finder dùng ⌃⌘ + số (nhóm theo); macOS dùng ⇧⌘3/4/5 và ⌃ + số.

import AppKit
import Combine
import SwiftUI
import Carbon.HIToolbox

struct KeyCombo: Equatable {
    var keyCode: UInt32
    var mods: UInt32
    var label: String

    var storage: String { "\(keyCode)|\(mods)|\(label)" }

    init(keyCode: UInt32, mods: UInt32, label: String) {
        self.keyCode = keyCode
        self.mods = mods
        self.label = label
    }

    init?(storage: String) {
        let parts = storage.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, let k = UInt32(parts[0]), let m = UInt32(parts[1]) else { return nil }
        keyCode = k
        mods = m
        label = String(parts[2])
    }

    var display: String { Self.modsString(mods) + label }

    static func modsString(_ m: UInt32) -> String {
        (m & UInt32(controlKey) != 0 ? "⌃" : "")
            + (m & UInt32(optionKey) != 0 ? "⌥" : "")
            + (m & UInt32(shiftKey) != 0 ? "⇧" : "")
            + (m & UInt32(cmdKey) != 0 ? "⌘" : "")
    }

    static func carbonMods(_ f: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if f.contains(.command) { m |= UInt32(cmdKey) }
        if f.contains(.option) { m |= UInt32(optionKey) }
        if f.contains(.control) { m |= UInt32(controlKey) }
        if f.contains(.shift) { m |= UInt32(shiftKey) }
        return m
    }

    static func cocoaMods(_ m: UInt32) -> NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if m & UInt32(cmdKey) != 0 { f.insert(.command) }
        if m & UInt32(optionKey) != 0 { f.insert(.option) }
        if m & UInt32(controlKey) != 0 { f.insert(.control) }
        if m & UInt32(shiftKey) != 0 { f.insert(.shift) }
        return f
    }

    static func label(for e: NSEvent) -> String {
        switch Int(e.keyCode) {
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_Home: return "↖"
        case kVK_End: return "↘"
        case kVK_PageUp: return "⇞"
        case kVK_PageDown: return "⇟"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        default:
            let ansiDigits: [Int: String] = [
                kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3", kVK_ANSI_4: "4",
                kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9",
            ]
            if let digit = ansiDigits[Int(e.keyCode)] { return digit }
            let unmod = e.characters(byApplyingModifiers: [])?.trimmingCharacters(in: .controlCharacters) ?? ""
            let raw = !unmod.isEmpty ? unmod : (e.charactersIgnoringModifiers ?? "")
            let s = raw.uppercased()
            return s.isEmpty ? "#\(e.keyCode)" : s
        }
    }
}

/// Việc mà một phím tắt làm. Thứ tự này cũng là số id đăng ký với hệ thống.
enum HotAction: String, CaseIterable, Identifiable {
    case toggleHidden, shelf, clipboard, capture, notes, translate, timer, windows, display, system, cleaner, library, captureRegion, captureScroll, captureWindow, captureOCR, captureMeasure, recordToggle, toggleMenuBarHider, togglePresentationMode, calendarSchedule, togglePomodoro, eyeBreakNow, floatingClipboard, toggleFloatingPlayer
    case winLeft, winRight, winTop, winBottom, winTopLeft, winTopRight, winBottomLeft, winBottomRight
    case winLeftThird, winCenterThird, winRightThird, winLeftTwoThirds, winRightTwoThirds, winMaximize, winCenter, winNextScreen
    case winRestore, winMinimize
    case winMultiTwoSide, winMultiTwoStack, winMultiThreeMain, winMultiThreeColumns, winMultiThreeRows, winMultiFourGrid, winMultiAll
    // Thêm mới luôn ở cuối: thứ tự là số id đăng ký với hệ thống.
    case winMultiCascade

    var id: String { rawValue }

    var tab: Tab? { Tab(rawValue: rawValue) }

    var windowLayout: WindowLayout? {
        switch self {
        case .winLeft: return .left
        case .winRight: return .right
        case .winTop: return .top
        case .winBottom: return .bottom
        case .winTopLeft: return .topLeft
        case .winTopRight: return .topRight
        case .winBottomLeft: return .bottomLeft
        case .winBottomRight: return .bottomRight
        case .winLeftThird: return .leftThird
        case .winCenterThird: return .centerThird
        case .winRightThird: return .rightThird
        case .winLeftTwoThirds: return .leftTwoThirds
        case .winRightTwoThirds: return .rightTwoThirds
        case .winMaximize: return .maximize
        case .winCenter: return .center
        case .winNextScreen: return .nextScreen
        default: return nil
        }
    }

    var multiLayout: MultiLayout? {
        switch self {
        case .winMultiTwoSide: return .twoSide
        case .winMultiTwoStack: return .twoStack
        case .winMultiThreeMain: return .threeMain
        case .winMultiThreeColumns: return .threeColumns
        case .winMultiThreeRows: return .threeRows
        case .winMultiFourGrid: return .fourGrid
        case .winMultiAll: return .all
        case .winMultiCascade: return .cascade
        default: return nil
        }
    }

    var isWindowAction: Bool {
        windowLayout != nil || multiLayout != nil || self == .winRestore || self == .winMinimize
    }

    static var generalActions: [HotAction] {
        allCases.filter { !$0.isWindowAction }
    }

    static var singleWindowActions: [HotAction] {
        [
            .winLeft, .winRight, .winTop, .winBottom,
            .winTopLeft, .winTopRight, .winBottomLeft, .winBottomRight,
            .winLeftThird, .winCenterThird, .winRightThird, .winLeftTwoThirds, .winRightTwoThirds,
            .winMaximize, .winCenter, .winNextScreen, .winRestore, .winMinimize
        ]
    }

    static var multiWindowActions: [HotAction] {
        [
            .winMultiTwoSide, .winMultiTwoStack, .winMultiThreeMain,
            .winMultiThreeColumns, .winMultiThreeRows, .winMultiFourGrid, .winMultiAll, .winMultiCascade
        ]
    }

    var title: String {
        if let wl = windowLayout {
            return L("Cửa sổ: \(wl.title)", "Window: \(wl.title)")
        }
        if let ml = multiLayout {
            return L("Xếp: \(ml.title)", "Arrange: \(ml.title)")
        }
        switch self {
        case .toggleHidden: return L("Ẩn / hiện Super Notch", "Hide / show Super Notch")
        case .translate: return L("Dịch nhanh chữ đang bôi đen", "Translate selected text")
        case .library: return L("Mở bảng lớn (Bộ nhớ tạm, Kệ file)", "Open the big board")
        case .captureRegion: return L("Chụp vùng màn hình", "Capture screen region")
        case .captureScroll: return L("Chụp cuộn trang (trang web dài)", "Scrolling capture (long page)")
        case .captureWindow: return L("Chụp cửa sổ", "Capture window")
        case .captureOCR: return L("Chụp chữ trên màn hình (OCR)", "Capture screen text (OCR)")
        case .captureMeasure: return L("Đo kích thước UI trên màn hình", "Measure UI on screen")
        case .recordToggle: return L("Bắt đầu / Dừng quay màn hình", "Start / Stop screen recording")
        case .toggleMenuBarHider: return L("Thu gọn / Hiện icon thanh menu", "Collapse / Expand menu bar icons")
        case .togglePresentationMode: return L("Bật / Tắt Chế độ Thuyết trình", "Toggle Presentation Mode")
        case .calendarSchedule: return L("Mở Lịch & Việc cần làm", "Open Calendar & Tasks")
        case .togglePomodoro: return L("Bắt đầu / Tạm dừng Pomodoro", "Start / Pause Pomodoro")
        case .eyeBreakNow: return L("Nghỉ mắt 20 giây ngay", "Take 20s Eye Break now")
        case .floatingClipboard: return L("Mở bảng nổi Bộ nhớ tạm cạnh con trỏ", "Open Floating Clipboard Panel near cursor")
        case .toggleFloatingPlayer: return L("Bật / Tắt trình phát nhạc nổi", "Toggle Floating Music Player")
        case .winRestore: return L("Trả lại vị trí cửa sổ", "Restore window position")
        case .winMinimize: return L("Thu nhỏ cửa sổ", "Minimize window")
        default: return L("Mở ", "Open ") + (tab?.title ?? "")
        }
    }

    static let digitCodes: [Int] = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                                    kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9, kVK_ANSI_0]

    var defaultCombo: KeyCombo? {
        let co = UInt32(controlKey | optionKey)
        switch self {
        case .toggleHidden:
            return KeyCombo(keyCode: UInt32(kVK_ANSI_N), mods: UInt32(cmdKey | optionKey), label: "N")
        case .library:
            return KeyCombo(keyCode: UInt32(kVK_ANSI_L), mods: UInt32(controlKey | shiftKey), label: "L")
        case .captureRegion:
            return KeyCombo(keyCode: UInt32(kVK_ANSI_A), mods: UInt32(controlKey | shiftKey), label: "A")
        case .captureScroll:
            return KeyCombo(keyCode: UInt32(kVK_ANSI_S), mods: UInt32(controlKey | shiftKey), label: "S")
        case .captureWindow:
            return KeyCombo(keyCode: UInt32(kVK_ANSI_W), mods: UInt32(controlKey | shiftKey), label: "W")
        case .captureOCR:
            return KeyCombo(keyCode: UInt32(kVK_ANSI_O), mods: UInt32(controlKey | shiftKey), label: "O")
        case .recordToggle:
            return KeyCombo(keyCode: UInt32(kVK_ANSI_R), mods: UInt32(controlKey | shiftKey), label: "R")
        case .floatingClipboard:
            return KeyCombo(keyCode: UInt32(kVK_ANSI_V), mods: UInt32(controlKey | shiftKey), label: "V")
        case .winLeft: return KeyCombo(keyCode: UInt32(kVK_LeftArrow), mods: co, label: "←")
        case .winRight: return KeyCombo(keyCode: UInt32(kVK_RightArrow), mods: co, label: "→")
        case .winTop: return KeyCombo(keyCode: UInt32(kVK_UpArrow), mods: co, label: "↑")
        case .winBottom: return KeyCombo(keyCode: UInt32(kVK_DownArrow), mods: co, label: "↓")
        case .winTopLeft: return KeyCombo(keyCode: UInt32(kVK_ANSI_U), mods: co, label: "U")
        case .winTopRight: return KeyCombo(keyCode: UInt32(kVK_ANSI_I), mods: co, label: "I")
        case .winBottomLeft: return KeyCombo(keyCode: UInt32(kVK_ANSI_J), mods: co, label: "J")
        case .winBottomRight: return KeyCombo(keyCode: UInt32(kVK_ANSI_K), mods: co, label: "K")
        case .winLeftThird: return KeyCombo(keyCode: UInt32(kVK_ANSI_D), mods: co, label: "D")
        case .winCenterThird: return KeyCombo(keyCode: UInt32(kVK_ANSI_F), mods: co, label: "F")
        case .winRightThird: return KeyCombo(keyCode: UInt32(kVK_ANSI_G), mods: co, label: "G")
        case .winLeftTwoThirds: return KeyCombo(keyCode: UInt32(kVK_ANSI_E), mods: co, label: "E")
        case .winRightTwoThirds: return KeyCombo(keyCode: UInt32(kVK_ANSI_T), mods: co, label: "T")
        case .winMaximize: return KeyCombo(keyCode: UInt32(kVK_Return), mods: co, label: "↩")
        case .winCenter: return KeyCombo(keyCode: UInt32(kVK_ANSI_C), mods: co, label: "C")
        case .winNextScreen: return KeyCombo(keyCode: UInt32(kVK_RightArrow), mods: UInt32(controlKey | optionKey | cmdKey), label: "→")
        case .winRestore: return KeyCombo(keyCode: UInt32(kVK_Delete), mods: co, label: "⌫")
        case .winMinimize: return KeyCombo(keyCode: UInt32(kVK_ANSI_M), mods: co, label: "M")
        case .winMultiTwoSide: return KeyCombo(keyCode: UInt32(kVK_ANSI_1), mods: co, label: "1")
        case .winMultiTwoStack: return KeyCombo(keyCode: UInt32(kVK_ANSI_2), mods: co, label: "2")
        case .winMultiThreeMain: return KeyCombo(keyCode: UInt32(kVK_ANSI_3), mods: co, label: "3")
        case .winMultiThreeColumns: return KeyCombo(keyCode: UInt32(kVK_ANSI_4), mods: co, label: "4")
        case .winMultiThreeRows: return KeyCombo(keyCode: UInt32(kVK_ANSI_5), mods: co, label: "5")
        case .winMultiFourGrid: return KeyCombo(keyCode: UInt32(kVK_ANSI_6), mods: co, label: "6")
        case .winMultiAll: return KeyCombo(keyCode: UInt32(kVK_ANSI_7), mods: co, label: "7")
        case .winMultiCascade: return KeyCombo(keyCode: UInt32(kVK_ANSI_8), mods: co, label: "8")
        default:
            guard let t = tab, let i = Tab.permanentTabs.firstIndex(of: t), i < Self.digitCodes.count else { return nil }
            let label = (i == 9) ? "0" : "\(i + 1)"
            return KeyCombo(keyCode: UInt32(Self.digitCodes[i]), mods: UInt32(controlKey | shiftKey), label: label)
        }
    }

    /// Phím mở mục chỉ chạy khi Cách mở tai thỏ có Phím tắt. Ẩn / hiện và Dịch nhanh luôn chạy.
    var opensNotch: Bool { tab != nil && self != .translate }

    /// Khối chức năng mà phím này thuộc về: khối tắt thì phím bị bỏ đăng ký. `nil` = phím lõi, không khối nào tắt được
    /// (`library` là ngoại lệ có luật riêng, xem `HotkeyCenter.featureAllows`).
    /// Liệt kê đủ mọi case (không `default`) để thêm phím mới là trình biên dịch bắt phải gán khối.
    var feature: Feature? {
        switch self {
        // Phím lõi / theo công tắc riêng (spec §6.4).
        case .toggleHidden, .library, .toggleMenuBarHider, .togglePresentationMode: return nil
        // Phím mở mục.
        case .shelf: return .shelf
        case .clipboard: return .clipboard
        case .capture: return .capture
        case .notes: return .notes
        case .translate: return .translate
        case .timer: return .timer
        case .windows: return .windows
        case .display: return .display
        case .system: return .system
        case .cleaner: return .cleaner
        case .captureRegion, .captureScroll, .captureWindow, .captureOCR, .captureMeasure, .recordToggle: return .capture
        case .calendarSchedule: return .notes
        case .togglePomodoro, .eyeBreakNow: return .timer
        case .floatingClipboard: return .clipboard
        case .toggleFloatingPlayer: return .media
        // Phím xếp cửa sổ.
        case .winLeft, .winRight, .winTop, .winBottom, .winTopLeft, .winTopRight, .winBottomLeft, .winBottomRight,
             .winLeftThird, .winCenterThird, .winRightThird, .winLeftTwoThirds, .winRightTwoThirds, .winMaximize, .winCenter, .winNextScreen,
             .winRestore, .winMinimize,
             .winMultiTwoSide, .winMultiTwoStack, .winMultiThreeMain, .winMultiThreeColumns, .winMultiThreeRows, .winMultiFourGrid, .winMultiAll,
             .winMultiCascade:
            return .windows
        }
    }
}

extension Notification.Name {
    static let rinHotkeysChanged = Notification.Name("SuperNotchHotkeysChanged")
    static let rinHotkeyRecorderWillStart = Notification.Name("SuperNotchHotkeyRecorderWillStart")
}

@MainActor
enum HotkeyCenter {
    private static var refs: [HotAction: EventHotKeyRef] = [:]
    private static var installed = false
    private static var suspended = false
    private static var activeRecorderAction: HotAction?
    /// Phím đăng ký không được (đang bị app khác giữ bằng phím tắt toàn hệ thống).
    static private(set) var failed: Set<HotAction> = []
    /// Theo dõi bật / tắt khối chức năng để đăng ký lại phím. Chỉ đăng ký một lần, trong `install()`.
    private static var featureSub: AnyCancellable?

    /// Các phím đã được đăng ký ở lần `registerAll()` gần nhất (kể cả phím bị app khác giữ, vì đã được thử).
    static var registered: Set<HotAction> { Set(refs.keys).union(failed) }

    private static func key(_ a: HotAction) -> String { "hotkey.\(a.rawValue)" }

    static func combo(_ a: HotAction) -> KeyCombo? {
        if let s = UserDefaults.standard.string(forKey: key(a)) {
            return s == "off" ? nil : KeyCombo(storage: s)
        }
        return a.defaultCombo
    }

    static func set(_ a: HotAction, _ c: KeyCombo?) {
        UserDefaults.standard.set(c?.storage ?? "off", forKey: key(a))
        registerAll()
    }

    static func reset(_ a: HotAction) {
        UserDefaults.standard.removeObject(forKey: key(a))
        registerAll()
    }

    static func resetWindowActions() {
        for a in HotAction.allCases where a.isWindowAction {
            UserDefaults.standard.removeObject(forKey: key(a))
        }
        registerAll()
    }

    static func isEnabled(_ a: HotAction) -> Bool {
        offReason(a, enabled: FeatureCenter.shared.enabled, windowHotkeys: Prefs.windowHotkeysEnabled, openMode: Prefs.openMode) == nil
    }

    /// Vì sao một phím đang không chạy (`nil` = đang chạy). Thứ tự ưu tiên: khối tắt, rồi công tắc phím cửa sổ, rồi Cách mở tai thỏ.
    enum OffReason: Equatable {
        /// Khối chức năng của phím đang tắt.
        case blockOff(Feature)
        /// ⌃⇧L: cả bốn khối của Bảng lớn đều tắt.
        case libraryEmpty
        case windowShortcutsOff
        case hoverMode
    }

    /// Luật thuần cho `isEnabled` và nhãn trong Cài đặt: không đọc UserDefaults hay `FeatureCenter`, nên kiểm thử được.
    static func offReason(_ a: HotAction, enabled: Set<Feature>, windowHotkeys: Bool, openMode: OpenMode) -> OffReason? {
        if !featureAllows(a, enabled: enabled) {
            if let f = a.feature { return .blockOff(f) }
            return .libraryEmpty
        }
        if a.isWindowAction { return windowHotkeys ? nil : .windowShortcutsOff }
        return (a.opensNotch && openMode == .hover) ? .hoverMode : nil
    }

    /// Luật thuần: khối của phím còn bật không. Phím không thuộc khối nào thì luôn được,
    /// trừ `library` (⌃⇧L) chỉ chạy khi còn ít nhất một thẻ Bảng lớn (Kệ file / Bộ nhớ tạm / Ghi chú / Dịch) bật.
    static func featureAllows(_ a: HotAction, enabled: Set<Feature>) -> Bool {
        if a == .library { return !LibraryTab.available(enabled: enabled).isEmpty }
        guard let f = a.feature else { return true }
        return enabled.contains(f)
    }

    /// Hành động khác đang dùng đúng tổ hợp này (để không cho gán trùng).
    static func owner(of c: KeyCombo, except a: HotAction) -> HotAction? {
        HotAction.allCases.first { $0 != a && combo($0).map { $0.keyCode == c.keyCode && $0.mods == c.mods } == true }
    }

    private static func install() {
        guard !installed else { return }
        installed = true
        // Đổi trạng thái khối là đăng ký lại phím. Publisher của @Published phát TRƯỚC khi gán `enabled`,
        // nên hoãn sang vòng lặp main kế tiếp để `isEnabled` đọc được giá trị mới.
        featureSub = FeatureCenter.shared.$enabled
            .dropFirst()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { _ in
                MainActor.assumeIsolated { HotkeyCenter.registerAll() }
            }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hk = EventHotKeyID()
            let st = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                       nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            guard st == noErr else { return st }
            let index = Int(hk.id)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { HotkeyCenter.fire(index: index) }
            }
            return noErr
        }, 1, &spec, nil, nil)
    }

    static func registerAll() {
        install()
        for (_, r) in refs { UnregisterEventHotKey(r) }
        refs = [:]
        failed = []
        if !suspended {
            for (i, a) in HotAction.allCases.enumerated() {
                guard isEnabled(a), let c = combo(a) else { continue }
                var ref: EventHotKeyRef?
                let id = EventHotKeyID(signature: OSType(0x524E_4348), id: UInt32(i + 1))
                let st = RegisterEventHotKey(c.keyCode, c.mods, id, GetApplicationEventTarget(), 0, &ref)
                if st == noErr, let ref { refs[a] = ref } else { failed.insert(a) }
            }
        }
        NotificationCenter.default.post(name: .rinHotkeysChanged, object: nil)
    }

    static func beginRecording(_ action: HotAction) {
        activeRecorderAction = action
        NotificationCenter.default.post(name: .rinHotkeyRecorderWillStart, object: action.rawValue)
        suspend(true)
    }

    static func endRecording(_ action: HotAction) {
        if activeRecorderAction == action {
            activeRecorderAction = nil
            suspend(false)
        }
    }

    /// Lúc đang ghi phím mới trong Cài đặt thì tạm bỏ mọi phím tắt, để phím vừa bấm tới được ô ghi.
    static func suspend(_ on: Bool) {
        guard suspended != on else { return }
        suspended = on
        registerAll()
    }

    private static func fire(index: Int) {
        let all = HotAction.allCases
        guard index >= 1, index <= all.count else { return }
        AppDelegate.shared?.perform(all[index - 1])
    }
}

/// Ô ghi phím tắt trong Cài đặt: bấm vào rồi nhấn tổ hợp mới. Esc để huỷ, ⌫ để tắt phím này.
struct KeyRecorder: View {
    let action: HotAction
    /// Theo dõi để nhãn "Đang tắt" tự đổi khi bật / tắt khối chức năng.
    @ObservedObject private var features = FeatureCenter.shared
    @State private var recording = false
    @State private var monitor: Any?
    @State private var combo: KeyCombo?
    @State private var note: String?
    @State private var failed = false

    var body: some View {
        VStack(alignment: .trailing, spacing: 3) {
            HStack(spacing: 6) {
                Button {
                    recording ? stop() : start()
                } label: {
                    Text(recording ? L("Nhấn phím…", "Press keys…") : (combo?.display ?? L("Tắt", "Off")))
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .frame(minWidth: 92)
                }
                .glassButton(prominent: recording)
                Button {
                    stop()
                    HotkeyCenter.reset(action)
                    refresh()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .buttonStyle(WindowIconButtonStyle(size: 24))
                .help(L("Về phím mặc định", "Reset to default"))
            }
            if let note {
                Text(note).font(.system(size: 10)).foregroundStyle(.orange)
            } else if failed && combo != nil {
                Text(L("Đang bị app khác giữ, chọn phím khác", "Taken by another app, pick another"))
                    .font(.system(size: 10)).foregroundStyle(.orange)
            } else if let reason = HotkeyCenter.offReason(action, enabled: features.enabled,
                                                          windowHotkeys: Prefs.windowHotkeysEnabled, openMode: Prefs.openMode) {
                Text(Self.offText(reason))
                    .font(.system(size: 10)).foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .onAppear { refresh() }
        .onDisappear { stop() }
        // Chuyển sang app khác hay đóng Cài đặt giữa chừng thì thôi ghi, trả phím tắt lại như cũ.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in stop() }
        .onReceive(NotificationCenter.default.publisher(for: .rinHotkeyRecorderWillStart)) { note in
            if (note.object as? String) != action.rawValue { stop() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .rinHotkeysChanged)) { _ in refresh() }
    }

    /// Dòng giải thích vì sao phím không chạy, đúng với nguyên nhân thật.
    static func offText(_ reason: HotkeyCenter.OffReason) -> String {
        switch reason {
        case .blockOff(let f): return L("Đang tắt vì chức năng \(f.title) đang tắt", "Off: \(f.title) is turned off")
        case .libraryEmpty: return L("Đang tắt vì các chức năng của Bảng lớn đang tắt", "Off: the Big Board features are turned off")
        case .windowShortcutsOff: return L("Đang tắt phím tắt cửa sổ", "Window shortcuts are off")
        case .hoverMode: return L("Đang tắt vì Cách mở tai thỏ là Rê chuột", "Off: open mode is Hover")
        }
    }

    private func refresh() {
        combo = HotkeyCenter.combo(action)
        failed = HotkeyCenter.failed.contains(action)
    }

    private func start() {
        note = nil
        recording = true
        HotkeyCenter.beginRecording(action)
        let window = NSApp.keyWindow
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            // Chỉ nhận phím bấm trong cửa sổ Cài đặt, phím ở cửa sổ khác của Super Notch để yên.
            guard window == nil || e.window === window else { return e }
            handle(e)
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if recording {
            recording = false
            HotkeyCenter.endRecording(action)
        }
    }

    private func handle(_ e: NSEvent) {
        let flags = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if Int(e.keyCode) == kVK_Escape && flags.isEmpty { stop(); return }
        if (Int(e.keyCode) == kVK_Delete || Int(e.keyCode) == kVK_ForwardDelete) && flags.isEmpty {
            stop()
            HotkeyCenter.set(action, nil)
            refresh()
            return
        }
        let mods = KeyCombo.carbonMods(flags)
        guard mods & UInt32(cmdKey | controlKey | optionKey) != 0 else {
            note = L("Cần giữ thêm ⌘, ⌃ hoặc ⌥", "Hold ⌘, ⌃ or ⌥ too")
            return
        }
        let c = KeyCombo(keyCode: UInt32(e.keyCode), mods: mods, label: KeyCombo.label(for: e))
        if let other = HotkeyCenter.owner(of: c, except: action) {
            note = L("Trùng với: ", "Already used by: ") + other.title
            return
        }
        note = nil
        stop()
        HotkeyCenter.set(action, c)
        refresh()
    }
}
