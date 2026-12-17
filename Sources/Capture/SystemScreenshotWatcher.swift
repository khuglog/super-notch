// Super Notch — Theo dõi & đồng bộ ảnh chụp màn hình từ hệ thống macOS (⌘⇧3 / ⌘⇧4 / ⌘⇧5 / ⌃⌘⇧4).

import AppKit
import Darwin
import Foundation

@MainActor
final class SystemScreenshotWatcher {
    static let shared = SystemScreenshotWatcher()

    private let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff", "webp"]
    private var sources: [DispatchSourceFileSystemObject] = []
    private var watchedPathKeys: [String] = []
    private var seenKeys: Set<String> = []
    private var seenOrder: [String] = []
    private var isScanningDirs = false
    private var launchedAt = Date()
    private var scanWork: DispatchWorkItem?
    private var followupWork: DispatchWorkItem?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var lastScreenCaptureUIActivity: Date?
    private var started = false

    private init() {}

    /// Đang theo dõi (đã `start()`, chưa `stop()`). Khối Chụp & Quay tắt thì false.
    var isRunning: Bool { started }

    /// Gọi lại khi đang chạy thì không làm gì. Khối Chụp & Quay đang tắt thì không theo dõi gì cả.
    func start() {
        guard !started, FeatureCenter.shared.isEnabled(.capture) else { return }
        started = true
        launchedAt = Date()
        installWorkspaceObservers()
        if CaptureSettings.shared.syncWithSystemScreenshots {
            reloadWatchedDirectories()
        }
    }

    func stop() {
        started = false
        scanWork?.cancel()
        scanWork = nil
        followupWork?.cancel()
        followupWork = nil
        stopDirectorySources()
        for o in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(o)
        }
        workspaceObservers.removeAll()
    }

    func updateEnabled(_ enabled: Bool) {
        guard started else { return }
        if enabled {
            launchedAt = Date()
            reloadWatchedDirectories()
        } else {
            scanWork?.cancel()
            scanWork = nil
            followupWork?.cancel()
            followupWork = nil
            stopDirectorySources()
        }
    }

    func reloadWatchedDirectories() {
        guard started && CaptureSettings.shared.syncWithSystemScreenshots else { return }
        let dirs = watchedDirectories()
        let pathKeys = dirs.map(\.path)
        if pathKeys == watchedPathKeys && !sources.isEmpty {
            return
        }
        stopDirectorySources()
        watchedPathKeys = pathKeys

        for dirURL in dirs {
            guard FileManager.default.fileExists(atPath: dirURL.path) else { continue }
            let fd = Darwin.open(dirURL.path, O_EVTONLY)
            guard fd >= 0 else {
                Diag.log("Không theo dõi được thư mục chụp màn hình: \(dirURL.path)")
                continue
            }
            let src = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .rename],
                queue: .main
            )
            src.setCancelHandler {
                Darwin.close(fd)
            }
            src.setEventHandler { [weak self] in
                MainActor.assumeIsolated {
                    self?.scheduleScan()
                }
            }
            src.resume()
            sources.append(src)
        }
    }

    func shouldConsumeClipboardImage(frontBundleID: String?) -> Bool {
        guard CaptureSettings.shared.syncWithSystemScreenshots else { return false }
        if frontBundleID == "com.apple.screencaptureui" {
            return true
        }
        if let last = lastScreenCaptureUIActivity, Date().timeIntervalSince(last) < 6.5 {
            return true
        }
        return false
    }

    // MARK: - Theo dõi screencaptureui & thư mục

    private func installWorkspaceObservers() {
        guard workspaceObservers.isEmpty else { return }
        let nc = NSWorkspace.shared.notificationCenter
        let names: [NSNotification.Name] = [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didDeactivateApplicationNotification,
        ]
        for name in names {
            let obs = nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let bundleID = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
                let notifName = note.name
                MainActor.assumeIsolated {
                    self?.handleWorkspaceNotification(name: notifName, bundleID: bundleID)
                }
            }
            workspaceObservers.append(obs)
        }
    }

    private func handleWorkspaceNotification(name: NSNotification.Name, bundleID: String?) {
        guard CaptureSettings.shared.syncWithSystemScreenshots else { return }
        guard bundleID == "com.apple.screencaptureui" else { return }
        lastScreenCaptureUIActivity = Date()

        if name == NSWorkspace.didDeactivateApplicationNotification || name == NSWorkspace.didTerminateApplicationNotification {
            CaptureSettings.shared.syncFromSystemPreferences()
            scheduleScan(delays: [0.35, 1.1])
        }
    }

    private func stopDirectorySources() {
        for src in sources {
            src.cancel()
        }
        sources.removeAll()
    }

    private func watchedDirectories() -> [URL] {
        let sysURL = URL(fileURLWithPath: CaptureSettings.readSystemPreferences().directoryPath, isDirectory: true).standardizedFileURL
        let appURL = CaptureSettings.shared.saveDirectoryURL.standardizedFileURL
        var seen = Set<String>()
        var unique: [URL] = []
        for url in [sysURL, appURL] {
            if seen.insert(url.path).inserted {
                unique.append(url)
            }
        }
        return unique
    }

    private func scheduleScan(delays: [TimeInterval] = [0.25, 0.85]) {
        guard CaptureSettings.shared.syncWithSystemScreenshots else { return }
        scanWork?.cancel()
        followupWork?.cancel()

        if let firstDelay = delays.first {
            let w = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated { self?.scanDirectories() }
            }
            scanWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + firstDelay, execute: w)
        }
        if delays.count > 1 {
            let w2 = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated { self?.scanDirectories() }
            }
            followupWork = w2
            DispatchQueue.main.asyncAfter(deadline: .now() + delays[1], execute: w2)
        }
    }

    private func scanDirectories() {
        guard CaptureSettings.shared.syncWithSystemScreenshots, !isScanningDirs else { return }
        isScanningDirs = true
        let dirs = watchedDirectories()
        let exts = imageExtensions
        let own = CaptureEngine.shared.ownSavedPaths
        let since = launchedAt.addingTimeInterval(-1.0)
        let alreadySeen = seenKeys

        Task { @MainActor [weak self] in
            let sorted = await Task.detached(priority: .utility) { () -> [(url: URL, date: Date, key: String)] in
                let fm = FileManager.default
                let now = Date()
                var candidates: [(url: URL, date: Date, key: String)] = []

                for dirURL in dirs {
                    guard let items = try? fm.contentsOfDirectory(
                        at: dirURL,
                        includingPropertiesForKeys: [.isRegularFileKey, .creationDateKey, .contentModificationDateKey],
                        options: [.skipsHiddenFiles]
                    ) else { continue }

                    for itemURL in items {
                        let ext = itemURL.pathExtension.lowercased()
                        guard exts.contains(ext) else { continue }

                        let stdPath = itemURL.standardizedFileURL.path
                        if own.contains(stdPath) { continue }

                        guard let vals = try? itemURL.resourceValues(forKeys: [.isRegularFileKey, .creationDateKey, .contentModificationDateKey]),
                              vals.isRegularFile == true else { continue }

                        let latest = max(vals.contentModificationDate ?? .distantPast, vals.creationDate ?? .distantPast)
                        guard latest >= since else { continue }
                        guard now.timeIntervalSince(latest) <= 20.0 else { continue }

                        let key = "\(stdPath)#\(Int(latest.timeIntervalSince1970 * 10))"
                        guard !alreadySeen.contains(key) else { continue }
                        guard Self.isSystemScreenshotFile(itemURL) else { continue }

                        candidates.append((url: itemURL, date: latest, key: key))
                    }
                }

                return candidates.sorted { $0.date < $1.date }
            }.value

            guard let self else { return }
            self.isScanningDirs = false
            guard !sorted.isEmpty, self.started, CaptureSettings.shared.syncWithSystemScreenshots else { return }
            for c in sorted {
                guard self.seenKeys.insert(c.key).inserted else { continue }
                self.seenOrder.append(c.key)
                CaptureEngine.shared.ingestSystemScreenshot(url: c.url)
            }
            if self.seenOrder.count > 250 {
                let excess = self.seenOrder.count - 120
                for dropped in self.seenOrder.prefix(excess) {
                    self.seenKeys.remove(dropped)
                }
                self.seenOrder.removeFirst(excess)
            }
        }
    }

    private nonisolated static func isSystemScreenshotFile(_ url: URL) -> Bool {
        if Darwin.getxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) > 0 {
            return true
        }
        let name = url.lastPathComponent
        var prefixes = [
            "Screenshot ",
            "Screen Shot ",
            "Ảnh màn hình ",
            "Ảnh chụp màn hình ",
        ]
        if let customPrefix = CaptureSettings.systemScreenshotNamePrefix(), !customPrefix.isEmpty {
            prefixes.append(customPrefix)
        }
        return prefixes.contains { name.hasPrefix($0) }
    }
}
