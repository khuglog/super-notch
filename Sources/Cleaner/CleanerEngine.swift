// Super Notch — Công cụ quét rác, gỡ app sạch file thừa, tìm file lớn/cũ & quản lý mục khởi động (Giai đoạn 5).

import AppKit
import CoreServices
import Foundation
import SwiftUI

enum CleanerFileIcons {
    private static let cache = NSCache<NSString, NSImage>()

    @MainActor
    static func icon(forFile path: String) -> NSImage {
        let key = path as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        let img = NSWorkspace.shared.icon(forFile: path)
        cache.setObject(img, forKey: key)
        return img
    }
}

@MainActor
final class CleanerManager: ObservableObject {
    static let shared = CleanerManager()

    @Published var disk: CleanerDiskSummary?
    @Published var junkGroups: [JunkScanGroup] = []
    @Published var isScanningJunk = false
    @Published var isCleaningJunk = false

    @Published var installedApps: [InstalledAppInfo] = []
    @Published var selectedAppID: String?
    @Published var isScanningApps = false

    @Published var largeFiles: [LargeOldFileItem] = []
    @Published var isScanningLargeFiles = false

    @Published var startupItems: [StartupAgentItem] = []
    @Published var isScanningStartup = false

    @Published var runningMaintenanceTask: MaintenanceTaskKind?
    @Published var maintenanceResults: [MaintenanceTaskKind: String] = [:]

    @Published var statusMessage: String?
    @Published private(set) var hasCompletedInitialScan = false

    private var statusClearWork: DispatchWorkItem?
    private var pendingRescanAfterClean = false

    private init() {}

    var selectedJunkBytes: Int64 {
        junkGroups.filter(\.isSelected).reduce(0) { $0 + $1.totalBytes }
    }

    var totalReclaimableBytes: Int64 {
        junkGroups.reduce(0) { $0 + $1.totalBytes }
    }

    var selectedApp: InstalledAppInfo? {
        if let id = selectedAppID, let hit = installedApps.first(where: { $0.id == id }) {
            return hit
        }
        return installedApps.first
    }

    // MARK: - Điều phối chung

    func scanAllIfNeeded() {
        refreshStorageOnly()
        guard !hasCompletedInitialScan else { return }
        hasCompletedInitialScan = true
        if CleanerSettings.shared.autoScanOnOpen {
            scanJunk()
            scanApps()
            scanLargeFiles()
            scanStartupItems()
        }
    }

    func scanAll() {
        hasCompletedInitialScan = true
        refreshStorageOnly()
        scanJunk()
        scanApps()
        scanLargeFiles()
        scanStartupItems()
    }

    func refreshStorageOnly() {
        Task.detached(priority: .utility) {
            let summary = Self.computeDiskSummary(knownTrashBytes: nil, trashRequiresFDA: false)
            await MainActor.run {
                self.disk = summary
            }
        }
    }

    func handleDeveloperCachesSettingChanged(enabled: Bool) {
        if !enabled {
            if let idx = junkGroups.firstIndex(where: { $0.category == .xcodeDeveloper }) {
                junkGroups[idx].items = []
                junkGroups[idx].totalBytes = 0
                junkGroups[idx].isSelected = false
            }
        } else if hasCompletedInitialScan {
            if isScanningJunk {
                pendingRescanAfterClean = true
            } else {
                scanJunk()
            }
        }
    }

    func handleLargeFileSettingsChanged() {
        if hasCompletedInitialScan {
            scanLargeFiles()
        }
    }

    func flashStatus(_ text: String, duration: Double = 3.5) {
        statusMessage = text
        statusClearWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.statusMessage = nil
        }
        statusClearWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    // MARK: - Quét & Dọn rác hệ thống

    func scanJunk() {
        guard !isScanningJunk else { return }
        isScanningJunk = true
        let includeDev = CleanerSettings.shared.includeDeveloperCaches
        let existingSelection = Dictionary(uniqueKeysWithValues: junkGroups.map { ($0.category, $0.isSelected) })
        let runningBundleIDs = Set(
            NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier?.lowercased() }
        )

        Task.detached(priority: .utility) {
            let result = Self.collectJunkGroups(
                includeDeveloperCaches: includeDev,
                existingSelection: existingSelection,
                runningBundleIDs: runningBundleIDs
            )
            let summary = Self.computeDiskSummary(
                knownTrashBytes: result.trashBytes,
                trashRequiresFDA: result.trashPermDenied
            )
            await MainActor.run {
                self.junkGroups = result.groups
                self.disk = summary
                self.isScanningJunk = false
                if self.pendingRescanAfterClean {
                    self.pendingRescanAfterClean = false
                    self.scanJunk()
                }
            }
        }
    }

    func setJunkCategory(_ category: JunkCategory, selected: Bool) {
        guard let idx = junkGroups.firstIndex(where: { $0.category == category }) else { return }
        junkGroups[idx].isSelected = selected
    }

    func setAllJunkSelected(_ selected: Bool) {
        for idx in junkGroups.indices {
            if junkGroups[idx].category == .trash && selected && junkGroups[idx].totalBytes == 0 {
                continue
            }
            junkGroups[idx].isSelected = selected
        }
    }

    func cleanSelectedJunk() {
        guard !isCleaningJunk else { return }
        let selectedGroups = junkGroups.filter { $0.isSelected && !$0.items.isEmpty }
        guard !selectedGroups.isEmpty else {
            flashStatus(L("Chưa chọn nhóm rác nào để dọn.", "Select at least one junk category to clean."))
            return
        }

        let moveToTrash = CleanerSettings.shared.moveToTrashByDefault
        let includesTrashBin = selectedGroups.contains { $0.category == .trash }
        let itemsToClean = selectedGroups.flatMap(\.items)
        let totalCount = itemsToClean.count
        let plannedBytes = selectedGroups.reduce(Int64(0)) { $0 + $1.totalBytes }

        // Các mục trong Thùng rác hoặc khi tắt "Chuyển vào Thùng rác" sẽ xoá vĩnh viễn: luôn hỏi xác nhận rõ ràng.
        if !moveToTrash || includesTrashBin {
            let alert = NSAlert()
            alert.alertStyle = .warning
            if includesTrashBin && !moveToTrash {
                alert.messageText = L("Xoá vĩnh viễn \(totalCount) mục (\(CleanerFormat.bytes(plannedBytes)))?",
                                      "Permanently delete \(totalCount) item(s) (\(CleanerFormat.bytes(plannedBytes)))?")
                alert.informativeText = L("Bao gồm cả Thùng rác và chế độ xoá trực tiếp đang bật. Thao tác này không thể hoàn tác.",
                                          "Includes Trash items and permanent delete mode is active. This cannot be undone.")
            } else if includesTrashBin {
                alert.messageText = L("Dọn sạch cả Thùng rác?", "Empty Trash items as well?")
                alert.informativeText = L("Các mục trong Thùng rác sẽ bị xoá vĩnh viễn; các nhóm khác vẫn được chuyển an toàn vào Thùng rác.",
                                          "Items already in Trash will be permanently deleted; other categories still move safely to Trash.")
            } else {
                alert.messageText = L("Xoá vĩnh viễn \(totalCount) mục rác (\(CleanerFormat.bytes(plannedBytes)))?",
                                      "Permanently delete \(totalCount) junk item(s) (\(CleanerFormat.bytes(plannedBytes)))?")
                alert.informativeText = L("Bạn đã tắt tuỳ chọn chuyển vào Thùng rác trong Cài đặt. Hành động này không thể hoàn tác.",
                                          "Move to Trash by default is disabled in Settings. This cannot be undone.")
            }
            alert.addButton(withTitle: L("Dọn ngay", "Clean Now"))
            alert.addButton(withTitle: L("Huỷ", "Cancel"))
            NSApp.activate()
            if alert.runModal() != .alertFirstButtonReturn {
                return
            }
        }

        isCleaningJunk = true
        Task.detached(priority: .userInitiated) {
            let result = Self.performClean(items: itemsToClean, moveToTrash: moveToTrash)
            await MainActor.run {
                self.isCleaningJunk = false
                let msg = moveToTrash && !includesTrashBin
                    ? L("Đã chuyển \(result.cleanedCount) mục vào Thùng rác (\(CleanerFormat.bytes(result.freedBytes)))",
                        "Moved \(result.cleanedCount) item(s) to Trash (\(CleanerFormat.bytes(result.freedBytes)))")
                    : L("Đã giải phóng \(CleanerFormat.bytes(result.freedBytes)) (\(result.cleanedCount) mục)",
                        "Freed \(CleanerFormat.bytes(result.freedBytes)) (\(result.cleanedCount) item(s))")
                self.flashStatus(msg, duration: 4.5)
                if result.freedBytes > 0 {
                    AppDelegate.shared?.model.showTransient(
                        .message(symbol: "sparkles", title: L("Đã dọn dẹp", "Cleanup Complete"), detail: msg),
                        seconds: 3.5
                    )
                }
                if self.isScanningJunk {
                    self.pendingRescanAfterClean = true
                } else {
                    self.scanJunk()
                }
            }
        }
    }

    // MARK: - Quét & Gỡ ứng dụng + File thừa

    func scanApps() {
        guard !isScanningApps else { return }
        isScanningApps = true
        let runningBundles = Set(
            NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier?.lowercased() }
        )

        Task.detached(priority: .utility) {
            let apps = Self.collectInstalledApps(runningBundleIDs: runningBundles)
            await MainActor.run {
                self.installedApps = apps
                if let sel = self.selectedAppID, apps.contains(where: { $0.id == sel }) {
                    self.selectedAppID = sel
                } else {
                    self.selectedAppID = apps.first?.id
                }
                self.isScanningApps = false
            }
        }
    }

    func uninstallApp(_ app: InstalledAppInfo, includeLeftovers: Bool = true) {
        let leftoverTotal = includeLeftovers ? app.leftoverBytes : 0
        let total = app.appBytes + leftoverTotal

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("Gỡ \(app.name) (\(CleanerFormat.bytes(total)))?",
                              "Uninstall \(app.name) (\(CleanerFormat.bytes(total)))?")
        let extra = includeLeftovers && !app.leftovers.isEmpty
            ? L(" và \(app.leftovers.count) tệp thừa liên quan", " and \(app.leftovers.count) leftover item(s)")
            : ""
        alert.informativeText = L("Ứng dụng\(extra) sẽ được chuyển an toàn vào Thùng rác (có thể khôi phục nếu cần).",
                                  "\(app.name)\(extra) will be moved safely to Trash (recoverable until emptied).")
        alert.addButton(withTitle: L("Chuyển vào Thùng rác", "Move to Trash"))
        alert.addButton(withTitle: L("Huỷ", "Cancel"))
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        // Thử thoát app nếu đang chạy trước khi gỡ.
        let bundleID = app.bundleIdentifier
        Task { @MainActor in
            await self.terminateRunningApp(bundleIdentifier: bundleID)

            let targetLeftovers = includeLeftovers ? app.leftovers : []
            let appURL = app.url
            let knownAppBytes = app.appBytes
            AppTrashLeftoverWatcher.shared.markHandledUninstall(appURL: appURL)
            let result = await Task.detached(priority: .userInitiated) {
                Self.performUninstall(appURL: appURL, appBytes: knownAppBytes, leftovers: targetLeftovers)
            }.value

            if result.appTrashed {
                let msg = L("Đã chuyển \(app.name) vào Thùng rác (\(CleanerFormat.bytes(result.freedBytes)))",
                            "Moved \(app.name) to Trash (\(CleanerFormat.bytes(result.freedBytes)))")
                flashStatus(msg, duration: 4.5)
                AppDelegate.shared?.model.showTransient(
                    .message(symbol: "shippingbox.fill", title: L("Đã gỡ ứng dụng", "App Uninstalled"), detail: msg),
                    seconds: 3.5
                )
            } else {
                flashStatus(L("macOS yêu cầu kéo \(app.name) vào Thùng rác trong Finder",
                              "macOS requires dragging \(app.name) to Trash in Finder"), duration: 4.5)
                NSWorkspace.shared.activateFileViewerSelecting([appURL])
            }
            refreshStorageOnly()
            scanApps()
        }
    }

    private func terminateRunningApp(bundleIdentifier: String) async {
        guard !bundleIdentifier.isEmpty else { return }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
        let myPID = ProcessInfo.processInfo.processIdentifier
        var terminatedAny = false
        for proc in running where proc.processIdentifier != myPID {
            _ = proc.terminate()
            terminatedAny = true
        }
        if terminatedAny {
            try? await Task.sleep(for: .milliseconds(400))
        }
    }

    func resetApp(_ app: InstalledAppInfo) {
        guard !app.leftovers.isEmpty else {
            flashStatus(L("\(app.name) chưa có dữ liệu/cấu hình thừa để đặt lại",
                          "\(app.name) has no leftover settings or caches to reset"))
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("Đặt lại \(app.name) (\(CleanerFormat.bytes(app.leftoverBytes)))?",
                              "Reset \(app.name) (\(CleanerFormat.bytes(app.leftoverBytes)))?")
        alert.informativeText = L("Giữ nguyên gói \(app.name).app, chỉ chuyển \(app.leftovers.count) tệp cấu hình, cache và container vào Thùng rác.",
                                  "Keeps \(app.name).app installed and moves \(app.leftovers.count) settings, cache & container file(s) safely to Trash.")
        alert.addButton(withTitle: L("Đặt lại ứng dụng", "Reset App"))
        alert.addButton(withTitle: L("Huỷ", "Cancel"))
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let bundleID = app.bundleIdentifier
        let leftovers = app.leftovers
        Task { @MainActor in
            await self.terminateRunningApp(bundleIdentifier: bundleID)

            let result = await Task.detached(priority: .userInitiated) {
                Self.trashLeftovers(leftovers)
            }.value

            if result.trashedCount > 0 {
                let msg = L("Đã đặt lại \(app.name): xoá \(result.trashedCount) tệp thừa (\(CleanerFormat.bytes(result.freedBytes)))",
                            "Reset \(app.name): trashed \(result.trashedCount) item(s) (\(CleanerFormat.bytes(result.freedBytes)))")
                flashStatus(msg, duration: 4.5)
                AppDelegate.shared?.model.showTransient(
                    .message(symbol: "arrow.counterclockwise.circle.fill", title: L("Đã đặt lại ứng dụng", "App Reset Complete"), detail: msg),
                    seconds: 3.5
                )
            } else {
                flashStatus(L("Không thể đặt lại \(app.name) (thiếu quyền ghi vào Library)",
                              "Could not reset \(app.name) (Library permission denied)"), duration: 4.5)
            }
            refreshStorageOnly()
            scanApps()
        }
    }

    func cleanAppLeftoverNotification(_ note: AppLeftoverNotification) {
        AppDelegate.shared?.model.dismissTransient()
        Task.detached(priority: .userInitiated) {
            let result = Self.trashLeftovers(note.leftovers)
            await MainActor.run {
                if result.trashedCount > 0 {
                    let msg = L("Đã dọn \(result.trashedCount) tệp thừa của \(note.appName) (\(CleanerFormat.bytes(result.freedBytes)))",
                                "Cleaned \(result.trashedCount) leftover(s) from \(note.appName) (\(CleanerFormat.bytes(result.freedBytes)))")
                    self.flashStatus(msg, duration: 4.5)
                    AppDelegate.shared?.model.showTransient(
                        .message(symbol: "sparkles", title: L("Đã dọn tệp thừa", "Leftovers Cleaned"), detail: msg),
                        seconds: 3.0
                    )
                    self.refreshStorageOnly()
                } else {
                    self.flashStatus(L("Không thể chuyển tệp thừa của \(note.appName) vào Thùng rác",
                                       "Couldn't move leftovers for \(note.appName) to Trash"))
                }
                AppTrashLeftoverWatcher.shared.presentNextIfNeeded()
            }
        }
    }

    // MARK: - Tìm & Dọn file lớn / cũ

    func scanLargeFiles() {
        guard !isScanningLargeFiles else { return }
        isScanningLargeFiles = true
        let minMB = CleanerSettings.shared.largeFileMinMB
        let oldDays = CleanerSettings.shared.oldFileDays

        Task.detached(priority: .utility) {
            let items = Self.collectLargeOldFiles(minBytes: Int64(max(10, minMB)) * 1_000_000, oldDays: max(7, oldDays))
            await MainActor.run {
                self.largeFiles = items
                self.isScanningLargeFiles = false
            }
        }
    }

    func trashLargeFile(_ item: LargeOldFileItem) {
        let moveToTrash = CleanerSettings.shared.moveToTrashByDefault
        if !moveToTrash {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L("Xoá vĩnh viễn \"\(item.name)\" (\(CleanerFormat.bytes(item.bytes)))?",
                                  "Permanently delete \"\(item.name)\" (\(CleanerFormat.bytes(item.bytes)))?")
            alert.informativeText = L("Chế độ chuyển vào Thùng rác đang tắt. Hành động này không thể hoàn tác.",
                                      "Move to Trash is disabled. This cannot be undone.")
            alert.addButton(withTitle: L("Xoá vĩnh viễn", "Delete Permanently"))
            alert.addButton(withTitle: L("Huỷ", "Cancel"))
            NSApp.activate()
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }

        Task.detached(priority: .userInitiated) {
            let ok = Self.removeOrTrash(url: item.url, moveToTrash: moveToTrash)
            await MainActor.run {
                if ok {
                    self.largeFiles.removeAll { $0.id == item.id }
                    self.flashStatus(
                        moveToTrash
                            ? L("Đã chuyển \"\(item.name)\" vào Thùng rác (\(CleanerFormat.bytes(item.bytes)))",
                                "Moved \"\(item.name)\" to Trash (\(CleanerFormat.bytes(item.bytes)))")
                            : L("Đã xoá \"\(item.name)\" (\(CleanerFormat.bytes(item.bytes)))",
                                "Deleted \"\(item.name)\" (\(CleanerFormat.bytes(item.bytes)))")
                    )
                    self.refreshStorageOnly()
                } else {
                    self.flashStatus(L("Không thể xoá \"\(item.name)\" (thiếu quyền hoặc đang mở)",
                                       "Couldn't remove \"\(item.name)\" (permission denied or in use)"))
                }
            }
        }
    }

    // MARK: - Mục khởi động & Launch Agents

    func scanStartupItems() {
        guard !isScanningStartup else { return }
        isScanningStartup = true
        Task.detached(priority: .utility) {
            let items = Self.collectStartupItems()
            await MainActor.run {
                self.startupItems = items
                self.isScanningStartup = false
            }
        }
    }

    func toggleStartupItem(_ item: StartupAgentItem) {
        guard item.isWritable else {
            NSWorkspace.shared.activateFileViewerSelecting([item.plistURL])
            flashStatus(L("Mục hệ thống: đã mở trong Finder (cần quyền quản trị)",
                          "System-wide item: revealed in Finder (admin required)"))
            return
        }
        let targetEnable = !item.isEnabled
        Task.detached(priority: .userInitiated) {
            let ok = Self.applyUserLaunchAgentState(item: item, enable: targetEnable)
            let updated = Self.collectStartupItems()
            await MainActor.run {
                self.startupItems = updated
                if ok {
                    self.flashStatus(
                        targetEnable
                            ? L("Đã bật mục khởi động: \(item.programName)", "Enabled startup item: \(item.programName)")
                            : L("Đã tắt mục khởi động: \(item.programName)", "Disabled startup item: \(item.programName)")
                    )
                } else {
                    self.flashStatus(L("Không thể thay đổi \(item.programName) (kiểm tra quyền tệp)",
                                       "Could not update \(item.programName) (check file permissions)"))
                }
            }
        }
    }

    func trashStartupPlist(_ item: StartupAgentItem) {
        guard item.isWritable else {
            NSWorkspace.shared.activateFileViewerSelecting([item.plistURL])
            flashStatus(L("Mục hệ thống: đã mở trong Finder (cần quyền quản trị)",
                          "System-wide item: revealed in Finder (admin required)"))
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("Chuyển LaunchAgent \"\(item.programName)\" vào Thùng rác?",
                              "Move LaunchAgent \"\(item.programName)\" to Trash?")
        alert.informativeText = L("Super Notch sẽ tắt tác vụ nền (\(item.label)) và chuyển tệp .plist vào Thùng rác.",
                                  "Super Notch will unload \(item.label) and move its .plist to Trash.")
        alert.addButton(withTitle: L("Chuyển vào Thùng rác", "Move to Trash"))
        alert.addButton(withTitle: L("Huỷ", "Cancel"))
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        Task.detached(priority: .userInitiated) {
            let trashed = Self.unloadAndTrashStartupAgent(item)
            let updated = Self.collectStartupItems()
            await MainActor.run {
                self.startupItems = updated
                if trashed {
                    self.flashStatus(L("Đã chuyển LaunchAgent \"\(item.programName)\" vào Thùng rác",
                                       "Moved LaunchAgent \"\(item.programName)\" to Trash"))
                } else {
                    self.flashStatus(L("Không thể xoá \"\(item.programName)\" (kiểm tra quyền tệp)",
                                       "Couldn't trash \"\(item.programName)\" (check file permissions)"))
                }
            }
        }
    }

    // MARK: - Bảo trì hệ thống (Safe Maintenance)

    func runMaintenance(_ kind: MaintenanceTaskKind) {
        guard runningMaintenanceTask == nil else { return }
        runningMaintenanceTask = kind
        Task.detached(priority: .userInitiated) {
            let outcome = Self.performMaintenanceTask(kind)
            let refreshedStartup: [StartupAgentItem]? = (kind == .cleanOrphanedAgents) ? Self.collectStartupItems() : nil
            await MainActor.run {
                self.runningMaintenanceTask = nil
                self.maintenanceResults[kind] = outcome.summary
                if let refreshedStartup {
                    self.startupItems = refreshedStartup
                }
                self.flashStatus(outcome.summary, duration: 4.5)
                if outcome.succeeded {
                    AppDelegate.shared?.model.showTransient(
                        .message(symbol: kind.symbol, title: kind.title, detail: outcome.summary),
                        seconds: 3.0
                    )
                }
            }
        }
    }

    // MARK: - Mở tiện ích hệ thống

    func openTrash() {
        let trashURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
        NSWorkspace.shared.open(trashURL)
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func openSystemSettings(_ urlString: String) {
        AppDelegate.shared?.controller.collapse(restoreFocus: false)
        AppDelegate.shared?.lowerAllPanels()
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        }
    }

    func openLoginItemsSettings() {
        openSystemSettings("x-apple.systempreferences:com.apple.LoginItems-Settings.extension")
    }

    func openFullDiskAccessSettings() {
        openSystemSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
    }

    // MARK: - Quét hệ thống đồng bộ trên luồng nền (không giữ Enumerator qua async boundary)

    nonisolated private static func computeDiskSummary(knownTrashBytes: Int64?, trashRequiresFDA: Bool) -> CleanerDiskSummary? {
        let rootURL = URL(fileURLWithPath: "/")
        guard let vals = try? rootURL.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]),
              let total = vals.volumeTotalCapacity else { return nil }
        let availImportant = vals.volumeAvailableCapacityForImportantUsage ?? Int64(vals.volumeAvailableCapacity ?? 0)
        let availStandard = Int64(vals.volumeAvailableCapacity ?? 0)
        let purgeable = max(0, availImportant - availStandard)
        let trashURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
        var trashBytes = knownTrashBytes
        var trashFDA = trashRequiresFDA
        if trashBytes == nil && !trashFDA {
            do {
                _ = try FileManager.default.contentsOfDirectory(atPath: trashURL.path)
                trashBytes = directorySize(at: trashURL)
            } catch {
                trashFDA = true
            }
        }
        return CleanerDiskSummary(
            totalBytes: Int64(total),
            availableBytes: availImportant,
            trashBytes: trashBytes,
            trashRequiresFDA: trashFDA,
            purgeableBytes: purgeable
        )
    }

    nonisolated private static func directorySize(at url: URL) -> Int64 {
        let fm = FileManager.default
        guard let rootVals = try? url.resourceValues(forKeys: [
            .isSymbolicLinkKey,
            .isDirectoryKey,
            .totalFileAllocatedSizeKey,
            .fileAllocatedSizeKey,
            .fileSizeKey
        ]) else { return 0 }
        if rootVals.isSymbolicLink == true || rootVals.isDirectory != true {
            return Int64(rootVals.totalFileAllocatedSize ?? rootVals.fileAllocatedSize ?? rootVals.fileSize ?? 0)
        }
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [
                .isSymbolicLinkKey,
                .isRegularFileKey,
                .totalFileAllocatedSizeKey,
                .fileAllocatedSizeKey,
                .fileSizeKey
            ],
            options: []
        ) else { return 0 }
        var total: Int64 = 0
        for case let entry as URL in enumerator {
            guard let vals = try? entry.resourceValues(forKeys: [
                .isSymbolicLinkKey,
                .isRegularFileKey,
                .totalFileAllocatedSizeKey,
                .fileAllocatedSizeKey,
                .fileSizeKey
            ]) else { continue }
            if vals.isSymbolicLink == true {
                total += Int64(vals.totalFileAllocatedSize ?? vals.fileAllocatedSize ?? vals.fileSize ?? 0)
                continue
            }
            guard vals.isRegularFile == true else { continue }
            total += Int64(vals.totalFileAllocatedSize ?? vals.fileAllocatedSize ?? vals.fileSize ?? 0)
        }
        return total
    }

    nonisolated private static func collectJunkGroups(
        includeDeveloperCaches: Bool,
        existingSelection: [JunkCategory: Bool],
        runningBundleIDs: Set<String>
    ) -> (groups: [JunkScanGroup], trashBytes: Int64?, trashPermDenied: Bool) {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var groups: [JunkScanGroup] = []

        // 1. User Caches (~/Library/Caches)
        // Loại trừ cache hệ thống Apple, Super Notch, các thư mục đã tách sang nhóm Trình duyệt / Dev (tránh đếm trùng hoặc xoá nhầm khi tắt tuỳ chọn Dev) và app đang mở.
        let cachesURL = home.appendingPathComponent("Library/Caches")
        let protectedCaches: Set<String> = [
            "com.hungnguyen719.supernotch",
            "com.apple.cloudkit",
            "com.apple.bird",
            "com.apple.homed",
            "com.apple.spotlight",
            "com.apple.nsurlsessiond",
            "com.apple.safari",
            "com.apple.familycircle",
            "com.apple.passkit",
            "com.apple.geoservices",
            "com.apple.iconservices.store",
            "com.apple.apfsd",
            "google",
            "bravesoftware",
            "microsoft edge",
            "company.thebrowser.browser",
            "firefox",
            "vivaldi",
            "org.swift.swiftpm",
            "cocoapods",
            "homebrew",
            "pip",
            "yarn"
        ]
        let cacheItems = scanTopLevelChildren(
            in: cachesURL,
            category: .userCaches,
            minBytes: 128_000,
            excludingLowercasedNames: protectedCaches,
            runningBundleIDs: runningBundleIDs
        )
        groups.append(makeGroup(.userCaches, items: cacheItems, rootURL: cachesURL, selectionMap: existingSelection))

        // 2. User Logs (~/Library/Logs)
        let logsURL = home.appendingPathComponent("Library/Logs")
        let logItems = scanTopLevelChildren(
            in: logsURL,
            category: .userLogs,
            minBytes: 16_384,
            excludingLowercasedNames: ["com.hungnguyen719.supernotch"]
        )
        groups.append(makeGroup(.userLogs, items: logItems, rootURL: logsURL, selectionMap: existingSelection))

        // 3. Xcode & Developer Caches
        var devItems: [JunkFileItem] = []
        if includeDeveloperCaches {
            let derived = home.appendingPathComponent("Library/Developer/Xcode/DerivedData")
            devItems.append(contentsOf: scanTopLevelChildren(in: derived, category: .xcodeDeveloper, minBytes: 512_000))
            let simCache = home.appendingPathComponent("Library/Developer/CoreSimulator/Caches")
            devItems.append(contentsOf: scanTopLevelChildren(in: simCache, category: .xcodeDeveloper, minBytes: 512_000))

            let singleDevTargets: [(String, String)] = [
                ("Library/Developer/Xcode/iOS DeviceSupport", "iOS DeviceSupport"),
                ("Library/Caches/org.swift.swiftpm", "SwiftPM Cache"),
                ("Library/Caches/CocoaPods", "CocoaPods Cache"),
                ("Library/Caches/Homebrew", "Homebrew Cache"),
                (".npm/_cacache", "npm Cache"),
                ("Library/pnpm/store", "pnpm Store Cache"),
                ("Library/Caches/Yarn", "Yarn Cache"),
                ("Library/Caches/pip", "pip Cache"),
                (".cargo/registry/cache", "Cargo Registry Cache"),
                (".gradle/caches", "Gradle Caches")
            ]
            for (rel, label) in singleDevTargets {
                let u = home.appendingPathComponent(rel)
                if fm.fileExists(atPath: u.path) {
                    let bytes = directorySize(at: u)
                    if bytes >= 512_000 {
                        devItems.append(JunkFileItem(url: u, name: label, category: .xcodeDeveloper, bytes: bytes, isDirectory: true))
                    }
                }
            }
            devItems.sort { $0.bytes > $1.bytes }
        }
        groups.append(makeGroup(.xcodeDeveloper, items: devItems, rootURL: home.appendingPathComponent("Library/Developer"), selectionMap: existingSelection))

        // 4. Browser Caches (chỉ cache thuần, tuyệt đối không đụng cookie / profile / history; bỏ qua trình duyệt đang mở)
        let browserCacheTargets: [(rel: String, label: String, bundleID: String)] = [
            ("Library/Caches/Google/Chrome", "Google Chrome Cache", "com.google.chrome"),
            ("Library/Caches/BraveSoftware/Brave-Browser", "Brave Cache", "com.brave.browser"),
            ("Library/Caches/Microsoft Edge", "Microsoft Edge Cache", "com.microsoft.edgemac"),
            ("Library/Caches/company.thebrowser.Browser", "Arc Cache", "company.thebrowser.browser"),
            ("Library/Caches/Firefox", "Firefox Cache", "org.mozilla.firefox"),
            ("Library/Caches/Vivaldi", "Vivaldi Cache", "com.vivaldi.vivaldi")
        ]
        var browserItems: [JunkFileItem] = []
        for target in browserCacheTargets {
            if runningBundleIDs.contains(target.bundleID) { continue }
            let u = home.appendingPathComponent(target.rel)
            if fm.fileExists(atPath: u.path) {
                let bytes = directorySize(at: u)
                if bytes >= 128_000 {
                    browserItems.append(JunkFileItem(url: u, name: target.label, category: .browserCaches, bytes: bytes, isDirectory: true))
                }
            }
        }
        browserItems.sort { $0.bytes > $1.bytes }
        groups.append(makeGroup(.browserCaches, items: browserItems, rootURL: cachesURL, selectionMap: existingSelection))

        // 5. Old .dmg/.pkg installers in ~/Downloads (> 14 days)
        let downloadsURL = home.appendingPathComponent("Downloads")
        let cutoffDate = Date().addingTimeInterval(-14 * 86_400)
        var installerItems: [JunkFileItem] = []
        if let children = try? fm.contentsOfDirectory(
            at: downloadsURL,
            includingPropertiesForKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            for u in children {
                let ext = u.pathExtension.lowercased()
                guard ["dmg", "pkg", "iso", "xip"].contains(ext) else { continue }
                guard let vals = try? u.resourceValues(forKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey, .contentModificationDateKey]),
                      vals.isRegularFile == true else { continue }
                if let mod = vals.contentModificationDate, mod > cutoffDate { continue }
                let bytes = Int64(vals.totalFileAllocatedSize ?? vals.fileSize ?? 0)
                if bytes > 0 {
                    installerItems.append(JunkFileItem(url: u, name: u.lastPathComponent, category: .downloadsInstallers, bytes: bytes, isDirectory: false))
                }
            }
        }
        installerItems.sort { $0.bytes > $1.bytes }
        groups.append(makeGroup(.downloadsInstallers, items: installerItems, rootURL: downloadsURL, selectionMap: existingSelection))

        // 6. Trash (~/.Trash)
        let trashURL = home.appendingPathComponent(".Trash")
        var trashItems: [JunkFileItem] = []
        var trashPermDenied = false
        do {
            let children = try fm.contentsOfDirectory(
                at: trashURL,
                includingPropertiesForKeys: [.isDirectoryKey, .totalFileAllocatedSizeKey, .fileSizeKey],
                options: []
            )
            for u in children where u.lastPathComponent != ".DS_Store" {
                let isDir = (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                let bytes = directorySize(at: u)
                trashItems.append(JunkFileItem(url: u, name: u.lastPathComponent, category: .trash, bytes: bytes, isDirectory: isDir))
            }
            trashItems.sort { $0.bytes > $1.bytes }
        } catch {
            trashPermDenied = true
        }
        var trashGroup = makeGroup(.trash, items: trashItems, rootURL: trashURL, selectionMap: existingSelection)
        trashGroup.requiresPermission = trashPermDenied
        groups.append(trashGroup)

        let measuredTrash: Int64? = trashPermDenied ? nil : trashItems.reduce(Int64(0)) { $0 + $1.bytes }
        return (groups, measuredTrash, trashPermDenied)
    }

    nonisolated private static func scanTopLevelChildren(
        in dir: URL,
        category: JunkCategory,
        minBytes: Int64,
        excludingLowercasedNames: Set<String> = [],
        runningBundleIDs: Set<String> = []
    ) -> [JunkFileItem] {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        var items: [JunkFileItem] = []
        for u in children {
            let name = u.lastPathComponent
            let lower = name.lowercased()
            if excludingLowercasedNames.contains(lower) { continue }
            if !runningBundleIDs.isEmpty && (runningBundleIDs.contains(lower) || runningBundleIDs.contains(where: { lower.hasPrefix($0 + ".") })) {
                continue
            }
            let isDir = (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            let bytes = directorySize(at: u)
            guard bytes >= minBytes else { continue }
            items.append(JunkFileItem(url: u, name: name, category: category, bytes: bytes, isDirectory: isDir))
        }
        items.sort { $0.bytes > $1.bytes }
        return items
    }

    nonisolated private static func makeGroup(
        _ category: JunkCategory,
        items: [JunkFileItem],
        rootURL: URL,
        selectionMap: [JunkCategory: Bool]
    ) -> JunkScanGroup {
        let total = items.reduce(0) { $0 + $1.bytes }
        let selected = selectionMap[category] ?? category.defaultSelected
        return JunkScanGroup(
            category: category,
            items: items,
            totalBytes: total,
            isSelected: selected,
            requiresPermission: false,
            rootURL: rootURL
        )
    }

    /// Danh sách bảo vệ cứng (Protected Denylist): tuyệt đối chặn xoá mọi đường dẫn hệ thống,
    /// thư mục gốc cá nhân, khoá SSH/Keychain/Cloud, phiên làm việc AI hoặc mã nguồn `.git`/`.env`.
    nonisolated static func isProtectedPath(_ url: URL) -> Bool {
        let fm = FileManager.default
        let homeStd = fm.homeDirectoryForCurrentUser.standardizedFileURL.path
        let homeRes = fm.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path
        let homes = Array(Set([homeStd, homeRes]))

        var exactProtected: Set<String> = Set([
            "/", "/System", "/usr", "/bin", "/sbin",
            "/Applications", "/Library", "/Library/Keychains"
        ].map { $0.lowercased() })
        var dirProtectedPrefixes: [String] = [
            "/System/", "/usr/", "/bin/", "/sbin/",
            "/private/var/db/", "/var/db/", "/Library/Keychains/"
        ].map { $0.lowercased() }
        var itemOrTreeProtected: [String] = [
            "/Applications/SuperNotch.app"
        ].map { $0.lowercased() }

        for h in homes {
            let lh = h.lowercased()
            exactProtected.formUnion([
                lh,
                "\(lh)/desktop",
                "\(lh)/documents",
                "\(lh)/downloads",
                "\(lh)/library",
                "\(lh)/library/keychains",
                "\(lh)/library/application support",
                "\(lh)/library/caches",
                "\(lh)/library/preferences",
                "\(lh)/library/containers",
                "\(lh)/library/group containers"
            ])
            dirProtectedPrefixes.append("\(lh)/library/keychains/")
            itemOrTreeProtected.append(contentsOf: [
                "\(lh)/.ssh",
                "\(lh)/.gnupg",
                "\(lh)/.aws",
                "\(lh)/.kube",
                "\(lh)/.claude",
                "\(lh)/.config/claude",
                "\(lh)/.gemini",
                "\(lh)/.antigravity",
                "\(lh)/library/application support/supernotch",
                "\(lh)/applications/supernotch.app"
            ])
        }

        let candidates = [url.standardizedFileURL.path, url.resolvingSymlinksInPath().path]
        for rawPath in candidates {
            let trimmed = (rawPath.count > 1 && rawPath.hasSuffix("/")) ? String(rawPath.dropLast()) : rawPath
            let p = trimmed.lowercased()
            if exactProtected.contains(p) { return true }
            if dirProtectedPrefixes.contains(where: { p.hasPrefix($0) }) { return true }
            if itemOrTreeProtected.contains(where: { p == $0 || p.hasPrefix($0 + "/") }) { return true }
            let components = p.split(separator: "/")
            if components.contains(where: { $0 == ".git" || $0 == ".env" || $0.hasPrefix(".env.") }) {
                return true
            }
        }
        return false
    }

    nonisolated private static func removeOrTrash(url: URL, moveToTrash: Bool) -> Bool {
        guard !isProtectedPath(url) else { return false }
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return false }
        let fm = FileManager.default
        do {
            if moveToTrash {
                try fm.trashItem(at: url, resultingItemURL: nil)
            } else {
                try fm.removeItem(at: url)
            }
            return true
        } catch {
            return false
        }
    }

    nonisolated private static func performClean(items: [JunkFileItem], moveToTrash: Bool) -> (cleanedCount: Int, freedBytes: Int64) {
        var cleaned = 0
        var freed: Int64 = 0
        for item in items {
            let permanentForItem = (!moveToTrash) || item.category == .trash
            if removeOrTrash(url: item.url, moveToTrash: !permanentForItem) {
                cleaned += 1
                freed += item.bytes
            }
        }
        return (cleaned, freed)
    }

    // MARK: - Gỡ ứng dụng & Đặt lại

    struct LibraryIndexEntry: Sendable {
        let kind: AppLeftoverKind
        let url: URL
        let lowerName: String
    }

    struct KnownAppMeta: Sendable, Equatable {
        let url: URL
        let bundleIdentifier: String
        let displayName: String
        let stemName: String
        let version: String
    }

    nonisolated static func buildLibraryIndex() -> [LibraryIndexEntry] {
        let fm = FileManager.default
        let library = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library")
        let searchLocations: [(AppLeftoverKind, URL)] = [
            (.appSupport, library.appendingPathComponent("Application Support")),
            (.caches, library.appendingPathComponent("Caches")),
            (.preferences, library.appendingPathComponent("Preferences")),
            (.containers, library.appendingPathComponent("Containers")),
            (.savedState, library.appendingPathComponent("Saved Application State")),
            (.logs, library.appendingPathComponent("Logs")),
            (.webData, library.appendingPathComponent("WebKit")),
            (.webData, library.appendingPathComponent("HTTPStorages")),
            (.launchAgent, library.appendingPathComponent("LaunchAgents")),
            (.groupContainers, library.appendingPathComponent("Group Containers"))
        ]
        return searchLocations.flatMap { pair in
            let contents = (try? fm.contentsOfDirectory(at: pair.1, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            return contents.map { LibraryIndexEntry(kind: pair.0, url: $0, lowerName: $0.lastPathComponent.lowercased()) }
        }
    }

    nonisolated static func matchLeftovers(
        bundleIdentifier: String,
        displayName: String,
        stemName: String,
        in libraryEntries: [LibraryIndexEntry]
    ) -> [AppLeftoverItem] {
        var sizeCache: [String: Int64] = [:]
        return matchLeftovers(
            bundleIdentifier: bundleIdentifier,
            displayName: displayName,
            stemName: stemName,
            in: libraryEntries,
            cachedSizes: &sizeCache
        )
    }

    nonisolated private static func matchLeftovers(
        bundleIdentifier: String,
        displayName: String,
        stemName: String,
        in libraryEntries: [LibraryIndexEntry],
        cachedSizes: inout [String: Int64]
    ) -> [AppLeftoverItem] {
        let blockedAppNames: Set<String> = [
            "safari", "mail", "notes", "note", "messages", "calendar", "text",
            "music", "photos", "preview", "finder", "terminal", "dock", "code",
            "core", "word", "book", "books", "app", "helper", "agent", "service",
            "supernotch"
        ]
        let lowerID = bundleIdentifier.lowercased()
        let lowerName = displayName.lowercased()
        let stem = stemName.lowercased()
        let isAppleBundle = lowerID.hasPrefix("com.apple.")

        func matchesBundleID(_ entryName: String) -> Bool {
            guard !lowerID.isEmpty else { return false }
            if entryName == lowerID { return true }
            if entryName.hasPrefix(lowerID + ".") || entryName.hasPrefix(lowerID + "-") || entryName.hasPrefix(lowerID + "_") {
                return true
            }
            if entryName.hasSuffix("." + lowerID) { return true }
            if let r = entryName.range(of: "." + lowerID) {
                let after = r.upperBound
                if after == entryName.endIndex { return true }
                let ch = entryName[after]
                if ch == "." || ch == "-" || ch == "_" { return true }
            }
            return false
        }

        func matchesNameToken(_ token: String, in entryName: String) -> Bool {
            guard token.count >= 4, !blockedAppNames.contains(token) else { return false }
            if !isAppleBundle && entryName.hasPrefix("com.apple.") { return false }
            if entryName == token || entryName == token + ".plist" { return true }
            let base = entryName.hasSuffix(".plist") ? String(entryName.dropLast(6)) : entryName
            if base == token { return true }
            let parts = base.split(separator: ".").map(String.init)
            return parts.contains(token)
        }

        var leftovers: [AppLeftoverItem] = []
        for entry in libraryEntries {
            guard matchesBundleID(entry.lowerName)
                || matchesNameToken(lowerName, in: entry.lowerName)
                || matchesNameToken(stem, in: entry.lowerName) else {
                continue
            }
            let key = entry.url.path
            let bytes: Int64
            if let cached = cachedSizes[key] {
                bytes = cached
            } else {
                bytes = directorySize(at: entry.url)
                cachedSizes[key] = bytes
            }
            leftovers.append(AppLeftoverItem(url: entry.url, name: entry.url.lastPathComponent, kind: entry.kind, bytes: bytes))
        }
        leftovers.sort { $0.bytes > $1.bytes }
        return leftovers
    }

    nonisolated static func collectKnownAppsMetadata() -> [KnownAppMeta] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let appRoots = [
            URL(fileURLWithPath: "/Applications"),
            home.appendingPathComponent("Applications")
        ]

        var results: [KnownAppMeta] = []
        var seenPaths = Set<String>()
        for root in appRoots {
            guard let urls = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            for appURL in urls where appURL.pathExtension.lowercased() == "app" {
                guard seenPaths.insert(appURL.path).inserted else { continue }
                let bundle = Bundle(url: appURL)
                let bundleID = bundle?.bundleIdentifier ?? ""
                if bundleID == "com.hungnguyen719.supernotch" { continue }

                let displayName = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                    ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
                    ?? appURL.deletingPathExtension().lastPathComponent
                let stemName = appURL.deletingPathExtension().lastPathComponent
                let version = (bundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? ""
                results.append(KnownAppMeta(
                    url: appURL,
                    bundleIdentifier: bundleID,
                    displayName: displayName,
                    stemName: stemName,
                    version: version
                ))
            }
        }
        return results
    }

    nonisolated private static func collectInstalledApps(runningBundleIDs: Set<String>) -> [InstalledAppInfo] {
        _ = runningBundleIDs
        let libraryEntries = buildLibraryIndex()
        let appsMeta = collectKnownAppsMetadata()
        var leftoverSizeCache: [String: Int64] = [:]

        var results: [InstalledAppInfo] = []
        for meta in appsMeta {
            let appBytes = directorySize(at: meta.url)
            let leftovers = matchLeftovers(
                bundleIdentifier: meta.bundleIdentifier,
                displayName: meta.displayName,
                stemName: meta.stemName,
                in: libraryEntries,
                cachedSizes: &leftoverSizeCache
            )
            let lastUsed: Date? = {
                guard let md = MDItemCreateWithURL(kCFAllocatorDefault, meta.url as CFURL) else { return nil }
                return MDItemCopyAttribute(md, kMDItemLastUsedDate) as? Date
            }()
            results.append(InstalledAppInfo(
                url: meta.url,
                name: meta.displayName,
                bundleIdentifier: meta.bundleIdentifier,
                version: meta.version,
                appBytes: appBytes,
                leftovers: leftovers,
                lastUsedDate: lastUsed
            ))
        }

        results.sort { $0.totalBytes > $1.totalBytes }
        return results
    }

    nonisolated private static func trashLeftovers(_ leftovers: [AppLeftoverItem]) -> (trashedCount: Int, freedBytes: Int64) {
        let fm = FileManager.default
        var count = 0
        var freed: Int64 = 0
        for item in leftovers {
            guard !isProtectedPath(item.url) else { continue }
            if item.kind == .launchAgent {
                let label: String = {
                    if let data = try? Data(contentsOf: item.url),
                       let dict = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any],
                       let plistLabel = dict["Label"] as? String {
                        return plistLabel
                    }
                    return item.url.deletingPathExtension().lastPathComponent
                }()
                unloadLaunchAgentPlist(at: item.url, label: label)
            }
            if (try? fm.trashItem(at: item.url, resultingItemURL: nil)) != nil {
                count += 1
                freed += item.bytes
                // cfprefsd còn giữ domain trong bộ nhớ: xoá luôn để app không ghi lại cài đặt cũ (bỏ qua lỗi "không tồn tại").
                if item.kind == .preferences, item.url.pathExtension == "plist",
                   item.url.deletingLastPathComponent().lastPathComponent == "Preferences" {
                    _ = runTool(executablePath: "/usr/bin/defaults",
                                args: ["delete", item.url.deletingPathExtension().lastPathComponent])
                }
            }
        }
        return (count, freed)
    }

    nonisolated private static func performUninstall(
        appURL: URL,
        appBytes: Int64,
        leftovers: [AppLeftoverItem]
    ) -> (appTrashed: Bool, leftoversTrashed: Int, freedBytes: Int64) {
        let appSize = appBytes > 0 ? appBytes : directorySize(at: appURL)
        // Bỏ app vào Thùng rác trước: app của root (App Store, .pkg) thất bại thì giữ nguyên dữ liệu người dùng.
        guard !isProtectedPath(appURL),
              (try? FileManager.default.trashItem(at: appURL, resultingItemURL: nil)) != nil else {
            return (false, 0, 0)
        }
        let trashed = trashLeftovers(leftovers)
        return (true, trashed.trashedCount, trashed.freedBytes + appSize)
    }

    // MARK: - File lớn & cũ

    nonisolated private static func collectLargeOldFiles(minBytes: Int64, oldDays: Int) -> [LargeOldFileItem] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let scanRoots = ["Downloads", "Desktop", "Documents", "Movies", "Music", "Pictures"]
        let skipNames: Set<String> = ["node_modules", ".git", ".venv", "venv", "DerivedData", "Pods", ".Trash", "SuperNotch"]
        let now = Date()
        var found: [LargeOldFileItem] = []

        for folder in scanRoots {
            let rootURL = home.appendingPathComponent(folder)
            guard fm.fileExists(atPath: rootURL.path) else { continue }
            guard let enumerator = fm.enumerator(
                at: rootURL,
                includingPropertiesForKeys: [
                    .isRegularFileKey,
                    .totalFileAllocatedSizeKey,
                    .fileSizeKey,
                    .contentAccessDateKey,
                    .contentModificationDateKey
                ],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }

            for case let entry as URL in enumerator {
                if skipNames.contains(entry.lastPathComponent) {
                    enumerator.skipDescendants()
                    continue
                }
                guard let vals = try? entry.resourceValues(forKeys: [
                    .isRegularFileKey,
                    .totalFileAllocatedSizeKey,
                    .fileSizeKey,
                    .contentAccessDateKey,
                    .contentModificationDateKey
                ]), vals.isRegularFile == true else { continue }

                let bytes = Int64(vals.totalFileAllocatedSize ?? vals.fileSize ?? 0)
                guard bytes >= minBytes else { continue }

                let date = vals.contentAccessDate ?? vals.contentModificationDate ?? now
                let ageDays = max(0, Int(now.timeIntervalSince(date) / 86_400))
                found.append(LargeOldFileItem(
                    url: entry,
                    name: entry.lastPathComponent,
                    folderName: folder,
                    bytes: bytes,
                    ageDays: ageDays,
                    isOld: ageDays >= oldDays,
                    fileKind: LargeFileKind.classify(url: entry)
                ))
            }
        }

        found.sort { $0.bytes > $1.bytes }
        return Array(found.prefix(120))
    }

    // MARK: - Mục khởi động (LaunchAgents & LaunchDaemons)

    nonisolated private static func collectStartupItems() -> [StartupAgentItem] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let disabledLabels = fetchDisabledUserLaunchLabels()

        let dirs: [(StartupScope, URL, Bool)] = [
            (.userAgent, home.appendingPathComponent("Library/LaunchAgents"), true),
            (.globalAgent, URL(fileURLWithPath: "/Library/LaunchAgents"), false),
            (.globalDaemon, URL(fileURLWithPath: "/Library/LaunchDaemons"), false)
        ]

        var items: [StartupAgentItem] = []
        for (scope, dirURL, writable) in dirs {
            guard let files = try? fm.contentsOfDirectory(at: dirURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            for plistURL in files where plistURL.pathExtension.lowercased() == "plist" {
                guard let data = try? Data(contentsOf: plistURL),
                      let dict = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any] else { continue }
                let label = (dict["Label"] as? String) ?? plistURL.deletingPathExtension().lastPathComponent
                let progPath: String? = (dict["Program"] as? String) ?? (dict["ProgramArguments"] as? [String])?.first
                let progName: String = progPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? prettyLabelName(label)
                let plistDisabled = dict["Disabled"] as? Bool
                let launchctlDisabled = (scope == .userAgent) ? disabledLabels[label] : nil
                let isEnabled = !(launchctlDisabled ?? plistDisabled ?? false)
                let isOrphaned = !resolveExecutableExists(progPath)

                items.append(StartupAgentItem(
                    label: label,
                    programName: progName,
                    executablePath: progPath,
                    plistURL: plistURL,
                    scope: scope,
                    isEnabled: isEnabled,
                    isWritable: writable,
                    isOrphaned: isOrphaned
                ))
            }
        }

        items.sort { lhs, rhs in
            if lhs.isWritable != rhs.isWritable { return lhs.isWritable && !rhs.isWritable }
            if lhs.isOrphaned != rhs.isOrphaned { return lhs.isOrphaned && !rhs.isOrphaned }
            if lhs.isEnabled != rhs.isEnabled { return lhs.isEnabled && !rhs.isEnabled }
            return lhs.programName.localizedCaseInsensitiveCompare(rhs.programName) == .orderedAscending
        }
        return items
    }

    nonisolated private static func resolveExecutableExists(_ progPath: String?) -> Bool {
        guard let raw = progPath?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return true
        }
        let unquoted = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        let expanded = unquoted.hasPrefix("~/") ? (unquoted as NSString).expandingTildeInPath : unquoted
        guard expanded.hasPrefix("/") else { return true }
        if expanded.hasPrefix("/System/") || expanded.hasPrefix("/usr/bin/") || expanded.hasPrefix("/usr/sbin/") {
            return true
        }
        return FileManager.default.fileExists(atPath: expanded)
    }

    nonisolated private static func prettyLabelName(_ label: String) -> String {
        let parts = label.split(separator: ".")
        return parts.last.map(String.init) ?? label
    }

    nonisolated private static func fetchDisabledUserLaunchLabels() -> [String: Bool] {
        let uid = getuid()
        let out = runLaunchctl(["print-disabled", "gui/\(uid)"])
        var map: [String: Bool] = [:]
        for line in out.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.contains("=>"), let eqRange = trimmed.range(of: "=>") else { continue }
            let rawKey = trimmed[..<eqRange.lowerBound].trimmingCharacters(in: CharacterSet(charactersIn: " \""))
            let rawVal = trimmed[eqRange.upperBound...].trimmingCharacters(in: .whitespaces).lowercased()
            if !rawKey.isEmpty {
                map[rawKey] = (rawVal == "disabled" || rawVal == "true")
            }
        }
        return map
    }

    nonisolated private static func applyUserLaunchAgentState(item: StartupAgentItem, enable: Bool) -> Bool {
        // Ghi plist tại chính đường dẫn của nó, không ghi xuyên symlink ra ngoài ~/Library/LaunchAgents.
        let targetURL = item.plistURL
        guard !isProtectedPath(targetURL) else { return false }
        let uid = getuid()
        let domain = "gui/\(uid)"
        let target = "\(domain)/\(item.label)"

        guard let data = try? Data(contentsOf: targetURL),
              var dict = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any] else {
            return false
        }
        dict["Disabled"] = !enable
        do {
            let updated = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
            try updated.write(to: targetURL, options: .atomic)
        } catch {
            return false
        }

        if enable {
            _ = runLaunchctl(["enable", target])
            // Đã nạp sẵn thì coi như bật xong: bootstrap lại sẽ báo lỗi dù dịch vụ vẫn chạy.
            if runTool(executablePath: "/bin/launchctl", args: ["print", target]).exitCode == 0 { return true }
            let res = runTool(executablePath: "/bin/launchctl", args: ["bootstrap", domain, item.plistURL.path])
            let already = res.errorOutput.localizedCaseInsensitiveContains("already")
            // 37 = đang chạy rồi; 5 kèm "already bootstrapped/loaded" = đã nạp.
            return res.exitCode == 0 || res.exitCode == 37 || (res.exitCode == 5 && already)
        }
        let bootout = runTool(executablePath: "/bin/launchctl", args: ["bootout", domain, item.plistURL.path]).exitCode
        _ = runLaunchctl(["disable", target])
        // 3 = không có tiến trình, 36 = dịch vụ chưa được nạp: đều nghĩa là đã tắt.
        return [0, 3, 36].contains(bootout)
    }

    nonisolated private static func unloadLaunchAgentPlist(at plistURL: URL, label: String) {
        let uid = getuid()
        let domain = "gui/\(uid)"
        let target = "\(domain)/\(label)"
        _ = runLaunchctl(["bootout", domain, plistURL.path])
        _ = runLaunchctl(["disable", target])
    }

    nonisolated private static func unloadAndTrashStartupAgent(_ item: StartupAgentItem) -> Bool {
        guard item.isWritable, !isProtectedPath(item.plistURL) else { return false }
        unloadLaunchAgentPlist(at: item.plistURL, label: item.label)
        return (try? FileManager.default.trashItem(at: item.plistURL, resultingItemURL: nil)) != nil
    }

    nonisolated private static func performMaintenanceTask(_ kind: MaintenanceTaskKind) -> (succeeded: Bool, summary: String) {
        switch kind {
        case .flushDNS:
            let res = runTool(executablePath: "/usr/bin/dscacheutil", args: ["-flushcache"])
            let ok = res.exitCode == 0
            return (ok, ok
                    ? L("Đã làm sạch bộ nhớ đệm DNS của người dùng", "Flushed user DNS resolver cache")
                    : L("Không thể làm sạch DNS (mã \(res.exitCode))", "DNS flush failed (exit \(res.exitCode))"))
        case .resetQuickLook:
            let r1 = runTool(executablePath: "/usr/bin/qlmanage", args: ["-r"])
            let r2 = runTool(executablePath: "/usr/bin/qlmanage", args: ["-r", "cache"])
            let ok = r1.exitCode == 0 && r2.exitCode == 0
            return (ok, ok
                    ? L("Đã đặt lại bộ đệm xem nhanh Quick Look", "Reset Quick Look preview & thumbnail cache")
                    : L("Quick Look trả về lỗi (mã \(r2.exitCode))", "Quick Look reset failed (exit \(r2.exitCode))"))
        case .rebuildLaunchServices:
            let lsPath = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
            let res = runTool(executablePath: lsPath, args: ["-gc", "-r", "-apps", "user"])
            let ok = res.exitCode == 0
            return (ok, ok
                    ? L("Đã dựng lại chỉ mục LaunchServices (phạm vi người dùng)", "Rebuilt LaunchServices Open-With index (user scope)")
                    : L("Không thể dựng lại LaunchServices (mã \(res.exitCode))", "LaunchServices rebuild failed (exit \(res.exitCode))"))
        case .cleanOrphanedAgents:
            let orphans = collectStartupItems().filter { $0.isWritable && $0.isOrphaned }
            guard !orphans.isEmpty else {
                return (true, L("Không phát hiện LaunchAgent mồ côi nào trong ~/Library", "No orphaned LaunchAgents found in ~/Library"))
            }
            var moved = 0
            for item in orphans where unloadAndTrashStartupAgent(item) {
                moved += 1
            }
            let ok = moved > 0
            return (ok, ok
                    ? L("Đã chuyển \(moved) LaunchAgent mồ côi vào Thùng rác", "Moved \(moved) orphaned LaunchAgent(s) to Trash")
                    : L("Không thể chuyển LaunchAgent mồ côi vào Thùng rác", "Couldn't move orphaned LaunchAgent(s) to Trash"))
        case .restartFinder:
            let res = runTool(executablePath: "/usr/bin/killall", args: ["Finder"])
            let ok = res.exitCode == 0
            return (ok, ok
                    ? L("Đã khởi động lại Finder", "Relaunched Finder")
                    : L("Không thể khởi động lại Finder (mã \(res.exitCode))", "Finder relaunch failed (exit \(res.exitCode))"))
        case .restartDock:
            let res = runTool(executablePath: "/usr/bin/killall", args: ["Dock"])
            let ok = res.exitCode == 0
            return (ok, ok
                    ? L("Đã khởi động lại Dock", "Relaunched Dock")
                    : L("Không thể khởi động lại Dock (mã \(res.exitCode))", "Dock relaunch failed (exit \(res.exitCode))"))
        }
    }

    @discardableResult
    nonisolated private static func runLaunchctl(_ args: [String]) -> String {
        runTool(executablePath: "/bin/launchctl", args: args).output
    }

    nonisolated private static func runTool(executablePath: String, args: [String]) -> (exitCode: Int32, output: String, errorOutput: String) {
        // lsregister dựng lại chỉ mục có thể mất vài phút.
        guard let r = try? ProcessRunner.run(executable: executablePath, arguments: args, timeout: 180) else { return (-1, "", "") }
        return (r.timedOut ? -1 : r.status, r.stdoutString, r.stderrString)
    }
}

/// Theo dõi `/Applications` và `~/Applications`: khi người dùng tự kéo app vào Thùng rác ngoài app,
/// quét nhanh `~/Library` sau 1,5 giây và hiển thị banner gợi ý dọn tệp thừa trên tai thỏ.
@MainActor
final class AppTrashLeftoverWatcher {
    static let shared = AppTrashLeftoverWatcher()

    private var watches: [DispatchSourceFileSystemObject] = []
    private var debounceWork: DispatchWorkItem?
    private var knownApps: [String: CleanerManager.KnownAppMeta] = [:]
    private var handledUninstalls: [String: Date] = [:]
    private var pendingNotifications: [AppLeftoverNotification] = []
    private var isStarted = false
    private var isProcessing = false
    private var needsRecheck = false

    private init() {}

    /// Đang theo dõi thư mục Ứng dụng. Khối Dọn dẹp tắt, hoặc tắt "Tệp thừa khi xoá ứng dụng", thì false.
    var isRunning: Bool { isStarted }

    /// Chạy / dừng theo khối Dọn dẹp và tuỳ chọn `cleaner.watchAppTrashLeftovers`. Gọi lại nhiều lần vẫn an toàn.
    func refresh() {
        if FeatureCenter.shared.isEnabled(.cleaner) && CleanerSettings.shared.watchAppTrashLeftovers {
            start()
        } else {
            stop()
        }
    }

    func start() {
        // Tắt tuỳ chọn hoặc khối Dọn dẹp thì không theo dõi gì (trước đây vẫn theo dõi dù tắt tuỳ chọn).
        guard !isStarted, FeatureCenter.shared.isEnabled(.cleaner), CleanerSettings.shared.watchAppTrashLeftovers else { return }
        isStarted = true

        Task.detached(priority: .utility) {
            let meta = CleanerManager.collectKnownAppsMetadata()
            await MainActor.run {
                self.knownApps = Dictionary(uniqueKeysWithValues: meta.map { ($0.url.path, $0) })
            }
        }

        let fm = FileManager.default
        let dirs = [
            URL(fileURLWithPath: "/Applications"),
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
        ]
        for dir in dirs {
            guard fm.fileExists(atPath: dir.path) else { continue }
            let fd = open(dir.path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let src = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .rename, .delete],
                queue: DispatchQueue.global(qos: .utility)
            )
            src.setEventHandler { [weak self] in
                Task { @MainActor [weak self] in
                    self?.scheduleCheck()
                }
            }
            src.setCancelHandler {
                close(fd)
            }
            src.resume()
            watches.append(src)
        }
    }

    func stop() {
        debounceWork?.cancel()
        debounceWork = nil
        for src in watches {
            src.cancel()
        }
        watches.removeAll()
        pendingNotifications.removeAll()
        needsRecheck = false
        isStarted = false
    }

    func markHandledUninstall(appURL: URL) {
        handledUninstalls[appURL.path] = Date()
    }

    private func scheduleCheck() {
        debounceWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.processDirectoryChanges()
            }
        }
        debounceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    private func processDirectoryChanges() {
        debounceWork = nil
        if isProcessing {
            needsRecheck = true
            return
        }
        isProcessing = true
        needsRecheck = false
        let previous = knownApps
        let handledCopy = handledUninstalls
        let watchEnabled = CleanerSettings.shared.watchAppTrashLeftovers

        Task.detached(priority: .utility) {
            let currentList = CleanerManager.collectKnownAppsMetadata()
            let currentMap = Dictionary(uniqueKeysWithValues: currentList.map { ($0.url.path, $0) })
            let currentBundleIDs = Set(currentList.map { $0.bundleIdentifier.lowercased() }.filter { !$0.isEmpty })

            var detectedList: [AppLeftoverNotification] = []
            if watchEnabled {
                let now = Date()
                let removed = previous.values.filter { meta in
                    guard currentMap[meta.url.path] == nil else { return false }
                    guard !FileManager.default.fileExists(atPath: meta.url.path) else { return false }
                    let bundleLower = meta.bundleIdentifier.lowercased()
                    if !bundleLower.isEmpty, currentBundleIDs.contains(bundleLower) { return false }
                    // App chỉ bị chuyển sang thư mục khác (vẫn còn ngoài Thùng rác) thì không phải gỡ cài đặt.
                    if !meta.bundleIdentifier.isEmpty,
                       let stillThere = NSWorkspace.shared.urlForApplication(withBundleIdentifier: meta.bundleIdentifier),
                       !stillThere.path.contains("/.Trash/") { return false }
                    if let t = handledCopy[meta.url.path], now.timeIntervalSince(t) < 20 { return false }
                    return true
                }

                if !removed.isEmpty {
                    let index = CleanerManager.buildLibraryIndex()
                    for meta in removed {
                        let leftovers = CleanerManager.matchLeftovers(
                            bundleIdentifier: meta.bundleIdentifier,
                            displayName: meta.displayName,
                            stemName: meta.stemName,
                            in: index
                        )
                        if !leftovers.isEmpty {
                            let total = leftovers.reduce(0) { $0 + $1.bytes }
                            detectedList.append(AppLeftoverNotification(
                                id: UUID(),
                                appName: meta.displayName,
                                bundleIdentifier: meta.bundleIdentifier,
                                leftovers: leftovers,
                                totalBytes: total
                            ))
                        }
                    }
                }
            }

            let notifications = detectedList
            await MainActor.run {
                let now = Date()
                self.handledUninstalls = self.handledUninstalls.filter { now.timeIntervalSince($0.value) < 20 }
                self.knownApps = currentMap
                // Đã dừng trong lúc quét (tắt khối / tuỳ chọn): bỏ kết quả về muộn.
                if !notifications.isEmpty && self.isStarted {
                    self.pendingNotifications.append(contentsOf: notifications)
                    if case .appLeftovers = AppDelegate.shared?.model.transient {
                        // Đang hiện banner cho một app khác: chờ xử lý xong sẽ hiện tiếp.
                    } else {
                        self.presentNextIfNeeded()
                    }
                }
                self.isProcessing = false
                if self.needsRecheck && self.isStarted {
                    self.needsRecheck = false
                    self.scheduleCheck()
                }
            }
        }
    }

    func presentNextIfNeeded() {
        guard !pendingNotifications.isEmpty else { return }
        let next = pendingNotifications.removeFirst()
        AppDelegate.shared?.model.showTransient(.appLeftovers(next), seconds: 14)
    }
}
