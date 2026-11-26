#!/usr/bin/env swift
// Generates assets/dmg-background.png (600x470 @72dpi) and assets/dmg-background@2x.png (1200x940 @144dpi)
// Usage: swift scripts/make_dmg_background.swift assets/dmg-background.png assets/dmg-background@2x.png

import AppKit
import CoreGraphics
import CoreImage

let W = 600
let H = 470

func flippedRect(_ x: CGFloat, _ topY: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect {
    NSRect(x: x, y: CGFloat(H) - topY - h, width: w, height: h)
}

func makeBackground(scale: Int, outputPath: String) {
    let pw = W * scale
    let ph = H * scale
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pw,
        pixelsHigh: ph,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        fatalError("Failed to allocate bitmap rep")
    }
    // Setting logical size to 600x470 makes macOS record 72 DPI (scale=1) and 144 DPI (scale=2).
    rep.size = NSSize(width: W, height: H)

    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
        fatalError("Failed to create graphics context")
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext
    cg.setAllowsAntialiasing(true)
    cg.setShouldAntialias(true)

    let fullRect = NSRect(x: 0, y: 0, width: W, height: H)

    // 1. Soft pastel vertical gradient
    let topColor = NSColor(srgbRed: 236 / 255.0, green: 241 / 255.0, blue: 250 / 255.0, alpha: 1)
    let botColor = NSColor(srgbRed: 222 / 255.0, green: 228 / 255.0, blue: 244 / 255.0, alpha: 1)
    if let gradient = NSGradient(starting: topColor, ending: botColor) {
        // NSGradient angle -90 draws from topColor (at top) to botColor (at bottom)
        gradient.draw(in: fullRect, angle: -90)
    }

    // 2. Soft blurred colour blobs rendered via CoreImage so edges feather smoothly
    let blobDefinitions: [(cx: CGFloat, topY: CGFloat, r: CGFloat, col: NSColor)] = [
        (90, 70, 170, NSColor(srgbRed: 120 / 255.0, green: 170 / 255.0, blue: 255 / 255.0, alpha: 0.58)),
        (520, 90, 160, NSColor(srgbRed: 190 / 255.0, green: 140 / 255.0, blue: 255 / 255.0, alpha: 0.50)),
        (470, 370, 190, NSColor(srgbRed: 110 / 255.0, green: 220 / 255.0, blue: 230 / 255.0, alpha: 0.46)),
        (110, 380, 150, NSColor(srgbRed: 255 / 255.0, green: 170 / 255.0, blue: 210 / 255.0, alpha: 0.36)),
    ]

    if let blobRep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pw,
        pixelsHigh: ph,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) {
        blobRep.size = NSSize(width: W, height: H)
        if let blobCtx = NSGraphicsContext(bitmapImageRep: blobRep) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = blobCtx
            for b in blobDefinitions {
                b.col.setFill()
                let r = flippedRect(b.cx - b.r, b.topY - b.r, b.r * 2, b.r * 2)
                NSBezierPath(ovalIn: r).fill()
            }
            NSGraphicsContext.restoreGraphicsState()

            if let ciIn = CIImage(bitmapImageRep: blobRep),
               let blurFilter = CIFilter(name: "CIGaussianBlur") {
                blurFilter.setValue(ciIn, forKey: kCIInputImageKey)
                blurFilter.setValue(70.0 * Double(scale), forKey: kCIInputRadiusKey)
                let ciCtx = CIContext(cgContext: cg, options: nil)
                if let ciOut = blurFilter.outputImage {
                    let crop = CGRect(x: 0, y: 0, width: pw, height: ph)
                    if let blurredCG = ciCtx.createCGImage(ciOut, from: crop) {
                        cg.draw(blurredCG, in: fullRect)
                    }
                }
            }
        }
    }

    // 3. Glass slots behind icon locations (150, 178) and (450, 178) + center arrow pill
    func drawGlassSlot(x: CGFloat, topY: CGFloat, w: CGFloat, h: CGFloat, radius: CGFloat, fillAlpha: CGFloat) {
        let rect = flippedRect(x, topY, w, h)
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

        // Subtle drop shadow
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(srgbRed: 60 / 255.0, green: 70 / 255.0, blue: 110 / 255.0, alpha: 0.18)
        shadow.shadowOffset = NSSize(width: 0, height: -5)
        shadow.shadowBlurRadius = 16
        shadow.set()
        NSColor(white: 1.0, alpha: fillAlpha).setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()

        // Inner top highlight
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        let topHalf = flippedRect(x, topY, w, h * 0.5)
        if let hiGrad = NSGradient(
            starting: NSColor(white: 1.0, alpha: 0.30),
            ending: NSColor(white: 1.0, alpha: 0.0)
        ) {
            hiGrad.draw(in: topHalf, angle: -90)
        }
        NSGraphicsContext.restoreGraphicsState()

        // Crisp glass rim
        NSColor(white: 1.0, alpha: 0.85).setStroke()
        path.lineWidth = 1.5
        path.stroke()
    }

    drawGlassSlot(x: 75, topY: 108, w: 150, h: 172, radius: 32, fillAlpha: 0.48)
    drawGlassSlot(x: 375, topY: 108, w: 150, h: 172, radius: 32, fillAlpha: 0.48)
    drawGlassSlot(x: 250, topY: 166, w: 100, h: 40, radius: 20, fillAlpha: 0.56)

    // 4. Center arrow inside pill (centered at y=186 from top)
    let arrowColor = NSColor(srgbRed: 70 / 255.0, green: 95 / 255.0, blue: 170 / 255.0, alpha: 0.92)
    arrowColor.setFill()
    arrowColor.setStroke()

    let arrowMidY = CGFloat(H) - 186.0
    let shaft = NSBezierPath()
    shaft.move(to: NSPoint(x: 268, y: arrowMidY))
    shaft.line(to: NSPoint(x: 322, y: arrowMidY))
    shaft.lineWidth = 4.0
    shaft.lineCapStyle = .round
    shaft.stroke()

    let head = NSBezierPath()
    head.move(to: NSPoint(x: 332, y: arrowMidY))
    head.line(to: NSPoint(x: 318, y: arrowMidY + 9.5))
    head.line(to: NSPoint(x: 318, y: arrowMidY - 9.5))
    head.close()
    head.fill()

    // 5. Upright centered text using native SF Pro system fonts
    func drawCenteredText(_ text: String, topY: CGFloat, font: NSFont, color: NSColor) {
        let pStyle = NSMutableParagraphStyle()
        pStyle.alignment = .center
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: pStyle,
        ]
        let attrStr = NSAttributedString(string: text, attributes: attrs)
        let textH = ceil(attrStr.boundingRect(with: NSSize(width: W - 40, height: 100), options: [.usesLineFragmentOrigin]).height) + 4
        let rect = flippedRect(20, topY, CGFloat(W - 40), textH)
        attrStr.draw(in: rect)
    }

    let titleFont = NSFont.systemFont(ofSize: 30, weight: .bold)
    let subtitleFont = NSFont.systemFont(ofSize: 13.5, weight: .medium)
    let viBoldFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
    let viSubFont = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
    let enFont = NSFont.systemFont(ofSize: 10.5, weight: .medium)

    drawCenteredText(
        "Super Notch",
        topY: 20,
        font: titleFont,
        color: NSColor(srgbRed: 28 / 255.0, green: 34 / 255.0, blue: 60 / 255.0, alpha: 1)
    )
    drawCenteredText(
        "Kéo Super Notch vào Applications để cài đặt",
        topY: 62,
        font: subtitleFont,
        color: NSColor(srgbRed: 70 / 255.0, green: 80 / 255.0, blue: 110 / 255.0, alpha: 1)
    )
    drawCenteredText(
        "Mở lần đầu bị chặn? Bấm Xong, ĐỪNG bấm Chuyển vào Thùng rác.",
        topY: 304,
        font: viBoldFont,
        color: NSColor(srgbRed: 40 / 255.0, green: 46 / 255.0, blue: 80 / 255.0, alpha: 1)
    )
    drawCenteredText(
        "Vào Cài đặt → Quyền riêng tư & Bảo mật → kéo xuống phần Bảo mật → Vẫn mở",
        topY: 325,
        font: viSubFont,
        color: NSColor(srgbRed: 40 / 255.0, green: 46 / 255.0, blue: 80 / 255.0, alpha: 1)
    )
    drawCenteredText(
        "Blocked? Click Done (not Move to Trash) → Settings → Privacy & Security → Security → Open Anyway",
        topY: 350,
        font: enFont,
        color: NSColor(srgbRed: 75 / 255.0, green: 85 / 255.0, blue: 120 / 255.0, alpha: 1)
    )

    NSGraphicsContext.restoreGraphicsState()

    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        fatalError("Failed to encode PNG")
    }
    let url = URL(fileURLWithPath: outputPath)
    do {
        try pngData.write(to: url, options: .atomic)
    } catch {
        fatalError("Failed to write \(outputPath): \(error)")
    }
}

let args = CommandLine.arguments
let out1x = args.count > 1 ? args[1] : "assets/dmg-background.png"
let out2x = args.count > 2 ? args[2] : "assets/dmg-background@2x.png"

makeBackground(scale: 1, outputPath: out1x)
makeBackground(scale: 2, outputPath: out2x)
print("Generated \(out1x) (1x) and \(out2x) (2x)")
