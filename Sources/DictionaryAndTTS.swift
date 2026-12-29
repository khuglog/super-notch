// Super Notch — Từ điển hệ thống offline (CoreServices DictionaryServices) & Phát âm giọng nói (AVSpeechSynthesizer).

import AppKit
import AVFoundation
import CoreServices.DictionaryServices
import NaturalLanguage
import SwiftUI

// MARK: - 1. Tra từ điển hệ thống (Offline, macOS 14+)

struct DictionaryEntry: Equatable, Sendable {
    let query: String
    let headword: String
    let phonetic: String?
    let definition: String
}

enum SystemDictionaryService {
    /// Tra định nghĩa từ hệ thống Dictionary.app hoàn toàn ngoại tuyến (an toàn UTF-16 cho tiếng Việt & emoji).
    nonisolated static func lookup(_ rawQuery: String) -> DictionaryEntry? {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 120 else { return nil }

        let ns = trimmed as NSString
        let fullRange = CFRangeMake(0, ns.length)

        var rawDef: String?
        if let cf = DCSCopyTextDefinition(nil, trimmed as CFString, fullRange) {
            rawDef = cf.takeRetainedValue() as String
        } else {
            let termRange = DCSGetTermRangeInString(nil, trimmed as CFString, 0)
            if termRange.location != kCFNotFound, termRange.length > 0,
               let cf = DCSCopyTextDefinition(nil, trimmed as CFString, termRange) {
                rawDef = cf.takeRetainedValue() as String
            }
        }

        guard let text = rawDef?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }

        let (headword, phonetic, body) = parseDefinition(text, fallbackHeadword: trimmed)
        return DictionaryEntry(query: trimmed, headword: headword, phonetic: phonetic, definition: body)
    }

    nonisolated static func openInDictionaryApp(_ word: String) {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "dict://\(encoded)") else { return }
        DispatchQueue.main.async {
            NSWorkspace.shared.open(url)
        }
    }

    private nonisolated static func parseDefinition(_ raw: String, fallbackHeadword: String) -> (String, String?, String) {
        var headword = fallbackHeadword
        var phonetic: String? = nil
        var body = raw

        // Từ điển Apple thường trả về dạng: "word | wərd | noun ..." hoặc "word /wɜːd/ ..."
        if let pipeRegex = try? NSRegularExpression(pattern: #"^([^\|\n]{1,60}?)\s*\|\s*([^\|\n]{1,60}?)\s*\|\s*(.*)$"#, options: [.dotMatchesLineSeparators]),
           let m = pipeRegex.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)),
           let r1 = Range(m.range(at: 1), in: raw),
           let r2 = Range(m.range(at: 2), in: raw),
           let r3 = Range(m.range(at: 3), in: raw) {
            headword = String(raw[r1]).trimmingCharacters(in: .whitespacesAndNewlines)
            phonetic = "/\(String(raw[r2]).trimmingCharacters(in: .whitespacesAndNewlines))/"
            body = String(raw[r3]).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let slashRegex = try? NSRegularExpression(pattern: #"^([^/\n]{1,60}?)\s*/([^/\n]{1,60}?)/\s*(.*)$"#, options: [.dotMatchesLineSeparators]),
                  let m = slashRegex.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)),
                  let r1 = Range(m.range(at: 1), in: raw),
                  let r2 = Range(m.range(at: 2), in: raw),
                  let r3 = Range(m.range(at: 3), in: raw) {
            headword = String(raw[r1]).trimmingCharacters(in: .whitespacesAndNewlines)
            phonetic = "/\(String(raw[r2]).trimmingCharacters(in: .whitespacesAndNewlines))/"
            body = String(raw[r3]).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // Dọn khoảng trắng thừa để dễ đọc trong khung gọn.
        body = body.replacingOccurrences(of: "  ", with: " ")
        return (headword, phonetic, body)
    }
}

// MARK: - 2. Phát âm văn bản (AVSpeechSynthesizer, macOS 14+)

@MainActor
final class SpeechService: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    static let shared = SpeechService()

    @Published private(set) var isSpeaking = false
    @Published private(set) var activeTag: String? = nil

    private let synthesizer = AVSpeechSynthesizer()

    private override init() {
        super.init()
        synthesizer.delegate = self
    }

    func toggleSpeak(_ text: String, languageCode: String? = nil, tag: String) {
        if isSpeaking && activeTag == tag {
            stop()
            return
        }
        speak(text, languageCode: languageCode, tag: tag)
    }

    func speak(_ text: String, languageCode: String? = nil, tag: String? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }

        let utterance = AVSpeechUtterance(string: String(trimmed.prefix(1500)))
        utterance.voice = bestVoice(for: languageCode)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate

        activeTag = tag
        isSpeaking = true
        synthesizer.speak(utterance)
    }

    func stop() {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        isSpeaking = false
        activeTag = nil
    }

    private func bestVoice(for code: String?) -> AVSpeechSynthesisVoice? {
        let bcp = Self.bcp47(for: code)
        let prefix = String(bcp.prefix(2)).lowercased()
        let candidates = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.lowercased().hasPrefix(prefix) }
            .sorted { lhs, rhs in
                if lhs.quality.rawValue != rhs.quality.rawValue {
                    return lhs.quality.rawValue > rhs.quality.rawValue
                }
                return lhs.language.lowercased() == bcp.lowercased() && rhs.language.lowercased() != bcp.lowercased()
            }
        return candidates.first ?? AVSpeechSynthesisVoice(language: bcp)
    }

    private static func bcp47(for code: String?) -> String {
        switch (code ?? "en").lowercased() {
        case "vi", "vi-vn": return "vi-VN"
        case "en", "en-us": return "en-US"
        case "ja", "ja-jp": return "ja-JP"
        case "ko", "ko-kr": return "ko-KR"
        case "zh", "zh-hans", "zh-cn": return "zh-CN"
        case "zh-hant", "zh-tw": return "zh-TW"
        case "fr", "fr-fr": return "fr-FR"
        case "de", "de-de": return "de-DE"
        case "es", "es-es": return "es-ES"
        case "th", "th-th": return "th-TH"
        case "id", "id-id": return "id-ID"
        default: return code ?? "en-US"
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            self?.isSpeaking = false
            self?.activeTag = nil
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            self?.isSpeaking = false
            self?.activeTag = nil
        }
    }
}

// MARK: - 3. Model & Giao diện Từ điển trong Tab Dịch

@MainActor
final class DictionaryModel: ObservableObject {
    static let shared = DictionaryModel()

    @Published var query: String = ""
    @Published private(set) var entry: DictionaryEntry? = nil
    @Published private(set) var isSearching = false
    @Published private(set) var notFound = false

    private var lookupGen: UInt64 = 0

    private init() {}

    func lookup(_ text: String? = nil) {
        if let text {
            query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            entry = nil
            notFound = false
            isSearching = false
            return
        }
        lookupGen &+= 1
        let gen = lookupGen
        isSearching = true
        notFound = false
        Task.detached(priority: .userInitiated) {
            let result = SystemDictionaryService.lookup(q)
            await MainActor.run {
                let model = DictionaryModel.shared
                guard model.lookupGen == gen else { return }
                model.isSearching = false
                model.entry = result
                model.notFound = (result == nil)
            }
        }
    }
}

struct DictionaryNotchView: View {
    @ObservedObject private var dict = DictionaryModel.shared
    @ObservedObject private var speech = SpeechService.shared
    /// Bảng lớn bật: ô tra full ngang + thẻ kết quả giãn kín chiều cao; tai thỏ giữ bố cục gọn.
    @Environment(\.roomyLayout) private var roomy

    var body: some View {
        if roomy { roomyBody } else { notchBody }
    }

    private var notchBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "character.book.closed")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.5))
                    TextField(L("Nhập từ cần tra… (Enter để tra)", "Enter a word to define… (Return)"), text: $dict.query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .onSubmit { dict.lookup() }
                    if !dict.query.isEmpty {
                        NotchMiniIconButton(symbol: "xmark", size: 18, iconSize: 8.5, help: L("Xoá", "Clear")) {
                            dict.query = ""
                            dict.lookup("")
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.white.opacity(0.09)))
                .hoverOutline(cornerRadius: 14)

                Button(L("Tra từ", "Define")) { dict.lookup() }
                    .buttonStyle(NotchButtonStyle(.primary, size: .compact))
                    .disabled(dict.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                if let entry = dict.entry {
                    let isSpeakingWord = speech.isSpeaking && speech.activeTag == "dict-word"
                    NotchMiniIconButton(
                        symbol: isSpeakingWord ? "speaker.wave.2.fill" : "speaker.wave.2",
                        size: 26,
                        iconSize: 11,
                        foreground: isSpeakingWord ? NotchPalette.accent : .white,
                        tint: isSpeakingWord ? NotchPalette.accent : nil,
                        help: L("Nghe phát âm", "Pronounce word")
                    ) {
                        speech.toggleSpeak(entry.headword, languageCode: Self.detectLanguageCode(entry.headword), tag: "dict-word")
                    }
                    NotchMiniIconButton(
                        symbol: "arrow.up.forward.app",
                        size: 26,
                        iconSize: 11,
                        help: L("Mở trong app Từ điển", "Open in Dictionary app")
                    ) {
                        AppDelegate.shared?.controller.collapse(restoreFocus: false)
                        SystemDictionaryService.openInDictionaryApp(entry.headword)
                    }
                }
            }

            Group {
                if dict.isSearching {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(L("Đang tra từ điển macOS…", "Looking up in macOS Dictionary…"))
                            .font(.system(size: 12))
                            .foregroundStyle(NotchPalette.textSecondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let entry = dict.entry {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(entry.headword)
                                    .font(.system(size: 14.5, weight: .bold))
                                    .foregroundStyle(.white)
                                if let phonetic = entry.phonetic {
                                    Text(phonetic)
                                        .font(.system(size: 12, design: .monospaced))
                                        .foregroundStyle(NotchPalette.accent)
                                }
                                Spacer(minLength: 0)
                                NotchMiniIconButton(symbol: "doc.on.doc", size: 22, iconSize: 9.5, help: L("Chép định nghĩa", "Copy definition")) {
                                    ClipboardWatcher.shared?.copyText("\(entry.headword)\(entry.phonetic.map { " \($0)" } ?? ""): \(entry.definition)", source: L("Super Notch · Từ điển", "Super Notch · Dictionary"))
                                }
                            }
                            Text(entry.definition)
                                .font(.system(size: 12))
                                .foregroundStyle(.white.opacity(0.86))
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(10)
                    }
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.07)))
                } else if dict.notFound {
                    VStack(spacing: 6) {
                        Text(L("Không tìm thấy “\(dict.query)” trong từ điển macOS đang bật.", "No entry found for “\(dict.query)” in active macOS dictionaries."))
                            .font(.system(size: 12))
                            .foregroundStyle(NotchPalette.textSecondary)
                        Button(L("Mở app Từ điển", "Open Dictionary App")) {
                            AppDelegate.shared?.controller.collapse(restoreFocus: false)
                            SystemDictionaryService.openInDictionaryApp(dict.query)
                        }
                        .buttonStyle(NotchButtonStyle(.secondary, size: .compact))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: 4) {
                        Text(L("Tra từ điển ngoại tuyến (kèm phiên âm & phát âm)", "Offline Dictionary lookup with phonetics & pronunciation"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(NotchPalette.textSecondary)
                        Text(L("Dùng bộ từ điển gốc của macOS — có thể bật thêm từ điển Anh-Việt trong app Dictionary.", "Uses macOS system dictionaries — enable extra dictionaries in Dictionary.app."))
                            .font(.system(size: 10.5))
                            .foregroundStyle(NotchPalette.textMuted)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(height: 112)
        }
    }

    // MARK: Bố cục rộng rãi (Bảng lớn)

    private var queryIsEmpty: Bool { dict.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var roomyBody: some View {
        VStack(alignment: .leading, spacing: BigBoardMetrics.spacing) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(NotchPalette.textMuted)
                    .accessibilityHidden(true)
                TextField(L("Nhập từ cần tra… (Enter để tra)", "Enter a word to define… (Return)"), text: $dict.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .onSubmit { dict.lookup() }
                if !dict.query.isEmpty {
                    NotchMiniIconButton(symbol: "xmark", size: 22, iconSize: 9, help: L("Xoá", "Clear")) {
                        dict.query = ""
                        dict.lookup("")
                    }
                }
                Button(L("Tra từ", "Define")) { dict.lookup() }
                    .buttonStyle(NotchButtonStyle(.primary))
                    .lineLimit(1)
                    .fixedSize()
                    .disabled(queryIsEmpty)
            }
            .bigBoardField()

            Group {
                if dict.isSearching {
                    VStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(L("Đang tra từ điển macOS…", "Looking up in macOS Dictionary…"))
                            .font(.system(size: 13))
                            .foregroundStyle(NotchPalette.textSecondary)
                    }
                } else if let entry = dict.entry {
                    roomyEntry(entry)
                } else if dict.notFound {
                    BigBoardEmptyState(
                        symbol: "text.magnifyingglass",
                        title: L("Không tìm thấy “\(dict.query)”", "No entry for “\(dict.query)”"),
                        subtitle: L("Các từ điển macOS đang bật không có từ này. Thử app Từ điển hoặc bật thêm từ điển trong đó.", "The active macOS dictionaries have no entry for it. Try Dictionary.app, or enable more dictionaries there.")
                    ) {
                        Button(L("Mở app Từ điển", "Open Dictionary App")) {
                            AppDelegate.shared?.controller.collapse(restoreFocus: false)
                            SystemDictionaryService.openInDictionaryApp(dict.query)
                        }
                        .buttonStyle(NotchButtonStyle(.secondary))
                        .lineLimit(1)
                        .fixedSize()
                    }
                } else {
                    BigBoardEmptyState(
                        symbol: "character.book.closed",
                        title: L("Tra từ điển ngoại tuyến", "Offline dictionary"),
                        subtitle: L("Có phiên âm và phát âm, dùng bộ từ điển gốc của macOS. Bật thêm từ điển Anh-Việt trong app Từ điển.", "Phonetics and pronunciation from the built-in macOS dictionaries. Enable more dictionaries in Dictionary.app.")
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .bigBoardCard()
        }
    }

    private func roomyEntry(_ entry: DictionaryEntry) -> some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(entry.headword)
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(.white)
                            .textSelection(.enabled)
                        if let phonetic = entry.phonetic {
                            Text(phonetic)
                                .font(.system(size: 14, design: .monospaced))
                                .foregroundStyle(NotchPalette.accent)
                                .textSelection(.enabled)
                        }
                    }
                    .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 12)
                    let isSpeakingWord = speech.isSpeaking && speech.activeTag == "dict-word"
                    NotchMiniIconButton(
                        symbol: isSpeakingWord ? "speaker.wave.2.fill" : "speaker.wave.2",
                        size: BigBoardMetrics.iconButton,
                        iconSize: BigBoardMetrics.iconSymbol,
                        foreground: isSpeakingWord ? NotchPalette.accent : .white,
                        tint: isSpeakingWord ? NotchPalette.accent : nil,
                        help: L("Nghe phát âm", "Pronounce word")
                    ) {
                        speech.toggleSpeak(entry.headword, languageCode: Self.detectLanguageCode(entry.headword), tag: "dict-word")
                    }
                    NotchMiniIconButton(symbol: "doc.on.doc", size: BigBoardMetrics.iconButton, iconSize: BigBoardMetrics.iconSymbol, help: L("Chép định nghĩa", "Copy definition")) {
                        ClipboardWatcher.shared?.copyText("\(entry.headword)\(entry.phonetic.map { " \($0)" } ?? ""): \(entry.definition)", source: L("Super Notch · Từ điển", "Super Notch · Dictionary"))
                    }
                    NotchMiniIconButton(symbol: "arrow.up.forward.app", size: BigBoardMetrics.iconButton, iconSize: BigBoardMetrics.iconSymbol, help: L("Mở trong app Từ điển", "Open in Dictionary app")) {
                        AppDelegate.shared?.controller.collapse(restoreFocus: false)
                        SystemDictionaryService.openInDictionaryApp(entry.headword)
                    }
                }
                Rectangle()
                    .fill(Color.white.opacity(0.08))
                    .frame(height: 1)
                Text(Self.readable(entry.definition))
                    .font(.system(size: 14))
                    .lineSpacing(5)
                    .foregroundStyle(.white.opacity(0.86))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: BigBoardMetrics.readableWidth, alignment: .leading)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private static func detectLanguageCode(_ text: String) -> String {
        let rec = NLLanguageRecognizer()
        rec.processString(text)
        return rec.dominantLanguage?.rawValue ?? "en"
    }

    /// Định nghĩa của macOS là một dòng liền: tách các mục lớn (ORIGIN, PHRASES…) thành đoạn riêng cho dễ đọc.
    static func readable(_ definition: String) -> String {
        var text = definition
        for marker in ["PHRASES", "PHRASAL VERBS", "DERIVATIVES", "ORIGIN"] {
            text = text.replacingOccurrences(of: " \(marker) ", with: "\n\n\(marker) ")
        }
        return text
    }
}
