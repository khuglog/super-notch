// Super Notch — Ghi sự kiện click chuột theo PTS và dựng AVVideoComposition (Auto-Zoom + Khung nền Làm đẹp).

import AppKit
@preconcurrency import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import Foundation

// MARK: - Dữ liệu click & Phong cách dựng video

struct RecordingClickEvent: Equatable, Sendable {
    let timestamp: TimeInterval
    /// Toạ độ chuẩn hoá [0, 1] theo gốc dưới-trái (khớp trực tiếp với Core Image).
    let normalizedPoint: CGPoint
}

struct VideoEditStyle: Equatable, Sendable {
    var autoZoomEnabled: Bool = false
    var zoomScale: CGFloat = 1.75
    var beautifyEnabled: Bool = false
    var presetIndex: Int = 0
    var paddingFraction: CGFloat = 0.06
    var cornerRadius: CGFloat = 20

    var isActive: Bool { autoZoomEnabled || beautifyEnabled }
}

// MARK: - Bộ ghi click thụ động trong lúc quay (đồng bộ đúng PTS qua các lần tạm dừng)

@MainActor
final class RecordingClickRecorder {
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var events: [RecordingClickEvent] = []
    private var targetRectProvider: (() -> CGRect?)?
    private var timestampProvider: (() -> TimeInterval?)?

    func start(
        targetRectProvider: @escaping () -> CGRect?,
        timestampProvider: @escaping () -> TimeInterval?
    ) {
        stopAndCollect()
        self.targetRectProvider = targetRectProvider
        self.timestampProvider = timestampProvider
        self.events = []

        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.recordClick(at: NSEvent.mouseLocation) }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            MainActor.assumeIsolated { self?.recordClick(at: NSEvent.mouseLocation) }
            return event
        }
    }

    @discardableResult
    func stopAndCollect() -> [RecordingClickEvent] {
        if let g = globalMonitor { NSEvent.removeMonitor(g) }
        if let l = localMonitor { NSEvent.removeMonitor(l) }
        globalMonitor = nil
        localMonitor = nil
        targetRectProvider = nil
        timestampProvider = nil
        let collected = events
        events = []
        return collected
    }

    private func recordClick(at mouse: NSPoint) {
        guard let ts = timestampProvider?(), ts >= 0,
              let rect = targetRectProvider?(),
              rect.width > 1, rect.height > 1,
              rect.contains(mouse) else { return }

        // AppKit origin nằm góc dưới-trái => chuẩn hoá trực tiếp ra hệ Core Image (gốc dưới-trái)
        let nx = min(max(0, (mouse.x - rect.minX) / rect.width), 1)
        let ny = min(max(0, (mouse.y - rect.minY) / rect.height), 1)
        if let last = events.last, ts - last.timestamp < 0.12 {
            return
        }
        events.append(RecordingClickEvent(timestamp: ts, normalizedPoint: CGPoint(x: nx, y: ny)))
    }
}

// MARK: - Bộ dựng AVVideoComposition dùng chung cho Live Player, MP4 & GIF

enum VideoCompositionBuilder {
    private nonisolated static let sharedCIContext: CIContext = {
        CIContext(options: [
            .workingColorSpace: CGColorSpaceCreateDeviceRGB(),
            .useSoftwareRenderer: false
        ])
    }()

    private struct ZoomCluster: Sendable {
        let clicks: [RecordingClickEvent]
        let rampInStart: TimeInterval
        let holdStart: TimeInterval
        let holdEnd: TimeInterval
        let rampOutEnd: TimeInterval
    }

    nonisolated static func build(
        asset: AVAsset,
        clicks: [RecordingClickEvent],
        style: VideoEditStyle
    ) async throws -> AVMutableVideoComposition? {
        guard style.isActive else { return nil }

        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard let videoTrack = tracks.first else { return nil }
        let rawSize = try await videoTrack.load(.naturalSize)
        let transform = try await videoTrack.load(.preferredTransform)
        let transformed = rawSize.applying(transform)
        let srcW = max(2, abs(transformed.width).rounded())
        let srcH = max(2, abs(transformed.height).rounded())
        // Bản quay có tốc độ khung thay đổi: nominalFrameRate là số trung bình (thấp) nên xuất ra bị giật,
        // dùng khung ngắn nhất của track để giữ đúng nhịp thật.
        let minDuration = try await videoTrack.load(.minFrameDuration)
        let nominalFPS = try await videoTrack.load(.nominalFrameRate)
        let fps = exportFPS(minFrameDuration: minDuration, nominalFrameRate: nominalFPS)

        // Kích thước đầu ra luôn chẵn (H.264/HEVC yêu cầu)
        let outW = Int(srcW) & ~1
        let outH = Int(srcH) & ~1
        let renderSize = CGSize(width: outW, height: outH)

        // Dựng trước cụm zoom theo click
        let clusters = style.autoZoomEnabled ? buildClusters(from: clicks) : []
        let targetScale = max(1.1, min(style.zoomScale, 2.5))

        // Dựng trước nền gradient + mặt nạ bo góc + bóng đổ 1 lần duy nhất ngoài closure khung hình
        let backdropPlan: BackdropPlan? = style.beautifyEnabled
            ? makeBackdropPlan(renderSize: renderSize, style: style)
            : nil

        let ciContext = sharedCIContext

        let composition = try await AVMutableVideoComposition.videoComposition(
            with: asset,
            applyingCIFiltersWithHandler: { request in
                var frame = request.sourceImage
                let extent = frame.extent
                guard extent.width > 1, extent.height > 1 else {
                    request.finish(with: frame, context: ciContext)
                    return
                }

                // Chuẩn hoá gốc về (0, 0)
                if extent.origin != .zero {
                    frame = frame.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
                }
                let srcSize = extent.size

                // 1. Click-Follow Auto-Zoom mượt theo thời gian khung hình
                if !clusters.isEmpty {
                    let t = request.compositionTime.seconds
                    let (zoom, focusNorm) = evaluateZoom(at: t, clusters: clusters, maxScale: targetScale)
                    if zoom > 1.002 {
                        let cropW = srcSize.width / zoom
                        let cropH = srcSize.height / zoom
                        let desiredCenterX = focusNorm.x * srcSize.width
                        let desiredCenterY = focusNorm.y * srcSize.height
                        let minOriginX: CGFloat = 0
                        let maxOriginX = max(0, srcSize.width - cropW)
                        let minOriginY: CGFloat = 0
                        let maxOriginY = max(0, srcSize.height - cropH)
                        let originX = min(max(minOriginX, desiredCenterX - cropW / 2), maxOriginX)
                        let originY = min(max(minOriginY, desiredCenterY - cropH / 2), maxOriginY)
                        let cropRect = CGRect(x: originX, y: originY, width: cropW, height: cropH)
                        frame = frame
                            .cropped(to: cropRect)
                            .transformed(by: CGAffineTransform(translationX: -originX, y: -originY))
                            .transformed(by: CGAffineTransform(scaleX: zoom, y: zoom))
                            .cropped(to: CGRect(origin: .zero, size: srcSize))
                    }
                }

                // 2. Khung nền gradient + bo góc + đổ bóng
                if let plan = backdropPlan {
                    let sx = plan.contentRect.width / srcSize.width
                    let sy = plan.contentRect.height / srcSize.height
                    let positioned = frame
                        .transformed(by: CGAffineTransform(scaleX: sx, y: sy))
                        .transformed(by: CGAffineTransform(translationX: plan.contentRect.minX, y: plan.contentRect.minY))

                    if let blend = CIFilter(name: "CIBlendWithAlphaMask") {
                        blend.setValue(positioned, forKey: kCIInputImageKey)
                        blend.setValue(plan.backdropWithShadow, forKey: kCIInputBackgroundImageKey)
                        blend.setValue(plan.roundedMask, forKey: kCIInputMaskImageKey)
                        if let out = blend.outputImage?.cropped(to: CGRect(origin: .zero, size: renderSize)) {
                            request.finish(with: out, context: ciContext)
                            return
                        }
                    }
                    let fallback = positioned.composited(over: plan.backdropWithShadow)
                        .cropped(to: CGRect(origin: .zero, size: renderSize))
                    request.finish(with: fallback, context: ciContext)
                    return
                }

                request.finish(with: frame.cropped(to: CGRect(origin: .zero, size: renderSize)), context: ciContext)
            }
        )

        composition.renderSize = renderSize
        composition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(fps))
        return composition
    }

    /// Chọn fps xuất: ưu tiên `minFrameDuration` hợp lệ (> 0), kẹp 15…60; không có thì lấy nominal, rồi 30.
    nonisolated static func exportFPS(minFrameDuration: CMTime, nominalFrameRate: Float) -> Int {
        func clamped(_ v: Double) -> Int { max(15, min(60, Int(v.rounded()))) }
        if minFrameDuration.isNumeric, minFrameDuration.seconds > 0, minFrameDuration.seconds.isFinite {
            return clamped(1.0 / minFrameDuration.seconds)
        }
        if nominalFrameRate.isFinite, nominalFrameRate > 0 {
            return clamped(Double(nominalFrameRate))
        }
        return 30
    }

    // MARK: - Tính toán quỹ đạo Auto-Zoom

    private nonisolated static func buildClusters(from clicks: [RecordingClickEvent]) -> [ZoomCluster] {
        let sorted = clicks.sorted { $0.timestamp < $1.timestamp }
        guard !sorted.isEmpty else { return [] }

        let mergeGap: TimeInterval = 1.6
        let rampIn: TimeInterval = 0.36
        let holdAfterLast: TimeInterval = 1.15
        let rampOut: TimeInterval = 0.45

        var grouped: [[RecordingClickEvent]] = []
        for c in sorted {
            if var lastGroup = grouped.last, let prev = lastGroup.last, c.timestamp - prev.timestamp <= mergeGap {
                lastGroup.append(c)
                grouped[grouped.count - 1] = lastGroup
            } else {
                grouped.append([c])
            }
        }

        return grouped.compactMap { grp -> ZoomCluster? in
            guard let first = grp.first, let last = grp.last else { return nil }
            let holdStart = first.timestamp
            let rampInStart = max(0, holdStart - rampIn)
            let holdEnd = last.timestamp + holdAfterLast
            let rampOutEnd = holdEnd + rampOut
            return ZoomCluster(
                clicks: grp,
                rampInStart: rampInStart,
                holdStart: holdStart,
                holdEnd: holdEnd,
                rampOutEnd: rampOutEnd
            )
        }
    }

    private nonisolated static func smoothStep(_ x: Double) -> CGFloat {
        let t = min(max(x, 0), 1)
        return CGFloat(t * t * (3 - 2 * t))
    }

    private nonisolated static func evaluateZoom(
        at t: TimeInterval,
        clusters: [ZoomCluster],
        maxScale: CGFloat
    ) -> (scale: CGFloat, focus: CGPoint) {
        for cluster in clusters {
            if t < cluster.rampInStart || t > cluster.rampOutEnd { continue }

            let intensity: CGFloat
            if t < cluster.holdStart {
                let span = max(0.01, cluster.holdStart - cluster.rampInStart)
                intensity = smoothStep((t - cluster.rampInStart) / span)
            } else if t <= cluster.holdEnd {
                intensity = 1.0
            } else {
                let span = max(0.01, cluster.rampOutEnd - cluster.holdEnd)
                intensity = 1.0 - smoothStep((t - cluster.holdEnd) / span)
            }

            let focus = interpolatedFocus(at: t, clicks: cluster.clicks)
            let scale = 1.0 + (maxScale - 1.0) * intensity
            return (scale, focus)
        }
        return (1.0, CGPoint(x: 0.5, y: 0.5))
    }

    private nonisolated static func interpolatedFocus(at t: TimeInterval, clicks: [RecordingClickEvent]) -> CGPoint {
        guard let first = clicks.first else { return CGPoint(x: 0.5, y: 0.5) }
        if clicks.count == 1 || t <= first.timestamp { return first.normalizedPoint }
        for i in 0..<(clicks.count - 1) {
            let a = clicks[i]
            let b = clicks[i + 1]
            if t <= b.timestamp {
                let span = max(0.01, min(0.35, b.timestamp - a.timestamp))
                let localStart = b.timestamp - span
                if t <= localStart { return a.normalizedPoint }
                let k = smoothStep((t - localStart) / span)
                return CGPoint(
                    x: a.normalizedPoint.x + (b.normalizedPoint.x - a.normalizedPoint.x) * k,
                    y: a.normalizedPoint.y + (b.normalizedPoint.y - a.normalizedPoint.y) * k
                )
            }
        }
        return clicks.last?.normalizedPoint ?? first.normalizedPoint
    }

    // MARK: - Dựng trước nền gradient & mặt nạ bo góc

    private struct BackdropPlan: @unchecked Sendable {
        let backdropWithShadow: CIImage
        let roundedMask: CIImage
        let contentRect: CGRect
    }

    private nonisolated static func makeBackdropPlan(renderSize: CGSize, style: VideoEditStyle) -> BackdropPlan? {
        let w = Int(renderSize.width)
        let h = Int(renderSize.height)
        guard w > 16, h > 16, let cs = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }

        let pad = (min(renderSize.width, renderSize.height) * style.paddingFraction).rounded()
        let contentW = max(16, renderSize.width - pad * 2)
        let contentH = max(16, renderSize.height - pad * 2)
        // Bảo toàn tỉ lệ khung hình gốc bên trong phần đệm
        let aspect = renderSize.width / renderSize.height
        let fittedW: CGFloat
        let fittedH: CGFloat
        if contentW / contentH > aspect {
            fittedH = contentH
            fittedW = (contentH * aspect).rounded()
        } else {
            fittedW = contentW
            fittedH = (contentW / aspect).rounded()
        }
        let contentRect = CGRect(
            x: ((renderSize.width - fittedW) / 2).rounded(),
            y: ((renderSize.height - fittedH) / 2).rounded(),
            width: fittedW,
            height: fittedH
        )
        let radius = min(style.cornerRadius, min(fittedW, fittedH) * 0.18)

        let presets = BeautifyStyle.presets
        let preset = presets[max(0, min(style.presetIndex, presets.count - 1))]

        // 1. Nền gradient + bóng đổ mềm dưới khung video
        guard let bgCtx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        let colors = [
            CGColor(srgbRed: preset.topLeft.r, green: preset.topLeft.g, blue: preset.topLeft.b, alpha: 1),
            CGColor(srgbRed: preset.bottomRight.r, green: preset.bottomRight.g, blue: preset.bottomRight.b, alpha: 1)
        ] as CFArray
        if let grad = CGGradient(colorsSpace: cs, colors: colors, locations: [0, 1]) {
            bgCtx.drawLinearGradient(
                grad,
                start: CGPoint(x: 0, y: renderSize.height),
                end: CGPoint(x: renderSize.width, y: 0),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }
        let roundedPath = CGPath(roundedRect: contentRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        bgCtx.saveGState()
        bgCtx.setShadow(
            offset: CGSize(width: 0, height: -10),
            blur: 32,
            color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.45)
        )
        bgCtx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        bgCtx.addPath(roundedPath)
        bgCtx.fillPath()
        bgCtx.restoreGState()

        guard let bgCG = bgCtx.makeImage() else { return nil }

        // 2. Mặt nạ alpha bo góc (trắng mờ đục bên trong contentRect, trong suốt bên ngoài)
        guard let maskCtx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        maskCtx.clear(CGRect(origin: .zero, size: renderSize))
        maskCtx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        maskCtx.addPath(roundedPath)
        maskCtx.fillPath()
        guard let maskCG = maskCtx.makeImage() else { return nil }

        return BackdropPlan(
            backdropWithShadow: CIImage(cgImage: bgCG),
            roundedMask: CIImage(cgImage: maskCG),
            contentRect: contentRect
        )
    }
}
