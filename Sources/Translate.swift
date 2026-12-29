// Super Notch — Dịch nhanh: bôi đen chữ ở app bất kỳ, bấm phím tắt, tai thỏ hiện bản dịch.
// Dịch bằng bộ dịch có sẵn của macOS (Translation, macOS 15+), chạy trên máy.
// Đọc chữ đang bôi đen cần quyền Trợ năng; chưa có quyền thì báo rõ, không tự lấy chữ khác thay vào.

import AppKit
import SwiftUI
import Carbon.HIToolbox
import NaturalLanguage
#if canImport(Translation)
import Translation
#endif

// MARK: - Đọc chữ đang bôi đen

@MainActor
enum Selection {
    /// Đọc chữ đang chọn qua Trợ năng. Trả về phần tử đang focus nếu cho phép thay chữ trực tiếp.
    static func read() -> (text: String?, element: AXUIElement?) {
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.25)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(sys, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let f = focused, CFGetTypeID(f) == AXUIElementGetTypeID() else { return (nil, nil) }
        let el = f as! AXUIElement
        AXUIElementSetMessagingTimeout(el, 0.25)
        var sel: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXSelectedTextAttribute as CFString, &sel) == .success,
              let s = sel as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return (nil, nil) }
        var settable: DarwinBoolean = false
        AXUIElementIsAttributeSettable(el, kAXSelectedTextAttribute as CFString, &settable)
        return (s, settable.boolValue ? el : nil)
    }

    // MARK: Chép dự phòng bằng ⌘C giả lập
    //
    // Quy tắc an toàn (mất bộ nhớ tạm của người dùng là lỗi nặng):
    // - ⌘C giả lập mang `syntheticCopyTag`. Người dùng tự bấm ⌘C / ⌘X trong lúc chờ thì HUỶ: thứ họ vừa chép là mới nhất, không trả lại gì cả.
    // - Phím ⌘ khác hoặc bấm chuột: bỏ kết quả (chữ bôi đen đã cũ) nhưng vẫn trả bộ nhớ tạm cũ.
    // - Chỉ dừng trình theo dõi bộ nhớ tạm trong lúc hỏi (≤ ~0,35 s), xong là mở lại ngay.
    // - App chép trễ: canh thêm `lateWatchSeconds`, chỉ trả lại khi đúng một lần đổi và người dùng chưa bấm gì.

    /// Mã nhận diện ⌘C giả lập của Super Notch (anh em với `syntheticPasteTag`).
    nonisolated static let syntheticCopyTag: Int64 = 0x534E4343

    /// Thời gian chờ tối đa của bản nhanh (Trợ lý nổi) và bản phím tắt Dịch nhanh.
    nonisolated static let quickPollSeconds: TimeInterval = 0.35
    nonisolated static let hotkeyPollSeconds: TimeInterval = 1.2
    nonisolated static let lateWatchSeconds: TimeInterval = 1.5
    private nonisolated static let pollStep: TimeInterval = 0.05

    enum FallbackInput: Equatable {
        /// ⌘C hoặc ⌘X.
        case copyOrCut
        case otherCommandKey
        case mouseDown
    }

    enum FallbackReaction: Equatable {
        case ignore
        /// Chữ bôi đen đã cũ: không hiện kết quả, nhưng vẫn trả bộ nhớ tạm.
        case dropResult
        /// Người dùng có thể vừa tự chép: không đụng vào bộ nhớ tạm nữa.
        case cancel
    }

    nonisolated static func fallbackReaction(to input: FallbackInput, userData: Int64, late: Bool) -> FallbackReaction {
        if input != .mouseDown && userData == syntheticCopyTag { return .ignore }
        // Lúc canh trễ, bấm chuột có thể là chọn mục Copy trong menu: không chắc thì không đụng vào.
        return input == .copyOrCut || late ? .cancel : .dropResult
    }

    /// Có được trả lại bộ nhớ tạm cũ không? Chỉ khi chưa bị huỷ và không ai đụng vào bộ nhớ tạm sau ⌘C của mình.
    nonisolated static func mayRestoreClipboard(cancelled: Bool, ourChangeCount: Int?, currentChangeCount: Int) -> Bool {
        guard !cancelled, let ours = ourChangeCount else { return false }
        return currentChangeCount == ours
    }

    /// VS Code, Cursor: không bôi đen gì mà ⌘C thì chép cả dòng. Trình soạn ghi rõ điều đó trong dữ liệu kèm theo.
    nonisolated static func isEmptySelectionCopy(_ customData: Data?) -> Bool {
        guard let customData, let mark = "\"isFromEmptySelection\":true".data(using: .utf16LittleEndian) else { return false }
        return customData.range(of: mark) != nil
    }

    private final class FallbackRun {
        let before: Int
        let saved: [[NSPasteboard.PasteboardType: Data]]
        var cancelled = false
        var dropResult = false
        var late = false
        var finished = false
        var monitors: [Any] = []
        init(before: Int, saved: [[NSPasteboard.PasteboardType: Data]]) {
            self.before = before
            self.saved = saved
        }
    }

    private static var currentRun: FallbackRun?

    /// App không cho đọc qua Trợ năng (Chrome, app Electron…): bấm ⌘C giúp rồi trả bộ nhớ tạm như cũ.
    static func copyFallback(_ done: @escaping @MainActor (String?) -> Void) {
        // Đợi buông ⌃⇧ của phím Dịch nhanh, không thì app nhận thành ⌃⇧C.
        waitForModifiersUp(tries: 30) {
            startRun(pollSeconds: hotkeyPollSeconds, busyRetries: 10, done: done)
        }
    }

    /// Bản rút gọn (~0,35 s) dùng cho Trợ lý nổi cạnh chữ bôi đen trên trình duyệt / Electron không trả `AXSelectedText`.
    static func copyFallbackQuick(_ done: @escaping @MainActor (String?) -> Void) {
        startRun(pollSeconds: quickPollSeconds, busyRetries: 0, done: done)
    }

    private static func startRun(pollSeconds: TimeInterval, busyRetries: Int, done: @escaping @MainActor (String?) -> Void) {
        // Đang có một lượt khác: không chồng lên (ảnh chụp bộ nhớ tạm của lượt sau sẽ là chữ của lượt trước).
        if let cur = currentRun, cur.late, NSPasteboard.general.changeCount == cur.before { finish(cur) }
        if currentRun != nil {
            guard busyRetries > 0 else { done(nil); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + pollStep) {
                MainActor.assumeIsolated { startRun(pollSeconds: pollSeconds, busyRetries: busyRetries - 1, done: done) }
            }
            return
        }
        let pb = NSPasteboard.general
        let run = FallbackRun(before: pb.changeCount, saved: snapshot(pb))
        currentRun = run
        ClipboardWatcher.shared?.pause(seconds: pollSeconds + 0.2)
        installCancelMonitors(run)
        postKey(kVK_ANSI_C, flags: .maskCommand, userData: syntheticCopyTag)
        poll(run, tries: Int((pollSeconds / pollStep).rounded(.up)), done: done)
    }

    private static func installCancelMonitors(_ run: FallbackRun) {
        let mask: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        let global = NSEvent.addGlobalMonitorForEvents(matching: mask) { event in
            let (input, userData) = fallbackInput(event)
            MainActor.assumeIsolated { handleInput(run, input, userData) }
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: mask) { event in
            let (input, userData) = fallbackInput(event)
            MainActor.assumeIsolated { handleInput(run, input, userData) }
            return event
        }
        run.monitors = [global, local].compactMap { $0 }
    }

    private nonisolated static func fallbackInput(_ event: NSEvent) -> (FallbackInput?, Int64) {
        guard event.type == .keyDown else { return (.mouseDown, 0) }
        let userData = event.cgEvent?.getIntegerValueField(.eventSourceUserData) ?? 0
        guard event.modifierFlags.contains(.command) else { return (nil, userData) }
        let key = Int(event.keyCode)
        return (key == kVK_ANSI_C || key == kVK_ANSI_X ? .copyOrCut : .otherCommandKey, userData)
    }

    private static func handleInput(_ run: FallbackRun, _ input: FallbackInput?, _ userData: Int64) {
        guard let input, !run.finished else { return }
        switch fallbackReaction(to: input, userData: userData, late: run.late) {
        case .ignore: break
        case .dropResult: run.dropResult = true
        case .cancel:
            run.cancelled = true
            finish(run)
        }
    }

    /// Gỡ theo dõi, mở lại trình theo dõi bộ nhớ tạm ngay.
    private static func finish(_ run: FallbackRun) {
        guard !run.finished else { return }
        run.finished = true
        for m in run.monitors { NSEvent.removeMonitor(m) }
        run.monitors = []
        if currentRun === run { currentRun = nil }
        ClipboardWatcher.shared?.resume()
    }

    private static func waitForModifiersUp(tries: Int, then: @escaping @MainActor () -> Void) {
        let held = CGEventSource.flagsState(.combinedSessionState)
            .intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift])
        if held.isEmpty || tries <= 0 { then(); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
            MainActor.assumeIsolated { waitForModifiersUp(tries: tries - 1, then: then) }
        }
    }

    /// Hỏi bộ nhớ tạm mỗi 50 ms đến hết thời gian chờ. Có đổi thì đọc chữ rồi trả lại bộ nhớ cũ ngay (nếu được phép).
    private static func poll(_ run: FallbackRun, tries: Int, done: @escaping @MainActor (String?) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + pollStep) {
            MainActor.assumeIsolated {
                if run.cancelled { done(nil); return }
                let pb = NSPasteboard.general
                let cur = pb.changeCount
                if cur != run.before {
                    let text = pb.string(forType: .string)
                    let wholeLine = isEmptySelectionCopy(pb.data(forType: NSPasteboard.PasteboardType("org.chromium.web-custom-data")))
                    giveBack(run, ourChangeCount: cur)
                    finish(run)
                    let usable = !run.dropResult && !wholeLine && text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                    done(usable ? text : nil)
                } else if tries > 1 {
                    poll(run, tries: tries - 1, done: done)
                } else {
                    run.late = true
                    ClipboardWatcher.shared?.resume()
                    watchLate(run, tries: Int(lateWatchSeconds / pollStep))
                    done(nil)
                }
            }
        }
    }

    /// App chép trễ hơn thời gian chờ: bộ nhớ tạm cũ vẫn được trả lại, miễn là người dùng chưa bấm gì.
    private static func watchLate(_ run: FallbackRun, tries: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + pollStep) {
            MainActor.assumeIsolated {
                guard !run.finished else { return }
                let cur = NSPasteboard.general.changeCount
                if cur != run.before {
                    if cur == run.before + 1 { giveBack(run, ourChangeCount: cur) }
                    finish(run)
                } else if tries > 1 {
                    watchLate(run, tries: tries - 1)
                } else {
                    finish(run)
                }
            }
        }
    }

    private static func giveBack(_ run: FallbackRun, ourChangeCount: Int) {
        let pb = NSPasteboard.general
        guard mayRestoreClipboard(cancelled: run.cancelled, ourChangeCount: ourChangeCount, currentChangeCount: pb.changeCount) else { return }
        restore(pb, run.saved)
        ClipboardWatcher.shared?.ignore(pb.changeCount)
        FileCutMove.shared.clipboardRestored(from: run.before, to: pb.changeCount)
    }

    /// Chụp mọi kiểu dữ liệu của bộ nhớ tạm (tối đa 25 MB; có PNG thì bỏ TIFF).
    /// `forStack` (Copy liên tục): bỏ các dấu `org.nspasteboard.*` và quá 25 MB thì bỏ cả bản chụp (trả rỗng).
    /// Trả lại bộ nhớ tạm thì giữ các dấu đó, để mật khẩu (ConcealedType) vẫn được app khác bỏ qua.
    static func snapshot(_ pb: NSPasteboard, forStack: Bool = false) -> [[NSPasteboard.PasteboardType: Data]] {
        let maxTotal = 25 * 1024 * 1024
        var total = 0
        var out: [[NSPasteboard.PasteboardType: Data]] = []
        for item in pb.pasteboardItems ?? [] {
            var d: [NSPasteboard.PasteboardType: Data] = [:]
            let types = item.types
            for t in types {
                if t.rawValue.hasPrefix("dyn.") || (forStack && t.rawValue.hasPrefix("org.nspasteboard.")) { continue }
                if t == .tiff && types.contains(.png) { continue }
                guard let data = item.data(forType: t) else { continue }
                if total + data.count > maxTotal {
                    if forStack { return [] }
                    continue
                }
                total += data.count
                d[t] = data
            }
            if !d.isEmpty { out.append(d) }
        }
        return out
    }

    static func restore(_ pb: NSPasteboard, _ snap: [[NSPasteboard.PasteboardType: Data]]) {
        pb.clearContents()
        let items = snap.map { d -> NSPasteboardItem in
            let it = NSPasteboardItem()
            for (t, data) in d { it.setData(data, forType: t) }
            return it
        }
        if !items.isEmpty { pb.writeObjects(items) }
    }

    /// Mã nhận diện phím ⌘V tổng hợp từ Super Notch (Dán ngay / Thay chỗ chọn) để PasteStack bỏ qua.
    static let syntheticPasteTag: Int64 = 0x534E5054

    static func postKey(_ key: Int, flags: CGEventFlags, userData: Int64? = nil) {
        let src = CGEventSource(stateID: .combinedSessionState)
        let down = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(key), keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(key), keyDown: false)
        down?.flags = flags
        up?.flags = flags
        if let userData {
            down?.setIntegerValueField(.eventSourceUserData, value: userData)
            up?.setIntegerValueField(.eventSourceUserData, value: userData)
        }
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    static func postDirectPaste() {
        postKey(kVK_ANSI_V, flags: .maskCommand, userData: syntheticPasteTag)
    }
}

// MARK: - Trạng thái dịch

struct TargetLanguage: Identifiable, Hashable {
    let code: String
    let name: String
    var id: String { code }

    static let all: [TargetLanguage] = [
        .init(code: "auto", name: L("Tự động: Việt ⇄ Anh", "Auto: Vietnamese ⇄ English")),
        .init(code: "vi", name: "Tiếng Việt"),
        .init(code: "en", name: "English"),
        .init(code: "ja", name: "日本語"),
        .init(code: "ko", name: "한국어"),
        .init(code: "zh-Hans", name: L("中文 (giản thể)", "中文 (简体)")),
        .init(code: "zh-Hant", name: L("中文 (phồn thể)", "中文 (繁體)")),
        .init(code: "fr", name: "Français"),
        .init(code: "de", name: "Deutsch"),
        .init(code: "es", name: "Español"),
        .init(code: "th", name: "ไทย"),
        .init(code: "id", name: "Bahasa Indonesia"),
    ]

    static func name(_ code: String?) -> String {
        guard let code else { return L("Tự nhận", "Detect") }
        if let t = all.first(where: { $0.code == code }), code != "auto" { return t.name }
        return Locale(identifier: appIsVietnamese ? "vi" : "en").localizedString(forIdentifier: code)?.capitalized ?? code
    }
}

@MainActor
final class TranslateModel: ObservableObject {
    static let shared = TranslateModel()

    enum Replace { case none, ax(AXUIElement), paste }

    @Published var input = ""
    @Published var output = ""
    @Published var status: String?
    @Published var busy = false
    @Published var needsPermission = false
    @Published var target = UserDefaults.standard.string(forKey: "translateTarget") ?? "auto" {
        didSet { UserDefaults.standard.set(target, forKey: "translateTarget") }
    }
    @Published var requestID = 0
    @Published var sourceCode: String?
    @Published var targetCode = "vi"
    @Published var showLanguageHelp = false
    var replace: Replace = .none

    var canReplace: Bool {
        if case .none = replace { return false }
        return !output.isEmpty
    }

    static var engineAvailable: Bool {
        if #available(macOS 15.0, *) { return true }
        return false
    }

    // MARK: Bắt đầu

    /// Bấm phím Dịch nhanh: lấy chữ đang bôi đen ở app đang dùng rồi mở tai thỏ.
    func startFromHotkey() {
        // Khối Dịch tắt: mọi lối gọi (kể cả sau này) đều không khởi động Dịch.
        guard FeatureCenter.shared.isEnabled(.translate) else { return }
        guard let ctrl = AppDelegate.shared?.controller, let m = AppDelegate.shared?.model else { return }
        if m.expanded && m.tab == .translate && ctrl.panel.isKeyWindow {
            ctrl.collapse()
            return
        }
        if m.hidden { AppDelegate.shared?.toggleHidden() }
        guard Access.trusted else {
            // Không tự bật hộp thoại xin quyền (nó làm tai thỏ đóng ngay): hiện thẻ hướng dẫn kèm nút.
            needsPermission = true
            replace = .none
            ctrl.expand(tab: .translate, byKeyboard: true)
            return
        }
        needsPermission = false
        let r = Selection.read()
        if let text = r.text {
            replace = r.element.map { .ax($0) } ?? .paste
            begin(text)
            ctrl.expand(tab: .translate, byKeyboard: true)
            return
        }
        // Đang mở tai thỏ để gõ thì ⌘C sẽ rơi vào chính Super Notch: chỉ dùng cách này khi app khác đang được gõ.
        guard !ctrl.panel.isKeyWindow else {
            noSelection()
            ctrl.expand(tab: .translate, byKeyboard: true)
            return
        }
        Selection.copyFallback { text in
            if let text {
                self.replace = .paste
                self.begin(text)
            } else {
                self.noSelection()
            }
            ctrl.expand(tab: .translate, byKeyboard: true)
        }
    }

    /// Dịch một đoạn có sẵn (chuột phải trong Bộ nhớ tạm).
    func start(text: String) {
        guard FeatureCenter.shared.isEnabled(.translate) else { return }
        replace = .none
        needsPermission = false
        begin(text)
        AppDelegate.shared?.controller.expand(tab: .translate)
    }

    private func noSelection() {
        replace = .none
        input = ""
        output = ""
        status = L("Chưa thấy chữ đang bôi đen. Bôi đen chữ rồi bấm lại, hoặc gõ / dán chữ vào ô bên trái.", "No selected text found. Select text and press again, or type / paste into the box on the left.")
    }

    private func begin(_ text: String) {
        input = String(text.prefix(5000))
        translate()
    }

    // MARK: Dịch

    func translate() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            busy = false
            requestID += 1
            output = ""
            return
        }
        let rec = NLLanguageRecognizer()
        rec.processString(text)
        let detected = rec.dominantLanguage.map { Self.normalize($0.rawValue) }
        sourceCode = detected
        if target == "auto" {
            targetCode = detected == "vi" ? "en" : "vi"
        } else {
            targetCode = target
        }
        if detected == targetCode {
            busy = false
            requestID += 1
            output = text
            status = L("Đoạn này đã là \(TargetLanguage.name(targetCode)), chọn ngôn ngữ khác ở trên nếu muốn.", "This is already \(TargetLanguage.name(targetCode)); pick another language above if you like.")
            return
        }
        output = ""
        status = nil
        showLanguageHelp = false
        guard Self.engineAvailable else {
            busy = false
            requestID += 1
            status = L("Bộ dịch có sẵn của Mac cần macOS 15 trở lên. Bấm Mở Google Dịch để dịch đoạn này.", "The Mac\'s built-in translator needs macOS 15 or later. Click Open Google Translate to translate this.")
            return
        }
        busy = true
        requestID += 1
    }

    /// Mã ngôn ngữ của NaturalLanguage → mã của bộ dịch (zh-Hans, zh-Hant giữ nguyên).
    static func normalize(_ code: String) -> String {
        if code.hasPrefix("zh") { return code }
        return String(code.prefix(2))
    }

    func finish(_ text: String) {
        busy = false
        status = nil
        output = text
    }

    func fail(_ message: String, languageHelp: Bool = false) {
        busy = false
        status = message
        showLanguageHelp = languageHelp
    }

    // MARK: Sau khi dịch

    func copyOutput() {
        guard !output.isEmpty else { return }
        ClipboardWatcher.shared?.copyText(output, source: L("Super Notch · Dịch nhanh", "Super Notch · Quick Translate"))
        status = L("Đã chép bản dịch", "Translation copied")
    }

    func replaceSelection() {
        guard !output.isEmpty else { return }
        switch replace {
        case .ax(let el):
            if AXUIElementSetAttributeValue(el, kAXSelectedTextAttribute as CFString, output as CFTypeRef) == .success {
                AppDelegate.shared?.controller.collapse()
                return
            }
            pasteReplace()
        case .paste:
            pasteReplace()
        case .none:
            break
        }
    }

    /// App không cho thay chữ trực tiếp: dán bản dịch đè lên chữ đang chọn, xong trả bộ nhớ tạm như cũ.
    private func pasteReplace() {
        let pb = NSPasteboard.general
        let saved = Selection.snapshot(pb)
        let injectedChange = ClipboardWatcher.writeQuietly(string: output)
        AppDelegate.shared?.controller.collapse()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            // Tai thỏ còn giữ phím thì ⌘V sẽ rơi vào Super Notch: thôi, để bản dịch trong bộ nhớ tạm cho người dùng tự dán.
            if MainActor.assumeIsolated({ AppDelegate.shared?.controller.panel.isKeyWindow ?? false }) {
                MainActor.assumeIsolated {
                    ClipboardWatcher.shared?.copyText(TranslateModel.shared.output, source: L("Super Notch · Dịch nhanh", "Super Notch · Quick Translate"))
                }
                return
            }
            MainActor.assumeIsolated { Selection.postDirectPaste() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                MainActor.assumeIsolated {
                    guard pb.changeCount == injectedChange else { return }
                    Selection.restore(pb, saved)
                    ClipboardWatcher.shared?.ignore(pb.changeCount)
                }
            }
        }
    }

    func openGoogle() {
        var c = URLComponents(string: "https://translate.google.com/")!
        c.queryItems = [
            URLQueryItem(name: "sl", value: "auto"),
            URLQueryItem(name: "tl", value: target == "auto" ? targetCode : target),
            URLQueryItem(name: "text", value: input),
            URLQueryItem(name: "op", value: "translate"),
        ]
        if let u = c.url { NSWorkspace.shared.open(u) }
        AppDelegate.shared?.controller.collapse()
    }

    static func openLanguageSettings() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension") {
            NSWorkspace.shared.open(u)
        }
        AppDelegate.shared?.controller.collapse()
    }
}

// MARK: - Bộ dịch (macOS 15+)

#if canImport(Translation)
@available(macOS 15.0, *)
struct TranslationRunner: View {
    @ObservedObject var t: TranslateModel
    @State private var config: TranslationSession.Configuration?

    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .translationTask(config) { session in
                let (text, rid, src, tgt) = await MainActor.run {
                    (t.input, t.requestID, t.sourceCode.map { Locale.Language(identifier: $0) }, Locale.Language(identifier: t.targetCode))
                }
                // Kiểm gói ngôn ngữ trước: chưa tải thì chỉ đường, không để macOS bật hộp thoại tải
                // (hộp thoại đó không hiện tốt trong tai thỏ và làm tai thỏ đóng giữa chừng).
                let availability = LanguageAvailability()
                let status: LanguageAvailability.Status
                if let src {
                    status = await availability.status(from: src, to: tgt)
                } else {
                    status = (try? await availability.status(for: text, to: tgt)) ?? .supported
                }
                switch status {
                case .installed:
                    break
                case .supported:
                    await MainActor.run {
                        guard t.requestID == rid else { return }
                        t.fail(L("Máy chưa tải gói \(TargetLanguage.name(t.sourceCode)) → \(TargetLanguage.name(t.targetCode)). Tải ở Cài đặt hệ thống → Chung → Ngôn ngữ & Vùng → Ngôn ngữ dịch, xong bấm Dịch.", "The \(TargetLanguage.name(t.sourceCode)) → \(TargetLanguage.name(t.targetCode)) language pack isn\'t downloaded. Get it in System Settings → General → Language & Region → Translation Languages, then click Translate."), languageHelp: true)
                    }
                    return
                default:
                    await MainActor.run {
                        guard t.requestID == rid else { return }
                        t.fail(L("Bộ dịch của Mac chưa hỗ trợ cặp ngôn ngữ này.", "The Mac\'s translator doesn\'t support this language pair yet."))
                    }
                    return
                }
                do {
                    let r = try await session.translate(text)
                    await MainActor.run {
                        guard t.requestID == rid else { return }
                        t.finish(r.targetText)
                    }
                } catch is CancellationError {
                    // Đã có yêu cầu dịch mới thay chỗ, bỏ qua.
                } catch {
                    await MainActor.run {
                        guard t.requestID == rid else { return }
                        t.fail(L("Chưa dịch được. Thử lại, hoặc kiểm gói ngôn ngữ ở Cài đặt hệ thống → Chung → Ngôn ngữ & Vùng → Ngôn ngữ dịch.", "Couldn\'t translate. Try again, or check the language packs in System Settings → General → Language & Region → Translation Languages."), languageHelp: true)
                    }
                }
            }
            .onChange(of: t.requestID) { run() }
            .onAppear { if t.busy { run() } }
    }

    private func run() {
        let src = t.sourceCode.map { Locale.Language(identifier: $0) }
        let tgt = Locale.Language(identifier: t.targetCode)
        if config == nil || config?.source != src || config?.target != tgt {
            config = TranslationSession.Configuration(source: src, target: tgt)
        } else {
            config?.invalidate()
        }
    }
}
#endif

// MARK: - Giao diện

/// Hàng nổi bật của Dịch nhanh: 3 mục con (Dịch / Từ điển / Tiền tệ), công tắc Trợ lý bôi đen, quy đổi nhanh và Bảng lớn.
struct TranslateHeaderAccessory: View {
    @ObservedObject var m: NotchModel
    @ObservedObject var t = TranslateModel.shared
    @ObservedObject private var assist = SelectionAssistController.shared

    var body: some View {
        HStack(spacing: 6) {
            NotchSubTabBar(items: TranslateHubSubTab.allCases, selection: $m.translateSubTab, tint: Tab.translate.tint)
            Spacer(minLength: 0)
            if m.translateSubTab == .translate,
               let parsed = CurrencyParser.parse(t.input),
               let conv = ExchangeRateStore.shared.convert(parsed) {
                Button {
                    ClipboardWatcher.shared?.copyText(conv.formattedTarget, source: L("Super Notch · Quy đổi tiền", "Super Notch · Currency"))
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "dollarsign.circle.fill")
                        Text(conv.compactSummary).monospacedDigit()
                    }
                }
                .buttonStyle(NotchButtonStyle(.tinted, tint: NotchPalette.positive, size: .micro))
            }
            Button {
                assist.enabled.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text(L("Trợ lý bôi đen", "Selection Pill"))
                }
            }
            .buttonStyle(NotchChipStyle(selected: assist.enabled, size: .compact))
            .help(L("Bật/tắt thanh trợ lý nổi cạnh chữ hoặc giá tiền đang bôi đen", "Toggle floating helper pill next to highlighted text or prices"))

            if !LibraryWindow.shared.isFrontmost {
                NotchMiniIconButton(
                    symbol: "arrow.up.left.and.arrow.down.right",
                    size: 26,
                    iconSize: 11,
                    help: L("Mở bảng lớn (\(HotkeyCenter.combo(.library)?.display ?? "⌃⇧L"))", "Open Big Board (\(HotkeyCenter.combo(.library)?.display ?? "⌃⇧L"))")
                ) {
                    AppDelegate.shared?.showLibrary(.translate)
                }
            }
        }
    }
}

struct TranslateView: View {
    @ObservedObject var m: NotchModel
    /// Chỉ Bảng lớn đặt true (nó không có header của tai thỏ).
    var showsSubTabs = false
    @ObservedObject var t = TranslateModel.shared
    @ObservedObject private var perms = PermissionCenter.shared
    @ObservedObject private var speech = SpeechService.shared
    /// Bảng lớn bật: bố cục rộng rãi giãn kín cửa sổ; tai thỏ giữ bố cục gọn.
    @Environment(\.roomyLayout) private var roomy

    var body: some View {
        VStack(alignment: .leading, spacing: roomy ? BigBoardMetrics.spacing : 8) {
            // Bảng lớn vẽ hàng mục con ngay trên nội dung; trên tai thỏ hàng này nằm ở header.
            if showsSubTabs { TranslateHeaderAccessory(m: m) }
            Group {
                switch m.translateSubTab {
                case .translate:
                    if t.needsPermission && !perms.accessibilityTrusted {
                        permissionCard
                    } else if roomy {
                        roomyContent
                    } else {
                        content
                    }
                case .dictionary:
                    DictionaryNotchView()
                case .currency:
                    CurrencyNotchView(input: CurrencyParser.parse(t.input) != nil ? t.input : "")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: roomy ? .infinity : nil, alignment: .topLeading)
        }
        .background(runner)
        .onChange(of: perms.accessibilityTrusted) { _, granted in
            if granted { t.needsPermission = false }
        }
    }

    @ViewBuilder private var runner: some View {
        #if canImport(Translation)
        if #available(macOS 15.0, *) { TranslationRunner(t: t) }
        #endif
    }

    private var permissionCard: some View {
        HStack(spacing: 16) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 26))
                .foregroundStyle(Color.orange)
                .frame(width: 54, height: 54)
                .background(Circle().fill(Color.orange.opacity(0.15)))
            VStack(alignment: .leading, spacing: 5) {
                Text(L("Cần quyền Trợ năng để đọc chữ bạn đang bôi đen", "Needs Accessibility access to read the text you selected"))
                    .font(.system(size: 14, weight: .semibold))
                Text(L("Cài đặt hệ thống → Quyền riêng tư & Bảo mật → Trợ năng → bật Super Notch. Bật xong bôi đen chữ rồi bấm lại phím Dịch nhanh.", "System Settings → Privacy & Security → Accessibility → turn on Super Notch. Then select text and press the Quick Translate shortcut again."))
                    .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button(L("Mở Cài đặt Trợ năng", "Open Accessibility Settings")) {
                        PermissionCenter.shared.requestAccessibility(collapseNotch: true)
                    }
                    .buttonStyle(PillButton(prominent: true))
                    Button(L("Đặt lại & cấp lại", "Reset & Re-grant")) {
                        Access.resetAndGrant(collapseNotch: true)
                    }
                    .buttonStyle(PillButton())
                    Button(L("Kiểm tra lại", "Check again")) {
                        PermissionCenter.shared.refresh()
                        if perms.accessibilityTrusted { t.needsPermission = false }
                    }
                    .buttonStyle(PillButton())
                    Button(L("Tự gõ chữ để dịch", "Type text to translate")) { t.needsPermission = false }
                        .buttonStyle(PillButton())
                }
                .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 8)
    }

    private var content: some View {
        VStack(spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 5) {
                        Text(t.sourceCode.map { TargetLanguage.name($0) } ?? L("Chữ gốc", "Original"))
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
                        Spacer(minLength: 0)
                        if !t.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            let words = t.input.split(whereSeparator: { $0.isWhitespace }).count
                            if words <= 3 && t.input.count <= 42 {
                                NotchMiniIconButton(symbol: "character.book.closed", size: 20, iconSize: 9.5, help: L("Tra từ điển", "Define")) {
                                    DictionaryModel.shared.lookup(t.input)
                                    withAnimation(HoverAnim.layout) { m.translateSubTab = .dictionary }
                                }
                            }
                            let speakingSrc = speech.isSpeaking && speech.activeTag == "tr-src"
                            NotchMiniIconButton(
                                symbol: speakingSrc ? "speaker.wave.2.fill" : "speaker.wave.2",
                                size: 20,
                                iconSize: 9.5,
                                foreground: speakingSrc ? NotchPalette.accent : .white.opacity(0.75),
                                tint: speakingSrc ? NotchPalette.accent : nil,
                                help: L("Đọc văn bản gốc", "Speak original")
                            ) {
                                speech.toggleSpeak(t.input, languageCode: t.sourceCode, tag: "tr-src")
                            }
                        }
                    }
                    ZStack(alignment: .topLeading) {
                        TextEditor(text: $t.input)
                            .font(.system(size: 12.5))
                            .scrollContentBackground(.hidden)
                            .padding(5)
                            .onKeyPress(.return, phases: .down) { press in
                                guard press.modifiers.contains(.command) else { return .ignored }
                                t.translate()
                                return .handled
                            }
                        if t.input.isEmpty {
                            Text(L("Gõ hoặc dán chữ vào đây · ⌘ Enter để dịch", "Type or paste text here · ⌘ Enter to translate"))
                                .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.35))
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .allowsHitTesting(false)
                        }
                    }
                    .frame(height: 104)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.08)))
                    .hoverOutline()
                }
                Image(systemName: "arrow.right").font(.system(size: 12, weight: .bold)).foregroundStyle(.white.opacity(0.4))
                    .padding(.top, 60)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 5) {
                        Picker("", selection: $t.target) {
                            ForEach(TargetLanguage.all) { l in Text(l.name).tag(l.code) }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(maxWidth: 190, alignment: .leading)
                        .hoverPop(scale: 1.03)
                        .onChange(of: t.target) { t.translate() }
                        Spacer(minLength: 0)
                        if !t.output.isEmpty {
                            let speakingOut = speech.isSpeaking && speech.activeTag == "tr-out"
                            NotchMiniIconButton(
                                symbol: speakingOut ? "speaker.wave.2.fill" : "speaker.wave.2",
                                size: 20,
                                iconSize: 9.5,
                                foreground: speakingOut ? NotchPalette.accent : .white.opacity(0.75),
                                tint: speakingOut ? NotchPalette.accent : nil,
                                help: L("Đọc bản dịch", "Speak translation")
                            ) {
                                speech.toggleSpeak(t.output, languageCode: t.targetCode, tag: "tr-out")
                            }
                        }
                    }
                    ZStack(alignment: .topLeading) {
                        ScrollView(.vertical, showsIndicators: false) {
                            Text(t.output.isEmpty ? " " : t.output)
                                .font(.system(size: 12.5))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                        }
                        if t.busy {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text(L("Đang dịch…", "Translating…")).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                            }
                            .padding(10)
                        }
                    }
                    .frame(height: 104)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.14)))
                    .hoverOutline()
                }
            }
            HStack(spacing: 8) {
                Text(t.status ?? (t.canReplace ? L("Thay chỗ chọn: đưa bản dịch vào đúng chỗ bạn vừa bôi đen", "Replace selection: put the translation where you selected the text") : L("Dịch trên máy bằng bộ dịch của macOS", "Translated on-device by macOS")))
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).lineLimit(2)
                Spacer(minLength: 4)
                if t.showLanguageHelp {
                    Button(L("Ngôn ngữ dịch", "Translation Languages")) { TranslateModel.openLanguageSettings() }.buttonStyle(PillButton())
                }
                if !TranslateModel.engineAvailable {
                    Button(L("Mở Google Dịch", "Open Google Translate")) { t.openGoogle() }.buttonStyle(PillButton(prominent: true))
                } else {
                    Button(L("Dịch", "Translate")) { t.translate() }.buttonStyle(PillButton())
                }
                Button(L("Sao chép", "Copy")) { t.copyOutput() }.buttonStyle(PillButton()).disabled(t.output.isEmpty)
                if t.canReplace {
                    Button(L("Thay chỗ chọn", "Replace selection")) { t.replaceSelection() }.buttonStyle(PillButton(prominent: true))
                }
            }
        }
    }

    // MARK: Bố cục rộng rãi (Bảng lớn)

    /// Khoảng giữa hai ô, chứa mũi tên →.
    private static let arrowGutter: CGFloat = 40

    private var placeholder: String {
        L("Gõ hoặc dán chữ vào đây · ⌘ Enter để dịch", "Type or paste text here · ⌘ Enter to translate")
    }

    /// Hai ô gõ / bản dịch giãn kín chiều cao còn lại, mũi tên nằm giữa theo chiều dọc, thanh nút ghim ở đáy.
    private var roomyContent: some View {
        VStack(spacing: BigBoardMetrics.spacing) {
            VStack(spacing: 8) {
                HStack(spacing: 0) {
                    roomySourceHeader.frame(maxWidth: .infinity)
                    Color.clear.frame(width: Self.arrowGutter, height: 1)
                    roomyTargetHeader.frame(maxWidth: .infinity)
                }
                HStack(spacing: 0) {
                    roomySourcePane
                    Image(systemName: "arrow.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.35))
                        .frame(width: Self.arrowGutter)
                        .accessibilityHidden(true)
                    roomyOutputPane
                }
                .frame(maxHeight: .infinity)
            }
            roomyActionBar
        }
    }

    private var hasInput: Bool { !t.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var roomySourceHeader: some View {
        HStack(spacing: 6) {
            Text(t.sourceCode.map { TargetLanguage.name($0) } ?? L("Chữ gốc", "Original"))
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(NotchPalette.textSecondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            if hasInput {
                Text(L("\(t.input.count) ký tự", "\(t.input.count) characters"))
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(NotchPalette.textMuted)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.trailing, 2)
                let words = t.input.split(whereSeparator: { $0.isWhitespace }).count
                if words <= 3 && t.input.count <= 42 {
                    NotchMiniIconButton(symbol: "character.book.closed", size: BigBoardMetrics.iconButton, iconSize: BigBoardMetrics.iconSymbol, help: L("Tra từ điển", "Define")) {
                        DictionaryModel.shared.lookup(t.input)
                        withAnimation(HoverAnim.layout) { m.translateSubTab = .dictionary }
                    }
                }
                let speakingSrc = speech.isSpeaking && speech.activeTag == "tr-src"
                NotchMiniIconButton(
                    symbol: speakingSrc ? "speaker.wave.2.fill" : "speaker.wave.2",
                    size: BigBoardMetrics.iconButton,
                    iconSize: BigBoardMetrics.iconSymbol,
                    foreground: speakingSrc ? NotchPalette.accent : .white.opacity(0.75),
                    tint: speakingSrc ? NotchPalette.accent : nil,
                    help: L("Đọc văn bản gốc", "Speak original")
                ) {
                    speech.toggleSpeak(t.input, languageCode: t.sourceCode, tag: "tr-src")
                }
            }
        }
        .padding(.leading, 4)
        .frame(height: BigBoardMetrics.iconButton + 2)
    }

    private var roomyTargetHeader: some View {
        HStack(spacing: 6) {
            NotchPillMenu(title: TargetLanguage.all.first { $0.code == t.target }?.name ?? TargetLanguage.name(t.target), symbol: "globe") {
                ForEach(TargetLanguage.all) { l in
                    Button {
                        t.target = l.code
                    } label: {
                        if t.target == l.code {
                            Label(l.name, systemImage: "checkmark")
                        } else {
                            Text(l.name)
                        }
                    }
                }
            }
            .accessibilityLabel(L("Dịch sang", "Translate to"))
            .onChange(of: t.target) { t.translate() }
            Spacer(minLength: 8)
            if !t.output.isEmpty {
                let speakingOut = speech.isSpeaking && speech.activeTag == "tr-out"
                NotchMiniIconButton(
                    symbol: speakingOut ? "speaker.wave.2.fill" : "speaker.wave.2",
                    size: BigBoardMetrics.iconButton,
                    iconSize: BigBoardMetrics.iconSymbol,
                    foreground: speakingOut ? NotchPalette.accent : .white.opacity(0.75),
                    tint: speakingOut ? NotchPalette.accent : nil,
                    help: L("Đọc bản dịch", "Speak translation")
                ) {
                    speech.toggleSpeak(t.output, languageCode: t.targetCode, tag: "tr-out")
                }
                NotchMiniIconButton(symbol: "doc.on.doc", size: BigBoardMetrics.iconButton, iconSize: BigBoardMetrics.iconSymbol, help: L("Sao chép bản dịch", "Copy translation")) {
                    t.copyOutput()
                }
            }
        }
        .frame(height: BigBoardMetrics.iconButton + 2)
    }

    private var roomySourcePane: some View {
        ZStack(alignment: .topLeading) {
            // NSTextView của TextEditor tự chừa 5 pt mỗi bên: 9 + 5 = 14 pt, khớp lề chữ của ô bản dịch.
            TextEditor(text: $t.input)
                .font(.system(size: BigBoardMetrics.bodySize))
                .lineSpacing(BigBoardMetrics.bodyLineSpacing)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, BigBoardMetrics.inset - 5)
                .padding(.vertical, BigBoardMetrics.inset - 2)
                .onKeyPress(.return, phases: .down) { press in
                    guard press.modifiers.contains(.command) else { return .ignored }
                    t.translate()
                    return .handled
                }
            if t.input.isEmpty {
                Text(placeholder)
                    .font(.system(size: BigBoardMetrics.bodySize))
                    .foregroundStyle(.white.opacity(0.5))
                    .padding(.horizontal, BigBoardMetrics.inset)
                    .padding(.vertical, BigBoardMetrics.inset - 2)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .bigBoardCard(hover: true)
    }

    private var roomyOutputPane: some View {
        ZStack {
            if t.busy {
                VStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(L("Đang dịch…", "Translating…"))
                        .font(.system(size: 13))
                        .foregroundStyle(NotchPalette.textSecondary)
                }
            } else if t.output.isEmpty {
                BigBoardEmptyState(symbol: "character.bubble", title: L("Bản dịch sẽ hiện ở đây", "Your translation appears here"))
            } else {
                ScrollView(.vertical) {
                    Text(t.output)
                        .font(.system(size: BigBoardMetrics.bodySize))
                        .lineSpacing(BigBoardMetrics.bodyLineSpacing)
                        .foregroundStyle(.white)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, BigBoardMetrics.inset)
                        .padding(.vertical, BigBoardMetrics.inset - 2)
                }
                .scrollIndicators(.automatic)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .bigBoardCard(tint: NotchPalette.accent, hover: true)
    }

    private var roomyActionBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                if t.status == nil {
                    Image(systemName: t.canReplace ? "text.cursor" : "lock.shield")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(NotchPalette.textMuted)
                }
                Text(t.status ?? (t.canReplace ? L("Thay chỗ chọn: đưa bản dịch vào đúng chỗ bạn vừa bôi đen", "Replace selection: put the translation where you selected the text") : L("Dịch trên máy bằng bộ dịch của macOS", "Translated on-device by macOS")))
                    .font(.system(size: 12))
                    .foregroundStyle(NotchPalette.textSecondary)
                    .lineLimit(2)
            }
            .padding(.leading, 4)
            Spacer(minLength: 12)
            HStack(spacing: 8) {
                if t.showLanguageHelp {
                    Button(L("Ngôn ngữ dịch", "Translation Languages")) { TranslateModel.openLanguageSettings() }.buttonStyle(PillButton())
                }
                if !TranslateModel.engineAvailable {
                    Button(L("Mở Google Dịch", "Open Google Translate")) { t.openGoogle() }.buttonStyle(PillButton(prominent: true))
                } else {
                    // Một nút chính mỗi nhóm: Dịch là nút chính, trừ khi đang có Thay chỗ chọn.
                    Button(L("Dịch", "Translate")) { t.translate() }
                        .buttonStyle(PillButton(prominent: !t.canReplace))
                        .disabled(!hasInput)
                }
                Button(L("Sao chép", "Copy")) { t.copyOutput() }.buttonStyle(PillButton()).disabled(t.output.isEmpty)
                if t.canReplace {
                    Button(L("Thay chỗ chọn", "Replace selection")) { t.replaceSelection() }.buttonStyle(PillButton(prominent: true))
                }
            }
            .lineLimit(1)
            .fixedSize()
            .layoutPriority(1)
        }
        .frame(minHeight: 30)
    }
}
