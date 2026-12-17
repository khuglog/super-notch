// Super Notch — Nhận diện giá & Quy đổi tiền tệ tự động (hỗ trợ VNĐ + 160 tiền tệ, cache hằng ngày + nền offline).

import Foundation
import SwiftUI

struct ParsedMoney: Equatable, Sendable {
    let amount: Double
    let sourceCode: String
    let explicitTargetCode: String?
    let rawMatched: String
}

struct CurrencyConversionResult: Equatable, Sendable {
    let sourceAmount: Double
    let sourceCode: String
    let targetAmount: Double
    let targetCode: String
    let rate: Double
    let isOfflineBaseline: Bool

    var formattedSource: String {
        CurrencyFormat.format(sourceAmount, code: sourceCode)
    }

    var formattedTarget: String {
        CurrencyFormat.format(targetAmount, code: targetCode)
    }

    var compactSummary: String {
        "\(formattedSource) ≈ \(formattedTarget)"
    }
}

enum CurrencyFormat {
    nonisolated static let supportedQuickTargets: [String] = ["VND", "USD", "EUR", "JPY", "KRW", "GBP", "SGD", "AUD", "CNY", "THB"]

    nonisolated static func symbol(for code: String) -> String {
        switch code.uppercased() {
        case "VND": return "₫"
        case "USD": return "$"
        case "EUR": return "€"
        case "JPY": return "¥"
        case "CNY": return "¥"
        case "GBP": return "£"
        case "KRW": return "₩"
        case "THB": return "฿"
        case "SGD": return "S$"
        case "AUD": return "A$"
        case "CAD": return "C$"
        case "HKD": return "HK$"
        case "TWD": return "NT$"
        default: return code.uppercased()
        }
    }

    nonisolated static func format(_ value: Double, code: String) -> String {
        let upper = code.uppercased()
        let zeroDecimal: Set<String> = ["VND", "JPY", "KRW", "IDR"]
        let nf = NumberFormatter()
        nf.numberStyle = .decimal
        nf.groupingSeparator = upper == "VND" ? "." : ","
        nf.decimalSeparator = upper == "VND" ? "," : "."
        if zeroDecimal.contains(upper) {
            nf.maximumFractionDigits = 0
            nf.minimumFractionDigits = 0
        } else {
            nf.maximumFractionDigits = value < 1 ? 4 : 2
            nf.minimumFractionDigits = 0
        }
        let num = nf.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)
        switch upper {
        case "VND": return "\(num) ₫"
        case "USD": return "$\(num)"
        case "EUR": return "€\(num)"
        case "GBP": return "£\(num)"
        case "JPY": return "¥\(num)"
        case "KRW": return "₩\(num)"
        default: return "\(num) \(upper)"
        }
    }
}

// MARK: - Bộ nhận diện giá & biểu thức đổi tiền

enum CurrencyParser {
    private nonisolated static let knownCodes: Set<String> = [
        "USD", "VND", "EUR", "JPY", "KRW", "GBP", "CNY", "RMB", "SGD", "THB",
        "AUD", "CAD", "CHF", "HKD", "TWD", "MYR", "IDR", "PHP", "INR", "NZD"
    ]

    /// Tiền không có số lẻ: dấu chấm/phẩy theo sau bởi đúng 3 chữ số là dấu ngăn nghìn ("5.000", "9,900").
    private nonisolated static let zeroDecimalCodes: Set<String> = ["VND", "JPY", "KRW", "IDR"]

    private nonisolated static func normalizeCode(_ token: String) -> String? {
        let up = token.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        switch up {
        case "$", "US$", "USD": return "USD"
        case "€", "EUR": return "EUR"
        case "£", "GBP": return "GBP"
        case "¥", "JP¥", "JPY": return "JPY"
        case "CN¥", "CNY", "RMB": return "CNY"
        case "₩", "KRW": return "KRW"
        case "₫", "Đ", "D", "ĐỒNG", "VND", "VNĐ": return "VND"
        case "฿", "THB": return "THB"
        case "S$", "SGD": return "SGD"
        case "A$", "AUD": return "AUD"
        case "C$", "CAD": return "CAD"
        case "HK$", "HKD": return "HKD"
        case "NT$", "TWD": return "TWD"
        default: return knownCodes.contains(up) ? up : nil
        }
    }

    // MARK: Biểu thức chính quy (biên dịch một lần)

    /// Số: nhóm chữ số, ngăn bởi một dấu chấm / phẩy / khoảng trắng ("1.234,56", "5 000", "0,5").
    private nonisolated static let num = #"[0-9]+(?:[.,\s][0-9]+)*"#
    /// Đơn vị nhân: k, m dùng được khi đã có ký hiệu/mã tiền; còn lại là cách nói tiếng Việt.
    private nonisolated static let anyUnit = #"nghìn|ngàn|triệu|tr|tỷ|tỉ|k|m"#
    private nonisolated static let vnUnit = #"nghìn|ngàn|triệu|tr|tỷ|tỉ"#
    private nonisolated static let prefixCode = #"US\$|S\$|A\$|C\$|HK\$|NT\$|JP¥|CN¥|[\$€£¥₩₫฿]|USD|VND|EUR|JPY|KRW|GBP|CNY|RMB|SGD|THB|AUD|CAD|CHF|HKD|TWD"#
    private nonisolated static let suffixCode = #"US\$|S\$|A\$|C\$|HK\$|NT\$|[\$€£¥₩₫฿]|đồng|đ|USD|VND|VNĐ|EUR|JPY|KRW|GBP|CNY|RMB|SGD|THB|AUD|CAD|CHF|HKD|TWD"#
    private nonisolated static let vndWord = #"đồng|đ|vnd|vnđ|₫"#
    /// Đơn vị + chữ số dính liền ("1tr5" = 1,5 triệu): hai nhóm bắt được là đơn vị và phần lẻ.
    private nonisolated static let unitAndTail = "(?:(\(anyUnit))([0-9]{1,3})?)?"
    private nonisolated static let vnUnitAndTail = "(\(vnUnit))([0-9]{1,3})?"

    private nonisolated static func regex(_ pattern: String) -> NSRegularExpression {
        // Mẫu cố định, lỗi cú pháp là lỗi lập trình.
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    private nonisolated static let toRegex = regex(#"\s+(?:to|in|sang|ra|->|=>|=)\s+([A-Za-z₫đĐ]{1,4})$"#)
    /// "$19.99", "US$ 50", "€29,90", "USD 120", "$5k": ký hiệu/mã đứng trước số.
    private nonisolated static let prefixRegex = regex("^(\(prefixCode))\\s*(\(num))\\s*\(unitAndTail)$")
    /// "19.99$", "500k VND", "5.000đ", "2 triệu đồng", "100 USD": số đứng trước ký hiệu/mã.
    private nonisolated static let suffixRegex = regex("^(\(num))\\s*\(unitAndTail)\\s*(\(suffixCode))$")
    /// "2 triệu", "1,5 triệu", "1tr5", "500 nghìn": đơn vị tiếng Việt, không nói loại tiền thì là VND.
    private nonisolated static let unitOnlyRegex = regex("^(\(num))\\s*\(vnUnitAndTail)(?:\\s*(?:\(vndWord)))?$")

    nonisolated static func parse(_ raw: String) -> ParsedMoney? {
        // Chữ có dấu có thể đến ở dạng tách rời (NFD): gộp lại cho khớp "triệu", "đồng", "tỷ".
        let trimmed = raw.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 90 else { return nil }

        // Kiểm tra đích rõ ràng: "100 USD to VND" / "50$ sang VND"
        var working = trimmed
        var explicitTarget: String? = nil
        if let m = toRegex.firstMatch(in: working, range: NSRange(working.startIndex..., in: working)),
           let fullR = Range(m.range, in: working),
           let codeR = Range(m.range(at: 1), in: working),
           let target = normalizeCode(String(working[codeR])) {
            explicitTarget = target
            working = String(working[..<fullR.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let whole = NSRange(working.startIndex..., in: working)

        func result(code: String, number: NSRange, unit: NSRange, tail tailRange: NSRange) -> ParsedMoney? {
            guard let nR = Range(number, in: working) else { return nil }
            let unitText = Range(unit, in: working).map { String(working[$0]).lowercased() }
            var tailText: String? = nil
            if let tR = Range(tailRange, in: working) { tailText = String(working[tR]) }
            guard var value = parseNumber(String(working[nR]), code: code) else { return nil }
            if let tailText, unitText != nil {
                // "1tr5" → 1,5 triệu; "2tr500" → 2,5 triệu
                guard !String(working[nR]).contains(where: { ".,".contains($0) || $0.isWhitespace }),
                      let withTail = Double("\(String(working[nR])).\(tailText)") else { return nil }
                value = withTail
            }
            value *= multiplier(unitText)
            guard value > 0, value.isFinite else { return nil }
            return ParsedMoney(amount: value, sourceCode: code, explicitTargetCode: explicitTarget, rawMatched: trimmed)
        }

        // Dạng 1: ký hiệu/mã đứng trước số
        if let m = prefixRegex.firstMatch(in: working, range: whole),
           let cR = Range(m.range(at: 1), in: working),
           let code = normalizeCode(String(working[cR])) {
            return result(code: code, number: m.range(at: 2), unit: m.range(at: 3), tail: m.range(at: 4))
        }

        // Dạng 2: số đứng trước ký hiệu/mã
        if let m = suffixRegex.firstMatch(in: working, range: whole),
           let cR = Range(m.range(at: 4), in: working),
           let code = normalizeCode(String(working[cR])) {
            return result(code: code, number: m.range(at: 1), unit: m.range(at: 2), tail: m.range(at: 3))
        }

        // Dạng 3: chỉ có đơn vị tiếng Việt ("2 triệu", "1,5 triệu", "1tr5") là VND
        if let m = unitOnlyRegex.firstMatch(in: working, range: whole) {
            return result(code: "VND", number: m.range(at: 1), unit: m.range(at: 2), tail: m.range(at: 3))
        }

        return nil
    }

    private nonisolated static func multiplier(_ unit: String?) -> Double {
        switch unit {
        case "k", "nghìn", "ngàn": return 1_000
        case "tr", "triệu", "m": return 1_000_000
        case "tỷ", "tỉ": return 1_000_000_000
        default: return 1
        }
    }

    /// Đọc số theo quy ước của loại tiền: tiền không số lẻ coi "dấu + đúng 3 chữ số" là dấu ngăn nghìn.
    nonisolated static func parseNumber(_ raw: String, code: String) -> Double? {
        let s = raw.filter { !$0.isWhitespace }
        guard !s.isEmpty else { return nil }
        let dots = s.filter { $0 == "." }.count
        let commas = s.filter { $0 == "," }.count

        if dots > 0 && commas > 0 {
            // Dấu cuối cùng là dấu thập phân
            if let lastDot = s.lastIndex(of: "."), let lastComma = s.lastIndex(of: ",") {
                if lastComma > lastDot {
                    return Double(s.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: "."))
                } else {
                    return Double(s.replacingOccurrences(of: ",", with: ""))
                }
            }
        }

        // Còn lại: chỉ một loại dấu (hoặc không có)
        let sepChar: Character = dots > 0 ? "." : ","
        let count = max(dots, commas)
        if count == 0 { return Double(s) }
        let parts = s.split(separator: sepChar, omittingEmptySubsequences: false)
        if count > 1 {
            // Nhiều dấu cùng loại: chắc chắn là ngăn nghìn ("1.000.000", "1,000,000")
            return Double(s.replacingOccurrences(of: String(sepChar), with: ""))
        }
        guard parts.count == 2 else { return Double(s.replacingOccurrences(of: ",", with: ".")) }
        let lead = String(parts[0]), frac = String(parts[1])
        let groupsOfThree = frac.count == 3 && lead != "0" && !lead.isEmpty

        if zeroDecimalCodes.contains(code) {
            if groupsOfThree { return Double(lead + frac) }
            return Double(lead + "." + frac)
        }
        if sepChar == "," {
            // "1,250 USD" = 1250; "29,90" = 29,9
            return groupsOfThree ? Double(lead + frac) : Double(lead + "." + frac)
        }
        // Một dấu chấm + 3 chữ số với tiền có số lẻ: "1.250 USD" vẫn là 1,25; từ 10 trở lên ("12.345") mới là nhóm nghìn.
        if groupsOfThree, lead.count <= 3, let n = Int(lead), n >= 10 { return Double(lead + frac) }
        return Double(lead + "." + frac)
    }
}

// MARK: - Kho tỷ giá hối đoái (open.er-api.com + jsDelivr fallback + cache đĩa + nền offline)

@MainActor
final class ExchangeRateStore: ObservableObject {
    static let shared = ExchangeRateStore()

    private struct CachedRates: Codable {
        let fetchedAt: Date
        let nextUpdateUnix: Double?
        let rates: [String: Double]
        let source: String
    }

    /// Tỷ giá nền tham khảo (1 USD = X) dùng ngay khi chưa có mạng.
    private static let baselineUSD: [String: Double] = [
        "USD": 1.0,
        "VND": 25_450.0,
        "EUR": 0.925,
        "GBP": 0.79,
        "JPY": 153.0,
        "KRW": 1_395.0,
        "CNY": 7.24,
        "SGD": 1.34,
        "THB": 34.5,
        "AUD": 1.53,
        "CAD": 1.39,
        "CHF": 0.88,
        "HKD": 7.78,
        "TWD": 32.4,
        "MYR": 4.44,
        "IDR": 15_850.0,
        "PHP": 58.6,
        "INR": 84.4,
        "NZD": 1.68
    ]

    @Published var targetCurrency: String {
        didSet { UserDefaults.standard.set(targetCurrency, forKey: "currencyTarget") }
    }
    @Published var onlineRatesEnabled: Bool {
        didSet {
            UserDefaults.standard.set(onlineRatesEnabled, forKey: "currencyOnlineRates")
            if onlineRatesEnabled { refreshIfNeeded() }
        }
    }
    @Published private(set) var rates: [String: Double] = baselineUSD
    @Published private(set) var lastUpdated: Date? = nil
    @Published private(set) var isRefreshing = false
    @Published private(set) var usingBaseline = true

    private var nextUpdateAt: Date? = nil

    private static var cacheURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("SuperNotch/currency_rates.json")
    }

    private init() {
        self.targetCurrency = UserDefaults.standard.string(forKey: "currencyTarget") ?? "VND"
        self.onlineRatesEnabled = UserDefaults.standard.object(forKey: "currencyOnlineRates") as? Bool ?? true
        loadDiskCache()
    }

    func convert(_ parsed: ParsedMoney, to overrideTarget: String? = nil) -> CurrencyConversionResult? {
        let src = parsed.sourceCode.uppercased()
        let defaultTgt = overrideTarget ?? parsed.explicitTargetCode ?? (src == targetCurrency ? (src == "VND" ? "USD" : "VND") : targetCurrency)
        let tgt = defaultTgt.uppercased()
        guard let srcRate = rates[src], srcRate > 0, let tgtRate = rates[tgt], tgtRate > 0 else { return nil }
        let crossRate = tgtRate / srcRate
        let resultAmount = parsed.amount * crossRate
        return CurrencyConversionResult(
            sourceAmount: parsed.amount,
            sourceCode: src,
            targetAmount: resultAmount,
            targetCode: tgt,
            rate: crossRate,
            isOfflineBaseline: usingBaseline
        )
    }

    func refreshIfNeeded(force: Bool = false) {
        guard onlineRatesEnabled else { return }
        guard !isRefreshing else { return }
        if !force {
            if let next = nextUpdateAt, Date() < next { return }
            if let last = lastUpdated, Date().timeIntervalSince(last) < 6 * 3600 { return }
        }

        isRefreshing = true
        Task.detached(priority: .utility) {
            let primary = await Self.fetchPrimary()
            let fetched: CachedRates?
            if let primary {
                fetched = primary
            } else {
                fetched = await Self.fetchFallback()
            }
            await MainActor.run {
                let store = ExchangeRateStore.shared
                store.isRefreshing = false
                guard let fetched else { return }
                store.rates = store.rates.merging(fetched.rates) { _, new in new }
                store.lastUpdated = fetched.fetchedAt
                store.nextUpdateAt = fetched.nextUpdateUnix.map { Date(timeIntervalSince1970: $0) }
                store.usingBaseline = false
                store.saveDiskCache(fetched)
            }
        }
    }

    private func loadDiskCache() {
        guard let data = try? Data(contentsOf: Self.cacheURL),
              let cached = try? JSONDecoder().decode(CachedRates.self, from: data),
              !cached.rates.isEmpty else { return }
        rates = Self.baselineUSD.merging(cached.rates) { _, new in new }
        lastUpdated = cached.fetchedAt
        nextUpdateAt = cached.nextUpdateUnix.map { Date(timeIntervalSince1970: $0) }
        usingBaseline = false
    }

    private func saveDiskCache(_ cached: CachedRates) {
        let dir = Self.cacheURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(cached) {
            try? data.write(to: Self.cacheURL, options: .atomic)
        }
    }

    private nonisolated static func fetchPrimary() async -> CachedRates? {
        guard let url = URL(string: "https://open.er-api.com/v6/latest/USD") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        struct DTO: Decodable {
            let result: String?
            let time_next_update_unix: Double?
            let rates: [String: Double]?
        }
        guard let dto = try? JSONDecoder().decode(DTO.self, from: data),
              dto.result == "success",
              let r = dto.rates, r["VND"] != nil else { return nil }
        return CachedRates(fetchedAt: Date(), nextUpdateUnix: dto.time_next_update_unix, rates: r, source: "open.er-api.com")
    }

    private nonisolated static func fetchFallback() async -> CachedRates? {
        guard let url = URL(string: "https://cdn.jsdelivr.net/npm/@fawazahmed0/currency-api@latest/v1/currencies/usd.json") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        struct DTO: Decodable {
            let usd: [String: Double]?
        }
        guard let dto = try? JSONDecoder().decode(DTO.self, from: data),
              let raw = dto.usd else { return nil }
        var upper: [String: Double] = [:]
        for (k, v) in raw { upper[k.uppercased()] = v }
        guard upper["VND"] != nil else { return nil }
        return CachedRates(fetchedAt: Date(), nextUpdateUnix: Date().addingTimeInterval(24 * 3600).timeIntervalSince1970, rates: upper, source: "fawazahmed0/currency-api")
    }
}

// MARK: - Giao diện Quy đổi tiền tệ trên Tai thỏ

struct CurrencyNotchView: View {
    @ObservedObject private var store = ExchangeRateStore.shared
    @State var input: String = ""

    private var parsed: ParsedMoney? {
        CurrencyParser.parse(input)
    }

    private var conversion: CurrencyConversionResult? {
        guard let parsed else { return nil }
        return store.convert(parsed)
    }

    /// Bảng lớn bật: thẻ kết quả giãn kín chiều cao với số lớn; tai thỏ giữ bố cục gọn.
    @Environment(\.roomyLayout) private var roomy

    var body: some View {
        Group {
            if roomy { roomyBody } else { notchBody }
        }
        .onAppear {
            store.refreshIfNeeded()
        }
    }

    private var notchBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "dollarsign.arrow.circlepath")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.5))
                    TextField(L("Nhập giá: $19.99, ¥3,500, €25, 500k VND…", "Enter price: $19.99, ¥3,500, €25, 100 USD to VND…"), text: $input)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                    if !input.isEmpty {
                        NotchMiniIconButton(symbol: "xmark", size: 18, iconSize: 8.5, help: L("Xoá", "Clear")) {
                            input = ""
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.white.opacity(0.09)))
                .hoverOutline(cornerRadius: 14)

                NotchPillMenu(title: store.targetCurrency, symbol: "arrow.right", compact: true) {
                    ForEach(CurrencyFormat.supportedQuickTargets, id: \.self) { code in
                        Button {
                            store.targetCurrency = code
                        } label: {
                            if store.targetCurrency == code {
                                Label(code, systemImage: "checkmark")
                            } else {
                                Text(code)
                            }
                        }
                    }
                }

                NotchMiniIconButton(
                    symbol: "arrow.triangle.2.circlepath",
                    size: 26,
                    iconSize: 10.5,
                    foreground: store.isRefreshing ? NotchPalette.accent : .white.opacity(0.85),
                    help: L("Cập nhật tỷ giá mới nhất", "Refresh exchange rates")
                ) {
                    store.refreshIfNeeded(force: true)
                }
                .disabled(store.isRefreshing || !store.onlineRatesEnabled)
            }

            if let res = conversion {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(res.formattedSource)
                            .font(.system(size: 12, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(NotchPalette.textSecondary)
                        Text(res.formattedTarget)
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                        Text("1 \(res.sourceCode) = \(CurrencyFormat.format(res.rate, code: res.targetCode))")
                            .font(.system(size: 10.5))
                            .monospacedDigit()
                            .foregroundStyle(NotchPalette.textMuted)
                    }
                    Spacer(minLength: 4)
                    Button(L("Sao chép", "Copy")) {
                        ClipboardWatcher.shared?.copyText(res.formattedTarget, source: L("Super Notch · Quy đổi tiền", "Super Notch · Currency"))
                    }
                    .buttonStyle(NotchButtonStyle(.primary, size: .compact))
                }
                .padding(12)
                .frame(maxWidth: .infinity)
                .frame(height: 112)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(NotchPalette.accent.opacity(0.14)))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(NotchPalette.accent.opacity(0.32), lineWidth: 1))
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("Ví dụ nhanh (bấm để thử)", "Quick examples (click to try)"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(NotchPalette.textSecondary)
                    HStack(spacing: 6) {
                        ForEach(["$19.99", "¥3,500", "€49", "500k VND", "100 SGD"], id: \.self) { ex in
                            Button(ex) { input = ex }
                                .buttonStyle(NotchChipStyle(selected: false, size: .compact))
                        }
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 6) {
                        Image(systemName: store.usingBaseline ? "wifi.slash" : "checkmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(store.usingBaseline ? NotchPalette.warning : NotchPalette.positive)
                        if let updated = store.lastUpdated {
                            Text(L("Tỷ giá cập nhật ", "Rates updated ") + ClipCard.ago(updated) + " · ExchangeRate-API")
                                .monospacedDigit()
                        } else {
                            Text(L("Đang dùng tỷ giá tham khảo ngoại tuyến", "Using offline baseline rates"))
                        }
                    }
                    .font(.system(size: 10))
                    .foregroundStyle(NotchPalette.textMuted)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 112)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.06)))
            }
        }
    }

    // MARK: Bố cục rộng rãi (Bảng lớn)

    private static let examples = ["$19.99", "¥3,500", "€49", "500k VND", "100 SGD"]
    /// Số cột của bảng "Sang tiền khác"; bảng luôn tối đa 2 hàng.
    private static let otherTargetColumns = 4

    private var roomyBody: some View {
        let res = conversion
        return VStack(alignment: .leading, spacing: BigBoardMetrics.spacing) {
            HStack(spacing: 8) {
                Image(systemName: "dollarsign.arrow.circlepath")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(NotchPalette.textMuted)
                    .accessibilityHidden(true)
                TextField(L("Nhập giá: $19.99, ¥3,500, €25, 500k VND…", "Enter price: $19.99, ¥3,500, €25, 100 USD to VND…"), text: $input)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                if !input.isEmpty {
                    NotchMiniIconButton(symbol: "xmark", size: 22, iconSize: 9, help: L("Xoá", "Clear")) {
                        input = ""
                    }
                }
                targetMenu
            }
            .bigBoardField()

            VStack(spacing: 0) {
                Group {
                    if let res {
                        // Cửa sổ thấp (vd 820×460): bỏ bảng tiền khác trước, để số lớn không bị cắt và không đè lên thanh tỷ giá.
                        ViewThatFits(in: .vertical) {
                            roomyResult(res, showsGrid: showsOtherTargets)
                            roomyResult(res, showsGrid: false)
                        }
                    } else if hasTypedText {
                        BigBoardEmptyState(
                            symbol: "text.magnifyingglass",
                            title: L("Chưa nhận ra số tiền", "Couldn't read an amount"),
                            subtitle: L("Thử: $19.99, 500k VND, 100 USD to EUR", "Try: $19.99, 500k VND, 100 USD to EUR")
                        ) {
                            exampleChips
                        }
                    } else {
                        BigBoardEmptyState(
                            symbol: "dollarsign.arrow.circlepath",
                            title: L("Nhập một số tiền để quy đổi", "Enter an amount to convert"),
                            subtitle: L("Hiểu $, ¥, €, 500k, 1tr5… Bấm một ví dụ để thử.", "Understands $, ¥, €, 500k and more. Click an example to try.")
                        ) {
                            exampleChips
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                HStack(spacing: 8) {
                    rateStatus
                    NotchMiniIconButton(
                        symbol: "arrow.triangle.2.circlepath",
                        size: 24,
                        iconSize: 10,
                        foreground: store.isRefreshing ? NotchPalette.accent : .white.opacity(0.8),
                        help: L("Cập nhật tỷ giá mới nhất", "Refresh exchange rates")
                    ) {
                        store.refreshIfNeeded(force: true)
                    }
                    .disabled(store.isRefreshing || !store.onlineRatesEnabled)
                    Spacer(minLength: 12)
                    if let res {
                        Button {
                            ClipboardWatcher.shared?.copyText(res.formattedTarget, source: L("Super Notch · Quy đổi tiền", "Super Notch · Currency"))
                        } label: {
                            Label(L("Sao chép", "Copy"), systemImage: "doc.on.doc")
                        }
                        .buttonStyle(NotchButtonStyle(.primary))
                        .lineLimit(1)
                        .fixedSize()
                    }
                }
                .frame(minHeight: 28)
                .padding(.horizontal, BigBoardMetrics.inset + 2)
                .padding(.bottom, BigBoardMetrics.inset)
            }
            .bigBoardCard(tint: res != nil ? NotchPalette.accent : nil)
        }
    }

    /// Ô nhập có chữ (không tính khoảng trắng) nhưng chưa ra kết quả: báo "chưa nhận ra" thay vì lời mời nhập.
    private var hasTypedText: Bool {
        !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Câu nhập đã ghi rõ đích ("100 USD to VND") thì kết quả luôn theo đích đó, bấm ô tiền khác không đổi được gì: ẩn bảng.
    private var showsOtherTargets: Bool {
        parsed?.explicitTargetCode == nil
    }

    private var exampleChips: some View {
        HStack(spacing: 6) {
            ForEach(Self.examples, id: \.self) { ex in
                Button(ex) { input = ex }
                    .buttonStyle(NotchChipStyle(selected: false, size: .regular))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }

    /// Số lớn + (tuỳ chọn) bảng tiền khác là một khối, đặt giữa thẻ: cửa sổ to hay nhỏ đều cân.
    private func roomyResult(_ res: CurrencyConversionResult, showsGrid: Bool) -> some View {
        VStack(spacing: 28) {
            VStack(spacing: 8) {
                Text(res.formattedSource)
                    .font(.system(size: 15, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(NotchPalette.textSecondary)
                    .lineLimit(1)
                Text(res.formattedTarget)
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .textSelection(.enabled)
                Text("1 \(res.sourceCode) = \(CurrencyFormat.format(res.rate, code: res.targetCode))")
                    .font(.system(size: 13))
                    .monospacedDigit()
                    .foregroundStyle(NotchPalette.textMuted)
                    .lineLimit(1)
            }
            .padding(.horizontal, 24)
            .accessibilityElement(children: .combine)
            if showsGrid {
                otherTargets(res)
            }
        }
        .padding(.vertical, BigBoardMetrics.spacing)
    }

    /// Cùng số tiền đổi sang các loại tiền hay dùng khác; bấm một ô để lấy loại đó làm đích chính.
    private func otherTargets(_ res: CurrencyConversionResult) -> some View {
        let money = ParsedMoney(amount: res.sourceAmount, sourceCode: res.sourceCode, explicitTargetCode: nil, rawMatched: "")
        // Tối đa 2 hàng × 4 cột: tiền nguồn không nằm trong danh sách nhanh (vd "100 CAD") sẽ không đẩy bảng lên 3 hàng.
        let codes = Array(
            CurrencyFormat.supportedQuickTargets
                .filter { $0 != res.targetCode && $0 != res.sourceCode && store.convert(money, to: $0) != nil }
                .prefix(Self.otherTargetColumns * 2)
        )
        return VStack(alignment: .leading, spacing: 8) {
            Text(L("Sang tiền khác", "In other currencies"))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(NotchPalette.textMuted)
                .padding(.leading, 2)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: Self.otherTargetColumns), spacing: 8) {
                ForEach(codes, id: \.self) { code in
                    let other = store.convert(money, to: code)
                    Button {
                        store.targetCurrency = code
                    } label: {
                        HStack(spacing: 8) {
                            Text(code)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(NotchPalette.textSecondary)
                            Spacer(minLength: 4)
                            Text(other?.formattedTarget ?? "—")
                                .font(.system(size: 13, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                    }
                    .buttonStyle(NotchRowButtonStyle(tint: .white, cornerRadius: 10))
                    .help(L("Đổi đích sang \(code)", "Convert to \(code)"))
                }
            }
        }
        .frame(maxWidth: 720)
        .padding(.horizontal, BigBoardMetrics.inset + 2)
    }

    private var targetMenu: some View {
        NotchPillMenu(title: store.targetCurrency, symbol: "arrow.right") {
            ForEach(CurrencyFormat.supportedQuickTargets, id: \.self) { code in
                Button {
                    store.targetCurrency = code
                } label: {
                    if store.targetCurrency == code {
                        Label(code, systemImage: "checkmark")
                    } else {
                        Text(code)
                    }
                }
            }
        }
        .accessibilityLabel(L("Quy đổi sang \(store.targetCurrency)", "Convert to \(store.targetCurrency)"))
    }

    private var rateStatus: some View {
        HStack(spacing: 6) {
            Image(systemName: store.usingBaseline ? "wifi.slash" : "checkmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(store.usingBaseline ? NotchPalette.warning : NotchPalette.positive)
            Group {
                if let updated = store.lastUpdated {
                    Text(L("Tỷ giá cập nhật ", "Rates updated ") + ClipCard.ago(updated) + " · ExchangeRate-API")
                } else {
                    Text(L("Đang dùng tỷ giá tham khảo ngoại tuyến", "Using offline baseline rates"))
                }
            }
            .monospacedDigit()
            .lineLimit(1)
        }
        .font(.system(size: 12))
        .foregroundStyle(NotchPalette.textMuted)
    }
}
