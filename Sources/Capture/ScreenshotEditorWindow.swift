// Super Notch — Trình chỉnh sửa ảnh chụp nâng cao (khoanh vùng, mũi tên, số bước, làm mờ, tiêu điểm, cắt ảnh, làm đẹp nền).

import AppKit
import Carbon.HIToolbox
import CoreImage
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Snapshot & Renderer chất lượng Retina

private struct EditorSnapshot {
    let baseCG: CGImage
    let annotations: [AnnotationItem]
}

enum ScreenshotRenderer {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    static func beautifiedLayout(imgW: CGFloat, imgH: CGFloat, padPx: CGFloat, aspect: BeautifyAspect) -> (canvas: CGSize, imageRect: CGRect) {
        var canvasW = imgW + padPx * 2
        var canvasH = imgH + padPx * 2
        if let targetRatio = aspect.ratio, canvasH > 0 {
            let currentRatio = canvasW / canvasH
            if currentRatio < targetRatio {
                canvasW = canvasH * targetRatio
            } else {
                canvasH = canvasW / targetRatio
            }
        }
        let imgRect = CGRect(
            x: (canvasW - imgW) / 2,
            y: (canvasH - imgH) / 2,
            width: imgW,
            height: imgH
        )
        return (CGSize(width: canvasW.rounded(), height: canvasH.rounded()), imgRect)
    }

    /// Trả `nil` khi không dựng được ảnh đã che: không bao giờ rơi về điểm ảnh chưa che.
    static func applyBlurRegions(on cg: CGImage, items: [AnnotationItem]) -> CGImage? {
        let blurs = items.filter { $0.tool == .blur && $0.normalizedRect.width >= 4 && $0.normalizedRect.height >= 4 }
        guard !blurs.isEmpty else { return cg }

        let baseCI = CIImage(cgImage: cg)
        let extent = baseCI.extent
        let h = extent.height
        var acc = baseCI

        for item in blurs {
            let r = item.normalizedRect
            let ciRect = CGRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height).intersection(extent)
            guard !ciRect.isNull, !ciRect.isEmpty else { continue }

            let filtered: CIImage?
            switch item.blurStyle {
            case .pixelate:
                let f = CIFilter(name: "CIPixellate")
                f?.setValue(acc.clampedToExtent(), forKey: kCIInputImageKey)
                f?.setValue(max(12.0, Double(item.lineWidth) * 3.5), forKey: kCIInputScaleKey)
                f?.setValue(CIVector(x: ciRect.midX, y: ciRect.midY), forKey: kCIInputCenterKey)
                filtered = f?.outputImage?.cropped(to: ciRect)
            case .gaussian:
                let f = CIFilter(name: "CIGaussianBlur")
                f?.setValue(acc.clampedToExtent(), forKey: kCIInputImageKey)
                f?.setValue(max(10.0, Double(item.lineWidth) * 2.8), forKey: kCIInputRadiusKey)
                filtered = f?.outputImage?.cropped(to: ciRect)
            case .blackout:
                filtered = CIImage(color: CIColor(red: 0.06, green: 0.06, blue: 0.08, alpha: 1.0)).cropped(to: ciRect)
            }
            if let patch = filtered {
                acc = patch.composited(over: acc)
            }
        }
        return ciContext.createCGImage(acc, from: extent)
    }

    static func render(
        baseImage: CGImage,
        annotations: [AnnotationItem],
        beautify: BeautifyStyle,
        scale: CGFloat
    ) -> NSImage? {
        guard let blurredCG = applyBlurRegions(on: baseImage, items: annotations) else { return nil }
        let w = CGFloat(blurredCG.width)
        let h = CGFloat(blurredCG.height)

        let cs = CGColorSpaceCreateDeviceRGB()
        guard let innerCtx = CGContext(
            data: nil,
            width: Int(w),
            height: Int(h),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return NSImage(cgImage: blurredCG, size: NSSize(width: w / scale, height: h / scale))
        }

        innerCtx.draw(blurredCG, in: CGRect(x: 0, y: 0, width: w, height: h))
        innerCtx.saveGState()
        innerCtx.translateBy(x: 0, y: h)
        innerCtx.scaleBy(x: 1, y: -1)

        let nsCtx = NSGraphicsContext(cgContext: innerCtx, flipped: true)
        let prev = NSGraphicsContext.current
        NSGraphicsContext.current = nsCtx
        drawAnnotations(annotations, in: innerCtx, imageSize: CGSize(width: w, height: h), selectedID: nil, handleScale: 1)
        NSGraphicsContext.current = prev
        innerCtx.restoreGState()

        guard let annotatedCG = innerCtx.makeImage() else {
            return NSImage(cgImage: blurredCG, size: NSSize(width: w / scale, height: h / scale))
        }

        if !beautify.enabled {
            return NSImage(cgImage: annotatedCG, size: NSSize(width: w / scale, height: h / scale))
        }

        let padPx = beautify.padding * scale
        let layout = beautifiedLayout(imgW: w, imgH: h, padPx: padPx, aspect: beautify.aspect)
        let outW = Int(layout.canvas.width)
        let outH = Int(layout.canvas.height)
        guard let outCtx = CGContext(
            data: nil,
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return NSImage(cgImage: annotatedCG, size: NSSize(width: w / scale, height: h / scale))
        }

        let preset = BeautifyStyle.presets[min(max(0, beautify.presetIndex), BeautifyStyle.presets.count - 1)]
        if let grad = CGGradient(
            colorsSpace: cs,
            colors: [preset.topLeft.nsColor.cgColor, preset.bottomRight.nsColor.cgColor] as CFArray,
            locations: [0, 1]
        ) {
            outCtx.drawLinearGradient(
                grad,
                start: CGPoint(x: 0, y: CGFloat(outH)),
                end: CGPoint(x: CGFloat(outW), y: 0),
                options: []
            )
        }

        let cornerPx = beautify.cornerRadius * scale
        let imgPath = CGPath(roundedRect: layout.imageRect, cornerWidth: cornerPx, cornerHeight: cornerPx, transform: nil)
        if beautify.shadowRadius > 0 {
            outCtx.saveGState()
            outCtx.setShadow(
                offset: CGSize(width: 0, height: -beautify.shadowRadius * scale * 0.35),
                blur: beautify.shadowRadius * scale,
                color: NSColor.black.withAlphaComponent(0.45).cgColor
            )
            outCtx.addPath(imgPath)
            outCtx.setFillColor(NSColor.black.cgColor)
            outCtx.fillPath()
            outCtx.restoreGState()
        }

        outCtx.saveGState()
        outCtx.addPath(imgPath)
        outCtx.clip()
        outCtx.draw(annotatedCG, in: layout.imageRect)
        outCtx.restoreGState()

        if let finalCG = outCtx.makeImage() {
            return NSImage(
                cgImage: finalCG,
                size: NSSize(width: CGFloat(finalCG.width) / scale, height: CGFloat(finalCG.height) / scale)
            )
        }
        return NSImage(cgImage: annotatedCG, size: NSSize(width: w / scale, height: h / scale))
    }

    static func drawAnnotations(
        _ items: [AnnotationItem],
        in ctx: CGContext,
        imageSize: CGSize,
        selectedID: UUID?,
        handleScale: CGFloat
    ) {
        // 1. Tiêu điểm (Spotlight): làm tối phần còn lại
        let spots = items.filter { $0.tool == .spotlight && $0.normalizedRect.width >= 4 && $0.normalizedRect.height >= 4 }
        if !spots.isEmpty {
            ctx.saveGState()
            let mask = CGMutablePath()
            mask.addRect(CGRect(origin: .zero, size: imageSize))
            for s in spots {
                mask.addRoundedRect(in: s.normalizedRect, cornerWidth: 10, cornerHeight: 10)
            }
            ctx.addPath(mask)
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.55).cgColor)
            ctx.fillPath(using: .evenOdd)

            for s in spots {
                let p = CGPath(roundedRect: s.normalizedRect, cornerWidth: 10, cornerHeight: 10, transform: nil)
                ctx.addPath(p)
                ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.7).cgColor)
                ctx.setLineWidth(2)
                ctx.strokePath()
            }
            ctx.restoreGState()
        }

        // 2. Các đối tượng vẽ vector & ghi chú
        for item in items {
            switch item.tool {
            case .rectangle:
                let r = item.normalizedRect
                let path = CGPath(roundedRect: r, cornerWidth: 6, cornerHeight: 6, transform: nil)
                ctx.saveGState()
                if item.filled {
                    ctx.addPath(path)
                    ctx.setFillColor(item.color.nsColor.withAlphaComponent(0.22).cgColor)
                    ctx.fillPath()
                }
                ctx.addPath(path)
                ctx.setStrokeColor(item.color.nsColor.cgColor)
                ctx.setLineWidth(item.lineWidth)
                ctx.strokePath()
                ctx.restoreGState()

            case .ellipse:
                let r = item.normalizedRect
                ctx.saveGState()
                if item.filled {
                    ctx.setFillColor(item.color.nsColor.withAlphaComponent(0.22).cgColor)
                    ctx.fillEllipse(in: r)
                }
                ctx.setStrokeColor(item.color.nsColor.cgColor)
                ctx.setLineWidth(item.lineWidth)
                ctx.strokeEllipse(in: r)
                ctx.restoreGState()

            case .line:
                ctx.saveGState()
                ctx.setStrokeColor(item.color.nsColor.cgColor)
                ctx.setLineWidth(item.lineWidth)
                ctx.setLineCap(.round)
                ctx.move(to: item.start)
                ctx.addLine(to: item.end)
                ctx.strokePath()
                ctx.restoreGState()

            case .arrow:
                drawArrow(item: item, in: ctx)

            case .freehand, .highlighter:
                drawStrokePath(item: item, in: ctx)

            case .text:
                drawTextCallout(item: item, maxWidth: imageSize.width * 0.65, in: ctx)

            case .counter:
                drawCounterBadge(item: item, in: ctx)

            case .blur, .spotlight, .select, .crop:
                break
            }

            if item.id == selectedID {
                drawSelectionOverlay(for: item, in: ctx, handleScale: handleScale, maxTextWidth: imageSize.width * 0.65)
            }
        }
    }

    private static func drawArrow(item: AnnotationItem, in ctx: CGContext) {
        let dx = item.end.x - item.start.x
        let dy = item.end.y - item.start.y
        let len = hypot(dx, dy)
        guard len >= 2 else { return }

        let headLen = min(len * 0.65, max(18.0, item.lineWidth * 3.6))
        let headAngle: CGFloat = .pi / 6.5
        let angle = atan2(dy, dx)

        let shaftEnd = CGPoint(
            x: item.end.x - cos(angle) * headLen * 0.72,
            y: item.end.y - sin(angle) * headLen * 0.72
        )

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 4, color: NSColor.black.withAlphaComponent(0.28).cgColor)
        ctx.setStrokeColor(item.color.nsColor.cgColor)
        ctx.setLineWidth(item.lineWidth)
        ctx.setLineCap(.round)
        ctx.move(to: item.start)
        ctx.addLine(to: shaftEnd)
        ctx.strokePath()

        let p1 = CGPoint(x: item.end.x - headLen * cos(angle - headAngle), y: item.end.y - headLen * sin(angle - headAngle))
        let p2 = CGPoint(x: item.end.x - headLen * cos(angle + headAngle), y: item.end.y - headLen * sin(angle + headAngle))
        ctx.setFillColor(item.color.nsColor.cgColor)
        ctx.move(to: item.end)
        ctx.addLine(to: p1)
        ctx.addLine(to: p2)
        ctx.closePath()
        ctx.fillPath()
        ctx.restoreGState()
    }

    private static func drawStrokePath(item: AnnotationItem, in ctx: CGContext) {
        let pts = item.points.count >= 2 ? item.points : [item.start, item.end]
        guard pts.count >= 2 else { return }
        ctx.saveGState()
        let isHighlighter = item.tool == .highlighter
        ctx.setStrokeColor(item.color.nsColor.withAlphaComponent(isHighlighter ? 0.36 : 1.0).cgColor)
        ctx.setLineWidth(isHighlighter ? max(18, item.lineWidth * 3.8) : item.lineWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        ctx.move(to: pts[0])
        if pts.count == 2 {
            ctx.addLine(to: pts[1])
        } else {
            for i in 1..<pts.count {
                let prev = pts[i - 1]
                let cur = pts[i]
                let mid = CGPoint(x: (prev.x + cur.x) / 2, y: (prev.y + cur.y) / 2)
                ctx.addQuadCurve(to: mid, control: prev)
            }
            if let last = pts.last { ctx.addLine(to: last) }
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    static func textBoundingBox(for item: AnnotationItem, maxWidth: CGFloat) -> CGRect {
        let font = NSFont.systemFont(ofSize: item.fontSize, weight: .semibold)
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let measured = (item.text as NSString).boundingRect(
            with: CGSize(width: max(120, maxWidth), height: 4000),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )
        let padX = max(14, (item.fontSize * 0.5).rounded())
        let padY = max(8, (item.fontSize * 0.28).rounded())
        return CGRect(
            x: item.start.x,
            y: item.start.y,
            width: ceil(measured.width) + padX * 2,
            height: ceil(measured.height) + padY * 2
        )
    }

    private static func drawTextCallout(item: AnnotationItem, maxWidth: CGFloat, in ctx: CGContext) {
        guard !item.text.isEmpty else { return }
        let box = textBoundingBox(for: item, maxWidth: maxWidth)
        let padX = max(14, (item.fontSize * 0.5).rounded())
        let padY = max(8, (item.fontSize * 0.28).rounded())
        let radius = max(10, (item.fontSize * 0.36).rounded())

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 3), blur: 6, color: NSColor.black.withAlphaComponent(0.32).cgColor)
        let bg = CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.addPath(bg)
        ctx.setFillColor(item.color.nsColor.withAlphaComponent(0.94).cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        let textColor: NSColor = item.color.isLight ? .black : .white
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: item.fontSize, weight: .semibold),
            .foregroundColor: textColor
        ]
        let drawRect = CGRect(x: box.minX + padX, y: box.minY + padY, width: box.width - padX * 2, height: box.height - padY * 2)
        (item.text as NSString).draw(with: drawRect, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs)
    }

    private static func drawCounterBadge(item: AnnotationItem, in ctx: CGContext) {
        let radius = max(16.0, item.fontSize * 0.68)
        let rect = CGRect(x: item.start.x - radius, y: item.start.y - radius, width: radius * 2, height: radius * 2)

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 3), blur: 6, color: NSColor.black.withAlphaComponent(0.35).cgColor)
        ctx.setFillColor(item.color.nsColor.cgColor)
        ctx.fillEllipse(in: rect)
        ctx.restoreGState()

        ctx.saveGState()
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(max(3, (item.fontSize * 0.11).rounded()))
        ctx.strokeEllipse(in: rect)
        ctx.restoreGState()

        let label = "\(item.counterValue)" as NSString
        let textColor: NSColor = item.color.isLight ? .black : .white
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: radius * 1.15, weight: .bold),
            .foregroundColor: textColor
        ]
        let sz = label.size(withAttributes: attrs)
        label.draw(at: CGPoint(x: rect.midX - sz.width / 2, y: rect.midY - sz.height / 2), withAttributes: attrs)
    }

    private static func drawSelectionOverlay(for item: AnnotationItem, in ctx: CGContext, handleScale: CGFloat, maxTextWidth: CGFloat) {
        let box = hitBounds(for: item, maxTextWidth: maxTextWidth)
        ctx.saveGState()
        ctx.setStrokeColor(NSColor.systemCyan.cgColor)
        ctx.setLineWidth(2.0 * handleScale)
        ctx.setLineDash(phase: 0, lengths: [6 * handleScale, 4 * handleScale])
        ctx.stroke(box.insetBy(dx: -4 * handleScale, dy: -4 * handleScale))
        ctx.restoreGState()

        if item.tool.isResizable {
            let hr = 5.0 * handleScale
            for pt in [item.start, item.end] {
                let r = CGRect(x: pt.x - hr, y: pt.y - hr, width: hr * 2, height: hr * 2)
                ctx.saveGState()
                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fillEllipse(in: r)
                ctx.setStrokeColor(NSColor.systemCyan.cgColor)
                ctx.setLineWidth(2.0 * handleScale)
                ctx.strokeEllipse(in: r)
                ctx.restoreGState()
            }
        }
    }

    static func hitBounds(for item: AnnotationItem, maxTextWidth: CGFloat = 600) -> CGRect {
        switch item.tool {
        case .text:
            return textBoundingBox(for: item, maxWidth: maxTextWidth)
        case .counter:
            let r = max(16.0, item.fontSize * 0.68)
            return CGRect(x: item.start.x - r, y: item.start.y - r, width: r * 2, height: r * 2)
        case .freehand, .highlighter:
            let pts = item.points.isEmpty ? [item.start, item.end] : item.points
            let minX = pts.map(\.x).min() ?? 0
            let maxX = pts.map(\.x).max() ?? 0
            let minY = pts.map(\.y).min() ?? 0
            let maxY = pts.map(\.y).max() ?? 0
            return CGRect(x: minX, y: minY, width: max(12, maxX - minX), height: max(12, maxY - minY))
        default:
            let r = item.normalizedRect
            return CGRect(x: r.minX, y: r.minY, width: max(12, r.width), height: max(12, r.height))
        }
    }
}

// MARK: - ViewModel Trình chỉnh sửa

@MainActor
final class ScreenshotEditorState: ObservableObject {
    @Published var shot: CapturedScreenshot
    @Published var baseCG: CGImage
    @Published var annotations: [AnnotationItem] = []
    @Published var selectedTool: AnnotationTool = .arrow
    @Published var selectedAnnotationID: UUID?
    @Published var color: RGBAColor = RGBAColor.palette[0]
    @Published var lineWidth: CGFloat = 5.0
    @Published var filled: Bool = false
    @Published var fontSize: CGFloat = 30.0
    @Published var nextCounter: Int = 1
    @Published var blurStyle: BlurStyle = .pixelate
    @Published var isSmartRedacting = false
    @Published var beautify: BeautifyStyle = BeautifyStyle()
    @Published var showBeautifyPanel = false
    @Published var pendingCropRect: CGRect?
    @Published var pendingTextPoint: CGPoint?
    @Published var editingTextID: UUID?
    @Published var draftText: String = ""
    @Published var statusMessage: String?
    /// Thông báo dài (kết quả Tự che) hiện nổi trên ảnh vì thanh dưới không đủ chỗ cho cả câu.
    @Published var noticeMessage: String?

    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false

    let imageScale: CGFloat
    private var undoStack: [EditorSnapshot] = []
    private var redoStack: [EditorSnapshot] = []
    private var cachedBlurInputSignature: [AnnotationItem] = []
    private var cachedBlurredCG: CGImage?
    private var statusWork: DispatchWorkItem?
    private var noticeWork: DispatchWorkItem?
    /// File gốc đã tự lưu lúc chụp; còn chưa bị ghi đè bằng bản đã che thì nhắc người dùng.
    private let autoSavedOriginal: URL?
    @Published private var originalReplaced = false

    var showsUnredactedOriginalNote: Bool {
        autoSavedOriginal != nil && !originalReplaced && annotations.contains { $0.tool == .blur }
    }

    private func noteSaved(_ url: URL) {
        if url == autoSavedOriginal { originalReplaced = true }
    }

    init(shot: CapturedScreenshot) {
        self.shot = shot
        self.autoSavedOriginal = shot.savedURL
        let cg = CaptureEngine.cgImage(from: shot.image) ?? Self.fallbackCG(size: shot.image.size)
        self.baseCG = cg
        self.imageScale = CaptureEngine.inferredScale(image: shot.image, cg: cg)
    }

    private static func fallbackCG(size: NSSize) -> CGImage {
        let w = max(1, Int(size.width * 2))
        let h = max(1, Int(size.height * 2))
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return ctx.makeImage()!
    }

    var displayBlurredCG: CGImage {
        let blurs = annotations.filter { $0.tool == .blur }
        if blurs.isEmpty { return baseCG }
        if cachedBlurInputSignature == blurs, let cached = cachedBlurredCG {
            return cached
        }
        // Chỉ để xem trên màn hình: dựng lỗi thì hiện ảnh nền, không lưu cache để lần sau thử lại.
        guard let rendered = ScreenshotRenderer.applyBlurRegions(on: baseCG, items: annotations) else { return baseCG }
        cachedBlurInputSignature = blurs
        cachedBlurredCG = rendered
        return rendered
    }

    var cachedOrBaseBlurredCG: CGImage {
        let blurs = annotations.filter { $0.tool == .blur }
        if blurs.isEmpty { return baseCG }
        return cachedBlurredCG ?? baseCG
    }

    var exportPixelSize: CGSize {
        let w = CGFloat(baseCG.width)
        let h = CGFloat(baseCG.height)
        if !beautify.enabled { return CGSize(width: w, height: h) }
        return ScreenshotRenderer.beautifiedLayout(imgW: w, imgH: h, padPx: beautify.padding * imageScale, aspect: beautify.aspect).canvas
    }

    func runSmartRedact() {
        guard !isSmartRedacting else { return }
        isSmartRedacting = true
        scanSmartRedact(on: baseCG, canRetry: true)
    }

    /// Quét `cg`; nếu ảnh nền bị đổi trong lúc quét (cắt/xoay/hoàn tác) thì toạ độ cũ không còn đúng → quét lại 1 lần trên ảnh mới.
    private func scanSmartRedact(on cg: CGImage, canRetry: Bool) {
        let lw = lineWidth * imageScale
        Task.detached(priority: .userInitiated) {
            do {
                let hits = try SmartRedactService.detect(in: cg)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    guard self.baseCG === cg else {
                        if canRetry {
                            self.scanSmartRedact(on: self.baseCG, canRetry: false)
                        } else {
                            self.isSmartRedacting = false
                            self.flashNotice(L("Ảnh vừa thay đổi · hãy bấm quét lại", "The image just changed · tap to scan again"))
                        }
                        return
                    }
                    self.isSmartRedacting = false
                    guard !hits.isEmpty else {
                        self.flashNotice(L("Không tự tìm thấy thông tin nhạy cảm · hãy tự kiểm tra lại", "Nothing sensitive found automatically · please check yourself"))
                        return
                    }
                    self.pushUndoSnapshot()
                    for hit in hits {
                        // Luôn che đen hẳn: làm mờ/ô vuông có thể bị khôi phục chữ
                        var item = AnnotationItem(
                            tool: .blur,
                            start: CGPoint(x: hit.rect.minX, y: hit.rect.minY),
                            end: CGPoint(x: hit.rect.maxX, y: hit.rect.maxY),
                            color: self.color,
                            lineWidth: lw,
                            pixelate: false
                        )
                        item.blurStyle = .blackout
                        self.annotations.append(item)
                    }
                    self.flashNotice(L("Đã che \(hits.count) chỗ · hãy kiểm tra lại trước khi gửi", "Hid \(hits.count) spots · check before you share"))
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.isSmartRedacting = false
                    self?.flashNotice(L("Không quét được ảnh này · thử lại hoặc che thủ công", "Couldn't scan this image · try again or hide it by hand"))
                }
            }
        }
    }

    func pushUndoSnapshot() {
        undoStack.append(EditorSnapshot(baseCG: baseCG, annotations: annotations))
        if undoStack.count > 40 { undoStack.removeFirst() }
        redoStack.removeAll()
        syncUndoFlags()
    }

    func undo() {
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(EditorSnapshot(baseCG: baseCG, annotations: annotations))
        baseCG = prev.baseCG
        annotations = prev.annotations
        selectedAnnotationID = nil
        pendingCropRect = nil
        cachedBlurredCG = nil
        syncUndoFlags()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(EditorSnapshot(baseCG: baseCG, annotations: annotations))
        baseCG = next.baseCG
        annotations = next.annotations
        selectedAnnotationID = nil
        pendingCropRect = nil
        cachedBlurredCG = nil
        syncUndoFlags()
    }

    private func syncUndoFlags() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    func deleteSelectedAnnotation() {
        guard let id = selectedAnnotationID, let idx = annotations.firstIndex(where: { $0.id == id }) else { return }
        pushUndoSnapshot()
        annotations.remove(at: idx)
        selectedAnnotationID = nil
        cachedBlurredCG = nil
    }

    func commitText() {
        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let editID = editingTextID, let idx = annotations.firstIndex(where: { $0.id == editID }) {
            if !trimmed.isEmpty {
                pushUndoSnapshot()
                annotations[idx].text = trimmed
                annotations[idx].color = color
                annotations[idx].fontSize = fontSize * imageScale
            }
        } else if let pt = pendingTextPoint, !trimmed.isEmpty {
            pushUndoSnapshot()
            let item = AnnotationItem(
                tool: .text,
                start: pt,
                end: pt,
                color: color,
                lineWidth: lineWidth * imageScale,
                text: trimmed,
                fontSize: fontSize * imageScale
            )
            annotations.append(item)
            selectedAnnotationID = item.id
        }
        pendingTextPoint = nil
        editingTextID = nil
        draftText = ""
    }

    func cancelText() {
        pendingTextPoint = nil
        editingTextID = nil
        draftText = ""
    }

    func applyCrop() {
        guard let r = pendingCropRect else { return }
        let clamped = CGRect(
            x: max(0, r.minX.rounded()),
            y: max(0, r.minY.rounded()),
            width: min(CGFloat(baseCG.width) - max(0, r.minX.rounded()), r.width.rounded()),
            height: min(CGFloat(baseCG.height) - max(0, r.minY.rounded()), r.height.rounded())
        )
        guard clamped.width >= 16, clamped.height >= 16,
              let cropped = baseCG.cropping(to: clamped) else {
            pendingCropRect = nil
            return
        }
        pushUndoSnapshot()
        baseCG = cropped
        for i in annotations.indices {
            annotations[i].offsetBy(dx: -clamped.minX, dy: -clamped.minY)
        }
        pendingCropRect = nil
        cachedBlurredCG = nil
        selectedTool = .select
        flashStatus(L("Đã cắt ảnh (\(Int(clamped.width))×\(Int(clamped.height)))", "Cropped (\(Int(clamped.width))×\(Int(clamped.height)))"))
    }

    func renderedImage() -> NSImage? {
        guard let img = ScreenshotRenderer.render(baseImage: baseCG, annotations: annotations, beautify: beautify, scale: imageScale) else {
            flashNotice(L("Không che được vùng làm mờ · chưa xuất ảnh", "Couldn't apply the redaction · nothing was exported"))
            return nil
        }
        return img
    }

    func syncEditedShot() -> CapturedScreenshot? {
        guard let img = renderedImage() else { return nil }
        let updated = CaptureEngine.shared.updateScreenshot(shot, newImage: img, pixelSize: exportPixelSize)
        shot = updated
        PinnedScreenshotManager.shared.updateIfPinned(updated)
        return updated
    }

    func copyRendered() {
        guard let updated = syncEditedShot() else { return }
        CaptureEngine.shared.copyToClipboard(updated)
        flashStatus(L("Đã sao chép ảnh vào Bộ nhớ tạm", "Copied to Clipboard"))
    }

    private static func format(for url: URL, fallback: CaptureFormat) -> CaptureFormat {
        let ext = url.pathExtension.lowercased()
        if ext == "png" { return .png }
        if ext == "jpg" || ext == "jpeg" { return .jpg }
        if ext == "heic" { return .heic }
        return fallback
    }

    func saveRendered(saveAs: Bool) {
        guard let updated = syncEditedShot() else { return }
        let defaultFmt = CaptureSettings.shared.imageFormat
        if !saveAs, let existing = updated.savedURL {
            let fmt = Self.format(for: existing, fallback: defaultFmt)
            if CaptureEngine.shared.saveToDisk(updated, customURL: existing, format: fmt) != nil {
                noteSaved(existing)
                flashStatus(L("Đã lưu \(existing.lastPathComponent)", "Saved \(existing.lastPathComponent)"))
            }
            return
        }
        if !saveAs {
            if let url = CaptureEngine.shared.saveToDisk(updated, customURL: nil, format: defaultFmt) {
                shot.savedURL = url
                flashStatus(L("Đã lưu \(url.lastPathComponent)", "Saved \(url.lastPathComponent)"))
            }
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [defaultFmt.utType]
        panel.nameFieldStringValue = CaptureCoords.defaultFilename(ext: defaultFmt.fileExtension)
        panel.directoryURL = CaptureSettings.shared.saveDirectoryURL
        if panel.runModal() == .OK, let url = panel.url {
            let fmt = Self.format(for: url, fallback: defaultFmt)
            if CaptureEngine.shared.saveToDisk(updated, customURL: url, format: fmt) != nil {
                shot.savedURL = url
                noteSaved(url)
                flashStatus(L("Đã lưu \(url.lastPathComponent)", "Saved \(url.lastPathComponent)"))
            }
        }
    }

    func addToShelf() {
        guard let updated = syncEditedShot() else { return }
        let fmt: CaptureFormat
        if let existing = updated.savedURL {
            fmt = Self.format(for: existing, fallback: CaptureSettings.shared.imageFormat)
        } else {
            fmt = CaptureSettings.shared.imageFormat
        }
        if let url = CaptureEngine.shared.saveToDisk(updated, customURL: updated.savedURL, format: fmt) {
            shot.savedURL = url
            noteSaved(url)
            AppDelegate.shared?.model.addToShelf([url])
            flashStatus(L("Đã đưa vào Kệ file", "Added to File Shelf"))
        }
    }

    func pinFloating() {
        guard let updated = syncEditedShot() else { return }
        PinnedScreenshotManager.shared.pin(updated)
        flashStatus(L("Đã ghim nổi trên màn hình", "Pinned on screen"))
    }

    func flashNotice(_ text: String) {
        noticeMessage = text
        noticeWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.noticeMessage = nil }
        }
        noticeWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: w)
    }

    func flashStatus(_ text: String) {
        statusMessage = text
        statusWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.statusMessage = nil }
        }
        statusWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.8, execute: w)
    }
}

// MARK: - Canvas vẽ tương tác (AppKit)

private struct AnnotationCanvasRepresentable: NSViewRepresentable {
    @ObservedObject var state: ScreenshotEditorState

    func makeNSView(context: Context) -> AnnotationCanvasNSView {
        AnnotationCanvasNSView(state: state)
    }

    func updateNSView(_ nsView: AnnotationCanvasNSView, context: Context) {
        nsView.state = state
        nsView.needsDisplay = true
    }
}

private final class AnnotationCanvasNSView: NSView {
    var state: ScreenshotEditorState

    private enum DragAction {
        case creating(AnnotationItem)
        case moving(index: Int, lastImgPoint: CGPoint)
        case resizing(index: Int, isStartHandle: Bool)
        case cropping(start: CGPoint)
    }

    private var dragAction: DragAction?
    private var didPushMutationUndo = false

    init(state: ScreenshotEditorState) {
        self.state = state
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    private func computeGeometry() -> (outer: CGRect, inner: CGRect, fitScale: CGFloat) {
        let cg = state.baseCG
        let imgW = CGFloat(cg.width)
        let imgH = CGFloat(cg.height)
        let avail = bounds.insetBy(dx: 18, dy: 18)
        guard avail.width > 20, avail.height > 20, imgW > 0, imgH > 0 else {
            return (.zero, .zero, 1)
        }

        if state.beautify.enabled {
            let padPx = state.beautify.padding * state.imageScale
            let layout = ScreenshotRenderer.beautifiedLayout(imgW: imgW, imgH: imgH, padPx: padPx, aspect: state.beautify.aspect)
            let fit = min(avail.width / layout.canvas.width, avail.height / layout.canvas.height)
            let outW = layout.canvas.width * fit
            let outH = layout.canvas.height * fit
            let outer = CGRect(x: avail.midX - outW / 2, y: avail.midY - outH / 2, width: outW, height: outH)
            let inner = CGRect(
                x: outer.minX + layout.imageRect.minX * fit,
                y: outer.minY + layout.imageRect.minY * fit,
                width: layout.imageRect.width * fit,
                height: layout.imageRect.height * fit
            )
            return (outer, inner, fit)
        } else {
            let fit = min(avail.width / imgW, avail.height / imgH)
            let w = imgW * fit
            let h = imgH * fit
            let inner = CGRect(x: avail.midX - w / 2, y: avail.midY - h / 2, width: w, height: h)
            return (inner, inner, fit)
        }
    }

    private func viewToImage(_ pt: NSPoint, inner: CGRect, fitScale: CGFloat) -> CGPoint {
        let x = (pt.x - inner.minX) / max(fitScale, 0.0001)
        let y = (pt.y - inner.minY) / max(fitScale, 0.0001)
        return CGPoint(
            x: min(max(0, x), CGFloat(state.baseCG.width)),
            y: min(max(0, y), CGFloat(state.baseCG.height))
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // Nền bàn làm việc ca-rô tối nhẹ
        NSColor(white: 0.11, alpha: 1).setFill()
        ctx.fill(bounds)

        let geom = computeGeometry()
        guard geom.inner.width > 2, geom.inner.height > 2 else { return }

        // Nền Beautify (nếu bật)
        if state.beautify.enabled {
            let preset = BeautifyStyle.presets[min(max(0, state.beautify.presetIndex), BeautifyStyle.presets.count - 1)]
            let cs = CGColorSpaceCreateDeviceRGB()
            ctx.saveGState()
            let outerPath = CGPath(roundedRect: geom.outer, cornerWidth: 10, cornerHeight: 10, transform: nil)
            ctx.addPath(outerPath)
            ctx.clip()
            if let grad = CGGradient(
                colorsSpace: cs,
                colors: [preset.topLeft.nsColor.cgColor, preset.bottomRight.nsColor.cgColor] as CFArray,
                locations: [0, 1]
            ) {
                ctx.drawLinearGradient(
                    grad,
                    start: CGPoint(x: geom.outer.minX, y: geom.outer.minY),
                    end: CGPoint(x: geom.outer.maxX, y: geom.outer.maxY),
                    options: []
                )
            }
            ctx.restoreGState()
        }

        // Bóng đổ quanh ảnh
        let cornerView = state.beautify.enabled ? state.beautify.cornerRadius * state.imageScale * geom.fitScale : 4
        if state.beautify.enabled && state.beautify.shadowRadius > 0 {
            ctx.saveGState()
            let sPath = CGPath(roundedRect: geom.inner, cornerWidth: cornerView, cornerHeight: cornerView, transform: nil)
            ctx.setShadow(
                offset: CGSize(width: 0, height: state.beautify.shadowRadius * 0.35 * geom.fitScale * state.imageScale),
                blur: state.beautify.shadowRadius * geom.fitScale * state.imageScale,
                color: NSColor.black.withAlphaComponent(0.45).cgColor
            )
            ctx.addPath(sPath)
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fillPath()
            ctx.restoreGState()
        }

        // Clip vùng ảnh gốc + vẽ ảnh & vector
        ctx.saveGState()
        let clipPath = CGPath(roundedRect: geom.inner, cornerWidth: cornerView, cornerHeight: cornerView, transform: nil)
        ctx.addPath(clipPath)
        ctx.clip()

        let isDraggingBlur: Bool = {
            switch dragAction {
            case .creating(let active):
                return active.tool == .blur
            case .moving(let idx, _), .resizing(let idx, _):
                return state.annotations.indices.contains(idx) && state.annotations[idx].tool == .blur
            case .cropping, .none:
                return false
            }
        }()
        let cg = isDraggingBlur ? state.cachedOrBaseBlurredCG : state.displayBlurredCG
        ctx.saveGState()
        ctx.translateBy(x: geom.inner.minX, y: geom.inner.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: geom.inner.width, height: geom.inner.height))
        ctx.restoreGState()

        ctx.saveGState()
        ctx.translateBy(x: geom.inner.minX, y: geom.inner.minY)
        ctx.scaleBy(x: geom.fitScale, y: geom.fitScale)
        var drawItems = state.annotations
        if case .creating(let active) = dragAction {
            drawItems.append(active)
        }
        let hs = 1.0 / max(geom.fitScale, 0.1)
        ScreenshotRenderer.drawAnnotations(
            drawItems,
            in: ctx,
            imageSize: CGSize(width: CGFloat(state.baseCG.width), height: CGFloat(state.baseCG.height)),
            selectedID: state.selectedAnnotationID,
            handleScale: hs
        )
        let activeBlurRect: CGRect? = {
            switch dragAction {
            case .creating(let active) where active.tool == .blur:
                return active.normalizedRect
            case .moving(let idx, _), .resizing(let idx, _):
                guard state.annotations.indices.contains(idx), state.annotations[idx].tool == .blur else { return nil }
                return state.annotations[idx].normalizedRect
            default:
                return nil
            }
        }()
        if let blurRect = activeBlurRect, blurRect.width >= 2, blurRect.height >= 2 {
            ctx.saveGState()
            ctx.setFillColor(NSColor.white.withAlphaComponent(0.18).cgColor)
            ctx.fill(blurRect)
            ctx.setStrokeColor(NSColor.systemCyan.cgColor)
            ctx.setLineWidth(2.0 * hs)
            ctx.setLineDash(phase: 0, lengths: [6 * hs, 4 * hs])
            ctx.stroke(blurRect)
            ctx.restoreGState()
        }
        ctx.restoreGState()

        // Khung cắt ảnh nếu đang có pendingCropRect
        if let crop = state.pendingCropRect {
            let viewCrop = CGRect(
                x: geom.inner.minX + crop.minX * geom.fitScale,
                y: geom.inner.minY + crop.minY * geom.fitScale,
                width: crop.width * geom.fitScale,
                height: crop.height * geom.fitScale
            )
            ctx.saveGState()
            let mask = CGMutablePath()
            mask.addRect(geom.inner)
            mask.addRect(viewCrop)
            ctx.addPath(mask)
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.55).cgColor)
            ctx.fillPath(using: .evenOdd)
            ctx.setStrokeColor(NSColor.systemYellow.cgColor)
            ctx.setLineWidth(2)
            ctx.stroke(viewCrop)
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }

    override func mouseDown(with event: NSEvent) {
        didPushMutationUndo = false
        if state.pendingTextPoint != nil || state.editingTextID != nil {
            state.commitText()
        }
        let geom = computeGeometry()
        let ptView = convert(event.locationInWindow, from: nil)
        let imgPt = viewToImage(ptView, inner: geom.inner, fitScale: geom.fitScale)

        switch state.selectedTool {
        case .select:
            let handleRadius = 12.0 / max(geom.fitScale, 0.1)
            if let selID = state.selectedAnnotationID,
               let idx = state.annotations.firstIndex(where: { $0.id == selID }),
               state.annotations[idx].tool.isResizable {
                let item = state.annotations[idx]
                if hypot(imgPt.x - item.start.x, imgPt.y - item.start.y) <= handleRadius {
                    dragAction = .resizing(index: idx, isStartHandle: true)
                    return
                }
                if hypot(imgPt.x - item.end.x, imgPt.y - item.end.y) <= handleRadius {
                    dragAction = .resizing(index: idx, isStartHandle: false)
                    return
                }
            }
            if let hitIdx = state.annotations.indices.reversed().first(where: { idx in
                ScreenshotRenderer.hitBounds(for: state.annotations[idx], maxTextWidth: CGFloat(state.baseCG.width) * 0.65)
                    .insetBy(dx: -12, dy: -12)
                    .contains(imgPt)
            }) {
                let target = state.annotations[hitIdx]
                state.selectedAnnotationID = target.id
                if event.clickCount == 2 && target.tool == .text {
                    state.editingTextID = target.id
                    state.draftText = target.text
                    state.pendingTextPoint = target.start
                    return
                }
                dragAction = .moving(index: hitIdx, lastImgPoint: imgPt)
            } else {
                state.selectedAnnotationID = nil
            }
            needsDisplay = true

        case .text:
            state.selectedAnnotationID = nil
            state.editingTextID = nil
            state.draftText = ""
            state.pendingTextPoint = imgPt

        case .counter:
            state.pushUndoSnapshot()
            let item = AnnotationItem(
                tool: .counter,
                start: imgPt,
                end: imgPt,
                color: state.color,
                lineWidth: state.lineWidth * state.imageScale,
                fontSize: state.fontSize * state.imageScale,
                counterValue: state.nextCounter
            )
            state.nextCounter += 1
            state.annotations.append(item)
            state.selectedAnnotationID = item.id
            needsDisplay = true

        case .crop:
            state.pendingCropRect = CGRect(origin: imgPt, size: .zero)
            dragAction = .cropping(start: imgPt)
            needsDisplay = true

        default:
            var item = AnnotationItem(
                tool: state.selectedTool,
                start: imgPt,
                end: imgPt,
                points: (state.selectedTool == .freehand || state.selectedTool == .highlighter) ? [imgPt] : [],
                color: state.color,
                lineWidth: state.lineWidth * state.imageScale,
                filled: state.filled,
                fontSize: state.fontSize * state.imageScale,
                pixelate: state.blurStyle == .pixelate
            )
            item.blurStyle = state.blurStyle
            state.selectedAnnotationID = nil
            dragAction = .creating(item)
            needsDisplay = true
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let action = dragAction else { return }
        let geom = computeGeometry()
        let imgPt = viewToImage(convert(event.locationInWindow, from: nil), inner: geom.inner, fitScale: geom.fitScale)

        switch action {
        case .creating(var item):
            item.end = imgPt
            if item.tool == .freehand || item.tool == .highlighter {
                if let last = item.points.last, hypot(imgPt.x - last.x, imgPt.y - last.y) >= 2 {
                    item.points.append(imgPt)
                }
            }
            dragAction = .creating(item)
            needsDisplay = true

        case .moving(let index, let last):
            guard state.annotations.indices.contains(index) else { return }
            let dx = imgPt.x - last.x
            let dy = imgPt.y - last.y
            guard abs(dx) > 0.01 || abs(dy) > 0.01 else { return }
            if !didPushMutationUndo {
                state.pushUndoSnapshot()
                didPushMutationUndo = true
            }
            state.annotations[index].offsetBy(dx: dx, dy: dy)
            dragAction = .moving(index: index, lastImgPoint: imgPt)
            needsDisplay = true

        case .resizing(let index, let isStart):
            guard state.annotations.indices.contains(index) else { return }
            if !didPushMutationUndo {
                state.pushUndoSnapshot()
                didPushMutationUndo = true
            }
            if isStart { state.annotations[index].start = imgPt }
            else { state.annotations[index].end = imgPt }
            needsDisplay = true

        case .cropping(let start):
            state.pendingCropRect = CGRect(
                x: min(start.x, imgPt.x),
                y: min(start.y, imgPt.y),
                width: abs(imgPt.x - start.x),
                height: abs(imgPt.y - start.y)
            )
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        didPushMutationUndo = false
        guard let action = dragAction else { return }
        dragAction = nil
        switch action {
        case .creating(let item):
            let r = item.normalizedRect
            let dist = hypot(item.end.x - item.start.x, item.end.y - item.start.y)
            let valid = (item.tool == .freehand || item.tool == .highlighter)
                ? (item.points.count >= 2 || dist >= 4)
                : (item.tool == .arrow || item.tool == .line ? dist >= 6 : (r.width >= 6 && r.height >= 6))
            if valid {
                state.pushUndoSnapshot()
                state.annotations.append(item)
                state.selectedAnnotationID = item.id
            }
        case .cropping:
            if let r = state.pendingCropRect, (r.width < 16 || r.height < 16) {
                state.pendingCropRect = nil
            }
        case .moving, .resizing:
            break
        }
        needsDisplay = true
    }
}

// MARK: - Giao diện SwiftUI Trình chỉnh sửa

private struct ScreenshotEditorRootView: View {
    @ObservedObject var state: ScreenshotEditorState
    /// Theo dõi công tắc khối để ẩn/hiện nút "Kệ file" ngay khi Kệ file bật/tắt.
    @ObservedObject private var features = FeatureCenter.shared
    @FocusState private var textFieldFocused: Bool

    private let widths: [CGFloat] = [3, 5, 8, 12]

    var body: some View {
        VStack(spacing: 0) {
            topToolbar
            Divider()
            HStack(spacing: 0) {
                ZStack {
                    AnnotationCanvasRepresentable(state: state)
                    if state.pendingTextPoint != nil {
                        inlineTextOverlay
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottom) {
                    if let note = state.noticeMessage {
                        Text(note)
                            .font(.system(size: 12, weight: .semibold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Capsule().fill(.regularMaterial))
                            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.14), lineWidth: 1))
                            .padding(.bottom, 14)
                            .transition(.opacity)
                            .allowsHitTesting(false)
                    }
                }
                .animation(HoverAnim.micro, value: state.noticeMessage)

                if state.showBeautifyPanel {
                    Divider()
                    beautifySidebar
                        .frame(width: 228)
                        .background(Color(nsColor: .windowBackgroundColor))
                }
            }
            Divider()
            bottomBar
        }
        .frame(minWidth: 860, minHeight: 540)
    }

    private var topToolbar: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    HStack(spacing: 2) {
                        ForEach(AnnotationTool.allCases) { tool in
                            let selected = state.selectedTool == tool
                            Button {
                                if state.pendingTextPoint != nil { state.commitText() }
                                state.selectedTool = tool
                            } label: {
                                Image(systemName: tool.symbol)
                                    .font(.system(size: 13, weight: .semibold))
                            }
                            .buttonStyle(WindowSelectableIconStyle(selected: selected, size: 28, cornerRadius: 7))
                            .help("\(tool.title) (\(tool.shortcutKey))")
                        }
                    }
                    .padding(3)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.06)))

                    Divider().frame(height: 20)

                    // Bảng màu
                    HStack(spacing: 4) {
                        ForEach(Array(RGBAColor.palette.enumerated()), id: \.offset) { _, c in
                            let selected = state.color == c
                            Button {
                                state.color = c
                            } label: {
                                Circle()
                                    .fill(c.swiftUIColor)
                                    .frame(width: 16, height: 16)
                                    .overlay(Circle().strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.25), lineWidth: selected ? 2.5 : 1))
                                    .frame(width: 22, height: 22)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(HoverPlain(scale: 1.06))
                            .help(L("Chọn màu vẽ", "Select annotation color"))
                        }
                    }

                    Divider().frame(height: 20)

                    // Độ dày nét
                    HStack(spacing: 3) {
                        ForEach(widths, id: \.self) { w in
                            let selected = abs(state.lineWidth - w) < 0.5
                            Button {
                                state.lineWidth = w
                            } label: {
                                Circle()
                                    .fill(selected ? Color.accentColor : Color.primary.opacity(0.65))
                                    .frame(width: max(5, w * 0.95), height: max(5, w * 0.95))
                            }
                            .buttonStyle(WindowSelectableIconStyle(selected: selected, size: 24, cornerRadius: 6, subtleSelected: true))
                            .help(L("Độ dày \(Int(w))px", "Stroke \(Int(w))px"))
                        }
                    }

                    if state.selectedTool == .rectangle || state.selectedTool == .ellipse {
                        Toggle(L("Tô nền", "Fill"), isOn: $state.filled)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 11.5))
                    }

                    if state.selectedTool == .blur {
                        HStack(spacing: 3) {
                            ForEach(BlurStyle.allCases) { style in
                                Button(style.title) {
                                    state.blurStyle = style
                                }
                                .buttonStyle(WindowChipStyle(selected: state.blurStyle == style))
                            }
                        }
                    }

                    if state.selectedTool == .crop && state.pendingCropRect != nil {
                        Button(L("Áp dụng cắt", "Apply Crop")) { state.applyCrop() }
                            .glassButton(prominent: true)
                        Button(L("Huỷ", "Cancel")) { state.pendingCropRect = nil }
                            .glassButton()
                    }

                    Divider().frame(height: 20)

                    Button {
                        state.runSmartRedact()
                    } label: {
                        Label(
                            state.isSmartRedacting ? L("Đang quét…", "Scanning…") : L("Tự che thông tin", "Smart Redact"),
                            systemImage: "shield.lefthalf.filled"
                        )
                    }
                    .glassButton()
                    .disabled(state.isSmartRedacting)
                    .help(L("Tự tìm và che đen email, số điện thoại, số thẻ, số tài khoản, CCCD và mật khẩu/khoá. Hãy kiểm tra lại trước khi gửi", "Finds and blacks out emails, phone numbers, card and account numbers, ID numbers and passwords/keys. Check before you share"))

                    Divider().frame(height: 20)

                    Button { state.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                        .buttonStyle(WindowIconButtonStyle())
                        .disabled(!state.canUndo)
                        .help(L("Hoàn tác (⌘Z)", "Undo (⌘Z)"))

                    Button { state.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                        .buttonStyle(WindowIconButtonStyle())
                        .disabled(!state.canRedo)
                        .help(L("Làm lại (⇧⌘Z)", "Redo (⇧⌘Z)"))

                    if state.selectedAnnotationID != nil {
                        Button(role: .destructive) { state.deleteSelectedAnnotation() } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(WindowIconButtonStyle(destructive: true))
                        .help(L("Xoá đối tượng đang chọn (⌫)", "Delete selected (⌫)"))
                    }
                }
            }

            Divider().frame(height: 20)

            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    state.showBeautifyPanel.toggle()
                    if state.showBeautifyPanel && !state.beautify.enabled {
                        state.beautify.enabled = true
                    }
                }
            } label: {
                Label(L("Làm đẹp", "Beautify"), systemImage: "wand.and.stars")
            }
            .glassButton(prominent: state.beautify.enabled)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var inlineTextOverlay: some View {
        VStack(spacing: 8) {
            Text(L("Nhập ghi chú", "Enter annotation text"))
                .font(.system(size: 12, weight: .semibold))
            TextField(L("Nội dung…", "Text…"), text: $state.draftText)
                .textFieldStyle(.roundedBorder)
                .frame(width: 260)
                .focused($textFieldFocused)
                .onAppear {
                    DispatchQueue.main.async { textFieldFocused = true }
                }
                .onChange(of: state.pendingTextPoint) { _, newValue in
                    if newValue != nil {
                        DispatchQueue.main.async { textFieldFocused = true }
                    }
                }
                .onSubmit { state.commitText() }
            HStack(spacing: 8) {
                Button(L("Huỷ", "Cancel")) { state.cancelText() }.glassButton()
                Button(L("Xong", "Done")) { state.commitText() }.glassButton(prominent: true)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.regularMaterial))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.14)))
        .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
    }

    private var beautifySidebar: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(L("Bật nền làm đẹp", "Enable Beautify"), isOn: $state.beautify.enabled)
                .toggleStyle(.switch)
                .controlSize(.small)
                .font(.system(size: 12.5, weight: .semibold))

            Text(L("Màu nền", "Background")).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(Array(BeautifyStyle.presets.enumerated()), id: \.offset) { idx, preset in
                    let selected = state.beautify.presetIndex == idx
                    Button {
                        state.beautify.presetIndex = idx
                        if !state.beautify.enabled { state.beautify.enabled = true }
                    } label: {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(LinearGradient(colors: [preset.topLeft.swiftUIColor, preset.bottomRight.swiftUIColor], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(height: 30)
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.2), lineWidth: selected ? 2.5 : 1))
                    }
                    .buttonStyle(HoverPlain(scale: 1.03))
                    .help(preset.name)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(L("Đệm viền", "Padding")).font(.system(size: 11.5))
                    Spacer()
                    Text("\(Int(state.beautify.padding))").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                }
                Slider(value: $state.beautify.padding, in: 16...120)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(L("Bo góc", "Corners")).font(.system(size: 11.5))
                    Spacer()
                    Text("\(Int(state.beautify.cornerRadius))").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                }
                Slider(value: $state.beautify.cornerRadius, in: 0...40)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(L("Đổ bóng", "Shadow")).font(.system(size: 11.5))
                    Spacer()
                    Text("\(Int(state.beautify.shadowRadius))").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                }
                Slider(value: $state.beautify.shadowRadius, in: 0...48)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(L("Tỉ lệ khung", "Aspect Ratio")).font(.system(size: 11.5))
                Picker("", selection: $state.beautify.aspect) {
                    ForEach(BeautifyAspect.allCases) { a in Text(a.title).tag(a) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            Spacer(minLength: 0)
        }
        .padding(14)
    }

    private var bottomBar: some View {
        let px = state.exportPixelSize
        return VStack(alignment: .leading, spacing: 6) {
            if state.showsUnredactedOriginalNote {
                Label(L("Bản gốc đã tự lưu vẫn chưa che", "The auto-saved original is not redacted"), systemImage: "info.circle")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            HStack(spacing: 6) {
                Text("\(Int(px.width)) × \(Int(px.height)) px")
                    .font(.system(size: 11.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()

                if let msg = state.statusMessage {
                    Text("·  \(msg)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.green)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .transition(.opacity)
                }

                Spacer(minLength: 0)

                Label(L("Kéo ảnh", "Drag"), systemImage: "hand.draw")
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.08)))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.14), lineWidth: 1))
                    .hoverOutline(cornerRadius: 8)
                    .onDrag {
                        guard let img = state.renderedImage() else { return NSItemProvider() }
                        if let url = CaptureEngine.shared.temporaryDragFile(for: img) {
                            return NSItemProvider(object: url as NSURL)
                        }
                        return NSItemProvider(object: img)
                    }
                    .help(L("Kéo thả trực tiếp ảnh đang sửa vào ứng dụng khác", "Drag edited image directly to another app"))

                Button { state.pinFloating() } label: { Label(L("Ghim nổi", "Pin"), systemImage: "pin") }
                    .glassButton()

                if features.isEnabled(.shelf) {
                    Button { state.addToShelf() } label: { Label(L("Kệ file", "Shelf"), systemImage: "tray.and.arrow.down") }
                        .glassButton()
                }

                Button { state.saveRendered(saveAs: true) } label: { Text(L("Lưu thành…", "Save As…")) }
                    .glassButton()

                Button { state.saveRendered(saveAs: false) } label: { Label(L("Lưu (⌘S)", "Save (⌘S)"), systemImage: "square.and.arrow.down") }
                    .glassButton()

                Button { state.copyRendered() } label: { Label(L("Sao chép (⌘C)", "Copy (⌘C)"), systemImage: "doc.on.doc") }
                    .glassButton(prominent: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

// MARK: - Window Manager

@MainActor
final class ScreenshotEditorManager: NSObject, NSWindowDelegate {
    static let shared = ScreenshotEditorManager()

    private var window: NSWindow?
    private var state: ScreenshotEditorState?
    private var keyMonitor: Any?

    private override init() {
        super.init()
    }

    func open(_ shot: CapturedScreenshot) {
        let edState = ScreenshotEditorState(shot: shot)
        state = edState

        let root = ScreenshotEditorRootView(state: edState)
        let hosting = NSHostingController(rootView: root)

        if let w = window {
            w.contentViewController = hosting
        } else {
            let w = NSWindow(contentViewController: hosting)
            w.title = L("Super Notch · Chỉnh sửa ảnh chụp", "Super Notch · Screenshot Editor")
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.setContentSize(NSSize(width: 980, height: 680))
            w.minSize = NSSize(width: 860, height: 540)
            w.isReleasedWhenClosed = false
            w.collectionBehavior.insert(.moveToActiveSpace)
            w.delegate = self
            w.center()
            window = w
        }

        installKeyMonitor()
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }

    func windowWillClose(_ notification: Notification) {
        if let mon = keyMonitor {
            NSEvent.removeMonitor(mon)
            keyMonitor = nil
        }
        state = nil
        window?.contentViewController = nil
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] e in
            let handled = MainActor.assumeIsolated { self?.handleKey(e) ?? false }
            return handled ? nil : e
        }
    }

    private func handleKey(_ e: NSEvent) -> Bool {
        guard let w = window, w.isKeyWindow, e.window === w, let st = state else { return false }
        let typing = w.firstResponder is NSTextView || st.pendingTextPoint != nil
        let mods = e.modifierFlags.intersection([.command, .control, .option, .shift])

        if Int(e.keyCode) == kVK_Escape {
            if st.pendingTextPoint != nil { st.cancelText(); return true }
            if st.pendingCropRect != nil { st.pendingCropRect = nil; return true }
            if st.selectedAnnotationID != nil { st.selectedAnnotationID = nil; return true }
            return false
        }
        if typing { return false }

        if mods == .command {
            let ch = e.charactersIgnoringModifiers?.lowercased() ?? ""
            if ch == "z" { st.undo(); return true }
            if ch == "c" { st.copyRendered(); return true }
            if ch == "s" { st.saveRendered(saveAs: false); return true }
        }
        if mods == [.command, .shift], e.charactersIgnoringModifiers?.lowercased() == "z" {
            st.redo(); return true
        }
        if mods == [.command, .shift], e.charactersIgnoringModifiers?.lowercased() == "s" {
            st.saveRendered(saveAs: true); return true
        }
        if mods.isEmpty {
            if Int(e.keyCode) == kVK_Delete || Int(e.keyCode) == kVK_ForwardDelete {
                st.deleteSelectedAnnotation()
                return true
            }
            if let ch = e.charactersIgnoringModifiers, let tool = AnnotationTool.from(keyChar: ch) {
                st.selectedTool = tool
                return true
            }
        }
        return false
    }
}
