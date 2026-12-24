// Super Notch — Chụp màn hình cuộn (Scrolling Screenshot): tự ghép dải ảnh liên tiếp, loại bỏ header/footer dính và hỗ trợ Tự cuộn.

import AppKit
import Carbon.HIToolbox
import CoreGraphics
import ScreenCaptureKit
import SwiftUI

// MARK: - Bộ ghép ảnh cuộn (Stitching Engine thuần, nonisolated)

enum StitchOutcome: Sendable, Equatable {
    case stitched(addedPx: Int, totalHeightPx: Int, segments: Int)
    case unchanged
    case scrolledUp
    case lowConfidence
    case maxHeightReached
}

final class ScrollingImageStitcher: @unchecked Sendable {
    struct GrayFrame {
        let cols: Int
        let height: Int
        let pixels: [UInt8]
        let rowVariance: [Float]
    }

    let width: Int
    let frameHeight: Int
    let maxTotalHeightPx: Int = 24_000

    private let lock = NSLock()
    private var strips: [CGImage] = []
    private var lastGray: GrayFrame
    private var lastFrameCG: CGImage

    private(set) var detectedStickyTopPx: Int = 0
    private(set) var detectedStickyBottomPx: Int = 0
    private var pendingStickyBottomTrim: Int = 0
    private var stickyLocked: Bool = false
    private var totalStitchedHeight: Int
    private var segmentCount: Int = 1

    nonisolated var lockedTotalHeight: Int {
        lock.lock()
        defer { lock.unlock() }
        return totalStitchedHeight
    }

    nonisolated var lockedSegmentCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return segmentCount
    }

    nonisolated init?(initialFrame: CGImage) {
        guard initialFrame.width >= 32, initialFrame.height >= 48,
              let gray = Self.sampleGray(initialFrame) else { return nil }
        self.width = initialFrame.width
        self.frameHeight = initialFrame.height
        self.strips = [initialFrame]
        self.lastGray = gray
        self.lastFrameCG = initialFrame
        self.totalStitchedHeight = initialFrame.height
    }

    nonisolated func appendFrame(_ cg: CGImage) -> StitchOutcome {
        lock.lock()
        defer { lock.unlock() }
        guard cg.width == width, cg.height == frameHeight else {
            return .lowConfidence
        }
        guard totalStitchedHeight < maxTotalHeightPx else {
            return .maxHeightReached
        }
        guard let currGray = Self.sampleGray(cg) else {
            return .lowConfidence
        }

        // 1. Khung gần như không đổi -> bỏ qua
        let fullMAD = Self.rangeMAD(prev: lastGray, curr: currGray, yStart: 0, yEnd: frameHeight)
        if fullMAD < 1.8 {
            return .unchanged
        }

        // 2. Phát hiện header/footer dính ở khung cuộn đầu tiên có thay đổi phần thân giữa
        if !stickyLocked {
            let midStart = Int(Double(frameHeight) * 0.34)
            let midEnd = Int(Double(frameHeight) * 0.68)
            let midMAD = Self.rangeMAD(prev: lastGray, curr: currGray, yStart: midStart, yEnd: midEnd)
            if midMAD >= 2.5 {
                let topCap = min(frameHeight / 3, Int(Double(frameHeight) * 0.32))
                var topBand = 0
                for y in 0..<topCap {
                    if Self.rowDiff(prev: lastGray, py: y, curr: currGray, cy: y) < 2.2 {
                        topBand = y + 1
                    } else {
                        break
                    }
                }
                if topBand < 16 { topBand = 0 }

                let botFloor = max(topBand + 16, Int(Double(frameHeight) * 0.72))
                var botBand = 0
                for y in stride(from: frameHeight - 1, through: botFloor, by: -1) {
                    if Self.rowDiff(prev: lastGray, py: y, curr: currGray, cy: y) < 2.2 {
                        botBand = frameHeight - y
                    } else {
                        break
                    }
                }
                if botBand < 12 { botBand = 0 }

                let remaining = frameHeight - topBand - botBand
                if remaining >= frameHeight / 2 {
                    detectedStickyTopPx = topBand
                    detectedStickyBottomPx = botBand
                    pendingStickyBottomTrim = botBand
                    stickyLocked = true
                } else {
                    stickyLocked = true
                }
            }
        }

        let searchTop = detectedStickyTopPx
        let searchBottom = max(searchTop + 24, frameHeight - detectedStickyBottomPx)
        let movingH = searchBottom - searchTop
        guard movingH >= 24 else { return .lowConfidence }

        // Kiểm tra lại riêng phần thân động (khi có sticky header/footer)
        let movingMAD = Self.rangeMAD(prev: lastGray, curr: currGray, yStart: searchTop, yEnd: searchBottom)
        if movingMAD < 1.8 {
            return .unchanged
        }

        // 3. Khớp vùng chồng lấp Coarse -> Fine cho thao tác cuộn xuống: prev[y + dy] ≈ curr[y]
        let minDy = max(8, (movingH * 3) / 100)
        let minOverlap = max(24, movingH / 20)
        let maxDy = min(movingH - minOverlap, (movingH * 94) / 100)
        guard maxDy > minDy else { return .lowConfidence }

        var candidates: [(dy: Int, mad: Double, texRows: Int)] = []
        for dy in stride(from: minDy, through: maxDy, by: 2) {
            let res = Self.overlapError(
                prev: lastGray,
                curr: currGray,
                searchTop: searchTop,
                searchBottom: searchBottom,
                dy: dy,
                maxProbeRows: 32
            )
            if res.validRows >= 6 {
                candidates.append((dy: dy, mad: res.mad, texRows: res.texRows))
            }
        }
        guard !candidates.isEmpty else { return .lowConfidence }

        // Ưu tiên mức lỗi nhỏ nhất, nhẹ nhàng ưu tiên chồng lấp có kết cấu rõ
        candidates.sort { lhs, rhs in
            if abs(lhs.mad - rhs.mad) > 0.6 {
                return lhs.mad < rhs.mad
            }
            if lhs.texRows != rhs.texRows {
                return lhs.texRows > rhs.texRows
            }
            return lhs.dy < rhs.dy
        }

        var bestDy = candidates[0].dy
        var bestMAD = Double.greatestFiniteMagnitude
        var bestTexRows = 0

        for cand in candidates.prefix(6) {
            let lo = max(minDy, cand.dy - 2)
            let hi = min(maxDy, cand.dy + 2)
            for dy in lo...hi {
                let res = Self.overlapError(
                    prev: lastGray,
                    curr: currGray,
                    searchTop: searchTop,
                    searchBottom: searchBottom,
                    dy: dy,
                    maxProbeRows: nil,
                    rowStep: 1
                )
                guard res.validRows >= 8 else { continue }
                if res.mad + 0.001 < bestMAD || (abs(res.mad - bestMAD) <= 0.25 && res.texRows > bestTexRows) {
                    bestMAD = res.mad
                    bestDy = dy
                    bestTexRows = res.texRows
                }
            }
        }

        if bestMAD > 15.0 {
            // Kiểm tra xem người dùng có đang cuộn ngược lên không: prev[y] ≈ curr[y + dy]
            if Self.isScrolledUp(prev: lastGray, curr: currGray, searchTop: searchTop, searchBottom: searchBottom, minDy: minDy, maxDy: maxDy) {
                return .scrolledUp
            }
            return .lowConfidence
        }

        let effectiveTotalH = pendingStickyBottomTrim > 0 && strips.count == 1
            ? max(0, totalStitchedHeight - pendingStickyBottomTrim)
            : totalStitchedHeight
        let remainingBudget = maxTotalHeightPx - effectiveTotalH
        let appendHeight = min(bestDy, remainingBudget)
        guard appendHeight > 0 else {
            return .maxHeightReached
        }

        // Cắt đúng phần nội dung mới xuất hiện ở cạnh dưới vùng thân động
        let cropY = searchBottom - bestDy
        let stripRect = CGRect(x: 0, y: cropY, width: width, height: appendHeight)
        guard let strip = Self.copyCrop(cg, stripRect) else {
            return .lowConfidence
        }

        if pendingStickyBottomTrim > 0, strips.count == 1,
           let trimmed = Self.copyCrop(strips[0], CGRect(x: 0, y: 0, width: width, height: frameHeight - pendingStickyBottomTrim)) {
            strips[0] = trimmed
            totalStitchedHeight -= pendingStickyBottomTrim
        }
        pendingStickyBottomTrim = 0

        strips.append(strip)
        lastGray = currGray
        lastFrameCG = cg
        totalStitchedHeight += appendHeight
        segmentCount += 1

        if totalStitchedHeight >= maxTotalHeightPx {
            return .maxHeightReached
        }
        return .stitched(addedPx: appendHeight, totalHeightPx: totalStitchedHeight, segments: segmentCount)
    }

    nonisolated func finalizeCGImage() -> CGImage? {
        lock.lock()
        defer { lock.unlock() }
        guard !strips.isEmpty else { return nil }
        var finalStrips = strips
        var finalHeight = totalStitchedHeight

        if detectedStickyBottomPx > 0 && segmentCount > 1 {
            let botRect = CGRect(x: 0, y: frameHeight - detectedStickyBottomPx, width: width, height: detectedStickyBottomPx)
            if let botStrip = lastFrameCG.cropping(to: botRect) {
                finalStrips.append(botStrip)
                finalHeight += botStrip.height
            }
        }

        guard finalHeight > 0 else { return nil }
        let cs = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: finalHeight,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: cs,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        ctx.interpolationQuality = .none
        // CGContext gốc ở dưới-trái, vẽ dải đầu tiên ở trên cùng rồi đi dần xuống dưới.
        var cursorTop = finalHeight
        for strip in finalStrips {
            let h = strip.height
            cursorTop -= h
            ctx.draw(strip, in: CGRect(x: 0, y: cursorTop, width: width, height: h))
        }
        return ctx.makeImage()
    }

    nonisolated func makeThumbnail(maxWidth: CGFloat = 46, maxHeight: CGFloat = 68) -> NSImage? {
        lock.lock()
        var localStrips = strips
        var localHeight = totalStitchedHeight
        if detectedStickyBottomPx > 0 && segmentCount > 1 {
            let botRect = CGRect(x: 0, y: frameHeight - detectedStickyBottomPx, width: width, height: detectedStickyBottomPx)
            if let botStrip = lastFrameCG.cropping(to: botRect) {
                localStrips.append(botStrip)
                localHeight += botStrip.height
            }
        }
        let localWidth = width
        lock.unlock()

        guard !localStrips.isEmpty, localWidth > 0, localHeight > 0 else { return nil }
        let aspect = CGFloat(localWidth) / CGFloat(localHeight)
        var targetW = maxWidth
        var targetH = targetW / max(0.05, aspect)
        if targetH > maxHeight {
            targetH = maxHeight
            targetW = max(16, targetH * aspect)
        }
        let pxW = max(1, Int((targetW * 2).rounded()))
        let pxH = max(1, Int((targetH * 2).rounded()))
        let cs = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: pxW * 4,
            space: cs,
            bitmapInfo: bitmapInfo
        ) else { return nil }
        ctx.interpolationQuality = .medium
        let scaleY = CGFloat(pxH) / CGFloat(localHeight)
        var cursorTop = CGFloat(pxH)
        for strip in localStrips {
            let drawH = CGFloat(strip.height) * scaleY
            cursorTop -= drawH
            ctx.draw(strip, in: CGRect(x: 0, y: cursorTop, width: CGFloat(pxW), height: drawH))
        }
        guard let scaled = ctx.makeImage() else { return nil }
        return NSImage(cgImage: scaled, size: NSSize(width: targetW, height: targetH))
    }

    // MARK: - Helpers so khớp hàng điểm ảnh

    nonisolated private static func sampleGray(_ cg: CGImage) -> GrayFrame? {
        let w = cg.width
        let h = cg.height
        let leftTrim = min(w / 8, max(0, Int(Double(w) * 0.04)))
        let rightTrim = min(w / 4, max(24, w / 14))
        let cropW = w - leftTrim - rightTrim
        guard cropW >= 16,
              let cropped = (leftTrim > 0 || rightTrim > 0)
                ? cg.cropping(to: CGRect(x: leftTrim, y: 0, width: cropW, height: h))
                : cg else {
            return nil
        }

        let cols = max(16, min(220, cropW / 4))
        var pixels = [UInt8](repeating: 0, count: cols * h)
        let cs = CGColorSpaceCreateDeviceGray()
        let ok: Bool = pixels.withUnsafeMutableBytes { raw in
            guard let ptr = raw.baseAddress,
                  let ctx = CGContext(
                    data: ptr,
                    width: cols,
                    height: h,
                    bitsPerComponent: 8,
                    bytesPerRow: cols,
                    space: cs,
                    bitmapInfo: CGImageAlphaInfo.none.rawValue
                  ) else { return false }
            ctx.interpolationQuality = .low
            ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: cols, height: h))
            return true
        }
        guard ok else { return nil }

        var variances = [Float](repeating: 0, count: h)
        pixels.withUnsafeBufferPointer { buf in
            for y in 0..<h {
                let rowBase = y * cols
                var sum: Int = 0
                for x in 0..<cols {
                    sum += Int(buf[rowBase + x])
                }
                let mean = Float(sum) / Float(cols)
                var madSum: Float = 0
                for x in 0..<cols {
                    madSum += abs(Float(buf[rowBase + x]) - mean)
                }
                variances[y] = madSum / Float(cols)
            }
        }
        return GrayFrame(cols: cols, height: h, pixels: pixels, rowVariance: variances)
    }

    nonisolated private static func rowDiff(prev: GrayFrame, py: Int, curr: GrayFrame, cy: Int) -> Double {
        let cols = min(prev.cols, curr.cols)
        let pBase = py * prev.cols
        let cBase = cy * curr.cols
        var diffSum: Int = 0
        for x in 0..<cols {
            diffSum += abs(Int(prev.pixels[pBase + x]) - Int(curr.pixels[cBase + x]))
        }
        return Double(diffSum) / Double(cols)
    }

    nonisolated private static func rangeMAD(prev: GrayFrame, curr: GrayFrame, yStart: Int, yEnd: Int) -> Double {
        let lo = max(0, yStart)
        let hi = min(prev.height, curr.height, yEnd)
        guard hi > lo else { return 0 }
        var total: Double = 0
        var count = 0
        for y in stride(from: lo, to: hi, by: 2) {
            total += rowDiff(prev: prev, py: y, curr: curr, cy: y)
            count += 1
        }
        return count > 0 ? total / Double(count) : 0
    }

    nonisolated private static func overlapError(
        prev: GrayFrame,
        curr: GrayFrame,
        searchTop: Int,
        searchBottom: Int,
        dy: Int,
        maxProbeRows: Int?,
        rowStep: Int = 1
    ) -> (mad: Double, validRows: Int, texRows: Int) {
        let overlapH = (searchBottom - dy) - searchTop
        guard overlapH >= 8 else { return (999, 0, 0) }

        let step: Int
        if let maxProbe = maxProbeRows, overlapH > maxProbe {
            step = max(1, overlapH / maxProbe)
        } else {
            step = max(1, rowStep)
        }

        var weightedErr: Double = 0
        var weightSum: Double = 0
        var validRows = 0
        var texRows = 0

        var y = searchTop
        let yLimit = searchBottom - dy
        while y < yLimit {
            let py = y + dy
            let v = max(prev.rowVariance[py], curr.rowVariance[y])
            let isTextured = v >= 8.0
            let w: Double = isTextured ? 3.0 : 1.0
            let err = rowDiff(prev: prev, py: py, curr: curr, cy: y)
            weightedErr += err * w
            weightSum += w
            validRows += 1
            if isTextured { texRows += 1 }
            y += step
        }

        guard weightSum > 0 else { return (999, 0, 0) }
        return (weightedErr / weightSum, validRows, texRows)
    }

    /// Chép phần cắt sang bitmap riêng: `cropping(to:)` giữ cả khung hình gốc sống theo từng dải.
    nonisolated static func copyCrop(_ image: CGImage, _ rect: CGRect) -> CGImage? {
        guard let crop = image.cropping(to: rect),
              let ctx = CGContext(
                  data: nil,
                  width: crop.width,
                  height: crop.height,
                  bitsPerComponent: 8,
                  bytesPerRow: crop.width * 4,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
              ) else { return nil }
        ctx.interpolationQuality = .none
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
        return ctx.makeImage()
    }

    nonisolated private static func isScrolledUp(
        prev: GrayFrame,
        curr: GrayFrame,
        searchTop: Int,
        searchBottom: Int,
        minDy: Int,
        maxDy: Int
    ) -> Bool {
        for dy in stride(from: minDy, through: maxDy, by: 8) {
            // Đảo ngược: curr[y + dy] ≈ prev[y]
            let res = overlapError(
                prev: curr,
                curr: prev,
                searchTop: searchTop,
                searchBottom: searchBottom,
                dy: dy,
                maxProbeRows: 20
            )
            if res.validRows >= 6 && res.mad < 10.0 {
                return true
            }
        }
        return false
    }
}

// MARK: - Bộ điều phối Chụp cuộn trang

@MainActor
final class ScrollingCaptureController: ObservableObject {
    static let shared = ScrollingCaptureController()
    private static let autoScrollEventTag: Int64 = 0x534E5343

    @Published private(set) var isActive = false
    @Published private(set) var isAutoScrolling = false
    @Published private(set) var stitchedWidthPx: Int = 0
    @Published private(set) var stitchedHeightPx: Int = 0
    @Published private(set) var segmentCount: Int = 0
    @Published private(set) var statusHint: String = ""
    @Published private(set) var previewImage: NSImage?

    private var stitcher: ScrollingImageStitcher?
    private var captureDisplayID: CGDirectDisplayID = CGMainDisplayID()
    private var captureScreen: NSScreen?
    private var captureAppKitRect: CGRect = .zero
    private var captureScale: CGFloat = 2.0

    private var scDisplay: SCDisplay?
    private var excludingApps: [SCRunningApplication] = []

    private var borderPanel: NSPanel?
    private var hudPanel: NSPanel?
    private var loopTask: Task<Void, Never>?
    private var monitors: [Any] = []
    private var consecutiveUnchangedAutoTicks = 0

    private init() {}

    func start(displayID: CGDirectDisplayID, appKitRect: CGRect, scale: CGFloat) {
        guard appKitRect.width >= 40, appKitRect.height >= 60 else {
            CaptureEngine.shared.finishScrollingSession()
            return
        }
        cleanupResources()

        guard let screen = NSScreen.screens.first(where: { CaptureCoords.displayID(for: $0) == displayID }) ?? NSScreen.main else {
            CaptureEngine.shared.finishScrollingSession()
            return
        }

        captureDisplayID = displayID
        captureScreen = screen
        captureAppKitRect = appKitRect
        captureScale = scale

        isActive = true
        isAutoScrolling = false
        consecutiveUnchangedAutoTicks = 0
        stitchedWidthPx = Int((appKitRect.width * scale).rounded())
        stitchedHeightPx = Int((appKitRect.height * scale).rounded())
        segmentCount = 1
        statusHint = L("Cuộn xuống vùng đã chọn · Space: Tự cuộn · Enter: Xong",
                       "Scroll down inside area · Space: Auto-Scroll · Return: Done")
        previewImage = nil

        showBorderOverlay(around: appKitRect)
        showHUD(around: appKitRect, on: screen)
        installMonitors()

        loopTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let ready = await self.prepareStreamContextAndInitialFrame()
            guard ready, self.isActive else { return }
            await self.runCaptureLoop()
        }
    }

    func toggleAutoScroll() {
        guard isActive else { return }
        if isAutoScrolling {
            isAutoScrolling = false
            statusHint = L("Đã tạm dừng Tự cuộn · có thể cuộn tay tiếp",
                           "Auto-Scroll paused · continue scrolling manually")
            return
        }
        guard AXIsProcessTrusted() else {
            statusHint = L("Tự cuộn cần quyền Trợ năng · đang dùng cuộn tay",
                           "Auto-Scroll needs Accessibility · manual scroll works now")
            PermissionCenter.shared.promptAccessibilityOnly(collapseNotch: false)
            return
        }
        consecutiveUnchangedAutoTicks = 0
        isAutoScrolling = true
        ensurePointerInsideCaptureArea()
        statusHint = L("Đang tự động cuộn xuống… Bấm chuột hoặc Space để dừng",
                       "Auto-scrolling… Click or press Space to pause")
    }

    func finish() {
        guard isActive else { return }
        let activeStitcher = stitcher
        let scale = captureScale
        stitcher = nil
        previewImage = nil
        cleanupResources()
        isActive = false
        isAutoScrolling = false

        guard let activeStitcher else {
            CaptureEngine.shared.finishScrollingSession()
            return
        }

        Task.detached(priority: .userInitiated) {
            let finalCG = activeStitcher.finalizeCGImage()
            await MainActor.run {
                if let finalCG {
                    CaptureEngine.shared.completeExternalCapture(finalCG, scale: scale)
                } else {
                    CaptureEngine.shared.finishScrollingSession()
                }
            }
        }
    }

    func cancel() {
        guard isActive else { return }
        cleanupResources()
        isActive = false
        isAutoScrolling = false
        stitcher = nil
        previewImage = nil
        CaptureEngine.shared.finishScrollingSession()
    }

    // MARK: - Vòng lặp Chụp & Ghép

    private func prepareStreamContextAndInitialFrame() async -> Bool {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let myPID = ProcessInfo.processInfo.processIdentifier
            let myBundle = Bundle.main.bundleIdentifier
            excludingApps = content.applications.filter {
                (myBundle != nil && $0.bundleIdentifier == myBundle) || $0.processID == myPID
            }
            guard let targetDisplay = content.displays.first(where: { $0.displayID == captureDisplayID }) else {
                cancel()
                return false
            }
            scDisplay = targetDisplay
            guard let initial = try await captureCurrentRegionFrame() else {
                cancel()
                return false
            }
            guard let s = ScrollingImageStitcher(initialFrame: initial) else {
                cancel()
                return false
            }
            stitcher = s
            stitchedWidthPx = s.width
            stitchedHeightPx = s.lockedTotalHeight
            segmentCount = s.lockedSegmentCount
            previewImage = s.makeThumbnail()
            return true
        } catch {
            Diag.log("Chụp cuộn trang lỗi: \(error.localizedDescription)")
            cancel()
            return false
        }
    }

    private func runCaptureLoop() async {
        while isActive && !Task.isCancelled {
            let intervalMs: UInt64 = isAutoScrolling ? 230 : 160
            try? await Task.sleep(for: .milliseconds(intervalMs))
            guard isActive && !Task.isCancelled else { break }

            if isAutoScrolling {
                postSmoothScrollStep()
                try? await Task.sleep(for: .milliseconds(210))
                guard isActive && !Task.isCancelled else { break }
            }

            guard let cg = try? await captureCurrentRegionFrame(),
                  let activeStitcher = stitcher else { continue }

            let (outcome, thumb) = await Task.detached(priority: .userInitiated) { () -> (StitchOutcome, NSImage?) in
                let out = activeStitcher.appendFrame(cg)
                let preview: NSImage?
                if case .stitched = out {
                    preview = activeStitcher.makeThumbnail()
                } else {
                    preview = nil
                }
                return (out, preview)
            }.value

            guard isActive else { break }
            handleStitchOutcome(outcome, thumbnail: thumb, stitcher: activeStitcher)
        }
    }

    private func handleStitchOutcome(_ outcome: StitchOutcome, thumbnail: NSImage?, stitcher: ScrollingImageStitcher) {
        switch outcome {
        case .stitched(_, let totalHeightPx, let segments):
            consecutiveUnchangedAutoTicks = 0
            stitchedHeightPx = totalHeightPx
            segmentCount = segments
            if let thumbnail {
                previewImage = thumbnail
            }
            statusHint = isAutoScrolling
                ? L("Đang tự động cuộn và ghép…", "Auto-scrolling & stitching…")
                : L("Đã ghép \(segments) đoạn · tiếp tục cuộn xuống hoặc bấm Xong",
                    "Stitched \(segments) segments · scroll more or click Done")

        case .unchanged:
            if isAutoScrolling {
                consecutiveUnchangedAutoTicks += 1
                if consecutiveUnchangedAutoTicks >= 4 {
                    isAutoScrolling = false
                    if stitcher.lockedSegmentCount > 1 {
                        statusHint = L("Đã cuộn tới cuối trang · đang hoàn tất…",
                                       "Reached end of page · finishing…")
                        finish()
                    } else {
                        statusHint = L("Vùng chọn không cuộn được · hãy di chuột vào trang và cuộn tay",
                                       "Area didn't scroll · hover the page & scroll manually")
                    }
                }
            }

        case .scrolledUp:
            if !isAutoScrolling {
                statusHint = L("Đang cuộn lên (chỉ ghép khi cuộn xuống)",
                               "Scrolled up (stitches downwards only)")
            }

        case .lowConfidence:
            break

        case .maxHeightReached:
            isAutoScrolling = false
            stitchedHeightPx = stitcher.lockedTotalHeight
            segmentCount = stitcher.lockedSegmentCount
            statusHint = L("Đạt giới hạn độ dài tối đa (24.000px) · đang hoàn tất…",
                           "Max stitched height reached (24,000px) · finishing…")
            finish()
        }
    }

    private func captureCurrentRegionFrame() async throws -> CGImage? {
        guard let display = scDisplay, let screen = captureScreen else { return nil }
        let filter = SCContentFilter(display: display, excludingApplications: excludingApps, exceptingWindows: [])
        let localLeft = captureAppKitRect.minX - screen.frame.minX
        let localTop = screen.frame.maxY - captureAppKitRect.maxY

        let cfg = SCStreamConfiguration()
        cfg.sourceRect = CGRect(x: localLeft, y: localTop, width: captureAppKitRect.width, height: captureAppKitRect.height)
        cfg.width = max(1, Int((captureAppKitRect.width * captureScale).rounded()))
        cfg.height = max(1, Int((captureAppKitRect.height * captureScale).rounded()))
        cfg.showsCursor = false
        cfg.captureResolution = .best
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
    }

    private func ensurePointerInsideCaptureArea() {
        let pt = NSEvent.mouseLocation
        let inHUD = hudPanel?.frame.contains(pt) == true
        guard !captureAppKitRect.contains(pt) || inHUD else { return }
        let primaryH = CaptureCoords.primaryDisplayHeight
        var targetAppKit = CGPoint(x: captureAppKitRect.midX, y: captureAppKitRect.midY)
        if let hudFrame = hudPanel?.frame, hudFrame.contains(targetAppKit) {
            if captureAppKitRect.maxY - hudFrame.maxY >= 20 {
                targetAppKit.y = hudFrame.maxY + 14
            } else if hudFrame.minY - captureAppKitRect.minY >= 20 {
                targetAppKit.y = hudFrame.minY - 14
            }
        }
        CGWarpMouseCursorPosition(CGPoint(x: targetAppKit.x, y: primaryH - targetAppKit.y))
    }

    private func postSmoothScrollStep() {
        ensurePointerInsideCaptureArea()
        let primaryH = CaptureCoords.primaryDisplayHeight
        let targetPt = CGPoint(x: captureAppKitRect.midX, y: primaryH - captureAppKitRect.midY)
        let stepPx = Int32(min(420, max(180, Int((captureAppKitRect.height * 0.45).rounded()))))
        if let ev = CGEvent(
            scrollWheelEvent2Source: nil,
            units: .pixel,
            wheelCount: 1,
            wheel1: -stepPx,
            wheel2: 0,
            wheel3: 0
        ) {
            ev.location = targetPt
            ev.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            ev.setIntegerValueField(.eventSourceUserData, value: Self.autoScrollEventTag)
            ev.post(tap: .cghidEventTap)
        }
    }

    // MARK: - Viền & Thanh điều khiển nổi

    private func showBorderOverlay(around rect: CGRect) {
        let frame = rect.insetBy(dx: -3, dy: -3)
        let p = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.sharingType = .none
        p.animationBehavior = .none

        let borderView = ScrollingBorderOverlayView(frame: CGRect(origin: .zero, size: frame.size))
        p.contentView = borderView
        p.setFrame(frame, display: true)
        p.orderFrontRegardless()
        borderPanel = p
    }

    private func showHUD(around rect: CGRect, on screen: NSScreen) {
        let hudSize = NSSize(width: 470, height: 74)
        let vis = screen.visibleFrame
        let x = min(max(vis.minX + 12, rect.midX - hudSize.width / 2), vis.maxX - hudSize.width - 12)
        let y: CGFloat
        if rect.minY - hudSize.height - 14 >= vis.minY {
            y = rect.minY - hudSize.height - 14
        } else if rect.maxY + hudSize.height + 14 <= vis.maxY {
            y = rect.maxY + 14
        } else {
            y = vis.maxY - hudSize.height - 16
        }

        let hudFrame = NSRect(x: x, y: y, width: hudSize.width, height: hudSize.height)
        let p = NSPanel(
            contentRect: hudFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.isMovableByWindowBackground = true
        p.sharingType = .none
        p.animationBehavior = .none

        let host = NSHostingView(rootView: ScrollingCaptureHUDView(controller: self))
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        p.contentView = host
        p.setFrame(hudFrame, display: true)
        p.orderFrontRegardless()
        hudPanel = p
    }

    private func installMonitors() {
        let keyHandler: (NSEvent) -> Bool = { [weak self] e in
            guard let self, self.isActive else { return false }
            if Int(e.keyCode) == kVK_Escape {
                self.cancel()
                return true
            }
            if Int(e.keyCode) == kVK_Return || Int(e.keyCode) == kVK_ANSI_KeypadEnter {
                self.finish()
                return true
            }
            if Int(e.keyCode) == kVK_Space {
                self.toggleAutoScroll()
                return true
            }
            return false
        }

        if let local = NSEvent.addLocalMonitorForEvents(matching: [.keyDown], handler: { e in
            let handled = MainActor.assumeIsolated { keyHandler(e) }
            return handled ? nil : e
        }) { monitors.append(local) }

        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown], handler: { e in
            MainActor.assumeIsolated { _ = keyHandler(e) }
        }) { monitors.append(global) }

        // Nếu người dùng tự cuộn hoặc bấm ngoài HUD lúc Auto-Scroll đang chạy thì tạm dừng Auto-Scroll ngay.
        if let wheel = NSEvent.addGlobalMonitorForEvents(matching: [.scrollWheel, .leftMouseDown], handler: { [weak self] e in
            let isOwnScroll = (e.type == .scrollWheel && e.cgEvent?.getIntegerValueField(.eventSourceUserData) == ScrollingCaptureController.autoScrollEventTag)
            if isOwnScroll { return }
            MainActor.assumeIsolated {
                guard let self, self.isActive, self.isAutoScrolling else { return }
                self.isAutoScrolling = false
                self.statusHint = L("Đã tạm dừng Tự cuộn · tiếp tục cuộn tay hoặc bấm Xong",
                                    "Auto-Scroll paused · scroll manually or click Done")
            }
        }) { monitors.append(wheel) }
    }

    private func cleanupResources() {
        loopTask?.cancel()
        loopTask = nil
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors.removeAll()
        borderPanel?.orderOut(nil)
        borderPanel = nil
        hudPanel?.orderOut(nil)
        hudPanel = nil
        captureScreen = nil
        scDisplay = nil
        excludingApps.removeAll()
    }
}

// MARK: - View viền & HUD nổi

private final class ScrollingBorderOverlayView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let inset = bounds.insetBy(dx: 1.5, dy: 1.5)
        let path = NSBezierPath(roundedRect: inset, xRadius: 4, yRadius: 4)
        path.lineWidth = 2.5
        let pattern: [CGFloat] = [7, 5]
        path.setLineDash(pattern, count: 2, phase: 0)
        NSColor(calibratedRed: 1.0, green: 0.42, blue: 0.38, alpha: 0.92).setStroke()
        path.stroke()
    }
}

struct ScrollingCaptureHUDView: View {
    @ObservedObject var controller: ScrollingCaptureController

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.white.opacity(0.08))
                if let img = controller.previewImage {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                } else {
                    Image(systemName: "arrow.up.and.down.text.horizontal")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(NotchPalette.textPrimary)
                }
            }
            .frame(width: 40, height: 54)
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 1))

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(L("Chụp cuộn", "Scrolling"))
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(NotchPalette.textPrimary)
                        .lineLimit(1)
                    Text("\(controller.stitchedWidthPx) × \(controller.stitchedHeightPx) px · \(controller.segmentCount)")
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(1)
                }
                Text(controller.statusHint)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 4)

            HStack(spacing: 6) {
                Button(controller.isAutoScrolling ? L("Dừng", "Stop") : L("Tự cuộn", "Auto-Scroll")) {
                    controller.toggleAutoScroll()
                }
                .buttonStyle(PillButton(prominent: controller.isAutoScrolling, tint: controller.isAutoScrolling ? NotchPalette.warning : nil, compact: true))

                Button(L("Xong", "Done")) {
                    controller.finish()
                }
                .buttonStyle(PillButton(prominent: true, compact: true))

                NotchMiniIconButton(
                    symbol: "xmark",
                    size: 24,
                    iconSize: 10,
                    foreground: .white.opacity(0.85),
                    fillOpacity: 0.14,
                    help: L("Huỷ chụp cuộn (Esc)", "Cancel scrolling capture (Esc)")
                ) {
                    controller.cancel()
                }
            }
            .layoutPriority(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(width: 470, height: 74)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.black.opacity(0.88))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
        )
        .environment(\.colorScheme, .dark)
    }
}
