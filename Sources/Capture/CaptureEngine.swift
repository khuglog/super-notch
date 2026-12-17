// Super Notch — Engine chụp màn hình nâng cao (ScreenCaptureKit), OCR Vision, lưu PNG/JPG/HEIC, đồng bộ Kệ file & Bộ nhớ tạm.

import AppKit
import CoreGraphics
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

@MainActor
final class CaptureEngine: ObservableObject {
    static let shared = CaptureEngine()

    @Published private(set) var recentCaptures: [CapturedScreenshot] = []
    @Published private(set) var countdownRemaining: Int = 0
    @Published private(set) var isCapturing = false
    private(set) var ownSavedPaths: Set<String> = []
    private var ownSavedOrder: [String] = []

    private var countdownTask: Task<Void, Never>?
    private var shutterSound: NSSound?

    private init() {}

    // MARK: - Bắt đầu chụp

    func startCapture(_ mode: CaptureMode, delayOverride: Int? = nil) {
        if countdownRemaining > 0 {
            cancelCountdown()
            return
        }
        guard !isCapturing else { return }

        let delay = delayOverride ?? CaptureSettings.shared.delaySeconds
        AppDelegate.shared?.controller.collapse(restoreFocus: false)
        AppDelegate.shared?.lowerAllPanels()

        isCapturing = true
        if delay > 0 && mode == .fullScreen {
            // Chỉ đếm ngược trước khi chụp toàn màn hình; với chọn vùng, người dùng chọn vùng xong không cần chờ thêm.
            runCountdown(seconds: delay) { [weak self] in
                self?.performCapture(mode: mode)
            }
        } else {
            // Chờ nhẹ để tai thỏ thu gọn hoàn tất trước khi đóng băng khung hình.
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 220_000_000)
                self?.performCapture(mode: mode)
            }
        }
    }

    func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        countdownRemaining = 0
        isCapturing = false
    }

    private func runCountdown(seconds: Int, completion: @escaping @MainActor () -> Void) {
        countdownTask?.cancel()
        countdownRemaining = seconds
        countdownTask = Task { @MainActor [weak self] in
            var left = seconds
            while left > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled, let self else { return }
                left -= 1
                self.countdownRemaining = left
            }
            guard !Task.isCancelled, self != nil else { return }
            try? await Task.sleep(nanoseconds: 100_000_000)
            guard !Task.isCancelled else { return }
            completion()
        }
    }

    // MARK: - Thực thi ScreenCaptureKit

    private func performCapture(mode: CaptureMode) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                let myPID = ProcessInfo.processInfo.processIdentifier
                let myBundle = Bundle.main.bundleIdentifier
                let selfApps = content.applications.filter {
                    (myBundle != nil && $0.bundleIdentifier == myBundle) || $0.processID == myPID
                }

                let primaryH = CaptureCoords.primaryDisplayHeight
                let windowCandidates: [OverlayWindowCandidate] = content.windows.compactMap { w in
                    guard w.isOnScreen, w.windowLayer == 0 else { return nil }
                    if let bid = w.owningApplication?.bundleIdentifier, bid == myBundle { return nil }
                    if w.owningApplication?.processID == myPID { return nil }
                    let title = (w.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    guard w.frame.width >= 80, w.frame.height >= 50 else { return nil }
                    if w.frame.height < 64 && title.isEmpty { return nil }
                    let appKitFrame = CaptureCoords.quartzToAppKit(w.frame, primaryHeight: primaryH)
                    return OverlayWindowCandidate(
                        id: w.windowID,
                        frame: appKitFrame,
                        title: title,
                        appName: w.owningApplication?.applicationName ?? ""
                    )
                }

                if mode == .fullScreen {
                    let mouse = NSEvent.mouseLocation
                    let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(mouse) })
                        ?? NSScreen.main
                        ?? NSScreen.screens.first
                    guard let screen = targetScreen,
                          let scDisplay = self.matchingSCDisplay(for: screen, in: content.displays) else {
                        self.isCapturing = false
                        return
                    }
                    let scale = screen.backingScaleFactor
                    let cg = try await self.captureDisplaySnapshot(
                        scDisplay,
                        scale: scale,
                        excludingApps: selfApps,
                        showsCursor: CaptureSettings.shared.includeCursor
                    )
                    self.isCapturing = false
                    // Khối Chụp & Quay vừa tắt trong lúc chụp: bỏ ảnh, không mở trình sửa hay lưu file.
                    guard FeatureCenter.shared.isEnabled(.capture) else { return }
                    self.handleCapturedCGImage(cg, scale: scale, mode: mode)
                    return
                }

                // Chụp sẵn ảnh đông cứng từng màn hình cho khoanh vùng + kính lúp 8×
                var snapshots: [CGDirectDisplayID: CGImage] = [:]
                let showCursor = CaptureSettings.shared.includeCursor
                for screen in NSScreen.screens {
                    guard let did = CaptureCoords.displayID(for: screen),
                          let scDisplay = content.displays.first(where: { $0.displayID == did }) else { continue }
                    do {
                        let cg = try await self.captureDisplaySnapshot(
                            scDisplay,
                            scale: screen.backingScaleFactor,
                            excludingApps: selfApps,
                            showsCursor: showCursor
                        )
                        snapshots[did] = cg
                    } catch {
                        if Self.isScreenRecordingDeniedError(error) {
                            throw error
                        }
                    }
                }

                if !snapshots.isEmpty {
                    PermissionCenter.shared.markScreenRecordingGranted()
                }

                let initialOverlayAction: OverlayActionMode? = {
                    switch mode {
                    case .region, .window: return .capture
                    case .ocr: return .ocr
                    case .scroll, .pinRegion, .fullScreen: return nil
                    }
                }()

                // Khối Chụp & Quay vừa tắt trong lúc chụp sẵn ảnh màn hình: không mở khung chọn vùng.
                guard FeatureCenter.shared.isEnabled(.capture) else {
                    self.isCapturing = false
                    return
                }
                CaptureSelectionOverlay.present(
                    initialWindowMode: mode == .window,
                    initialActionMode: initialOverlayAction,
                    frozenSnapshots: snapshots.isEmpty ? nil : snapshots,
                    windows: windowCandidates
                ) { [weak self] result in
                    guard let self else { return }
                    switch result {
                    case .cancelled:
                        self.isCapturing = false

                    case .region(let displayID, let appKitRect, let scale, let actionOverride):
                        if mode == .scroll {
                            ScrollingCaptureController.shared.start(displayID: displayID, appKitRect: appKitRect, scale: scale)
                            return
                        }
                        guard let screen = NSScreen.screens.first(where: { CaptureCoords.displayID(for: $0) == displayID }),
                              let cg = snapshots[displayID] else {
                            self.isCapturing = false
                            return
                        }
                        if let cropped = Self.cropCGImage(cg, appKitGlobalRect: appKitRect, screen: screen, scale: scale) {
                            self.isCapturing = false
                            self.handleCapturedCGImage(cropped, scale: scale, mode: mode, actionOverride: actionOverride)
                        } else {
                            self.isCapturing = false
                        }

                    case .window(let windowID, let winFrame, let scale, let actionOverride):
                        if mode == .scroll {
                            let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: winFrame.midX, y: winFrame.midY)) })
                                ?? NSScreen.screens.first(where: { $0.frame.intersects(winFrame) })
                                ?? NSScreen.main
                                ?? NSScreen.screens.first
                            if let targetScreen, let did = CaptureCoords.displayID(for: targetScreen) {
                                let clamped = winFrame.intersection(targetScreen.frame)
                                if !clamped.isEmpty {
                                    ScrollingCaptureController.shared.start(
                                        displayID: did,
                                        appKitRect: clamped,
                                        scale: targetScreen.backingScaleFactor
                                    )
                                    return
                                }
                            }
                            self.isCapturing = false
                            return
                        }
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            try? await Task.sleep(nanoseconds: 60_000_000)
                            do {
                                let freshContent = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                                let scWin = freshContent.windows.first(where: { $0.windowID == windowID })
                                    ?? content.windows.first(where: { $0.windowID == windowID })
                                guard let targetWin = scWin else {
                                    self.isCapturing = false
                                    return
                                }
                                let (cg, pxScale) = try await self.captureWindowSnapshot(
                                    targetWin,
                                    fallbackScale: scale,
                                    includeShadow: CaptureSettings.shared.windowShadow,
                                    showsCursor: CaptureSettings.shared.includeCursor
                                )
                                self.isCapturing = false
                                // Khối Chụp & Quay vừa tắt trong lúc chờ / chụp cửa sổ: bỏ ảnh.
                                guard FeatureCenter.shared.isEnabled(.capture) else { return }
                                self.handleCapturedCGImage(cg, scale: pxScale, mode: mode, actionOverride: actionOverride)
                            } catch {
                                self.isCapturing = false
                                self.handleCaptureFailure(error)
                            }
                        }
                    }
                }
            } catch {
                self.isCapturing = false
                self.handleCaptureFailure(error)
            }
        }
    }

    private func captureDisplaySnapshot(
        _ display: SCDisplay,
        scale: CGFloat,
        excludingApps: [SCRunningApplication],
        showsCursor: Bool
    ) async throws -> CGImage {
        let filter = SCContentFilter(display: display, excludingApplications: excludingApps, exceptingWindows: [])
        let cfg = SCStreamConfiguration()
        cfg.width = max(1, Int((CGFloat(display.width) * scale).rounded()))
        cfg.height = max(1, Int((CGFloat(display.height) * scale).rounded()))
        cfg.showsCursor = showsCursor
        cfg.captureResolution = .best
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
    }

    private func captureWindowSnapshot(
        _ window: SCWindow,
        fallbackScale: CGFloat,
        includeShadow: Bool,
        showsCursor: Bool
    ) async throws -> (CGImage, CGFloat) {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let pxScale = filter.pointPixelScale > 0 ? CGFloat(filter.pointPixelScale) : fallbackScale
        let rect = filter.contentRect.isEmpty ? window.frame : filter.contentRect
        let cfg = SCStreamConfiguration()
        cfg.ignoreShadowsSingleWindow = !includeShadow
        cfg.showsCursor = showsCursor
        cfg.captureResolution = .best
        cfg.width = max(1, Int((rect.width * pxScale).rounded()))
        cfg.height = max(1, Int((rect.height * pxScale).rounded()))
        let cg = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
        return (cg, pxScale)
    }

    // MARK: - Hoàn tất từ Chụp cuộn trang

    func completeExternalCapture(_ cg: CGImage, scale: CGFloat) {
        isCapturing = false
        handleCapturedCGImage(cg, scale: scale, mode: .region)
    }

    func finishScrollingSession() {
        isCapturing = false
    }

    // MARK: - Xử lý kết quả hậu chụp

    private func handleCapturedCGImage(_ cg: CGImage, scale: CGFloat, mode: CaptureMode, actionOverride: OverlayActionMode? = nil) {
        if CaptureSettings.shared.playShutterSound {
            playShutter()
        }
        PermissionCenter.shared.markScreenRecordingGranted()
        PermissionCenter.shared.refresh()

        if actionOverride == .ocr || (actionOverride == nil && mode == .ocr) {
            runOCR(on: cg, openTranslate: false)
            return
        }
        if actionOverride == .translate {
            runOCR(on: cg, openTranslate: true)
            return
        }

        let sizePt = NSSize(width: CGFloat(cg.width) / max(scale, 1), height: CGFloat(cg.height) / max(scale, 1))
        let nsImg = NSImage(cgImage: cg, size: sizePt)
        let pxSize = CGSize(width: cg.width, height: cg.height)
        let settings = CaptureSettings.shared
        // "Tự lưu" luôn ghi file khi bật; chỉ bước "thêm vào Kệ" cần khối Kệ file (không lấp đầy một Kệ đang ẩn).
        let autoSave = settings.autoAddToShelf

        let pngData: Data? = (settings.autoCopyToClipboard || (autoSave && settings.imageFormat == .png))
            ? Self.encodeCGImage(cg, format: .png, scale: scale)
            : nil

        var savedURL: URL?
        if autoSave {
            savedURL = saveCGImageToDisk(
                cg,
                scale: scale,
                format: settings.imageFormat,
                customURL: nil,
                preEncodedData: settings.imageFormat == .png ? pngData : nil
            )
            if let savedURL, FeatureCenter.shared.isEnabled(.shelf) {
                AppDelegate.shared?.model.addToShelf([savedURL])
            }
        }

        if settings.autoCopyToClipboard, let pngData {
            ClipboardWatcher.shared?.copyImage(pngData, source: L("Super Notch · Chụp màn hình", "Super Notch · Screenshot"))
        }

        let shot = CapturedScreenshot(
            image: nsImg,
            savedURL: savedURL,
            pixelSize: pxSize
        )
        recordCapture(shot)

        if mode == .pinRegion {
            PinnedScreenshotManager.shared.pin(shot)
            return
        }

        if actionOverride == .annotate {
            ScreenshotEditorManager.shared.open(shot)
            return
        }

        presentCapturedScreenshot(shot)
    }

    func ingestSystemScreenshot(url: URL) {
        let opts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let src = CGImageSourceCreateWithURL(url as CFURL, opts as CFDictionary),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return }

        let scale = Self.dpiScale(from: src)
        let sizePt = NSSize(width: CGFloat(cg.width) / scale, height: CGFloat(cg.height) / scale)
        let nsImg = NSImage(cgImage: cg, size: sizePt)
        let pxSize = CGSize(width: cg.width, height: cg.height)
        let settings = CaptureSettings.shared

        if settings.autoAddToShelf && FeatureCenter.shared.isEnabled(.shelf) {
            AppDelegate.shared?.model.addToShelf([url])
        }
        if settings.autoCopyToClipboard, let png = Self.encodeCGImage(cg, format: .png, scale: scale) {
            ClipboardWatcher.shared?.copyImage(png, source: L("Ảnh màn hình hệ thống", "System Screenshot"))
        }

        let shot = CapturedScreenshot(image: nsImg, savedURL: url, pixelSize: pxSize)
        recordCapture(shot)
        presentCapturedScreenshot(shot)
        Diag.log("Đồng bộ ảnh chụp hệ thống: \(url.lastPathComponent)")
    }

    func ingestSystemClipboardImage(_ data: Data) {
        let opts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let src = CGImageSourceCreateWithData(data as CFData, opts as CFDictionary),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return }

        let scale = Self.dpiScale(from: src)
        let sizePt = NSSize(width: CGFloat(cg.width) / scale, height: CGFloat(cg.height) / scale)
        let nsImg = NSImage(cgImage: cg, size: sizePt)
        let pxSize = CGSize(width: cg.width, height: cg.height)
        let settings = CaptureSettings.shared

        // Tự lưu không phụ thuộc Kệ file; chỉ bước thêm vào Kệ cần khối Kệ file bật.
        var savedURL: URL?
        if settings.autoAddToShelf {
            savedURL = saveCGImageToDisk(cg, scale: scale, format: settings.imageFormat, customURL: nil)
            if let savedURL, FeatureCenter.shared.isEnabled(.shelf) {
                AppDelegate.shared?.model.addToShelf([savedURL])
            }
        }

        let shot = CapturedScreenshot(image: nsImg, savedURL: savedURL, pixelSize: pxSize)
        recordCapture(shot)
        presentCapturedScreenshot(shot)
        Diag.log("Đồng bộ ảnh chụp hệ thống từ Bộ nhớ tạm")
    }

    private func presentCapturedScreenshot(_ shot: CapturedScreenshot) {
        if CaptureSettings.shared.openEditorDirectly {
            ScreenshotEditorManager.shared.open(shot)
        } else {
            AppDelegate.shared?.model.showTransient(.screenshot(shot), seconds: 8.0)
        }
    }

    private static func dpiScale(from source: CGImageSource) -> CGFloat {
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let dpi = (props[kCGImagePropertyDPIWidth] as? Double) ?? (props[kCGImagePropertyDPIHeight] as? Double),
           dpi > 0 {
            return max(1.0, CGFloat(dpi / 72.0))
        }
        return max(1.0, NSScreen.main?.backingScaleFactor ?? 2.0)
    }

    private func recordCapture(_ shot: CapturedScreenshot) {
        recentCaptures.removeAll { $0.id == shot.id }
        recentCaptures.insert(shot, at: 0)
        if recentCaptures.count > 8 {
            recentCaptures.removeLast(recentCaptures.count - 8)
        }
    }

    // MARK: - OCR (Vision)

    private func runOCR(on cg: CGImage, openTranslate: Bool = false) {
        Task.detached(priority: .userInitiated) {
            do {
                let result = try VisionOCR.recognize(cgImage: cg, usesLanguageCorrection: true)
                let text = result.fullText
                let lineCount = result.lines.count

                await MainActor.run {
                    if text.isEmpty {
                        AppDelegate.shared?.model.showTransient(
                            .message(
                                symbol: "text.viewfinder",
                                title: L("Không nhận thấy chữ nào", "No text detected"),
                                detail: L("Thử khoanh vùng rõ nét hơn", "Try selecting a sharper text area")
                            ),
                            seconds: 3.0
                        )
                    } else if openTranslate && FeatureCenter.shared.isEnabled(.translate) {
                        AppDelegate.shared?.model.translateSubTab = .translate
                        TranslateModel.shared.start(text: text)
                    } else {
                        // Khối Dịch nhanh tắt thì nút Dịch của ảnh chụp chỉ chép chữ, không mở Dịch.
                        ClipboardWatcher.shared?.copyText(text, source: L("Super Notch · Chụp chữ OCR", "Super Notch · OCR"))
                        let preview = String(text.prefix(64)).replacingOccurrences(of: "\n", with: " ")
                        AppDelegate.shared?.model.showTransient(
                            .message(
                                symbol: "text.viewfinder",
                                title: L("Đã chép chữ OCR (\(lineCount) dòng)", "Copied OCR text (\(lineCount) lines)"),
                                detail: preview
                            ),
                            seconds: 4.0
                        )
                    }
                }
            } catch {
                await MainActor.run {
                    AppDelegate.shared?.model.showTransient(
                        .message(
                            symbol: "exclamationmark.triangle",
                            title: L("Không quét được chữ", "OCR failed"),
                            detail: error.localizedDescription
                        ),
                        seconds: 3.5
                    )
                }
            }
        }
    }

    // MARK: - Tiện ích Xuất / Lưu / Cập nhật ảnh

    func updateScreenshot(_ shot: CapturedScreenshot, newImage: NSImage, pixelSize: CGSize) -> CapturedScreenshot {
        var updated = shot
        updated.image = newImage
        updated.pixelSize = pixelSize
        updated.revision += 1

        if let idx = recentCaptures.firstIndex(where: { $0.id == shot.id }) {
            recentCaptures[idx] = updated
        } else {
            recordCapture(updated)
        }
        if case .screenshot(let current) = AppDelegate.shared?.model.transient, current.id == shot.id {
            AppDelegate.shared?.model.showTransient(.screenshot(updated), seconds: 6.0)
        }
        return updated
    }

    func copyToClipboard(_ shot: CapturedScreenshot) {
        guard let cg = Self.cgImage(from: shot.image),
              let png = Self.encodeCGImage(cg, format: .png, scale: Self.inferredScale(image: shot.image, cg: cg)) else { return }
        ClipboardWatcher.shared?.copyImage(png, source: L("Super Notch · Chụp màn hình", "Super Notch · Screenshot"))
    }

    @discardableResult
    func saveToDisk(_ shot: CapturedScreenshot, customURL: URL? = nil, format: CaptureFormat? = nil) -> URL? {
        guard let cg = Self.cgImage(from: shot.image) else { return nil }
        let fmt = format ?? CaptureSettings.shared.imageFormat
        let scale = Self.inferredScale(image: shot.image, cg: cg)
        guard let url = saveCGImageToDisk(cg, scale: scale, format: fmt, customURL: customURL) else { return nil }

        if let idx = recentCaptures.firstIndex(where: { $0.id == shot.id }) {
            recentCaptures[idx].savedURL = url
            recentCaptures[idx].revision += 1
        }
        return url
    }

    @discardableResult
    func addToShelf(_ shot: CapturedScreenshot) -> URL? {
        if let existing = shot.savedURL, FileManager.default.fileExists(atPath: existing.path) {
            AppDelegate.shared?.model.addToShelf([existing])
            return existing
        }
        guard let url = saveToDisk(shot) else { return nil }
        AppDelegate.shared?.model.addToShelf([url])
        return url
    }

    /// Tạo tệp tạm PNG để kéo thả trực tiếp từ trình chỉnh sửa sang Finder / Slack / Messages.
    func temporaryDragFile(for image: NSImage) -> URL? {
        guard let cg = Self.cgImage(from: image),
              let data = Self.encodeCGImage(cg, format: .png, scale: Self.inferredScale(image: image, cg: cg)) else { return nil }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("SuperNotchCaptures", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        if let existing = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            let cutoff = Date().addingTimeInterval(-86_400)
            var kept: [(url: URL, mod: Date)] = []
            for file in existing {
                let mod = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                if mod < cutoff {
                    try? fm.removeItem(at: file)
                } else {
                    kept.append((file, mod))
                }
            }
            if kept.count > 20 {
                let overflow = kept.sorted { $0.mod < $1.mod }.prefix(kept.count - 20)
                for old in overflow { try? fm.removeItem(at: old.url) }
            }
        }
        let url = dir.appendingPathComponent(CaptureCoords.defaultFilename(ext: "png"))
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    // MARK: - Helpers nội bộ

    private func saveCGImageToDisk(
        _ cg: CGImage,
        scale: CGFloat,
        format: CaptureFormat,
        customURL: URL?,
        preEncodedData: Data? = nil
    ) -> URL? {
        let targetURL: URL
        if let customURL {
            targetURL = customURL
        } else {
            let dir = CaptureSettings.shared.saveDirectoryURL
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            targetURL = CaptureCoords.uniqueFileURL(in: dir, baseName: CaptureCoords.defaultTimestampName(), ext: format.fileExtension)
        }
        guard let data = preEncodedData ?? Self.encodeCGImage(cg, format: format, scale: scale) else { return nil }
        let path = targetURL.standardizedFileURL.path
        if ownSavedPaths.insert(path).inserted {
            ownSavedOrder.append(path)
            if ownSavedOrder.count > 250 {
                let overflow = ownSavedOrder.count - 120
                for old in ownSavedOrder.prefix(overflow) { ownSavedPaths.remove(old) }
                ownSavedOrder.removeFirst(overflow)
            }
        }
        do {
            try data.write(to: targetURL, options: .atomic)
            return targetURL
        } catch {
            ownSavedPaths.remove(path)
            ownSavedOrder.removeAll { $0 == path }
            Diag.log("Lưu ảnh thất bại: \(error.localizedDescription)")
            return nil
        }
    }

    nonisolated static func encodeCGImage(_ cg: CGImage, format: CaptureFormat, scale: CGFloat) -> Data? {
        let out = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(out, format.utType.identifier as CFString, 1, nil) else { return nil }
        let dpi = 72.0 * max(1.0, scale)
        var props: [CFString: Any] = [
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi,
        ]
        if format != .png {
            props[kCGImageDestinationLossyCompressionQuality] = 0.92
        }
        CGImageDestinationAddImage(dst, cg, props as CFDictionary)
        return CGImageDestinationFinalize(dst) ? (out as Data) : nil
    }

    nonisolated static func cgImage(from image: NSImage) -> CGImage? {
        var rect = NSRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    nonisolated static func inferredScale(image: NSImage, cg: CGImage) -> CGFloat {
        guard image.size.width > 0 else { return 2.0 }
        return max(1.0, CGFloat(cg.width) / image.size.width)
    }

    private func matchingSCDisplay(for screen: NSScreen, in displays: [SCDisplay]) -> SCDisplay? {
        guard let did = CaptureCoords.displayID(for: screen) else { return displays.first }
        return displays.first(where: { $0.displayID == did }) ?? displays.first
    }

    private static func cropCGImage(_ cg: CGImage, appKitGlobalRect: CGRect, screen: NSScreen, scale: CGFloat) -> CGImage? {
        let localX = appKitGlobalRect.minX - screen.frame.minX
        let localY = appKitGlobalRect.minY - screen.frame.minY
        let pxX = max(0, Int((localX * scale).rounded()))
        let pxY = max(0, Int(((screen.frame.height - (localY + appKitGlobalRect.height)) * scale).rounded()))
        let pxW = max(1, Int((appKitGlobalRect.width * scale).rounded()))
        let pxH = max(1, Int((appKitGlobalRect.height * scale).rounded()))
        let clampedW = min(pxW, cg.width - pxX)
        let clampedH = min(pxH, cg.height - pxY)
        guard clampedW > 0, clampedH > 0 else { return nil }
        return cg.cropping(to: CGRect(x: pxX, y: pxY, width: clampedW, height: clampedH))
    }

    private func playShutter() {
        let path = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif"
        if shutterSound == nil {
            shutterSound = FileManager.default.fileExists(atPath: path)
                ? NSSound(contentsOfFile: path, byReference: true)
                : NSSound(named: NSSound.Name("Tink"))
        }
        shutterSound?.stop()
        shutterSound?.play()
    }

    private func handleCaptureFailure(_ error: Error) {
        if Self.isScreenRecordingDeniedError(error) {
            Diag.log("Chụp màn hình cần quyền Ghi màn hình: \(error.localizedDescription)")
            PermissionCenter.shared.refresh()
            AppDelegate.shared?.model.showTransient(.permissionRequired(.screenRecording), seconds: 8.0)
        } else {
            showCaptureError(error)
        }
    }

    private static func isScreenRecordingDeniedError(_ error: Error) -> Bool {
        if let scErr = error as? SCStreamError, scErr.code == .userDeclined {
            return true
        }
        let ns = error as NSError
        if ns.domain == SCStreamErrorDomain && ns.code == -3801 {
            return true
        }
        return !CGPreflightScreenCaptureAccess()
    }

    private func showCaptureError(_ error: Error) {
        Diag.log("Chụp màn hình lỗi: \(error.localizedDescription)")
        PermissionCenter.shared.refresh()
        AppDelegate.shared?.model.showTransient(
            .message(
                symbol: "exclamationmark.triangle",
                title: L("Không chụp được màn hình", "Screenshot failed"),
                detail: error.localizedDescription
            ),
            seconds: 4.0
        )
    }
}
