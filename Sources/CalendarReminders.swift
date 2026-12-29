// Super Notch — EventKit Calendar & Reminders + Natural Language Task Parser + Meeting Join Alerts.

import AppKit
@preconcurrency import EventKit
import Foundation
import SwiftUI

// MARK: - Sendable Models

enum MeetingProvider: String, Sendable, Equatable, CaseIterable {
    case googleMeet
    case zoom
    case teams
    case webex
    case whereby
    case jitsi
    case faceTime

    var title: String {
        switch self {
        case .googleMeet: return "Google Meet"
        case .zoom: return "Zoom"
        case .teams: return "Teams"
        case .webex: return "Webex"
        case .whereby: return "Whereby"
        case .jitsi: return "Jitsi"
        case .faceTime: return "FaceTime"
        }
    }

    var symbol: String { "video.fill" }
}

struct CalendarEventItem: Identifiable, Equatable, Sendable {
    let id: String
    let eventIdentifier: String
    let title: String
    let startDate: Date
    let endDate: Date
    let isAllDay: Bool
    let calendarID: String
    let calendarTitle: String
    let calendarColorHex: String
    let location: String?
    let meetingURL: URL?
    let meetingProvider: MeetingProvider?

    var isHappeningNow: Bool {
        let now = Date()
        return now >= startDate && now < endDate
    }

    func minutesUntilStart(from now: Date = Date()) -> Int {
        let diff = startDate.timeIntervalSince(now)
        if diff > 0 {
            return Int(ceil(diff / 60.0))
        }
        return Int(diff / 60.0)
    }
}

struct ReminderItem: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let dueDate: Date?
    /// Lời nhắc cả ngày (chỉ có ngày) thì không hiện giờ.
    var dueHasTime = true
    let priority: Int
    let isCompleted: Bool
    let listID: String
    let listTitle: String
    let listColorHex: String

    var priorityBadge: String? {
        switch priority {
        case 1...4: return "!!!"
        case 5: return "!!"
        case 6...9: return "!"
        default: return nil
        }
    }

    var isHighPriority: Bool {
        (1...4).contains(priority)
    }
}

struct CalendarSourceSummary: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let colorHex: String
    let isReminderList: Bool
}

struct ParsedNaturalTask: Equatable, Sendable {
    let title: String
    let dueDate: Date?
    let priority: Int
    /// Người dùng có nói giờ (giờ cụ thể, "sau 30 phút", hay buổi như "tối mai"); không thì là lời nhắc cả ngày.
    var hasTime = false
}

// MARK: - Meeting Link Parser

enum MeetingLinkParser {
    nonisolated static func extract(url: URL?, location: String?, notes: String?) -> (URL, MeetingProvider)? {
        if let url, let match = matchCandidate(url) {
            return match
        }
        if let location, !location.isEmpty, let match = scanText(location) {
            return match
        }
        if let notes, !notes.isEmpty, let match = scanText(notes) {
            return match
        }
        return nil
    }

    private nonisolated static func scanText(_ text: String) -> (URL, MeetingProvider)? {
        var candidates: [URL] = []

        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            let range = NSRange(text.startIndex..., in: text)
            let matches = detector.matches(in: text, options: [], range: range)
            for m in matches {
                if let detectedURL = m.url {
                    candidates.append(detectedURL)
                }
            }
        }

        // NSDataDetector may miss custom URI schemes such as zoommtg:// or facetime://
        if let customRegex = try? NSRegularExpression(
            pattern: #"(?:zoommtg|zoomus|facetime(?:-audio)?)://[^\s<>"'\]\)]+"#,
            options: [.caseInsensitive]
        ) {
            let range = NSRange(text.startIndex..., in: text)
            for m in customRegex.matches(in: text, options: [], range: range) {
                if let r = Range(m.range, in: text) {
                    let raw = cleanTrailingPunctuation(String(text[r]))
                    if let u = URL(string: raw) {
                        candidates.append(u)
                    }
                }
            }
        }

        for candidate in candidates {
            if let match = matchCandidate(candidate) {
                return match
            }
        }
        return nil
    }

    private nonisolated static func matchCandidate(_ rawURL: URL) -> (URL, MeetingProvider)? {
        let cleaned = cleanURL(rawURL)
        let unwrapped = unwrapRedirect(cleaned)
        guard let provider = classify(unwrapped) else { return nil }
        return (unwrapped, provider)
    }

    private nonisolated static func cleanURL(_ url: URL) -> URL {
        let cleanedStr = cleanTrailingPunctuation(url.absoluteString)
        return URL(string: cleanedStr) ?? url
    }

    private nonisolated static func cleanTrailingPunctuation(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = s.last, ".,;)>]\"".contains(last) {
            if last == ")" && s.filter({ $0 == "(" }).count >= s.filter({ $0 == ")" }).count {
                break
            }
            s.removeLast()
        }
        return s
    }

    private nonisolated static func unwrapRedirect(_ url: URL) -> URL {
        var current = url
        for _ in 0..<3 {
            guard let components = URLComponents(url: current, resolvingAgainstBaseURL: false),
                  let host = components.host?.lowercased() else {
                break
            }
            var targetString: String?
            if host == "safelinks.protection.outlook.com" || host.hasSuffix(".safelinks.protection.outlook.com") {
                targetString = components.queryItems?.first(where: { $0.name.lowercased() == "url" })?.value
            } else if (host == "google.com" || host.hasSuffix(".google.com")) && components.path.lowercased() == "/url" {
                targetString = components.queryItems?.first(where: {
                    let key = $0.name.lowercased()
                    return key == "q" || key == "url"
                })?.value
            }

            guard let rawTarget = targetString?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawTarget.isEmpty else {
                break
            }
            let decoded = rawTarget.removingPercentEncoding ?? rawTarget
            if let nextURL = URL(string: rawTarget) ?? URL(string: decoded),
               let scheme = nextURL.scheme?.lowercased(),
               ["http", "https", "zoommtg", "zoomus", "facetime", "facetime-audio"].contains(scheme) {
                current = cleanURL(nextURL)
            } else {
                break
            }
        }
        return current
    }

    private nonisolated static func classify(_ url: URL) -> MeetingProvider? {
        let scheme = url.scheme?.lowercased() ?? ""
        let host = url.host?.lowercased() ?? ""
        let path = url.path.lowercased()
        let pathSegments = url.pathComponents.filter { $0 != "/" }.map { $0.lowercased() }

        // Custom schemes
        if scheme == "zoommtg" || scheme == "zoomus" {
            return .zoom
        }
        if scheme == "facetime" || scheme == "facetime-audio" {
            return .faceTime
        }
        guard scheme == "http" || scheme == "https" else { return nil }

        // Google Meet
        if host == "meet.google.com" {
            let excluded: Set<String> = ["landing", "about", "pricing", "download", "support", "help", "calling", ""]
            if let first = pathSegments.first, !excluded.contains(first) {
                return .googleMeet
            }
            return nil
        }
        if host == "g.co", pathSegments.count >= 2, pathSegments[0] == "meet" {
            return .googleMeet
        }

        // Zoom
        if host == "zoom.us" || host.hasSuffix(".zoom.us")
            || host == "zoom.com" || host.hasSuffix(".zoom.com")
            || host == "zoomgov.com" || host.hasSuffix(".zoomgov.com") {
            let blockedPrefixes = ["/support", "/download", "/test", "/pricing", "/signin", "/signup", "/privacy", "/terms"]
            if blockedPrefixes.contains(where: { path.hasPrefix($0) }) {
                return nil
            }
            if let first = pathSegments.first, ["j", "w", "my", "s"].contains(first), pathSegments.count >= 2 {
                return .zoom
            }
            if pathSegments.count >= 3, pathSegments[0] == "wc", pathSegments[1] == "join" {
                return .zoom
            }
            return nil
        }

        // Microsoft Teams
        if host == "teams.microsoft.com" || host == "teams.live.com" {
            if path.hasPrefix("/l/meetup-join/") || path == "/l/meetup-join" || path.hasPrefix("/meet/") {
                return .teams
            }
            return nil
        }

        // Webex
        if host == "webex.com" || host.hasSuffix(".webex.com") {
            let blockedHosts: Set<String> = ["www.webex.com", "help.webex.com", "support.webex.com", "blog.webex.com"]
            let blockedPaths = ["/download", "/support", "/pricing", "/privacy", "/terms", "/test-meeting"]
            if blockedPaths.contains(where: { path.hasPrefix($0) }) {
                return nil
            }
            if path.contains("/meet/") || path.contains("/join/") || path.hasSuffix("/j.php") || path.hasSuffix("/e.php")
                || path.contains("/wbxmjs/") || path.contains("/webappng/") || path.hasPrefix("/m/") {
                return .webex
            }
            if !blockedHosts.contains(host), host != "webex.com", !pathSegments.isEmpty {
                return .webex
            }
            return nil
        }

        // Whereby
        if host == "whereby.com" || host.hasSuffix(".whereby.com") {
            let excluded: Set<String> = ["information", "pricing", "blog", "support", "user", "org", "signup", "login", "privacy", "terms", ""]
            if let first = pathSegments.first, !excluded.contains(first) {
                return .whereby
            }
            return nil
        }

        // Jitsi
        if host == "meet.jit.si" || host.hasSuffix(".jit.si") || host == "8x8.vc" {
            let excluded: Set<String> = ["static", "about", "privacy", "terms", ""]
            if let first = pathSegments.first, !excluded.contains(first) {
                return .jitsi
            }
            return nil
        }

        // FaceTime web link
        if host == "facetime.apple.com" {
            if path.hasPrefix("/join") || !pathSegments.isEmpty {
                return .faceTime
            }
            return nil
        }

        return nil
    }
}

// MARK: - Vietnamese / English Natural Language Task Parser

enum NaturalTaskParser {
    /// Biên dịch regex tốn kém mà bản xem trước chạy lại mỗi lần gõ phím: giữ lại để dùng lại.
    private final class RegexCache: @unchecked Sendable {
        private let lock = NSLock()
        private var storage: [String: NSRegularExpression] = [:]

        func regex(_ pattern: String, options: NSRegularExpression.Options) -> NSRegularExpression? {
            let key = "\(options.rawValue)|\(pattern)"
            lock.lock()
            defer { lock.unlock() }
            if let hit = storage[key] { return hit }
            guard let made = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
            storage[key] = made
            return made
        }
    }

    private nonisolated static let regexCache = RegexCache()

    private nonisolated static func cachedRegex(
        _ pattern: String,
        options: NSRegularExpression.Options = [.caseInsensitive]
    ) -> NSRegularExpression? {
        regexCache.regex(pattern, options: options)
    }

    private enum DayPeriod: Sendable {
        case morning
        case noon
        case afternoon
        case evening
        /// "đêm": 1–5 giờ là rạng sáng, 6–11 giờ là buổi tối, 12 giờ là nửa đêm.
        case night
        case am
        case pm

        var defaultHour: Int {
            switch self {
            case .morning, .am: return 9
            case .noon: return 12
            case .afternoon: return 14
            case .evening, .night, .pm: return 19
            }
        }

        nonisolated func adjustHour(_ hour: Int) -> Int {
            switch self {
            case .evening:
                // "12 giờ tối" là nửa đêm, không phải trưa.
                if hour == 12 { return 0 }
                if (1...11).contains(hour) { return hour + 12 }
                return hour
            case .night:
                if hour == 12 { return 0 }
                if (6...11).contains(hour) { return hour + 12 }
                return hour
            case .afternoon, .pm:
                if (1...11).contains(hour) { return hour + 12 }
                return hour
            case .noon:
                if (1...2).contains(hour) { return hour + 12 }
                return hour
            case .morning, .am:
                if hour == 12 { return 0 }
                return hour
            }
        }
    }

    private struct TimeMatch {
        let hour: Int
        let minute: Int
        let period: DayPeriod?
        let range: Range<String.Index>
    }

    private struct DateMatch {
        enum Kind {
            case relativeDays(Int)
            case weekday(Int, nextWeek: Bool)
            /// Ngày dương lịch cụ thể; thiếu tháng/năm thì lấy lần kế tiếp còn ở phía trước.
            case calendarDate(day: Int, month: Int?, year: Int?)
            /// "sau 30 phút", "trong 2 tiếng nữa", "in 30 minutes".
            case afterMinutes(Int)
        }
        let kind: Kind
        let periodHint: DayPeriod?
        let range: Range<String.Index>
    }

    nonisolated static func parse(
        _ raw: String,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> ParsedNaturalTask {
        let normalized = raw
            .precomposedStringWithCanonicalMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            return ParsedNaturalTask(title: "", dueDate: nil, priority: 0)
        }

        var working = normalized
        let priority = extractPriority(from: &working)
        let titleBeforeDateTime = cleanTitle(working)

        // "sau 30 phút" / "in 2 hours" đi trước: "2 giờ" trong đó không được hiểu thành 2h.
        var dateMatch = extractDuration(from: working)
        if let dm = dateMatch {
            working.replaceSubrange(dm.range, with: " ")
        }
        var timeMatch: TimeMatch?
        var isExactMoment = false
        if case .afterMinutes = dateMatch?.kind { isExactMoment = true }
        if !isExactMoment {
            timeMatch = extractTime(from: working)
            if let tm = timeMatch {
                // Giữ dấu để biết chữ nào đứng sát giờ ("sat 9am", "họp mai 9h"); xoá khỏi tiêu đề ở cuối.
                working.replaceSubrange(tm.range, with: Self.timeMark)
            }
            if dateMatch == nil {
                dateMatch = extractDate(from: working, hasTime: timeMatch != nil)
                if let dm = dateMatch {
                    working.replaceSubrange(dm.range, with: " ")
                }
            }
        }
        working = working.replacingOccurrences(of: Self.timeMark, with: " ")

        let dueDate = resolveDueDate(
            timeMatch: timeMatch,
            dateMatch: dateMatch,
            now: now,
            calendar: calendar
        )

        var cleanedTitle = cleanTitle(working)
        if cleanedTitle.isEmpty {
            cleanedTitle = titleBeforeDateTime.isEmpty ? normalized : titleBeforeDateTime
        }

        let hasTime = timeMatch != nil || isExactMoment || dateMatch?.periodHint != nil
        return ParsedNaturalTask(title: cleanedTitle, dueDate: dueDate, priority: priority, hasTime: hasTime)
    }

    // MARK: Priority Extraction

    private nonisolated static func extractPriority(from text: inout String) -> Int {
        // Standalone priority token (e.g. " !!! " or leading "!! ") or trailing suffix ("tomorrow!!")
        let patterns = [
            #"(?:^|(?<=\s))(!{1,3})(?=\s|$)"#,
            #"(!{1,3})\s*$"#,
        ]
        for pattern in patterns {
            guard let regex = cachedRegex(pattern, options: []) else { continue }
            let nsRange = NSRange(text.startIndex..., in: text)
            let matches = regex.matches(in: text, options: [], range: nsRange)
            if let last = matches.last, let tokenRange = Range(last.range(at: 1), in: text) {
                let count = text[tokenRange].count
                text.replaceSubrange(tokenRange, with: " ")
                switch count {
                case 3...: return 1
                case 2: return 5
                case 1: return 9
                default: return 0
                }
            }
        }
        return 0
    }

    // MARK: Time Extraction

    private nonisolated static func extractTime(from text: String) -> TimeMatch? {
        // 1. Vietnamese period BEFORE time: "tối 9h", "sáng 8h30", "chiều 2:30", "trưa 12 giờ"
        let periodBeforePattern = #"(?<![\p{L}\d])(?:(?:vào\s+)?lúc\s+)?(sáng\s+sớm|sang\s+som|sáng|sang|trưa|trua|chiều|chieu|tối|toi|đêm|dem)\s+(?:lúc\s+)?(\d{1,2})(?:(?:\s*(?:giờ|gio)\s*([0-5]?\d)?(?:\s*(?:phút|phut|p))?)|(?:h([0-5]?\d)?)|(?::([0-5]\d)))(?![\p{L}\d:])"#
        if let m = firstMatch(pattern: periodBeforePattern, in: text) {
            let periodStr = group(1, in: m, text: text)
            if let hour = Int(group(2, in: m, text: text) ?? ""), (0...23).contains(hour) {
                let minStr = group(3, in: m, text: text) ?? group(4, in: m, text: text) ?? group(5, in: m, text: text)
                let minute = minStr.flatMap(Int.init) ?? 0
                if (0...59).contains(minute), let fullRange = Range(m.range, in: text) {
                    let period = parsePeriod(periodStr)
                    let adjusted = period?.adjustHour(hour) ?? hour
                    return TimeMatch(hour: adjusted, minute: minute, period: period, range: fullRange)
                }
            }
        }

        // 2. Vietnamese "giờ" format: "9 giờ tối", "9 giờ 30 sáng", "14 giờ 15", "lúc 8 giờ"
        let gioPattern = #"(?<![\p{L}\d])(?:(?:vào\s+)?lúc\s+|at\s+)?(\d{1,2})\s*(?:giờ|gio)(?:\s*([0-5]?\d)(?:\s*(?:phút|phut|p))?)?(?:\s*(sáng\s+sớm|sang\s+som|sáng|sang|trưa|trua|chiều|chieu|tối|toi|đêm|dem|am|pm))?(?![\p{L}\d])"#
        if let m = firstMatch(pattern: gioPattern, in: text) {
            if let hour = Int(group(1, in: m, text: text) ?? ""), (0...23).contains(hour) {
                let minute = group(2, in: m, text: text).flatMap(Int.init) ?? 0
                let periodStr = group(3, in: m, text: text)
                if (0...59).contains(minute), let fullRange = Range(m.range, in: text) {
                    let period = parsePeriod(periodStr)
                    let adjusted = period?.adjustHour(hour) ?? hour
                    return TimeMatch(hour: adjusted, minute: minute, period: period, range: fullRange)
                }
            }
        }

        // 3. Compact "h" format: "9h30 tối", "9h sáng", "14h30", "lúc 8h"
        let hPattern = #"(?<![\p{L}\d])(?:(?:vào\s+)?lúc\s+|at\s+)?(\d{1,2})h([0-5]?\d)?(?:\s*(sáng\s+sớm|sang\s+som|sáng|sang|trưa|trua|chiều|chieu|tối|toi|đêm|dem|am|pm))?(?![\p{L}\d])"#
        if let m = firstMatch(pattern: hPattern, in: text) {
            if let hour = Int(group(1, in: m, text: text) ?? ""), (0...23).contains(hour) {
                let minute = group(2, in: m, text: text).flatMap(Int.init) ?? 0
                let periodStr = group(3, in: m, text: text)
                if (0...59).contains(minute), let fullRange = Range(m.range, in: text) {
                    let period = parsePeriod(periodStr)
                    let adjusted = period?.adjustHour(hour) ?? hour
                    return TimeMatch(hour: adjusted, minute: minute, period: period, range: fullRange)
                }
            }
        }

        // 4. Colon time format: "14:30", "9:30 pm", "3:15am", "at 9:00", "lúc 9:00 tối"
        let colonPattern = #"(?<![\p{L}\d:])(?:(?:vào\s+)?lúc\s+|at\s+)?(\d{1,2}):([0-5]\d)(?:\s*(am|pm|a\.m\.|p\.m\.|sáng\s+sớm|sang\s+som|sáng|sang|trưa|trua|chiều|chieu|tối|toi|đêm|dem))?(?![\p{L}\d:])"#
        if let m = firstMatch(pattern: colonPattern, in: text) {
            if let hour = Int(group(1, in: m, text: text) ?? ""),
               let minute = Int(group(2, in: m, text: text) ?? ""),
               (0...23).contains(hour), (0...59).contains(minute),
               let fullRange = Range(m.range, in: text) {
                let periodStr = group(3, in: m, text: text)
                let period = parsePeriod(periodStr)
                if (period == .am || period == .pm) && !(1...12).contains(hour) {
                    return nil
                }
                let adjusted = period?.adjustHour(hour) ?? hour
                return TimeMatch(hour: adjusted, minute: minute, period: period, range: fullRange)
            }
        }

        // 5. English compact AM/PM: "9pm", "9 pm", "at 8am"
        let ampmPattern = #"(?<![\p{L}\d])(?:at\s+|(?:vào\s+)?lúc\s+)?(\d{1,2})\s*(am|pm|a\.m\.|p\.m\.)(?![\p{L}\d])"#
        if let m = firstMatch(pattern: ampmPattern, in: text) {
            if let hour = Int(group(1, in: m, text: text) ?? ""),
               (1...12).contains(hour),
               let fullRange = Range(m.range, in: text) {
                let periodStr = group(2, in: m, text: text)
                let period = parsePeriod(periodStr)
                let adjusted = period?.adjustHour(hour) ?? hour
                return TimeMatch(hour: adjusted, minute: 0, period: period, range: fullRange)
            }
        }

        return nil
    }

    // MARK: Date Extraction

    /// Dấu thay chỗ cho giờ đã bóc ra khỏi câu; không phải chữ/số nên không làm hỏng các mẫu regex bên dưới.
    private nonisolated static let timeMark = "\u{E000}"

    private nonisolated static func extractDate(from text: String, hasTime: Bool) -> DateMatch? {
        // 1. Relative multi-word & single-word days (longest first)
        let relativeBeforeMai: [(String, Int, DayPeriod?)] = [
            (#"(?<![\p{L}\d])(?:vào\s+)?(sáng|sang|trưa|trua|chiều|chieu|tối|toi|đêm|dem)\s+(?:ngày\s+kia|ngay\s+kia|ngày\s+mốt|ngay\s+mot|mốt)(?![\p{L}\d])"#, 2, nil),
            (#"(?<![\p{L}\d])(?:vào\s+)?(?:ngày\s+kia|ngay\s+kia|ngày\s+mốt|ngay\s+mot|mốt)(?![\p{L}\d])"#, 2, nil),
            (#"(?<![\p{L}\d])(?:on\s+)?day\s+after\s+tomorrow(?![\p{L}\d])"#, 2, nil),
            (#"(?<![\p{L}\d])(?:vào\s+)?(sáng|sang|trưa|trua|chiều|chieu|tối|toi|đêm|dem)\s+(?:ngày\s+mai|ngay\s+mai|mai)(?![\p{L}\d])"#, 1, nil),
            (#"(?<![\p{L}\d])(?:vào\s+)?(?:ngày\s+mai|ngay\s+mai)(?![\p{L}\d])"#, 1, nil),
        ]
        var relativeAfterMai: [(String, Int, DayPeriod?)] = [
            (#"(?<![\p{L}\d])(?:on\s+)?(?:tomorrow|tmrw|tmr)(?![\p{L}\d])"#, 1, nil),
            (#"(?<![\p{L}\d])(?:vào\s+)?(sáng|sang|trưa|trua|chiều|chieu|tối|toi|đêm|dem)\s+(?:hôm\s+nay|hom\s+nay|nay)(?![\p{L}\d])"#, 0, nil),
            (#"(?<![\p{L}\d])(?:vào\s+)?(?:hôm\s+nay|hom\s+nay)(?![\p{L}\d])"#, 0, nil),
            (#"(?<![\p{L}\d])tonight(?![\p{L}\d])"#, 0, .evening),
            (#"(?<![\p{L}\d])today(?![\p{L}\d])"#, 0, nil),
        ]
        if hasTime {
            relativeAfterMai.append((#"(?<![\p{L}\d])(?:vào\s+)?nay(?![\p{L}\d])"#, 0, nil))
        }

        if let m = firstRelative(relativeBeforeMai, in: text) { return m }
        if let m = bareMaiMatch(in: text) { return m }
        if let m = firstRelative(relativeAfterMai, in: text) { return m }

        // 2. Ngày cụ thể: "25/12", "05/01/2027", "20 tháng 12", "ngày 20"
        if let m = extractCalendarDate(from: text, hasTime: hasTime) { return m }

        // 3. Vietnamese weekdays: "thứ 2".."thứ 7", "T2".."T7", "chủ nhật" / "cn"
        let viWeekdayPattern = #"(?<![\p{L}\d])(?:vào\s+)?(?:(sáng|sang|trưa|trua|chiều|chieu|tối|toi|đêm|dem)\s+)?(?:(thứ|thu)\s*(2|hai|3|ba|4|tư|tu|bốn|bon|5|năm|nam|6|sáu|sau|7|bảy|bay)|t([2-7])|(chủ\s*nhật|chu\s*nhat|cn))(?:\s*(tuần\s*sau|tuan\s*sau|tới|toi))?(?![\p{L}\d])"#
        if let regex = cachedRegex(viWeekdayPattern) {
            for m in regex.matches(in: text, options: [], range: NSRange(text.startIndex..., in: text)) {
                guard let range = Range(m.range, in: text) else { continue }
                // "thu 5 triệu tiền nhà" là tiền thu vào, không phải thứ Năm.
                if group(2, in: m, text: text)?.lowercased() == "thu" {
                    let rest = String(text[..<range.lowerBound]) + " " + String(text[range.upperBound...])
                    if hasVietnameseDiacritics(rest) || moneyUnitFollows(text, after: range) { continue }
                }
                let period = parsePeriod(group(1, in: m, text: text))
                let nextWeek = group(6, in: m, text: text)?.lowercased().contains("sau") == true
                if let token = (group(3, in: m, text: text) ?? group(4, in: m, text: text))?.lowercased(),
                   let weekday = vietnameseWeekday(from: token) {
                    return DateMatch(kind: .weekday(weekday, nextWeek: nextWeek), periodHint: period, range: range)
                }
                if group(5, in: m, text: text) != nil {
                    return DateMatch(kind: .weekday(1, nextWeek: nextWeek), periodHint: period, range: range)
                }
            }
        }

        // 4. English weekdays: "monday".."sunday", "mon".."sun"
        let enWeekdayPattern = #"(?<![\p{L}\d])(?:(on|next|this)\s+)?(monday|mon|tuesday|tues|tue|wednesday|wed|thursday|thurs|thur|thu|friday|fri|saturday|sat|sunday|sun)(?![\p{L}\d])"#
        if let regex = cachedRegex(enWeekdayPattern) {
            let fullNames: Set<String> = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
            for m in regex.matches(in: text, options: [], range: NSRange(text.startIndex..., in: text)) {
                guard let range = Range(m.range, in: text),
                      let dayToken = group(2, in: m, text: text)?.lowercased(),
                      let weekday = englishWeekday(from: dayToken) else { continue }
                let prefix = group(1, in: m, text: text)?.lowercased()
                if !fullNames.contains(dayToken), prefix == nil {
                    // Tên viết tắt ("sun", "sat", "thu") trùng chữ thường gặp: cần "on/next/this", giờ ngay cạnh, hoặc đứng đầu câu.
                    guard isNextToTime(range, in: text) || isAtStart(range, in: text) else { continue }
                    if dayToken == "thu" {
                        let rest = String(text[..<range.lowerBound]) + " " + String(text[range.upperBound...])
                        if hasVietnameseDiacritics(rest) || startsWithNumber(text, after: range) { continue }
                    }
                }
                return DateMatch(kind: .weekday(weekday, nextWeek: prefix == "next"), periodHint: nil, range: range)
            }
        }

        return nil
    }

    private nonisolated static func firstRelative(_ patterns: [(String, Int, DayPeriod?)], in text: String) -> DateMatch? {
        for (pattern, offset, fixedPeriod) in patterns {
            if let m = firstMatch(pattern: pattern, in: text), let range = Range(m.range, in: text) {
                let capturedPeriod = m.numberOfRanges > 1 ? parsePeriod(group(1, in: m, text: text)) : nil
                return DateMatch(
                    kind: .relativeDays(offset),
                    periodHint: fixedPeriod ?? capturedPeriod,
                    range: range
                )
            }
        }
        return nil
    }

    // MARK: "mai" (ngày mai hay tên người / hoa mai)

    private nonisolated static let notDateBeforeMai: Set<String> = [
        "chị", "chi", "anh", "em", "cô", "co", "chú", "chu", "bác", "bac", "bạn", "ban", "bé", "be",
        "cho", "với", "voi", "gặp", "gap", "hoa", "cây", "cay", "tên", "ten",
    ]

    /// "mai" trơ trọi chỉ là ngày mai khi đứng đầu câu, cuối câu hoặc sát giờ; sau chị/anh/cho/hoa… hay viết hoa giữa câu là tên.
    private nonisolated static func bareMaiMatch(in text: String) -> DateMatch? {
        guard let regex = cachedRegex(#"(?<![\p{L}\d])mai(?![\p{L}\d])"#) else {
            return nil
        }
        for m in regex.matches(in: text, options: [], range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(m.range, in: text) else { continue }
            let atStart = isAtStart(range, in: text)
            guard atStart || isAtEnd(range, in: text) || isNextToTime(range, in: text) else { continue }
            if let previous = previousWord(before: range.lowerBound, in: text), notDateBeforeMai.contains(previous) { continue }
            if !atStart, text[range].first?.isUppercase == true { continue }
            return DateMatch(kind: .relativeDays(1), periodHint: nil, range: range)
        }
        return nil
    }

    // MARK: Ngày cụ thể (dd/MM, ngày N, N tháng M)

    /// Đơn vị/từ đo lường: "1/2 thìa", "ngày 3 lần", "3/4 kg" là số lượng chứ không phải ngày.
    private nonisolated static let quantityUnits: Set<String> = [
        "thìa", "thia", "muỗng", "muong", "cái", "cai", "quả", "qua", "trái", "trai", "củ", "cu", "chén", "chen",
        "bát", "bat", "tô", "ly", "lon", "hộp", "hop", "gói", "goi", "miếng", "mieng", "lát", "lat", "phần", "phan",
        "lít", "lit", "gam", "gram", "người", "nguoi", "viên", "vien", "lần", "lan", "chai", "lọ", "túi", "tui",
        "con", "bó", "bữa", "bua", "cuốn", "quyển", "trang", "tờ", "tập", "ký", "kí", "lạng", "tấn", "tạ", "yến",
        "tiếng", "tieng", "phút", "phut", "giờ", "gio", "bài", "câu", "mục", "điểm", "đồng",
        "kg", "g", "mg", "l", "ml", "cup", "cups", "tsp", "tbsp", "teaspoon", "teaspoons", "tablespoon", "tablespoons",
        "spoon", "spoons", "slice", "slices", "piece", "pieces", "pcs", "pc", "lb", "lbs", "oz", "cm", "mm", "m", "km",
        "inch", "inches", "hour", "hours", "hr", "hrs", "min", "mins", "minute", "minutes", "day", "days", "week",
        "weeks", "month", "months", "year", "years", "times", "x",
    ]

    /// Từ đứng trước "a/b" cho thấy đó là số thứ tự / tỉ lệ ("chương 3/5", "câu 2/10").
    private nonisolated static let countingWords: Set<String> = [
        "chương", "chuong", "bài", "bai", "câu", "cau", "trang", "phần", "phan", "tập", "tap", "mục", "muc",
        "tầng", "tang", "phòng", "phong", "lớp", "lop", "kỳ", "ky", "hạng", "hang", "số", "so", "bước", "buoc",
        "chapter", "page", "part", "step", "lesson", "question", "level", "floor", "room", "no", "no.",
    ]

    private nonisolated static func extractCalendarDate(from text: String, hasTime: Bool) -> DateMatch? {
        // (mẫu, nhóm ngày, nhóm tháng, nhóm năm)
        let patterns: [(String, Int, Int?, Int?)] = [
            (#"(?<![\p{L}\d/])(?:(?:vào\s+)?(?:ngày|ngay)\s+)?(\d{1,2})\s+(?:tháng|thang)\s+(\d{1,2})(?:\s+(?:(?:năm|nam)\s+)?(\d{4}))?(?![\p{L}\d/])"#, 1, 2, 3),
            (#"(?<![\p{L}\d/])(?:(?:vào\s+)?(?:ngày|ngay)\s+|on\s+)?(\d{1,2})/(\d{1,2})(?:/(\d{4}|\d{2}))?(?![\p{L}\d/])"#, 1, 2, 3),
            (#"(?<![\p{L}\d/])(?:vào\s+)?(?:ngày|ngay)\s+(\d{1,2})(?![\p{L}\d/:])"#, 1, nil, nil),
        ]
        for (pattern, dayGroup, monthGroup, yearGroup) in patterns {
            guard let regex = cachedRegex(pattern) else { continue }
            for m in regex.matches(in: text, options: [], range: NSRange(text.startIndex..., in: text)) {
                guard let range = Range(m.range, in: text),
                      let day = group(dayGroup, in: m, text: text).flatMap(Int.init),
                      (1...31).contains(day) else { continue }
                var month: Int?
                if let monthGroup {
                    guard let mo = group(monthGroup, in: m, text: text).flatMap(Int.init),
                          (1...12).contains(mo), day <= maxDay(inMonth: mo) else { continue }
                    month = mo
                }
                var year: Int?
                if let yearGroup, let raw = group(yearGroup, in: m, text: text), let y = Int(raw) {
                    let full = raw.count == 2 ? 2000 + y : y
                    guard (1970...2200).contains(full) else { continue }
                    year = full
                }
                if quantityUnitFollows(text, after: range) { continue }
                // "chương 3/5", "bài 2/10", "tầng 4/12": số thứ tự hoặc phân số, không phải ngày.
                if monthGroup != nil, !text[range].contains(where: \.isLetter),
                   let previous = previousWord(before: range.lowerBound, in: text),
                   countingWords.contains(previous) { continue }
                // "mỗi ngày 5": không phải ngày 5 của tháng.
                if monthGroup == nil, let previous = previousWord(before: range.lowerBound, in: text),
                   ["mỗi", "moi", "mọi", "hàng", "hang", "hằng", "every", "each"].contains(previous) { continue }
                // "24/7" (cả ngày cả đêm) chỉ là 24 tháng 7 khi có năm hoặc giờ đi kèm.
                if !hasTime, text[range] == "24/7" { continue }
                if let year, let month, !isRealDate(day: day, month: month, year: year) { continue }
                return DateMatch(kind: .calendarDate(day: day, month: month, year: year), periodHint: nil, range: range)
            }
        }
        return nil
    }

    private nonisolated static func maxDay(inMonth month: Int) -> Int {
        switch month {
        case 2: return 29
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }

    private nonisolated static func isRealDate(day: Int, month: Int, year: Int) -> Bool {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        guard let date = gregorian.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) else { return false }
        let back = gregorian.dateComponents([.year, .month, .day], from: date)
        return back.year == year && back.month == month && back.day == day
    }

    // MARK: Khoảng thời gian ("sau 30 phút", "in 2 hours")

    private nonisolated static func extractDuration(from text: String) -> DateMatch? {
        let vi = #"(?<![\p{L}\d])(?:(sau|trong)\s+)?(\d{1,3})\s*(phút|phut|tiếng|tieng|giờ|gio|ngày|ngay|tuần|tuan)(?:\s+(nữa|nua))?(?![\p{L}\d])"#
        if let regex = cachedRegex(vi) {
            for m in regex.matches(in: text, options: [], range: NSRange(text.startIndex..., in: text)) {
                guard let range = Range(m.range, in: text),
                      let amount = group(2, in: m, text: text).flatMap(Int.init), amount > 0,
                      let unit = group(3, in: m, text: text)?.lowercased() else { continue }
                let lead = group(1, in: m, text: text)
                let tail = group(4, in: m, text: text) != nil
                guard lead != nil || tail else { continue }
                switch unit {
                case "phút", "phut":
                    return DateMatch(kind: .afterMinutes(amount), periodHint: nil, range: range)
                case "tiếng", "tieng":
                    return DateMatch(kind: .afterMinutes(amount * 60), periodHint: nil, range: range)
                case "giờ", "gio":
                    // "sau 9 giờ tối" là giờ trong ngày; chỉ "2 giờ nữa" mới là khoảng chờ.
                    guard tail else { continue }
                    return DateMatch(kind: .afterMinutes(amount * 60), periodHint: nil, range: range)
                case "ngày", "ngay":
                    return DateMatch(kind: .relativeDays(amount), periodHint: nil, range: range)
                default:
                    return DateMatch(kind: .relativeDays(amount * 7), periodHint: nil, range: range)
                }
            }
        }
        let en = #"(?<![\p{L}\d])in\s+(\d{1,3})\s*(minutes?|mins?|hours?|hrs?|days?|weeks?)(?![\p{L}\d])"#
        if let regex = cachedRegex(en),
           let m = regex.firstMatch(in: text, options: [], range: NSRange(text.startIndex..., in: text)),
           let range = Range(m.range, in: text),
           let amount = group(1, in: m, text: text).flatMap(Int.init), amount > 0,
           let unit = group(2, in: m, text: text)?.lowercased() {
            if unit.hasPrefix("min") { return DateMatch(kind: .afterMinutes(amount), periodHint: nil, range: range) }
            if unit.hasPrefix("h") { return DateMatch(kind: .afterMinutes(amount * 60), periodHint: nil, range: range) }
            if unit.hasPrefix("d") { return DateMatch(kind: .relativeDays(amount), periodHint: nil, range: range) }
            return DateMatch(kind: .relativeDays(amount * 7), periodHint: nil, range: range)
        }
        return nil
    }

    // MARK: Ngữ cảnh quanh một từ

    private nonisolated static func isAtStart(_ range: Range<String.Index>, in text: String) -> Bool {
        text[..<range.lowerBound].allSatisfy { $0.isWhitespace || $0.isPunctuation }
    }

    private nonisolated static func isAtEnd(_ range: Range<String.Index>, in text: String) -> Bool {
        text[range.upperBound...].allSatisfy { $0.isWhitespace || $0.isPunctuation }
    }

    /// Có dấu giờ liền kề (chỉ cách nhau khoảng trắng) ở trước hoặc sau không.
    private nonisolated static func isNextToTime(_ range: Range<String.Index>, in text: String) -> Bool {
        let mark = Character(timeMark)
        if let last = text[..<range.lowerBound].last(where: { !$0.isWhitespace }), last == mark { return true }
        if let first = text[range.upperBound...].first(where: { !$0.isWhitespace }), first == mark { return true }
        return false
    }

    private nonisolated static func previousWord(before index: String.Index, in text: String) -> String? {
        let head = text[..<index].reversed().drop(while: { $0.isWhitespace })
        let letters = head.prefix(while: { $0.isLetter })
        guard !letters.isEmpty else { return nil }
        return String(letters.reversed()).lowercased()
    }

    private nonisolated static func quantityUnitFollows(_ text: String, after range: Range<String.Index>) -> Bool {
        let tail = text[range.upperBound...].drop(while: { $0.isWhitespace })
        let word = tail.prefix(while: { $0.isLetter })
        guard !word.isEmpty else { return false }
        return quantityUnits.contains(String(word).lowercased())
    }

    private nonisolated static func startsWithNumber(_ text: String, after range: Range<String.Index>) -> Bool {
        text[range.upperBound...].first(where: { !$0.isWhitespace })?.isNumber == true
    }

    private nonisolated static func moneyUnitFollows(_ text: String, after range: Range<String.Index>) -> Bool {
        let tail = String(text[range.upperBound...])
        let pattern = #"^\s*(?:triệu|trieu|tr|nghìn|nghin|ngàn|k|đ|đồng|vnd|vnđ|usd|tỷ|củ|đô|chục|\$)(?![\p{L}])"#
        return firstMatch(pattern: pattern, in: tail) != nil
    }

    private nonisolated static let vietnameseOnlyLetters = CharacterSet(
        charactersIn: "àáảãạăằắẳẵặâầấẩẫậèéẻẽẹêềếểễệìíỉĩịòóỏõọôồốổỗộơờớởỡợùúủũụưừứửữựỳýỷỹỵđ"
    )

    private nonisolated static func hasVietnameseDiacritics(_ text: String) -> Bool {
        text.lowercased().unicodeScalars.contains { vietnameseOnlyLetters.contains($0) }
    }

    private nonisolated static func resolveDueDate(
        timeMatch: TimeMatch?,
        dateMatch: DateMatch?,
        now: Date,
        calendar: Calendar
    ) -> Date? {
        guard timeMatch != nil || dateMatch != nil else { return nil }

        // "sau 30 phút": tính thẳng từ bây giờ, bỏ giây cho gọn.
        if let dm = dateMatch, case .afterMinutes(let minutes) = dm.kind {
            guard let later = calendar.date(byAdding: .minute, value: minutes, to: now) else { return nil }
            return calendar.date(from: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: later))
        }

        // Resolve hour & minute
        let effectivePeriod = timeMatch?.period ?? dateMatch?.periodHint
        let resolvedHour: Int
        let resolvedMinute: Int

        if let tm = timeMatch {
            if tm.period == nil, let hint = dateMatch?.periodHint {
                resolvedHour = hint.adjustHour(tm.hour)
            } else {
                resolvedHour = tm.hour
            }
            resolvedMinute = tm.minute
        } else if let period = effectivePeriod {
            resolvedHour = period.defaultHour
            resolvedMinute = 0
        } else {
            resolvedHour = 9
            resolvedMinute = 0
        }

        // "12h đêm mai" / "tối nay 12h" / "2h đêm mai": nửa đêm hay rạng sáng sau ngày đã nói, tức ngày kế tiếp.
        let afterMidnight = (effectivePeriod == .evening && resolvedHour == 0) || (effectivePeriod == .night && resolvedHour <= 5)
        let extraDay = afterMidnight ? 1 : 0

        // Resolve target calendar day
        let todayStart = calendar.startOfDay(for: now)
        let targetDay: Date

        if let dm = dateMatch {
            switch dm.kind {
            case .afterMinutes:
                return nil
            case .calendarDate(let day, let month, let year):
                return resolveCalendarDate(
                    day: day, month: month, year: year,
                    hour: resolvedHour, minute: resolvedMinute, extraDay: extraDay,
                    hasTime: timeMatch != nil, now: now, calendar: calendar
                )
            case .relativeDays(let offset):
                var shift = extraDay
                // "2h đêm nay" gõ lúc 00:30: 2h sáng hôm nay vẫn còn tới, không phải 2h sáng mai.
                if offset == 0, effectivePeriod == .night, (1...5).contains(resolvedHour),
                   let today = calendar.date(bySettingHour: resolvedHour, minute: resolvedMinute, second: 0, of: todayStart),
                   today > now {
                    shift = 0
                }
                targetDay = calendar.date(byAdding: .day, value: offset + shift, to: todayStart) ?? todayStart
            case .weekday(let targetWeekday, let nextWeek):
                let currentWeekday = calendar.component(.weekday, from: now)
                var delta = (targetWeekday - currentWeekday + 7) % 7
                if nextWeek {
                    let isoNow = currentWeekday == 1 ? 7 : (currentWeekday - 1)
                    let isoTarget = targetWeekday == 1 ? 7 : (targetWeekday - 1)
                    delta = 7 - isoNow + isoTarget
                } else if delta == 0 {
                    // Same weekday: if the candidate time on today already passed (or no time given), advance to next week.
                    let dayStart = calendar.date(byAdding: .day, value: extraDay, to: todayStart) ?? todayStart
                    let candidateToday = calendar.date(bySettingHour: resolvedHour, minute: resolvedMinute, second: 0, of: dayStart)
                    if timeMatch == nil || (candidateToday ?? now) <= now {
                        delta = 7
                    }
                }
                targetDay = calendar.date(byAdding: .day, value: delta + extraDay, to: todayStart) ?? todayStart
            }
            return calendar.date(bySettingHour: resolvedHour, minute: resolvedMinute, second: 0, of: targetDay)
        } else {
            // Time only without explicit date: schedule today, or tomorrow if already passed
            guard let todayCandidate = calendar.date(bySettingHour: resolvedHour, minute: resolvedMinute, second: 0, of: todayStart) else {
                return nil
            }
            if todayCandidate <= now {
                let tomorrowStart = calendar.date(byAdding: .day, value: 1, to: todayStart) ?? todayStart
                return calendar.date(bySettingHour: resolvedHour, minute: resolvedMinute, second: 0, of: tomorrowStart)
            }
            return todayCandidate
        }
    }

    /// Ngày/tháng/năm thiếu hoặc đã qua thì lấy lần kế tiếp (sang tháng, sang năm); ngày không có thật (30/2) thì bỏ qua tháng đó.
    private nonisolated static func resolveCalendarDate(
        day: Int,
        month: Int?,
        year: Int?,
        hour: Int,
        minute: Int,
        extraDay: Int,
        hasTime: Bool,
        now: Date,
        calendar: Calendar
    ) -> Date? {
        let todayStart = calendar.startOfDay(for: now)
        func build(_ y: Int, _ m: Int) -> Date? {
            let comps = DateComponents(year: y, month: m, day: day, hour: hour, minute: minute, second: 0)
            guard let date = calendar.date(from: comps) else { return nil }
            let back = calendar.dateComponents([.year, .month, .day], from: date)
            guard back.year == y && back.month == m && back.day == day else { return nil }
            return calendar.date(byAdding: .day, value: extraDay, to: date)
        }
        // Có giờ thì so cả giờ; chỉ có ngày thì hôm nay vẫn còn hiệu lực.
        func isPast(_ date: Date) -> Bool {
            hasTime ? date <= now : calendar.startOfDay(for: date) < todayStart
        }
        let nowYear = calendar.component(.year, from: now)
        let nowMonth = calendar.component(.month, from: now)

        if let year {
            return build(year, month ?? nowMonth)
        }
        if let month {
            for y in nowYear...(nowYear + 8) {
                if let date = build(y, month), !isPast(date) { return date }
            }
            return nil
        }
        for offset in 0..<14 {
            let index = (nowMonth - 1) + offset
            if let date = build(nowYear + index / 12, index % 12 + 1), !isPast(date) { return date }
        }
        return nil
    }

    // MARK: Parser Helpers

    private nonisolated static func parsePeriod(_ raw: String?) -> DayPeriod? {
        guard let s = raw?.lowercased() else { return nil }
        // "sáng sớm" (có thể nhiều dấu cách) cũng là buổi sáng.
        if s.hasPrefix("sáng") || s.hasPrefix("sang") { return .morning }
        switch s {
        case "trưa", "trua": return .noon
        case "chiều", "chieu": return .afternoon
        case "tối", "toi": return .evening
        case "đêm", "dem": return .night
        case "am", "a.m.": return .am
        case "pm", "p.m.": return .pm
        default: return nil
        }
    }

    private nonisolated static func vietnameseWeekday(from token: String) -> Int? {
        switch token {
        case "2", "hai": return 2
        case "3", "ba": return 3
        case "4", "tư", "tu", "bốn", "bon": return 4
        case "5", "năm", "nam": return 5
        case "6", "sáu", "sau": return 6
        case "7", "bảy", "bay": return 7
        default: return nil
        }
    }

    private nonisolated static func englishWeekday(from token: String) -> Int? {
        switch token {
        case "sunday", "sun": return 1
        case "monday", "mon": return 2
        case "tuesday", "tue", "tues": return 3
        case "wednesday", "wed": return 4
        case "thursday", "thu", "thur", "thurs": return 5
        case "friday", "fri": return 6
        case "saturday", "sat": return 7
        default: return nil
        }
    }

    private nonisolated static func firstMatch(pattern: String, in text: String) -> NSTextCheckingResult? {
        guard let regex = cachedRegex(pattern) else {
            return nil
        }
        let range = NSRange(text.startIndex..., in: text)
        return regex.firstMatch(in: text, options: [], range: range)
    }

    private nonisolated static func group(_ index: Int, in match: NSTextCheckingResult, text: String) -> String? {
        guard index < match.numberOfRanges else { return nil }
        let r = match.range(at: index)
        guard r.location != NSNotFound, let swiftRange = Range(r, in: text) else { return nil }
        return String(text[swiftRange])
    }

    private nonisolated static func cleanTitle(_ text: String) -> String {
        var s = text
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip trailing orphaned connectors left behind after removing date/time phrases
        let trailingConnectors = cachedRegex(#"(?:^|\s+)(?:vào\s+lúc|vào|lúc|at|on|by)\s*$"#)
        if let regex = trailingConnectors {
            for _ in 0..<2 {
                let nsRange = NSRange(s.startIndex..., in: s)
                let next = regex.stringByReplacingMatches(in: s, options: [], range: nsRange, withTemplate: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if next == s { break }
                s = next
            }
        }

        let trimPunct = CharacterSet(charactersIn: ",-–—:;")
        s = s.trimmingCharacters(in: trimPunct).trimmingCharacters(in: .whitespacesAndNewlines)
        return s
    }
}

// MARK: - EventKit Store & Meeting Alert Scheduler

@MainActor
final class CalendarReminderStore: ObservableObject {
    static let shared = CalendarReminderStore()

    private enum DefaultsKey {
        nonisolated static let hideAllDay = "calHideAllDay"
        nonisolated static let excludedIDs = "calExcludedIDs"
        nonisolated static let alertsEnabled = "calMeetingAlertsEnabled"
        nonisolated static let alertLeadMin = "calMeetingAlertLeadMin"
    }

    private final class EventStoreBox: @unchecked Sendable {
        let store = EKEventStore()
    }

    // One long-lived EKEventStore instance, serialized on workQueue for background reads/writes.
    private nonisolated let eventStoreBox = EventStoreBox()
    private nonisolated var eventStore: EKEventStore { eventStoreBox.store }
    private nonisolated let workQueue = DispatchQueue(label: "com.hungnguyen719.supernotch.eventkit", qos: .userInitiated)

    @Published var hideAllDayEvents: Bool {
        didSet {
            UserDefaults.standard.set(hideAllDayEvents, forKey: DefaultsKey.hideAllDay)
        }
    }

    @Published var excludedCalendarIDs: Set<String> {
        didSet {
            UserDefaults.standard.set(Array(excludedCalendarIDs), forKey: DefaultsKey.excludedIDs)
            scheduleNextMeetingAlert()
            scheduleCompactBoundaryTimer()
        }
    }

    @Published var meetingAlertsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(meetingAlertsEnabled, forKey: DefaultsKey.alertsEnabled)
            scheduleNextMeetingAlert()
        }
    }

    @Published var meetingAlertLeadMinutes: Int {
        didSet {
            let clamped = max(1, min(30, meetingAlertLeadMinutes))
            if clamped != meetingAlertLeadMinutes {
                meetingAlertLeadMinutes = clamped
                return
            }
            UserDefaults.standard.set(clamped, forKey: DefaultsKey.alertLeadMin)
            scheduleNextMeetingAlert()
        }
    }

    @Published private(set) var eventAuth: EKAuthorizationStatus
    @Published private(set) var reminderAuth: EKAuthorizationStatus
    @Published private(set) var events: [CalendarEventItem] = []
    @Published private(set) var reminders: [ReminderItem] = []
    @Published private(set) var calendars: [CalendarSourceSummary] = []
    @Published var statusMessage: String? = nil
    @Published private(set) var isLoading = false

    var onMeetingAlert: ((CalendarEventItem) -> Void)?

    private var isSetup = false
    private var observers: [NSObjectProtocol] = []
    private var wakeObserver: NSObjectProtocol?
    private var debounceWorkItem: DispatchWorkItem?
    private let statusClear = ClearLater()
    private var meetingAlertTimer: Timer?
    private var compactBoundaryTimer: Timer?
    private var refreshGeneration = 0

    private var dismissedMeetingIDs: Set<String> = []
    private var alertedMeetingIDs: Set<String> = []
    private var snoozedUntil: [String: Date] = [:]

    private init() {
        let ud = UserDefaults.standard
        hideAllDayEvents = ud.bool(forKey: DefaultsKey.hideAllDay)
        excludedCalendarIDs = Set(ud.stringArray(forKey: DefaultsKey.excludedIDs) ?? [])
        meetingAlertsEnabled = (ud.object(forKey: DefaultsKey.alertsEnabled) as? Bool) ?? true
        let savedLead = (ud.object(forKey: DefaultsKey.alertLeadMin) as? Int) ?? 3
        meetingAlertLeadMinutes = max(1, min(30, savedLead))
        eventAuth = EKEventStore.authorizationStatus(for: .event)
        reminderAuth = EKEventStore.authorizationStatus(for: .reminder)
    }

    // MARK: Computed Views

    private var visibleEvents: [CalendarEventItem] {
        events.filter { ev in
            if excludedCalendarIDs.contains(ev.calendarID) { return false }
            if hideAllDayEvents && ev.isAllDay { return false }
            return true
        }
    }

    var todayEvents: [CalendarEventItem] {
        let cal = Calendar.current
        let startOfToday = cal.startOfDay(for: Date())
        guard let endOfToday = cal.date(byAdding: .day, value: 1, to: startOfToday) else { return [] }
        return visibleEvents.filter { ev in
            if ev.startDate == ev.endDate {
                return ev.startDate >= startOfToday && ev.startDate < endOfToday
            }
            return ev.startDate < endOfToday && ev.endDate > startOfToday
        }
    }

    var upcomingEvents: [CalendarEventItem] {
        let now = Date()
        let cal = Calendar.current
        let startOfToday = cal.startOfDay(for: now)
        let horizon = now.addingTimeInterval(7 * 24 * 3600)
        return visibleEvents.filter { ev in
            if ev.isAllDay {
                return ev.endDate > startOfToday && ev.startDate <= horizon
            }
            return ev.endDate > now && ev.startDate <= horizon
        }
    }

    var nextUpcomingMeeting: CalendarEventItem? {
        let now = Date()
        let horizon = now.addingTimeInterval(60 * 60)
        return events
            .filter { ev in
                !ev.isAllDay
                    && !excludedCalendarIDs.contains(ev.calendarID)
                    && ev.endDate > now
                    && ev.startDate <= horizon
            }
            .sorted { lhs, rhs in
                if lhs.startDate != rhs.startDate { return lhs.startDate < rhs.startDate }
                return (lhs.meetingURL != nil) && (rhs.meetingURL == nil)
            }
            .first
    }

    var compactMeetingEvent: CalendarEventItem? {
        let now = Date()
        return events
            .filter { ev in
                guard !ev.isAllDay,
                      !excludedCalendarIDs.contains(ev.calendarID),
                      !dismissedMeetingIDs.contains(ev.id),
                      ev.endDate > now else {
                    return false
                }
                let secondsUntil = ev.startDate.timeIntervalSince(now)
                return secondsUntil <= 15 * 60 && secondsUntil >= -5 * 60
            }
            .sorted { lhs, rhs in
                if lhs.startDate != rhs.startDate { return lhs.startDate < rhs.startDate }
                return (lhs.meetingURL != nil) && (rhs.meetingURL == nil)
            }
            .first
    }

    // MARK: Lifecycle

    /// Đang theo dõi lịch (đã `setup()`, chưa `stop()`). Khối Ghi chú & Lịch tắt thì false: không báo họp, không hẹn giờ.
    var isRunning: Bool { isSetup }

    /// Gọi lại khi đang chạy thì không làm gì. Khối Ghi chú & Lịch đang tắt thì không gắn gì cả.
    func setup() {
        guard !isSetup, FeatureCenter.shared.isEnabled(.notes) else { return }
        isSetup = true
        syncAuthStatus()

        let storeObserver = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged,
            object: eventStore,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.scheduleDebouncedRefresh()
            }
        }
        observers.append(storeObserver)

        let dayObserver = NotificationCenter.default.addObserver(
            forName: .NSCalendarDayChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refresh()
            }
        }
        observers.append(dayObserver)

        let activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let prevEvent = self.eventAuth
                let prevReminder = self.reminderAuth
                self.syncAuthStatus()
                if self.eventAuth != prevEvent || self.reminderAuth != prevReminder {
                    if self.eventAuth == .fullAccess || self.reminderAuth == .fullAccess {
                        self.resetStoreAndRefresh()
                    } else {
                        self.refresh()
                    }
                }
            }
        }
        observers.append(activeObserver)

        // Máy ngủ dậy: hẹn giờ cũ đã lệch (đồng hồ hẹn giờ không chạy lúc ngủ) → tính lại ngay rồi tải lại lịch.
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.scheduleNextMeetingAlert()
                self.scheduleCompactBoundaryTimer()
                self.refresh()
            }
        }

        refresh()
    }

    func stop() {
        for token in observers {
            NotificationCenter.default.removeObserver(token)
        }
        observers.removeAll()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        statusClear.cancel()
        meetingAlertTimer?.invalidate()
        meetingAlertTimer = nil
        compactBoundaryTimer?.invalidate()
        compactBoundaryTimer = nil
        // Lượt tải lịch còn đang chạy sẽ về muộn: đổi số thứ tự để nó bị bỏ (không hẹn lại giờ báo họp).
        refreshGeneration += 1
        isLoading = false
        isSetup = false
    }

    private func syncAuthStatus() {
        eventAuth = EKEventStore.authorizationStatus(for: .event)
        reminderAuth = EKEventStore.authorizationStatus(for: .reminder)
    }

    private func scheduleDebouncedRefresh() {
        debounceWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.refresh()
            }
        }
        debounceWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: item)
    }

    private func setTransientStatus(_ message: String, seconds: TimeInterval = 3.0) {
        statusClear.show(message, on: self, \.statusMessage, for: seconds)
    }

    // MARK: Permissions

    func requestCalendarAccess() {
        syncAuthStatus()
        if eventAuth == .denied || eventAuth == .restricted {
            PermissionCenter.shared.openSettings(for: .calendar, collapseNotch: true)
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let granted = try await self.eventStore.requestFullAccessToEvents()
                PermissionCenter.shared.refresh()
                if granted || EKEventStore.authorizationStatus(for: .event) == .fullAccess {
                    self.resetStoreAndRefresh()
                } else {
                    self.syncAuthStatus()
                    self.setTransientStatus(L("Chưa được cấp quyền Lịch", "Calendar access not granted"))
                }
            } catch {
                self.syncAuthStatus()
                self.setTransientStatus(L("Không thể yêu cầu quyền Lịch", "Could not request Calendar access"))
            }
        }
    }

    func requestRemindersAccess() {
        syncAuthStatus()
        if reminderAuth == .denied || reminderAuth == .restricted {
            PermissionCenter.shared.openSettings(for: .reminders, collapseNotch: true)
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let granted = try await self.eventStore.requestFullAccessToReminders()
                PermissionCenter.shared.refresh()
                if granted || EKEventStore.authorizationStatus(for: .reminder) == .fullAccess {
                    self.resetStoreAndRefresh()
                } else {
                    self.syncAuthStatus()
                    self.setTransientStatus(L("Chưa được cấp quyền Lời nhắc", "Reminders access not granted"))
                }
            } catch {
                self.syncAuthStatus()
                self.setTransientStatus(L("Không thể yêu cầu quyền Lời nhắc", "Could not request Reminders access"))
            }
        }
    }

    private func resetStoreAndRefresh() {
        let box = eventStoreBox
        workQueue.async {
            box.store.reset()
        }
        refresh()
    }

    private nonisolated func runStoreWrite(
        _ work: @escaping @Sendable (EKEventStore) -> String?
    ) async -> String? {
        let box = eventStoreBox
        let queue = workQueue
        return await withCheckedContinuation { cont in
            queue.async {
                cont.resume(returning: work(box.store))
            }
        }
    }

    // MARK: Fetching

    func refresh() {
        let prevEvent = eventAuth
        let prevRem = reminderAuth
        syncAuthStatus()
        let becameGranted = (prevEvent != .fullAccess && eventAuth == .fullAccess)
            || (prevRem != .fullAccess && reminderAuth == .fullAccess)
        if becameGranted {
            let box = eventStoreBox
            workQueue.async { box.store.reset() }
        }
        let canReadEvents = (eventAuth == .fullAccess)
        let canReadReminders = (reminderAuth == .fullAccess)

        if !canReadEvents {
            events = []
        }
        if !canReadReminders {
            reminders = []
        }
        guard canReadEvents || canReadReminders else {
            calendars = []
            isLoading = false
            scheduleNextMeetingAlert()
            scheduleCompactBoundaryTimer()
            return
        }

        refreshGeneration += 1
        let gen = refreshGeneration
        isLoading = true

        Task { [weak self] in
            guard let self else { return }
            let snapshot = await self.fetchSnapshot(
                includeEvents: canReadEvents,
                includeReminders: canReadReminders
            )
            guard self.refreshGeneration == gen else { return }
            self.events = snapshot.events
            self.reminders = snapshot.reminders
            self.calendars = snapshot.calendars
            self.isLoading = false
            self.pruneAlertState()
            self.scheduleNextMeetingAlert()
            self.scheduleCompactBoundaryTimer()
        }
    }

    private struct FetchSnapshot: Sendable {
        let events: [CalendarEventItem]
        let reminders: [ReminderItem]
        let calendars: [CalendarSourceSummary]
    }

    private nonisolated func fetchSnapshot(
        includeEvents: Bool,
        includeReminders: Bool
    ) async -> FetchSnapshot {
        let untitled = L("(Không tiêu đề)", "(Untitled)")
        let box = self.eventStoreBox

        let (fetchedEvents, eventCalendars): ([CalendarEventItem], [CalendarSourceSummary]) = await withCheckedContinuation { cont in
            workQueue.async {
                guard includeEvents else {
                    cont.resume(returning: ([], []))
                    return
                }
                let store = box.store
                let now = Date()
                let start = now.addingTimeInterval(-2 * 3600)
                let end = now.addingTimeInterval(7 * 24 * 3600)
                let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
                let rawEvents = store.events(matching: predicate)

                var seen = Set<String>()
                var items: [CalendarEventItem] = []
                items.reserveCapacity(rawEvents.count)

                for ev in rawEvents {
                    guard let startDate = ev.startDate, let endDate = ev.endDate else { continue }
                    let identifier = ev.eventIdentifier ?? UUID().uuidString
                    let occurrenceID = "\(identifier)_\(Int(startDate.timeIntervalSince1970))"
                    guard seen.insert(occurrenceID).inserted else { continue }

                    let trimmedTitle = ev.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let title = trimmedTitle.isEmpty ? untitled : trimmedTitle
                    let rawLocation = ev.location?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let location = (rawLocation?.isEmpty == false) ? rawLocation : nil
                    let meeting = MeetingLinkParser.extract(url: ev.url, location: location, notes: ev.notes)

                    items.append(CalendarEventItem(
                        id: occurrenceID,
                        eventIdentifier: identifier,
                        title: title,
                        startDate: startDate,
                        endDate: endDate,
                        isAllDay: ev.isAllDay,
                        calendarID: ev.calendar?.calendarIdentifier ?? "",
                        calendarTitle: ev.calendar?.title ?? "",
                        calendarColorHex: Self.hexString(from: ev.calendar?.cgColor),
                        location: location,
                        meetingURL: meeting?.0,
                        meetingProvider: meeting?.1
                    ))
                }

                items.sort { lhs, rhs in
                    if lhs.startDate != rhs.startDate { return lhs.startDate < rhs.startDate }
                    if lhs.isAllDay != rhs.isAllDay { return lhs.isAllDay && !rhs.isAllDay }
                    return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
                }

                let calSummaries = store.calendars(for: .event).map { cal in
                    CalendarSourceSummary(
                        id: cal.calendarIdentifier,
                        title: cal.title,
                        colorHex: Self.hexString(from: cal.cgColor),
                        isReminderList: false
                    )
                }
                cont.resume(returning: (items, calSummaries))
            }
        }

        struct UncheckedRemindersBox: @unchecked Sendable { let value: [EKReminder] }
        let queue = self.workQueue
        let (fetchedReminders, reminderLists): ([ReminderItem], [CalendarSourceSummary]) = await withCheckedContinuation { cont in
            queue.async {
                guard includeReminders else {
                    cont.resume(returning: ([], []))
                    return
                }
                let store = box.store
                let lists = store.calendars(for: .reminder).map { cal in
                    CalendarSourceSummary(
                        id: cal.calendarIdentifier,
                        title: cal.title,
                        colorHex: Self.hexString(from: cal.cgColor),
                        isReminderList: true
                    )
                }
                let predicate = store.predicateForIncompleteReminders(
                    withDueDateStarting: nil,
                    ending: nil,
                    calendars: nil
                )
                store.fetchReminders(matching: predicate) { ekReminders in
                    let boxed = UncheckedRemindersBox(value: ekReminders ?? [])
                    queue.async {
                        let cal = Calendar.current
                        let mapped: [ReminderItem] = boxed.value.map { rem in
                            let trimmedTitle = rem.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                            let title = trimmedTitle.isEmpty ? untitled : trimmedTitle
                            let dueDate = rem.dueDateComponents.flatMap { cal.date(from: $0) }
                            return ReminderItem(
                                id: rem.calendarItemIdentifier,
                                title: title,
                                dueDate: dueDate,
                                dueHasTime: rem.dueDateComponents?.hour != nil,
                                priority: rem.priority,
                                isCompleted: rem.isCompleted,
                                listID: rem.calendar?.calendarIdentifier ?? "",
                                listTitle: rem.calendar?.title ?? "",
                                listColorHex: Self.hexString(from: rem.calendar?.cgColor)
                            )
                        }.sorted { lhs, rhs in
                            switch (lhs.dueDate, rhs.dueDate) {
                            case let (l?, r?) where l != r:
                                return l < r
                            case (_?, nil):
                                return true
                            case (nil, _?):
                                return false
                            default:
                                let lr = Self.prioritySortRank(lhs.priority)
                                let rr = Self.prioritySortRank(rhs.priority)
                                if lr != rr { return lr < rr }
                                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
                            }
                        }
                        cont.resume(returning: (mapped, lists))
                    }
                }
            }
        }

        let allCalendars = (eventCalendars + reminderLists).sorted { lhs, rhs in
            if lhs.isReminderList != rhs.isReminderList { return !lhs.isReminderList && rhs.isReminderList }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }

        return FetchSnapshot(
            events: fetchedEvents,
            reminders: fetchedReminders,
            calendars: allCalendars
        )
    }

    private nonisolated static func prioritySortRank(_ priority: Int) -> Int {
        switch priority {
        case 1...4: return 1
        case 5: return 2
        case 6...9: return 3
        default: return 4
        }
    }

    private nonisolated static func hexString(from cgColor: CGColor?) -> String {
        guard let cgColor, let c = NSColor(cgColor: cgColor)?.usingColorSpace(.sRGB) else { return "#0A84FF" }
        return ClipParse.hex(c)
    }

    // MARK: Actions

    func toggleCalendarExcluded(_ id: String) {
        if excludedCalendarIDs.contains(id) {
            excludedCalendarIDs.remove(id)
        } else {
            excludedCalendarIDs.insert(id)
        }
    }

    func createQuickReminder(from raw: String) {
        let parsed = NaturalTaskParser.parse(raw)
        guard !parsed.title.isEmpty else { return }
        syncAuthStatus()
        guard reminderAuth == .fullAccess else {
            requestRemindersAccess()
            return
        }

        Task { [weak self] in
            guard let self else { return }
            let errorMessage = await self.runStoreWrite { store in
                guard let calendar = store.defaultCalendarForNewReminders()
                    ?? store.calendars(for: .reminder).first(where: { $0.allowsContentModifications }) else {
                    return L("Không tìm thấy danh sách Lời nhắc mặc định", "No default Reminders list found")
                }
                let reminder = EKReminder(eventStore: store)
                reminder.title = parsed.title
                reminder.priority = parsed.priority
                reminder.calendar = calendar
                if let due = parsed.dueDate {
                    if parsed.hasTime {
                        var comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
                        comps.timeZone = Calendar.current.timeZone
                        reminder.dueDateComponents = comps
                        reminder.addAlarm(EKAlarm(absoluteDate: due))
                    } else {
                        // Chỉ có ngày: lời nhắc cả ngày như app Lời nhắc, không đặt giờ báo.
                        reminder.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day], from: due)
                    }
                }
                do {
                    try store.save(reminder, commit: true)
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }
            if let errorMessage {
                self.setTransientStatus(errorMessage)
            } else {
                self.setTransientStatus(L("Đã thêm vào Lời nhắc", "Added to Reminders"), seconds: 2.2)
                self.refresh()
            }
        }
    }

    func toggleReminderCompleted(_ item: ReminderItem) {
        syncAuthStatus()
        guard reminderAuth == .fullAccess else { return }

        let targetCompleted = !item.isCompleted
        if targetCompleted {
            reminders.removeAll { $0.id == item.id }
        }

        let identifier = item.id
        Task { [weak self] in
            guard let self else { return }
            let errorMessage = await self.runStoreWrite { store in
                guard let ekRem = store.calendarItem(withIdentifier: identifier) as? EKReminder else {
                    return nil
                }
                ekRem.isCompleted = targetCompleted
                ekRem.completionDate = targetCompleted ? Date() : nil
                do {
                    try store.save(ekRem, commit: true)
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }
            if let errorMessage {
                self.setTransientStatus(errorMessage)
            }
            self.refresh()
        }
    }

    func deleteReminder(_ item: ReminderItem) {
        syncAuthStatus()
        guard reminderAuth == .fullAccess else { return }

        reminders.removeAll { $0.id == item.id }

        let identifier = item.id
        Task { [weak self] in
            guard let self else { return }
            let errorMessage = await self.runStoreWrite { store in
                guard let ekRem = store.calendarItem(withIdentifier: identifier) as? EKReminder else {
                    return nil
                }
                do {
                    try store.remove(ekRem, commit: true)
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }
            if let errorMessage {
                self.setTransientStatus(errorMessage)
            }
            self.refresh()
        }
    }

    func joinMeeting(_ event: CalendarEventItem) {
        if let url = event.meetingURL {
            NSWorkspace.shared.open(url)
        }
        dismissMeeting(event)
        AppDelegate.shared?.controller.collapse(restoreFocus: false)
    }

    func snoozeMeeting(_ event: CalendarEventItem, minutes: Int = 5) {
        dismissedMeetingIDs.remove(event.id)
        alertedMeetingIDs.remove(event.id)
        snoozedUntil[event.id] = Date().addingTimeInterval(TimeInterval(max(1, minutes) * 60))
        scheduleNextMeetingAlert()
        objectWillChange.send()
    }

    func dismissMeeting(_ event: CalendarEventItem) {
        dismissedMeetingIDs.insert(event.id)
        snoozedUntil.removeValue(forKey: event.id)
        scheduleNextMeetingAlert()
        scheduleCompactBoundaryTimer()
        objectWillChange.send()
    }

    // MARK: Meeting Alert & Compact Wing Scheduling

    private func pruneAlertState() {
        let validIDs = Set(events.map(\.id))
        dismissedMeetingIDs.formIntersection(validIDs)
        alertedMeetingIDs.formIntersection(validIDs)
        snoozedUntil = snoozedUntil.filter { validIDs.contains($0.key) }
    }

    /// Họp chưa kết thúc và (chưa bắt đầu quá 2 phút, hoặc đang được hoãn: hoãn thì nhắc lại cho tới khi họp xong).
    nonisolated static func isMeetingAlertEligible(
        start: Date,
        end: Date,
        now: Date,
        isSnoozed: Bool,
        lateGraceSeconds: TimeInterval = 2 * 60
    ) -> Bool {
        guard end > now else { return false }
        if isSnoozed { return true }
        return start.timeIntervalSince(now) > -lateGraceSeconds
    }

    private func scheduleNextMeetingAlert() {
        meetingAlertTimer?.invalidate()
        meetingAlertTimer = nil
        // Đã dừng (khối Ghi chú & Lịch tắt): đổi cài đặt hay tải lại lịch cũng không hẹn giờ báo họp.
        guard isSetup, meetingAlertsEnabled else { return }

        let now = Date()
        let leadSeconds = TimeInterval(max(1, meetingAlertLeadMinutes) * 60)

        var bestEvent: CalendarEventItem?
        var bestFireDate: Date?

        for ev in events {
            guard !ev.isAllDay,
                  !excludedCalendarIDs.contains(ev.calendarID),
                  !dismissedMeetingIDs.contains(ev.id),
                  Self.isMeetingAlertEligible(
                      start: ev.startDate,
                      end: ev.endDate,
                      now: now,
                      isSnoozed: snoozedUntil[ev.id] != nil
                  ) else {
                continue
            }

            let fireDate: Date
            if let snoozeDate = snoozedUntil[ev.id] {
                fireDate = snoozeDate
            } else if alertedMeetingIDs.contains(ev.id) {
                continue
            } else {
                fireDate = ev.startDate.addingTimeInterval(-leadSeconds)
            }

            if bestFireDate == nil || fireDate < bestFireDate! {
                bestFireDate = fireDate
                bestEvent = ev
            }
        }

        guard let nextEvent = bestEvent, let fireDate = bestFireDate else { return }

        if fireDate <= now {
            alertedMeetingIDs.insert(nextEvent.id)
            snoozedUntil.removeValue(forKey: nextEvent.id)
            onMeetingAlert?(nextEvent)
            scheduleNextMeetingAlert()
            return
        }

        let delay = max(0.5, fireDate.timeIntervalSince(now))
        meetingAlertTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.scheduleNextMeetingAlert()
            }
        }
    }

    private func scheduleCompactBoundaryTimer() {
        compactBoundaryTimer?.invalidate()
        compactBoundaryTimer = nil
        guard isSetup else { return }

        let now = Date()
        // If a compact meeting is currently active, tick every 30s so countdown stays accurate.
        if compactMeetingEvent != nil {
            compactBoundaryTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.objectWillChange.send()
                    self.scheduleCompactBoundaryTimer()
                }
            }
            return
        }

        // Otherwise schedule one-shot wakeup right when the next meeting enters the 15-minute window.
        let nextEnter = events
            .filter { !$0.isAllDay && !excludedCalendarIDs.contains($0.calendarID) && !dismissedMeetingIDs.contains($0.id) && $0.startDate > now }
            .map { $0.startDate.addingTimeInterval(-15 * 60) }
            .filter { $0 > now }
            .min()

        if let wakeDate = nextEnter {
            let delay = max(1.0, wakeDate.timeIntervalSince(now))
            compactBoundaryTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.objectWillChange.send()
                    self.scheduleCompactBoundaryTimer()
                }
            }
        }
    }
}

// MARK: - Formatting Helpers

@MainActor
private enum CalendarFormatters {
    static let time24: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    static let shortWeekday: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: appIsVietnamese ? "vi_VN" : "en_US_POSIX")
        f.dateFormat = "EEE"
        return f
    }()

    static let dayMonth: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = appIsVietnamese ? "d/M" : "MMM d"
        f.locale = Locale(identifier: appIsVietnamese ? "vi_VN" : "en_US_POSIX")
        return f
    }()

    static func eventTimeLabel(_ event: CalendarEventItem, includeDay: Bool) -> String {
        let cal = Calendar.current
        let dayPrefix: String = {
            guard includeDay else { return "" }
            if cal.isDateInToday(event.startDate) { return "" }
            if cal.isDateInTomorrow(event.startDate) { return L("Mai", "Tmr") + " · " }
            return shortWeekday.string(from: event.startDate) + " · "
        }()

        if event.isAllDay {
            return dayPrefix + L("Cả ngày", "All-day")
        }
        let range = "\(time24.string(from: event.startDate))–\(time24.string(from: event.endDate))"
        return dayPrefix + range
    }

    static func reminderDueLabel(_ date: Date, hasTime: Bool = true) -> String {
        let cal = Calendar.current
        let timeStr = time24.string(from: date)
        func withTime(_ day: String) -> String { hasTime ? "\(day) \(timeStr)" : day }
        if cal.isDateInToday(date) {
            return hasTime ? timeStr : L("Hôm nay", "Today")
        }
        if cal.isDateInTomorrow(date) {
            return withTime(L("Mai", "Tmr"))
        }
        if cal.isDateInYesterday(date) {
            return withTime(L("Hôm qua", "Yest"))
        }
        let daysAway = cal.dateComponents([.day], from: cal.startOfDay(for: Date()), to: cal.startOfDay(for: date)).day ?? 99
        if (2...6).contains(daysAway) {
            return withTime(shortWeekday.string(from: date))
        }
        return withTime(dayMonth.string(from: date))
    }
}

// MARK: - Notch View: CalendarScheduleView

struct CalendarScheduleView: View {
    @ObservedObject var store: CalendarReminderStore
    var onStartPomodoro: ((String) -> Void)? = nil

    private enum EventScope: Equatable {
        case today
        case upcoming
    }

    @State private var scope: EventScope = .today
    @State private var quickAddText: String = ""
    @FocusState private var quickAddFocused: Bool

    @MainActor
    init(
        store: CalendarReminderStore? = nil,
        onStartPomodoro: ((String) -> Void)? = nil
    ) {
        self.store = store ?? .shared
        self.onStartPomodoro = onStartPomodoro
    }

    private var displayedEvents: [CalendarEventItem] {
        switch scope {
        case .today: return store.todayEvents
        case .upcoming: return store.upcomingEvents
        }
    }

    private var liveParsedPreview: ParsedNaturalTask? {
        let trimmed = quickAddText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let parsed = NaturalTaskParser.parse(trimmed)
        guard parsed.dueDate != nil || parsed.priority > 0 else { return nil }
        return parsed
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            calendarColumn
            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(width: 1)
                .padding(.vertical, 2)
            remindersColumn
        }
        .frame(height: 156)
        .onAppear {
            store.setup()
            store.refresh()
        }
    }

    // MARK: Left Column — Calendar

    private var calendarColumn: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Button(L("Hôm nay", "Today")) {
                    withAnimation(HoverAnim.layout) { scope = .today }
                }
                .buttonStyle(NotchChipStyle(selected: scope == .today, size: .micro))

                Button(L("Sắp tới", "Upcoming")) {
                    withAnimation(HoverAnim.layout) { scope = .upcoming }
                }
                .buttonStyle(NotchChipStyle(selected: scope == .upcoming, size: .micro))

                if store.eventAuth == .fullAccess {
                    Text("\(displayedEvents.count)")
                        .font(.system(size: 10.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(NotchPalette.textMuted)
                }

                Spacer(minLength: 2)

                NotchMiniIconButton(
                    symbol: "arrow.triangle.2.circlepath",
                    size: 22,
                    iconSize: 9.5,
                    foreground: store.isLoading ? NotchPalette.accent : .white.opacity(0.82),
                    help: L("Làm mới lịch & việc", "Refresh calendar & tasks")
                ) {
                    store.refresh()
                }
                .disabled(store.isLoading)
            }
            .frame(height: 24)

            if store.eventAuth != .fullAccess {
                permissionCard(
                    symbol: "calendar",
                    message: L("Xem lịch hôm nay và tham gia họp 1 chạm", "View today's schedule & join meetings in 1 click"),
                    buttonTitle: L("Cấp quyền Lịch", "Allow Calendar"),
                    height: 126
                ) {
                    store.requestCalendarAccess()
                }
            } else if displayedEvents.isEmpty {
                emptyState(
                    symbol: "calendar",
                    text: scope == .today
                        ? L("Không có sự kiện hôm nay", "No events today")
                        : L("Không có sự kiện sắp tới", "No upcoming events"),
                    height: 126
                )
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(displayedEvents) { event in
                            CalendarEventRow(
                                event: event,
                                includeDay: scope == .upcoming,
                                onJoin: { store.joinMeeting(event) },
                                onOpenCalendar: { openCalendarApp() }
                            )
                        }
                    }
                    .padding(.vertical, 1)
                }
                .frame(height: 126)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Right Column — Reminders / Tasks

    private var remindersColumn: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Text(L("Việc cần làm", "Tasks"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.88))
                    .lineLimit(1)

                if store.reminderAuth == .fullAccess {
                    Text("\(store.reminders.count)")
                        .font(.system(size: 10.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(NotchPalette.textMuted)
                }

                Spacer(minLength: 4)

                if let preview = liveParsedPreview {
                    HStack(spacing: 4) {
                        if let due = preview.dueDate {
                            Text(CalendarFormatters.reminderDueLabel(due, hasTime: preview.hasTime))
                                .font(.system(size: 9.5, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(NotchPalette.accent)
                                .lineLimit(1)
                        }
                        if let badge = priorityBadge(for: preview.priority) {
                            Text(badge)
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle((1...4).contains(preview.priority) ? NotchPalette.destructive : NotchPalette.warning)
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.white.opacity(0.08)))
                    .layoutPriority(1)
                } else if let status = store.statusMessage {
                    Text(status)
                        .font(.system(size: 10))
                        .foregroundStyle(NotchPalette.textSecondary)
                        .lineLimit(1)
                }
            }
            .frame(height: 22)

            if store.reminderAuth != .fullAccess {
                permissionCard(
                    symbol: "checklist",
                    message: L("Thêm nhanh việc tiếng Việt / Anh & bật Pomodoro", "Quick-add natural language tasks & launch Pomodoro"),
                    buttonTitle: L("Cấp quyền Lời nhắc", "Allow Reminders"),
                    height: 129
                ) {
                    store.requestRemindersAccess()
                }
            } else {
                quickAddBar

                if store.reminders.isEmpty {
                    emptyState(
                        symbol: "checkmark.circle",
                        text: L("Không còn việc cần làm", "All caught up"),
                        height: 98
                    )
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(store.reminders) { reminder in
                                CalendarReminderRow(
                                    reminder: reminder,
                                    onToggle: { store.toggleReminderCompleted(reminder) },
                                    onPomodoro: onStartPomodoro != nil ? { onStartPomodoro?(reminder.title) } : nil,
                                    onDelete: { store.deleteReminder(reminder) }
                                )
                            }
                        }
                        .padding(.vertical, 1)
                    }
                    .frame(height: 98)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var quickAddBar: some View {
        let canSubmit = !quickAddText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(spacing: 6) {
            Image(systemName: "plus.circle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(canSubmit ? NotchPalette.accent : NotchPalette.textMuted)

            TextField(
                L("Gọi Nam 9h tối mai !!", "Call Anna 9pm tomorrow !!"),
                text: $quickAddText
            )
            .textFieldStyle(.plain)
            .font(.system(size: 11))
            .foregroundStyle(.white)
            .focused($quickAddFocused)
            .onSubmit { submitQuickReminder() }

            if canSubmit {
                NotchMiniIconButton(
                    symbol: "return",
                    size: 18,
                    iconSize: 8.5,
                    foreground: .white,
                    tint: NotchPalette.accent,
                    prominent: true,
                    help: L("Thêm việc (Enter)", "Add task (Enter)"),
                    action: submitQuickReminder
                )
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .background(Capsule().fill(Color.white.opacity(0.08)))
        .overlay(
            Capsule().strokeBorder(
                Color.white.opacity(quickAddFocused ? 0.28 : 0.10),
                lineWidth: 1
            )
        )
        .hoverOutline(cornerRadius: 13)
    }

    private func submitQuickReminder() {
        let text = quickAddText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        store.createQuickReminder(from: text)
        quickAddText = ""
    }

    private func permissionCard(
        symbol: String,
        message: String,
        buttonTitle: String,
        height: CGFloat,
        action: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 8) {
            Spacer(minLength: 0)
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(NotchPalette.textSecondary)
            Text(message)
                .font(.system(size: 10.5))
                .foregroundStyle(NotchPalette.textSecondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
            Button(buttonTitle, action: action)
                .buttonStyle(NotchButtonStyle(.primary, size: .compact))
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
    }

    private func emptyState(symbol: String, text: String, height: CGFloat) -> some View {
        VStack(spacing: 6) {
            Spacer(minLength: 0)
            Image(systemName: symbol)
                .font(.system(size: 16))
                .foregroundStyle(.white.opacity(0.26))
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(NotchPalette.textMuted)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
    }

    private func openCalendarApp() {
        AppDelegate.shared?.controller.collapse(restoreFocus: false)
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calendar.app"))
    }

    private func priorityBadge(for priority: Int) -> String? {
        switch priority {
        case 1...4: return "!!!"
        case 5: return "!!"
        case 6...9: return "!"
        default: return nil
        }
    }
}

// MARK: - Event Row

private struct CalendarEventRow: View {
    let event: CalendarEventItem
    let includeDay: Bool
    let onJoin: () -> Void
    let onOpenCalendar: () -> Void

    var body: some View {
        let hasMeeting = event.meetingURL != nil
        let isLive = event.isHappeningNow
        let accentColor: Color = isLive ? NotchPalette.positive : NotchPalette.accent

        ZStack(alignment: .trailing) {
            Button {
                if hasMeeting {
                    onJoin()
                } else {
                    onOpenCalendar()
                }
            } label: {
                HStack(spacing: 7) {
                    Capsule()
                        .fill(Color(hex: event.calendarColorHex))
                        .frame(width: 3, height: 24)

                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(event.title)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.95))
                            .lineLimit(1)

                        HStack(spacing: 4) {
                            if isLive {
                                Circle()
                                    .fill(NotchPalette.positive)
                                    .frame(width: 5, height: 5)
                            }
                            Text(CalendarFormatters.eventTimeLabel(event, includeDay: includeDay))
                                .font(.system(size: 9.5, weight: isLive ? .semibold : .regular))
                                .monospacedDigit()
                                .foregroundStyle(isLive ? NotchPalette.positive : NotchPalette.textSecondary)
                                .lineLimit(1)
                            if let provider = event.meetingProvider {
                                Text("· \(provider.title)")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(NotchPalette.textMuted)
                                    .lineLimit(1)
                            }
                        }
                    }

                    Spacer(minLength: 0)
                }
                .padding(.vertical, 5)
                .padding(.leading, 7)
                .padding(.trailing, hasMeeting ? 82 : 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(
                NotchRowButtonStyle(
                    selected: isLive,
                    tint: accentColor,
                    cornerRadius: 9
                )
            )

            if hasMeeting {
                Button(action: onJoin) {
                    HStack(spacing: 3) {
                        Image(systemName: event.meetingProvider?.symbol ?? "video.fill")
                            .font(.system(size: 8.5, weight: .semibold))
                        Text(L("Tham gia", "Join"))
                    }
                }
                .buttonStyle(NotchButtonStyle(.tinted, tint: accentColor, size: .micro))
                .layoutPriority(1)
                .padding(.trailing, 5)
            }
        }
    }
}

// MARK: - Reminder Row

private struct CalendarReminderRow: View {
    let reminder: ReminderItem
    let onToggle: () -> Void
    let onPomodoro: (() -> Void)?
    let onDelete: () -> Void

    @State private var hovered = false

    private var dueColor: Color {
        guard let due = reminder.dueDate else { return NotchPalette.textMuted }
        let now = Date()
        // Lời nhắc cả ngày chỉ quá hạn khi đã sang ngày sau.
        if reminder.dueHasTime ? due < now : due < Calendar.current.startOfDay(for: now) { return NotchPalette.destructive }
        if Calendar.current.isDateInToday(due) { return NotchPalette.warning }
        return NotchPalette.textSecondary
    }

    var body: some View {
        let trailingReserve: CGFloat = hovered ? (onPomodoro != nil ? 48 : 26) : 8

        ZStack {
            Button(action: onToggle) {
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 1.5) {
                        HStack(spacing: 4) {
                            if let badge = reminder.priorityBadge {
                                Text(badge)
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(reminder.isHighPriority ? NotchPalette.destructive : NotchPalette.warning)
                                    .fixedSize()
                            }
                            Text(reminder.title)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.white.opacity(0.92))
                                .lineLimit(1)
                        }

                        if let due = reminder.dueDate {
                            Text(CalendarFormatters.reminderDueLabel(due, hasTime: reminder.dueHasTime))
                                .font(.system(size: 9.5, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(dueColor)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 0)
                }
                .padding(.vertical, 5)
                .padding(.leading, 29)
                .padding(.trailing, trailingReserve)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(NotchRowButtonStyle(cornerRadius: 9))

            HStack {
                NotchMiniIconButton(
                    symbol: reminder.isCompleted ? "checkmark.circle.fill" : "circle",
                    size: 20,
                    iconSize: 11,
                    weight: .semibold,
                    foreground: reminder.isCompleted ? NotchPalette.positive : Color(hex: reminder.listColorHex),
                    fillOpacity: 0.0,
                    help: L("Đánh dấu hoàn thành", "Mark completed"),
                    action: onToggle
                )
                .padding(.leading, 5)

                Spacer(minLength: 0)

                HStack(spacing: 4) {
                    if let onPomodoro {
                        NotchMiniIconButton(
                            symbol: "flame.fill",
                            size: 20,
                            iconSize: 9.5,
                            foreground: hovered ? .white : NotchPalette.accent,
                            tint: hovered ? NotchPalette.accent : nil,
                            fillOpacity: hovered ? 0.22 : 0.06,
                            help: L("Chạy Pomodoro cho việc này", "Start Pomodoro for this task"),
                            action: onPomodoro
                        )
                        .opacity(hovered ? 1.0 : 0.55)
                    }
                    if hovered {
                        NotchMiniIconButton(
                            symbol: "trash",
                            size: 20,
                            iconSize: 9.5,
                            foreground: NotchPalette.destructiveSoftText,
                            tint: NotchPalette.destructive,
                            help: L("Xoá việc này", "Delete task"),
                            action: onDelete
                        )
                        .transition(.opacity)
                    }
                }
                .layoutPriority(1)
                .padding(.trailing, 4)
            }
        }
        .onHover { inside in
            withAnimation(HoverAnim.micro) { hovered = inside }
        }
        .onDisappear { hovered = false }
    }
}
