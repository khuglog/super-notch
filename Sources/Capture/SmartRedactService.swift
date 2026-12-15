// Super Notch — Tự nhận diện & che thông tin nhạy cảm (PII / Token / Thẻ / SĐT / Email) trên ảnh chụp.

import CoreGraphics
import Foundation
import os
import Vision

enum SmartRedactKind: String, CaseIterable, Sendable {
    case creditCard
    case email
    case phone
    case secretToken
    case ipAddress
    case nationalID
    case bankAccount

    var label: String {
        switch self {
        case .creditCard: return L("Số thẻ", "Card")
        case .email: return "Email"
        case .phone: return L("Số điện thoại", "Phone")
        case .secretToken: return L("Khoá bí mật / Token", "Secret / Token")
        case .ipAddress: return "IP"
        case .nationalID: return L("CCCD / CMND", "National ID")
        case .bankAccount: return L("Số tài khoản", "Bank account")
        }
    }
}

struct SmartRedactMatch: Equatable, Sendable {
    let range: Range<String.Index>
    let kind: SmartRedactKind
}

struct SmartRedactHit: Equatable, Sendable {
    let rect: CGRect      // Top-left pixel coordinates matching AnnotationItem
    let kind: SmartRedactKind
}

enum SmartRedactService {
    private nonisolated static let emailPattern = #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#
    private nonisolated static let jwtPattern = #"\beyJ[A-Za-z0-9_\-]{6,}\.eyJ[A-Za-z0-9_\-]{6,}\.[A-Za-z0-9_\-]{6,}\b"#
    private nonisolated static let awsKeyPattern = #"\bAKIA[0-9A-Z]{16}\b"#
    private nonisolated static let githubTokenPattern = #"\b(?:gh[pousr]_[A-Za-z0-9_]{20,}|github_pat_[A-Za-z0-9_]{20,})\b"#
    private nonisolated static let skTokenPattern = #"\bsk-(?:proj-|live-|test-|ant-api\d*-)?[A-Za-z0-9_\-]{16,}\b"#
    private nonisolated static let slackTokenPattern = #"\bxox[baprs]-[A-Za-z0-9\-]{10,}\b"#
    private nonisolated static let bearerPattern = #"(?i)\bBearer\s+([A-Za-z0-9._\-]{12,})"#
    private nonisolated static let labeledSecretPattern = #"(?i)\b(?:api[_\-\s]?key|secret[_\-\s]?key|access[_\-\s]?token|auth[_\-\s]?token|private[_\-\s]?key|password|passwd|mật\s*khẩu)\s*[:=]\s*[\"']?([^\s\"',;]{6,})[\"']?"#
    private nonisolated static let cardCandidatePattern = #"(?<!\d)(?:\d[ \-]?){13,19}(?!\d)"#
    // Di động VN: 0 / 84 / +84 / (+84) + đầu số 3,5,7,8,9 + 8 số, cho phép dấu cách . -
    private nonisolated static let vnPhonePattern = #"(?<![\d+])(?:\(\+84\)|\+84|\(84\)|84|0)[\s.\-]?(?:3|5|7|8|9)(?:[\s.\-]?\d){8}(?!\d)"#
    // Máy bàn VN: 02x… (10–11 số) hoặc +84 2x…
    private nonisolated static let vnLandlinePattern = #"(?<![\d+])\(?02\d\)?(?:[\s.\-]?\d){7,8}(?!\d)"#
    private nonisolated static let vnLandlineIntlPattern = #"(?<![\d+])(?:\(\+84\)|\+84|\(84\)|84)[\s.\-]?2\d(?:[\s.\-]?\d){8}(?!\d)"#
    private nonisolated static let usPhonePattern = #"(?<![\d(])\(\d{3}\)[\s.\-]?\d{3}[\s.\-]\d{4}(?!\d)"#
    private nonisolated static let intlPhonePattern = #"(?<!\d)\+[1-9]\d{0,2}[\s.\-]?\(?\d{2,4}\)?[\s.\-]?\d{3,4}[\s.\-]?\d{3,4}(?!\d)"#
    private nonisolated static let ipv4Pattern = #"(?<!\d)(?:(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\.){3}(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(?!\d)"#
    // Nhãn CCCD/CMND (chịu được OCR mất dấu: "can cuoc")
    private nonisolated static let cccdAnchorPattern = #"(?i)(?:\bcccd\b|\bcmnd\b|\bc[ăa]n\s*c[ưu][ớo]c|\bs[ốo]\s*đ[ịi]nh\s*danh|\bid\s*no\b|\bcitizen\s*id)"#
    // Nhãn số tài khoản
    private nonisolated static let accountAnchorPattern = #"(?i)(?:\bstk\b|\bs[ốo]\s*t[àa]i\s*kho[ảa]n|\bs[ốo]\s*tk\b|\baccount\s*(?:no|number|num)\b\.?|\bacct\b\.?|\ba/c\b)"#
    // 6–19 số liền hoặc cách nhau bởi 1 dấu cách/gạch; không dính số thập phân/tiền tệ
    private nonisolated static let accountRunPattern = #"(?i)(?<![\d.,/])\d(?:[ \-]?\d){5,18}(?!\d)(?![.,/]\d)(?! ?(?:₫|vnđ|vnd|usd|eur|\$|%|đ(?![\p{L}])))"#

    /// Mẫu biên dịch một lần rồi dùng lại (ảnh nhiều chữ có hàng trăm dòng OCR).
    private nonisolated static let regexCache = OSAllocatedUnfairLock(initialState: [String: NSRegularExpression]())

    private nonisolated static func compiledRegex(_ pattern: String) -> NSRegularExpression? {
        if let cached = regexCache.withLock({ $0[pattern] }) { return cached }
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        regexCache.withLock { $0[pattern] = re }
        return re
    }

    /// Nhãn đứng riêng ở cuối dòng (số nằm ở dòng sau do OCR tách dòng).
    struct Labels: OptionSet, Sendable {
        let rawValue: Int
        static let nationalID = Labels(rawValue: 1)
        static let account = Labels(rawValue: 2)
    }

    /// Quét 1 dòng văn bản để tìm mọi vùng nhạy cảm (hàm thuần để dễ kiểm thử đơn vị).
    nonisolated static func scanText(_ text: String) -> [SmartRedactMatch] {
        scanText(text, carriedLabels: [])
    }

    /// Quét toàn bộ dòng OCR (theo thứ tự đọc); kết quả khớp chỉ số với `lines`.
    /// Nhãn ở dòng i áp cho số ở dòng i+1 (và i+2 nếu dòng i+1 không có chữ số).
    nonisolated static func scanLines(_ lines: [String]) -> [[SmartRedactMatch]] {
        let info = lines.map(danglingLabels(in:))
        var result: [[SmartRedactMatch]] = []
        result.reserveCapacity(lines.count)
        for i in lines.indices {
            var carried: Labels = []
            if i >= 1 { carried.formUnion(info[i - 1].labels) }
            if i >= 2, !info[i - 1].hasDigits { carried.formUnion(info[i - 2].labels) }
            result.append(scanText(lines[i], carriedLabels: carried))
        }
        return result
    }

    /// Nhãn "treo" của 1 dòng: có nhãn nhưng không có số dài đứng sau nhãn trên cùng dòng.
    private nonisolated static func danglingLabels(in text: String) -> (labels: Labels, hasDigits: Bool) {
        let hasDigits = text.contains { ("0"..."9").contains($0) }
        let normalized = text.precomposedStringWithCanonicalMapping
        var labels: Labels = []
        for (pattern, label) in [(cccdAnchorPattern, Labels.nationalID), (accountAnchorPattern, Labels.account)] {
            guard let re = compiledRegex(pattern) else { continue }
            let full = NSRange(normalized.startIndex..., in: normalized)
            guard let last = re.matches(in: normalized, range: full).last,
                  let r = Range(last.range, in: normalized) else { continue }
            let tail = normalized[r.upperBound...]
            if !hasLongDigitRun(tail, minLength: 4) { labels.insert(label) }
        }
        return (labels, hasDigits)
    }

    private nonisolated static func hasLongDigitRun(_ s: Substring, minLength: Int) -> Bool {
        var run = 0
        for ch in s {
            if ("0"..."9").contains(ch) { run += 1; if run >= minLength { return true } } else { run = 0 }
        }
        return false
    }

    nonisolated static func scanText(_ text: String, carriedLabels: Labels) -> [SmartRedactMatch] {
        guard !text.isEmpty else { return [] }
        let fullRange = NSRange(text.startIndex..., in: text)
        var rawMatches: [SmartRedactMatch] = []

        func collect(pattern: String, kind: SmartRedactKind, captureGroup: Int = 0, accept: (Substring) -> Bool = { _ in true }) {
            guard let re = compiledRegex(pattern) else { return }
            for m in re.matches(in: text, range: fullRange) {
                let ns = captureGroup < m.numberOfRanges ? m.range(at: captureGroup) : m.range
                guard ns.location != NSNotFound, let r = Range(ns, in: text), accept(text[r]) else { continue }
                rawMatches.append(SmartRedactMatch(range: r, kind: kind))
            }
        }

        // 1. Token & khoá bí mật
        collect(pattern: jwtPattern, kind: .secretToken)
        collect(pattern: awsKeyPattern, kind: .secretToken)
        collect(pattern: githubTokenPattern, kind: .secretToken)
        collect(pattern: skTokenPattern, kind: .secretToken)
        collect(pattern: slackTokenPattern, kind: .secretToken)
        collect(pattern: bearerPattern, kind: .secretToken, captureGroup: 1)
        collect(pattern: labeledSecretPattern, kind: .secretToken, captureGroup: 1)

        // 2. Email
        collect(pattern: emailPattern, kind: .email)

        // 3. Thẻ thanh toán (bắt buộc qua kiểm tra Luhn)
        if let re = compiledRegex(cardCandidatePattern) {
            for m in re.matches(in: text, range: fullRange) {
                guard let r = Range(m.range, in: text) else { continue }
                let digits = text[r].filter(\.isNumber)
                if (13...19).contains(digits.count) && passesLuhn(digits) {
                    rawMatches.append(SmartRedactMatch(range: r, kind: .creditCard))
                }
            }
        }

        // 4. Số điện thoại VN (di động, máy bàn), Mỹ & quốc tế
        collect(pattern: vnPhonePattern, kind: .phone, accept: { !looksLikeDate($0) })
        collect(pattern: vnLandlinePattern, kind: .phone, accept: { !looksLikeDate($0) })
        collect(pattern: vnLandlineIntlPattern, kind: .phone)
        collect(pattern: usPhonePattern, kind: .phone)
        collect(pattern: intlPhonePattern, kind: .phone)

        // 5. Địa chỉ IPv4 (tránh loopback 127.0.0.1 & 0.0.0.0)
        if let re = compiledRegex(ipv4Pattern) {
            for m in re.matches(in: text, range: fullRange) {
                guard let r = Range(m.range, in: text) else { continue }
                let ip = String(text[r])
                if ip != "127.0.0.1" && ip != "0.0.0.0" {
                    rawMatches.append(SmartRedactMatch(range: r, kind: .ipAddress))
                }
            }
        }

        // 6. CCCD 12 số: có nhãn (cùng dòng hoặc dòng trước) thì nhận mọi dãy 12 số;
        //    không nhãn chỉ nhận khi 3 số đầu là mã tỉnh 001–096.
        let normalized = text.precomposedStringWithCanonicalMapping
        let idLabeled = carriedLabels.contains(.nationalID)
            || ((compiledRegex(cccdAnchorPattern))?
                .firstMatch(in: normalized, range: NSRange(normalized.startIndex..., in: normalized)) != nil)
        for r in twelveDigitRanges(in: text, requireProvince: !idLabeled) {
            rawMatches.append(SmartRedactMatch(range: r, kind: .nationalID))
        }

        // 7. Số tài khoản: chỉ khi đứng ngay sau nhãn (STK, Số tài khoản, Account no, Acct, A/C)
        for r in accountRanges(in: text, carried: carriedLabels.contains(.account)) {
            rawMatches.append(SmartRedactMatch(range: r, kind: .bankAccount))
        }

        return mergeOverlappingMatches(rawMatches)
    }

    /// "05.12.2026 10" hay "03-12-26 14" khớp khuôn số điện thoại nhưng thực ra là ngày + giờ.
    private nonisolated static func looksLikeDate(_ s: Substring) -> Bool {
        s.range(of: #"^\d{1,2}[./\-]\d{1,2}[./\-](?:\d{4}|\d{2})(?!\d)"#, options: .regularExpression) != nil
    }

    /// Dãy đúng 12 chữ số (liền, hoặc chia nhóm ≥ 3 số bằng đúng 1 dấu cách/chấm).
    nonisolated static func twelveDigitRanges(in text: String, requireProvince: Bool) -> [Range<String.Index>] {
        guard let re = compiledRegex(#"\d+"#) else { return [] }
        var tokens: [(range: Range<String.Index>, digits: String)] = []
        for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let r = Range(m.range, in: text) else { continue }
            tokens.append((r, String(text[r])))
        }
        var out: [Range<String.Index>] = []
        for s in tokens.indices {
            var total = 0
            var e = s
            while e < tokens.count {
                if e > s {
                    // Hai nhóm liền nhau phải cách đúng 1 ký tự " " hoặc "."
                    let gap = text[tokens[e - 1].range.upperBound..<tokens[e].range.lowerBound]
                    guard gap == " " || gap == "." else { break }
                }
                guard tokens[e].digits.count >= 3 else { break }
                total += tokens[e].digits.count
                if total == 12 {
                    let joined = tokens[s...e].map(\.digits).joined()
                    let provinceOK = Int(joined.prefix(3)).map { (1...96).contains($0) } ?? false
                    if !requireProvince || provinceOK {
                        out.append(tokens[s].range.lowerBound..<tokens[e].range.upperBound)
                    }
                    break
                }
                if total > 12 { break }
                e += 1
            }
        }
        return out
    }

    /// Số tài khoản 6–19 chữ số đứng sau nhãn (cùng dòng, cách tối đa 30 ký tự không có số) hoặc dòng này là dòng kế của nhãn.
    nonisolated static func accountRanges(in text: String, carried: Bool) -> [Range<String.Index>] {
        guard let run = compiledRegex(accountRunPattern),
              let anchor = compiledRegex(accountAnchorPattern) else { return [] }
        func digitCount(_ r: Range<String.Index>) -> Int { text[r].filter { ("0"..."9").contains($0) }.count }
        let full = NSRange(text.startIndex..., in: text)
        let runs: [Range<String.Index>] = run.matches(in: text, range: full).compactMap { m in
            guard let r = Range(m.range, in: text), (6...19).contains(digitCount(r)) else { return nil }
            return r
        }
        var out: [Range<String.Index>] = []
        if carried, let first = runs.first { out.append(first) }
        for a in anchor.matches(in: text, range: full) {
            guard let ar = Range(a.range, in: text) else { continue }
            if let r = runs.first(where: { $0.lowerBound >= ar.upperBound }) {
                let gap = text[ar.upperBound..<r.lowerBound]
                if gap.count <= 30, !gap.contains(where: { ("0"..."9").contains($0) }) { out.append(r) }
            }
        }
        return out
    }

    nonisolated static func passesLuhn(_ digits: String) -> Bool {
        var sum = 0
        var shouldDouble = false
        for ch in digits.reversed() {
            guard let d = ch.wholeNumberValue else { return false }
            if shouldDouble {
                let v = d * 2
                sum += (v > 9) ? (v - 9) : v
            } else {
                sum += d
            }
            shouldDouble.toggle()
        }
        return sum > 0 && (sum % 10 == 0)
    }

    private nonisolated static func mergeOverlappingMatches(_ input: [SmartRedactMatch]) -> [SmartRedactMatch] {
        guard input.count > 1 else { return input }
        let sorted = input.sorted {
            if $0.range.lowerBound != $1.range.lowerBound {
                return $0.range.lowerBound < $1.range.lowerBound
            }
            return $0.range.upperBound > $1.range.upperBound
        }
        var out: [SmartRedactMatch] = []
        for item in sorted {
            if let last = out.last, item.range.lowerBound < last.range.upperBound {
                if item.range.upperBound > last.range.upperBound {
                    out[out.count - 1] = SmartRedactMatch(
                        range: last.range.lowerBound..<item.range.upperBound,
                        kind: last.kind
                    )
                }
            } else {
                out.append(item)
            }
        }
        return out
    }

    /// Thứ tự đọc của các dòng OCR (trên xuống dưới, cùng hàng thì trái sang phải); trả về chỉ số gốc.
    nonisolated static func readingOrder(of rects: [CGRect]) -> [Int] {
        let byY = rects.indices.sorted { rects[$0].midY < rects[$1].midY }
        var rows: [[Int]] = []
        var rowMid: CGFloat = 0
        var rowHeight: CGFloat = 0
        for i in byY {
            if let _ = rows.last, abs(rects[i].midY - rowMid) <= 0.5 * min(rowHeight, rects[i].height) {
                rows[rows.count - 1].append(i)
            } else {
                rows.append([i])
                rowMid = rects[i].midY
                rowHeight = rects[i].height
            }
        }
        return rows.flatMap { $0.sorted { rects[$0].minX < rects[$1].minX } }
    }

    /// Chạy Vision OCR không sửa chính tả trên ảnh chụp và trả về danh sách vùng cần che (pixel top-left).
    nonisolated static func detect(in cgImage: CGImage) throws -> [SmartRedactHit] {
        let ocr = try VisionOCR.recognize(cgImage: cgImage, usesLanguageCorrection: false)
        let imgSize = CGSize(width: cgImage.width, height: cgImage.height)
        let imgBounds = CGRect(origin: .zero, size: imgSize)
        let pad: CGFloat = max(4, min(imgSize.width, imgSize.height) * 0.004)

        // Xếp theo thứ tự đọc để nhãn ở dòng trên áp được cho số ở dòng dưới
        let ordered = readingOrder(of: ocr.matches.map(\.imageRect)).map { ocr.matches[$0] }
        let perLine = scanLines(ordered.map(\.text))

        var hits: [SmartRedactHit] = []
        for (entry, matches) in zip(ordered, perLine) {
            guard !matches.isEmpty else { continue }
            for match in matches {
                let rawPxRect: CGRect
                if let subBox = try? entry.candidate.boundingBox(for: match.range)?.boundingBox,
                   !subBox.isEmpty {
                    rawPxRect = VisionOCR.topLeftRect(fromNormalized: subBox, imageSize: imgSize)
                } else {
                    rawPxRect = approximateSubRect(of: match.range, in: entry.text, lineRect: entry.imageRect)
                }
                let pxRect = rawPxRect
                    .insetBy(dx: -pad, dy: -pad)
                    .intersection(imgBounds)
                guard pxRect.width >= 6, pxRect.height >= 6 else { continue }
                hits.append(SmartRedactHit(rect: pxRect, kind: match.kind))
            }
        }
        return deduplicateHits(hits)
    }

    private nonisolated static func approximateSubRect(
        of range: Range<String.Index>,
        in text: String,
        lineRect: CGRect
    ) -> CGRect {
        let total = max(1, text.count)
        let startOffset = text.distance(from: text.startIndex, to: range.lowerBound)
        let len = max(1, text.distance(from: range.lowerBound, to: range.upperBound))
        let xFrac = CGFloat(startOffset) / CGFloat(total)
        let wFrac = CGFloat(len) / CGFloat(total)
        return CGRect(
            x: lineRect.minX + lineRect.width * xFrac,
            y: lineRect.minY,
            width: lineRect.width * wFrac,
            height: lineRect.height
        )
    }

    private nonisolated static func deduplicateHits(_ hits: [SmartRedactHit]) -> [SmartRedactHit] {
        var result: [SmartRedactHit] = []
        for h in hits {
            let dup = result.contains { existing in
                let inter = existing.rect.intersection(h.rect)
                guard !inter.isNull, !inter.isEmpty else { return false }
                let minArea = min(existing.rect.width * existing.rect.height, h.rect.width * h.rect.height)
                return minArea > 0 && (inter.width * inter.height) / minArea > 0.72
            }
            if !dup {
                result.append(h)
            }
        }
        return result
    }
}
