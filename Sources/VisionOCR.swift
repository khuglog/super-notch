// Super Notch — Dịch vụ Vision OCR dùng chung (Chụp chữ OCR, lập chỉ mục ảnh Clipboard, Tự che thông tin nhạy cảm).

import CoreGraphics
import Foundation
@preconcurrency import Vision

struct VisionOCRLine: Sendable {
    let text: String
    /// Khung bao theo toạ độ pixel top-left của ảnh nguồn (khớp canvas của ScreenshotEditor).
    let imageRect: CGRect
}

struct VisionOCRObservationMatch {
    let text: String
    let candidate: VNRecognizedText
    let imageRect: CGRect
}

struct VisionOCRResult {
    let fullText: String
    let lines: [VisionOCRLine]
    let matches: [VisionOCRObservationMatch]
    let imageSize: CGSize
}

enum VisionOCR {
    /// Nhận dạng chữ trên ảnh bằng Vision (Revision 3, .accurate, hỗ trợ tiếng Việt `vi-VT` + tiếng Anh `en-US`).
    /// - Parameters:
    ///   - cgImage: Ảnh nguồn.
    ///   - usesLanguageCorrection: Bật cho OCR thông thường / tìm kiếm Clipboard; TẮT khi quét Smart Redact để không sửa nhầm JWT / API key / số thẻ.
    ///   - maxDimension: Thu nhỏ cạnh dài nếu vượt ngưỡng (dùng cho OCR nền Clipboard để tiết kiệm RAM/ANE).
    nonisolated static func recognize(
        cgImage: CGImage,
        usesLanguageCorrection: Bool = true,
        maxDimension: Int? = nil
    ) throws -> VisionOCRResult {
        let targetCG: CGImage
        if let maxDimension {
            targetCG = downscaleIfNeeded(cgImage, maxEdge: maxDimension)
        } else {
            targetCG = cgImage
        }

        let width = CGFloat(targetCG.width)
        let height = CGFloat(targetCG.height)
        guard width > 0, height > 0 else {
            return VisionOCRResult(fullText: "", lines: [], matches: [], imageSize: .zero)
        }

        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = usesLanguageCorrection
        let preferred = ["vi-VT", "en-US"]
        if let supported = try? req.supportedRecognitionLanguages() {
            let valid = preferred.filter { supported.contains($0) }
            req.recognitionLanguages = valid.isEmpty ? ["en-US"] : valid
        } else {
            req.recognitionLanguages = preferred
        }

        let handler = VNImageRequestHandler(cgImage: targetCG, options: [:])
        try handler.perform([req])

        var lines: [VisionOCRLine] = []
        var matches: [VisionOCRObservationMatch] = []
        var rawStrings: [String] = []

        for obs in (req.results ?? []) {
            guard let candidate = obs.topCandidates(1).first else { continue }
            let str = candidate.string
            guard !str.isEmpty else { continue }
            let topLeftRect = Self.topLeftRect(fromNormalized: obs.boundingBox, imageSize: CGSize(width: width, height: height))
            lines.append(VisionOCRLine(text: str, imageRect: topLeftRect))
            matches.append(VisionOCRObservationMatch(text: str, candidate: candidate, imageRect: topLeftRect))
            rawStrings.append(str)
        }

        let fullText = rawStrings.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return VisionOCRResult(
            fullText: fullText,
            lines: lines,
            matches: matches,
            imageSize: CGSize(width: width, height: height)
        )
    }

    /// Chuyển bounding box chuẩn hoá (bottom-left) từ `VNRecognizedText.boundingBox(for:)` sang toạ độ pixel top-left.
    nonisolated static func topLeftRect(fromNormalized box: CGRect, imageSize: CGSize) -> CGRect {
        CGRect(
            x: box.minX * imageSize.width,
            y: (1.0 - box.maxY) * imageSize.height,
            width: box.width * imageSize.width,
            height: box.height * imageSize.height
        )
    }

    nonisolated static func downscaleIfNeeded(_ cg: CGImage, maxEdge: Int) -> CGImage {
        let longest = max(cg.width, cg.height)
        guard longest > maxEdge, maxEdge > 0 else { return cg }
        let scale = CGFloat(maxEdge) / CGFloat(longest)
        let newW = max(1, Int((CGFloat(cg.width) * scale).rounded()))
        let newH = max(1, Int((CGFloat(cg.height) * scale).rounded()))
        guard let ctx = CGContext(
            data: nil,
            width: newW,
            height: newH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return cg
        }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: newW, height: newH))
        return ctx.makeImage() ?? cg
    }
}
