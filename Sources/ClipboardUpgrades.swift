// Super Notch — Nâng cấp Clipboard Pro: Nhiều Board ghim, OCR nền cho ảnh, Trích OTP/Link, Xoá theo mốc thời gian & Dán ngay.

import AppKit
import Carbon.HIToolbox
import Foundation
import ImageIO
import SwiftUI

// MARK: - 1. Nhiều Board ghim (Pin Boards)

struct ClipBoard: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: String
    var name: String
    var symbol: String

    nonisolated static let defaultID = "default"

    static var defaultBoard: ClipBoard {
        ClipBoard(id: defaultID, name: L("Ghim", "Pinned"), symbol: "pin.fill")
    }

    static let presetSymbols: [String] = [
        "pin.fill",
        "briefcase.fill",
        "person.fill",
        "star.fill",
        "chevron.left.forwardslash.chevron.right",
        "paintbrush.fill",
        "bookmark.fill",
        "bolt.fill"
    ]
}

@MainActor
final class ClipBoardManager: ObservableObject {
    static let shared = ClipBoardManager()

    @Published private(set) var boards: [ClipBoard] = []

    private static var boardsFile: URL {
        ClipStore.dir.appendingPathComponent("boards.json")
    }

    private init() {
        load()
    }

    func load() {
        var loaded: [ClipBoard] = []
        if let data = try? Data(contentsOf: Self.boardsFile),
           let decoded = try? JSONDecoder().decode([ClipBoard].self, from: data) {
            loaded = decoded
        }
        if let idx = loaded.firstIndex(where: { $0.id == ClipBoard.defaultID }) {
            let def = loaded.remove(at: idx)
            loaded.insert(ClipBoard(id: ClipBoard.defaultID, name: def.name.isEmpty ? ClipBoard.defaultBoard.name : def.name, symbol: def.symbol.isEmpty ? "pin.fill" : def.symbol), at: 0)
        } else {
            loaded.insert(ClipBoard.defaultBoard, at: 0)
        }
        boards = loaded
    }

    private func save() {
        try? FileManager.default.createDirectory(at: ClipStore.dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(boards) {
            try? data.write(to: Self.boardsFile, options: .atomic)
        }
    }

    func board(for id: String?) -> ClipBoard {
        let resolved = id ?? ClipBoard.defaultID
        return boards.first(where: { $0.id == resolved }) ?? ClipBoard.defaultBoard
    }

    @discardableResult
    func addBoard(name: String, symbol: String = "bookmark.fill") -> ClipBoard? {
        guard boards.count < 20 else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let board = ClipBoard(id: UUID().uuidString, name: trimmed, symbol: symbol)
        boards.append(board)
        save()
        return board
    }

    func renameBoard(id: String, name: String) {
        guard id != ClipBoard.defaultID else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = boards.firstIndex(where: { $0.id == id }) else { return }
        boards[idx].name = trimmed
        save()
    }

    func deleteBoard(id: String, model: NotchModel) {
        guard id != ClipBoard.defaultID else { return }
        boards.removeAll { $0.id == id }
        var pinChanged = false
        for i in model.pins.indices where model.pins[i].boardID == id {
            model.pins[i].boardID = nil
            pinChanged = true
        }
        if model.clipBoardID == id {
            model.clipBoardID = nil
        }
        if pinChanged {
            ClipStore.savePins(model.pins)
        }
        save()
    }
}

// MARK: - 2. OCR nền nối tiếp cho ảnh Clipboard (tái sử dụng VisionOCR)

@MainActor
final class ClipboardOCRIndexer {
    static let shared = ClipboardOCRIndexer()

    private let queue = DispatchQueue(label: "com.hungnguyen719.supernotch.clip-ocr", qos: .utility)

    private init() {}

    func enqueue(itemID: UUID, clipImage: ClipImage, onResult: @escaping @MainActor (UUID, String) -> Void) {
        guard Prefs.clipboardImageOCR else { return }
        guard clipImage.pixelWidth >= 40 && clipImage.pixelHeight >= 40 else { return }

        queue.async {
            guard let data = clipImage.pngData(),
                  let src = CGImageSourceCreateWithData(data as CFData, nil),
                  CGImageSourceGetCount(src) <= 1,
                  let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
                return
            }
            guard let result = try? VisionOCR.recognize(cgImage: cg, usesLanguageCorrection: true, maxDimension: 2048),
                  !result.fullText.isEmpty else {
                return
            }
            let text = String(result.fullText.prefix(4000))
            Task { @MainActor in
                onResult(itemID, text)
            }
        }
    }

    func extractTextInteractive(clipImage: ClipImage) {
        queue.async {
            guard let data = clipImage.pngData(),
                  let src = CGImageSourceCreateWithData(data as CFData, nil),
                  let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
                Task { @MainActor in
                    AppDelegate.shared?.model.showTransient(
                        .message(symbol: "exclamationmark.triangle", title: L("Không đọc được ảnh", "Could not read image"), detail: ""),
                        seconds: 3.0
                    )
                }
                return
            }
            do {
                let result = try VisionOCR.recognize(cgImage: cg, usesLanguageCorrection: true)
                let text = result.fullText
                Task { @MainActor in
                    if text.isEmpty {
                        AppDelegate.shared?.model.showTransient(
                            .message(symbol: "text.viewfinder", title: L("Không nhận thấy chữ nào trong ảnh", "No text detected in image"), detail: ""),
                            seconds: 3.0
                        )
                    } else {
                        ClipboardWatcher.shared?.copyText(text, source: L("Super Notch · OCR ảnh", "Super Notch · Image OCR"))
                        let preview = String(text.prefix(64)).replacingOccurrences(of: "\n", with: " ")
                        AppDelegate.shared?.model.showTransient(
                            .message(symbol: "text.viewfinder", title: L("Đã lấy chữ từ ảnh ✓", "Copied text from image ✓"), detail: preview),
                            seconds: 3.5
                        )
                    }
                }
            } catch {
                Task { @MainActor in
                    AppDelegate.shared?.model.showTransient(
                        .message(symbol: "exclamationmark.triangle", title: L("OCR thất bại", "OCR failed"), detail: error.localizedDescription),
                        seconds: 3.0
                    )
                }
            }
        }
    }
}

// MARK: - 3. Trích mã OTP (2 tầng EN + VI) & Liên kết trong văn bản

enum ClipSmartExtract {
    // Từ khoá đứng riêng (không nằm giữa chữ khác: "zipcode", "barcode", "shopping" không tính).
    private nonisolated static let strongKeywordPattern = #"otp|one[\s-]?time|verification|verify|2fa|mfa|security\s*code|login\s*code|mã\s*(?:xác\s*(?:thực|nhận|minh)|otp|bảo\s*mật|đăng\s*nhập|kích\s*hoạt)"#
    private nonisolated static let keywordAnchorPattern = #"(?<![\p{L}\p{N}])(?:"# + strongKeywordPattern + #"|codes?|passcode)(?![\p{L}\p{N}])"#
    // Mã PIN thẻ / ATM không phải OTP: chữ "PIN" làm vô hiệu từ khoá yếu ("code") nếu không có từ khoá mạnh đi kèm.
    private nonisolated static let pinPattern = #"(?<![\p{L}\p{N}])pin(?![\p{L}\p{N}])"#
    private nonisolated static let strongKeywordRegexPattern = #"(?<![\p{L}\p{N}])(?:"# + strongKeywordPattern + #")(?![\p{L}\p{N}])"#
    private nonisolated static let afterKeywordCodePattern = #"(?:^|[^A-Za-z0-9])(G-\d{6}|\d{3}[\s-]\d{3}|\d{4,8})(?![A-Za-z0-9])"#
    // Chuỗi chỉ có mỗi con số: đúng 6 chữ số, "ddd ddd" / "ddd-ddd", hoặc "G-dddddd" (4–5, 7–8 chữ số trơ trọi là số bình thường).
    private nonisolated static let standaloneOTPPattern = #"^(?:(G-\d{6})|(\d{3}[\s-]\d{3})|(\d{6}))$"#

    private nonisolated static let keywordRegex = try! NSRegularExpression(pattern: keywordAnchorPattern, options: [.caseInsensitive])
    private nonisolated static let strongKeywordRegex = try! NSRegularExpression(pattern: strongKeywordRegexPattern, options: [.caseInsensitive])
    private nonisolated static let pinRegex = try! NSRegularExpression(pattern: pinPattern, options: [.caseInsensitive])
    private nonisolated static let codeRegex = try! NSRegularExpression(pattern: afterKeywordCodePattern)
    private nonisolated static let standaloneRegex = try! NSRegularExpression(pattern: standaloneOTPPattern)

    nonisolated static func extractOTP(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 600 else { return nil }
        let fullRange = NSRange(trimmed.startIndex..., in: trimmed)

        // Tầng 1: có từ khoá OTP/xác thực (tiếng Việt + tiếng Anh), mã 4–8 chữ số ngay cạnh từ khoá
        let hasPIN = pinRegex.firstMatch(in: trimmed, range: fullRange) != nil
        let hasStrongKeyword = strongKeywordRegex.firstMatch(in: trimmed, range: fullRange) != nil
        // "Mã PIN thẻ 1234", "PIN code 1234": mã PIN không phải mã dùng một lần.
        if !(hasPIN && !hasStrongKeyword) {
            for kw in keywordRegex.matches(in: trimmed, range: fullRange) {
                guard let endIdx = Range(kw.range, in: trimmed)?.upperBound else { continue }
                let windowEnd = trimmed.index(endIdx, offsetBy: 36, limitedBy: trimmed.endIndex) ?? trimmed.endIndex
                let slice = String(trimmed[endIdx..<windowEnd])
                if let cm = codeRegex.firstMatch(in: slice, range: NSRange(slice.startIndex..., in: slice)),
                   let r = Range(cm.range(at: 1), in: slice) {
                    return sanitizeOTP(String(slice[r]))
                }
                // Thử ngay trước từ khoá (vd: "482913 là mã xác thực của bạn")
                if let startIdx = Range(kw.range, in: trimmed)?.lowerBound {
                    let windowStart = trimmed.index(startIdx, offsetBy: -24, limitedBy: trimmed.startIndex) ?? trimmed.startIndex
                    let before = String(trimmed[windowStart..<startIdx])
                    let matches = codeRegex.matches(in: before, range: NSRange(before.startIndex..., in: before))
                    if let last = matches.last, let r = Range(last.range(at: 1), in: before) {
                        return sanitizeOTP(String(before[r]))
                    }
                }
            }
        }

        // Tầng 2: chuỗi chỉ có mỗi con số (≤ 12 ký tự): 6 chữ số không trùng nhau hết, "ddd ddd", "ddd-ddd", "G-dddddd".
        if trimmed.count <= 12, standaloneRegex.firstMatch(in: trimmed, range: fullRange) != nil {
            let clean = sanitizeOTP(trimmed)
            if Set(clean).count == 1 { return nil } // 000000, 111111…
            return clean
        }

        return nil
    }

    private nonisolated static func sanitizeOTP(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.uppercased().hasPrefix("G-") {
            s = String(s.dropFirst(2))
        }
        return s.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "-", with: "")
    }

    nonisolated static func extractFirstURL(from text: String) -> URL? {
        guard text.count <= 4000,
              let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return nil
        }
        let range = NSRange(text.startIndex..., in: text)
        for match in detector.matches(in: text, range: range) {
            guard let url = match.url, let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https",
                  !(url.host ?? "").isEmpty else { continue }
            return url
        }
        return nil
    }
}

// MARK: - 4. Xoá lịch sử theo mốc thời gian (giữ nguyên mục ghim & Board)

enum ClipClearRange: String, CaseIterable, Identifiable, Sendable {
    case last15Min
    case last1Hour
    case last24Hours
    case last7Days
    case all

    var id: String { rawValue }

    var title: String {
        switch self {
        case .last15Min: return L("15 phút qua", "Last 15 minutes")
        case .last1Hour: return L("1 giờ qua", "Last hour")
        case .last24Hours: return L("24 giờ qua", "Last 24 hours")
        case .last7Days: return L("7 ngày qua", "Last 7 days")
        case .all: return L("Toàn bộ lịch sử", "All history")
        }
    }

    var cutoffDate: Date? {
        switch self {
        case .last15Min: return Date().addingTimeInterval(-15 * 60)
        case .last1Hour: return Date().addingTimeInterval(-3600)
        case .last24Hours: return Date().addingTimeInterval(-24 * 3600)
        case .last7Days: return Date().addingTimeInterval(-7 * 24 * 3600)
        case .all: return nil
        }
    }

    @MainActor
    @discardableResult
    func clearHistory(in model: NotchModel) -> Int {
        let before = model.clips.count
        if let cutoff = cutoffDate {
            model.clips.removeAll { $0.date >= cutoff }
        } else {
            model.clips.removeAll()
        }
        return before - model.clips.count
    }
}

// MARK: - 5. Dán trực tiếp vào ứng dụng trước đó (Direct Paste on Click)

@MainActor
final class DirectPasteController {
    static let shared = DirectPasteController()

    private(set) var lastExternalApp: NSRunningApplication?
    private var observer: NSObjectProtocol?

    private init() {}

    /// Đang theo dõi app phía trước. Khối Bộ nhớ tạm tắt thì false.
    var isRunning: Bool { observer != nil }

    /// Gắn observer (khối Bộ nhớ tạm tắt thì không). Gọi lại khi đang chạy thì không làm gì.
    func setup() {
        guard observer == nil, FeatureCenter.shared.isEnabled(.clipboard) else { return }
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != getpid() {
            lastExternalApp = front
        }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                guard let app, app.processIdentifier != getpid() else { return }
                self?.lastExternalApp = app
            }
        }
    }

    func stop() {
        if let observer {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            self.observer = nil
        }
    }

    func activateAndPaste(
        _ item: ClipItem,
        fromActivatingWindow: Bool,
        collapseNotch: Bool = true,
        onComplete: (() -> Void)? = nil
    ) {
        ClipboardWatcher.shared?.restore(item)
        guard Access.trusted else {
            onComplete?()
            AppDelegate.shared?.model.showTransient(
                .message(
                    symbol: "doc.on.clipboard",
                    title: L("Đã sao chép (chưa bật tự dán)", "Copied (auto-paste needs Accessibility)"),
                    detail: L("Cấp quyền Trợ năng để bấm là dán trực tiếp", "Grant Accessibility to paste directly on click")
                ),
                seconds: 3.0
            )
            return
        }

        if collapseNotch {
            AppDelegate.shared?.controller.collapse(restoreFocus: true)
        }
        if fromActivatingWindow {
            lastExternalApp?.activate()
        }

        let initialDelay: TimeInterval = fromActivatingWindow ? 0.11 : 0.06
        DispatchQueue.main.asyncAfter(deadline: .now() + initialDelay) { [weak self] in
            MainActor.assumeIsolated {
                self?.waitForModifiersAndPostPaste(deadline: Date().addingTimeInterval(0.35), onComplete: onComplete)
            }
        }
    }

    private func waitForModifiersAndPostPaste(deadline: Date, onComplete: (() -> Void)?) {
        let held = NSEvent.modifierFlags.intersection([.command, .shift, .option, .control])
        if !held.isEmpty && Date() < deadline {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.025) { [weak self] in
                MainActor.assumeIsolated {
                    self?.waitForModifiersAndPostPaste(deadline: deadline, onComplete: onComplete)
                }
            }
            return
        }
        Selection.postDirectPaste()
        explainDirectPasteOnce()
        onComplete?()
    }

    /// Lần dán ngay đầu tiên: báo một câu rằng bấm thẻ đã dán luôn và tắt ở đâu (người mới hay ngạc nhiên).
    /// Chỉ đánh dấu "đã giải thích" khi thông báo thật sự hiện ra được.
    private func explainDirectPasteOnce() {
        let key = "didExplainDirectPaste"
        guard !UserDefaults.standard.bool(forKey: key), let model = AppDelegate.shared?.model else { return }
        let toast = Transient.message(
            symbol: "doc.on.clipboard",
            title: L("Đã dán luôn vào app", "Pasted into the app"),
            detail: L("Tắt trong Cài đặt → Bộ nhớ tạm", "Change in Settings → Clipboard")
        )
        guard Prefs.isNotificationAllowed(for: toast), !PresentationModeController.shared.isActive else { return }
        UserDefaults.standard.set(true, forKey: key)
        model.showTransient(toast, seconds: 4)
    }
}
