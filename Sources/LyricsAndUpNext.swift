// Super Notch — Lời bài hát đồng bộ (LRCLIB + Apple Music), Yêu thích & Hàng chờ Up Next.

import AppKit
import CryptoKit
import Foundation
import SwiftUI

// MARK: - Dữ liệu LRC & Parser

struct LRCLine: Identifiable, Equatable, Codable, Sendable {
    let id: Int
    let time: TimeInterval
    let text: String
}

struct LyricsPayload: Equatable, Codable, Sendable {
    let trackKey: String
    let synced: [LRCLine]
    let plainText: String?
    let instrumental: Bool
    let source: String

    var hasSynced: Bool { !synced.isEmpty }
    var hasAnyContent: Bool { hasSynced || !(plainText ?? "").isEmpty || instrumental }
}

enum LRCParser {
    private nonisolated static let timestampPattern = #"\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]"#
    private nonisolated static let offsetPattern = #"^\[\s*offset\s*:\s*([+-]?\d+)\s*\]$"#
    private nonisolated static let enhancedWordTagPattern = #"<\d{1,3}:\d{2}(?:[.:]\d{1,3})?>"#

    nonisolated static func parse(_ raw: String) -> [LRCLine] {
        guard let tsRegex = try? NSRegularExpression(pattern: timestampPattern),
              let offsetRegex = try? NSRegularExpression(pattern: offsetPattern, options: [.caseInsensitive]),
              let wordTagRegex = try? NSRegularExpression(pattern: enhancedWordTagPattern) else {
            return []
        }

        var offsetSeconds: TimeInterval = 0
        var entries: [(time: TimeInterval, text: String, order: Int)] = []
        var orderCounter = 0

        let rawLines = raw.components(separatedBy: .newlines)
        for line in rawLines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            let fullRange = NSRange(trimmed.startIndex..., in: trimmed)
            if let om = offsetRegex.firstMatch(in: trimmed, range: fullRange),
               let r = Range(om.range(at: 1), in: trimmed),
               let ms = Double(trimmed[r]) {
                offsetSeconds = ms / 1000.0
                continue
            }

            let matches = tsRegex.matches(in: trimmed, range: fullRange)
            guard !matches.isEmpty else { continue }

            var times: [TimeInterval] = []
            for m in matches {
                guard let minR = Range(m.range(at: 1), in: trimmed),
                      let secR = Range(m.range(at: 2), in: trimmed),
                      let mins = Double(trimmed[minR]),
                      let secs = Double(trimmed[secR]) else { continue }
                var frac: Double = 0
                if m.range(at: 3).location != NSNotFound, let fracR = Range(m.range(at: 3), in: trimmed) {
                    let fracStr = String(trimmed[fracR])
                    if let fv = Double(fracStr) {
                        switch fracStr.count {
                        case 1: frac = fv / 10.0
                        case 2: frac = fv / 100.0
                        default: frac = fv / 1000.0
                        }
                    }
                }
                times.append(mins * 60.0 + secs + frac)
            }

            let textNoTs = tsRegex.stringByReplacingMatches(in: trimmed, range: fullRange, withTemplate: "")
            let cleanedText = wordTagRegex.stringByReplacingMatches(
                in: textNoTs,
                range: NSRange(textNoTs.startIndex..., in: textNoTs),
                withTemplate: ""
            ).trimmingCharacters(in: .whitespacesAndNewlines)

            for t in times {
                entries.append((time: t, text: cleanedText, order: orderCounter))
                orderCounter += 1
            }
        }

        guard !entries.isEmpty else { return [] }

        let adjusted = entries
            .map { (time: max(0, $0.time - offsetSeconds), text: $0.text, order: $0.order) }
            .sorted { lhs, rhs in
                if abs(lhs.time - rhs.time) > 0.0005 { return lhs.time < rhs.time }
                return lhs.order < rhs.order
            }

        // Gắn ký hiệu nhạc dạo cho dòng trống nằm giữa các dòng lời, bỏ dòng trống thừa đầu/cuối.
        var result: [LRCLine] = []
        for (idx, item) in adjusted.enumerated() {
            if item.text.isEmpty {
                let hasBefore = !result.isEmpty && result.last?.text != "♪"
                let hasAfter = adjusted[(idx + 1)...].contains { !$0.text.isEmpty }
                if hasBefore && hasAfter {
                    result.append(LRCLine(id: result.count, time: item.time, text: "♪"))
                }
            } else {
                result.append(LRCLine(id: result.count, time: item.time, text: item.text))
            }
        }
        return result
    }

    nonisolated static func activeLineIndex(in lines: [LRCLine], at elapsed: TimeInterval) -> Int? {
        guard !lines.isEmpty else { return nil }
        let target = elapsed + 0.12
        if target < lines[0].time { return nil }
        var lo = 0
        var hi = lines.count - 1
        var best = 0
        while lo <= hi {
            let mid = (lo + hi) / 2
            if lines[mid].time <= target {
                best = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        return best
    }
}

// MARK: - Dịch vụ tải & cache lời bài hát (LRCLIB + Apple Music fallback)

@MainActor
final class LyricsService: ObservableObject {
    static let shared = LyricsService()

    @Published var onlineLookupEnabled: Bool {
        didSet { UserDefaults.standard.set(onlineLookupEnabled, forKey: "lyricsOnlineEnabled") }
    }
    @Published private(set) var currentTrackKey: String = ""
    @Published private(set) var payload: LyricsPayload? = nil
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var notFound: Bool = false

    private var memoryCache: [String: LyricsPayload] = [:]
    private var negativeSessionCache: Set<String> = []
    private var activeTask: Task<Void, Never>?

    private nonisolated static let cacheDirectory: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("SuperNotch/lyrics_cache", isDirectory: true)
    }()

    private struct LRCLIBRecord: Decodable, Sendable {
        let trackName: String?
        let artistName: String?
        let albumName: String?
        let duration: Double?
        let instrumental: Bool?
        let plainLyrics: String?
        let syncedLyrics: String?
    }

    private init() {
        if UserDefaults.standard.object(forKey: "lyricsOnlineEnabled") == nil {
            self.onlineLookupEnabled = true
        } else {
            self.onlineLookupEnabled = UserDefaults.standard.bool(forKey: "lyricsOnlineEnabled")
        }
    }

    nonisolated static func trackKey(title: String, artist: String, duration: Double) -> String {
        let normTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let durSec = max(0, Int(duration.rounded()))
        return "\(normTitle)|\(normArtist)|\(durSec)"
    }

    func loadIfNeeded(for np: NowPlaying?, force: Bool = false) {
        guard let np, !np.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            activeTask?.cancel()
            currentTrackKey = ""
            payload = nil
            isLoading = false
            notFound = false
            return
        }

        let key = Self.trackKey(title: np.title, artist: np.artist, duration: np.duration)
        if !force && key == currentTrackKey && (isLoading || payload != nil || notFound) {
            return
        }

        currentTrackKey = key
        activeTask?.cancel()

        // Bỏ qua video/podcast quá dài (> 25 phút) khi tự động tra cứu trừ khi người dùng bấm Tải lại.
        if !force && np.duration > 1500 {
            payload = nil
            isLoading = false
            notFound = true
            return
        }

        if !force {
            if let mem = memoryCache[key] {
                payload = mem
                isLoading = false
                notFound = !mem.hasAnyContent
                return
            }
            if negativeSessionCache.contains(key) {
                payload = nil
                isLoading = false
                notFound = true
                return
            }
        } else {
            negativeSessionCache.remove(key)
            memoryCache.removeValue(forKey: key)
        }

        payload = nil
        notFound = false
        isLoading = true

        let title = np.title
        let artist = np.artist
        let album = np.album
        let duration = np.duration
        let allowOnline = onlineLookupEnabled
        let isMusicApp = MediaExtrasService.isAppleMusic(np)
        let ua = "SuperNotch/\(AppInfo.version) (https://github.com/khuglog/super-notch)"

        activeTask = Task { [weak self] in
            if !force, let cached = await Self.readDiskCache(for: key) {
                guard !Task.isCancelled else { return }
                self?.applyResult(cached, forKey: key)
                return
            }

            var resolved: LyricsPayload? = nil
            if allowOnline {
                resolved = await Self.fetchFromLRCLIB(
                    key: key,
                    title: title,
                    artist: artist,
                    album: album,
                    duration: duration,
                    userAgent: ua
                )
            }

            if (resolved == nil || resolved?.hasAnyContent == false), isMusicApp, !Task.isCancelled {
                if let embedded = await Self.fetchAppleMusicEmbeddedLyrics() {
                    let parsed = LRCParser.parse(embedded)
                    resolved = LyricsPayload(
                        trackKey: key,
                        synced: parsed,
                        plainText: parsed.isEmpty ? embedded : nil,
                        instrumental: false,
                        source: "Apple Music"
                    )
                }
            }

            guard !Task.isCancelled else { return }
            if let resolved, resolved.hasAnyContent {
                await Self.writeDiskCache(resolved)
                self?.applyResult(resolved, forKey: key)
            } else {
                self?.applyNotFound(forKey: key)
            }
        }
    }

    private func applyResult(_ result: LyricsPayload, forKey key: String) {
        guard key == currentTrackKey else { return }
        memoryCache[key] = result
        payload = result
        isLoading = false
        notFound = !result.hasAnyContent
    }

    private func applyNotFound(forKey key: String) {
        guard key == currentTrackKey else { return }
        negativeSessionCache.insert(key)
        payload = nil
        isLoading = false
        notFound = true
    }

    // MARK: Network (LRCLIB)

    private nonisolated static func fetchFromLRCLIB(
        key: String,
        title: String,
        artist: String,
        album: String,
        duration: Double,
        userAgent: String
    ) async -> LyricsPayload? {
        let cleanTitle = stripTitleDecorations(title)
        let cleanArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)

        // 1. Exact lookup /api/get
        if !cleanArtist.isEmpty, duration > 0 {
            var comps = URLComponents(string: "https://lrclib.net/api/get")
            var items = [
                URLQueryItem(name: "track_name", value: title),
                URLQueryItem(name: "artist_name", value: cleanArtist),
                URLQueryItem(name: "duration", value: String(Int(duration.rounded())))
            ]
            if !album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                items.append(URLQueryItem(name: "album_name", value: album))
            }
            comps?.queryItems = items
            if let url = comps?.url,
               let record: LRCLIBRecord = await fetchJSON(url: url, userAgent: userAgent),
               let payload = payload(from: record, key: key),
               payload.hasAnyContent {
                return payload
            }
        }

        // 2. Fallback /api/search
        var searchComps = URLComponents(string: "https://lrclib.net/api/search")
        var qItems = [URLQueryItem(name: "track_name", value: cleanTitle)]
        if !cleanArtist.isEmpty {
            qItems.append(URLQueryItem(name: "artist_name", value: cleanArtist))
        }
        searchComps?.queryItems = qItems
        guard let searchURL = searchComps?.url,
              let records: [LRCLIBRecord] = await fetchJSON(url: searchURL, userAgent: userAgent),
              !records.isEmpty else {
            return nil
        }

        // Chỉ nhận bản đúng bài (tên khớp, thời lượng lệch ≤ 5s); không có thì thà không hiện lời còn hơn hiện lời bài khác.
        let matching = records.filter {
            isAcceptableLyricsMatch(
                wantedTitle: title,
                recordTitle: $0.trackName,
                wantedDuration: duration,
                recordDuration: $0.duration
            )
        }
        guard !matching.isEmpty else { return nil }

        // Ưu tiên bản có syncedLyrics, sau đó plainLyrics
        func best(_ list: [LRCLIBRecord]) -> LRCLIBRecord? {
            pickClosest(list, targetDuration: duration, maxDiff: 5) ?? list.first(where: { $0.duration == nil })
        }
        let syncedCandidates = matching.filter { !($0.syncedLyrics ?? "").isEmpty }
        if let bestSynced = best(syncedCandidates),
           let payload = payload(from: bestSynced, key: key), payload.hasAnyContent {
            return payload
        }

        if let bestAny = best(matching),
           let payload = payload(from: bestAny, key: key), payload.hasAnyContent {
            return payload
        }
        return nil
    }

    /// Lời chỉ dùng khi đúng bài: tên khớp (không phân biệt hoa thường/dấu) và thời lượng lệch ≤ 5 giây, hoặc chưa biết thời lượng.
    nonisolated static func isAcceptableLyricsMatch(
        wantedTitle: String,
        recordTitle: String?,
        wantedDuration: Double,
        recordDuration: Double?
    ) -> Bool {
        guard let recordTitle else { return false }
        let wanted = normalizedTitle(wantedTitle)
        guard !wanted.isEmpty, wanted == normalizedTitle(recordTitle) else { return false }
        guard wantedDuration > 0, let recordDuration, recordDuration > 0 else { return true }
        return abs(recordDuration - wantedDuration) <= 5
    }

    nonisolated static func normalizedTitle(_ raw: String) -> String {
        var t = stripTitleDecorations(raw)
        // "(feat. X)", "- Remastered 2011", "- Live": phần phụ không làm thành bài khác.
        let extras = [
            #"\s*[\(\[]\s*(?:feat|ft|featuring|with)\b[^\)\]]*[\)\]]"#,
            #"\s+-\s+(?:\d{4}\s+)?(?:remaster(?:ed)?|live|radio\s+edit|single\s+version|album\s+version|mono|stereo|feat|ft)\b.*$"#,
        ]
        for pattern in extras {
            t = t.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        }
        t = t.lowercased().replacingOccurrences(of: "đ", with: "d")
        for apostrophe in ["'", "\u{2019}", "\u{2018}", "`"] { t = t.replacingOccurrences(of: apostrophe, with: "") }
        t = t.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        let kept = String(t.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " })
        return kept.split(whereSeparator: { $0 == " " }).joined(separator: " ")
    }

    private nonisolated static func pickClosest(
        _ records: [LRCLIBRecord],
        targetDuration: Double,
        maxDiff: Double
    ) -> LRCLIBRecord? {
        guard !records.isEmpty else { return nil }
        if targetDuration <= 0 { return records.first }
        return records
            .compactMap { rec -> (LRCLIBRecord, Double)? in
                guard let d = rec.duration else { return nil }
                let diff = abs(d - targetDuration)
                return diff <= maxDiff ? (rec, diff) : nil
            }
            .min(by: { $0.1 < $1.1 })?
            .0
    }

    private nonisolated static func payload(from record: LRCLIBRecord, key: String) -> LyricsPayload? {
        let synced = (record.syncedLyrics).map { LRCParser.parse($0) } ?? []
        let plain = record.plainLyrics?.trimmingCharacters(in: .whitespacesAndNewlines)
        let inst = record.instrumental ?? false
        let out = LyricsPayload(
            trackKey: key,
            synced: synced,
            plainText: (plain?.isEmpty == false) ? plain : nil,
            instrumental: inst && synced.isEmpty && (plain?.isEmpty ?? true),
            source: "LRCLIB"
        )
        return out.hasAnyContent ? out : nil
    }

    private nonisolated static func fetchJSON<T: Decodable>(url: URL, userAgent: String) async -> T? {
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            return nil
        }
    }

    private nonisolated static func stripTitleDecorations(_ raw: String) -> String {
        // Loại bỏ "(Official Video)", "[MV]", "(Remastered 2023)" khi search fallback
        let pattern = #"\s*[\(\[](?:official|mv|music\s*video|lyric|lyrics|audio|remaster(?:ed)?|live|hd|4k)[^\)\]]*[\)\]]"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let cleaned = re.stringByReplacingMatches(
            in: raw,
            range: NSRange(raw.startIndex..., in: raw),
            withTemplate: ""
        ).trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : cleaned
    }

    private nonisolated static func fetchAppleMusicEmbeddedLyrics() async -> String? {
        await withCheckedContinuation { cont in
            let script = [
                "tell application \"Music\"",
                "try",
                "set lyr to lyrics of current track",
                "return lyr",
                "on error",
                "return \"\"",
                "end try",
                "end tell"
            ]
            AppMusicBridge.osa(script) { out, _ in
                let trimmed = out?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                cont.resume(returning: trimmed.isEmpty ? nil : trimmed)
            }
        }
    }

    // MARK: Disk Cache

    private nonisolated static func cacheURL(for key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8))
        let hex = digest.prefix(12).map { String(format: "%02x", $0) }.joined()
        return cacheDirectory.appendingPathComponent("\(hex).json")
    }

    private nonisolated static func readDiskCache(for key: String) async -> LyricsPayload? {
        let url = cacheURL(for: key)
        return await Task.detached(priority: .utility) {
            guard let data = try? Data(contentsOf: url),
                  let decoded = try? JSONDecoder().decode(LyricsPayload.self, from: data),
                  decoded.trackKey == key else {
                return nil
            }
            return decoded
        }.value
    }

    private nonisolated static func writeDiskCache(_ payload: LyricsPayload) async {
        let dir = cacheDirectory
        let url = cacheURL(for: payload.trackKey)
        await Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(payload) {
                try? data.write(to: url, options: .atomic)
            }
            // Giữ tối đa 150 file cache gần nhất
            if let files = try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ), files.count > 160 {
                let sorted = files.sorted { a, b in
                    let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    return da > db
                }
                for old in sorted.dropFirst(150) {
                    try? FileManager.default.removeItem(at: old)
                }
            }
        }.value
    }
}

// MARK: - Hàng chờ Up Next & Yêu thích (Apple Music)

struct UpNextTrack: Identifiable, Equatable, Sendable {
    let id: Int       // offset từ bài hiện tại (1, 2, 3...)
    let title: String
    let artist: String
    let duration: TimeInterval
}

@MainActor
final class MediaExtrasService: ObservableObject {
    static let shared = MediaExtrasService()

    @Published var showUpNextPreview: Bool {
        didSet { UserDefaults.standard.set(showUpNextPreview, forKey: "showUpNextPreview") }
    }
    @Published private(set) var isAppleMusicTrack: Bool = false
    @Published private(set) var isFavorited: Bool? = nil
    @Published private(set) var upNext: [UpNextTrack] = []
    /// Đang phát ngẫu nhiên: thứ tự trong danh sách phát không cho biết bài kế tiếp, nên không liệt kê bài nào.
    @Published private(set) var isShuffling: Bool = false

    private var lastTrackKey: String = ""
    private var appleMusicDenied = false
    private var queryGeneration: Int = 0

    private init() {
        if UserDefaults.standard.object(forKey: "showUpNextPreview") == nil {
            self.showUpNextPreview = true
        } else {
            self.showUpNextPreview = UserDefaults.standard.bool(forKey: "showUpNextPreview")
        }
    }

    nonisolated static func isAppleMusic(_ np: NowPlaying?) -> Bool {
        guard let np else { return false }
        if np.pid > 0,
           let bundle = NSRunningApplication(processIdentifier: np.pid)?.bundleIdentifier,
           bundle == "com.apple.Music" {
            return true
        }
        return np.appName == "Music"
    }

    func onTrackChanged(_ np: NowPlaying?) {
        // Khối Nhạc tắt: không tải lời bài hát, không hỏi Music bài kế tiếp (coi như không có bài nào).
        let np = FeatureCenter.shared.isEnabled(.media) ? np : nil
        LyricsService.shared.loadIfNeeded(for: np)

        guard let np, !np.title.isEmpty else {
            lastTrackKey = ""
            isAppleMusicTrack = false
            isFavorited = nil
            isShuffling = false
            upNext = []
            return
        }

        let key = "\(np.pid)|\(np.title)|\(np.artist)|\(np.album)"
        guard key != lastTrackKey else { return }
        lastTrackKey = key

        let isMusic = Self.isAppleMusic(np)
        isAppleMusicTrack = isMusic
        guard isMusic, !appleMusicDenied else {
            isFavorited = nil
            isShuffling = false
            upNext = []
            return
        }

        queryGeneration += 1
        let gen = queryGeneration
        fetchAppleMusicExtras(generation: gen)
    }

    func clearDenied() {
        appleMusicDenied = false
        lastTrackKey = ""
    }

    func toggleFavorite() {
        guard isAppleMusicTrack, !appleMusicDenied else { return }
        let target = !(isFavorited ?? false)
        let previous = isFavorited
        isFavorited = target

        let script = [
            "tell application \"Music\"",
            "try",
            "set favorited of current track to \(target ? "true" : "false")",
            "return (favorited of current track) as text",
            "on error errMsg",
            "return \"ERR:\" & errMsg",
            "end try",
            "end tell"
        ]
        AppMusicBridge.osa(script) { [weak self] out, err in
            Task { @MainActor in
                guard let self else { return }
                if let err, err.contains("-1743") {
                    self.appleMusicDenied = true
                    self.isFavorited = previous
                    return
                }
                let trimmed = out?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if trimmed == "true" {
                    self.isFavorited = true
                } else if trimmed == "false" {
                    self.isFavorited = false
                } else {
                    self.isFavorited = previous
                }
            }
        }
    }

    func playUpNext(_ track: UpNextTrack) {
        guard isAppleMusicTrack else { return }
        if track.id == 1 {
            MediaHub.shared?.command("next")
            return
        }
        let offset = track.id
        let script = [
            "tell application \"Music\"",
            "try",
            "set idx to index of current track",
            "set targetTrack to track (idx + \(offset)) of current playlist",
            "play targetTrack",
            "end try",
            "end tell"
        ]
        AppMusicBridge.osa(script) { _, _ in
            Task { @MainActor in
                AppMusicBridge.shared?.pollSoon()
            }
        }
    }

    private func fetchAppleMusicExtras(generation: Int) {
        let script = [
            "tell application \"Music\"",
            "set favOut to \"na\"",
            "try",
            "set favOut to (favorited of current track) as text",
            "end try",
            "set shuffleOut to \"false\"",
            "try",
            "set shuffleOut to (shuffle enabled) as text",
            "end try",
            "set outLines to {\"FAV\" & tab & favOut, \"SHUF\" & tab & shuffleOut}",
            "if shuffleOut is not \"true\" then",
            "try",
            "set pl to current playlist",
            "set idx to index of current track",
            "set totalTracks to count of tracks of pl",
            "set maxIdx to idx + 5",
            "if maxIdx > totalTracks then set maxIdx to totalTracks",
            "repeat with i from (idx + 1) to maxIdx",
            "set tr to track i of pl",
            "set end of outLines to (\"NEXT\" & tab & (i - idx) & tab & (name of tr) & tab & (artist of tr) & tab & (duration of tr))",
            "end repeat",
            "end try",
            "end if",
            "set AppleScript's text item delimiters to linefeed",
            "return outLines as text",
            "end tell"
        ]
        AppMusicBridge.osa(script) { [weak self] out, err in
            Task { @MainActor in
                guard let self, self.queryGeneration == generation else { return }
                if let err, err.contains("-1743") {
                    self.appleMusicDenied = true
                    self.isFavorited = nil
                    self.isShuffling = false
                    self.upNext = []
                    return
                }
                guard let out else { return }
                let parsed = Self.parseExtrasOutput(out)
                self.isFavorited = parsed.favorited
                self.isShuffling = parsed.shuffling
                self.upNext = parsed.upNext
            }
        }
    }

    /// Tách kết quả AppleScript: `FAV`, `SHUF`, `NEXT`. Đang phát ngẫu nhiên thì bỏ hết bài "kế tiếp" (chúng là bài kế trong danh sách, không phải bài sẽ phát).
    nonisolated static func parseExtrasOutput(_ out: String) -> (favorited: Bool?, shuffling: Bool, upNext: [UpNextTrack]) {
        var fav: Bool? = nil
        var shuffling = false
        var tracks: [UpNextTrack] = []
        for line in out.components(separatedBy: .newlines) {
            let cols = line.components(separatedBy: "\t")
            guard let kind = cols.first else { continue }
            if kind == "FAV", cols.count >= 2 {
                let v = cols[1].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if v == "true" { fav = true }
                else if v == "false" { fav = false }
            } else if kind == "SHUF", cols.count >= 2 {
                shuffling = cols[1].trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "true"
            } else if kind == "NEXT", cols.count >= 5 {
                let offset = Int(cols[1]) ?? (tracks.count + 1)
                let title = cols[2].trimmingCharacters(in: .whitespacesAndNewlines)
                let artist = cols[3].trimmingCharacters(in: .whitespacesAndNewlines)
                let dur = Double(cols[4].replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
                if !title.isEmpty {
                    tracks.append(UpNextTrack(id: offset, title: title, artist: artist, duration: dur))
                }
            }
        }
        return (fav, shuffling, shuffling ? [] : tracks)
    }
}
