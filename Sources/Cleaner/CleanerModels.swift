// Super Notch — Mô hình dữ liệu & Cài đặt cho Giai đoạn 5 (Dọn dẹp & Gỡ ứng dụng CleanMyMac).

import Foundation
import SwiftUI

enum CleanerSubTab: String, CaseIterable, NotchSubTabItem {
    case junk
    case apps
    case largeFiles
    case startup

    var id: String { rawValue }

    var title: String {
        switch self {
        case .junk: return L("Rác", "Junk")
        case .apps: return L("Gỡ app", "Apps")
        case .largeFiles: return L("File lớn", "Large")
        case .startup: return L("Khởi động", "Startup")
        }
    }

    var symbol: String {
        switch self {
        case .junk: return "sparkles"
        case .apps: return "shippingbox"
        case .largeFiles: return "doc.text.magnifyingglass"
        case .startup: return "power"
        }
    }
}

enum CleanerDetailSection: String, CaseIterable, Identifiable, Sendable {
    case junk
    case apps
    case largeFiles
    case startup
    case maintenance

    var id: String { rawValue }

    init(subTab: CleanerSubTab) {
        switch subTab {
        case .junk: self = .junk
        case .apps: self = .apps
        case .largeFiles: self = .largeFiles
        case .startup: self = .startup
        }
    }

    var title: String {
        switch self {
        case .junk: return L("Rác hệ thống", "System Junk")
        case .apps: return L("Gỡ ứng dụng", "Uninstaller")
        case .largeFiles: return L("File lớn & cũ", "Large & Old")
        case .startup: return L("Mục khởi động", "Startup Items")
        case .maintenance: return L("Bảo trì hệ thống", "Maintenance")
        }
    }

    var symbol: String {
        switch self {
        case .junk: return "sparkles"
        case .apps: return "shippingbox"
        case .largeFiles: return "doc.text.magnifyingglass"
        case .startup: return "power"
        case .maintenance: return "wrench.and.screwdriver"
        }
    }
}

enum JunkCategory: String, CaseIterable, Identifiable, Sendable {
    case userCaches
    case userLogs
    case xcodeDeveloper
    case browserCaches
    case downloadsInstallers
    case trash

    var id: String { rawValue }

    var title: String {
        switch self {
        case .userCaches: return L("Bộ nhớ đệm ứng dụng", "App Caches")
        case .userLogs: return L("Nhật ký hệ thống & app", "App & System Logs")
        case .xcodeDeveloper: return L("Bộ đệm Xcode & Dev", "Xcode & Dev Caches")
        case .browserCaches: return L("Bộ đệm trình duyệt", "Browser Caches")
        case .downloadsInstallers: return L("Bộ cài .dmg/.pkg cũ", "Old .dmg/.pkg Installers")
        case .trash: return L("Thùng rác", "Trash Bin")
        }
    }

    var subtitle: String {
        switch self {
        case .userCaches: return L("~/Library/Caches (tự bỏ qua app đang chạy)", "~/Library/Caches (skips running apps)")
        case .userLogs: return "~/Library/Logs"
        case .xcodeDeveloper: return L("DerivedData, Simulator, Homebrew, npm, pip", "DerivedData, Simulator, Homebrew, npm, pip")
        case .browserCaches: return L("Chrome, Brave, Edge, Arc, Firefox (bỏ qua khi đang mở)", "Chrome, Brave, Edge, Arc, Firefox (skips open browsers)")
        case .downloadsInstallers: return L("File cài đặt > 14 ngày trong Tải về", "Installers > 14 days old in Downloads")
        case .trash: return L("Các mục đang nằm trong Thùng rác (~/.Trash)", "Items currently in ~/.Trash")
        }
    }

    var symbol: String {
        switch self {
        case .userCaches: return "archivebox"
        case .userLogs: return "doc.plaintext"
        case .xcodeDeveloper: return "hammer.fill"
        case .browserCaches: return "globe"
        case .downloadsInstallers: return "shippingbox.and.arrow.backward.fill"
        case .trash: return "trash.fill"
        }
    }

    var tint: Color {
        switch self {
        case .userCaches: return Color(red: 0.32, green: 0.86, blue: 0.72)
        case .userLogs: return .cyan
        case .xcodeDeveloper: return .orange
        case .browserCaches: return .blue
        case .downloadsInstallers: return .purple
        case .trash: return .red
        }
    }

    var defaultSelected: Bool {
        switch self {
        case .userCaches, .userLogs, .xcodeDeveloper, .browserCaches: return true
        case .downloadsInstallers, .trash: return false
        }
    }
}

struct JunkFileItem: Identifiable, Sendable, Hashable {
    var id: String { url.path }
    let url: URL
    let name: String
    let category: JunkCategory
    let bytes: Int64
    let isDirectory: Bool
}

struct JunkScanGroup: Identifiable, Sendable {
    var id: JunkCategory { category }
    let category: JunkCategory
    var items: [JunkFileItem]
    var totalBytes: Int64
    var isSelected: Bool
    var requiresPermission: Bool = false
    var rootURL: URL?

    var formattedSize: String { CleanerFormat.bytes(totalBytes) }
}

enum AppLeftoverKind: String, Sendable {
    case appSupport
    case caches
    case preferences
    case containers
    case savedState
    case logs
    case webData
    case launchAgent
    case groupContainers

    var title: String {
        switch self {
        case .appSupport: return "Application Support"
        case .caches: return "Caches"
        case .preferences: return "Preferences"
        case .containers: return "Containers"
        case .savedState: return "Saved State"
        case .logs: return "Logs"
        case .webData: return "WebKit / HTTP"
        case .launchAgent: return "Launch Agents"
        case .groupContainers: return "Group Containers"
        }
    }
}

struct AppLeftoverItem: Identifiable, Sendable, Hashable {
    var id: String { url.path }
    let url: URL
    let name: String
    let kind: AppLeftoverKind
    let bytes: Int64
}

struct InstalledAppInfo: Identifiable, Sendable {
    var id: String { url.path }
    let url: URL
    let name: String
    let bundleIdentifier: String
    let version: String
    let appBytes: Int64
    let leftovers: [AppLeftoverItem]
    var lastUsedDate: Date? = nil

    var leftoverBytes: Int64 { leftovers.reduce(0) { $0 + $1.bytes } }
    var totalBytes: Int64 { appBytes + leftoverBytes }

    var lastUsedText: String? {
        guard let lastUsedDate else { return nil }
        let days = Int(max(0, Date().timeIntervalSince(lastUsedDate)) / 86_400)
        if days < 1 { return L("Hôm nay", "Today") }
        return L("\(CleanerFormat.shortAge(days: days)) trước", "\(CleanerFormat.shortAge(days: days)) ago")
    }
}

enum LargeFileKind: String, CaseIterable, Identifiable, Sendable {
    case all
    case video
    case installer
    case archive
    case other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return L("Tất cả", "All")
        case .video: return L("Video", "Videos")
        case .installer: return L("Bộ cài", "Installers")
        case .archive: return L("File nén", "Archives")
        case .other: return L("Khác", "Other")
        }
    }

    var symbol: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .video: return "film"
        case .installer: return "shippingbox.fill"
        case .archive: return "doc.zipper"
        case .other: return "doc"
        }
    }

    nonisolated static func classify(url: URL) -> LargeFileKind {
        switch url.pathExtension.lowercased() {
        case "mp4", "mov", "mkv", "avi", "m4v", "webm", "mts", "prores":
            return .video
        case "dmg", "pkg", "iso", "xip":
            return .installer
        case "zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar", "zst":
            return .archive
        default:
            return .other
        }
    }
}

struct LargeOldFileItem: Identifiable, Sendable, Hashable {
    var id: String { url.path }
    let url: URL
    let name: String
    let folderName: String
    let bytes: Int64
    let ageDays: Int
    let isOld: Bool
    var fileKind: LargeFileKind = .other
}

enum StartupScope: String, Sendable {
    case userAgent
    case globalAgent
    case globalDaemon

    var title: String {
        switch self {
        case .userAgent: return L("Người dùng", "User")
        case .globalAgent: return L("Hệ thống (Agent)", "Global Agent")
        case .globalDaemon: return L("Hệ thống (Daemon)", "System Daemon")
        }
    }

    var tint: Color {
        switch self {
        case .userAgent: return Color(red: 0.32, green: 0.86, blue: 0.72)
        case .globalAgent: return .orange
        case .globalDaemon: return .indigo
        }
    }
}

struct StartupAgentItem: Identifiable, Sendable, Hashable {
    var id: String { plistURL.path }
    let label: String
    let programName: String
    let executablePath: String?
    let plistURL: URL
    let scope: StartupScope
    var isEnabled: Bool
    let isWritable: Bool
    let isOrphaned: Bool
}

struct AppLeftoverNotification: Equatable, Sendable {
    let id: UUID
    let appName: String
    let bundleIdentifier: String
    let leftovers: [AppLeftoverItem]
    let totalBytes: Int64
}

enum MaintenanceTaskKind: String, CaseIterable, Identifiable, Sendable {
    case flushDNS
    case resetQuickLook
    case rebuildLaunchServices
    case cleanOrphanedAgents
    case restartFinder
    case restartDock

    var id: String { rawValue }

    var title: String {
        switch self {
        case .flushDNS:
            return L("Làm sạch bộ nhớ đệm DNS", "Flush DNS Cache")
        case .resetQuickLook:
            return L("Làm mới bộ đệm xem nhanh Quick Look", "Reset Quick Look Cache")
        case .rebuildLaunchServices:
            return L("Dựng lại chỉ mục Mở bằng… (LaunchServices)", "Rebuild LaunchServices Index")
        case .cleanOrphanedAgents:
            return L("Dọn LaunchAgent mồ côi của người dùng", "Clean Orphaned User LaunchAgents")
        case .restartFinder:
            return L("Khởi động lại Finder", "Relaunch Finder")
        case .restartDock:
            return L("Khởi động lại Dock", "Relaunch Dock")
        }
    }

    var subtitle: String {
        switch self {
        case .flushDNS:
            return L("Xoá cache phân giải tên miền cũ khi mạng chậm hoặc vừa đổi DNS/hosts.",
                     "Clears cached DNS lookups when domains fail to resolve or after host/DNS edits.")
        case .resetQuickLook:
            return L("Làm mới trình tạo ảnh thu nhỏ của Finder khi icon file hoặc xem nhanh bị lỗi.",
                     "Rebuilds Finder thumbnail previews when file icons or Quick Look previews glitch.")
        case .rebuildLaunchServices:
            return L("Xoá trùng lặp ứng dụng trong menu chuột phải Mở bằng… (giới hạn phạm vi người dùng).",
                     "Fixes duplicate entries in Finder's Open With menu safely within user scope.")
        case .cleanOrphanedAgents:
            return L("Chuyển các file .plist trong ~/Library/LaunchAgents trỏ tới file thực thi không còn tồn tại vào Thùng rác.",
                     "Moves user .plist agents whose executable binary no longer exists into Trash.")
        case .restartFinder:
            return L("Khởi động lại Finder khi cửa sổ thư mục bị đơ, sai huy hiệu đồng bộ hoặc lỗi hiển thị.",
                     "Restarts Finder when directory views freeze or icon/badge caches glitch.")
        case .restartDock:
            return L("Khởi động lại Dock & thanh chuyển không gian khi bị treo hoặc sai thứ tự.",
                     "Restarts Dock and Space chrome cleanly when animations or thumbnails hang.")
        }
    }

    var symbol: String {
        switch self {
        case .flushDNS: return "network"
        case .resetQuickLook: return "eye"
        case .rebuildLaunchServices: return "arrow.triangle.2.circlepath"
        case .cleanOrphanedAgents: return "bandage"
        case .restartFinder: return "face.smiling"
        case .restartDock: return "dock.rectangle"
        }
    }

    var tint: Color {
        switch self {
        case .flushDNS: return .cyan
        case .resetQuickLook: return .blue
        case .rebuildLaunchServices: return .purple
        case .cleanOrphanedAgents: return .orange
        case .restartFinder: return .teal
        case .restartDock: return .indigo
        }
    }
}

struct CleanerDiskSummary: Sendable {
    let totalBytes: Int64
    let availableBytes: Int64
    let trashBytes: Int64?
    let trashRequiresFDA: Bool
    var purgeableBytes: Int64 = 0

    var usedBytes: Int64 { max(0, totalBytes - availableBytes) }
    var usedFraction: Double {
        totalBytes > 0 ? min(1, max(0, Double(usedBytes) / Double(totalBytes))) : 0
    }
    var purgeableFraction: Double {
        totalBytes > 0 ? min(1, max(0, Double(purgeableBytes) / Double(totalBytes))) : 0
    }
}

@MainActor
final class CleanerSettings: ObservableObject {
    static let shared = CleanerSettings()

    @AppStorage("cleaner.moveToTrashByDefault") var moveToTrashByDefault: Bool = true
    @AppStorage("cleaner.includeDeveloperCaches") var includeDeveloperCaches: Bool = true
    @AppStorage("cleaner.autoScanOnOpen") var autoScanOnOpen: Bool = true
    @AppStorage("cleaner.watchAppTrashLeftovers") var watchAppTrashLeftovers: Bool = true
    @AppStorage("cleaner.largeFileMinMB") var largeFileMinMB: Int = 100
    @AppStorage("cleaner.oldFileDays") var oldFileDays: Int = 90

    private init() {}
}

enum CleanerFormat {
    static let bootVolumeName: String = {
        let name = FileManager.default.displayName(atPath: "/")
        return name.isEmpty ? "Macintosh HD" : name
    }()

    nonisolated static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, count), countStyle: .file)
    }

    nonisolated static func shortAge(days: Int) -> String {
        if days >= 365 {
            let y = max(1, days / 365)
            return L("\(y) năm", "\(y)y")
        }
        if days >= 30 {
            let m = max(1, days / 30)
            return L("\(m) tháng", "\(m)mo")
        }
        return L("\(max(1, days)) ngày", "\(max(1, days))d")
    }
}
